# 测试与性能

## 运行测试

`.godot/` 不进仓库，所以第一次运行测试前要先导入资源：

```bash
godot --headless --path . --import
```

CI（`.github/workflows/ci.yml`）在 PR 和 push 到 `main` 时运行下面这些套件，`tests` job 是合并的必需检查。CI 环境装了 ffmpeg，所以 atempo 和转码相关的用例也会真的运行；本地没有 ffmpeg 时，这些用例会被 `has_ffmpeg` 守卫跳过。

`tests/sfx_playback.gd` 在扩展存在时会额外验证原生打击音层（`addons/tamaki_hitmix`）：PCM bank 就绪、命中出峰值、分数位置线性插值（24k 源、step=0.5 时必须出现源采样之间的中间值）、50ms 两次命中相差 2400 ± 2 帧 @48k、同采样 6 声部同时命中的叠加峰值（4 路对照组），以及 `set_sample` 换采样后旧 bank 的回收（`get_live_bank_count`）；另外覆盖 AUTO 的 `sfx_sec_for`、事件表、`_play_hit` 抑制和 `_pump_sfx` 到 SFX 总线，倍速（1.5×/0.75×）下预排命中与音频播放头的采样对齐（±1 帧），以及回放的命中表预排（升序、不重复出声、seek 保留整表并重排游标、录制写入与新旧回放的读写）。扩展缺失时自动跳过并只跑 `AudioStreamPlayer` 回退。原生扩展必须和 Godot 4.7 一起构建，升级引擎 minor 后要重新编译。

同一套件也覆盖统一混音（`audio/engine=unified`，默认）：BGM 与打击音在同一个 `_mix()` 里、只递增一个采样计数器（帧差 Δ≡0）；同一份输入离线渲染两次字节一致（导出确定性）；44.1k 音乐在 48k 混音下不崩；无头下试玩与编辑器在设备切换后都能重锚并继续播放。命令行 `-- --audio-engine=legacy`、`-- --audio-export=legacy` 可临时回退到旧路径。

真实设备的手工基线（不进 CI，headless dummy 驱动数字没有意义）：

```bash
godot --path . --script res://tests/audio_baseline.gd -- --seconds=60
```

脚本跑 60 秒 AUTO 并写 `user://audio_debug.csv`（每帧一行），用于测 BGM/打击音播放头偏移、设备块周期与抖动、音频对墙钟漂移。指标定义和最近一次结果在 `docs/audio-backend.md` 5.6。

```bash
godot --headless --path . --script res://tests/test_runner.gd      # 主测试集
godot --headless --path . --script res://tests/path_judgement.gd   # Path 判定回归
godot --headless --path . --script res://tests/alpha_commands.gd   # 演出指令
godot --headless --path . --script res://tests/sfx_playback.gd     # 打击音效回归
godot --headless --path . res://tests/replay_integration.tscn      # 回放集成测试
```

## 覆盖范围

### `test_runner.gd`

**时间与网格**

- 120 BPM、变速和 offset 的时间换算与反解
- 新建谱面时 BPM 的三位小数、一位小数取整，以及 offset 的三位小数规范化
- 每拍小节线细分数的合法性（0、负数、小数、非数字），以及 N−1 条等分细线的偏移
- 竖线数量的合法性、21 条竖线的等分位置和最近竖线吸附
- 小节线细分的吸附目标随 N 变化（1/4、1/3、1/5）
- 画布默认吸附：拍轴常开、轨道开关控制角度、Shift 两轴全跳过；红区松手回吸（起点吸小节线、时长不变、弧宽不吸）；这些设置随谱面的 `editor` 字段存盘，旧谱回到默认值
- 分音表（标签、步长、吸附、回退），画布上下翻转的坐标映射与往返一致性

**音符**

