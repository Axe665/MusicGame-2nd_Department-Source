extends Node

signal chart_changed
signal chart_replaced
signal chart_live_changed
## 只动边界/镜头时发这个：预览不用重排 1 万音符，只更新环几何。
signal ring_live_changed
## 环编辑的一次提交（keyframe/镜头/指令）：和 chart_changed 分开，
## 避免重建音符缓存、SFX 表和整页检查器。
signal ring_changed
signal selection_changed
signal playhead_changed(beat: float)
## 用户主动跳转（点时间轴、拖进度条）。播放中收到它会重新对齐音频。
signal seek_requested(beat: float)
signal tool_changed(tool: String)
signal status_changed
signal save_state_changed
signal validation_changed(issues: Array)
signal notice(message: String, level: String)
signal appearance_changed
signal preview_sfx
signal snap_changed(division: int)
signal flow_changed(down: bool)
signal stretch_changed(value: float)
signal audio_import_requested
signal audio_detect_requested(path: String)
## 输出设备在运行中发生变化（丢失回退/重新接入/手动切换）。
signal audio_device_changed(device: String)

var chart: Chart = null
var chart_path: String = ""
var dirty: bool = false
var playhead_beat: float = 0.0
var last_import_report: String = ""
var playtest_offset_ms: float = 0.0
## 输出延迟回退（ms）。驱动报告 0 时使用（Android/Web 常见）；0 = 自动。
var audio_latency_ms: float = 0.0
## Music / SFX 总线音量（0–100），编辑器「音频」弹窗和试玩设置共用。
var music_volume: float = 100.0
var sfx_volume: float = 100.0
## 暂停菜单/设置弹窗打开时压低 BGM（音量 0.25 + 300Hz 低通）；只对统一混音生效。
var audio_duck: bool = true
## 音符速度倍率：飞行时长 = Chart.NOTE_FALL_MS / flow_scale（和 BPM 无关）。
var flow_scale: float = 1.0
var ffmpeg_path: String = "ffmpeg"
## 启动时静默查新版（只有导出成品生效，默认关）。
var auto_update: bool = false
## 上次检查的时间（Unix 毫秒），24 小时内不重复查。
var update_last_check_ms: int = 0
## Path 等待阶段的启动提示（全局外观设置，不参与判定）。
const PATH_WAIT_MODES: Array[String] = ["off", "progress", "shrink"]
const PATH_WAIT_LABELS: Array[String] = ["关闭", "环形进度", "淡蓝收缩圆环"]
var path_wait_indicator: String = "progress"
## Trace 门框主色（默认银白）。
var note_skin: String = "sticker"
## 画质选项（视图 → 画质）。全部只影响渲染，不碰判定。
var quality_preset: String = "high"
## 「自动」档当前落到哪一档；实测超预算时逐级下降并保存。
var auto_quality_preset: String = "high"
## 「自动」档有没有被实测降过档；没降过才允许用先验值猜一次。
var auto_quality_measured: bool = false
## 渲染后端：auto / vulkan / opengl3。启动时由 main 读，切换后需要重启。
var renderer_mode: String = "auto"
## 0 = 关，1 = 2×，2 = 4×（2D 层的 MSAA）。高画质用 2×，极高才上 4×。
var aa_2d_level: int = 1
## 3D 环抗锯齿：0 = 关，1 = 2x，2 = 4x
var msaa_3d_level: int = 1
## 环编辑 2D 形状浮层的位置/大小：[x, y, w, h]，空 = 居中默认。
var ring_pad_rect: Array = []
var note_detail_fine: bool = true
var note_glow: bool = true
## 轨道光效：鼠标角度楔形底光 + 命中环扇形（只影响画面）。
var track_glow: bool = true
var path_style: String = Preview3D.PATH_STYLES[0]
## 时间页：改 BPM 时让后面的音符/事件保持真实毫秒位置（而不是保持拍位）。
var bpm_lock_ms: bool = false
## long / short / off
var cursor_trail: String = "long"
## full / light / off
var fx_budget: String = "full"
## high / mid / low（3D 背景渲染分辨率 0.8 / 0.65 / 0.5）
var ring_3d_scale: String = "high"
## 3D 背景刷新率上限 60 / 30（只在视角或形变变化时重画；2D 与判定永远按游戏帧率）
var bar_lines: bool = true
## HUD 选项（视图 → 界面）。只影响显示，不碰判定。
## 80 / 100 / 120
var hud_scale: int = 100
## center / corner / off
var hud_combo_mode: String = "center"
## ring / off
## note / ring_in / ring_out / center / off
var hud_judge_position: String = "ring_out"
## 判定字档位筛选：all / below_critical / below_perfect / below_great / below_good / miss_only
var hud_judge_filter: String = "all"
## 100 / 85 / 70
var hud_opacity: int = 100
var hud_show_title: bool = true
var hud_show_difficulty: bool = true
var hud_show_percent: bool = false
var hud_show_time: bool = false
var hud_show_watermark: bool = false
## HUD 准度显示：static（最终准确率）/ add（从 0 累加）/ down（从 102 递减）。
var accuracy_mode: String = "static"
## 背景明暗（百分比，100 = 默认观感）：静图和 BGA 共用。

## 试玩时鼠标左右键是否算 Tap（关掉后移动/滚轮照常）。
var mouse_keys: bool = true
## 试玩/预览里是否绘制 osu! storyboard。
var show_storyboard: bool = true
## storyboard 的背景层（Background/Video）是否绘制。
var show_storyboard_background: bool = true
## 右侧预览宽度与折叠状态（编辑器布局记忆）。
var preview_width: float = 340.0
## 检查器（右栏）宽度；两条分割线都可拖，宽度跨会话记住。
var inspector_width: float = 310.0
var preview_collapsed: bool = false
## PERFECT 特效：只有 PERFECT 命中才在判定环外侧亮光扇 + 碎屑。默认开。
var show_perfect_fx: bool = true
## 非 PERFECT 判定字下面的 FAST / LATE。默认关，避免判定字抖动。
var show_timing_detail: bool = false
## 实验粒子轨道光：按下/命中光改由粒子层接管。默认关。
var show_track_particles: bool = false
## 静音打击音：编辑器和试玩都只保留这一个开关。
var mute_hit_sfx: bool = false
## 自定义「音符开头」音效（hit：tap / hold 头 / path 头）的 user:// 路径；空 = 内置音。
var hit_sfx_custom_head: String = ""
## 自定义「Path 启动音」（slide：星星可以开始划的提示音）的 user:// 路径；空 = 内置音。
var path_sfx_custom: String = ""
## 试玩光标大小倍率（1.0 = 默认）。
var cursor_scale: float = 1.0
## 帧率上限："60" / "120" / "144" / "240" / "vsync" / "unlimited"。
## 默认 120：240Hz 屏上跑不满 240 会按 240/120 交替出帧，反而比稳定 120 更抖。
var frame_cap: String = "120"
## 视频导出编码器：auto 按 nvenc → qsv → videotoolbox → vaapi → libx264 探测。
var video_encoder: String = "auto"
## 音频缓冲，按引擎要的毫秒存；设置页按采样数（period）选，旧配置继续读毫秒。
## Godot 只在启动时读它，改动写进 override.cfg，重启生效。
var audio_buffer_ms: int = 3
## 输出设备名；空 = 跟随系统默认。运行时可切，下次启动恢复。
var audio_device: String = ""
## Linux 音频后端："PulseAudio" / "ALSA"；空 = 自动。写 override.cfg，重启生效。
var audio_backend: String = ""
## 局内动态校准判定偏移（默认关）。
var dynamic_offset: bool = false
## AUTO 自动演示：试玩时自动完美演奏，用来快速检查谱面（成绩不计入）。
var playtest_auto: bool = false
## 试玩镜像：off / lr（左右翻转）/ rot180（旋转 180°），只影响试玩，不改谱面。
var playtest_mirror: String = "off"
## 背景明暗（0/25/50/75/100）：曲绘、BGA、整张故事板共用一个系数。
var background_brightness: int = 100
## 环随鼠标倾斜的最大角度（0–20 度，0 = 关闭）。
## 启动时默认打开的标签页（set.json 绝对/用户路径列表）。
var startup_tabs: Array[String] = []
## 上一局的平均判定偏差，供试玩设置显示。
var last_bias_ms: float = 0.0

## 在线 osu! 谱面的星标收藏（谱面包 id）。
var osu_favorites: Array[int] = []

var selected_notes: Array[int] = []
var clipboard_notes: Array[Dictionary] = []
var selected_region_id: int = -1
var selected_shape_id: String = "S0"
var selected_segment_index: int = -1
var selected_view_index: int = -1
## 镜头帧的稳定身份：时间轴会按拍原地排序，下标记不住选中的是哪一帧。
var selected_view_id: int = 0

var tool: String = "select"
var snap_division: int = GridDivisions.DEFAULT_DIVISION
var beat_subdivisions: int = 4
## 角度格线的等分数（360 必须能被它整除）；u = i/N 处画出格线。
var angle_divisions: int = 12
## 轨道吸附：放置/拖动时角度也吸到上面的竖线。关掉后角度完全自由（拍轴仍吸小节线）。
var rail_snap: bool = true
var vertical_stretch: float = 0.0
var zoom_px_per_beat: float = 28.0
var time_flows_down: bool = true
## 播放滚动：page（翻页）/ pin（播放头固定，方向由 time_flows_down 决定）。
## 只在播放和拖进度条时钉住；暂停浏览仍可自由滚动。
var playback_scroll: String = "pin"
var hud_visible: bool = true
## 结算页与其它入场动画直接出终态（无障碍 / 减少动效）。
var reduce_motion: bool = false
var use_3d_ring: bool = true
var mouse_tilt: bool = true
var debug_overlay: bool = false
var boundary_mode: bool = false

var undo := UndoStack.new()
var _edit_before: Dictionary = {}
var _editing: bool = false
var _live_change_pending: bool = false
var _ring_live_pending: bool = false
## 环工作区打开时，被盖住的检查器不用跟着重建。
var ring_editor_open: bool = false
## 拖音符时 preview 不重建 1 万音符排序缓存，改用线性窗口扫描；松手后一次重建。
var note_drag_active: bool = false
## 本次 live 变更实际改动过的音符（拖动时只有几颗）。preview 只修补这几颗，
## 不必让 1 万音符的排序/路径/双押缓存整表失效。
var live_moved_notes: Array[Note] = []
## 有一次 live 变更没报告改动音符（区域拖动、检查器），preview 退回整表失效。
var live_change_full: bool = false
var _validation_pending: bool = false
var _validation_timer: float = 0.0
var _validated_chart: Chart
var _validated_version: int = -1
var _validation_result: Array[Dictionary] = []
var _autosave_pending: bool = false
var _chart_worker: Thread
var _chart_copying: bool = false
var _job_chart: Chart
var _job_version: int = -1
var _commands_since_autosave: int = 0
var _autosave_timer: Timer
var _settings_save_timer: Timer
## 运行时设备轮询：设备丢失时自动退回 Default，保存的设备重新出现时自动恢复。
var _audio_poll: Timer = null
var _audio_device_list: PackedStringArray = PackedStringArray()
var _audio_device_lost: bool = false
var _audio_device_attempt: String = ""

## ── 转谱窗口 ─────────────────────────────────────────────────────────────
## 导入（osu / 舞萌）不再覆盖当前谱面：另开一个窗口，窗口顶部能切难度。
signal import_set_changed
## 同一个来源（或同一首歌）下的难度组：每项 {"name": String, "chart": Chart}。
## 下拉框直接读它；导入时一次性把来源里的所有难度都转好放进来。
signal difficulties_changed
## 标签栏变化（新建/切换/关闭）。
signal tabs_changed
var difficulties: Array[Dictionary] = []
var difficulty_index: int = 0
var _switching_difficulty: bool = false
## 当前窗口在编辑的是一个难度套组文件（非空时保存写回套组）。
var set_path: String = ""
## 打开这份文档的来源路径（.tmc 包在 chart_path/set_path 里没有位置，靠它识别重复打开）。
var source_path: String = ""
var import_source: String = ""
var import_kind: String = ""                       # "osu" | "simai"
var import_difficulties: Array[Dictionary] = []     # [{index, name, label}]（兼容旧下拉）
var import_index: int = 0
var child_window: bool = false
## 打开过的谱面标签页；每个标签保存一份完整文档状态。
var tabs: Array[DocTab] = []
var active_tab: int = -1


