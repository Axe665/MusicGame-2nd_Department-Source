# 性能与音频对照：Estella / WACCA

这份笔记记录 2026-12 用 REA 对 Estella 出货程序集、`Decycle/Lily` 的 WACCA 重实现，以及我们自己的试玩热路径做的对照。结论先行：

- **Path 绘制是唯一的 CPU 大头**（压力谱 2.3–2.6ms/场景帧），但拆开后没有一处 ≥0.5ms 的低风险改动能拿；本轮只提交了度量修复和音频池，没有硬塞微优化。
- **Estella 的渲染优势来自 3D + MultiMesh + 固定网格**，我们的环边界会形变、Path 必须逐帧重建，照搬前提不成立。
- **音频不需要 BASS**：我们的时钟和延迟处理已经不比它差；真正值得借鉴的是 per-sound 播放器池和持续音/节流这些播放层设计。

## Estella（REA 验证）

对象：`Estella Demo/data_ESTELLA_windows_x86_64/ESTELLA.dll`

- sha256 `ffc1c90925d41f7b6daa7093a6fc961101f6a95f44d8767411c442b6070f2d3a`
- MVID `96e5f147-b952-4670-bab0-e37b745a636e`，PE/CLI，.NET 8（`TargetFramework .NETCoreApp,Version=v8.0`）
- 程序集引用：`GodotSharp 4.7.2.0`、`ppy.ManagedBass 2022.1216.0.0`、`ppy.ManagedBass.Wasapi 2022.1216.0.0`、`Sentry.Godot`
- `AudioSystem`、`AudioClock`、`BassSamplePlayer`、`LoopableMusicSystem`、`NoteRenderer`、`ScanRange` 六个类型在出货程序集里都能按名字匹配到；BASS 是独立的 `ManagedBass` 程序集，不在 `ESTELLA.dll` 的 P/Invoke 表里。

### 渲染与帧管线

- **音符**：每种材质一个 `MultiMeshInstance3D`。`NoteRenderer` 用预分配的 `float[]` 缓冲，容量按 16 → 翻倍增长；每帧只写可见音符的 16 个 float（transform + color/custom），`RenderingServer.MultimeshSetBuffer` 上传，`VisibleInstanceCount` 控制实例数。容量只在增长时改 `InstanceCount`，之后只改可见数。
- **可见性**：`NoteVisualManager` 按 **1 秒**分桶（`NoteChunks`），`ScanRange`/`ScanRangeGroup` 只处理当前时间窗覆盖的桶；`ActiveNotesList` 在插入时保持有序，**不每帧排序**；热路径尽量零分配。
- **预热**：`GameplayPipelineWarmup` 把场景里的 `GeometryInstance3D` 复制成缩放到 0.0001 的载体，每帧加 8 个、再 settle 2 帧，提前触发材质/管线编译；`PrewarmProbe` 负责探测。
- **帧稳定管线**：`FrameStabilityPipeline` + `FrameStableStepNode` 把每帧步骤节点化，`FrameStablePipelineRunner` 顺序执行；`Pool` 提供对象池。

### 音频

- **引擎**：BASS（`ManagedBass`），不是 Godot 的 `AudioStreamPlayer`。初始化参数：`UpdatePeriod = 5ms`、`DeviceBufferLength = 10ms`、`PlaybackBufferLength = 100ms`。
- **混音**：`BassAudioGroup` 用 `BassMix.CreateMixerStream` 做分组混音；设备切换（含 WASAPI）由 `BassAudioEngine` 处理。
- **播放器池**：`EstellaAudio` 每个音效维护 `loadedSounds` / `playingSounds` 两列，`FillPool` 预建播放器；播完回到空闲列。同类音效不会和别的音效抢同一个通道。
- **持续音**：Hold / Risk 用计数 + generation 管理；第一声起播，最后一声停止时 `SlideVolume(0, 0.25s)` 淡出，避免过期的停止请求把新声音掐掉。
- **MISS 节流**：5 秒内第二次 MISS 不再播放。
- **音乐**：`LoopableMusicSystem` 支持 intro + loop 两条流，跨场景用 8 秒内的 handoff snapshot 接上位置；淡入 0.75s、淡出 1.5s，用指数音量 ramp。
- **时钟链**：`AudioClock`（BASS 播放位置）→ `DecouplingFramedClock` → `InterpolatingFramedClock`（drift recovery half-life 80）→ `OffsetCorrectionClock`（平台延迟）→ `OffsetCorrectionClock`（用户全局 offset）。变速走 `SetPitch`，会同时改变音高（BASS 重采样）。

## 我们的试玩实测

压力谱：`tests/perf_harness.tscn --scenario=playtest --notes=2000 --keys=1`。两种跑法：

