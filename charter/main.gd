extends Control

const TOOL_ORDER := [
	["select", "选择 V"],
	["boundary", "边界 B"],
]

const AsyncChartLoad = preload("res://core/async_chart_load.gd")
const StoryboardEditorScript = preload("res://charter/storyboard_editor.gd")


class StoryboardImportJob:
	var task: int = -1
	var token: int = 0
	var chart: Chart = null
	var source: String = ""
	var target: String = ""
	var result: Dictionary = {}

var _app: Node = null
var _preview: Preview3D
var _preview_box: VBoxContainer
var _main_row: Control
var _ring_workspace: Control
var _view_menu: MenuButton
var _preview_panel: PanelContainer
var _inspector_grip: Control
var _inspector_dragging := false
var _inspector_drag_start_x := 0.0
var _inspector_drag_width := 310.0
var _preview_grip: Control
var _preview_reopen: Button
var _preview_gear: MenuButton
var _preview_dragging: bool = false
var _preview_drag_start_x: float = 0.0
var _preview_drag_width: float = 340.0
var _preview_manual_open: bool = false
var _audio_popup: PopupPanel = null
## 静止降帧：前台静置 3 秒压到 60fps，后台 1.5 秒压到 30fps，
## 避免窗口以 120fps 重画同一张静止画面（GPU 空转的主量级）。
var _last_activity_ms: int = 0
## 当前生效的空闲限帧（-1 = 不干预，跟随用户设置）。
var _idle_cap_fps: int = -1
var _playtest_validation_pending: bool = false
var _settings_dialog: AcceptDialog = null
## 设置 → 音频里的「开头音效」文件名（设置窗口只建一次，选完要手动刷新）。
var _sfx_head_label: Label = null
## 设置 → 音频里的「Path 启动音」文件名（同上）。
var _sfx_slide_label: Label = null
var _quality_widgets: Dictionary = {}
var _hud_widgets: Dictionary = {}

## 画质菜单：每项一行子菜单，行标题带当前值，子项打勾。只影响渲染，不碰判定。
const QUALITY_OPTIONS := [
	{"key": "preset", "label": "预设", "choices": [["极高（4× 抗锯齿）", 80], ["高（2× 抗锯齿）", 81], ["中", 82], ["低", 83], ["自动（按实测帧时间）", 84]]},
	{"key": "frame_cap", "label": "帧率上限", "choices": [["60", 90], ["120", 91], ["144", 92], ["240", 93], ["垂直同步", 94], ["不限", 95]]},
	{"key": "aa_2d_level", "label": "2D 抗锯齿", "choices": [["关", 60], ["MSAA 2×", 61], ["MSAA 4×", 62], ["MSAA 8×", 84]]},
	{"key": "msaa_3d_level", "label": "3D 抗锯齿", "choices": [["关", 150], ["MSAA 2×", 151], ["MSAA 4×", 152], ["MSAA 8×", 153], ["FXAA（便宜）", 154], ["TAA（平滑，可能拖影）", 155], ["MSAA 2× + FXAA", 156], ["MSAA 4× + FXAA", 157]]},
	{"key": "use_3d_ring", "label": "3D 环", "choices": [["开", 158], ["关", 159]]},
	{"key": "note_detail_fine", "label": "音符精细度", "choices": [["全画质", 63], ["省电", 64]]},
	{"key": "note_glow", "label": "音符光晕", "choices": [["开", 65], ["关", 66]]},
	{"key": "perfect_fx", "label": "PERFECT 特效", "choices": [["开", 73], ["关", 74]]},
	{"key": "track_glow", "label": "轨道光效", "choices": [["开", 182], ["关", 183]]},
	{"key": "path_style", "label": "Path 画法", "choices": [["履带（粗，默认）", 180], ["丝带（半透明）", 181]]},
	{"key": "cursor_trail", "label": "光标拖尾", "choices": [["长", 67], ["短", 68], ["关", 69]]},
	{"key": "fx_budget", "label": "命中特效", "choices": [["完整", 70], ["精简", 71], ["关", 72]]},
	{"key": "ring_3d_scale", "label": "3D 环分辨率", "choices": [["高 0.85", 163], ["中 0.65", 164], ["低 0.5", 165]]},
	{"key": "bar_lines", "label": "小节线", "choices": [["开", 78], ["关", 79]]},
	{"key": "background_brightness", "label": "背景明暗", "choices": [["关", 96], ["25%", 97], ["50%", 98], ["75%", 99], ["100%（默认）", 100]]},
	{"key": "show_storyboard", "label": "故事板", "choices": [["开", 166], ["关", 167]]},
	{"key": "show_storyboard_background", "label": "故事板背景层", "choices": [["开", 168], ["关", 169]]},
	{"key": "renderer_backend", "label": "渲染后端（重启生效）", "choices": [["自动", 176], ["Vulkan", 177], ["OpenGL 兼容", 178]]},
	{"key": "video_encoder", "label": "视频导出编码器", "choices": [["自动（优先硬件）", 170], ["NVENC", 171], ["QSV", 172], ["VideoToolbox", 173], ["VAAPI（Linux）", 174], ["libx264（软件）", 175]]},
]

## 界面（HUD）选项：和 视图 → 画质 同样的菜单结构，只影响显示。
const HUD_OPTIONS := [
	{"key": "hud_scale", "label": "HUD 缩放", "choices": [["80%", 120], ["100%", 121], ["120%", 122]]},
	{"key": "hud_combo_mode", "label": "连击", "choices": [["屏幕中心", 123], ["右侧", 124], ["关", 125]]},
	{"key": "hud_judge_position", "label": "判定字位置", "choices": [["跟音符", 128], ["环内", 129], ["环外", 130], ["屏幕中心", 146], ["关", 147]]},
	{"key": "hud_judge_filter", "label": "判定字显示", "choices": [["全部", 210], ["CRITICAL 以下", 215], ["PERFECT 以下", 211], ["GREAT 以下", 212], ["GOOD 以下", 213], ["仅 MISS", 214]]},
	{"key": "hud_opacity", "label": "HUD 透明度", "choices": [["100%", 133], ["85%", 134], ["70%", 135]]},
	{"key": "hud_show_title", "label": "左上：曲名", "choices": [["显示", 136], ["隐藏", 137]]},
	{"key": "hud_show_difficulty", "label": "左上：难度", "choices": [["显示", 138], ["隐藏", 139]]},
	{"key": "hud_show_percent", "label": "左上：进度%", "choices": [["显示", 140], ["隐藏", 141]]},
	{"key": "hud_show_time", "label": "左上：用时", "choices": [["显示", 142], ["隐藏", 143]]},
	{"key": "hud_show_watermark", "label": "左上：试玩水印", "choices": [["显示", 144], ["隐藏", 145]]},
	{"key": "accuracy_mode", "label": "准度显示", "choices": [["静态", 220], ["累加", 221], ["递减", 222]]},
]
var _canvas: ChartCanvas
var _event_track: EventTrack
var _inspector: Inspector
var _palette: NotePalette
var _validation_label: Label
var _play_button: Button
var _time_label: Label
var _progress: SeekBar
var _beat_label: Label
var _bpm_label: Label
var _save_label: Label
var _status_u: Label
var _status_beat: Label
var _status_snap: Label
var _status_sel: Label
var _status_shape: Label
var _status_error: Label
var _toast_label: Label
var _toast_timer: Timer
var _group_hint_popup: PopupPanel = null
var _group_hint_label: Label = null
var _last_transport_msec: int = 0

var _tool_buttons: Dictionary = {}
var _tool_group: ButtonGroup
var _beat_subdiv_edit: LineEdit
var _beat_subdiv_error: Label
var _vertical_lines_edit: LineEdit
var _vertical_lines_error: Label
var _stretch_edit: LineEdit
var _stretch_slider: HSlider
var _stretch_error: Label
var _stretch_syncing: bool = false
var _audio: AudioStreamPlayer
var _audio_path: String = ""
var _audio_token: int = 0
var _audio_loading := false
var _playing: bool = false
## 正在拖底部进度条。
var _seeking: bool = false
## 上一次重建音频的时刻：拖动时按这个节流，避免每个鼠标事件都重启播放器。
var _last_audio_rebase_msec: int = 0
## 拖动时节流掉的 seek；松手时补一次，避免音频停在旧位置。
var _audio_seek_pending := false
## 试玩倍速：只传给 Playtest，编辑器试听固定 1×。
var _rate: float = 1.0
var _metronome: bool = true
var _sfx: HitSfx
var _sfx_enabled: bool = true
var _sfx_events: Array[Dictionary] = []
var _sfx_event_index: int = 0
var _sfx_last_beat: float = -INF
var _play_start_usec: int = 0
var _play_start_chart_ms: float = 0.0
## 编辑器播放头也走 AudioClock：和试玩同一套起播锚定 / 延迟冻结 / 大误差重锚。
var _play_clock := AudioClock.new()
var _last_beat_int: int = -1

var _open_dialog: FileDialog
var _save_dialog: FileDialog
var _import_dialog: FileDialog
var _import_diff: OptionButton = null
var _import_diff_label: Label = null
var _tabs: TabBar = null
var _tab_close_index: int = -1
var _tab_close_dialog: ConfirmationDialog = null
var _reopen_dialog: ConfirmationDialog = null
var _pending_open_path: String = ""
var _pending_open_tab: int = -1
var _syncing_tabs: bool = false
var _snap_option: OptionButton
var _rail_snap_check: CheckBox
var _lbp_dialog: FileDialog
var _report_dialog: AcceptDialog
var _difficulty_edit: ConfirmationDialog = null
var _difficulty_name_edit: LineEdit = null
var _difficulty_stars_spin: SpinBox = null
var _difficulty_confirm: ConfirmationDialog = null
var _difficulty_delete_index: int = -1
var _add_difficulty_dialog: ConfirmationDialog = null
var _add_difficulty_picker: DifficultyPicker = null
var _add_difficulty_clone := true
var _import_dir_dialog: FileDialog
var _audio_dialog: FileDialog
## `_song_dialog` / `_chart_browser` / `_osu_browser` / `_new_dialog` / `_playtest` 的脚本
## 只在第一次用到时 load；写了类型标注，开机就会顺带编译它们，所以刻意留成无类型。
var _song_dialog
var _chart_browser
var _sb_dialog: FileDialog = null
## 故事板编辑器（新建/编辑 .osb）。脚本只在第一次打开时 load，别在开机时编译。
var _sb_editor: Control = null
## 故事板编辑器全屏时预览被挂起：编辑事件只标脏，关闭时统一重建一次。
var _sb_preview_suspended := false
var _sb_preview_dirty := false
var _sb_edit_applied_frame := -1
## 导入 .osb 的解析/复制任务：token 让被顶掉的旧任务结果自动作废。
var _sb_import_token := 0
var _sb_import_jobs: Array = []
## 试玩/回放全屏期间预览必须保持挂起，不能被窗口缩放/预览折叠误恢复。
var _playtest_active := false
## 上一次交给预览的谱面引用：chart_changed 只在换谱时清故事板，不因编辑误清。
var _preview_chart_ref: Chart = null
## 独立的“在线 osu! 谱面”窗口（卡片式，只列 osu!std）。
var _osu_browser
## 设置里「转码缓存」体积显示。
var _cache_label: Label = null
var _import_progress: AcceptDialog = null
## 单谱异步解析：遮罩 + 进度，避免打开大谱时卡住主线程。
var _load_task: RefCounted = null
var _load_overlay: Control = null
var _load_label: Label = null
var _load_bar: ProgressBar = null
## 解析通常 20–40ms：超过这个时间才弹遮罩，避免闪一下。
var _load_show_at_msec: int = 0
var _import_progress_label: Label = null
var _import_progress_bar: ProgressBar = null
var _new_dialog
var _playtest
## 试玩前的设置窗口：倍速 / 音符速度 / 星速 / 星显。
var _playtest_dialog: AcceptDialog = null
var _playtest_rate: SpinBox = null
var _playtest_flow: SpinBox = null
var _playtest_cursor: SpinBox = null
var _playtest_offset: SpinBox = null
var _playtest_latency: SpinBox = null
## 设置 → 音频：输出设备下拉和实测延迟读数（设置窗口只建一次，打开时刷新）。
var _audio_device_option: OptionButton = null
var _audio_backend_option: OptionButton = null
var _audio_buffer_option: OptionButton = null
var _audio_buffer_hint: Label = null
var _audio_latency_label: Label = null
var _playtest_mirror: OptionButton = null
var _playtest_dynamic: CheckBox = null
var _playtest_auto: CheckBox = null
var _playtest_mouse: CheckBox = null
var _playtest_perfect_fx: CheckBox = null
var _playtest_timing_detail: CheckBox = null
var _playtest_track_particles: CheckBox = null
var _playtest_bias: Label = null
## 试玩设置底部的「从头开始玩」按钮（试玩中隐藏）。
var _playtest_start_button: Button = null
var _calibration_dialog: CalibrationDialog = null
## 校准窗口关掉后要回到哪里："" / "settings" / "playtest"。
var _calibration_return := ""
var _playtest_from_start: bool = false
## 制谱界面保留的音符速度输入框（试玩设置改完要同步回来）。
var _editor_flow_spin: SpinBox = null
## 制谱界面保留的「星显」输入框，和试玩设置共用同一个值。
var _cursor_u: float = 0.0
var _issues: Array = []
var _error_count: int = 0
var _warning_count: int = 0
var _validation_target: String = ""
var _validation_popup_layer: Control = null
var _validation_popups: Array[Dictionary] = []
var _validation_popup_key: String = ""
## 校验提示是画布上的浮层，不是对话框：宽度按画布比例收，最多 260，
## 否则窄窗口下会盖掉半张谱。同时最多叠两条，旧消息自动让位。
const VALIDATION_POPUP_WIDTH := 260.0
const VALIDATION_POPUP_GAP := 6.0
const VALIDATION_POPUP_LIFETIME := 4.0
const VALIDATION_POPUP_MAX_COUNT := 2
## 编辑器播放：提前 1 秒把未来事件交给原生层；单帧上限防止超密谱卡住主线程。
const SFX_PREROLL_MS := 1000.0
const SFX_PREROLL_MAX := 600
## seek 后 reset_at 要等一个 mix block 才生效；这两帧先走即时，别把刚排的事件清掉。
var _sfx_seek_grace: int = 0
## 所有音量滑条（编辑器音频弹窗 + 设置 + 试玩设置），打开面板时统一同步。
var _volume_sliders: Array = []

## 自动更新：启动静默检查 + 手动检查共用同一个 Updater 实例。
var _updater: Updater
var _update_dialog: AcceptDialog
var _update_notes: RichTextLabel
var _update_status_label: Label
var _update_progress: ProgressBar
var _update_action: Button
var _pending_update: Dictionary = {}
var _update_checking := false


func _ready() -> void:
	if OS.is_debug_build():
		print("[hw] gpu=%s vendor=%s api=%s" % [
			RenderingServer.get_video_adapter_name(),
			RenderingServer.get_video_adapter_vendor(),
			RenderingServer.get_video_adapter_api_version(),
		])
	_app = get_node_or_null("/root/App")
	# 标题要在主窗口进树之后再改：autoload 的 _ready 会被 project.godot 的
	# config/name 覆盖回去。
	# 改 Window.title 而不是 DisplayServer：根窗口的属性还是 project.godot 的
	# config/name，之后任何一次标题刷新都会把 DisplayServer 的改动盖回去。
	if _app != null and DisplayServer.get_name() != "headless":
		get_window().title = "Tamaki₃ 制谱器 %s" % _app.APP_VERSION
	# 保存的渲染后端和当前进程不一致时，先重启到目标后端再建界面。
	if _apply_saved_renderer():
		return
	# 启动就算「刚活动过」，否则开局直接进 10fps 静止档。
	_last_activity_ms = Time.get_ticks_msec()
	theme = UITheme.build()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_setup_audio_buses()
	_build_ui()
	resized.connect(_on_editor_resized)
	get_window().size_changed.connect(_on_editor_resized)
	# 窗口比屏幕可用区域还大时先收回去，否则底边/右边会被裁掉。
	var usable := DisplayServer.screen_get_usable_rect()
	if usable.size.x > 0 and usable.size.y > 0:
		var current := DisplayServer.window_get_size()
		if current.x > usable.size.x or current.y > usable.size.y:
			DisplayServer.window_set_size(Vector2i(
				mini(current.x, usable.size.x), mini(current.y, usable.size.y)))
	get_window().min_size = Vector2i(900, 600)
	# 桌面拖拽：把支持的文件直接拖进窗口就能打开/导入。
	get_window().files_dropped.connect(_on_files_dropped)
	call_deferred("_on_editor_resized")
	_build_audio()
	_sfx = HitSfx.new()
	_sfx.name = "EditorHitSfx"
	add_child(_sfx)
	_sfx.set_native_enabled(DisplayServer.get_name() != "headless" and not ("--no-native-hitmix" in OS.get_cmdline_user_args()))
	_sfx.set_muted(_app != null and bool(_app.mute_hit_sfx))
	_sfx.set_custom_head(String(_app.hit_sfx_custom_head) if _app != null else "")
	_sfx.set_custom_slide(String(_app.path_sfx_custom) if _app != null else "")
	_build_dialogs()
	_setup_updater()
	call_deferred("_check_gpu_crash_loop")
	call_deferred("_maybe_check_updates")
	if _app != null:
		_app.chart_changed.connect(_on_chart_changed)
		_app.chart_replaced.connect(_on_chart_replaced)
		_app.chart_live_changed.connect(_on_chart_live_changed)
		_app.ring_changed.connect(_on_ring_changed)
		_app.playhead_changed.connect(_on_playhead_changed)
		_app.seek_requested.connect(_on_seek_requested)
		_app.selection_changed.connect(_update_status)
		_app.tool_changed.connect(_on_tool_changed)
		_app.status_changed.connect(_update_status)
		_app.save_state_changed.connect(_update_status)
		_app.notice.connect(_show_toast)
		_app.appearance_changed.connect(_sync_appearance)
		_app.preview_sfx.connect(func() -> void:
			if _sfx != null:
				_sfx.play("don")
		)
		_app.validation_changed.connect(_update_validation)
		_app._emit_validation()
		_app.snap_changed.connect(_on_snap_changed)
		_app.stretch_changed.connect(_on_stretch_value_changed)
		_app.audio_import_requested.connect(_on_audio_import_requested)
		_app.audio_detect_requested.connect(_on_audio_detect_requested)
		_app.audio_device_changed.connect(_on_audio_device_changed)
		_app.import_set_changed.connect(_refresh_import_difficulty)
		_app.tabs_changed.connect(_refresh_tabs)
		_app.chart_changed.emit()
	_sync_from_app()
	if _app != null:
		_apply_visual_options()
		_app.ensure_tab()
		_refresh_tabs()
	for intro_control in [_canvas, _inspector, _palette, _preview]:
		intro_control.modulate.a = 0.0
		var tw := create_tween()
		tw.tween_property(intro_control, "modulate:a", 1.0, 0.45).set_delay(0.05)
	set_process(true)
	if "--bench" in OS.get_cmdline_user_args():
		call_deferred("_run_bench")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--replay="):
			call_deferred("_open_replay_file", arg.get_slice("=", 1))


## ── 渲染后端与 GPU 崩溃回退（仿 Estella 的 RendererFallback）──────────────
## 记录跨进程的启动状态：上一进程没走到 _exit_tree（崩溃/掉驱动）且存活不足 20 秒，
## 就累计一次；连续两次就在下次启动时提示改用 OpenGL 兼容模式。
const GPU_STATE_PATH := "user://gpu_state.json"
const GPU_SHORT_RUN_SEC := 20


func _renderer_driver() -> String:
	var args := OS.get_cmdline_args()
	for i in args.size() - 1:
		if args[i] == "--rendering-driver":
			return args[i + 1]
	return ""


## 保存的后端和当前进程不一致时重启一次；由 --renderer-applied 防止循环。
func _apply_saved_renderer() -> bool:
	var applied := "--renderer-applied" in OS.get_cmdline_args()
	if applied or _app == null:
		return false
	var want := String(_app.renderer_mode)
	var want_driver := ""
	if want == "opengl3":
		want_driver = "opengl3"
	elif want == "vulkan":
		want_driver = "vulkan"
	if want_driver.is_empty() or want_driver == _renderer_driver():
		return false
	return _relaunch_with_driver(want_driver)


func _relaunch_with_driver(driver: String) -> bool:
	if driver.is_empty():
		return false
	var args: Array[String] = ["--rendering-driver", driver, "--renderer-applied", "--"]
	args.append_array(OS.get_cmdline_user_args())
	var pid := OS.create_process(OS.get_executable_path(), args)
	if pid <= 0:
		push_warning("重启失败：无法启动新进程")
		return false
	get_tree().quit()
	return true


func _check_gpu_crash_loop() -> void:
	var state := {}
	if FileAccess.file_exists(GPU_STATE_PATH):
		var f := FileAccess.open(GPU_STATE_PATH, FileAccess.READ)
		if f != null:
			var parsed: Variant = JSON.parse_string(f.get_as_text())
			f.close()
			if parsed is Dictionary:
				state = parsed
	var now := int(Time.get_unix_time_from_system())
	var short_runs := int(state.get("short_runs", 0))
	if bool(state.get("running", false)):
		var started := int(state.get("started_at", 0))
		short_runs = short_runs + 1 if now - started < GPU_SHORT_RUN_SEC else 0
	_write_gpu_state({"running": true, "started_at": now, "short_runs": short_runs})
	if short_runs < 2 or _renderer_driver() == "opengl3":
		return
	_show_gpu_fallback_dialog(short_runs)


func _write_gpu_state(state: Dictionary) -> void:
	var f := FileAccess.open(GPU_STATE_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(state))
	f.close()


func _show_gpu_fallback_dialog(short_runs: int) -> void:
	var dlg := ConfirmationDialog.new()
	dlg.title = "显卡兼容提示"
	dlg.dialog_text = "上次启动在 %d 秒内退出了 %d 次，可能是显卡驱动或渲染后端不稳定。\n\n要改用 OpenGL 兼容模式重启吗？" % [GPU_SHORT_RUN_SEC, short_runs]
	dlg.ok_button_text = "改用 OpenGL 并重启"
	dlg.cancel_button_text = "继续使用当前设置"
	dlg.confirmed.connect(func() -> void:
		_app.renderer_mode = "opengl3"
		_app.save_settings()
		_relaunch_with_driver("opengl3"))
	dlg.canceled.connect(func() -> void: _write_gpu_state({"running": true, "started_at": int(Time.get_unix_time_from_system()), "short_runs": 0}))
	add_child(dlg)
	dlg.popup_centered()


func _offer_renderer_restart(driver: String) -> void:
	var dlg := ConfirmationDialog.new()
	dlg.title = "渲染后端"
	dlg.dialog_text = "切换渲染后端需要重启制谱器。现在重启吗？"
	dlg.ok_button_text = "立即重启"
	dlg.cancel_button_text = "稍后"
	dlg.confirmed.connect(func() -> void: _relaunch_with_driver(driver))
	add_child(dlg)
	dlg.popup_centered()


## 正常退出：清掉“正在运行”标记和崩溃计数。
func _exit_tree() -> void:
	for job in _sb_import_jobs:
		var import_job := job as StoryboardImportJob
		if import_job.task >= 0:
			WorkerThreadPool.wait_for_task_completion(import_job.task)
			import_job.task = -1
	_sb_import_jobs.clear()
	_write_gpu_state({"running": false, "started_at": 0, "short_runs": 0})


## 无人值守性能基准：载入 Apollo 谱，从扫圈段自动打 25 秒后退出。
## --bench-osz=路径 可改用导入的 .osz 复现问题，--bench-from=拍 指定起始拍。
func _run_bench() -> void:
	var start_beat := 0.0 if "--bench-start0" in OS.get_cmdline_user_args() else 312.0
	var osz := ""
	var plain := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--bench-osz="):
			osz = arg.get_slice("=", 1)
		elif arg.begins_with("--bench-chart="):
			plain = arg.get_slice("=", 1)
		elif arg.begins_with("--bench-from="):
			start_beat = float(arg.get_slice("=", 1))
	if not plain.is_empty():
		var plain_chart: Chart = ChartIO.load_chart(plain)
		if plain_chart == null:
			print("[bench] chart load failed: ", plain)
			get_tree().quit()
			return
		_app.set_chart(plain_chart, plain, false)
	elif osz.is_empty():
		var chart: Chart = ChartIO.load_chart("user://autosave.json")
		if chart != null:
			_app.set_chart(chart, "user://autosave.json", false)
	else:
		var imported := OsuIO.import_osz(osz, 0)
		if imported.is_empty():
			print("[bench] osz import failed: ", OsuIO.last_error)
			get_tree().quit()
			return
		_app.set_chart(imported["chart"], "", false)
	_app.playhead_beat = start_beat
	await _start_playtest(false)
	if _playtest == null:
		print("[bench] playtest failed to start")
		get_tree().quit()
		return
	if "--bench-unlimited" in OS.get_cmdline_user_args():
		# 基准量的是真实开销，不被垂直同步的 120/240Hz 挡住。
		Engine.max_fps = 0
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var first: Note = _playtest._ordered_notes[0]
	print("[bench] start playhead=%.1f playtest_beat=%.1f first_id=%d first_beat=%.1f" % [_app.playhead_beat, _playtest.start_beat, first.id, first.beat])
	if "--bench-shot" in OS.get_cmdline_user_args():
		# --bench-shot-at=秒 按墙钟截图；--bench-shot-beat=拍 等谱面播放到该拍再截（更准）。
		var shot_at := 3.0
		var shot_beat := NAN
		for arg in OS.get_cmdline_user_args():
			if arg.begins_with("--bench-shot-at="):
				shot_at = float(arg.get_slice("=", 1))
			elif arg.begins_with("--bench-shot-beat="):
				shot_beat = float(arg.get_slice("=", 1))
		if is_nan(shot_beat):
			await get_tree().create_timer(shot_at).timeout
		else:
			var target_ms: float = _playtest.chart.beat_to_ms(shot_beat)
			while is_instance_valid(_playtest) and _playtest._chart_ms() < target_ms:
				await get_tree().process_frame
			print("[bench] shot beat=%.2f" % _playtest._chart_ms())
		var shot := get_viewport().get_texture().get_image()
		if shot != null:
			shot.save_png("/tmp/bench_shot.png")
			print("[bench] screenshot saved")
		await get_tree().create_timer(17.0).timeout
	else:
		await get_tree().create_timer(95.0 if "--bench-start0" in OS.get_cmdline_user_args() else 20.0).timeout
	print("[bench] stop")
	get_tree().quit()


