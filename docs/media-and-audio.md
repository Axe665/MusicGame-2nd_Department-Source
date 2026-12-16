# 媒体与音频

## 支持的格式

| 类型 | 直接支持 | 自动转码（需要 ffmpeg） |
|---|---|---|
| 音频 | WAV / OGG / MP3 | FLAC / M4A / AAC / OPUS / WebM / MP4 |
| 视频 | Ogg Theora（`.ogv`），以及经 gdffmpeg 直接解码的 MP4 / M4V / WebM / MOV / MKV / AVI | 缺少解码库时，兜底转为 OGG Theora |

### 音频

- 转码结果缓存在 `user://media/`，按「源路径 + 文件 mtime + 文件大小」的哈希命名；替换同一路径的源文件后会自动重新转码。谱面保存的仍然是原始路径，便于重新链接。
- FLAC 经 ffmpeg 解码后缓存。
- 超过 64MB 的 WAV 在试玩/播放准备阶段转成 OGG Vorbis（READY 层显示加载动画），避免整段 PCM 常驻内存：10 分钟 48kHz 立体声 16-bit 约 110MB。谱面里的路径不变，编辑与导出仍用原始 WAV。
- 应用自动识别结果的条件：BPM 检测成功、offset 在一拍范围以内，并且播放流的时长和解码后音频的时长一致。

### 视频（BGA）

- 视频用作环后面的背景层，默认 35% 不透明度，再乘以全局的「背景明暗」。`videoOffset` 独立于音频的 offset。
- 导入入口：「文件 → 导入视频…」，或检查器里的「视图/设置 → 视频 → 选择视频…」。导入时显示百分比进度，谱面仍然保存原始路径。
- 检测到 BGA 时，不再叠加谱面的静态背景图。
- 视频只在出现漂移时 seek，并加了 600ms 冷却（对照 RhyDive：防止一次追赶/拖播放头时每帧反复 seek）。
- 改谱面编辑/撤销/切谱时，解析后的视频路径没变就不重建流；进入故事板编辑器、试玩、退出预览时显式 stop + 释放流；视频纹理尺寸缓存，不再每帧查 `get_video_texture()`。
- Godot 4.7 的 `VideoStreamPlayer` 会因 `Texture2DRD` 在渲染线程换 RID 而调用 `queue_redraw()/update_minimum_size()` 并报调用线程错误；Preview3D 在主线程断开内部 `texture.changed` 回调，自己每帧提交一次重绘，视频内容仍按同一 RID 原地更新。

**原生媒体 helper（阶段 1，默认路径）**

`addons/tamaki_media` 提供独立进程 `tamaki_media` 和 GDExtension `TamakiMedia`：helper 用自带的
最小 FFmpeg 6.1 运行时解码（Linux 优先 VAAPI，Windows 优先 D3D11VA；初始化、首帧或像素格式
失败自动回退软件 libav 并写日志），把 RGBA8 帧写进 4 槽共享内存环，control 走 stdin/stdout
（open/play/pause/seek/rate/loop/quit，记录 `generation/seq/PTS`）。Preview3D 默认用 helper 输出
到 `TextureRect`（保留 `video_path/video_offset_ms/video_opacity`、背景明暗、cover、暂停、
倍率、漂移 seek 冷却、隐藏释放与编辑不重建路径等全部语义），helper 不可用/启动失败/运行期
错误时自动回退下面的 gdffmpeg 直接解码 → 转码缓存/后台转码路径。

- 为什么自带 FFmpeg 运行时：`addons/ffmpeg` 里的 EIRTeam 构建带 `--disable-hwaccels`，不能
  创建 VAAPI/D3D11VA 解码器；`addons/tamaki_media/bin/{linux64,win64}` 放了一套只启用视频
  demuxer/decoder + hwaccel 的 LGPL FFmpeg 6.1 动态库（说明与许可见 `addons/tamaki_media/FFMPEG-NOTICE.txt`）。
- 像素：helper 的 YUV→RGBA 逐位复刻旧 gdffmpeg 的 `YUVGPUConverter` shader，固定帧对照
  max/不同像素均为 0。