func _ready() -> void:
	_load_settings()
	_apply_saved_audio_device()
	_start_audio_device_poll()
	_autosave_timer = Timer.new()
	_autosave_timer.wait_time = 60.0
	_autosave_timer.autostart = true
	_autosave_timer.timeout.connect(_on_autosave_timer)
	add_child(_autosave_timer)
	child_window = "--child-window" in OS.get_cmdline_user_args()
	if child_window:
		# 新开的转谱窗口默认最大化：编辑器三栏 + 顶部工具在 1600×900 以下会挤掉右侧控件。
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)
	var tabs_arg := cmdline_value("--open-tabs=")
	if tabs_arg.is_empty() and not startup_tabs.is_empty() \
			and cmdline_value("--open-set=").is_empty() and cmdline_value("--import-source=").is_empty():
		# 没带命令行参数时，按设置里记着的默认标签页开机。
		tabs_arg = "|".join(startup_tabs)
	if not tabs_arg.is_empty():
		# 多标签启动：第一个当主标签，其余每个都开成新标签页。
		set_chart(Chart.new(), "", false)
		call_deferred("_boot_tabs_window", tabs_arg)
		return
	var set_arg := cmdline_value("--open-set=")
	if not set_arg.is_empty():
		# 转谱窗口：先放一张空谱占位，等主界面建好再载入套组。
		set_chart(Chart.new(), "", false)
		call_deferred("_boot_set_window", set_arg)
		return
	var import_arg := cmdline_value("--import-source=")
	if not import_arg.is_empty():
		# 转谱窗口：先放一张空谱占位，等主界面建好再导入，
		# 这样 main.gd 不会在 _ready 里拿到 null chart。
		set_chart(Chart.new(), "", false)
		call_deferred("_boot_import_window", import_arg)
		return
	var demo_path := "user://charts/夜に駆ける（示例）"
	var start_chart: Chart = null
	for candidate in [
		"user://charts/夜に駆ける（示例）",
		"res://charts/夜に駆ける（示例）",
	]:
		var chart := ChartIO.load_three_file(candidate) if DirAccess.dir_exists_absolute(candidate) else null
		if chart == null and FileAccess.file_exists(candidate):
			chart = ChartIO.load_chart(candidate)
		if chart != null:
			start_chart = chart
			demo_path = candidate
			break
	if start_chart == null:
		start_chart = DemoChart.make_demo()
	# 启动时载入的示例谱不算“改过”：否则自动保存会把用户上一次的
	# user://autosave.json 覆盖成示例谱（真正的谱面只剩 .bak.1..5）。
	set_chart(start_chart, demo_path, false)
	call_deferred("_set_initial_focus_notice")


static func cmdline_value(prefix: String) -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(prefix):
			return arg.substr(prefix.length())
	return ""


## 多标签启动：--open-tabs=a.set.json|b.set.json|...
func _boot_tabs_window(paths_arg: String) -> void:
	var paths := paths_arg.split("|", false)
	var opened := 0
	for path in paths:
		if path.is_empty() or not FileAccess.file_exists(path):
			continue
		var ok := false
		if path.ends_with(".set.json"):
			ok = open_set_file(path)
		else:
			ok = load_chart(path)
		if not ok:
			continue
		var title := path.get_file().get_basename()
		if opened == 0:
			ensure_tab()
			if not tabs.is_empty():
				tabs[tabs.size() - 1].title = title
				tabs_changed.emit()
		else:
			add_tab_from_current(title)
		opened += 1
	if opened == 0:
		notice.emit("多标签启动：一个都没打开", "error")
		set_chart(DemoChart.make_demo(), "user://charts/demo.json", false)
		ensure_tab()
		return
	activate_tab(0)


## 转谱窗口的启动流程：解析来源 → 建难度列表 → 导入第一份。
func _boot_import_window(source: String) -> void:
	if open_import_source(source):
		ensure_tab()
		return
	notice.emit("转谱窗口：读不出 %s 的难度列表" % source.get_file(), "error")
	set_chart(DemoChart.make_demo(), "", false)
	ensure_tab()


## 转谱窗口的启动流程（套组版）：读 set.json，把里面每个难度都装进下拉框。
func _boot_set_window(path: String) -> void:
	if open_set_file(path):
		ensure_tab()
		return
	notice.emit("转谱窗口：打不开 %s" % path.get_file(), "error")
	set_chart(DemoChart.make_demo(), "", false)
	ensure_tab()


## 打开一个导入来源（.osz/.zip/maidata.txt），把来源里的所有难度都转好放进难度组，
## 所以不管在哪个窗口导入，顶部都会出现难度下拉框。
func open_import_source(source: String, star_hints: Dictionary = {}) -> bool:
	if source.is_empty() or not FileAccess.file_exists(source):
		return false
	import_source = source
	import_kind = ""
	import_difficulties.clear()
	import_index = 0
	difficulties.clear()
	var simai := SimaiIO.list_maidata(source)
	if not simai.is_empty():
		import_kind = "simai"
		for i in simai.size():
			var item: Dictionary = simai[i]
			if not bool(item.get("has_notes", true)):
				continue
			var index := int(item.get("index", i))
			var label := SimaiIO.difficulty_label(index, String(item.get("level", "")))
			import_difficulties.append({
				"index": index,
				"name": label,
				"label": import_label(label, String(item.get("title", "")), String(item.get("creator", "")), ""),
			})
	else:
		var diffs := OsuIO.list_osz_difficulties(source, star_hints)
		if diffs.is_empty():
			import_source = ""
			return false
		import_kind = "osu"
		for i in diffs.size():
			var item: Dictionary = diffs[i]
			var version := String(item.get("version", ""))
			var stars := float(item.get("stars", -1.0))
			import_difficulties.append({
				# 排序后的顺序 ≠ 压缩包里的顺序，取 .osu 要按原始下标
				"index": int(item.get("index", i)),
				"name": version if not version.is_empty() else "未命名难度",
				"stars": stars,
				"label": import_label(version, String(item.get("title", "")), String(item.get("creator", "")), "std", stars),
			})
	# 一次性把每个难度都转出来：切换是瞬时的，也不会因为重新导入丢改动。
	for i in import_difficulties.size():
		var entry: Dictionary = import_difficulties[i]
		var converted: Chart = null
		if import_kind == "simai":
			converted = SimaiIO.import_maidata(source, int(entry.get("index", i)))
		else:
			var result := OsuIO.import_osz(source, int(entry.get("index", i)))
			if not result.is_empty():
				converted = result.get("chart")
		if converted != null:
			difficulties.append({
				"name": String(entry.get("name", "难度")),
				"stars": float(entry.get("stars", -1.0)),
				"chart": converted,
			})
	if difficulties.is_empty():
		return false
	# 先把所有转好的谱面落盘成一个难度套组文件，再切第一个进去。
	set_path = import_set_target(source)
	ChartIO.save_set(set_path, difficulties, String((difficulties[0].get("chart") as Chart).metadata.get("title", "")), source)
	dirty = false
	import_set_changed.emit()
	return switch_difficulty(0)


## 导入时套组写到 user://sets/<曲名> [导入].set.json。
func import_set_target(source: String) -> String:
	var base := source.get_file().get_basename()
	var title := base
	if not difficulties.is_empty():
		var first: Chart = difficulties[0].get("chart", null)
		if first != null:
			title = String(first.metadata.get("title", base))
	var slug := _safe_file_name("%s [导入]" % title)
	if slug.is_empty():
		slug = "imported"
	var dir := "user://sets"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	return dir.path_join(slug + ".set.json")


## 打开一个谱面工程文件夹（包含 main.json / chartN.json）。
func open_project(path: String) -> bool:
	return apply_project(path, ChartIO.load_project(path))


## 应用已经解析好的工程结果；主线程只做切换与素材准备。
func apply_project(path: String, loaded: Dictionary) -> bool:
	if not bool(loaded.get("ok", false)):
		notice.emit("打开谱面工程失败：%s" % String(loaded.get("error", "")), "error")
		return false
	difficulties.clear()
	for entry in loaded.get("entries", []):
		difficulties.append(entry)
	difficulty_index = 0
	set_path = String(loaded.get("main_path", ChartIO.project_main_path(path)))
	import_source = String(loaded.get("source", ""))
	dirty = false
	import_set_changed.emit()
	return switch_difficulty(0)


## 打开一个难度套组文件（.set.json）。
func open_set_file(path: String) -> bool:
	return apply_set_file(path, ChartIO.load_set(path))


## 应用已经解析好的套组结果。
func apply_set_file(path: String, loaded: Dictionary) -> bool:
	if not bool(loaded.get("ok", false)):
		notice.emit("打开难度套组失败：%s" % String(loaded.get("error", "")), "error")
		return false
	difficulties.clear()
	for entry in loaded.get("entries", []):
		difficulties.append(entry)
	difficulty_index = 0
	set_path = path
	import_source = String(loaded.get("source", ""))
	dirty = false
	import_set_changed.emit()
	if not switch_difficulty(0):
		return false
	source_path = path
	return true


## 把难度组写回套组文件；path 为空时写回当前 set_path。
func save_set_file(path: String = "") -> bool:
	if path.is_empty():
		return save_chart()
	var dir := path
	if dir.to_lower().ends_with(".json"):
		dir = dir.get_basename()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	return _write_project(dir)

## 当前窗口能切的所有难度名（下拉框用）。
## 难度名后面带星数（未知星数就不带）。名字本身保持干净，写文件时仍然用原名。
static func star_label(name: String, stars: float) -> String:
	return "%s  %.2f★" % [name, stars] if stars > 0.0 else name


func difficulty_names() -> Array[String]:
	var names: Array[String] = []
	for entry in difficulties:
		names.append(star_label(String(entry.get("name", "难度")), float(entry.get("stars", -1.0))))
	return names


func difficulty_name(index: int) -> String:
	if index < 0 or index >= difficulties.size():
		return ""
	var entry: Dictionary = difficulties[index]
	return star_label(String(entry.get("name", "难度")), float(entry.get("stars", -1.0)))


## 切到难度组里的第 index 个（0 起）。
func switch_difficulty(index: int) -> bool:
	if index < 0 or index >= difficulties.size():
		return false
	var target: Chart = difficulties[index].get("chart", null)
	if target == null:
		return false
	difficulty_index = index
	import_index = index
	var keep_path := set_path if not set_path.is_empty() else chart_path
	var keep_source := source_path
	_switching_difficulty = true
	set_chart(target, keep_path, dirty)
	_switching_difficulty = false
	# 谱面包没有 chart_path/set_path：切难度时别把来源路径洗掉。
	source_path = keep_source
	_update_window_title()
	import_set_changed.emit()
	difficulties_changed.emit()
	return true


## 难度组还不存在时，先把当前谱面当成第 1 个难度放进去。
func _ensure_difficulties() -> void:
	if not difficulties.is_empty() or chart == null:
		return
	var current_name := String(chart.metadata.get("version", "难度 1"))
	difficulties.append({
		"name": current_name if not current_name.is_empty() else "难度 1",
		"stars": -1.0, "chart": chart,
	})
	difficulty_index = 0


func _append_difficulty(copy: Chart, name: String) -> int:
	copy.metadata["version"] = name
	copy.difficulty = name
	difficulties.append({"name": name, "stars": -1.0, "chart": copy})
	difficulty_index = difficulties.size() - 1
	switch_difficulty(difficulty_index)
	difficulties_changed.emit()
	import_set_changed.emit()
	_mark_document_dirty()
	return difficulty_index


## 给同一首歌加一个难度：把当前谱面复制一份放进难度组。
func add_difficulty_copy(label: String) -> int:
	if chart == null:
		return -1
	_ensure_difficulties()
	var copy := ChartIO.chart_from_dict(ChartIO.chart_to_dict(chart))
	var name := label.strip_edges()
	if name.is_empty():
		name = "难度 %d" % (difficulties.size() + 1)
	return _append_difficulty(copy, name)


## 新建空白难度：继承曲目信息、音频/视频、BPM、边界动画与配色，音符/红区/指令清空。
func add_difficulty_blank(label: String) -> int:
	if chart == null:
		return -1
	_ensure_difficulties()
	var blank := ChartIO.chart_from_dict(ChartIO.chart_to_dict(chart))
	blank.notes.clear()
	blank.regions.clear()
	blank.commands.clear()
	blank.refresh_ids()
	var name := label.strip_edges()
	if name.is_empty():
		name = "难度 %d" % (difficulties.size() + 1)
	return _append_difficulty(blank, name)


func rename_difficulty(index: int, name: String) -> bool:
	if index < 0 or index >= difficulties.size():
		return false
	var clean := name.strip_edges()
	if clean.is_empty():
		return false
	var entry: Dictionary = difficulties[index]
	entry["name"] = clean
	var target: Chart = entry.get("chart", null)
	if target != null:
		target.metadata["version"] = clean
	difficulties_changed.emit()
	import_set_changed.emit()
	_mark_document_dirty()
	if index == difficulty_index and target != null:
		_update_window_title()
	return true


func set_difficulty_stars(index: int, stars: float) -> bool:
	if index < 0 or index >= difficulties.size():
		return false
	(difficulties[index] as Dictionary)["stars"] = snappedf(stars, 0.01)
	difficulties_changed.emit()
	import_set_changed.emit()
	_mark_document_dirty()
	return true


