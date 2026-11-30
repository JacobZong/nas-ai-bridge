# nas-ai-bridge

讓線上 AI 智能體（claude.ai、Claude Code、Codex、ChatGPT）安全讀取家中 NAS 檔案的整合方案。
一個 repo、一條自動流程、產出兩個映像。

```
智能體 ─HTTPS─▶ mcp.nas.hisamori.app（Vultr：nginx → OAuth 閘門 → frps）
                    ◀─ frpc（NAS）─▶ filesystem-mcp ──▶ converter（只在內部網路）
                                          │
                                 /data/read（唯讀）、/data/write（只有 AI回寫）
```

## 目錄

| 路徑 | 內容 | 來源 |
|---|---|---|
| `mcp/` | filesystem-mcp 原始碼與我們的補丁（`read_pdf_pages`、`read_document`、`read_video_frames`、`locate`、`write_binary`、`read` 自動分流） | 上游 [j0hanz/filesystem-mcp](https://github.com/j0hanz/filesystem-mcp)（MIT），以 git subtree 保留完整歷史 |
| `patches/` | 同一批補丁拆成 8 個 `.patch`，可在任何一份上游 tag 上重建 `mcp/` | 由 `patches/patches.sh` 產生，CI 檢查一致，見 `patches/README.md` |
| `converter/` | 只有一個 Dockerfile，以 digest 釘住 Xberg core | 上游 [xberg-io/xberg](https://github.com/xberg-io/xberg)（MIT），不複製原始碼 |
| `deploy/nas/` | NAS 上的 compose、frpc 範本 | 密鑰只在 NAS 的 `.env`，見 `.env.example` |
| `deploy/vultr/` | frps、限速、告警、品牌登入頁 | 密鑰只在 Vultr 主機 |
| `tests/` | 兩個映像一起跑的整合測試 | |
| `upstream/` | 目前合併到的上游版本 | 由自動流程更新 |

## 映像

| 映像 | 用途 |
|---|---|
| `ghcr.io/jacobzong/nas-ai-bridge-mcp:nas` | 檔案 MCP |
| `ghcr.io/jacobzong/nas-ai-bridge-converter:nas` | 文件轉換器 |

`:nas` 永遠指向最新一次測試全過的建置；每次發布另推 `:nas-<commit>`，出問題時把 compose 改成上一個 commit 即可回退。

## 自動流程（`.github/workflows/sync.yml`）

每天 03:00（東京）：

1. 上游 filesystem-mcp 有新版 → `git subtree pull` 合進 `mcp/`；有衝突就停下、不發布，並開一張 issue（同一版只開一張）列出衝突檔，提醒在 PR 裡手動合併。
2. Xberg core 有新建置 → 更新 `converter/Dockerfile` 的 digest。
3. 跑 `mcp/` 的完整測試，建兩個映像，用 `tests/` 把兩者一起跑整合測試。
4. 全過且有變動才發布兩個映像並推回 `main`，同時建 GitHub Release `nas-<commit>`：附補丁打包、上游版本、兩個映像 digest，當可還原的快照。

每次（含 PR）都跑 `patches/patches.sh check`：上游 tag 套上 `patches/` 必須和 `mcp/` 完全一致；上游同步成功後自動重產補丁並提交。

**補丁只能經 PR 加**（擁有者決定 MP-265-1）：改 `mcp/`、跑 `patches/patches.sh generate`、開 PR 讓 CI 檢查後合併；不在 NAS 容器上改檔，容器內的改動不會進映像，下次部署就消失。

手動強制發布：

```bash
gh workflow run sync.yml -R JacobZong/nas-ai-bridge -f force_publish=true
```

PR 與 push 只跑測試，不發布。

## 上游備份（不進正式鏈路）

正式鏈路一律用官方：`mcp/` 由官方 filesystem-mcp 原始碼加我們的補丁建置，converter `FROM ghcr.io/xberg-io/xberg:core@<digest>`。另外每天備份一份，只在官方下架時才用：

| 備份 | 來源 | 內容 |
|---|---|---|
| [JacobZong/filesystem-mcp](https://github.com/JacobZong/filesystem-mcp) | j0hanz/filesystem-mcp | 分支 `upstream-main`＋全部 tag（`main` 是 2026-10 以前我們的舊補丁歷史，不動） |
| [JacobZong/xberg](https://github.com/JacobZong/xberg) | xberg-io/xberg | 分支 `main`＋全部 tag |
| `ghcr.io/jacobzong/xberg-core:core-<digest 前 12 碼>`（`:core`＝最新一份） | converter 目前釘住的官方 Xberg core | 原樣複製（`imagetools create`，不重建），digest 與官方相同 |

由 `sync.yml` 的 `backup` job 在每天的 sync 之後執行；失敗不影響發布。fork 同步用 `.github/scripts/sync-fork.sh`：只快轉、不強推，上游刪掉的 tag 不跟著刪。它需要 repo secret `FORK_SYNC_TOKEN`（fine-grained token，只給這兩個 fork 的 Contents 讀寫）；沒設就跳過並留警告。

### 上游備份保護規則（擁有者決定 MP-262-1）

每次同步 fork 前，`.github/scripts/upstream-guard.sh` 拿「上游現在」和「fork 上次同步到的版本」比，任一條成立就停：

| # | 規則 | 判斷 |
|---|---|---|
| 1 | 只接 fast-forward | fork 分支必須是上游新 head 的祖先（compare 為 `ahead`／`identical`） |
| 2 | 歷史被改寫 | 同第 1 條；另外 filesystem-mcp 最新 release tag 必須是我們已合併 tag 的後代 |
| 3 | tag 被刪或被移動 | fork 有、上游沒有＝被刪；同名但指向不同物件＝被移動 |
| 4 | 一次縮水超過 30% | head 樹的檔案數或總位元組數少超過 30%（樹清單被截斷時也算） |
| 5 | LICENSE 被改或刪 | 最上層 `LICENSE*`／`COPYING*` 的 blob 不同或不見 |
| 6 | repo 下架、封存、轉私有 | API 回 404／451，或 `archived`、`disabled`、`private` |

觸發後：fork 的分支與 tag 不動、xberg-core 鏡像只加不刪；開一張 label `upstream-guard` 的 issue（寫哪個上游、哪條、數字、run 連結），那輪 workflow 失敗、GitHub 寄信。只要還有開著的 `upstream-guard` issue，之後每天的 fork 同步都跳過；擁有者確認後關掉 issue，下一輪才恢復。上游只是暫時連不上不算觸發（label `upstream-unreachable`），連續第 3 天才當第 6 條處理。

### 官方下架時如何切到備份

1. **Xberg 官方映像不見了**（converter 建不起來）：把 `converter/Dockerfile` 的 `FROM ghcr.io/xberg-io/xberg:core@<digest>` 改成 `FROM ghcr.io/jacobzong/xberg-core@<同一個 digest>`，開 PR 跑完測試再合併、`force_publish`。Xberg 不會再升級，自動流程讀不到官方新版時會略過這一步。
2. **Xberg 官方原始碼也不見了、又需要新版**：從 `JacobZong/xberg` 用上游的 `docker/Dockerfile.core` 自己建（大型 Rust 專案，GitHub runner 上約需 1.5–3 小時，尚未實測），推到 `ghcr.io/jacobzong/xberg-core` 後照第 1 步改 `FROM`。
3. **filesystem-mcp 官方 repo 不見了**：`mcp/` 已經有完整原始碼，照常能建置與發布；把 `sync.yml` 裡的 `j0hanz/filesystem-mcp` 換成 `JacobZong/filesystem-mcp`（release 改讀 tag），之後就只會停在備份的最後一版。`patches/patches.sh` 取不到官方 tag 時會自動改用 fork。
4. **備份本身**：官方下架或改寫歷史時，備份停在最後一次正常同步的版本，不會被清掉。

### 從備份還原成某次發佈的狀態（例如改到自己部署的專案）

以 Release `nas-<commit>` 為準（每次發佈一個；Release 內文列出上游版本與 digest）：

1. **原始碼**：fork `JacobZong/filesystem-mcp` 的 tag（Release 上寫的版本，目前 `v2.23.0`）＋ 該 Release 附的 `patches-nas-<commit>.tar.gz`。
   ```bash
   git clone https://github.com/JacobZong/nas-ai-bridge.git && cd nas-ai-bridge
   git checkout nas-<commit>   # 或解開 Release 附的 tar.gz 覆蓋 patches/ 與 upstream/
   patches/patches.sh rebuild /tmp/filesystem-mcp https://github.com/JacobZong/filesystem-mcp.git
   ```
   `/tmp/filesystem-mcp` 就是當次的 `mcp/`（上游 tag ＋ 8 個補丁，依 `patches/series` 套用）。
2. **converter**：`FROM ghcr.io/jacobzong/xberg-core@<Release 上的 Xberg digest>`，其餘照 `converter/Dockerfile`（含 `ENV XBERG_ALLOW_UNAUTHENTICATED=true`）。
3. **不重建、直接用映像**：compose 改成 Release 上的兩個 `:nas-<commit>`（或它們的 digest）。
4. 驗證：`docker build` 兩個映像後跑 `tests/integration.py`，部署後跑 `nas_mcp_check.py --e2e`。

PR #3 演練過第 1 步：在暫存目錄從 fork 的 `v2.23.0` 套 8 個補丁，結果和 `mcp/` 逐檔一致（295 個檔，`diff -r` 無差異）。

## 部署

NAS Docker → 專案 `filesystem-mcp` → 重新部署並勾「拉取最新映像」。部署後跑
`nas_mcp_check.py --e2e`（在 `nas-mcp-remote-access` Skill 內）。

## frpc（刻意不做成映像）

frpc 是整條連線的入口：它一斷，WebDAV 與 MCP 同時斷，而且只能在家中區網修。所以它在 NAS 上是獨立專案 `docker/frpc/`
（alpine:3.20 ＋ 官方 frp **0.57.0** 執行檔），不跟 MCP 一起更新或重新部署；本 repo 只保存它的設定範本 `deploy/nas/frpc/frpc.toml`。
frpc 要和 Vultr 的 frps（同為 0.57.0）配對升級，兩邊在同一次維護裡一起換。

## 授權

本 repo 自己的檔案以 MIT 授權；`mcp/` 保留上游的 `LICENSE`。上游清單見 `NOTICE`。