## 预览齿轮：HUD / 调试 / 收起。
func _on_preview_menu(id: int) -> void:
	if _app == null or _preview == null:
		return
	match id:
		0:
			_app.set_hud_visible(not _app.hud_visible)
			_preview.show_hud = _app.hud_visible
		1:
			_app.debug_overlay = not _app.debug_overlay
			_preview.show_debug = _app.debug_overlay
		2:
			_set_preview_collapsed(true, true)
			return
	_update_status()


## 预览的唯一挂起入口：折叠、故事板全屏编辑、试玩/回放三者任一成立就停。
## 以前各处直接 set_suspended(false)，窗口缩放会在试玩/故事板编辑器背后把预览重新打开。
func _preview_should_suspend() -> bool:
	if _sb_preview_suspended or _playtest_active:
		return true
	return _app != null and bool(_app.preview_collapsed)


func _update_preview_suspended() -> void:
	if _preview == null:
		return
	_preview.set_suspended(_preview_should_suspend())


func _set_preview_collapsed(value: bool, manual: bool) -> void:
	if _app == null or _preview_panel == null:
		return
	if manual:
		_preview_manual_open = not value
	var changed: bool = value != _app.preview_collapsed
	_app.preview_collapsed = value
	_preview_panel.visible = not value
	_preview_grip.visible = not value
	_preview_reopen.visible = value
	_update_preview_suspended()
	if not value:
		_flush_storyboard_preview()
	if changed:
		_app.save_settings()


## 检查器在画布右边：往右拖 = 检查器变窄，往左拖 = 变宽。
func _on_inspector_grip_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and event.double_click:
			_set_inspector_width(310.0)
			return
		if event.pressed:
			_inspector_dragging = true
			_inspector_drag_start_x = event.global_position.x
			_inspector_drag_width = _inspector_wrap_width()
		else:
			_inspector_dragging = false
			if _app != null:
				_app.inspector_width = _inspector_wrap_width()
				_app.save_settings()
	elif event is InputEventMouseMotion and _inspector_dragging:
		_set_inspector_width(_inspector_drag_width - (event.global_position.x - _inspector_drag_start_x))


func _inspector_wrap_width() -> float:
	var wrap := _main_row.get_node_or_null("InspectorWrap") as Control
	if wrap == null:
		# 没命名时退回第一层里带 inspector 子节点的那个 VBox。
		for child in _main_row.get_children():
			if child is VBoxContainer and child.get_node_or_null("Inspector") != null:
				return child.custom_minimum_size.x
		return 310.0
	return wrap.custom_minimum_size.x


func _set_inspector_width(width: float) -> void:
	var wrap := _main_row.get_node_or_null("InspectorWrap") as Control if _main_row != null else null
	if wrap == null:
		return
	var clamped := clampf(width, 260.0, 720.0)
	wrap.custom_minimum_size.x = clamped
	if _app != null:
		_app.inspector_width = clamped


func _on_preview_grip_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_preview_dragging = true
			_preview_drag_start_x = event.global_position.x
			_preview_drag_width = _preview_panel.custom_minimum_size.x
		else:
			_preview_dragging = false
			if _app != null:
				_app.preview_width = _preview_panel.custom_minimum_size.x
				_app.save_settings()
	elif event is InputEventMouseMotion and _preview_dragging:
		var dx: float = event.global_position.x - _preview_drag_start_x
		var width := clampf(_preview_drag_width - dx, 280.0, 720.0)
		_preview_panel.custom_minimum_size.x = width
		if _app != null:
			_app.preview_width = width


## 窄窗口自动收起预览；用户手动开/关过之后不再抢。
func _on_editor_resized() -> void:
	if _app == null or _preview_panel == null or _preview_manual_open:
		return
	# 拉伸模式下 Control 的虚拟宽度固定 1600，得看真实窗口宽度。
	var width := float(DisplayServer.window_get_size().x)
	if width < 1180.0 and not _app.preview_collapsed:
		_set_preview_collapsed(true, false)
	elif width >= 1180.0 and _app.preview_collapsed:
		_set_preview_collapsed(false, false)
	_apply_panel_budget()


## 横向预算：窗口变窄时先收预览/检查器，别让整行超过窗口宽度把右侧裁掉。
## 拖拽保存的宽度仍然记为「偏好值」，窗口变宽后自动恢复。
func _apply_panel_budget() -> void:
	if _app == null or _preview_panel == null or _main_row == null:
		return
	var width := float(DisplayServer.window_get_size().x)
	# 12px 给两条拖拽把手，320px 是画布不能低于的最小宽度。
	var budget := maxf(360.0, width - 320.0 - 12.0)
	var preview := clampf(float(_app.preview_width), 240.0, 720.0)
	var inspector := clampf(float(_app.inspector_width), 240.0, 720.0)
	_preview_panel.custom_minimum_size.x = minf(preview, maxf(220.0, budget * 0.46))
	var wrap := _main_row.get_node_or_null("InspectorWrap") as Control
	if wrap != null:
		wrap.custom_minimum_size.x = minf(inspector, maxf(220.0, budget * 0.42))


func _build_ui() -> void:
	var root := VBoxContainer.new()
	root.name = "Root"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 0)
	add_child(root)

	var top := PanelContainer.new()
	top.name = "TopBar"
	top.custom_minimum_size = Vector2(0, 116)
	root.add_child(top)
	var top_box := VBoxContainer.new()
	top_box.add_theme_constant_override("separation", 2)
	top.add_child(top_box)

	var brand_row := HBoxContainer.new()
	brand_row.add_theme_constant_override("separation", 12)
	top_box.add_child(brand_row)
	_tabs = TabBar.new()
	_tabs.name = "Tabs"
	_tabs.clip_tabs = false
	_tabs.custom_minimum_size = Vector2(0, 30)
	_tabs.tab_close_display_policy = TabBar.CLOSE_BUTTON_SHOW_ALWAYS
	_tabs.tab_changed.connect(_on_tab_changed)
	_tabs.tab_close_pressed.connect(_on_tab_close)
	top_box.add_child(_tabs)
	var brand := Label.new()
	brand.text = "TAMAKI₃"
	brand.add_theme_font_override("font", UITheme.bold_font())
	brand.add_theme_font_size_override("font_size", 20)
	brand.add_theme_color_override("font_color", UITheme.INK)
	brand_row.add_child(brand)
	var subtitle := Label.new()
	subtitle.text = "制谱器 / CHART EDITOR"
	subtitle.add_theme_font_override("font", UITheme.mono_font())
	subtitle.add_theme_font_size_override("font_size", 10)
	subtitle.add_theme_color_override("font_color", UITheme.MUTED)
	brand_row.add_child(subtitle)
	# 转谱窗口：难度选择器放在左边，窗口窄的时候也不会被右侧菜单挤掉。
	_import_diff_label = Label.new()
	_import_diff_label.text = "难度"
	UITheme.style_mono(_import_diff_label, 11, UITheme.MUTED)
	_import_diff_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_import_diff_label.visible = false
	brand_row.add_child(_import_diff_label)
	_import_diff = OptionButton.new()
	_import_diff.custom_minimum_size = Vector2(280, 26)
	_import_diff.add_theme_font_size_override("font_size", 12)
	_import_diff.tooltip_text = "转谱窗口：切换要编辑/试玩的难度"
	_import_diff.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_import_diff.visible = false
	_import_diff.item_selected.connect(_on_import_difficulty_selected)
	brand_row.add_child(_import_diff)
	# 菜单和试玩按钮统一排到右上角：这里先放一个弹性占位，把它们顶过去。
	var brand_spacer := Control.new()
	brand_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	brand_row.add_child(brand_spacer)
	# 菜单 id 全局唯一（_on_menu 的 match 先匹配先得，重复 id 会让后面的分支永远收不到）：
	# 文件 0–9 / 15–19、编辑 10–14、视图 20–25、插入 30–38、事件 40–41、试玩 50–51。
	brand_row.add_child(_menu("文件", [
		["新建", 0], ["打开", 1], ["保存", 2], ["另存为", 3], ["-", 0],
		["导入", [["歌曲 / 识别 BPM…", 9], ["导入视频…", 19], ["谱面 (.osz/.zip/.txt)", 6], ["舞萌文件夹", 8], ["在线舞萌谱面…", 15], ["故事板 (.osb)…", 28], ["在线 osu! 谱面…", 18], ["回放 (.replay)…", 57]]],
		["导出", [["导出 .tmc", 7]]],
		["难度", [
			["新建空白难度", 58], ["复制当前难度", 16], ["-", 0],
			["重命名…", 59], ["星数…", 60], ["-", 0],
			["上移", 62], ["下移", 63], ["-", 0],
			["删除当前难度", 61],
		]],
		["-", 0], ["恢复自动保存", 4], ["-", 0], ["检查更新…", 65], ["退出", 5],
	]))
	brand_row.add_child(_menu("编辑", [
		["撤销", 10], ["重做", 11], ["-", 0], ["删除", 12], ["取消选择", 13], ["全选可见", 14],
		["-", 0], ["设置…", 26],
	]))
	_view_menu = _menu("视图", [
		["显示/隐藏 HUD", 20], ["调试叠层", 21], ["从上往下写入", 25], ["-", 0],
		["环编辑…", 39], ["时间 / BPM (F6)", 24], ["-", 0], ["故事板", 27],
	])
	brand_row.add_child(_view_menu)
	brand_row.add_child(_menu("插入", [
		["Tap", 30], ["Hold", 31], ["Path", 32], ["Seek", 33], ["Anchor", 34], ["Bell", 35], ["Limit", 36],
		["-", 0], ["故事板编辑器…", 29],
	]))
	# 试玩只保留一个黄色按钮；F5 / Shift+F5 快捷键照旧生效。
	var playtest_button := Button.new()
	playtest_button.text = "试玩 F5"
	playtest_button.add_theme_color_override("font_color", UITheme.BG)
	playtest_button.add_theme_color_override("font_hover_color", UITheme.BG)
	playtest_button.add_theme_color_override("font_pressed_color", UITheme.BG)
	playtest_button.add_theme_stylebox_override("normal", UITheme._box(UITheme.ACCENT, UITheme.ACCENT, 3, 12, 5))
	playtest_button.add_theme_stylebox_override("hover", UITheme._box(UITheme.ACCENT, Color.WHITE, 3, 12, 5))
	playtest_button.add_theme_stylebox_override("pressed", UITheme._box(UITheme.ACCENT_DARK, UITheme.ACCENT_DARK, 3, 12, 5))
	playtest_button.tooltip_text = "打开试玩设置：可选「继续游玩」（从播放头）或「从头开始玩」；F5 从播放头，Shift+F5 从头"
	playtest_button.pressed.connect(func() -> void: _open_playtest_setup(false))
	brand_row.add_child(playtest_button)

	var tool_row := HBoxContainer.new()
	tool_row.add_theme_constant_override("separation", 4)
	# 1024 窗口下工具行会超出；给一条横向滚动，而不是把字段挤没。
	var tool_scroll := ScrollContainer.new()
	tool_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	tool_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tool_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_box.add_child(tool_scroll)
	tool_scroll.add_child(tool_row)
	_tool_group = ButtonGroup.new()
	for spec in TOOL_ORDER:
		var button := Button.new()
		button.text = spec[1]
		button.toggle_mode = true
		button.button_group = _tool_group
		button.add_theme_font_size_override("font_size", 12)
		button.pressed.connect(_set_tool.bind(spec[0]))
		tool_row.add_child(button)
		_tool_buttons[spec[0]] = button

	var beat_divider := VSeparator.new()
	tool_row.add_child(beat_divider)
	var grid_label := Label.new()
	grid_label.text = "网格"
	grid_label.add_theme_font_size_override("font_size", 10)
	grid_label.add_theme_color_override("font_color", UITheme.MUTED)
	grid_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tool_row.add_child(grid_label)
	var beat_div_label := Label.new()
	beat_div_label.text = "小节线："
	beat_div_label.add_theme_font_size_override("font_size", 11)
	beat_div_label.add_theme_color_override("font_color", UITheme.MUTED)
	beat_div_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tool_row.add_child(beat_div_label)
	_beat_subdiv_edit = LineEdit.new()
	_beat_subdiv_edit.text = str(_app.beat_subdivisions if _app != null else 4)
	_beat_subdiv_edit.custom_minimum_size = Vector2(48, 26)
	_beat_subdiv_edit.max_length = 3
	_beat_subdiv_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_beat_subdiv_edit.select_all_on_focus = true
	_beat_subdiv_edit.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_beat_subdiv_edit.tooltip_text = "每拍等分为 N 份（输入 4 → 3 条细小节线）；仅接受 1–%d 的整数" % TimingMap.MAX_BEAT_SUBDIVISIONS
	_beat_subdiv_edit.text_changed.connect(_on_beat_subdivision_changed)
	_beat_subdiv_edit.text_submitted.connect(_on_beat_subdivision_submitted)
	_beat_subdiv_edit.focus_exited.connect(_on_beat_subdivision_focus_exited)
	tool_row.add_child(_beat_subdiv_edit)
	_beat_subdiv_error = Label.new()
	_beat_subdiv_error.text = ""
	_beat_subdiv_error.visible = false
	_beat_subdiv_error.add_theme_font_size_override("font_size", 10)
	_beat_subdiv_error.add_theme_color_override("font_color", UITheme.RED)
	_beat_subdiv_error.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tool_row.add_child(_beat_subdiv_error)

	var vertical_divider := VSeparator.new()
	tool_row.add_child(vertical_divider)
	var vertical_label := Label.new()
	vertical_label.text = "角度等分"
	vertical_label.add_theme_font_size_override("font_size", 11)
	vertical_label.add_theme_color_override("font_color", UITheme.MUTED)
	vertical_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tool_row.add_child(vertical_label)
	_vertical_lines_edit = LineEdit.new()
	_vertical_lines_edit.text = str(_app.angle_divisions if _app != null else 12)
	_vertical_lines_edit.custom_minimum_size = Vector2(48, 26)
	_vertical_lines_edit.max_length = 3
	_vertical_lines_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_vertical_lines_edit.select_all_on_focus = true
	_vertical_lines_edit.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_vertical_lines_edit.tooltip_text = "角度等分数 N（360÷N 必须是整数，12 → 每格 30°）；放置/拖动音符时按住 Shift 才吸附到格线"
	_vertical_lines_edit.text_changed.connect(_on_vertical_lines_changed)
	_vertical_lines_edit.text_submitted.connect(_on_vertical_lines_submitted)
	_vertical_lines_edit.focus_exited.connect(_on_vertical_lines_focus_exited)
	tool_row.add_child(_vertical_lines_edit)
	_vertical_lines_error = Label.new()
	_vertical_lines_error.text = ""
	_vertical_lines_error.visible = false
	_vertical_lines_error.add_theme_font_size_override("font_size", 10)
	_vertical_lines_error.add_theme_color_override("font_color", UITheme.RED)
	_vertical_lines_error.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tool_row.add_child(_vertical_lines_error)

	var rail_check := CheckBox.new()
	rail_check.text = "轨道吸附"
	rail_check.button_pressed = _app.rail_snap if _app != null else true
	rail_check.tooltip_text = "放置/拖动音符时把角度吸到上面的等分竖线；按住 Shift 临时不吸（拍轴也不吸）"
	rail_check.add_theme_font_size_override("font_size", 11)
	rail_check.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rail_check.toggled.connect(_on_rail_snap_toggled)
	tool_row.add_child(rail_check)
	_rail_snap_check = rail_check

	var stretch_divider := VSeparator.new()
	tool_row.add_child(stretch_divider)
	var layout_label := Label.new()
	layout_label.text = "布局"
	layout_label.add_theme_font_size_override("font_size", 10)
	layout_label.add_theme_color_override("font_color", UITheme.MUTED)
	layout_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tool_row.add_child(layout_label)
	var stretch_label := Label.new()
	stretch_label.text = "纵向拉伸"
	stretch_label.add_theme_font_size_override("font_size", 11)
	stretch_label.add_theme_color_override("font_color", UITheme.MUTED)
	stretch_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tool_row.add_child(stretch_label)
	_stretch_edit = LineEdit.new()
	_stretch_edit.text = _format_stretch(_app.vertical_stretch if _app != null else 0.0)
	_stretch_edit.custom_minimum_size = Vector2(52, 26)
	_stretch_edit.max_length = 5
	_stretch_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stretch_edit.select_all_on_focus = true
	_stretch_edit.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_stretch_edit.tooltip_text = "0–10；每 +1 让每 bar 的距离变为原来的 1.5 倍，音符大小不变"
	_stretch_edit.text_changed.connect(_on_stretch_changed)
	_stretch_edit.text_submitted.connect(_on_stretch_submitted)
	_stretch_edit.focus_exited.connect(_on_stretch_focus_exited)
	tool_row.add_child(_stretch_edit)
	_stretch_slider = HSlider.new()
	_stretch_slider.min_value = 0.0
	_stretch_slider.max_value = 10.0
	_stretch_slider.step = 0.1
	_stretch_slider.value = _app.vertical_stretch if _app != null else 0.0
	_stretch_slider.custom_minimum_size = Vector2(96, 18)
	_stretch_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_stretch_slider.tooltip_text = "拖动调节纵向拉伸"
	_stretch_slider.value_changed.connect(_on_stretch_slider_changed)
	tool_row.add_child(_stretch_slider)
	_stretch_error = Label.new()
	_stretch_error.text = ""
	_stretch_error.visible = false
	_stretch_error.add_theme_font_size_override("font_size", 10)
	_stretch_error.add_theme_color_override("font_color", UITheme.RED)
	_stretch_error.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tool_row.add_child(_stretch_error)

	var tool_spacer := Control.new()
	tool_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tool_row.add_child(tool_spacer)
	var snap_text := Label.new()
	snap_text.text = "SNAP"
	snap_text.add_theme_font_override("font", UITheme.mono_font())
	snap_text.add_theme_font_size_override("font_size", 9)
	snap_text.add_theme_color_override("font_color", UITheme.MUTED)
	snap_text.visible = false
	tool_row.add_child(snap_text)
	var snap_option := OptionButton.new()
	for item in GridDivisions.LABELS:
		snap_option.add_item(item)
	var initial_division: int = _app.snap_division if _app != null else GridDivisions.DEFAULT_DIVISION
	snap_option.selected = GridDivisions.index_of(initial_division)
	snap_option.item_selected.connect(func(index: int) -> void:
		if _app != null:
			_app.set_snap_division(GridDivisions.ITEMS[index])
		_update_status()
	)
	snap_option.visible = false
	tool_row.add_child(snap_option)
	_snap_option = snap_option

	var main_row := HBoxContainer.new()
	main_row.name = "MainRow"
	main_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main_row.add_theme_constant_override("separation", 0)
	root.add_child(main_row)

	_preview_panel = PanelContainer.new()
	_preview_panel.custom_minimum_size = Vector2(clampf(float(_app.preview_width) if _app != null else 340.0, 280.0, 720.0), 0)
	_preview_panel.size_flags_horizontal = Control.SIZE_FILL
	_preview_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main_row.add_child(_preview_panel)
	var preview_box := VBoxContainer.new()
	_preview_box = preview_box
	preview_box.add_theme_constant_override("separation", 6)
	_preview_panel.add_child(preview_box)
	var preview_header := HBoxContainer.new()
	preview_box.add_child(preview_header)
	var preview_title := Label.new()
	preview_title.text = "预览"
	UITheme.style_section(preview_title)
	preview_header.add_child(preview_title)
	var preview_tag := Label.new()
	preview_tag.text = "3D STAGE"
	preview_tag.add_theme_font_override("font", UITheme.mono_font())
	preview_tag.add_theme_font_size_override("font_size", 9)
	preview_tag.add_theme_color_override("font_color", UITheme.CYAN)
	preview_header.add_child(preview_tag)
	var preview_spacer := Control.new()
	preview_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_header.add_child(preview_spacer)
	# HUD / 调试 / 收起都收进齿轮，避免预览标题栏被按钮占满。
	_preview_gear = MenuButton.new()
	_preview_gear.text = "⋯"
	_preview_gear.flat = true
	_preview_gear.add_theme_font_size_override("font_size", 13)
	_preview_gear.tooltip_text = "预览选项"
	var gear_popup := _preview_gear.get_popup()
	gear_popup.add_check_item("HUD", 0)
	gear_popup.add_check_item("调试叠层", 1)
	gear_popup.add_separator()
	gear_popup.add_item("收起预览", 2)
	gear_popup.about_to_popup.connect(func() -> void:
		gear_popup.set_item_checked(0, bool(_app.hud_visible) if _app != null else true)
		gear_popup.set_item_checked(1, bool(_app.debug_overlay) if _app != null else false)
	)
	gear_popup.id_pressed.connect(_on_preview_menu)
	preview_header.add_child(_preview_gear)
	_preview = Preview3D.new()
	_preview.show_storyboard = _app.show_storyboard if _app != null else true
	_preview.set_background_brightness(float(_app.background_brightness) / 100.0 if _app != null else 1.0)
	_preview.storyboard_fit = true
	_preview.show_storyboard_background = _app.show_storyboard_background if _app != null else true
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview.cursor_changed.connect(_on_cursor_changed)
	_preview.notice.connect(_show_toast)
	preview_box.add_child(_preview)

	var center := VBoxContainer.new()
	center.custom_minimum_size = Vector2(320, 0)
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.size_flags_stretch_ratio = 47.0
	center.add_theme_constant_override("separation", 0)
	main_row.add_child(center)
	_event_track = EventTrack.new()
	_event_track.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.add_child(_event_track)
	_canvas = ChartCanvas.new()
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.hover_changed.connect(_on_hover_changed)
	_canvas.notice.connect(_show_toast)
	_canvas.group_note_hint.connect(_show_group_hint)
	center.add_child(_canvas)
	_event_track.canvas = _canvas

	var inspector_wrap := VBoxContainer.new()
	inspector_wrap.name = "InspectorWrap"
	inspector_wrap.custom_minimum_size = Vector2(clampf(float(_app.inspector_width) if _app != null else 310.0, 260.0, 720.0), 0)
	inspector_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inspector_wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	inspector_wrap.size_flags_stretch_ratio = 24.0
	inspector_wrap.add_theme_constant_override("separation", 4)
	main_row.add_child(inspector_wrap)
	_inspector_grip = Control.new()
	_inspector_grip.name = "InspectorGrip"
	_inspector_grip.custom_minimum_size = Vector2(6, 0)
	_inspector_grip.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	_inspector_grip.tooltip_text = "拖动调整检查器宽度（双击恢复默认）"
	_inspector_grip.gui_input.connect(_on_inspector_grip_input)
	main_row.add_child(_inspector_grip)
	_preview_grip = Control.new()
	_preview_grip.name = "PreviewGrip"
	_preview_grip.custom_minimum_size = Vector2(6, 0)
	_preview_grip.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	_preview_grip.tooltip_text = "拖动调整预览宽度"
	_preview_grip.gui_input.connect(_on_preview_grip_input)
	main_row.add_child(_preview_grip)
	_preview_reopen = Button.new()
	_preview_reopen.name = "PreviewReopen"
	_preview_reopen.text = "预览"
	_preview_reopen.add_theme_font_size_override("font_size", 10)
	_preview_reopen.custom_minimum_size = Vector2(44, 0)
	_preview_reopen.visible = false
	_preview_reopen.pressed.connect(func() -> void: _set_preview_collapsed(false, true))
	main_row.add_child(_preview_reopen)
	_palette = NotePalette.new()
	_palette.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inspector_wrap.add_child(_palette)
	_validation_label = Label.new()
	_validation_label.add_theme_font_size_override("font_size", 11)
	_validation_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_validation_label.custom_minimum_size = Vector2(0, 30)
	_validation_label.mouse_filter = Control.MOUSE_FILTER_STOP
	_validation_label.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_validation_label.tooltip_text = "点击跳到对应音符"
	_validation_label.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_jump_to_validation_target()
	)
	# 校验状态常驻：没验证过之前先显示占位，验证跑完就变成通过/警告/错误。
	_validation_label.text = "● 校验 —"
	_validation_label.add_theme_color_override("font_color", UITheme.MUTED)
	inspector_wrap.add_child(_validation_label)
	_inspector = Inspector.new()
	_inspector.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_inspector.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inspector_wrap.add_child(_inspector)
	main_row.move_child(center, 0)
	main_row.move_child(_inspector_grip, 1)
	main_row.move_child(inspector_wrap, 2)
	main_row.move_child(_preview_grip, 3)
	main_row.move_child(_preview_panel, 4)
	main_row.move_child(_preview_reopen, 5)
	_main_row = main_row
	if _app != null and _app.preview_collapsed:
		_set_preview_collapsed(true, false)

	var transport := PanelContainer.new()
	transport.name = "Transport"
	transport.custom_minimum_size = Vector2(0, 52)
	transport.add_theme_stylebox_override("panel", UITheme._box(UITheme.PANEL, UITheme.BORDER, 0, 8, 6))
	root.add_child(transport)
	var transport_row := HBoxContainer.new()
	transport_row.add_theme_constant_override("separation", 10)
	transport.add_child(transport_row)
	_play_button = Button.new()
	_play_button.text = "▶"
	_play_button.custom_minimum_size = Vector2(42, 30)
	_play_button.pressed.connect(_toggle_play)
	transport_row.add_child(_play_button)
	var stop_button := Button.new()
	stop_button.text = "■"
	stop_button.custom_minimum_size = Vector2(38, 30)
	stop_button.tooltip_text = "停止并回到 0:00"
	stop_button.pressed.connect(_reset_playhead)
	transport_row.add_child(stop_button)
	_time_label = Label.new()
	UITheme.style_mono(_time_label, 12, UITheme.INK)
	_time_label.custom_minimum_size = Vector2(150, 0)
	transport_row.add_child(_time_label)
	_progress = SeekBar.new()
	_progress.seek_to.connect(_on_seek_fraction)
	_progress.drag_started.connect(func() -> void:
		_seeking = true
		_sync_playback_view()
	)
	_progress.drag_ended.connect(func() -> void:
		_seeking = false
		_sync_playback_view()
		# 节流掉的最后一次 seek 在这里补上，音频和播放头才对得上落点。
		if _audio_seek_pending and _playing and _app != null and _app.chart != null:
			_rebase_playback(_app.playhead_beat)
	)
	transport_row.add_child(_progress)
	_beat_label = Label.new()
	UITheme.style_mono(_beat_label, 12, UITheme.GOLD)
	_beat_label.custom_minimum_size = Vector2(92, 0)
	transport_row.add_child(_beat_label)
	_bpm_label = Label.new()
	UITheme.style_mono(_bpm_label, 12, UITheme.MUTED)
	transport_row.add_child(_bpm_label)
	# 制谱界面单独保留「音符速度」，只影响编辑预览；试玩里另有同名设置。
	var flow_label := Label.new()
	UITheme.style_mono(flow_label, 11, UITheme.MUTED)
	flow_label.text = "音符速度"
	transport_row.add_child(flow_label)
	var flow_spin := SpinBox.new()
	flow_spin.min_value = 0.05
	flow_spin.max_value = 3.0
	flow_spin.step = 0.01
	flow_spin.value = _app.flow_scale
	flow_spin.suffix = "×"
	flow_spin.custom_minimum_size = Vector2(92, 0)
	flow_spin.tooltip_text = "音符从出现到判定环的时间 = 1 秒 ÷ 这个倍率（0.05–3.0）。不随 BPM 变；试玩在「试玩设置」里单独设"
	flow_spin.focus_mode = Control.FOCUS_ALL
	flow_spin.get_line_edit().focus_mode = Control.FOCUS_ALL
	flow_spin.value_changed.connect(func(value: float) -> void:
		_app.flow_scale = clampf(value, 0.05, 3.0)
		_preview.flow_scale = _app.flow_scale
		_preview.request_redraw()
	)
	transport_row.add_child(flow_spin)
	_editor_flow_spin = flow_spin
	transport_row.add_child(VSeparator.new())
	# 节拍器 / 打击音 / 音量收进一个音频弹出，底部只留一个入口。
	var audio_button := Button.new()
	audio_button.text = "音频"
	audio_button.add_theme_font_size_override("font_size", 11)
	audio_button.tooltip_text = "节拍器、打击音、音乐/音效音量"
	audio_button.pressed.connect(func() -> void: _show_audio_popup(audio_button))
	transport_row.add_child(audio_button)
	var transport_spacer := Control.new()
	transport_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	transport_row.add_child(transport_spacer)
	_save_label = Label.new()
	UITheme.style_mono(_save_label, 11, UITheme.MUTED)
	transport_row.add_child(_save_label)

	var status := PanelContainer.new()
	status.name = "StatusBar"
	status.custom_minimum_size = Vector2(0, 24)
	status.add_theme_stylebox_override("panel", UITheme._box(UITheme.PANEL, UITheme.BORDER, 0, 6, 2))
	root.add_child(status)
	var status_row := HBoxContainer.new()
	status_row.add_theme_constant_override("separation", 14)
	status.add_child(status_row)
	_status_u = _status_label("角度 0.0°")
	_status_beat = _status_label("小节 0:0:4")
	_status_snap = _status_label("吸附 1/4")
	_status_snap.visible = false
	_status_sel = _status_label("选中 0")
	_status_shape = _status_label("边界 S0")
	_status_error = _status_label("校验 —")
	_status_error.mouse_filter = Control.MOUSE_FILTER_STOP
	_status_error.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_status_error.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_jump_to_validation_target()
	)
	for label in [_status_u, _status_beat, _status_snap, _status_sel, _status_shape, _status_error]:
		status_row.add_child(label)
	_status_error.visible = false
	var status_spacer := Control.new()
	status_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_row.add_child(status_spacer)
	_toast_label = _status_label("")
	_toast_label.add_theme_color_override("font_color", UITheme.CYAN)
	status_row.add_child(_toast_label)
	_toast_timer = Timer.new()
	_toast_timer.one_shot = true
	_toast_timer.wait_time = 3.0
	_toast_timer.timeout.connect(func() -> void: _toast_label.text = "")
	add_child(_toast_timer)



