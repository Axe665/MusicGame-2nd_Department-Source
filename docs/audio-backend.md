# 音频后端重做方案

> 状态：设计 + 测量方案 + 阶段 1/2/3/4（默认切换）的实现。默认播放路径是统一混音
> （`audio/engine=unified`，Linux/Windows 原生扩展 + ffmpeg）；`legacy` 两播放器与旧导出保留一版作为回退开关。
> 本文所有“现状”判断都带 `file:line`；候选库的结论按本仓库的平台与需求打分，不是通用评测。
>
> 目标不是“换一个更高级的音频库”，而是让 **BGM 和打击音在同一个混音回调里、用同一个采样计数器** 前进；设备层是否替换是后话。

## 0. 结论摘要

- 现状的核心问题不是 Godot 的 `AudioStreamPlayer` 音质，而是 **BGM 和打击音是两个独立播放器、两个播放头、三套时钟**：试玩用 `AudioClock`，编辑器用逐帧 `playback_position + mix - latency`，校准对话框又一套（`charter/main.gd:2395-2397`、`charter/calibration_dialog.gd:157-161`）。同帧 `play()` 只保证块边界接近，不保证采样对齐（`charter/playtest.gd:1429-1430`）。
- 首选路线：**保留 Godot 的设备层，先把 BGM 解码和打击音混音合并进同一个 `AudioStreamPlayback._mix()`**；用 `miniaudio` 只做解码（`MA_NO_DEVICE_IO`，不碰设备），OGG Vorbis 用 `stb_vorbis`。这样不引入新设备线程、不改变 Godot 的设备选择/导出流程，却拿到唯一的采样计数。
- 备选路线：如果测量证明设备层本身是瓶颈（Windows 独占、设备热插拔、PipeWire 之外的延迟），再把 `ma_device` 接到同一个 `AudioMixer::mix()` 后面；这是第 5 阶段，不是第一步。
- 不建议 SoLoud：稳定发布版停在 2020（仓库提交到 2024-08），且没有采样级“在指定帧起播”的调度语义；SDL3 音频的设备层很好，但解码要额外带 SDL_mixer，接入成本高于先合并混音。
- 第一步（1–2 天，独立 PR）：在 `addons/tamaki_hitmix` 暴露精确的 `playhead` 帧数，加一个 `--audio-debug` 日志对比 BGM 与打击音的帧差；不改声音、不改时钟。验证通过后再动解码。

## 1. 现状图

### 1.1 数据流与线程边界

```text
主线程 (GDScript)                          AudioServer 音频线程                     设备/驱动
──────────────────────────────────────────────────────────────────────────────────────────────
Playtest._audio.play(lead_sec)  ──►  AudioStreamPlaybackWAV/OGG::mix()  ──► Music bus ─┐
Playtest._hit_player.play(...)  ──►  TamakiHitPlayback::_mix()           ──► SFX bus   ─┼─► Master ─► 驱动
Editor._audio.play()            ──►  （同上，两个独立播放器）                              ┘
                                                                                          
AudioClock.update()  ◄── get_playback_position() + get_time_since_last_mix() - latency
Editor._process()    ◄── 同一公式，但每帧直接算，不取中位数、不冻结
CalibrationDialog    ◄── 同一公式，第三种写法

BGA: VideoStreamPlayer（自己的解码线程/播放位置） ◄── beat 来自上面的音频时钟
导出: Master 静音 + ffmpeg 读源文件 + 单独的 _render_sfx()（不经过游戏混音）
```

### 1.2 逐项事实

**BGM**

- 试玩创建 `AudioStreamPlayer`，走 `Music` 总线，`pitch_scale = playback_rate / stream_rate`，`play(lead_sec)`（`charter/playtest.gd:1405-1418`）。
- 编辑器另建一个 `AudioStreamPlayer`，同样走 `Music`（`charter/main.gd:1817-1822`）。
- 音频格式：WAV/OGG/MP3 由 Godot 原生解码，FLAC 等经 ffmpeg 转 OGG（`core/chart_io.gd:1734-1756`）；超过 64MB 的 WAV 播放前转 OGG（`core/media_io.gd:236-268`）。

**打击音**

- 原生层是自定义 `AudioStream`/`AudioStreamPlayback`，在 `_mix()` 里按采样帧混音（`addons/tamaki_hitmix/src/tamaki_hitmix.cpp:98-283`）。
- 试玩给它单独建一个 `AudioStreamPlayer`，走 `SFX` 总线（`charter/playtest.gd:1453-1461`）；编辑器也给它单独一个播放器（`charter/hit_sfx.gd:242-250`）。
- 声部：每采样 6 声部、全局 32，满则顶最老（`addons/tamaki_hitmix/src/tamaki_hitmix.cpp:203-207`）；`push_hit_at` 的目标帧按 `AudioServer.get_mix_rate()` 换算（`addons/tamaki_hitmix/src/tamaki_hitmix.cpp:359-366`）。
- `_mix()` 结束时把 `playhead` 推进 `p_frames`（`addons/tamaki_hitmix/src/tamaki_hitmix.cpp:281`）；这个计数在头文件里已存在（`addons/tamaki_hitmix/src/tamaki_hitmix.h:81`），但只以秒的形式暴露：`_get_playback_position()` 返回 `playhead / mix_rate`（`addons/tamaki_hitmix/src/tamaki_hitmix.cpp:90-92`）。
- 原生层忽略 `p_rate_scale`，固定原速（`addons/tamaki_hitmix/src/tamaki_hitmix.cpp:109`）；倍速由音乐流自己处理（`addons/tamaki_hitmix/README.md:67`）。
- 原生层不可用时回退到每种音色 6 个 `AudioStreamPlayer` 的池（`charter/hit_sfx.gd:24-26`、`charter/hit_sfx.gd:72-89`、`charter/hit_sfx.gd:428-451`）；这条路径没有采样级预排。
- 回放把录制时写进回放文件的命中表整表预排（`charter/playtest.gd:1225`、`charter/playtest.gd:1805`、`core/replay.gd`）：事件按谱面 ms 升序，1 秒窗口喂给 `push_hit_at`；seek 用 `reset_at` 清环再按新位置重排游标。老回放没有命中表，仍在命中时按当前音频时间排队。

**时钟**

- 试玩用 `AudioClock`：等 `playback > 0` 后锚定，驱动延迟在 250ms 窗口取中位数后冻结，4ms 死区做漂移修正（`core/audio_clock.gd:14-26`、`core/audio_clock.gd:78-136`）。
- 试玩每帧传入 `get_playback_position()`、`AudioServer.get_time_since_last_mix()`、`_effective_latency()`（`charter/playtest.gd:1937-1948`）。
- 编辑器每帧直接算 `(playback_position + time_since_last_mix - output_latency) * 1000 + offset`，没有中位数冻结（`charter/main.gd:2395-2397`）。
- 校准对话框同样直接算（`charter/calibration_dialog.gd:157-161`）。
- 设备切换时只有试玩调用 `_clock.reset_latency()`（`charter/playtest.gd:335-338`）；编辑器和校准没有对应处理。

**设备**

- `App` 每 1.5 秒轮询一次设备列表；丢失时切到 `Default`，恢复时切回保存的设备，并发出 `audio_device_changed`（`charter/app.gd:1005-1048`、`charter/app.gd:1051-1058`）。
- 延迟兜底：手动值 > 驱动报告 > 请求缓冲（`charter/app.gd:1067-1078`）。
- 项目只设了 `output_latency=3`、`mix_rate=48000`（`project.godot:24-26`）；仓库里没有 bus layout，也没有 Master 限幅器。原生层只对自己的 buffer 做硬 clamp（`addons/tamaki_hitmix/src/tamaki_hitmix.cpp:275-279`），BGM 与打击音在 Master 相加后仍可能削顶。

**导出**

- 导出时把 Master 总线静音（`core/video_export.gd:221-223`），用离线 `Playtest` 逐帧推进（`core/video_export.gd:234-241`）。
- 打击音不经过游戏混音：`_play_hit()` 只把事件记到 `sfx_capture`（`charter/playtest.gd:1784-1790`），导出器再用 `_render_sfx()` 单独合成一条 44.1k 单声道 WAV（`core/video_export.gd:398-405`）。
- BGM 直接用源文件/转码缓存，由 ffmpeg 和视频封装（`core/video_export.gd:299-303`、`core/video_export.gd:351-363`、`core/video_export.gd:366-395`）。
- 因此“游戏里听到的混音”和“导出文件里的混音”是两套实现，导出无法验证游戏混音。

**BGA**

- `VideoStreamPlayer` 由 `beat` 驱动，`speed_scale = playback_rate`；播放中位置差超过 0.20 秒才 seek，暂停时单独暂停（`charter/preview_3d.gd:1629-1676`）。
- 视频目标时间是 `chart_ms - offset + video_offset`（`charter/preview_3d.gd:1664`），这里的 `chart_ms` 来自上面的音频时钟；视频解码/显示自己的延迟没有补偿。

### 1.3 不一致点

| 编号 | 不一致 | 后果 | 证据 |
|---|---|---|---|
| I1 | BGM 与打击音是两个播放器、两个 `playhead` | 同帧 `play()` 只保证块边界接近；起播顺序、设备重启、seek 都可能让两者相差一个 block | `charter/playtest.gd:1429-1430`、`addons/tamaki_hitmix/src/tamaki_hitmix.cpp:281`、`addons/tamaki_hitmix/src/tamaki_hitmix.cpp:90-92` |
| I2 | 三套时钟写法 | 试玩有中位数冻结，编辑器/校准没有；同一首歌在不同界面听到的判定时刻可能不同 | `core/audio_clock.gd:78-136`、`charter/main.gd:2395-2397`、`charter/calibration_dialog.gd:157-161` |
| I3 | 设备切换只重置试玩时钟 | 编辑器不重新采样延迟；设备重启后 BGM/打击音两个播放头可能不同步 | `charter/app.gd:1026-1048`、`charter/playtest.gd:335-338` |
| I4 | 打击音目标帧按 `AudioServer` mix rate 换算，BGM 位置是流时间 | 倍速/`stream_rate`/重采样时，两者的时间域不是同一个；靠 `_sfx_anchor` 人工换算 | `addons/tamaki_hitmix/src/tamaki_hitmix.cpp:359-366`、`charter/playtest.gd:1228-1259` |
| I5 | 原生层忽略 `p_rate_scale` | 倍速回退到 `pitch_scale` 时，打击音仍是原速；预排锚点与实际播放头可能偏 | `addons/tamaki_hitmix/src/tamaki_hitmix.cpp:109`、`addons/tamaki_hitmix/README.md:67` |
| I6 | BGA 有独立解码时钟，只在 0.2s 误差时 seek | 音画在缓冲变化/设备切换后可能短暂错位；视频显示延迟未补偿 | `charter/preview_3d.gd:1659-1676` |
| I7 | 导出是另一套混音 | 导出无法证明游戏内 BGM+打击音对齐；Master 静音是全局副作用 | `core/video_export.gd:221-223`、`core/video_export.gd:398-405` |
| I8 | 有三条打击音路径：原生、播放器池、离线合成 | 三条路径的时序/音量/截停语义不完全一致，回归面大 | `charter/hit_sfx.gd:409-451`、`charter/playtest.gd:1784-1799`、`core/video_export.gd:398-405` |
| I9 | 没有统一的 Master 限幅 | 原生层只 clamp 自己的 buffer，BGM+SFX 在 Master 相加可能削顶 | `addons/tamaki_hitmix/src/tamaki_hitmix.cpp:275-279`、`project.godot:24-26` |

