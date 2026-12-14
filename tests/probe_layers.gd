extends Control

## 编辑器画布分层计时探针（不进 CI，手动跑）：把 _draw_grid / _draw_notes 分开计。
## godot --path . res://tests/probe_layers.tscn -- --mode=canvas --frames=40 --warmup=15

const PerfChart = preload("res://tests/perf_chart.gd")
const PerfChart2 = preload("res://tests/perf_chart.gd")
const OUT_DIR := "/tmp/opencode/ringfix"


## 只画和计时网格与音符层，其余层跳过（其它层不影响这两层的成本）。
class TimedCanvas:
	extends ChartCanvas
	var grid_us: Array[float] = []
	var notes_us: Array[float] = []

	var sub_us: Array[float] = []
	var vert_us: Array[float] = []

	func _draw() -> void:
		var plot := _plot_rect()
		draw_rect(Rect2(Vector2.ZERO, size), Color("#0E1015"))
		draw_rect(plot, Color("#11141B"))
		var t0 := Time.get_ticks_usec()
		_draw_grid(plot)
		var t1 := Time.get_ticks_usec()
		_draw_notes(plot)
		var t2 := Time.get_ticks_usec()
		grid_us.append(float(t1 - t0) / 1000.0)
		notes_us.append(float(t2 - t1) / 1000.0)
		var t3 := Time.get_ticks_usec()
		_draw_beat_subdivisions(plot, false)
		var t4 := Time.get_ticks_usec()
		_draw_vertical_lines(plot)
		var t5 := Time.get_ticks_usec()
		sub_us.append(float(t4 - t3) / 1000.0)
		vert_us.append(float(t5 - t4) / 1000.0)


## 环时间轴的分层计时：直接调 _draw_content / _draw_drag_lane，不走窗口。
class LaneProbe:
	extends Control
	var timeline = null
	var with_drag_lane := false
	var content_us: Array[float] = []
	var drag_us: Array[float] = []
	var shape_us: Array[float] = []
	var camera_us: Array[float] = []

	func _draw() -> void:
		var t0 := Time.get_ticks_usec()
		timeline._draw_content(self)
		var t1 := Time.get_ticks_usec()
		content_us.append(float(t1 - t0) / 1000.0)
		if with_drag_lane:
			var t2 := Time.get_ticks_usec()
			timeline._draw_drag_lane(self)
			drag_us.append(float(Time.get_ticks_usec() - t2) / 1000.0)
		var chart: Chart = timeline.workspace.chart()
		if chart != null:
			var bpb := maxf(1.0, chart.timing.bar_length_at(timeline.workspace.window_start()))
			var end: float = timeline.workspace.content_end_beat()
			var t3 := Time.get_ticks_usec()
			timeline._draw_lane(self, RingTimeline.LANE_SHAPE,
				timeline._lane_items(RingTimeline.LANE_SHAPE), chart, bpb, end)
			var t4 := Time.get_ticks_usec()
			timeline._draw_lane(self, RingTimeline.LANE_CAMERA,
				timeline._lane_items(RingTimeline.LANE_CAMERA), chart, bpb, end)
			var t5 := Time.get_ticks_usec()
			shape_us.append(float(t4 - t3) / 1000.0)
			camera_us.append(float(t5 - t4) / 1000.0)


## 帧内工作打点：在本帧所有普通节点之后取时间戳。
class PhaseMeter:
	extends Node
	var stamp_us := 0

	func _ready() -> void:
		process_priority = 4096

	func _process(_delta: float) -> void:
		stamp_us = Time.get_ticks_usec()