- `xvfb-run`：真实 `_draw` + 软件光栅化，`work_p95 ≈ 9ms`。
- `--rendering-driver dummy`：`_draw` 仍执行，但不光栅化，只剩 GDScript/命令录制，`work_p95 ≈ 1.8ms`。用它看我们代码本身的开销。

| 层（dummy） | ms/场景帧 |
|---|---|
| path | 1.21 |
| notes | 0.41 |
| holds | 0.15 |
| hud | 0.11 |
| cursor | 0.02 |

Path 子项（dummy）：投影 0.19、条带 0.13、箭头/履带 0.32、头尾装饰 0.45，其余约 0.12。xvfb 下同一场景 path 约 2.5ms，多出来的约 1ms 是软件光栅化/提交，不是脚本。

这说明：

- 2.3–2.6ms 不是某一处浪费，而是**每条可见 Path 的完整重建**（投影、条带、箭头、头尾标记）之和。
- 头尾装饰和箭头/履带是最大的两块；但它们都是逐帧绘制命令，单纯改段数/加缓存只能省零点几毫秒。

### 试过但没有保留的改法

本轮逐个试过、用 dummy 跑 A/B，全部没有达到 ≥0.5ms，已回退：

- 箭头/履带采样按整条轨迹缓存：`_last_view_key` 在鼠标倾斜渐近阶段每帧都变，缓存每帧被清空，收益 0。
- 条带法线复用、采样 96→64：单条省 0.04–0.1ms，低于阈值，且 64 采样会让长 Path 变方。
- 圆环段数 64→24、头尾小装饰降段：单帧省不到 0.1ms。
- 热路径贴图 getter 静态缓存：每次调用从约 8µs 降到接近 0，但每帧只有十几次，收益 <0.1ms。
- 折返检测跳过 O(n²) 拥挤检查：压力谱的 Path 是 L 形，`total/bbox` 仍 >1.25，检测不触发；真实直 Path 会受益，但无法在本轮压力谱验证。

### Path 3D（已落地）

把 Path 从屏幕空间条带改成**环局部空间的 3D 面片**，让 GPU 做变换，只在环形状变化时更新顶点。这接近 Estella 的固定网格 + 实例变换；我们的环边界会按关键帧形变、Path 还会被鼠标擦除，所以网格按 boundary key 重建。A/B 数据见文末「第三轮」。

## 音频对照：我们 vs Estella

| 项 | Estella | 我们 |
|---|---|---|
| 引擎 | BASS（ManagedBass） | Godot `AudioStreamPlayer` |
| 分组 | BASS mixer + group | `Music` / `SFX` 两条 bus |
| 单音池 | 每个音效独立 `FillPool` | 本轮已改成 per-kind 池（每种 4 个） |
| 持续音 | Hold/Risk 计数 + generation + 0.25s slide | 没有持续音；只有收尾 `hold_end` |
| MISS | 5s 内只响一次 | 没有 MISS 音效素材 |
| 变速 | `SetPitch` 变调 | ffmpeg `atempo` 预拉伸，**不变调** |
| 解码 | BASS 原生流式 | 后台线程整段解码 + ffmpeg 缓存 |
| 时钟 | 播放位置 → 解耦 → 插值 → 平台/用户 offset | `AudioClock`：等出声后锚定、延迟窗口取中位数后冻结、4ms 死区 + 5% 漂移修正 |
| 起播延迟 | 依赖 BASS 5ms 更新 / 10ms 设备缓冲 | 读数驱动延迟，起播不预测“下一次 mix” |

已经落地的借鉴：**per-kind 音效池**。以前 10 个播放器全局轮转，长 Path 音可能顶掉正在响的 Tap；现在每种音效各自 4 个，`_last_player` 记录实际播放器，测试里“连打 8 次 Tap 不会掐掉 Path”会守住这个行为。

没有落地的借鉴及原因：

- **Hold 持续音**：仓库没有可循环素材；程序生成音色一般，先只做视觉（WACCA Hold 橙光）。
- **MISS 节流**：我们还没有 MISS 音效素材；有素材后 5 秒节流是几行代码。
- **原生流式解码**：Godot 没有等价的 `AudioStream` 流式接口，BASS 又明确不用；当前整段解码 + 线程 + 缓存对谱面编辑器足够。
- **按音乐时间预排 SFX**：`SchedulePlaySFX` 能减少抖动，但会把“按键即响”改成“到点再响”，和现在的判定/回放模型冲突，暂不做。

## WACCA 轨道光

`Lily/crates/wacca-render/src/effects.rs` 里的 2D 光带是**没有特效数据时的 fallback**。真实街机是 Cascade 粒子 `vo_ftap000_00`（材质 `vMX_2_Tap_000`，半径 188，判定环处留缝，松手 0.17s 后和环白边一起直接消失，没有淡出）。

