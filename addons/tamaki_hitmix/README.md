# Tamaki HitMix（BASS-free 打击音层）

Godot 4.7 GDExtension：一个自定义 `AudioStreamPlayback`，在音频线程的 `_mix()` 里按采样帧混音打击音。
不依赖 BASS、不需要商业音频授权；音乐仍由 Godot 的 `AudioStreamPlayer` 播放。

## 为什么

- `AudioStreamPlayback._mix()` 只在 GDExtension 里可用；GDScript/C# 都拿不到 `AudioFrame*`。
- `AudioStreamPlaybackPolyphonic.play_stream()` 没有锁，不能从 1kHz 线程安全调用。
- 原生层负责：采样池、每音色 6 声部、全局 32 声部、按采样帧启动、`cut_sample` 截停。

## 文件

- `src/tamaki_hitmix.h/.cpp`：`TamakiHitStream`（资源）和 `TamakiHitPlayback`（混音）。
- `src/register_types.cpp`：GDExtension 注册入口。
- `SConstruct`：godot-cpp 构建脚本。
- `bin/`：Linux/Windows 预编译库（release/debug）。

## 构建

```bash
# 一次性：把 godot-cpp 放到 addons/tamaki_hitmix/godot-cpp（不提交）
git clone --depth 1 https://github.com/godotengine/godot-cpp.git addons/tamaki_hitmix/godot-cpp

# Linux
scons -C addons/tamaki_hitmix platform=linux target=template_release arch=x86_64
scons -C addons/tamaki_hitmix platform=linux target=template_debug arch=x86_64

# Windows（需要 mingw-w64；CI/容器里先 update-alternatives 到 posix 线程版）
scons -C addons/tamaki_hitmix platform=windows target=template_release arch=x86_64 use_mingw=yes
scons -C addons/tamaki_hitmix platform=windows target=template_debug arch=x86_64 use_mingw=yes
```

Windows 交叉编译在 `node:22-bookworm-slim` 容器里验证过；需要 `g++-mingw-w64-x86-64-posix`，
否则 mingw 的 win32 线程模型没有 `std::mutex`：

```bash
docker run --rm -v "$PWD":/work -v /path/to/godot-cpp:/work/godot-cpp-host -w /work \
  node:22-bookworm-slim bash -lc '
    apt-get update -qq && apt-get install -y -qq python3 scons g++-mingw-w64-x86-64-posix &&
    update-alternatives --set x86_64-w64-mingw32-g++ /usr/bin/x86_64-w64-mingw32-g++-posix &&
    ln -sfn /work/godot-cpp-host godot-cpp &&
    scons platform=windows target=template_release arch=x86_64 use_mingw=yes -j8'
```

## GDScript

```gdscript
var sfx := HitSfx.new()
add_child(sfx)
sfx.set_native_enabled(true)
await sfx.ensure_native_ready()
sfx.play("don")
```

试玩中由 `Playtest` 创建独立的 SFX 播放器（音乐仍在 Music 总线），两者同帧 `play()`；
编辑器也会启用原生层。无扩展、headless、或命令行加 `-- --no-native-hitmix` 时回退到原来的 `AudioStreamPlayer` 池。
AUTO 会用 `push_hit_at` 提前 1 秒预排打击音；编辑器播放也在 transport 窗口内预排；回放在命中发生时按当前音频时间排队；实时手打仍走即时 `push_hit`。

## 统一混音（默认）

`audio/engine=unified`（项目默认）时，`Playtest` 只保留一个
`AudioStreamPlayer`：BGM 与打击音在同一个 `TamakiHitPlayback::_mix()` 里相加，
只有 `get_mix_frames()` 一个计数器。`p_rate_scale` 只作用于 BGM（变速不变调，WSOLA），
打击音仍按原速。

实时 BGM 是流式的：`AudioMix.StreamDecoder`（GDScript 线程）把 ffmpeg 的 s16le 输出
通过 `push_music_pcm()` 写进原生固定 ring（0.25–2 秒），`_mix()` 只读 ring，环空补静音
并计 `get_music_underruns()`。常驻 PCM 与曲长无关（10 分钟仍 ≤384KB）。seek 用
`reset_music_stream()` + `-ss` 重开解码器。整曲 `set_music(pcm, rate)` 只留给离线导出。