## 调整难度顺序；上下移后当前难度跟着它移动。
func move_difficulty(index: int, delta: int) -> bool:
	var target := index + delta
	if index < 0 or index >= difficulties.size() or target < 0 or target >= difficulties.size():
		return false
	var entry: Dictionary = difficulties[index]
	difficulties.remove_at(index)
	difficulties.insert(target, entry)
	if difficulty_index == index:
		difficulty_index = target
	difficulties_changed.emit()
	import_set_changed.emit()
	_mark_document_dirty()
	return true


func remove_difficulty(index: int) -> bool:
	if difficulties.size() <= 1 or index < 0 or index >= difficulties.size():
		return false
	difficulties.remove_at(index)
	difficulty_index = clampi(difficulty_index, 0, difficulties.size() - 1)
	switch_difficulty(difficulty_index)
	_mark_document_dirty()
	return true


func _mark_document_dirty() -> void:
	dirty = true
	_commands_since_autosave += 1
	save_state_changed.emit()
	status_changed.emit()
	tabs_changed.emit()
	if _commands_since_autosave >= 20:
		autosave()


func clear_difficulties() -> void:
	if difficulties.is_empty():
		return
	difficulties.clear()
	difficulty_index = 0
	difficulties_changed.emit()
	import_set_changed.emit()


## 把难度组里每一份都存成独立谱面工程，返回写成功的个数。
func save_all_difficulties(dir: String) -> int:
	# 一个工程文件夹装下所有难度；返回值保留给旧调用方。
	return 1 if save_set_file(dir) else 0


static func _safe_file_name(text: String) -> String:
	var out := ""
	for ch in text:
		if ch in ["\\", "/", ":", "*", "?", "\"", "<", ">", "|"]:
			out += "_"
		else:
			out += ch
	return out.strip_edges()


static func import_label(version: String, title: String, creator: String, mode_label: String, stars: float = -1.0) -> String:
	var head := version if not version.is_empty() else "未命名难度"
	if not mode_label.is_empty():
		head += "  [%s]" % mode_label
	var label := head
	if not (title.is_empty() and creator.is_empty()):
		if creator.is_empty():
			label = "%s  %s" % [head, title]
		else:
			label = "%s  %s  (%s)" % [head, title, creator]
	# 星数放在最末尾，和 osu 的难度显示顺序对得上
	if stars > 0.0:
		label += "  %.2f★" % stars
	return label


func import_difficulty_label(position: int) -> String:
	if position < 0 or position >= import_difficulties.size():
		return ""
	return String(import_difficulties[position].get("label", ""))


## 切换转谱窗口里的难度（position 是下拉列表下标）。旧名字保留，等价于 switch_difficulty。
func select_import_difficulty(position: int) -> bool:
	return switch_difficulty(position)


func _update_window_title() -> void:
	if chart == null or DisplayServer.get_name() == "headless":
		return
	var title := String(chart.metadata.get("title", "Tamaki₃ 制谱器"))
	var version := difficulty_name(difficulty_index)
	var suffix := "  %s" % version if not version.is_empty() else ""
	get_window().title = "Tamaki₃ 制谱器 %s  —  %s%s" % [APP_VERSION, title, suffix]


## 发行版号，只影响窗口标题；不放进 project.godot 的 config/name，否则 user://
## 目录会跟着改名，用户已有的设置、曲库、故事板会像丢了一样。
## 自动更新比较的是 APP_BUILD（见 core/version.gd），显示版本保持不变。
const APP_VERSION := AppVersion.NAME
const APP_BUILD := AppVersion.BUILD
const SETTINGS_PATH := "user://settings.json"
## 自定义音效单独放一个目录：不跟 user://audio/ 里导入的歌曲音频混在一起，避免同名覆盖。
const CUSTOM_SFX_DIR := "user://sfx"
## 舞台底色（project.godot 的 default_clear_color），用于对比度提示。
const STAGE_BACKGROUND := Color(0.043137, 0.047059, 0.062745)


func _load_settings() -> void:
	if FileAccess.file_exists(SETTINGS_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH))
		if parsed is Dictionary:
			var data: Dictionary = parsed
			# 皮肤只剩内置的街机贴纸；旧设置里的 candy / neon / glass 静默回退。
			note_skin = "sticker"
			# 旧版只有 aa_2d 布尔值，读进来换算成三档。
			aa_2d_level = clampi(int(data.get("aa_2d_level", 2 if bool(data.get("aa_2d", true)) else 0)), 0, 3)
			msaa_3d_level = clampi(int(data.get("msaa_3d_level", 1)), 0, 7)
			use_3d_ring = bool(data.get("use_3d_ring", use_3d_ring))
			if data.get("ring_pad_rect") is Array:
				ring_pad_rect = data["ring_pad_rect"]
			var divisions := int(data.get("angle_divisions", angle_divisions))
			angle_divisions = divisions if TimingMap.is_angle_division(divisions) else 12
			note_detail_fine = bool(data.get("note_detail_fine", note_detail_fine))
			note_glow = bool(data.get("note_glow", note_glow))
			track_glow = bool(data.get("track_glow", track_glow))
			auto_update = bool(data.get("auto_update", auto_update))
			update_last_check_ms = int(data.get("update_last_check_ms", update_last_check_ms))
			var style_mode := String(data.get("path_style", path_style))
			path_style = style_mode if style_mode in Preview3D.PATH_STYLES else Preview3D.PATH_STYLES[0]
			bpm_lock_ms = bool(data.get("bpm_lock_ms", bpm_lock_ms))
			var trail_mode := String(data.get("cursor_trail", cursor_trail))
			cursor_trail = trail_mode if trail_mode in ["long", "short", "off"] else "long"
			var fx_mode := String(data.get("fx_budget", fx_budget))
			fx_budget = fx_mode if fx_mode in ["full", "light", "off"] else "full"
			var ring_scale := String(data.get("ring_3d_scale", ring_3d_scale))
			ring_3d_scale = ring_scale if ring_scale in ["high", "mid", "low"] else "high"
			bar_lines = bool(data.get("bar_lines", bar_lines))
			var backend := String(data.get("renderer_mode", "auto"))
			renderer_mode = backend if backend in ["auto", "vulkan", "opengl3"] else "auto"
			var preset := String(data.get("quality_preset", "high"))
			quality_preset = preset if preset in ["auto", "ultra", "high", "mid", "low", "custom"] else "high"
			var auto_preset := String(data.get("auto_quality_preset", "high"))
			auto_quality_preset = auto_preset if auto_preset in ["ultra", "high", "mid", "low"] else "high"
			auto_quality_measured = bool(data.get("auto_quality_measured", false))
			hud_scale = int(data.get("hud_scale", hud_scale))
			hud_scale = hud_scale if hud_scale in [80, 100, 120] else 100
			var combo_mode := String(data.get("hud_combo_mode", hud_combo_mode))
			hud_combo_mode = combo_mode if combo_mode in ["center", "corner", "off"] else "center"
			var judge_pos := String(data.get("hud_judge_position", hud_judge_position))
			hud_judge_position = judge_pos if judge_pos in ["note", "ring_in", "ring_out", "center", "off"] else "ring_out"
			var judge_filter := String(data.get("hud_judge_filter", hud_judge_filter))
			hud_judge_filter = judge_filter if judge_filter in ["all", "below_critical", "below_perfect", "below_great", "below_good", "miss_only"] else "all"
			hud_opacity = int(data.get("hud_opacity", hud_opacity))
			hud_opacity = hud_opacity if hud_opacity in [100, 85, 70] else 100
			hud_show_title = bool(data.get("hud_show_title", hud_show_title))
			hud_show_difficulty = bool(data.get("hud_show_difficulty", hud_show_difficulty))
			hud_show_percent = bool(data.get("hud_show_percent", hud_show_percent))
			hud_show_time = bool(data.get("hud_show_time", hud_show_time))
			hud_show_watermark = bool(data.get("hud_show_watermark", hud_show_watermark))
			var acc_mode := String(data.get("accuracy_mode", accuracy_mode))
			accuracy_mode = acc_mode if acc_mode in ["static", "add", "down"] else "static"
			mouse_keys = bool(data.get("mouse_keys", mouse_keys))
			show_storyboard = bool(data.get("show_storyboard", show_storyboard))
			show_storyboard_background = bool(data.get("show_storyboard_background", show_storyboard_background))
			preview_width = clampf(float(data.get("preview_width", preview_width)), 280.0, 720.0)
			inspector_width = clampf(float(data.get("inspector_width", inspector_width)), 260.0, 720.0)
			preview_collapsed = bool(data.get("preview_collapsed", preview_collapsed))
			show_perfect_fx = bool(data.get("show_perfect_fx", show_perfect_fx))
			show_timing_detail = bool(data.get("show_timing_detail", show_timing_detail))
			show_track_particles = bool(data.get("show_track_particles", show_track_particles))
			# 旧版的「命中光环」开关并进 PERFECT 特效：以前关掉的，升级后也不亮。
			if not bool(data.get("hit_ring_light", true)):
				show_perfect_fx = false
			# 旧版把音色存成 hit_sfx_style（default/crisp/deep/mute）；只迁移「是否静音」。
			mute_hit_sfx = bool(data.get("mute_hit_sfx", String(data.get("hit_sfx_style", "")) == "mute"))
			hit_sfx_custom_head = String(data.get("hit_sfx_custom_head", hit_sfx_custom_head))
			path_sfx_custom = String(data.get("path_sfx_custom", path_sfx_custom))
			ffmpeg_path = String(data.get("ffmpeg", ffmpeg_path))
			frame_cap = String(data.get("frame_cap", frame_cap))
			video_encoder = String(data.get("video_encoder", video_encoder))
			audio_buffer_ms = clampi(int(data.get("audio_buffer_ms", audio_buffer_ms)), 1, 40)
			audio_device = String(data.get("audio_device", audio_device))
			var saved_backend := String(data.get("audio_backend", audio_backend))
			audio_backend = saved_backend if saved_backend in ["", "PulseAudio", "ALSA"] else ""
			playtest_offset_ms = float(data.get("playtest_offset_ms", playtest_offset_ms))
			audio_latency_ms = clampf(float(data.get("audio_latency_ms", audio_latency_ms)), 0.0, 250.0)
			music_volume = clampf(float(data.get("music_volume", music_volume)), 0.0, 100.0)
			sfx_volume = clampf(float(data.get("sfx_volume", sfx_volume)), 0.0, 100.0)
			audio_duck = bool(data.get("audio_duck", audio_duck))
			dynamic_offset = bool(data.get("dynamic_offset", dynamic_offset))
			reduce_motion = bool(data.get("reduce_motion", reduce_motion))
			# 视图状态：方向 / 纵向拉伸 / HUD 开关以前只活在内存里，重启就回默认。
			time_flows_down = bool(data.get("flow_down", time_flows_down))
			vertical_stretch = clampf(float(data.get("vertical_stretch", vertical_stretch)), 0.0, 10.0)
			hud_visible = bool(data.get("hud_visible", hud_visible))
			playtest_auto = bool(data.get("playtest_auto", playtest_auto))
			var mirror_mode := String(data.get("playtest_mirror", playtest_mirror))
			playtest_mirror = mirror_mode if mirror_mode in ["off", "lr", "rot180"] else "off"
			var scroll_mode := String(data.get("playback_scroll", playback_scroll))
			# 旧版三档（pin_down / pin_up）迁移成「固定播放头 + 谱面方向」。
			if scroll_mode == "pin_down":
				playback_scroll = "pin"
				time_flows_down = false
			elif scroll_mode == "pin_up":
				playback_scroll = "pin"
				time_flows_down = true
			else:
				playback_scroll = scroll_mode if scroll_mode in ["page", "pin"] else "pin"
			background_brightness = clampi(int(data.get("background_brightness", background_brightness)), 0, 100)
			mouse_tilt = bool(data.get("mouse_tilt", mouse_tilt))
			startup_tabs.clear()
			for item in data.get("startup_tabs", []):
				startup_tabs.append(String(item))
			osu_favorites.clear()
			for value in data.get("osu_favorites", []):
				osu_favorites.append(int(value))
			last_bias_ms = float(data.get("last_bias_ms", last_bias_ms))
			var wait_mode := String(data.get("path_wait_indicator", "progress"))
			path_wait_indicator = wait_mode if wait_mode in PATH_WAIT_MODES else "progress"
			cursor_scale = clampf(float(data.get("cursor_scale", cursor_scale)), 0.5, 2.0)
			flow_scale = clampf(float(data.get("flow_scale", flow_scale)), 0.05, 3.0)
	MediaIO.set_ffmpeg_exe(ffmpeg_path)
	apply_frame_cap()
	apply_visual_quality()


## HUD 选项打包给 Preview3D（试玩 HUD 全部从这里读）。
func hud_options() -> Dictionary:
	return {
		"scale": hud_scale,
		"combo_mode": hud_combo_mode,
		"judge_position": hud_judge_position,
		"judge_filter": hud_judge_filter,
		"opacity": hud_opacity,
		"show_title": hud_show_title,
		"show_difficulty": hud_show_difficulty,
		"show_percent": hud_show_percent,
		"show_time": hud_show_time,
		"show_watermark": hud_show_watermark,
	}


