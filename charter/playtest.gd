class_name Playtest
extends Control

signal exit_requested
signal settings_requested
## 结算页点「回放本局」时把本局录制发出去，由主场景重开一局回放。
signal replay_requested(data: Replay)
signal playtest_settings_requested

const PERFECT_MS := JudgeMath.PERFECT_MS
## PERFECT 的子档：±25ms 记 CRITICAL，准确率权重 1.02。
## 参考太鼓「良」±25ms、Arcaea shiny PURE ±25ms；AP 仍按 PERFECT 统计。
const CRITICAL_MS := JudgeMath.CRITICAL_MS
const CRITICAL_WEIGHT := 1.02
## 暂停恢复：先在冻结画面上倒计时这么久再继续，给玩家重新就位的时间。
const RESUME_BUFFER_SEC := 3.0
## 最后一拍之后先停这么久再出结算（lazer 的 RESULTS_DISPLAY_DELAY）。
const RESULTS_HOLD_SEC := 1.0
const GREAT_MS := JudgeMath.GREAT_MS
const GOOD_MS := JudgeMath.GOOD_MS
## 判定档从好到差：Hold 的头判和尾判取较差的一档。
const TIER_ORDER := ["CRITICAL", "PERFECT", "GREAT", "GOOD", "BAD", "MISS"]
## BAD 档：超出 GOOD 但在这一档内算 BAD（不断连、不计命中）。
## 130ms 与下一颗的窗口重叠更少，前一颗不容易把按键吃掉。
const BAD_MS := JudgeMath.BAD_MS
const HIT_WINDOW_MS := BAD_MS
## 早按只认这么多：更早的按键不消耗音符，可以再按一次。
## 和 GREAT 同界：误按早一点点不会把音符判成 GOOD。
const EARLY_MS := GREAT_MS
## 按键只在按下这一帧参与判定：误按不会隔半秒被后面的音符捡走。
const PRESS_KEEP_MS := 34.0
## 同一个键 50ms 内的重复按下只算一次（手抖双击）。
const KEY_DEBOUNCE_MS := 50.0
## Seek = WACCA 的 FLICK：同一方向累计 2 个完整滚轮刻度才算一次手势。
## 高精度滚轮的 factor 会累加，小碎步凑不满一格；反向和超时都会重置。
const SEEK_BURST_NOTCHES := 2.0
const SEEK_BURST_GAP_MS := 120.0
## Seek 的基础判定窗口：WACCA snap 最宽 10 帧 ≈167ms，这里取 150ms；
## 相邻 Seek 还会按 WACCA 的规则在中点切开。
const SEEK_WINDOW_MS := 150.0
## 单格滚轮最多留这么久，等不到同向第二格就作废。
const SEEK_KEEP_MS := 260.0
const SEEK_NOTCH_EPS := 0.002
## 双押 Anchor：两颗锚点的两次按键要在这么短时间内按下才算“同时”。
const ANCHOR_SYNC_MS := 40.0
## 鼠标左右键当成两个独立“按键”（和键盘两键一样），用负数避开 Key 枚举。
const MOUSE_KEY_LEFT := -2
const MOUSE_KEY_RIGHT := -3
## Godot 4 的 InputEvent 不带时间戳：按键只可能在“上一次判定 → 现在”之间按下。
## 区间长度上限取这一值（≈5fps，更慢就不再加长）：卡顿帧也要能覆盖到按下的键。
const INPUT_SPAN_MAX_MS := 200.0
## 判定的时间子步：渲染帧再长，过期/MISS/完成也按这个粒度补算，60fps 下 4 步。
const JUDGE_STEP_MS := 1000.0 / 240.0
## 超过这么长的跨度直接一次结算，避免 seek/长停顿把子步循环撑爆。
const JUDGE_SUBSTEP_MAX_MS := 250.0
## 画面上时钟落后音频超过这个量就直落回音频：长卡顿后不再慢悠悠追，
## 否则画出来的位置和判定的位置会差快一秒。
const VISUAL_SNAP_MS := 200.0
## 金键（黄键式）：判定线前后各 110ms 内光标在场就算，到线才结算。
const BELL_WINDOW_MS := 110.0
## 扫键串：相邻 Bell 间隔在这个范围内、角度还在动，就算同一条链，共享提前量。
const BELL_CHAIN_GAP_MS := 45.0
const BELL_CHAIN_STEP_DEG := 10.0

const RED_LIMIT_SEC := 0.2
const PATH_TAIL_RADIUS := 192.0
## 尾判半径最多占“头到尾直线距离”的多少（短滑条要跟着缩）。
const PATH_TAIL_RADIUS_RATIO := 0.42
const PathTracker = preload("res://core/path_progress.gd")
const PATH_INPUT_CAPACITY := 2048
const PATH_LOG_LIMIT_BYTES := 4 * 1024 * 1024
## 尾判参考=星星进尾区。早到按参考时刻算；晚到按 120/250/345ms 降成
## CRITICAL/GREAT/GOOD，再晚不算完成。
const TAIL_CRITICAL_MS := 120.0
const TAIL_GREAT_MS := 250.0
const TAIL_GOOD_MS := 345.0
## 位置判定：鼠标到音符图形边缘外还有这么多像素也算命中。
## Tap / Hold 头 / Path 头 / Anchor 共用这一把尺子（再各自加上图形半径）。
## 瞄准辅助：像素距离超了，但鼠标落在音符角度 ±12° 内也算命中
## （环形谱上角度比像素更贴近“我瞄准了它”，斜着挪鼠标也能打上）。
const AIM_ANGLE_TOLERANCE_DEG := 12.0
const POSITION_TOLERANCE_PX := 120.0
## 光标离图形中线这么近就算“指着这颗”：分配按键时优先于时间更近的邻键。
const ON_SHAPE_PX := 20.0
## 比较按键归属时给“晚于音符”的匹配加 40ms 代价：漏掉前一颗后，
## 下一按优先给即将到来的那颗，不会连锁被前一颗补判走。
const LATE_PENALTY_MS := 40.0
## 刚命中一颗后这么短时间内的额外按键，不再允许提前吃下一颗（防手指蹭键）。
const STRAY_GUARD_MS := 50.0
const HOLD_ARC_PAD := 10.0
## Hold 中途短暂松手不算断：这个时间内补按回来就继续按住。
const HOLD_RELEASE_GRACE_MS := 200.0
## 动态 offset：至少这么多次命中才开始自动校准。
const DYNAMIC_SAMPLE_MIN := 8
## 每次命中把偏移往消除偏差的方向挪这么多。
const DYNAMIC_STEP := 0.05
## 自动校准最多把偏移推离开局值多少毫秒。
const DYNAMIC_LIMIT_MS := 50.0
## 判定循环的时间窗：只需看未来 1.5 秒内、过去 6 秒内的音符。
const JUDGE_LOOKAHEAD_MS := 1500.0
const JUDGE_LOOKBEHIND_MS := 6000.0

const LoadTrace = preload("res://core/load_trace.gd")

var _app: Node = null
var chart: Chart = null
## 试玩用的原谱；chart 可能是它的镜像副本（重试必须从原谱重建）。
var _source_chart: Chart = null
## off / lr / rot180：只翻试玩副本，原谱不动。
var mirror_mode: String = "off"
var chart_path: String = ""
var start_beat: float = 0.0

var _preview: Preview3D
var _audio: AudioStreamPlayer
var _hit_player: AudioStreamPlayer
## 统一混音（audio/engine=unified）：一个播放器同时混 BGM 和打击音。
var _unified := false
## 实际交给解码器的音频路径（统一混音要自己解 PCM）。
var _loaded_audio_path := ""
## 统一模式没有总线信号可接：每 250ms 对一次 Music/SFX 滑杆，拖音量能实时听到。
var _gain_check_ms := 0
var _running: bool = false
var _finished: bool = false
var _audio_available: bool = false
var _start_chart_ms: float = 0.0
var _last_chart_ms: float = -INF
## 谱面自身音频从这一时刻开始出声（普通模式是 offset）。
var _audio_start_chart_ms: float = 0.0
## 画面时间：喂预览/HUD 和判定几何（投影用哪一拍），判定时刻仍用 _chart_ms()。
## 长卡顿后逐帧追赶，避免整段谱面瞬移。
var _visual_ms: float = 0.0
var _clock := AudioClock.new()
## 本局倍速（setup 时从 next_playback_rate 取，跑起来后不再变）。
var playback_rate: float = 1.0
## 下次 setup 用的倍速：暂停菜单里改只写这里，重开本局才生效。
var next_playback_rate: float = 1.0
## 开局缓冲：倒计时前的时间轴起点，比开始拍早一个预读 + 0.5s，
## 让 GO 之后第一颗音符仍有完整的飞入时间；早于这里的音符不计分。
var _timeline_start_beat: float = 0.0
var _timeline_start_ms: float = -INF
var _loaded_audio: AudioStream = null
var _audio_load_jobs: Array[Thread] = []
## 当前音频流的时间伸缩倍率（1 = 原始；>1 = 已经 atempo 过）。
var _audio_stream_rate: float = 1.0
## 时间轴退到音频 0 秒之前时，音频要等这么久再起播（ms）。
var _audio_delay_ms: float = 0.0
var _storyboard_ready_deadline_ms: int = 0
## 准备阶段的倒计时 = 开头这一小节（拍号拍数），最后一拍是 GO；
## GO 本身算一拍、只响不显示，所以画面上是 3、2、1（4/4），共 N 声。
var _countdown_sec: float = 2.0
var _countdown_beats: int = 4
var _countdown_bpm: float = 120.0
var _ready_layer: Control = null
var _ready_phase: String = "idle"     # load / fill / countdown / done
## GO 后让 READY 层多盖两帧，把首帧的 3D/canvas 提交藏在它后面。
var _reveal_hold_frames: int = 0
## 着色器预热帧计数（0 开始，画满 4 帧后恢复真实谱面）。
var _shader_warmup_done: bool = false
## READY 后面只做一次字形/贴图预热。
var _visual_prewarm_done: bool = false
var _ready_progress: float = 0.0
var _ready_delay: float = 0.0
var _countdown_left: float = 0.0
var _tick_index: int = -1
var _tick_player: AudioStreamPlayer = null
var _setup_token: int = 0
var _ordered_notes: Array[Note] = []
## 只含 Seek 的有序表：切相邻窗口时不用扫整张谱。
var _ordered_seeks: Array[Note] = []
## 双押 Anchor：每对的 owner id（较小的一方负责判定），按 id 取 Note。
var _anchor_owner_ids: Array[int] = []
var _note_index: Dictionary = {}

var _states: Dictionary = {}
var _key_presses: Array[Dictionary] = []
## 最近一次真正被按键命中的时间：用来识别“刚打完又蹭一下”的额外按键。
var _last_hit_press_ms: float = -1.0e9
var _seek_presses: Array[Dictionary] = []
var _seek_scroll_dir: int = -1
var _seek_scroll: float = 0.0
var _seek_scroll_ms: float = -1.0e9
## 上一帧的实际间隔（ms）：输入每帧刷新一次，按键只可能落在这段时间里。
var _last_frame_ms: float = 16.7
## 连续多少个统计窗口装不下目标帧：用来给弱机自动降画质。
var _slow_windows: int = 0
## 高回报率鼠标只提示一次。
var _hw_warned: bool = false
## 每个键上一次按下的时间，用来吃掉手抖双击。
var _last_press_ms: Dictionary = {}
var _keys_held: Dictionary = {}
## 每个键最后一次松手的时刻（录制/回放都写）：Hold 尾判用它而不是「发现松手的这一帧」。
var _release_ms: Dictionary = {}
var _red_states: Dictionary = {}

var _hit_count: int = 0
var _miss_count: int = 0
var _accuracy_sum: float = 0.0
## 已判音符数（准确率分母）；Anchor 对、带轨迹 Path 各算 1 颗，不是部件数。
var _judged_total: int = 0
## 本局从起点开始预期判定的音符数（Anchor 对、Path 都算 1）。
## HUD 的累加/递减投影用它，不用当前已判数量。
var _base_expected: int = 0
## 谱面里的 Limit 区数量：每次断连扣 2% / 这个数，合计最多 2%。
var _limit_zones: int = 0
var _tier_counts: Dictionary = {"CRITICAL": 0, "PERFECT": 0, "GREAT": 0, "GOOD": 0, "BAD": 0, "MISS": 0}
var _red_breaks: int = 0
var _errors: Array[float] = []
var _error_sum: float = 0.0
var _auto_origin_ms: float = 0.0
var _offset_dirty: bool = false
## 自动基准模式：不进音频、按谱面自动出判定，用于无人值守测帧率。
var bench_mode: bool = false
## 判定字下面是否写 FAST / LATE；默认关，回放沿用录制时的选择。
var timing_detail: bool = false
## 实验粒子轨道光；默认关，回放沿用录制时的选择。
var track_particles: bool = false
## AUTO 自动演示合成按键和轨迹采样，共用命中、特效、音效和结算逻辑。
var auto_play: bool = false
var _auto_index: int = 0
var _auto_cursor: Vector2 = Vector2.ZERO
var _auto_hold_keys: Dictionary = {}   # note_id -> {"key": int, "end_ms": float}
var _auto_key_phase: int = 0
## 本帧的 AUTO 光标目标是「要滑过去」还是「直接贴上去」：Path/Bell/Seek 必须精确贴住，
## Tap/Hold/待机只是演示位，用匀速滑过去才不会瞬移。
var _auto_glide: bool = false
## One bounded batch is shared by all active paths; consuming one never steals
## a real movement from another path that overlaps it.
var _path_motion_samples: Array[Dictionary] = []
## 本帧是否已经有实时 motion；录制仍然只记帧内最后一点。
var _live_motion_pending := false
## 一帧内最多保留 16 个实时 motion；1000Hz 鼠标在 60Hz 下约 16 个。
const LIVE_MOTION_PER_FRAME := 16
var _live_motion_count: int = 0
## Diagnostic capture for the current input investigation; F9 toggles capture.
var path_input_logging := false
var _path_input_log: FileAccess
var _path_input_log_path := ""
## --hitch-log：只在命令行开关下记录明显掉帧的游玩帧，定位偶发卡顿。
## 默认阈值跟帧预算走（1.8×，至少 10ms）：120/240Hz 下 40ms 的门槛会漏掉所有看得见的顿一下。
var _hitch_log: FileAccess = null
var _hitch_log_path := ""
## 0 = 自动：跟帧预算和最近 2 秒中位帧走，见 `_hitch_limit_ms()`。
var _hitch_threshold_ms := 0.0
## 目标帧时；0 = 没设上限（unlimited），只能按相对中位帧判。
var _hitch_budget_ms := 0.0
var _hitch_median_ms := 0.0
## 见过的最高刷新率（VRR 下瞬时值会低报，不能直接当帧预算）。
var _hz_peak := 0.0
var _hitch_last_usec: int = 0
var _hitch_last_write_ms: int = 0
## 回放：录制本局输入；播放时把录制的事件按时间喂回同一套判定。
var _record: Replay = null
var _recording: bool = false
var replay_source: Replay = null
var replay_mode: bool = false
var _replay_events: Array = []
## 回放自带的命中音效表（老回放为空 → 沿用命中时即时排队）。
var _replay_hits: Array = []
var _replay_index: int = 0
var _replay_ms: float = 0.0
var _replay_cursor: Vector2 = Vector2.INF
## replay 里的光标坐标系：v2 = 0..1 归一化，v1 = 录制窗口像素。
var _replay_coords := Replay.COORDS_PIXELS
var _replay_recorded_size := Vector2.ZERO
## 录制时 anchor / 其余音符的图形判定半径；老回放没有该项时退回当前预览。
var _replay_graphic_radius := Vector2.ZERO
var _record_offset: float = 0.0
## 回放用录制里的 offset 序列，不去动用户的设置。
var _offset_override: float = NAN
## seek 重算的时间步长：太小慢，太大会让路径判定丢采样。
const SEEK_STEP_MS := 16.0
## 回放的起点/终点（chart ms），进度条按这个区间算比例。
var _replay_start_ms: float = 0.0
var _replay_start_offset: float = 0.0
var _replay_total_ms: float = 0.0
## seek 会重跑几千步判定，期间静音。
var _sim_silent: bool = false
## 离线导出：时间由导出器按帧号推进，不读音频时钟、不放声音、不结算。
var offline_mode: bool = false
## 离线导出时非 null：收集打击音事件（t 为谱面 ms），导出器混进音轨。
var sfx_capture: Variant = null
var offline_ms: float = 0.0
var _replay_seeking: bool = false
## 回放控制条：无输入 3 秒后淡出（和主场景的 idle 阈值一致），动一下就回来。
const REPLAY_BAR_IDLE_MS := 3000
const REPLAY_BAR_FADE_SEC := 0.15
var _replay_bar_shown := false
var _replay_bar_input_ms: int = 0
var _replay_bar_tween: Tween = null
var _replay_bar: Control = null
var _replay_slider: HSlider = null
var _replay_play_button: Button = null
var _replay_exit_button: Button = null
var _replay_time_label: Label = null
const AUTO_LEAD_MS := 8.0              # 比判定时间早这么多就按下（吃掉帧量化误差）
const AUTO_RELEASE_MS := 60.0          # Hold 尾判之后再松手，避免被判成提前松开
const AUTO_PREVIEW_MS := 900.0         # 光标提前多久开始预判下一个要点
const AUTO_TAP_LEAD_MS := 300.0        # Tap/Hold 的光标提前多久从待机位靠过去
const AUTO_TAP_TAIL_MS := 90.0         # 判定之后再停留多久，看起来像真的按了一下
const AUTO_GLIDE_PX_PER_S := 3600.0    # Tap/Hold 与待机之间的匀速上限：演示要能看清位移
const AUTO_KEY_A := 65                 # 'A'
const AUTO_KEY_B := 66                 # 'B'
## AUTO 预排窗口：只排 1 秒内的事件，seek/暂停时清掉重来。
const SFX_PREROLL_MS := 1000.0
const SFX_PREROLL_MAX := 600
## 统一混音起播前先读进环的源秒数。ffmpeg 启动/管道首包要几十毫秒，
## 这期间混音器只能输出静音；不先垫满，音乐就会整体晚于谱面。
const UNIFIED_PREFILL_SEC := 0.25
const UNIFIED_PREFILL_TIMEOUT_MS := 1000
const SFX_PRE_KINDS := ["don", "bell", "slide", "tail"]
var _sfx_events: Array[Dictionary] = []
var _sfx_event_cursor: int = 0
var _sfx_pre_scheduled: bool = false
var _sfx_anchor_ms: float = 0.0
var _sfx_anchor_sec: float = 0.0
var _sfx_pump_cooldown: int = 0
var _judge_from: int = 0
## One frame-wide press assignment: a press belongs to the note it fits best,
## not to whichever note happens to be judged first.
var _press_assignments: Dictionary = {}
## 帧时间采样（基准模式诊断卡顿）：每帧间隔 + 2 秒统计。
var _frame_last_usec: int = 0
var _frame_samples: Array[int] = []
var _frame_since_usec: int = 0
var _frame_last_beat: float = -1.0
var _beat_stalls: int = 0
var _dense_ids: Dictionary = {}
var _log: Array[String] = []
var _combo: int = 0
var _max_combo: int = 0
var _sfx: HitSfx

var _results: ResultsView
## 判定散布图的原始点（结算页折叠面板用）。
var _scatter: Array[Dictionary] = []
## 当前帧的判定时刻（_record_error 没显式给时间时用它）。
var _judge_ms_now: float = 0.0
## 上一次判定用的音频时刻；子步补算和按键区间都以它为准，不看渲染帧长。
var _last_judge_ms: float = -1.0
## 本帧判定几何用的拍号：必须等于 _preview 画出来的那一拍（追赶期自测用）。
var _judge_beat_now: float = 0.0
## 当前难度星级：复用难度组里的 stars，-1 = 未设置。
var level: float = -1.0
## 结算页数据与出场倒计时：先冻结画面停 1 秒，再显示结算。
var _pending_results: Dictionary = {}
var _results_hold := 0.0
## Path 中段结果计数（FULL / FRAY / LOST）。
var _path_full: int = 0
var _path_fray: int = 0
var _path_lost: int = 0
## 结算页的早/晚计数：误差达到 CRITICAL 边界才算，避免把微小偏差也统计进去。
var _early_count: int = 0
var _late_count: int = 0
## 截帧按当前窗口分辨率来，
## 成品统一缩到 720p：缩小等于超采样，比直接低分辨率渲染更清楚。
const EXPORT_VIDEO_SIZE := Vector2i(1280, 720)
## 逐帧截取的帧率；视频时间轴 = 帧号 / 帧率。
## 静默视频导出（SubViewport 逐帧 → ffmpeg 管道，无音轨、优先硬件编码）。
var _video_dialog: FileDialog = null
var _video_options: AcceptDialog = null
var _video_size_option: OptionButton = null
var _video_fps_option: OptionButton = null
var _video_warning: Label = null
var _video_export: VideoExport = null
var _video_progress: AcceptDialog = null
var _video_bar: ProgressBar = null
## 导出回放文件（.replay，gzip JSON；仿 osu 的 .osr）。
var _replay_export_dialog: FileDialog = null
var _toast_label: Label = null
var _toast_tween: Tween = null
## 暂停菜单（ESC）。
var _pause_overlay: Control = null
var _pause_status: Label
var _pause_style: Label
var _pause_tiers: Label
var _mouse_keys_toggle: CheckButton
var _paused: bool = false
## 压低 BGM 的来源：暂停菜单 / 设置弹窗各自独立，任一打开都压低，全部关闭才恢复。
var _duck_sources: Dictionary = {"pause": false, "dialog": false}
var _resume_buffer_left: float = 0.0
## 「鼠标左右键算 Tap」关掉时，第一次点击提示一次，避免看起来像试玩没响应。
var _mouse_keys_hint_shown: bool = false
## --audio-debug：把 BGM/打击音两个播放头的采样帧差写进 user://audio_debug.csv。
var _audio_debug: bool = false
var _audio_debug_file: FileAccess = null
var _audio_debug_last_ms: int = 0
var _audio_debug_start_ms: int = 0
## 统一混音的流式 BGM 解码线程（ffmpeg → 原生 ring）。
var _music_decoder := AudioMix.StreamDecoder.new()
## 准备层里已经预读过的起播位置（源秒）；NAN = 没预热过。
var _music_primed_sec: float = NAN


func _ready() -> void:
	_app = get_node_or_null("/root/App")
	_audio_debug = "--audio-debug" in OS.get_cmdline_user_args()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sfx = HitSfx.new()
	_sfx.name = "PlaytestHitSfx"
	add_child(_sfx)
	_sfx.set_native_enabled(DisplayServer.get_name() != "headless" and not ("--no-native-hitmix" in OS.get_cmdline_user_args()))
	_sync_sfx_settings()
	if _app != null:
		_app.appearance_changed.connect(_sync_sfx_settings)
		_app.audio_device_changed.connect(_on_audio_device_changed)
	_build_ui()
	_build_ready_layer()
	_build_pause_overlay()


func _sync_sfx_settings() -> void:
	_sfx.set_muted(_app != null and bool(_app.mute_hit_sfx))
	_sfx.set_custom_head(String(_app.hit_sfx_custom_head) if _app != null else "")
	_sfx.set_custom_slide(String(_app.path_sfx_custom) if _app != null else "")
	_apply_unified_gains()


## 设备切换后驱动延迟会变；下次 update 重新采样，不重置播放位置。
func _on_audio_device_changed(_device: String) -> void:
	if _clock == null or not _running or _audio == null:
		return
	_clock.reset_latency()
	# 统一流只有一个播放头，但设备重启可能把播放器整个停掉：按最后听到的位置重锚，
	# 不相信旧播放头。legacy 两个播放器不做隐式重排（原行为）。
	if _unified and not _paused and not _finished:
		call_deferred("_reanchor_unified")


func _reanchor_unified() -> void:
	if not _unified or _audio == null or _clock == null or _paused or _finished:
		return
	# 重锚会换播放位置，准备层那份预读不再对应当前位置。
	_music_primed_sec = NAN
	var at_ms := maxf(_start_chart_ms, _clock.clock_ms) if is_finite(_clock.clock_ms) else _start_chart_ms
	var from_sec := maxf(0.0, (at_ms - float(chart.offset_ms)) / 1000.0 \
		/ maxf(0.01, _audio_stream_rate))
	_sfx.reset_native(from_sec)
	if _restart_music_stream(from_sec):
		_wait_music_prefill(from_sec)
	_audio.play(from_sec)
	_set_sfx_anchor(at_ms, from_sec)
	_audio_delay_ms = 0.0
	_apply_unified_gains()


## 回放倍速：优先用录制时记下的；老回放没有 rate 字段就按 1×。
static func replay_playback_rate(data: Replay, fallback: float) -> float:
	if data == null:
		return clampf(fallback, 0.5, 2.0)
	return clampf(float(data.settings.get("rate", 1.0)), 0.5, 2.0)


func setup(p_chart: Chart, p_start_beat: float, p_chart_path: String, p_level: float = -1.0) -> void:
	level = p_level
	_close_path_input_log()
	_init_hitch_log()
	_source_chart = p_chart
	# 回放自带录制时的镜像：不能沿用「当前设置」，否则镜像局回放/导出的音符和输入全对不上。
	mirror_mode = replay_mirror(replay_source, mirror_mode, p_chart)
	chart = p_chart.mirrored_copy(mirror_mode) if p_chart != null else null
	# 播放头可能停在末尾/越界：起点拍夹进谱面范围；之后没有音符就从头开始，
	# 否则「从这里继续」会开出一局注定没有输入的试玩（AUTO 也没东西可打）。
	# 回放和离线导出必须尊重给定起点，不能改成从头。
	start_beat = clampf(p_start_beat, 0.0, chart.duration_beats()) if chart != null else 0.0
	if replay_source == null and not offline_mode:
		start_beat = playable_start_beat(chart, start_beat)
	chart_path = p_chart_path
	playback_rate = replay_playback_rate(replay_source, next_playback_rate)
	_finished = false
	_running = false
	_paused = false
	_cancel_resume_buffer()
	# 重开时旧的音轨不能继续响过加载/倒计时这一段。
	if _audio != null:
		_audio.stop()
	if _hit_player != null:
		_hit_player.stop()
	_setup_token += 1
	var token := _setup_token
	_pending_results = {}
	_results_hold = 0.0
	if _results != null:
		_results.visible = false
	if _pause_overlay != null:
		_pause_overlay.visible = false
	var flow := float(_app.flow_scale if _app != null else 1.0)
	var pre_ms := chart.note_fall_ms() / maxf(0.05, flow)
	# 从读头起手时也先退一个预读 + 0.5s；倒计时结束后第一颗音符不会贴脸。
	var timeline := timeline_start_beat(chart, start_beat, pre_ms)
	_timeline_start_beat = timeline
	_timeline_start_ms = chart.timing.beat_to_chart_ms(_timeline_start_beat)
	_init_states()
	print("[playtest] start beat=%.2f timeline=%.2f auto=%s notes=%d from=%d" % [
		start_beat, _timeline_start_beat, str(auto_play), _ordered_notes.size(), _judge_from])
	_last_chart_ms = -INF
	_visual_ms = _timeline_start_ms
	_preview.chart_override = chart
	_preview.reset_path_cuts()
	_preview.follow_app = false
	_preview.playtest_mode = true
	_preview.path_judgement_states = _states
	_preview.custom_cursor_visible = true
	_preview.show_hud = true
	# 环随鼠标倾斜（远端原版：绕 X/Y 旋转 + 环心轻微平移）。
	_preview.mouse_tilt = true
	_preview.show_debug = false
	_preview.flow_scale = flow
	_preview.playback_rate = playback_rate
	_preview.note_skin = String(_app.note_skin if _app != null else "candy")
	_preview.show_perfect_fx = bool(_app.show_perfect_fx if _app != null else true)
	timing_detail = bool(_app.show_timing_detail if _app != null else false)
	track_particles = bool(_app.show_track_particles if _app != null else false)
	_preview.track_particles = track_particles
	_preview.cursor_scale = float(_app.cursor_scale if _app != null else 1.0)
	_preview.hud_title = String(chart.metadata.get("title", "")) if chart != null else ""
	_preview.hud_difficulty = String(chart.difficulty) if chart != null else ""
	_preview.hud_auto = auto_play
	_preview.hud_combo = 0
	_preview.hud_tiers = {}
	_preview.hud_options = _app.hud_options() if _app != null else {}
	_update_hud_state()
	# 准备层还开着的时候也要重算时间标签：上一局的 _clock 还停在自己的结尾。
	_preview.hud_ms = _timeline_start_ms
	if _app != null:
		_preview.note_detail_fine = bool(_app.note_detail_fine)
		_preview.note_glow = bool(_app.note_glow)
		_preview.track_glow = bool(_app.track_glow)
		_preview.path_style = String(_app.path_style)
		_preview.cursor_trail_mode = String(_app.cursor_trail)
		_preview.fx_budget = String(_app.fx_budget)
		_preview.bar_lines_visible = bool(_app.bar_lines)
		_preview.apply_playfield_quality(_app)
	_preview.auto_cursor = Vector2.INF
	if auto_play:
		_preview.auto_cursor = _preview.project_design(Vector2.ZERO)
	if replay_source != null:
		_enter_replay(replay_source)
	elif auto_play and offline_mode:
		# 离线 AUTO 也把合成输入记下来，让「自动演奏」和「回放」走同一套画面。
		_record = Replay.new()
		_record.coords = Replay.COORDS_UNIT
		_record.chart_path = chart_path
	elif _app != null and not offline_mode:
		_start_recording()
	Input.set_use_accumulated_input(false)
	# 关键：先把 3D 环/音符画在时间轴起点并显示准备层，让玩家看到加载/READY，
	# 再读音频；音频解码可能阻塞一两百毫秒，正好藏在这一层后面。
	_preview.time_beat = _timeline_start_beat
	_preview.playing = true
	_preview.visible = true
	_preview.set_process(false)
	_preview.warm_path_index()
	_preview.prepare_playtest_frame(_timeline_start_beat, 0.0)
	modulate.a = 1.0
	# 无头测试/无头基准直接开打：没有屏幕可看，倒计时只会拖慢用例。
	# 回放同样不倒计时：没有「准备」这回事，点了就直接开演。
	if offline_mode:
		_start_play()
		return
	if DisplayServer.get_name() == "headless" or replay_mode:
		await _prepare_audio(token)
		if token != _setup_token or not is_inside_tree():
			return
		_open_path_input_log()
		_start_play()
		return
	LoadTrace.begin("playtest %s" % chart_path.get_file())
	_ready_phase = "load"
	_ready_progress = 0.0
	_tick_index = -1
	_ready_layer.visible = true
	_ready_layer.queue_redraw()
	_preview.warm_up_filters()
	await get_tree().process_frame
	await get_tree().process_frame
	if token != _setup_token or not is_inside_tree():
		return
	await _prepare_audio(token)
	if token != _setup_token or not is_inside_tree():
		return
	LoadTrace.mark("音频")
	_ready_phase = "fill"
	_ready_progress = 0.0
	_ready_delay = 0.3
	_storyboard_ready_deadline_ms = Time.get_ticks_msec() + 3000
	_ready_layer.queue_redraw()
	_running = false
	_open_path_input_log()


