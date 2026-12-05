class_name ChartCanvas
extends Control

signal hover_changed(u: float, beat: float)
signal notice(message: String, level: String)
signal group_note_hint(group_id: int, screen_pos: Vector2)

const LEFT_MARGIN := 58.0
const TOP_MARGIN := 24.0
const BOTTOM_MARGIN := 12.0
const RIGHT_MARGIN := 58.0
## 波形解码失败后的重试冷却：ffmpeg 可能还没就绪，或文件正被别的进程占用。
const WAVE_RETRY_MS := 15000
const NOTE_TOOLS := ["tap", "hold", "path", "seek", "anchor", "bell"]
const PATH_HIT_RADIUS := 12.0
const PATH_CHAIN_BLUE := Color("#4D8DFF")
## 时间×角度画布上的 Path 手绘：采样去抖、平滑后重采样步长与点数上限。
## 步长按「≤0.05 拍 或 ≤2°」取更细的那个：归一化距离里两个轴都按各自上限计。
const PATH_DRAW_DEBOUNCE := 3.0
const PATH_DRAW_STEP_BEAT := 0.05
const PATH_DRAW_STEP_ANGLE := 2.0
const PATH_DRAW_MAX_POINTS := 256
const DIVISION_WIDTH := 42.0
const DIVISION_ITEM_HEIGHT := 22.0
const DIVISION_GAP := 3.0
const DIVISION_MARGIN := 8.0

var _app: Node = null
var px_per_beat: float = 28.0
var scroll_beat: float = 0.0
var follow_playhead: bool = true
var flow_down: bool = true
var snap_division: int = GridDivisions.DEFAULT_DIVISION
## 播放滚动：page（翻页）/ pin（播放头固定，方向看 flow_down）。
var playback_view: String = "page"
## 只在播放或拖进度条时钉住；暂停时回到自由浏览。
var playback_pinned: bool = false
## 钉住的播放头离视图边缘的比例。
const PIN_MARGIN := 0.08
## 滚轮临时脱离钉住后，这么久自动拉回。
const PIN_RESUME_MS := 1200
var _pin_resume_msec: int = 0

var _mouse_pos: Vector2 = Vector2.ZERO
var _hover_u: float = 0.0
var _hover_beat: float = 0.0
var _drag_mode: String = ""
var _drag_start: Vector2 = Vector2.ZERO
var _drag_start_beat: float = 0.0
var _drag_start_u: float = 0.0
var _drag_notes: Array[Dictionary] = []
var _drag_region: Region = null
var _drag_width_side: int = 0
var _drag_width_note: Note = null
var _drag_width_origin: float = 0.0
var _drag_width_start: float = 0.0
var _drag_tail_note: Note = null
var _drag_tail_start: float = 0.0
var _drag_tail_origin: float = 0.0
var _drag_head_note: Note = null
var _drag_head_start: float = 0.0
var _drag_head_origin: float = 0.0
var _drag_region_start_beat: float = 0.0
var _drag_region_end_beat: float = 0.0
var _drag_region_angle: float = 0.0
var _drag_region_width: float = 0.0
var _marquee: Rect2 = Rect2()
var _marquee_start_beat: float = 0.0
var _marquee_start_u: float = 0.0
var _marquee_end_beat: float = 0.0
var _marquee_end_u: float = 0.0
var _right_hit: Dictionary = {}
var _pending_path: Note = null
var _pending_path_parent: Note = null
var _pending_hold: Note = null
## 时间×角度画布手绘 Path：原始屏幕点用于去抖与绘制中预览，(u, beat) 供定型。
var _path_drawing: bool = false
var _path_stroke_screen: Array[Vector2] = []
var _path_stroke_samples: Array[Vector2] = []
## 选中 Path 的轨迹顶点手柄拖动。
var _drag_path_vertex: Note = null
var _drag_vertex_index: int = -1
## 拖 Path 头时按起始时长等比缩放轨迹；用拖拽开始时的 db 快照，避免每次叠加误差。
var _drag_head_duration: float = 0.0
var _drag_head_db: Array[float] = []

var _waveform_peaks: PackedFloat32Array = PackedFloat32Array()
var _waveform_duration: float = 0.0
var _waveform_audio_path: String = ""
## 非 WAV 的峰值在后台算（解码要几百毫秒）；WAV 仍走 AudioStreamWAV 的快速路径。
var _wave_job: WaveformJob = null
var _wave_pending_path: String = ""
## > 0 表示上一次解码失败，到这个时刻之后再试同一条路径。
var _wave_retry_at: int = -1
var _last_playhead_redraw: int = 0
var _overlay: Control
var _sorted_notes: Array[Note] = []
var _sorted_chart: Chart = null
var _sorted_count: int = -1
var _sorted_dirty: bool = true
var _sorted_max_duration: float = 0.0
var _ghost_layer = null
var _clipboard_notes: Array[Note] = []
var _clipboard_reference_beat: float = 0.0
var _clipboard_reference_u: float = 0.0
var _clipboard_mouse_beat: float = 0.0
var _clipboard_mouse_u: float = 0.0
var _clipboard_active: bool = false
var _clipboard_cut: bool = false
var _ghost_last_scroll: float = -INF
var _ghost_last_px: float = -INF
var _ghost_last_stretch: float = -INF
var _ghost_last_size: Vector2 = Vector2.ZERO
var _division_rects: Array[Rect2] = []
var _division_hover: int = -1
var _flow_button: Button


func _ready() -> void:
	_app = get_node_or_null("/root/App")
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	set_process(true)
	if _app != null:
		_app.chart_changed.connect(_on_chart_changed)
		_app.chart_replaced.connect(_clear_clipboard_on_chart_replace)
		_app.chart_live_changed.connect(_on_chart_live_changed)
		_app.ring_changed.connect(_on_chart_live_changed)
		_app.playhead_changed.connect(_on_playhead_changed)
		_app.selection_changed.connect(_on_selection_changed)
		_app.tool_changed.connect(_on_tool_changed)
		_app.snap_changed.connect(_on_snap_changed)
		_app.flow_changed.connect(_on_flow_changed)
		px_per_beat = _app.zoom_px_per_beat
	var ghost_script: Script = load("res://charter/chart_ghost_layer.gd")
	if ghost_script != null:
		_ghost_layer = ghost_script.new()
		_ghost_layer.name = "GhostLayer"
		_ghost_layer.visible = false
		add_child(_ghost_layer)
		_ghost_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_ghost_layer._app = _app
		snap_division = _app.snap_division
		flow_down = _app.time_flows_down
		_ghost_layer.flow_down = flow_down
	_overlay = load("res://charter/chart_overlay.gd").new()
	_overlay.canvas = self
	add_child(_overlay)
	_build_flow_button()
	_refresh_waveform()


func _process(_delta: float) -> void:
	_poll_waveform()
	if not _clipboard_active or _ghost_layer == null:
		return
	var stretch: float = float(_app.vertical_stretch) if _app != null else 0.0
	if (not is_equal_approx(_ghost_last_scroll, scroll_beat)
			or not is_equal_approx(_ghost_last_px, px_per_beat)
			or not is_equal_approx(_ghost_last_stretch, stretch)
			or _ghost_last_size != size):
		_sync_ghost_layer()


func _plot_rect() -> Rect2:
	return Rect2(LEFT_MARGIN, TOP_MARGIN, maxf(10.0, size.x - LEFT_MARGIN - RIGHT_MARGIN), maxf(10.0, size.y - TOP_MARGIN - BOTTOM_MARGIN))


func _u_to_x(u: float) -> float:
	var plot := _plot_rect()
	return plot.position.x + clampf(u, 0.0, 1.0) * plot.size.x


func _x_to_u(x: float) -> float:
	var plot := _plot_rect()
	return clampf((x - plot.position.x) / maxf(1.0, plot.size.x), 0.0, 1.0)


func _vertical_scale() -> float:
	if _app == null:
		return 1.0
	return 1.0 + clampf(float(_app.vertical_stretch), 0.0, 10.0) * 0.5


func _effective_px_per_beat() -> float:
	return px_per_beat * _vertical_scale()


func _beat_to_y(beat: float) -> float:
	var plot := _plot_rect()
	var distance := (beat - scroll_beat) * _effective_px_per_beat()
	if flow_down:
		return plot.position.y + distance
	return plot.end.y - distance


func _y_to_beat(y: float) -> float:
	var plot := _plot_rect()
	if flow_down:
		return scroll_beat + (y - plot.position.y) / maxf(0.1, _effective_px_per_beat())
	return scroll_beat + (plot.end.y - y) / maxf(0.1, _effective_px_per_beat())


## 钉住时让播放头停在流动方向边缘 PIN_MARGIN 的位置。
## 两个方向共用同一个公式：向下流动时 scroll 是顶边拍，向上流动时是底边拍，
## 而底边拍 + 8% 可见高度正好等于「播放头往回流 8%」。
static func pinned_scroll_beat(playhead: float, visible_beats: float, margin: float = PIN_MARGIN) -> float:
	return maxf(0.0, playhead - visible_beats * margin)


## 翻转绘制方向时保持播放头屏幕位置不变：ratio → 1 - ratio。
## 纯函数，返回新的 scroll_beat（未钳位）。
static func flipped_scroll_beat(playhead: float, scroll_before: float, visible_beats: float) -> float:
	var ratio := (playhead - scroll_before) / maxf(0.001, visible_beats)
	if ratio < 0.0 or ratio > 1.0:
		return scroll_before
	return playhead - (1.0 - ratio) * visible_beats


## 可滚动的最后一屏：内容末端 + 4 小节，至少留一屏。
func _scroll_limit() -> float:
	var limit: float = _app.chart_limit_beats() if _app != null else 0.0
	return maxf(0.0, limit - _plot_visible_beats())


func clamp_scroll() -> void:
	var clamped := clampf(scroll_beat, 0.0, _scroll_limit())
	if is_equal_approx(clamped, scroll_beat):
		return
	scroll_beat = clamped
	queue_redraw()
	if _overlay != null:
		_overlay.queue_redraw()


## 拍线区实际可见的拍数（不含上下留白）。
func _plot_visible_beats() -> float:
	var plot := _plot_rect()
	return plot.size.y / maxf(10.0, _effective_px_per_beat())


## 由 main 在播放/拖动状态切换时调用；方向由 flow_down 单独决定。
func set_playback_view(mode: String, pinned: bool) -> void:
	if mode == playback_view and pinned == playback_pinned:
		return
	playback_view = mode
	playback_pinned = pinned
	queue_redraw()
	if _overlay != null:
		_overlay.queue_redraw()


func _visible_beats() -> float:
	return _plot_visible_beats()


func _clear_clipboard_on_chart_replace() -> void:
	_cancel_pending()
	cancel_clipboard(false)


func has_clipboard() -> bool:
	return _clipboard_active and not _clipboard_notes.is_empty()


func copy_selection(cut: bool = false) -> void:
	if _app == null or _app.chart == null:
		return
	var selected: Array[Note] = []
	for note in _app.selection_with_partners():
		# Path 必须整链复制：只带一段的话粘出来是断链（子部件会被预览/存盘跳过）。
		for part in _app.chart.path_chain(note):
			if not selected.has(part):
				selected.append(part)
	if selected.is_empty():
		notice.emit("先选中音符，再复制或剪切。", "warning")
		return
	var copies: Array[Note] = []
	var first_beat := INF
	for note in selected:
		copies.append(Note.from_dict(note.to_dict()))
		first_beat = minf(first_beat, note.beat)
	copies.sort_custom(func(a: Note, b: Note) -> bool: return a.beat < b.beat)
	_clipboard_notes = copies
	_clipboard_reference_beat = first_beat
	var reference := copies[0] if not copies.is_empty() else null
	_clipboard_reference_u = _note_u(reference) if reference != null else 0.0
	_clipboard_mouse_beat = _current_mouse_beat()
	_clipboard_mouse_u = _x_to_u(_mouse_pos.x) if _plot_rect().has_point(_mouse_pos) else _clipboard_reference_u
	_clipboard_active = true
	_clipboard_cut = cut
	if cut:
		var ids: Array[int] = []
		for note in selected:
			ids.append(note.id)
		_app.begin_edit()
		for note in _app.chart.notes.duplicate():
			if ids.has(note.id):
				_app.chart.notes.erase(note)
		_app.finish_edit()
		_app.clear_selection()
	_rebuild_ghost()
	_sync_ghost_layer()
	notice.emit(
		("已剪切 %d 个音符；在谱面点一下放置，Ctrl+V 放在鼠标处，Ctrl+A 镜像粘贴。" if cut
		else "已复制 %d 个音符；在谱面点一下放置，Ctrl+V 放在鼠标处，Ctrl+A 镜像粘贴。") % copies.size(),
		"info"
	)


func paste_clipboard(mirror: bool = false) -> bool:
	if _app == null or _app.chart == null or not has_clipboard():
		notice.emit("剪贴板为空：先 Ctrl+C 复制或 Ctrl+X 剪切。", "warning")
		return false
	return _paste_at(_clipboard_mouse_beat, mirror, _clipboard_mouse_u)


## 把剪贴板整段落在 beat（最早那颗的拍）上。Path 链的 id 在这里整体重映射——
## 照抄旧 id 会让新 part 指向原链，于是预览/试玩/存盘都把它当子部件跳过。
func _paste_at(beat: float, mirror: bool = false, drop_u: float = NAN) -> bool:
	var chart: Chart = _app.chart
	var delta := beat - _clipboard_reference_beat
	var target_u := drop_u if is_finite(drop_u) else _clipboard_mouse_u
	var reference_u := (1.0 - _clipboard_reference_u) if mirror else _clipboard_reference_u
	# Avoid dropping a copy on top of an existing note: walk to the next rail.
	var divisions := maxi(2, int(_app.angle_divisions))
	for _attempt in 24:
		var angle := fposmod(target_u * 360.0, 360.0)
		var clear := true
		for other in chart.notes:
			if absf(other.beat - maxf(0.0, beat)) > 0.01:
				continue
			var other_u := _note_u(other)
			if absf(JudgeMath.angle_delta(angle, other_u * 360.0)) <= 2.0:
				clear = false
				break
		if clear:
			break
		target_u = fposmod(target_u + 1.0 / float(divisions), 1.0)
	var delta_u := target_u - reference_u
	var id_map := {}
	var copies: Array[Note] = []
	_app.begin_edit()
	for note in _clipboard_notes:
		var copy := Note.from_dict(note.to_dict())
		copy.id = chart.next_note_id()
		copy.beat = maxf(0.0, note.beat + delta)
		if copy.type in ["hold", "path"]:
			copy.end_beat = maxf(copy.beat + 0.25, note.end_beat + delta)
		if mirror:
			copy.mirror_u()
		copy.rotate_u(delta_u * 360.0)
		id_map[note.id] = copy
		copies.append(copy)
	for copy in copies:
		if copy.type != "path":
			continue
		# 链外链接一律断开（复制时已带上整链，这里只兜底防止旧剪贴板留断链）。
		if id_map.has(copy.path_prev_id):
			copy.path_prev_id = (id_map[copy.path_prev_id] as Note).id
		else:
			copy.path_prev_id = -1
			copy.path_part = 0
		copy.path_next_id = (id_map[copy.path_next_id] as Note).id if id_map.has(copy.path_next_id) else -1
	var new_ids: Array[int] = []
	for copy in copies:
		chart.notes.append(copy)
	chart.reassign_note_ids()
	for copy in copies:
		new_ids.append(copy.id)
	_app.finish_edit()
	_app.select_notes(new_ids)
	# A paste consumes the pending clipboard: drop the ghost preview and keep
	# the freshly pasted notes selected for immediate follow-up editing.
	cancel_clipboard(false)
	queue_redraw()
	notice.emit(("已镜像粘贴 %d 个音符。" if mirror else "已粘贴 %d 个音符。") % new_ids.size(), "info")
	return true


func mirror_selected_note() -> bool:
	if _app == null or _app.chart == null:
		return false
	var selected: Array[Note] = _app.get_selected_notes()
	if selected.size() != 1:
		return false
	var group: Array[Note] = _app.with_anchor_partners(selected)
	for item in group:
		if item.lock:
			notice.emit("音符已锁定，无法镜像。", "warning")
			return false
	_app.begin_edit()
	for item in group:
		item.mirror_u()
	_app.finish_edit()
	queue_redraw()
	notice.emit("已镜像 %d 个音符。" % group.size(), "info")
	return true


func cancel_clipboard(show_notice: bool = true) -> void:
	var had_clipboard := _clipboard_active
	_clipboard_active = false
	_clipboard_cut = false
	_clipboard_notes.clear()
	if _ghost_layer != null:
		_ghost_layer.ghost_notes.clear()
		_ghost_layer.visible = false
		_ghost_layer.queue_redraw()
	if show_notice and had_clipboard:
		notice.emit("已取消复制/剪切预览；已剪切的音符可用 Ctrl+Z 恢复。", "info")


func _note_u(note: Note) -> float:
	if note == null:
		return 0.0
	if note.type == "bell":
		return fposmod(note.center_u, 1.0)
	return fposmod(note.angle, 360.0) / 360.0


func _current_mouse_beat() -> float:
	if _mouse_pos != Vector2.ZERO and _plot_rect().has_point(_mouse_pos):
		return _y_to_beat(_mouse_pos.y)
	if _app != null:
		return _app.playhead_beat
	return 0.0