func _status_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", UITheme.mono_font())
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", UITheme.MUTED)
	return label


func _on_beat_subdivision_changed(text: String) -> void:
	var value := TimingMap.parse_beat_subdivision(text)
	if value > 0:
		_set_beat_subdivision_error(false)
		if _app != null and _app.beat_subdivisions != value:
			_app.set_beat_subdivisions(value)
			if _canvas != null:
				_canvas.queue_redraw()
		return
	# Empty is a transient typing state; only submit/focus loss decides it.
	if text.strip_edges().is_empty():
		_set_beat_subdivision_error(false)
		return
	_set_beat_subdivision_error(true)


func _on_beat_subdivision_submitted(text: String) -> void:
	_commit_beat_subdivision(text)


func _on_beat_subdivision_focus_exited() -> void:
	if _beat_subdiv_edit != null:
		_commit_beat_subdivision(_beat_subdiv_edit.text)


func _commit_beat_subdivision(text: String) -> void:
	if _beat_subdiv_edit == null:
		return
	var value := TimingMap.parse_beat_subdivision(text)
	if value > 0:
		_beat_subdiv_edit.text = str(value)
		_set_beat_subdivision_error(false)
		if _app != null and _app.beat_subdivisions != value:
			_app.set_beat_subdivisions(value)
			if _canvas != null:
				_canvas.queue_redraw()
		return
	_set_beat_subdivision_error(true)
	_show_toast("小节线数据有误：请输入 1–%d 的整数。" % TimingMap.MAX_BEAT_SUBDIVISIONS, "error")


func _on_rail_snap_toggled(on: bool) -> void:
	if _app == null:
		return
	_app.set_rail_snap(on)
	if _canvas != null:
		_canvas.queue_redraw()


func _set_beat_subdivision_error(has_error: bool) -> void:
	if _beat_subdiv_error == null or _beat_subdiv_edit == null:
		return
	_beat_subdiv_error.text = "数据有误" if has_error else ""
	_beat_subdiv_error.visible = has_error
	if has_error:
		_beat_subdiv_edit.add_theme_color_override("font_color", UITheme.RED)
	else:
		_beat_subdiv_edit.remove_theme_color_override("font_color")


func _on_vertical_lines_changed(text: String) -> void:
	var value := TimingMap.parse_angle_divisions(text)
	if value > 0:
		_set_vertical_lines_error(false)
		if _app != null and _app.angle_divisions != value:
			_app.angle_divisions = value
			if _canvas != null:
				_canvas.queue_redraw()
		return
	if text.strip_edges().is_empty():
		_set_vertical_lines_error(false)
		return
	_set_vertical_lines_error(true, text)


func _on_vertical_lines_submitted(text: String) -> void:
	_commit_vertical_lines(text)


func _on_vertical_lines_focus_exited() -> void:
	if _vertical_lines_edit != null:
		_commit_vertical_lines(_vertical_lines_edit.text)


func _commit_vertical_lines(text: String) -> void:
	if _vertical_lines_edit == null:
		return
	var value := TimingMap.parse_angle_divisions(text)
	if value > 0:
		_vertical_lines_edit.text = str(value)
		_set_vertical_lines_error(false)
		if _app != null and _app.angle_divisions != value:
			_app.angle_divisions = value
			_app.save_settings()
			if _canvas != null:
				_canvas.queue_redraw()
		return
	var hint := 0
	if text.strip_edges().is_valid_int():
		hint = TimingMap.nearest_angle_divisions(int(text.strip_edges()))
	_set_vertical_lines_error(true, text)
	if hint > 0:
		_show_toast("角度等分必须是 360 的约数：%d 不行，最近的合法值是 %d（每格 %.2f°）。" % [int(text.strip_edges()), hint, 360.0 / float(hint)], "error")
	else:
		_show_toast("角度等分请填 2–%d 且能整除 360 的整数（如 8 / 12 / 24）。" % TimingMap.MAX_ANGLE_DIVISIONS, "error")


func _set_vertical_lines_error(has_error: bool, text: String = "") -> void:
	if _vertical_lines_error == null or _vertical_lines_edit == null:
		return
	_vertical_lines_error.text = "数据有误" if has_error else ""
	if has_error and text.strip_edges().is_valid_int():
		_vertical_lines_error.text = str(TimingMap.nearest_angle_divisions(int(text.strip_edges())))
	_vertical_lines_error.visible = has_error
	if has_error:
		_vertical_lines_edit.add_theme_color_override("font_color", UITheme.RED)
	else:
		_vertical_lines_edit.remove_theme_color_override("font_color")


func _parse_stretch(text: String) -> float:
	var clean := text.strip_edges().replace(",", ".")
	if clean.is_empty() or not clean.is_valid_float():
		return -1.0
	var value := float(clean)
	if not is_finite(value) or value < 0.0 or value > 10.0:
		return -1.0
	return value


func _format_stretch(value: float) -> String:
	if is_equal_approx(value, roundf(value)):
		return str(int(roundf(value)))
	var text := String.num(value, 2)
	while text.ends_with("0"):
		text = text.trim_suffix("0")
	text = text.trim_suffix(".")
	return text


func _on_stretch_changed(text: String) -> void:
	if _stretch_syncing:
		return
	var value := _parse_stretch(text)
	if value >= 0.0:
		_set_stretch_error(false)
		_apply_stretch(value)
		return
	if text.strip_edges().is_empty():
		_set_stretch_error(false)
		return
	_set_stretch_error(true)


func _on_stretch_submitted(text: String) -> void:
	_commit_stretch(text)


func _on_stretch_focus_exited() -> void:
	if _stretch_edit != null:
		_commit_stretch(_stretch_edit.text)


func _commit_stretch(text: String) -> void:
	if _stretch_edit == null:
		return
	var value := _parse_stretch(text)
	if value < 0.0:
		_set_stretch_error(true)
		_show_toast("纵向拉伸数据有误：请输入 0–10 的数值。", "error")
		return
	_stretch_syncing = true
	_stretch_edit.text = _format_stretch(value)
	_stretch_syncing = false
	_set_stretch_error(false)
	_apply_stretch(value)


func _on_stretch_value_changed(value: float) -> void:
	_stretch_syncing = true
	if _stretch_edit != null:
		_stretch_edit.text = _format_stretch(value)
	if _stretch_slider != null:
		_stretch_slider.set_value_no_signal(value)
	_stretch_syncing = false
	_set_stretch_error(false)
	if _canvas != null:
		_canvas.queue_redraw()


func _on_stretch_slider_changed(value: float) -> void:
	_stretch_syncing = true
	if _stretch_edit != null:
		_stretch_edit.text = _format_stretch(value)
	_stretch_syncing = false
	_set_stretch_error(false)
	_apply_stretch(value)


func _apply_stretch(value: float) -> void:
	var stretched := clampf(value, 0.0, 10.0)
	if _stretch_slider != null:
		_stretch_slider.set_value_no_signal(stretched)
	if _app == null or is_equal_approx(_app.vertical_stretch, stretched):
		return
	_app.vertical_stretch = stretched
	_app.queue_save_settings()
	if _canvas != null:
		_canvas.queue_redraw()
	if _event_track != null:
		_event_track.queue_redraw()
	_update_transport()


func _set_stretch_error(has_error: bool) -> void:
	if _stretch_error == null or _stretch_edit == null:
		return
	_stretch_error.text = "数据有误" if has_error else ""
	_stretch_error.visible = has_error
	if has_error:
		_stretch_edit.add_theme_color_override("font_color", UITheme.RED)
	else:
		_stretch_edit.remove_theme_color_override("font_color")


func _hud_index(key: String) -> int:
	match key:
		"hud_scale":
			return [80, 100, 120].find(_app.hud_scale)
		"hud_combo_mode":
			return ["center", "corner", "off"].find(_app.hud_combo_mode)
		"hud_judge_position":
			return ["note", "ring_in", "ring_out", "center", "off"].find(_app.hud_judge_position)
		"hud_judge_filter":
			return ["all", "below_critical", "below_perfect", "below_great", "below_good", "miss_only"].find(_app.hud_judge_filter)
		"hud_opacity":
			return [100, 85, 70].find(_app.hud_opacity)
		"hud_show_title":
			return 0 if _app.hud_show_title else 1
		"hud_show_difficulty":
			return 0 if _app.hud_show_difficulty else 1
		"hud_show_percent":
			return 0 if _app.hud_show_percent else 1
		"hud_show_time":
			return 0 if _app.hud_show_time else 1
		"hud_show_watermark":
			return 0 if _app.hud_show_watermark else 1
		"accuracy_mode":
			return ["static", "add", "down"].find(_app.accuracy_mode)
	return -1


func _set_hud_index(key: String, index: int) -> void:
	match key:
		"hud_scale":
			_app.hud_scale = [80, 100, 120][clampi(index, 0, 2)]
		"hud_combo_mode":
			_app.hud_combo_mode = ["center", "corner", "off"][clampi(index, 0, 2)]
		"hud_judge_position":
			_app.hud_judge_position = ["note", "ring_in", "ring_out", "center", "off"][clampi(index, 0, 4)]
		"hud_judge_filter":
			_app.hud_judge_filter = ["all", "below_critical", "below_perfect", "below_great", "below_good", "miss_only"][clampi(index, 0, 5)]
		"hud_opacity":
			_app.hud_opacity = [100, 85, 70][clampi(index, 0, 2)]
		"hud_show_title":
			_app.hud_show_title = index == 0
		"hud_show_difficulty":
			_app.hud_show_difficulty = index == 0
		"hud_show_percent":
			_app.hud_show_percent = index == 0
		"hud_show_time":
			_app.hud_show_time = index == 0
		"hud_show_watermark":
			_app.hud_show_watermark = index == 0
		"accuracy_mode":
			_app.accuracy_mode = ["static", "add", "down"][clampi(index, 0, 2)]


## 当前选项落在第几个子项（-1 = 自定义，不勾任何一项）。
func _quality_index(key: String) -> int:
	match key:
		"preset":
			return ["ultra", "high", "mid", "low", "auto"].find(_app.quality_preset)
		"frame_cap":
			return ["60", "120", "144", "240", "vsync", "unlimited"].find(_app.frame_cap)
		"aa_2d_level":
			return clampi(_app.aa_2d_level, 0, 3)
		"msaa_3d_level":
			return clampi(_app.msaa_3d_level, 0, 7)
		"use_3d_ring":
			return 0 if _app.use_3d_ring else 1
		"note_detail_fine":
			return 0 if _app.note_detail_fine else 1
		"note_glow":
			return 0 if _app.note_glow else 1
		"perfect_fx":
			return 0 if _app.show_perfect_fx else 1
		"track_glow":
			return 0 if _app.track_glow else 1
		"path_style":
			return Preview3D.PATH_STYLES.find(_app.path_style)
		"cursor_trail":
			return ["long", "short", "off"].find(_app.cursor_trail)
		"fx_budget":
			return ["full", "light", "off"].find(_app.fx_budget)
		"ring_3d_scale":
			return ["high", "mid", "low"].find(_app.ring_3d_scale)
		"bar_lines":
			return 0 if _app.bar_lines else 1
		"background_brightness":
			return [0, 25, 50, 75, 100].find(_app.background_brightness)
		"show_storyboard":
			return 0 if _app.show_storyboard else 1
		"show_storyboard_background":
			return 0 if _app.show_storyboard_background else 1
		"video_encoder":
			return ["auto", "nvenc", "qsv", "videotoolbox", "vaapi", "libx264"].find(_app.video_encoder)
		"renderer_backend":
			return ["auto", "vulkan", "opengl3"].find(_app.renderer_mode)
	return -1


func _set_quality_index(key: String, index: int) -> void:
	if key == "preset":
		_app.apply_quality_preset(["ultra", "high", "mid", "low", "auto"][clampi(index, 0, 4)])
		return
	match key:
		"renderer_backend":
			_app.renderer_mode = ["auto", "vulkan", "opengl3"][clampi(index, 0, 2)]
			_app.save_settings()
			if _app.renderer_mode != "auto":
				_offer_renderer_restart(_app.renderer_mode)
			return
		"frame_cap":
			_app.frame_cap = ["60", "120", "144", "240", "vsync", "unlimited"][clampi(index, 0, 5)]
			_app.apply_frame_cap()
			return
		"aa_2d_level":
			_app.aa_2d_level = clampi(index, 0, 3)
		"msaa_3d_level":
			_app.msaa_3d_level = clampi(index, 0, 7)
		"use_3d_ring":
			_app.use_3d_ring = index == 0
		"note_detail_fine":
			_app.note_detail_fine = index == 0
		"note_glow":
			_app.note_glow = index == 0
		"perfect_fx":
			_app.show_perfect_fx = index == 0
			# 试玩中途改设置要立刻生效；回放按录制时的快照走，不覆盖。
			if _playtest != null and is_instance_valid(_playtest) and not _playtest.replay_mode:
				_playtest._preview.show_perfect_fx = _app.show_perfect_fx
		"track_glow":
			_app.track_glow = index == 0
			if _playtest != null and is_instance_valid(_playtest) and not _playtest.replay_mode:
				_playtest._preview.track_glow = _app.track_glow
		"path_style":
			_app.path_style = Preview3D.PATH_STYLES[clampi(index, 0, Preview3D.PATH_STYLES.size() - 1)]
			# 画法只影响画面，不该把「预设」打成自定义。
			_apply_visual_options()
			return
		"cursor_trail":
			_app.cursor_trail = ["long", "short", "off"][clampi(index, 0, 2)]
		"fx_budget":
			_app.fx_budget = ["full", "light", "off"][clampi(index, 0, 2)]
		"ring_3d_scale":
			_app.ring_3d_scale = ["high", "mid", "low"][clampi(index, 0, 2)]
		"bar_lines":
			_app.bar_lines = index == 0
		"background_brightness":
			_app.background_brightness = [0, 25, 50, 75, 100][clampi(index, 0, 4)]
			_preview.set_background_brightness(float(_app.background_brightness) / 100.0)
			if _playtest != null and _playtest._preview != null:
				_playtest._preview.set_background_brightness(float(_app.background_brightness) / 100.0)
			# 背景明暗不是画质参数，别把预设打成「自定义」。
			return
		"show_storyboard":
			_app.show_storyboard = index == 0
			# 故事板开关也不是画质参数，不参与预设。
			return
		"show_storyboard_background":
			_app.show_storyboard_background = index == 0
			return
		"video_encoder":
			_app.video_encoder = ["auto", "nvenc", "qsv", "videotoolbox", "vaapi", "libx264"][clampi(index, 0, 5)]
			return
	_app.quality_preset = "custom"


## 把画质设置推给预览与视口。
func _apply_visual_options() -> void:
	if _app == null:
		return
	_app.apply_visual_quality()
	if _preview == null:
		return
	_preview.note_detail_fine = _app.note_detail_fine
	_preview.note_glow = _app.note_glow
	_preview.show_perfect_fx = _app.show_perfect_fx
	_preview.track_glow = _app.track_glow
	_preview.path_style = _app.path_style
	_preview.cursor_trail_mode = _app.cursor_trail
	_preview.fx_budget = _app.fx_budget
	_preview.bar_lines_visible = _app.bar_lines
	_preview.hud_options = _app.hud_options()
	_preview.show_storyboard = _app.show_storyboard
	_preview.show_storyboard_background = _app.show_storyboard_background
	_preview.set_storyboard_visible(_app.show_storyboard)
	_preview._refresh_background_layering()
	_preview.apply_playfield_quality(_app)
	_preview.request_redraw()
	# 试玩里有自己的 Preview3D：局内改画质要同时推给它。
	if _playtest != null and _playtest._preview != null:
		var inner: Preview3D = _playtest._preview
		inner.note_detail_fine = _app.note_detail_fine
		inner.note_glow = _app.note_glow
		inner.show_perfect_fx = _app.show_perfect_fx
		inner.track_glow = _app.track_glow
		inner.path_style = _app.path_style
		inner.cursor_trail_mode = _app.cursor_trail
		inner.fx_budget = _app.fx_budget
		inner.bar_lines_visible = _app.bar_lines
		inner.hud_options = _app.hud_options()
		inner.show_storyboard = _app.show_storyboard
		inner.show_storyboard_background = _app.show_storyboard_background
		inner._refresh_background_layering()
		inner.apply_playfield_quality(_app)
		inner.request_redraw()


## 把当前画质填回菜单（行标题带数值，子项打勾）。
func _refresh_view_menu() -> void:
	if _app == null:
		return
	for key in _quality_widgets.keys():
		var index := _quality_index(String(key))
		for pick in (_quality_widgets[key] as Array):
			if pick is OptionButton:
				var option: OptionButton = pick
				if index < 0:
					option.select(maxi(0, option.item_count - 1))
				elif index < option.item_count:
					option.select(index)
	for key in _hud_widgets.keys():
		var hud_index := _hud_index(String(key))
		for pick in (_hud_widgets[key] as Array):
			if pick is OptionButton and hud_index >= 0:
				(pick as OptionButton).select(hud_index)


## 试玩设置里的画质行（和 视图 → 画质 同一份数据）。
func _build_quality_rows(parent: Control) -> void:
	var title := Label.new()
	title.text = "画质（只影响画面，不影响判定）"
	title.add_theme_font_size_override("font_size", 12)
	parent.add_child(title)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 3)
	parent.add_child(grid)
	for option in QUALITY_OPTIONS:
		var key := String(option["key"])
		var label := Label.new()
		label.text = String(option["label"])
		label.add_theme_font_size_override("font_size", 11)
		grid.add_child(label)
		var pick := OptionButton.new()
		pick.add_theme_font_size_override("font_size", 11)
		grid.add_child(pick)
		for choice in option["choices"]:
			pick.add_item(String(choice[0]))
		if key == "preset":
			pick.add_item("自定义")
		pick.item_selected.connect(func(index: int) -> void:
			if key == "preset" and index > 4:
				return
			_set_quality_index(key, index)
			_app.save_settings()
			_apply_visual_options()
			_refresh_view_menu()
		)
		var picks: Array = _quality_widgets.get(key, [])
		picks.append(pick)
		_quality_widgets[key] = picks


## 试玩设置里的界面行（和 视图 → 界面 同一份数据）。
func _build_hud_rows(parent: Control) -> void:
	var title := Label.new()
	title.text = "界面（只影响显示）"
	title.add_theme_font_size_override("font_size", 12)
	parent.add_child(title)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 3)
	parent.add_child(grid)
	for option in HUD_OPTIONS:
		var key := String(option["key"])
		var label := Label.new()
		label.text = String(option["label"])
		label.add_theme_font_size_override("font_size", 11)
		grid.add_child(label)
		var pick := OptionButton.new()
		pick.add_theme_font_size_override("font_size", 11)
		if key == "hud_judge_filter":
			pick.tooltip_text = "CRITICAL 以下 = 隐藏 CRITICAL，只显示 PERFECT 及更低档；PERFECT 以下 = 连同 PERFECT 一起隐藏，GREAT 以下同理。"
		grid.add_child(pick)
		for choice in option["choices"]:
			pick.add_item(String(choice[0]))
		pick.item_selected.connect(func(index: int) -> void:
			_set_hud_index(key, index)
			_app.save_settings()
			_apply_visual_options()
			_refresh_view_menu()
		)
		var picks: Array = _hud_widgets.get(key, [])
		picks.append(pick)
		_hud_widgets[key] = picks
	var motion := CheckBox.new()
	UITheme.defer_text(motion, "减少动效（结算页直接出终态）")
	motion.button_pressed = bool(_app.reduce_motion)
	motion.toggled.connect(func(on: bool) -> void:
		_app.reduce_motion = on
		_app.save_settings())
	parent.add_child(motion)


func _menu(title: String, items: Array) -> MenuButton:
	var menu := MenuButton.new()
	menu.text = title
	menu.add_theme_font_size_override("font_size", 12)
	var popup := menu.get_popup()
	for item in items:
		if item[0] == "-":
			popup.add_separator()
		elif item[1] is Array:
			_add_submenu(popup, String(item[0]), item[1])
		else:
			popup.add_item(item[0], int(item[1]))
	popup.id_pressed.connect(_on_menu)
	return menu


func _add_submenu(parent: PopupMenu, title: String, items: Array) -> void:
	var child := PopupMenu.new()
	child.name = "Sub_" + title
	parent.add_child(child)
	for item in items:
		if item[0] == "-":
			child.add_separator()
		else:
			child.add_item(item[0], int(item[1]))
	child.id_pressed.connect(_on_menu)
	parent.add_submenu_node_item(title, child)


func _setup_audio_buses() -> void:
	for bus_name in ["Music", "SFX"]:
		if AudioServer.get_bus_index(bus_name) >= 0:
			continue
		AudioServer.add_bus()
		var index := AudioServer.bus_count - 1
		AudioServer.set_bus_name(index, bus_name)
		AudioServer.set_bus_send(index, "Master")
	# 总线由这里创建，所以保存的音量也在这里恢复（App 先于主场景初始化）。
	if _app != null:
		_set_bus_volume("Music", _app.music_volume)
		_set_bus_volume("SFX", _app.sfx_volume)


func _set_bus_volume(bus_name: String, value: float) -> void:
	var index := AudioServer.get_bus_index(bus_name)
	if index < 0:
		return
	var linear := clampf(value / 100.0, 0.0, 1.0)
	AudioServer.set_bus_volume_db(index, linear_to_db(maxf(0.0001, linear)))
	AudioServer.set_bus_mute(index, linear <= 0.001)


## 把总线当前音量反算回 0–100，滑条重新打开时不会跳回 100。
func _bus_volume_percent(bus_name: String) -> float:
	var index := AudioServer.get_bus_index(bus_name)
	if index < 0 or AudioServer.is_bus_mute(index):
		return 0.0
	return clampf(db_to_linear(AudioServer.get_bus_volume_db(index)) * 100.0, 0.0, 100.0)


func _store_volume(bus_name: String, value: float) -> void:
	if _app == null:
		return
	if bus_name == "Music":
		_app.music_volume = clampf(value, 0.0, 100.0)
	elif bus_name == "SFX":
		_app.sfx_volume = clampf(value, 0.0, 100.0)
	else:
		return
	_app.save_settings()


func _sync_volume_sliders() -> void:
	for entry in _volume_sliders:
		var slider: HSlider = entry.get("slider")
		if is_instance_valid(slider):
			slider.set_value_no_signal(_bus_volume_percent(String(entry.get("bus", ""))))