## 2D 抗锯齿在运行时就能改：关掉能省 1.5–2.5ms 的填充开销。
func apply_visual_quality() -> void:
	var viewport := get_viewport()
	if viewport == null:
		return
	match aa_2d_level:
		0:
			viewport.msaa_2d = Viewport.MSAA_DISABLED
		1:
			viewport.msaa_2d = Viewport.MSAA_2X
		2:
			viewport.msaa_2d = Viewport.MSAA_4X
		_:
			viewport.msaa_2d = Viewport.MSAA_8X


## 预设：一次把画质项调成一组常用组合（单项改动后预设显示为「自定义」）。
func apply_quality_preset(name: String) -> void:
	quality_preset = name
	# 自动档不写死：用 auto_quality_preset 记住实测推荐到的那一档。
	var base := auto_quality_preset if name == "auto" else name
	match base:
		"ultra":
			aa_2d_level = 3
			msaa_3d_level = 2
			note_detail_fine = true
			note_glow = true
			cursor_trail = "long"
			fx_budget = "full"
			ring_3d_scale = "high"
			bar_lines = true
		"low":
			aa_2d_level = 0
			msaa_3d_level = 0
			note_detail_fine = false
			note_glow = false
			cursor_trail = "off"
			fx_budget = "light"
			ring_3d_scale = "low"
			bar_lines = false
		"mid":
			aa_2d_level = 1
			msaa_3d_level = 1
			note_detail_fine = true
			note_glow = true
			cursor_trail = "short"
			fx_budget = "light"
			ring_3d_scale = "mid"
			bar_lines = true
		_:
			aa_2d_level = 1
			msaa_3d_level = 1
			note_detail_fine = true
			note_glow = true
			cursor_trail = "long"
			fx_budget = "full"
			ring_3d_scale = "high"
			bar_lines = true


## 先验画质（对齐 Estella 的 PerformanceAdvisor）：还没实测降过档时，按 GPU 类型 + 输出像素
## 先猜一档，免得弱机开局先卡两个判定窗口才降档。这是个粗猜，实测之后仍由降档结果覆盖。
func recommend_quality_tier() -> String:
	var gpu := RenderingServer.get_video_adapter_name().to_lower()
	var pixels := 1920 * 1080
	var win := get_window()
	if win != null and win.size.x > 0 and win.size.y > 0:
		pixels = win.size.x * win.size.y
	var integrated := gpu.contains("intel") or gpu.contains("iris") or gpu.contains("uhd") \
		or gpu.contains("radeon graphics") or gpu.contains("vega")
	if integrated:
		return "low" if pixels > 2560 * 1440 else "mid"
	if pixels > 3840 * 2160:
		return "mid"
	return "high"


## 实测超预算时给「自动」档降一级并保存；返回新档位（没变则返回空串）。
func step_down_auto_quality() -> String:
	var order := ["ultra", "high", "mid", "low"]
	var at := order.find(auto_quality_preset)
	if at < 0 or at >= order.size() - 1:
		return ""
	auto_quality_preset = order[at + 1]
	auto_quality_measured = true
	if quality_preset == "auto":
		apply_quality_preset("auto")
	save_settings()
	return auto_quality_preset


## 帧率选项：60 / 120 / 144 / 240 / unlimited 都关垂直同步（显式上限才有意义）；
## vsync 才跟随显示器刷新率。
func apply_frame_cap() -> void:
	match frame_cap:
		# 显式档位关掉垂直同步：否则 120/144 在 60Hz 屏上永远不起作用。
		"60":
			Engine.max_fps = 60
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		"120":
			Engine.max_fps = 120
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		"144":
			Engine.max_fps = 144
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		"240":
			Engine.max_fps = 240
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		"unlimited":
			Engine.max_fps = 0
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		_:
			Engine.max_fps = 0
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)


## override.cfg 的位置：导出包写游戏目录，源码运行写工程目录；Godot 两种都会读。
func audio_override_path() -> String:
	if OS.has_feature("template"):
		return OS.get_executable_path().get_base_dir().path_join("override.cfg")
	return "res://override.cfg"


## 音频缓冲和 Linux 后端都是启动期设置（引擎不给运行时接口），写 override.cfg 后重启生效。
## backend 为空时删掉 driver 键，让引擎自己选第一个可用驱动。
static func write_buffer_override(path: String, ms: int, backend: String = "") -> bool:
	var config := ConfigFile.new()
	if FileAccess.file_exists(path):
		config.load(path)
	config.set_value("audio", "driver/output_latency", clampi(ms, 1, 40))
	if OS.get_name() == "Linux":
		if backend == "":
			config.erase_section_key("audio", "driver/driver")
		else:
			config.set_value("audio", "driver/driver", backend)
	return config.save(path) == OK


## 引擎把 output_latency(ms) 量化成 2 的幂的采样数当 device period，平局取大。
## 旧配置只存毫秒，也要用这个函数换算成用户能看到的采样数。
static func period_frames(ms: int, rate: int) -> int:
	var target := maxf(1.0, float(ms) * float(maxi(rate, 1)) / 1000.0)
	var lower := 1
	while lower * 2 <= target:
		lower *= 2
	var upper := lower * 2
	return upper if target - float(lower) >= float(upper) - target else lower


## 采样数 → 引擎要的 output_latency 毫秒；引擎下限 1ms，仓库上限 40ms。
static func buffer_ms_for_frames(frames: int, rate: int) -> int:
	return clampi(int(round(float(frames) * 1000.0 / float(maxi(rate, 1)))), 1, 40)


## playback buffer 是 period 的固定倍数（引擎硬编码）：PulseAudio 4、ALSA 2、其余 1。
static func buffer_queue_multiplier(driver: String) -> int:
	match driver:
		"PulseAudio":
			return 4
		"ALSA":
			return 2
	return 1


## 设置里按采样数选；写盘仍是毫秒，重启生效。
func set_audio_buffer_frames(frames: int) -> void:
	var rate := maxi(AudioServer.get_mix_rate(), 8000)
	audio_buffer_ms = buffer_ms_for_frames(frames, rate)
	save_settings()
	if not write_buffer_override(audio_override_path(), audio_buffer_ms, audio_backend):
		notice.emit("写入 override.cfg 失败，音频缓冲没改", "error")
		return
	var effective := period_frames(audio_buffer_ms, rate)
	var running := period_frames(int(ProjectSettings.get_setting("audio/driver/output_latency", 15)), rate)
	notice.emit("音频缓冲 %d 帧（%dms，重启后生效；当前 %d 帧）" % [effective, audio_buffer_ms, running], "info")


## Linux 换后端：PulseAudio（PipeWire 兼容层）或 ALSA 直连；写入 override.cfg 后重启。
func set_audio_backend(name: String) -> void:
	audio_backend = name if name in ["", "PulseAudio", "ALSA"] else ""
	save_settings()
	if not write_buffer_override(audio_override_path(), audio_buffer_ms, audio_backend):
		notice.emit("写入 override.cfg 失败，音频后端没改", "error")
		return
	notice.emit("音频后端：%s（重启后生效）" % (audio_backend if audio_backend != "" else "自动"), "info")


## 设置里存的是设备名；设备不在列表里就退回系统默认。
static func pick_audio_device(saved: String, devices: PackedStringArray) -> String:
	return saved if saved != "" and devices.has(saved) else "Default"


## 设备轮询的纯判定："" = 跟随系统默认/未知，present = 保存的设备还在，missing = 已断开。
static func audio_device_state(saved: String, devices: PackedStringArray) -> String:
	if saved.is_empty() or saved == "Default" or devices.is_empty():
		return ""
	return "present" if devices.has(saved) else "missing"


func _start_audio_device_poll() -> void:
	if DisplayServer.get_name() == "headless":
		return
	_audio_device_list = AudioServer.get_output_device_list()
	_audio_poll = Timer.new()
	_audio_poll.wait_time = 1.5
	_audio_poll.autostart = true
	_audio_poll.timeout.connect(_poll_audio_device)
	add_child(_audio_poll)


func _poll_audio_device() -> void:
	if DisplayServer.get_name() == "headless":
		return
	# 跟随系统默认时不需要枚举；驱动自己会跟随默认端点。
	if audio_device.is_empty() or audio_device == "Default":
		return
	var devices := AudioServer.get_output_device_list()
	if devices.is_empty():
		return
	_audio_device_list = devices
	match audio_device_state(audio_device, devices):
		"present":
			var actual := AudioServer.get_output_device()
			if _audio_device_lost:
				# 恢复：就算后端已经自己切回来了，也要让 AudioClock 重新采样延迟。
				_audio_device_lost = false
				if actual != audio_device:
					AudioServer.set_output_device(audio_device)
				audio_device_changed.emit(audio_device)
				notice.emit("音频设备已恢复：%s" % audio_device, "info")
			elif actual != audio_device and _audio_device_attempt != audio_device:
				_audio_device_attempt = audio_device
				AudioServer.set_output_device(audio_device)
				if AudioServer.get_output_device() == audio_device:
					audio_device_changed.emit(audio_device)
		"missing":
			if not _audio_device_lost:
				_audio_device_lost = true
				_audio_device_attempt = ""
				if AudioServer.get_output_device() != "Default":
					AudioServer.set_output_device("Default")
				audio_device_changed.emit("Default")
				notice.emit("音频设备 %s 已断开，已切换到系统默认输出。" % audio_device, "warning")


func apply_audio_device(name: String) -> void:
	audio_device = name
	_audio_device_lost = false
	_audio_device_attempt = ""
	save_settings()
	AudioServer.set_output_device(pick_audio_device(name, AudioServer.get_output_device_list()))
	audio_device_changed.emit(AudioServer.get_output_device())
	notice.emit("音频输出：%s" % AudioServer.get_output_device(), "info")


func _apply_saved_audio_device() -> void:
	if audio_device == "":
		return
	AudioServer.set_output_device(pick_audio_device(audio_device, AudioServer.get_output_device_list()))


## 时钟用的输出延迟。手动值优先；只有驱动完全没报（ALSA 报 0）时才波浪底。
## 非 0 的驱动值一律信：Windows/WASAPI 报的是可信的几十 ms，PulseAudio 在
## PipeWire 上会报 ~0.01ms（虽小但比按队列推算的 10.67ms 更接近真实）。
## 2026-12-09：曾按「低于队列 3/4 就用 period × 队列倍数」，结果 PipeWire 上
## 整体偏早 ~10ms（last_bias -18.9），已改成只在零报告时兜底。
static func latency_sec(driver_sec: float, override_ms: float, fallback_sec: float) -> float:
	if override_ms > 0.0:
		return clampf(override_ms / 1000.0, 0.0, 0.25)
	if driver_sec > 0.0:
		return clampf(driver_sec, 0.0, 0.25)
	return clampf(fallback_sec, 0.0, 0.25)


func effective_latency_sec() -> float:
	var rate := maxf(1.0, AudioServer.get_mix_rate())
	# period 有 128 帧下限；ALSA 队列 2 份，Windows/其它 1 份。
	var frames := float(maxi(period_frames(audio_buffer_ms, int(rate)), 128))
	var fallback := frames * float(buffer_queue_multiplier(AudioServer.get_driver_name())) / rate
	return latency_sec(AudioServer.get_output_latency(), audio_latency_ms, fallback)


## 滑条这类高频改动不要每帧写盘：攒 0.4 秒写一次，退出时补写。
func queue_save_settings() -> void:
	if _settings_save_timer == null:
		_settings_save_timer = Timer.new()
		_settings_save_timer.one_shot = true
		_settings_save_timer.wait_time = 0.4
		_settings_save_timer.timeout.connect(save_settings)
		add_child(_settings_save_timer)
	_settings_save_timer.start()


