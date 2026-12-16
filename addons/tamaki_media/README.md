# Tamaki Media（阶段 1 媒体 helper）

独立进程的视频解码 helper（`tamaki_media`）+ Godot 4.7 GDExtension consumer（`TamakiMedia`）。
对应 `docs/analysis/rendering-architecture-rfc.md` 阶段 1 / §3.5：解码和硬件加速移到子进程，
崩溃/驱动问题不拖垮编辑器；不可用或失败时自动回退到现有的 gdffmpeg / 转码路径。

## 文件

- `src/tamaki_media_client.h/.cpp`：GDExtension 类 `TamakiMedia`（RefCounted）。
- `src/media_ring.h`：helper 与 consumer 共用的共享内存 ABI。
- `src/register_types.cpp`：GDExtension 注册入口。
- `tamaki_media.gdextension`：声明 Linux/Windows debug+release 库。
- `bin/libtamaki_media.*`：编译好的 GDExtension 四库。
- `bin/linux64/tamaki_media` + 同目录 `libav*.so.60` / `libsw*.so.*`：Linux helper 和
  最小 FFmpeg 6.1 运行时（LGPL，见 `FFMPEG-NOTICE.txt`、`COPYING.LGPLv2.1`）。
- `bin/win64/tamaki_media.exe` + 同目录 FFmpeg DLL：Windows 交叉编译产物（未实机运行验证）。
- `tools/tamaki_media/tamaki_media.cpp`：helper 本体。
- `tools/tamaki_media/build_ffmpeg.sh` / `build_linux.sh` / `build_windows.sh`：构建脚本。

## 为什么单独带一套最小 FFmpeg 运行时

仓库原有的 `addons/ffmpeg/{linux64,win64}` 是 EIRTeam FFmpeg-Builds（2023-07-24），
其 configure 参数包含 `--disable-hwaccels`，`avcodec_get_hw_config()` 对 H.264 等返回空，
且 Linux libavutil 的 VAAPI device_create 没有可用的显示后端；实测 `av_hwdevice_ctx_create`
/ `avcodec_open2` 无法创建 VAAPI/D3D11VA 解码器。因此 helper 自带一套只开启所需
demuxer/decoder/hwaccel 的最小 FFmpeg 6.1 动态库（Linux 启用 VAAPI，Windows 启用
D3D11VA），放在 helper 同目录；原 `addons/ffmpeg` 仍保留为 gdffmpeg 回退路径。

Linux 上 libavcodec 动态依赖系统 `libva.so.2`，helper 另外通过 `dlopen` 使用
`libva-drm.so.2` 手动创建 VADisplay（因为自带 FFmpeg 的默认 VAAPI display 工厂不可用）。
系统没有 libva 时 helper 启动失败，consumer 会自动回退 gdffmpeg/转码路径。

## Helper 协议

控制通道：stdin/stdout，UTF-8 行文本；日志走 stderr（`[tamaki_media] ...`）。

stdin 命令：

| 命令 | 说明 |
|---|---|
| `open <path>` | 打开本地视频；可重复，重新打开会先关闭旧流 |
| `play` / `pause` | 暂停/恢复，暂停时冻结播放时钟 |
| `seek <ms>` | 精确 seek（毫秒），递增 generation 并 flush 解码器；取首个 PTS >= 目标的帧（与 gdffmpeg seek 对齐） |
| `rate <float>` | 播放倍率 0.1–4.0 |
| `loop <0\|1>` | EOF 后回到 0 循环；默认关闭 |
| `quit` | 退出并释放 |

stdout：

- 成功打开：`READY width=.. height=.. stride=.. slots=4 shm=<name> hw=<vaapi|d3d11va|software> duration_ms=.. data_offset=..`
- 失败：`ERROR <message>`（打开失败或运行期解码错误）

启动参数：`--software` 强制软件解码；环境变量 `TAMAKI_MEDIA_SOFTWARE=1` 等价。
硬件初始化、解码首帧或像素格式失败时自动回退软件并输出
`hwaccel vaapi unavailable (...); fallback=software`。

## 共享内存帧环

- helper 打开视频后创建 POSIX shm（Linux `/tamaki_media_<pid>_<n>`）或命名 mapping（Windows
  `Local\tamaki_media_<pid>_<n>`），把名字写在 READY 行。