## 继续游玩的实际起点：请求位置之后（含位置本身）没有音符时退回 0。
## 播放头常停在谱面末尾的空拍区，直接从这里开局会没有任何可判定的音符。
static func playable_start_beat(chart: Chart, requested_beat: float) -> float:
	if chart == null:
		return 0.0
	# 请求点已经在谱面结束之后（编辑器允许播放头停在末尾空拍区）：从头开始。
	if requested_beat > chart.duration_beats() + 0.001:
		return 0.0
	var start := clampf(requested_beat, 0.0, chart.duration_beats())
	for note in chart.notes:
		if chart.note_enabled(note) and note.beat >= start - 0.001:
			return start
	return 0.0


## 开始拍之前退一个预读 + 0.5s（按 BPM 换算成拍）。
## 允许退到负拍：osu 谱的第一颗常在音频 2–5 秒处，退到负拍才看得到飞入过程。
static func timeline_start_beat(chart: Chart, start_beat: float, pre_read_ms: float, extra_ms: float = 500.0) -> float:
	if chart == null:
		return start_beat
	return chart.timing.spawn_beat(start_beat, maxf(0.0, pre_read_ms) + extra_ms)


## 时间轴起点早于音频 0 秒时，音频要延后多少毫秒起播；0 = 立刻起播。
static func audio_delay_ms(start_chart_ms: float, offset_ms: float) -> float:
	return maxf(0.0, offset_ms - start_chart_ms)


## 倒计时数字：2s 分三格 → 3 / 2 / 1 / 0（0 = GO）。
static func countdown_number(left: float, total: float) -> int:
	if left <= 0.0:
		return 0
	if total <= 0.0:
		return 1
	return clampi(int(ceil(left / (total / 3.0))), 1, 3)


## 回放时保留系统鼠标：玩家要拖进度条/点暂停，录制的光标只是画面。
static func run_mouse_mode(is_replay: bool) -> int:
	return Input.MOUSE_MODE_VISIBLE if is_replay else Input.MOUSE_MODE_HIDDEN


## 失焦时是否自动暂停：回放和离线导出都不该停，只有手打试玩需要。
static func pauses_on_focus_loss(running: bool, paused: bool, finished: bool, offline: bool, replay: bool) -> bool:
	return running and not paused and not finished and not offline and not replay


func _start_play() -> void:
	LoadTrace.end("开始播放")
	var hold_reveal := _ready_layer != null and _ready_layer.visible \
		and _ready_phase == "countdown" and not offline_mode and not replay_mode
	_ready_phase = "done"
	_ready_layer.visible = hold_reveal
	_reveal_hold_frames = 2 if hold_reveal else 0
	_running = true
	_last_judge_ms = -1.0
	# 鼠标键关掉时只靠键盘，很多人会以为“试玩完全没响应”。开局就说清楚一次。
	if not replay_mode and not auto_play and _app != null and not bool(_app.mouse_keys) \
			and not _mouse_keys_hint_shown:
		_mouse_keys_hint_shown = true
		_show_toast("鼠标左右键未参与判定：暂停菜单里可打开「鼠标左右键算 Tap」")
	if offline_mode:
		_sim_silent = true
		return
	_start_audio()
	Input.set_mouse_mode(run_mouse_mode(replay_mode))


func _start_countdown() -> void:
	# 用开始拍所在小节的拍号与 BPM：4/4 就是 4 拍，滴答和歌曲同一拍速。
	_countdown_beats = maxi(2, int(ceilf(chart.timing.bar_length_at(start_beat))))
	_countdown_bpm = maxf(20.0, chart.timing.bpm_at(start_beat))
	# 最后一拍就是开始提示音：GO 本身算第 N 拍，所以只数 N-1 个间隔；画面从 N-1 开始。
	_countdown_sec = float(_countdown_beats - 1) * 60.0 / _countdown_bpm
	_countdown_left = _countdown_sec
	if _preview != null and _preview.shader_warmup_active():
		_preview.end_shader_warmup()
	_shader_warmup_done = true
	_ready_phase = "countdown"
	_tick_index = 0
	_play_tick(_countdown_beats - 1)


func _process_ready(delta: float) -> void:
	if _ready_layer == null:
		return
	if not _visual_prewarm_done and _preview != null and chart != null:
		_preview.prewarm_visuals(chart)
		_visual_prewarm_done = true
	if _ready_phase == "resume":
		# 和开局倒计时同一套滴答：每减一秒响一声，归零那声是 GO 的高音。
		var before := resume_tick_number(_resume_buffer_left)
		_resume_buffer_left = maxf(0.0, _resume_buffer_left - delta)
		var after := resume_tick_number(_resume_buffer_left)
		if after < before:
			_play_tick(after)
		if _resume_buffer_left <= 0.0:
			_finish_resume()
		else:
			_ready_layer.queue_redraw()
		return
	# READY 层后面分帧把每种音符/红区/命中特效画一遍，避免第一次出现时编译管线卡帧。
	if not _shader_warmup_done and _preview != null:
		if not _preview.shader_warmup_active():
			_preview.begin_shader_warmup()
		else:
			_preview.shader_warmup_step()
			if _preview.shader_warmup_done():
				_preview.end_shader_warmup()
				_shader_warmup_done = true
	var opening_end_ms: float = _timeline_start_ms - chart.offset_ms + 2000.0 * playback_rate
	var storyboard_ready := true
	if _preview != null:
		# 超过等待上限后不再为 READY 层反复扫故事板：开打后的常规管线会继续分批加载。
		if _ready_phase == "load" or Time.get_ticks_msec() < _storyboard_ready_deadline_ms:
			storyboard_ready = _preview.preload_storyboard_textures(opening_end_ms)
		else:
			storyboard_ready = false
	if _ready_phase == "load":
		# 音频仍在准备，先保留加载画面。
		_ready_layer.queue_redraw()
		return
	if _ready_phase == "fill":
		_ready_progress = minf(1.0, _ready_progress + delta / maxf(0.05, _ready_delay))
		if _ready_progress >= 1.0 and (storyboard_ready or Time.get_ticks_msec() >= _storyboard_ready_deadline_ms):
			_start_countdown()
		_ready_layer.queue_redraw()
		return
	if _ready_phase == "countdown":
		_countdown_left = maxf(0.0, _countdown_left - delta)
		# 滴答按拍走：elapsed 跨过第 k 拍就响一次；最后一拍是 GO，并立刻开打。
		var elapsed := _countdown_sec - _countdown_left
		var beat_index := int(floor(elapsed * _countdown_bpm / 60.0))
		if _countdown_left <= 0.0 or beat_index >= _countdown_beats - 1:
			if _tick_index != _countdown_beats:
				_tick_index = _countdown_beats
				_play_tick(0)
			_start_play()
			return
		if beat_index != _tick_index:
			_tick_index = beat_index
			_play_tick(maxi(0, _countdown_beats - 1 - beat_index))
		_ready_layer.queue_redraw()


func _build_ready_layer() -> void:
	_ready_layer = Control.new()
	_ready_layer.name = "ReadyLayer"
	_ready_layer.mouse_filter = Control.MOUSE_FILTER_STOP
	_ready_layer.visible = false
	add_child(_ready_layer)
	_ready_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ready_layer.draw.connect(_draw_ready_layer)
	_build_tick()


## 倒计时滴答：合成一个 35ms 的短音，不依赖外部资源。
func _build_tick() -> void:
	_tick_player = AudioStreamPlayer.new()
	_tick_player.name = "CountdownTick"
	_tick_player.bus = "SFX"
	add_child(_tick_player)
	var rate := 44100
	var count := int(rate * 0.035)
	var data := PackedByteArray()
	data.resize(count * 2)
	for i in count:
		var t := float(i) / float(rate)
		var env := exp(-t * 90.0)
		var value := int(sin(TAU * 1760.0 * t) * env * 0.32 * 32767.0)
		data.encode_s16(i * 2, value)
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = rate
	stream.stereo = false
	stream.data = data
	_tick_player.stream = stream


func _play_tick(n: int) -> void:
	if _tick_player == null:
		return
	_tick_player.pitch_scale = 1.0 if n > 0 else 1.5
	_tick_player.play()


func _ready_tint(color: Color, alpha: float) -> Color:
	return Color(color.r, color.g, color.b, color.a * alpha)


func _draw_ready_layer() -> void:
	var bounds: Vector2 = _ready_layer.size
	if bounds.x < 2.0 or bounds.y < 2.0:
		return
	if _ready_phase == "resume":
		var center_resume := bounds * 0.5
		_ready_layer.draw_rect(Rect2(Vector2.ZERO, bounds), Color(0.02, 0.03, 0.05, 0.55))
		_ready_layer.draw_string(UITheme.mono_font(), Vector2(0.0, center_resume.y - 58.0), "准备",
			HORIZONTAL_ALIGNMENT_CENTER, bounds.x, 13,
			Color(UITheme.MUTED.r, UITheme.MUTED.g, UITheme.MUTED.b, 0.9))
		var label := resume_buffer_label(_resume_buffer_left)
		if not label.is_empty():
			_ready_layer.draw_string(UITheme.bold_font(), Vector2(0.0, center_resume.y + 40.0), label,
				HORIZONTAL_ALIGNMENT_CENTER, bounds.x, 110, Color(1, 1, 1, 0.96))
		return
	var center := bounds * 0.5
	var radius := minf(bounds.x, bounds.y) * 0.17
	var mono := UITheme.mono_font()
	var bold := UITheme.bold_font()
	_ready_layer.draw_rect(Rect2(Vector2.ZERO, bounds), Color(0.02, 0.03, 0.05, 0.94))
	_ready_layer.draw_arc(center, radius, 0.0, TAU, 96, Color(1, 1, 1, 0.10), 6.0, true)
	var progress := 1.0 if _ready_phase in ["countdown", "done"] else clampf(_ready_progress, 0.0, 1.0)
	_ready_layer.draw_arc(center, radius, -PI * 0.5, -PI * 0.5 + TAU * progress, 96, _ready_tint(UITheme.INK, 0.92), 6.0, true)
	var head_angle := -PI * 0.5 + TAU * progress
	_ready_layer.draw_circle(center + Vector2(cos(head_angle), sin(head_angle)) * radius, 5.0, UITheme.CYAN)
	var title := String(chart.metadata.get("title", "")) if chart != null else ""
	var difficulty := String(chart.difficulty) if chart != null else ""
	var loading := _ready_phase == "load" or _ready_phase == "fill"
	var label := "加载中" if loading else "READY"
	_ready_layer.draw_string(mono, Vector2(0.0, center.y - radius - 26.0), label,
		HORIZONTAL_ALIGNMENT_CENTER, bounds.x, 13, _ready_tint(UITheme.MUTED, 0.9))
	if loading:
		_ready_layer.draw_string(bold, Vector2(0.0, center.y + 14.0), "准备中",
			HORIZONTAL_ALIGNMENT_CENTER, bounds.x, int(minf(54.0, radius * 0.7)), _ready_tint(UITheme.INK, 0.95))
	else:
		var remaining := _countdown_beats - 1 - _tick_index
		var number := str(remaining) if remaining > 0 else ""
		var size := int(minf(120.0, radius * 1.15))
		if not number.is_empty():
			_ready_layer.draw_string(bold, Vector2(0.0, center.y + size * 0.34), number,
				HORIZONTAL_ALIGNMENT_CENTER, bounds.x, size, _ready_tint(UITheme.INK, 0.98))
	if not title.is_empty():
		_ready_layer.draw_string(mono, Vector2(0.0, center.y + radius + 38.0), title,
			HORIZONTAL_ALIGNMENT_CENTER, bounds.x, 12, _ready_tint(UITheme.INK, 0.86))
	if not difficulty.is_empty():
		_ready_layer.draw_string(mono, Vector2(0.0, center.y + radius + 58.0), difficulty,
			HORIZONTAL_ALIGNMENT_CENTER, bounds.x, 11, _ready_tint(UITheme.MUTED, 0.9))
	var hint := "Esc 取消"
	_ready_layer.draw_string(mono, Vector2(0.0, bounds.y - 22.0), hint,
		HORIZONTAL_ALIGNMENT_CENTER, bounds.x, 10, _ready_tint(UITheme.MUTED, 0.75))


func _build_pause_overlay() -> void:
	_pause_overlay = Control.new()
	_pause_overlay.name = "PauseOverlay"
	_pause_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pause_overlay.visible = false
	_pause_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_pause_overlay)
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.05, 0.74)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pause_overlay.add_child(dim)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	_pause_overlay.add_child(box)
	var title := Label.new()
	title.text = "暂停"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UITheme.style_section(title)
	box.add_child(title)
	# 本局状态：原来压在游玩画面上的调试信息，全部搬到这里。
	_pause_status = Label.new()
	UITheme.style_mono(_pause_status, 12, UITheme.CYAN)
	box.add_child(_pause_status)
	_pause_style = Label.new()
	UITheme.style_mono(_pause_style, 11, UITheme.MUTED)
	box.add_child(_pause_style)
	# 五档计数只在暂停页看：游玩画面的周边视觉读不了五个小数字。
	_pause_tiers = Label.new()
	UITheme.style_mono(_pause_tiers, 11, UITheme.MUTED)
	box.add_child(_pause_tiers)
	box.add_child(HSeparator.new())
	_mouse_keys_toggle = CheckButton.new()
	_mouse_keys_toggle.text = "鼠标左右键算 Tap"
	_mouse_keys_toggle.tooltip_text = "关掉后左右键不参与判定；鼠标移动、滚轮 Seek 照常"
	_mouse_keys_toggle.focus_mode = Control.FOCUS_NONE
	_mouse_keys_toggle.button_pressed = bool(_app.mouse_keys) if _app != null else true
	_mouse_keys_toggle.toggled.connect(func(value: bool) -> void:
		_app.mouse_keys = value
		_app.save_settings()
	)
	box.add_child(_mouse_keys_toggle)
	var wait_indicator := OptionButton.new()
	for label in App.PATH_WAIT_LABELS:
		wait_indicator.add_item("Path 启动指示：" + label)
	wait_indicator.select(maxi(0, App.PATH_WAIT_MODES.find(_app.path_wait_indicator)))
	wait_indicator.focus_mode = Control.FOCUS_NONE
	wait_indicator.item_selected.connect(func(index: int) -> void:
		_app.path_wait_indicator = App.PATH_WAIT_MODES[index]
		_app.save_settings()
		_app.appearance_changed.emit()
	)
	box.add_child(wait_indicator)
	_add_pause_button(box, "继续游玩", func() -> void: _set_paused(false))
	_add_pause_button(box, "重新开始", func() -> void:
		_set_paused(false)
		if replay_mode:
			_seek_replay(0.0)
		else:
			setup(chart, 0.0, chart_path)
	)
	_add_pause_button(box, "退出游玩", func() -> void: _exit())
	_add_pause_button(box, "试玩设置", func() -> void: playtest_settings_requested.emit())
	_add_pause_button(box, "设置", func() -> void: settings_requested.emit())
	var hints := Label.new()
	hints.text = "任意有效键或鼠标左右键：Tap / Hold / Anchor；Path / Bell 用鼠标定位；Seek 用滚轮上/下接住；Limit 停留 200ms 断连；[ / ] 判定偏移；F9 日志。"
	hints.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hints.custom_minimum_size = Vector2(380, 0)
	hints.add_theme_font_size_override("font_size", 10)
	hints.add_theme_color_override("font_color", Color(UITheme.MUTED.r, UITheme.MUTED.g, UITheme.MUTED.b, 0.8))
	box.add_child(hints)


## 暂停页的「本局状态」：offset / 平均偏差 / LIMIT 断连 / 连击 / 皮肤与特效。
func _refresh_pause_status() -> void:
	if _pause_status == null or chart == null:
		return
	var offset := float(_app.playtest_offset_ms if _app != null else 0.0)
	_pause_status.text = "OFF %+.0fms   平均偏差 %+.2fms   LIMIT 断连 %d   连击 %d / 最大 %d" % [
		offset, _mean_error(), _red_breaks, _combo, _max_combo]
	if _mouse_keys_toggle != null:
		_mouse_keys_toggle.set_pressed_no_signal(bool(_app.mouse_keys))
	var skin_label := String(Preview3D.skin_presets().get(_preview.note_skin, {}).get("label", _preview.note_skin))
	var mirror_suffix := "" if mirror_mode == "off" else "，镜像 %s" % _mirror_label()
	_pause_style.text = "皮肤 %s%s%s" % [skin_label, "，AUTO" if auto_play else "", mirror_suffix]
	_pause_tiers.text = "CRITICAL %d   PERFECT %d   GREAT %d   GOOD %d   BAD %d   MISS %d" % [
		int(_tier_counts.get("CRITICAL", 0)), int(_tier_counts.get("PERFECT", 0)),
		int(_tier_counts.get("GREAT", 0)), int(_tier_counts.get("GOOD", 0)),
		int(_tier_counts.get("BAD", 0)), int(_tier_counts.get("MISS", 0))]


func _add_pause_button(parent: VBoxContainer, text: String, callback: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(280, 46)
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(callback)
	parent.add_child(button)


## 回放控制条：回到开头 / 暂停 / 进度条 / 时间。只在回放模式下出现。
func _build_replay_bar() -> void:
	_replay_bar = PanelContainer.new()
	_replay_bar.name = "ReplayBar"
	_replay_bar.visible = false
	_replay_bar.modulate.a = 0.0
	_replay_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_replay_bar)
	_replay_bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_replay_bar.offset_left = 72
	_replay_bar.offset_right = -72
	_replay_bar.offset_top = -66
	_replay_bar.offset_bottom = -18

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_replay_bar.add_child(row)

	var rewind := Button.new()
	rewind.text = "回到开头"
	rewind.tooltip_text = "回到开头（Home）"
	rewind.focus_mode = Control.FOCUS_NONE
	rewind.pressed.connect(func() -> void: _seek_replay(0.0))
	row.add_child(rewind)

	_replay_play_button = Button.new()
	_replay_play_button.text = "暂停"
	_replay_play_button.tooltip_text = "暂停 / 继续（空格）"
	_replay_play_button.focus_mode = Control.FOCUS_NONE
	_replay_play_button.custom_minimum_size = Vector2(64, 0)
	_replay_play_button.pressed.connect(func() -> void: _set_paused(not _paused))
	row.add_child(_replay_play_button)

	_replay_slider = HSlider.new()
	_replay_slider.min_value = 0.0
	_replay_slider.max_value = 1.0
	_replay_slider.step = 0.0005
	_replay_slider.focus_mode = Control.FOCUS_NONE
	_replay_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_replay_slider.custom_minimum_size = Vector2(320, 0)
	# 拖动中只更新时间文字，松手才真正重算，否则每像素都要跑一遍模拟。
	_replay_slider.drag_started.connect(func() -> void: _replay_seeking = true)
	_replay_slider.drag_ended.connect(func(_changed: bool) -> void:
		_replay_seeking = false
		_seek_replay(_replay_slider.value))
	_replay_slider.value_changed.connect(func(value: float) -> void:
		if _replay_seeking:
			if _replay_time_label != null:
				_replay_time_label.text = "%s / %s" % [
					_format_ms(_replay_start_ms + value * maxf(0.0, _replay_total_ms - _replay_start_ms)),
					_format_ms(_replay_total_ms)]
		else:
			_seek_replay(value))
	row.add_child(_replay_slider)

	_replay_time_label = Label.new()
	UITheme.style_mono(_replay_time_label, 12, UITheme.MUTED)
	_replay_time_label.custom_minimum_size = Vector2(130, 0)
	row.add_child(_replay_time_label)

	# 进度条最右边：直接退回这一局的结算界面。
	_replay_exit_button = Button.new()
	_replay_exit_button.text = "退出"
	_replay_exit_button.tooltip_text = "退出回放，回到结算界面"
	_replay_exit_button.focus_mode = Control.FOCUS_NONE
	_replay_exit_button.custom_minimum_size = Vector2(64, 0)
	_replay_exit_button.pressed.connect(func() -> void: _exit_replay(true))
	row.add_child(_replay_exit_button)


func _replay_bar_should_show() -> bool:
	if _replay_bar == null or not replay_mode or _finished:
		return false
	# 暂停/拖动进度条是稳定状态，条子要留着能用。
	if _paused or _replay_seeking:
		return true
	if _replay_bar_shown and _replay_bar.get_global_rect().has_point(
			_replay_bar.get_global_mouse_position()):
		return true
	return Time.get_ticks_msec() - _replay_bar_input_ms < REPLAY_BAR_IDLE_MS


func _set_replay_bar_visible(shown: bool) -> void:
	if _replay_bar == null or _replay_bar_shown == shown:
		return
	_replay_bar_shown = shown
	if _replay_bar_tween != null and _replay_bar_tween.is_valid():
		_replay_bar_tween.kill()
	if shown:
		_replay_bar.visible = true
		_replay_bar.mouse_filter = Control.MOUSE_FILTER_STOP
		_replay_bar_tween = create_tween()
		_replay_bar_tween.tween_property(_replay_bar, "modulate:a", 1.0, REPLAY_BAR_FADE_SEC)
		return
	# 淡出期间不吃鼠标，免得挡住底下的点击。
	_replay_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_replay_bar_tween = create_tween()
	_replay_bar_tween.tween_property(_replay_bar, "modulate:a", 0.0, REPLAY_BAR_FADE_SEC)
	_replay_bar_tween.tween_callback(func() -> void:
		if _replay_bar != null and not _replay_bar_shown:
			_replay_bar.visible = false)


func _update_replay_bar() -> void:
	if _replay_bar == null or not replay_mode:
		return
	_set_replay_bar_visible(_replay_bar_should_show())
	if _replay_play_button != null:
		_replay_play_button.text = "继续" if _paused else "暂停"
	if _replay_seeking:
		return
	if _replay_slider != null:
		_replay_slider.set_value_no_signal(_replay_fraction())
	if _replay_time_label != null:
		_replay_time_label.text = "%s / %s" % [_format_ms(_replay_ms), _format_ms(_replay_total_ms)]


func _replay_fraction() -> float:
	var span := maxf(1.0, _replay_total_ms - _replay_start_ms)
	return clampf((_replay_ms - _replay_start_ms) / span, 0.0, 1.0)


func _seek_relative(delta_ms: float) -> void:
	if not replay_mode:
		return
	var span := maxf(1.0, _replay_total_ms - _replay_start_ms)
	_seek_replay(clampf((_replay_ms + delta_ms - _replay_start_ms) / span, 0.0, 1.0))


## 暂停菜单/设置弹窗打开时压低 BGM：音量 0.25 + 300Hz 低通，离开时 500ms 恢复
## （对齐 lazer MusicController.Duck 的默认值）。只有统一混音有这条效果链。
## source 区分两个独立来源：暂停菜单和设置弹窗分别开关，不会互相覆盖。
func set_audio_ducked(value: bool, source: String = "dialog") -> void:
	_duck_sources[source] = value
	_apply_audio_duck()


func is_audio_ducked() -> bool:
	for value in _duck_sources.values():
		if bool(value):
			return true
	return false


func _apply_audio_duck() -> void:
	var duck := is_audio_ducked()
	if _app != null and not bool(_app.audio_duck):
		duck = false
	if not _unified or _audio == null:
		return
	if duck:
		AudioMix.duck_playback(_audio)
	else:
		AudioMix.unduck_playback(_audio)


func _set_paused(value: bool) -> void:
	if _finished:
		return
	_paused = value
	# 暂停/恢复不带着追赶差距走：画面直接停在音频当前时刻。
	_hitch_last_usec = 0
	_last_judge_ms = -1.0
	if value and is_finite(_last_chart_ms):
		_visual_ms = _last_chart_ms
	if not replay_mode:
		# 回放里清空队列会丢掉「已分派、还没被判定消费」的按键，判定就漂了。
		_key_presses.clear()
		# 暂停时半截滚轮手势也不能跨过暂停继续攒。
		_seek_presses.clear()
		_seek_scroll_dir = -1
		_seek_scroll = 0.0
		_seek_scroll_ms = -1.0e9
		_last_hit_press_ms = -1.0e9
	_reset_path_motion()
	if _replay_play_button != null:
		_replay_play_button.text = "继续" if _paused else "暂停"
	if _pause_overlay != null:
		_pause_overlay.visible = value
	if value:
		_cancel_resume_buffer()
		set_audio_ducked(true, "pause")
		if _audio_available and _audio != null:
			_audio.stream_paused = true
		if _hit_player != null and _hit_player != _audio:
			_hit_player.stream_paused = true
		_preview.set_video_paused(true)
		# 暂停时 3D 子视口以前还停在 UPDATE_ALWAYS：整场景每帧照渲，GPU 白烧。
		_preview.freeze_ring_3d(true)
		if _mouse_keys_toggle != null:
			_mouse_keys_toggle.set_pressed_no_signal(bool(_app.mouse_keys) if _app != null else true)
		_refresh_pause_status()
		# 暂停时 HUD 若还露在遮罩后面，也要回到最终准确率，而不是继续投影。
		_update_hud_state()
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	elif replay_mode or offline_mode or not _running:
		# 回放、离线导出和还没开打（加载/开局倒计时）不插缓冲。
		_finish_resume()
	else:
		# 恢复：画面和音频先冻住，倒计时结束再真正继续。
		_begin_resume_buffer()


func _begin_resume_buffer() -> void:
	_resume_buffer_left = RESUME_BUFFER_SEC
	_ready_phase = "resume"
	_play_tick(resume_tick_number(_resume_buffer_left))
	if _ready_layer != null:
		_ready_layer.visible = true
		_ready_layer.queue_redraw()


func _cancel_resume_buffer() -> void:
	_resume_buffer_left = 0.0
	if _ready_phase == "resume":
		_ready_phase = "idle"
		if _ready_layer != null:
			_ready_layer.visible = false


## 倒计时结束：恢复音频、BGA、3D 和鼠标，时钟从这里继续。
func _finish_resume() -> void:
	_cancel_resume_buffer()
	# 先撤暂停来源的 duck 再放声：恢复后的第一块不再带 duck 目标。
	# 设置弹窗如果还开着，它会保留自己的 duck，不会被这里误恢复。
	set_audio_ducked(false, "pause")
	if _audio_available and _audio != null:
		_audio.stream_paused = false
	if _hit_player != null and _hit_player != _audio:
		_hit_player.stream_paused = false
	_preview.set_video_paused(false)
	_preview.freeze_ring_3d(false)
	_clock.resume(Time.get_ticks_usec())
	_hitch_last_usec = 0
	Input.set_mouse_mode(run_mouse_mode(replay_mode))


## 恢复缓冲的倒计时文字（3 / 2 / 1），结束后为空。
static func resume_buffer_label(left: float) -> String:
	return str(maxi(1, ceili(left))) if left > 0.0 else ""


## 恢复缓冲这一刻该响第几声：剩余秒数向上取整，0 = GO（和开局倒计时同一个高音）。
static func resume_tick_number(left: float) -> int:
	return maxi(0, ceili(left))


func _build_ui() -> void:
	var background := ColorRect.new()
	background.name = "PlaytestBackground"
	background.color = UITheme.BG
	background.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(background)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_preview = Preview3D.new()
	_preview.name = "PlaytestPreview"
	add_child(_preview)
	_preview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_preview.notice.connect(func(message: String, level: String) -> void: _add_log("[%s] %s" % [level, message]))


	_build_replay_bar()

	_results = ResultsView.new()
	_results.name = "Results"
	_results.visible = false
	add_child(_results)
	_results.action.connect(_on_results_action)
	_results.roll_tick.connect(func(pitch: float) -> void:
		if _sfx != null:
			_sfx.play_tick(pitch))
	_results.badge_landed.connect(func() -> void:
		if _sfx != null:
			# 结算时音乐已经结束，打击音的原生流不再混音，必须走播放器池。
			_sfx.play_ui("bell", 1.18, -12.0))