func save_settings() -> void:
	var data := {"settings_version": 1, "path_wait_indicator": path_wait_indicator, "note_skin": note_skin, "show_perfect_fx": show_perfect_fx, "show_timing_detail": show_timing_detail, "show_track_particles": show_track_particles, "mute_hit_sfx": mute_hit_sfx, "hit_sfx_custom_head": hit_sfx_custom_head, "path_sfx_custom": path_sfx_custom, "ffmpeg": ffmpeg_path, "frame_cap": frame_cap, "video_encoder": video_encoder, "audio_buffer_ms": audio_buffer_ms, "audio_device": audio_device, "audio_backend": audio_backend, "playtest_offset_ms": playtest_offset_ms, "audio_latency_ms": audio_latency_ms, "music_volume": music_volume, "sfx_volume": sfx_volume, "audio_duck": audio_duck, "dynamic_offset": dynamic_offset, "reduce_motion": reduce_motion, "playtest_auto": playtest_auto, "playtest_mirror": playtest_mirror, "playback_scroll": playback_scroll, "background_brightness": background_brightness, "mouse_tilt": mouse_tilt, "startup_tabs": startup_tabs, "osu_favorites": osu_favorites, "last_bias_ms": last_bias_ms, "cursor_scale": cursor_scale, "flow_scale": flow_scale, "aa_2d_level": aa_2d_level, "msaa_3d_level": msaa_3d_level, "ring_pad_rect": ring_pad_rect, "angle_divisions": angle_divisions, "note_detail_fine": note_detail_fine, "note_glow": note_glow, "track_glow": track_glow, "path_style": path_style, "bpm_lock_ms": bpm_lock_ms, "cursor_trail": cursor_trail, "fx_budget": fx_budget, "ring_3d_scale": ring_3d_scale, "bar_lines": bar_lines, "quality_preset": quality_preset, "auto_quality_preset": auto_quality_preset, "auto_quality_measured": auto_quality_measured, "renderer_mode": renderer_mode,
		"hud_scale": hud_scale, "hud_combo_mode": hud_combo_mode,
		"hud_judge_position": hud_judge_position, "hud_judge_filter": hud_judge_filter, "hud_opacity": hud_opacity,
		"hud_show_title": hud_show_title, "hud_show_difficulty": hud_show_difficulty,
		"hud_show_percent": hud_show_percent, "hud_show_time": hud_show_time,
		"hud_show_watermark": hud_show_watermark, "accuracy_mode": accuracy_mode,
		"mouse_keys": mouse_keys, "use_3d_ring": use_3d_ring,
		"flow_down": time_flows_down, "vertical_stretch": vertical_stretch, "hud_visible": hud_visible,
		"show_storyboard": show_storyboard, "show_storyboard_background": show_storyboard_background,
		"preview_width": preview_width, "inspector_width": inspector_width, "preview_collapsed": preview_collapsed,
		"auto_update": auto_update, "update_last_check_ms": update_last_check_ms}
	var file := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(data, "\t"))
		file.close()


func _set_initial_focus_notice() -> void:
	notice.emit("已载入示例谱：按空格播放，F5 试玩，Ctrl+S 保存。", "info")


func set_ffmpeg_path(path: String) -> void:
	ffmpeg_path = path.strip_edges()
	if ffmpeg_path.is_empty():
		ffmpeg_path = "ffmpeg"
	MediaIO.set_ffmpeg_exe(ffmpeg_path)
	save_settings()
	notice.emit("ffmpeg 路径：%s" % ffmpeg_path, "info")


## 选一个音频文件当「音符开头」音效（hit：tap / hold 头 / path 头）：复制进 user://sfx/，
## 之后即使原文件被移走或打包也能播。传空字符串恢复内置音；返回是否生效。
func set_hit_sfx_custom_head(source: String) -> bool:
	return _set_custom_sfx("head", source)


## 选一个音频文件当「Path 启动音」（slide：星星可以开始划的提示音）。
## 传空字符串恢复内置音；返回是否生效。
func set_path_sfx_custom(source: String) -> bool:
	return _set_custom_sfx("path", source)


func _set_custom_sfx(slot: String, source: String) -> bool:
	source = source.strip_edges()
	var stored := ""
	if not source.is_empty():
		if not MediaIO.is_supported_audio(source):
			notice.emit("不支持的音效格式：%s（可用 wav / ogg / mp3 / flac）" % source.get_extension(), "warning")
			return false
		# 两个槽用不同前缀，同一个文件分别选给「开头音效」和「Path 启动音」时不会互相覆盖。
		stored = _store_custom_sfx(source, "path-" if slot == "path" else "")
		if stored.is_empty():
			notice.emit("无法复制音效文件：%s" % source, "warning")
			return false
	var previous := path_sfx_custom if slot == "path" else hit_sfx_custom_head
	if slot == "path":
		path_sfx_custom = stored
	else:
		hit_sfx_custom_head = stored
	save_settings()
	# 换文件时清掉上一份副本（只清 user://sfx/ 里的），免得目录越攒越多；
	# 两个槽可能指向同一份文件，只有没人再用时才删。
	if previous != stored and previous.begins_with(CUSTOM_SFX_DIR + "/"):
		if previous != hit_sfx_custom_head and previous != path_sfx_custom:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(previous))
	appearance_changed.emit()
	var label := "Path 启动音" if slot == "path" else "音符开头音效"
	notice.emit("%s：%s" % [label, "内置" if stored.is_empty() else stored.get_file()], "info")
	return true


func _store_custom_sfx(source: String, prefix: String = "") -> String:
	# 已经在自定义目录里的（用户重复选择同一份）不用再复制。
	if source.begins_with(CUSTOM_SFX_DIR + "/"):
		return source
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CUSTOM_SFX_DIR))
	var target := "%s/%s%s" % [CUSTOM_SFX_DIR, prefix, source.get_file().validate_filename()]
	var err := DirAccess.copy_absolute(ProjectSettings.globalize_path(source), ProjectSettings.globalize_path(target))
	return target if err == OK else ""


func set_chart(new_chart: Chart, path: String = "", mark_dirty: bool = false) -> void:
	_live_change_pending = false
	note_drag_active = false
	# 打开别的谱面（不是难度组内部切换）时，旧的难度组作废。
	if not _switching_difficulty:
		set_path = ""
		if not difficulties.is_empty():
			difficulties.clear()
			difficulty_index = 0
			difficulties_changed.emit()
			import_set_changed.emit()
	chart_replaced.emit()
	chart = new_chart
	chart_path = path
	source_path = path
	dirty = mark_dirty
	playhead_beat = 0.0
	undo.clear()
	selected_notes.clear()
	# 打开/切换难度时旧结果不属于新谱面，先清空，等后台校验回来再填检查页。
	_validated_chart = null
	_validated_version = -1
	_validation_result = []
	selected_region_id = -1
	selected_shape_id = chart.default_shape_id if chart != null else "S0"
	selected_segment_index = -1
	selected_view_index = -1
	if chart != null:
		snap_division = GridDivisions.normalize(int(chart.editor.get("snap", snap_division)))
		# 滚动方向是全局视图偏好（已写进 settings.json）；不再让每张谱里的旧值
		# 在切标签时把它翻回去，否则「改了方向但下次打开又变回来」。
		beat_subdivisions = clampi(int(chart.editor.get("beat_subdivisions", 4)), 1, TimingMap.MAX_BEAT_SUBDIVISIONS)
		rail_snap = bool(chart.editor.get("rail_snap", true))
	chart_changed.emit()
	snap_changed.emit(snap_division)
	flow_changed.emit(time_flows_down)
	selection_changed.emit()
	playhead_changed.emit(playhead_beat)
	save_state_changed.emit()
	status_changed.emit()
	_emit_validation()
	if chart != null and not chart.load_warnings.is_empty():
		notice.emit("；".join(chart.load_warnings), "warning")
		chart.load_warnings.clear()


func apply_detected_timing(bpm: float, offset_ms: float, apply_offset: bool, audio_path: String) -> bool:
	if chart == null:
		return false
	if not is_finite(bpm) or bpm <= 0.0:
		notice.emit("BPM 无效，未应用音频。", "error")
		return false
	if not is_finite(offset_ms):
		notice.emit("offset 无效，未应用音频。", "error")
		return false
	if apply_offset:
		var period_ms := 60000.0 / maxf(1.0, bpm)
		if absf(offset_ms) > period_ms + 1.0:
			notice.emit("offset 超出单拍范围，未应用音频。", "error")
			return false
	var prepared := MediaIO.prepare_audio(audio_path)
	if prepared.is_empty():
		notice.emit("音频读取失败：%s" % MediaIO.last_error, "error")
		return false
	var stream := ChartIO.audio_stream_from_path(prepared)
	if stream == null or stream.get_length() <= 0.0:
		notice.emit("音频播放流加载失败：%s" % audio_path.get_file(), "error")
		return false
	var length_ms := stream.get_length() * 1000.0
	begin_edit()
	chart.audio_path = audio_path
	if not chart.timing.points.is_empty():
		chart.timing.points[0].bpm = clampf(bpm, 20.0, 600.0)
		chart.timing.sort_points()
	if apply_offset:
		chart.offset_ms = offset_ms
		chart.timing.offset_ms = offset_ms
	finish_edit()
	notice.emit("已应用 %s：%.1f BPM，offset %.0f ms，音频 %.2f 秒。" % [
		audio_path.get_file(), chart.timing.bpm_at(0.0), chart.offset_ms, length_ms / 1000.0,
	], "info")
	return true


func snapshot() -> Dictionary:
	if chart == null:
		return {}
	return ChartIO.chart_to_dict(chart)


func restore_snapshot(data: Dictionary) -> void:
	var restored := ChartIO.chart_from_dict(data)
	if restored == null:
		notice.emit("撤销失败：%s" % ChartIO.last_error, "error")
		return
	var previous := chart
	restored.project_dir = previous.project_dir if previous != null else ""
	restored.project_main_path = previous.project_main_path if previous != null else ""
	chart = restored
	# 难度套组与当前标签都持有旧 Chart 引用：不同步替换的话保存/切难度会写回撤销前的内容。
	for entry in difficulties:
		if entry.get("chart") == previous:
			entry["chart"] = restored
	if active_tab >= 0 and active_tab < tabs.size():
		var tab: DocTab = tabs[active_tab]
		if tab.chart == previous:
			tab.chart = restored
		for entry in tab.difficulties:
			if entry.get("chart") == previous:
				entry["chart"] = restored
		tab.undo = undo
	invalidate_snapshot_cache()
	_prune_selection()
	chart_changed.emit()
	selection_changed.emit()
	save_state_changed.emit()
	status_changed.emit()
	_emit_validation()


## 上一次提交后的谱面快照。复用它可以省掉「每次编辑都重新拍一遍 before」，
## 10k 音符下一次 chart_to_dict ≈ 200ms。只认同一个 Chart 对象，换谱自动失效。
var _last_snapshot: Dictionary = {}
var _last_snapshot_chart: Chart = null
var _gesture_timer: Timer = null


func invalidate_snapshot_cache() -> void:
	_last_snapshot = {}
	_last_snapshot_chart = null


func _cached_snapshot() -> Dictionary:
	if chart != null and _last_snapshot_chart == chart and not _last_snapshot.is_empty():
		return _last_snapshot
	return snapshot()


func _remember_snapshot(data: Dictionary) -> void:
	_last_snapshot = data
	_last_snapshot_chart = chart


## 预热撤销基线：打开环编辑器后先拍一次快照，第一次拖关键帧就不会
## 在鼠标按下那一帧卡一次全谱序列化。
func warm_snapshot() -> void:
	if chart == null:
		return
	if _last_snapshot_chart != chart or _last_snapshot.is_empty():
		_remember_snapshot(snapshot())


func mutate(callback: Callable, ring_only: bool = false) -> void:
	if chart == null:
		return
	var before := _cached_snapshot()
	callback.call()
	var after := snapshot()
	_remember_snapshot(after)
	if before == after:
		return
	undo.record(before)
	dirty = true
	_after_change(ring_only)


## 只动形状/镜头/边界的编辑：撤销照记，但不冲掉音符缓存。
func mutate_ring(callback: Callable) -> void:
	mutate(callback, true)


## 连续手势（滚轮缩放、步进按钮）：第一次 begin_edit，停手 0.6s 后 finish_edit。
## 一个手势只记一条撤销、只拍一次 before，不再每个滚轮档都做一次全谱快照。
func gesture_mutate_ring(callback: Callable) -> void:
	gesture_mutate(callback, true)


func gesture_mutate(callback: Callable, ring_only: bool = false) -> void:
	if chart == null:
		return
	if not _editing:
		begin_edit()
	callback.call()
	if ring_only:
		touch_ring_chart()
	else:
		touch_chart()
	if _gesture_timer == null:
		_gesture_timer = Timer.new()
		_gesture_timer.one_shot = true
		_gesture_timer.wait_time = 0.6
		_gesture_timer.timeout.connect(finish_edit)
		add_child(_gesture_timer)
	_gesture_timer.start()


func begin_edit() -> void:
	if _editing or chart == null:
		return
	_edit_before = _cached_snapshot()
	_editing = true


func finish_edit() -> void:
	if not _editing:
		return
	if _gesture_timer != null:
		_gesture_timer.stop()
	_flush_live_change()
	_editing = false
	var after := snapshot()
	_remember_snapshot(after)
	if _edit_before == after:
		return
	undo.record(_edit_before)
	dirty = true
	_after_change()


func _after_change(ring_only: bool = false) -> void:
	_commands_since_autosave += 1
	if chart != null:
		if ring_only:
			chart.mark_ring_dirty()
		else:
			chart.mark_dirty()
	if ring_only:
		ring_changed.emit()
	else:
		chart_changed.emit()
	save_state_changed.emit()
	status_changed.emit()
	_emit_validation()
	if _commands_since_autosave >= 20:
		autosave()


