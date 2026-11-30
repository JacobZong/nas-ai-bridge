# patches/：我們對 filesystem-mcp 的補丁

`mcp/` ＝ 上游 filesystem-mcp 的 tag（`upstream/filesystem-mcp.version`，目前 **v2.23.0**）＋ 下面 8 個補丁。
補丁由 `patches/patches.sh generate` 從「上游 tag 的樹 → 已 commit 的 `mcp/`」的差異產生，依 `series` 的順序套用；每個檔案只屬於一個補丁。

| 補丁 | 做什麼 | 碰哪些檔（相對 `mcp/`） |
|---|---|---|
| `0001-runtime-helpers` | 其他補丁共用的底層：Dockerfile 裝 poppler、djvulibre、ffmpeg、antiword、mobi，建 `/index`；`runBinary()` 不經 shell 跑外部程式；工具定義加 `timeoutMs`；knip 忽略 `pdftoppm`、`ffmpeg` | `Dockerfile` `knip.json` `src/core/exec.ts` `src/tools/define.ts` |
| `0002-read-pdf-pages` | `read_pdf_pages`：PDF／DjVu 指定頁轉成 PNG，附文字層 | `src/tools/read-pdf-pages.ts` `__tests__/read-pdf-pages.test.ts` |
| `0003-read-document` | `read_document`：電子書、Office、壓縮檔、郵件等轉成 Markdown，分頁回傳（經 converter 的 Xberg；DOC 用 antiword、AZW3／MOBI 用 mobi） | `src/tools/read-document.ts` `__tests__/read-documents.test.ts` |
| `0004-read-video-frames` | `read_video_frames`：影片取等距關鍵畫面、長度與串流資訊、第一條內嵌字幕 | `src/tools/read-video-frames.ts` |
| `0005-locate` | `locate`：檔名索引（每晚重建、存在 `FS_INDEX_DIR`），一次查全部根目錄 | `src/core/file-index.ts` `src/tools/locate.ts` `__tests__/file-index-persist.test.ts` |
| `0006-write-binary` | `write_binary`：從 base64 寫入二進位檔，可分段 append、最後驗 sha256 | `src/tools/write-binary.ts` `__tests__/write-binary.test.ts` |
| `0007-read-auto-routing` | `read` 遇到 PDF、文件、影片時自動改用上面對應的工具 | `src/tools/read-route.ts` `src/tools/read.ts` `__tests__/read-route-locate.test.ts` |
| `0008-register-tools` | 把新工具註冊進伺服器，更新工具數、長度上限、契約快照與 mcpb manifest | `src/tools/index.ts` `__tests__/tools.test.ts` `__tests__/contract.test.ts.snapshot` `mcpb/manifest.json` |

補丁只能經 PR 加（擁有者決定 MP-265-1）：不在 NAS 容器上改檔。

## 指令

```bash
patches/patches.sh check                    # 補丁是最新的，且「上游 tag＋補丁」和 mcp/ 完全一致（CI 每次都跑）
patches/patches.sh generate                 # 改了 mcp/ 並 commit 後，重產補丁
patches/patches.sh rebuild <目錄> [repo-url] # 在 <目錄> 從上游 tag 重建出 mcp/
```

- 上游 tag 先從官方 `j0hanz/filesystem-mcp` 取，取不到就改用我們的 fork `JacobZong/filesystem-mcp`；也可以用第二個參數或 `UPSTREAM_URL` 指定。
- 在 `mcp/` 改了新檔案，要先把檔名加進 `series` 的某一行（或新增一行），否則 `generate` 會失敗並列出漏掉的檔。
- 上游同步成功時，`sync.yml` 會自動跑 `generate` 並把新補丁 commit 回 `main`。

## 快照

每次發佈另建 GitHub Release `nas-<commit>`，附上這個資料夾的打包（`patches-nas-<commit>.tar.gz`）、上游版本和兩個映像的 digest。還原步驟見根目錄 README「官方下架時如何切到備份」。