我们的按下光现在对齐 fallback 的数值：线处最亮、向内到 0.45、按住 0.3、松手 0.25s 淡出、保持实际轨道宽、不加外白边。差异是刻意的（颜色、外白边、悬停态）。实验粒子层用程序化软光近似真实粒子，默认关。

## 2026-12 第二轮：Estella 的帧管线与音频（REA 复核）

对象仍是 `ESTELLA.dll`（sha256 `ffc1c909…`，.NET 8 / GodotSharp 4.7.2）。这一轮补看了 `FrameStabilityContainer`、`FrameStabilityPipeline`、`HighPerformanceSession`、`AudioService`、`BassAudioEngine`、`NoteRenderer` / `NoteVisualManager` 的元数据与 IL。

### 帧管线

- **固定逻辑步长**：`FrameStabilityContainer` 用 `SIXTY_FRAME_MS = 16.667` 推进逻辑，`MAX_CATCHUP_MS` 约束追帧；`updateClock` 的 IL 里能看到 200ms 追帧上限和 10ms 循环粒度。视觉时钟和判定时钟分开：`GameplayClockSource` 同时暴露 `VisualTime` / `JudgementTime` / `JudgementOffsetMs`。
- **步骤节点化**：`FrameStabilityPipeline` 顺序执行 `FrameStableStepNode`；当前有 `ApplyInputSourceStep`、`ClearTransientInputStep`、`HoverRefreshStep`、`JudgementStep`、`ReplayCaptureStep`、`MultiplayerCaptureStep`。所有步骤共享同一个 tick context。
- **GC 暂停**：`HighPerformanceSession.StartSession` 进入游戏时切 GC latency mode，并 `Collect` + 等待 finalizer；退出时恢复。对 C# 有意义，对 GDScript 没有直接对应项。
- **渲染**：`NoteRenderer` 每种材质一个 MultiMesh，预分配缓冲按 16 → 翻倍增长，每帧只写可见实例；`NoteVisualManager` 按 1 秒分桶，保持有序 active list，热路径不排序。
- **预热**：`GameplayPipelineWarmup` 把场景里的 `GeometryInstance3D` 复制成缩放到 0.0001 的载体，逐帧加入并 settle，提前触发材质/管线编译。我们已经有 `begin_shader_warmup()`，思路一致。

这一轮落地的对应项：

- `Preview3D._notes_in_range` 改成按 4 拍分桶 + 4 个可复用数组，砍掉每帧二分和新建数组。
- 试玩固定按 16.667ms 步进调用 `_judge_all`，视觉和输入仍按渲染帧；一帧跨过多格时逐格补判。
- 试玩设置 →「实验」加「Path 3D 面片」，默认开（v1 设置自动迁移）；每个采样点投到当前环边界的设计空间再建 `ArrayMesh`，白描边、黑边、色芯、履带纹和方向箭头都在网格里，缓存到 `MeshInstance3D`，相机和环变换交给 GPU。head/tail、进度球、等待环和选中点仍走 2D。
- Path 3D 的 A/B 数据和回退开关见文末「第三轮」。

### 音频

- **分组**：Estella 有 `TrackGroup` / `SFXGroup` / `HitSoundGroup` 三条 BASS mixer group；`AudioService` 再叠 `UserMuted` / `PreloadMuted` / `FocusMultiplier` / `MusicDuck` 四个全局系数。
- **持续音**：`AudioSystem` 用 `_holdCount` / `_riskCount` + generation 管 Hold / Risk；最后一声停止时 `SlideVolume(0, 0.25s)` 淡出，过期停止请求不会掐掉新声音。MISS 5 秒内只响一次。
- **调度**：`SchedulePlaySFX` 把 SFX 排到音频线程的更新时间点，减少主线程抖动。
- **设备**：`BassAudioEngine` 处理设备切换（含 WASAPI 独占）和 `deviceSweepAction`；`AudioService` 每帧检查设备 stamp。

不用 BASS 能做到的：

- 三条总线（`Music` / `SFX` / `Hit`）和总线级音量/效果：已经做了 `Hit`，`Music` 走 `MusicDuck` 再进 `Master`。
- 设备热插拔轮询、失焦 duck：已经做了；失焦 -12dB，设备消失退回默认、回来切回。
- Hold 持续音：Godot 可以用 `AudioStreamWAV.loop_mode` + 一个播放器 + `volume_db` 淡出，能做；仓库里的 `hold.wav` 是 0.24s 衰减音，不能直接循环，需要新素材。
- MISS 5 秒节流：几行代码，但仓库没有 MISS 素材。
- 总线 DSP：`AudioServer.add_bus_effect` 可以挂 Phaser / Distortion 等，但当前没有需求。
- 音频设备热插拔、低延迟：已经用 `output_latency=3` + 可选 ALSA 后端；没有 WASAPI 独占。