> 这张表保留阶段 1 的取证。I1/I2/I3/I7 已随默认统一（阶段 4）关闭：试玩一个播放头、
> 三处共用 `AudioClock`、编辑器设备切换重锚、默认导出同一段 `_mix()`。I8 仍是
> “原生/回退池/离线”三条路径，但只在无原生扩展或显式 `legacy` 时才会走到回退池。

## 2. 目标架构

### 2.1 原则

1. **一个混音回调**：BGM 解码后的 PCM 和打击音声部在同一个 `mix(float* out, frames)` 里相加。第 3 阶段这个回调是 `AudioStreamPlayback._mix()`；第 5 阶段如果换设备，同一个函数挂到 `ma_device` 的 data callback 上。
2. **一个采样计数器**：`mix_frames` 只由混音回调递增，BGM、打击音、时钟、BGA、导出全部读它。不再用 `AudioStreamPlayer.get_playback_position()` 作为主时钟。
3. **延迟是常量，不是时钟**：驱动延迟只在起播/设备切换时测一次，用来把 `mix_ms` 换算成 `heard_ms`；不再每帧追着 `get_output_latency()` 的噪声跑。
4. **回调里不分配、不阻塞、不做文件 IO**：解码在独立线程填 ring；主线程只 push 事件和读 atomic。
5. **平台缺失就回退**：原生扩展只有 Linux/Windows x86_64（`addons/tamaki_hitmix/tamaki_hitmix.gdextension:7-12`）；macOS/Android/Web/headless 继续走现有 Godot 路径。

### 2.2 组件图

```text
GDScript (主线程)                  AudioMixer (C++, 音频线程)                 设备
────────────────────────────────────────────────────────────────────────────────
AudioEngine.play_music(path) ──►  MusicDecoder 线程 ──► SPSC ring (f32 stereo)
AudioEngine.push_hit_at(...) ──►  hit event ring ──►  voice mix ──┐
AudioEngine.seek(ms)        ──►  seek generation ──►  reset voices │
                                                                  ├─► gain/limiter ─► out
AudioEngine.get_frames()   ◄──  mix_frames (atomic)               │
AudioEngine.get_heard_ms() ◄──  mix_frames - latency_frames       │
                                                                  │
BGA: beat 来自 get_heard_ms() ──► VideoStreamPlayer.stream_position
导出: AudioEngine.render_offline() ──► 同一 mix()，不打开设备
```

### 2.3 唯一主时钟

```text
mix_ms    = base_chart_ms + (mix_frames / mix_rate) * 1000
heard_ms  = mix_ms - latency_ms
now_ms    = base_chart_ms + ((mix_frames_at_last_mix + elapsed * mix_rate) / mix_rate) * 1000
```

- `mix_frames` 由回调在块末 `fetch_add(frames)`，精确到采样帧；长曲不丢精度。
- `elapsed` 在宿主模式下用 `AudioServer.get_time_since_last_mix()`；自己开设备时用回调时间戳。只用于把 60fps 的 UI 插值平滑，不参与判定基准。
- `latency_ms` 在起播时取一次（复用 `App.effective_latency_sec()`，`charter/app.gd:1067-1078`），设备切换后重新取一次。取错只会造成固定偏移，不会漂移。
- 判定/输入使用 `heard_ms`；打击音预排使用 `mix_frames` 的目标帧。两者相差一个固定延迟，正好是“听到”和“混出”的差。
- 倍速：统一流的播放头按输出帧推进，BGM 按 `p_rate_scale`（= `playback_rate`）消费源采样，所以播放头 1 秒 = `1/playback_rate` 谱面秒。`push_hit_at` 的 `at_sec` 用这个输出时间，锚点是 `(chart_ms, playhead_sec)`；`AudioClock` 的 `stretch` 也要换成 `playback_rate`，并用 `anchor_ms - anchor_sec * 1000 * playback_rate` 抵消起点已经走过的源秒数（`charter/playtest.gd` `_chart_ms_inner()` / `sfx_sec_for()`）。1× 时两者都退化成原值。
- seek 时 `base_chart_ms = target_ms`、`mix_frames = 0`、清空事件环和声部；用 `generation` 让回调在块边界应用，避免半块状态。

### 2.4 解码与缓冲

- 已实现（不引入新依赖）：`AudioMix.StreamDecoder` 用 `OS.execute_with_pipe` 起 ffmpeg
  （`-f s16le -ac 2 -ar <mix_rate> pipe:1`），在独立 GDScript 线程里读 stdout，
  通过 `TamakiHitStream.push_music_pcm()` 写进原生 **固定容量 SPSC ring**；
  `_mix()` 只读 ring，不分配、不等待。
- ring 容量 = `clamp(曲长, 0.25s, 2s) × mix_rate`，所以常驻 PCM 与曲长无关：
  10 分钟曲目仍是 **≤ 384KB**（2 秒 @48k 立体声 s16），而不是 115MB。
- 格式上限不变：还是走现有 `MediaIO`/ffmpeg 管线（WAV/OGG/MP3/FLAC 及转码缓存），
  只是从“整曲落盘再读”改成“边解边喂”。
- underrun：环空时 `_mix()` 补静音并给原子计数器 `get_music_underruns()` +1；
  不重试、不阻塞音频线程。解码线程环满时自己 `OS.delay_msec(2)` 等消费者。
- seek：`Playtest` 先 `reset_music_stream()`（`tail = head`、generation++），再让
  `StreamDecoder` 杀掉旧 ffmpeg、用 `-ss` 从新位置重开。旧线程剩下的推送给
  generation 校验丢弃；seek 边界最多丢一个 block 的数据。
- 离线导出仍用 `set_music(整曲 PCM)`：不依赖墙钟/线程调度，同一输入两次渲染逐字节一致。
  `set_music` 与 `set_music_stream` 二选一，`_mix()` 优先用 ring。

### 2.4.1 FFT 振幅/频率（对齐 lazer 语义）

- 每个 mix block 在限幅后对 L/R 取峰值，并把 1024 点 Hann 窗 FFT 的幅度发布成
  **256 个线性频段（0..Nyquist，≈93.75Hz/格 @48k）**。lazer 的
  `BassAmplitudeProcessor` 是 `ChannelGetLevel(1/60s, Stereo)` + `FFT512`、256 段（≈78Hz/格
  @44.1k）；频段数与语义对齐，数值不要求与 BASS 逐位相同。
- `get_amplitudes()` 返回 258 个 float：`[0]=L 峰值 [1]=R 峰值 [2..257]=频段幅度`，
  幅度归一化到“满幅正弦 ≈ 1.0”。双缓冲 + 序号（奇数写入中）发布，读侧不加锁。
- 这是给视觉/特效用的；BPM 检测仍走 `core/bpm_detect.gd`，不用它。

### 2.4.2 采样声像（pan）

- `push_hit(..., gain, pan)` / `push_hit_at(..., gain, pan)` 增加 `pan ∈ [-1,1]`，
  等功率：`gain_l = gain * sqrt(1-pan)`、`gain_r = gain * sqrt(1+pan)`。
  `pan=0` 时两系数都是 `1.0`，与旧的四参数调用逐位相同；−1/+1 时对侧声道为 0。

### 2.4.3 Master 前瞻限幅

- 统一混音（`_mix()` 里有 BGM 时）在输出前走 **5ms lookahead** 限幅：
  ceiling −0.3dBFS（≈0.966），释放时间默认 80ms、可用 `set_limiter_release(ms)` 调；
  攻击即时，最后再 clamp 到 ceiling。legacy 的纯打击音流不经过它，行为不变。
- 代价是固定 **5ms 输出延迟**：`Playtest._effective_latency()` 在统一模式下加
  `AudioMix.LIMITER_LOOKAHEAD_MS`，所以判定用的 `heard_ms` 不变。
- 离线导出同样经过限幅（同一段 `_mix()`），因此导出/回放也有这 5ms 固定延迟；
  同一输入逐字节一致的性质不变。

### 2.4.4 循环点（对齐 lazer 的 `BassFlags.Loop` + `RestartPoint`）

- 做法是 **生产者反复喂同一段 PCM**，不是 ring 回绕，也不是交叉淡化。环仍是线性字节流；
  `_mix()` 只多一个原生开关：
  - `TamakiHitStream.set_loop(on)` / `TamakiHitPlayback.set_loop(on)` / `is_looped()`；
  - 打开后 `_mix()` 跳过「到曲长就停」，`_is_playing()` 也不再按长度返回 false；
  - `playhead` 继续单调增长（它本来就是混音帧计数器），GDScript 侧需要圈内位置时
    自己取模：`start + fmod(playhead - start, len)`。
- 解码侧 `AudioMix.StreamDecoder.start_loop(stream, path, rate, start_sec, length_sec)`：
  `AudioMix.decode_range()` 先 `-ss start -i src -t len` 把区间解进内存，再截断/补静音到
  恰好 `round(len × rate)` 帧；随后线程反复 `push_music_pcm()` 同一份字节。
  第 N 圈与第 N+1 圈逐字节相同，接缝没有 seek 间隙。长 loop 允许先整段进内存
  （`len × rate × 4` 字节），短 loop 与整曲循环优先用原生流。