导出（`audio/export_engine=engine`，项目默认）用同一个混音器离线渲染：

```gdscript
var playback = stream.instantiate_playback()
playback.call("start_offline", from_sec)
var pcm: PackedByteArray = playback.call("render_offline", frames)  # s16le 立体声
```

`start_offline` 会清空声部和预排环；同一份输入两次渲染字节一致。`render_offline` 不做设备 IO，
也不依赖 `AudioServer`。

## 混音内建能力

- **Master 前瞻限幅**：`_mix()` 有 BGM 时在输出前做 5ms lookahead、ceiling −0.3dBFS、
  释放 80ms（`set_limiter_release()` 可调），代价是 `get_limiter_lookahead_ms()` 的固定延迟。
  legacy 的纯打击音流不经过它。
- **采样声像**：`push_hit`/`push_hit_at` 第五个参数 `pan ∈ [-1,1]`，等功率；`pan=0` 与旧调用逐位相同。
- **振幅/频谱**：`get_amplitudes()` 返回 `[L 峰值, R 峰值, 256 个线性频段]`，每块 1024 点
  Hann 窗 FFT，频段覆盖 0..Nyquist（48k 下 ≈93.75Hz/格）；供视觉用，不影响 BPM 检测。
- **效果链（低通 + duck）**：`set_lowpass(cutoff_hz, q)` 是 RBJ 二阶低通，挂在限幅之前，
  `cutoff <= 0` 或 `>= nyquist-1` 时旁路且与不接滤波器逐字节相同；`duck(volume, cutoff,
  attack_ms, release_ms)` / `unduck(release_ms)` 同时插值音量与 cutoff（默认 0.25 / 300Hz /
  100ms / 500ms，对齐 lazer `DuckParameters`）。只作用于统一混音。

## 已知边界

- 实时输入仍受主线程帧时间和 Godot 512-frame mix block（48k 下 10.67ms）限制；
  原生层保证的是“事件进入 `_mix` 后按采样帧落点”，不是消除驱动/块延迟。
- 预排的 `push_hit_at(sample, at_sec, ...)` 是采样精确的；AUTO 和编辑器 transport 已接入，回放只在命中时按当前音频时间排队（不是采样级还原）。预排必须按时间递增提交。
- `AudioStreamPlayback._mix()` 不得分配或长时间加锁；这里用固定数组、SPSC 环和不可变 Bank。换采样时整 bank 拷贝在锁外做，`_mix` 只在每个 block 开头取一次 `shared_ptr` 引用（持锁时间以纳秒计）；旧 bank 由仍引用它的声部持有，最后一个引用释放时回收。声部停用/播完都在混音线程放掉引用，所以换采样时如果还有旧声部在响，那一个旧 bank 的最后一次释放会落在音频线程（一次换采样至多一个）。
- `push_hit`/`cut_sample` 只能从主线程调用（单生产者 SPSC）；`push_hit_at` 的目标时间按 `AudioServer` mix rate 计算，且必须按时间递增顺序提交（乱序事件会等前一个事件之后才处理）。
- `clear_scheduled_hits()` 只丢弃已 `push_hit_at` 预排的未来事件，保留 `push_hit` 的即时命中；编辑器停播/切谱用它清旧谱预排，不能用 `reset_at`（那会把切谱后第一下即时打击音一起清掉）。
- 打击音层固定按原速混音，`AudioStreamPlayer.pitch_scale` 不参与；倍速由音乐流自身的
  WSOLA（统一混音）或 ffmpeg atempo（legacy 回退）处理。
- tempo 的已知限制：0.5× 时 35–40Hz 的持续次低音能量纯度会下降（≈0.80–0.94），
  40Hz 以上正常；压缩时极短（单样本）脉冲可能整帧被跳过，5–20ms 的真实瞬态保留。
- Linux 二进制在 Ubuntu 22.04 构建，要求 glibc ≥ 2.34（Ubuntu 22.04 起）；更老的发行版需要在对应容器里重新编译。
- 每次 Godot 升级 minor 版本都要重新编译扩展。