func touch_chart(moved: Array = []) -> void:
	## Emit live updates during a drag; the undo entry is recorded on finish_edit().
	# Mouse input may arrive several times per rendered frame. Full validation
	# belongs to the committed edit, not to every intermediate mouse position.
	_live_change_pending = true
	if moved.is_empty():
		live_change_full = true
	else:
		for note in moved:
			if note is Note and not live_moved_notes.has(note):
				live_moved_notes.append(note)
	if chart != null:
		if moved.is_empty():
			chart.mark_dirty()
		else:
			chart.mark_note_live(moved)


## 拖形状/镜头帧：只标形状脏，音符排序/路径缓存保持有效。
func touch_ring_chart() -> void:
	_live_change_pending = true
	_ring_live_pending = true
	if chart != null:
		chart.mark_ring_dirty()


func _flush_live_change() -> void:
	if not _live_change_pending:
		return
	_live_change_pending = false
	if _ring_live_pending:
		_ring_live_pending = false
		ring_live_changed.emit()
	else:
		chart_live_changed.emit()
	live_moved_notes.clear()
	live_change_full = false
	status_changed.emit()


## 鼠标回报率：只统计 1 秒。≥800Hz 的鼠标每秒产生上千个 motion 事件，
## 是「明明帧率够却觉得拖」的常见原因（Estella 也单独检测这一项）。
var mouse_poll_hz: int = 0
var _poll_events: int = 0
var _poll_since_usec: int = 0
## 最近一次输入的时刻：自动保存的快照拷贝避开连续操作。
var _last_activity_ms: int = 0
const IDLE_BEFORE_AUTOSAVE_MS := 500
## 快照拷贝每帧的预算。1 万音符完整快照约 70ms、仅校验约 49ms；
## 按 250µs 切片后单帧额外开销约 0.25ms，落在噪声里。
const CHART_COPY_SLICE_USEC := 250


func _input(event: InputEvent) -> void:
	_last_activity_ms = Time.get_ticks_msec()
	if event is InputEventMouseMotion:
		var now := Time.get_ticks_usec()
		if _poll_since_usec == 0:
			_poll_since_usec = now
		_poll_events += 1
		if now - _poll_since_usec >= 1000000:
			mouse_poll_hz = _poll_events
			_poll_events = 0
			_poll_since_usec = now


func _process(delta: float) -> void:
	_flush_live_change()
	_validation_timer -= delta
	_autosave_pending = _autosave_pending and dirty
	if _chart_worker != null and not _chart_worker.is_alive():
		_finish_chart_work()
	if _chart_worker != null or _chart_copying or _editing or chart == null:
		return
	var validate: bool = _validation_pending and _validation_timer <= 0.0
	var save: bool = _autosave_pending and dirty
	if validate or save:
		# 自动保存可以等用户停手：1 万音符的快照要分几十帧拷，别插在连续操作里。
		# 校验不推迟——试玩按钮最多等 8 秒就退回同步校验。
		if not validate and Time.get_ticks_msec() - _last_activity_ms < IDLE_BEFORE_AUTOSAVE_MS:
			return
		_begin_chart_work(validate, save)


func _begin_chart_work(validate: bool, save: bool) -> void:
	var source: Chart = chart
	var version: int = source.version
	var saving: bool = save and dirty
	_chart_copying = true
	# 仅校验时只需拷贝 Validator 会读的字段；同时要自动保存时才拷贝完整音符。
	var detached: Chart = await _copy_chart_for_worker(source, version, not saving)
	_chart_copying = false
	if detached == null:
		return
	var target: String = ""
	if saving:
		target = autosave_path()
		_autosave_pending = false
	if validate:
		_validation_pending = false
	_job_chart = source
	_job_version = version
	_chart_worker = Thread.new()
	# Transfer the snapshot out of the bound arguments so its resources can
	# also be released on the worker when the job ends.
	var input: Array[Chart] = [detached]
	var error: Error = _chart_worker.start(_run_chart_work.bind(input, validate, target), Thread.PRIORITY_LOW)
	if error != OK:
		_chart_worker = null
		_job_chart = null
		if save:
			notice.emit("无法启动自动保存，下次将重试。", "warning")
		if validate:
			# Thread creation can fail under system pressure. Keep validation
			# available for the explicit playtest request.
			_accept_chart_validation(source, version, Validator.validate(detached, true))


func _copy_chart_for_worker(source: Chart, version: int, validation_only: bool = false) -> Chart:
	# Copy raw fields so validation sees the exact draft, including invalid values
	# and legacy data that would be normalized by a file round-trip.
	var copy := Chart.new()
	copy.format_version = source.format_version
	copy.audio_path = source.audio_path
	copy.video_path = source.video_path
	copy.video_offset_ms = source.video_offset_ms
	copy.video_fps = source.video_fps
	copy.video_opacity = source.video_opacity
	copy.offset_ms = source.offset_ms
	copy.difficulty = source.difficulty
	copy.metadata = source.metadata.duplicate(true)
	copy.timing = TimingMap.new()
	copy.timing.offset_ms = source.timing.offset_ms
	copy.default_shape_id = source.default_shape_id
	copy.shapes = {}
	copy.events = []
	copy.shape_keys = source.shape_keys.duplicate(true)
	copy.load_warnings = source.load_warnings.duplicate()
	copy.view_states = []
	copy.regions = []
	copy.notes = []
	copy.project_dir = source.project_dir
	copy.project_main_path = source.project_main_path
	copy.version = source.version
	copy.note_version = source.note_version
	copy.ring_version = source.ring_version
	copy.commands = source.commands
	copy.editor = source.editor.duplicate(true)
	copy.palette = source.palette.duplicate(true)
	copy.groups = source.groups
	copy.current_group = source.current_group
	copy.group_bpm_points = source.group_bpm_points
	copy.timing.points.clear()
	for point in source.timing.points:
		copy.timing.points.append(TimingPoint.new(point.beat, point.bpm, point.beats_per_bar))
	copy.timing.signatures.clear()
	for signature in source.timing.signatures:
		copy.timing.signatures.append(TimeSignature.new(signature.beat, signature.numerator, signature.denominator))
	for key: Variant in source.shapes:
		var shape: BoundaryShape = source.shapes[key] as BoundaryShape
		if shape == null:
			copy.shapes[key] = null
			continue
		var new_shape := BoundaryShape.new()
		new_shape.id = shape.id
		new_shape.closed = shape.closed
		for segment in shape.segments:
			new_shape.segments.append(BoundarySegment.new(segment.u0, segment.u1, segment.p0, segment.p1, segment.ix, segment.iy, segment.gap))
		copy.shapes[key] = new_shape
	for event in source.events:
		copy.events.append(dict_to_inst(inst_to_dict(event)))
	for state in source.view_states:
		copy.view_states.append(dict_to_inst(inst_to_dict(state)))
	for region in source.regions:
		copy.regions.append(dict_to_inst(inst_to_dict(region)))
	var source_notes: Array[Note] = source.notes
	copy.notes.resize(source_notes.size())
	var in_tree: bool = is_inside_tree()
	var slice_start: int = Time.get_ticks_usec()
	for index in source_notes.size():
		copy.notes[index] = _copy_note_for_worker(source_notes[index], validation_only)
		if in_tree and Time.get_ticks_usec() - slice_start >= CHART_COPY_SLICE_USEC:
			await get_tree().process_frame
			if chart != source or source.version != version:
				return null
			slice_start = Time.get_ticks_usec()
	return copy


func _copy_note_for_worker(source: Note, validation_only: bool = false) -> Note:
	# Validator.validate() 及其 Chart/JudgeMath 辅助函数会读取的字段；
	# 保持清单精确，未列出的字段在副本里保持默认值。
	var copy := Note.new()
	copy.id = source.id
	copy.type = source.type
	copy.beat = source.beat
	copy.angle = source.angle
	copy.width = source.width
	copy.sized = source.sized
	copy.size_ratio = source.size_ratio
	copy.end_beat = source.end_beat
	copy.tail_angle = source.tail_angle
	copy.tail_width = source.tail_width
	copy.tolerance = source.tolerance
	copy.samples_per_beat = source.samples_per_beat
	copy.radius = source.radius
	copy.space = source.space
	if not source.trace_pts.is_empty():
		copy.trace_pts = source.trace_pts.duplicate(true)
	copy.enabled = source.enabled
	copy.group_id = source.group_id
	copy.pair_id = source.pair_id
	if validation_only:
		return copy
	copy.wait_beat = source.wait_beat
	copy.hold = source.hold
	copy.path_speed = source.path_speed
	copy.path_style = source.path_style
	if not source.path_gaps.is_empty():
		copy.path_gaps = source.path_gaps.duplicate(true)
	if not source.visual_pts.is_empty():
		copy.visual_pts = source.visual_pts.duplicate(true)
	copy.path_centrifuge = source.path_centrifuge
	copy.path_axis = source.path_axis
	copy.path_controls_set = source.path_controls_set
	copy.path_head_local = source.path_head_local
	copy.path_part = source.path_part
	copy.path_prev_id = source.path_prev_id
	copy.path_next_id = source.path_next_id
	copy.path_chain = source.path_chain
	copy.path_legacy = source.path_legacy
	copy.anchor_pair = source.anchor_pair
	copy.color = source.color
	copy.local_id = source.local_id
	copy.has_custom_color = source.has_custom_color
	copy.custom_color = source.custom_color
	copy.has_trail_color = source.has_trail_color
	copy.trail_color = source.trail_color
	copy.show_trail = source.show_trail
	copy.path_custom_shape = source.path_custom_shape
	copy.lock = source.lock
	copy.seek_orien = source.seek_orien
	copy.seek_pending = source.seek_pending
	copy.bell_radius = source.bell_radius
	copy.hs = source.hs
	copy.sv = source.sv
	copy.head_speed = source.head_speed
	copy.spawn = source.spawn
	copy.bounce = source.bounce
	copy.bounce_dir = source.bounce_dir
	copy.touch_start = source.touch_start
	copy.touch_end = source.touch_end
	return copy


static func _run_chart_work(input: Array[Chart], validate: bool, target: String) -> Dictionary:
	var detached: Chart = input.pop_back()
	var result: Dictionary = {}
	if not target.is_empty():
		result["save"] = ChartIO.write_chart_text(target, ChartIO.to_json(detached))
	if validate:
		result["validation"] = Validator.validate(detached, true)
	return result


func _finish_chart_work() -> void:
	var result: Dictionary = _chart_worker.wait_to_finish()
	_chart_worker = null
	var source: Chart = _job_chart
	var version: int = _job_version
	_job_chart = null
	if result.has("save"):
		var saved: Dictionary = result["save"]
		if saved["code"] != OK:
			notice.emit("自动保存失败：%s" % saved["message"], "warning")
		elif source == chart and version == chart.version:
			_commands_since_autosave = 0
			status_changed.emit()
	if result.has("validation"):
		_accept_chart_validation(source, version, result["validation"])


func _accept_chart_validation(source: Chart, version: int, issues: Array[Dictionary]) -> void:
	if chart != source or source.version != version:
		return
	_validated_chart = source
	_validated_version = version
	_validation_result = issues
	_validation_pending = false
	validation_changed.emit(issues)


func _exit_tree() -> void:
	if _settings_save_timer != null and not _settings_save_timer.is_stopped():
		save_settings()
	if _chart_worker != null:
		_chart_worker.wait_to_finish()
		_chart_worker = null


func undo_chart() -> void:
	if chart == null or not undo.can_undo():
		return
	var current := snapshot()
	restore_snapshot(undo.undo(current))
	dirty = true
	save_state_changed.emit()
	status_changed.emit()


func redo_chart() -> void:
	if chart == null or not undo.can_redo():
		return
	var current := snapshot()
	restore_snapshot(undo.redo(current))
	dirty = true
	save_state_changed.emit()
	status_changed.emit()


func save_chart() -> bool:
	if chart == null:
		return false
	var target := chart_path if not chart_path.is_empty() else set_path
	if target.is_empty():
		notice.emit("请先另存为（Ctrl+Shift+S）", "warning")
		return false
	# 旧的单文件 / 用户 .set.json 只读；转谱阶段生成的 user://sets/*.set.json 要能原位更新。
	if target.to_lower().ends_with(".set.json") and target.begins_with("user://sets/") \
			and not ChartIO.is_project_path(target):
		return _write_staged_import_set(target)
	if FileAccess.file_exists(target) and not ChartIO.is_project_path(target):
		notice.emit("这个文件是旧格式，请用「另存为」转成 .tmc 工程文件夹。", "warning")
		return false
	return _write_project(ChartIO.project_dir_for(target))