func _rebuild_ghost() -> void:
	if _ghost_layer == null:
		return
	if not _clipboard_active:
		_ghost_layer.ghost_notes = []
		_ghost_layer.visible = false
		_ghost_layer.queue_redraw()
		return
	var delta := _clipboard_mouse_beat - _clipboard_reference_beat
	var ghosts: Array[Note] = []
	for note in _clipboard_notes:
		var copy := Note.from_dict(note.to_dict())
		copy.id = -1 - ghosts.size()
		copy.beat = maxf(0.0, note.beat + delta)
		if copy.type in ["hold", "path"]:
			copy.end_beat = maxf(copy.beat + 0.25, note.end_beat + delta)
		ghosts.append(copy)
	_ghost_layer.ghost_notes = ghosts
	_ghost_layer.visible = true
	_sync_ghost_layer()


func _sync_ghost_layer() -> void:
	if _ghost_layer == null:
		return
	_ghost_layer._app = _app
	_ghost_layer.scroll_beat = scroll_beat
	_ghost_layer.px_per_beat = px_per_beat
	_ghost_layer.flow_down = flow_down
	_ghost_layer.visible = _clipboard_active
	_ghost_layer.queue_redraw()
	_ghost_last_scroll = scroll_beat
	_ghost_last_px = px_per_beat
	_ghost_last_stretch = float(_app.vertical_stretch) if _app != null else 0.0
	_ghost_last_size = size


func _on_chart_changed() -> void:
	_sorted_dirty = true
	_refresh_waveform()
	queue_redraw()


func _on_chart_live_changed() -> void:
	queue_redraw()


func _on_playhead_changed(beat: float) -> void:
	var scrolled := false
	if playback_pinned and playback_view == "pin" and Time.get_ticks_msec() >= _pin_resume_msec:
		# 钉住：播放头固定，谱面连续滚动，不再等它走出视图才翻页。
		var target := pinned_scroll_beat(beat, _plot_visible_beats())
		if not is_equal_approx(target, scroll_beat):
			scroll_beat = target
			scrolled = true
	elif follow_playhead:
		var visible := _plot_visible_beats()
		if beat < scroll_beat - 0.1 or beat > scroll_beat + visible:
			scroll_beat = maxf(0.0, beat - visible * 0.25)
			scrolled = true
	if scrolled:
		scroll_beat = clampf(scroll_beat, 0.0, _scroll_limit())
		queue_redraw()
	var now := Time.get_ticks_msec()
	if now - _last_playhead_redraw >= 16:
		_last_playhead_redraw = now
		if _overlay != null:
			_overlay.queue_redraw()


func _on_selection_changed() -> void:
	queue_redraw()
	if _overlay != null:
		_overlay.queue_redraw()


func _on_tool_changed(_tool: String) -> void:
	if _app != null and _app.tool != "path_draw" and _path_drawing:
		_path_drawing = false
		_path_stroke_screen.clear()
		_path_stroke_samples.clear()
	if _app != null and _app.chart != null:
		for item in _app.chart.notes:
			if item.type == "seek" and item.seek_pending:
				item.seek_pending = false
	if _pending_hold != null or _pending_path != null:
		_cancel_pending()
	else:
		_pending_path = null
	queue_redraw()
	if _overlay != null:
		_overlay.queue_redraw()


func _on_snap_changed(division: int) -> void:
	snap_division = division
	queue_redraw()


func _on_flow_changed(down: bool) -> void:
	if down != flow_down and _app != null:
		# 方向只翻最后一步映射；这里把播放头所在的屏幕位置留住，
		# 否则一按方向键整页内容会跳到另一侧。
		scroll_beat = flipped_scroll_beat(_app.playhead_beat, scroll_beat, _plot_visible_beats())
	flow_down = down
	clamp_scroll()
	if _flow_button != null and _flow_button.button_pressed != down:
		_flow_button.set_pressed_no_signal(down)
	if _ghost_layer != null:
		_ghost_layer.flow_down = down
		_ghost_layer.queue_redraw()
	queue_redraw()
	if _overlay != null:
		_overlay.queue_redraw()


func _build_flow_button() -> void:
	_flow_button = Button.new()
	_flow_button.name = "FlowToggle"
	_flow_button.text = "从上往下"
	_flow_button.toggle_mode = true
	_flow_button.focus_mode = Control.FOCUS_NONE
	_flow_button.tooltip_text = "开启时新音符向下写入；关闭后整个写谱区上下翻转（时间向上流动）"
	_flow_button.add_theme_font_size_override("font_size", 10)
	_flow_button.add_theme_color_override("font_color", Color(1, 1, 1, 0.55))
	_flow_button.add_theme_color_override("font_pressed_color", UITheme.BG)
	_flow_button.add_theme_color_override("font_hover_color", UITheme.INK)
	_flow_button.add_theme_stylebox_override("normal", UITheme._box(UITheme.PANEL, UITheme.BORDER, 4, 8, 2))
	_flow_button.add_theme_stylebox_override("hover", UITheme._box(UITheme.RAISED_HOVER, UITheme.BORDER_BRIGHT, 4, 8, 2))
	_flow_button.add_theme_stylebox_override("pressed", UITheme._box(UITheme.ACCENT, UITheme.ACCENT, 4, 8, 2))
	_flow_button.add_theme_stylebox_override("focus", UITheme._box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 4, 0, 0))
	_flow_button.set_anchor(SIDE_LEFT, 1.0)
	_flow_button.set_anchor(SIDE_RIGHT, 1.0)
	_flow_button.set_anchor(SIDE_TOP, 0.0)
	_flow_button.set_anchor(SIDE_BOTTOM, 0.0)
	_flow_button.offset_left = -106.0
	_flow_button.offset_right = -8.0
	_flow_button.offset_top = TOP_MARGIN + 2.0
	_flow_button.offset_bottom = TOP_MARGIN + 22.0
	_flow_button.button_pressed = flow_down
	_flow_button.toggled.connect(_on_flow_toggled)
	add_child(_flow_button)


func _on_flow_toggled(pressed: bool) -> void:
	if _app != null:
		_app.set_time_flows_down(pressed)
		return
	flow_down = pressed
	queue_redraw()
	if _overlay != null:
		_overlay.queue_redraw()


func _division_index_at(position: Vector2) -> int:
	for i in _division_rects.size():
		if _division_rects[i].has_point(position):
			return i
	return -1


func _refresh_waveform() -> void:
	if _app == null or _app.chart == null:
		return
	var chart: Chart = _app.chart
	var path := chart.audio_path
	var resolved := path
	if not path.is_empty() and not path.begins_with("res://") and not path.begins_with("user://") and not path.is_absolute_path():
		if _app.chart_path != "":
			resolved = ChartIO.resolve_path(_app.chart_path, path)
	# 同路径重新导入时文件内容会变：键里带 mtime，波形才会跟着重算。
	var stamp := "%s|%d" % [path, FileAccess.get_modified_time(resolved)]
	if stamp == _waveform_audio_path:
		# 上次解码失败（ffmpeg 未就绪 / 文件被占用）：冷却后重试同一条路径。
		if _wave_retry_at < 0 or Time.get_ticks_msec() < _wave_retry_at:
			return
		_wave_retry_at = -1
	_waveform_audio_path = stamp
	_waveform_peaks.clear()
	_waveform_duration = 0.0
	_wave_pending_path = ""
	if path.is_empty():
		return
	# 导出后的 res:// 里只有导入资源，raw .wav 不在包内；统一走 load() 那条路。
	var stream: AudioStream = ChartIO.audio_stream_from_path(resolved)
	var wav := stream as AudioStreamWAV
	if wav != null and wav.format == AudioStreamWAV.FORMAT_16_BITS:
		var data := wav.data
		var channels := 2 if wav.stereo else 1
		var frame_bytes := 2 * channels
		var frames := data.size() / frame_bytes
		if frames <= 0:
			return
		# 与 AudioPCM 用同一个 20ms 桶宽，两条路径的波形分辨率一致。
		var frames_per_bucket := maxi(1, int(float(wav.mix_rate) * float(AudioPCM.PEAK_BUCKET_MS) / 1000.0))
		var buckets := int(ceil(float(frames) / float(frames_per_bucket)))
		for i in buckets:
			var start := i * frames_per_bucket
			var finish := mini(frames, start + frames_per_bucket)
			var peak := 0.0
			var step := maxi(1, (finish - start) / 32)
			for frame in range(start, finish, step):
				var offset := frame * frame_bytes
				for channel in channels:
					peak = maxf(peak, absf(float(data.decode_s16(offset + channel * 2))))
			_waveform_peaks.append(clampf(peak / 32768.0, 0.0, 1.0))
		_waveform_duration = wav.get_length()
	if _waveform_peaks.is_empty():
		# OGG/MP3/FLAC/M4A，ADPCM 等非 16-bit WAV，以及 Godot 根本载不进来的容器：
		# AudioPCM 自己解码（WAV 直读，其余走 ffmpeg），不依赖 stream 是否存在。
		if stream != null:
			_waveform_duration = stream.get_length()
		var real := AudioPCM.resolve(resolved)
		if real.is_empty():
			_wave_retry_at = Time.get_ticks_msec() + WAVE_RETRY_MS
		else:
			if _wave_job == null:
				_wave_job = WaveformJob.new()
			_wave_pending_path = real
			_wave_job.begin(real)
	# 没有存过音频长度时顺手补上：老谱面打开就能滚到正确的终点。
	if stream != null and stream.get_length() > 0.0:
		var length_ms := stream.get_length() * 1000.0
		if absf(chart.audio_length_ms() - length_ms) > 1.0:
			chart.editor["audio_length_ms"] = length_ms


## 后台峰值算完就换成完整峰值数组；换谱时丢掉旧结果、接着算新的。
func _poll_waveform() -> void:
	if _wave_job == null:
		if _wave_retry_at >= 0 and Time.get_ticks_msec() >= _wave_retry_at:
			_wave_retry_at = -1
			_refresh_waveform()
		return
	var state := _wave_job.poll()
	if state == 0:
		return
	# 旧谱面的任务：丢弃结果，接着算当前路径的。
	if _wave_job.path != _wave_pending_path:
		if not _wave_pending_path.is_empty():
			_wave_job.begin(_wave_pending_path)
		return
	_wave_pending_path = ""
	if state == 1:
		_apply_waveform_peaks(_wave_job.peaks)
	else:
		_wave_retry_at = Time.get_ticks_msec() + WAVE_RETRY_MS


func _apply_waveform_peaks(peaks: PackedFloat32Array) -> void:
	# 保留全分辨率（20ms 一桶）：再压成 512 段的话，放大后两小节里只剩几个采样点，
	# 波形就变成一块实心方块。绘制时按可见区间采样（见 _draw_waveform）。
	_waveform_peaks = peaks
	if peaks.is_empty():
		return
	# stream 载不进来（FLAC/M4A）或没报长度时，用 20ms 一个桶反推时长，否则波形画不出来。
	if _waveform_duration <= 0.0:
		_waveform_duration = float(peaks.size()) * float(AudioPCM.PEAK_BUCKET_MS) / 1000.0
	queue_redraw()


func _draw() -> void:
	var plot := _plot_rect()
	draw_rect(Rect2(Vector2.ZERO, size), Color("#0E1015"))
	draw_rect(plot, Color("#11141B"))
	_division_rects.clear()
	_draw_waveform(plot)
	_draw_grid(plot)
	_draw_regions(plot)
	_draw_events(plot)
	_draw_notes(plot)
	if _path_drawing and _path_stroke_screen.size() > 1:
		var trail := PackedVector2Array(_path_stroke_screen)
		draw_polyline(trail, Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.28), 7.0, false)
		draw_polyline(trail, Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.85), 2.0, false)
	_draw_legend(plot)


## 可见拍区间内的波形包络（0..1，每行一个值）。
## 一行对应一段音频，取这段里峰值的最大值：缩到全曲时短促的鼓点也不会被抽掉。
func _wave_envelope(chart: Chart, top_beat: float, bottom_beat: float, rows: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if _waveform_peaks.is_empty() or rows <= 0:
		return out
	var timing := chart.timing
	timing.sort_points()
	var bucket_ms := float(AudioPCM.PEAK_BUCKET_MS)
	var last := _waveform_peaks.size() - 1
	# 音频首尾之外没有采样：不封顶的话尾部会把最后一桶的峰值拉成一条长线。
	# 流长度可能比峰值长（AudioPCM 只解前 10 分钟），所以以实际峰值为准。
	var duration_ms := minf(_waveform_duration * 1000.0 if _waveform_duration > 0.0 else INF,
		float(_waveform_peaks.size()) * bucket_ms)
	var ms := timing.beat_to_ms_sorted(top_beat) - chart.offset_ms
	for row in range(1, rows + 1):
		var beat := lerpf(top_beat, bottom_beat, float(row) / float(rows))
		var next_ms := timing.beat_to_ms_sorted(beat) - chart.offset_ms
		var peak := 0.0
		if ms >= 0.0 and ms < duration_ms:
			var from := clampi(int(ms / bucket_ms), 0, last)
			var to := clampi(int(next_ms / bucket_ms), from, last)
			if from == to and from < last:
				# 一行比一桶还窄：在相邻两桶间插值，边缘才不是一级级台阶。
				var frac := clampf(ms / bucket_ms - float(from), 0.0, 1.0)
				peak = lerpf(_waveform_peaks[from], _waveform_peaks[from + 1], frac)
			else:
				for i in range(from, to + 1):
					peak = maxf(peak, _waveform_peaks[i])
		out.append(peak)
		ms = next_ms
	return out


## 波形横线的半幅（绘图区中线到左右尖端的距离）。
## 绘图区窄到放不下时返回 <= 0，调用方就不画。
static func wave_half_width(plot: Rect2) -> float:
	return plot.size.x * 0.5 - 8.0


## 网格内的音频振幅：每个可见时间行画一条以绘图区中线为轴的横线。
## 画在网格之前，网格线、区域和音符都压在它上面。
func _draw_waveform(plot: Rect2) -> void:
	if _app == null or _app.chart == null or _waveform_peaks.is_empty():
		return
	var half := wave_half_width(plot)
	if half <= 0.0:
		return
	var chart: Chart = _app.chart
	var center_x := plot.get_center().x
	var top_beat := minf(_y_to_beat(plot.position.y), _y_to_beat(plot.end.y))
	var bottom_beat := maxf(_y_to_beat(plot.position.y), _y_to_beat(plot.end.y))
	# 一行一像素：再稀就是一条条横杠，填不出包络。
	var rows := maxi(1, int(plot.size.y))
	var envelope := _wave_envelope(chart, top_beat, bottom_beat, rows)
	var lines := PackedVector2Array()
	lines.resize(envelope.size() * 2)
	var count := 0
	for i in envelope.size():
		var span := envelope[i] * half
		if span < 0.5:
			continue
		var y := _beat_to_y(lerpf(top_beat, bottom_beat, float(i + 1) / float(rows)))
		lines[count] = Vector2(center_x - span, y)
		lines[count + 1] = Vector2(center_x + span, y)
		count += 2
	if count == 0:
		return
	lines.resize(count)
	draw_multiline(lines, Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.14), 1.0)


## 全谱 4/4 时的拍线粗细：小节线 2.5、四分线 2.0；其余谱面维持 1.5 / 1.0。
static func beat_line_width(is_bar: bool, emphasize: bool) -> float:
	if not emphasize:
		return 1.5 if is_bar else 1.0
	return 2.5 if is_bar else 2.0


## 4/4 谱的半拍线（小节八分位）单独画红；N 为偶数时细分里才有这一条。
static func is_eighth_offset(offset: float) -> bool:
	return absf(offset - 0.5) < 0.001


## 每条拍号都是 4/4 才算；中途换拍号就整体退回普通拍线。
static func is_uniform_four_four(timing: TimingMap) -> bool:
	return timing.uniform_bar_length() == 4.0 and timing.beat_unit_at(0.0) == 1.0 \
		and timing.uniform_beats_per_bar() == 4


## 每几小节强调一次（小节底色与加粗线）。
const BAR_ACCENT_EVERY := 4