- 音符镜像：±角度回绕、Bell 的角度、Path 头尾、平面坐标和视觉偏移
- 长度体系：普通 Tap / Hold 头 = 0.5 l，大小 Tap 的 0–1.5 l 范围和两位小数吸附，环心 1/6 l，Path 不受影响，JSON 只给大小 Tap 写 `sized` / `size`
- 音符修饰：`hs` / `sv` / `head_speed` / `spawn` / `bounce` 的夹取与往返，弹跳公式两端归位，A–E 触摸区到 33 路传感器的映射和镜像互换，旧谱面缺省字段
- 演出指令：32 条目录（判定线 1、文本 2、滤镜 29），默认参数与夹取，三段包络和 `KALEIDOSCOPE` 的有界开关语义，近义指令折叠（雪花噪点、碎裂 → 故障；高斯模糊、拖影 → 径向模糊），同名指令取最强，JSON 往返与未知指令丢弃
- 圆的 C(u)、最近点反解、五角星 Path 的表现层
- Path 擦除范围、擦除段不生成中段检查点，JSON 和工程 `set.json` 都保留这些数据

**边界**

- 固定飞行时长 `P(T)=C(u,T)`（多形状、多事件）
- 设计文档 §7.2 的 1 秒收缩算例：`R(t)=330−150t`，t=1 时为 180px
- BoundaryEvent 的 restore 回到快照，以及插值
- 批量边界采样与逐点求值一致（乱序分段、缺口、局部事件、变形与恢复）；拖动通知按帧合并、提交后校验、撤销/重做和环网格复用
- BoundaryFrame 跨帧复用的采样与原始求值一致，与光标最近点一致，同一时刻编辑后缓存失效
- 环线自交、非凸、变形过激被拒绝；BoundaryEvent 过渡采样检查

**校验与存档**

- JSON 保存 → 加载 → 保存字节稳定
- 示例谱全量校验
- 角度交集、红区差集、同刻可打性（红区覆盖唯一落脚点时拒绝）、Trace 距离

**导入导出**

- osu!std 落道：合成谱面里左、中、右、上、左上五个 circle 按 Sentakki 的流和大跳落到 5/1/1/6/4 道，所有角度都落在 Sentakki 的 45° 道上
- osu!std 导入：offset、BPM、circle、slider、spinner 跳过、连续环流角度、可变宽度、Slide Trace/Hold 分类、B/L/C/P 曲线采样、负拍平移
- osu!std 的 45° 流步长、Slide wait 阶段、同刻去重和尾判吸附
- `.osz` 多难度列表和指定难度导入
- Simai 导入：难度列表、offset、按钮角度、Hold/Slide 时长、同刻去重、重叠星星缩短/降 Tap、Touch 外圈排布
- 舞萌鼠标层：尾判吸附、轨迹压短、超过 45° 的快速折返压到 45°、A-B-A-B 交互段锁定（45° 仍超速时整段叠成一处）、45° 以内邻键来回（不少于 3 颗）收成叠键、压角后补一遍、Bell 与近旁 Tap/Hold 同角度、轨外音符删除、Hold 缩短
- `.tmc` / `.lbp` 谱面包的 manifest、难度列表和素材打包

**媒体与音频**

- FLAC 纳入可读取的音频格式（经 ffmpeg 解码缓存）
- 媒体格式识别和原生路径透传
- WAV 解码（立体声 16 位、重采样到 11 kHz）与音量、频率校验
- 128 BPM 和 87 BPM 合成点击轨的自动识别（BPM ±0.2、offset ±8 ms），以及静音拒绝
- 试玩打击音资源可以加载

### `path_judgement.gd`

快速经过、直接碰尾、弯折/回环/折返、等待段、输入中断、重叠轨迹、容差跳组、短滑条保护、AUTO、重开和轨迹消除。

### `sfx_playback.gd`

各类音效的总线输出；舞萌导入谱和自制谱在编辑器和试玩中的触发；卡帧后补发、跳转后不补播；试玩静音切换。同一部分也验证 300Hz 低通对 1kHz 正弦/方波的衰减、旁路与关断后逐字节回到干声、duck 包络无爆音、暂停恢复接缝无台阶。不验证扬声器或耳机的实际输出。

## 音频延迟与时钟基线（手工）