- 采样对齐：长度按整数帧算；`-ss`/`-t` 对 PCM、OGG 实测 sample-exact
  （`tests/sfx_playback.gd` 断言区间解码 == 整段解码的同一偏移切片）。MP3 实测
  **采样对齐**（最佳 lag = 0），但 seek 后最初约 1ms 因解码器 bit reservoir/IMDCT
  状态与整段解码不是逐位相同；这不影响接缝，因为每圈推的是同一份内存字节。
  需要与整段解码逐位一致时，用 `decode_stereo()` 整段解码再切片（短文件兜底）。
- 编辑器试听用 Godot 自己的循环点，不再重开播放器：
  - `AudioStreamWAV`：`loop_mode = LOOP_FORWARD`，`loop_begin/loop_end` 是**帧**，
    任意区间都无缝；`res://` 的流是共享资源，先 `duplicate()` 再改。
  - `AudioStreamOggVorbis` / `AudioStreamMP3`：只有 `loop + loop_offset`（秒）。
    区间终点在文件结尾（±2ms）时用 `loop_offset = 起点`；否则仍退回「到点
    `_rebase_playback()` 重开」，`_native_loop_applied=false`。
- 编辑器回绕时 `_process` 只重对 `AudioClock`、音效游标和 `_play_start_*`，
  不再 `play()`；音频的接缝由引擎在采样级完成。`AudioClock` 在回绕帧看到
  播放位置回退，整曲循环回到 0、区间循环回到区间起点后重新起锚。
  统一混音的 `playhead` 是单调的，下一阶段试玩循环要在 GDScript 侧按
  `开始秒 + fmod(playhead - 开始秒, len)` 取模，不能让 `AudioClock` 直接吃单调值。
- **试玩循环已接通**：设置项 `playtest_loop`（默认关）复用谱面的 `editor.loop`。
  统一混音用 `StreamDecoder.start_loop()` 反复喂区间 PCM；`AudioClock` 吃的是
  `fmod(playhead - 起点, 圈长输出秒)` 后的圈内位置，圈号由单调 playhead 算出。
  换圈时重建 `_states`、清特效和连击，保留整局累计成绩，并把 `_sfx_anchor` 设为
  「圈号 × 圈长 + 圈内偏移」，所以 `at_sec` 跨圈单调、预排不会倒序。
  seek 到圈外按 `fposmod` 折回所在圈并重锚；暂停不跨圈。legacy 两播放器、
  回放和离线导出不循环。
- 非循环路径不变：没有循环点时 `duplicate()` 不会发生，`_audio.stream` 仍是原流；
  导出仍用整曲 `set_music()`，默认不循环，渲染字节不变。

### 2.4.5 效果链：二阶低通 + duck（对齐 lazer）

- `TamakiHitPlayback` 在统一混音**末级、前瞻限幅之前**挂一组 **RBJ cookbook 二阶低通**
  （Direct Form II transposed，左右声道各一套状态），系数按 cutoff/Q 重算。
- `set_lowpass(cutoff_hz, q)`：`q` 默认 `0.7071`（Butterworth）；`cutoff <= 0` 或
  `>= nyquist-1` 时**整段旁路**（与 `osu.Game/Audio/Effects/AudioFilter.cs` 在
  `MAX_LOWPASS_CUTOFF` 摘掉滤波器一致）。旁路路径不碰采样，输出与不接滤波器逐字节相同。
  cutoff 变化在 **15ms** 内线性斜坡，系数每 16 个采样重算一次（≈3kHz 控制率），避免 zipper noise；
  从旁路重新接入时把滤波器状态按“当前值一直保持到现在”的稳态初始化（`y[0] == x`），不产生台阶。
- `duck(volume_scale, cutoff_hz, attack_ms, release_ms)`：音量与 cutoff **同时**做线性包络；
  `unduck(release_ms)` 用恢复时长回到 `1.0` 与 `set_lowpass` 的 cutoff。默认值与 lazer
  `DuckParameters` 一致：进入 100ms、音量 0.25、cutoff 300Hz、恢复 500ms。
  lazer 用 `duckOperations` 取最深的操作做叠加；我们只有“暂停/弹窗”一种来源，
  重复 `duck` 直接重设目标（幂等），不做引用计数。
- 位置在限幅之前：duck 的音量衰减同时降低进入限幅的电平，瞬态仍由限幅兜住。
  lazer 的 duck 只作用在 track（音乐）上，这里的包络作用在**整个统一混音**上
  （暂停菜单/弹窗时本来也只有 BGM 在响）。
- 接线：`Playtest._set_paused(true)` → `duck`，`_finish_resume()` → `unduck`；
  `main.gd` 的「设置」弹窗 `visibility_changed` 对正在跑的试玩做同样的事。
  设置项「暂停压低音乐」（`App.audio_duck`，默认开）。
- 统一模式的暂停是 `stream_paused` 硬停，暂停期间没有可渲染的采样，所以暂停菜单里
  duck 的进入过程听不到；它保证的是“恢复后的第一块不带 duck 目标”，边界干净。
  真正能听到 duck 的是音乐继续播的弹窗（当前唯一入口是设置弹窗，且试玩已暂停），
  以后有非暂停的覆盖层直接调 `AudioMix.duck_playback()` 即可。
- 只覆盖统一混音：legacy 的 BGM 是 Godot 的 `AudioStreamPlayer`，没有这条原生效果链
  （legacy 暂停本来也是整段 `stream_paused`，不出声）。
- 代价：二阶低通有相位/群延迟，且随 cutoff 变化；在 15ms 内做几个八度的极快扫频
  （例如从旁路直接 `set_lowpass(300)`）会出现最多约 +6dB 的短暂扫频瞬态（可闻的“呼”声），
  由限幅兜住；duck 的 100ms 扫频没有这个问题。
- 循环与效果链：循环是生产者反复喂同一段 PCM，`_mix()` 里没有回绕分支，所以滤波器
  状态跨圈连续，接缝不会因为滤波被清空而出现台阶；只有 `seek` / `reset_music_stream`
  的块边界才 `reset_effects()`。

### 2.4.6 tempo（变速不变调）

- 统一混音的 BGM 源消费在 `mix_stream()` 里做 **WSOLA**：输出按 `p_rate_scale`
  （= `AudioStreamPlayer.pitch_scale` = `playback_rate`）加速/减速，音高不变；打击音仍按原速。
- 参数（48k 下）：窗 **30ms**（1440 帧）、合成跳距 **15ms**（720 帧，Hann 50% 叠加）、
  搜索半径 **10ms**（480 帧）；相关信号是 L/R 单声道混合后 **4× 盒式抽取**做归一化互相关，
  再在全速上做 ±4 样本精修。窗口和恒为 1，只有首尾边界按实际窗和归一化。
- **rate == 1 直接旁路**：走原来的逐样本复制/插值路径，输出与改动前逐位相同
  （已在独立工作树用 HEAD 的旧库对比：同一输入渲染 4000 帧，SHA-256 相同）。
- 位置完全由合成帧号 `k` 推导：输出第 `k×H` 帧取源 `round(k×H×rate)` 附近的波形，
  与混音块大小无关。源侧需要 `W+R`（内容时间 40ms）的前瞻；解码 ring 本来就领先约 2s，
  不增加输出延迟。算法状态约 39KB/playback（源历史 + 抽取 mono + OLA 尾），与曲长无关。
- 生命周期：
  - `_start` / `pending_seek` / `reset_at`（generation 变化）/ `reset_music_stream`
    （stream generation 变化）/ 换 ring 指针 / 速率变化 → **清空源历史、OLA 尾和位置**；
  - **循环回绕不清**：循环仍是生产者反复喂同一段 PCM，`_mix()` 没有回绕分支，
    WSOLA 状态跨圈连续（与滤波状态同样处理）；
  - underrun：环空时补静音并记一次 `get_music_underruns()`，输出帧数/播放头照常前进；
    源历史继续按时间轴消费，恢复后从当前位置继续（不倒退、不阻塞）。
  - 结尾：非循环时输出时长按 `源时长 / rate` 判停（`_is_playing()` 同式），
    否则 0.75× 会在源 22.5s 处提前停；最后一帧的窗和不足 1 时按窗和归一化，避免淡出。
- 与效果链/限幅的顺序：WSOLA 只改 **读 BGM 源** 这一层；低通 + duck 与
  5ms 前瞻限幅仍在混音之后，参数和语义不变。限幅的 5ms 延迟会计入
  `Playtest._effective_latency()`，与 1× 相同。
- GDScript 侧不需要新换算：统一模式的 `_audio_stream_rate` 仍是 `1.0`，
  `pitch_scale = playback_rate` 只作为 `p_rate_scale` 传入；`AudioClock` / `sfx_sec_for()`
  已按“输出秒 × playback_rate = 谱面秒”换算，tempo 只改变源内容的时间伸缩，
  不改变输出播放头与谱面的关系。非统一（legacy）路径继续用 ffmpeg `atempo`
  预拉伸文件，`rate==1` 时两者都退化成原值。
- 测试（`tests/sfx_playback.gd`）：
  - 440Hz 正弦在 0.75× / 1.5× 下 DFT 峰值仍为 440Hz（±2%），0.5×/2× 并入音质对照；
  - rate=1 与改动前旧库逐字节相同；512/800/4096 帧块渲染结果一致；
  - seek 后前 50ms 不含旧内容（880Hz 新流里 220Hz 分量 < 20%）；
  - 同一输入渲染两次逐字节一致；空环 underrun 计数且时间轴前进，恢复后出声。
- 已知限制：
  - **0.5× 的次低音**：35–40Hz 持续音在 0.5× 下纯音能量比约 0.80–0.94，
    比 atempo（40Hz@0.5× 只有 0.02）好，但仍不如 0.75× 以上；密集混音需试听确认。
    （报告：35Hz@0.5× 0.80、40Hz 0.94；40Hz 以上 ≥0.99。）
  - 瞬态不是无损：压缩时单样本脉冲可能整帧被跳过；5–20ms 的真实瞬态保留
    （kick 轨 width/attack 比约 0.7–2.2）。
  - 只作用于统一混音的 **流式 ring** BGM；`set_music()` 整曲离线路径仍只在 rate=1
    使用（导出走 `render_offline(..., 1.0)`）。legacy 回退不经过 WSOLA。

### 2.5 总线与限幅

