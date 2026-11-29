class_name PathWindow
extends Control

## 环面 Path 绘制窗口：一颗星的多段轨迹，或每段一颗星的一笔画。
## 时间全部由「滑行速度 = 长度 ÷ 时长」反算，形状不变。

signal applied

const TOOLS := ["手绘", "直线", "弧线", "贝塞尔", "波浪"]
const TOOL_IDS := ["brush", "line", "arc", "bezier", "wave"]
const BOARD_PAD := 36.0

var app: App = null
var chart: Chart = null
var target: Note = null
var start_beat := 0.0
var wait_beat := 1.0
var one_stroke := false
var tool := "brush"
## 每段：[{"points": Array[Vector2], "speed": float}]
var segments: Array = []
var selected := -1
var _snap_beat := Callable()
var _board: Board
var _start_spin: SpinBox
var _wait_spin: SpinBox
var _speed_spin: SpinBox
var _end_label: Label
var _end_spin: SpinBox
var _status: Label
var _stroke_check: CheckBox
var _picker: OptionButton
var _pending: Array[Vector2] = []
var _drawing := false


## 画布：把归一化环面映射到窗口，负责取点和预览。
class Board extends Control:
	var host: PathWindow
	var center := Vector2.ZERO
	var radius := 200.0
	var draft: Array[Vector2] = []

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		custom_minimum_size = Vector2(0, 520)
		resized.connect(queue_redraw)

	func design_to_screen(point: Vector2) -> Vector2:
		return center + Vector2(point.x, -point.y) * radius

	func screen_to_design(point: Vector2) -> Vector2:
		var local := (point - center) / maxf(1.0, radius)
		return Vector2(local.x, -local.y)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED:
			center = size * 0.5
			radius = maxf(80.0, minf(size.x, size.y) * 0.5 - BOARD_PAD)

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), UITheme.BG)
		center = size * 0.5
		radius = maxf(80.0, minf(size.x, size.y) * 0.5 - BOARD_PAD)
		draw_circle(center, radius, Color(1, 1, 1, 0.03))
		draw_arc(center, radius, 0.0, TAU, 128, Color(1, 1, 1, 0.42), 1.6, true)
		draw_arc(center, radius * 0.5, 0.0, TAU, 96, Color(1, 1, 1, 0.08), 1.0, true)
		for i in 8:
			var angle := TAU * float(i) / 8.0
			var inner := center + Vector2(cos(angle), -sin(angle)) * (radius - 12.0)
			var outer := center + Vector2(cos(angle), -sin(angle)) * radius
			draw_line(inner, outer, Color(1, 1, 1, 0.28), 1.0, true)
		for i in host.segments.size():
			var seg: Dictionary = host.segments[i]
			var pts: Array = seg.get("points", [])
			if pts.size() < 2:
				continue
			var line := PackedVector2Array()
			for p in pts:
				line.append(design_to_screen(p))
			var active := i == host.selected
			draw_polyline(line, Color(1, 1, 1, 0.30) if active else Color(0.45, 0.86, 0.78, 0.20), 10.0 if active else 6.0, true)
			draw_polyline(line, Color(1, 1, 1, 0.92) if active else UITheme.MINT, 2.2, true)
			for p in line:
				draw_circle(p, 2.4, Color(1, 1, 1, 0.65))
		if host.segments.size() > 0:
			var first: Array = host.segments[0].get("points", [])
			if first.size() > 0:
				var head := design_to_screen(first[0])
				draw_circle(head, 8.0, Color(1, 1, 1, 0.9))
				draw_circle(head, 4.0, UITheme.MINT)
		if draft.size() > 1:
			var preview := PackedVector2Array()
			for p in draft:
				preview.append(design_to_screen(p))
			draw_polyline(preview, Color(1, 1, 1, 0.55), 2.0, true)

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			if event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
				host.undo_segment()
				return
			if event.button_index == MOUSE_BUTTON_LEFT:
				var design := _snapped(screen_to_design(event.position))
				if event.pressed:
					host.on_press(design)
				else:
					host.on_release(design)
				queue_redraw()
		elif event is InputEventMouseMotion and host._drawing:
			host.on_move(_snapped(screen_to_design(event.position)))
			queue_redraw()

	func _snapped(point: Vector2) -> Vector2:
		if point.length() > 1.12:
			point = point.normalized() * 1.12
		return host.snap_point(point)


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var center_host := CenterContainer.new()
	center_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center_host)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(980, 700)
	panel.add_theme_stylebox_override("panel", UITheme._box(UITheme.PANEL, UITheme.BORDER, 8, 12, 10))
	center_host.add_child(panel)
	var page := VBoxContainer.new()
	page.add_theme_constant_override("separation", 8)
	panel.add_child(page)
	var title_row := HBoxContainer.new()
	var title := Label.new()
	title.text = "Path 绘制（环面）"
	UITheme.style_mono(title, 16, UITheme.INK)
	title_row.add_child(title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(spacer)
	var hint := Label.new()
	hint.text = "左键画/选段，右键删最后一段；确认后写回同一颗星。"
	UITheme.style_mono(hint, 11, UITheme.MUTED)
	title_row.add_child(hint)
	page.add_child(title_row)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	page.add_child(row)
	_start_spin = _spin(row, "起始拍", 0.0, -16.0, 4096.0, 0.0625, func(value: float) -> void:
		start_beat = snappedf(value, 0.0625)
		_refresh_time()
	)
	_wait_spin = _spin(row, "启动拍", 1.0, 0.0, 16.0, 0.0625, func(value: float) -> void:
		wait_beat = maxf(0.0, value)
		_refresh_time()
	)
	_speed_spin = _spin(row, "滑行速度", PathEdit.DEFAULT_SPEED, PathEdit.MIN_SPEED, PathEdit.MAX_SPEED, 0.01, func(value: float) -> void:
		_set_speed(value)
	)
	_stroke_check = CheckBox.new()
	_stroke_check.text = "每段新星头（一笔画）"
	_stroke_check.toggled.connect(func(value: bool) -> void:
		one_stroke = value
		_refresh_time()
	)
	row.add_child(_stroke_check)
	_end_spin = _spin(row, "本段结束", 0.0, -16.0, 8192.0, 0.0625, func(value: float) -> void:
		_set_end_beat(value)
	)
	_end_spin.tooltip_text = "改这一段结束拍 = 反推速度；后面的段跟着平移。"
	_end_label = Label.new()
	UITheme.style_mono(_end_label, 11, UITheme.MUTED)
	row.add_child(_end_label)

	var tools := HBoxContainer.new()
	tools.add_theme_constant_override("separation", 6)
	page.add_child(tools)
	_picker = OptionButton.new()
	for name in TOOLS:
		_picker.add_item(name)
	_picker.item_selected.connect(func(index: int) -> void:
		tool = TOOL_IDS[clampi(index, 0, TOOL_IDS.size() - 1)]
		_pending.clear()
		_board.draft.clear()
		_board.queue_redraw()
	)
	tools.add_child(_picker)
	for action in [
		["镜像", "mirror"], ["反向", "reverse"], ["贴环", "ring"],
		["闭合", "close"], ["等距", "even"], ["撤销", "undo"], ["清空", "clear"],
	]:
		var button := Button.new()
		button.text = String(action[0])
		button.pressed.connect(func() -> void: _transform(String(action[1])))
		tools.add_child(button)

	_board = Board.new()
	_board.host = self
	page.add_child(_board)
	_board.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 8)
	page.add_child(footer)
	_status = Label.new()
	UITheme.style_mono(_status, 11, UITheme.MUTED)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(_status)
	var cancel := Button.new()
	cancel.text = "取消"
	cancel.pressed.connect(func() -> void: hide())
	footer.add_child(cancel)
	var apply := Button.new()
	apply.text = "写入 Path"
	apply.pressed.connect(_apply)
	footer.add_child(apply)