func _init_states() -> void:
	_states.clear()
	_red_states.clear()
	_key_presses.clear()
	_last_hit_press_ms = -1.0e9
	_seek_presses.clear()
	_seek_scroll_dir = -1
	_seek_scroll = 0.0
	_seek_scroll_ms = -1.0e9
	_last_frame_ms = 16.7
	_slow_windows = 0
	_last_press_ms.clear()
	_keys_held.clear()
	_release_ms.clear()
	_hit_count = 0
	_miss_count = 0
	_accuracy_sum = 0.0
	_judged_total = 0
	_base_expected = 0
	_limit_zones = 0
	_tier_counts = {"CRITICAL": 0, "PERFECT": 0, "GREAT": 0, "GOOD": 0, "BAD": 0, "MISS": 0}
	_red_breaks = 0
	_path_full = 0
	_path_fray = 0
	_path_lost = 0
	_early_count = 0
	_late_count = 0
	_errors.clear()
	_scatter.clear()
	_error_sum = 0.0
	_auto_origin_ms = _active_offset()
	_press_assignments.clear()
	_log.clear()
	_combo = 0
	_max_combo = 0
	_ordered_notes = _judgement_notes()
	_ordered_seeks.clear()
	for note in _ordered_notes:
		if note.type == "seek":
			_ordered_seeks.append(note)
	_dense_ids.clear()
	for i in _ordered_notes.size():
		var note := _ordered_notes[i]
		for j in [i - 1, i + 1]:
			if j < 0 or j >= _ordered_notes.size():
				continue
			if absf(_ordered_notes[j].beat - note.beat) <= 0.25:
				_dense_ids[note.id] = true
				break
	for note in _ordered_notes:
		var end_chart := chart.timing.beat_to_chart_ms(note.end_beat)
		# 关闭轨迹的 Path 等同 Tap：只判头，过期时间也按头算。
		if note.type == "path" and not note.show_trail:
			end_chart = chart.timing.beat_to_chart_ms(note.beat)
		_states[note.id] = {
			"target_ms": chart.timing.beat_to_chart_ms(note.beat),
			"end_ms": end_chart,
			"done": false,
			"head": false,
			"started": false,
			"head_judged": false,
			"tail_judged": false,
			"head_hit": false,
			"tail_hit": false,
			"path_tracker": PathTracker.for_note(note) if note.type == "path" else null,
			"path_finish_ms": INF,
			"path_tail_ref_chart_ms": end_chart,
			"path_tail_ref_ms": end_chart,
			"path_tail_deadline_ms": end_chart + TAIL_GOOD_MS,
			"path_tail_tier": "",
			"slide_cued": false,
			"path_auto_index": 0,
			"armed": false,
		}
	# Seek 的窗口是静态的：相邻 Seek 在中点切开，逐帧不再重算。
	for i in _ordered_seeks.size():
		var seek_note := _ordered_seeks[i]
		var seek_target := float(_states[seek_note.id]["target_ms"])
		var others: Array = []
		for j in range(i + 1, _ordered_seeks.size()):
			var other := _ordered_seeks[j]
			var other_target := float(_states[other.id]["target_ms"])
			if other_target > seek_target + SEEK_WINDOW_MS * 2.0:
				break
			if seek_arcs_overlap(seek_note, other):
				others.append(other_target)
		for j in range(i - 1, -1, -1):
			var other := _ordered_seeks[j]
			var other_target := float(_states[other.id]["target_ms"])
			if other_target < seek_target - SEEK_WINDOW_MS * 2.0:
				break
			if seek_arcs_overlap(seek_note, other):
				others.append(other_target)
		_states[seek_note.id]["seek_window"] = seek_window_cut(seek_target, others)
	# 双押 Anchor：一对只由 owner 判定，找出同拍反向的伙伴。
	_note_index.clear()
	_anchor_owner_ids.clear()
	for note in _ordered_notes:
		_note_index[note.id] = note
	var paired: Dictionary = {}
	for note in _ordered_notes:
		if note.type != "anchor" or paired.has(note.id):
			continue
		var partner := chart.anchor_partner(note)
		# Anchor 只认成对的：伙伴不存在/被禁用/不在本局判定列表里时，整颗跳过——
		# 不判、不计连击、不占准确率份额，也不进分母。
		if partner == null or not _note_index.has(partner.id):
			_states[note.id]["done"] = true
			continue
		var owner := note if note.id < partner.id else partner
		var other := partner if owner == note else note
		paired[owner.id] = true
		paired[other.id] = true
		_states[owner.id]["anchor_owner"] = true
		_states[owner.id]["anchor_pair_id"] = other.id
		_states[owner.id]["anchor_pending"] = []
		_states[other.id]["anchor_pair_id"] = owner.id
		_anchor_owner_ids.append(owner.id)
	# 从读头/回退点之后开始：起点之前的音符不判、不计分，避免一进局就一串 MISS。
	# 头判窗口已经过去的也要跳过——长 Hold / Path 的头在起点前时，玩家根本
	# 不可能按到，AUTO 也不该去补按一颗早就过期的音符。
	for note in _ordered_notes:
		var state: Dictionary = _states[note.id]
		# Tap 的 end_beat 在老谱面里常是 0（文件里只写 beat）：拿 end_ms 直接比
		# 会把它们全部当成“早就结束”，从播放头继续时所有 Tap 一进局就没人判。
		# 和 _judge_all 一样，结束时间不能早于判定时间。
		var live_end := maxf(float(state["end_ms"]), float(state["target_ms"]))
		if live_end < _timeline_start_ms - 1.0 \
				or float(state["target_ms"]) + HIT_WINDOW_MS < _timeline_start_ms - 1.0:
			state["done"] = true
	_judge_from = 0
	while _judge_from < _ordered_notes.size() and bool(_states[_ordered_notes[_judge_from].id]["done"]):
		_judge_from += 1
	# 预期音符数只在开局（或回放 seek 重算）时确定一次；Limit 断连不改分母。
	_limit_zones = 0
	for region in chart.regions:
		if String(region.kind) == "limit":
			_limit_zones += 1
	_base_expected = _count_expected_samples()
	# 从播放头开始 + AUTO：0 会让 _auto_step 同一帧把之前所有音符都补按一遍，
	# 长谱直接卡住。从第一颗还没结束的音符起。
	_auto_index = _judge_from
	_auto_cursor = Vector2.ZERO
	_auto_hold_keys.clear()
	_clear_path_motion_samples()
	# 扫键串：连续 Bell（≤45ms、角度在动）共用整条链的提前量。一次扫过去时
	# 先经过的铃能提前锁上，到各自判定线再结算，不会因为“扫得太快”漏掉后半段。
	var previous_bell: Note = null
	for note in _ordered_notes:
		if note.type != "bell":
			previous_bell = null
			continue
		if previous_bell != null:
			var state: Dictionary = _states[note.id]
			var previous: Dictionary = _states[previous_bell.id]
			var gap := float(state["target_ms"]) - float(previous["target_ms"])
			var step := absf(JudgeMath.angle_delta(note.angle, previous_bell.angle))
			if gap <= BELL_CHAIN_GAP_MS and step >= BELL_CHAIN_STEP_DEG:
				state["sweep_chain"] = true
				previous["sweep_chain"] = true
				state["arm_from"] = float(previous.get("arm_from", float(previous["target_ms"]) - BELL_WINDOW_MS))
		previous_bell = note
	for region in chart.regions:
		_red_states[region.id] = {"time": 0.0, "broken": false, "last_ms": -INF}
	if auto_play and not replay_mode and not offline_mode:
		_build_sfx_events()
	elif _replay_hits.is_empty():
		# 回放自带命中表时不在这里清：那张表与判定状态无关，seek 只重排游标。
		_sfx_events.clear()
		_sfx_event_cursor = 0


## AUTO 预排表：只放“时间已知”的打击音，anchor 仍由判定即时播。
## 必须按 ms 升序，原生 sched 环遇到第一个未来事件就会停住。
func _build_sfx_events() -> void:
	_sfx_events.clear()
	for note in _ordered_notes:
		var state: Dictionary = _states.get(note.id, {})
		if state.is_empty() or bool(state.get("done", false)):
			continue
		var target := float(state["target_ms"])
		match note.type:
			"tap", "hold":
				_sfx_events.append({"ms": target, "kind": "don", "pitch": 1.0})
			"path":
				_sfx_events.append({"ms": target, "kind": "don", "pitch": 1.0})
				if note.show_trail:
					_sfx_events.append({"ms": slide_start_ms(chart, note, _active_offset()),
						"kind": "slide", "pitch": 1.0})
					_sfx_events.append({"ms": float(state["end_ms"]), "kind": "tail", "pitch": 1.0})
			"bell", "seek":
				_sfx_events.append({"ms": target, "kind": "bell", "pitch": 1.0})
	_sfx_events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["ms"]) < float(b["ms"]))
	_rebase_sfx_events(_timeline_start_ms)


## 回放预排表：录制时已经知道每一颗命中，整张表按谱面时间升序提前交给原生层。
## 没有命中表的老回放保持空表，命中发生时仍走 _queue_replay_sfx。
func _build_replay_sfx_events() -> void:
	_sfx_events.clear()
	for hit in _replay_hits:
		var kind := String(hit.get("k", ""))
		# 未知 kind 会让 play_at 一直返回 false，卡住整条预排队列。
		if not HitSfx.PATHS.has(kind):
			continue
		_sfx_events.append({"ms": float(hit.get("t", 0.0)), "kind": kind,
			"pitch": float(hit.get("p", 1.0))})
	_sfx_events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["ms"]) < float(b["ms"]))
	_rebase_sfx_events(_timeline_start_ms)


func _rebase_sfx_events(from_ms: float) -> void:
	_sfx_event_cursor = 0
	while _sfx_event_cursor < _sfx_events.size() \
			and float(_sfx_events[_sfx_event_cursor]["ms"]) < from_ms - 1.0:
		_sfx_event_cursor += 1


## 预排时刻：`at_sec` 是混音播放头的输出时间（帧 / mix_rate），不是谱面秒。
## 播放头每个输出帧前进一帧，谱面则按 playback_rate 前进，所以除数是 playback_rate。
## 预先拉伸过音频的旧路径里 _audio_stream_rate 恰好等于 playback_rate；不要再用它。
static func sfx_sec_for(anchor_ms: float, anchor_sec: float, chart_ms: float, rate: float) -> float:
	return maxf(0.0, anchor_sec + (chart_ms - anchor_ms) / 1000.0 / maxf(0.01, rate))


func _set_sfx_anchor(chart_ms: float, stream_sec: float, settle_frames: int = 2) -> void:
	_sfx_anchor_ms = chart_ms
	_sfx_anchor_sec = stream_sec
	_rebase_sfx_events(chart_ms)
	_sfx_pump_cooldown = settle_frames


## 每帧只把 1 秒内的事件按升序送进原生层；at_sec 必须单调递增。
func _pump_sfx(chart_ms: float) -> void:
	if not _sfx_pre_scheduled or _hit_player == null or not _hit_player.playing:
		return
	if _sfx_pump_cooldown > 0:
		_sfx_pump_cooldown -= 1
		return
	var now_sec := sfx_sec_for(_sfx_anchor_ms, _sfx_anchor_sec, chart_ms, playback_rate)
	var horizon := now_sec + SFX_PREROLL_MS / 1000.0
	var pushed := 0
	while _sfx_event_cursor < _sfx_events.size() and pushed < SFX_PREROLL_MAX:
		var event: Dictionary = _sfx_events[_sfx_event_cursor]
		var at := sfx_sec_for(_sfx_anchor_ms, _sfx_anchor_sec,
			float(event["ms"]), playback_rate)
		if at > horizon:
			break
		_sfx_event_cursor += 1
		if at < now_sec - 0.02:
			continue
		if not _sfx.play_at(String(event["kind"]), at, float(event["pitch"])):
			return
		pushed += 1


## Chains are drawn as one Path (one head, one guide ball, one tail), so they
## are judged as one too. Child parts are folded into a synthetic root note;
## otherwise each part would demand an invisible extra head press.
func _judgement_notes() -> Array[Note]:
	var by_id := {}
	for note in chart.notes:
		by_id[note.id] = note
	var result: Array[Note] = []
	for note in chart.sorted_notes():
		if not chart.note_enabled(note):
			continue
		# 未知类型不参与判定，也不进准确率分母（校验器会报错）。
		if not Note.TYPES.has(note.type):
			continue
		if note.type == "path" and note.path_part > 0:
			continue
		if note.type != "path":
			result.append(note)
			continue
		var chain: Array[Note] = [note]
		var cursor: Note = note
		var seen := {note.id: true}
		while cursor.path_next_id >= 0 and by_id.has(cursor.path_next_id) and not seen.has(cursor.path_next_id):
			cursor = by_id[cursor.path_next_id]
			seen[cursor.id] = true
			chain.append(cursor)
		result.append(Preview3D.build_path_chain_note(note, chain) if chain.size() > 1 else note)
	result.sort_custom(func(a: Note, b: Note) -> bool: return a.beat < b.beat)
	return result


## 从当前起点往后有多少颗会被准确率计数的音符（一颗 Note 一个样本，不是部件数）。
## Path（有/无轨迹）、Anchor 对都算 1；单颗 Anchor 直接跳过，未知类型和 Limit 不进分母。
func _count_expected_samples() -> int:
	var total := 0
	for i in range(_judge_from, _ordered_notes.size()):
		var note := _ordered_notes[i]
		var state: Dictionary = _states[note.id]
		if bool(state.get("done", false)):
			continue
		match note.type:
			"anchor":
				# 成对的只有 owner 计数；伙伴不重复进分母，单颗 Anchor 已在开局跳过。
				if bool(state.get("anchor_owner", false)):
					total += 1
			"tap", "hold", "path", "bell", "seek":
				total += 1
	return total


## 准确率分母 = 音符数；Limit 断连不再补样本，只扣固定罚分。
func _expected_total() -> int:
	return _base_expected


func _load_playtest_stream(path: String) -> AudioStream:
	if path.is_empty():
		return null
	var job := Thread.new()
	if job.start(ChartIO.audio_stream_from_path.bind(path), Thread.PRIORITY_LOW) != OK:
		return ChartIO.audio_stream_from_path(path)
	_audio_load_jobs.append(job)
	while job.is_alive():
		await get_tree().process_frame
		if not is_inside_tree():
			return null
	var stream: AudioStream = job.wait_to_finish()
	_audio_load_jobs.erase(job)
	return stream


## 音频解码放在准备层后面；_start_audio() 到 GO 时才真正起播。
func _prepare_audio(token: int) -> void:
	_loaded_audio = null
	_loaded_audio_path = ""
	_audio_available = false
	_audio_stream_rate = 1.0
	_unified = AudioMix.engine_setting() == "unified" and AudioMix.has_native()
	var bench_audio := bench_mode and "--bench-audio" in OS.get_cmdline_user_args()
	if bench_mode and not bench_audio:
		return
	# 原生打击音层在后台解 PCM；和音乐加载并行，GO 之前基本已经就绪。
	if _sfx != null:
		var native_ready: bool = await _sfx.ensure_native_ready()
		if not native_ready:
			# 超时/扩展不可用：本局彻底走回退，避免后台稍后完成后切到未同步的独立播放器。
			_sfx.set_native_enabled(false)
	if token != _setup_token or not is_inside_tree():
		return
	var path := chart.audio_path
	if not path.begins_with("res://") and not path.begins_with("user://") and not path.is_absolute_path() and not chart_path.is_empty():
		path = ChartIO.resolve_path(chart_path, path)
	var base_path: String = await MediaIO.prepare_audio_async(path, get_tree())
	if token != _setup_token or not is_inside_tree():
		return
	if base_path.is_empty():
		base_path = path
	_loaded_audio_path = base_path
	var base: AudioStream = await _load_playtest_stream(base_path)
	if token != _setup_token or not is_inside_tree():
		return
	# 统一混音自己按 p_rate_scale 变速不变调（WSOLA），不再需要预先拉伸的文件（也省一次转码）。
	if absf(playback_rate - 1.0) >= 0.001 and not _unified:
		if not MediaIO.has_ffmpeg():
			_add_log("变速不变调需要 ffmpeg；回退变调。")
		else:
			var total_sec := base.get_length() / maxf(0.1, playback_rate) if base != null else 0.0
			var cached := MediaIO.rate_audio_cache_path(base_path, playback_rate)
			var stretched := cached if FileAccess.file_exists(cached) else ""
			if stretched.is_empty():
				# 第一次：子进程生成，READY 层的圆弧跟着进度走。
				stretched = await MediaIO.prepare_audio_at_rate_async(base_path, playback_rate, get_tree(),
					func(_ratio: float, seconds: float) -> void:
						if _ready_layer == null or total_sec <= 0.0:
							return
						_ready_progress = clampf(seconds / total_sec, 0.0, 0.99)
						_ready_layer.queue_redraw())
				if token != _setup_token or not is_inside_tree():
					return
			if not stretched.is_empty():
				var fast: AudioStream = await _load_playtest_stream(stretched)
				if token != _setup_token or not is_inside_tree():
					return
				if fast != null:
					_loaded_audio = fast
					_audio_stream_rate = playback_rate
					_audio_available = true
					print("[audio] playtest ", stretched, " -> ", fast, " stream_rate=", _audio_stream_rate)
					return
			_add_log("变速音频生成失败；回退变调。")
	_loaded_audio = base
	_audio_available = _loaded_audio != null
	if _audio_available:
		print("[audio] playtest ", base_path, " -> ", _loaded_audio, " bus=Music")
	if bench_audio:
		# 基准模式带音频时可以静音，只测解码开销。
		var music_bus := AudioServer.get_bus_index("Music")
		if music_bus >= 0:
			AudioServer.set_bus_volume_db(music_bus, -60.0)
	_prime_music_prefill()


## 起播前的同步预读（0.25s 源帧）实测 55–90ms 的阻塞。它原本落在 `_start_play()`
## 那一帧，就是每局开头都会看到的一次画面卡顿。准备层还盖着屏幕时先付掉。
func _prime_music_prefill() -> void:
	_music_primed_sec = NAN
	if not _unified or _sfx == null or _loaded_audio == null or _loaded_audio_path.is_empty():
		return
	if not MediaIO.has_ffmpeg() or chart == null:
		return
	var lead_sec := _prime_lead_sec()
	if not _sfx.start_music_stream(_loaded_audio.get_length()):
		return
	_music_decoder.reset() # 换流会清空原生环：兜底计数也从 0 起
	if not _restart_music_stream(lead_sec):
		return
	# 只有真的垫满才留标记；超时后交给起播时重新等，不能让 play() 打在空环上。
	if _wait_music_prefill(lead_sec):
		_music_primed_sec = lead_sec


## 起播位置换算成源秒（和 `_start_unified_audio` 里的 lead_sec 同一个口径）。
func _start_lead_sec() -> float:
	var start_ms := _replay_start_ms if replay_mode else chart.timing.beat_to_chart_ms(_timeline_start_beat)
	return (start_ms - chart.offset_ms) / 1000.0 / maxf(0.01, _audio_stream_rate)


## 预读/复用判据用的源秒：时间轴起点早于音频 0（lead < 0）时从 0 秒垫。
## 那种局是先放前奏静音、等时间轴走到音频 0 秒才 play(0)，读的就是环里的这一段。
## 不夹到 0 就没有预读：GO 那帧才起 ffmpeg，开头必定静音一段。
func _prime_lead_sec() -> float:
	return maxf(0.0, _start_lead_sec())


## 准备层预读过的位置和本次起播位置一致时，解码线程和环里的数据可以直接复用；
## 起播时别把它停掉，否则只剩预读的一小段，之后 BGM 静音。
static func keep_primed_decoder(primed_sec: float, lead_sec: float) -> bool:
	return not is_nan(primed_sec) and absf(primed_sec - lead_sec) <= 0.01


func _start_audio() -> void:
	_sfx_pre_scheduled = false
	_last_chart_ms = -INF
	_clock = AudioClock.new()
	_audio_delay_ms = 0.0
	var bench_audio := bench_mode and "--bench-audio" in OS.get_cmdline_user_args()
	# 回放从录制起点开始，不加预读：否则音频会比判定早一大截。
	_start_chart_ms = _replay_start_ms if replay_mode else chart.timing.beat_to_chart_ms(_timeline_start_beat)
	_visual_ms = _start_chart_ms
	_audio_start_chart_ms = chart.offset_ms
	# 重开/重进时先停掉旧播放器，避免音频叠加。统一模式下两个变量指向同一个节点。
	# 但准备层刚预读过同一个起播位置时，解码线程必须留着继续喂环：停掉就只剩预读的
	# 一小段，之后 BGM 静音，拖一下进度（重新起解码）才恢复。
	if not keep_primed_decoder(_music_primed_sec, _prime_lead_sec()):
		_music_decoder.stop()
	var previous_player := _audio
	if _audio != null:
		_audio.stop()
		remove_child(_audio)
		_audio.queue_free()
		_audio = null
	if _hit_player != null and _hit_player != previous_player:
		_hit_player.stop()
		remove_child(_hit_player)
		_hit_player.queue_free()
	_hit_player = null
	if _sfx != null:
		_sfx.set_external_playback(false)
	if bench_mode and not bench_audio:
		_audio_available = false
		_clock.start(_start_chart_ms, Time.get_ticks_usec())
		return
	if _loaded_audio == null:
		_audio_available = false
		_clock.start(_start_chart_ms, Time.get_ticks_usec())
		_add_log("音频不可用，使用系统时钟继续试玩。")
		return
	_audio_available = true
	if _unified and _start_unified_audio():
		_clock.start(_start_chart_ms, Time.get_ticks_usec())
		return
	# 回退：上一局可能把 BGM 交给了打击音层，先摘掉。
	if _sfx != null:
		_sfx.clear_music()
	_audio = AudioStreamPlayer.new()
	_audio.name = "PlaytestAudio"
	_audio.bus = "Music"
	add_child(_audio)
	_audio.stream = _loaded_audio
	# 音频已经按倍速预拉伸过（stream_rate = playback_rate）时保持原音高；回退到
	# 原始音频时用 pitch_scale 变调加速。
	_audio.pitch_scale = playback_rate / maxf(0.01, _audio_stream_rate)
	_audio.finished.connect(_finish)
	var lead_sec := (_start_chart_ms - chart.offset_ms) / 1000.0 / maxf(0.01, _audio_stream_rate)
	if lead_sec >= 0.0:
		_audio.play(lead_sec)
		_start_hit_player(lead_sec)
		_set_sfx_anchor(_start_chart_ms, lead_sec)
	else:
		# 时间轴比音频更长：先跑前奏静音，等时间轴走到音频 0 秒再起播。
		_audio_delay_ms = audio_delay_ms(_start_chart_ms, chart.offset_ms)
		_start_hit_player(0.0, false)
		_set_sfx_anchor(chart.offset_ms, 0.0)
	# 起播时刻交给 AudioClock：等音频真的出声后，用它自己的播放位置锚定，
	# 不再预测「下一次 mix + 驱动延迟」（那个值一次采样就能偏 40ms）。
	_clock.start(_start_chart_ms, Time.get_ticks_usec())


## 统一混音：一个播放器、一次 _mix()、一个 mix_frames。BGM 由同一个原生层解码后的
## PCM 混出，打击音仍按原速；时钟读的是同一个播放头。失败返回 false 交给旧路径。
func _start_unified_audio() -> bool:
	if _sfx == null or _loaded_audio_path.is_empty() or _loaded_audio == null:
		_unified = false
		return false
	if not MediaIO.has_ffmpeg():
		_unified = false
		_add_log("统一混音需要 ffmpeg 解码音频；本局回退到两播放器。")
		return false
	var rate := int(AudioServer.get_mix_rate())
	# lead < 0 = 时间轴起点早于音频 0：先放前奏静音，环从 0 秒垫（play_from）。
	var lead_sec := _start_lead_sec()
	var play_from := maxf(0.0, lead_sec)
	# 准备层里已经开好环并垫满同一个起播位置：GO 只复用，绝不在这一帧起 ffmpeg。
	var reuse := keep_primed_decoder(_music_primed_sec, play_from)
	# 流式解码：常驻 PCM 只有环大小（≤2s），曲长 10 分钟也不涨。
	if not reuse:
		# 走到这里说明准备层的预读没成功（解码启动失败/位置对不上）。冷启动仍要放音，
		# 但它是「开头静音一段 + 一帧卡顿」的直接嫌疑人，所以留一条证据。
		print("[audio] unified cold start at GO (prepare prefill missed) from=%.3fs" % play_from)
		_music_decoder.stop()
		if not _sfx.start_music_stream(_loaded_audio.get_length()):
			_unified = false
			_add_log("统一混音需要原生扩展；本局回退到两播放器。")
			return false
		_music_decoder.reset() # 新环是空的：兜底计数跟着清零
	var native := _sfx.get_native_stream(_loaded_audio.get_length())
	if native == null:
		_unified = false
		return false
	_sfx.set_external_playback(true)
	_audio = AudioStreamPlayer.new()
	_audio.name = "PlaytestAudio"
	# 交替总线：音乐/打击音增益由混音器换算，Master 仍保留全局效果。
	_audio.bus = "Master"
	add_child(_audio)
	_audio.stream = native
	_audio.pitch_scale = playback_rate / maxf(0.01, _audio_stream_rate)
	_audio.finished.connect(_finish)
	# 统一流里 BGM 与打击音同一个播放头；非 1× 只是 BGM 按 p_rate_scale 变速不变调，
	# 预排的 at_sec 仍然落在同一个播放头上，所以倍速不再关闭预排。
	_sfx_pre_scheduled = (auto_play or replay_mode) and not offline_mode
	if _sfx_pre_scheduled and not replay_mode and _sfx_events.is_empty():
		_build_sfx_events()
	# 同一个节点同时是音乐与打击音播放器：只有一个播放头，不可能互相对不上。
	_hit_player = _audio
	# 冷启动只许在这里发生一次；复用路径这里只兜底确认环里还有预读。
	if reuse or _restart_music_stream(play_from, rate):
		_wait_music_prefill(play_from)
	if lead_sec >= 0.0:
		# 上一局/上一段回放留在原生 sched 环里的未来事件会把新预排堵在队列后面
		# （回放开头整段没打击音，拖一下进度才恢复）。和双播放器路径、seek 一样先清环。
		_sfx.reset_native(lead_sec)
		_audio.play(lead_sec)
		_set_sfx_anchor(_start_chart_ms, lead_sec)
	else:
		_audio_delay_ms = audio_delay_ms(_start_chart_ms, chart.offset_ms)
		_sfx.reset_native(0.0)
		_set_sfx_anchor(chart.offset_ms, 0.0)
	_music_primed_sec = NAN
	_apply_unified_gains()
	return true


## 解码器从 from_sec 重开；先让原生层丢掉旧位置的数据（generation 自增使旧线程的推送失效）。
func _restart_music_stream(from_sec: float, rate: int = 0) -> bool:
	if not _unified or _sfx == null or _loaded_audio_path.is_empty():
		return false
	_sfx.reset_music_stream()
	_music_decoder.reset() # 环刚被清空（tail = head）：兜底计数必须回到 0
	var mix_rate := rate if rate > 0 else int(AudioServer.get_mix_rate())
	if not _music_decoder.start(_sfx.get_native_stream(), _loaded_audio_path, mix_rate, maxf(0.0, from_sec)):
		_add_log("流式解码启动失败；BGM 将静音，打击音仍按同一播放头。")
		return false
	return true


## 起播前先让解码线程把环读够。ffmpeg 启动/管道首包要几十毫秒，这段时间混音器
## 已经按播放头输出静音；不垫满，音乐就整首晚于谱面，倍速下偏差还会按倍率放大。
## 判据是环里的实际占用（head - tail）。原生 getter 不在时退回 pushed_frames，
## 那是上界（播放中不跟踪消费），只够在起播前用。
## 返回是否真的垫够了。超时只记日志，调用方必须继续 play（否则整首静音）。
func _wait_music_prefill(from_sec: float = 0.0) -> bool:
	var need_sec := UNIFIED_PREFILL_SEC
	var source_sec := _loaded_audio.get_length() if _loaded_audio != null else 0.0
	if source_sec > 0.0:
		need_sec = minf(need_sec, maxf(0.0, source_sec - maxf(0.0, from_sec)))
	if need_sec <= 0.0:
		return true
	var need := maxi(1, roundi(need_sec * float(AudioServer.get_mix_rate())))
	var deadline := Time.get_ticks_msec() + UNIFIED_PREFILL_TIMEOUT_MS
	while _music_decoder.buffered_frames() < need and Time.get_ticks_msec() < deadline:
		OS.delay_msec(2)
	if _music_decoder.buffered_frames() < need:
		print("[audio] unified prefill timeout: ring %d/%d frames from=%.3fs" % [
			_music_decoder.buffered_frames(), need, maxf(0.0, from_sec)])
		_add_log("统一混音起播前预读不足 %d/%d 帧；开头可能偏晚。" % [
			_music_decoder.buffered_frames(), need])
		return false
	return true


## 总线滑杆在统一模式下不再经过 AudioServer 的 Music/SFX 总线，换算成引擎增益。
## play() 之后 playback 可能还没挂上，退一帧再试，避免音量停在默认值。
func _apply_unified_gains(retry: int = 2) -> void:
	if not _unified or _audio == null:
		return
	var playback := _audio.get_stream_playback() if _audio.playing else null
	if playback == null or not playback.has_method("set_gains"):
		if retry > 0:
			call_deferred("_apply_unified_gains", retry - 1)
		return
	var sfx_gain := 0.0 if (_sfx == null or _sfx.muted) else AudioMix.bus_gain("SFX")
	playback.call("set_gains", AudioMix.bus_gain("Music"), sfx_gain)


## 原生打击音单独走 SFX 总线（AudioStreamSynchronized 没有按成员分 bus 的能力，
## 会把音符并进 Music）。两个播放器同帧 play，共享音频服务器的块边界和 lookahead。
func _start_hit_player(from_sec: float, autoplay: bool = true) -> void:
	if _sfx == null:
		return
	var music_length := _loaded_audio.get_length() if _loaded_audio != null else 0.0
	if chart != null:
		music_length = maxf(music_length, chart.timing.beat_to_chart_ms(chart.duration_beats())
			/ 1000.0 / maxf(0.01, _audio_stream_rate) + 5.0)
	var native := _sfx.get_native_stream(maxf(1.0, music_length))
	if native == null:
		_sfx.set_external_playback(false)
		return
	_sfx.set_external_playback(true)
	# AUTO 和新回放的整张预排表都已知；老回放（没有命中表）仍按命中即时排队。
	# legacy 回退层按流时间走，只有预拉伸过（rate == stream_rate）时预排才对得上。
	_sfx_pre_scheduled = (auto_play or replay_mode) and not offline_mode \
		and is_equal_approx(playback_rate, _audio_stream_rate)
	if _sfx_pre_scheduled and not replay_mode and _sfx_events.is_empty():
		_build_sfx_events()
	if _hit_player != null:
		_hit_player.stop()
		remove_child(_hit_player)
		_hit_player.queue_free()
	_hit_player = AudioStreamPlayer.new()
	_hit_player.name = "PlaytestHitLayer"
	_hit_player.bus = "SFX"
	_hit_player.stream = native
	add_child(_hit_player)
	# 新 playback 的 _start() 只清声部、不清环；先 reset_at 把上一局残留的 sched 事件清掉。
	native.call("reset_at", maxf(0.0, from_sec))
	if autoplay:
		_hit_player.play(maxf(0.0, from_sec))