- 头部 `TmedRingHeader`（`media_ring.h`）：magic/version/width/height/slot_count/slot_stride/
  data_offset/pixel_format/generation/flags/latest_seq/latest_slot/latest_pts_ms/
  duration_ms/position_ms；之后是 4 个 64 字节对齐的 RGBA8 槽。
- 写指针：seq 递增、槽轮转；每槽 `state=WRITING -> copy -> seq/pts/generation -> state=READY`，
  最后原子发布 `latest_slot/latest_seq`。consumer 读时用 acquire/release（`__atomic_*`）并在
  memcpy 前后校验 `state/seq`，避免撕裂；不维护无界队列，慢消费只跳帧。
- 解码线程按单调时钟步进（pacing），seek/loop 换 generation 丢弃旧帧；EOF 置标志等待 seek。
- helper 崩溃/被杀时 consumer 会尝试重启并重放 open/rate/loop/暂停状态/最后位置（最多 2 次，
  0.5 秒节流），失败则报错让 Preview3D 回退；`cleanup` 时 consumer 主动 unlink Linux shm，
  避免崩溃残留 `/dev/shm/tamaki_media_*`。

## GDExtension API（`TamakiMedia`）

```gdscript
var m := ClassDB.instantiate("TamakiMedia") as Object
if m.call("open", absolute_path, false):   # false = 允许硬件；true = 强制软件
    m.call("play")
    m.call("set_rate", 1.0)
    m.call("seek_ms", 10000)
    var img: Image = m.call("poll_frame")  # 有新帧返回 RGBA8 Image，否则 null
    m.call("pause")
    m.call("stop")
```

方法：`open(path, force_software=false)`、`stop()`、`play()`、`pause()`、`seek_ms(ms)`、
`set_rate(rate)`、`set_loop(loop)`、`poll_frame()`、`is_alive()`、`is_ready()`、`is_hw()`、
`has_error()`、`is_eof()`、`is_paused()`、`get_error()`、`get_helper_path()`、
`get_width()/get_height()/get_seq()/get_generation()/get_pts_ms()/get_position_ms()/get_duration_ms()`。

Helper 可执行路径查找顺序：`TAMAKI_MEDIA_HELPER` 环境变量 →
`res://addons/tamaki_media/bin/<platform>/tamaki_media(.exe)`（编辑器内可用）→
Godot 可执行文件旁的 `addons/tamaki_media/bin/<platform>/...` 或同级 `tamaki_media(.exe)` →
当前目录 `addons/tamaki_media/bin/<platform>/...`。导出包若把 helper 排除在 PCK 外，
需要把 helper 和运行时库放到上述可执行文件旁路径，或设置 `TAMAKI_MEDIA_HELPER`。

## Preview3D 集成与回退

- `charter/preview_3d.gd` 在解析视频路径后先尝试 `TamakiMedia`；成功时把共享内存帧更新到
  一个 `ImageTexture`，由 `VideoHelper`（`TextureRect`，与旧 `VideoStreamPlayer` 同一层使用
  相同的 cover 几何/透明度/明暗/暂停/倍率/seek 冷却/漂移语义）。`video_path` 为
  `res://`/`user://` 时在传给 helper 前 globalize 成绝对路径。
- 以下情况自动按原顺序回退（gdffmpeg → 转码缓存/后台转码）：
  - 平台/扩展缺失或 `MediaIO.media_helper_available()` 为 false；
  - `ClassDB.instantiate("TamakiMedia")` 失败 / helper 打开超时或报错；
  - 运行期解码错误或 helper 死亡且重启失败。
- 调试/验证开关：命令行 `-- --no-media-helper` 或环境变量 `TAMAKI_MEDIA_DISABLE=1` 禁用
  helper，走旧路径；`TAMAKI_MEDIA_SOFTWARE=1` 强制 helper 软件解码（验证回退）。
- 编辑/撤销/切谱不重建未变视频路径；`set_suspended(true)`、`_exit_tree()`、清空路径、
  切故事板缓存都会 `stop()` helper 并释放共享内存/纹理，行为与现有生命周期一致。

## 像素一致性

helper 的 RGBA 转换逐位复刻旧 gdffmpeg 的 `YUVGPUConverter` compute shader
（BT.601 全范围系数、最近邻 2×2 色度、`rgba8` 四舍五入）：