func _build_audio_popup() -> void:
	_audio_popup = PopupPanel.new()
	_audio_popup.name = "AudioPopup"
	add_child(_audio_popup)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	_audio_popup.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.custom_minimum_size = Vector2(230, 0)
	margin.add_child(box)
	var metro := CheckBox.new()
	metro.text = "节拍器"
	metro.button_pressed = true
	metro.toggled.connect(func(pressed: bool) -> void: _metronome = pressed)
	box.add_child(metro)
	var sfx := CheckBox.new()
	sfx.text = "打击音"
	sfx.button_pressed = true
	sfx.toggled.connect(func(pressed: bool) -> void: _sfx_enabled = pressed)
	box.add_child(sfx)
	box.add_child(_volume_slider("音乐", "Music"))
	box.add_child(_volume_slider("音效", "SFX"))
	var more := Button.new()
	more.text = "更多音频设置…"
	more.add_theme_font_size_override("font_size", 11)
	more.pressed.connect(func() -> void:
		_audio_popup.hide()
		_open_settings()
	)
	box.add_child(more)


func _show_audio_popup(button: Button) -> void:
	if _audio_popup == null:
		_build_audio_popup()
	_sync_volume_sliders()
	var size := Vector2i(250, 190)
	var at := Vector2i(button.global_position.x, button.global_position.y - size.y - 6)
	_audio_popup.popup(Rect2i(at, size))


func _volume_slider(label_text: String, bus_name: String) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var label := Label.new()
	label.text = label_text
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", UITheme.MUTED)
	label.custom_minimum_size = Vector2(28, 0)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_child(label)
	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 100.0
	slider.step = 1.0
	slider.value = _bus_volume_percent(bus_name)
	slider.custom_minimum_size = Vector2(0, 16)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.value_changed.connect(func(value: float) -> void:
		_set_bus_volume(bus_name, value)
		_store_volume(bus_name, value)
	)
	box.add_child(slider)
	_volume_sliders.append({"slider": slider, "bus": bus_name})
	return box


func _build_audio() -> void:
	_audio = AudioStreamPlayer.new()
	_audio.name = "EditorAudio"
	_audio.bus = "Music"
	add_child(_audio)
	_audio.finished.connect(_on_audio_finished)


## 第一帧就要用的便宜货：校验浮层（0.12 秒后第一次校验就可能弹）和导入报告。
func _build_dialogs() -> void:
	var charts_dir := ProjectSettings.globalize_path("user://charts")
	DirAccess.make_dir_recursive_absolute(charts_dir)
	_report_dialog = AcceptDialog.new()
	_report_dialog.title = "导入报告"
	_report_dialog.dialog_autowrap = true
	add_child(_report_dialog)
	_validation_popup_layer = Control.new()
	_validation_popup_layer.name = "ValidationPopups"
	_validation_popup_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_validation_popup_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_validation_popup_layer.z_index = 80
	add_child(_validation_popup_layer)


## 文件/导入/在线浏览器这些弹窗都是一次性 UI，建一次就要 50–700ms
## （每个 Window 自带子视口），所以按第一次打开再建，开机不付这笔钱。
func _ensure_open_dialog() -> FileDialog:
	if _open_dialog != null:
		return _open_dialog
	_open_dialog = FileDialog.new()
	_open_dialog.file_mode = FileDialog.FILE_MODE_OPEN_ANY
	_open_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_open_dialog.filters = PackedStringArray(["*.json,*.lbp ; Tamaki 谱面 / 谱面包"])
	_open_dialog.title = "打开谱面文件夹 / 单文件 / 谱面包"
	var open_selected := func(path: String) -> void:
		_request_open(path)
	_open_dialog.dir_selected.connect(open_selected)
	_open_dialog.file_selected.connect(open_selected)
	add_child(_open_dialog)
	return _open_dialog


func _ensure_save_dialog() -> FileDialog:
	if _save_dialog != null:
		return _save_dialog
	_save_dialog = FileDialog.new()
	_save_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_save_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_save_dialog.title = "另存为 .tmc 工程文件夹（set.json + audio + cover）"
	_save_dialog.dir_selected.connect(func(path: String) -> void:
		_app.save_chart_as(path)
		_sync_from_app()
	)
	add_child(_save_dialog)
	return _save_dialog


func _ensure_import_dialog() -> FileDialog:
	if _import_dialog != null:
		return _import_dialog
	_import_dialog = FileDialog.new()
	_import_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_import_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_import_dialog.filters = PackedStringArray(["*.osz,*.zip,*.txt ; osu! / Simai 谱面"])
	_import_dialog.title = "导入 osu! / 舞萌 Simai"
	_import_dialog.file_selected.connect(_on_import_osz_selected)
	add_child(_import_dialog)
	return _import_dialog


func _ensure_import_dir_dialog() -> FileDialog:
	if _import_dir_dialog != null:
		return _import_dir_dialog
	_import_dir_dialog = FileDialog.new()
	_import_dir_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_import_dir_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_import_dir_dialog.title = "选择解压后的舞萌谱面文件夹（含 maidata.txt）"
	_import_dir_dialog.dir_selected.connect(func(path: String) -> void:
		_on_import_osz_selected(path.path_join("maidata.txt"))
	)
	add_child(_import_dir_dialog)
	return _import_dir_dialog


func _ensure_audio_dialog() -> FileDialog:
	if _audio_dialog != null:
		return _audio_dialog
	_audio_dialog = FileDialog.new()
	_audio_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_audio_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_audio_dialog.filters = PackedStringArray(["*.wav, *.mp3, *.ogg, *.flac, *.m4a, *.aac, *.opus ; 音频文件", "*.* ; 全部文件"])
	_audio_dialog.title = "导入歌曲（自动识别 BPM 与 offset）"
	_audio_dialog.file_selected.connect(func(path: String) -> void:
		_ensure_song_dialog().open_for(path)
	)
	add_child(_audio_dialog)
	return _audio_dialog


func _ensure_song_dialog():
	if _song_dialog != null:
		return _song_dialog
	_song_dialog = load("res://charter/song_import.gd").new()
	_song_dialog.applied.connect(func() -> void:
		_sync_from_app()
		_show_toast("已写入识别结果；可在“时间”页继续微调 BPM / offset。", "info")
	)
	add_child(_song_dialog)
	return _song_dialog


func _ensure_chart_browser():
	if _chart_browser != null:
		return _chart_browser
	_chart_browser = load("res://charter/chart_browser.gd").new()
	# 在线谱面：下载完的 maidata.txt 走和本地导入完全一样的流程
	# （转好所有难度 → 存套组 → 开新窗口），新窗口顶部可切难度。
	_chart_browser.source_ready.connect(func(source_path: String) -> void:
		_on_import_osz_selected(source_path)
	)
	_chart_browser.warning.connect(func(message: String) -> void:
		_show_toast(message, "warning")
	)
	add_child(_chart_browser)
	return _chart_browser


func _ensure_osu_browser():
	if _osu_browser != null:
		return _osu_browser
	_osu_browser = load("res://charter/osu_browser.gd").new()
	_osu_browser.source_ready.connect(func(source_path: String, star_hints: Dictionary) -> void:
		_on_import_osz_selected(source_path, _osu_browser.take_include_video(), star_hints)
	)
	add_child(_osu_browser)
	return _osu_browser


func _ensure_lbp_dialog() -> FileDialog:
	if _lbp_dialog != null:
		return _lbp_dialog
	_lbp_dialog = FileDialog.new()
	_lbp_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_lbp_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_lbp_dialog.filters = PackedStringArray(["*.tmc ; Tamaki 谱面包（zip）"])
	_lbp_dialog.title = "导出 .tmc 谱面包"
	_lbp_dialog.current_file = "chart.tmc"
	_lbp_dialog.file_selected.connect(func(path: String) -> void:
		if not path.to_lower().ends_with(".tmc"):
			path += ".tmc"
		_app.export_package(path)
	)
	add_child(_lbp_dialog)
	return _lbp_dialog


func _ensure_new_dialog():
	if _new_dialog != null:
		return _new_dialog
	_new_dialog = load("res://charter/new_chart_dialog.gd").new()
	_new_dialog.created.connect(func(meta: Dictionary) -> void:
		_app.new_chart(meta)
		_new_dialog.hide()
		_sync_from_app()
	)
	add_child(_new_dialog)
	return _new_dialog


func _sync_appearance() -> void:
	if _app == null:
		return
	_preview.note_skin = _app.note_skin
	_preview.show_hud = _app.hud_visible
	_apply_visual_options()
	_refresh_view_menu()
	_preview.show_perfect_fx = _app.show_perfect_fx
	_preview.track_glow = _app.track_glow
	_preview.cursor_scale = _app.cursor_scale
	_preview.refresh_style()
	if _sfx != null:
		_sfx.set_muted(bool(_app.mute_hit_sfx))
		_sfx.set_custom_head(_app.hit_sfx_custom_head)
		_sfx.set_custom_slide(_app.path_sfx_custom)


func _sync_from_app() -> void:
	if _preview != null and _app != null and _preview_chart_ref != _app.chart:
		_preview_chart_ref = _app.chart
		_preview.invalidate_storyboard()
	if _app == null or _app.chart == null:
		return
	_refresh_import_difficulty()
	_preview.show_hud = _app.hud_visible
	_preview.use_3d_ring = _app.use_3d_ring
	_preview.mouse_tilt = _app.mouse_tilt
	_preview.show_debug = _app.debug_overlay
	_preview.flow_scale = _app.flow_scale
	_preview.note_skin = _app.note_skin
	_preview.show_perfect_fx = _app.show_perfect_fx
	_preview.track_glow = _app.track_glow
	_preview.cursor_scale = _app.cursor_scale
	_sfx.set_muted(bool(_app.mute_hit_sfx))
	_sfx.set_custom_head(_app.hit_sfx_custom_head)
	_sfx.set_custom_slide(_app.path_sfx_custom)
	_canvas.px_per_beat = _app.zoom_px_per_beat
	_canvas.clamp_scroll()
	_sync_playback_view()
	if _beat_subdiv_edit != null:
		_beat_subdiv_edit.text = str(_app.beat_subdivisions)
		_set_beat_subdivision_error(false)
	if _rail_snap_check != null:
		_rail_snap_check.set_pressed_no_signal(_app.rail_snap)
	if _vertical_lines_edit != null:
		_vertical_lines_edit.text = str(_app.angle_divisions)
		_set_vertical_lines_error(false)
	if _stretch_edit != null:
		_stretch_syncing = true
		_stretch_edit.text = _format_stretch(_app.vertical_stretch)
		_stretch_syncing = false
		if _stretch_slider != null:
			_stretch_slider.set_value_no_signal(_app.vertical_stretch)
		_set_stretch_error(false)
	_ensure_audio()
	_sync_tools()
	_update_transport()
	_update_status()
	# 全谱校验由 chart_changed/_emit_validation 预约（120ms 后跑一次）。这里同步再跑
	# 一遍会让每次 Ctrl+Z 多花 25–40ms，而算的是同一份结果。


func _ensure_audio() -> void:
	if _app == null or _app.chart == null:
		return
	var path: String = _app.chart.audio_path
	if path == _audio_path:
		if _audio_loading:
			# 同一份音频正在准备：等它完成，避免 _start_play 用空流开跑。
			while _audio_loading:
				await get_tree().process_frame
		return
	_audio_path = path
	_audio_token += 1
	var token := _audio_token
	_audio_loading = true
	# 换曲/换谱先完整停掉播放：只停 BGM 会把原生层里未来 1s 的预排打击音留在
	# 新谱上，播放按钮和预览也会停在“正在播放”。
	_stop_play()
	var resolved := path
	if not path.begins_with("res://") and not path.begins_with("user://") and not path.is_absolute_path() and not _app.chart_path.is_empty():
		resolved = ChartIO.resolve_path(_app.chart_path, path)
	var prepared := resolved
	if MediaIO.is_native_audio(resolved) or FileAccess.file_exists(MediaIO.audio_cache_path(resolved)):
		# 原生格式 / 已有缓存：立刻返回，不阻塞。
		prepared = MediaIO.prepare_audio(resolved)
	else:
		# FLAC / M4A 等要跑 ffmpeg：带进度异步转，编辑界面不冻结。
		_show_import_progress()
		prepared = await MediaIO.prepare_audio_async(resolved, get_tree(), func(ratio: float, seconds: float) -> void:
			_import_progress_text("转码音频：%s" % resolved.get_file(), ratio, seconds))
		_hide_import_progress()
		if token != _audio_token:
			return
	if prepared.is_empty():
		_audio.stream = null
		_audio_loading = false
		_show_toast("音频不可用：%s" % MediaIO.last_error, "warning")
		return
	var base := ChartIO.audio_stream_from_path(prepared)
	_audio.stream = base if base is AudioStream else null
	_audio.pitch_scale = 1.0
	_audio_loading = false
	# 音频长度是「谱面终点」的唯一可信来源：加载到就写进谱面，
	# 老谱面不用重新导入也能得到正确的尾部上限。
	if _app != null and _app.chart != null and base != null:
		var length_ms := base.get_length() * 1000.0
		if length_ms > 0.0 and absf(_app.chart.audio_length_ms() - length_ms) > 1.0:
			_app.chart.editor["audio_length_ms"] = length_ms
			_app.status_changed.emit()
	print("[audio] editor ", prepared, " -> ", _audio.stream, " bus=", _audio.bus)
	if _audio.stream == null:
		_show_toast("音频不可用：预览使用系统时钟。", "warning")


func _sync_tools() -> void:
	for key in _tool_buttons.keys():
		_tool_buttons[key].button_pressed = (_app.tool == key)


## 打开别的谱面 / 切难度 / 切标签是换文档，不是编辑：先停播放，再让新的
## chart_changed 去重建音效表。旧的原生预排音由 _stop_play → stop_all 清掉。
func _on_chart_replaced() -> void:
	_sb_import_token += 1
	_stop_play()


func _on_chart_changed() -> void:
	_last_activity_ms = Time.get_ticks_msec()
	if _preview != null and _app != null and _preview_chart_ref != _app.chart:
		_preview_chart_ref = _app.chart
		_preview.invalidate_storyboard()
	_ensure_audio()
	# 小节线 N / 轨道吸附跟谱走：切标签页后顶栏要显示新谱的值。
	if _app != null and _app.chart != null:
		if _beat_subdiv_edit != null and not _beat_subdiv_edit.has_focus() \
				and _beat_subdiv_edit.text != str(_app.beat_subdivisions):
			_beat_subdiv_edit.text = str(_app.beat_subdivisions)
			_set_beat_subdivision_error(false)
		if _rail_snap_check != null:
			_rail_snap_check.set_pressed_no_signal(_app.rail_snap)
	_build_sfx_events()
	if _playing and _app != null:
		_reanchor_editor_sfx(_app.playhead_beat)
	_update_transport()
	_update_status()


func _on_chart_live_changed() -> void:
	_update_transport()
	_update_status()


## 环编辑提交只更新运输条/状态；不重建 SFX 表和音符缓存。
func _on_ring_changed() -> void:
	_last_activity_ms = Time.get_ticks_msec()
	_update_transport()
	_update_status()


func _on_playhead_changed(_beat: float) -> void:
	# 播放头在动就说明有人在用（拖动/播放/跳转），不能进静止档。
	_last_activity_ms = Time.get_ticks_msec()
	_update_transport()


func _on_tool_changed(_tool: String) -> void:
	_sync_tools()
	_update_status()


func _on_cursor_changed(u: float, _valid: bool) -> void:
	_cursor_u = u
	_update_status()


func _on_hover_changed(_u: float, _beat: float) -> void:
	pass


## 环编辑器是全屏覆盖层，第一次点开才建：构建本身 ~0.6s，开机不该付。
func _ensure_ring_workspace() -> void:
	if _ring_workspace != null:
		return
	_ring_workspace = load("res://charter/ring_workspace.gd").new()
	add_child(_ring_workspace)
	_ring_workspace.closed.connect(func() -> void:
		_preview.set_process(true)
		_preview.queue_redraw()
	)
	_ring_workspace.play_toggled.connect(_toggle_play)


func _open_ring_workspace() -> void:
	if _app == null or _app.chart == null:
		return
	_ensure_ring_workspace()
	_app.ring_editor_open = true
	# 工作区是全屏覆盖层；底下那套编辑界面先藏起来，否则每帧还要再画一遍。
	if _main_row != null:
		_main_row.visible = false
	_ring_workspace.open_workspace(_preview, func(preview: Preview3D) -> void:
		var parent := _preview_box
		if parent != null and preview.get_parent() != parent:
			if preview.get_parent() != null:
				preview.get_parent().remove_child(preview)
			parent.add_child(preview)
			preview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
			parent.move_child(preview, parent.get_child_count() - 1)
		preview.ring_edit_mode = false
		_app.ring_editor_open = false
		if _main_row != null:
			_main_row.visible = true
		_app.chart_changed.emit()
		_update_transport(true)
	)


func _set_tool(tool: String) -> void:
	_app.set_tool(tool)
	_sync_tools()
	if tool == "boundary":
		if _app != null and _app.preview_collapsed:
			_set_preview_collapsed(false, false)
		if _preview != null:
			_preview.grab_focus()
			_preview.queue_redraw()
		_show_toast("边界模式：在预览中拖动控制点；双击分段拆分；完整动画按 K 打开环编辑。", "info")
	elif tool == "seek":
		_show_toast("Seek：在画布点选时间放置，再用 W/S 选择朝里/朝外。", "info")
	elif tool == "limit":
		_show_toast("Limit：在画布按住横向拖角度、纵向拖时长（最多 4 拍）。", "info")


func _toggle_play() -> void:
	if _playing:
		_stop_play()
	else:
		_start_play(_app.playhead_beat)


func _start_play(beat: float) -> void:
	if _app == null or _app.chart == null:
		return
	# 倍速音频第一次要等 ffmpeg 生成；加载完再起播，别用旧流或空流开跑。
	await _ensure_audio()
	if _app == null or _app.chart == null:
		return
	_last_beat_int = -1
	_build_sfx_events()
	_playing = true
	_preview.playing = true
	_play_button.text = "❚❚"
	_sync_playback_view()
	_rebase_playback(beat)


## 把播放时钟重新对到 beat：播放中拖动进度条 / 点时间轴都走这里。
## 不重建音效表，所以可以跟着鼠标连续调用。
func _rebase_playback(beat: float) -> void:
	if _app == null or _app.chart == null:
		return
	_play_start_chart_ms = _app.chart.timing.beat_to_chart_ms(beat)
	_play_start_usec = Time.get_ticks_usec()
	_sfx_event_index = _first_sfx_event(beat)
	_sfx_last_beat = beat - 0.001
	if _audio == null or _audio.stream == null:
		_play_clock.start(_play_start_chart_ms, _play_start_usec)
	else:
		_audio.pitch_scale = 1.0
		var from_sec := maxf(0.0, (_play_start_chart_ms - _app.chart.offset_ms) / 1000.0)
		# 拖进度条时每个鼠标事件都重建音频太贵：节流到约 120ms 一次，
		# 画面和墙钟照旧每次 seek 都对齐。
		var now := Time.get_ticks_msec()
		if not _seeking or now - _last_audio_rebase_msec >= 120:
			_last_audio_rebase_msec = now
			_audio_seek_pending = false
			# 音频真的跳了，时钟也重新从目标位置锚定。
			_play_clock.start(_play_start_chart_ms, _play_start_usec)
			# 音频比谱面短（或跳到了音频末尾之后）就别播了，交给墙钟继续推，
			# 否则 play() 立刻 finished，播放会被误停。
			if from_sec < _audio.stream.get_length():
				_audio.play(from_sec)
				# 原生层和音乐一起跳，预排的 at_sec 才有共同的 playhead。
				if _audio.playing:
					_sfx.seek_native(from_sec)
			else:
				_audio.stop()
				_sfx.stop_native()
		else:
			# 节流掉的这次 seek 在松手时补上，否则音频停在最后一次重建的位置。
			_audio_seek_pending = true
	_app.set_playhead(beat)


func _on_seek_requested(beat: float) -> void:
	if _app == null or _app.chart == null:
		return
	if _playing:
		_rebase_playback(beat)
	_update_transport(true)
	_preview.request_playhead_redraw()


## 设备切换后驱动延迟会变：下次 update 重新采样。设备重启也可能把播放器停掉，
## 所以按最后听到的位置重排音源，不让画面继续跑在静音墙钟上。
func _on_audio_device_changed(_device: String) -> void:
	if not _playing:
		return
	_play_clock.reset_latency()
	if _audio != null and _audio.stream != null and _app != null and _app.chart != null:
		_last_audio_rebase_msec = 0
		_rebase_playback(_app.playhead_beat)


## 播放头时间：音频真的在放时用 AudioClock 锚定，否则退回原来的墙钟路径。
## 未锚定（刚 play() 还没出声）也先用墙钟，避免播放头冻在起点。
func _playback_chart_ms(now_usec: int, audio_playing: bool, playback_sec: float, mix_sec: float) -> float:
	if audio_playing:
		var ms := _play_clock.update(now_usec, true, playback_sec, _app.chart.offset_ms,
			_app.effective_latency_sec(), mix_sec)
		if _play_clock.anchored:
			return ms
	return _play_start_chart_ms + float(now_usec - _play_start_usec) / 1000.0


## 进度条拖动 → 拍号。进度条和时间轴共用谱面本身的长度，避免两边刻度不一致。
func _on_seek_fraction(fraction: float) -> void:
	if _app == null or _app.chart == null:
		return
	# seek() 会发 seek_requested，那边已经刷新过运输条，这里不重复。
	_app.seek(clampf(fraction, 0.0, 1.0) * _timeline_total_beats())


func _stop_play() -> void:
	_audio_seek_pending = false
	if _audio != null:
		_audio.stop()
	if _sfx != null:
		_sfx.stop_all()
	_playing = false
	if _preview != null:
		_preview.playing = false
	if _play_button != null:
		_play_button.text = "▶"
	_sync_playback_view()


## 播放滚动模式：翻页 or 钉住播放头。只在播放/拖进度条时钉住，
## 暂停浏览回到“从上往下写入”的方向。
func _sync_playback_view() -> void:
	if _canvas == null:
		return
	_canvas.set_playback_view(String(_app.playback_scroll) if _app != null else "page", _playing or _seeking)


## 停止并重置播放进度：黄线回到 0:00。
func _reset_playhead() -> void:
	_stop_play()
	if _app != null:
		_app.set_playhead(0.0)
	_sync_from_app()


func _on_audio_finished() -> void:
	if not _playing:
		return
	# 音频可能比谱面短（示例谱、纯节拍音轨）。播完别急停播放：
	# _process 里的墙钟会接着推进，到达谱面末尾后自己会停。
	if _app == null or _app.chart == null:
		_stop_play()
		return
	if _app.playhead_beat >= _app.chart_content_end_beats():
		_stop_play()


func _build_sfx_events() -> void:
	_sfx_events.clear()
	if _app == null or _app.chart == null:
		return
	for note in _app.chart.notes:
		match note.type:
			"tap":
				_add_sfx_event(note.beat, "don")
			"hold":
				_add_sfx_event(note.beat, "don")
			"path":
				_add_sfx_event(note.beat, "don")
				# 星星头沿轨迹开始滑动时还有一声启动音；关掉轨迹的 Path 等同 Tap
				# 只响头部，和试玩的 _judge_tap_path 一致。
				if note.show_trail:
					_add_sfx_event(note.slide_start_beat(), "slide")
				_add_sfx_event(note.end_beat, "tail")
			"anchor":
				_add_sfx_event(note.beat, "anchor", 1.0)
			"bell":
				_add_sfx_event(note.beat, "bell")
			"seek":
				_add_sfx_event(note.beat, "bell")
	_sfx_events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["beat"]) < float(b["beat"]))


func _add_sfx_event(beat: float, kind: String, pitch: float = 1.0) -> void:
	_sfx_events.append({"beat": beat, "kind": kind, "pitch": pitch})


func _first_sfx_event(beat: float) -> int:
	var index := 0
	while index < _sfx_events.size() and float(_sfx_events[index]["beat"]) < beat - 0.0001:
		index += 1
	return index


func _fire_editor_sfx(beat: float) -> void:
	# Forward progress can span many beats after a slow frame. Explicit seeks
	# already reset the event index in _rebase_playback; do not drop crossed hits.
	if beat < _sfx_last_beat - 0.001:
		_reanchor_editor_sfx(beat)
		return
	var prescheduled := _editor_pre_scheduled() and _sfx_seek_grace <= 0
	if _sfx_seek_grace > 0:
		_sfx_seek_grace -= 1
	var timing: TimingMap = _app.chart.timing
	var offset_ms: float = _app.chart.offset_ms
	var horizon_ms := INF
	if prescheduled:
		horizon_ms = timing.beat_to_chart_ms(beat) + SFX_PREROLL_MS
	var pushed := 0
	while _sfx_event_index < _sfx_events.size():
		var event: Dictionary = _sfx_events[_sfx_event_index]
		var event_beat := float(event["beat"])
		if event_beat > beat + 0.0001:
			# Future events are only handed over while the native layer is usable;
			# otherwise wait until the playhead actually crosses them.
			if not prescheduled or timing.beat_to_chart_ms(event_beat) > horizon_ms:
				break
			if pushed >= SFX_PREROLL_MAX:
				break
		_sfx_event_index += 1
		if not _sfx_enabled:
			continue
		var kind := String(event["kind"])
		var pitch := float(event.get("pitch", 1.0)) * randf_range(0.99, 1.01)
		if prescheduled:
			if _sfx.play_at(kind, editor_sfx_sec(event_beat, timing, offset_ms), pitch):
				pushed += 1
				continue
		_sfx.play(kind, pitch)
	_sfx_last_beat = beat


## 编辑器预排的 at_sec：事件拍号 → 音乐流秒。事件按 beat 升序，这个值必须单调不降。
static func editor_sfx_sec(beat: float, timing: TimingMap, offset_ms: float) -> float:
	return maxf(0.0, (timing.beat_to_chart_ms(beat) - offset_ms) / 1000.0)


## 预排前提：音乐在放、原速、原生层就绪。拖进度条时原生层还没对准，先走即时。
func _editor_pre_scheduled() -> bool:
	return _playing and not _seeking and _audio != null and _audio.stream != null \
		and _audio.playing and is_equal_approx(_audio.pitch_scale, 1.0) and _sfx.can_schedule()