- 引擎内部三档增益：`music`、`sfx`（含打击音）、`hit`（可选，用于“打击音”复选框）。GDScript 的 `HitSfx.KIND_DB` 仍按事件传入线性增益，不搬进 C++。
- 现有 `Music`/`SFX` 总线滑杆在统一引擎启用时改为调用 `AudioEngine.set_bus_gain()`；回退路径仍走 `AudioServer`（`charter/main.gd:1697-1723`）。
- Master 总线加 `AudioEffectHardLimiter`（ceiling 约 −0.3 dB），作为 BGM+打击音的最终保护；引擎内部保留当前 soft clamp 作为最后一道（`addons/tamaki_hitmix/src/tamaki_hitmix.cpp:275-279`），但不要自己做 lookahead limiter。HardLimiter 本身可能有固定 lookahead，实测后计入 `latency_ms`，不要假设为 0。
- 如果统一流放在 `Master`，Godot 的 `Music`/`SFX` 总线滑杆不再自动生效；这是第 4 阶段必须一起改 UI 的原因。

### 2.6 设备热插拔

- 第 1–4 阶段：继续用 `App` 的 1.5 秒轮询和 `AudioServer.set_output_device()`（`charter/app.gd:1005-1048`）。
- 设备变化时：
  1. 冻结时间轴，记下 `last_heard_ms`；
  2. `device_generation++`，清空解码 ring 和未消费事件；
  3. 等回调恢复并稳定 2 个 block，重新测一次 `latency_ms`；
  4. 用 `last_heard_ms` 重新锚定 `base_chart_ms`，`mix_frames = 0`；
  5. 如果 `AudioServer` 把播放器重置了，重新 `play_music` 到 `last_heard_ms`，而不是相信旧播放头。
- 试玩在切换时短暂暂停（显示“音频设备切换”）；编辑器按最后听到的拍重排音源并重开时钟，
  不要静默继续跑两个不同步的时钟。校准对话框与试玩/编辑器共用 `AudioClock` 的延迟采样。
- 第 5 阶段换 `ma_device` 时，用 `notificationCallback` 的 started/stopped/rerouted 事件替代轮询；仍然走同一套 re-anchor。

### 2.7 导出

- 目标：导出不再用 `Master` 静音 + `_render_sfx()` + ffmpeg 源文件，而是 **同一个 `AudioMixer` 的离线渲染**。
- 默认（`audio/export_engine=engine`）导出走 `AudioMix.render_wav()`：BGM 解码成 PCM、打击音事件喂进同一个调度器，
  与试玩共用同一个 `_mix()`；`legacy` 分支（源音频 + `_render_sfx()`）保留一版作为回退。
- `AudioEngine.render_offline(start_ms, end_ms, out_wav)`：
  - 不打开设备，不依赖 AudioServer；
  - BGM 解码器 seek 到 `(start_ms - offset)/1000`；
  - 打击音事件按谱面时间喂入同一个调度器；
  - 每个视频帧渲染 `round((k+1) * rate / fps) - round(k * rate / fps)` 帧，样本累加器保证不漂移；
  - 写 float32/s16 WAV，再交给 ffmpeg 和视频封装。
- 这样导出和游戏内是同一套混音、同一套截停/音量规则；同一份回放导出两次应得到字节相同的 WAV（可测试）。
- 第 3 阶段之前保留旧导出路径；用 `audio_export=legacy|engine` 开关回退。

### 2.8 BGA

- `preview_3d._update_video()` 已经用 `beat` 计算目标秒数（`charter/preview_3d.gd:1664`）；时钟统一后不需要改公式，只需要：
  - `seconds = (heard_ms - offset + video_offset) / 1000`（与现在 `chart_ms` 一致）；
  - `speed_scale = playback_rate`（已有，`charter/preview_3d.gd:1659-1660`）；
  - 播放中 seek 阈值从 0.20s 降到 0.08–0.10s，减少可见漂移；编辑器保持 0.20–0.25s，避免频繁 seek；
  - 暂停/恢复仍走 `set_video_paused`（`charter/preview_3d.gd:1629-1633`），恢复时强制 seek 一次。
- 视频显示延迟是另一条链路：先用 0 补偿，等第 5 阶段的 loopback/拍手测试测出常量后再加 `VIDEO_LATENCY_MS`，不要拍脑袋。

### 2.9 回退与平台

- 新引擎只在扩展存在、且设置开关为 `unified` 时启用；默认已是 `unified`，`legacy` 完整走现有
  `AudioStreamPlayer` + `AudioClock` 路径。
- 已实现的开关（`project.godot` 的 `[audio]`）：
  - `engine = "unified" | "legacy"`（默认 `unified`；`legacy` 保留一版回退）
  - `export_engine = "engine" | "legacy"`（默认 `engine`；`legacy` 保留一版回退）
  - 命令行覆盖：`godot --path . -- --audio-engine=legacy`、`-- --audio-export=legacy`。
- 统一模式要求 ffmpeg 能解码该音频；失败时自动退回 legacy，并写一条 `_add_log`。macOS/Android/Web 仍走现有路径，不把统一引擎做成硬依赖。

## 3. 候选对比

评分 1–5，5 最好；“接入成本”5 = 最省事。权重按本仓库需求：单时钟 20%、许可 10%、解码 15%、延迟 15%、设备 15%、接入成本 15%、维护 10%。

| 方案 | 单时钟 | 许可 | 解码 | 延迟 | 设备/热插拔 | 接入成本 | 维护 | 加权 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| A. Godot 设备 + 自研统一 `_mix()` + miniaudio 仅解码 | 5 | 5 | 4 | 3 | 3 | 4 | 4 | **4.00** |
| B. 完整 miniaudio（device + decoder） | 5 | 5 | 4 | 5 | 5 | 2 | 5 | **4.40** |
| C. SDL3 audio（+ 自研解码/SDL_mixer） | 5 | 5 | 2 | 4 | 5 | 2 | 5 | **3.95** |
| D. SoLoud | 4 | 5 | 4 | 3 | 2 | 2 | 2 | **3.15** |
| E. 不合并，只修现有双播放器时钟 | 1 | 5 | 5 | 3 | 3 | 5 | 4 | **3.50** |

> B 的分数最高，但它是“终态”，不是“第一步”：设备线程、热插拔、平台后端、独占模式都要一次做完，首步风险远高于 A。A 是风险调整后的首选；B 是测量不达标时的备选。

### 3.1 A：Godot 设备 + 自研统一混音 + miniaudio 仅解码（首选）

- 许可：Godot MIT；miniaudio 公有领域或 MIT-0（<https://miniaud.io/>）；stb_vorbis 公有领域/MIT。
- 解码：miniaudio 内置 WAV/MP3/FLAC；OGG Vorbis 通过 `extras/stb_vorbis.c`（miniaudio 文档明确 Vorbis 不是内置，需要单独 include）；M4A/AAC/OPUS 继续走现有 ffmpeg 转 OGG。
- 延迟：与现在同一个 Godot/PipeWire/ALSA/WASAPI 路径；不会比现在更差，也不会凭空变好。现有数字：`output_latency=10` 约 39ms、`=3` 约 12ms、PipeWire 下限约 13.6ms（`docs/media-and-audio.md:133`）。
- 设备：Godot 现有轮询/切换；没有独占模式。够用就先不换。
- 成本：只需在扩展里加 decoder + ring + 统一 `mix()`；不改 Godot 的 device/bus 生命周期。`MA_NO_DEVICE_IO` 可以完全关掉设备后端，不链接 ALSA/Pulse。
- 维护：Godot 和 miniaudio 都活跃；升级 Godot minor 本来就要重编扩展（`addons/tamaki_hitmix/README.md:69`）。

### 3.2 B：完整 miniaudio（备选/终态）

- 许可、解码同上；设备后端覆盖 WASAPI（shared/exclusive）、ALSA、PulseAudio、JACK、CoreAudio、AAudio 等；有 `ma_device` 通知回调（started/stopped/rerouted）。
- 延迟：Windows 独占和 ALSA 直连可能明显低于 Godot；PipeWire 仍受服务端下限约束。必须用第 5 节的 loopback 证明，不要按理论值承诺。
- 成本：设备枚举/持久化、热插拔、格式协商、错误恢复、与现有 `App` 设置/UI 对接；如果同时保留 Godot 路径，还要两套测试。建议只在 A 的测量不达标时启用。
- 风险：设备线程与 Godot 的音频线程二选一；切换期间时钟必须冻结/重锚；Windows 独占会让其他应用没声音，不能默认开。

### 3.3 C：SDL3 audio（第二备选）

- 许可：zlib（SDL3 和 SDL_mixer 3）。
- 设备：SDL3 的“逻辑设备”很好，默认设备变化会自动迁移，热插拔事件完整；这是它相对 miniaudio 的最大优势。
- 解码：SDL3 audio 本身只有 `SDL_LoadWAV`，没有通用解码；要额外带 SDL_mixer 3（zlib，要求 SDL ≥ 3.4）。SDL_mixer 3 的混音器与我们“采样级预排 + 6/32 声部”语义不一致，仍然要自己写混音。
- 成本：引入 SDL 运行时/静态库、初始化/事件循环、Android/Web 打包差异；对只有 Linux/Windows 原生库的现状来说，收益主要是热插拔，不值得先做。
- 结论：如果将来 miniaudio 的设备层在 Windows 上出问题，SDL3 是备选；不是现在的首选。

### 3.4 D：SoLoud（不建议）

- 许可：ZLib/LibPNG；解码 WAV/OGG/MP3/FLAC（stb_vorbis、dr_mp3、dr_flac）。
- 问题：稳定版下载停在 `soloud_20200207`，开发仓库更新慢；它是“引擎”，有自己的线程、voice、bus、filter，但没有与 `push_hit_at` 等价的、以采样帧为目标的预排接口。AUTO/编辑器预排需要采样级落点，接进来仍要自己写调度，等于多背一个引擎。
- 设备热插拔/默认设备迁移也不如 SDL3/miniaudio 完整。
- 结论：不选。

## 4. 迁移步骤