func _input(event: InputEvent) -> void:
	if not visible or not (event is InputEventKey):
		return
	if event.pressed and event.keycode == KEY_ESCAPE:
		hide()
		get_viewport().set_input_as_handled()


func _spin(row: HBoxContainer, label_text: String, value: float, min_value: float, max_value: float, step: float, on_change: Callable) -> SpinBox:
	var label := Label.new()
	label.text = label_text
	UITheme.style_mono(label, 11, UITheme.MUTED)
	row.add_child(label)
	var spin := SpinBox.new()
	spin.min_value = min_value
	spin.max_value = max_value
	spin.step = step
	spin.value = value
	spin.custom_minimum_size = Vector2(96, 24)
	spin.value_changed.connect(func(new_value: float) -> void: on_change.call(new_value))
	row.add_child(spin)
	return spin


func open_for(source_chart: Chart, note: Note, playhead: float, snap_beat: Callable) -> void:
	chart = source_chart
	target = note
	_snap_beat = snap_beat
	segments.clear()
	selected = -1
	_pending.clear()
	_drawing = false
	tool = "brush"
	one_stroke = false
	start_beat = note.beat if note != null else (
		float(_snap_beat.call(playhead)) if _snap_beat.is_valid() else snappedf(playhead, 0.0625))
	wait_beat = note.wait_beat if note != null else 1.0
	_start_spin.set_value_no_signal(start_beat)
	_wait_spin.set_value_no_signal(wait_beat)
	_speed_spin.set_value_no_signal(PathEdit.DEFAULT_SPEED)
	_stroke_check.set_pressed_no_signal(false)
	_picker.select(0)
	visible = true
	_board.draft.clear()
	_board.queue_redraw()
	_refresh_time()