## 跳转/换谱：清掉还没响的预排，把原生层对到新的音乐位置。
func _reanchor_editor_sfx(beat: float) -> void:
	_sfx_event_index = _first_sfx_event(beat)
	_sfx_last_beat = beat - 0.001
	if not _editor_pre_scheduled():
		return
	var ms: float = _app.chart.timing.beat_to_chart_ms(beat)
	if _sfx.seek_native(maxf(0.0, (ms - _app.chart.offset_ms) / 1000.0)):
		_sfx_seek_grace = 2


## 静止档：前台静置 3s 降到 60fps（操作手感不变，少烧 90% CPU），
## 后台 1.5s 降到 30fps。任何输入/播放/试玩都立刻恢复用户设置的帧率。
func _update_idle_cap() -> void:
	if _app == null or DisplayServer.get_name() == "headless":
		return
	var target := -1
	if _playing or _playtest != null:
		target = -1
	else:
		var idle_ms := Time.get_ticks_msec() - _last_activity_ms
		if not get_window().has_focus():
			if idle_ms >= 1500:
				target = 30
		elif idle_ms >= 3000:
			target = 60
	if target == _idle_cap_fps:
		return
	_idle_cap_fps = target
	if target < 0:
		_app.apply_frame_cap()
	else:
		Engine.max_fps = target


func _process(_delta: float) -> void:
	AsyncChartLoad.reap_stale_jobs()
	_poll_async_open()
	_poll_storyboard_import()
	_update_idle_cap()
	if _app == null or _app.chart == null:
		return
	if _sb_preview_dirty and _preview != null and _preview.is_visible_in_tree() \
			and not _preview_should_suspend():
		_flush_storyboard_preview()
	if _playing:
		var now_usec := Time.get_ticks_usec()
		var audio_playing := _audio != null and _audio.stream != null and _audio.playing
		var playback_sec := _audio.get_playback_position() if audio_playing else 0.0
		var chart_ms := _playback_chart_ms(now_usec, audio_playing, playback_sec,
			AudioServer.get_time_since_last_mix() if audio_playing else 0.0)
		var beat: float = _app.chart.timing.chart_ms_to_beat(chart_ms)
		_app.set_playhead(beat)
		_fire_editor_sfx(beat)
		var beat_int := floori(beat)
		if _metronome and beat_int != _last_beat_int and _beat_label != null:
			_last_beat_int = beat_int
			_beat_label.add_theme_color_override("font_color", UITheme.CORAL)
			create_tween().tween_interval(0.08).finished.connect(func() -> void:
				if _beat_label != null:
					_beat_label.add_theme_color_override("font_color", UITheme.GOLD)
			)
		var storyboard_editor_open := _sb_editor != null and _sb_editor.visible
		if beat >= _app.chart_content_end_beats() + 2.0 and not audio_playing and not storyboard_editor_open:
			_stop_play()


## 进度条、时间标签、时间轴共用同一条时间线：谱面本身的长度。
func _timeline_total_beats() -> float:
	if _app == null or _app.chart == null:
		return 1.0
	return maxf(1.0, _app.chart_limit_beats())


func _update_transport(force: bool = false) -> void:
	if _app == null or _app.chart == null or _time_label == null:
		return
	# 环编辑器是全屏覆盖层，底下这条运输条看不见；拖播放头时不必每帧重排它的文字。
	if _app.ring_editor_open:
		return
	var now := Time.get_ticks_msec()
	if not force and now - _last_transport_msec < 50:
		return
	_last_transport_msec = now
	var total_beats := _timeline_total_beats()
	var total_ms: float = _app.chart.timing.beat_to_chart_ms(total_beats)
	var current_ms: float = _app.chart.timing.beat_to_chart_ms(clampf(_app.playhead_beat, 0.0, total_beats))
	_time_label.text = "%s / %s" % [_format_ms(current_ms), _format_ms(total_ms)]
	_progress.set_progress(_app.playhead_beat / total_beats)
	_beat_label.text = _app.chart.timing.format_beat(_app.playhead_beat)
	_bpm_label.text = "%.1f BPM" % _app.chart.timing.bpm_at(_app.playhead_beat)
	_save_label.text = ("● 未保存" if _app.dirty else "已保存") + ("  %s" % _app.chart_path.get_file() if not _app.chart_path.is_empty() else "")


## 状态栏文字 + 颜色：文字没变就不碰主题。add_theme_color_override 会触发中文
## label 重新排版（实测单次 20ms），而选中/拖动的每个 status_changed 都会走到这里。
func _tint_label(label: Label, color: Color, text: String) -> void:
	if label.text == text and label.get_meta("tint_color", Color(-1, 0, 0, 0)) == color:
		return
	label.text = text
	label.set_meta("tint_color", color)
	label.add_theme_color_override("font_color", color)


func _update_status() -> void:
	_sync_playback_view()
	if _app == null or _app.chart == null:
		return
	_preview.use_3d_ring = _app.use_3d_ring
	_preview.mouse_tilt = _app.mouse_tilt
	if _status_u != null:
		_status_u.text = "角度 %.1f°" % (_cursor_u * 360.0)
		_status_beat.text = "小节 " + _app.chart.timing.format_beat(_app.playhead_beat)
		_status_snap.text = "吸附 " + GridDivisions.label(_app.snap_division) + ("" if _app.time_flows_down else "（反向）")
		_status_sel.text = "选中 %d" % _app.selected_notes.size()
		_status_shape.text = "边界 " + _app.chart.default_shape_id
		if _error_count > 0:
			_tint_label(_status_error, UITheme.RED, "校验 %d 错误" % _error_count)
		elif _warning_count > 0:
			_tint_label(_status_error, UITheme.GOLD, "校验 %d 警告" % _warning_count)
		else:
			_tint_label(_status_error, UITheme.GREEN, "校验通过")
	_update_transport(true)


func _update_validation(issues: Array) -> void:
	_issues = issues
	var errors: Array = Validator.errors(issues)
	var warnings: Array = Validator.warnings(issues)
	_error_count = errors.size()
	_warning_count = warnings.size()
	if _validation_label == null:
		return
	_validation_target = ""
	var shown: Dictionary = {}
	if not errors.is_empty():
		shown = errors[0]
		for issue in errors:
			if String(issue.get("target", "")).begins_with("note:"):
				shown = issue
				break
	elif not warnings.is_empty():
		shown = warnings[0]
	_validation_target = String(shown.get("target", ""))
	if not errors.is_empty():
		_tint_label(_validation_label, UITheme.RED, "● %s" % shown.get("message", ""))
	elif not warnings.is_empty():
		_tint_label(_validation_label, UITheme.GOLD, "● %s" % shown.get("message", ""))
	else:
		_tint_label(_validation_label, UITheme.GREEN, "● 校验通过")
	if not errors.is_empty():
		_show_validation_popup(String(shown.get("message", "")), "error", _validation_target)
	elif not warnings.is_empty():
		_show_validation_popup(String(shown.get("message", "")), "warning", _validation_target)
	else:
		_validation_popup_key = ""
	_update_status()


func _show_validation_popup(message: String, level: String, target: String) -> void:
	if _validation_popup_layer == null or _canvas == null or message.is_empty():
		return
	var key := "%s|%s|%s" % [level, target, message]
	if key == _validation_popup_key:
		return
	_validation_popup_key = key
	var color := UITheme.RED if level == "error" else (UITheme.GOLD if level == "warning" else UITheme.CYAN)
	var rect: Rect2 = _canvas.get_global_rect()
	# Control 没有 to_local：用画布变换的逆把全局坐标换回弹窗层的局部坐标。
	var base: Vector2 = _validation_popup_layer.get_global_transform_with_canvas().affine_inverse() * rect.position
	base.x += maxf(8.0, rect.size.x - UITheme.validation_popup_width(rect.size.x) - 12.0)
	base.y += 12.0
	var y: float = base.y
	for item in _validation_popups:
		var old_panel: PanelContainer = item.get("panel", null)
		if is_instance_valid(old_panel):
			y += old_panel.size.y + VALIDATION_POPUP_GAP
	var panel := PanelContainer.new()
	panel.name = "ValidationMessage"
	panel.custom_minimum_size = Vector2(UITheme.validation_popup_width(rect.size.x), 0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	panel.z_index = 100
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.035, 0.045, 0.06, 0.97)
	style.border_color = color
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.content_margin_left = 8.0
	style.content_margin_right = 8.0
	style.content_margin_top = 5.0
	style.content_margin_bottom = 5.0
	panel.add_theme_stylebox_override("panel", style)
	var label := Label.new()
	label.text = message
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.max_lines_visible = 3
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(label)
	panel.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_jump_to_validation_target(target)
	)
	# 旧消息先让位：浮层最多两条，避免连续编辑时把画布铺满。
	while _validation_popups.size() >= VALIDATION_POPUP_MAX_COUNT:
		var oldest: Dictionary = _validation_popups[0]
		var oldest_panel: PanelContainer = oldest.get("panel", null)
		if is_instance_valid(oldest_panel):
			oldest_panel.queue_free()
		_validation_popups.remove_at(0)
	_validation_popup_layer.add_child(panel)
	panel.reset_size()
	var h := maxf(46.0, panel.get_combined_minimum_size().y)
	panel.size = Vector2(panel.custom_minimum_size.x, h)
	var entry_pos := Vector2(base.x + 46.0, y)
	var target_pos := Vector2(base.x, y)
	panel.position = entry_pos
	panel.modulate.a = 0.0
	var entry := {"panel": panel, "exit": entry_pos, "target": target, "home": target_pos}
	_validation_popups.append(entry)
	var tween := create_tween()
	tween.tween_property(panel, "position", target_pos, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(panel, "modulate:a", 1.0, 0.18)
	tween.tween_interval(maxf(0.0, VALIDATION_POPUP_LIFETIME - 0.22))
	tween.tween_property(panel, "position", entry_pos, 0.24).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tween.parallel().tween_property(panel, "modulate:a", 0.0, 0.24)
	tween.tween_callback(func() -> void: _remove_validation_popup(entry))


func _remove_validation_popup(entry: Dictionary) -> void:
	_validation_popups.erase(entry)
	var panel: PanelContainer = entry.get("panel", null)
	if is_instance_valid(panel):
		panel.queue_free()
	_reflow_validation_popups()


func _reflow_validation_popups() -> void:
	if _validation_popup_layer == null or _canvas == null:
		return
	var rect: Rect2 = _canvas.get_global_rect()
	# Control 没有 to_local：用画布变换的逆把全局坐标换回弹窗层的局部坐标。
	var base: Vector2 = _validation_popup_layer.get_global_transform_with_canvas().affine_inverse() * rect.position
	base.x += maxf(8.0, rect.size.x - UITheme.validation_popup_width(rect.size.x) - 12.0)
	base.y += 12.0
	var y: float = base.y
	for item in _validation_popups:
		var panel: PanelContainer = item.get("panel", null)
		if not is_instance_valid(panel):
			continue
		var target := Vector2(base.x, y)
		item["home"] = target
		var tween := create_tween()
		tween.tween_property(panel, "position", target, 0.18).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		y += panel.size.y + VALIDATION_POPUP_GAP


func _jump_to_validation_target(target_override: String = "") -> void:
	var target := target_override if not target_override.is_empty() else _validation_target
	if _app == null or _app.chart == null or target.is_empty():
		return
	if target.begins_with("note:"):
		var note_id := int(target.substr(5))
		for note in _app.chart.notes:
			if note.id == note_id:
				_app.select_note(note.id)
				_app.seek(note.beat)
				_canvas.grab_focus()
				return
	elif target.begins_with("event:"):
		var event_id := target.substr(6)
		for event in _app.chart.events:
			if event.id == event_id:
				_app.seek(event.start_beat)
				return
	elif target.begins_with("region:"):
		var region_id := int(target.substr(7))
		for region in _app.chart.regions:
			if region.id == region_id:
				_app.select_region(region.id)
				_app.seek(region.start_beat)
				return
	elif target.begins_with("beat:"):
		_app.seek(float(target.substr(5)))


func _on_snap_changed(division: int) -> void:
	if _snap_option == null:
		return
	var index := GridDivisions.index_of(division)
	if _snap_option.selected != index:
		_snap_option.select(index)


func _on_audio_import_requested() -> void:
	_ensure_audio_dialog().popup_centered_ratio(0.8)


func _on_audio_detect_requested(path: String) -> void:
	if path.strip_edges().is_empty():
		_ensure_audio_dialog().popup_centered_ratio(0.8)
		return
	_ensure_song_dialog().open_for(path)


func _on_tab_changed(index: int) -> void:
	if _syncing_tabs or _app == null:
		return
	_app.activate_tab(index)
	_sync_from_app()
	_refresh_tabs()


func _refresh_tabs() -> void:
	if _tabs == null or _app == null:
		return
	_syncing_tabs = true
	_tabs.clear_tabs()
	for i in _app.tabs.size():
		_tabs.add_tab(_app.tab_label(i))
	if _app.active_tab >= 0 and _app.active_tab < _tabs.tab_count:
		_tabs.current_tab = _app.active_tab
	_syncing_tabs = false


func _on_tab_close(index: int) -> void:
	if _app == null or index < 0 or index >= _app.tabs.size():
		return
	var dirty: bool = _app.dirty if index == _app.active_tab else bool(_app.tabs[index].dirty)
	if not dirty:
		_close_tab_now(index)
		return
	_tab_close_index = index
	if _tab_close_dialog == null:
		_tab_close_dialog = ConfirmationDialog.new()
		_tab_close_dialog.title = "关闭标签页"
		_tab_close_dialog.ok_button_text = "保存并关闭"
		_tab_close_dialog.cancel_button_text = "取消"
		_tab_close_dialog.add_button("直接关闭", true, "discard")
		_tab_close_dialog.confirmed.connect(_on_tab_close_save)
		_tab_close_dialog.custom_action.connect(func(action: StringName) -> void:
			if action == &"discard":
				_tab_close_dialog.hide()
				_close_tab_now(_tab_close_index)
		)
		add_child(_tab_close_dialog)
	_tab_close_dialog.dialog_text = "「%s」有未保存的修改。" % _app.tab_label(index).trim_prefix("● ")
	_tab_close_dialog.popup_centered()


func _on_tab_close_save() -> void:
	var index := _tab_close_index
	if index < 0 or _app == null:
		return
	_app.activate_tab(index)
	_sync_from_app()
	_refresh_tabs()
	if _app.chart_path.is_empty() and _app.set_path.is_empty():
		# 没保存过：先让用户选路径，选完再关。
		_save()
		return
	if _app.save_chart():
		_close_tab_now(index)


func _close_tab_now(index: int) -> void:
	if _app == null:
		return
	_tab_close_index = -1
	_app.close_tab(index)
	_sync_from_app()
	_refresh_tabs()


## 把 osu! 的 .osb 和同目录素材搬进 user://，挂到当前谱面上。
## 谱师可以直接用 osu! 的 storyboard 编辑器（或手写 .osb）做完再导进来。
func _import_storyboard_dialog() -> void:
	if _app == null or _app.chart == null:
		_show_toast("先打开一张谱面再导入故事板", "error")
		return
	if _sb_dialog == null:
		_sb_dialog = FileDialog.new()
		_sb_dialog.title = "导入 osu! 故事板 (.osb)"
		_sb_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_sb_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_sb_dialog.filters = PackedStringArray(["*.osb ; osu! storyboard"])
		_sb_dialog.file_selected.connect(_attach_storyboard)
		add_child(_sb_dialog)
	_sb_dialog.popup_centered_ratio(0.7)


## 故事板编辑器：直接在当前谱面上新建 / 修改 storyboard。
func _open_storyboard_editor() -> void:
	if _app == null or _app.chart == null:
		return
	if _sb_editor == null:
		_sb_editor = StoryboardEditorScript.new()
		_sb_editor.saved.connect(_on_storyboard_saved)
		_sb_editor.seek_requested.connect(_on_storyboard_seek)
		_sb_editor.edited.connect(_on_storyboard_edited)
		_sb_editor.play_requested.connect(_on_storyboard_play)
		_sb_editor.pause_requested.connect(_on_storyboard_pause)
		_sb_editor.mute_changed.connect(_set_sb_preview_silent)
		_sb_editor.opening.connect(_on_storyboard_opened)
		_sb_editor.opened.connect(_on_storyboard_opened)
		_sb_editor.closed.connect(_on_storyboard_closed)
		add_child(_sb_editor)
	var source: Chart = _app.chart
	await _sb_editor.open_for(source, func() -> bool:
		return _app.chart == source and _playtest == null and not _app.ring_editor_open)


## 全屏工作区：把主编辑区藏起来，并停掉 3D 预览的逐帧重绘/采样。
## 编辑器自己画故事板，隐藏的预览再跑一遍纯属白烧 CPU（实测占掉一截帧时间）。
func _on_storyboard_opened() -> void:
	_sb_preview_suspended = true
	_sb_preview_dirty = false
	if _main_row != null:
		_main_row.visible = false
	_update_preview_suspended()


func _on_storyboard_closed() -> void:
	_stop_play()
	_sb_preview_suspended = false
	if _main_row != null:
		_main_row.visible = true
	if _sb_preview_dirty:
		_flush_storyboard_preview()
	elif _preview != null:
		var board: Storyboard = _preview._storyboard
		if board != null:
			_preview._sb_wide_detected = Preview3D._detect_wide(board)
		_preview.refresh_storyboard_layers()
	_update_preview_suspended()
	_sync_from_app()


## 故事板编辑器用它判断主界面是不是正在播放（双向联动）。
func is_playing() -> bool:
	return _playing


## 编辑器里按播放：用主界面同一条音频时间线，画布才跟得上动画。
func _on_storyboard_play(ms: float, silent: bool) -> void:
	if _app == null or _app.chart == null:
		return
	_set_sb_preview_silent(silent)
	var beat: float = _app.chart.timing.chart_ms_to_beat(maxf(0.0, ms + _app.chart.offset_ms))
	_app.set_playhead(beat)
	_start_play(beat)


func _on_storyboard_pause() -> void:
	_stop_play()
	_set_sb_preview_silent(false)


## 只改播放器自己的音量，不动设置里的母线音量。
func _set_sb_preview_silent(silent: bool) -> void:
	if _audio != null:
		_audio.volume_db = -80.0 if silent else 0.0


## 时间轴拖播放头：直接跳到该时刻，预览跟着动。
func _on_storyboard_seek(ms: float) -> void:
	if _app == null or _app.chart == null:
		return
	# 时间轴是 osb 时间，谱面是 chart 时间：ReDIVE 的 offset 是 -8ms，不能直接当 beat。
	var beat: float = _app.chart.timing.chart_ms_to_beat(maxf(0.0, ms + _app.chart.offset_ms))
	# 播放中拖播放头要把音频时钟一起挪，否则声音和画面对不上。
	if _playing:
		_rebase_playback(beat)
	else:
		_app.set_playhead(beat)


## 编辑器里改了东西（还没存盘）：把编辑中的 board 直接塞给预览，边拖边看。
## 故事板全屏打开时预览是隐藏挂起的，此时只标脏，关闭时统一重建一次；
## 预览可见时按帧合并，避免每个鼠标事件都遍历全部 sprite/command。
func _on_storyboard_edited() -> void:
	if _sb_editor == null or _app == null or _app.chart == null or _preview == null:
		return
	if _preview_should_suspend() or (_preview.is_inside_tree() and not _preview.is_visible_in_tree()):
		_sb_preview_dirty = true
		return
	if _preview.is_inside_tree():
		var frame := Engine.get_process_frames()
		if _sb_edit_applied_frame == frame:
			_sb_preview_dirty = true
			return
		_sb_edit_applied_frame = frame
	_sb_preview_dirty = false
	_apply_storyboard_preview_edit()


## 预览可见（或未挂起）时把当前编辑器 board 同步给预览并重建索引。
func _apply_storyboard_preview_edit() -> void:
	if _sb_editor == null or _app == null or _app.chart == null or _preview == null:
		return
	var board = _sb_editor._board
	if board == null:
		return
	var dir := String(_sb_editor._dir)
	if dir.is_empty():
		dir = String(_app.chart.metadata.get("storyboard", ""))
	_preview._storyboard = board
	_preview._storyboard_chart = _app.chart
	_preview._storyboard_dir = dir
	_preview._storyboard_replaces_background = board.replaces_background(
		String(_app.chart.metadata.get("background", "")))
	_preview._sb_waiting_dir = ""
	_preview._sb_wide_detected = Preview3D._detect_wide(board)
	_preview._sb_paths.clear()
	_preview._sb_all_textures_cached = false
	_preview._sb_priority_ms = INF
	_preview._sb_sample_ms = -1.0e9
	_preview._sb_queued_ms = -1.0e9
	_preview._sb_render_items = []
	_preview._sb_layer_items.clear()
	_preview._sb_native_draw = false
	_preview._sb_layer_indices.clear()
	_preview._storyboard.warm_native()
	_preview._build_storyboard_native_draw()
	_preview._refresh_background_layering()
	_preview.refresh_storyboard_layers()


func _flush_storyboard_preview() -> void:
	if not _sb_preview_dirty or _preview_should_suspend():
		return
	_sb_preview_dirty = false
	_apply_storyboard_preview_edit()


func _on_storyboard_saved(path: String) -> void:
	if _app == null:
		return
	_app.begin_edit()
	_app.chart.metadata["storyboard"] = path.get_base_dir()
	_app.finish_edit()
	# 第二次保存到同一目录时，缓存里还是上一版解析结果，预览会停在旧画面。
	Preview3D.invalidate_storyboard_source(path.get_base_dir())
	if _preview != null:
		_preview._storyboard = null
		_preview._storyboard_chart = null
		if _sb_preview_suspended or _preview_should_suspend():
			# 编辑器全屏时预览挂着：省掉一遍后台解析和重画，关闭时直接把编辑中的 board 同步过去。
			_sb_preview_dirty = true
			_show_toast("故事板已保存：%s" % path.get_file(), "info")
			return
		_preview._ensure_storyboard(_app.chart)
		_preview._refresh_background_layering()
		if _preview._overlay != null:
			_preview._overlay.queue_redraw()
		# 五个故事板层一起重画：只重画背景层会让前景/覆盖层停在上一版。
		_preview.refresh_storyboard_layers()
	_sb_preview_dirty = false
	_show_toast("故事板已保存：%s" % path.get_file(), "info")


func _attach_storyboard(osb_path: String) -> void:
	if _app == null or _app.chart == null:
		return
	var target := "user://storyboards/%s" % osb_path.md5_text().substr(0, 10)
	var job := StoryboardImportJob.new()
	job.token = _sb_import_token + 1
	_sb_import_token = job.token
	job.chart = _app.chart
	job.source = osb_path
	job.target = target
	if not is_inside_tree():
		# 无树测试/工具同步调用：和以前一样当场返回结果。
		_storyboard_import_worker(job)
		_apply_storyboard_import(job)
		return
	job.task = WorkerThreadPool.add_task(_storyboard_import_worker.bind(job), false, "storyboard import")
	_sb_import_jobs.append(job)
	_show_toast("正在导入故事板：%s…" % osb_path.get_file(), "info")


## 后台线程：读/解析 .osb + 把同目录（含一级子目录）图片拍平复制进目标目录。
## Worker 里不碰节点/资源，只做文件 IO 和纯数据解析。
static func _storyboard_import_worker(job: StoryboardImportJob) -> void:
	var text := FileAccess.get_file_as_string(job.source)
	if text.is_empty():
		job.result = {"error": "读不到 %s" % job.source}
		return
	var board := Storyboard.parse(text, job.source.get_file())
	if board.sprites.is_empty():
		job.result = {"error": "这个 .osb 里没有 sprite"}
		return
	var dir := job.source.get_base_dir()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(job.target))
	# 素材：osb 同目录（含 sb/ 这类子目录）里的所有图片，按文件名拍平。
	var copied := 0
	for file_name in DirAccess.get_files_at(dir):
		if not _is_storyboard_image(file_name):
			continue
		if _copy_file(dir + "/" + file_name, job.target + "/" + file_name):
			copied += 1
	for sub_dir in DirAccess.get_directories_at(dir):
		var sub_path := dir + "/" + sub_dir
		for file_name in DirAccess.get_files_at(sub_path):
			if not _is_storyboard_image(file_name):
				continue
			if _copy_file(sub_path + "/" + file_name, job.target + "/" + file_name):
				copied += 1
	_copy_file(job.source, job.target + "/storyboard.osb")
	job.result = {"sprites": board.sprites.size(), "copied": copied}


func _poll_storyboard_import() -> void:
	if _sb_import_jobs.is_empty():
		return
	for i in range(_sb_import_jobs.size() - 1, -1, -1):
		var job := _sb_import_jobs[i] as StoryboardImportJob
		if not WorkerThreadPool.is_task_completed(job.task):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		job.task = -1
		_sb_import_jobs.remove_at(i)
		if job.token != _sb_import_token:
			continue
		_apply_storyboard_import(job)


func _apply_storyboard_import(job: StoryboardImportJob) -> void:
	var err := String(job.result.get("error", ""))
	if not err.is_empty():
		_show_toast(err, "error")
		return
	if _app == null or _app.chart == null or _app.chart != job.chart:
		return
	var target := job.target
	Preview3D.invalidate_storyboard_source(target)
	_app.begin_edit()
	_app.chart.metadata["storyboard"] = target
	_app.finish_edit()
	if _preview != null:
		_preview._storyboard_chart = null
		_preview._ensure_storyboard(_app.chart)
		_preview._refresh_background_layering()
		if _preview._overlay != null:
			_preview._overlay.queue_redraw()
		_preview.refresh_storyboard_layers()
	_show_toast("故事板已导入：%d 个对象 / %d 张图" % [
		int(job.result.get("sprites", 0)), int(job.result.get("copied", 0))], "info")


static func _is_storyboard_image(file_name: String) -> bool:
	var ext := file_name.get_extension().to_lower()
	return ext in ["png", "jpg", "jpeg", "webp", "bmp"]


static func _copy_file(from: String, to: String) -> bool:
	var data := FileAccess.get_file_as_bytes(from)
	if data.is_empty():
		return false
	var handle := FileAccess.open(to, FileAccess.WRITE)
	if handle == null:
		return false
	handle.store_buffer(data)
	handle.close()
	return true