| 阶段 | 目标 | 开关 | 行为变化 | 测试 | 回退 |
|---|---|---|---|---|---|
| 0 | 建立基线 | 无 | 无 | loopback/录音，记录第 5 节数字 | 不需要 |
| 1 | 暴露精确采样计数 | `--audio-debug` | 只多日志 | `tests/sfx_playback.gd` + 帧差日志 | 删 getter/日志 |
| 2 | BGM 解码进扩展 | `audio_decoder=engine` | BGM 仍单独播放，但由我们的 decoder 喂 | 时长/seek/格式 A/B | 切回 `godot` |
| 3 | 统一混音 | `audio/engine=unified`（默认） | 一个播放器混 BGM+打击音 | 采样对齐、32 声部、seek | 切回 `legacy` |
| 4 | 时钟/总线/设备/导出/BGA | 默认 Linux/Windows | 判定、音量、导出、BGA 全走新时钟 | 全套 + 导出确定性 | 分项开关 |
| 5 | 可选换设备 | `audio_device=miniaudio` | 只有测量不达标才开 | loopback/热插拔/独占 | 切回 `godot` |

> 阶段 1 已完成（`--audio-debug` 每帧 CSV，见 5.6）。阶段 2/3 本轮已把统一模式做成
> **流式解码 + 统一混音 + 确定性导出**：
>
> - 原生层：`TamakiHitStream` 在同一个 `TamakiHitPlayback::_mix()` 里混 BGM 和打击音，
>   只有 `get_mix_frames()` 一个计数器；新增 `start_offline()` / `render_offline(frames)`，
>   导出走同一段 `_mix()`。
> - 流式 BGM：`set_music_stream(rate, seconds)` 分配固定 ring，`push_music_pcm()` 由
>   `AudioMix.StreamDecoder` 的解码线程喂；`get_music_resident_bytes()` 可断言常驻 PCM
>   只有 ring 大小。整曲 `set_music()` 只留给离线导出。
> - FFT/声像/限幅：`get_amplitudes()`（258 个 float）、`push_hit*` 的 `pan`、
>   5ms 前瞻限幅（见 2.4.1–2.4.3）。
> - 开关：`audio/engine="unified"|"legacy"`（默认 `unified`）、`audio/export_engine="engine"|"legacy"`
>   （默认 `engine`），命令行 `-- --audio-engine=legacy` / `-- --audio-export=legacy` 可临时回退。
> - 阶段 4 已切默认：试玩/编辑器/校准三处都走 `AudioClock`；试玩统一路径只有一个
>   `TamakiHitPlayback`（`_hit_player` 与 `_audio` 是同一节点）；编辑器设备切换按最后听到的拍重排；
>   默认导出走 `AudioMix.render_wav()`。
> - 平台回退：原生扩展或 ffmpeg 缺失时自动退回原来的两播放器/旧导出，不改产品行为。


### 阶段 0：先测量，不改代码

- 用第 5 节的方法测当前版本的端到端延迟、抖动、BGM/打击音相对偏移、设备切换、导出音画偏移。
- 现有文档里的 12/39/13.6ms 是驱动报告/设置值，不是录音测出的端到端值（`docs/media-and-audio.md:133`）；新基线必须自己录。
- 记录到 `docs/testing.md` 的“音频延迟与时钟基线”表（见 5.6）。

### 阶段 1：暴露 `_mix()` 的采样计数（第一步）

具体改动：

1. `addons/tamaki_hitmix/src/tamaki_hitmix.h`
   - 在 `TamakiHitPlayback` 增加 `int64_t get_playhead_frames() const;`。
2. `addons/tamaki_hitmix/src/tamaki_hitmix.cpp`
   - `_bind_methods()` 绑定 `get_playhead_frames`（现有 `_get_playback_position` 只返回秒，见 `addons/tamaki_hitmix/src/tamaki_hitmix.cpp:90-92`）；
   - 实现返回独立的 `mixed_frames` 计数：回到 `_mix()` 里按 `p_frames` 累加，`_start`/seek/`reset_at` 后归零。不要直接返回 `playhead`——那个值会被 seek 跳到目标位置，不是“实际混出的帧数”。
3. `tests/sfx_playback.gd`
   - 在现有原生层测试里读两次 `get_playhead_frames()`，断言帧增量 ≈ 经过时间 × mix_rate（±20%）。无头 Dummy 驱动按 4096 帧的块出帧，50ms 窗口可能一格都不走，所以窗口取 1s。
4. `charter/playtest.gd`
   - 仅在 `--audio-debug` 下，每 250ms 记录：
     - `bgm_frames = round(_audio.get_playback_position() * mix_rate)`
     - `hit_frames = _hit_player.get_stream_playback().get_playhead_frames()`（`AudioStreamPlayer.get_stream_playback()` 能拿到当前 playback；为空时跳过）
     - `Δ = bgm_frames - hit_frames`
     - `_clock.clock_ms`、`AudioServer.get_output_latency()`、`get_time_since_last_mix()`
   - 写 `user://audio_debug.csv`，不改变任何播放/判定逻辑。

验证：

- `godot --headless --path . --script res://tests/sfx_playback.gd` 通过；headless 下 dummy 音频可能不推进，帧数断言要像现有测试一样等到真的出帧（`tests/sfx_playback.gd:541-549`）。
- 真实窗口跑 60 秒 AUTO 谱：`Δ` 在起播后应稳定在 0 或一个 block 内；如果 `Δ` 单调漂移，说明两个播放头确实不同步，阶段 3 有明确收益。
- 切换一次输出设备，观察 `Δ` 是否跳变；这是阶段 4 的设备测试输入。

回退：只增 getter 和调试日志；关掉 `--audio-debug` 即恢复。没有声音/判定变化。

**第一步建议就到这里，不要顺手改时钟。** 先把“差多少”测出来，再决定统一混音的验收阈值。

### 阶段 2：BGM 解码进扩展（已实现，走 ffmpeg 管线）

- 原方案考虑 `ma_decoder` + `stb_vorbis`；实际实现复用现有 `MediaIO`/ffmpeg，避免新增依赖：
  - `AudioMix.StreamDecoder` 在独立线程里读 `ffmpeg -f s16le -ac 2 -ar <mix_rate> pipe:1`；
  - 输出写进 `TamakiHitStream` 的固定 SPSC ring（0.25–2 秒），`_mix()` 只读；
  - `seek` 走 `reset_music_stream()` + `-ss` 重开；generation 让旧线程的推送自动失效。
- 因此格式上限仍是 ffmpeg 能解的格式（含转码缓存），不承诺“库内解码”。
- 格式策略：与 `AudioMix.decode_stereo` 相同——解析后的路径直接交给 ffmpeg，
  M4A/AAC/OPUS/WebM 等沿用现有转码缓存；超过 64MB 的 WAV 也不再需要先转 OGG。
- 测试（已覆盖）：
  - 10 分钟数据推过 ring 后 `get_music_resident_bytes()` 仍等于 ring 大小；
  - 环空时 `get_music_underruns()` 增长且 `_mix()` 输出静音而不是卡住；
  - 实时统一路径在 headless 下 `resident ≤ 2MB`、`underruns ≤ 2`。
  - 未做：每种格式与 Godot 解码的互相关对比（留给阶段 4 的真机回归）。
- 回退：`audio/engine=legacy` 立即回到现有两个 `AudioStreamPlayer`。

### 阶段 3：统一混音（核心）

- 把 `TamakiHitPlayback` 的 voice/event/ring 逻辑抽成 `AudioMixer`（纯 C++，不依赖 Godot 音频对象），由 `TamakiAudioPlayback::_mix()` 调用：
  - `AudioMixer::set_music_source(MusicDecoder*)`；
  - `AudioMixer::push_hit / push_hit_at / cut / reset`；
  - `AudioMixer::mix(float* interleaved_or_AudioFrame*, frames)`；
  - `AudioMixer::get_mix_frames()`。
- 试玩/编辑器只保留 **一个** `AudioStreamPlayer`（走 `Master` 或新建 `Game` 总线），不再有 `_hit_player`；`HitSfx` 的 `play/play_at` 改成调用 mixer。
- 删除 `_start_hit_player()`（`charter/playtest.gd:1431-1461`）和 `HitSfx._ensure_native_player()`（`charter/hit_sfx.gd:242-250`）在统一模式下的使用；回退模式保留。
- 预排映射：
  - `push_hit_at` 的 `at_sec` 直接是 `timeline` 秒（从本段起点算），不再乘 `AudioServer.get_mix_rate()` 后与另一个播放头比较（替换 `addons/tamaki_hitmix/src/tamaki_hitmix.cpp:359-366`）；
  - `_pump_sfx` 仍按 1 秒窗口推送，但目标改为 `engine_frames_for_chart_ms()`；
  - seek 时 `reset` 同时清 BGM decoder ring、hit sched、voices。
- 测试（关键）：
  - 生成一条测试 BGM，在已知采样帧放一个 click；同一帧 `push_hit_at` 一个短音；用 `AudioEffectCapture` 抓 Master，断言两个 onset 相差 0 帧（允许 1 帧舍入）。
  - 6 声部同采样、32 声部满、cut、seek 后旧预排不响；复用现有 `tests/sfx_playback.gd:355-515` 的断言，改成统一流。
  - 2x `stream_rate` 下预排仍落在同一谱面时刻；`p_rate_scale` 只作用于 BGM 解码，hit voice 保持原速，和现有“打击音固定原速”的语义一致（`addons/tamaki_hitmix/README.md:67`）。
  - 倍速预排（已实现）：`push_hit_at` 的 `at_sec` 是播放头的输出时间（帧 / mix_rate），谱面秒按 `playback_rate` 换算，不再用 `_audio_stream_rate`；统一流与预拉伸路径的打击层播放头都按输出帧推进，所以非 1× 不再关闭预排。legacy 回退（没有预拉伸文件、只有 `pitch_scale`）仍只在 `rate == stream_rate` 时预排（`charter/playtest.gd` `sfx_sec_for()`，`tests/sfx_playback.gd` 覆盖 1.5×/0.75×）。
- 回退：`audio_engine=legacy` 恢复两个播放器。

### 阶段 4：时钟、总线、设备、导出、BGA