- 开关：`-- --no-media-helper` 或 `TAMAKI_MEDIA_DISABLE=1` 禁用 helper 走旧路径调试；
  `TAMAKI_MEDIA_SOFTWARE=1` 强制 helper 软件解码；`TAMAKI_MEDIA_HELPER` 可指定 helper 路径。
  协议、构建命令和限制（Windows 仅交叉编译、阶段 1 仍经 CPU/共享内存上传等）见
  [`addons/tamaki_media/README.md`](../addons/tamaki_media/README.md)。

**直接解码（helper 回退路径）**

`addons/ffmpeg` 里带有 [EIRTeam.FFmpeg](https://github.com/EIRTeam/EIRTeam.FFmpeg)（MIT 许可，GDExtension + libav）。仓库里已经提交了 Windows 和 Linux x86_64 的库以及 FFmpeg 运行时，克隆下来就能用；它现在主要作为 helper 不可用或回退时的保底解码路径。

- 二进制已升级到上游 master `c13d11db`（2026-11-20），包含 `1ae9054` 的 GPU 转换器渲染线程生命周期修复：上游旧的 `autobuild-2026-10-07` 在 `thread_model=2` 下每次重建视频流都会泄漏显存并报 `texture_clear/free_rid ... render thread`；现在 `YUVGPUConverter` 的 RD 创建/释放都留在渲染线程，重建/关闭不再泄漏。Linux 与 Windows 的 debug/release 四个库均已重编（Windows 为 MinGW 交叉编译，未做实机运行）。
- `.ogv` 仍然使用引擎自带的 Theora 解码。
- mp4、webm、mov、mkv、avi 直接交给 gdffmpeg 解码，所以**导入带 BGA 的谱面不会卡住，也不会产生转码缓存**。

**兜底转码**

如果当前平台没有对应的二进制（macOS、Android、arm64），或者解码库加载失败，会自动退回 ffmpeg 后台转码：540p、30fps，显示进度，结果写到 `user://media`。这时 `.ogv` 以外的格式仍然可以播放。

要补充平台支持，把上游 release 里对应平台的目录放进 `addons/ffmpeg/`，再在 `ffmpeg.gdextension` 的 `[libraries]` 和 `[dependencies]` 里各加一行。

「设置 → 转码 / 变速缓存」可以查看缓存占用并一键清理。

## 内置 ffmpeg

`tools/ffmpeg/<平台>/ffmpeg.gz` 随仓库附带一份 GPL 构建（来自 BtbN/FFmpeg-Builds）。第一次用到时解压到 `user://tools/ffmpeg-<版本>/`（Linux 上会 `chmod +x`），之后复用。

查找顺序：

1. 设置里手动指定的路径
2. 内置包
3. `PATH` 里的 `ffmpeg`

BPM 检测、FLAC 转码、变速不变调和视频封装都走同一个入口 `MediaIO.exe()`，不要求系统另外安装 ffmpeg。

许可和再分发说明见 `tools/ffmpeg/README.txt`。

## BPM 自动检测

### 使用

- 导入歌曲或新建谱面时自动识别基准 BPM 和首拍 offset。结果用弹窗给出，可以用倍数按钮处理半速或倍速，手动修改后点「应用」或「只取 BPM」。
- 分析在后台线程运行，不卡界面，结果按音频路径缓存。
- 识别需要拿到 PCM 数据：WAV 直接解析；其他格式（包括 mp3 和 ogg）用 ffmpeg 解成 11 kHz 单声道，缓存到 `user://analysis/`。导入弹窗里可以指定 ffmpeg 路径，存在 `user://editor.cfg`。

### 算法

三频带起始包络 → 自相关 → 梳状相位 → 拍点跟踪，最后用原始采样的攻击位置对齐。

### 倍数校正

导入窗口和新建窗口都有 **÷4 / ÷2 / ÷1.5 / 原值 / ×1.5 / ×2 / ×4** 按钮。

- 永远相对「检测值」计算，不会叠加；offset 保持同一个锚点。
- 1.5 是专门为「三拍被当成两拍」准备的，例如 150 → 100、238 → 158、196 → 131。
- 已经有谱面时，检测结果会自动吸附到谱面 BPM 的最近倍数（±4% 以内），所以「重新识别当前音频」不会把原来的 BPM 改坏。

### 准确度

用 68 张已有谱面实测（谱面 BPM 与官方 wiki 一致，并用 Oshama Scramble! 190、ENERGY SYNERGY MATRIX 160、PANDORA PARADOXXX 150 核对过）：

- **39 张**在原值 ±0.5 BPM 以内
- 加上倍数校正后，**63 张**能凑回原值

识别结果只是初始值，半速/倍速和弱起前奏仍然需要人工确认。

## 打击音效

编辑器播放和 F5 试玩共用 `charter/hit_sfx.gd` 里的 `HitSfx` 音效池：每种音色独立 6 路播放器（`PLAYERS_PER_KIND`），加轻微的随机音高；密集连打时开头音不会抢掉还在响的尾音。音效文件都在 `audio/sfx/`。

编辑器和试玩都会优先加载 `addons/tamaki_hitmix` 的原生打击音层（GDExtension，不依赖 BASS）：采样在后台解成 48k 单声道 PCM，`_mix()` 按采样帧混音，每音色 6 声部、全局 32 声部（满则顶掉最老的一声）。变调/重采样走分数位置线性插值（bell 的随机音高等不再有最近邻混叠）；叠加超过 0.9 才进 tanh 软限幅，正常音量下保持线性。AUTO 会提前 1 秒用 `push_hit_at` 预排 don/bell/slide/tail；编辑器播放也在 transport 窗口内预排；回放把录制时写进回放文件的命中表整表提前预排（老回放没有命中表，仍在命中时按当前音频时间排队）；实时手打仍走即时 `push_hit`。原生层缺失、headless，或命令行加 `-- --no-native-hitmix` 时仍走上面的播放器池。构建方法与边界见 `addons/tamaki_hitmix/README.md`。

| 文件 | 用途 |
|---|---|
| `tap_don.ogg` | 普通 Tap / don、Hold 头部 |
| `hold_end.ogg` | Hold 完成（头尾都不再额外调整音高） |
| `path.wav` | Path 头部、滑动型 Trace 的起点 |
| `path_tail.wav` | Path 终点 |
| `trace.wav` | Trace 完成；编辑器预听时在起点触发 |
| `anchor.wav` | Anchor 命中 |
| `bell.ogg` | 金键命中 |
| `slide.wav` | 星星开始沿轨迹移动（`beat + wait`）时的「起划」提示音 |

- Hold、Path 和 Anchor 使用分层音色（合成的 WAV，由瞬态、音体和短尾组成）。
- 打击音是 Freesound 上的 CC0 素材（Wood block hit / wood block / ShiningRinging / Fast swipe / Thin bell ding），来源和授权见 [`audio/sfx/ATTRIBUTION.md`](../audio/sfx/ATTRIBUTION.md)。

### 音量与静音

- `HitSfx.KIND_DB` 控制各类音效的音量（dB）；打击音只有默认音色，不再提供清脆 / 低沉变调。
- 编辑器运输条的「音效」滑杆控制共用的 SFX 总线；「打击音」复选框只控制编辑器预听。
- 外观设置里的「静音打击音效」复选框同时影响编辑器和试玩，取消勾选即可恢复。
- 音量滑杆目前是会话级的，不写入谱面或配置文件，重启后回到 100%。

### 替换音效

1. 准备 WAV（建议 44.1 kHz、16 位 PCM）或 OGG Vorbis 文件。短音效建议去掉开头的静音。
2. 用同名文件覆盖 `audio/sfx/` 里对应的文件。
3. 回到 Godot，等待重新导入，然后重新运行游戏。

注意：

- 保留 `.import` 文件，它记录了导入设置。
- 不要修改 `.godot/imported/` 里的缓存。
- 如果使用新的文件名或格式，要同步修改 `HitSfx.PATHS` 里对应的路径。

### 自定义音效（编辑器内选择）

**编辑 → 设置… → 音频** 里可以给**音符开头**和 **Path 启动音**分别选一个自定义音效（「开头音效 → 选择…」「Path 启动音 → 选择…」）。前者替换 tap / Hold 头 / Path 头（`HitSfx.HEAD_KINDS = don, path`）的采样，尾音、锚点、起划提示音和铃音不变，并且统一使用 `HitSfx.VOLUME_DB` 这一个音量基准；后者只替换星星可以开始划时的那一声提示音（`slide`），响度仍按 `KIND_DB["slide"]` 的 0 dB，不受开头音效的音量基准影响。编辑器预览的运输条播放和试玩都会在 `beat + wait` 触发这一声（`Note.slide_start_beat()`），关闭轨迹的 Path 等同 Tap，不触发。

两份文件都会复制到 `user://sfx/`（Path 启动音的副本带 `path-` 前缀，和开头音效互不覆盖；Windows 默认 `%APPDATA%\Godot\app_userdata\Tamaki₃ 制谱器\sfx`），所以源文件删掉也不影响；换文件时上一份副本自动清理，「恢复默认」删掉副本并回到内置音。支持 wav / ogg / mp3 / flac，导出视频时也从同一份文件混音，不需要额外改 `HitSfx.PATHS`。

音符开头音效和 Path 启动音都带「截停」（和 Majdata 的 `restart` 一样）：新的同类提示音会立刻停掉上一声，连打不会叠成一片；同一帧的合键（间隔 ≤ `HitSfx.HIT_CUT_GRACE_MS` = 8 ms）例外，双押两个音都会响，同一帧起划的多个 Path 也都会响。尾音、锚点和铃音不参与截停。导出视频的混音按同样规则截断。

音效回归测试：`godot --headless --path . --script res://tests/sfx_playback.gd`。覆盖各音效的总线输出、舞萌导入谱和自制谱的编辑器/试玩触发、卡帧后补发、跳转不补播和试玩静音切换，以及自定义开头音效 / Path 启动音的复制、替换、音量基准、恢复默认，和开头音效与 Path 启动音的截停规则；不验证扬声器或耳机的实际输出。

## 音频延迟

- 项目设置为 `audio/driver/output_latency=3`、`mix_rate=48000`。在 PC 上实测，缓冲设置直接决定总延迟：`output_latency` 为 10 时约 39ms，为 3 时约 12ms；但系统音频服务器有自己的下限（本机 PipeWire 实测：请求 1ms 和 3ms 都是约 13.6ms）。
- 「设置 → 音频 → 实测延迟」显示驱动真正报告的延迟，也就是试玩时钟扣掉的值。系统把缓冲抬高时，这里能看到真实数字。
- 「设置 → 音频 → 音频缓冲」按**采样数**（device period）选：64 / 128 / 256 / 512 / 1024 / 2048 帧。引擎只收 `audio/driver/output_latency`（毫秒，1–40），所以这里按当前 `mix_rate` 换算后写进 `override.cfg`，重启生效。下拉项和下方读数显示换算后的毫秒，以及按后端倍数估算的实际队列（PulseAudio 4×、ALSA 2×、WASAPI 1×），例如 `period 512 帧 (10.7ms) · 队列 ≈ 4× = 2048 帧 (42.7ms) · mix_rate 48000Hz`。默认 3ms 对应 128 帧 @48k。出现爆音或咔哒声就调到 512 帧（约旧设置里的 10ms）以上。旧配置里只有毫秒值也能直接读：按引擎的 `closest_power_of_2` 规则换算成最近的采样数显示，原来的毫秒值保留不动，直到用户重新选择。
- 这个缓冲和「手动延迟」/校准是两个东西：缓冲是设备队列，改了要重启；「手动延迟」是给试玩时钟的输出延迟补偿，校准则写判定偏移，两者都不用重启，也不改缓冲。
- 「输出设备」即时切换并记住名字，下次启动恢复；运行中每 1.5 秒检查一次，设备被拔掉时自动退回系统默认，重新插回后自动切回保存的设备。ALSA 后端在设备拔出时可能直接退出音频线程，自动恢复不保证，需要重启应用。
- Linux 的「音频后端」可以选 PulseAudio（PipeWire 兼容层）或 ALSA，同样写进 `override.cfg`，重启生效。Windows / macOS 不需要这一项。
- 驱动不报延迟时（ALSA 会报 0），试玩时钟按请求缓冲补偿，避免音符比声音早到。
- 判定偏移和输出延迟的校准见 [试玩与判定](playtest.md#偏移与校准)。
- 现有 BGM/打击音双播放器、双时钟的问题与重做方案见 [音频后端重做方案](audio-backend.md)。
