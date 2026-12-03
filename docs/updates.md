# 自动更新

编辑器检查 GitHub Releases 上的最新版本，把对应的 zip 下载、校验、解压到 `user://update/`，
点「重启完成更新」时替换安装目录里的文件并重新启动。

只有**导出的成品**会真的更新。在 Godot 里跑源码、或者在 macOS 上运行，都只显示提示。

## 怎么用

| 入口 | 行为 |
|---|---|
| 「文件 → 检查更新…」 | 立刻查一次，弹出结果窗口 |
| 「编辑 → 设置… → 更新」 | 打开/关闭「启动时检查更新」，也能立即检查 |

- 开关默认**关**。打开后每次启动等约 3 秒静默查一次，24 小时内不重复查。
- 查不到、网络不通、GitHub 限流都不会打断使用，只在更新窗口里显示原因。

## 版本号

显示版本一直是 `0.1beta`（窗口标题、设置页），自动更新比较的是 **构建号**：

- `core/version.gd` 里的 `NAME` 与 `BUILD`
- Release tag 写成 `v0.1-beta.<BUILD>`，例如 `v0.1-beta.3`
- 老 tag（`v0.1-beta`）按构建号 0 处理

每次发版把 `BUILD` 加一，tag 用 `AppVersion.next_tag()` 的值。

## 下载与校验

- 更新包按平台挑：资产名以 `-windows.zip` / `-linux.zip` 结尾。
- 如果同一个 Release 里带 `SHA256SUMS`，必须校验通过才会继续；没有就跳过校验。
  `SHA256SUMS` 的格式是每行 `<sha256>  <文件名>`。
- zip 会被剥掉公共的顶层目录再写到 `user://update/staged/`，路径里出现 `..`、绝对路径、盘符一律跳过。
- 解压失败或校验失败都不会动安装目录，旧版本照常可用。
- Godot 的 `HTTPRequest` 不自动读系统代理；更新器会读 `HTTPS_PROXY` / `HTTP_PROXY`（也接受项目设置 `network/http_proxy/host` 和 `port`）。没套代理时直连 GitHub 可能只有几十 KB/s，看起来像进度卡住。SOCKS 代理和需要账号密码的代理不支持。

## 替换与重启

点「重启完成更新」时：

1. 把正在运行的可执行文件改名成 `<名字>.old`（Windows 不允许覆盖运行中的 exe，但允许改名）。
2. 把 `user://update/staged/` 里的文件复制进安装目录，Linux 上补 `chmod +x`。
3. 启动新版本并退出当前进程。复制失败则把 `.old` 改回去。

`.old` 文件留着不删：新版本启动不了时，把它改回原名就能回到旧版本。

## 发布清单

```bash
# 1. 改 core/version.gd 的 BUILD
# 2. 用仓库里的 export_presets.cfg 导出两个平台
godot --headless --path . --export-release "Linux" release/Tamaki3-ChartEditor-0.1beta-linux/Tamaki3-ChartEditor-0.1beta.x86_64
godot --headless --path . --export-release "Windows" release/Tamaki3-ChartEditor-0.1beta-windows/Tamaki3-ChartEditor-0.1beta.exe
# 3. 压成两个 zip，并生成校验清单（文件名必须和资产一致）
(cd release && zip -qr Tamaki3-ChartEditor-0.1beta-linux.zip Tamaki3-ChartEditor-0.1beta-linux)
(cd release && zip -qr Tamaki3-ChartEditor-0.1beta-windows.zip Tamaki3-ChartEditor-0.1beta-windows)
(cd release && sha256sum *.zip > SHA256SUMS)
# 4. tag 用 next_tag()，把两个 zip 和 SHA256SUMS 一起传上去
gh release create v0.1-beta.3 --title "Tamaki₃ 制谱器 0.1beta" \
  release/Tamaki3-ChartEditor-0.1beta-linux.zip \
  release/Tamaki3-ChartEditor-0.1beta-windows.zip release/SHA256SUMS
```