func _draw_grid(plot: Rect2) -> void:
	if _app == null or _app.chart == null:
		return
	var font := UITheme.mono_font()
	var chart: Chart = _app.chart if _app != null else null
	if chart == null:
		return
	# Special-angle reference lines: every 30°, with the 90° lines emphasised.
	for i in 13:
		var x := _u_to_x(float(i) / 12.0)
		var major := i % 3 == 0
		var color := Color(1, 1, 1, 0.16 if major else 0.055)
		if i == 0 or i == 12:
			_draw_dashed_vertical(x, plot.position.y, plot.end.y, Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.25))
		else:
			draw_line(Vector2(x, plot.position.y), Vector2(x, plot.end.y), color, 1.0)
		if major:
			var label := "%d°" % (i * 30)
			draw_string(font, Vector2(x - 12, plot.position.y - 7), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(1, 1, 1, 0.52))
	# 全谱 4/4 时：四条四分线一起加粗，每拍中点（小节八分位）画红线。
	var emphasize := is_uniform_four_four(chart.timing)
	var uniform_bar := chart.timing.uniform_bar_length()
	var top_beat := scroll_beat
	var bottom_beat := scroll_beat + _plot_visible_beats()
	var limit_beat := chart.end_limit_beat()
	var audio_end := chart.audio_end_beat()
	# 每 4 小节交替一块极淡底色：段落起止不用数拍就能看出来。
	if uniform_bar > 0.0 and absf(_effective_px_per_beat() * uniform_bar) >= 6.0:
		var first_bar := floori(top_beat / uniform_bar)
		var last_bar := ceili(bottom_beat / uniform_bar)
		for bar in range(first_bar, last_bar + 1):
			if posmod(int(bar / BAR_ACCENT_EVERY), 2) == 0:
				continue
			var y0 := _beat_to_y(float(bar) * uniform_bar)
			var y1 := _beat_to_y(float(bar + 1) * uniform_bar)
			draw_rect(Rect2(plot.position.x, minf(y0, y1), plot.size.x, absf(y1 - y0)), Color(1, 1, 1, 0.028))
	# 音频结束后的 4 小节余量压暗：告诉作者再往后没有声音。
	if audio_end > 0.0 and audio_end < limit_beat:
		var y0 := _beat_to_y(maxf(audio_end, top_beat))
		var y1 := _beat_to_y(minf(limit_beat, bottom_beat))
		if absf(y1 - y0) > 0.5:
			draw_rect(Rect2(plot.position.x, minf(y0, y1), plot.size.x, absf(y1 - y0)), Color(0, 0, 0, 0.22))
	var beat_px := _effective_px_per_beat()
	var label_step := 1
	if uniform_bar > 0.0:
		var bar_px := beat_px * uniform_bar
		if bar_px > 0.0:
			while float(label_step) * bar_px < 26.0 and label_step < 64:
				label_step *= 2
	# 缩到 4px/拍 以下时拍线已经糊成一片，只留小节线，省掉成百上千条线。
	var hide_beat_lines := beat_px < 4.0
	for entry in chart.timing.beat_lines(top_beat, bottom_beat):
		var is_bar: bool = entry["bar_line"]
		if hide_beat_lines and not is_bar:
			continue
		var beat := float(entry["beat"])
		var y := _beat_to_y(beat)
		if y < plot.position.y - 2.0 or y > plot.end.y + 2.0:
			continue
		var bar_index: int = entry["bar"]
		var accent := is_bar and uniform_bar > 0.0 and bar_index % BAR_ACCENT_EVERY == 0
		var width := 3.2 if accent else beat_line_width(is_bar, emphasize)
		# 4/4 谱把拍线提到和红线同一观感，普通谱面维持原来的淡线。
		var beat_alpha := (0.55 if accent else (0.38 if is_bar else 0.30)) if emphasize else (0.17 if is_bar else 0.075)
		var label_alpha := (0.92 if accent else (0.78 if is_bar else 0.52)) if emphasize else (0.62 if is_bar else 0.38)
		draw_line(Vector2(plot.position.x, y), Vector2(plot.end.x, y), Color(1, 1, 1, beat_alpha), width)
		# 左侧标尺：小节线写小节号，其余拍写「小节内第几拍」，标签太密就只留小节号。
		if is_bar:
			if bar_index % label_step == 0:
				draw_string(font, Vector2(1, y + 4), str(bar_index + 1), HORIZONTAL_ALIGNMENT_RIGHT, 24, 11, Color(1, 1, 1, label_alpha))
		elif beat_px >= 11.0:
			draw_string(font, Vector2(6, y + 3), str(int(entry["unit"])), HORIZONTAL_ALIGNMENT_RIGHT, 19, 9, Color(1, 1, 1, label_alpha * 0.8))
	draw_string(font, Vector2(2, plot.position.y - 8), "小节", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(1, 1, 1, 0.45))
	if audio_end > 0.0:
		var ay := _beat_to_y(audio_end)
		if ay > plot.position.y - 1.0 and ay < plot.end.y + 1.0:
			draw_dashed_line(Vector2(plot.position.x, ay), Vector2(plot.end.x, ay), Color(UITheme.CORAL.r, UITheme.CORAL.g, UITheme.CORAL.b, 0.65), 1.0, 5.0)
			draw_string(font, Vector2(plot.end.x - 52, ay - 6), "音频结束", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(UITheme.CORAL.r, UITheme.CORAL.g, UITheme.CORAL.b, 0.85))
	var limit_y := _beat_to_y(limit_beat)
	if limit_y > plot.position.y - 1.0 and limit_y < plot.end.y + 1.0:
		draw_line(Vector2(plot.position.x, limit_y), Vector2(plot.end.x, limit_y), Color(1, 1, 1, 0.22), 1.5)
	_draw_beat_subdivisions(plot, emphasize)
	_draw_vertical_lines(plot)
	for point in chart.group_bpm_points_for(chart.current_group):
		if point.beat < top_beat or point.beat > bottom_beat:
			continue
		var y := _beat_to_y(point.beat)
		draw_line(Vector2(plot.position.x, y), Vector2(plot.end.x, y), Color(UITheme.GOLD.r, UITheme.GOLD.g, UITheme.GOLD.b, 0.55), 1.5)
		var text := "BPM %.1f" % point.bpm
		var text_width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
		draw_rect(Rect2(Vector2(plot.position.x + 4, y + 1), Vector2(text_width + 6, 14)), Color(0.05, 0.06, 0.08, 0.85))
		draw_string(font, Vector2(plot.position.x + 7, y + 12), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, UITheme.GOLD)


func _draw_beat_subdivisions(plot: Rect2, emphasize: bool) -> void:
	if _app == null:
		return
	if _effective_px_per_beat() < 4.0:
		return
	var offsets := TimingMap.beat_subdivision_offsets(int(_app.beat_subdivisions))
	if offsets.is_empty():
		return
	var first_beat := floori(scroll_beat)
	var last_beat := ceili(scroll_beat + _visible_beats() + 1.0)
	var points := PackedVector2Array()
	var eighths := PackedVector2Array()
	var timing: TimingMap = _app.chart.timing if _app.chart != null else null
	for beat in range(first_beat, last_beat + 1):
		for offset in offsets:
			# 分母拍线（6/8 的每个八分）已经由主网格画出，细分线不要叠上去。
			if timing != null and timing.is_signature_line(float(beat) + offset):
				continue
			var y := _beat_to_y(float(beat) + offset)
			if y < plot.position.y - 0.5 or y > plot.end.y + 0.5:
				continue
			# 4/4 谱的半拍线单独抽出来画红：其余细分线保持极淡。
			if emphasize and is_eighth_offset(offset):
				eighths.append(Vector2(plot.position.x, y))
				eighths.append(Vector2(plot.end.x, y))
				continue
			points.append(Vector2(plot.position.x, y))
			points.append(Vector2(plot.end.x, y))
	if points.size() >= 2:
		draw_multiline(points, Color(1, 1, 1, 0.035), 1.0)
	if eighths.size() >= 2:
		draw_multiline(eighths, Color(0.769, 0.333, 0.29, 0.6), 1.5)


func _draw_vertical_lines(plot: Rect2) -> void:
	if _app == null:
		return
	var offsets := TimingMap.angle_line_offsets(int(_app.angle_divisions))
	if offsets.is_empty():
		return
	var color := Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.09)
	var segments := PackedVector2Array()
	for u in offsets:
		var x := _u_to_x(u)
		segments.append(Vector2(x, plot.position.y))
		segments.append(Vector2(x, plot.end.y))
	if not segments.is_empty():
		draw_multiline(segments, color, 1.0)


func _draw_dashed_vertical(x: float, y0: float, y1: float, color: Color) -> void:
	var segments := PackedVector2Array()
	var y := y0
	while y < y1:
		segments.append(Vector2(x, y))
		segments.append(Vector2(x, minf(y + 5.0, y1)))
		y += 10.0
	if not segments.is_empty():
		draw_multiline(segments, color, 1.0)


func _draw_regions(plot: Rect2) -> void:
	if _app == null or _app.chart == null:
		return
	var chart: Chart = _app.chart if _app != null else null
	if chart == null:
		return
	for region in chart.regions:
		var color := UITheme.RED if region.kind == "limit" else UITheme.GOLD
		var y0 := _beat_to_y(region.start_beat)
		var y1 := _beat_to_y(region.end_beat)
		var top := minf(y0, y1)
		var height := maxf(2.0, absf(y1 - y0))
		if top + height < plot.position.y or top > plot.end.y:
			continue
		for interval in _u_intervals(region.angle, region.width):
			var x0 := _u_to_x(interval.x)
			var x1 := _u_to_x(interval.y)
			var rect := Rect2(Vector2(x0, top), Vector2(maxf(2.0, x1 - x0), height))
			draw_rect(rect, Color(color.r, color.g, color.b, 0.16))
			_draw_rect_outline(rect, Color(color.r, color.g, color.b, 0.55), 1.0)
			draw_string(UITheme.mono_font(), Vector2(x0 + 4, top + 12), "LIMIT %d" % region.id, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, color)
		if _is_region_selected(region.id):
			_draw_rect_outline(Rect2(Vector2(_u_to_x(0.0), top), Vector2(plot.size.x, height)), Color(1, 1, 1, 0.35), 1.0)
			# 宽度手柄：上下两条边上各画一对，抓到任意一条都能改宽度。
			for interval in _u_intervals(region.angle, region.width):
				for y in [top, top + height]:
					for x in [_u_to_x(interval.x), _u_to_x(interval.y)]:
						var handle := Rect2(Vector2(x - 6.0, y - 6.0), Vector2(12.0, 12.0))
						draw_rect(handle, UITheme.INK)
						_draw_rect_outline(handle, UITheme.BG, 1.5)


func _draw_events(plot: Rect2) -> void:
	if _app == null or _app.chart == null:
		return
	var chart: Chart = _app.chart if _app != null else null
	if chart == null:
		return
	for event in chart.events:
		var y0 := _beat_to_y(event.start_beat)
		var y1 := _beat_to_y(event.end_beat + event.restore_duration)
		var top := minf(y0, y1)
		var height := maxf(2.0, absf(y1 - y0))
		if top + height < plot.position.y or top > plot.end.y:
			continue
		var x0 := _u_to_x(event.target_u0)
		var x1 := _u_to_x(event.target_u1)
		var rect := Rect2(Vector2(x0, top), Vector2(maxf(2.0, x1 - x0), height))
		draw_rect(rect, Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.07))
		_draw_rect_outline(rect, Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.30), 1.0)
		if height > 14.0:
			draw_string(UITheme.mono_font(), Vector2(x0 + 3, top + 10), "%s → %s" % [event.from_shape, event.to_shape], HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.7))


func _draw_notes(plot: Rect2) -> void:
	if _app == null or _app.chart == null:
		return
	var chart: Chart = _app.chart if _app != null else null
	if chart == null:
		return
	var first_beat := scroll_beat - 2.0
	var last_beat := scroll_beat + _visible_beats() + 2.0
	if _drag_mode != "" or _drag_width_note != null:
		# 拖拽时音符会临时改变 beat，直接全量绘制，避免二分索引顺序失效。
		for note in chart.notes:
			var note_end := note.end_beat if note.type in ["hold", "path"] else note.beat
			if note.beat <= last_beat and note_end >= first_beat:
				if note.group_id != chart.current_group:
					_draw_other_group_note(note)
				else:
					_draw_note(note, plot)
	else:
		if _sorted_dirty or _sorted_chart != chart or _sorted_count != chart.notes.size():
			_sorted_chart = chart
			_sorted_count = chart.notes.size()
			_sorted_notes = chart.notes.duplicate()
			_sorted_notes.sort_custom(func(a: Note, b: Note) -> bool: return a.beat < b.beat)
			_sorted_max_duration = 0.0
			for note in _sorted_notes:
				if note.type in ["hold", "path"]:
					_sorted_max_duration = maxf(_sorted_max_duration, note.end_beat - note.beat)
			_sorted_dirty = false
		var search_start := first_beat - _sorted_max_duration
		var low := 0
		var high := _sorted_notes.size()
		while low < high:
			var mid := (low + high) / 2
			if _sorted_notes[mid].beat < search_start:
				low = mid + 1
			else:
				high = mid
		for i in range(low, _sorted_notes.size()):
			var note := _sorted_notes[i]
			if note.beat > last_beat:
				break
			var note_end := note.end_beat if note.type in ["hold", "path"] else note.beat
			if note_end < first_beat:
				continue
			if note.group_id != chart.current_group:
				_draw_other_group_note(note)
			else:
				_draw_note(note, plot)
	if _pending_path != null:
		var head := Vector2(_u_to_x(_pending_path.angle / 360.0), _beat_to_y(_pending_path.beat))
		var tail := Vector2(_u_to_x(_hover_u), _beat_to_y(_hover_beat))
		draw_dashed_line(head, tail, UITheme.CYAN, 1.5, 6.0)


func _draw_note(note: Note, plot: Rect2) -> void:
	match note.type:
		"tap":
			_draw_tap(note)
		"hold":
			_draw_hold(note)
		"path":
			_draw_path(note)
		"seek":
			_draw_seek(note)
		"anchor":
			_draw_anchor(note)
		"bell":
			_draw_bell(note)


## Other groups stay visible in the editor, but only as 25% markers.
func _draw_other_group_note(note: Note) -> void:
	var tint := Color(UITheme.MUTED.r, UITheme.MUTED.g, UITheme.MUTED.b, 0.25)
	var y := _beat_to_y(note.beat)
	match note.type:
		"tap":
			for interval in _u_intervals(note.angle, note.arc_width()):
				draw_line(Vector2(_u_to_x(interval.x), y), Vector2(_u_to_x(interval.y), y), tint, 3.0, true)
		"hold", "path":
			var y2 := _beat_to_y(note.end_beat)
			var head := Vector2(_u_to_x(fposmod(note.angle, 360.0) / 360.0), y)
			var tail_angle := note.tail_angle if note.type == "path" else note.angle
			var tail := Vector2(_u_to_x(fposmod(tail_angle, 360.0) / 360.0), y2)
			draw_line(head, tail, tint, 2.0, true)
			_draw_dot(head, 4.0, tint)
		"seek":
			draw_line(Vector2(_u_to_x(0.0), y), Vector2(_u_to_x(1.0), y), tint, 2.0, true)
		"anchor":
			_draw_dot(Vector2(_u_to_x(fposmod(note.angle, 360.0) / 360.0), y), 4.0, tint)
		"bell":
			_draw_dot(Vector2(_u_to_x(fposmod(note.angle, 360.0) / 360.0), y), 4.0, tint)


func _draw_tap(note: Note) -> void:
	var y := _beat_to_y(note.beat)
	var selected := _is_note_selected(note.id)
	for interval in _u_intervals(note.angle, note.arc_width()):
		var x0 := _u_to_x(interval.x)
		var x1 := _u_to_x(interval.y)
		if x1 - x0 < 1.0:
			continue
		draw_line(Vector2(x0, y), Vector2(x1, y), Color(UITheme.CORAL.r, UITheme.CORAL.g, UITheme.CORAL.b, 0.92), 10.0, true)
		_draw_dot(Vector2(x0, y), 5.0, UITheme.CORAL)
		_draw_dot(Vector2(x1, y), 5.0, UITheme.CORAL)
		var tick_points := PackedVector2Array()
		var tick_x := x0 + 5.0
		while tick_x < x1 - 4.0:
			tick_points.append(Vector2(tick_x, y - 4.0))
			tick_points.append(Vector2(tick_x, y + 4.0))
			tick_x += 7.0
		if not tick_points.is_empty():
			draw_multiline(tick_points, Color(0, 0, 0, 0.24), 1.0)
		if selected:
			draw_line(Vector2(x0, y - 7.0), Vector2(x1, y - 7.0), UITheme.INK, 1.0)
			draw_line(Vector2(x0, y + 7.0), Vector2(x1, y + 7.0), UITheme.INK, 1.0)
	var center_x := _u_to_x(fposmod(note.angle, 360.0) / 360.0)
	draw_line(Vector2(center_x, y - 8.0), Vector2(center_x, y + 8.0), UITheme.INK, 2.0)
	_draw_dot(Vector2(center_x, y), 2.2, UITheme.INK)
	_draw_width_handles(note, y)
	if _show_type_label(note):
		_draw_type_label("TAP", Vector2(center_x + 8.0, y + 12.0), UITheme.CORAL)


func _draw_hold(note: Note) -> void:
	var y0 := _beat_to_y(note.beat)
	var y1 := _beat_to_y(note.end_beat)
	var x := _u_to_x(fposmod(note.angle, 360.0) / 360.0)
	var selected := _is_note_selected(note.id)
	var color := UITheme.AMBER
	# 弯长条已废除：一律按直 Hold 画实心矩形，宽 = 判定弧宽，长 = 拍长。
	# 旧谱里的 visual_pts 只保留数据，不再参与绘制（否则看不出宽度）。
	# 弧宽跨过 0°/360° 接缝时拆成两段画（以前“x1<x0 就铺满整行”会让压接缝的 Hold 变成满屏长条）。
	var top := minf(y0, y1)
	var height := maxf(2.0, absf(y1 - y0))
	for span in _u_intervals(note.angle, note.arc_width()):
		var x0 := _u_to_x(span.x)
		var x1 := _u_to_x(span.y)
		if x1 - x0 < 1.0:
			continue
		var rect := Rect2(Vector2(x0, top), Vector2(x1 - x0, height))
		draw_rect(rect, Color(color.r, color.g, color.b, 0.32))
		_draw_rect_outline(rect, Color(color.r, color.g, color.b, 0.95), 1.5)
	_draw_hexagon(Vector2(x, y0), 9.0 if selected else 8.0, color)
	_draw_ring(Vector2(x, y1), 6.0, color)
	_draw_width_handles(note, y0)
	if selected:
		# 尾巴手柄：拖它只改结束拍。
		_draw_dot(Vector2(x, y1), 6.0, UITheme.INK)
		_draw_ring_at(Vector2(x, y1), 6.0, 1.5, UITheme.BG)
	if _show_type_label(note):
		_draw_type_label("HOLD", Vector2(x + 11.0, y0 + 12.0), color)


func _path_screen_point(note: Note, local: float) -> Vector2:
	## Follow the same local geometry as the 3D Path (trace points included)
	## and project it to the u×time canvas. This keeps a negative tail radius
	## connected to the body instead of ending at the author-facing tail angle.
	var design := note.path_local_at(local)
	var angle := rad_to_deg(atan2(design.y, design.x))
	return Vector2(
		_u_to_x(fposmod(angle, 360.0) / 360.0),
		_beat_to_y(note.beat + local)
	)