func _process(delta: float) -> void:
	LoadTrace.frame_tick(delta)
	var proc_start := Time.get_ticks_usec()
	var hitch_frame_ms := delta * 1000.0
	var hitch_gap_ms := 0.0
	var hitch_active := false
	var phases := {"sfx": 0, "judge": 0, "preview": 0, "hud": 0, "probe": 0}
	if _hitch_log != null:
		var now_us := Time.get_ticks_usec()
		if _hitch_last_usec > 0 and _running and not _paused and not _finished and not offline_mode:
			hitch_gap_ms = float(now_us - _hitch_last_usec) / 1000.0
			hitch_active = hitch_gap_ms >= _hitch_limit_ms()
		_hitch_last_usec = now_us
	var phase_t := 0
	if _preview != null:
		# 轨道光效的「按下」只认判定输入：键盘或左右键按住期间亮，暂停/结算/倒计时回落。
		_preview.track_pressed = _running and not _paused and not _finished and not _keys_held.is_empty()
	if _ready_layer != null and _ready_layer.visible:
		if _reveal_hold_frames > 0:
			# READY 还盖着：先把下一帧的 3D/Canvas 真正画一遍，再收层。
			_reveal_hold_frames -= 1
			if _preview != null:
				# Playtest 已经每帧驱动 prepare_playtest_frame；这里再开 set_process
				# 会让 Preview3D._process 跑第二次，所有按 delta 老化的效果变成 2×。
				assert(not _preview.is_processing(),
					"Playtest drives Preview3D; do not enable its _process")
				_preview.prepare_playtest_frame(_timeline_start_beat, delta)
			if _reveal_hold_frames == 0:
				_ready_layer.visible = false
			return
		_process_ready(delta)
		return
	if not _pending_results.is_empty():
		_results_hold -= delta
		if _results_hold <= 0.0:
			_show_results()
		return
	if not _running or chart == null or _paused:
		return
	var chart_ms := _chart_ms()
	if _audio_delay_ms > 0.0 and _audio != null and chart_ms >= _audio_start_chart_ms:
		_audio_delay_ms = 0.0
		_audio.play(0.0)
		if _hit_player != null and _hit_player != _audio:
			_hit_player.play(0.0)
		_apply_unified_gains()
	_last_frame_ms = clampf(delta * 1000.0, 1.0, 200.0)
	if hitch_active:
		phase_t = Time.get_ticks_usec()
	if _sfx_pre_scheduled:
		_pump_sfx(chart_ms)
	if _unified and _audio != null and Time.get_ticks_msec() - _gain_check_ms > 250:
		_gain_check_ms = Time.get_ticks_msec()
		_apply_unified_gains()
	if hitch_active:
		phases["sfx"] = Time.get_ticks_usec() - phase_t
	if _audio_debug and not offline_mode:
		_debug_audio_tick()
	var judge_ms := chart_ms + _active_offset()
	_judge_ms_now = judge_ms
	# 判定/输入的时刻用真实音频时钟；画面只追它，卡顿时单帧最多走一帧。
	_visual_ms = chart_ms if offline_mode else VisualClock.advance(_visual_ms, chart_ms, _last_frame_ms)
	if not offline_mode and absf(chart_ms - _visual_ms) > VISUAL_SNAP_MS:
		_visual_ms = chart_ms
	var beat := chart.timing.chart_ms_to_beat(chart_ms)
	var visual_beat := chart.timing.chart_ms_to_beat(_visual_ms)
	_preview.playing = true
	if hitch_active:
		phase_t = Time.get_ticks_usec()
	_preview.prepare_playtest_frame(visual_beat, delta)
	if hitch_active:
		phases["preview"] = Time.get_ticks_usec() - phase_t
	if replay_mode:
		_apply_replay_input(judge_ms)
	elif auto_play:
		_auto_step(judge_ms, visual_beat, delta)
		_preview.mouse_screen = _auto_cursor
		_preview._update_cursor()
	# 判定只认音频时钟：渲染帧再长也只影响「多久看一次」，不影响「判到哪一刻」。
	if hitch_active:
		phase_t = Time.get_ticks_usec()
	_judge_span(judge_ms, beat)
	if hitch_active:
		phases["judge"] = Time.get_ticks_usec() - phase_t
	_clear_path_motion_samples()
	if bench_mode:
		_bench_tick(judge_ms, visual_beat)
		_bench_mouse(beat)
		if "--bench-tilt" in OS.get_cmdline_user_args():
			# 模拟鼠标持续移动带来的镜头视差（get_local_mouse_position 无法在基准里伪造）。
			_preview._tilt_target = Vector2(sin(beat * 3.0), cos(beat * 2.3)) * 7.0
	# 离线导出时不能按墙钟降画质：两次导出会因为机器忙闲得到不同画面。
	if not offline_mode:
		if hitch_active:
			phase_t = Time.get_ticks_usec()
		_probe_frame_time()
		if hitch_active:
			phases["probe"] = Time.get_ticks_usec() - phase_t
	if _frame_last_beat >= 0.0:
		if absf(beat - _frame_last_beat) < 0.000001:
			_beat_stalls += 1
	_frame_last_beat = beat
	if hitch_active:
		phase_t = Time.get_ticks_usec()
	_update_hud_state()
	_update_replay_bar()
	if hitch_active:
		phases["hud"] = Time.get_ticks_usec() - phase_t
	if beat > chart.duration_beats() + 2.0 and not offline_mode:
		# osu 口径：对局和回放都在「最后一颗 +2 拍」结束，结果页立刻出来；
		# 音乐不在这里停，继续放到尾（见 _finish），离开时淡出。
		if replay_mode:
			_exit_replay()
		else:
			_finish()
	_prune_input_queues(judge_ms)
	if _recording and _record != null:
		var offset_now := _active_offset()
		if absf(offset_now - _record_offset) > 0.01:
			_record_offset = offset_now
			_record.add_offset(judge_ms, offset_now)
	if hitch_active:
		_write_hitch(hitch_frame_ms, hitch_gap_ms,
			float(Time.get_ticks_usec() - proc_start) / 1000.0, phases)


## 开始录制本局输入。
func _start_recording() -> void:
	# AUTO 也录合成输入（_auto_step 会写进同一份 Replay）：
	# 不录的话结算页的「回放本局 / 导出回放」对 AUTO 局完全没有反应。
	_record = Replay.new()
	_replay_hits.clear()
	_record.coords = Replay.COORDS_UNIT
	_record.chart_path = chart_path
	# hash 按原谱算：镜像只是本局的副本，拿镜像后的音符算会让回放永远匹配不上原谱。
	_record.chart_hash = Replay.hash_chart(_source_chart if _source_chart != null else chart)
	_record.start_beat = start_beat
	_record.settings = {
		"offset_ms": _active_offset(),
		# 录制时的镜像，回放/导出时原样还原。
		"mirror": mirror_mode,
		"flow": _preview.flow_scale,
		"cursor_scale": _preview.cursor_scale,
		"note_skin": _preview.note_skin,
		"perfect_fx": _preview.show_perfect_fx,
		"timing_detail": timing_detail,
		"track_glow": _preview.track_glow,
		"track_particles": track_particles,
		# 回放沿用录制时的打击音设置，声音才对得上（老回放只有 hit_sfx 字符串）。
		"mute_hit_sfx": bool(_app.mute_hit_sfx) if _app != null else false,
		# 自定义「音符开头」音效同理：回放/导出要能听到录制时的那一份。
		"hit_sfx_custom": _sfx.custom_head_path if _sfx != null else "",
		# 「Path 启动音」也一起记，回放时不会突然换回内置提示音。
		"path_sfx_custom": _sfx.custom_slide_path if _sfx != null else "",
		# 录制倍速：回放按当时的倍速重演，而不是掉回 1×。
		"rate": playback_rate,
		# 光标坐标是相对试玩窗口记的；导出 1280x720 时要用它换算倾斜。
		"cursor_size": [_preview.size.x, _preview.size.y],
		# 换画幅时判定容差要带着录制时的音符图形半径一起缩放。
		"judge_graphic": [_preview.note_graphic_radius("anchor"),
			_preview.note_graphic_radius("path")],
		# 报错/匹配时用：「这张回放是哪首曲子的哪个难度」。
		"title": String(chart.metadata.get("title", "")) if chart != null else "",
		"version": String(chart.metadata.get("version", "")) if chart != null else "",
	}
	_record_offset = _active_offset()
	_recording = true
func _enter_replay(data: Replay) -> void:
	replay_mode = true
	_recording = false
	_record = null
	_preview.custom_cursor_visible = true
	# 关键：清掉上一局残留的输入状态。「回放本局」复用的是同一个 Playtest，
	# 上一局按住的键还在 _keys_held 里，Hold 尾判会直接按「一直按住」结算，
	# 结果就和本局 / 导入回放对不上（实测 HOLD 尾判误差 +146ms vs +0ms）。
	_keys_held.clear()
	_release_ms.clear()
	_last_press_ms.clear()
	_key_presses.clear()
	_seek_presses.clear()
	_clear_path_motion_samples()
	_seek_scroll_dir = -1
	_seek_scroll = 0.0
	_seek_scroll_ms = -INF
	_replay_events = data.events
	_replay_hits = data.hits
	_replay_coords = data.coords
	var recorded_size: Array = data.settings.get("cursor_size", [])
	if recorded_size.size() >= 2:
		_replay_recorded_size = Vector2(float(recorded_size[0]), float(recorded_size[1]))
	_replay_graphic_radius = Vector2.ZERO
	var judge_graphic: Array = data.settings.get("judge_graphic", [])
	if judge_graphic.size() >= 2:
		_replay_graphic_radius = Vector2(float(judge_graphic[0]), float(judge_graphic[1]))
	_replay_index = 0
	_replay_ms = chart.timing.beat_to_chart_ms(start_beat)
	_replay_start_ms = _replay_ms
	_offset_override = float(data.settings.get("offset_ms", 0.0))
	_replay_start_offset = _offset_override
	# 回放跨度 = 谱面长度（和对局一致；片尾音乐照常放，但不占进度条）。
	_replay_total_ms = chart.timing.beat_to_chart_ms(chart.duration_beats())
	_build_replay_sfx_events()
	_timeline_start_beat = start_beat
	_replay_cursor = Vector2.INF
	_preview.flow_scale = float(data.settings.get("flow", _preview.flow_scale))
	_preview.cursor_scale = float(data.settings.get("cursor_scale", _preview.cursor_scale))
	if data.settings.has("note_skin"):
		_preview.note_skin = String(data.settings["note_skin"])
	if data.settings.has("perfect_fx"):
		_preview.show_perfect_fx = bool(data.settings["perfect_fx"])
	if data.settings.has("timing_detail"):
		timing_detail = bool(data.settings["timing_detail"])
	if data.settings.has("track_glow"):
		_preview.track_glow = bool(data.settings["track_glow"])
	if data.settings.has("track_particles"):
		track_particles = bool(data.settings["track_particles"])
	_preview.track_particles = track_particles
	if data.settings.has("mute_hit_sfx") and _sfx != null:
		_sfx.set_muted(bool(data.settings["mute_hit_sfx"]))
	elif data.settings.has("hit_sfx") and _sfx != null:
		_sfx.set_muted(String(data.settings["hit_sfx"]) == "mute")
	if data.settings.has("hit_sfx_custom") and _sfx != null:
		_sfx.set_custom_head(String(data.settings["hit_sfx_custom"]))
	if data.settings.has("path_sfx_custom") and _sfx != null:
		_sfx.set_custom_slide(String(data.settings["path_sfx_custom"]))
	for event in _replay_events:
		if String(event.get("k", "")) == "move":
			_replay_cursor = _replay_point(float(event.get("x", 0.0)), float(event.get("y", 0.0)))
			break
	# 关键：回放时让 preview 用「录制里的光标」。auto_cursor 是 INF 时，
	# _draw 会退回 get_local_mouse_position()，玩家的真实鼠标会顶掉回放光标，
	# Path/金键这类靠光标位置的判定就会和本局不一致（普遍偏低）。
	if _replay_cursor.is_finite():
		_preview.auto_cursor = _replay_cursor
		_preview.mouse_screen = _replay_cursor
		_preview._update_cursor()
	if _replay_bar != null:
		_replay_bar_input_ms = Time.get_ticks_msec()
		_set_replay_bar_visible(true)
	_update_replay_bar()
	_add_log("REPLAY 载入 %d 个事件" % _replay_events.size())


## 把到时间的事件全部重放；判定拿到的时间戳就是录制时的那个。
func _dispatch_replay(judge_ms: float) -> void:
	while _replay_index < _replay_events.size():
		var event: Dictionary = _replay_events[_replay_index]
		if float(event.get("t", 0.0)) > judge_ms:
			break
		_replay_index += 1
		_apply_replay_event(event)


func _apply_replay_event(event: Dictionary) -> void:
	var stamp := float(event.get("t", 0.0))
	match String(event.get("k", "")):
		"move":
			var point := _replay_point(float(event.get("x", 0.0)), float(event.get("y", 0.0)))
			_replay_cursor = point
			if _preview != null:
				_preview.auto_cursor = point
			_queue_path_motion(point, stamp)
		"press":
			var key := int(event.get("key", 0))
			_key_presses.append({
				"time": stamp,
				"lo": float(event.get("lo", stamp)),
				"hi": float(event.get("hi", stamp)),
				"mouse": _replay_point(float(event.get("x", 0.0)), float(event.get("y", 0.0))),
				"angle": float(event.get("a", 0.0)),
				"u": float(event.get("u", 0.0)),
				"valid": bool(event.get("v", false)),
				"key": key,
			})
			_keys_held[key] = true
			_release_ms.erase(key)
		"release":
			var released := int(event.get("key", 0))
			_keys_held.erase(released)
			_release_ms[released] = stamp
		"seek":
			var seek_press := {
				"time": stamp,
				"lo": float(event.get("lo", stamp)),
				"hi": float(event.get("hi", stamp)),
				"orien": int(event.get("dir", 0)),
			}
			# 旧回放没有坐标：只有窄 Seek 才需要，缺省时按「不检查位置」处理。
			if event.has("x") and event.has("y"):
				seek_press["mouse"] = _replay_point(float(event["x"]), float(event["y"]))
			_seek_presses.append(seek_press)
		"offset":
			_offset_override = float(event.get("v", 0.0))


## 丢掉已经过了判定窗口的按键/滚轮事件，_process 和 seek 共用。
func _prune_input_queues(judge_ms: float) -> void:
	var keep_ms := PRESS_KEEP_MS
	while not _key_presses.is_empty() and float(_key_presses[0].get("hi", _key_presses[0].get("time", -INF))) < judge_ms - keep_ms:
		_key_presses.pop_front()
	# 滚轮要留到同向第二格到来（最多 120ms 间隔），不能按按键的 34ms 清掉。
	while not _seek_presses.is_empty() and float(_seek_presses[0].get("hi", _seek_presses[0].get("time", -INF))) < judge_ms - SEEK_KEEP_MS:
		_seek_presses.pop_front()


## 喂事件 + 把光标摆到录制位置。_process 和 seek 共用。
func _apply_replay_input(judge_ms: float) -> void:
	_dispatch_replay(judge_ms)
	if _replay_cursor.is_finite():
		_preview.mouse_screen = _replay_cursor
		_preview._update_cursor()


## 拖动进度条：回放是确定性的，所以「跳到某处」= 从头快进重算到那里。
## 2 分钟的谱约 7500 步，实测几百毫秒；判定结果与慢放时完全一致。
func _seek_replay(fraction: float) -> void:
	if not replay_mode or chart == null or not _running or _finished:
		return
	var span := maxf(1.0, _replay_total_ms - _replay_start_ms)
	var target := _replay_start_ms + clampf(fraction, 0.0, 1.0) * span
	if absf(target - _replay_ms) < 2.0:
		return
	_sim_silent = true
	_replay_index = 0
	_replay_cursor = Vector2.INF
	_offset_override = _replay_start_offset
	_init_states()
	# 重算也必须从“没有上一次判定”开始，否则第一帧会拿旧时刻做一次巨大跨度结算。
	_last_judge_ms = -1.0
	# 后退必须把画面上的判定痕迹也清掉：前进时已经标成 hit/miss 的音符会被
	# Preview3D 直接跳过绘制，只重置判定状态的话它们就永远消失了。
	_preview.reset_path_cuts()
	_replay_ms = _replay_start_ms
	var guard := 0
	while _replay_ms < target and guard < 400000:
		guard += 1
		_replay_ms = minf(_replay_ms + SEEK_STEP_MS, target)
		var judge_ms := _replay_ms + _active_offset()
		_apply_replay_input(judge_ms)
		# 和实时播放同一条路径：4.17ms 子步结算，帧步长/平台不再改变 Path 尾判。
		_judge_span(judge_ms, chart.timing.chart_ms_to_beat(_replay_ms))
		_clear_path_motion_samples()
		_prune_input_queues(judge_ms)
	_sim_silent = false
	# 先重锚时钟，再刷新 HUD/画面：_update_hud_state() 会经过 _chart_ms()，
	# 旧时钟会把 _replay_ms 又推回原来的位置，后退就白拖了。
	var target_ms := _replay_ms
	var beat_now := chart.timing.chart_ms_to_beat(target_ms)
	_clock = AudioClock.new()
	_clock.start(target_ms, Time.get_ticks_usec())
	_replay_ms = target_ms
	_last_chart_ms = target_ms
	_judge_ms_now = target_ms + _active_offset()
	# 暂停中拖动时 _process 不跑，这里手动把画面刷新到目标时刻。
	_preview.playing = true
	_visual_ms = target_ms
	_preview.time_beat = beat_now
	_preview.prepare_playtest_frame(beat_now, 0.0)
	_update_hud_state()
	_update_replay_bar()
	# HUD 刷新可能经过 _chart_ms() 把时钟往前带 0.1–0.3ms；落点要以目标为准。
	_replay_ms = target_ms
	_last_chart_ms = target_ms
	_visual_ms = target_ms
	_judge_ms_now = target_ms + _active_offset()
	_seek_audio_to(target_ms)
	if target >= _replay_total_ms - 1.0:
		_finish()


## 快进后把音频也挪到同一位置，否则画面对了、声音还在原地。
func _seek_audio_to(ms: float) -> void:
	if not _audio_available or _audio == null:
		return
	var from_sec := maxf(0.0, (ms - float(chart.offset_ms)) / 1000.0 / maxf(0.01, _audio_stream_rate))
	if _sfx != null:
		_sfx.reset_native(from_sec)
		_set_sfx_anchor(ms, from_sec)
	if _unified:
		if _restart_music_stream(from_sec):
			# 解码器刚重开：等环垫满再 play，否则 seek 后第一段是静音。
			_wait_music_prefill(from_sec)
	if _paused:
		# 暂停中快进：不要在暂停时重新 play，只把流位置挪过去，恢复时从新位置继续。
		_audio.seek(from_sec)
		if _hit_player != null and _hit_player != _audio:
			_hit_player.seek(from_sec)
		return
	_audio.play(from_sec)
	if _hit_player != null and _hit_player != _audio:
		_hit_player.play(from_sec)


## 快进模拟时静音：seek 会重跑几千步，不能把音效全放出来。
func _play_hit(kind: String, pitch: float = 1.0) -> void:
	if _sfx == null:
		return
	if sfx_capture != null:
		# 离线导出整局静音，听不到声音：把事件连同时间收集起来，导出器混成音轨。
		sfx_capture.append({"t": _chart_ms(), "k": kind, "p": pitch})
		return
	if _sim_silent:
		return
	# 录制实际命中：回放时整张表提前进原生调度环，不再等命中发生才补排。
	if _recording and _record != null:
		_record.add_hit(_chart_ms(), kind, pitch)
	# AUTO 的整张预排表已知；回放自带命中表时整张表也已知，两者都不再即时出声。
	if _sfx_pre_scheduled:
		if replay_mode:
			if not _replay_hits.is_empty():
				# 表里已经有这一声（含 anchor），这里再响就是双声。
				return
			if kind in SFX_PRE_KINDS:
				_queue_replay_sfx(kind, pitch)
				return
		elif kind in SFX_PRE_KINDS:
			return
	_sfx.play(kind, pitch)


## 老回放没有命中表：press 只带按键/坐标，不带 kind，无法提前映射成音符命中；
## 所以这里在命中真正发生时把音效排到当前音频时间。复用 AUTO 的锚点、1 秒窗口
## 和游标，但这是“当前音频时间”的排程，不是对原始 press 的采样级还原。
func _queue_replay_sfx(kind: String, pitch: float) -> void:
	var ms := _chart_ms()
	_sfx_events.append({"ms": ms, "kind": kind, "pitch": pitch})
	_pump_sfx(ms)


## 回放时用录制里的 offset，不去改用户设置。
func _active_offset() -> float:
	if not is_nan(_offset_override):
		return _offset_override
	return float(_app.playtest_offset_ms if _app != null else 0.0)
func _export_replay_file() -> void:
	var data := _current_replay()
	if data == null:
		_notify_result("这一局没有可导出的回放（AUTO 演示不录制输入）")
		return
	if _replay_export_dialog == null:
		_replay_export_dialog = FileDialog.new()
		_replay_export_dialog.use_native_dialog = true
		_replay_export_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
		_replay_export_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_replay_export_dialog.title = "导出回放"
		_replay_export_dialog.add_filter("*.replay", "Tamaki 回放")
		_replay_export_dialog.file_selected.connect(_export_replay_to)
		add_child(_replay_export_dialog)
	_replay_export_dialog.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
	var title := String(chart.metadata.get("title", "replay")) if chart != null else "replay"
	var diff := String(chart.metadata.get("version", "")) if chart != null else ""
	var suggest := title + ("" if diff.is_empty() else " [" + diff + "]")
	_replay_export_dialog.current_file = suggest.validate_filename() + ".replay"
	_replay_export_dialog.popup_centered_ratio(0.7)


## 真正写盘（抽出来便于测试）。
func _export_replay_to(path: String) -> void:
	var data := _current_replay()
	if data == null:
		_notify_result("这一局没有可导出的回放")
		return
	if not path.to_lower().ends_with(".replay"):
		path += ".replay"
	if not _save_replay_to(path):
		_notify_result("导出回放失败：%s" % path)
		return
	var size := 0
	if FileAccess.file_exists(path):
		size = FileAccess.get_file_as_bytes(path).size()
	_notify_result("已导出回放：%s（%d 个事件，%.1f KB）" % [
		path.get_file(), data.event_count(), float(size) / 1024.0])
func _current_replay() -> Replay:
	if replay_mode:
		return replay_source
	return _record


## Windows 不允许这几个字符出现在文件名里。
func _sanitize_file_name(text: String) -> String:
	var out := ""
	for ch in text:
		out += "_" if ch in "/\\:*?\"<>|" else ch
	out = out.strip_edges()
	return out if not out.is_empty() else "replay"


func _show_toast(message: String) -> void:
	if _toast_label == null:
		_toast_label = Label.new()
		_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_toast_label.add_theme_font_size_override("font_size", 13)
		_toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_toast_label)
		_toast_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
		_toast_label.offset_left = -420
		_toast_label.offset_right = 420
		_toast_label.offset_top = -96
		_toast_label.offset_bottom = -66
	_toast_label.text = message
	_toast_label.modulate.a = 1.0
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(2.5)
	_toast_tween.tween_property(_toast_label, "modulate:a", 0.0, 0.6)


## 退出回放：停在这里，把结算界面放回来（和这一局打完时看到的是同一个）。
func _exit_replay(immediate: bool = false) -> void:
	if not replay_mode:
		return
	if not _finished:
		_finish(not immediate)
	if _replay_bar != null:
		_set_replay_bar_visible(false)
	if _results != null and _pending_results.is_empty():
		_results.visible = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _request_replay() -> void:
	if replay_mode:
		# 回放结束后再点一次 = 用同一份录制重头再放一遍。
		if replay_source != null:
			replay_requested.emit(replay_source)
		return
	if _record == null or _record.event_count() == 0:
		return
	replay_requested.emit(_record)


## 驱动报告 0 的平台上用设置里的回退值（Android/Web 常见）。
## 统一混音的输出比 playhead 晚一个限幅 lookahead，必须算进“听到的时间”。
func _effective_latency() -> float:
	var base := 0.0
	if _app != null:
		base = _app.effective_latency_sec()
	else:
		base = maxf(0.0, AudioServer.get_output_latency())
	if _unified:
		base += AudioMix.LIMITER_LOOKAHEAD_MS / 1000.0
	return base


## --audio-debug：每帧记一行 BGM 与打击音播放头的帧数，用来验证两者是否稳定。
## 只写 user://audio_debug.csv，不参与判定；没有原生层时整段跳过。
## 每帧而不是每 250ms：250ms 的采样间隔看不到 512 帧（10.7ms）的块边界，
## 块周期和回调抖动就没法从 CSV 反推。
func _debug_audio_tick() -> void:
	if _hit_player == null or _audio == null:
		return
	if _audio_debug_file == null:
		_audio_debug_file = FileAccess.open("user://audio_debug.csv", FileAccess.WRITE)
		if _audio_debug_file == null:
			return
		_audio_debug_start_ms = Time.get_ticks_msec()
		_audio_debug_last_ms = -1
		_audio_debug_file.store_line(
			"t_ms,hit_frames,bgm_frames,clock_ms,latency_ms,tslm_ms,mix_rate,playing,"
			+ "mix_blocks,block_frames,max_gap_ms")
	var now := Time.get_ticks_msec()
	if now == _audio_debug_last_ms or not _hit_player.playing:
		return
	var playback := _hit_player.get_stream_playback()
	if playback == null or not playback.has_method("get_playhead_frames"):
		return
	_audio_debug_last_ms = now
	var rate: float = AudioServer.get_mix_rate()
	var blocks := 0
	var block_frames := 0
	var max_gap := 0.0
	if playback.has_method("get_mix_blocks"):
		blocks = int(playback.call("get_mix_blocks"))
		block_frames = int(playback.call("get_last_block_frames"))
		max_gap = float(playback.call("get_max_block_gap_ms"))
	_audio_debug_file.store_line("%d,%d,%d,%.1f,%.4f,%.3f,%d,%d,%d,%d,%.3f" % [
		now - _audio_debug_start_ms,
		int(playback.call("get_playhead_frames")),
		int(round(_audio.get_playback_position() * rate)),
		_clock.clock_ms if _clock != null else 0.0,
		AudioServer.get_output_latency() * 1000.0,
		AudioServer.get_time_since_last_mix() * 1000.0,
		int(rate),
		1 if _audio.playing else 0,
		blocks, block_frames, max_gap])
	_audio_debug_file.flush()


func _chart_ms() -> float:
	var clock_start := Time.get_ticks_usec() if OS.is_debug_build() else 0
	var value := _chart_ms_inner()
	if clock_start > 0 and _preview != null:
		_preview.note_audio_usec(Time.get_ticks_usec() - clock_start)
	return value


func _chart_ms_inner() -> float:
	# 离线导出：第 k 帧的时间由导出器给定，和机器快慢、音频时钟都无关。
	if offline_mode:
		_last_chart_ms = offline_ms
		_replay_ms = offline_ms
		return offline_ms
	if _paused:
		return _last_chart_ms
	var now_usec := Time.get_ticks_usec()
	var playing := _audio_available and _audio != null and _audio.playing
	var playback := _audio.get_playback_position() if playing else 0.0
	var mix := AudioServer.get_time_since_last_mix() if playing else 0.0
	var latency := _effective_latency() if playing else 0.0
	# 统一流的播放头是输出帧：1 输出秒 = 1/playback_rate 谱面秒，锚点位置是源秒数。
	# 换算回谱面时间要按 playback_rate 拉伸，并扣掉锚点那一段源秒数。
	# 1× 时两者都退化成原值；legacy 的播放头本来就是流时间，保持 stream_rate。
	var clock_offset := chart.offset_ms
	var clock_rate := _audio_stream_rate
	var clock_playback := playback
	if _unified and not is_equal_approx(playback_rate, 1.0):
		clock_rate = playback_rate
		clock_offset = _sfx_anchor_ms - _sfx_anchor_sec * 1000.0 * playback_rate
	var ms := _clock.update(now_usec, playing, clock_playback, clock_offset, latency, mix, playback_rate, clock_rate)
	# 起播锚定要把驱动延迟减掉，是一次真实的回跳；只允许这一帧不单调。
	if _clock.consume_anchor_jump():
		_last_chart_ms = -INF
		_add_log("AUDIO ANCHOR @%.0fms（延迟 %.0fms，%.0fms 后冻结）" % [
			ms, _clock.latency_ms, AudioClock.LATENCY_WINDOW_MS])
	if not is_finite(ms) or ms > 1.0e9:
		ms = _last_chart_ms if _last_chart_ms > -INF else _start_chart_ms
	# Judge time must never run backwards: a tiny drift correction otherwise makes
	# PathProgress treat every frame as a new motion segment.
	if _last_chart_ms > -INF:
		ms = maxf(ms, _last_chart_ms)
	_last_chart_ms = ms
	if replay_mode:
		# 回放（非导出）跟随音频时钟，和正常游玩同一套：
		# 之前用「每帧累加 delta」的虚拟时钟，起播延迟和采样率差异会一路累积成音画错位。
		_replay_ms = ms
	return ms


## ── AUTO 自动演示 ────────────────────────────────────────────────────────
## 把「完美演奏」翻译成按键与轨迹采样，共用空间及时间判定：
##   · Tap / Anchor / Path 头 / Trace 头 → 判定时间塞一次按键
##   · Hold → 判定时按下、尾判之后再松
##   · Path / Trace → 合成光标贴着轨迹走，轨迹按进度擦除
##   · Bell（金键）→ 合成光标停在金色弧带上
##   · Red → 合成光标躲到红区外
## 所以打击特效、音效、连击、结算都和真人打出来的一样。

## AUTO 的按键长这样：时间就用判定时间，位置用音符当时的屏幕位置。
static func auto_press_payload(target_ms: float, point: Vector2, angle: float, key: int) -> Dictionary:
	return {
		"time": target_ms,
		"mouse": point,
		"angle": angle,
		"u": fposmod(angle, 360.0) / 360.0,
		"valid": true,
		"key": key,
	}

## 到点了没：比判定时间早 lead_ms 就把按键推进队列。
static func auto_due(target_ms: float, ms: float, lead_ms: float = 8.0) -> bool:
	return ms >= target_ms - lead_ms


## 松手后是否还在补按窗口里（在窗口内 Hold 继续，不算断）。
static func hold_release_grace_alive(released_ms: float, now_ms: float) -> bool:
	return now_ms - released_ms < HOLD_RELEASE_GRACE_MS


## `beat` 是画面拍号：AUTO 光标要贴着画出来的星星走；按键时刻仍用 `ms`。
func _auto_step(ms: float, beat: float, delta: float) -> void:
	if chart == null or _preview == null:
		return
	var target := _auto_cursor_target(ms, beat)
	if _auto_glide and delta > 0.0 and not _auto_cursor.is_zero_approx():
		# 滑行路径也可能穿过红区：每帧对滑行后的点再避一次，目标本身已避过。
		var glided := _auto_cursor.move_toward(target, AUTO_GLIDE_PX_PER_S * delta)
		_auto_cursor = _auto_avoid_red(glided, beat, _auto_center())
	else:
		# 精确目标（或刚开局还没有起点）：直接贴上去。
		_auto_cursor = target
	_preview.auto_cursor = _auto_cursor
	if _record != null:
		_record.add_move(ms, _unit_point(_auto_cursor))
	while _auto_index < _ordered_notes.size():
		var note := _ordered_notes[_auto_index]
		var state: Dictionary = _states[note.id]
		if not auto_due(float(state["target_ms"]), ms, AUTO_LEAD_MS):
			break
		_auto_press_note(note, state, beat)
		_auto_index += 1
	_auto_release_holds(ms)


