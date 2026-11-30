#!/usr/bin/env bash
# Back up an upstream repo into our fork without cloning: move one branch of the
# fork to the upstream default branch head and add any upstream tag the fork lacks.
# Works server-side because a fork shares its network's objects. Never forces:
# a branch that cannot fast-forward or a tag that moved upstream is reported, not
# overwritten. Needs GH_TOKEN with contents:write on the fork.
# Usage: sync-fork.sh <upstream owner/repo> <fork owner/repo> <fork branch>
set -euo pipefail
export LC_ALL=C # sort and join must agree
upstream=$1 fork=$2 branch=$3
problems=0

up_default=$(gh api "repos/$upstream" -q .default_branch)
up_sha=$(gh api "repos/$upstream/git/ref/heads/$up_default" -q .object.sha)
if cur=$(gh api "repos/$fork/git/ref/heads/$branch" -q .object.sha 2>/dev/null); then
  if [ "$cur" = "$up_sha" ]; then
    echo "$fork $branch already at $upstream $up_default ${up_sha:0:12}"
  elif gh api -X PATCH "repos/$fork/git/refs/heads/$branch" -f sha="$up_sha" -F force=false >/dev/null; then
    echo "$fork $branch: ${cur:0:12} -> ${up_sha:0:12}"
  else
    echo "::warning::$fork $branch cannot fast-forward to $upstream $up_default ${up_sha:0:12}; left at ${cur:0:12}"
    problems=$((problems + 1))
  fi
else
  gh api -X POST "repos/$fork/git/refs" -f ref="refs/heads/$branch" -f sha="$up_sha" >/dev/null
  echo "$fork $branch created at ${up_sha:0:12}"
fi

tags() { gh api --paginate "repos/$1/git/matching-refs/tags" -q '.[] | "\(.ref) \(.object.sha)"' | sort; }
tmp=$(mktemp -d)
tags "$upstream" > "$tmp/up"
tags "$fork" > "$tmp/fork"
added=0
# Tags upstream has and the fork lacks (by name).
while read -r ref sha; do
  gh api -X POST "repos/$fork/git/refs" -f ref="$ref" -f sha="$sha" >/dev/null
  added=$((added + 1))
done < <(join -v1 "$tmp/up" "$tmp/fork")
# Tags on both sides that point at different objects.
while read -r ref up fk; do
  if [ "$up" != "$fk" ]; then
    echo "::warning::$fork ${ref#refs/tags/} differs from upstream; left as is"
    problems=$((problems + 1))
  fi
done < <(join "$tmp/up" "$tmp/fork")
echo "$fork tags: $added added, $(wc -l < "$tmp/fork" | tr -d ' ') already present, $(wc -l < "$tmp/up" | tr -d ' ') upstream"
exit "$problems"
