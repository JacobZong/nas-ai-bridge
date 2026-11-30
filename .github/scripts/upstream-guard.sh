#!/usr/bin/env bash
# Decide whether it is safe to back up an upstream into our fork today (owner
# decision MP-262-1). Compares the upstream now with what the fork last synced:
#   1 fast-forward only      fork branch must be an ancestor of the upstream head
#   2 history rewritten      same, plus: the latest filesystem-mcp release tag must
#                            descend from the tag we last merged (optional 4th arg)
#   3 tag deleted or moved   a fork tag missing upstream, or pointing elsewhere
#   4 shrink over 30%        file count or total bytes of the head tree
#   5 LICENSE changed/gone   top-level LICENSE* blobs differ
#   6 repo gone              404/451, archived, disabled or private
# Read-only. Exit 0 = safe, 2 = a rule fired (reasons on stdout, one per line),
# 3 = upstream unreachable for now (not a rule; the caller retries tomorrow).
# Usage: upstream-guard.sh <upstream owner/repo> <fork owner/repo> <fork branch> [merged tag]
set -euo pipefail
export LC_ALL=C
upstream=$1 fork=$2 branch=$3 merged=${4:-}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fired=()

api() { # retries transient failures; prints body; returns 4 on 404/451
  local i out
  for i in 1 2 3; do
    if out=$(gh api "$@" 2>"$tmp/err"); then printf '%s\n' "$out"; return 0; fi
    if grep -qE 'HTTP (404|451)' "$tmp/err"; then return 4; fi
    sleep $((i * 5))
  done
  cat "$tmp/err" >&2
  return 3
}

# 6: the repo itself.
set +e; meta=$(api "repos/$upstream"); rc=$?; set -e
if [ $rc -eq 4 ]; then echo "6 $upstream returns 404/451 (deleted, taken down or made private)"; exit 2; fi
if [ $rc -ne 0 ]; then echo "$upstream unreachable" >&2; exit 3; fi
for flag in archived disabled private; do
  if [ "$(jq -r ".$flag" <<<"$meta")" = true ]; then fired+=("6 $upstream is $flag"); fi
done
default=$(jq -r .default_branch <<<"$meta")
up_sha=$(api "repos/$upstream/git/ref/heads/$default" -q .object.sha) || exit 3

# 1/2: only fast-forward. Compare inside the fork network by owner:branch.
if fork_sha=$(gh api "repos/$fork/git/ref/heads/$branch" -q .object.sha 2>/dev/null); then
  if [ "$fork_sha" != "$up_sha" ]; then
    status=$(api "repos/$fork/compare/$fork_sha...${upstream%%/*}:$default" -q .status) || exit 3
    case $status in
      ahead | identical) ;;
      *) fired+=("1 $fork $branch ${fork_sha:0:12} -> $upstream $default ${up_sha:0:12} is '$status', not a fast-forward") ;;
    esac
  fi
else
  fork_sha="" # first sync: nothing to compare against
fi
if [ -n "$merged" ]; then
  latest=$(api "repos/$upstream/releases/latest" -q .tag_name) || exit 3
  if [ "$latest" != "$merged" ]; then
    status=$(api "repos/$upstream/compare/$merged...$latest" -q .status) || status=missing
    case $status in
      ahead | identical) ;;
      *) fired+=("2 release $latest does not descend from merged $merged ('$status')") ;;
    esac
  fi
fi

# 3: tags the fork has that upstream deleted or moved.
tags() { api --paginate "repos/$1/git/matching-refs/tags" -q '.[] | "\(.ref) \(.object.sha)"' | sort; }
tags "$upstream" > "$tmp/up" || exit 3
tags "$fork" > "$tmp/fork" || exit 3
while read -r ref _; do fired+=("3 tag ${ref#refs/tags/} deleted upstream"); done < <(join -v2 "$tmp/up" "$tmp/fork")
while read -r ref up fk; do
  [ "$up" = "$fk" ] || fired+=("3 tag ${ref#refs/tags/} moved upstream (${fk:0:12} -> ${up:0:12})")
done < <(join "$tmp/up" "$tmp/fork")

# 4/5: compare the last synced tree with the new one.
if [ -n "$fork_sha" ] && [ "$fork_sha" != "$up_sha" ]; then
  stats() { # files bytes truncated
    api "repos/$upstream/git/trees/$1?recursive=1" \
      -q '[([.tree[] | select(.type == "blob")] | length), ([.tree[] | .size // 0] | add), .truncated] | @tsv'
  }
  read -r old_n old_b old_t < <(stats "$fork_sha") || exit 3
  read -r new_n new_b new_t < <(stats "$up_sha") || exit 3
  echo "tree: files $old_n -> $new_n, bytes $old_b -> $new_b" >&2
  if [ "$old_t" = true ] || [ "$new_t" = true ]; then
    fired+=("4 tree listing truncated; cannot measure shrink")
  else
    [ $((new_n * 10)) -ge $((old_n * 7)) ] || fired+=("4 files $old_n -> $new_n (over 30% fewer)")
    [ $((new_b * 10)) -ge $((old_b * 7)) ] || fired+=("4 bytes $old_b -> $new_b (over 30% smaller)")
  fi
  lic() { api "repos/$upstream/git/trees/$1" -q '.tree[] | select(.path | test("^(LICEN[CS]E|COPYING)"; "i")) | "\(.path) \(.sha)"' | sort; }
  lic "$fork_sha" > "$tmp/lic-old" || exit 3
  lic "$up_sha" > "$tmp/lic-new" || exit 3
  if ! cmp -s "$tmp/lic-old" "$tmp/lic-new"; then
    fired+=("5 LICENSE changed or removed: [$(tr '\n' ' ' < "$tmp/lic-old")] -> [$(tr '\n' ' ' < "$tmp/lic-new")]")
  fi
fi

if [ ${#fired[@]} -gt 0 ]; then printf '%s\n' "${fired[@]}"; exit 2; fi
echo "ok: $upstream ${up_sha:0:12} is safe to back up into $fork $branch" >&2