func _auto_press_note(note: Note, state: Dictionary, beat: float) -> void:
	if note.type == "seek":
		var seek_ms := float(state["target_ms"])
		var seek_point: Vector2 = _auto_cursor
		if note.seek_width() < 359.5:
			# 窄 Seek 要求滚动时站在弧上：先把光标放到弧的中点。
			var arc_point: Vector2 = _preview.seek_screen(note, beat)
			if arc_point.is_finite():
				seek_point = arc_point
				_auto_cursor = arc_point
				_preview.auto_cursor = arc_point
		var auto_orien: int = note.seek_orien
		if note.seek_width() < 359.5:
			auto_orien = _preview.seek_required_orien(note, beat, seek_point)
		# 自动演示也要做完整的 FLICK：同向两格，回放才能按同一套判定复现。
		for _tick in int(SEEK_BURST_NOTCHES):
			_seek_presses.append({
				"time": seek_ms,
				"orien": auto_orien,
				"mouse": seek_point,
			})
			if _record != null:
				_record.add_seek(seek_ms, seek_ms, seek_ms, auto_orien, _unit_point(seek_point))
		return
	var key := AUTO_KEY_A if _auto_key_phase % 2 == 0 else AUTO_KEY_B
	_auto_key_phase += 1
	if note.type == "bell":
		# 金键只认光标位置，不需要按键。
		return
	var point := _preview.note_head_screen(note, beat)
	if not point.is_finite():
		point = _auto_cursor
	_key_presses.append(auto_press_payload(float(state["target_ms"]), point, note.angle, key))
	if _record != null:
		var target := float(state["target_ms"])
		var unit := _unit_point(point)
		_record.add_move(target, unit)
		_record.add_press(target, target, target, key, unit, note.angle,
			fposmod(note.angle, 360.0) / 360.0, true)
	if note.type == "hold":
		_keys_held[key] = true
		_auto_hold_keys[note.id] = {"key": key, "end_ms": float(state["end_ms"])}


func _auto_release_holds(ms: float) -> void:
	for note_id in _auto_hold_keys.keys():
		var info: Dictionary = _auto_hold_keys[note_id]
		if ms < float(info["end_ms"]) + AUTO_RELEASE_MS:
			continue
		_keys_held.erase(int(info["key"]))
		if _record != null:
			_record.add_release(ms, int(info["key"]))
		_auto_hold_keys.erase(note_id)


## AUTO 光标往哪放：窄 Seek 与 Bell 必须精确贴住（判定要位置），Path 贴着身体走，
## Tap/Hold 只是演示位（判定只认按键时刻和角度），其余时间回待机位。
func _auto_center() -> Vector2:
	var center: Vector2 = _preview.project_design(Vector2.ZERO)
	if not center.is_finite():
		center = Vector2.ZERO
	return center


func _auto_cursor_target(ms: float, beat: float) -> Vector2:
	_auto_glide = false
	var center := _auto_center()
	var body := Vector2.INF
	var bell_point := Vector2.INF
	var seek_point := Vector2.INF
	var tap_note: Note = null
	var tap_gap := INF
	var last := mini(_ordered_notes.size(), _judge_from + 64)
	for i in range(maxi(0, _judge_from - 4), last):
		var note := _ordered_notes[i]
		var state: Dictionary = _states.get(note.id, {})
		if state.is_empty() or bool(state.get("done", false)):
			continue
		var target := float(state["target_ms"])
		var end_ms := float(state["end_ms"])
		# 单点音符（Bell 等）的 end_ms 可能是 0；用目标时间兜底，
		# 否则它们会在这里被当成“早就过去了”，AUTO 光标永远不去接。
		if ms > maxf(end_ms, target) + 200.0:
			continue
		match note.type:
			"bell":
				if not bell_point.is_finite() and ms >= target - BELL_WINDOW_MS and ms <= target + BELL_WINDOW_MS:
					var bell: Dictionary = _preview.bell_screen(note, beat)
					if not bell.is_empty():
						bell_point = bell["center"]
			"seek":
				# 窄 Seek 要先把光标送到弧上，滚动才生效。
				if note.seek_width() < 359.5 and not seek_point.is_finite() \
						and ms >= target - AUTO_LEAD_MS - 200.0 and ms <= target + 120.0:
					var arc_point: Vector2 = _preview.seek_screen(note, beat)
					if arc_point.is_finite():
						seek_point = arc_point
			"path":
				if not body.is_finite() and ms >= target - AUTO_PREVIEW_MS and ms <= end_ms + 120.0:
					body = _auto_body_point(note, ms, beat, end_ms)
			"tap", "hold":
				# 判定不依赖光标位置（按键事件自带角度），但演示要看得见「手」落上去：
				# 在窗口内挑离当前最近的一颗；Hold 判定之后还要按住到尾巴。
				var hold_end := maxf(end_ms, target) if note.type == "hold" else target
				if ms >= target - AUTO_TAP_LEAD_MS and ms <= hold_end + AUTO_TAP_TAIL_MS:
					var gap := absf(ms - target)
					if note.type == "hold" and ms >= target and ms <= hold_end:
						gap = 0.0
					if gap < tap_gap:
						tap_gap = gap
						tap_note = note
	if seek_point.is_finite():
		return _auto_avoid_red(seek_point, beat, center)
	if bell_point.is_finite():
		return _auto_avoid_red(bell_point, beat, center)
	if body.is_finite():
		return _auto_avoid_red(body, beat, center)
	if tap_note != null:
		var tap_point: Vector2 = _preview.note_head_screen(tap_note, beat)
		if tap_point.is_finite():
			_auto_glide = true
			return _auto_avoid_red(tap_point, beat, center)
	# 待机：圆心稍微偏一点，别挡住判定环上的东西。
	_auto_glide = true
	var idle := center
	var rim: Vector2 = _preview.project_u(0.0, beat)
	if rim.is_finite():
		idle = center.lerp(rim, 0.18)
	return _auto_avoid_red(idle, beat, center)


## Path 的进度点。
func _auto_body_point(note: Note, ms: float, beat: float, end_ms: float) -> Vector2:
	return _auto_path_point(note, ms, beat, end_ms)


## Path 的尾巴是「光标靠近就算」，半径 160px 很大：离判定时间还远时，
## 光标要沿着轨迹往回退一点，否则尾巴会被提前判成 BAD。
func _auto_path_point(note: Note, ms: float, beat: float, end_ms: float) -> Vector2:
	if not note.show_trail:
		return _preview.path_point(note, 0.0, beat)
	var total := note.duration()
	var tail: Vector2 = _preview.path_point(note, total, beat)
	if ms >= end_ms - 40.0:
		return tail
	var rel := clampf(beat - note.beat, 0.0, total)
	var point: Vector2 = _preview.path_point(note, rel, beat)
	if not point.is_finite() or not tail.is_finite():
		return point
	var guard := PATH_TAIL_RADIUS + 36.0
	if point.distance_to(tail) > guard:
		return point
	var steps := 16
	for k in steps:
		var candidate: Vector2 = _preview.path_point(note, maxf(0.0, rel - total * float(k + 1) / float(steps)), beat)
		if candidate.is_finite() and candidate.distance_to(tail) > guard:
			return candidate
	return point


## 光标落进红区就换一个安全点：沿环内一圈找第一个不在红区里的位置。
func _auto_avoid_red(point: Vector2, beat: float, center: Vector2) -> Vector2:
	if not point.is_finite() or not _inside_red(point, beat):
		return point
	var rim: Vector2 = _preview.project_u(0.0, beat)
	var radius := center.distance_to(rim) if rim.is_finite() else 120.0
	if radius <= 1.0:
		radius = 120.0
	for k in 8:
		var angle := TAU * float(k) / 8.0
		var candidate: Vector2 = center + Vector2(cos(angle), sin(angle)) * radius * 0.66
		if not _inside_red(candidate, beat):
			return candidate
	return center


func _inside_red(point: Vector2, beat: float) -> bool:
	if chart == null or _preview == null:
		return false
	for region in chart.regions:
		if not region.active_at(beat):
			continue
		var polygon: PackedVector2Array = _preview.red_region_polygon(region, beat)
		if polygon.size() >= 3 and Geometry2D.is_point_in_polygon(point, polygon):
			return true
	return false


func _toggle_auto() -> void:
	auto_play = not auto_play
	# AUTO 预排跟随开关；中途打开时从当前时间重建事件表，关闭时立刻恢复即时出声。
	if auto_play and not replay_mode and not offline_mode and _hit_player != null \
			and (_unified or is_equal_approx(playback_rate, _audio_stream_rate)):
		_build_sfx_events()
		var now_ms := _last_chart_ms if is_finite(_last_chart_ms) else _timeline_start_ms
		_set_sfx_anchor(now_ms, sfx_sec_for(_sfx_anchor_ms, _sfx_anchor_sec, now_ms, playback_rate))
		_sfx_pre_scheduled = true
	else:
		_sfx_pre_scheduled = false
	# 和设置里的勾选保持一致：现在 F8 关掉后，下一次试玩不会又自动打开。
	if _app != null:
		_app.playtest_auto = auto_play
		_app.save_settings()
	_reset_path_motion()
	if _preview != null:
		_preview.auto_cursor = Vector2.INF if not auto_play else _preview.mouse_screen
	if not auto_play:
		for info in _auto_hold_keys.values():
			_keys_held.erase(int(info["key"]))
		_auto_hold_keys.clear()
	else:
		# 中途打开时不要补打已经过去的音符。READY/倒计时里 _clock 还没跑，
		# 用时间轴起点算，别把整张谱都当成“已经过去”。
		var now_ms := _chart_ms() if _running else _timeline_start_ms
		_auto_index = 0
		while _auto_index < _ordered_notes.size():
			var note := _ordered_notes[_auto_index]
			if float(_states[note.id]["target_ms"]) >= now_ms - 100.0:
				break
			_auto_index += 1
	_auto_key_phase = 0
	_add_log("AUTO %s" % ("ON" if auto_play else "OFF"))
	if mirror_mode != "off":
		_add_log("MIRROR %s" % _mirror_label())
	if chart != null:
		_update_hud_state()


## 手动输入优先：AUTO 演示中玩家一按键/点击就关掉 AUTO，别让输入像被吞掉。
func _take_over_from_auto(source: String) -> void:
	if not auto_play:
		return
	_toggle_auto()
	_show_toast("%s输入已接管，AUTO 已关闭" % source)


## 把「上一次判定 → 音频现在」这一段按 ≤JUDGE_STEP_MS 的子步补算。
## 渲染帧 16.7ms 就补 4 步，4.2ms 就 1 步；卡顿 200ms 也不会一口气把整段甩过去。
## 跨度太大（seek、暂停恢复）或时间倒退时只结算一次。
func _judge_span(judge_ms: float, beat: float) -> void:
	var span := judge_ms - _last_judge_ms
	if _last_judge_ms < 0.0 or span <= 0.0 or span > JUDGE_SUBSTEP_MAX_MS:
		_judge_all(judge_ms, beat)
		_last_judge_ms = judge_ms
		return
	var t := _last_judge_ms
	while t + JUDGE_STEP_MS < judge_ms:
		t += JUDGE_STEP_MS
		_judge_all(t, beat)
	_judge_all(judge_ms, beat)
	_last_judge_ms = judge_ms


## `beat` 是音频时钟的拍号（与 `ms` 同一时刻）。画面用 VisualClock 单独追，
## 但判定几何只认这个 beat，渲染帧慢下来不会改变判定位置。
func _judge_all(ms: float, beat: float) -> void:
	_judge_beat_now = beat
	_judge_anchor_pairs(ms, beat)
	_assign_presses(ms, beat)
	var mouse: Vector2 = _preview.mouse_screen
	for i in range(_judge_from, _ordered_notes.size()):
		var note := _ordered_notes[i]
		var note_state: Dictionary = _states[note.id]
		if note_state["done"]:
			if i == _judge_from:
				_judge_from += 1
			continue
		# 只看离当前时间足够近的音符，跳过整段已经过去/还没到的谱面。
		if float(note_state["target_ms"]) > ms + JUDGE_LOOKAHEAD_MS:
			break
		# end_ms 绝不能小于 target_ms：单点音符的结束时间就是它自己。
		# 老数据里 tap 的 end_beat 可能是 0，这里兜底，避免整段音符被判成“过期”跳过。
		var live_end_ms := maxf(float(note_state["end_ms"]), float(note_state["target_ms"]))
		if live_end_ms < ms - JUDGE_LOOKBEHIND_MS:
			# 主线程停顿/时钟跳变会把整段音符甩到身后。这里绝不能静默跳过，
			# 否则玩家看到的就是“这段 Tap 完全没反应”。
			# 带轨迹 Path 的头判已经进过分母，这里补 MISS 不能再加一次。
			var head_counted: bool = note.type == "path" and note.show_trail \
				and bool(note_state.get("head_judged", false))
			# 头判已经记过分母和结算条时，catch-up 只补尾 MISS 权重，不再记第二条。
			_settle(note, "MISS", INF, 1, "", -1.0, true, 0.0, true, "MISS",
				not head_counted, not head_counted)
			if i == _judge_from:
				_judge_from += 1
			continue
		match note.type:
			"tap":
				_judge_tap(note, ms, beat)
			"hold":
				_judge_hold(note, ms, beat)
			"path":
				_judge_path(note, ms, beat, mouse)
			"seek":
				_judge_seek(note, ms, beat)
			"bell":
				_judge_bell(note, ms, beat, mouse)
	_judge_red(ms, beat, mouse)
	_press_assignments.clear()


func _judge_seek(note: Note, ms: float, beat: float) -> void:
	var state: Dictionary = _states[note.id]
	var target := float(state["target_ms"])
	var window: Vector2 = state.get("seek_window", Vector2(SEEK_WINDOW_MS, SEEK_WINDOW_MS))
	if ms < target - window.x:
		return
	var narrow: bool = note.seek_width() < 359.5
	var candidate: Dictionary
	if narrow:
		var position_ok := func(tick: Dictionary) -> bool:
			var point: Vector2 = tick.get("mouse", Vector2.INF)
			var wheel := int(tick.get("orien", -1))
			# 所见即所得：滚轮方向跟着光标那一侧的箭头走（超过半圈也一样）。
			if wheel != _preview.seek_required_orien(note, beat, point):
				return false
			return not tick.has("mouse") or _preview.seek_contains(note, beat, point)
		candidate = seek_burst_pick(_seek_presses, target, position_ok, window)
	else:
		candidate = seek_burst_pick(_seek_presses, target, Callable(), window)
	if not candidate.is_empty():
		var judge: Dictionary = candidate.get("judge", {})
		var press_time := float(judge.get("time", target))
		# 早 flick 先攒着：等到 target 再判，后到的滚轮格也在队列里，
		# 这时挑的才是离 target 最近的一组，而不是早窗里最靠前的一组。
		if ms < target and press_time < target:
			return
		var indices: Array = candidate["indices"]
		for k in range(indices.size() - 1, -1, -1):
			_seek_presses.remove_at(int(indices[k]))
		var error := press_error(judge, target)
		var tier := _seek_tier(error)
		_preview.set_note_state(note.id, "hit", beat)
		_settle(note, tier, press_time - target, 1,
			"Seek #%d %s" % [note.id, tier], press_time)
		var color := _tier_color(tier)
		var hit_point: Vector2 = _preview.seek_screen(note, beat) if narrow else _preview.project_design(Vector2.ZERO)
		# 整圈 Seek 的爆点留在环心；窄弧补一段轨道光，颜色跟档位一致。
		if narrow:
			_preview.add_track_hit(note.angle, color, note.seek_width())
		_pulse_at(note.angle if narrow else 0.0, beat, color, tier,
			note.seek_width() if narrow else 360.0, "seek", _timing_detail(error, tier), hit_point,
			{"follow": "angle", "u": note.angle / 360.0} if narrow else {"follow": "center"})
		_play_hit("bell", randf_range(0.98, 1.02))
		_add_log("Seek #%d %s" % [note.id, tier])
		return
	if ms > target + window.y:
		_preview.set_note_state(note.id, "miss", beat)
		_settle(note, "MISS", INF)
		var miss_point: Vector2 = _preview.seek_screen(note, beat) if narrow else _preview.project_design(Vector2.ZERO)
		_pulse_at(note.angle if narrow else 0.0, beat, UITheme.RED, "MISS",
			note.seek_width() if narrow else 360.0, "seek", "", miss_point,
			{"follow": "angle", "u": note.angle / 360.0} if narrow else {"follow": "center"})
		_add_log("MISS Seek #%d @ %.0fms" % [note.id, target])
		# 这颗已经结束：窗口内的滚轮格不能再留给下一颗（蹭键的另一条路径）。
		# 但最后 120ms 里可能是下一颗的起手格，留着。
		_drop_seek_presses(target - window.x, seek_miss_drop_to(target, window))


## MISS 清窗的上界：保留窗口末尾一个 burst 间隔（120ms）的滚轮格给下一颗。
static func seek_miss_drop_to(target: float, window: Vector2) -> float:
	return maxf(target - window.x, target + window.y - SEEK_BURST_GAP_MS)


func _drop_seek_presses(from_ms: float, to_ms: float) -> void:
	var kept: Array[Dictionary] = []
	for press in _seek_presses:
		var at := float(press.get("time", -INF))
		if at < from_ms or at > to_ms:
			kept.append(press)
	_seek_presses = kept


func _judge_tap(note: Note, ms: float, beat: float) -> void:
	var state: Dictionary = _states[note.id]
	var target := float(state["target_ms"])
	if ms < target - EARLY_MS:
		return
	var press := _take_assigned_press(note.id)
	if not press.is_empty():
		var error := press_error(press, target)
		var tier := _tier_for(error)
		_preview.set_note_state(note.id, "hit")
		_preview.add_note_pop("tap", note, beat)
		_preview.add_track_hit(note.angle, _tier_color(tier), note.arc_width())
		_settle(note, tier, error, 1, "Tap #%d %s" % [note.id, tier], float(press["time"]))
		_pulse_at(note.angle, beat, _tier_color(tier), tier, note.arc_width(), "tap", _timing_detail(error, tier))
		_play_hit("don", randf_range(0.98, 1.02))
		return
	if ms > target + HIT_WINDOW_MS:
		_preview.set_note_state(note.id, "miss")
		_settle(note, "MISS", INF)
		_pulse_at(note.angle, beat, UITheme.RED, "MISS", note.arc_width())
		_add_log("MISS Tap #%d @ %.0fms" % [note.id, target])


func _judge_hold(note: Note, ms: float, beat: float) -> void:
	var state: Dictionary = _states[note.id]
	var target := float(state["target_ms"])
	var end_ms := float(state["end_ms"])
	if not state["started"]:
		if ms < target - EARLY_MS:
			return
		var press := _take_assigned_press(note.id)
		if not press.is_empty():
			var head_error := press_error(press, target)
			var head_tier := _tier_for(head_error)
			state["started"] = true
			state["head"] = true
			state["key"] = int(press.get("key", 0))
			state["head_tier"] = head_tier
			_preview.set_note_state(note.id, "holding")
			_preview.add_note_pop("hold", note, beat)
			_preview.add_track_hit(note.angle, _tier_color(head_tier), note.arc_width())
			_pulse_at(note.angle, beat, _tier_color(head_tier), head_tier, note.arc_width(), "hold", _timing_detail(head_error, head_tier))
			_play_hit("don")
			_record_error(head_error, "HOLD #%d HEAD %s" % [note.id, head_tier], head_tier, float(press["time"]))
			return
		if ms > target + HIT_WINDOW_MS:
			_preview.set_note_state(note.id, "miss", beat)
			_settle(note, "MISS", INF)
			_pulse_at(note.angle, beat, UITheme.RED, "MISS", note.arc_width())
			_add_log("MISS Hold #%d (head)" % note.id)
		return
	# Hold 绑定起手键：松开起手键才算断，换成另一个键点 Tap 不会误续。
	var hold_key := int(state.get("key", 0))
	if hold_key != 0 and not _keys_held.has(hold_key):
		# 短暂松手不算断：补按窗口内继续按住；超时才按已按住的比例结算。
		if not state.has("release_ms"):
			# 用「真正松手的时刻」（录制/回放都有），而不是发现松手的这一帧：
			# 否则回放会因为帧边界不同得出和本局不一样的尾判误差。
			state["release_ms"] = float(_release_ms.get(hold_key, ms))
			# 变暗提示玩家：手松了，但还有时间按回来。
			_preview.set_note_state(note.id, "slip")
		var release_ms := float(state["release_ms"])
		if hold_release_grace_alive(release_ms, ms):
			return
		# 最后 1/2 拍内松手算 PERFECT；更早松手按已按住的比例降级，不足 10% 整颗 MISS。
		var release_window := 60000.0 / maxf(1.0, chart.timing.bpm_at(note.beat)) * 0.5
		var held_tier := "PERFECT"
		if release_ms < end_ms - release_window:
			var head_ms := float(state["target_ms"])
			var held := clampf((release_ms - head_ms) / maxf(1.0, end_ms - head_ms), 0.0, 1.0)
			held_tier = hold_tail_tier(held)
		# 头判和松手档取较差：头打歪不能靠“最后半拍松手”洗回 PERFECT。
		var head_tier := String(state.get("head_tier", "PERFECT"))
		var tier := worse_tier(head_tier, held_tier)
		# 尾判 PERFECT（含最后半拍松手）不压头判：头 Critical 仍然是 Critical。
		if tier == "PERFECT" and head_tier == "CRITICAL" and held_tier == "PERFECT":
			tier = "CRITICAL"
		if tier == "MISS":
			# 尾判 MISS 让整颗 Hold MISS：只记一次 MISS、断连，不登记命中。
			_preview.set_note_state(note.id, "miss", beat)
			_settle(note, "MISS", INF)
			_pulse_at(note.angle, beat, UITheme.RED, "MISS", note.arc_width())
			_add_log("HOLD #%d EARLY RELEASE MISS (head %s)" % [note.id, head_tier])
			return
		_preview.set_note_state(note.id, "hit", beat)
		_settle(note, tier, INF)
		_preview.add_track_hit(note.angle, _tier_color(tier), note.arc_width())
		# 尾判 >= PERFECT（CRITICAL / PERFECT）不出爆点/本体闪光；只有更差才补。
		if Preview3D.judge_tier_rank(held_tier) > Preview3D.judge_tier_rank("PERFECT"):
			_preview.add_note_pop("hold", note, beat)
			_pulse_at(note.angle, beat, _tier_color(tier), tier, note.arc_width(), "tap")
		# 松手不是按键时间样本：bias / UR / 动态 offset 只收头判那一次按下。
		_add_log("HOLD #%d EARLY RELEASE %s (head %s)" % [note.id, tier, head_tier])
		return
	state.erase("release_ms")
	if _preview.note_state(note.id) == "slip":
		_preview.set_note_state(note.id, "holding")
	if ms >= end_ms:
		var tier := String(state.get("head_tier", "PERFECT"))
		_preview.set_note_state(note.id, "hit", beat)
		_settle(note, tier, INF)
		_preview.add_track_hit(note.angle, _tier_color(tier), note.arc_width())
		# 按住到结尾，尾判恒为 PERFECT：只留轨道光，不补爆点/本体闪光。
		# 头判的反馈在按下那一刻已经给过，这里再爆一次会糊。
		# 头判已经在按下时进过 timing 样本；完成帧不是按键时间，不再重复记。
		_add_log("HOLD #%d COMPLETE %s" % [note.id, tier])


## 星星开始沿轨迹移动的时刻：note.slide_start_beat()（wait 夹在 duration 内），再加判定偏移。
static func slide_start_ms(chart: Chart, note: Note, offset_ms: float) -> float:
	return chart.timing.beat_to_chart_ms(note.slide_start_beat()) + offset_ms


## 关闭轨迹的 Path：只判头，按 Tap 处理，星尾/中段完全不参与。
func _judge_tap_path(note: Note, ms: float, beat: float) -> void:
	var state: Dictionary = _states[note.id]
	if bool(state.get("done", false)):
		return
	var head_ms := float(state["target_ms"])
	if ms < head_ms - EARLY_MS:
		return
	if ms > head_ms + HIT_WINDOW_MS:
		state["head_judged"] = true
		state["tail_judged"] = true
		state["head_hit"] = false
		_settle(note, "MISS", INF)
		var miss_head: Vector2 = _preview.note_head_screen(note, beat)
		_pulse_at(note.path_head_angle(), beat, UITheme.RED, "MISS", note.arc_width(),
			"path", "", miss_head, {"follow": "path", "local": note.path_local_at(0.0)},
			Preview3D.PATH_BURST_SEC)
		_add_log("PATH #%d HEAD MISS (tap-like)" % note.id)
		_preview.set_path_head_state(note.id, false, beat)
		return
	var press := _take_assigned_press(note.id)
	if press.is_empty():
		return
	var head_error := press_error(press, head_ms)
	var tier := _tier_for(head_error)
	var head_point: Vector2 = _preview.note_head_screen(note, beat)
	state["head_hit"] = true
	state["head_judged"] = true
	state["tail_judged"] = true
	state["tail_hit"] = true
	_settle(note, tier, head_error, 1,
		"PATH #%d HEAD %s (tap-like)" % [note.id, tier], float(press["time"]))
	_preview.add_track_hit(note.path_head_angle(), _tier_color(tier), 0.0, Preview3D.PATH_TRACK_SEC)
	_play_hit("don", randf_range(0.98, 1.02))
	_pulse_at(note.path_head_angle(), beat, _tier_color(tier), tier, note.arc_width(), "path",
		_timing_detail(head_error, tier), head_point,
		{"follow": "path", "local": note.path_local_at(0.0)}, Preview3D.PATH_BURST_SEC)
	_preview.set_path_head_state(note.id, true, beat)
	_preview.add_note_pop("path", note, beat)
	_add_log("PATH #%d TAP-LIKE %s" % [note.id, tier])


## 星尾三态：尾区在窗口内接触 = FULL；头命中但没到尾 = FRAY；
## 头也没中 = LOST。中段完成率只折算尾半份，不改变三态。
static func _path_tail_state(state: Dictionary) -> String:
	if is_finite(float(state.get("path_finish_ms", INF))):
		return "FULL"
	if bool(state.get("head_hit", false)):
		return "FRAY"
	return "LOST"


func _judge_path(note: Note, ms: float, beat: float, mouse: Vector2) -> void:
	if not note.show_trail:
		_judge_tap_path(note, ms, beat)
		return
	var state: Dictionary = _states[note.id]
	var tracker: PathProgress = state["path_tracker"]
	var head_ms := float(state["target_ms"])
	var tail_ms := float(state["end_ms"])
	var head_point: Vector2 = _preview.note_head_screen(note, beat)
	# 星星头开始沿轨迹移动的那一刻（beat + wait）才是“起划”，在这里响提示音。
	if not bool(state.get("slide_cued", false)):
		var slide_ms := slide_start_ms(chart, note, _active_offset())
		if ms >= slide_ms:
			state["slide_cued"] = true
			# 错过太久（跳转/卡帧）就不再补播。
			if ms - slide_ms <= 400.0:
				_play_hit("slide", randf_range(0.99, 1.01))
				_add_log("PATH #%d SLIDE START @%.0fms (expect %.0fms)" % [note.id, ms, slide_ms])
	if not state["head_judged"]:
		if ms >= head_ms - EARLY_MS:
			# 头部：鼠标实际位置贴近判定时刻的星头（不再用角度条带兜底）。
			var press := _take_assigned_press(note.id)
			if not press.is_empty():
				var head_error := press_error(press, head_ms)
				var tier := _tier_for(head_error)
				state["head_hit"] = true
				state["head_tier"] = tier
				tracker.confirm_head(press.get("mouse", mouse) as Vector2)
				_write_path_input_log({"kind": "head", "note": note.id, "time_ms": ms,
					"error_ms": head_error, "mouse": _path_log_point(press.get("mouse", Vector2.INF))})
				# 星头落半份准确率并立即计入音符分母，结算条记头判档；尾只补另半份。
				_settle(note, tier, head_error, 1,
					"PATH #%d HEAD %s" % [note.id, tier], float(press["time"]), false,
					0.5 * _tier_weight(tier), true, tier, true)
				_play_hit("don", randf_range(0.98, 1.02))
				# 星头用实际的星头屏幕位置，平面星星（V / 折线）也能炸在正确的位置。
				_pulse_at(note.path_head_angle(), beat, _tier_color(tier), tier, note.arc_width(),
					"path", _timing_detail(head_error, tier), head_point,
					{"follow": "path", "local": note.path_local_at(0.0)}, Preview3D.PATH_BURST_SEC)
				# 星头是按键时机，和 Tap 同源，可以喂给动态校准与散布图。
				# 星尾不算：tail_error 量的是“进尾区”相对星星的时刻，早到是设计内行为。
				_preview.set_path_head_state(note.id, true, beat)
				_preview.add_note_pop("path", note, beat)
				_preview.add_track_hit(note.path_head_angle(), _tier_color(tier), 0.0, Preview3D.PATH_TRACK_SEC)
				state["head_judged"] = true
			elif ms > head_ms + HIT_WINDOW_MS:
				state["head_hit"] = false
				state["head_tier"] = "MISS"
				# 头漏不结束整颗：头半份记 0（结算条补 MISS）并计入分母，身体继续从起点走。
				tracker.confirm_head(mouse)
				_settle(note, "MISS", INF, 1, "", -1.0, false,
					0.5 * _tier_weight("MISS"), true, "MISS", true)
				_pulse_at(note.path_head_angle(), beat, UITheme.RED, "MISS", note.arc_width(),
					"path", "", head_point, {"follow": "path", "local": note.path_local_at(0.0)},
					Preview3D.PATH_BURST_SEC)
				_add_log("PATH #%d HEAD MISS" % note.id)
				_preview.set_path_head_state(note.id, false, beat)
				state["head_judged"] = true
	if not state["tail_judged"]:
		var tail_point: Vector2 = _preview.path_point(note, note.duration(), beat)
		var px := _judge_px_scale()
		var tail_cap := PATH_TAIL_RADIUS * px
		var chord := tail_cap
		var start_point: Vector2 = _preview.path_point(note, 0.0, beat)
		if start_point.is_finite() and tail_point.is_finite():
			chord = start_point.distance_to(tail_point)
		var tail_radius := clampf(minf(tail_cap, chord * PATH_TAIL_RADIUS_RATIO), 56.0 * px, tail_cap)
		state["path_tail_radius"] = tail_radius
		_update_path_progress(note, state, tracker, ms, beat, mouse, tail_radius)
		var finish_ms := float(state["path_finish_ms"])
		var tail_state := _path_tail_state(state)
		var tail_ref_ms := float(state.get("path_tail_ref_ms", tail_ms))
		var deadline := float(state.get("path_tail_deadline_ms", tail_ref_ms + TAIL_GOOD_MS))
		if tail_state == "FULL":
			var tail_tier := path_tail_tier(finish_ms - tail_ref_ms)
			state["tail_hit"] = true
			state["path_tail_state"] = "FULL"
			state["path_tail_tier"] = tail_tier
			# 尾半份 = 0.5 × 尾档 × 中段完成率；头 CRITICAL + 尾 CRITICAL 才到 1.02。
			# 分母已经由头判记过，尾只补权重，不再加音符数。
			_settle(note, "PERFECT", INF, 1, "", -1.0, false,
				path_tail_half("FULL", tail_tier, tracker.completion_ratio()),
				true, "", false, false)
			_preview.add_track_hit(note.tail_angle, UITheme.MINT, 0.0, Preview3D.PATH_TRACK_SEC)
			_preview.add_note_pop("path_tail", note, beat)
			_play_hit("tail", randf_range(0.98, 1.02))
			_add_log("PATH #%d TAIL FULL %s (%.0fms)" % [note.id, tail_tier, finish_ms - tail_ref_ms])
			state["tail_judged"] = true
			tracker.mark_complete()
			_write_path_input_log({"kind": "tail", "note": note.id, "state": "FULL",
				"tier": tail_tier, "error_ms": finish_ms - tail_ref_ms,
				"completion": tracker.completion_ratio()})
		elif ms > deadline:
			state["tail_hit"] = false
			state["path_tail_state"] = tail_state
			_settle(note, "MISS", INF, 1, "", -1.0, false,
				0.5 * path_tail_weight(tail_state), true, "", false, false)
			_add_log("PATH #%d TAIL %s (checkpoints %d/%d)" % [
				note.id, tail_state, tracker.checkpoint_hits(), tracker.checkpoint_count()])
			state["tail_judged"] = true
			_write_path_input_log({"kind": "tail", "note": note.id, "state": tail_state,
				"completion": tracker.completion_ratio()})
	if state["tail_judged"] and not state["done"]:
		var status := String(state.get("path_tail_state", "LOST"))
		match status:
			"FULL": _path_full += 1
			"FRAY": _path_fray += 1
			"LOST": _path_lost += 1
		_add_log("PATH #%d %s" % [note.id, status])
		var status_color := UITheme.MINT if status == "FULL" else (UITheme.AMBER if status == "FRAY" else UITheme.RED)
		var tail_point_now: Vector2 = _preview.path_point(note, note.duration(), beat)
		_pulse_at(note.tail_angle, beat, status_color, status, note.tail_width, "path",
			"", tail_point_now, {"follow": "path", "local": note.path_tail_local()},
			Preview3D.PATH_BURST_SEC)
		state["done"] = true
	# The guide ball follows music time; confirmed input alone erases arrows.
	# 判定组只决定是否有效；画面上按连续投影 + 100ms 缓动推进。
	tracker.advance_visual(ms)
	_preview.set_path_erased_to(note, tracker.visual_fraction)