func snap_point(point: Vector2) -> Vector2:
	if segments.is_empty():
		return point
	var last: Array = segments[segments.size() - 1].get("points", [])
	if not last.is_empty():
		var tail: Vector2 = last[last.size() - 1]
		if point.distance_to(tail) < 0.08:
			return tail
	return point


func on_press(point: Vector2) -> void:
	match tool:
		"brush":
			if select_near(point):
				return
			_drawing = true
			segments.append({"points": [point], "speed": _current_speed()})
			selected = segments.size() - 1
			_board.draft = [point]
		"line", "arc", "wave":
			_pending.append(point)
			if _pending.size() >= 2:
				_add_shape(tool, _pending[0], _pending[1])
				_pending.clear()
			_board.draft = _pending.duplicate()
		"bezier":
			_pending.append(point)
			if _pending.size() >= 3:
				_add_bezier(_pending[0], _pending[1], _pending[2])
				_pending.clear()
			_board.draft = _pending.duplicate()
	_refresh_time()


func on_move(point: Vector2) -> void:
	if not _drawing or segments.is_empty():
		return
	var seg: Dictionary = segments[segments.size() - 1]
	var points: Array = seg["points"]
	if points.is_empty() or (points[points.size() - 1] as Vector2).distance_to(point) > 0.012:
		points.append(point)
		_board.draft = points.duplicate()


func on_release(_point: Vector2) -> void:
	if _drawing:
		_drawing = false
		if segments.size() > 0 and (segments[segments.size() - 1]["points"] as Array).size() < 2:
			segments.remove_at(segments.size() - 1)
			selected = -1
		_board.draft.clear()
		_refresh_time()


func undo_segment() -> void:
	if segments.is_empty():
		return
	segments.remove_at(segments.size() - 1)
	selected = mini(selected, segments.size() - 1)
	_pending.clear()
	_board.draft.clear()
	_board.queue_redraw()
	_refresh_time()


func select_near(point: Vector2) -> bool:
	if not segments.is_empty():
		var tail_points: Array = segments[segments.size() - 1].get("points", [])
		if not tail_points.is_empty() and point.distance_to(tail_points[tail_points.size() - 1]) < 0.08:
			return false
	var best := -1
	var best_distance := 0.06
	for i in segments.size():
		var points: Array = segments[i].get("points", [])
		for j in range(1, points.size()):
			var closest := Geometry2D.get_closest_point_to_segment(point, points[j - 1], points[j])
			var distance := point.distance_to(closest)
			if distance < best_distance:
				best_distance = distance
				best = i
	if best >= 0:
		selected = best
		_speed_spin.set_value_no_signal(float(segments[best].get("speed", PathEdit.DEFAULT_SPEED)))
		_refresh_time()
		return true
	return false


func _current_speed() -> float:
	if selected >= 0 and selected < segments.size():
		return float(segments[selected].get("speed", PathEdit.DEFAULT_SPEED))
	return float(_speed_spin.value)


func _set_speed(value: float) -> void:
	if selected >= 0 and selected < segments.size():
		segments[selected]["speed"] = value
	_refresh_time()