CI 没有真实声卡，也没有 loopback，所以音频的**端到端**延迟、抖动和音画偏移不能作为合并门禁；CI 只跑 `AudioEffectCapture` 的相对对齐和单元测试。完整方案见 [音频后端重做方案](audio-backend.md#5-测量方案)。

`AudioEffectCapture` 抓的是设备之前的混音缓冲（`tests/sfx_playback.gd:29-32`），不能证明扬声器/耳机听到的时间。它适合验证：

- BGM 与打击音的相对偏移（帧）；
- 统一混音后是否还有 underrun；
- seek 后旧预排是否残留。

端到端延迟必须用 loopback/录音测：

```bash
# Linux 数字 loopback（录应用输出到的 sink）
pactl list short sinks
parec --device=<sink>.monitor --format=float32le --rate=48000 --channels=2 \
  --raw > /tmp/opencode/audio_loopback.raw

# 物理 loopback（输出接输入，最接近真实听到的时间）
arecord -D hw:<card>,<device> -f FLOAT_LE -r 48000 -c 2 -t wav \
  /tmp/opencode/audio_physical.wav
```

Windows 用物理 loopback 或 VB-Cable/Stereo Mix + `ffmpeg -f dshow`；WASAPI 独占模式下多数软件 loopback 会失效，必须用物理线。

每次改音频后端、驱动、缓冲或设备后，在 PR 里追加一行基线：

| 日期 | OS/内核 | 音频服务器/后端 | 设备 | buffer ms | mix rate | 版本/commit | 中位延迟 | P95 | 抖动 | 漂移 ppm | BGM-hit 偏移 | 设备切换 gap | 导出 A/V 偏移 |
|---|---|---|---:|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 2026-12-05 | Linux 6.x / PipeWire 1.x | PulseAudio 兼容 | 内置 | 3 | 48000 | `docs/audio-backend-1205` | 待测 | 待测 | 待测 | 待测 | 待测 | 待测 | 待测 |

初始回归阈值（先松后紧）：

- 中位延迟比基线 +3ms，或 P95 +5ms；
- 10 分钟漂移 > 10ppm；
- BGM-hit 相对偏移 > 1ms（48 帧）或随时间单调增大；
- 10 分钟内 underrun > 0；
- 设备切换 gap > 200ms，或切换后偏移 > 5ms；
- 导出音画偏移 > 1 帧。

不要用 `AudioServer.get_output_latency()` 或单次测量当基线：驱动报告值在 PipeWire 上实测有 29–58ms 抖动（`docs/limitations.md:29`），旧文档里的 12/39/13.6ms 是设置/报告值，不是录音测出的端到端值。

## 性能基准

CI 的 `perf` job 是性能回退门禁，只锁定稳定的指标：帧内 CPU 的 `work_p50`/`work_p90`（一帧从 `process_frame` 恢复算起，到最后一个节点 `_process` 结束为节点阶段，再到绘制探针 `_draw` 为绘制阶段）、节点数和内存。容差 2×，再按 `calibration_ms` 随机器算力缩放。基线记录在 CI 的 `ubuntu-24.04` runner 上（`recorded_on: Linux`），所以 CI 上就是「实测值的 2 倍」；本地算力不同时按 `calibration_ms` 自动放宽，Windows 开发机实测约 1.7×。这个 job 目前设为 `continue-on-error`，不阻塞合并。

`playtest_swipe` 的 `work_p50`/`work_p90` 不写进基线、也不进门禁（`BASELINE_SKIP`）：两次 CI run 之间该场景的帧内工作量就摆动了一个数量级（p50 0.4 vs 2.6ms，p90 0.42 vs 1.83ms），40 帧窗口下任何分位都不可靠；它照常打印，只是不当门禁。

早期用的是「帧间隔 − 主循环地板」：p50 尚可，但 p95 对单帧噪声没有分辨力——本机实测空场景地板 6.9ms、偶发 15.6ms（Windows 计时器粒度），零工作的场景也能被一帧卡顿推到 8ms 以上，于是 `ring_playback`/`ring_all_zoom` 的 0.2ms 基线在本机长期红着（CI 上因为算力缩放到 1.07×、上限 0.43ms 而侥幸通过，掩盖了这个问题）。改成帧内计时后，压 12 个满载进程（32 核机器，CPU 占用 61%）时同一条命令仍然通过：`work_*` 上浮 25–45%，`calibration_ms` 从 35 涨到 79 自动放宽上限；而把基线调小一半再跑，门禁照常报 `PERF_FAIL` 并退出 1。

```bash
godot --headless --path . res://tests/perf_harness.tscn -- \
  --scenario=all --notes=10000 --keys=200 --frames=40 --warmup=15 \
  --baseline=res://tests/perf_baseline.json
```

换机器或换 runner 后，把最后一行换成 `--write-baseline=res://tests/perf_baseline.json` 重记：`work_*` 的绝对值随算力走，`calibration_ms` 只缩放容差。

`--scenario=playtest_swipe` 单独测快速划动：按住 + 粒子全开、每帧约 12°，额外输出 `track` 层耗时。
`--scenario=playtest_fx` 测特效全开：PERFECT 光扇 + 命中脉冲 + 粒子，每帧都有命中（各项预算打满）。

其余用户可见表面也各有一个场景（都在 `all` 里）：

- `editor_scrub`：真实 `main.tscn` 的 `ChartCanvas` 拖播放头（`App.seek` + 播放头跟随翻页），量的是编辑器拖动播放头的整帧。
- `editor_drag`：同一画布拖一颗音符（`_begin_note_drag` + 每帧 `_drag_notes_update`），量拖动时按帧重绘整层音符的成本（O(N) 扫描）。
- `editor_zoom`：全曲 2 px/beat 下逐帧滚动重画，量「网格 + 可见区间内全部音符」的绘制成本。
- `storyboard`：200 个 sprite 的故事板夹具，单独建 `StoryboardCanvas` 并逐帧移动播放头。
- `storyboard_editor`：真实全屏故事板编辑器，拖动播放头，量画布、时间轴和读数的整帧成本。
- `storyboard_editor_drag`：故事板编辑器画布逐帧拖动对象，覆盖 `invalidate_sprite()` + 原生增量 `update_sprite()`，不应重建完整原生求值器。
- `storyboard_editor_select`：逐帧用原生拾取切换选中对象，覆盖 inspector、时间轴展开、命令列表和读数刷新。
- `pause`：真实 `Playtest` 打开后立即暂停，遮罩可见、预览冻结，量暂停期间的整帧成本（没有判定和 3D 更新）。
- `results`：直接实例化 `ResultsView` 喂合成数据，把 3.65 s 入场上摊到整个 `--frames` 窗口；额外输出 `results_analysis`，即展开分析面板后再走一遍入场。
- `browser`：在线谱面浏览器列表，只用 `charts/adx_*.json` 在本地建页；封面/难度懒加载在采样前清空，不联网。headless 下 `AcceptDialog` 子窗口不排版，所以把内容根挂到普通 `Control` 上再量。osu! 的 HTTP 搜索路径不在覆盖内。
- `calibration`：校准弹窗的「看脉冲」模式，`_process` 每帧缩放圆环，走无播放器时的墙钟分支，不需要声卡。

这些场景照常打印 `work_*` 等字段；`storyboard`、`storyboard_editor`、`storyboard_editor_drag`、`storyboard_editor_select` 均已写入当前基线并参与回退判定。

故事板阶段 2 新增的原生增量/按层接口目前只随 Windows 的预编译库发布；Linux 预编译库暂时还是旧版本，`storyboard_editor_drag`/`storyboard_editor_select` 在 Linux CI 上测到的是回退路径，基线数值也只能代表回退路径。`test_storyboard_incremental_sampler_and_pick` 会显式检查这些接口，旧库上会失败而不是静默通过；合并到 `main` 前必须重建 Linux 预编译库并重新记录基线（这项重建本阶段暂缓）。

每个场景还会输出 `PERF <scenario>.pipeline_compilations=canvas,mesh,surface,draw,specialization` 以及 `vram_mb`、`tex_mb`，是该场景 warmup 前到采样后的增量；headless 没有光栅化，这五个数都是 0，但照常输出。同样的 `--notes/--keys/--frames` 重跑，`sections` 与这组增量应当一致（帧时间 p50/p95 允许抖动）。
每个场景还打印采样窗口最后一帧的 `draw_calls`、`primitives`（`Performance.RENDER_*`）与 `rs_draw_calls`、`rs_primitives`（`RenderingServer.RENDERING_INFO_*` 的同一量，两边并排方便核对）、`video_mem_mb`；headless 下这些都读作 0，要判断绘制压力必须在有渲染器时跑。
`--gpu` 配真机（不要加 `--headless`）额外打印 `gpu_busy_pct`，即 `/sys/class/drm/card1/device/gpu_busy_percent` 的 amdgpu 占用率；读不到（非 Linux、非 amdgpu）就是 `n/a`。
`--probe-clock` 把时间推进换成固定毫秒步长（默认 1000/60 ms，可用 `--probe-step-ms=` 调整），按谱面 BPM 换算成拍；试玩场景本来就由测试直接写 `time_beat`，这个开关只是让「每帧前进多少拍」显式化，默认关闭时行为不变。合成谱是 120 BPM，旧的每帧 1/60 拍等于 8.333 ms，用 `--probe-step-ms=8.333` 可复现旧节奏。

`tests/` 下还有这些工具：

| 文件 | 用途 |
|---|---|
| `editor_audit.tscn` | 编辑器功能矩阵审计 |
| `editor_bench.tscn` | 编辑器性能基准 |
| `input_audit.tscn` | 输入审计 |
| `bench_canvas.gd` / `bench_preview.gd` | 画布 / 预览绘制基准 |
| `perf_harness.tscn` + `perf_baseline.json` | 回退门禁和基线 |

## 已做的性能优化

**渲染**

- 使用 Mobile / Vulkan（桌面默认；可切 OpenGL 兼容）。帧率档位是用户设置（60/120/144/240/unlimited，默认 120），
  `unlimited` = `Engine.max_fps = 0` 且关垂直同步；不限帧时不额外加任何上限，
  帧率由主线程提交成本决定。不要为了「省 CPU」加帧率上限。
- 3D 网格在变形期间跟随渲染帧更新，静止时复用。静止时 SubViewport 自动禁用，3D 内部按 0.8× 渲染。
- 时间轴的静态层和播放头拆成两层，播放时只重绘播放头。
- 试玩时，被覆盖的编辑器和它的 3D 视口暂停。
- Path 索引在进入试玩/换谱时预建：万音符谱的一次性建表（约 14ms）不再落在首帧。
- 同屏超过 24 条 Path 时省略方向箭头和履带纹，只保留轨迹本体。
- 滤镜 `TRAIL` 只在生效时更新历史帧子视口，其余时间完全停掉。
- 环带网格（ribbon/glow/shadow）复用同一份 `ArrayMesh`，顶点原地刷新，不再每帧重建 `ImmediateMesh`。
- Path 轨迹的条带三角网格和箭头/履带纹采样按 run 缓存，只有重新投影或裁切后才重建。
- HUD 两层和 FX 层与场景同帧重画（游戏内元素必须同一刷新节奏）；只有小节线的 144 点环上采样按形状缓存，它只缓存几何、不改刷新频率。

**检查器与界面**

- 编辑器交互不会重建检查器的整页。中文 Label 进入场景树时要重新计算最小尺寸，单个标签约 17ms，整页要 0.2–2.3 秒。撤销、读取和选择音符只刷新数值，标签页结构不变时复用已经建好的页。
- 状态栏和校验栏只在文字或颜色变化时才修改主题（`add_theme_color_override` 单次约 20ms）。
- 检查器标签 20Hz 更新，事件轨 20Hz，最近点 96 个采样，字号预加载。

**计算**

- 撤销不会重复跑一遍全谱校验。
- 边界批量采样时只对分段排序一次，变形插值参数按事件计算一次。
- BoundaryFrame 缓存形状采样，当前时刻的网格、音符和光标共用精确的边界求值，编辑后失效。
- Path 固定造型的采样和相机适配半径都复用。
- 拖动音符时按帧合并通知，不重建环网格，完整校验在松开鼠标后执行。

更早期的审计数据（10k 音符、200 段等场景）见 [路线图](roadmap.md)。