## 转谱窗口的临时套组：是导入素材转码/裁剪后要写回的源文件，不复制工程素材。
func _write_staged_import_set(path: String) -> bool:
	if chart == null:
		return false
	chart.offset_ms = chart.timing.offset_ms
	var entries: Array = difficulties
	if entries.is_empty():
		entries = [{"name": String(chart.metadata.get("version", chart.difficulty)), "stars": -1.0, "chart": chart}]
	var first: Chart = (entries[0] as Dictionary).get("chart", chart)
	var title := String(first.metadata.get("title", "")) if first != null else ""
	var err := ChartIO.save_set(path, entries, title, import_source)
	if err != OK:
		notice.emit("保存失败：%s" % ChartIO.last_error, "error")
		return false
	set_path = path
	chart_path = path
	source_path = path
	dirty = false
	_commands_since_autosave = 0
	save_state_changed.emit()
	status_changed.emit()
	notice.emit("已保存 %s" % path.get_file(), "info")
	return true


## 所有保存都走这里：把当前难度组写进工程文件夹（set.json + audio/ + cover/）。
func _write_project(dir: String) -> bool:
	if chart == null:
		return false
	var errors := Validator.errors(validation_issues())
	if not errors.is_empty():
		notice.emit("有 %d 个校验错误，仍保存当前内容；建议修复：%s" % [errors.size(), errors[0].get("message", "")], "warning")
	var faint := low_contrast_note_count()
	chart.offset_ms = chart.timing.offset_ms
	var entries: Array = difficulties
	if entries.is_empty():
		entries = [{"name": String(chart.metadata.get("version", chart.difficulty)), "stars": -1.0, "chart": chart}]
	var first: Chart = (entries[0] as Dictionary).get("chart", chart)
	var title := String(first.metadata.get("title", "")) if first != null else ""
	var err := ChartIO.save_project(entries, dir, title, import_source, difficulty_index)
	if err != OK:
		notice.emit("保存失败：%s" % ChartIO.last_error, "error")
		return false
	set_path = ChartIO.project_main_path(dir)
	chart_path = set_path
	source_path = set_path
	dirty = false
	_commands_since_autosave = 0
	save_state_changed.emit()
	status_changed.emit()
	if faint > 0:
		notice.emit("已保存 %s；其中 %d 个音符的配色与背景对比度偏低，可能看不清（不影响保存）" % [_display_name_for_path(chart_path), faint], "warning")
	else:
		notice.emit("已保存 %s" % _display_name_for_path(chart_path), "info")
	return true


func save_chart_as(path: String) -> bool:
	# 统一成工程文件夹；用户选中的目录直接写进去。
	var dir := path
	if path.to_lower().ends_with(".json"):
		dir = path.get_basename()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	set_path = ""
	return _write_project(dir)


func load_chart(path: String) -> bool:
	# .set.json 是难度套组：走套组流程，顶部会出现难度下拉。
	if _is_set_file(path):
		return open_set_file(path)
	# .tmc / .lbp 包优先于“同名文件夹”：单个 zip 是只读来源。
	if not DirAccess.dir_exists_absolute(path) and LBPIO.is_package(path):
		return _open_package(path)
	if ChartIO.is_project_path(path):
		return open_project(path)
	if DirAccess.dir_exists_absolute(path) and ChartIO.is_three_file_path(path):
		var three_chart := ChartIO.load_three_file(path)
		if three_chart == null:
			notice.emit("打开失败：%s" % ChartIO.last_error, "error")
			return false
		set_chart(three_chart, path)
		notice.emit("已打开谱面文件夹 %s（保存时转成 .tmc 工程）" % path.get_file(), "info")
		return true
	var loaded := ChartIO.load_chart(path)
	if loaded == null:
		notice.emit("打开失败：%s" % ChartIO.last_error, "error")
		return false
	set_chart(loaded, path)
	notice.emit("已打开 %s" % path.get_file(), "info")
	return true


## .tmc / .lbp 包：单个 zip（谱面 JSON + 音频/曲绘/视频/故事板）；导出自难度组时带回整组。
func _open_package(path: String) -> bool:
	return apply_package(path, LBPIO.read_package(path))


## 应用已经解析好的包结果；素材已由调用方在主线程解包。
func apply_package(path: String, pack: Dictionary) -> bool:
	if pack.is_empty():
		notice.emit("打开失败：%s" % LBPIO.last_error, "error")
		return false
	var entries: Array = pack.get("entries", [])
	difficulties.clear()
	for entry in entries:
		difficulties.append(entry)
	# 谱面包是只读来源：保存走「另存为」。
	chart_path = ""
	set_path = ""
	dirty = false
	if not switch_difficulty(int(pack.get("index", 0))):
		notice.emit("打开失败：谱面包里没有可用难度", "error")
		return false
	source_path = path
	notice.emit("已打开谱面包 %s（%d 个难度）" % [path.get_file(), entries.size()], "info")
	return true


## 同一张谱面的比较键：统一成绝对路径；工程文件夹和它的 set.json / main.json 算同一个。
static func source_key(path: String) -> String:
	if path.is_empty():
		return ""
	var full := ProjectSettings.globalize_path(path).simplify_path()
	if ChartIO.is_project_path(full) or ChartIO.is_three_file_path(full):
		full = ChartIO.project_dir_for(full)
	# Windows / macOS 的默认文件系统不区分大小写。
	if OS.get_name() in ["Windows", "macOS"]:
		full = full.to_lower()
	return full


## 已经开着的标签里有没有这张谱面；返回标签下标，没有就 -1。
func find_open_tab(path: String) -> int:
	var key := source_key(path)
	if key.is_empty():
		return -1
	for i in tabs.size():
		# 当前标签的实时来源路径比暂存副本新（另存为之后旧路径会过期）。
		var tab_source: String = source_path if i == active_tab else String(tabs[i].source_path)
		if source_key(tab_source) == key:
			return i
	return -1


## ── 标签页 ─────────────────────────────────────────────────────────────────
## 每个标签保存一份完整的文档状态；切换时把当前状态存回去，再把目标状态装进来。
class DocTab:
	var title: String = "未命名"
	var chart: Chart = null
	var chart_path: String = ""
	var set_path: String = ""
	var source_path: String = ""
	var difficulties: Array[Dictionary] = []
	var difficulty_index: int = 0
	var dirty: bool = false
	var playhead_beat: float = 0.0
	var undo := UndoStack.new()


func ensure_tab() -> void:
	if not tabs.is_empty():
		stash_active_tab()
		tabs_changed.emit()
		return
	var tab := DocTab.new()
	tab.title = _tab_title_for_current()
	_copy_current_to(tab)
	tabs.append(tab)
	active_tab = 0
	tabs_changed.emit()


func stash_active_tab() -> void:
	if active_tab < 0 or active_tab >= tabs.size():
		return
	_copy_current_to(tabs[active_tab])
	tabs[active_tab].title = _tab_title_for_current()


func _copy_current_to(tab: DocTab) -> void:
	tab.chart = chart
	tab.chart_path = chart_path
	tab.set_path = set_path
	tab.source_path = source_path
	tab.difficulties = difficulties.duplicate()
	tab.difficulty_index = difficulty_index
	tab.dirty = dirty
	tab.playhead_beat = playhead_beat
	tab.undo = undo


## 把当前文档作为新标签放进标签栏（导入/打开新谱面时调用）。
func add_tab_from_current(title: String = "") -> void:
	var tab := DocTab.new()
	_copy_current_to(tab)
	tab.title = title if not title.is_empty() else _tab_title_for_current()
	tabs.append(tab)
	active_tab = tabs.size() - 1
	tabs_changed.emit()


func activate_tab(index: int) -> void:
	if index < 0 or index >= tabs.size() or index == active_tab:
		return
	stash_active_tab()
	active_tab = index
	var tab: DocTab = tabs[index]
	# set_chart 会清空 undo；先换成临时栈，免得洗掉上一个标签的历史。
	undo = UndoStack.new()
	_switching_difficulty = true
	set_chart(tab.chart, tab.chart_path, tab.dirty)
	_switching_difficulty = false
	source_path = tab.source_path
	set_path = tab.set_path
	difficulties = tab.difficulties.duplicate()
	difficulty_index = tab.difficulty_index
	undo = tab.undo
	playhead_beat = tab.playhead_beat
	import_set_changed.emit()
	difficulties_changed.emit()
	playhead_changed.emit(playhead_beat)
	_update_window_title()
	tabs_changed.emit()


func close_tab(index: int) -> void:
	if index < 0 or index >= tabs.size():
		return
	if index == active_tab:
		tabs.remove_at(index)
		if tabs.is_empty():
			set_chart(DemoChart.make_empty({"bpm": 120.0}), "", false)
			add_tab_from_current("未命名")
			return
		active_tab = -1
		activate_tab(clampi(index, 0, tabs.size() - 1))
	else:
		tabs.remove_at(index)
		if index < active_tab:
			active_tab -= 1
	tabs_changed.emit()


func tab_label(index: int) -> String:
	if index == active_tab:
		return ("● " if dirty else "") + _tab_title_for_current()
	if index < 0 or index >= tabs.size():
		return ""
	var tab: DocTab = tabs[index]
	return ("● " if tab.dirty else "") + tab.title


func _display_name_for_path(path: String) -> String:
	if DirAccess.dir_exists_absolute(path):
		return path.get_file()
	if path.get_file().to_lower() in ["main.json", "main.tmc"]:
		return path.get_base_dir().get_file()
	return path.get_file().get_basename()


func _tab_title_for_current() -> String:
	if not set_path.is_empty():
		return _display_name_for_path(set_path)
	if not chart_path.is_empty():
		return _display_name_for_path(chart_path)
	var title := String(chart.metadata.get("title", "")) if chart != null else ""
	return title if not title.is_empty() else "未命名"


## 导入失败时把当前标签的难度组/路径恢复回来（open_import_source 会先清空它们）。
func restore_active_tab() -> void:
	if active_tab < 0 or active_tab >= tabs.size():
		return
	var tab: DocTab = tabs[active_tab]
	set_path = tab.set_path
	difficulties = tab.difficulties.duplicate()
	difficulty_index = tab.difficulty_index
	import_set_changed.emit()
	difficulties_changed.emit()


func _is_set_file(path: String) -> bool:
	return ChartIO.is_set_file(path)


func new_chart(meta: Dictionary) -> void:
	set_chart(DemoChart.make_empty(meta), "", true)
	notice.emit("新谱面已创建；先设置 BPM/offset，再画第一条边界。", "info")


func import_osz(path: String, difficulty_index: int = 0) -> bool:
	var result := OsuIO.import_osz(path, difficulty_index)
	last_import_report = String(result.get("report", ""))
	if result.is_empty():
		notice.emit("osu! 导入失败：%s" % OsuIO.last_error, "error")
		return false
	var imported: Chart = result["chart"]
	set_chart(imported, "", true)
	var stream := ChartIO.audio_stream_from_path(imported.audio_path)
	if stream is AudioStream:
		last_import_report += "\n音频流已加载：%s（%.1fs）" % [imported.audio_path.get_file(), stream.get_length()]
		print("[audio] imported ", imported.audio_path, " len=", stream.get_length())
	else:
		last_import_report += "\n音频流未加载：%s" % imported.audio_path
		print("[audio] FAILED to load ", imported.audio_path)
	notice.emit("已导入 %s：%d 个音符，%d 个 BPM 点。请另存为 JSON。" % [path.get_file(), imported.notes.size(), imported.timing.points.size()], "info")
	return true


func import_maimai(path: String, difficulty_index: int = 0) -> bool:
	var imported := SimaiIO.import_maidata(path, difficulty_index)
	last_import_report = SimaiIO.last_report
	if imported == null:
		notice.emit("舞萌导入失败：%s" % SimaiIO.last_error, "error")
		return false
	set_chart(imported, "", true)
	notice.emit("已导入 %s：%d 个音符，%d 个 BPM 点。请另存为 JSON。" % [path.get_file(), imported.notes.size(), imported.timing.points.size()], "info")
	return true


func export_package(path: String) -> bool:
	if chart == null:
		return false
	var err := LBPIO.export_package(chart, path, difficulties, difficulty_index)
	if err != OK:
		notice.emit("导出 .tmc 失败：%s" % LBPIO.last_error, "error")
		return false
	# 从难度组导出的包会把整组带走，重开时难度下拉还在。
	var count := maxi(1, difficulties.size())
	if not LBPIO.last_warning.is_empty():
		notice.emit("已导出 %s（%d 个难度），但%s" % [path.get_file(), count, LBPIO.last_warning], "warning")
	else:
		notice.emit("已导出 %s（%d 个难度）" % [path.get_file(), count], "info")
	return true


func autosave() -> void:
	# 基准与无头测试（单元测试、编辑器审计）会临时换掉当前谱面，
	# 自动保存会把用户正在编辑的 autosave.json 覆盖成测试谱面。
	if DisplayServer.get_name() == "headless" or "--bench" in OS.get_cmdline_user_args():
		return
	if chart != null and dirty:
		_autosave_pending = true


func autosave_path() -> String:
	return "user://autosave_import.json" if child_window else "user://autosave.json"