func _draw_path(note: Note) -> void:
	var total := maxf(0.001, note.duration())
	var y0 := _beat_to_y(note.beat)
	var y1 := _beat_to_y(note.beat + total)
	var head_local := note.path_local_at(0.0)
	var head_draw_angle := note.angle
	if head_local.length() > 0.0001:
		head_draw_angle = rad_to_deg(atan2(head_local.y, head_local.x))
	var x0 := _path_screen_point(note, 0.0).x
	var tail_local := note.path_tail_local()
	var tail_draw_angle := note.tail_angle
	if tail_local.length() > 0.0001:
		tail_draw_angle = rad_to_deg(atan2(tail_local.y, tail_local.x))
	var x1 := _u_to_x(fposmod(tail_draw_angle, 360.0) / 360.0)
	var selected := _is_note_selected(note.id)
	var fallback_head := PATH_CHAIN_BLUE if note.path_part > 0 else UITheme.CORAL
	var head_color := note.resolved_color(_app.chart, fallback_head) if _app != null and _app.chart != null else fallback_head
	var trail_color := note.resolved_trail_color(_app.chart, UITheme.CYAN) if _app != null and _app.chart != null else UITheme.CYAN
	var tail_color := PATH_CHAIN_BLUE if note.path_next_id >= 0 else trail_color
	var runs: Array[PackedVector2Array] = []
	var run := PackedVector2Array()
	# 采样点数按屏幕长度走：缩小看时 41 点已经是每像素一个点，白算。
	var steps := clampi(int(absf(y1 - y0) / 5.0) + 2, 8, 41)
	for i in steps:
		var local := total * float(i) / float(steps - 1)
		if note.erased_at(local):
			if run.size() > 1:
				runs.append(run)
			run = PackedVector2Array()
			continue
		run.append(_path_screen_point(note, local))
	if run.size() > 1:
		runs.append(run)
	for piece in runs:
		draw_polyline(piece, Color(0.52, 0.56, 0.64, 0.28), 14.0, true)
		var dashes := PackedVector2Array()
		for i in piece.size() - 1:
			_append_dashes(piece[i], piece[i + 1], 5.0, dashes)
		if dashes.size() > 1:
			draw_multiline(dashes, Color(trail_color.r, trail_color.g, trail_color.b, 0.90), 2.0)
		for fraction in [0.33, 0.66]:
			var sample := _polyline_sample(piece, fraction)
			_draw_arrowhead(sample["point"], sample["direction"], trail_color)
	for point in note.visual_pts:
			var local := float(point.get("db", 0.0))
			if note.erased_at(local):
				continue
			_draw_dot(_path_screen_point(note, local), 2.5, trail_color)
	if selected and note.path_custom_shape and note.trace_pts.size() > 2:
		# 顶点手柄：最多 16 个，避免密集采样点铺满整条轨迹。
		var stride := maxi(1, int(ceil(float(note.trace_pts.size()) / 16.0)))
		for i in range(1, note.trace_pts.size() - 1, stride):
			var local := float(note.trace_pts[i].get("db", 0.0))
			if note.erased_at(local):
				continue
			_draw_dot(_path_screen_point(note, local), 3.0, UITheme.INK)
	_draw_width_band(head_draw_angle, note.width, y0, UITheme.CYAN)
	_draw_width_band(tail_draw_angle, note.tail_width, y1, tail_color)
	_draw_star(Vector2(x0, y0), 9.0 if selected else 8.0, head_color)
	_draw_donut(Vector2(x1, y1), 7.0, tail_color)
	if selected:
		# 头/尾都能拖：白圈标出可抓的位置（宽度手柄只在 Tap/Hold 上）。
		_draw_ring_at(Vector2(x0, y0), 11.0, 1.5, UITheme.INK)
		_draw_ring_at(Vector2(x1, y1), 11.0, 1.5, UITheme.INK)
	if _show_type_label(note):
		_draw_type_label("PATH", Vector2(x0 + 11.0, y0 + 12.0), UITheme.CYAN)


func _append_dashes(a: Vector2, b: Vector2, dash: float, out: PackedVector2Array) -> void:
	var length := a.distance_to(b)
	if length <= 0.01:
		return
	var direction := (b - a) / length
	var cursor := 0.0
	while cursor < length:
		var end := minf(cursor + dash, length)
		out.append(a + direction * cursor)
		out.append(a + direction * end)
		cursor += dash * 2.0


## draw_circle / draw_arc / 描边 draw_rect 每次都要现建多边形（实测 6–19µs/次），
## 时间轴上每颗音符要画 1–6 个。改成按尺寸烘焙、1:1 贴图染色（~0.2µs/次）——和试玩 overlay
## 的圆头同一个思路。缓存键按半径取整，一次运行最多十几张几十像素的小图。
static var _disc_cache: Dictionary = {}
static var _ring_cache: Dictionary = {}

static func _bake_alpha(n: int, alpha_at: Callable) -> ImageTexture:
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var c := float(n) * 0.5
	for y in n:
		for x in n:
			var d := Vector2(float(x) + 0.5 - c, float(y) + 0.5 - c).length()
			var a := clampf(float(alpha_at.call(d)), 0.0, 1.0)
			if a > 0.0:
				img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(img)

static func _disc_texture(radius: float) -> Texture2D:
	var key := int(round(radius * 4.0))
	if _disc_cache.has(key):
		return _disc_cache[key]
	if _disc_cache.size() > 400:
		_disc_cache.clear()
	var n := maxi(4, int(ceil(radius * 2.0 + 2.0)))
	var tex := _bake_alpha(n, func(d: float) -> float:
		return 1.0 - smoothstep(radius - 0.7, radius + 0.7, d))
	_disc_cache[key] = tex
	return tex

static func _ring_texture(radius: float, thickness: float) -> Texture2D:
	var key := "%d_%d" % [int(round(radius * 4.0)), int(round(thickness * 4.0))]
	if _ring_cache.has(key):
		return _ring_cache[key]
	if _ring_cache.size() > 400:
		_ring_cache.clear()
	var half := maxf(thickness, 0.5) * 0.5
	var n := maxi(4, int(ceil(radius + half)) * 2 + 2)
	var outer := radius + half
	var inner := radius - half
	var tex := _bake_alpha(n, func(d: float) -> float:
		return smoothstep(inner - 0.6, inner + 0.6, d) * (1.0 - smoothstep(outer - 0.6, outer + 0.6, d)))
	_ring_cache[key] = tex
	return tex

func _draw_dot(point: Vector2, radius: float, color: Color) -> void:
	if radius <= 0.0:
		return
	var tex := _disc_texture(radius)
	var half := Vector2(tex.get_size()) * 0.5
	draw_texture_rect(tex, Rect2(point - half, half * 2.0), false, color)

## 圆环：按 (半径, 线宽) 烘焙，保证和原来的 draw_arc 一样粗，不随半径缩放。
func _draw_ring_at(point: Vector2, radius: float, thickness: float, color: Color) -> void:
	if radius <= 0.0:
		return
	var tex := _ring_texture(radius, thickness)
	var half := Vector2(tex.get_size()) * 0.5
	draw_texture_rect(tex, Rect2(point - half, half * 2.0), false, color)

## 描边矩形：draw_rect(filled=false) 也是现建多边形（6µs/次），四条实心矩形只要 0.6µs。
func _draw_rect_outline(rect: Rect2, color: Color, width: float) -> void:
	var w := minf(width, minf(rect.size.x, rect.size.y))
	if w <= 0.0 or rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return
	var grown := rect.grow(width * 0.5)
	draw_rect(Rect2(grown.position, Vector2(grown.size.x, w)), color)
	draw_rect(Rect2(grown.position + Vector2(0.0, grown.size.y - w), Vector2(grown.size.x, w)), color)
	draw_rect(Rect2(grown.position + Vector2(0.0, w), Vector2(w, grown.size.y - w * 2.0)), color)
	draw_rect(Rect2(grown.position + Vector2(grown.size.x - w, w), Vector2(w, grown.size.y - w * 2.0)), color)


func _draw_donut(point: Vector2, radius: float, color: Color) -> void:
	_draw_dot(point, radius, color)
	_draw_dot(point, radius * 0.48, UITheme.BG)


func _draw_seek(note: Note) -> void:
	var y := _beat_to_y(note.beat)
	var selected := _is_note_selected(note.id)
	var color := UITheme.INK
	if not note.seek_pending:
		var fallback := UITheme.SEEK_OUT if note.seek_orien == 0 else UITheme.SEEK_IN
		color = note.resolved_color(_app.chart, fallback) if _app != null and _app.chart != null else fallback
	var width := 3.0 if selected else 1.6
	var span := note.seek_width()
	# 窄 Seek 只画自己那段弧；整圈仍是贯穿整行。
	var intervals := _u_intervals(note.angle, span)
	for interval in intervals:
		var x0 := _u_to_x(interval.x)
		var x1 := _u_to_x(interval.y)
		if x1 <= x0 + 0.5:
			continue
		draw_line(Vector2(x0, y), Vector2(x1, y), Color(color.r, color.g, color.b, 0.95), width, true)
		if selected:
			draw_line(Vector2(x0, y), Vector2(x1, y), Color(1, 1, 1, 0.25), width + 2.0, true)
	if note.seek_pending:
		return
	# 外在上、里在下；尖端指向滚轮方向（外 = 上滑）。
	var direction := -1.0 if note.seek_orien == 0 else 1.0
	var count := clampi(int(span / 15.0), 2, 12)
	for interval in intervals:
		var x0 := _u_to_x(interval.x)
		var x1 := _u_to_x(interval.y)
		for i in range(1, count):
			var x := lerpf(x0, x1, float(i) / float(count))
			var tip := Vector2(x, y + 4.5 * direction)
			draw_colored_polygon(PackedVector2Array([
				tip,
				Vector2(x - 2.5, y + 1.2 * direction),
				Vector2(x + 2.5, y + 1.2 * direction),
			]), color)
	_draw_width_handles(note, y)
	if _show_type_label(note):
		var first := intervals[0] if not intervals.is_empty() else Vector2(0.0, 1.0)
		_draw_type_label("SEEK OUT" if note.seek_orien == 0 else "SEEK IN", Vector2(_u_to_x(first.x) + 6.0, y - 6.0), color)


func _draw_anchor(note: Note) -> void:
	var p := Vector2(_u_to_x(fposmod(note.angle, 360.0) / 360.0), _beat_to_y(note.beat))
	# 双押线：只由 id 较小的一颗画一次，连到同拍反向的伙伴。
	var chart: Chart = _app.chart if _app != null else null
	if chart != null:
		var partner := chart.anchor_partner(note)
		if partner != null and note.id < partner.id:
			var q := Vector2(_u_to_x(fposmod(partner.angle, 360.0) / 360.0), _beat_to_y(partner.beat))
			var pair_tint := note.resolved_color(_app.chart, UITheme.VIOLET) if _app != null and _app.chart != null else UITheme.VIOLET
			draw_line(p, q, Color(pair_tint.r, pair_tint.g, pair_tint.b, 0.55), 1.2, true)
	var selected := _is_note_selected(note.id)
	var tint := note.resolved_color(_app.chart, UITheme.VIOLET) if _app != null and _app.chart != null else UITheme.VIOLET
	_draw_diamond(p, 8.0 if selected else 6.5, tint)
	draw_line(p + Vector2(0, -2), p + Vector2(0, 4), tint, 1.2, true)
	draw_line(p + Vector2(0, 4), p + Vector2(4, 6), tint, 1.2, true)
	if not note.pair_id.is_empty():
		draw_string(UITheme.mono_font(), p + Vector2(9, 12), "A %s" % note.pair_id, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(tint.r, tint.g, tint.b, 0.85))
	if _show_type_label(note):
		_draw_type_label("ANCHOR", p + Vector2(9, -9), tint)


func _draw_bell(note: Note) -> void:
	var p := Vector2(_u_to_x(note.center_u), _beat_to_y(note.beat))
	var selected := _is_note_selected(note.id)
	# 时间轴里的金键 = 游戏内那段弧带的俯视图：白壳 + 金色核心 + 圆头。
	var span := _bell_span(note)
	var half := 7.0 if selected else 6.0
	var tip := 4.5
	var tint := note.resolved_color(_app.chart, UITheme.KEY_YELLOW) if _app != null and _app.chart != null else UITheme.KEY_YELLOW
	if selected:
		_draw_dot(p, span * 0.5 + 9.0, Color(tint.r, tint.g, tint.b, 0.16))
	_bell_bar(p, span + 4.0, half + 2.0, Color(0, 0, 0, 0.5))
	_bell_bar(p, span, half, Color(1, 1, 1, 0.94))
	_bell_bar(p, span, half * 0.62, tint)
	if selected:
		for x in [p.x - span * 0.5, p.x + span * 0.5]:
			var handle := Rect2(Vector2(x - 6.0, p.y - 6.0), Vector2(12.0, 12.0))
			draw_rect(handle, UITheme.INK)
			_draw_rect_outline(handle, UITheme.BG, 1.5)


	if _show_type_label(note):
		_draw_type_label("BELL", p + Vector2(span * 0.5 + 10.0, 4.0), tint)


## 金键在时间线上的可见长度（像素）：和检测/绘制共用，手柄才抓得准。
func _bell_span(note: Note) -> float:
	return clampf(12.0 + note.bell_width() * 0.35, 14.0, 64.0)


func _bell_bar(p: Vector2, span: float, half: float, color: Color) -> void:
	draw_rect(Rect2(p + Vector2(-span * 0.5, -half), Vector2(span, half * 2.0)), color)
	_draw_dot(p + Vector2(-span * 0.5, 0.0), half, color)
	_draw_dot(p + Vector2(span * 0.5, 0.0), half, color)


func _show_type_label(note: Note) -> bool:
	return _app != null and (_app.debug_overlay or _is_note_selected(note.id))


func _draw_type_label(text: String, pos: Vector2, color: Color) -> void:
	draw_string(UITheme.mono_font(), pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(color.r, color.g, color.b, 0.9))


func _draw_star(p: Vector2, r: float, color: Color) -> void:
	_draw_texture_at(NoteSkin.star_outline(r), p, color)


## 贴图字形统一入口：纹理是白色 + alpha，绘制时染色。
func _draw_texture_at(texture: Texture2D, p: Vector2, color: Color) -> void:
	var half := Vector2(texture.get_size()) * 0.5
	draw_texture_rect(texture, Rect2(p - half, half * 2.0), false, color)


func _draw_hexagon(p: Vector2, r: float, color: Color) -> void:
	_draw_texture_at(NoteSkin.hex_fill(r), p, color)
	_draw_texture_at(NoteSkin.hex_outline(r, UITheme.BG), p, Color.WHITE)


func _draw_ring(p: Vector2, r: float, color: Color) -> void:
	_draw_ring_at(p, r, 2.0, color)
	_draw_dot(p, 1.6, color)


func _draw_arrowhead(p: Vector2, direction: Vector2, color: Color) -> void:
	var dir := direction.normalized()
	if dir.length_squared() < 0.1:
		return
	var normal := Vector2(-dir.y, dir.x)
	var points := PackedVector2Array([
		p + dir * 6.0,
		p - dir * 4.0 + normal * 4.0,
		p - dir * 4.0 - normal * 4.0,
	])
	draw_colored_polygon(points, color)


func _polyline_sample(points: PackedVector2Array, fraction: float) -> Dictionary:
	var total := 0.0
	for i in points.size() - 1:
		total += points[i].distance_to(points[i + 1])
	var target := clampf(fraction, 0.0, 1.0) * total
	var cursor := 0.0
	for i in points.size() - 1:
		var segment := points[i].distance_to(points[i + 1])
		if cursor + segment >= target and segment > 0.01:
			var t := (target - cursor) / segment
			return {"point": points[i].lerp(points[i + 1], t), "direction": points[i + 1] - points[i]}
		cursor += segment
	return {"point": points[-1], "direction": points[-1] - points[-2] if points.size() > 1 else Vector2.ZERO}


func _draw_width_band(angle: float, width: float, y: float, color: Color) -> void:
	for interval in _u_intervals(angle, width):
		var x0 := _u_to_x(interval.x)
		var x1 := _u_to_x(interval.y)
		draw_line(Vector2(x0, y), Vector2(x1, y), Color(color.r, color.g, color.b, 0.40), 6.0, true)


## 选中时在弧带两端画方柄：手柄要永远比窄音符宽，否则抓不到。
func _draw_width_handles(note: Note, y: float) -> void:
	if not _is_note_selected(note.id):
		return
	for interval in _u_intervals(note.angle, note.arc_width()):
		for x in [_u_to_x(interval.x), _u_to_x(interval.y)]:
			var rect := Rect2(Vector2(x - 6.0, y - 6.0), Vector2(12.0, 12.0))
			draw_rect(rect, UITheme.INK)
			_draw_rect_outline(rect, UITheme.BG, 1.5)


func _draw_diamond(p: Vector2, r: float, color: Color) -> void:
	_draw_texture_at(NoteSkin.diamond_outline(r), p, color)


func _u_intervals(angle: float, width: float) -> Array[Vector2]:
	var result: Array[Vector2] = []
	for interval in JudgeMath.interval(angle, width):
		result.append(Vector2(interval.x / 360.0, interval.y / 360.0))
	return result