做不到或不该照搬的：

- BASS 的 5ms 更新 / 10ms 设备缓冲 / mixer stream / callback 级同步；Godot 的 `play()` 只能在下一个 mix 周期起播，不能样本级预排。
- `SchedulePlaySFX` 式的预排会改变“按键即响”的模型，和现有判定/回放冲突。
- `SetPitch` 变调：我们用 ffmpeg `atempo` 预拉伸，保持音高，这是有意的差异。

我们的 `AudioClock` 仍然是自研的音频锚定 + 延迟中位数冻结 + 4ms 死区 + 5% 漂移修正；这部分不比 BASS 的默认时钟差，不需要为了“像 Estella”换引擎。

## 度量注意

- `PERF playtest.sections` 以前会被 `_process` 里每 2 秒一次的调试打印清零，`summary()` 的分母不可靠。现在基准里设 `preview.perf_accumulate = true`，整段运行不清零；`bench_preview.summary()` 额外打印 `path_proj / path_strip / path_chev / path_head` 和帧数。
- **headless 下没有 `_draw`**，只能测初始化帧；分层耗时必须用 `xvfb-run`。想排除软件光栅化、只看脚本/命令录制，用 `--rendering-driver dummy`。
- CI 的 `perf` job 只比 `work_p50/p95` 的帧间隔，不跑 GPU；它不阻塞合并。
- 本轮所有 path 微优化都是在 dummy 下 A/B 后回退的，没有把未验证的改动留在热路径里。

## 2026-12 第三轮：剩余差异与落地

这一轮把之前没覆盖的类型过了一遍（`LoadChartSystem`、`GameScenePreprocessor`、`ShaderPrerenderer`、`Settings`、`MousePollingDetector`、`BassAudioGroup`、`BassAudioEngine`），并用 `inspect_managed_members` 核对了成员和调用边。

已经对齐、不用再抄：

- 固定 60Hz 逻辑、音符 1 秒分桶 + 有序 active list、着色器预热、故事板异步解码 + LRU 纹理预算、背景模糊烘一次、渲染后端回退 + Intel 驱动检查、鼠标回报率检测、帧时 p50/p95 + 自动降画质。
- 音频：per-kind 池、Hit 总线、MusicDuck/失焦 duck、设备热插拔、输出延迟/ALSA、atempo 保音高。实测 `AudioServer.get_output_device_list()` 135µs/次；Estella 把它放后台线程是因为 BASS 枚举更重，我们不需要。

仍然搬不动：

- BASS 的每组 mixer stream、音频线程命令队列、样本级 `SchedulePlaySFX`、文件回调流式解码、`SetPitch` 变频、单 sample 多 voice。Godot 没有等价接口。
- Estella 的按帧预算生成音符节点 + 线程实例化 PackedScene：我们没有音符节点，开局一次性建 state 在典型谱面只有 1–2ms。
- C# 的 GC latency mode 对 GDScript 没有对应项。

第三轮落地：

- **Path 3D 默认开**。`perf_harness` 新增 `--path3d=0|1`，在 RX 7600M XT / OpenGL3、2000 音符压力谱上 A/B：
  - 静态环（`--keys=1`）：Path 段 1.05 → 0.76ms，frame p95 4.04 → 3.25ms。
  - 形变环（`--keys=200`）：Path 段 1.37 → 0.81ms，frame p95 4.03 → 3.89ms。
  - 视觉截图无明显退化；v1 设置一次性迁移为开，之后手动关掉会保留。
- **音频钟探针**：`AudioClock` 暴露每帧 `last_audio_ms / last_wall_ms / last_error_ms`；试玩在 debug build 或 F3 debug overlay 下累计 p95/max，F3 打开时写 `user://logs/audio_clock_*.jsonl`，结算页多一行摘要。
- **可选 hold 循环 / MISS 音**：`audio/sfx/hold_loop.ogg`、`audio/sfx/miss.ogg` 存在时启用；hold 用单播放器循环 + 0.25s 淡出，MISS 5s 节流。仓库没有素材，所以默认行为不变。
- **路径采样紧凑化**：`_path_motion_samples` 从每事件一个 Dictionary 改成 `PackedVector2Array + PackedFloat64Array + PackedByteArray`，8kHz 鼠标下不再每帧分配上百个字典。

度量注意：`perf_harness` 的 playtest 采样时间从固定 beat 400 改成按 `--notes` 取谱面中点，并修正了采样 lambda 不推进时间的问题（之前真实 GPU 上只画了 2 帧，数字不可信）。xvfb 的数字是软件光栅化，只能看相对趋势。