## 量一下「逐条 draw_*」本身值多少钱：时间轴一条轨 200 关键帧 ≈ 1400 个矩形 +
## 200 条 15 点折线。用来判断 1.58ms 到底花在跨语言调用还是别处。
class DrawCostProbe:
	extends Control
	var rows: Array[float] = []
	var poly_rows: Array[float] = []

	func _draw() -> void:
		var color := Color(0.5, 0.8, 1.0, 0.4)
		var rects: Array[Rect2] = []
		for i in 1400:
			rects.append(Rect2(Vector2(float(i % 200) * 6.0, float(i / 200) * 8.0), Vector2(6.0, 4.0)))
		var t0 := Time.get_ticks_usec()
		for rect in rects:
			draw_rect(rect, color)
		var t1 := Time.get_ticks_usec()
		var curve := PackedVector2Array()
		for i in 15:
			curve.append(Vector2(float(i) * 2.0, float(i) * 0.5))
		for i in 200:
			draw_polyline(curve, color, 1.2, true)
		var t2 := Time.get_ticks_usec()
		rows.append(float(t1 - t0) / 1000.0)
		poly_rows.append(float(t2 - t1) / 1000.0)



var _mode := "canvas"
var _frames := 40
var _warmup := 15
var _px_per_beat := 0.0
var _prefix := "before"


func _ready() -> void:
	_parse_args()
	match _mode:
		"canvas":
			await _measure_canvas()
		"ring":
			await _measure_ring()
		"editor_load":
			await _measure_editor_load()
		"pixels":
			await _capture_pixels()
		"drawcost":
			await _measure_draw_cost()
		"profile":
			await _measure_profile()
		"inspector":
			await _measure_inspector()
		"ringdrag":
			await _measure_ringdrag()
	print("PROBE_DONE mode=%s" % _mode)
	get_tree().quit()


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		var text := String(arg)
		if text.begins_with("--mode="):
			_mode = text.split("=", true, 1)[1]
		elif text.begins_with("--frames="):
			_frames = int(text.split("=", true, 1)[1])
		elif text.begins_with("--warmup="):
			_warmup = int(text.split("=", true, 1)[1])
		elif text.begins_with("--px-per-beat="):
			_px_per_beat = float(text.split("=", true, 1)[1])
		elif text.begins_with("--prefix="):
			_prefix = text.split("=", true, 1)[1]


func _chart() -> Chart:
	return PerfChart.make(10000, 200)