```
y = Y/255; u = U/255 - 0.5; v = V/255 - 0.5
r = y + 1.403*v; g = y - 0.344*u - 0.714*v; b = y + 1.770*u
```

实测（`chart.tmc` 的 1280×720 H.264 BGA，PTS=11708ms 与 11750ms 的固定帧）helper 输出与
gdffmpeg 帧逐像素比较 max=0 / 不同像素=0；Preview3D 固定帧（目标 11720ms、`speed_scale=0.1`
播放、视口 1280×720）helper 与 `--no-media-helper` 截图逐像素 diff max=0 / 0 像素不同。
注意旧路径在 `playing=false` 且尚未渲染过首帧时暂停 seek 可能不刷新画面，而 helper 会立即
显示目标帧；两者在正常播放/固定帧同 PTS 下像素一致。

## 构建

前置：`tools/tamaki_media/build_ffmpeg.sh` 先构建并复制最小 FFmpeg 6.1 运行时到
`addons/tamaki_media/bin/{linux64,win64}`（需要 Docker；可用 `UBUNTU_IMAGE`/`WIN_IMAGE`
指定镜像，例如本地镜像 `docker.1ms.run/library/ubuntu:22.04`）。

```bash
# 1) FFmpeg 6.1 最小运行时（Linux VAAPI + Windows D3D11VA）
bash tools/tamaki_media/build_ffmpeg.sh

# 2) helper
bash tools/tamaki_media/build_linux.sh
bash tools/tamaki_media/build_windows.sh

# 3) GDExtension（godot-cpp 4.7；本地可把 godot-cpp 软链到 addons/tamaki_media/godot-cpp，不提交）
ln -sfn ../tamaki_hitmix/godot-cpp addons/tamaki_media/godot-cpp
scons -C addons/tamaki_media platform=linux target=template_debug arch=x86_64 -j8
scons -C addons/tamaki_media platform=linux target=template_release arch=x86_64 -j8
```

Windows 四库交叉编译（`node:22-bookworm-slim` + MinGW-w64 posix）：

```bash
docker run --rm --network host -v "$PWD":/work -w /work node:22-bookworm-slim bash -lc '
  apt-get update -qq && apt-get install -y -qq python3 scons g++-mingw-w64-x86-64-posix &&
  update-alternatives --set x86_64-w64-mingw32-g++ /usr/bin/x86_64-w64-mingw32-g++-posix &&
  scons -C addons/tamaki_media platform=windows target=template_release arch=x86_64 use_mingw=yes -j8 &&
  scons -C addons/tamaki_media platform=windows target=template_debug arch=x86_64 use_mingw=yes -j8'
```

如果容器访问外网需要代理，给 `docker run` 加 `-e http_proxy=... -e https_proxy=...` 并重复
`apt-get update` 重试；Docker 以 root 写回文件后记得在容器内 `chown -R <uid>:<gid>`。

## 已知边界 / 未做

- Windows 仅完成交叉编译与二进制依赖检查（helper 静态链接 MinGW 运行时，只导入
  `avcodec-60.dll/avformat-60.dll/avutil-58.dll/swscale-7.dll` 和系统 DLL），**未在 Windows 实机运行**；
  唯一解码验证在 Linux VAAPI/软件路径。
- Linux helper 链接 Ubuntu 22.04 构建的最小 FFmpeg，要求系统 glibc ≥ 2.34；VAAPI 需要
  系统 `libva.so.2` / `libva-drm.so.2` 和驱动（无 libva 时 helper 起不来会自动回退旧路径）。
- 阶段 1 只输出 RGBA8 到共享内存并由 consumer 主线程上传 `ImageTexture`（RFC 的兼容回退方案）；
  共享 GPU 表面零拷贝、YUV 平面着色器上传留给阶段 3。
- 只做视频解码，不混音轨；helper 每帧做一次 CPU YUV→RGBA 与一次共享内存拷贝，1080p/4K
  高刷新率下仍有主线程上传成本。
- 导出 PCK 中的 helper 路径：编辑器内 `res://` 解析可用；导出应用需要把 helper + 运行时库
  放到可执行文件旁（或 `TAMAKI_MEDIA_HELPER`），本阶段未改 `export_presets.cfg`。
- helper 的输出文件目前只支持本地 `file` 协议（无网络协议），路径编码按 UTF-8 传给 FFmpeg。