func _update_path_progress(note: Note, state: Dictionary, tracker: PathProgress, ms: float, beat: float, mouse: Vector2, tail_radius: float) -> void:
	# Samples carry scoring-adjusted timestamps. Transform the visual start into
	# that same clock; a negative offset must not discard the start of a slide.
	var offset_ms := _active_offset()
	var head_start := chart.timing.beat_to_chart_ms(note.beat) + offset_ms
	var start_ms := maxf(head_start, chart.timing.beat_to_chart_ms(note.beat + clampf(note.wait_beat, 0.0, note.duration())) + offset_ms - 120.0)
	var tail_ms := float(state["end_ms"])
	if ms < start_ms - HIT_WINDOW_MS or tracker.points.size() < 2:
		return
	var projected := _preview.path_judgement_points(tracker.points, beat)
	var radius := tracker.contact_radius * _preview.path_judgement_scale()
	# 尾判参考：星星进入尾区的那一刻，而不是 Slide 结束。
	# 所有时间都换算到包含判定偏移的采样时钟。
	var entry_param := tracker.tail_entry_parameter(projected, tail_radius)
	var entry_chart := chart.timing.beat_to_chart_ms(note.beat + note.duration() * entry_param)
	state["path_tail_ref_chart_ms"] = entry_chart
	state["path_tail_ref_ms"] = entry_chart + offset_ms
	state["path_tail_deadline_ms"] = entry_chart + offset_ms + TAIL_GOOD_MS
	if auto_play:
		# AUTO feeds each path separately through the same checkpoint tracker.
		var total := maxf(0.001, note.duration())
		var wait := clampf(note.wait_beat, 0.0, total - 0.001)
		var q := clampf((beat - note.beat - wait) / (total - wait), 0.0, 1.0)
		var progress := 1.0 - pow(1.0 - q, maxf(0.05, note.path_speed))
		progress = note.path_motion_beat(progress) / total
		var finishing := ms >= tail_ms - 40.0
		var index := int(state["path_auto_index"])
		while ms >= start_ms and index < projected.size():
			if not finishing and float(tracker.parameters[index]) > progress:
				break
			_feed_path_sample(state, tracker, projected[index], ms, projected, radius, start_ms, tail_radius)
			index += 1
		state["path_auto_index"] = index
	else:
		var seen := int(state.get("path_motion_seen", 0))
		while seen < _path_motion_samples.size():
			var sample: Dictionary = _path_motion_samples[seen]
			var sample_ms := float(sample["time"])
			if sample_ms > ms:
				break
			if bool(sample.get("break", false)):
				tracker.reset_motion()
			_feed_path_sample(state, tracker, sample["point"], sample_ms, projected, radius, start_ms, tail_radius)
			seen += 1
		state["path_motion_seen"] = seen
		# A stationary cursor supplies contact without skipping unchecked regions.
		_feed_path_sample(state, tracker, mouse, ms, projected, radius, start_ms, tail_radius)
	_record_path_input_frame(note, state, tracker, ms, beat, mouse, start_ms, projected, radius)


func _feed_path_sample(state: Dictionary, tracker: PathProgress, point: Vector2, ms: float, projected: PackedVector2Array, radius: float, start_ms: float, tail_radius: float) -> void:
	tracker.feed(point, ms, projected, radius, start_ms, radius / tracker.contact_radius)
	if is_finite(float(state["path_finish_ms"])):
		return
	var ref := float(state.get("path_tail_ref_ms", float(state["end_ms"])))
	var finish := tracker.finish_contact(ref - TAIL_GOOD_MS, ref + TAIL_GOOD_MS, tail_radius, ref)
	state["path_finish_ms"] = finish


func _clear_path_motion_samples() -> void:
	_path_motion_samples.clear()
	_live_motion_pending = false
	_live_motion_count = 0
	for state in _states.values():
		state["path_motion_seen"] = 0


func _reset_path_motion() -> void:
	_write_path_input_log({"kind": "motion_reset", "paused": _paused, "auto": auto_play})
	_clear_path_motion_samples()
	for state in _states.values():
		var tracker: PathProgress = state.get("path_tracker")
		if tracker != null:
			tracker.reset_motion()


func _queue_path_motion(point: Vector2, ms: float) -> void:
	_live_motion_pending = false
	var discontinuity := _path_motion_samples.size() >= PATH_INPUT_CAPACITY
	if discontinuity:
		# Bound stalled-frame memory without joining across discarded movements.
		_clear_path_motion_samples()
	_path_motion_samples.append({"point": point, "time": ms, "break": discontinuity})


## 实时鼠标一帧能来十几个 motion。判定保留前 16 个并按顺序喂给 Path，
## 快速曲线/切角不会只剩最后一个点；录制仍然只记帧内最后一点。
func _queue_live_motion(point: Vector2, ms: float) -> void:
	if _live_motion_count >= LIVE_MOTION_PER_FRAME:
		for i in range(_path_motion_samples.size() - 1, -1, -1):
			if bool(_path_motion_samples[i].get("live", false)):
				_path_motion_samples[i]["point"] = point
				_path_motion_samples[i]["time"] = ms
				return
	_queue_path_motion(point, ms)
	_path_motion_samples[-1]["live"] = true
	_live_motion_count += 1
	_live_motion_pending = true


func _open_path_input_log() -> void:
	if not path_input_logging or chart == null or replay_mode:
		return
	_close_path_input_log()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://logs"))
	var stamp := Time.get_datetime_string_from_system().replace(":", "-")
	_path_input_log_path = "user://logs/path_input_%s_%d.jsonl" % [stamp, Time.get_ticks_usec()]
	_path_input_log = FileAccess.open(_path_input_log_path, FileAccess.WRITE)
	if _path_input_log == null:
		return
	_write_path_input_log({"kind": "session", "schema": 2, "chart": chart_path,
		"title": chart.metadata.get("title", ""), "difficulty": chart.metadata.get("version", ""),
		"offset_ms": _active_offset(),
		"preview_size": _path_log_point(_preview.size), "start_beat": start_beat, "auto": auto_play})
	print("[path-input-log] ", ProjectSettings.globalize_path(_path_input_log_path))


func _init_hitch_log() -> void:
	if _hitch_log != null:
		return
	if not "--hitch-log" in OS.get_cmdline_user_args():
		return
	var budget := _frame_budget_ms()
	_hitch_budget_ms = maxf(0.0, budget)
	for arg in OS.get_cmdline_user_args():
		if String(arg).begins_with("--hitch-ms="):
			_hitch_threshold_ms = maxf(1.0, float(String(arg).get_slice("=", 1)))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://logs"))
	var stamp := Time.get_datetime_string_from_system().replace(":", "-")
	_hitch_log_path = "user://logs/hitch_%s_%d.jsonl" % [stamp, Time.get_ticks_usec()]
	_hitch_log = FileAccess.open(_hitch_log_path, FileAccess.WRITE)
	if _hitch_log == null:
		push_warning("hitch log open failed: %s" % _hitch_log_path)
		return
	print("[hitch] log=", ProjectSettings.globalize_path(_hitch_log_path),
		" threshold=%s budget=%s" % [
			("%.1fms" % _hitch_threshold_ms) if _hitch_threshold_ms > 0.0 else "auto",
			("%.1fms" % _hitch_budget_ms) if _hitch_budget_ms > 0.0 else "unlimited",
		])


## 一帧算不算「看得出来卡了一下」。
## 有目标帧时按帧预算；不设上限（unlimited）时没人告诉我们该多快，就按最近中位帧的相对倍数。
func _hitch_limit_ms() -> float:
	if _hitch_threshold_ms > 0.0:
		return _hitch_threshold_ms
	if _hitch_budget_ms <= 0.0:
		if _hitch_median_ms > 0.0:
			return maxf(8.0, _hitch_median_ms * 2.0)
		return 25.0
	var limit := maxf(10.0, _hitch_budget_ms * 1.8)
	if _hitch_median_ms > 0.0:
		limit = maxf(limit, _hitch_median_ms * 2.0)
	return limit


## 只在真正超阈值时写盘；250ms 内最多一条，避免卡顿本身被日志 I/O 放大。
func _write_hitch(frame_ms: float, gap_ms: float, process_ms: float, phases: Dictionary) -> void:
	if _hitch_log == null:
		return
	var now := Time.get_ticks_msec()
	if now - _hitch_last_write_ms < 250:
		return
	_hitch_last_write_ms = now
	var snapshot: Dictionary = _preview.hitch_snapshot() if _preview != null else {}
	var underruns := 0
	if _audio != null:
		var playback := _audio.get_stream_playback()
		if playback != null and playback.has_method("get_music_underruns"):
			underruns = int(playback.call("get_music_underruns"))
	var chart_ms := _chart_ms() if chart != null else 0.0
	var record := {
		"t": Time.get_time_string_from_system(),
		"chart_ms": snappedf(chart_ms, 0.1),
		"beat": snappedf(chart.timing.chart_ms_to_beat(chart_ms), 0.01) if chart != null else 0.0,
		"frame_ms": snappedf(frame_ms, 0.01),
		"gap_ms": snappedf(gap_ms, 0.01),
		"process_ms": snappedf(process_ms, 0.01),
		"phases_us": phases,
		"notes": _ordered_notes.size(),
		"record_events": _record.events.size() if _record != null else 0,
		"underruns": underruns,
		"preview": snapshot,
	}
	_hitch_log.store_line(JSON.stringify(record))
	_hitch_log.flush()
	print("[hitch] t=", record["t"], " gap=%.1fms frame=%.1fms process=%.1fms beat=%.1f" % [
		gap_ms, frame_ms, process_ms, float(record["beat"])])


func _write_frame_window(n: int, median: float, p95: float, p99: float, worst: float,
		over: int, budget: float) -> void:
	if _hitch_log == null:
		return
	_hitch_log.store_line(JSON.stringify({
		"kind": "window",
		"beat": snappedf(chart.timing.chart_ms_to_beat(_chart_ms()), 0.01) if chart != null else 0.0,
		"n": n,
		"p50": snappedf(median, 0.01),
		"p95": snappedf(p95, 0.01),
		"p99": snappedf(p99, 0.01),
		"max": snappedf(worst, 0.01),
		"over": over,
		"budget": snappedf(budget, 0.01),
	}))
	_hitch_log.flush()


func _write_path_input_log(record: Dictionary) -> void:
	if _path_input_log == null:
		return
	_path_input_log.store_line(JSON.stringify(record))
	if _path_input_log.get_position() >= PATH_LOG_LIMIT_BYTES:
		_path_input_log.store_line(JSON.stringify({"kind": "capture_limit", "bytes": PATH_LOG_LIMIT_BYTES}))
		_path_input_log.close()
		_path_input_log = null
	else:
		_path_input_log.flush()


func _close_path_input_log() -> void:
	if _path_input_log == null:
		return
	_write_path_input_log({"kind": "session_end", "hits": _hit_count, "misses": _miss_count})
	if _path_input_log != null:
		_path_input_log.close()
		_path_input_log = null


static func _path_log_point(point: Vector2) -> Array:
	return [snappedf(point.x, 0.01), snappedf(point.y, 0.01)] if point.is_finite() else []


func _record_path_input_frame(note: Note, state: Dictionary, tracker: PathProgress, ms: float, beat: float, mouse: Vector2, start_ms: float, projected: PackedVector2Array, radius: float) -> void:
	if _path_input_log == null or ms < float(state.get("path_log_next_ms", -INF)):
		return
	state["path_log_next_ms"] = ms + 200.0
	if not bool(state.get("path_log_geometry", false)):
		state["path_log_geometry"] = true
		var geometry: Array = []
		for point in tracker.points:
			geometry.append(_path_log_point(point))
		_write_path_input_log({"kind": "geometry", "note": note.id, "beat": note.beat,
			"end_beat": note.end_beat, "wait": note.wait_beat, "points": geometry,
			"gates": Array(tracker.gates), "contact_radius": tracker.contact_radius})
	var record := {"kind": "frame", "note": note.id, "time_ms": snappedf(ms, 0.01),
		"beat": beat, "start_ms": start_ms, "offset_ms": _active_offset(),
		"head_hit": state["head_hit"], "hits": tracker.checkpoint_hits(),
		"checkpoints": tracker.checkpoint_count(),
		"completion": snappedf(tracker.completion_ratio(), 0.0001),
		"erase": snappedf(tracker.fraction, 0.0001), "visual": snappedf(tracker.visual_fraction, 0.0001),
		"count": projected.size(), "cursor": _path_log_point(mouse), "radius": radius,
		"sample_count": _path_motion_samples.size()}
	if not _path_motion_samples.is_empty():
		var first: Dictionary = _path_motion_samples[0]
		var last: Dictionary = _path_motion_samples[-1]
		record["sample_from"] = {"time": first["time"], "point": _path_log_point(first["point"])}
		record["sample_to"] = {"time": last["time"], "point": _path_log_point(last["point"])}
	_write_path_input_log(record)


func _judge_bell(note: Note, ms: float, beat: float, mouse: Vector2) -> void:
	var state: Dictionary = _states[note.id]
	var target := float(state["target_ms"])
	if ms < float(state.get("arm_from", target - BELL_WINDOW_MS)):
		return
	# 黄键式：窗口内光标在场只是“预备”，不提前结算，音符不会提前消失。
	# 判定用这一帧光标扫过的线段，进入即收：设计文档 §5.2 的示例就是沿线扫过
	# 一串 Bell，快速扫过时只要按点采样会整帧跨过金键、把整条路线判成漏。
	var previous: Vector2 = state.get("last_mouse", mouse)
	state["last_mouse"] = mouse
	var tolerance := (Preview3D.BELL_CHAIN_TOLERANCE if bool(state.get("sweep_chain", false)) \
		else Preview3D.BELL_RADIAL_TOLERANCE) * _judge_px_scale()
	if not bool(state.get("armed", false)) and ms <= target + BELL_WINDOW_MS:
		if _preview.bell_swept_contains(note, beat, previous, mouse, tolerance):
			state["armed"] = true
			var lock: Dictionary = _preview.bell_screen(note, beat)
			if not lock.is_empty():
				_preview.add_hit_pulse(lock["center"], note.resolved_color(chart, UITheme.KEY_YELLOW),
					"", "lock", "", {"follow": "bell", "id": note.id})
	# 金键只判“到线时是否在场”：锁上就 PERFECT，不再按最近接触时刻分档。
	if bool(state.get("armed", false)) and ms < target:
		return
	if bool(state.get("armed", false)):
		var tier := "PERFECT"
		_preview.set_note_state(note.id, "hit")
		_preview.add_note_pop("bell", note, beat)
		_preview.add_track_hit(note.angle, _tier_color(tier), note.bell_width())
		# 标签是 PERFECT，但准确率按 CRITICAL 权重记，纯 Bell 谱仍能到 102%。
		_settle(note, tier, INF, 1, "", -1.0, true, CRITICAL_WEIGHT)
		var bell: Dictionary = _preview.bell_screen(note, beat)
		if not bell.is_empty():
			var bell_color: Color = note.resolved_color(chart, UITheme.KEY_YELLOW)
			_preview.add_hit_pulse(bell["center"], bell_color, tier, "bell", "",
				{"follow": "bell", "id": note.id})
		# 结算发生在判定线上，声音天然和音乐对齐。
		_play_hit("bell", randf_range(0.99, 1.01))
		_add_log("BELL #%d %s" % [note.id, tier])
		return
	if ms > target + BELL_WINDOW_MS:
		_preview.set_note_state(note.id, "miss")
		_settle(note, "MISS", INF)
		var missed: Dictionary = _preview.bell_screen(note, beat)
		if not missed.is_empty():
			_pulse_at(note.angle, beat, UITheme.RED, "MISS", note.bell_width(), "tap", "",
				missed["center"], {"follow": "bell", "id": note.id})
		_add_log("MISS Bell #%d @%.0fms" % [note.id, target])


## 双押 Anchor：一对算一个判定单元（准确率 1 份、连击 +2）。
## 光标在任一锚点 140px 内、两次按键相差 ≤40ms 才成立，准确率取两次权重的平均，
## 档位取较差的一次；失误只断一次连击、准确率记 1 个 MISS。
func _judge_anchor_pairs(ms: float, beat: float) -> void:
	for owner_id in _anchor_owner_ids:
		var state: Dictionary = _states[owner_id]
		if bool(state.get("done", false)):
			continue
		var target := float(state["target_ms"])
		if ms < target - EARLY_MS:
			continue
		var partner_id := int(state.get("anchor_pair_id", -1))
		if not _states.has(partner_id):
			continue
		var partner_state: Dictionary = _states[partner_id]
		var owner_note: Note = _note_index.get(owner_id)
		var partner_note: Note = _note_index.get(partner_id)
		# 判定区跟着胶囊当前的位置：整段胶囊都接按键。
		var band_a := _preview.note_judge_band(owner_note, beat)
		var band_b := _preview.note_judge_band(partner_note, beat)
		var tolerance := _judge_position_tolerance("anchor")
		var pending: Array = state.get("anchor_pending", [])
		# 第一键只留 40ms 等第二键；超时就不算同一组多押。
		var fresh_pending: Array = []
		for press in pending:
			if ms - float(press.get("time", -INF)) <= ANCHOR_SYNC_MS:
				fresh_pending.append(press)
		pending = fresh_pending
		# 只把“在任一锚点附近”的按键收进这一对，别的音符照常分配。
		var kept_presses: Array[Dictionary] = []
		for press in _key_presses:
			var lo := float(press.get("lo", press.get("time", 0.0)))
			var hi := float(press.get("hi", press.get("time", 0.0)))
			if hi < target - EARLY_MS or lo > target + HIT_WINDOW_MS:
				kept_presses.append(press)
				continue
			var point: Vector2 = press.get("mouse", Vector2.INF)
			if not _near_anchor(point, band_a, band_b, tolerance):
				kept_presses.append(press)
				continue
			pending.append(press)
		_key_presses = kept_presses
		state["anchor_pending"] = pending
		var picked := _pick_anchor_pair(pending, target)
		if not picked.is_empty():
			var worse := float(picked["error"])
			var tier := _tier_for(worse)
			var tier_a := _tier_for(press_error(picked["a"], target))
			var tier_b := _tier_for(press_error(picked["b"], target))
			partner_state["done"] = true
			state["anchor_pending"] = []
			_preview.set_note_state(owner_id, "hit")
			_preview.set_note_state(partner_id, "hit")
			_preview.add_note_pop("anchor", owner_note, beat)
			_preview.add_note_pop("anchor", partner_note, beat)
			_preview.add_track_hit(owner_note.angle, _tier_color(tier), owner_note.anchor_width())
			_preview.add_track_hit(partner_note.angle, _tier_color(tier), partner_note.anchor_width())
			# 两颗算完整命中：连击 +2，但准确率只有一颗的份额，权重取两按平均。
			_settle(owner_note, tier, worse, 2,
				"ANCHOR PAIR #%d/#%d %s" % [owner_id, partner_id, tier], float(picked["time"]),
				true, _average_weight(tier_a, tier_b), true, worse_tier(tier_a, tier_b))
			# 只给一颗爆点，副音符只放大；判定字放在玩家实际靠近的那颗锚点上。
			var aim_angle := owner_note.angle
			var aim_mouse: Variant = (picked["a"] as Dictionary).get("mouse", null)
			if aim_mouse is Vector2 and (aim_mouse as Vector2).is_finite():
				var pa := _preview.note_head_screen(owner_note, beat)
				var pb := _preview.note_head_screen(partner_note, beat)
				if aim_mouse.distance_to(pb) < aim_mouse.distance_to(pa):
					aim_angle = partner_note.angle
			_pulse_at(aim_angle, beat, _tier_color(tier), tier, owner_note.anchor_width(),
				"tap", _timing_detail(worse, tier))
			_play_hit("anchor")
			continue
		if ms > target + HIT_WINDOW_MS:
			partner_state["done"] = true
			state["anchor_pending"] = []
			_preview.set_note_state(owner_id, "miss")
			_preview.set_note_state(partner_id, "miss")
			# 整对失误：连击清零、断 FC，但准确率仍是这一颗的一个 MISS 份额。
			_settle(owner_note, "MISS", INF, 2, "", -1.0, true, 0.0, true, "MISS")
			_pulse_at(owner_note.angle, beat, UITheme.RED, "MISS", owner_note.anchor_width())
			_add_log("MISS Anchor PAIR #%d/#%d" % [owner_id, partner_id])


## 从候选按键里找一对：不同物理键、时间差 ≤40ms、各在自己的窗口内。
## 返回较差那次的带符号误差，用来取档位。
static func _pick_anchor_pair(presses: Array, target: float) -> Dictionary:
	var best: Dictionary = {}
	var best_cost := INF
	for i in presses.size():
		var a: Dictionary = presses[i]
		var error_a := press_error(a, target)
		if absf(error_a) > HIT_WINDOW_MS:
			continue
		for j in range(i + 1, presses.size()):
			var b: Dictionary = presses[j]
			if int(a.get("key", 0)) == int(b.get("key", 0)):
				continue
			if absf(float(a.get("time", 0.0)) - float(b.get("time", 0.0))) > ANCHOR_SYNC_MS:
				continue
			var error_b := press_error(b, target)
			if absf(error_b) > HIT_WINDOW_MS:
				continue
			var cost := maxf(absf(error_a), absf(error_b))
			if cost >= best_cost:
				continue
			best_cost = cost
			best = {
				"a": a,
				"b": b,
				"error": error_a if absf(error_a) >= absf(error_b) else error_b,
				"time": maxf(float(a.get("time", 0.0)), float(b.get("time", 0.0))),
			}
	return best


static func _near_anchor(point: Vector2, band_a: PackedVector2Array, band_b: PackedVector2Array, tolerance: float) -> bool:
	if not point.is_finite():
		return false
	return _distance_to_polyline(point, band_a) <= tolerance or _distance_to_polyline(point, band_b) <= tolerance


func _judge_red(ms: float, beat: float, mouse: Vector2) -> void:
	for region in chart.regions:
		var state: Dictionary = _red_states[region.id]
		var last := float(state.get("last_ms", ms))
		var step_sec := 0.0 if not is_finite(last) else maxf(0.0, (ms - last) * 0.001)
		state["last_ms"] = ms
		if not region.active_at(beat):
			state["time"] = 0.0
			state["was_inside"] = false
			continue
		# 红区多边形是环面上的扇带（0.68R–1.0R）：环心空洞与环外都不算“停在环上”。
		var polygon := _preview.red_region_polygon(region, beat)
		var inside := polygon.size() >= 3 and Geometry2D.is_point_in_polygon(mouse, polygon)
		if limit_dwell_break(state, inside, step_sec, RED_LIMIT_SEC):
			_register_limit_break()
			# 红区断连：真的清空连击，并在红区中心炸一次红色反馈。
			_combo = 0
			var center := Vector2.ZERO
			for point in polygon:
				center += point
			if not polygon.is_empty():
				_preview.add_hit_pulse(center / float(polygon.size()), UITheme.RED, "LIMIT", "tap")
			_add_log("LIMIT #%d BREAK @ %.0fms" % [region.id, ms])


## Limit 断连：断 FC/AP 并扣固定准度；它不是音符，只在结算条补一个 MISS，
## 不进准确率分母（否则断连会稀释已判音符的权重）。
func _register_limit_break() -> void:
	_red_breaks += 1
	_miss_count += 1
	_add_judgement("MISS", -1.0, false)


## 每次 Limit 断连扣 2.0% / 区数，总罚分封顶 2.0%。
func _limit_penalty() -> float:
	if _limit_zones <= 0 or _red_breaks <= 0:
		return 0.0
	return minf(2.0, 2.0 * float(_red_breaks) / float(_limit_zones))


## 红区驻留：进入的那一帧不计时（否则会把进区之前的时间也记成停留）；
## 离开清零；每局每个红区只断一次。
static func limit_dwell_break(state: Dictionary, inside: bool, step_sec: float, limit_sec: float) -> bool:
	if not inside:
		state["time"] = 0.0
		state["was_inside"] = false
		return false
	if not bool(state.get("was_inside", false)):
		step_sec = 0.0
		state["was_inside"] = true
	state["time"] = float(state.get("time", 0.0)) + step_sec
	if float(state["time"]) >= limit_sec and not bool(state.get("broken", false)):
		state["broken"] = true
		return true
	return false


func _pulse_at(angle_degrees: float, beat: float, color: Color, label: String, _width: float = 60.0,
		kind: String = "tap", detail: String = "", screen_point: Vector2 = Vector2.INF,
		follow: Dictionary = {}, fx_sec: float = Preview3D.FX_BURST_SEC) -> void:
	if _preview == null:
		return
	var p := screen_point
	var has_screen := p.is_finite() and p.x < 1.0e9
	if not has_screen:
		p = _preview.project_u(fposmod(angle_degrees, 360.0) / 360.0, beat)
	if p.is_finite() and p.x < 1.0e9:
		# 没显式给 follow 时，判定字/爆点跟随当前环倾斜与形变。
		if follow.is_empty() and not has_screen:
			follow = {"follow": "angle", "u": fposmod(angle_degrees, 360.0) / 360.0}
		var show_label := Preview3D.judge_label_visible(label,
			String(_preview.hud_options.get("judge_filter", "all")))
		# 「命中特效 = 关」而且这颗不进判定字时不必塞脉冲：免得把 20 条预算吃满。
		# Path 的反馈是功能性的，不跟着这个开关关；Seek 和其它音符一样。
		if _preview.fx_budget == "off" and not show_label and kind != "path":
			return
		_preview.add_hit_pulse(p, color, label, kind, detail, follow, fx_sec)


## One press belongs to the note whose timing/position fits it best. This runs
## once per frame before any note is judged, so a tap can no longer steal the
## press that belongs to a simultaneous slide head.
func _assign_presses(ms: float, beat: float) -> void:
	_press_assignments.clear()
	if _key_presses.is_empty():
		return
	var targets: Array[Dictionary] = []
	var last := mini(_ordered_notes.size(), _judge_from + 96)
	for i in range(maxi(0, _judge_from), last):
		var note := _ordered_notes[i]
		var target := _press_target(note, ms, beat)
		if not target.is_empty():
			targets.append(target)
	if targets.is_empty():
		return
	var pairs: Array[Dictionary] = []
	for press_index in _key_presses.size():
		var press: Dictionary = _key_presses[press_index]
		var stamp := float(press.get("time", -INF))
		var press_lo := float(press.get("lo", stamp))
		var press_hi := float(press.get("hi", stamp))
		for target in targets:
			if press_hi < float(target["lo"]) or press_lo > float(target["hi"]):
				continue
			var match := _match_press(press, target)
			if not bool(match.get("ok", false)):
				continue
			var distance := float(match["distance"])
			var note_target := float(target["target"])
			var error := absf(press_error(press, note_target))
			# 刚命中一颗后 50ms 内的额外按键：不许提前吃下一颗，避免手指蹭键把下一颗判成 GREAT。
			if press_is_stray(stamp, note_target, _last_hit_press_ms):
				continue
			# 光标已经压在图形上的那颗优先：按住时长再近，也不能把玩家指着的音符抢走。
			var on_shape_px := ON_SHAPE_PX * _judge_px_scale()
			var on_shape := distance <= on_shape_px
			if bool(target.get("dense", false)):
				var ring := maxf(1.0, float(target.get("ring_radius", 330.0)))
				on_shape = distance <= rad_to_deg(on_shape_px / ring)
			var late := stamp > note_target
			pairs.append({
				"press": press_index,
				"note": int(target["id"]),
				"error": error,
				"rank": error + (LATE_PENALTY_MS if late else 0.0),
				"distance": distance,
				"on_shape": on_shape,
			})
	if pairs.is_empty():
		return
	pairs.sort_custom(prefer_press_pair)
	var used: Dictionary = {}
	for pair in pairs:
		var press_index := int(pair["press"])
		var note_id := int(pair["note"])
		if used.has(press_index) or _press_assignments.has(note_id):
			continue
		used[press_index] = true
		_press_assignments[note_id] = _key_presses[press_index]
		_last_hit_press_ms = float(_key_presses[press_index].get("time", _last_hit_press_ms))
	if used.is_empty():
		return
	var kept: Array[Dictionary] = []
	for i in _key_presses.size():
		if not used.has(i):
			kept.append(_key_presses[i])
	_key_presses = kept