- `core/audio_clock.gd` 改成薄封装：读 `AudioEngine.get_mix_frames()` / `get_heard_ms()`；保留 `clock_ms` 单调和 seek 对齐，但删除 250ms 中位数冻结逻辑（它原本是为了对抗驱动噪声；单计数器不需要）。
- `charter/main.gd:2395-2397` 和 `charter/calibration_dialog.gd:157-161` 改用同一个封装，消灭 I2。
- `_setup_audio_buses()`（`charter/main.gd:1697-1706`）加 Master `AudioEffectHardLimiter`；`_set_bus_volume()` 在统一模式下调用引擎增益，回退模式走 `AudioServer`。
- 设备切换：接 `audio_device_changed`，按 2.6 冻结/重锚；编辑器也接，不再只有试玩（当前 `charter/playtest.gd:335-338`）。
- 导出：`core/video_export.gd` 改用 `AudioEngine.render_offline()`；删除或保留 `_render_sfx()` 作为回退（`core/video_export.gd:398-405`）；不再全局静音 Master（`core/video_export.gd:221-223`）。
- BGA：按 2.8 调整 seek 阈值；时钟统一后 `beat` 自动来自 `heard_ms`。
- 测试：
  - `tests/test_runner.gd` 的 `test_audio_clock*`（`tests/test_runner.gd:309-317`）改成 fake engine frames；
  - `tests/replay_integration.tscn` 回放/导出；
  - 导出同一回放两次，WAV 字节一致；ffprobe 时长与预期差 < 1 帧；
  - 设备切换/暂停恢复/seek 的端到端脚本（第 5 节）。
- 回退：`audio_clock=legacy`、`audio_export=legacy`、`audio_engine=legacy` 三项独立。

### 阶段 5：可选，换设备层

- 只有阶段 0/4 的测量显示 Godot 设备层不达标（例如 Windows 需要独占、热插拔恢复 > 500ms、PipeWire 之外延迟仍高）才做。
- 在 `AudioMixer` 外面加 `AudioDevice` 接口，实现 `GodotDevice`（现在的 `_mix`）和 `MiniaudioDevice`（`ma_device` data callback 调同一个 `mix()`）。
- 用 `ma_device` 的通知回调做 started/stopped/rerouted；设备枚举/持久化接到 `App` 的设置。
- 不要默认开独占；独占只作为用户选项，并在失败时自动回 shared。
- 回退：`audio_device=godot`。

## 5. 测量方案

### 5.1 三种测量，别混用

| 方法 | 测什么 | 不测什么 |
|---|---|---|
| `AudioEffectCapture` 抓 Master | 混音内部对齐、underrun、BGM/打击音相对偏移 | 设备/DAC/驱动延迟；headless dummy 驱动下数值不可当硬件结论 |
| 虚拟 sink monitor / WASAPI loopback 录音 | 应用输出到系统混音的数字端到端延迟 | DAC/ADC/扬声器 |
| 物理 loopback 线 / 麦克风录音 | 真正的端到端（含 DAC/ADC/扬声器） | 精确到 sub-ms（受麦克风/环境限制） |

现有 `tests/sfx_playback.gd` 用的是 `AudioEffectCapture`（`tests/sfx_playback.gd:29-32`），它只能证明“到了总线”，不能证明“到了扬声器”；`docs/testing.md:85` 也明确写了“不验证扬声器或耳机的实际输出”。

### 5.2 测试信号

- 用一条已知 BGM：在 0.5s、1.0s、1.5s… 放短 click（或直接用 `audio/demo_click.wav`），同时在这些时刻 `push_hit_at` 一个短音。
- 起播后丢弃前 2 秒，避免设备预热/ring 预填。
- 记录 30–60 个事件；每个事件有“计划帧”和“录音 onset 帧”。

### 5.3 Linux

数字 loopback（推荐先做）：

```bash
# 查看当前 sink；应用输出到哪个 sink，就录它的 monitor
pactl list short sinks

# PulseAudio/PipeWire 兼容层
parec --device=<sink_name>.monitor --format=float32le --rate=48000 --channels=2 \
  --raw > /tmp/opencode/audio_loopback.raw

# 或者 PipeWire 原生
pw-record --target <sink_name> --format f32 --rate 48000 --channels 2 \
  /tmp/opencode/audio_loopback.wav
```

物理 loopback：

```bash
# 输出接输入；用实际声卡设备名
arecord -D hw:<card>,<device> -f FLOAT_LE -r 48000 -c 2 -t wav \
  /tmp/opencode/audio_physical.wav
```

### 5.4 Windows

- 首选物理 loopback（3.5mm 输出到输入）或 USB 声卡 loopback，最接近真实端到端。
- 数字 loopback 可用 VB-Cable / “立体声混音”（Stereo Mix）：
  ```bat
  ffmpeg -f dshow -i audio="CABLE Output (VB-Audio Virtual Cable)" -ac 2 -ar 48000 ^
    -y C:\temp\audio_loopback.wav
  ```
- WASAPI 独占模式下很多 loopback 方案会失效；独占测试用物理 loopback，并记录“其他应用是否被静音”。
- 注意：`get_output_latency()` 在 Windows/PipeWire 上本身有 29–58ms 抖动（`docs/limitations.md:29`），不要把它当基准真值。

### 5.5 分析

对录音做 onset 检测或与参考 click 做互相关：

```python
import numpy as np

rate = 48000
x = np.fromfile("/tmp/opencode/audio_loopback.raw", dtype=np.float32).reshape(-1, 2)
mono = x.mean(axis=1)
# 简单 onset：超过峰值 10% 的第一个样本；正式测量建议用互相关
peak = np.max(np.abs(mono))
idx = np.where(np.abs(mono) > peak * 0.1)[0]
# 按事件窗口切分，算每个 onset 与计划帧的差
```

正式记录建议用互相关，抗噪声更好：

```python
# ref 是计划 click 的参考波形；对每个窗口做 np.correlate，取最大峰位置
# latency = (onset_sample - planned_sample) / rate * 1000
```

每次至少记录：

- `median`、`P95`、`P99` 端到端延迟（ms）；
- 去趋势后的 `jitter`（ms，标准差/P95）；
- 10 分钟线性回归的 `drift`（ppm）；
- `BGM-hit offset`（帧，来自 `AudioEffectCapture`，不是录音）；
- `underruns/min`；
- seek 到 10 个位置的 `seek_error_ms`；
- 设备切换的 `gap_ms` 和切换后 `offset_ms`；
- 导出视频的 `audio_video_offset_ms`（用 ffprobe + click 检测）。

### 5.6 基线记录表（写进 `docs/testing.md`）

每次改音频后端/驱动/缓冲后追加一行。本轮用真实窗口 + 真实设备跑 60 秒 AUTO，
`--audio-debug` 每帧写 `user://audio_debug.csv`（列：`t_ms,hit_frames,bgm_frames,clock_ms,
latency_ms,tslm_ms,mix_rate,playing,mix_blocks,block_frames,max_gap_ms`）：

```bash
godot --path . --script res://tests/audio_baseline.gd -- --seconds=60
```

- `BGM-hit 偏移` = `bgm_frames - hit_frames` 的分布（两个播放头相对位置，不是录音 onset）。
- `抖动` = 原生层记录的最大块间隔，对比名义块周期 `block_frames / mix_rate`。
- `漂移` = `hit_frames` 对时间的线性拟合斜率 / mix_rate。
- `中位延迟/P95` 是 `AudioServer.get_output_latency()` 的驱动报告值；**不是**端到端录音延迟（本轮没做 loopback）。

| 日期 | OS/内核 | 音频服务器/后端 | 设备 | buffer ms | mix rate | 版本/commit | 中位延迟 | P95 | 抖动 | 漂移 ppm | BGM-hit 偏移 | 设备切换 gap | 导出 A/V 偏移 |
|---|---|---|---:|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 2026-12-05 | Linux 7.2.15 / Pop!_OS | PipeWire 1.0.3（PulseAudio API 35） | USB Samsung USBC Headset analog-stereo | 3 | 48000 | `feat/audio-stage2-1205`（基于 a521181） | 12.35（驱动报告） | 14.90（驱动报告） | 最大块间隔 11.75ms / 周期 10.67ms（+1.09ms） | −1.2 | +128 帧 = +2.67ms（BGM 领先，57s 内恒定） | 未测 | 未测 |
| 2026-12-05 | Linux 7.2.15 / Pop!_OS | PipeWire 1.0.3（PulseAudio API 35） | USB Samsung USBC Headset analog-stereo | 3 | 48000 | `feat/audio-unified-default-1205`（基于 7809fbc） | 12.51（驱动报告） | 15.33（驱动报告） | 最大块间隔 11.74ms / 周期 10.67ms（+1.07ms） | −2.04 | 0 帧（35978 行全为 0） | 未测 | 未测 |

默认统一后的实测（60 秒，57.23 秒有效数据、35978 行；显式带 `--audio-debug`，未加 `--audio-engine=`，走项目默认）：

- `Δ = bgm_frames - hit_frames` **全程 0**（min = median = max = 0，35978 行无一行非零）。统一路径只有一个 `TamakiHitPlayback`，BGM 与打击音没有第二个播放头可偏。
- 块周期 **512 帧 / 10.667ms @48k**（约 93.7 块/秒），最大块间隔 11.742ms，回调抖动峰值约 1.07ms。
- 音频帧对墙钟漂移 **−2.04 ppm**（`hit_frames` 对 `t_ms` 线性拟合斜率 47999.90 帧/秒）。
- `AudioClock` 比混音位置慢 **中位 17.6ms**（`clock_ms - bgm_ms`，−23.6…+2.1ms），符合“听到位置 = 混音位置 − 延迟”；驱动报告延迟中位 12.51ms、P95 15.33ms（min 9.38 / max 18.21）。
- 限幅 lookahead 已计入 `_effective_latency()`；该轮 CSV 不含 underrun 列，离线用例在正常运行下为 0–1 次（验收阈值 ≤2）。
- 设备切换 gap 与导出 A/V 偏移未做硬件测量；设备重锚由 headless 用例覆盖（试玩统一路径 + 编辑器），导出确定性由两次离线 WAV 字节一致覆盖。

上一轮 `feat/audio-stage2-1205`（legacy 默认）实测补充（60 秒，57.26 秒有效数据、43011 行）：

- `Δ = bgm_frames - hit_frames` 全程恒为 **+128 帧（2.67ms）**，min = median = max，没有随时间增大；两个播放头确实相差不到一个块，但**固定偏 2.67ms**（I1 的直接证据）。
- 块周期 **512 帧 / 10.667ms @48k**（93.74 块/秒），最大块间隔 11.75ms，即回调抖动峰值约 1.09ms。
- 音频帧对墙钟漂移 **−1.2 ppm**；`AudioClock` 斜率 999.9985 ms/s（−1.5 ppm）。
- `AudioClock` 比 BGM 播放头慢 **中位 15.7ms**（`clock_ms - bgm_ms`，−21.6…−4.7ms）：这是“听到的位置 = 混音位置 − 延迟”的预期差值，不是漂移。
- 同一台机器再跑 10 秒 `--audio-engine=unified`：`Δ ≡ 0`（2134 行全部为 0），默认 sink 的 monitor 录音峰值 0.888、RMS 0.049，说明统一流确实出了声。统一模式不再有“两个播放头”；剩下的只是混音位置与听到位置的固定延迟。
- 设备切换 gap 与导出 A/V 偏移本轮未测：前者在统一模式的 headless 用例里只验证“重锚后仍在放、不崩”，后者只有离线 WAV 的字节确定性。