func load_autosave() -> bool:
	var path := autosave_path()
	if not FileAccess.file_exists(path):
		notice.emit("没有自动保存文件", "warning")
		return false
	var loaded := ChartIO.load_chart(path)
	if loaded == null:
		notice.emit("自动保存损坏：%s" % ChartIO.last_error, "error")
		return false
	set_chart(loaded, "", true)
	notice.emit("已恢复自动保存；请另存为正式文件。", "info")
	return true


func _on_autosave_timer() -> void:
	autosave()


## 谱面内容（音符/区域/事件/音频）真正的末尾。
func chart_content_end_beats() -> float:
	return chart.content_end_beat() if chart != null else 0.0


## 编辑器可滚动/可跳转的终点：内容末尾 + 4 小节。
func chart_limit_beats() -> float:
	return chart.end_limit_beat() if chart != null else 0.0


func set_playhead(beat: float) -> void:
	if chart == null:
		return
	playhead_beat = clampf(beat, -4.0, chart_limit_beats())
	playhead_changed.emit(playhead_beat)


## 用户发起的跳转：点时间轴、拖进度条、按定位按钮都走这里。
## 播放中光改 playhead_beat 会被下一帧的音频推进覆盖，所以要先发信号让播放器重新对齐。
func seek(beat: float) -> void:
	if chart == null:
		return
	var target := clampf(beat, -4.0, chart_limit_beats())
	seek_requested.emit(target)
	set_playhead(target)


func snap_beat(beat: float, bypass: bool = false) -> float:
	return GridDivisions.snap(beat, snap_division, bypass)


## 画布拍轴：顶栏「网格 小节线：N」的 1/N 拍线。时间线画布与环预览共用。
func snap_grid_beat(beat: float) -> float:
	return TimingMap.nearest_beat_subdivision(beat, beat_subdivisions)


## 轨道轴：角度等分竖线，受顶栏「轨道吸附」开关控制；u ∈ [0,1]。
func snap_rail_u(u: float) -> float:
	if not rail_snap:
		return u
	return TimingMap.nearest_angle_u(u, angle_divisions)


func set_snap_division(division: int) -> void:
	var normalized := GridDivisions.normalize(division)
	if chart != null:
		chart.editor["snap"] = normalized
	if snap_division == normalized:
		return
	snap_division = normalized
	snap_changed.emit(snap_division)
	status_changed.emit()


## 小节线 N 跟谱走：写进 editor，切标签页时由 set_chart 读回。
func set_beat_subdivisions(value: int) -> void:
	var clamped := clampi(value, 1, TimingMap.MAX_BEAT_SUBDIVISIONS)
	if chart != null:
		chart.editor["beat_subdivisions"] = clamped
	if beat_subdivisions == clamped:
		return
	beat_subdivisions = clamped
	status_changed.emit()


func set_rail_snap(on: bool) -> void:
	if chart != null:
		chart.editor["rail_snap"] = on
	if rail_snap == on:
		return
	rail_snap = on
	status_changed.emit()


func set_time_flows_down(down: bool) -> void:
	if chart != null:
		chart.editor["flow_down"] = down
	if time_flows_down == down:
		return
	time_flows_down = down
	save_settings()
	flow_changed.emit(down)
	status_changed.emit()


func set_hud_visible(on: bool) -> void:
	if hud_visible == on:
		return
	hud_visible = on
	save_settings()
	appearance_changed.emit()


func set_vertical_stretch(value: float) -> void:
	var clamped := clampf(snappedf(value, 0.1), 0.0, 10.0)
	if is_equal_approx(vertical_stretch, clamped):
		return
	vertical_stretch = clamped
	queue_save_settings()
	stretch_changed.emit(vertical_stretch)


func request_audio_import() -> void:
	audio_import_requested.emit()


func request_audio_detect() -> void:
	audio_detect_requested.emit(chart.audio_path if chart != null else "")


## Writes an auto-detected tempo into the chart. The base BPM always lives on
## the first timing point (the inspector labels it "基准 BPM"), and the offset is
## mirrored into both Chart.offset_ms and TimingMap.offset_ms because the save
## path treats the timing map as authoritative.
func set_tool(new_tool: String) -> void:
	tool = new_tool
	boundary_mode = new_tool == "boundary"
	tool_changed.emit(tool)
	status_changed.emit()


func select_note(note_id: int, additive: bool = false) -> void:
	if not additive:
		selected_notes.clear()
		selected_region_id = -1
		selected_view_index = -1
	if note_id >= 0 and not selected_notes.has(note_id):
		selected_notes.append(note_id)
	selection_changed.emit()
	status_changed.emit()


func toggle_note_selection(note_id: int) -> void:
	if note_id < 0:
		return
	selected_region_id = -1
	selected_view_index = -1
	if selected_notes.has(note_id):
		selected_notes.erase(note_id)
	else:
		selected_notes.append(note_id)
	selection_changed.emit()
	status_changed.emit()


func mirror_selected_notes() -> void:
	var notes := selection_with_partners()
	if notes.is_empty():
		return
	begin_edit()
	for note in notes:
		note.mirror_u()
	finish_edit()
	notice.emit("已镜像 %d 个音符" % notes.size(), "info")


func rotate_selected_notes(degrees: float) -> void:
	# 带上 Anchor 伙伴：只转一颗会把 180° 转歪（数据仍合法，但看着就是错的）。
	var notes := selection_with_partners()
	if notes.is_empty():
		return
	begin_edit()
	for note in notes:
		note.angle = fposmod(note.angle + degrees, 360.0)
		note.tail_angle = fposmod(note.tail_angle + degrees, 360.0)
		for point in note.visual_pts:
			point["da"] = float(point.get("da", 0.0)) + degrees
		if note.type == "path":
			var rad := deg_to_rad(degrees)
			for point in note.trace_pts:
				var x := float(point.get("x", 0.0))
				var y := float(point.get("y", 0.0))
				point["x"] = x * cos(rad) - y * sin(rad)
				point["y"] = x * sin(rad) + y * cos(rad)
	finish_edit()
	notice.emit("已旋转 %d 个音符 %.0f°" % [notes.size(), degrees], "info")


func copy_selected_notes() -> void:
	clipboard_notes.clear()
	var notes := selection_with_partners()
	if notes.is_empty():
		return
	var base_beat := INF
	for note in notes:
		base_beat = minf(base_beat, note.beat)
	for note in notes:
		var data := note.to_dict()
		data["beat"] = note.beat - base_beat
		data["end_beat"] = note.end_beat - base_beat
		clipboard_notes.append(data)
	notice.emit("已复制 %d 个音符" % notes.size(), "info")


func paste_notes() -> void:
	if chart == null or clipboard_notes.is_empty():
		return
	var base_beat := playhead_beat
	var pasted: Array[int] = []
	begin_edit()
	for data in clipboard_notes:
		var note := Note.from_dict(data)
		note.id = chart.next_note_id()
		note.beat = base_beat + float(data.get("beat", 0.0))
		note.end_beat = base_beat + float(data.get("end_beat", 0.0))
		chart.notes.append(note)
		pasted.append(note.id)
	finish_edit()
	select_notes(pasted)
	notice.emit("已粘贴 %d 个音符" % pasted.size(), "info")


func select_notes(ids: Array[int]) -> void:
	selected_notes = ids.duplicate()
	selected_region_id = -1
	selected_view_index = -1
	selection_changed.emit()
	status_changed.emit()


func select_region(region_id: int) -> void:
	selected_notes.clear()
	selected_region_id = region_id
	selected_view_index = -1
	selection_changed.emit()
	status_changed.emit()


func select_shape(shape_id: String) -> void:
	selected_shape_id = shape_id
	selection_changed.emit()
	status_changed.emit()


func select_segment(index: int) -> void:
	selected_segment_index = index
	selection_changed.emit()
	status_changed.emit()


func select_view(index: int) -> void:
	selected_view_index = index
	if chart != null and index >= 0 and index < chart.view_states.size():
		selected_view_id = chart.view_states[index].id
	else:
		selected_view_id = 0
	selection_changed.emit()
	status_changed.emit()


func clear_selection() -> void:
	selected_notes.clear()
	selected_region_id = -1
	selected_view_index = -1
	selected_view_id = 0
	selection_changed.emit()
	status_changed.emit()


func get_selected_notes() -> Array[Note]:
	var result: Array[Note] = []
	# 这个函数被 Preview3D 和画布每帧调用：空选直接返回，否则走 Chart 的
	# id→音符缓存（O(选中数)），不能遍历全谱。
	if chart == null or selected_notes.is_empty():
		return result
	var by_id := chart.notes_by_id()
	for id in selected_notes:
		var note: Note = by_id.get(id)
		if note != null:
			result.append(note)
	return result


## 选中 Anchor 时把同拍、同 pairId 的伙伴一并带上：删除/复制/镜像按整对处理。
func with_anchor_partners(notes: Array) -> Array[Note]:
	var result: Array[Note] = []
	var seen := {}
	for raw in notes:
		var note := raw as Note
		if note == null or seen.has(note.id):
			continue
		seen[note.id] = true
		result.append(note)
		if note.type == "anchor" and chart != null:
			var partner := chart.anchor_partner(note)
			if partner != null and not seen.has(partner.id):
				seen[partner.id] = true
				result.append(partner)
	return result


func selection_with_partners() -> Array[Note]:
	return with_anchor_partners(get_selected_notes())


func get_selected_note() -> Note:
	var notes := get_selected_notes()
	return notes[0] if notes.size() == 1 else null


func get_selected_region() -> Region:
	if chart == null or selected_region_id < 0:
		return null
	for region in chart.regions:
		if region.id == selected_region_id:
			return region
	return null


func get_selected_shape() -> BoundaryShape:
	if chart == null:
		return null
	return chart.get_shape(selected_shape_id)


func get_selected_view() -> ViewState:
	if chart == null:
		return null
	if selected_view_id > 0:
		var by_id := chart.view_state_by_id(selected_view_id)
		if by_id != null:
			return by_id
	if selected_view_index < 0 or selected_view_index >= chart.view_states.size():
		return null
	return chart.view_states[selected_view_index]


func _prune_selection() -> void:
	var valid_notes: Array[int] = []
	for note in chart.notes:
		if selected_notes.has(note.id):
			valid_notes.append(note.id)
	selected_notes = valid_notes
	if selected_region_id >= 0:
		var found := false
		for region in chart.regions:
			if region.id == selected_region_id:
				found = true
				break
		if not found:
			selected_region_id = -1
	if chart.get_shape(selected_shape_id) == null:
		selected_shape_id = chart.default_shape_id
	if selected_view_id > 0:
		var state := chart.view_state_by_id(selected_view_id)
		if state == null:
			selected_view_id = 0
			selected_view_index = -1
		else:
			selected_view_index = chart.view_states.find(state)
	elif selected_view_index >= chart.view_states.size():
		selected_view_index = -1
	selected_segment_index = -1


func _emit_validation() -> void:
	_validation_pending = true
	_validation_timer = 0.12


func validation_issues() -> Array[Dictionary]:
	if chart == null:
		return []
	if chart == _validated_chart and chart.version == _validated_version:
		return _validation_result
	return Validator.validate(chart)


func validate_for_playtest(source: Chart) -> Array[Dictionary]:
	var version: int = source.version
	if source == _validated_chart and version == _validated_version:
		return _validation_result
	_validation_pending = true
	_validation_timer = 0.0
	# 后台校验可能因为编辑打断、线程失败等原因永远不回来。试玩按钮
	# 不能因此一直没反应：兜底时限到了就同步算一次（旧行为）。
	var deadline := Time.get_ticks_msec() + 8000
	while is_inside_tree() and chart == source and source.version == version:
		if source == _validated_chart and version == _validated_version:
			return _validation_result
		# 任务已经结束但结果没被接受（比如 worker 报错）：重新排一次。
		if not _validation_pending and _chart_worker == null and not _chart_copying:
			_validation_pending = true
			_validation_timer = 0.0
		if Time.get_ticks_msec() >= deadline:
			var issues := Validator.validate(source)
			_accept_chart_validation(source, version, issues)
			return issues
		await get_tree().process_frame
	return []


## 保存时的颜色提示：统计自定义色或配色组色与舞台背景对比度过低的音符。
## 设计文档要求“提示但不阻止保存”，所以只发 warning，不做拦截。
func low_contrast_note_count() -> int:
	return _low_contrast_count(chart)


func _low_contrast_count(target: Chart) -> int:
	if target == null:
		return 0
	var count := 0
	for note in target.notes:
		if not note.supports_custom_color():
			continue
		var picked := Color(0, 0, 0, 0)
		if note.has_custom_color:
			picked = note.custom_color
		elif note.color > 0:
			picked = target.palette_color(note.color, note.type)
		if picked.a <= 0.0:
			continue
		if Note.contrast_ratio(picked, STAGE_BACKGROUND) < Note.MIN_CONTRAST:
			count += 1
	return count