## 改本段结束拍 = 反推速度（等待拍保持不变）。
func _set_end_beat(value: float) -> void:
	var timings := _timings()
	if selected < 0 or selected >= timings.size():
		return
	var t: Dictionary = timings[selected]
	var slide := maxf(PathEdit.MIN_SLIDE, value - float(t["start"]) - float(t["wait"]))
	segments[selected]["speed"] = clampf(float(t["length"]) / slide, PathEdit.MIN_SPEED, PathEdit.MAX_SPEED)
	_refresh_time()


func _add_shape(kind: String, a: Vector2, b: Vector2) -> void:
	var points: Array[Vector2] = []
	match kind:
		"line":
			points = [a, b]
		"arc":
			var middle := (a + b) * 0.5
			var control := middle.normalized() * maxf(0.2, middle.length() + 0.18)
			points = _quadratic(a, control, b, 20)
		"wave":
			var direction := (b - a)
			var normal := Vector2(-direction.y, direction.x).normalized()
			for i in 33:
				var t := float(i) / 32.0
				points.append(a.lerp(b, t) + normal * sin(t * TAU * 3.0) * 0.1)
	segments.append({"points": points, "speed": _current_speed()})
	selected = segments.size() - 1
	_board.queue_redraw()


func _add_bezier(a: Vector2, control: Vector2, b: Vector2) -> void:
	segments.append({"points": _quadratic(a, control, b, 24), "speed": _current_speed()})
	selected = segments.size() - 1
	_board.queue_redraw()


static func _quadratic(a: Vector2, control: Vector2, b: Vector2, steps: int) -> Array[Vector2]:
	var points: Array[Vector2] = []
	for i in steps + 1:
		var t := float(i) / float(steps)
		points.append(a.lerp(control, t).lerp(control.lerp(b, t), t))
	return points


func _transform(what: String) -> void:
	match what:
		"undo":
			undo_segment()
			return
		"clear":
			segments.clear()
			selected = -1
		"mirror":
			for seg in segments:
				for i in (seg["points"] as Array).size():
					var p: Vector2 = seg["points"][i]
					seg["points"][i] = Vector2(-p.x, p.y)
		"reverse":
			segments.reverse()
			for seg in segments:
				(seg["points"] as Array).reverse()
		"ring":
			for seg in segments:
				for i in (seg["points"] as Array).size():
					var p: Vector2 = seg["points"][i]
					if p.length() > 0.0001:
						seg["points"][i] = p.normalized()
		"close":
			if segments.size() > 1:
				var first: Array = segments[0].get("points", [])
				if not first.is_empty():
					(segments[segments.size() - 1]["points"] as Array).append(first[0])
		"even":
			for seg in segments:
				seg["points"] = _resample(seg["points"], 12)
	_pending.clear()
	_board.draft.clear()
	_board.queue_redraw()
	_refresh_time()


static func _resample(points: Array, count: int) -> Array[Vector2]:
	var result: Array[Vector2] = []
	if points.size() < 2:
		for p in points:
			result.append(p)
		return result
	var total := 0.0
	for i in range(1, points.size()):
		total += (points[i] as Vector2).distance_to(points[i - 1])
	if total <= 0.0001:
		return [points[0]]
	var walked := 0.0
	var cursor := 1
	result.append(points[0])
	for step in range(1, count):
		var target := total * float(step) / float(count - 1)
		while cursor < points.size() and walked + (points[cursor] as Vector2).distance_to(points[cursor - 1]) < target:
			walked += (points[cursor] as Vector2).distance_to(points[cursor - 1])
			cursor += 1
		if cursor >= points.size():
			result.append(points[points.size() - 1])
			continue
		var segment := (points[cursor] as Vector2).distance_to(points[cursor - 1])
		var t := 0.0 if segment <= 0.0001 else (target - walked) / segment
		result.append((points[cursor - 1] as Vector2).lerp(points[cursor], clampf(t, 0.0, 1.0)))
	return result


func _timings() -> Array:
	var result: Array = []
	for i in segments.size():
		var points: Array = segments[i].get("points", [])
		var length := PathEdit.trace_length(_to_dict_points(points))
		var speed := clampf(float(segments[i].get("speed", PathEdit.DEFAULT_SPEED)), PathEdit.MIN_SPEED, PathEdit.MAX_SPEED)
		var begin := start_beat if result.is_empty() else float(result[result.size() - 1]["end"])
		var wait := wait_beat if (one_stroke or i == 0) else 0.0
		var end := begin + wait + maxf(PathEdit.MIN_SLIDE, length / speed)
		result.append({"start": begin, "end": end, "length": length, "speed": speed, "wait": wait})
	return result