本轮（`feat/audio-stream-fft-1205`）**离线/headless** 验证，不是硬件基线：

| 项 | 实测 |
|---|---|
| 流式 BGM 常驻 PCM（10 分钟曲目） | 384,000 字节（2s @48k 立体声 s16），推送 600s 后不变 |
| underrun | 生产保持领先时 0 次；环空时按 block 增长并补静音 |
| FFT 1kHz 正弦 | 峰值 band 10/256（bin 21.3，±1 内），L/R 峰值 0.483（幅度 0.5） |
| FFT 幅度线性 | 50% 幅度的 band 幅度约为 1.0 的 0.52 倍 |
| pan | −1 右声道 0，+1 左声道 0，0 与旧四参数调用逐字节相同 |
| Master limiter | 满幅 BGM + 满幅打击音峰值 0.958（ceiling −0.3dB），正常音量仅延迟 5ms（差异 < 0.01） |
| 导出确定性 | 同一回放两次 WAV 字节一致（见 `tests/sfx_playback.gd`） |

本轮（`feat/audio-effects-1205`）离线/headless 实测（48k，`tests/sfx_playback.gd`）：

| 项 | 实测 |
|---|---|
| 300Hz 低通 × 1kHz 正弦（稳态 RMS） | **−21.0 dB**（dry 0.3535 → wet 0.0316；理论 −20.9dB） |
| 300Hz 低通 × 1kHz 方波（>2kHz 频段能量） | **−43.0 dB**（0.2681 → 0.0019） |
| 旁路（cutoff=0 / −50 / nyquist−1） | 与未接滤波器**逐字节相同** |
| 关低通后（15ms 斜坡结束） | 尾部与干声**逐字节相同** |
| duck（0.25、300Hz、100ms 进入、500ms 恢复） | 电平 **−32.8 dB**；进入/恢复相邻采样差 < 0.12（1kHz/0.5 幅正弦本身 0.065） |
| 暂停→恢复 | 接缝处相邻采样差 < 0.12，滤波状态不被重置 |


本轮（`feat/audio-tempo-1205`）tempo 离线/headless 实测（48k，`tests/sfx_playback.gd` + 探针指标脚本）：

| 项 | 实测 |
|---|---|
| 440Hz 正弦 @0.75× / 1.5× | DFT 峰值 440Hz（±2%），与 1× 同音高 |
| rate=1 与 HEAD 旧库 | 同一输入 4000 帧渲染 SHA-256 相同（逐字节） |
| 块大小 512 / 800 / 4096 帧 | 输出逐字节相同 |
| 同一输入渲染两次 | 逐字节相同 |
| seek（220Hz→880Hz） | 前 50ms 880Hz 峰值正确，220Hz 分量 < 20% |
| underrun（率 0.75×，空环） | 计数 +1、补静音、playhead 照常前进；推数据后恢复出声 |
| 循环（rate=1） | 既有用例仍断言第 2/3 圈逐字节相同、无 underrun |
| CPU（release，30s 素材，扣除 rate=1 基线） | **4.4–4.5ms / 输出秒 ≈ 220× 实时**（0.5×/1.5× 同量级） |

与 `/tmp/opencode/tempo/report.md` 的 WSOLA（30/10/4，44.1k）对照（music 30s / click 12s）：

| rate | 指标 | 本实现（48k） | 报告 WSOLA |
|---|---|---:|---:|
| 0.5 | LSD / env_r_best / flux_r_best | 5.34 dB / 0.958 / 0.628 | 6.23 / 0.961 / 0.672 |
| 0.5 | centroid | 0.977 | 0.971 |
| 0.75 | LSD / env_r_best / flux_r_best | 2.93 dB / 0.960 / 0.643 | 4.12 / 0.962 / 0.698 |
| 0.75 | centroid | 0.997 | 0.991 |
| 1.25 | LSD / env_r_best / flux_r_best | 6.08 dB / 0.945 / 0.656 | 4.03 / 0.949 / 0.729 |
| 1.25 | centroid | 0.999 | 0.995 |
| 2.0 | LSD / env_r_best / flux_r_best | 7.19 dB / 0.914 / 0.603 | 6.47 / 0.903 / 0.662 |
| 2.0 | centroid | 0.983 | 0.974 |
| click 0.5 | LSD / width / attack | 3.04 dB / 1.92 / 2.20 | 2.88 / 1.97 / 2.2 |
| click 2.0 | LSD / width / attack | 4.86 dB / 0.95 / 1.10 | 3.37 / 0.72 / 1.1 |

- 1.25×/2.0× 的 LSD 比报告高约 2dB，主要是本实现多了 5ms 前瞻限幅，
  指标脚本的 LSD 只允许 ±1 个 5.86ms 帧对齐；flux/env 与报告同量级。
- 0.5× 的 LSD 反而更好，但 35–40Hz 持续低音的能量纯度仍是已知弱点（见 2.4.6）。
- Windows：Linux 侧交叉编译（mingw，静态运行库）出 2 个 DLL；在隔离 wine prefix +
  `use_custom_user_dir` 的 CJK `user://` 下，`render_offline(24000, 0.75)` 的
  440Hz 峰值 440Hz、24000 帧、underrun 0。


初始回归阈值建议（先松后紧）：

- 中位延迟比基线 +3ms 或 P95 +5ms 视为回退；
- 10 分钟漂移 > 10ppm；
- BGM-hit 相对偏移 > 1ms（48 帧）或随时间单调增大；
- 10 分钟内 underrun > 0；
- 设备切换 gap > 200ms 或切换后偏移 > 5ms；
- 导出 A/V 偏移 > 1 帧。

这些是**手工**基线，CI 没有真实声卡，不能作为合并门禁；CI 只跑 `AudioEffectCapture` 的相对对齐和单元测试。

### 5.7 不要相信的数字

- `AudioServer.get_output_latency()`：驱动报告值，PipeWire 上 29–58ms 抖动（`docs/limitations.md:29`）；只用于起播固定补偿。
- `get_time_since_last_mix()`：可能为负（`core/audio_clock.gd:6-7` 的注释）；只用于 UI 插值，不用于判定锚定。
- `AudioEffectCapture`：抓的是设备之前的混音缓冲；headless 下是 dummy 驱动，不能证明扬声器延迟（`tests/sfx_playback.gd:29-32`、`docs/testing.md:85`）。
- 单次测量：至少 30 个事件，报中位数/P95，不报“某一次 8ms”。

## 6. 风险清单

| 编号 | 风险 | 影响 | 缓解/测试 |
|---|---|---|---|
| R1 | Vorbis 时长：miniaudio 的 `ma_decoder_get_length_in_pcm_frames()` 对 Vorbis 返回 0 | 进度条/结束判定/导出长度错 | 用 stb_vorbis 的 `stream_length_in_samples` 或 Godot `AudioStreamOggVorbis.get_length()`/ffprobe 取时长；阶段 2 单测 |
| R2 | Vorbis seek 精度：stb_vorbis seek 可能不精确 | seek 后 BGM 与打击音偏几毫秒 | 测 10 个位置；超过 5ms 就预滚解码或改用 libvorbisfile；保留 Godot 路径回退 |
| R3 | 重采样质量：miniaudio 默认线性重采样可能不如 Godot 的 cubic | 44.1k 音乐听感/高频差异 | 44.1k→48k AB 盲听 + 频谱/互相关；必要时用 ffmpeg `aresample` 预处理或换高质量重采样 |
| R4 | MP3 gapless/encoder delay | 时长和 seek 有几十 ms 偏差 | 用 dr_mp3 的 gapless 元数据；和 Godot 播放位置对比；测试首尾 |
| R5 | 大 WAV 内存 | 旧逻辑转 OGG 是为了避免 110MB 常驻（`core/media_io.gd:236-238`） | **已缓解**：统一实时模式改成 0.25–2s SPSC ring，内存与曲长无关；离线导出仍整曲，但只用于一次渲染 |
| R6 | 设备切换/拔出：AudioServer 可能重置播放器或停音频线程 | 时钟停走/两个播放头分叉/ALSA 退出 | 冻结+重锚；设备 generation；试玩短暂暂停；测 unplug/replug（`docs/media-and-audio.md:136`） |
| R7 | 导出静音：全局 Master mute 是副作用 | 导出失败/取消后可能残留静音 | 新路径用离线渲染，不碰 Master；旧路径确保所有返回路径恢复；测取消/失败 |
| R8 | 导出确定性：墙钟/设备状态混入 | 同一回放导出两次不一致 | 离线帧驱动 + 样本累加器；WAV 哈希对比 |
| R9 | BGA：视频解码/显示延迟、0.2s seek 阈值 | 音画可见错位，倍速下更明显 | 统一时钟；阈值 80–100ms；0.5/1/1.5/2x 测试；必要时加固定 `VIDEO_LATENCY_MS` |
| R10 | `AudioEffectCapture` 失效/不可用 | 测试误判为通过 | 只用于相对对齐；硬件延迟用 loopback；headless 跳过并标注 |
| R11 | Windows 独占模式 | 其他应用静音、格式不支持、切换失败 | 默认 shared；独占作为选项；失败自动回 shared；物理 loopback 测 |
| R12 | GDExtension ABI/升级 | Godot minor 升级后扩展加载失败 | 现有规则：每次升级重编（`addons/tamaki_hitmix/README.md:69`）；CI 固定 4.7.2 |
| R13 | 平台覆盖 | macOS/Android/Web 无原生库 | 保留 Godot 回退；不要在无扩展平台启用统一引擎 |
| R14 | 音频线程安全 | 解码 ring 溢出、bank 换引用、seek 竞态 | SPSC + atomic generation；回调不分配/不加长锁；压力测试（32 声部+连续 seek） |
| R15 | 采样率/声道变化 | 用户改 mix rate 或设备只支持 44.1k | 引擎按 `AudioServer.get_mix_rate()` 重建；设备切换时重新协商；测 44.1/48k |
| R16 | 音量/总线 UI 不再生效 | 滑杆失效或音量跳变 | 统一模式把 `_set_bus_volume` 接到引擎；Master HardLimiter；A/B 测试 |
| R17 | `finished`/循环/结尾 | 统一流没有 `AudioStreamPlayer.finished` 语义 | 引擎发 `music_finished`；测歌曲结束、循环、导出结尾 |
| R18 | 预排乱序/seek 残留 | 旧事件在新位置响 | `push_hit_at` 保持单调；seek 清 ring/voices/sched；复用现有 seek 测试（`tests/sfx_playback.gd:508-515`） |
| R19 | 流式解码线程 | ffmpeg 起播慢/被杀/seek 竞态 | ring 空只补静音并计数；generation 让旧线程推送失效；seek 先 kill 再 join；测 10 分钟推送与空环 |
| R20 | 解码线程与 `_mix` 的环指针 | 主线程换环时音频线程还在读旧环 | 环只换不删（keepalive）；`tail` 只增，主线程 flush 不会让消费者把旧数据写回去 |
| R21 | 循环点落在非采样边界 | 每圈少/多一帧，越循环越偏 | 长度用整数帧 `round(sec × rate)`；解码后截断/补齐到恰好 len 帧；断言第 N/N+1 圈字节相同 |
| R22 | 编辑器改了共享 WAV 的循环点 | 试玩用的 `res://` 资源被污染 | 设循环点前先 `duplicate()`；非循环时仍挂原始流 |
| R23 | 循环回绕时重开播放器 | 接缝有间隙/爆音 | WAV 用原生 `loop_begin/loop_end`；回绕只重对时钟；OGG 区间终点不在文件尾时明确退回重开路径 |
| R24 | 试玩循环只做了音频 | 第二圈判定状态/音效锚点没重置 | 已接上：按圈重建 `_states`/特效/连击，保留整局累计；`_sfx_anchor` 按「圈号 × 圈长」累加，`at_sec` 跨圈单调；seek 折回圈内重锚 |