func _frames_await(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _p50(values: Array[float]) -> float:
	var sorted_values := values.duplicate()
	sorted_values.sort()
	if sorted_values.is_empty():
		return 0.0
	return sorted_values[sorted_values.size() / 2]


func _measure_canvas() -> void:
	var app := get_node_or_null("/root/App")
	app.chart = _chart()
	app.chart_path = ""
	var canvas := TimedCanvas.new()
	canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(canvas)
	canvas.scroll_beat = 400.0
	await _frames_await(10)
	print("PROBE plot_size=%s" % str(canvas._plot_rect().size))
	await _measure_case(canvas, "normal", 28.0, false)
	await _measure_case(canvas, "wide", 2.0, false)
	await _measure_case(canvas, "drag", 28.0, true)
	canvas.queue_free()
	await _frames_await(2)


func _measure_case(canvas: TimedCanvas, tag: String, ppb: float, drag: bool) -> void:
	canvas.px_per_beat = ppb
	canvas._drag_mode = "note" if drag else ""
	canvas._drag_notes.clear()
	var dragged: Note = null
	if drag:
		# 拖一颗在视野里的音符：每帧改拍，模拟拖动。
		dragged = canvas._app.chart.notes[2010]
		canvas._drag_notes.append({
			"note": dragged, "beat": dragged.beat, "angle": dragged.angle,
			"end": dragged.end_beat, "tail": dragged.tail_angle, "center": dragged.center_u,
		})
	canvas._sorted_dirty = true
	await _frames_await(_warmup)
	canvas.grid_us.clear()
	canvas.notes_us.clear()
	for i in _frames:
		if dragged != null:
			dragged.beat = 400.0 + fmod(float(i), 16.0) * 0.5
		canvas.queue_redraw()
		await get_tree().process_frame
	print("PROBE canvas_%s.effective_px=%.2f dense_pts=%d sub_ms=%.3f vert_ms=%.3f divisions=%d" % [
		tag, canvas._effective_px_per_beat(), canvas._dense_pts.size(),
		_p50(canvas.sub_us), _p50(canvas.vert_us), int(canvas._app.beat_subdivisions)])
	print("PROBE canvas_%s.notes_p50_ms=%.2f grid_p50_ms=%.2f notes_max_ms=%.2f frames=%d px_per_beat=%.2f" % [
		tag, _p50(canvas.notes_us), _p50(canvas.grid_us),
		canvas.notes_us.max() if not canvas.notes_us.is_empty() else 0.0,
		canvas.notes_us.size(), ppb])


func _measure_ring() -> void:
	var app := get_node_or_null("/root/App")
	app.chart = _chart()
	app.chart_path = ""
	var workspace: RingWorkspace = load("res://charter/ring_workspace.gd").new()
	add_child(workspace)
	workspace.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _frames_await(4)
	workspace.open_workspace()
	workspace.seek(0.0)
	await _frames_await(6)
	var probe := LaneProbe.new()
	probe.timeline = workspace._timeline
	add_child(probe)
	probe.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	print("PROBE timeline_size=%s keys=%d" % [str(workspace._timeline.size), workspace.chart().shape_keys.size()])
	# 先把拖动轨量了：open_workspace 后是「适配关键帧」的缩放，和 harness 的 key_drag 一致。
	var key: Dictionary = workspace.chart().shape_keys[0]
	workspace._timeline._select_only("shape", int(key.get("id", 0)))
	workspace.begin_key_drag(key)
	workspace.drag_to(2.0)
	probe.with_drag_lane = true
	await _frames_await(4)
	probe.drag_us.clear()
	for i in _frames:
		workspace.drag_to(2.0 + float(i) * 0.25)
		probe.queue_redraw()
		await get_tree().process_frame
	print("PROBE ring_key_drag.drag_p50_ms=%.2f lanes=%s view_beats=%.1f" % [
		_p50(probe.drag_us), str(workspace._timeline._drag_lanes), workspace.view_beats()])
	workspace.end_drag()
	probe.with_drag_lane = false
	await _measure_ring_case(probe, workspace, "zoom_all", 0.0)
	await _measure_ring_case(probe, workspace, "zoom_mid", 0.05)
	await _measure_ring_case(probe, workspace, "zoom_near", 0.01)
	probe.queue_free()
	workspace.queue_free()
	await _frames_await(2)


func _measure_ring_case(probe: LaneProbe, workspace: RingWorkspace, tag: String, zoom_factor: float) -> void:
	workspace.fit_all_timeline()
	if zoom_factor > 0.0:
		workspace.zoom_view_at(0.0, zoom_factor)
	workspace.seek(0.0)
	await _frames_await(4)
	probe.content_us.clear()
	probe.shape_us.clear()
	probe.camera_us.clear()
	for i in _frames:
		probe.queue_redraw()
		await get_tree().process_frame
	print("PROBE ring_%s.content_p50_ms=%.2f max_ms=%.2f shape_p50_ms=%.2f camera_p50_ms=%.2f view_beats=%.1f" % [
		tag, _p50(probe.content_us), probe.content_us.max() if not probe.content_us.is_empty() else 0.0,
		_p50(probe.shape_us), _p50(probe.camera_us), workspace.view_beats()])


## 载入一张 10k 谱后逐帧的帧内工作量：看自动保存/校验的拷贝尾巴。
class ProfileProbe:
	extends Control
	var timeline = null
	var workspace = null
	var done := false

	func _draw() -> void:
		if done:
			return
		done = true
		var chart: Chart = workspace.chart()
		var keys: Array = timeline._lane_items(RingTimeline.LANE_SHAPE)
		var count := keys.size()
		var beats: Array[float] = []
		for item in keys:
			beats.append(float(item.get("beat", 0.0)))
		var end: float = workspace.content_end_beat()
		var bpb: float = maxf(1.0, chart.timing.bar_length_at(0.0))
		var font := UITheme.FONT_REGULAR
		var rect := Rect2(Vector2(200, 100), Vector2(60, 30))
		var t0 := Time.get_ticks_usec()
		for i in count:
			timeline._is_selected(RingTimeline.LANE_SHAPE, keys[i])
		var t1 := Time.get_ticks_usec()
		for i in count:
			timeline._is_segment(RingTimeline.LANE_SHAPE, keys[i])
		var t2 := Time.get_ticks_usec()
		for i in count:
			chart.timing.bar_length_at(float(keys[i].get("beat", 0.0)))
		var t3 := Time.get_ticks_usec()
		for i in count:
			RingWorkspace.span_end(beats, i, end, bpb)
		var t4 := Time.get_ticks_usec()
		for i in count:
			timeline._lane_morph(RingTimeline.LANE_SHAPE, keys[(i + 1) % count], bpb)
		var t5 := Time.get_ticks_usec()
		for i in count:
			timeline._easing_points(rect, "in-out", [])
		var t6 := Time.get_ticks_usec()
		for i in count:
			timeline._x_for(float(keys[i].get("beat", 0.0)))
		var t7 := Time.get_ticks_usec()
		for i in count:
			timeline._draw_segment_content(self, RingTimeline.LANE_SHAPE, keys[i], rect, chart,
				float(keys[i].get("beat", 0.0)), 100.0, 60.0, 30.0, Color.WHITE, false, false,
				false, true, {})
		var t8 := Time.get_ticks_usec()
		for i in count:
			var r := Rect2(Vector2(float(i) * 5.0, 100.0), Vector2(4.0, 30.0))
			draw_rect(r, Color.WHITE)
		var t9 := Time.get_ticks_usec()
		timeline._lane_reset()
		for i in count:
			timeline._lane_marks.append([rect, Color.WHITE, true, -1.0])
		var t9b := Time.get_ticks_usec()
		timeline._lane_flush(self, Color.WHITE)
		var t9c := Time.get_ticks_usec()
		timeline._lane_reset()
		for i in count:
			timeline._lane_marks.append([rect, Color.WHITE, false, 1.0])
		timeline._lane_flush(self, Color.WHITE)
		var t9d := Time.get_ticks_usec()
		timeline._lane_reset()
		for i in count * 3:
			timeline._lane_labels.append([font, Vector2(300.0, 120.0), "保持到结尾 4 拍",
				HORIZONTAL_ALIGNMENT_LEFT, 40.0, 10, Color.WHITE])
		timeline._lane_flush(self, Color.WHITE)
		var t9e := Time.get_ticks_usec()
		timeline._lane_reset()
		for i in count:
			timeline._collect_key_marker(RingTimeline.LANE_SHAPE, keys[i], 300.0 + float(i),
				100.0, Color.WHITE, false, true)
		var t9f := Time.get_ticks_usec()
		timeline._lane_flush(self, Color.WHITE)
		var t9g := Time.get_ticks_usec()
		# 拖动关键帧会让 ring 版本号变，排序缓存每帧重建：量一下这次全量排序。
		var items_us := 0
		for i in 20:
			chart.ring_version += 1
			var s0 := Time.get_ticks_usec()
			timeline._lane_items(RingTimeline.LANE_SHAPE)
			items_us += Time.get_ticks_usec() - s0
		print("PROBE profile.lane_items_resort_ms=%.3f" % (float(items_us) / 20000.0))
		var t10 := t9g
		var t11 := t9g
		var names := ["selected", "segment", "bar_length", "span_end", "morph",
			"easing_points", "x_for", "segment_content", "draw_rect", "marks_append",
			"fill_200", "hollow_200", "labels_600", "collect_marker", "flush_marker",
			"lane_quad", "draw_string_x2"]
		var stamps := [t1, t2, t3, t4, t5, t6, t7, t8, t9, t9b, t9c, t9d, t9e, t9f, t9g, t10, t11]
		var text := ""
		for i in names.size():
			text += "%s=%.3f " % [names[i],
				float(stamps[i] - (t0 if i == 0 else stamps[i - 1])) / 1000.0]
		print("PROBE profile.per_%d_ms %s" % [count, text])


func _measure_profile() -> void:
	var app := get_node_or_null("/root/App")
	app.chart = _chart()
	app.chart_path = ""
	var workspace: RingWorkspace = load("res://charter/ring_workspace.gd").new()
	add_child(workspace)
	workspace.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _frames_await(4)
	workspace.open_workspace()
	workspace.seek(0.0)
	workspace.fit_all_timeline()
	await _frames_await(4)
	var probe := ProfileProbe.new()
	probe.timeline = workspace._timeline
	probe.workspace = workspace
	probe.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(probe)
	await _frames_await(3)
	probe.queue_free()
	workspace.queue_free()
	await _frames_await(2)


func _measure_inspector() -> void:
	var app := get_node_or_null("/root/App")
	app.chart = _chart()
	app.chart_path = ""
	var theme := UITheme.build()
	var inspector := Inspector.new()
	inspector.theme = theme
	var t0 := Time.get_ticks_usec()
	add_child(inspector)
	var t1 := Time.get_ticks_usec()
	print("PROBE inspector.startup_ms=%.2f" % (float(t1 - t0) / 1000.0))
	var host := VBoxContainer.new()
	var dummy := Note.new("tap", 0.0, 0.0, 60.0)
	dummy.id = -1
	var t2 := Time.get_ticks_usec()
	inspector._build_note_page_for(host, dummy)
	var t3 := Time.get_ticks_usec()
	print("PROBE inspector.rebuild_page_cold2_ms=%.2f" % (float(t3 - t2) / 1000.0))
	host.queue_free()
	var t4 := Time.get_ticks_usec()
	inspector._build_note_page_for(host, dummy)
	var t5 := Time.get_ticks_usec()
	print("PROBE inspector.rebuild_page3_ms=%.2f" % (float(t5 - t4) / 1000.0))
	inspector.queue_free()
	await _frames_await(2)
	var second := Inspector.new()
	second.theme = theme
	var t6 := Time.get_ticks_usec()
	add_child(second)
	var t7 := Time.get_ticks_usec()
	print("PROBE inspector.second_startup_ms=%.2f" % (float(t7 - t6) / 1000.0))
	second.queue_free()
	await _frames_await(2)


func _measure_ringdrag() -> void:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shapes["S0"] = BoundaryShape.ellipse("S0", 300.0, 300.0, 48)
	chart.shape_keys = [
		{"beat": 0.0, "shape_id": "S0", "easing": "linear", "id": 1},
		{"beat": 4.0, "shape_id": "S0", "easing": "linear", "id": 2},
	]
	chart.view_states = [ViewState.new(0.0), ViewState.new(2.0)]
	chart.view_states[0].id = 3
	chart.view_states[1].id = 4
	app.chart = chart
	app.playhead_beat = 0.0
	var workspace := RingWorkspace.new()
	workspace._app = app
	workspace._view_start = 0.0
	workspace._view_beats = 16.0
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	timeline.size = Vector2(1600, 300)
	timeline._marquee_start = Vector2(190, 60)
	timeline._marquee_current = Vector2(330, 190)
	timeline._marquee_add = false
	timeline._marquee_active = true
	timeline._update_marquee_selection()
	print("PROBE ringdrag.selected=%d x0=%.1f x2=%.1f beat0=%.3f beat2=%.3f scale=%.3f origin=%.3f stale=%s" % [
		timeline.selection_count(), timeline._x_for(0.0), timeline._x_for(2.0),
		timeline._beat_at(timeline._x_for(0.0)), timeline._beat_at(timeline._x_for(2.0)),
		timeline._x_scale, timeline._x_origin, str(timeline._x_stale)])
	var anywhere := Vector2(timeline._x_for(0.0), 100)
	timeline._begin_key_drag(anywhere)
	print("PROBE ringdrag.drag_start=%.3f bases=%d" % [timeline._drag_start_beat, timeline._drag_bases.size()])
	timeline._drag_keys(Vector2(timeline._x_for(2.0), 100))
	print("PROBE ringdrag.after_drag keys=%s views=%s" % [str(chart.shape_keys), str(chart.view_states.map(func(v): return v.beat))])
	timeline._release(Vector2(timeline._x_for(2.0), 100))
	print("PROBE ringdrag.after_release keys=%s" % str(chart.shape_keys))
	timeline.free()
	workspace.free()
	app.free()
	await _frames_await(2)


func _measure_draw_cost() -> void:
	var probe := DrawCostProbe.new()
	probe.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(probe)
	await _frames_await(_warmup)
	probe.rows.clear()
	probe.poly_rows.clear()
	for i in _frames:
		probe.queue_redraw()
		await get_tree().process_frame
	var chart := PerfChart2.make(10000, 200)
	var bl_us := 0
	for i in 20:
		var s0 := Time.get_ticks_usec()
		chart.timing.beat_lines(400.0, 472.0)
		bl_us += Time.get_ticks_usec() - s0
	print("PROBE drawcost.beat_lines_72_ms=%.3f" % (float(bl_us) / 20000.0))
	print("PROBE drawcost.rects_1400_p50_ms=%.3f polylines_200_p50_ms=%.3f" % [
		_p50(probe.rows), _p50(probe.poly_rows)])
	probe.queue_free()
	await _frames_await(2)


func _measure_editor_load() -> void:
	var app := get_node_or_null("/root/App")
	app.chart = _chart()
	app.chart_path = ""
	var meter := PhaseMeter.new()
	add_child(meter)
	var main: Control = load("res://charter/main.tscn").instantiate()
	add_child(main)
	await _frames_await(6)
	# 触发校验 + 自动保存：这条路径会生成 1 万音符的快照（主线程分片拷贝）。
	app.dirty = true
	app.autosave()
	app._emit_validation()
	var prev := Time.get_ticks_usec()
	var rows: Array[float] = []
	var copy_frames: Array[float] = []
	for i in 200:
		await get_tree().process_frame
		rows.append(float(meter.stamp_us - prev) / 1000.0)
		prev = Time.get_ticks_usec()
		if app._chart_copying or app._chart_worker != null:
			copy_frames.append(rows[rows.size() - 1])
	var head: Array[float] = []
	for i in range(0, 60):
		head.append(rows[i])
	var tail: Array[float] = []
	for i in range(140, 200):
		tail.append(rows[i])
	var chart_copy := PerfChart.make(10000, 200)
	var d0 := Time.get_ticks_usec()
	var raw: Dictionary = inst_to_dict(chart_copy)
	print("PROBE editor_load.inst_to_dict_ms=%.1f fields=%d" % [
		float(Time.get_ticks_usec() - d0) / 1000.0, raw.size()])
	d0 = Time.get_ticks_usec()
	chart_copy.notes = []
	var raw2: Dictionary = inst_to_dict(chart_copy)
	var d1 := Time.get_ticks_usec()
	print("PROBE editor_load.inst_to_dict_without_notes_ms=%.1f" % (float(d1 - d0) / 1000.0))
	chart_copy.notes = raw["notes"]
	app.chart = chart_copy
	var copy_start := Time.get_ticks_usec()
	var copy: Chart = await app._copy_chart_for_worker(chart_copy, chart_copy.version)
	var copy_ms := float(Time.get_ticks_usec() - copy_start) / 1000.0
	print("PROBE editor_load.copy_total_ms=%.1f notes=%d slices_at_1800=%.0f slices_at_600=%.0f" % [
		copy_ms, copy.notes.size() if copy != null else -1,
		ceil(copy_ms / 1.8), ceil(copy_ms / 0.6)])
	print("PROBE editor_load.copy_window_frames=%d max_ms=%.2f p50_ms=%.2f" % [
		copy_frames.size(), copy_frames.max() if not copy_frames.is_empty() else 0.0,
		_p50(copy_frames)])
	var floor_ms := _p50(tail)
	var excess := 0.0
	var above := 0
	for i in 60:
		if rows[i] - floor_ms > 0.4:
			above += 1
			excess += rows[i] - floor_ms
	print("PROBE editor_load.head_p50_ms=%.2f head_max_ms=%.2f tail_p50_ms=%.2f above_floor_frames=%d excess_ms=%.2f" % [
		_p50(head), head.max(), floor_ms, above, excess])
	var line := ""
	for i in 200:
		line += "%.2f " % rows[i]
	print("PROBE editor_load.trace %s" % line)
	main.queue_free()
	await _frames_await(2)


# ------------------------------------------------------------------ 像素

func _capture_pixels() -> void:
	var app := get_node_or_null("/root/App")
	app.chart = _chart()
	app.chart_path = ""
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1600, 900)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.transparent_bg = false
	add_child(viewport)
	await _frames_await(2)
	await _canvas_pixels(viewport)
	await _ring_pixels(viewport)
	viewport.queue_free()