func _on_import_osz_selected(path: String, include_video: bool = true, star_hints: Dictionary = {}) -> void:
	# 转谱：把来源里的所有难度转好，作为一个新标签页打开，不覆盖当前谱面。
	if _app == null:
		return
	_app.ensure_tab()
	if star_hints.is_empty():
		# 本地 .osz 没有星数：用 BeatmapSetID 去镜像站查一次（离线/失败就按文件顺序）
		var set_id := OsuIO.read_beatmap_set_id(path)
		if set_id > 0:
			_show_toast("读取难度星数…", "info")
			star_hints = await OsuIO.fetch_star_hints(set_id)
	if not _app.open_import_source(path, star_hints):
		_app.restore_active_tab()
		_show_toast("导入失败：%s" % _import_error_text(), "error")
		return
	if not include_video:
		# osu 详情页选了「不带视频」：先清掉再转码，别为不要的视频干活。
		_drop_import_video()
	await _prepare_import_media()
	var count: int = _app.difficulties.size()
	var title: String = _app.set_path.get_file().get_basename()
	if title.is_empty():
		title = "导入"
	_app.add_tab_from_current(title)
	_sync_from_app()
	_refresh_tabs()
	_show_report("转谱完成：%d 个难度已放进新标签页「%s」，顶部可以切换难度。" % [count, title])


## 「不带视频」：解绑所有难度的 BGA，并删掉导入目录里的视频副本（源 .osz 不动）。
func _drop_import_video() -> void:
	if _app == null:
		return
	var removed := 0
	for entry in _app.difficulties:
		var chart: Chart = entry.get("chart", null)
		if chart == null or chart.video_path.is_empty():
			continue
		var path := chart.video_path
		chart.video_path = ""
		removed += 1
		if path.begins_with("user://imports/"):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if removed > 0:
		_app.save_set_file()


## 导入时先把 BGA / 需要转码的音频转好：带百分比进度，UI 不冻结。
## 预览也会自己异步转码，但那里没有进度条；这里先转完，打开就是成品。
func _prepare_import_media() -> void:
	if _app == null or _app.difficulties.is_empty():
		return
	var videos: Array[String] = []
	var audios: Array[String] = []
	for entry in _app.difficulties:
		var chart: Chart = entry.get("chart", null)
		if chart == null:
			continue
		var video := chart.video_path
		if not video.is_empty() and not ChartIO.can_decode_video_directly(video) and not FileAccess.file_exists(MediaIO.video_cache_path(video)) and not videos.has(video):
			videos.append(video)
		var audio := chart.audio_path
		if audio.begins_with("user://imports/simai_zip_") and audio.get_extension().to_lower() != "ogg" and not audios.has(audio):
			audios.append(audio)
	if videos.is_empty() and audios.is_empty():
		return
	var total := videos.size() + audios.size()
	var done := 0
	_show_import_progress()
	var tree := get_tree()
	for video in videos:
		var label := "转码 BGA %d/%d：%s" % [done + 1, total, video.get_file()]
		_import_progress_text(label, 0.0, 0.0)
		await MediaIO.prepare_video_async(video, tree, func(ratio: float, seconds: float) -> void:
			_import_progress_text(label, ratio, seconds))
		done += 1
	for audio in audios:
		var label := "转码音频 %d/%d：%s" % [done + 1, total, audio.get_file()]
		_import_progress_text(label, 0.0, 0.0)
		var prepared := await MediaIO.prepare_audio_async(audio, tree, func(ratio: float, seconds: float) -> void:
			_import_progress_text(label, ratio, seconds))
		done += 1
		if prepared.is_empty():
			continue
		for entry in _app.difficulties:
			var chart: Chart = entry.get("chart", null)
			if chart != null and chart.audio_path == audio:
				chart.audio_path = prepared
	_hide_import_progress()
	_app.save_set_file()


## 解析阶段能放进 Worker 的入口：单谱 JSON、工程集(set.json)、三文件套组、.lbp。
## 旧 .tmc / main.json 工程还要写 set.json 并删旧文件，保持同步。
func _can_async_open(path: String) -> bool:
	return AsyncChartLoad.can_open(path)


func _begin_async_open(path: String) -> void:
	if _load_task == null:
		_load_task = AsyncChartLoad.new()
	# 连续打开时由 AsyncChartLoad 记下最后一张，旧结果按 token 丢弃。
	_load_task.begin(path)
	_load_show_at_msec = Time.get_ticks_msec() + 120
	if _load_label != null:
		_load_label.text = "正在解析 %s…" % path.get_file()
	if _load_bar != null:
		_load_bar.value = 0.0


func _poll_async_open() -> void:
	if _load_task == null:
		return
	var done: int = _load_task.poll()
	if done == 0:
		if _load_overlay == null and Time.get_ticks_msec() >= _load_show_at_msec:
			_ensure_load_overlay()
			_load_overlay.visible = true
		if _load_bar != null:
			_load_bar.value = _load_task.progress() * 100.0
		return
	var task := _load_task
	_load_task = null
	if _load_overlay != null:
		_load_overlay.visible = false
	if done == 2:
		_show_toast("打开失败：%s" % task.error, "error")
		_app.restore_active_tab()
		return
	match task.kind:
		AsyncChartLoad.KIND_PROJECT:
			if not _app.apply_project(task.path, task.data):
				_app.restore_active_tab()
				return
		AsyncChartLoad.KIND_SET:
			if not _app.apply_set_file(task.path, task.data):
				_app.restore_active_tab()
				return
		AsyncChartLoad.KIND_LBP:
			# 素材解包是 I/O，留在主线程，保证切难度时音频已经就位。
			LBPIO.unpack_package(task.path, String(task.data.get("base", "")), task.data.get("files", []))
			if not _app.apply_package(task.path, task.data):
				_app.restore_active_tab()
				return
		_:
			# 单谱 / 三文件套组：解析结果就是一张 Chart。
			_app.set_chart(task.chart, task.path)
	_app.add_tab_from_current()
	_sync_from_app()
	_refresh_tabs()
	if task.kind == AsyncChartLoad.KIND_CHART or task.kind == AsyncChartLoad.KIND_THREE:
		_show_toast("已打开 %s" % task.path.get_file())


func _ensure_load_overlay() -> void:
	if _load_overlay != null:
		return
	_load_overlay = Control.new()
	_load_overlay.name = "LoadOverlay"
	_load_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_load_overlay.visible = false
	add_child(_load_overlay)
	_load_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.05, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_load_overlay.add_child(dim)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_load_overlay.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.06, 0.08, 0.97)
	sb.border_color = Color(1, 1, 1, 0.12)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(18)
	panel.add_theme_stylebox_override("panel", sb)
	panel.custom_minimum_size = Vector2(380, 0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	_load_label = UITheme.style_label(Label.new(), 13, UITheme.INK)
	_load_label.text = "正在解析…"
	box.add_child(_load_label)
	_load_bar = ProgressBar.new()
	_load_bar.max_value = 100.0
	_load_bar.show_percentage = false
	_load_bar.custom_minimum_size = Vector2(344, 8)
	box.add_child(_load_bar)


func _show_import_progress() -> void:
	if _import_progress == null:
		_import_progress = AcceptDialog.new()
		_import_progress.title = "媒体处理"
		_import_progress.min_size = Vector2i(460, 150)
		# 进度条只是告知，不抢独占焦点：否则试玩/设置对话框开着时会报
		# "already has another exclusive child"。
		_import_progress.exclusive = false
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 12)
		_import_progress.add_child(box)
		_import_progress_label = Label.new()
		_import_progress_label.text = "准备转码…"
		box.add_child(_import_progress_label)
		_import_progress_bar = ProgressBar.new()
		_import_progress_bar.max_value = 100.0
		_import_progress_bar.show_percentage = true
		_import_progress_bar.custom_minimum_size = Vector2(420, 24)
		box.add_child(_import_progress_bar)
		_import_progress.get_ok_button().visible = false
		add_child(_import_progress)
	_import_progress.popup_centered(Vector2i(460, 150))
	_import_progress_bar.visible = true
	_import_progress_bar.value = 0.0


func _import_progress_text(label: String, ratio: float, seconds: float) -> void:
	if _import_progress_label == null:
		return
	_import_progress_label.text = "%s，已转 %d 秒" % [label, int(maxf(0.0, seconds))]
	if _import_progress_bar != null:
		# 音频拿不到时长时只显示已转秒数，别把进度条钉在 0%。
		_import_progress_bar.visible = ratio >= 0.0
		if ratio >= 0.0:
			_import_progress_bar.value = clampf(ratio, 0.0, 1.0) * 100.0


func _hide_import_progress() -> void:
	if _import_progress != null:
		_import_progress.hide()


func _import_error_text() -> String:
	if not OsuIO.last_error.is_empty():
		return OsuIO.last_error
	return SimaiIO.last_error


func _on_import_difficulty_selected(position: int) -> void:
	if _app == null:
		return
	if _app.switch_difficulty(position):
		_sync_from_app()
		_show_toast("已切换到难度：%s" % _app.difficulty_name(position), "info")


func _refresh_import_difficulty() -> void:
	if _import_diff == null:
		return
	var names: Array[String] = _app.difficulty_names() if _app != null else []
	var show: bool = names.size() >= 1
	if _import_diff_label != null:
		_import_diff_label.visible = show
	_import_diff.visible = show
	if not show:
		return
	_import_diff.clear()
	for name in names:
		_import_diff.add_item(name)
	_import_diff.select(clampi(_app.difficulty_index, 0, maxi(0, names.size() - 1)))


## 同一首歌多难度：复制当前谱面成一个新难度（随后按 Ctrl+S 一起保存）。
func _add_difficulty_copy() -> void:
	_open_add_difficulty(true)


## 新建空白难度：同曲同音频同 BPM 同边界动画，但不带音符。
func _add_difficulty_blank() -> void:
	_open_add_difficulty(false)


func _open_add_difficulty(copy_current: bool) -> void:
	if _app == null or _app.chart == null:
		return
	_build_add_difficulty_dialog()
	_add_difficulty_clone = copy_current
	_add_difficulty_dialog.title = "添加难度（复制当前）" if copy_current else "添加难度（空白）"
	_add_difficulty_picker.edit.text = ""
	_add_difficulty_picker.edit.placeholder_text = "留空自动命名"
	_add_difficulty_dialog.popup_centered()


func _build_add_difficulty_dialog() -> void:
	if _add_difficulty_dialog != null:
		return
	_add_difficulty_dialog = ConfirmationDialog.new()
	# 先入树：里面的中文 Label 之后才不用在整棵子树入树时同步排版。
	add_child(_add_difficulty_dialog)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	_add_difficulty_dialog.add_child(box)
	var hint := Label.new()
	hint.text = "复制当前谱面的全部内容；空白难度只保留曲目信息、音频/视频、BPM 和边界动画。"
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", UITheme.MUTED)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# 对话框弹出前宽度是 0，自动换行会把最小高度算成整屏；先给它目标宽度。
	hint.custom_minimum_size = Vector2(360, 0)
	box.add_child(hint)
	_add_difficulty_picker = DifficultyPicker.new()
	box.add_child(_add_difficulty_picker)
	_add_difficulty_dialog.confirmed.connect(func() -> void:
		if _app == null or _app.chart == null:
			return
		var name := _add_difficulty_picker.edit.text.strip_edges()
		var index: int = _app.add_difficulty_copy(name) if _add_difficulty_clone else _app.add_difficulty_blank(name)
		if index < 0:
			_show_toast("添加难度失败", "error")
			return
		_sync_from_app()
		_show_toast("已新增难度 %s（Ctrl+S 会保存整组）" % _app.difficulty_name(index), "info")
	)
	_add_difficulty_dialog.ok_button_text = "创建"
	_add_difficulty_dialog.cancel_button_text = "取消"


func _build_difficulty_dialogs() -> void:
	if _difficulty_edit != null:
		return
	_difficulty_edit = ConfirmationDialog.new()
	add_child(_difficulty_edit)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	_difficulty_edit.add_child(box)
	var name_row := HBoxContainer.new()
	box.add_child(name_row)
	var name_label := Label.new()
	name_label.text = "名字"
	UITheme.style_mono(name_label, 11, UITheme.MUTED)
	name_row.add_child(name_label)
	_difficulty_name_edit = LineEdit.new()
	_difficulty_name_edit.custom_minimum_size = Vector2(240, 24)
	name_row.add_child(_difficulty_name_edit)
	var stars_row := HBoxContainer.new()
	box.add_child(stars_row)
	var stars_label := Label.new()
	stars_label.text = "星数"
	UITheme.style_mono(stars_label, 11, UITheme.MUTED)
	stars_row.add_child(stars_label)
	_difficulty_stars_spin = SpinBox.new()
	_difficulty_stars_spin.min_value = 0.0
	_difficulty_stars_spin.max_value = 20.0
	_difficulty_stars_spin.step = 0.1
	_difficulty_stars_spin.custom_minimum_size = Vector2(100, 24)
	stars_row.add_child(_difficulty_stars_spin)
	var stars_hint := Label.new()
	stars_hint.text = "0 = 未知"
	UITheme.style_mono(stars_hint, 10, UITheme.MUTED)
	stars_row.add_child(stars_hint)
	_difficulty_edit.confirmed.connect(func() -> void:
		if _app == null or _app.difficulties.is_empty():
			return
		var index := clampi(_app.difficulty_index, 0, _app.difficulties.size() - 1)
		var name := _difficulty_name_edit.text.strip_edges()
		if not name.is_empty():
			_app.rename_difficulty(index, name)
		_app.set_difficulty_stars(index, _difficulty_stars_spin.value)
		_sync_from_app()
	)
	_difficulty_edit.ok_button_text = "应用"
	_difficulty_edit.cancel_button_text = "取消"

	_difficulty_confirm = ConfirmationDialog.new()
	_difficulty_confirm.confirmed.connect(func() -> void:
		if _app == null or _difficulty_delete_index < 0:
			return
		if _app.remove_difficulty(_difficulty_delete_index):
			_sync_from_app()
			_show_toast("已删除难度", "info")
		_difficulty_delete_index = -1
	)
	add_child(_difficulty_confirm)
	_difficulty_confirm.title = "删除难度"
	_difficulty_confirm.ok_button_text = "删除"
	_difficulty_confirm.cancel_button_text = "取消"


func _open_difficulty_edit(edit_name: bool) -> void:
	if _app == null or _app.difficulties.is_empty():
		_show_toast("还没有难度组：先用「复制当前难度」或「新建空白难度」建一个", "warning")
		return
	_build_difficulty_dialogs()
	var index := clampi(_app.difficulty_index, 0, _app.difficulties.size() - 1)
	var entry: Dictionary = _app.difficulties[index]
	_difficulty_name_edit.text = String(entry.get("name", ""))
	var stars := float(entry.get("stars", -1.0))
	_difficulty_stars_spin.value = maxf(0.0, stars)
	_difficulty_edit.title = "重命名难度（%d / %d）" % [index + 1, _app.difficulties.size()] if edit_name \
		else "设置星数（%d / %d）" % [index + 1, _app.difficulties.size()]
	_difficulty_edit.popup_centered()
	if edit_name:
		_difficulty_name_edit.grab_focus()
		_difficulty_name_edit.select_all()
	else:
		_difficulty_stars_spin.get_line_edit().grab_focus()


func _delete_difficulty() -> void:
	if _app == null or _app.difficulties.size() <= 1:
		_show_toast("至少保留一个难度", "warning")
		return
	_build_difficulty_dialogs()
	_difficulty_delete_index = clampi(_app.difficulty_index, 0, _app.difficulties.size() - 1)
	_difficulty_confirm.dialog_text = "删除难度「%s」？不会动其它难度。" % _app.difficulty_name(_difficulty_delete_index)
	_difficulty_confirm.popup_centered()


func _move_difficulty(delta: int) -> void:
	if _app == null or _app.difficulties.size() < 2:
		return
	if not _app.move_difficulty(_app.difficulty_index, delta):
		return
	_sync_from_app()
	_show_toast("难度顺序已调整（%d / %d）" % [_app.difficulty_index + 1, _app.difficulties.size()], "info")



func _import_osz(path: String, difficulty_index: int) -> void:
	if _app.import_osz(path, difficulty_index):
		_sync_from_app()
		_show_report(_app.last_import_report)


func _import_maimai(path: String, difficulty_index: int) -> void:
	if _app.import_maimai(path, difficulty_index):
		_sync_from_app()
		_show_report(_app.last_import_report)


func _show_report(text: String) -> void:
	if _report_dialog == null or text.is_empty():
		return
	# 在线浏览器还开着时再弹报告，两个 AcceptDialog 会抢独占焦点（日志报错）。
	if _chart_browser != null:
		_chart_browser.hide()
	if _osu_browser != null:
		_osu_browser.hide()
	_report_dialog.dialog_text = text
	_report_dialog.popup_centered_ratio(0.62)


func _show_toast(message: String, level: String = "info") -> void:
	if _toast_label == null:
		return
	_toast_label.text = message
	_toast_label.add_theme_color_override("font_color", UITheme.RED if level == "error" else (UITheme.GOLD if level == "warning" else UITheme.CYAN))
	if _toast_timer != null:
		_toast_timer.start()


func _show_group_hint(group_id: int, screen_pos: Vector2) -> void:
	if _group_hint_popup == null:
		_group_hint_popup = PopupPanel.new()
		_group_hint_popup.transient = true
		_group_hint_label = Label.new()
		_group_hint_label.custom_minimum_size = Vector2(180, 44)
		_group_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_group_hint_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		UITheme.style_mono(_group_hint_label, 12, UITheme.INK)
		_group_hint_popup.add_child(_group_hint_label)
		add_child(_group_hint_popup)
	_group_hint_label.text = "该音符属于组 %d" % group_id
	_group_hint_popup.popup(Rect2i(Vector2i(screen_pos) + Vector2i(14, 14), Vector2i(190, 48)))


func _format_ms(ms: float) -> String:
	var value := maxi(0, int(ms))
	var minutes := value / 60000
	var seconds := (value % 60000) / 1000
	var millis := value % 1000
	return "%02d:%02d.%03d" % [minutes, seconds, millis]


func _on_menu(id: int) -> void:
	match id:
		65:
			_check_updates_now()
		26:
			_open_settings()
		52:
			_open_calibration()
		0:
			_ensure_new_dialog().popup_centered_ratio(0.62)
		1:
			_ensure_open_dialog().popup_centered_ratio(0.75)
		2:
			_save()
		3:
			_ensure_save_dialog().popup_centered_ratio(0.75)
		16:
			_add_difficulty_copy()
		58:
			_add_difficulty_blank()
		59:
			_open_difficulty_edit(true)
		60:
			_open_difficulty_edit(false)
		61:
			_delete_difficulty()
		62:
			_move_difficulty(-1)
		63:
			_move_difficulty(1)
		4:
			_app.load_autosave()
			_sync_from_app()
		6:
			_ensure_import_dialog().popup_centered_ratio(0.75)
		8:
			_ensure_import_dir_dialog().popup_centered_ratio(0.75)
		9:
			_ensure_audio_dialog().popup_centered_ratio(0.75)
		19:
			if _inspector != null:
				_inspector.open_video_picker()
		15:
			_ensure_chart_browser().popup_centered_ratio(0.8)
		28:
			_import_storyboard_dialog()
		29:
			_open_storyboard_editor()
		18:
			_ensure_osu_browser().popup_centered_ratio(0.8)
		57:
			_import_replay_dialog()
		7:
			_ensure_lbp_dialog().popup_centered_ratio(0.75)
		5:
			get_tree().quit()
		10:
			_app.undo_chart()
			_sync_from_app()
		11:
			_app.redo_chart()
			_sync_from_app()
		12:
			_canvas._delete_selection()
		13:
			_app.clear_selection()
		14:
			_canvas._select_visible()
		20:
			_app.set_hud_visible(not _app.hud_visible)
			_preview.show_hud = _app.hud_visible
		21:
			_app.debug_overlay = not _app.debug_overlay
			_preview.show_debug = _app.debug_overlay
		25:
			_app.set_time_flows_down(not _app.time_flows_down)
		23, 37, 38, 39:
			_open_ring_workspace()
		24:
			_inspector.current_tab = 3
		27:
			_preview.show_storyboard = not _preview.show_storyboard
			_app.show_storyboard = _preview.show_storyboard
			_app.save_settings()
			_preview._refresh_background_layering()
			_preview.set_storyboard_visible(_preview.show_storyboard)
			_preview._overlay.queue_redraw()
			_show_toast("故事板：%s" % ("显示" if _preview.show_storyboard else "隐藏"), "info")
		30, 31, 32, 33, 34, 35, 36:
			_set_tool(["tap", "hold", "path", "seek", "anchor", "bell", "limit"][id - 30])
		40:
			_show_toast("形变事件在「视图 → 环编辑」里做：复制成 B 再拖时间轴。", "info")
		41:
			_set_tool("limit")
		50:
			_open_playtest_setup(false)
		51:
			_open_playtest_setup(true)
	_update_status()


func _save() -> void:
	if _app == null or _app.chart == null:
		return
	# 旧格式（单 .json / 用户 .set.json / 谱面包）先另存为工程文件夹；转谱临时套组原位更新。
	var target: String = _app.chart_path if not _app.chart_path.is_empty() else _app.set_path
	var staged_import: bool = target.to_lower().ends_with(".set.json") and target.begins_with("user://sets/") \
		and not ChartIO.is_project_path(target)
	if target.is_empty() or (not ChartIO.is_project_path(target) and not staged_import):
		_ensure_save_dialog().popup_centered_ratio(0.75)
		return
	_app.save_chart()
	_sync_from_app()


## 拖拽文件的分类（扩展名 → 处理方式）。
static func dropped_kind(path: String) -> String:
	match path.get_extension().to_lower():
		"lbp", "json", "tmc":
			return "chart"
		"osz", "zip", "txt":
			return "import"
		"replay":
			return "replay"
		"osb":
			return "storyboard"
	return "unsupported"


## 桌面拖拽：谱面 / 谱面包 / osu 或舞萌来源 / 回放 / 故事板。
func _on_files_dropped(files: PackedStringArray) -> void:
	if files.is_empty() or _app == null:
		return
	# 一次只处理第一个：拖一堆谱面进来会同时开十几个标签页。
	var path := String(files[0])
	if DirAccess.dir_exists_absolute(path):
		if _open_chart_path(path):
			return
		var maidata := path.path_join("maidata.txt")
		if FileAccess.file_exists(maidata):
			_on_import_osz_selected(maidata)
			return
		_show_toast("拖入的文件夹里没有谱面或 maidata.txt", "warning")
		return
	if not FileAccess.file_exists(path):
		_show_toast("文件不存在：%s" % path, "error")
		return
	match dropped_kind(path):
		"chart":
			if not _open_chart_path(path):
				_show_toast("打不开 %s：%s" % [path.get_file(), ChartIO.last_error], "error")
		"import":
			_on_import_osz_selected(path)
		"replay":
			_open_replay_file(path)
		"storyboard":
			if _app.chart == null:
				_show_toast("先打开一张谱面，再拖入 .osb 故事板", "error")
			else:
				_attach_storyboard(path)
		_:
			_show_toast("不支持的文件类型：%s" % path.get_file(), "warning")


## 打开拖进来的谱面 / 谱面包（和「文件 → 打开」走同一条路）。
func _open_chart_path(path: String) -> bool:
	return _request_open(path)


## 同一个文件已经开着时先问：切过去 / 仍然新开 / 取消。
## 返回 true 表示这次点击已经处理（没弹窗时直接返回打开结果）。
func _request_open(path: String) -> bool:
	if _app == null:
		return false
	var index: int = _app.find_open_tab(path)
	if index < 0:
		return _open_chart_now(path)
	if index == _app.active_tab:
		_show_toast("这张谱面已经在当前标签页里打开了", "info")
		return true
	_pending_open_path = path
	_pending_open_tab = index
	_ensure_reopen_dialog()
	_reopen_dialog.dialog_text = "「%s」已经打开。\n切过去接着编辑，或者再开一个副本（两个标签保存时会互相覆盖）。" % _app.tab_label(index).trim_prefix("● ")
	_reopen_dialog.popup_centered()
	return true


func _ensure_reopen_dialog() -> void:
	if _reopen_dialog != null:
		return
	_reopen_dialog = ConfirmationDialog.new()
	_reopen_dialog.title = "这张谱面已经打开"
	_reopen_dialog.ok_button_text = "切换到该标签"
	_reopen_dialog.cancel_button_text = "取消"
	_reopen_dialog.add_button("仍然新开（保存会互相覆盖）", true, "duplicate")
	_reopen_dialog.confirmed.connect(func() -> void:
		if _pending_open_tab >= 0:
			_on_tab_changed(_pending_open_tab)
		_pending_open_tab = -1
		_pending_open_path = ""
	)
	_reopen_dialog.custom_action.connect(func(action: StringName) -> void:
		if action == &"duplicate":
			var path := _pending_open_path
			_pending_open_tab = -1
			_pending_open_path = ""
			_reopen_dialog.hide()
			_open_chart_now(path)
	)
	_reopen_dialog.canceled.connect(func() -> void:
		_pending_open_tab = -1
		_pending_open_path = ""
	)
	add_child(_reopen_dialog)


func _open_chart_now(path: String) -> bool:
	_app.ensure_tab()
	if _can_async_open(path):
		_begin_async_open(path)
		return true
	if not _app.load_chart(path):
		_app.restore_active_tab()
		return false
	_app.add_tab_from_current()
	_sync_from_app()
	_refresh_tabs()
	return true


func _open_calibration(return_to: String = "") -> void:
	_calibration_return = return_to
	if _app == null:
		return
	if _calibration_dialog == null:
		_calibration_dialog = CalibrationDialog.new()
		_calibration_dialog.setup(_app)
		_calibration_dialog.closed.connect(func() -> void:
			if _playtest_offset != null:
				_playtest_offset.value = float(_app.playtest_offset_ms)
			if _playtest_latency != null:
				_playtest_latency.value = float(_app.audio_latency_ms)
			var target := _calibration_return
			_calibration_return = ""
			if target == "settings":
				_open_settings()
			elif target == "playtest":
				_open_playtest_setup(_playtest_from_start)
		)
		add_child(_calibration_dialog)
	if _playtest_dialog != null:
		_playtest_dialog.hide()
	if _settings_dialog != null:
		_settings_dialog.hide()
	_calibration_dialog.open()