## 7. 不建议做的事

- **不要只搬 BGM、不搬打击音。** 那样仍然是两个播放头；核心问题没解决，还多了一套解码。
- **不要继续依赖“同帧 `play()` + `get_time_since_last_mix`”做采样对齐。** 它只到 block 边界（`charter/playtest.gd:1429-1430`、`addons/tamaki_hitmix/README.md:62-63`）。
- **不要先换设备层。** 设备层不解决 BGM/打击音相对漂移；先合并混音，设备留到测量不达标时。
- **不要在音频回调里调用 `mix_audio()`。** 它返回 `PackedVector2Array`，会分配；`_mix()` 里不能分配。
- **不要把 lookahead limiter 当零延迟保护。** 统一混音用的是 5ms 前瞻限幅，必须把 lookahead 计入 `latency_ms`；legacy 路径不加（`Playtest._effective_latency()`）。
- **不要把 `get_output_latency()` 当每帧真值。** 它本身抖动 29–58ms（`docs/limitations.md:29`）；起播取一次就够。
- **不要用 `AudioEffectCapture` 作为端到端延迟的唯一证据。** 它抓的是设备前缓冲（`tests/sfx_playback.gd:29-32`）。
- **不要解码到 11kHz 再拉回 48kHz。** `AudioPCM.load_mono()` 是给 BPM/波形分析用的（`core/audio_pcm.gd:4-14`），不是播放路径。
- **不要在音频线程做文件 IO 或 `ma_decoder_read`。** 用独立解码线程 + ring。
- **不要让统一引擎成为硬依赖。** macOS/Android/Web/headless 继续走现有路径（`addons/tamaki_hitmix/tamaki_hitmix.gdextension:7-12`）。
- **不要用 SoLoud 的 voice 调度代替采样级预排。** 它没有“指定帧起播”的语义。
- **不要把导出继续建立在另一套混音上。** 否则导出永远无法验证游戏内 BGM+打击音对齐（`core/video_export.gd:398-405`）。
- **不要在没有 feature flag 的情况下改 `AudioClock`。** 试玩/编辑器/校准三处都要能独立回退。

## 8. 附录

### 8.1 为什么不提交 `addons/audio_poc/` 骨架

本仓库的 `.gdextension` 会参与 Godot 的导入/启动加载；在 `addons/audio_poc/` 放一个未编译的 `.gdextension`，在没有对应 dylib 的机器上导入/启动时报错。单独放一个不接入项目的 POC 又验证不了 `_mix()` 的真实线程/缓冲行为。因此本次只提交设计与测量方案；下面给出最小 POC 的构建方式，下一步单独在 `/tmp` 或独立分支验证。

最小 POC（不提交）：

```cpp
// poc.cpp — 只验证 ma_device 回调和采样计数，不接 Godot
#define MINIAUDIO_IMPLEMENTATION
#include "miniaudio.h"
#include <atomic>
#include <cstdio>

static std::atomic<unsigned long long> g_frames{0};

static void data_cb(ma_device* dev, void* out, const void* in, ma_uint32 n) {
    (void)dev; (void)in;
    float* dst = (float*)out;
    for (ma_uint32 i = 0; i < n * 2; ++i) dst[i] = 0.0f;
    unsigned long long total = g_frames.fetch_add(n) + n;
    if (total % 48000 < n) std::printf("frames=%llu\n", total);
}

int main() {
    ma_device_config cfg = ma_device_config_init(ma_device_type_playback);
    cfg.playback.format = ma_format_f32;
    cfg.playback.channels = 2;
    cfg.sampleRate = 48000;
    cfg.periodSizeInMilliseconds = 3;
    cfg.dataCallback = data_cb;
    ma_device dev;
    if (ma_device_init(nullptr, &cfg, &dev) != MA_SUCCESS) return 1;
    ma_device_start(&dev);
    std::getchar();
    ma_device_uninit(&dev);
    return 0;
}
```

单独构建（Linux/macOS；Windows 用 MSVC 同样的源文件）：

```bash
# 取 miniaudio 单头文件（不提交到仓库）
curl -L -o miniaudio.h https://raw.githubusercontent.com/mackron/miniaudio/master/miniaudio.h
c++ -std=c++17 -O2 poc.cpp -o audio_poc -lpthread -ldl -lm
./audio_poc
```

如果要接 Godot，应该等阶段 2/3 的 `MusicDecoder`/`AudioMixer` 结构稳定后再加，不要让 POC 成为第二个音频线程。

### 8.2 目标 API 草图

本轮实现的是“混进现有 `TamakiHitStream`”，不是单独的 `AudioEngine` 单例；调用方 API 先收敛到这几个：

```gdscript
# TamakiHitStream（资源）
set_music(pcm: PackedByteArray, rate: int) -> void   # s16le 立体声，整曲（离线导出）
set_music_stream(rate: int, seconds: float) -> bool  # 流式：固定 ring
set_loop(on: bool) -> void                            # 原生循环：越过曲长不停
is_looped() -> bool
push_music_pcm(pcm: PackedByteArray, generation: int) -> int  # 解码线程唯一生产者
end_music_stream(generation: int) -> void
reset_music_stream() -> void                         # seek：丢旧数据 + generation++
clear_music_stream() -> void
get_music_stream_generation() -> int
get_music_resident_bytes() -> int
clear_music() -> void
get_music_seconds() -> float
# 原有：set_sample / push_hit / push_hit_at / cut_sample / reset_at（push_hit* 多一个 pan）

# TamakiHitPlayback（get_stream_playback() 拿到）
get_mix_frames() -> int          # 唯一采样计数；只有 _mix() 递增
get_playhead_frames() -> int     # 旧名字，等价
get_mix_blocks() -> int          # 设备回调块数（基线用）
get_last_block_frames() -> int
get_max_block_gap_ms() -> float
get_music_underruns() -> int     # 环空导致的补静音次数
set_loop(on: bool) -> void       # 运行时切换原生循环
is_looped() -> bool
get_amplitudes() -> PackedFloat32Array  # [L, R, 256 bands]
set_limiter_release(ms: float) -> void
get_limiter_lookahead_ms() -> float
set_lowpass(cutoff_hz: float, q: float = 0.7071) -> void   # 0/负/>=nyquist-1 = 旁路
get_lowpass_cutoff() -> float
duck(volume_scale: float, cutoff_hz: float, attack_ms: float, release_ms: float) -> void
unduck(release_ms: float) -> void
get_duck_volume() -> float        # duck 目标音量（1.0 = 未压低）
set_gains(music: float, sfx: float) -> void
start_offline(from_sec: float) -> void
render_offline(frames: int) -> PackedByteArray   # s16le 立体声

# GDScript 侧（core/audio_mix.gd）
AudioMix.StreamDecoder.start(stream, path, rate, offset_sec) -> bool
AudioMix.StreamDecoder.start_loop(stream, path, rate, start_sec, length_sec) -> bool
AudioMix.StreamDecoder.stop() -> void
AudioMix.decode_range(path, rate, start_sec, length_sec) -> PackedByteArray  # 恰好 len 帧
AudioMix.frames_for_video_frame(index, rate, fps) -> int
AudioMix.decode_stereo(path, rate) -> PackedByteArray      # 导出用，ffmpeg + 缓存
AudioMix.duck_playback(player, volume, cutoff, attack_ms, release_ms) -> bool   # 统一混音才生效
AudioMix.unduck_playback(player, release_ms) -> bool
AudioMix.render_wav(audio_path, events, start_ms, span_ms, offset_ms, fps, out_path,
        head_path, slide_path) -> bool
```

还没实现、下一轮再收敛成单例的：`get_heard_ms()`、`get_output_latency_frames()`、
运行时的 `set_bus_gain()`（现在是 `set_gains`）。

### 8.3 参考

- 自定义 AudioStream（Godot 4.7）：<https://docs.godotengine.org/en/stable/engine_details/engine_api/custom_audiostreams.html>
- `AudioStreamPlayback`：<https://docs.godotengine.org/en/stable/classes/class_audiostreamplayback.html>
- miniaudio：<https://miniaud.io/>（许可、解码格式、device 通知）；Vorbis 需额外 `extras/stb_vorbis.c`
- SDL3 audio：<https://wiki.libsdl.org/SDL3/CategoryAudio>；SDL_mixer 3：<https://github.com/libsdl-org/SDL_mixer>
- SoLoud：<https://solhsa.com/soloud/>（ZLib/LibPNG；稳定版 2020）
- 现有延迟/时钟记录：`docs/media-and-audio.md:131-139`、`docs/limitations.md:27-31`