func _canvas_pixels(viewport: SubViewport) -> void:
	var canvas: ChartCanvas = load("res://tests/bench_canvas.gd").new()
	viewport.add_child(canvas)
	canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	canvas.scroll_beat = 400.0
	canvas.px_per_beat = 28.0
	await _snapshot(viewport, "canvas_normal", canvas)
	canvas.px_per_beat = 2.0
	await _snapshot(viewport, "canvas_wide", canvas)
	canvas.px_per_beat = 28.0
	var dragged: Note = canvas._app.chart.notes[2010]
	dragged.beat = 401.5
	canvas._drag_mode = "note"
	canvas._drag_notes = [{
		"note": dragged, "beat": dragged.beat, "angle": dragged.angle,
		"end": dragged.end_beat, "tail": dragged.tail_angle, "center": dragged.center_u,
	}]
	await _snapshot(viewport, "canvas_drag", canvas)
	canvas.queue_free()
	await _frames_await(2)


func _ring_pixels(viewport: SubViewport) -> void:
	var workspace: RingWorkspace = load("res://charter/ring_workspace.gd").new()
	viewport.add_child(workspace)
	workspace.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _frames_await(4)
	workspace.open_workspace()
	workspace.seek(0.0)
	workspace.fit_all_timeline()
	await _snapshot(viewport, "ring_zoom_all")
	# 放大到 ~40 拍可见：关键帧带够宽，缓动曲线真的会被画出来。
	workspace.zoom_view_at(0.0, 0.05)
	workspace.seek(2.0)
	await _snapshot(viewport, "ring_zoom_mid")
	var key: Dictionary = workspace.chart().shape_keys[0]
	workspace._timeline._select_only("shape", int(key.get("id", 0)))
	workspace.begin_key_drag(key)
	workspace.drag_to(2.0)
	await _snapshot(viewport, "ring_key_drag")
	workspace.end_drag()
	workspace.queue_free()
	await _frames_await(2)


func _snapshot(viewport: SubViewport, tag: String, redraw: CanvasItem = null) -> void:
	await _frames_await(2)
	if redraw != null:
		redraw.queue_redraw()
	await _frames_await(2)
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	var path := "%s/%s_%s.png" % [OUT_DIR, _prefix, tag]
	image.save_png(path)
	# FNV-1a：不用文件也能先比一次，确认两次跑的是同一帧内容。
	var hash := 2166136261
	for byte in image.get_data():
		hash = ((hash ^ byte) * 16777619) & 0xFFFFFFFF
	print("PROBE_PIXELS %s %dx%d hash=%08x path=%s" % [
		tag, image.get_width(), image.get_height(), hash, path])