## 当前难度的星级；只在多难度套组里有，单独打开的谱面返回 -1。
func _current_level() -> float:
	if _app == null or _app.difficulty_index < 0 or _app.difficulty_index >= _app.difficulties.size():
		return -1.0
	return float((_app.difficulties[_app.difficulty_index] as Dictionary).get("stars", -1.0))


func _open_playtest_setup(from_start: bool) -> void:
	if _app == null or _app.chart == null:
		return
	_playtest_from_start = from_start
	if _playtest_dialog == null:
		_build_playtest_dialog()
	# 试玩中从暂停菜单打开时，确认键是"完成"而不是"开始"。
	if _playtest != null:
		# 试玩中打开：只能应用设置并返回。
		_playtest_dialog.ok_button_text = "完成"
		if _playtest_start_button != null:
			_playtest_start_button.visible = false
	else:
		_playtest_dialog.ok_button_text = "继续游玩"
		if _playtest_start_button != null:
			_playtest_start_button.visible = true
	_playtest_rate.value = _rate
	_playtest_flow.value = _app.flow_scale
	if _playtest_cursor != null:
		_playtest_cursor.value = _app.cursor_scale
	if _playtest_offset != null:
		_playtest_offset.value = float(_app.playtest_offset_ms)
	if _playtest_dynamic != null:
		_playtest_dynamic.button_pressed = bool(_app.dynamic_offset)
	if _playtest_auto != null:
		_playtest_auto.button_pressed = bool(_app.playtest_auto)
	if _playtest_mouse != null:
		_playtest_mouse.button_pressed = bool(_app.mouse_keys)
	if _playtest_perfect_fx != null:
		_playtest_perfect_fx.button_pressed = bool(_app.show_perfect_fx)
	if _playtest_timing_detail != null:
		_playtest_timing_detail.button_pressed = bool(_app.show_timing_detail)
	if _playtest_track_particles != null:
		_playtest_track_particles.button_pressed = bool(_app.show_track_particles)
	if _playtest_latency != null:
		_playtest_latency.value = float(_app.audio_latency_ms)
	if _playtest_mirror != null:
		# 选项是延迟加的，selected 也要延迟，否则首次打开会落回“关闭”。
		_playtest_mirror.set_deferred("selected", maxi(0, ["off", "lr", "rot180"].find(_app.playtest_mirror)))
	if _playtest_bias != null:
		_playtest_bias.text = "上次平均偏差 %+.1fms" % float(_app.last_bias_ms)
	_sync_volume_sliders()
	_playtest_dialog.popup_centered(Vector2i(520, 640))


## 统一设置窗口：画质 / 界面 / 音频 / 校准。视图菜单只留显示开关。
func _open_settings() -> void:
	if _app == null:
		return
	# 另一个 AcceptDialog 还开着时直接 popup 会抢独占焦点（引擎报
	# "parent window already has another exclusive child"），先收掉已知弹窗。
	if _playtest_dialog != null:
		_playtest_dialog.hide()
	if _report_dialog != null:
		_report_dialog.hide()
	if _import_progress != null:
		_import_progress.hide()
	if _update_dialog != null:
		_update_dialog.hide()
	if _calibration_dialog != null:
		_calibration_dialog.hide()
	if _settings_dialog == null:
		_settings_dialog = AcceptDialog.new()
		_settings_dialog.min_size = Vector2i(560, 680)
		# 先让弹窗进树：里面的 OptionButton 之后 add_item 才不用同步排版（50ms/条）。
		add_child(_settings_dialog)
		_settings_dialog.title = "设置"
		_settings_dialog.ok_button_text = "关闭"
		var scroll := ScrollContainer.new()
		scroll.custom_minimum_size = Vector2(520, 600)
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_settings_dialog.add_child(scroll)
		var box := VBoxContainer.new()
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_theme_constant_override("separation", 10)
		scroll.add_child(box)
		_build_quality_rows(box)
		box.add_child(HSeparator.new())
		_build_hud_rows(box)
		box.add_child(HSeparator.new())
		_build_audio_rows(box)
		box.add_child(HSeparator.new())
		_build_cache_rows(box)
		box.add_child(HSeparator.new())
		_build_calibration_rows(box)
		box.add_child(HSeparator.new())
		_build_update_rows(box)
		# 设置弹窗打开时压低正在播放的 BGM；关闭即恢复（统一混音才有这条效果链）。
		_settings_dialog.visibility_changed.connect(func() -> void:
			if _playtest != null:
				_playtest.set_audio_ducked(_settings_dialog.visible))
	_refresh_view_menu()
	_sync_volume_sliders()
	_settings_dialog.popup_centered_ratio(0.72)
	_refresh_audio_rows()


func _build_audio_rows(parent: Control) -> void:
	var title := Label.new()
	title.text = "音频"
	title.add_theme_font_size_override("font_size", 12)
	parent.add_child(title)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 4)
	parent.add_child(grid)
	# 输出设备：立即切换；名字存进设置，下次启动恢复。
	var dev_label := Label.new()
	dev_label.text = "输出设备"
	dev_label.add_theme_font_size_override("font_size", 11)
	grid.add_child(dev_label)
	_audio_device_option = OptionButton.new()
	_audio_device_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_audio_device_option.allow_reselect = true
	_audio_device_option.tooltip_text = "立即切换输出设备；拔掉设备后自动退回系统默认"
	_audio_device_option.item_selected.connect(func(index: int) -> void:
		_app.apply_audio_device(String(_audio_device_option.get_item_metadata(index))))
	grid.add_child(_audio_device_option)
	# 实测延迟：驱动报告、时钟真正扣掉的值。
	var real_label := Label.new()
	real_label.text = "实测延迟"
	real_label.add_theme_font_size_override("font_size", 11)
	grid.add_child(real_label)
	_audio_latency_label = Label.new()
	_audio_latency_label.add_theme_font_size_override("font_size", 11)
	_audio_latency_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_audio_latency_label.tooltip_text = "驱动实际报告的输出延迟。系统会把过小的缓冲抬到自己的下限"
	grid.add_child(_audio_latency_label)
	# 输出延迟：0 = 用驱动值；>0 = 强制覆盖。
	var lat_label := Label.new()
	lat_label.text = "手动延迟"
	lat_label.add_theme_font_size_override("font_size", 11)
	grid.add_child(lat_label)
	var lat := SpinBox.new()
	lat.min_value = 0.0
	lat.max_value = 250.0
	lat.step = 1.0
	lat.suffix = "ms"
	lat.value = float(_app.audio_latency_ms)
	lat.tooltip_text = "0 = 用驱动报告值；>0 = 强制覆盖。驱动明显不准时才手动填"
	lat.value_changed.connect(func(value: float) -> void:
		_app.audio_latency_ms = clampf(value, 0.0, 250.0)
		_app.save_settings()
	)
	grid.add_child(lat)
	# 音频缓冲按采样数（device period）选；引擎只收毫秒，写盘时换算，重启生效。
	var buf_label := Label.new()
	buf_label.text = "音频缓冲"
	buf_label.add_theme_font_size_override("font_size", 11)
	buf_label.tooltip_text = "这是输出缓冲，不是校准延迟；写进 override.cfg，重启后生效"
	grid.add_child(buf_label)
	_audio_buffer_option = OptionButton.new()
	_audio_buffer_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_audio_buffer_option.tooltip_text = "设备 period（采样数）。越小延迟越低，但可能爆音"
	var option_rate := maxi(AudioServer.get_mix_rate(), 1)
	for frames in [64, 128, 256, 512, 1024, 2048]:
		_audio_buffer_option.add_item("%d 帧 (%.1fms)" % [frames, float(frames) * 1000.0 / option_rate])
		_audio_buffer_option.set_item_metadata(_audio_buffer_option.item_count - 1, frames)
	_audio_buffer_option.item_selected.connect(func(index: int) -> void:
		_app.set_audio_buffer_frames(int(_audio_buffer_option.get_item_metadata(index)))
		_refresh_audio_rows())
	grid.add_child(_audio_buffer_option)
	grid.add_child(Control.new())
	_audio_buffer_hint = Label.new()
	_audio_buffer_hint.add_theme_font_size_override("font_size", 11)
	_audio_buffer_hint.add_theme_color_override("font_color", UITheme.MUTED)
	_audio_buffer_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_audio_buffer_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	grid.add_child(_audio_buffer_hint)
	# Linux 才有第二个后端：PipeWire 兼容层（PulseAudio）或 ALSA 直连。
	if OS.get_name() == "Linux":
		var back_label := Label.new()
		back_label.text = "音频后端"
		back_label.add_theme_font_size_override("font_size", 11)
		grid.add_child(back_label)
		_audio_backend_option = OptionButton.new()
		_audio_backend_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_audio_backend_option.tooltip_text = "写进 override.cfg，重启后生效；ALSA 不经过 PipeWire 的缓冲"
		grid.add_child(_audio_backend_option)
		for name in ["自动", "PulseAudio", "ALSA"]:
			_audio_backend_option.add_item(name)
		var backend_index := ["", "PulseAudio", "ALSA"].find(_app.audio_backend)
		_audio_backend_option.select(backend_index if backend_index >= 0 else 0)
		_audio_backend_option.item_selected.connect(func(index: int) -> void:
			_app.set_audio_backend(["", "PulseAudio", "ALSA"][index]))
	_fill_audio_devices()
	# 暂停压低音乐：音量 25% + 300Hz 低通，只在统一混音的效果链里生效。
	var duck_label := Label.new()
	duck_label.text = "暂停压低音乐"
	duck_label.add_theme_font_size_override("font_size", 11)
	grid.add_child(duck_label)
	var duck := CheckButton.new()
	duck.text = "25% 音量 + 300Hz 低通"
	duck.tooltip_text = "暂停菜单或设置弹窗打开时压低 BGM；只有统一混音（audio/engine=unified）有这条效果链"
	duck.button_pressed = bool(_app.audio_duck)
	duck.toggled.connect(func(value: bool) -> void:
		_app.audio_duck = value
		_app.save_settings()
	)
	grid.add_child(duck)
	# 音符开头音效：只换 tap / Hold 头 / Path 头用的采样。
	_sfx_head_label = _add_sfx_file_row(grid, "开头音效",
			"替换 tap / Hold 头 / Path 头的打击音（wav / ogg / mp3 / flac）；尾音和锚点不变",
			_pick_custom_sfx,
			func() -> void:
				if _app.set_hit_sfx_custom_head(""):
					_refresh_sfx_head_label())
	_refresh_sfx_head_label()
	# Path 启动音：星星可以开始划的那一下提示音（slide），和开头音效分开选。
	_sfx_slide_label = _add_sfx_file_row(grid, "Path 启动音",
			"替换星星可以开始划时的提示音（wav / ogg / mp3 / flac）",
			_pick_slide_sfx,
			func() -> void:
				if _app.set_path_sfx_custom(""):
					_refresh_sfx_slide_label())
	_refresh_sfx_slide_label()


## 设备列表可能在运行中变化（插拔耳机），每次打开设置都重填一遍。
func _fill_audio_devices() -> void:
	if _audio_device_option == null:
		return
	var devices := AudioServer.get_output_device_list()
	if devices.is_empty():
		devices = PackedStringArray(["Default"])
	_audio_device_option.clear()
	for name in devices:
		_audio_device_option.add_item(name)
		_audio_device_option.set_item_metadata(_audio_device_option.item_count - 1, name)
	var current := AudioServer.get_output_device()
	for i in _audio_device_option.item_count:
		if String(_audio_device_option.get_item_metadata(i)) == current:
			_audio_device_option.select(i)
			break


func _audio_latency_text() -> String:
	var rate := maxi(AudioServer.get_mix_rate(), 1)
	var frames: int = _app.period_frames(_app.audio_buffer_ms, rate)
	if _app.audio_latency_ms > 0.0:
		return "手动 %dms（覆盖驱动）" % int(_app.audio_latency_ms)
	var driver := AudioServer.get_output_latency() * 1000.0
	if driver <= 0.0:
		return "驱动未报告，按缓冲 %d 帧补偿" % frames
	return "%.1fms（缓冲 %d 帧）" % [driver, frames]


## 设置页的有效值：period / 平台倍数估算的队列 / mix_rate。校准延迟是另一个旋钮。
func _audio_buffer_text(rate: int) -> String:
	var frames: int = _app.period_frames(_app.audio_buffer_ms, rate)
	var mult: int = _app.buffer_queue_multiplier(AudioServer.get_driver_name())
	var queue := frames * mult
	var text := "period %d 帧 (%.1fms) · 队列 ≈ %d× = %d 帧 (%.1fms) · mix_rate %dHz" % [
			frames, float(frames) * 1000.0 / rate, mult, queue,
			float(queue) * 1000.0 / rate, rate]
	var running_ms := int(ProjectSettings.get_setting("audio/driver/output_latency", 15))
	if running_ms != _app.audio_buffer_ms:
		text += "\n当前运行 %d 帧，重启后生效" % _app.period_frames(running_ms, rate)
	return text


func _refresh_audio_rows() -> void:
	_fill_audio_devices()
	if _audio_latency_label != null:
		_audio_latency_label.text = _audio_latency_text()
	if _audio_buffer_option == null:
		return
	var rate := maxi(AudioServer.get_mix_rate(), 1)
	var effective: int = _app.period_frames(_app.audio_buffer_ms, rate)
	for i in _audio_buffer_option.item_count:
		if int(_audio_buffer_option.get_item_metadata(i)) == effective:
			_audio_buffer_option.select(i)
	_audio_buffer_hint.text = _audio_buffer_text(rate)


## 设置窗口里一行「标签 + 当前文件名 + 选择… + 恢复默认」，返回显示文件名的 Label。
func _add_sfx_file_row(grid: GridContainer, title: String, tooltip: String,
		on_pick: Callable, on_reset: Callable) -> Label:
	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", 11)
	grid.add_child(label)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var path_label := Label.new()
	path_label.add_theme_font_size_override("font_size", 11)
	path_label.add_theme_color_override("font_color", UITheme.MUTED)
	path_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	path_label.clip_text = true
	row.add_child(path_label)
	var pick := Button.new()
	UITheme.defer_text(pick, "选择…")
	pick.tooltip_text = tooltip
	pick.pressed.connect(on_pick)
	row.add_child(pick)
	var reset := Button.new()
	UITheme.defer_text(reset, "恢复默认")
	reset.pressed.connect(on_reset)
	row.add_child(reset)
	grid.add_child(row)
	return path_label


## 选一个音频文件当「音符开头」音效（tap / Hold 头 / Path 头）；文件复制进 user://sfx/。
func _pick_custom_sfx() -> void:
	_pick_sfx_file("选择音符开头音效", func(path: String) -> void:
		_app.set_hit_sfx_custom_head(path)
		_refresh_sfx_head_label())


## 选一个音频文件当「Path 启动音」（slide）；文件复制进 user://sfx/。
func _pick_slide_sfx() -> void:
	_pick_sfx_file("选择 Path 启动音", func(path: String) -> void:
		_app.set_path_sfx_custom(path)
		_refresh_sfx_slide_label())


func _pick_sfx_file(title: String, apply: Callable) -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.wav,*.ogg,*.mp3,*.flac ; 音频"])
	dialog.title = title
	dialog.file_selected.connect(func(path: String) -> void:
		apply.call(path)
		dialog.queue_free()
	)
	dialog.canceled.connect(func() -> void: dialog.queue_free())
	add_child(dialog)
	dialog.popup_centered_ratio(0.55)


func _refresh_sfx_head_label() -> void:
	if _sfx_head_label == null or _app == null:
		return
	var path: String = _app.hit_sfx_custom_head
	_sfx_head_label.text = _sfx_head_text(path)
	_sfx_head_label.tooltip_text = path if not path.is_empty() else "未选择时使用内置 don / path。"


func _refresh_sfx_slide_label() -> void:
	if _sfx_slide_label == null or _app == null:
		return
	var path: String = _app.path_sfx_custom
	_sfx_slide_label.text = _sfx_slide_text(path)
	_sfx_slide_label.tooltip_text = path if not path.is_empty() else "未选择时使用内置 slide 提示音。"


func _sfx_head_text(path: String) -> String:
	if path.is_empty():
		return "内置（don / path）"
	# 文件被手动删掉时如实说明：HitSfx 会退回内置音。
	if not FileAccess.file_exists(path):
		return "%s（文件缺失，使用内置音）" % path.get_file()
	return path.get_file()


func _sfx_slide_text(path: String) -> String:
	if path.is_empty():
		return "内置（slide）"
	if not FileAccess.file_exists(path):
		return "%s（文件缺失，使用内置音）" % path.get_file()
	return path.get_file()


# ---------------------------------------------------------------- 自动更新

func _setup_updater() -> void:
	_updater = Updater.new()
	_updater.name = "Updater"
	add_child(_updater)
	_updater.state_changed.connect(func(_state: String, message: String) -> void:
		if _update_status_label != null and is_instance_valid(_update_status_label):
			_update_status_label.text = message
	)
	_updater.progress_changed.connect(_on_update_progress)
	_updater.update_ready.connect(func(info: Dictionary) -> void:
		_pending_update = info
		_refresh_update_dialog()
	)
	# 上次已经下载好但没重启：启动时把按钮直接换成「重启完成更新」。
	if _updater.staged_update_exists():
		_pending_update = _updater.staged_info()


## 启动后静默检查：开关关着、非导出成品、24 小时内查过，都直接跳过。
func _maybe_check_updates() -> void:
	if _updater == null or _app == null:
		return
	if not _updater.is_supported() or not bool(_app.auto_update):
		return
	var now := int(Time.get_unix_time_from_system() * 1000.0)
	if now - int(_app.update_last_check_ms) < Updater.CHECK_INTERVAL_MS:
		return
	_app.update_last_check_ms = now
	_app.save_settings()
	var info := await _updater.check()
	if not bool(info.get("ok", false)) or not bool(info.get("newer", false)):
		return
	_pending_update = info
	_ensure_update_dialog()
	_refresh_update_dialog()
	_update_dialog.popup_centered(Vector2i(560, 460))


func _check_updates_now() -> void:
	if _updater == null:
		return
	_ensure_update_dialog()
	# 窗口关掉又打开：检查/下载已经在跑，只把当前状态显示回来。
	if _update_checking:
		_update_status_label.text = "正在检查更新…"
		_update_dialog.popup_centered(Vector2i(560, 460))
		return
	if _updater.is_downloading():
		_refresh_update_dialog()
		_update_dialog.popup_centered(Vector2i(560, 460))
		return
	_pending_update = {}
	if not _updater.is_supported():
		_update_notes.text = "只有导出的成品才能自动更新。\n源码运行时请用 git pull 更新。"
		_update_status_label.text = "当前运行的是源码（编辑器模式）"
		_update_action.disabled = true
		_update_dialog.popup_centered(Vector2i(560, 360))
		return
	_app.update_last_check_ms = int(Time.get_unix_time_from_system() * 1000.0)
	_app.save_settings()
	_update_action.disabled = true
	_update_notes.text = "正在向 GitHub 查最新版本…"
	_refresh_update_dialog()
	_update_dialog.popup_centered(Vector2i(560, 460))
	_update_checking = true
	var info := await _updater.check()
	_update_checking = false
	_update_action.disabled = false
	if not bool(info.get("ok", false)):
		_update_status_label.text = "检查失败"
		_update_notes.text = "%s\n\n网络不通、GitHub 限流都会这样，稍后再试。" % String(info.get("error", "未知错误"))
		return
	_pending_update = info
	_refresh_update_dialog()


func _ensure_update_dialog() -> void:
	if _update_dialog != null:
		return
	_update_dialog = AcceptDialog.new()
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(520, 0)
	box.add_theme_constant_override("separation", 10)
	_update_dialog.add_child(box)
	_update_status_label = Label.new()
	_update_status_label.add_theme_font_size_override("font_size", 14)
	box.add_child(_update_status_label)
	_update_notes = RichTextLabel.new()
	_update_notes.bbcode_enabled = false
	_update_notes.fit_content = false
	_update_notes.scroll_active = true
	_update_notes.custom_minimum_size = Vector2(520, 240)
	_update_notes.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_update_notes)
	_update_progress = ProgressBar.new()
	_update_progress.max_value = 100.0
	_update_progress.custom_minimum_size = Vector2(0, 8)
	_update_progress.visible = false
	box.add_child(_update_progress)
	_update_action = Button.new()
	_update_action.pressed.connect(_on_update_action)
	box.add_child(_update_action)
	add_child(_update_dialog)
	_update_dialog.title = "检查更新"
	_update_dialog.ok_button_text = "关闭"


func _refresh_update_dialog() -> void:
	if _update_dialog == null:
		return
	var staged: bool = _updater != null and _updater.staged_update_exists()
	# 下载中（窗口关掉又打开）只把进度显示回来，不允许再点出第二个下载。
	if not staged and _updater != null and _updater.is_downloading():
		_update_status_label.text = "正在下载更新…"
		_update_action.text = "正在下载…"
		_update_action.disabled = true
		_update_progress.visible = true
		return
	var current := "%s（build %d）" % [_app.APP_VERSION, _app.APP_BUILD]
	var build := int(_pending_update.get("build", 0))
	var tag := String(_pending_update.get("tag", ""))
	if _pending_update.is_empty():
		_update_status_label.text = "当前版本 %s" % current
		_update_action.text = "检查更新"
		_update_action.disabled = false
	elif staged:
		_update_status_label.text = "更新已下载（build %d），重启后生效" % build
		_update_action.text = "重启完成更新"
		_update_action.disabled = false
	elif bool(_pending_update.get("newer", false)):
		var mb := float(_pending_update.get("size", 0)) / 1048576.0
		_update_status_label.text = "当前 %s → 新版本 %s（%.1f MB）" % [current, tag, mb]
		_update_action.text = "下载并安装"
		_update_action.disabled = false
	else:
		_update_status_label.text = "已经是最新版本（%s）" % current
		_update_action.text = "重新检查"
		_update_action.disabled = false
	var notes := String(_pending_update.get("notes", "")).strip_edges()
	if not notes.is_empty():
		if notes.length() > 1600:
			notes = notes.substr(0, 1600) + "…"
		_update_notes.text = notes


func _on_update_action() -> void:
	if _update_action == null or _updater == null:
		return
	if _updater.is_downloading():
		return
	if _updater.staged_update_exists():
		_update_action.disabled = true
		if not _updater.apply_and_restart():
			_update_action.disabled = false
			_show_toast(_updater.last_error, "error")
		return
	# 已经是最新版 / 检查结果不完整时，按钮只负责重新检查，不能下载同一个包。
	if not Updater.wants_download(_pending_update):
		_check_updates_now()
		return
	_update_action.disabled = true
	_update_progress.visible = true
	_update_progress.value = 0.0
	var ok := await _updater.download_and_stage(_pending_update)
	_update_progress.visible = false
	_update_action.disabled = false
	if not ok:
		_update_notes.text = "更新失败：%s\n\n旧版本没有改动，可以直接继续用。" % _updater.last_error
		return
	_refresh_update_dialog()


func _on_update_progress(got: int, total: int) -> void:
	if _update_progress == null or not is_instance_valid(_update_progress):
		return
	if total > 0:
		_update_progress.value = clampf(float(got) / float(total) * 100.0, 0.0, 100.0)
		_update_status_label.text = "正在下载 %s / %s" % [_format_bytes(got), _format_bytes(total)]
	else:
		# 服务器没给 Content-Length 时至少让已下载字节数动起来。
		_update_status_label.text = "正在下载 %s" % _format_bytes(got)


func _build_update_rows(parent: Control) -> void:
	var title := Label.new()
	title.text = "更新"
	title.add_theme_font_size_override("font_size", 12)
	parent.add_child(title)
	var version := Label.new()
	version.text = "当前版本 %s（build %d）" % [_app.APP_VERSION, _app.APP_BUILD]
	version.add_theme_font_size_override("font_size", 11)
	version.add_theme_color_override("font_color", UITheme.MUTED)
	parent.add_child(version)
	var toggle := CheckBox.new()
	UITheme.defer_text(toggle, "启动时检查更新（每天最多一次）")
	toggle.button_pressed = bool(_app.auto_update)
	toggle.tooltip_text = "只有导出的成品会真的下载；源码运行时只提示去 git pull"
	toggle.disabled = _updater == null or not _updater.is_supported()
	toggle.toggled.connect(func(on: bool) -> void:
		_app.auto_update = on
		_app.save_settings()
	)
	parent.add_child(toggle)
	var check := Button.new()
	UITheme.defer_text(check, "立即检查更新…")
	check.pressed.connect(_check_updates_now)
	parent.add_child(check)


func _build_cache_rows(parent: Control) -> void:
	var title := Label.new()
	title.text = "转码 / 变速缓存"
	title.add_theme_font_size_override("font_size", 12)
	parent.add_child(title)
	_cache_label = Label.new()
	_cache_label.add_theme_font_size_override("font_size", 11)
	_cache_label.add_theme_color_override("font_color", UITheme.MUTED)
	parent.add_child(_cache_label)
	_refresh_cache_label()
	var clear := Button.new()
	UITheme.defer_text(clear, "清理转码 / 变速缓存…")
	clear.pressed.connect(func() -> void:
		var dialog := ConfirmationDialog.new()
		dialog.confirmed.connect(func() -> void:
			var freed := MediaIO.clear_cache()
			_refresh_cache_label()
			_show_toast("已清理缓存 %s" % _format_bytes(freed), "info")
		)
		add_child(dialog)
		dialog.title = "清理转码 / 变速缓存"
		dialog.dialog_text = "删除 %s 的 BGA / 音频转码 / 变速音频文件；源文件不动，下次需要时重新生成。要继续吗？" % _format_bytes(MediaIO.cache_size())
		dialog.popup_centered()
		dialog.confirmed.connect(dialog.queue_free)
		dialog.canceled.connect(dialog.queue_free)
	)
	parent.add_child(clear)


func _refresh_cache_label() -> void:
	if _cache_label == null:
		return
	_cache_label.text = "user://media 当前占用 %s；音频转码、变速音频和无解码库时的视频兜底会写这里。" % _format_bytes(MediaIO.cache_size())


func _format_bytes(value: int) -> String:
	if value >= 1024 * 1024 * 1024:
		return "%.1f GB" % (float(value) / (1024.0 * 1024.0 * 1024.0))
	if value >= 1024 * 1024:
		return "%.0f MB" % (float(value) / (1024.0 * 1024.0))
	if value >= 1024:
		return "%.0f KB" % (float(value) / 1024.0)
	return "%d B" % value