func _refresh_time() -> void:
	var timings := _timings()
	var total := start_beat
	if not timings.is_empty():
		total = float(timings[timings.size() - 1]["end"])
	_end_label.text = "结束 %s 〡 %d 段" % [("第 %.3f 拍" % total), segments.size()]
	if selected >= 0 and selected < timings.size():
		var t: Dictionary = timings[selected]
		_end_spin.set_value_no_signal(float(t["end"]))
		_status.text = "第 %d 段 ｜ 长度 %.2f R ｜ 起 %s ｜ 止 %s ｜ 速度 %.2f R/拍" % [
			selected + 1, float(t["length"]),
			_format_beat(float(t["start"])), _format_beat(float(t["end"])), float(t["speed"]),
		]
	elif segments.is_empty():
		_end_spin.set_value_no_signal(total)
		_status.text = "画第一段：手绘拖动，或选直线/弧线/贝塞尔/波浪点两下。"
	else:
		_end_spin.set_value_no_signal(total)
		_status.text = "点一条轨迹可以选中它并调整速度。"
	_board.queue_redraw()


func _format_beat(beat: float) -> String:
	if app != null and app.chart != null:
		return app.chart.timing.format_beat(beat)
	return "%.3f" % beat


static func _to_dict_points(points: Array) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for p in points:
		result.append({"x": p.x, "y": p.y, "db": 0.0})
	return result


func _apply() -> void:
	if chart == null or segments.is_empty():
		return
	var timings := _timings()
	app.begin_edit()
	if target != null:
		for part in chart.path_chain(target):
			chart.notes.erase(part)
	var previous: Note = null
	var first_note: Note = null
	for i in segments.size():
		var points: Array = segments[i].get("points", [])
		if points.size() < 2:
			continue
		var timing: Dictionary = timings[i]
		var note := Note.new("path", float(timing["start"]), 0.0, 60.0)
		note.id = chart.next_note_id()
		note.group_id = chart.current_group
		note.wait_beat = float(timing["wait"])
		note.end_beat = float(timing["end"])
		note.tail_angle = fposmod(rad_to_deg(atan2((points[points.size() - 1] as Vector2).y,
			(points[points.size() - 1] as Vector2).x)), 360.0)
		note.tail_width = 45.0
		note.tolerance = 0.24
		note.samples_per_beat = 4.0
		note.path_custom_shape = true
		note.space = "plane"
		note.trace_pts = _trace(points, note.wait_beat, note.duration())
		note.angle = fposmod(rad_to_deg(atan2((points[0] as Vector2).y, (points[0] as Vector2).x)), 360.0)
		if one_stroke:
			note.path_part = 0
		else:
			note.path_part = i
			if previous != null:
				note.path_prev_id = previous.id
				previous.path_next_id = note.id
				note.path_head_local = previous.path_tail_local()
				note.angle = fposmod(rad_to_deg(atan2(note.path_head_local.y, note.path_head_local.x)), 360.0)
			if first_note == null:
				first_note = note
		chart.notes.append(note)
		if first_note == null:
			first_note = note
		previous = note
	chart.reassign_note_ids()
	app.finish_edit()
	if first_note != null:
		app.select_note(first_note.id)
	applied.emit()
	hide()


## db 从 0 走到总时长；等待拍用一颗停在原地的重复点表示。
static func _trace(points: Array, wait: float, duration: float) -> Array[Dictionary]:
	var total := 0.0
	for i in range(1, points.size()):
		total += (points[i] as Vector2).distance_to(points[i - 1])
	var result: Array[Dictionary] = []
	var head: Vector2 = points[0]
	result.append({"x": head.x, "y": head.y, "db": wait})
	var walked := 0.0
	for i in points.size():
		var p: Vector2 = points[i]
		if i > 0:
			walked += p.distance_to(points[i - 1])
		result.append({"x": p.x, "y": p.y, "db": wait + (duration - wait) * (walked / maxf(0.0001, total))})
	return result