## 刚命中后紧跟着的额外按键，不允许提前吃下一颗（防手指蹭键）。
static func press_is_stray(stamp: float, target: float, last_hit: float) -> bool:
	return stamp < target - PERFECT_MS and stamp > last_hit + 0.1 and stamp - last_hit < STRAY_GUARD_MS


## 从滚轮队列里找一组同向、连续、间隔 ≤120ms 的 FLICK 手势。
## 返回 {"indices": 这次用掉的两格索引, "judge": 第二格（完成 flick 的那格）}。
## window = (early, late)：基础 ±150ms，相邻 Seek 会在中点进一步切。
## 只要求完成格在窗口内（WACCA 按第二格触发），第一格只要在 120ms 间隔内；
## 命中后只消费这两格，后面的滚轮留给下一颗 Seek。
## position_ok 可选：窄 Seek 用来要求两格光标都在弧上且方向正确。
static func seek_burst_pick(presses: Array, target: float, position_ok := Callable(),
		window := Vector2(SEEK_WINDOW_MS, SEEK_WINDOW_MS)) -> Dictionary:
	var best := {}
	var best_cost := INF
	var i := 0
	while i < presses.size():
		var dir := int(presses[i].get("orien", -1))
		var run: Array[int] = []
		var j := i
		while j < presses.size():
			var current: Dictionary = presses[j]
			if int(current.get("orien", -2)) != dir:
				break
			if j > i:
				var previous: Dictionary = presses[j - 1]
				if float(current.get("time", 0.0)) - float(previous.get("time", 0.0)) > SEEK_BURST_GAP_MS:
					break
			run.append(j)
			j += 1
		for k in range(run.size() - 1):
			var a: Dictionary = presses[run[k]]
			var b: Dictionary = presses[run[k + 1]]
			# 只认完成格在窗口内：第一格允许落在早窗之前，否则跨中点切窗的
			# 自然 flick 会两颗都不算。动作间隔由上面的 run 保证 ≤120ms。
			if not _seek_tick_in_window(b, target, window):
				continue
			if position_ok.is_valid() \
					and (not bool(position_ok.call(a)) or not bool(position_ok.call(b))):
				continue
			# 用第二格判：flick 在第二格才算完成（WACCA snap 按完成动作的那次接触）。
			var cost := absf(float(b.get("time", target)) - target) \
				+ absf(float(a.get("time", target)) - target) * 0.001
			if cost < best_cost:
				best_cost = cost
				best = {"indices": [run[k], run[k + 1]], "judge": b}
		i = j if j > i else i + 1
	return best


## WACCA cut_overlaps：相邻 Seek 的晚/早窗口在中点切开。
static func seek_window_cut(target: float, others: Array, window: float = SEEK_WINDOW_MS) -> Vector2:
	var early := window
	var late := window
	for other in others:
		var dt := float(other) - target
		if dt > 0.0001:
			late = minf(late, dt * 0.5)
		elif dt < -0.0001:
			early = minf(early, -dt * 0.5)
	return Vector2(early, late)


## 窄 Seek 只有弧带重叠时才互相切窗口；整圈和任何 Seek 都重叠。
static func seek_arcs_overlap(a: Note, b: Note) -> bool:
	var aw := a.seek_width()
	var bw := b.seek_width()
	if aw >= 359.5 or bw >= 359.5:
		return true
	var delta := absf(fposmod(a.angle - b.angle + 180.0, 360.0) - 180.0)
	return delta <= (aw + bw) * 0.5


static func _seek_tick_in_window(tick: Dictionary, target: float, window: Vector2) -> bool:
	var at := float(tick.get("time", -INF))
	return at >= target - window.x and at <= target + window.y


## 按键分配排序：光标压在图形上的那颗优先；否则按“时间误差 + 晚到代价”，再按距离。
static func prefer_press_pair(a: Dictionary, b: Dictionary) -> bool:
	if bool(a["on_shape"]) != bool(b["on_shape"]):
		return bool(a["on_shape"])
	var rank_a := float(a.get("rank", a.get("error", 0.0)))
	var rank_b := float(b.get("rank", b.get("error", 0.0)))
	if absf(rank_a - rank_b) > 0.001:
		return rank_a < rank_b
	return float(a["distance"]) < float(b["distance"])


## What press a note is waiting for this frame, or {} when it needs none.
func _press_target(note: Note, ms: float, beat: float) -> Dictionary:
	if not _states.has(note.id):
		return {}
	var state: Dictionary = _states[note.id]
	if bool(state.get("done", false)):
		return {}
	var target := float(state["target_ms"])
	# 300ms 内的提前按都有可能被判定带吃掉（见 _assign_presses 的 MISS 分支）；
	# 更远的音符不参与这一帧的按键分配。
	if target + HIT_WINDOW_MS < ms - 60.0 or target - EARLY_MS > ms + 60.0:
		return {}
	match note.type:
		"tap":
			return _shape_target(note, target - EARLY_MS, target + HIT_WINDOW_MS, target,
				_preview.note_judge_band(note, beat, 0.0),
				_judge_position_tolerance(note.type), 0.0)
		"hold":
			if bool(state.get("started", false)):
				return {}
			return _shape_target(note, target - EARLY_MS, target + HIT_WINDOW_MS, target,
				_preview.note_judge_band(note, beat, HOLD_ARC_PAD),
				_judge_position_tolerance(note.type), HOLD_ARC_PAD)
		"path":
			if bool(state.get("head_judged", false)):
				return {}
			return _shape_target(note, target - EARLY_MS, target + HIT_WINDOW_MS, target,
				_preview.path_head_arc(note, beat),
				_judge_position_tolerance("path"), 0.0)
	return {}


func _shape_target(note: Note, lo: float, hi: float, target: float, points: PackedVector2Array,
		tolerance: float, pad: float) -> Dictionary:
	var dense := _dense_ids.has(note.id)
	var ring_radius := 1.0
	if dense and not points.is_empty():
		ring_radius = maxf(1.0, _preview.project_design(Vector2.ZERO).distance_to(points[points.size() / 2]))
	return {"id": note.id, "note": note, "lo": lo, "hi": hi, "target": target,
		"points": points, "tolerance": tolerance, "pad": pad, "dense": dense,
		"ring_radius": ring_radius}


## Pure match used both by the assignment pass and by diagnostics.
func _match_press(press: Dictionary, target: Dictionary) -> Dictionary:
	var note: Note = target["note"]
	var points: PackedVector2Array = target["points"]
	if points.is_empty():
		return {}
	var tolerance := float(target["tolerance"])
	var pad := float(target["pad"])
	if bool(target["dense"]):
		var slack := rad_to_deg(tolerance / maxf(1.0, float(target.get("ring_radius", 1.0))))
		var span := note.width if note.type == "path" else note.arc_width()
		var half := maxf(24.0, (0.0 if points.size() <= 1 else span + pad + 2.0 * slack) * 0.5)
		if not bool(press.get("valid", true)):
			return {}
		var press_angle := float(press.get("angle", NAN))
		if is_nan(press_angle):
			return {}
		var delta := absf(JudgeMath.angle_delta(press_angle, note.angle))
		if delta > half:
			return {}
		return {"ok": true, "distance": delta}
	var mouse: Vector2 = press.get("mouse", Vector2.ZERO)
	var distance := _distance_to_polyline(mouse, points)
	if distance <= tolerance:
		return {"ok": true, "distance": distance}
	# 像素距离不够近，但瞄准角度对了：允许按 ±12° 命中（只对合法的环上光标生效）。
	if not bool(press.get("valid", true)):
		return {}
	var press_angle := float(press.get("angle", NAN))
	if is_nan(press_angle):
		return {}
	var angular := absf(JudgeMath.angle_delta(press_angle, note.angle))
	if angular <= AIM_ANGLE_TOLERANCE_DEG:
		return {"ok": true, "distance": distance, "angular": angular}
	return {}


func _take_assigned_press(note_id: int) -> Dictionary:
	var press: Variant = _press_assignments.get(note_id)
	if press == null:
		return {}
	_press_assignments.erase(note_id)
	return press


static func _distance_to_polyline(point: Vector2, points: PackedVector2Array) -> float:
	if points.is_empty():
		return INF
	if points.size() == 1:
		return point.distance_to(points[0])
	var best := INF
	for i in points.size() - 1:
		var closest := Geometry2D.get_closest_point_to_segment(point, points[i], points[i + 1])
		best = minf(best, point.distance_to(closest))
	return best



func _record_error(error_ms: float, label: String, tier: String = "", time_ms: float = -1.0) -> void:
	_errors.append(error_ms)
	if error_ms <= -CRITICAL_MS:
		_early_count += 1
	elif error_ms >= CRITICAL_MS:
		_late_count += 1
	if not tier.is_empty():
		_scatter.append({
			"offset": error_ms,
			"tier": tier,
			"time": time_ms if time_ms >= 0.0 else _judge_ms_now,
		})
	_error_sum += error_ms
	_add_log("%s  %+.0fms" % [label, error_ms])
	if _app == null or replay_mode or not bool(_app.dynamic_offset) or _errors.size() < DYNAMIC_SAMPLE_MIN:
		return
	# 动态 offset：每次命中往消除当前偏差的方向挪 5%，自动部分最多 ±50ms。
	var next := float(_app.playtest_offset_ms) - error_ms * DYNAMIC_STEP
	_app.playtest_offset_ms = clampf(next, _auto_origin_ms - DYNAMIC_LIMIT_MS, _auto_origin_ms + DYNAMIC_LIMIT_MS)
	_offset_dirty = true


func _mean_error() -> float:
	return _error_sum / float(_errors.size()) if not _errors.is_empty() else 0.0


## 不稳定率：误差标准差的 10 倍（osu 口径）。
func _unstable_rate() -> float:
	if _errors.size() < 2:
		return 0.0
	var mean := _mean_error()
	var variance := 0.0
	for error in _errors:
		variance += (error - mean) * (error - mean)
	return sqrt(variance / float(_errors.size() - 1)) * 10.0


## 退出/结算时把自动调过的偏移写回设置。
func _flush_offset() -> void:
	if _app == null or replay_mode:
		return
	_app.last_bias_ms = _mean_error()
	_app.save_settings()
	_offset_dirty = false


## 判定日志：暂停菜单要读，但每颗音符都 print 会拖慢高密度谱（一万颗就是一万次 IO）。
var verbose_log: bool = false


func _add_log(line: String) -> void:
	_log.append(line)
	if _log.size() > 120:
		_log.pop_front()
	if verbose_log:
		print("[playtest] %s" % line)


## 把本局状态推给 Preview3D 的 HUD（每帧）。值没变时 TextLine 走缓存，重画很便宜。
func _update_hud_state() -> void:
	if _preview == null or chart == null:
		return
	var accuracy := _hud_accuracy_display()
	_preview.hud_accuracy = accuracy
	_preview.hud_rating = _rating(accuracy)
	_preview.hud_errors = _errors.slice(maxi(0, _errors.size() - 64))
	_preview.hud_combo = _combo
	_preview.hud_max_combo = _max_combo
	_preview.hud_tiers = _tier_counts.duplicate()
	_preview.hud_auto = auto_play
	_preview.hud_ms = _visual_ms
	_preview.hud_total_ms = chart.timing.beat_to_chart_ms(chart.duration_beats())
	# 判定在本帧稍后才可能改准度/评级，所以由这里（值已经写好）决定要不要重画 HUD；
	# 挂在 preview 的 _process 上会晚一帧，正好和 combo 层错开。
	_preview.invalidate_hud_if_changed(chart, _preview.get_time_beat())


func _accuracy() -> float:
	if _judged_total <= 0:
		return -1.0
	return clampf(100.0 * _accuracy_sum / float(_judged_total) - _limit_penalty(), 0.0, 102.0)


## 真正漏掉的音符数（一颗只算一次），和断连次数分开显示。
func _missed_notes() -> int:
	var total := 0
	for state in _states.values():
		if bool(state.get("missed", false)):
			total += 1
	return total


## 游玩 HUD 按设置投影；暂停、结算和结算入场一律用最终准确率。
func _hud_accuracy_display() -> float:
	var mode := String(_app.accuracy_mode) if _app != null else "static"
	if not _running or _paused or _finished:
		return _accuracy()
	return display_accuracy(mode, _accuracy_sum, _judged_total, _expected_total(), _limit_penalty())


## 纯函数：static = 当前最终准确率；add 从 0 累加；down 从 102 递减。
## expected 是音符数；显示夹在 0..102。
static func display_accuracy(mode: String, weight_sum: float, judged_total: int,
		expected: int, penalty: float) -> float:
	if mode == "add" or mode == "down":
		if expected <= 0:
			return 0.0
		var base := 100.0 * weight_sum / float(expected)
		if mode == "down":
			base = 100.0 * (weight_sum + CRITICAL_WEIGHT * float(expected - judged_total)) / float(expected)
		return clampf(base - penalty, 0.0, 102.0)
	if judged_total <= 0:
		return -1.0
	return clampf(100.0 * weight_sum / float(judged_total) - penalty, 0.0, 102.0)


## 基准模式：给每颗接近判定时间的 Tap 塞一个“完美”按键，制造真实特效负载。
func _bench_tick(ms: float, beat: float) -> void:
	for note in _ordered_notes:
		var st: Dictionary = _states[note.id]
		var target := float(st["target_ms"])
		if target > ms + 50.0:
			break
		if note.type != "tap" or st["done"]:
			continue
		if ms < target - 10.0 or ms > target + 20.0:
			continue
		_key_presses.append({
			"time": ms,
			"mouse": _preview.note_head_screen(note, beat),
			"angle": note.angle,
			"u": note.angle / 360.0,
			"valid": true,
			"key": 65,
		})


## 基准模式：模拟真实鼠标（每帧注入多枚移动事件），复现高回报率鼠标的输入压力。
func _bench_mouse(beat: float) -> void:
	if not "--bench-mouse" in OS.get_cmdline_user_args():
		return
	var center := Vector2(800, 450)
	for k in 6:
		var a := beat * 4.0 + float(k) * 0.02
		var ev := InputEventMouseMotion.new()
		ev.position = center + Vector2(cos(a), sin(a)) * 260.0
		ev.relative = Vector2(-sin(a), cos(a)) * 6.0
		Input.parse_input_event(ev)


## 基准模式：统计帧间隔的 p50/p95/最大值，找出平均帧率看不出的卡顿尖峰。
## 目标帧时：设置的上限和屏幕刷新率里更严的那个（刷新率读不到就按 60）。
## 返回 0 表示「不限帧」——玩家自己选了不限帧，就别替他降画质。
func _frame_budget_ms() -> float:
	var cap := int(Engine.max_fps)
	var refresh := DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED
	if cap <= 0 and not refresh:
		return 0.0
	# VRR/省电会把瞬时刷新率报到 40/125Hz，逐窗口重读会让阈值和掉帧统计乱跳；
	# 取见过的最高刷新率当目标，一局里就稳定了。
	var hz := DisplayServer.screen_get_refresh_rate()
	if hz > 1.0:
		_hz_peak = maxf(_hz_peak, hz)
	var limit := float(cap) if cap > 0 else 1.0e9
	if _hz_peak > 1.0:
		limit = minf(limit, _hz_peak)
	if limit > 1.0e8:
		limit = 60.0
	return 1000.0 / maxf(30.0, limit)


func _probe_frame_time() -> void:
	var now := Time.get_ticks_usec()
	if _frame_last_usec > 0:
		_frame_samples.append(now - _frame_last_usec)
	_frame_last_usec = now
	if _frame_since_usec == 0:
		_frame_since_usec = now
		return
	if now - _frame_since_usec < 2000000 or _frame_samples.size() < 10:
		return
	var sorted := _frame_samples.duplicate()
	sorted.sort()
	var n := sorted.size()
	var median := float(sorted[n / 2]) / 1000.0
	var p95 := float(sorted[int(n * 0.95)]) / 1000.0
	var p99 := float(sorted[int(n * 0.99)]) / 1000.0
	var worst := float(sorted[n - 1]) / 1000.0
	var budget := _frame_budget_ms()
	# 掉帧窗口：数「这一帧还装不装得下一帧」，而不是相对中位数。不设上限时没有目标帧，
	# 就用检测器自己的阈值（相对中位帧）当基准。
	var ref := budget * 1.25 if budget > 0.0 else _hitch_limit_ms()
	var over := 0
	for value in sorted:
		if float(value) / 1000.0 > ref:
			over += 1
	var spikes := 0
	for value in sorted:
		if float(value) > float(sorted[n / 2]) * 2.0:
			spikes += 1
	if _hitch_log != null:
		_write_frame_window(n, median, p95, p99, worst, over, ref)
		_hitch_median_ms = median
	# 弱机保护：连续两个统计窗口都装不下目标帧时降一档画质（只降不升，避免来回抖）。
	if budget > 0.0 and median > budget * 1.12:
		_slow_windows += 1
		if _slow_windows >= 2 and _preview.quality_level == 0:
			_preview.set_quality_level(1)
			_add_log("画质降档：中位帧 %.1fms，超预算 %.1fms" % [median, budget])
			# 「自动」档把实测结果落成具体档位并保存：下次开局直接是合适的画质。
			if _app != null and _app.quality_preset == "auto":
				var stepped: String = _app.step_down_auto_quality()
				if not stepped.is_empty():
					_add_log("自动画质降到 %s" % stepped)
					_app.notice.emit("帧时间超出预算，自动画质已降到 %s" % stepped, "warning")
	else:
		_slow_windows = 0
	if _app != null and not _hw_warned and _app.mouse_poll_hz >= 800:
		_hw_warned = true
		_app.notice.emit("检测到鼠标回报率约 %dHz：高回报率会增加输入事件开销" % _app.mouse_poll_hz, "info")
	# 只在出现明显卡顿时打印，正常游玩不会刷屏。
	if (worst > 8.0 or spikes > 20) and OS.is_debug_build():
		print("[frame] t=%.1fs n=%d med=%.1fms p95=%.1fms max=%.1fms spikes=%d notes=%d" % [
			_chart_ms() / 1000.0, n, median, p95, worst, spikes, _ordered_notes.size(),
		])
		print("[frame] beat_stalls=%d / %d frames" % [_beat_stalls, n])
		_beat_stalls = 0
	_frame_samples.clear()
	_frame_since_usec = now


## 按键真实时刻只知道落在一帧的区间里。判定取区间内最靠近判定线的点：
## 60fps 最多差 8ms，30fps 17ms，卡顿帧自动覆盖——低帧率不会白掉一档。
static func press_error(press: Dictionary, target: float) -> float:
	var mid := float(press.get("time", target))
	var lo := float(press.get("lo", mid))
	var hi := float(press.get("hi", mid))
	if lo > hi:
		var swap := lo
		lo = hi
		hi = swap
	return clampf(target, lo, hi) - target


## Hold 的头判和尾判各管一段：完成时取较差的一档，头打歪不能靠早松手洗回 PERFECT。
static func worse_tier(a: String, b: String) -> String:
	return a if TIER_ORDER.find(a) >= TIER_ORDER.find(b) else b


## Hold 尾判：早松手按实际按住的比例分档。
static func hold_tail_tier(held: float) -> String:
	if held >= 0.90:
		return "CRITICAL"
	if held >= 0.70:
		return "GREAT"
	if held >= 0.40:
		return "GOOD"
	if held >= 0.10:
		return "BAD"
	return "MISS"


func _tier_for(error_ms: float) -> String:
	return JudgeMath.tier_for(error_ms)


## Seek 的手势窗口 ±150 比 BAD 的 130 宽：窗内但超出 BAD 的滚轮按 BAD 记，
## 不判 MISS，否则会记成失误却同时播命中音、把音符设成命中状态。
static func _seek_tier(error_ms: float) -> String:
	if absf(error_ms) > SEEK_WINDOW_MS:
		return "MISS"
	return JudgeMath.tier_for(clampf(error_ms, -BAD_MS, BAD_MS))


## 星尾三态权重：完成 = FULL 1.0，头中但没到尾 = FRAY 0.6，头也没中 = LOST 0。
static func path_tail_weight(state: String) -> float:
	match state:
		"FULL": return 1.0
		"FRAY": return 0.6
	return 0.0


## 进尾区时刻相对参考帧的档位；早到按参考帧算，晚到按 120/250/345 降档。
static func path_tail_tier(error_ms: float) -> String:
	if error_ms <= TAIL_CRITICAL_MS:
		return "CRITICAL"
	if error_ms <= TAIL_GREAT_MS:
		return "GREAT"
	if error_ms <= TAIL_GOOD_MS:
		return "GOOD"
	return "MISS"


## 尾半份 = 0.5 × 尾档权重 × 中段完成率；头 CRITICAL + 尾 CRITICAL + 全检查点
## 才能到 1.02。FRAY/LOST 仍按固定 0.6/0 权重，不受完成率影响。
static func path_tail_half(state: String, tail_tier: String, completion: float) -> float:
	if state == "FULL":
		return 0.5 * _tier_weight(tail_tier) * clampf(completion, 0.0, 1.0)
	return 0.5 * path_tail_weight(state)


## 命中登记：BAD 只扣准确率，不计命中也不断连。
## 判定字下面那行：只分早了还是晚了，不报具体毫秒。
func _timing_detail(error_ms: float, tier: String) -> String:
	if not timing_detail or tier in ["CRITICAL", "PERFECT"]:
		return ""
	return "FAST" if error_ms < 0.0 else "LATE"


## 判定结算的唯一入口：结束标记、连击、命中/失误数和 timing 样本都从这里走。
## `combo_samples` 按部件记连击（Anchor 对、Path 头尾 = 2）；准确率由 `accuracy_share`
## 决定是否给这一颗音符记一份，`weight_override` < 0 用档位默认权重，`bar_tier` 决定
## 结算条目落在哪一档。`count_note` / `count_entry` 分别控制是否加音符分母和结算条
## （Path 头加半份权重并计入分母，尾只加另半份权重、不再加分母/结算条）。`error` 传 INF 表示这次不喂
## timing 样本；`finished=false` 给 Path 头/尾这种分段落账用（音符要到状态块才真正结束）。
func _settle(note: Note, tier: String, error: float, combo_samples: int = 1,
		label: String = "", time_ms: float = -1.0, finished: bool = true,
		weight_override: float = -1.0, accuracy_share: bool = true,
		bar_tier: String = "", count_note: bool = true, count_entry: bool = true) -> void:
	if finished:
		_states[note.id]["done"] = true
	if tier == "MISS":
		_miss_count += combo_samples
		_combo = 0
		# 结算页要分开“漏了几颗音符”和“断了几次连击”：一颗 Path 头尾各断一次，
		# 但音符只漏一颗。
		if _states.has(note.id):
			_states[note.id]["missed"] = true
	elif tier != "BAD":
		_hit_count += combo_samples
		_combo += combo_samples
		_max_combo = maxi(_max_combo, _combo)
	if accuracy_share:
		_add_judgement(tier, weight_override, true, bar_tier, count_note, count_entry)
	if is_finite(error):
		_record_error(error, label, tier, time_ms)


func _tier_color(tier: String) -> Color:
	match tier:
		"CRITICAL": return UITheme.ACCENT
		"PERFECT": return UITheme.GOLD
		"GREAT": return UITheme.CYAN
		"GOOD": return UITheme.MUTED
		"BAD": return Color(0.52, 0.58, 0.68)
		"MISS": return UITheme.RED
	return UITheme.INK


## 单颗音符的准确率权重：CRITICAL 带 >100 的 SS 奖励，其余档位按判定质量递减。
static func _tier_weight(tier: String) -> float:
	match tier:
		"CRITICAL": return CRITICAL_WEIGHT
		"PERFECT": return 1.00
		"GREAT": return 0.85
		"GOOD": return 0.60
		"BAD": return 0.30
	return 0.0


## Anchor 的一颗音符由两次按键组成：准确率取两权重平均，结算条取较差档位。
static func _average_weight(a: String, b: String) -> float:
	return (_tier_weight(a) + _tier_weight(b)) * 0.5


## `accuracy_share=false` 只落结算条（Limit 断连），不进准确率分母。
## `count_note=false` 加权重但不加音符分母（Path 尾只占半份）；`count_entry=false`
## 不往结算条再记一档（Path 尾沿用头的那一条）。
func _add_judgement(tier: String, weight_override: float = -1.0, accuracy_share: bool = true,
		bar_tier: String = "", count_note: bool = true, count_entry: bool = true) -> void:
	if accuracy_share:
		_accuracy_sum += weight_override if weight_override >= 0.0 else _tier_weight(tier)
		if count_note:
			_judged_total += 1
	if count_entry:
		var count_tier := bar_tier if not bar_tier.is_empty() else tier
		_tier_counts[count_tier] = int(_tier_counts.get(count_tier, 0)) + 1


static func _rating(accuracy: float) -> String:
	if accuracy < 0.0:
		return "—"
	if accuracy > 100.0:
		return "SS"
	if accuracy >= 95.0:
		return "S+"
	if accuracy >= 90.0:
		return "S"
	if accuracy >= 80.0:
		return "A"
	if accuracy >= 70.0:
		return "B"
	if accuracy >= 60.0:
		return "C"
	return "D"


func _format_ms(ms: float) -> String:
	var value := maxi(0, int(ms))
	var minutes := value / 60000
	var seconds := (value % 60000) / 1000
	var millis := value % 1000
	return "%02d:%02d.%03d" % [minutes, seconds, millis]


## Godot 4 的 InputEvent 没有时间戳，按键只能在“上一次输入刷新 → 现在”之间按下。
## 判定时用这个区间取对玩家最有利的落点：帧越长（低帧率、卡顿帧）不确定度越大，
## 但最多只放宽 INPUT_SPAN_MAX_MS，不会变成白送。
func _input_interval(now_ms: float) -> Vector2:
	# 区间用音频时钟量：上一次判定到现在的真实谱面跨度。倍速已经算进时钟里，
	# 不再乘 playback_rate；卡顿时最多放宽到 INPUT_SPAN_MAX_MS。
	var span := minf(_last_frame_ms * maxf(0.01, playback_rate), INPUT_SPAN_MAX_MS)
	if _last_judge_ms >= 0.0:
		var gap := now_ms - _last_judge_ms
		if is_finite(gap) and gap > 0.0:
			span = minf(gap, INPUT_SPAN_MAX_MS)
	return Vector2(now_ms - span, now_ms)


## 屏幕像素 → 0..1 归一化坐标（v2 replay 用；按宽高分别归一化，读取时结合 cursor_size 换算）。
func _unit_point(point: Vector2) -> Vector2:
	var size := _preview.size
	if size.x <= 1.0 or size.y <= 1.0:
		return point
	return Vector2(point.x / size.x, point.y / size.y)


## replay 里的坐标 → 当前窗口像素。
## 先还原成录制像素，再换算为「屏幕中心为原点、短边为 1」的舞台坐标；
## 这样 16:9 / 竖屏 / 超宽屏之间，光标相对判定环的位置保持一致。
func _replay_point(x: float, y: float) -> Vector2:
	if _preview == null:
		return Vector2(x, y)
	if _replay_recorded_size.x > 1.0 and _replay_recorded_size.y > 1.0:
		var recorded_stage := minf(_replay_recorded_size.x, _replay_recorded_size.y)
		var recorded_point := Vector2(x, y)
		if _replay_coords == Replay.COORDS_UNIT:
			recorded_point = Vector2(x * _replay_recorded_size.x, y * _replay_recorded_size.y)
		var stage := (recorded_point - _replay_recorded_size * 0.5) / recorded_stage
		var current_stage := minf(_preview.size.x, _preview.size.y)
		return _preview.size * 0.5 + stage * current_stage
	if _replay_coords == Replay.COORDS_UNIT:
		return Vector2(x * _preview.size.x, y * _preview.size.y)
	return Vector2(x, y)


## 回放/导出按录制窗口的像素尺子判定：相机按短边铺满判定环，容差也按短边缩放。
func _judge_px_scale() -> float:
	if not replay_mode or _preview == null:
		return 1.0
	if _replay_recorded_size.x <= 1.0 or _replay_recorded_size.y <= 1.0:
		return 1.0
	var recorded_stage := minf(_replay_recorded_size.x, _replay_recorded_size.y)
	if recorded_stage <= 1.0:
		return 1.0
	var current_stage := minf(_preview.size.x, _preview.size.y)
	return clampf(current_stage / recorded_stage, 0.25, 4.0)


## 位置判定容差：基础像素 + 音符图形半径，统一按短边比例缩放。
## 新回放记录录制时的图形半径；老回放没有记录时沿用当前预览的图形半径。
func _judge_position_tolerance(kind: String) -> float:
	var scale := _judge_px_scale()
	var graphic := float(_preview.note_graphic_radius(kind))
	if replay_mode:
		var recorded_graphic := _replay_graphic_radius.x if kind == "anchor" \
			else _replay_graphic_radius.y
		if recorded_graphic > 0.0:
			graphic = recorded_graphic * scale
	return POSITION_TOLERANCE_PX * scale + graphic


## 鼠标按钮 → 合成键位；不是左右键返回 0。
static func mouse_button_key(button_index: int) -> int:
	match button_index:
		MOUSE_BUTTON_LEFT:
			return MOUSE_KEY_LEFT
		MOUSE_BUTTON_RIGHT:
			return MOUSE_KEY_RIGHT
	return 0


## 记一次“按下”：键盘和鼠标左右键走同一套逻辑（防抖、命中采样、按住状态）。
## point 为 INF 时用当前光标位置。
func _register_press(key: int, point: Vector2 = Vector2.INF) -> void:
	var at := _preview.mouse_screen if not point.is_finite() else point
	var span := _input_interval(_chart_ms() + _active_offset())
	var stamp := (span.x + span.y) * 0.5
	# 同一个键的手抖双击只算一次；和弦用不同键，不受影响。
	var repeated := stamp - float(_last_press_ms.get(key, -INF)) < KEY_DEBOUNCE_MS
	_last_press_ms[key] = stamp
	_release_ms.erase(key)
	if not repeated:
		var angle := _preview.screen_angle_deg(at)
		_key_presses.append({
			"time": stamp,
			"lo": span.x,
			"hi": span.y,
			"mouse": at,
			"angle": angle,
			"u": _preview.cursor_u,
			"valid": _preview.cursor_valid,
			"key": key,
		})
		_preview.pulse_track_press(angle)
		if _recording and _record != null:
			_record.add_press(stamp, span.x, span.y, key, _unit_point(at), angle,
				_preview.cursor_u, _preview.cursor_valid)
	_keys_held[key] = true