func _draw_legend(plot: Rect2) -> void:
	if _app == null:
		return
	var y := plot.end.y + 8.0
	var entries := [
		{"type": "tap", "label": "Tap", "color": UITheme.CORAL},
		{"type": "hold", "label": "Hold", "color": UITheme.AMBER},
		{"type": "path", "label": "Path", "color": UITheme.CYAN},
		{"type": "seek", "label": "Seek", "color": UITheme.SEEK_IN},
		{"type": "anchor", "label": "Anchor", "color": UITheme.VIOLET},
		{"type": "bell", "label": "Bell", "color": UITheme.GOLD},
		{"type": "limit", "label": "Limit", "color": UITheme.RED},
	]
	var x := plot.position.x + 4.0
	for entry in entries:
		var color: Color = entry["color"]
		var p := Vector2(x, y)
		match String(entry["type"]):
			"tap":
				draw_line(p + Vector2(-5, 0), p + Vector2(5, 0), color, 4.0, true)
				draw_line(p + Vector2(0, -4), p + Vector2(0, 4), UITheme.INK, 1.0)
			"hold":
				_draw_hexagon(p, 4.0, color)
			"path":
				_draw_star(p, 5.0, color)
			"seek":
				_draw_ring_at(p, 4.0, 1.6, color)
				_draw_ring_at(p, 2.2, 1.0, Color(color.r, color.g, color.b, 0.6))
			"anchor":
				_draw_diamond(p, 4.0, color)
			"bell":
				_draw_ring_at(p, 4.0, 1.5, color)
				_draw_dot(p, 1.5, color)
			"limit":
				draw_arc(p, 4.0, -PI * 0.8, PI * 0.2, 12, color, 3.0, true)
		draw_string(UITheme.mono_font(), Vector2(x + 9, y + 4), String(entry["label"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(1, 1, 1, 0.48))
		x += 88.0


func _is_note_selected(note_id: int) -> bool:
	return _app != null and _app.selected_notes.has(note_id)


func _is_region_selected(region_id: int) -> bool:
	return _app != null and _app.selected_region_id == region_id


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_mouse_pos = event.position
		_hover_u = _x_to_u(event.position.x)
		_hover_beat = _y_to_beat(event.position.y)
		_update_hover_cursor()
		var hover_index := _division_index_at(event.position)
		if hover_index != _division_hover:
			_division_hover = hover_index
			queue_redraw()
		hover_changed.emit(_hover_u, _hover_beat)
		if _clipboard_active:
			_clipboard_mouse_beat = _hover_beat
			_clipboard_mouse_u = _x_to_u(event.position.x)
			_rebuild_ghost()
		if _path_drawing:
			_append_path_sample(event.position)
			accept_event()
			return
		if _pending_hold != null:
			var end_beat := _snap_beat_to_subdivision(_y_to_beat(event.position.y), _snap_bypass(event))
			_pending_hold.end_beat = maxf(_pending_hold.beat, end_beat)
			_app.touch_chart()
		if _drag_mode in ["note", "width", "hold_end", "path_tail", "path_head", "path_vertex", "region_body", "region_width"] and _app != null:
			_app.note_drag_active = true
		if _drag_mode == "note":
			_drag_notes_update(event.position, event)
		elif _drag_mode == "width":
			_drag_width_update(event.position)
		elif _drag_mode == "path_tail":
			_drag_path_tail_update(event.position, event)
		elif _drag_mode == "path_head":
			_drag_path_head_update(event.position, event)
		elif _drag_mode == "path_vertex":
			_drag_path_vertex_update(event.position)
		elif _drag_mode == "limit":
			_drag_red_update(event.position, event)
		elif _drag_mode == "region_body" or _drag_mode == "region_width":
			_drag_region_update(event.position, event)
		elif _drag_mode == "hold_end":
			_drag_hold_update(event.position, event)
		elif _drag_mode == "marquee":
			_update_marquee(event.position)
		elif _drag_mode == "scrub":
			_app.seek(_app.snap_beat(_y_to_beat(event.position.y), event.alt_pressed))
		elif _drag_mode == "right_delete":
			# 动过就当成框选，避免右键拖选时误删。
			if event.position.distance_to(_drag_start) > 5.0:
				_drag_mode = ""
				_right_hit = {}
				_begin_marquee(_drag_start)
		if _drag_mode != "" or _pending_path != null or _pending_hold != null:
			queue_redraw()
		if _overlay != null:
			_overlay.queue_redraw()
		accept_event()
		return
	if event is InputEventMouseButton:
		_mouse_pos = event.position
		_hover_u = _x_to_u(event.position.x)
		_hover_beat = _y_to_beat(event.position.y)
		if _clipboard_active:
			_clipboard_mouse_beat = _hover_beat
			_clipboard_mouse_u = _x_to_u(event.position.x)
			_rebuild_ghost()
		if event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if event.pressed:
				_handle_wheel(event)
			accept_event()
			return
		if event.button_index == MOUSE_BUTTON_RIGHT:
			# 右键单击音符 = 删除；右键按住拖动 = 框选（沿用旧操作）。
			if event.pressed and _drag_mode == "" and _pending_path == null:
				var tail_note := _path_tail_hit(event.position)
				if tail_note != null:
					# Right-clicking a Path tail is the "new part" gesture and
					# must not start a marquee or delete the Path.
					if tail_note.path_next_id < 0:
						_begin_path_part(tail_note)
					else:
						_app.select_note(tail_note.path_next_id)
					accept_event()
					return
				var hit := _hit_test(event.position)
				if hit.is_empty():
					_begin_marquee(event.position)
				else:
					_drag_mode = "right_delete"
					_drag_start = event.position
					_right_hit = hit
			elif not event.pressed and _drag_mode == "right_delete":
				_delete_hit(_right_hit)
				_drag_mode = ""
				_right_hit = {}
				queue_redraw()
				if _overlay != null:
					_overlay.queue_redraw()
			accept_event()
			return
		if event.button_index == MOUSE_BUTTON_LEFT:
			# Right-click stores the start time; the following left click sets
			# the end time and completes the marquee.
			if _drag_mode == "marquee":
				if event.pressed:
					_update_marquee(event.position)
					_finish_marquee()
					_drag_mode = ""
					_marquee = Rect2()
					queue_redraw()
					if _overlay != null:
						_overlay.queue_redraw()
				accept_event()
				return
			if event.pressed and _app != null and _app.tool == "path_draw" and _plot_rect().has_point(event.position):
				_begin_path_draw(event.position)
				accept_event()
				return
			if event.pressed:
				var division_index := _division_index_at(event.position)
				if division_index >= 0:
					if _app != null:
						_app.set_snap_division(GridDivisions.ITEMS[division_index])
					accept_event()
					return
				grab_focus()
				var other_group := _other_group_note_at(event.position)
				if other_group >= 0:
					group_note_hint.emit(other_group, get_global_mouse_position())
					accept_event()
					return
				_on_left_press(event)
			else:
				_on_left_release(event)
			accept_event()
			return
	if event is InputEventKey and event.pressed:
		if event.keycode == KEY_DELETE or event.keycode == KEY_BACKSPACE:
			_delete_selection()
			accept_event()
		elif event.keycode == KEY_A and event.ctrl_pressed:
			if has_clipboard():
				paste_clipboard(true)
			else:
				_select_visible()
			accept_event()
		elif event.keycode == KEY_ESCAPE:
			_cancel_pending()
			if _app != null:
				_app.set_tool("select")
			if has_clipboard():
				cancel_clipboard()
			accept_event()


func _handle_wheel(event: InputEventMouseButton) -> void:
	if event.ctrl_pressed:
		# Ctrl+wheel edits vertical stretch (clamped by App); it no longer zooms.
		var step := 0.1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -0.1
		if _app != null:
			_app.set_vertical_stretch(_app.vertical_stretch + step)
	else:
		scroll_beat = clampf(scroll_beat + wheel_step(event.button_index == MOUSE_BUTTON_WHEEL_UP, flow_down), 0.0, _scroll_limit())
		if playback_pinned and playback_view == "pin":
			# 滚轮临时脱离钉住：过一会儿自动拉回播放头。
			_pin_resume_msec = Time.get_ticks_msec() + PIN_RESUME_MS
	if _drag_mode == "marquee":
		# Re-anchor the marquee's start screen point after scrolling/stretching;
		# its stored start beat is unchanged.
		_update_marquee(event.position)
	queue_redraw()
	if _overlay != null:
		_overlay.queue_redraw()


## 默认吸到 小节线 × 角度竖线 的交点；按住 Shift 则本次操作完全不吸
## （拍轴与轨道轴一起跳过，红区同样适用）。
static func _snap_bypass(event: InputEventWithModifiers) -> bool:
	return event.shift_pressed


## 滚轮一小格的 beat 位移。规则只有一条：往上滚 = 页面往上走（回到更早的拍），
## 往下滚 = 继续往后。时间轴朝下时 scroll_beat 是顶边拍，要减小；
## 朝上时它是底边拍，要增大。
static func wheel_step(up: bool, flow_down: bool, steps: float = 3.0) -> float:
	return steps if up != flow_down else -steps


func _snap_beat_to_subdivision(raw_beat: float, bypass: bool = false) -> float:
	if bypass or _app == null:
		return raw_beat
	return _app.snap_grid_beat(raw_beat)


func _snap_beat_u(raw_beat: float, raw_u: float, bypass: bool) -> Vector2:
	## 拍轴常开：吸到顶栏「网格 小节线：N」的 1/N 拍线。轨道轴（「角度等分」
	## 的竖线）由顶栏「轨道吸附」开关控制，关掉时角度保持鼠标原样。
	if bypass or _app == null:
		return Vector2(raw_beat, raw_u)
	return Vector2(_app.snap_grid_beat(raw_beat), _app.snap_rail_u(raw_u))


## 角度（度）按轨道开关吸到最近的竖线；0°/360° 是同一个接缝。
func _snap_angle(angle: float, bypass: bool) -> float:
	if bypass or _app == null:
		return angle
	return _app.snap_rail_u(fposmod(angle, 360.0) / 360.0) * 360.0


func _snap_note_placement(screen: Vector2, bypass: bool) -> Vector2:
	return _snap_beat_u(_y_to_beat(screen.y), _x_to_u(screen.x), bypass)


func _snap_dragged_notes(bypass: bool) -> void:
	## Re-apply the grid magnet when the mouse is released. Every dragged note
	## is checked independently, so batch drags keep each note on its nearest
	## line instead of relying on the mouse-up cursor position alone.
	if _app == null or bypass:
		return
	var changed := false
	# Anchor 是刚体：先按 pair 分组，改 beat 之前就把组长定好。
	var anchor_items := {}
	for item in _drag_notes:
		var note: Note = item["note"]
		if note.type == "anchor":
			var key := note.pair_id if not note.pair_id.is_empty() else "id%d" % note.id
			if not anchor_items.has(key):
				anchor_items[key] = []
			anchor_items[key].append(item)
			continue
		if note.lock:
			continue
		var now_u := note.center_u * 360.0 if note.type == "bell" else note.angle
		var moved_beat := absf(note.beat - float(item["beat"])) > 0.000001
		var moved_angle := absf(now_u - float(item["angle"])) > 0.001
		# 只是点了一下没拖动：不动它，免得单击选中就把音符吸走。
		if not moved_beat and not moved_angle:
			continue
		var raw_u := note.center_u if note.type == "bell" else fposmod(note.angle, 360.0) / 360.0
		var snapped := _snap_beat_u(note.beat, raw_u, false)
		# 只回吸真的动过的那个轴：Ctrl 只改时间时别把角度也拽到竖线上。
		if not moved_beat:
			snapped.x = note.beat
		if not moved_angle:
			snapped.y = raw_u
		var beat_delta := snapped.x - note.beat
		var angle_delta := snapped.y * 360.0 - note.angle
		if absf(beat_delta) <= 0.000001 and absf(angle_delta) <= 0.001:
			continue
		note.beat = snapped.x
		if note.type in ["hold", "path"]:
			note.end_beat = maxf(note.beat + 0.25, note.end_beat + beat_delta)
		if note.type == "bell":
			note.angle = fposmod(snapped.y * 360.0, 360.0)
			note.center_u = snapped.y
		elif note.type != "seek":
			note.angle = fposmod(note.angle + angle_delta, 360.0)
			if note.type == "path":
				note.tail_angle = fposmod(note.tail_angle + angle_delta, 360.0)
		changed = true
	if _snap_anchor_pairs(anchor_items):
		changed = true
	if changed:
		_app.touch_chart()


## 一对 Anchor 一起吸：组长落在竖线上，伙伴跟着转同样的角度，两颗的夹角
## （含默认的 180°）保持不变。任一颗锁定就整对不动——锁不能被别的音符绕过。
func _snap_anchor_pairs(groups: Dictionary) -> bool:
	var changed := false
	for key in groups:
		var items: Array = groups[key]
		var leader: Note = items[0]["note"]
		var moved_beat := false
		var moved_angle := false
		var locked := false
		for item in items:
			var note: Note = item["note"]
			if note.lock:
				locked = true
				continue
			if note.id < leader.id:
				leader = note
			if absf(note.beat - float(item["beat"])) > 0.000001:
				moved_beat = true
			if absf(note.angle - float(item["angle"])) > 0.001:
				moved_angle = true
		if locked or (not moved_beat and not moved_angle):
			continue
		if moved_beat:
			var target := _snap_beat_to_subdivision(leader.beat, false)
			if absf(target - leader.beat) > 0.000001:
				for item in items:
					var note: Note = item["note"]
					note.beat = maxf(0.0, target)
				changed = true
		if moved_angle:
			var delta := _snap_angle(leader.angle, false) - leader.angle
			if absf(delta) > 0.001:
				for item in items:
					var note: Note = item["note"]
					note.angle = fposmod(note.angle + delta, 360.0)
				changed = true
	return changed


## 红区松手回吸：起点对齐小节线（时长不变），中心角按轨道开关吸；弧宽 10–359° 不吸。
func _snap_dragged_region(bypass: bool) -> void:
	if _drag_region == null or bypass or _app == null:
		return
	# 只是点了一下红区：没拖动就不回吸。
	if absf(_drag_region.start_beat - _drag_region_start_beat) <= 0.000001 \
			and absf(fposmod(_drag_region.angle - _drag_region_angle + 540.0, 360.0) - 180.0) <= 0.001:
		return
	var duration := maxf(0.25, _drag_region.end_beat - _drag_region.start_beat)
	var start := maxf(0.0, _snap_beat_to_subdivision(_drag_region.start_beat, false))
	_drag_region.start_beat = start
	_drag_region.end_beat = start + duration
	_drag_region.angle = fposmod(_snap_angle(_drag_region.angle, false), 360.0)
	_app.touch_chart()


func _on_left_press(event: InputEventMouseButton) -> void:
	if _app == null:
		return
	var plot := _plot_rect()
	if event.position.x > plot.end.x + 1.0:
		return
	var beat: float = _app.snap_beat(_y_to_beat(event.position.y), event.alt_pressed)
	# 顶部标尺那一行没有对应的拍，按到它就算了视口最上面那一拍，免得跳到奇怪的位置。
	beat = maxf(beat, scroll_beat)
	var u := _x_to_u(event.position.x)
	if event.position.x < plot.position.x - 4.0 or event.position.y < plot.position.y:
		# 左侧刻度栏和顶部标尺：按下去就跳转，并继续跟着拖动走 scrub。
		if event.shift_pressed and not _app.selected_notes.is_empty():
			_app.begin_edit()
			for note in _app.get_selected_notes():
				note.beat = beat
				if note.type in ["hold", "path"]:
					note.end_beat = maxf(note.end_beat, note.beat + 0.25)
			_app.finish_edit()
		else:
			_drag_mode = "scrub"
			_app.seek(beat)
		return
	# A pending hold consumes the next left click as its end time, before the
	# overlap guard can select another note.
	if _pending_hold != null:
		var end_beat := _snap_beat_to_subdivision(_y_to_beat(event.position.y), _snap_bypass(event))
		_finish_pending_hold(end_beat)
		return
	# 复制后谱面上有半透明幽灵：点一下就把整段（含 Path 链）落在点到的拍上。
	if has_clipboard():
		var drop := _snap_note_placement(event.position, _snap_bypass(event))
		_paste_at(drop.x, false, drop.y)
		return
	# Ctrl is a selection modifier across all tools: toggle the clicked note
	# and suppress every placement action while it is held. A pending Path is
	# exempt because its second click is the tail-placement step.
	if _pending_path == null and event.ctrl_pressed:
		var ctrl_hit := _hit_test(event.position)
		if String(ctrl_hit.get("kind", "")) == "note":
			_app.toggle_note_selection(int(ctrl_hit["id"]))
		return
	# When a note tool is active, clicking an existing note selects it instead
	# of stacking a new note on top.
	if _pending_path == null and _app.tool in NOTE_TOOLS:
		var hit := _hit_test(event.position)
		if String(hit.get("kind", "")) == "note":
			_app.select_note(int(hit["id"]), event.shift_pressed)
			_begin_note_drag(event.position)
			return
	# 红区（limit）也算落点对象：按下那一下就要按小节线 + 轨道吸附。
	if _app.tool in NOTE_TOOLS or _app.tool == "limit":
		var placement := _snap_note_placement(event.position, _snap_bypass(event))
		beat = placement.x
		u = placement.y
	match _app.tool:
		"select":
			_select_press(event)
		"tap", "anchor", "bell":
			_create_simple(_app.tool, beat, u)
		"hold":
			_create_hold(beat, u)
		"path":
			_place_path(beat, u)
		"seek":
			_create_seek_at(beat, u)
		"limit":
			_begin_red(beat, u)
		"boundary":
			notice.emit("边界形状在左侧预览中拖拽控制点；双击分段可拆分。", "info")
		"event":
			_create_event_at(beat, u)


func _on_left_release(event: InputEventMouseButton) -> void:
	if _app == null:
		return
	if _path_drawing:
		_finish_path_draw()
		_app.note_drag_active = false
		queue_redraw()
		if _overlay != null:
			_overlay.queue_redraw()
		return
	if _drag_mode == "note":
		_snap_dragged_notes(_snap_bypass(event))
	elif _drag_mode in ["limit", "region_body"]:
		_snap_dragged_region(_snap_bypass(event))
	if _drag_mode == "path_vertex":
		_finish_path_vertex_drag()
	if _drag_mode in ["note", "width", "limit", "hold_end", "path_tail", "path_head", "path_vertex", "region_body", "region_width"]:
		_app.finish_edit()
	_app.note_drag_active = false
	if _drag_mode == "marquee":
		_finish_marquee()
		_marquee = Rect2()
	_drag_mode = ""
	_drag_notes.clear()
	_drag_region = null
	_drag_width_note = null
	_drag_tail_note = null
	_drag_head_note = null
	_drag_path_vertex = null
	_drag_vertex_index = -1
	queue_redraw()
	if _overlay != null:
		_overlay.queue_redraw()


func _begin_marquee(position: Vector2) -> void:
	if _app == null:
		return
	grab_focus()
	_drag_mode = "marquee"
	_drag_start = position
	_marquee_start_beat = _y_to_beat(position.y)
	_marquee_start_u = _x_to_u(position.x)
	_marquee_end_beat = _marquee_start_beat
	_marquee_end_u = _marquee_start_u
	_marquee = Rect2(position, Vector2.ZERO)
	queue_redraw()
	if _overlay != null:
		_overlay.queue_redraw()


func _update_marquee(current: Vector2) -> void:
	_marquee_end_beat = _y_to_beat(current.y)
	_marquee_end_u = _x_to_u(current.x)
	# The start is anchored to its beat, not to a screen pixel: scrolling or
	# stretching between the right-click and the left-click keeps it fixed.
	var start := Vector2(_u_to_x(_marquee_start_u), _beat_to_y(_marquee_start_beat))
	_marquee = Rect2(start, current - start).abs()


func _select_press(event: InputEventMouseButton) -> void:
	var hit := _hit_test(event.position)
	if hit.is_empty():
		if event.ctrl_pressed:
			return
		if event.double_click:
			_app.seek(_app.snap_beat(_y_to_beat(event.position.y)))
			return
		_app.clear_selection()
		return
	match hit["kind"]:
		"note":
			var note_id := int(hit["id"])
			if event.ctrl_pressed:
				_app.toggle_note_selection(note_id)
				return
			_app.select_note(note_id, event.shift_pressed)
			if hit.get("part", "") == "width":
				_begin_width_drag(note_id, event.position)
			elif hit.get("part", "") == "head":
				_begin_head_drag(note_id, event.position)
			elif hit.get("part", "") == "tail":
				_begin_tail_drag(note_id, event.position)
			elif hit.get("part", "") == "vertex":
				_begin_path_vertex_drag(note_id, int(hit.get("index", -1)), event.position)
			else:
				_begin_note_drag(event.position)
		"region":
			var region_id := int(hit["id"])
			_app.select_region(region_id)
			_begin_region_drag(region_id, String(hit.get("part", "body")), event.position)
		"event":
			_app.select_event(String(hit["id"]))


func _other_group_note_at(pos: Vector2) -> int:
	if _app == null or _app.chart == null:
		return -1
	var chart: Chart = _app.chart
	for note in chart.notes:
		if note.group_id == chart.current_group:
			continue
		for item in _note_positions(note):
			if (item["point"] as Vector2).distance_to(pos) <= 14.0:
				return note.group_id
		if note.type == "seek" and absf(pos.y - _beat_to_y(note.beat)) <= 8.0:
			return note.group_id
	return -1


## 命中检测：音符优先，取「离指针最近的部件」；红区/事件只在没点到音符时响应。
## 先按指针所在行做纵向剔除——1500 音符的谱面逐个算投影会让按下延迟 20–50ms。
func _hit_test(pos: Vector2) -> Dictionary:
	var chart: Chart = _app.chart
	if chart == null:
		return {}
	var best := {}
	var best_distance := 12.0
	for note in chart.notes:
		if note.group_id != chart.current_group:
			continue
		if _note_off_row(note, pos):
			continue
		var hit := _note_hit(note, pos)
		if hit.is_empty():
			continue
		var distance := float(hit["distance"])
		if distance <= best_distance:
			best_distance = distance
			best = {"kind": "note", "id": note.id, "part": String(hit["part"]),
				"index": int(hit.get("index", -1))}
	if not best.is_empty():
		return best
	for region in chart.regions:
		var y0 := _beat_to_y(region.start_beat)
		var y1 := _beat_to_y(region.end_beat)
		if pos.y < minf(y0, y1) or pos.y > maxf(y0, y1):
			continue
		if not JudgeMath.in_arc(_x_to_u(pos.x) * 360.0, region.angle, region.width):
			continue
		var part := "body"
		if _is_region_selected(region.id):
			for interval in _u_intervals(region.angle, region.width):
				if absf(pos.x - _u_to_x(interval.x)) <= 7.0 or absf(pos.x - _u_to_x(interval.y)) <= 7.0:
					part = "width"
					break
		return {"kind": "region", "id": region.id, "part": part}
	for event in chart.events:
		var y0 := _beat_to_y(event.start_beat)
		var y1 := _beat_to_y(event.end_beat)
		if pos.y < minf(y0, y1) or pos.y > maxf(y0, y1):
			continue
		var u := _x_to_u(pos.x)
		if u >= event.target_u0 and u <= event.target_u1:
			return {"kind": "event", "id": event.id}
	return {}


## 纵向剔除：指针离这一行超过 14px 就不可能有命中（最长判定半径 12px + 余量）。
func _note_off_row(note: Note, pos: Vector2) -> bool:
	var head_y := _beat_to_y(note.beat)
	if note.type in ["hold", "path"]:
		var tail_y := _beat_to_y(note.end_beat)
		return pos.y < minf(head_y, tail_y) - 14.0 or pos.y > maxf(head_y, tail_y) + 14.0
	return absf(pos.y - head_y) > 14.0


## 单个音符命中了哪个部件、离指针多远。空字典 = 没点到。
func _note_hit(note: Note, pos: Vector2) -> Dictionary:
	match note.type:
		"anchor":
			var p := Vector2(_u_to_x(fposmod(note.angle, 360.0) / 360.0), _beat_to_y(note.beat))
			var distance := p.distance_to(pos)
			return {"part": "body", "distance": distance} if distance <= 11.0 else {}
		"bell":
			var center := Vector2(_u_to_x(note.center_u), _beat_to_y(note.beat))
			var half := _bell_span(note) * 0.5
			if absf(pos.y - center.y) <= 8.0 and _is_note_selected(note.id):
				var edge := minf(absf(pos.x - (center.x - half)), absf(pos.x - (center.x + half)))
				if edge <= 8.0:
					return {"part": "width", "distance": edge}
			if absf(pos.y - center.y) <= 8.0 and absf(pos.x - center.x) <= half + 6.0:
				return {"part": "body", "distance": absf(pos.y - center.y)}
			return {}
		"tap":
			var edge := _width_edge_hit(note, pos)
			if not edge.is_empty():
				return {"part": "width", "distance": float(edge["distance"])}
			var y := _beat_to_y(note.beat)
			var in_row := absf(pos.y - y) <= 7.0
			if in_row and JudgeMath.in_arc(_x_to_u(pos.x) * 360.0, note.angle, note.arc_width()):
				return {"part": "body", "distance": absf(pos.y - y)}
			var head := Vector2(_u_to_x(fposmod(note.angle, 360.0) / 360.0), y)
			var distance := head.distance_to(pos)
			return {"part": "head", "distance": distance} if distance <= 12.0 else {}
		"hold":
			var y0 := _beat_to_y(note.beat)
			var y1 := _beat_to_y(note.end_beat)
			var body_x := _u_to_x(fposmod(note.angle, 360.0) / 360.0)
			if absf(pos.x - body_x) <= 9.0 and absf(pos.y - y1) <= 7.0:
				return {"part": "tail", "distance": absf(pos.y - y1)}
			var edge := _width_edge_hit(note, pos)
			if not edge.is_empty():
				return {"part": "width", "distance": float(edge["distance"])}
			if absf(pos.y - y0) <= 7.0 and JudgeMath.in_arc(_x_to_u(pos.x) * 360.0, note.angle, note.arc_width()):
				return {"part": "body", "distance": absf(pos.y - y0)}
			if pos.y >= minf(y0, y1) - 4 and pos.y <= maxf(y0, y1) + 4 and absf(pos.x - body_x) < 8.0:
				return {"part": "body", "distance": absf(pos.x - body_x)}
			var head := Vector2(body_x, y0)
			var head_distance := head.distance_to(pos)
			return {"part": "body", "distance": head_distance} if head_distance <= 12.0 else {}
		"path":
			if _is_note_selected(note.id) and note.path_custom_shape and note.trace_pts.size() > 2:
				var stride := maxi(1, int(ceil(float(note.trace_pts.size()) / 16.0)))
				var vertex := -1
				var vertex_distance := 8.0
				for i in range(1, note.trace_pts.size() - 1, stride):
					var point := _path_screen_point(note, float(note.trace_pts[i].get("db", 0.0)))
					var distance := point.distance_to(pos)
					if distance <= vertex_distance:
						vertex_distance = distance
						vertex = i
				if vertex >= 0:
					return {"part": "vertex", "index": vertex, "distance": vertex_distance}
			var tail := _path_tail_screen_point(note)
			var tail_distance := tail.distance_to(pos)
			if tail_distance <= 10.0:
				return {"part": "tail", "distance": tail_distance}
			var head := _path_screen_point(note, 0.0)
			var head_distance := head.distance_to(pos)
			if note.path_part == 0 and head_distance <= 10.0:
				return {"part": "head", "distance": head_distance}
			var body := _path_body_distance(note, pos)
			if body <= PATH_HIT_RADIUS:
				return {"part": "body", "distance": body}
			return {}
		"seek":
			var y := _beat_to_y(note.beat)
			if absf(pos.y - y) > 8.0:
				return {}
			# 端点手柄只在选中时生效（和 Tap / Hold 一致）。
			if _is_note_selected(note.id):
				var edge_distance := INF
				for interval in _u_intervals(note.angle, note.seek_width()):
					edge_distance = minf(edge_distance,
						minf(absf(pos.x - _u_to_x(interval.x)), absf(pos.x - _u_to_x(interval.y))))
				if edge_distance >= 9.0:
					edge_distance = INF
				if is_finite(edge_distance):
					return {"part": "width", "distance": edge_distance}
			for interval in _u_intervals(note.angle, note.seek_width()):
				if pos.x >= _u_to_x(interval.x) - 4.0 and pos.x <= _u_to_x(interval.y) + 4.0:
					return {"part": "body", "distance": absf(pos.y - y)}
			return {}
	return {}


func _path_tail_screen_point(note: Note) -> Vector2:
	var tail_local := note.path_tail_local()
	var tail_angle := note.tail_angle
	if tail_local.length() > 0.0001:
		tail_angle = rad_to_deg(atan2(tail_local.y, tail_local.x))
	return Vector2(_u_to_x(fposmod(tail_angle, 360.0) / 360.0), _beat_to_y(note.end_beat))


## 点到 Path 轨迹的最短距离（擦除段不算）。
func _path_body_distance(note: Note, pos: Vector2) -> float:
	var total := maxf(0.001, note.duration())
	var run: Array[Vector2] = []
	var best := INF
	for i in 41:
		var local := total * float(i) / 40.0
		if note.erased_at(local):
			best = minf(best, _path_run_distance(run, pos))
			run = []
			continue
		run.append(_path_screen_point(note, local))
	return minf(best, _path_run_distance(run, pos))


func _path_run_distance(run: Array[Vector2], pos: Vector2) -> float:
	if run.is_empty():
		return INF
	return JudgeMath.trace_distance(pos, run)


func _width_edge_hit(note: Note, pos: Vector2) -> Dictionary:
	# 手柄只在选中时画出来；没选中时抓到端点应该是「选中并整条拖动」，不是偷偷改宽度。
	if not _is_note_selected(note.id):
		return {}
	var y := _beat_to_y(note.beat)
	if absf(pos.y - y) > 7.0:
		return {}
	var center := fposmod(note.angle, 360.0) / 360.0
	var half := note.arc_width() / 720.0
	var left := fposmod(center - half + 1.0, 1.0)
	var right := fposmod(center + half, 1.0)
	var distance := minf(absf(pos.x - _u_to_x(left)), absf(pos.x - _u_to_x(right)))
	if distance >= 9.0:
		return {}
	return {"kind": "note", "id": note.id, "part": "width", "distance": distance}


## 手柄只在选中时画出来，但指针靠近也要变成左右缩放光标。
func _update_hover_cursor() -> void:
	var shape := Control.CURSOR_ARROW
	if _app != null and _drag_mode == "":
		for note in _app.get_selected_notes():
			if note.type == "bell":
				var center := Vector2(_u_to_x(note.center_u), _beat_to_y(note.beat))
				var half := _bell_span(note) * 0.5
				var edge := minf(absf(_mouse_pos.x - (center.x - half)), absf(_mouse_pos.x - (center.x + half)))
				if absf(_mouse_pos.y - center.y) <= 8.0 and edge <= 8.0:
					shape = Control.CURSOR_HSIZE
					break
			elif note.type in ["tap", "hold"] and not _width_edge_hit(note, _mouse_pos).is_empty():
				shape = Control.CURSOR_HSIZE
				break
		if shape == Control.CURSOR_ARROW and _app.selected_region_id >= 0 and _app.chart != null:
			for region in _app.chart.regions:
				if region.id != _app.selected_region_id:
					continue
				var y0 := _beat_to_y(region.start_beat)
				var y1 := _beat_to_y(region.end_beat)
				if _mouse_pos.y < minf(y0, y1) - 4.0 or _mouse_pos.y > maxf(y0, y1) + 4.0:
					continue
				for interval in _u_intervals(region.angle, region.width):
					if absf(_mouse_pos.x - _u_to_x(interval.x)) <= 7.0 or absf(_mouse_pos.x - _u_to_x(interval.y)) <= 7.0:
						shape = Control.CURSOR_HSIZE
						break
	mouse_default_cursor_shape = shape


func _note_positions(note: Note) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	match note.type:
		"path":
			result.append({"point": _path_screen_point(note, 0.0), "part": "head"})
			result.append({"point": _path_tail_screen_point(note), "part": "tail"})
		"bell":
			result.append({"point": Vector2(_u_to_x(note.center_u), _beat_to_y(note.beat)), "part": "head"})
		"tap":
			result.append({"point": Vector2(_u_to_x(fposmod(note.angle, 360.0) / 360.0), _beat_to_y(note.beat)), "part": "head"})
		_:
			result.append({"point": Vector2(_u_to_x(fposmod(note.angle, 360.0) / 360.0), _beat_to_y(note.beat)), "part": "head"})
	return result


func _begin_note_drag(screen: Vector2) -> void:
	_drag_mode = "note"
	if _app != null:
		_app.note_drag_active = true
	_drag_start = screen
	_drag_start_beat = _y_to_beat(screen.y)
	_drag_start_u = _x_to_u(screen.x)
	_drag_notes.clear()
	# Anchor 是双押配置：拖一颗就整对一起动，保持同拍 + 180° 反向。
	for note in _app.with_anchor_partners(_app.get_selected_notes()):
		_drag_notes.append({
			"note": note,
			"beat": note.beat,
			# Bell 的实际位置在 center_u，angle 可能还是旧值。
			"angle": note.center_u * 360.0 if note.type == "bell" else note.angle,
			"end": note.end_beat,
			"tail": note.tail_angle,
			"center": note.center_u,
		})
	_app.begin_edit()


func _drag_notes_update(screen: Vector2, event: InputEventMouseMotion) -> void:
	var beat := _y_to_beat(screen.y)
	var u := _x_to_u(screen.x)
	var delta_beat := beat - _drag_start_beat
	if event.shift_pressed:
		delta_beat = 0.0
	var delta_u := u - _drag_start_u
	if event.ctrl_pressed:
		delta_u = 0.0
	for item in _drag_notes:
		var note: Note = item["note"]
		if note.lock:
			continue
		# 拖动过程跟手（不吸），松手时 _snap_dragged_notes 一次性回吸到格点。
		var new_beat := maxf(0.0, float(item["beat"]) + delta_beat)
		var new_angle := fposmod(float(item["angle"]) + delta_u * 360.0, 360.0)
		var beat_delta := new_beat - note.beat
		note.beat = new_beat
		note.angle = new_angle
		if note.type == "bell":
			note.center_u = new_angle / 360.0
		if note.type in ["hold", "path"]:
			note.end_beat = maxf(note.beat + 0.25, float(item["end"]) + beat_delta)
		if note.type == "path":
			note.tail_angle = fposmod(float(item["tail"]) + delta_u * 360.0, 360.0)
	_app.touch_chart()


func _drag_hold_update(screen: Vector2, event: InputEventMouseMotion) -> void:
	if _drag_notes.is_empty():
		return
	var note: Note = _drag_notes[0]["note"]
	var beat: float = _snap_beat_to_subdivision(_y_to_beat(screen.y), _snap_bypass(event))
	note.end_beat = maxf(note.beat + 0.25, beat)
	_app.touch_chart()


## 抓尾巴：Hold 只拉长短；Path 横向改尾角、纵向改结束拍。
func _begin_tail_drag(note_id: int, screen: Vector2) -> void:
	var note := _find_note(note_id)
	if note == null:
		return
	_drag_tail_note = note
	_drag_tail_start = note.tail_angle
	_drag_tail_origin = _x_to_u(screen.x)
	if note.type == "hold":
		_drag_mode = "hold_end"
		_drag_notes = [{"note": note}]
	else:
		_drag_mode = "path_tail"
	_app.begin_edit()


func _drag_path_tail_update(screen: Vector2, event: InputEventMouseMotion) -> void:
	if _drag_tail_note == null:
		return
	_drag_tail_note.tail_angle = fposmod(_snap_angle(
		_drag_tail_start + (_x_to_u(screen.x) - _drag_tail_origin) * 360.0, _snap_bypass(event)), 360.0)
	if not _drag_tail_note.trace_pts.is_empty() and not _drag_tail_note.path_controls_set:
		_drag_tail_note.trace_pts[-1]["x"] = cos(deg_to_rad(_drag_tail_note.tail_angle))
		_drag_tail_note.trace_pts[-1]["y"] = sin(deg_to_rad(_drag_tail_note.tail_angle))
	_drag_tail_note.rescale_path_end(maxf(_drag_tail_note.beat + 0.25,
		_snap_beat_to_subdivision(_y_to_beat(screen.y), _snap_bypass(event))))
	_app.touch_chart()


## Path 头：横向改头角、纵向改起始拍；头永远贴在环上（半径 1.0）。
## 头与尾都不做宽度手柄——Path 的宽度是判定带，继续走检查器。
func _begin_head_drag(note_id: int, screen: Vector2) -> void:
	var note := _find_note(note_id)
	if note == null:
		return
	if note.type != "path" or note.path_part > 0:
		# Anchor / Bell 没有「头」这个概念：按住本体就是拖位置。
		_begin_note_drag(screen)
		return
	_drag_head_note = note
	_drag_head_start = note.angle
	_drag_head_origin = _x_to_u(screen.x)
	_drag_head_duration = note.duration()
	_drag_head_db.clear()
	for point in note.trace_pts:
		_drag_head_db.append(float(point.get("db", 0.0)))
	_drag_mode = "path_head"
	_app.begin_edit()


func _drag_path_head_update(screen: Vector2, event: InputEventMouseMotion) -> void:
	if _drag_head_note == null:
		return
	var note := _drag_head_note
	note.angle = fposmod(_snap_angle(
		_drag_head_start + (_x_to_u(screen.x) - _drag_head_origin) * 360.0, _snap_bypass(event)), 360.0)
	note.beat = path_head_beat(
		_snap_beat_to_subdivision(_y_to_beat(screen.y), _snap_bypass(event)), note.end_beat)
	if note.path_controls_set:
		# 参数化 Path 的 head 由 angle 推出来，重建一次才看得到。
		note.set_path_axis(note.path_axis)
	elif not note.trace_pts.is_empty():
		# 手绘 Path：总时长变了，轨迹 db 等比缩放，中间点不漂移；头只挪自己那一点。
		_rescale_path_trace_for_start(note, _drag_head_duration, _drag_head_db)
		note.trace_pts[0]["x"] = cos(deg_to_rad(note.angle))
		note.trace_pts[0]["y"] = sin(deg_to_rad(note.angle))
	_app.touch_chart()


## 头不能越过尾巴：至少留 0.25 拍。
static func path_head_beat(desired: float, end_beat: float) -> float:
	return clampf(desired, 0.0, maxf(0.0, end_beat - 0.25))


func _begin_width_drag(note_id: int, screen: Vector2) -> void:
	var note := _find_note(note_id)
	if note == null:
		return
	_drag_mode = "width"
	_drag_width_note = note
	# Bell 的位置在 center_u（检查器只改它，angle 可能是旧值），左右手柄要按画出来的中心算。
	var center_u := note.center_u if note.type == "bell" else fposmod(note.angle, 360.0) / 360.0
	var center_x := _u_to_x(center_u)
	_drag_width_side = -1 if screen.x < center_x else 1
	_drag_width_origin = _x_to_u(screen.x)
	_drag_width_start = note.width
	_app.begin_edit()


func _drag_width_update(screen: Vector2) -> void:
	if _drag_width_note == null:
		return
	var u := _x_to_u(screen.x)
	var delta_u := u - _drag_width_origin
	var width := 0.0
	if _drag_width_note.type == "bell":
		width = dragged_bell_width(_drag_width_start, delta_u, _drag_width_side)
	elif _drag_width_note.type == "seek":
		width = dragged_seek_width(_drag_width_start, delta_u, _drag_width_side)
	else:
		width = dragged_width(
			_drag_width_start, delta_u, _drag_width_side, _drag_width_note.length_ratio())
	_drag_width_note.width = width
	_app.touch_chart()


## 画出来的是 width × length_ratio，鼠标位移要换算回 width，边缘才跟手；
## 上限也按画出来的弧宽算，否则 sized Tap ×1.5 会推出 540° 的非法宽度。
static func dragged_width(start_width: float, delta_u: float, side: int, length_ratio: float) -> float:
	var visual := maxf(0.05, length_ratio)
	return clampf(start_width + delta_u * 360.0 * 2.0 * float(side) / visual, 5.0, 360.0 / visual)


# ---------------------------------------------------------------- Path 手绘


## 鼠标去抖：屏幕位移小于阈值就丢弃。首点由调用方直接加入。
static func path_stroke_accept(last: Vector2, current: Vector2, threshold: float = PATH_DRAW_DEBOUNCE) -> bool:
	return last.distance_to(current) >= threshold


## 把 0..1 的角度采样按累计差展开，跨 0°/360° 接缝时继续走同一侧而不是抄近路。
## 输入/输出都是 (u, beat)；u 可以小于 0 或大于 1。
static func unwrap_stroke_points(samples: Array[Vector2]) -> Array[Vector2]:
	var result: Array[Vector2] = []
	if samples.is_empty():
		return result
	var u := samples[0].x
	result.append(Vector2(u, samples[0].y))
	for i in range(1, samples.size()):
		var raw := samples[i].x
		var previous := samples[i - 1].x
		u += fposmod(raw - previous + 0.5, 1.0) - 0.5
		result.append(Vector2(u, samples[i].y))
	return result


## 归一化距离：角度每 2° 记 1，拍每 0.05 记 1；重采样时两者都不超过各自的步长。
static func path_stroke_distance(a: Vector2, b: Vector2) -> float:
	var du := (a.x - b.x) * 360.0 / PATH_DRAW_STEP_ANGLE
	var db := (a.y - b.y) / PATH_DRAW_STEP_BEAT
	return sqrt(du * du + db * db)


static func _catmull_rom_point(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * (
		p1 * 2.0
		+ (p2 - p0) * t
		+ (p0 * 2.0 - p1 * 5.0 + p2 * 4.0 - p3) * t2
		+ (p1 * 3.0 - p0 - p2 * 3.0 + p3) * t3
	)


## Catmull-Rom 平滑后按归一化弧长重采样。端点原样保留；点数只由长度决定，
## 与鼠标事件密度无关。输入/输出都是 (展开后的 u, beat)。
static func smooth_path_stroke(points: Array[Vector2], max_points: int = PATH_DRAW_MAX_POINTS) -> Array[Vector2]:
	if points.size() < 2:
		return points.duplicate()
	var dense: Array[Vector2] = []
	for i in range(points.size() - 1):
		var p0 := points[maxi(0, i - 1)]
		var p1 := points[i]
		var p2 := points[i + 1]
		var p3 := points[mini(points.size() - 1, i + 2)]
		var steps := clampi(int(ceil(path_stroke_distance(p1, p2) * 4.0)), 4, 64)
		for step in steps:
			dense.append(_catmull_rom_point(p0, p1, p2, p3, float(step) / float(steps)))
	dense.append(points[-1])
	var cumulative: Array[float] = [0.0]
	for i in range(1, dense.size()):
		cumulative.append(cumulative[-1] + path_stroke_distance(dense[i - 1], dense[i]))
	var total := cumulative[-1]
	if total <= 0.000001:
		return [points[0], points[-1]]
	var count := clampi(int(ceil(total)) + 1, 2, max_points)
	var result: Array[Vector2] = []
	var index := 1
	for k in count:
		var target := total * float(k) / float(count - 1)
		while index < dense.size() - 1 and cumulative[index] < target:
			index += 1
		var span := cumulative[index] - cumulative[index - 1]
		var q := 0.0 if span <= 0.000001 else (target - cumulative[index - 1]) / span
		result.append(dense[index - 1].lerp(dense[index], clampf(q, 0.0, 1.0)))
	result[0] = points[0]
	result[result.size() - 1] = points[-1]
	return result


## 一笔原始 (u, beat) 采样 → Path。首尾拍由调用方吸附后传入；角度不吸。
## 轨迹 db 用绘制时的纵向位置按比例映射到新时长，起点 0、终点 = 时长。
static func build_path_from_stroke(samples: Array[Vector2], start_beat: float, end_beat: float) -> Note:
	var raw := samples.duplicate()
	if raw.is_empty():
		raw = [Vector2(0.0, start_beat), Vector2(0.0, end_beat)]
	# 从后往前画：整条反转，Path 仍然按时间正序存储。
	if raw.size() >= 2 and raw[-1].y < raw[0].y:
		raw.reverse()
	var points := unwrap_stroke_points(raw)
	if points.size() >= 2:
		points = smooth_path_stroke(points)
	var total := maxf(0.25, end_beat - start_beat)
	var note := Note.new("path", start_beat, fposmod(points[0].x * 360.0, 360.0), 60.0)
	note.end_beat = start_beat + total
	note.tail_angle = fposmod(points[-1].x * 360.0, 360.0)
	note.tail_width = 45.0
	note.tolerance = 0.24
	note.samples_per_beat = 4.0
	note.path_custom_shape = true
	var raw_start := points[0].y
	var raw_span := points[-1].y - raw_start
	var previous_db := 0.0
	for i in points.size():
		var db := total * float(i) / float(maxi(1, points.size() - 1))
		if raw_span > 0.000001:
			db = clampf((points[i].y - raw_start) / raw_span, 0.0, 1.0) * total
		if i == points.size() - 1:
			db = total
		db = maxf(previous_db, db)
		previous_db = db
		var angle := points[i].x * 360.0
		note.trace_pts.append({
			"x": cos(deg_to_rad(angle)),
			"y": sin(deg_to_rad(angle)),
			"db": db,
		})
	return note


## 顶点拖动后的局部重采样：只补密被拉长的相邻段，保留左右端点与已有顶点。
static func resample_trace_window(points: Array[Dictionary], center: int) -> Array[Dictionary]:
	if points.size() < 3 or center <= 0 or center >= points.size() - 1:
		return points
	var lo := maxi(1, center - 2)
	var hi := mini(points.size() - 2, center + 2)
	if hi <= lo:
		return points
	var stroke: Array[Vector2] = []
	var previous_u := 0.0
	for i in range(lo, hi + 1):
		var point: Dictionary = points[i]
		var raw := fposmod(rad_to_deg(atan2(float(point.get("y", 0.0)), float(point.get("x", 0.0)))), 360.0) / 360.0
		if stroke.is_empty():
			previous_u = raw
		else:
			previous_u += fposmod(raw - previous_u + 0.5, 1.0) - 0.5
		stroke.append(Vector2(previous_u, float(point.get("db", 0.0))))
	var densified: Array[Vector2] = [stroke[0]]
	for i in range(1, stroke.size()):
		var a := stroke[i - 1]
		var b := stroke[i]
		var steps := clampi(int(ceil(path_stroke_distance(a, b))), 1, 32)
		for step in range(1, steps + 1):
			densified.append(a.lerp(b, float(step) / float(steps)))
	var replacements: Array[Dictionary] = []
	for point in densified:
		var angle := point.x * 360.0
		replacements.append({
			"x": cos(deg_to_rad(angle)),
			"y": sin(deg_to_rad(angle)),
			"db": point.y,
		})
	var result: Array[Dictionary] = points.slice(0, lo)
	result.append_array(replacements)
	result.append_array(points.slice(hi + 1))
	return result


## 绘制时允许指针拖出画布左右边界：u 不夹到 0..1，跨 0° 的笔划才能继续走。
func _x_to_u_unclamped(x: float) -> float:
	var plot := _plot_rect()
	return (x - plot.position.x) / maxf(1.0, plot.size.x)


func _begin_path_draw(screen: Vector2) -> void:
	_path_drawing = true
	_path_stroke_screen = [screen]
	_path_stroke_samples = [Vector2(_x_to_u_unclamped(screen.x), maxf(0.0, _y_to_beat(screen.y)))]
	queue_redraw()


func _append_path_sample(screen: Vector2) -> void:
	if _path_stroke_screen.is_empty():
		return
	if not path_stroke_accept(_path_stroke_screen[-1], screen):
		return
	_path_stroke_screen.append(screen)
	_path_stroke_samples.append(Vector2(_x_to_u_unclamped(screen.x), maxf(0.0, _y_to_beat(screen.y))))
	queue_redraw()


func _finish_path_draw() -> void:
	_path_drawing = false
	_path_stroke_screen.clear()
	var samples := _path_stroke_samples.duplicate()
	_path_stroke_samples.clear()
	if _app == null or _app.chart == null or samples.size() < 2:
		queue_redraw()
		return
	# 方向统一成时间正序后再吸首尾拍；角度保持画出来的位置。
	if samples[-1].y < samples[0].y:
		samples.reverse()
	var start_beat := _snap_beat_to_subdivision(maxf(0.0, samples[0].y), false)
	var end_beat := maxf(start_beat + 0.25, _snap_beat_to_subdivision(maxf(0.0, samples[-1].y), false))
	var chart: Chart = _app.chart
	var note := build_path_from_stroke(samples, start_beat, end_beat)
	note.id = chart.next_note_id()
	note.group_id = chart.current_group
	_app.begin_edit()
	chart.notes.append(note)
	chart.reassign_note_ids()
	_app.finish_edit()
	_app.select_note(note.id)
	queue_redraw()
	if _overlay != null:
		_overlay.queue_redraw()


func _begin_path_vertex_drag(note_id: int, index: int, screen: Vector2) -> void:
	var note := _find_note(note_id)
	if note == null or note.type != "path" or index <= 0 or index >= note.trace_pts.size() - 1:
		return
	_drag_path_vertex = note
	_drag_vertex_index = index
	_drag_mode = "path_vertex"
	_drag_start = screen
	_app.begin_edit()


func _drag_path_vertex_update(screen: Vector2) -> void:
	if _drag_path_vertex == null:
		return
	var note := _drag_path_vertex
	var index := _drag_vertex_index
	if index <= 0 or index >= note.trace_pts.size() - 1:
		return
	var angle := _x_to_u(screen.x) * 360.0
	var beat := clampf(_y_to_beat(screen.y), note.beat, note.end_beat)
	var previous_db := float(note.trace_pts[index - 1].get("db", 0.0))
	var next_db := float(note.trace_pts[index + 1].get("db", 0.0))
	var db := clampf(beat - note.beat, previous_db + 0.0001, maxf(previous_db + 0.0001, next_db - 0.0001))
	note.trace_pts[index]["x"] = cos(deg_to_rad(angle))
	note.trace_pts[index]["y"] = sin(deg_to_rad(angle))
	note.trace_pts[index]["db"] = db
	_app.touch_chart()


## 松手时只重采样被拉长的相邻段，其他顶点原样保留。
func _finish_path_vertex_drag() -> void:
	if _drag_path_vertex == null or _drag_vertex_index <= 0:
		return
	_drag_path_vertex.trace_pts = resample_trace_window(_drag_path_vertex.trace_pts, _drag_vertex_index)
	_app.touch_chart()


## 拖 Path 头会改变总时长：轨迹 db 按新/旧时长等比缩放，内部点不漂移。
func _rescale_path_trace_for_start(note: Note, old_duration: float, original_db: Array[float]) -> void:
	if note.trace_pts.is_empty() or old_duration <= 0.000001:
		return
	var ratio := maxf(0.0, note.duration()) / old_duration
	for i in mini(original_db.size(), note.trace_pts.size()):
		note.trace_pts[i]["db"] = original_db[i] * ratio




func _create_simple(type: String, beat: float, u: float) -> void:
	var chart: Chart = _app.chart
	if chart == null:
		return
	var added: Array[Note] = []
	if type == "anchor":
		# Anchor 是双押配置：一次放两颗同拍反向的锚点。
		added = chart.make_anchor_pair(beat, u * 360.0)
	else:
		var note := Note.new(type, beat, u * 360.0, 60.0)
		note.id = chart.next_note_id()
		if type == "bell":
			note.width = 0.0
			note.center_u = u
			note.radius = 26.0
		added = [note]
	_app.begin_edit()
	for item in added:
		item.group_id = chart.current_group
		chart.notes.append(item)
	chart.reassign_note_ids()
	_app.finish_edit()
	_app.select_note(added[0].id)


func _create_hold(beat: float, u: float) -> void:
	var chart: Chart = _app.chart
	if chart == null:
		return
	var note := Note.new("hold", beat, u * 360.0, 60.0)
	note.id = chart.next_note_id()
	note.group_id = chart.current_group
	note.end_beat = beat + 1.0
	_app.begin_edit()
	chart.notes.append(note)
	chart.reassign_note_ids()
	_app.select_note(note.id)
	_pending_hold = note
	notice.emit("Hold：移动鼠标到结束拍并再次左键单击；Esc 取消。", "info")


func _finish_pending_hold(end_beat: float) -> void:
	if _pending_hold == null:
		return
	var note := _pending_hold
	var start := note.beat
	var finish := maxf(0.0, end_beat)
	if finish < start:
		# The author dragged upward/backwards: the second click becomes the
		# new start, the first click becomes the end.
		note.beat = finish
		note.end_beat = start
	else:
		note.end_beat = finish
	if note.end_beat - note.beat < 0.25:
		note.end_beat = note.beat + 0.25
	_pending_hold = null
	_app.finish_edit()
	_app.select_note(note.id)
	queue_redraw()


func _begin_path_part(parent: Note) -> void:
	var chart: Chart = _app.chart
	if chart == null or parent == null:
		return
	_app.set_tool("path")
	var head := parent.path_tail_local()
	var beat := parent.end_beat
	var angle := rad_to_deg(atan2(head.y, head.x))
	var note := Note.new("path", beat, angle, parent.width)
	note.id = chart.next_note_id()
	note.group_id = parent.group_id
	note.end_beat = beat + 1.0
	note.tail_angle = angle
	note.tail_width = parent.tail_width
	note.tolerance = parent.tolerance
	note.samples_per_beat = parent.samples_per_beat
	note.path_part = parent.path_part + 1
	note.path_prev_id = parent.id
	note.path_head_local = head
	note.path_centrifuge = 0.72
	note.path_axis = 0.0
	note.generate_path_shape()
	_app.begin_edit()
	chart.notes.append(note)
	chart.reassign_note_ids()
	_app.select_note(note.id)
	_pending_path = note
	_pending_path_parent = parent
	notice.emit("Path part%d：左键放置本段尾部；Esc 取消。" % note.path_part, "info")


func _place_path(beat: float, u: float) -> void:
	var chart: Chart = _app.chart
	if chart == null:
		return
	if _pending_path == null:
		var note := Note.new("path", beat, u * 360.0, 60.0)
		note.id = chart.next_note_id()
		note.group_id = chart.current_group
		note.end_beat = beat + 1.0
		note.tail_angle = u * 360.0
		note.tail_width = 45.0
		note.tolerance = 0.24
		note.samples_per_beat = 4.0
		note.path_centrifuge = 0.72
		note.path_axis = 0.0
		note.generate_path_shape()
		_app.begin_edit()
		chart.notes.append(note)
		chart.reassign_note_ids()
		_app.finish_edit()
		_app.select_note(note.id)
		_pending_path = note
		_pending_path_parent = null
		notice.emit("Path：再点一次放置尾部；Esc 取消。", "info")
	else:
		_app.begin_edit()
		_pending_path.end_beat = maxf(_pending_path.beat + 0.25, beat)
		_pending_path.tail_angle = u * 360.0
		if _pending_path_parent != null:
			_pending_path.path_head_local = _pending_path_parent.path_tail_local()
			_pending_path.path_prev_id = _pending_path_parent.id
			_pending_path_parent.path_next_id = _pending_path.id
		_pending_path.generate_path_shape()
		_app.finish_edit()
		# Keep the Path tool active so the note-selection block stays on Path
		# after choosing the tail; Esc is the explicit way to deselect it.
		_pending_path = null
		_pending_path_parent = null


func _create_seek_at(beat: float, u: float = 0.0) -> void:
	var chart: Chart = _app.chart
	if chart == null:
		return
	for item in chart.notes:
		if item.type == "seek" and item.seek_pending:
			item.seek_pending = false
	# 整圈 Seek 的角无所谓；窄弧从放下去的位置开始，之后再拖两端。
	var note := Note.new("seek", beat, fposmod(u * 360.0, 360.0), 360.0)
	note.id = chart.next_note_id()
	note.group_id = chart.current_group
	note.end_beat = beat
	note.seek_orien = 0
	note.seek_pending = true
	_app.begin_edit()
	chart.notes.append(note)
	chart.reassign_note_ids()
	_app.finish_edit()
	_app.select_note(note.id)
	notice.emit("Seek：按 W 朝里 / S 朝外；放置期间 W/S 快捷键被屏蔽。", "info")


func has_pending_seek() -> bool:
	if _app == null or _app.chart == null:
		return false
	for item in _app.chart.notes:
		if item.type == "seek" and item.seek_pending:
			return true
	return false


func set_pending_seek_orientation(orien: int) -> void:
	if _app == null or _app.chart == null:
		return
	for item in _app.chart.notes:
		if item.type == "seek" and item.seek_pending:
			_app.begin_edit()
			item.seek_orien = 1 if orien == 1 else 0
			item.seek_pending = false
			_app.finish_edit()
			_app.select_note(item.id)
			queue_redraw()
			if _overlay != null:
				_overlay.queue_redraw()
			return


## 已存在的红区：身体拖角度 + 时间窗，左右边缘拖宽度。
func _begin_region_drag(region_id: int, part: String, screen: Vector2) -> void:
	var chart: Chart = _app.chart
	if chart == null:
		return
	var region: Region = null
	for item in chart.regions:
		if item.id == region_id:
			region = item
			break
	if region == null:
		return
	_drag_region = region
	_drag_start_beat = _y_to_beat(screen.y)
	_drag_start_u = _x_to_u(screen.x)
	_drag_region_start_beat = region.start_beat
	_drag_region_end_beat = region.end_beat
	_drag_region_angle = region.angle
	_drag_region_width = region.width
	if part == "width":
		_drag_mode = "region_width"
		var center_x := _u_to_x(fposmod(region.angle, 360.0) / 360.0)
		_drag_width_side = -1 if screen.x < center_x else 1
		_drag_width_origin = _x_to_u(screen.x)
	else:
		_drag_mode = "region_body"
	_app.begin_edit()


func _drag_region_update(screen: Vector2, _event: InputEventMouseMotion) -> void:
	if _drag_region == null:
		return
	var du := _x_to_u(screen.x) - _drag_start_u
	if _drag_mode == "region_body":
		# 边拖边跟手，松手时 _snap_dragged_region 再回吸。
		var beat := _y_to_beat(screen.y)
		var span := moved_region(_drag_region_start_beat, _drag_region_end_beat, _drag_start_beat, beat)
		_drag_region.start_beat = span.x
		_drag_region.end_beat = span.y
		_drag_region.angle = fposmod(_drag_region_angle + du * 360.0, 360.0)
	else:
		# 拖一边：另一边基本不动，所以中心角度只走一半。
		_drag_region.width = dragged_region_width(_drag_region_width, du, _drag_width_side)
		_drag_region.angle = dragged_region_angle(_drag_region_angle, du, _drag_width_side)
	_app.touch_chart()


## 红区身体平移：时长不变，起点不早于 0。
static func moved_region(start_beat: float, end_beat: float, press_beat: float, beat: float) -> Vector2:
	var duration := maxf(0.25, end_beat - start_beat)
	var start := maxf(0.0, start_beat + beat - press_beat)
	return Vector2(start, start + duration)


## 红区宽度手柄：拖一边，另一边基本不动；上限 359°（全环没有可判定区域）。
static func dragged_region_width(start_width: float, delta_u: float, side: int) -> float:
	return clampf(start_width + delta_u * 360.0 * 2.0 * float(side), 10.0, 359.0)


static func dragged_region_angle(start_angle: float, delta_u: float, side: int) -> float:
	return fposmod(start_angle + delta_u * 360.0 * 0.5 * float(side), 360.0)


## 金键只有 24–30°，按 u 的 1:1 换算（约 0.57°/px），别用 Tap 的 2 倍速。
static func dragged_bell_width(start_width: float, delta_u: float, side: int) -> float:
	return clampf(start_width + delta_u * 360.0 * float(side), Note.BELL_MIN_WIDTH, Note.BELL_MAX_WIDTH)


## Seek 的弧宽 10–360°，同样是 1:1：画出来多宽就是判定弧多宽。
static func dragged_seek_width(start_width: float, delta_u: float, side: int) -> float:
	return clampf(start_width + delta_u * 360.0 * float(side), Note.SEEK_MIN_WIDTH, 360.0)


func _begin_red(beat: float, u: float) -> void:
	var chart: Chart = _app.chart
	if chart == null:
		return
	var region := Region.new(chart.next_region_id(), beat, beat + 1.0)
	region.angle = u * 360.0
	region.width = 30.0
	_app.begin_edit()
	chart.regions.append(region)
	_drag_mode = "limit"
	_drag_start_beat = beat
	_drag_start_u = u
	_drag_region = region
	_drag_region_start_beat = region.start_beat
	_drag_region_end_beat = region.end_beat
	_drag_region_angle = region.angle
	_drag_region_width = region.width
	_app.select_region(region.id)


func _drag_red_update(screen: Vector2, _event: InputEventMouseMotion) -> void:
	if _drag_region == null:
		return
	var u := _x_to_u(screen.x)
	# 边拖边跟手，松手时 _snap_dragged_region 再回吸。
	var beat := _y_to_beat(screen.y)
	var start_u := _drag_start_u
	var delta := (u - start_u) * 360.0
	if absf(delta) < 8.0:
		delta = 30.0 if delta >= 0.0 else -30.0
	_drag_region.angle = fposmod(start_u * 360.0 + delta * 0.5, 360.0)
	_drag_region.width = clampf(absf(delta), 10.0, 359.0)
	_drag_region.start_beat = minf(_drag_start_beat, beat)
	_drag_region.end_beat = maxf(_drag_start_beat + 0.25, minf(beat, _drag_start_beat + 4.0))
	_app.touch_chart()


func _create_event_at(beat: float, u: float) -> void:
	var chart: Chart = _app.chart
	if chart == null:
		return
	var event := BoundaryEvent.new(chart.next_event_id(), beat, beat + 4.0, u, minf(1.0, u + 0.5), chart.default_shape_id, chart.default_shape_id)
	_app.begin_edit()
	chart.events.append(event)
	_app.finish_edit()
	_app.select_event(event.id)
	notice.emit("事件已创建；在事件页选择目标形状与恢复方式。", "info")


func _finish_marquee() -> void:
	if _marquee.size.x < 3.0 and _marquee.size.y < 3.0:
		_app.clear_selection()
		return
	if _marquee_start_beat > _marquee_end_beat:
		var beat := _marquee_start_beat
		_marquee_start_beat = _marquee_end_beat
		_marquee_end_beat = beat
		var u := _marquee_start_u
		_marquee_start_u = _marquee_end_u
		_marquee_end_u = u
	var ids: Array[int] = []
	var chart: Chart = _app.chart
	for note in chart.notes:
		if note.group_id != chart.current_group:
			continue
		if _note_in_marquee(note):
			ids.append(note.id)
	_app.select_notes(ids)


func _note_in_marquee(note: Note) -> bool:
	# 先按拍位剔掉框外音符：1500 音符的谱面每次松手都全量投影是框选卡顿的主因。
	var top := minf(_marquee_start_beat, _marquee_end_beat)
	var bottom := maxf(_marquee_start_beat, _marquee_end_beat)
	var note_end := note.end_beat if note.type in ["hold", "path"] else note.beat
	if note.beat > bottom + 0.1 or note_end < top - 0.1:
		return false
	for item in _note_positions(note):
		if _circle_hits_marquee(item["point"], _note_point_radius(note, String(item.get("part", "head")))):
			return true
	if note.type in ["tap", "hold", "path"]:
		var head_width := note.width if note.type == "path" else note.arc_width()
		if _arc_hits_marquee(note.angle, head_width, _beat_to_y(note.beat)):
			return true
	if note.type == "path":
		var tail_local := note.path_tail_local()
		var tail_angle := note.tail_angle
		if tail_local.length() > 0.0001:
			tail_angle = rad_to_deg(atan2(tail_local.y, tail_local.x))
		if _arc_hits_marquee(tail_angle, note.tail_width, _beat_to_y(note.end_beat)):
			return true
		var total := maxf(0.001, note.duration())
		var previous := Vector2.INF
		for i in 41:
			var local := total * float(i) / 40.0
			if note.erased_at(local):
				previous = Vector2.INF
				continue
			var point := _path_screen_point(note, local)
			if previous.is_finite() and _segment_hits_marquee(previous, point):
				return true
			previous = point
	if note.type == "bell":
		var bell_center := Vector2(_u_to_x(note.center_u), _beat_to_y(note.beat))
		var bell_half := _bell_span(note) * 0.5
		if _marquee.intersects(Rect2(bell_center - Vector2(bell_half, 7.0), Vector2(bell_half * 2.0, 14.0))):
			return true
	if note.type == "seek":
		var seek_y := _beat_to_y(note.beat)
		if _marquee.intersects(Rect2(Vector2(_u_to_x(0.0), seek_y - 4.0), Vector2(_u_to_x(1.0) - _u_to_x(0.0), 8.0))):
			return true
	if note.type == "hold":
		var y0 := _beat_to_y(note.beat)
		var y1 := _beat_to_y(note.end_beat)
		var body_x := _u_to_x(fposmod(note.angle, 360.0) / 360.0)
		var half_width := 8.0
		var body := Rect2(Vector2(body_x - half_width, minf(y0, y1)), Vector2(half_width * 2.0, maxf(2.0, absf(y1 - y0))))
		if _marquee.intersects(body):
			return true
	return false


func _note_point_radius(note: Note, part: String) -> float:
	if note.type == "path":
		return 7.0 if part == "tail" else 9.0
	if note.type == "hold" or note.type == "tap":
		return 9.0
	return 8.0


func _arc_hits_marquee(center_angle: float, width: float, y: float) -> bool:
	var steps := 8
	var previous := Vector2.INF
	var half := maxf(0.0, width) * 0.5
	for i in steps + 1:
		var angle := center_angle - half + half * 2.0 * float(i) / float(steps)
		var point := Vector2(_u_to_x(fposmod(angle, 360.0) / 360.0), y)
		if _circle_hits_marquee(point, 4.0):
			return true
		if previous.is_finite() and _segment_hits_marquee(previous, point):
			return true
		previous = point
	return false


func _circle_hits_marquee(center: Vector2, radius: float) -> bool:
	var closest := Vector2(
		clampf(center.x, _marquee.position.x, _marquee.end.x),
		clampf(center.y, _marquee.position.y, _marquee.end.y)
	)
	return center.distance_squared_to(closest) <= radius * radius


func _segment_hits_marquee(a: Vector2, b: Vector2) -> bool:
	if _marquee.has_point(a) or _marquee.has_point(b):
		return true
	var corners := [
		_marquee.position,
		Vector2(_marquee.end.x, _marquee.position.y),
		_marquee.end,
		Vector2(_marquee.position.x, _marquee.end.y),
	]
	for i in 4:
		if Geometry2D.segment_intersects_segment(a, b, corners[i], corners[(i + 1) % 4]) != null:
			return true
	return false


func _select_visible() -> void:
	var chart: Chart = _app.chart
	if chart == null:
		return
	var ids: Array[int] = []
	var top := scroll_beat
	var bottom := scroll_beat + _visible_beats()
	for note in chart.notes:
		if note.group_id != chart.current_group:
			continue
		if note.beat >= top and note.beat <= bottom:
			ids.append(note.id)
	_app.select_notes(ids)


func _delete_hit(hit: Dictionary) -> void:
	# 右键单击直接删掉命中的那一个：音符 / 红区 / 事件。
	if _app == null or _app.chart == null or hit.is_empty():
		return
	var chart: Chart = _app.chart
	_app.begin_edit()
	match String(hit.get("kind", "")):
		"note":
			var note_id := int(hit.get("id", -1))
			for note in chart.notes.duplicate():
				if note.id == note_id:
					chart.notes.erase(note)
		"region":
			var region_id := int(hit.get("id", -1))
			for region in chart.regions.duplicate():
				if region.id == region_id:
					chart.regions.erase(region)
		"event":
			var event_id := String(hit.get("id", ""))
			for event in chart.events.duplicate():
				if event.id == event_id:
					chart.events.erase(event)
	_app.finish_edit()
	_app.clear_selection()
	_pending_path = null


func _delete_selection() -> void:
	if _app == null or _app.chart == null:
		return
	var chart: Chart = _app.chart
	_app.begin_edit()
	var note_ids: Array = []
	for note in _app.selection_with_partners():
		note_ids.append(note.id)
	for note in chart.notes.duplicate():
		if note_ids.has(note.id):
			chart.notes.erase(note)
	if _app.selected_region_id >= 0:
		for region in chart.regions.duplicate():
			if region.id == _app.selected_region_id:
				chart.regions.erase(region)
	if not _app.selected_event_id.is_empty():
		for event in chart.events.duplicate():
			if event.id == _app.selected_event_id:
				chart.events.erase(event)
	_app.finish_edit()
	_app.clear_selection()
	_pending_path = null


func _cancel_pending() -> void:
	if _path_drawing:
		_path_drawing = false
		_path_stroke_screen.clear()
		_path_stroke_samples.clear()
	if _pending_hold != null:
		if _app != null and _app.chart != null:
			_app.begin_edit()
			_app.chart.notes.erase(_pending_hold)
			_app.finish_edit()
			_app.clear_selection()
		_pending_hold = null
	if _pending_path != null:
		if _app != null and _app.chart != null:
			_app.begin_edit()
			_app.chart.notes.erase(_pending_path)
			_app.finish_edit()
			_app.clear_selection()
		_pending_path = null
		_pending_path_parent = null
	if _drag_mode != "":
		if _drag_mode == "marquee":
			_marquee = Rect2()
		_drag_mode = ""
		_app.note_drag_active = false
		_app.finish_edit()
	queue_redraw()
	if _overlay != null:
		_overlay.queue_redraw()


func _path_tail_hit(pos: Vector2) -> Note:
	if _app == null or _app.chart == null:
		return null
	var best: Note = null
	var best_distance := 14.0
	for note in _app.chart.notes:
		if note.type != "path":
			continue
		var tail: Vector2 = note.path_tail_local()
		var angle: float = float(note.tail_angle)
		if tail.length() > 0.0001:
			angle = rad_to_deg(atan2(tail.y, tail.x))
		var point := Vector2(_u_to_x(fposmod(angle, 360.0) / 360.0), _beat_to_y(note.end_beat))
		var distance := point.distance_to(pos)
		if distance < best_distance:
			best_distance = distance
			best = note
	return best


func _find_note(note_id: int) -> Note:
	if _app == null or _app.chart == null:
		return null
	for note in _app.chart.notes:
		if note.id == note_id:
			return note
	return null