func _build_calibration_rows(parent: Control) -> void:
	var title := Label.new()
	title.text = "校准"
	title.add_theme_font_size_override("font_size", 12)
	parent.add_child(title)
	var hint := Label.new()
	hint.text = "跟声音或脉冲点 8 次，写回判定偏移；也可以直接改试玩设置里的偏移。"
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", UITheme.MUTED)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(hint)
	var open_cal := Button.new()
	UITheme.defer_text(open_cal, "打开校准…")
	open_cal.pressed.connect(func() -> void:
		if _settings_dialog != null:
			_settings_dialog.hide()
		_open_calibration("settings")
	)
	parent.add_child(open_cal)


func _build_playtest_dialog() -> void:
	_playtest_dialog = AcceptDialog.new()
	_playtest_dialog.min_size = Vector2i(420, 260)
	# 先让弹窗进树：里面的 Label 之后才不用在整棵子树入树时同步排版。
	add_child(_playtest_dialog)
	_playtest_dialog.title = "试玩设置"
	_playtest_dialog.ok_button_text = "开始"
	# 选项越加越多，内容放进滚动区，小窗口也不会把按钮挤出屏幕。
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(440, 520)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_playtest_dialog.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)

	_playtest_section(box, "游玩")
	_playtest_rate = _playtest_spin_row(box, "倍速", 0.5, 2.0, 0.05, 1.0, "×")
	_playtest_rate.tooltip_text = "只对试玩生效，编辑器试听始终 1×；声音不变调（每个新倍速首次生成缓存）；局中修改在重开本局后生效；只对本次运行有效"
	_playtest_flow = _playtest_spin_row(box, "音符速度", 0.05, 3.0, 0.01, 1.0, "×")
	_playtest_flow.tooltip_text = "音符从出现到该打的时间 = 1 秒 ÷ 这个倍率；和 BPM 无关，越高越快"
	_playtest_cursor = _playtest_spin_row(box, "光标大小", 0.5, 2.0, 0.05, 1.0, "×")
	var mirror_row := HBoxContainer.new()
	mirror_row.add_theme_constant_override("separation", 6)
	var mirror_label := Label.new()
	UITheme.defer_text(mirror_label, "谱面镜像")
	mirror_label.custom_minimum_size = Vector2(64, 0)
	UITheme.style_mono(mirror_label, 12, UITheme.MUTED)
	mirror_row.add_child(mirror_label)
	_playtest_mirror = OptionButton.new()
	_playtest_mirror.tooltip_text = "只翻试玩用的副本：音符与 Limit 红区一起翻，原谱面不变；下一局生效"
	_playtest_mirror.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mirror_row.add_child(_playtest_mirror)
	box.add_child(mirror_row)
	# 中文选项等 OptionButton 进树后再加，否则每条要同步排版 50ms。
	for label in ["关闭", "左右翻转", "旋转 180°"]:
		UITheme.defer_item(_playtest_mirror, label)
	_playtest_auto = CheckBox.new()
	UITheme.defer_text(_playtest_auto, "AUTO 自动演示（游戏内 F8 切换）")
	_playtest_auto.tooltip_text = "自动完美演奏所有音符，用来快速看谱面；结算会标注 AUTO"
	box.add_child(_playtest_auto)
	_playtest_mouse = CheckBox.new()
	UITheme.defer_text(_playtest_mouse, "鼠标左右键算 Tap")
	_playtest_mouse.tooltip_text = "关掉后左右键不参与判定；鼠标移动、滚轮 Seek 照常（暂停菜单也能改）"
	box.add_child(_playtest_mouse)
	_playtest_perfect_fx = CheckBox.new()
	UITheme.defer_text(_playtest_perfect_fx, "显示 PERFECT 特效")
	_playtest_perfect_fx.tooltip_text = "关闭后 PERFECT 命中不再出爆点、环外光扇和碎屑，只留判定字；默认开启"
	box.add_child(_playtest_perfect_fx)
	_playtest_timing_detail = CheckBox.new()
	UITheme.defer_text(_playtest_timing_detail, "显示 FAST / LATE 偏差")
	_playtest_timing_detail.tooltip_text = "非 PERFECT 判定字下面只显示 FAST / LATE，不显示毫秒；默认关闭"
	box.add_child(_playtest_timing_detail)
	_playtest_track_particles = CheckBox.new()
	UITheme.defer_text(_playtest_track_particles, "粒子光效（实验）")
	_playtest_track_particles.tooltip_text = "按下 / 命中光改用粒子层近似 WACCA key beam；悬停光不变。默认关闭"
	box.add_child(_playtest_track_particles)

	box.add_child(HSeparator.new())
	_playtest_section(box, "判定与校准")
	_playtest_offset = _playtest_spin_row(box, "判定偏移", -200.0, 200.0, 1.0, 0.0, "ms")
	_playtest_latency = _playtest_spin_row(box, "输出延迟", 0.0, 250.0, 1.0, 0.0, "ms")
	_playtest_latency.tooltip_text = "0 = 用驱动报告值；>0 = 强制覆盖（可升可降）。驱动明显不准时才手动填"
	_playtest_dynamic = CheckBox.new()
	UITheme.defer_text(_playtest_dynamic, "动态 offset（局内自动校准，≤±50ms）")
	_playtest_dynamic.tooltip_text = "至少 8 次命中后，每次命中按偏差的 5% 自动微调判定偏移"
	box.add_child(_playtest_dynamic)
	_playtest_bias = Label.new()
	_playtest_bias.text = "上次平均偏差 +0.0ms"
	_playtest_bias.add_theme_font_size_override("font_size", 11)
	_playtest_bias.add_theme_color_override("font_color", UITheme.MUTED)
	box.add_child(_playtest_bias)
	var calib_hint := Label.new()
	calib_hint.text = "判定偏移校准在「设置 → 校准」里（8 次点击后自动写回）"
	calib_hint.add_theme_font_size_override("font_size", 11)
	calib_hint.add_theme_color_override("font_color", UITheme.MUTED)
	calib_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(calib_hint)

	box.add_child(HSeparator.new())
	_playtest_section(box, "音频")
	box.add_child(_volume_slider("音乐", "Music"))
	box.add_child(_volume_slider("音效", "SFX"))

	box.add_child(HSeparator.new())
	_playtest_section(box, "更多")
	var open_settings := Button.new()
	UITheme.defer_text(open_settings, "画质 / 界面 / 音频 / 校准设置…")
	open_settings.tooltip_text = "统一设置窗口：画质、界面、音频与校准"
	open_settings.pressed.connect(_open_settings)
	box.add_child(open_settings)
	# 底部只留两种开始方式：继续游玩（播放头）、从头开始玩；
	# 试玩中从暂停菜单打开时只剩「完成」。
	_playtest_start_button = _playtest_dialog.add_button("", true, "start_from_beginning")
	UITheme.defer_text(_playtest_start_button, "从头开始玩")
	_playtest_dialog.confirmed.connect(_begin_playtest_with_settings)
	_playtest_dialog.custom_action.connect(func(action: StringName) -> void:
		if String(action) == "start_from_beginning":
			_playtest_from_start = true
			_playtest_dialog.hide()
			_begin_playtest_with_settings()
	)
	# × 或 Esc 关闭时同样保留设置（只保存，不开始试玩）。
	_playtest_dialog.canceled.connect(_commit_playtest_settings)


func _playtest_section(parent: VBoxContainer, title: String) -> void:
	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_font_override("font", UITheme.bold_font())
	parent.add_child(label)


func _playtest_spin_row(parent: VBoxContainer, label_text: String, lo: float, hi: float, step: float, value: float, suffix: String) -> SpinBox:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(64, 0)
	UITheme.style_mono(label, 12, UITheme.MUTED)
	row.add_child(label)
	var spin := SpinBox.new()
	spin.min_value = lo
	spin.max_value = hi
	spin.step = step
	spin.value = value
	spin.suffix = suffix
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spin)
	return spin


func _begin_playtest_with_settings() -> void:
	_commit_playtest_settings()
	_start_playtest(_playtest_from_start)


## 把试玩设置写回 _app 并落盘。确认按钮和右上角 × 都走这里，
## 否则用 × / Esc 关掉对话框时设置会退回默认值。
func _commit_playtest_settings() -> void:
	if _app == null:
		return
	_rate = _playtest_rate.value
	_preview.set_background_brightness(float(_app.background_brightness) / 100.0)
	if _playtest != null and _playtest._preview != null:
		_playtest._preview.set_background_brightness(float(_app.background_brightness) / 100.0)
	if _playtest_latency != null:
		_app.audio_latency_ms = clampf(_playtest_latency.value, 0.0, 250.0)
	_app.flow_scale = _playtest_flow.value
	if _playtest_cursor != null:
		_app.cursor_scale = clampf(_playtest_cursor.value, 0.5, 2.0)
	if _playtest_offset != null:
		_app.playtest_offset_ms = _playtest_offset.value
	if _playtest_dynamic != null:
		_app.dynamic_offset = _playtest_dynamic.button_pressed
	if _playtest_auto != null:
		_app.playtest_auto = _playtest_auto.button_pressed
	if _playtest_mouse != null:
		_app.mouse_keys = _playtest_mouse.button_pressed
	if _playtest_perfect_fx != null:
		_app.show_perfect_fx = _playtest_perfect_fx.button_pressed
	if _playtest_timing_detail != null:
		_app.show_timing_detail = _playtest_timing_detail.button_pressed
	if _playtest_track_particles != null:
		_app.show_track_particles = _playtest_track_particles.button_pressed
	if _playtest_mirror != null:
		_app.playtest_mirror = ["off", "lr", "rot180"][clampi(_playtest_mirror.selected, 0, 2)]
	_app.save_settings()
	_preview.flow_scale = _app.flow_scale
	# 编辑器试听始终按原速，试玩倍速只影响 Playtest。
	_preview.playback_rate = 1.0
	_preview.cursor_scale = _app.cursor_scale
	_preview.show_perfect_fx = _app.show_perfect_fx
	_preview.track_glow = _app.track_glow
	_preview.track_particles = _app.show_track_particles
	_preview.request_redraw()
	# 试玩中从暂停菜单改设置：直接应用到正在跑的预览。
	if _playtest != null:
		# 倍速不即时改：写进下一局，重开本局才换速度。
		_playtest.next_playback_rate = _rate
		_playtest._preview.flow_scale = _app.flow_scale
		_playtest._preview.cursor_scale = _app.cursor_scale
		_playtest._preview.show_perfect_fx = _app.show_perfect_fx
		_playtest._preview.track_glow = _app.track_glow
		_playtest.track_particles = _app.show_track_particles
		_playtest._preview.track_particles = _app.show_track_particles
		_playtest._preview.request_redraw()
	if _editor_flow_spin != null:
		_editor_flow_spin.value = _app.flow_scale

## 命令行打开一个 .tmkrpl：载入它记的谱面，然后直接进回放。
## 文件 → 导入 → 回放 (.replay)…
func _import_replay_dialog() -> void:
	var dialog := FileDialog.new()
	dialog.use_native_dialog = true
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.title = "导入回放 (.replay)"
	dialog.add_filter("*.replay", "Tamaki 回放")
	dialog.file_selected.connect(func(path: String) -> void:
		_open_replay_file(path)
		dialog.queue_free())
	dialog.canceled.connect(func() -> void: dialog.queue_free())
	add_child(dialog)
	dialog.popup_centered_ratio(0.7)


func _open_replay_file(path: String) -> void:
	if _app == null:
		return
	var data := Replay.load_from(path)
	if data == null:
		_show_toast("读不出回放文件：%s" % path.get_file(), "error")
		return
	var chart_path := data.chart_path
	if chart_path.is_empty() or not ChartIO.chart_path_exists(chart_path):
		# 导出的谱面包 / 移动过的谱面：回放里可能没有可用路径。
		# 先用当前打开的内容按 hash 匹配，匹配上就直接回放，不让用户去找原路径。
		if _start_replay_on_current(data):
			return
		var recorded := String(data.settings.get("title", ""))
		var version := String(data.settings.get("version", ""))
		var label := recorded if version.is_empty() else "%s [%s]" % [recorded, version]
		_show_toast("回放和当前打开的谱面对不上%s。\n先打开录制时的那张谱面（或对应的 .lbp / 难度套组）再导入回放。" % (
			"" if label.is_empty() else "（录制时是 %s）" % label), "error")
		return
	# 套组 / TMC 工程：按内容 hash 匹配到具体难度，而不是「用当前页面那张谱」。
	if chart_path.to_lower().ends_with(".set.json"):
		_open_replay_from_set(data, chart_path)
		return
	if ChartIO.is_project_path(chart_path):
		_open_replay_from_project(data, chart_path)
		return
	var chart: Chart = ChartIO.load_chart(chart_path)
	if chart == null:
		_show_toast("回放对应的谱面读不出来：%s" % chart_path, "error")
		return
	if not data.chart_hash.is_empty() and data.chart_hash != Replay.hash_chart(chart):
		# 旧回放可能记的是镜像副本的 hash，先反推镜像；推不出来才拒绝。
		var inferred := Replay.infer_mirror(data, chart)
		if inferred.is_empty():
			_show_toast("谱面和录制时不一致（被改过或版本不同），无法回放", "error")
			return
		data.settings["mirror"] = inferred
	_app.set_chart(chart, chart_path, false)
	_sync_from_app()
	_start_replay(data)


## 回放没有可用谱面路径时，在当前文档里按内容 hash 找录制时那张谱。
func _start_replay_on_current(data: Replay) -> bool:
	if _app == null or _app.chart == null:
		return false
	var entries: Array = _app.difficulties
	if not entries.is_empty():
		var matched := Replay.match_chart_entry(entries, data)
		if matched < 0:
			return false
		if not _app.switch_difficulty(matched):
			return false
		_sync_from_app()
		_start_replay(data)
		return true
	if data.chart_hash.is_empty() or data.chart_hash == Replay.hash_chart(_app.chart):
		_start_replay(data)
		return true
	var inferred := Replay.infer_mirror(data, _app.chart)
	if inferred.is_empty():
		return false
	data.settings["mirror"] = inferred
	_start_replay(data)
	return true


## 从难度套组里按 hash 找对应的难度再回放；找不到就报错，不拿别的难度凑合。
## 注意顺序：先只读取套组做匹配，匹配成功才切换编辑器，
## 否则匹配失败时预览已经被换成那张谱了（用户看到的「报了错却打开了别的谱」）。
func _open_replay_from_set(data: Replay, set_path: String) -> void:
	var loaded := ChartIO.load_set(set_path)
	if not bool(loaded.get("ok", false)):
		_show_toast("回放对应的难度套组打不开：%s" % String(loaded.get("error", "")), "error")
		return
	var entries: Array = loaded.get("entries", [])
	var matched := Replay.match_chart_entry(entries, data)
	if matched < 0:
		_show_replay_match_error(data, entries, "难度套组")
		return
	if not _app.open_set_file(set_path):
		_show_toast("回放对应的难度套组打不开：%s" % set_path.get_file(), "error")
		return
	if not _app.switch_difficulty(matched):
		_show_toast("切换到难度 %d 失败" % matched, "error")
		return
	_sync_from_app()
	_start_replay(data)


## TMC 谱面工程可能包含多个难度：先按 hash 找到录制时的那个，再切过去。
func _open_replay_from_project(data: Replay, project_path: String) -> void:
	var loaded := ChartIO.load_project(project_path)
	if not bool(loaded.get("ok", false)):
		_show_toast("回放对应的谱面工程打不开：%s" % String(loaded.get("error", "")), "error")
		return
	var entries: Array = loaded.get("entries", [])
	var matched := Replay.match_chart_entry(entries, data)
	if matched < 0:
		_show_replay_match_error(data, entries, "谱面工程")
		return
	if not _app.open_project(project_path):
		_show_toast("回放对应的谱面工程打不开：%s" % project_path.get_file(), "error")
		return
	if not _app.switch_difficulty(matched):
		_show_toast("切换到难度 %d 失败" % matched, "error")
		return
	_sync_from_app()
	_start_replay(data)


func _show_replay_match_error(data: Replay, entries: Array, container: String) -> void:
	var names: Array[String] = []
	for entry in entries:
		var chart: Chart = (entry as Dictionary).get("chart", null)
		if chart != null:
			names.append(String(chart.metadata.get("version", "?")))
	var want_title := String(data.settings.get("title", ""))
	var want_diff := String(data.settings.get("version", ""))
	var want := want_title if want_diff.is_empty() else ("%s [%s]" % [want_title, want_diff])
	_show_toast("回放对应的难度在%s里找不到%s\n%s里的难度：%s" % [
		container, ("" if want.is_empty() else "（录制时是 %s）" % want), container, ", ".join(names)], "error")


func _start_playtest(from_start: bool) -> void:
	if _app == null or _app.chart == null or _playtest != null or _playtest_validation_pending:
		return
	var source: Chart = _app.chart
	var version: int = source.version
	var requested_beat: float = 0.0 if from_start else _app.playhead_beat
	_playtest_validation_pending = true
	var issues: Array[Dictionary] = await _app.validate_for_playtest(source)
	_playtest_validation_pending = false
	if not is_inside_tree() or _playtest != null:
		return
	if _app.chart != source or source.version != version:
		_show_toast("谱面已变更，请重新启动试玩。", "warning")
		return
	var errors: Array[Dictionary] = Validator.errors(issues)
	if not errors.is_empty():
		_show_toast("先修复 %d 个校验错误再试玩：%s" % [errors.size(), errors[0].get("message", "")], "error")
		return
	_stop_play()
	# The full-screen playtest covers the editor. Suspend its preview and input
	# rather than continuing to render a second 3D scene underneath it.
	_playtest_active = true
	var editor_root := get_node("Root") as Control
	editor_root.hide()
	editor_root.process_mode = Node.PROCESS_MODE_DISABLED
	_update_preview_suspended()
	if _app.quality_preset == "auto" and not _app.auto_quality_measured:
		_app.auto_quality_preset = _app.recommend_quality_tier()
		_app.apply_quality_preset("auto")
	_playtest = load("res://charter/playtest.gd").new()
	_playtest.bench_mode = "--bench" in OS.get_cmdline_user_args()
	_playtest.auto_play = bool(_app.playtest_auto) or "--auto" in OS.get_cmdline_user_args()
	_playtest.next_playback_rate = _rate
	_playtest.mirror_mode = String(_app.playtest_mirror)
	add_child(_playtest)
	_playtest._preview.show_storyboard = _app.show_storyboard
	_playtest._preview.show_storyboard_background = _app.show_storyboard_background
	_playtest._preview.set_background_brightness(float(_app.background_brightness) / 100.0)
	_playtest.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_playtest.setup(source, requested_beat, _app.chart_path, _current_level())
	if not from_start and requested_beat > 0.001 and _playtest.start_beat < 0.001:
		_show_toast("播放头之后没有音符，已从头开始", "warning")
	_playtest.exit_requested.connect(_end_playtest)
	_playtest.settings_requested.connect(_open_settings)
	_playtest.playtest_settings_requested.connect(func() -> void: _open_playtest_setup(false))
	_playtest.replay_requested.connect(func(data: Replay) -> void: _start_replay.call_deferred(data))


## 结算页点「回放本局」：按同一份谱面重开一局，输入全部来自录制。
func _start_replay(data: Replay) -> void:
	if data == null or _app == null or _app.chart == null:
		return
	if _playtest != null:
		# 从结算页直接重开回放：只回收旧试玩，不闪回编辑器预览（避免两套视频管线短暂并存）。
		_retire_playtest()
	# 回放可能是在编辑器正在播放时导入的：不先停掉，编辑器音乐会一直垫在回放下面。
	_stop_play()
	_playtest_active = true
	var editor_root := get_node("Root") as Control
	editor_root.hide()
	editor_root.process_mode = Node.PROCESS_MODE_DISABLED
	_update_preview_suspended()
	if not data.chart_hash.is_empty() and data.chart_hash != Replay.hash_chart(_app.chart):
		# 旧镜像回放的 hash 记的是镜像副本；能反推就按那个镜像播，别弹「被改过」。
		var inferred := Replay.infer_mirror(data, _app.chart)
		if not inferred.is_empty():
			data.settings["mirror"] = inferred
		else:
			_show_toast("谱面在录制之后被改过，回放结果可能和当时不同", "error")
	_playtest = load("res://charter/playtest.gd").new()
	_playtest.replay_source = data
	add_child(_playtest)
	# 回放以前漏了这三项：故事板恒开、暗度恒 0，和首次试玩的画面不一致。
	_playtest._preview.show_storyboard = _app.show_storyboard
	_playtest._preview.show_storyboard_background = _app.show_storyboard_background
	_playtest._preview.set_background_brightness(float(_app.background_brightness) / 100.0)
	_playtest.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_playtest.setup(_app.chart, data.start_beat, _app.chart_path, _current_level())
	_playtest.exit_requested.connect(_end_playtest)
	_playtest.settings_requested.connect(_open_settings)
	_playtest.playtest_settings_requested.connect(func() -> void: _open_playtest_setup(false))
	_playtest.replay_requested.connect(func(next: Replay) -> void: _start_replay.call_deferred(next))


## 立刻让旧试玩的预览停下并释放视频资源，再排队释放节点。
## 不能直接 free()：_end_playtest 往往由试玩自己的 exit_requested 回调进来。
func _retire_playtest() -> void:
	if _playtest == null:
		return
	var old_playtest = _playtest
	_playtest = null
	if old_playtest._preview != null:
		old_playtest._preview.set_suspended(true)
	old_playtest.set_process(false)
	old_playtest.queue_free()


func _end_playtest() -> void:
	_retire_playtest()
	_playtest_active = false
	var editor_root := get_node("Root") as Control
	editor_root.process_mode = Node.PROCESS_MODE_INHERIT
	editor_root.show()
	_update_preview_suspended()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_sync_from_app()


func _input(event: InputEvent) -> void:
	_last_activity_ms = Time.get_ticks_msec()
	if _playtest != null:
		return
	if _calibration_dialog != null and _calibration_dialog.visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var focus := get_viewport().gui_get_focus_owner()
		# 数值框（SpinBox）内部的 LineEdit 不当作"正在打字"，否则它会吃掉空格等全局快捷键。
		var typing := focus is TextEdit
		if focus is LineEdit and not (focus.get_parent() is SpinBox):
			typing = true
		if typing and event.keycode != KEY_F5 and event.keycode != KEY_F6:
			return
		var spin_focus := focus is SpinBox or (focus is LineEdit and focus.get_parent() is SpinBox)
		# A focused numeric field owns the keyboard entirely; shortcuts must not
		# mutate the chart or other fields while the user is typing a value.
		if spin_focus and event.keycode not in [KEY_F5, KEY_F6]:
			return
		# 焦点在时间页的 BPM 列表上时，Delete/Backspace 删 BPM 点，不删选中音符。
		if event.keycode in [KEY_DELETE, KEY_BACKSPACE] and _inspector != null \
				and _inspector.delete_timing_if_focused():
			accept_event()
			return
		# 环编辑器打开时，主画布是隐藏的：Delete/Backspace 不能再删下面那层
		# 仍然存在的选中音符；K 也不能把环编辑器重新打开一遍。
		if _app != null and _app.ring_editor_open and event.keycode in [KEY_DELETE, KEY_BACKSPACE, KEY_K]:
			return
		if _canvas != null and _canvas.has_pending_seek() and event.keycode in [KEY_W, KEY_S]:
			_canvas.set_pending_seek_orientation(1 if event.keycode == KEY_W else 0)
			accept_event()
			return
		match event.keycode:
			KEY_SPACE:
				if event.shift_pressed:
					_start_play(0.0)
				else:
					_toggle_play()
				accept_event()
			KEY_S:
				if event.ctrl_pressed:
					if event.shift_pressed:
						_ensure_save_dialog().popup_centered_ratio(0.75)
					else:
						_save()
					accept_event()
			KEY_O:
				if event.ctrl_pressed:
					_ensure_open_dialog().popup_centered_ratio(0.75)
					accept_event()
			KEY_N:
				if event.ctrl_pressed:
					_ensure_new_dialog().popup_centered_ratio(0.62)
					accept_event()
			KEY_Z:
				if event.ctrl_pressed:
					_app.undo_chart()
					_sync_from_app()
					accept_event()
			KEY_Y:
				if event.ctrl_pressed:
					_app.redo_chart()
					_sync_from_app()
					accept_event()
			KEY_F5:
				_open_playtest_setup(event.shift_pressed)
				accept_event()
			KEY_F6:
				_inspector.current_tab = 3
				accept_event()
			KEY_H:
				_app.set_hud_visible(not _app.hud_visible)
				_preview.show_hud = _app.hud_visible
				_update_status()
				accept_event()
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7:
				_set_tool(["tap", "hold", "path", "seek", "anchor", "bell", "limit"][event.keycode - KEY_1])
				accept_event()
			KEY_B:
				_set_tool("boundary")
				accept_event()
			KEY_C:
				if event.ctrl_pressed:
					_canvas.copy_selection(false)
					accept_event()
			KEY_X:
				if event.ctrl_pressed:
					_canvas.copy_selection(true)
				else:
					_canvas._delete_selection()
				accept_event()
			KEY_V:
				if event.ctrl_pressed and event.shift_pressed:
					_inspector.current_tab = 2
					_show_toast("视频属性在「视图/设置」页；offset / FPS / 透明度 / 隐藏都在那里。", "info")
					accept_event()
				elif event.ctrl_pressed:
					_canvas.paste_clipboard(false)
					accept_event()
			KEY_A:
				if event.ctrl_pressed:
					if _canvas.has_clipboard():
						_canvas.paste_clipboard(true)
					else:
						_canvas._select_visible()
					accept_event()
				elif _canvas.mirror_selected_note():
					accept_event()
			KEY_M:
				_app.mirror_selected_notes()
				accept_event()
			KEY_R:
				_app.rotate_selected_notes(90.0)
				accept_event()
			KEY_K:
				_open_ring_workspace()
				accept_event()
			KEY_DELETE:
				_canvas._delete_selection()
				accept_event()
			KEY_ESCAPE:
				_canvas._cancel_pending()
				_app.set_tool("select")
				if _playing:
					_stop_play()
				elif _canvas.has_clipboard():
					_canvas.cancel_clipboard()
				else:
					_app.clear_selection()
				accept_event()