func _input(event: InputEvent) -> void:
	if replay_mode:
		_replay_bar_input_ms = Time.get_ticks_msec()
	if _ready_layer != null and _ready_layer.visible:
		# 倒计时期间只认 Esc 和 F8：取消回编辑器，或提前把 AUTO 打开/关掉。
		if event is InputEventKey and event.pressed and not event.echo:
			if event.keycode == KEY_ESCAPE:
				_exit()
				get_viewport().set_input_as_handled()
			elif event.keycode == KEY_F8:
				_toggle_auto()
				get_viewport().set_input_as_handled()
		return
	if not _pending_results.is_empty():
		var pending_key := event as InputEventKey
		var pending_click := event as InputEventMouseButton
		if (pending_key != null and pending_key.pressed and not pending_key.echo) \
				or (pending_click != null and pending_click.pressed):
			_show_results()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseMotion:
		if _running and not _paused and not _finished and not auto_play and not replay_mode:
			var point: Vector2 = _preview.get_global_transform_with_canvas().affine_inverse() * event.position
			var move_ms := _chart_ms() + _active_offset()
			var was_pending := _live_motion_pending
			_queue_live_motion(point, move_ms)
			if _recording and _record != null:
				# 和实时判定一样：一帧只记最后一个位置，1000Hz 鼠标不再把录制数组撑大。
				if was_pending:
					_record.update_last_move(move_ms, _unit_point(point))
				else:
					_record.add_move(move_ms, _unit_point(point))
		return
	if event is InputEventMouseButton and event.pressed and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		# 只有正在跑的一局才收滚轮：暂停菜单、结算页和回放里的滚动不能攒成 Seek。
		if not _running or _paused or _finished or auto_play or replay_mode:
			return
		var now_ms := _chart_ms() + float(_app.playtest_offset_ms if _app != null else 0.0)
		var span := _input_interval(now_ms)
		var orien := 0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1
		var point: Vector2 = _preview.get_global_transform_with_canvas().affine_inverse() * event.position
		# Seek 是 FLICK，不是点一下：累计滚轮刻度，凑满一格才记一次。
		# 高精度滚轮的 factor 可能小于 1；不支持 factor 的平台按一格算。
		var step := 1.0
		if absf(event.factor) > 0.0:
			step = absf(event.factor)
		if _seek_scroll_dir != orien or now_ms - _seek_scroll_ms > SEEK_BURST_GAP_MS:
			_seek_scroll_dir = orien
			_seek_scroll = 0.0
		_seek_scroll += step
		_seek_scroll_ms = now_ms
		var tick_time := (span.x + span.y) * 0.5
		while _seek_scroll >= 1.0 - SEEK_NOTCH_EPS:
			_seek_scroll -= 1.0
			_seek_presses.append({
				"time": tick_time,
				"lo": span.x,
				"hi": span.y,
				"orien": orien,
				"mouse": point,
			})
			if _recording and _record != null:
				_record.add_seek(tick_time, span.x, span.y, orien, _unit_point(point))
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and (event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT):
		var click := mouse_button_key(event.button_index)
		if click == 0:
			return
		# 「禁用鼠标按键」：左右键不算 Tap，但鼠标移动 / 滚轮照常。
		# 第一次点击时明说，否则看起来就像试玩完全没响应。
		if _app != null and not bool(_app.mouse_keys):
			if event.pressed and not _mouse_keys_hint_shown:
				_mouse_keys_hint_shown = true
				_show_toast("鼠标左右键未参与判定：试玩设置里可打开「鼠标左右键算 Tap」")
			return
		if not _running or _paused or _finished or replay_mode:
			# 暂停/结算/回放时，点击交给 UI 或忽略。
			return
		if event.pressed and get_viewport().gui_get_hovered_control() is BaseButton:
			# HUD 上的按钮（试玩设置、HUD 开关）自己处理这次点击。
			return
		if auto_play:
			# AUTO 演示中玩家自己点一下 = 想手动玩：立刻交还控制权。
			if not event.pressed:
				return
			_take_over_from_auto("鼠标")
		var point: Vector2 = _preview.get_global_transform_with_canvas().affine_inverse() * event.position
		if event.pressed:
			_register_press(click, point)
			# 点下去也算一次轨迹接触，和移动一样喂给 Path 判定。
			_queue_path_motion(point, _chart_ms() + float(_app.playtest_offset_ms if _app != null else 0.0))
		else:
			_keys_held.erase(click)
			var mouse_span := _input_interval(_chart_ms() + _active_offset())
			_release_ms[click] = (mouse_span.x + mouse_span.y) * 0.5
			if _recording and _record != null:
				_record.add_release((mouse_span.x + mouse_span.y) * 0.5, click)
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey):
		return
	if event.pressed and event.echo:
		return
	if event is InputEventKey:
		if event.keycode == KEY_ESCAPE and event.pressed:
			if _finished:
				_exit()
			elif _paused:
				_set_paused(false)
			else:
				_set_paused(true)
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_SPACE and event.pressed and not event.echo:
			if not _finished:
				_set_paused(not _paused)
			get_viewport().set_input_as_handled()
			return
		if replay_mode:
			if event.pressed and not event.echo and not _paused and not _finished:
				match event.keycode:
					KEY_HOME:
						_seek_replay(0.0)
					KEY_LEFT:
						_seek_relative(-5000.0)
					KEY_RIGHT:
						_seek_relative(5000.0)
					_:
						return
				get_viewport().set_input_as_handled()
			return
		if event.pressed and not event.echo:
			if event.keycode == KEY_F8:
				_toggle_auto()
				get_viewport().set_input_as_handled()
				return
			if event.keycode == KEY_F9:
				path_input_logging = not path_input_logging
				if path_input_logging:
					_open_path_input_log()
				else:
					_close_path_input_log()
				get_viewport().set_input_as_handled()
				return
			if event.keycode == KEY_BRACKETLEFT or event.keycode == KEY_BRACKETRIGHT:
				var delta := 5.0 if event.keycode == KEY_BRACKETRIGHT else -5.0
				if _app != null:
					_app.playtest_offset_ms = clampf(float(_app.playtest_offset_ms) + delta, -200.0, 200.0)
				var now_ms := _chart_ms()
				_update_hud_state()
				get_viewport().set_input_as_handled()
				return
			if not _running or _paused or _finished:
				return
			if auto_play:
				# AUTO 演示中玩家自己按一下 = 想手动玩：立刻交还控制权。
				_take_over_from_auto("键盘")
			var key: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
			_register_press(key)
			get_viewport().set_input_as_handled()
		elif not event.pressed:
			var key: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
			_keys_held.erase(key)
			var release_span := _input_interval(_chart_ms() + _active_offset())
			_release_ms[key] = (release_span.x + release_span.y) * 0.5
			if _recording and _record != null:
				_record.add_release((release_span.x + release_span.y) * 0.5, key)
			get_viewport().set_input_as_handled()


## 结算前把还没落账的音符补上：Path 头没判时先按 MISS 计入分母，尾只补权重、
## 不再加音符数（BPM ≥ 375 时尾判截止晚于结算，或对局提前结束）。
## 不播特效/音效，只落判定。
func _settle_pending_notes() -> void:
	var mouse: Vector2 = _preview.mouse_screen if _preview != null else Vector2.ZERO
	for note in _ordered_notes:
		var state: Dictionary = _states[note.id]
		if bool(state.get("done", false)):
			continue
		if note.type == "path" and note.show_trail:
			var tracker: PathProgress = state["path_tracker"]
			if not bool(state.get("head_judged", false)):
				state["head_hit"] = false
				state["head_tier"] = "MISS"
				state["head_judged"] = true
				tracker.confirm_head(mouse)
				_settle(note, "MISS", INF, 1, "", -1.0, false, 0.0, true, "MISS", true)
			if not bool(state.get("tail_judged", false)):
				var tail_state := _path_tail_state(state)
				state["path_tail_state"] = tail_state
				match tail_state:
					"FULL": _path_full += 1
					"FRAY": _path_fray += 1
					"LOST": _path_lost += 1
				var tail_tier := "MISS"
				if tail_state == "FULL":
					tail_tier = path_tail_tier(float(state["path_finish_ms"])
						- float(state.get("path_tail_ref_ms", state.get("end_ms", 0.0))))
				_settle(note, "PERFECT" if tail_state == "FULL" else "MISS", INF, 1, "", -1.0,
					false, path_tail_half(tail_state, tail_tier, tracker.completion_ratio()),
					true, "", false, false)
				state["tail_judged"] = true
			state["done"] = true
			continue
		if note.type == "anchor":
			# 伙伴由 owner 一起结算；先遇到伙伴就跳过。
			if not bool(state.get("anchor_owner", false)):
				continue
			var partner_id := int(state.get("anchor_pair_id", -1))
			if _states.has(partner_id):
				_states[partner_id]["done"] = true
			_settle(note, "MISS", INF, 2, "", -1.0, true, 0.0, true, "MISS")
			continue
		_settle(note, "MISS", INF)


func _finish(hold: bool = true) -> void:
	if _finished:
		return
	_finished = true
	_settle_pending_notes()
	if _replay_bar != null:
		_set_replay_bar_visible(false)
	if _record != null and not replay_mode:
		_record.result = {
			"hit": _hit_count,
			"miss": _miss_count,
			"max_combo": _max_combo,
			"tiers": _tier_counts.duplicate(),
		}
	_close_path_input_log()
	_running = false
	# 结算页立刻出来，但音乐继续放到尾（osu 也是进结果页后音乐还在响）：
	# 谱面最后一颗通常早于音乐结束，这里直接 stop() 会把片尾切掉。
	# 真正的停止在 _exit()（淡出）或重试（_start_audio 换播放器）里做。
	_preview.playing = false
	_preview.set_process(true)
	# 结算页背景是静态的：别让 3D 子视口继续按 UPDATE_ALWAYS 渲染。
	_preview.freeze_ring_3d(true)
	_preview.custom_cursor_visible = false
	var accuracy := _accuracy()
	var average_error := _mean_error()
	var full_combo: bool = _judged_total > 0 and _miss_count == 0
	var perfect_like := int(_tier_counts.get("CRITICAL", 0)) + int(_tier_counts.get("PERFECT", 0))
	var all_perfect: bool = full_combo and perfect_like == _judged_total
	var can_replay: bool = replay_source != null if replay_mode else (_record != null and _record.event_count() > 0)
	var delta := -average_error
	var can_apply: bool = not auto_play and not replay_mode and _errors.size() >= 8 and absf(delta) >= 1.0 \
		and _app != null and (not _app.set_path.is_empty() or not _app.chart_path.is_empty())
	# AUTO 的“误差”恒为 0，不能让它把动态 offset 带偏。
	if not auto_play:
		_flush_offset()
	var span := 0.0
	var cover: Texture2D = null
	if chart != null:
		span = chart.timing.beat_to_chart_ms(chart.duration_beats()) + _active_offset()
		cover = _cover_texture(String(chart.metadata.get("background", "")))
	var best := _record_best(accuracy)
	_pending_results = {
		"accuracy": accuracy,
		"best": best,
		"grade": _rating(accuracy),
		"fc": full_combo,
		"ap": all_perfect,
		"auto": auto_play,
		"replay": replay_mode,
		"mirror": mirror_mode,
		"title": String(chart.metadata.get("title", "")) if chart != null else "",
		"artist": String(chart.metadata.get("artist", "")) if chart != null else "",
		"difficulty": String(chart.difficulty) if chart != null else "",
		"level": level,
		"creator": String(chart.metadata.get("creator", "")) if chart != null else "",
		"max_combo": _max_combo,
		"judged": _judged_total,
		"miss_notes": _missed_notes(),
		"miss_breaks": _miss_count,
		"ur": _unstable_rate(),
		"bias": average_error,
		"limit_breaks": _red_breaks,
		"path_full": _path_full,
		"path_fray": _path_fray,
		"path_lost": _path_lost,
		"early": _early_count,
		"late": _late_count,
		"tiers": _tier_counts.duplicate(),
		"cover": cover,
		"backdrop": _backdrop_texture(cover, String(chart.metadata.get("background", "")) if chart != null else ""),
		"errors": _errors.duplicate(),
		"hits": _scatter.duplicate(),
		"span_ms": span,
		"actions": {
			"apply_bias": {
				"text": ("把本局偏差写进本谱面（offset %+.0fms）" % delta) if can_apply else "把本局偏差写进本谱面",
				"enabled": can_apply,
				"tooltip": ("本局样本不足或偏差 <1ms，不需要改谱面" if not can_apply
					else "这是「本局平均偏差」的反向值：谱面 offset 会从 %+.0f 变成 %+.0f；只改这一张" % [
						float(chart.offset_ms), clampf(float(chart.offset_ms) + delta, -10000.0, 10000.0)]),
			},
			"replay": {"enabled": can_replay},
			"export_replay": {"enabled": _current_replay() != null},
		},
		"log": _log.slice(maxi(0, _log.size() - 60)),
		"reduce_motion": _reduce_motion(),
	}
	if hold:
		_results_hold = RESULTS_HOLD_SEC
	else:
		_show_results()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


## 离开试玩/回放时淡出音乐（osu 进结果页后音乐继续，退出时渐变而不是硬切）。
func _fade_out_audio(seconds: float = 1.2) -> void:
	if _audio == null or not _audio.playing:
		return
	var player := _audio
	var tween := create_tween()
	tween.tween_property(player, "volume_db", -40.0, seconds)
	tween.tween_callback(func() -> void:
		if is_instance_valid(player):
			player.stop())


## 一次修一张：把「本局平均偏差」反向加到这张谱面的 offset 并存盘。
## 玩家普遍按得偏早（bias < 0）时 offset 变大，音符相对音频提前，下次就能贴着拍子按。
func _apply_bias_to_chart() -> void:
	if _app == null or chart == null or _errors.size() < 8:
		return
	var target: Chart = _source_chart if _source_chart != null else chart
	if _app.chart != target:
		_notify_result("谱面已换掉，未写回 offset")
		return
	var bias := _mean_error()
	var offset := chart_offset_for_bias(float(target.offset_ms), bias)
	target.offset_ms = offset
	target.timing.offset_ms = offset
	if not _app.save_chart():
		_notify_result("写回 offset 失败（保存被拒绝）")
		return
	_notify_result("谱面 offset → %+.1fms（本局偏差 %+.1fms，已保存）" % [offset, bias])
	if _results != null:
		_results.set_action("apply_bias", "已写入 offset %+.0fms" % offset, false,
			"这一张谱面的 offset 已保存；想撤销就重新打开谱面改回去")


## 把本局偏差换算成谱面 offset（纯函数，符号有回归测试）。
static func chart_offset_for_bias(current_offset_ms: float, bias_ms: float) -> float:
	return clampf(current_offset_ms - bias_ms, -10000.0, 10000.0)


## PB 失效判定用稳定的谱面音符总数；判定样本数会随 Anchor/Path 口径变化。
func _pb_note_count() -> int:
	return chart.notes.size() if chart != null else 0


## 只有正常打完的真人局才写 PB；新纪录顺手把这一局存成该谱面的最佳回放。
## 音符数用稳定的谱面音符总数（不是判定样本数），Anchor/Path 不会让记录无故失效。
func _record_best(accuracy: float) -> Dictionary:
	if chart == null or auto_play or replay_mode or _judged_total <= 0:
		return {}
	var chart_key := PlaytestPB.key(chart_path, String(chart.difficulty))
	if chart_key.is_empty():
		return {}
	var note_count := _pb_note_count()
	var stored := PlaytestPB.entry(chart_key, note_count)
	var stored_accuracy := float(stored.get("accuracy", -1.0))
	if stored.is_empty() or accuracy > stored_accuracy:
		var replay_path := PlaytestPB.replay_path(chart_key)
		if _save_replay_to(replay_path):
			var fresh := {
				"accuracy": accuracy,
				"grade": _rating(accuracy),
				"max_combo": _max_combo,
				"note_count": note_count,
				"played_at": int(Time.get_unix_time_from_system()),
				"replay": replay_path,
			}
			if PlaytestPB.put(chart_key, fresh):
				return {
					"accuracy": accuracy,
					"delta": accuracy - stored_accuracy if not stored.is_empty() else 0.0,
					"new_record": true,
					"can_play": true,
				}
	var replay_file := String(stored.get("replay", ""))
	return {
		"accuracy": stored_accuracy,
		"delta": accuracy - stored_accuracy,
		"new_record": false,
		"can_play": not replay_file.is_empty() and FileAccess.file_exists(replay_file),
	}


## 静默写回放文件（自动保存最佳回放用）。
func _save_replay_to(path: String) -> bool:
	var data := _current_replay()
	if data == null:
		return false
	if not path.to_lower().ends_with(".replay"):
		path += ".replay"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	return data.save_to(path) == OK


## 1 秒等待结束后真正把结算页放出来。
func _show_results() -> void:
	if _pending_results.is_empty():
		return
	var data := _pending_results
	_pending_results = {}
	_results_hold = 0.0
	if _results != null:
		_results.show_data(data)


## 结算页背景：把封面缩到 96px 宽再拉伸，等效一次很重的模糊；按路径缓存。
static var _backdrop_cache: Dictionary = {}


func _backdrop_texture(cover: Texture2D, cache_key: String) -> Texture2D:
	if cover == null:
		return null
	if _backdrop_cache.has(cache_key):
		return _backdrop_cache[cache_key]
	var source = cover.get_image()
	if source == null:
		return null
	var image: Image = source.duplicate()
	if image.is_empty():
		return null
	# 逐级减半再逐级放大：每一级都是真正的区域平均。一步缩到 96px 只取到 2×2 的样本，
	# 放大后就是满屏条纹和马赛克（lazer 那边也是先降采样，再按 sigma 做高斯）。
	var floor_width := maxi(16, image.get_width() / 16)
	while image.get_width() > floor_width:
		var half := maxi(1, image.get_width() / 2)
		image.resize(half, maxi(1, int(round(float(image.get_height()) * float(half) / float(image.get_width())))), Image.INTERPOLATE_BILINEAR)
	var target_width := mini(source.get_width(), 512)
	while image.get_width() < target_width:
		var next := mini(target_width, image.get_width() * 2)
		image.resize(next, maxi(1, int(round(float(image.get_height()) * float(next) / float(image.get_width())))), Image.INTERPOLATE_BILINEAR)
	var texture := ImageTexture.create_from_image(image)
	_backdrop_cache[cache_key] = texture
	if _backdrop_cache.size() > 8:
		_backdrop_cache.erase(_backdrop_cache.keys()[0])
	return texture


func _on_results_action(id: String) -> void:
	match id:
		"apply_bias": _apply_bias_to_chart()
		"replay": _request_replay()
		"export_replay": _export_replay_file()
		"export_video": _export_video()
		"retry": _retry()
		"exit": _exit()
		"toggle_analysis": _results.toggle_panel("analysis")
		"toggle_log": _results.toggle_panel("log")
		"screenshot": _save_screenshot()
		"play_best": _play_best_replay()


func _play_best_replay() -> void:
	if chart == null:
		return
	var chart_key := PlaytestPB.key(chart_path, String(chart.difficulty))
	var stored := PlaytestPB.entry(chart_key, _pb_note_count())
	var path := String(stored.get("replay", ""))
	if path.is_empty() or not FileAccess.file_exists(path):
		_notify_result("最佳回放已失效（谱面改过或文件被删）")
		return
	var data := Replay.load_from(path)
	if data == null:
		_notify_result("最佳回放读取失败：%s" % path)
		return
	replay_requested.emit(data)


func _reduce_motion() -> bool:
	return bool(_app.reduce_motion) if _app != null else false


## 谱面封面：优先走资源加载（res:// 的导入图），退回按文件读。
func _cover_texture(path: String) -> Texture2D:
	path = path.strip_edges()
	if path.is_empty():
		return null
	if not path.begins_with("res://") and not path.begins_with("user://") and not path.is_absolute_path():
		path = "res://" + path
	if ResourceLoader.exists(path):
		var res: Resource = load(path)
		if res is Texture2D:
			return res
	var absolute := ProjectSettings.globalize_path(path) if path.begins_with("user://") else path
	if not FileAccess.file_exists(absolute):
		return null
	var image := Image.load_from_file(absolute)
	if image == null:
		return null
	return ImageTexture.create_from_image(image)


## 结算页截图：先收掉入场动画，再拍当前视口，存到 user://screenshots/。
func _save_screenshot() -> void:
	_results.finish_intro()
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	if image == null or image.is_empty():
		_notify_result("截图失败：拿不到当前画面")
		return
	var dir := "user://screenshots"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var title := String(chart.metadata.get("title", "results")) if chart != null else "results"
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace(" ", "_")
	var path := "%s/%s_%s.png" % [dir, _sanitize_file_name(title), stamp]
	if image.save_png(path) != OK:
		_notify_result("截图保存失败：%s" % path)
		return
	_notify_result("截图已保存：%s" % ProjectSettings.globalize_path(path))


## ── 回放视频导出 ────────────────────────────────────────────────
## 分辨率与帧率先选，再选保存路径；导出走 Playtest 离线固定步长 + ffmpeg 硬件编码。
const VIDEO_SIZES := [["1280×720", Vector2i(1280, 720)], ["1920×1080", Vector2i(1920, 1080)],
	["2560×1440", Vector2i(2560, 1440)], ["3840×2160", Vector2i(3840, 2160)]]
const VIDEO_FPS := [30, 60, 120, 240]
## 实测 get_image() 回读上限（帧/秒）；超过它就会慢于实时。
const VIDEO_READBACK_FPS := [[1280, 720, 186], [1920, 1080, 130], [2560, 1440, 95], [3840, 2160, 55]]


func _export_video() -> void:
	if _video_options == null:
		_video_options = AcceptDialog.new()
		var box := VBoxContainer.new()
		box.custom_minimum_size = Vector2(360, 0)
		box.add_theme_constant_override("separation", 6)
		var size_row := HBoxContainer.new()
		size_row.add_child(_video_label("分辨率"))
		_video_size_option = OptionButton.new()
		for entry in VIDEO_SIZES:
			_video_size_option.add_item(String(entry[0]))
		_video_size_option.selected = 1
		size_row.add_child(_video_size_option)
		box.add_child(size_row)
		var fps_row := HBoxContainer.new()
		fps_row.add_child(_video_label("帧率"))
		_video_fps_option = OptionButton.new()
		for value in VIDEO_FPS:
			_video_fps_option.add_item("%d fps" % int(value))
		_video_fps_option.selected = 1
		fps_row.add_child(_video_fps_option)
		box.add_child(fps_row)
		_video_warning = Label.new()
		_video_warning.add_theme_font_size_override("font_size", 11)
		_video_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(_video_warning)
		var hint := Label.new()
		hint.text = "导出时整机静音，完成后按谱面 offset 封入音乐 + 打击音音轨；画面由真实回放判定驱动。"
		hint.add_theme_font_size_override("font_size", 11)
		box.add_child(hint)
		_video_options.add_child(box)
		_video_options.confirmed.connect(_open_video_dialog)
		_video_size_option.item_selected.connect(func(_i: int) -> void: _update_video_warning())
		_video_fps_option.item_selected.connect(func(_i: int) -> void: _update_video_warning())
		add_child(_video_options)
		_video_options.title = "导出设置"
		_video_options.ok_button_text = "选保存位置…"
	_update_video_warning()
	_video_options.popup_centered()


func _video_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	return label


func _selected_video_size() -> Vector2i:
	return VIDEO_SIZES[clampi(_video_size_option.selected, 0, VIDEO_SIZES.size() - 1)][1]


func _selected_video_fps() -> int:
	return int(VIDEO_FPS[clampi(_video_fps_option.selected, 0, VIDEO_FPS.size() - 1)])


func _update_video_warning() -> void:
	if _video_warning == null:
		return
	var chosen := _selected_video_size()
	var limit := 60
	for entry in VIDEO_READBACK_FPS:
		if int(entry[0]) == chosen.x and int(entry[1]) == chosen.y:
			limit = int(entry[2])
	if _selected_video_fps() > limit:
		_video_warning.text = "注意：%d×%d 的回读上限约 %d fps，%d fps 导出会比实时慢（帧数仍然准确）。" % [
			chosen.x, chosen.y, limit, _selected_video_fps()]
		_video_warning.add_theme_color_override("font_color", UITheme.CORAL)
	else:
		_video_warning.text = ""


func _open_video_dialog() -> void:
	if _video_dialog == null:
		_video_dialog = FileDialog.new()
		_video_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
		_video_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_video_dialog.filters = PackedStringArray(["*.mp4 ; MP4 视频"])
		_video_dialog.title = "导出回放视频"
		_video_dialog.file_selected.connect(_start_video_export)
		add_child(_video_dialog)
	_video_dialog.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
	_video_dialog.current_file = "replay.mp4"
	_video_dialog.popup_centered()


func _start_video_export(path: String) -> void:
	if chart == null:
		return
	if not path.to_lower().ends_with(".mp4"):
		path += ".mp4"
	if _video_export == null:
		_video_export = VideoExport.new()
		_video_export.finished.connect(_on_video_finished)
		_video_export.progress.connect(func(done: int, total: int) -> void:
			if _video_bar != null:
				_video_bar.value = 100.0 * float(done) / float(maxi(1, total))
		)
		add_child(_video_export)
	_video_export.encoder_pref = String(_app.video_encoder if _app != null else "auto")
	# 导出期间会解除帧率/垂直同步；结束后让编辑器按用户设置重设，而不是硬编码回 60。
	_video_export.restore_frame_cap = Callable(_app, "apply_frame_cap") if _app != null else Callable()
	_video_export.background_brightness = float(_app.background_brightness) / 100.0 if _app != null else 1.0
	_video_export.size = _selected_video_size()
	_video_export.fps = _selected_video_fps()
	# 自动演奏（AUTO）没有输入事件，仍然用同一套离线管线跑自动演奏。
	_video_export.auto_play = auto_play
	_video_export.mirror_mode = mirror_mode
	_video_export._chosen = {}
	_ensure_video_progress()
	_video_bar.value = 0.0
	_video_progress.popup_centered()
	var data := _current_replay()
	# 到谱面内容结束（音符/区域/事件/音频长度取大）再多 2s：
	# 只用 duration_beats 会把长尾歌曲和故事板收尾整段切掉，导出看起来「时长偏短」。
	var end_ms := maxf(1000.0, chart.timing.beat_to_chart_ms(chart.content_end_beat()) + 2000.0)
	# 本局从播放头起手时也从那里导出：从 0 重跑会把前面没玩到的段全判成 MISS，
	# 导出的准确率/连击就和实际游玩对不上了。
	var start_ms := VideoExport.start_ms_for(chart, data)
	# 传原谱 + 回放自带的镜像，让导出内部的 Playtest 自己翻一次；
	# 直接传镜像副本会被翻两次（镜像局的导出又变回原谱）。
	var source_chart: Chart = _source_chart if _source_chart != null else chart
	_video_export.export_chart(source_chart, start_ms, end_ms, path, data,
		_app.show_storyboard if _app != null else true)


func _ensure_video_progress() -> void:
	if _video_progress != null:
		return
	_video_progress = AcceptDialog.new()
	_video_progress.title = "导出视频"
	_video_progress.ok_button_text = "取消"
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(360, 0)
	_video_bar = ProgressBar.new()
	_video_bar.min_value = 0.0
	_video_bar.max_value = 100.0
	box.add_child(_video_bar)
	var hint := Label.new()
	hint.text = "导出时不播放声音；完成后会按谱面 offset 封入音轨。"
	hint.add_theme_font_size_override("font_size", 11)
	box.add_child(hint)
	_video_progress.add_child(box)
	_video_progress.canceled.connect(func() -> void:
		if _video_export != null:
			_video_export.cancel()
	)
	add_child(_video_progress)


func _on_video_finished(_path: String, message: String) -> void:
	if _video_progress != null:
		_video_progress.hide()
	_notify_result(message)


## 结算页已经在显示时写它底部的状态行；否则用 toast。
func _notify_result(message: String) -> void:
	_add_log(message)
	if _results != null and _results.visible:
		_results.set_status(message)
	else:
		_show_toast(message)




func _mirror_label() -> String:
	match mirror_mode:
		"lr":
			return "左右翻转"
		"rot180":
			return "旋转 180°"
	return "关闭"


## 回放文件里记录的镜像；没有/不认识就先用 hash 反推，再退回当前设置。
static func replay_mirror(data: Replay, fallback: String = "off", chart: Chart = null) -> String:
	if data == null:
		return fallback
	var saved := String(data.settings.get("mirror", ""))
	if saved in ["off", "lr", "rot180"]:
		return saved
	if chart != null:
		var inferred := Replay.infer_mirror(data, chart)
		if not inferred.is_empty():
			return inferred
	return fallback


func _retry() -> void:
	if chart == null:
		_exit()
		return
	# 从原谱重来：不能把镜像副本当源，否则重试会再翻一次。
	setup(_source_chart if _source_chart != null else chart, 0.0, chart_path)


func _exit() -> void:
	_setup_token += 1
	if _ready_layer != null:
		_ready_layer.visible = false
	_close_path_input_log()
	_fade_out_audio()
	_flush_offset()
	Input.set_use_accumulated_input(true)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	exit_requested.emit()


func _exit_tree() -> void:
	_setup_token += 1
	if _preview != null:
		_preview.set_suspended(true)
	if _audio != null:
		_audio.stop()
	if _hitch_log != null:
		_hitch_log.close()
		_hitch_log = null
	for job in _audio_load_jobs:
		job.wait_to_finish()
	_audio_load_jobs.clear()
	_music_decoder.stop()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE or what == NOTIFICATION_WM_CLOSE_REQUEST:
		_close_path_input_log()
		if _hitch_log != null:
			_hitch_log.close()
			_hitch_log = null
		Input.set_use_accumulated_input(true)
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		# 切出窗口时自动暂停，避免切走的几秒把谱面打空。
		# 回放按记录走，不因为失焦停下；离线导出由帧循环驱动，也不能停。
		if pauses_on_focus_loss(_running, _paused, _finished, offline_mode, replay_mode):
			_set_paused(true)
