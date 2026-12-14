extends Preview3D

var draw_us: int = 0
var draw_count: int = 0
var total_us: int = 0
var t_paths: int = 0
var t_holds: int = 0
var t_notes: int = 0
var t_hud: int = 0
var t_cursor: int = 0
var t_track: int = 0
var t_fx: int = 0
var t_fx_hits: int = 0
var t_fx_pops: int = 0
var t_fx_pulses: int = 0
var t_other: int = 0
## 每帧一次的分母：各层不是同频重绘，_perf_frames 还会被调试打印清零；
## 这里按引擎帧累计，sections 才是“每帧成本”。
var bench_frames: int = 0
## 分层整段耗时（含 sink 创建/提交）：draw 阶段的剩余成本都在这里。
var layer_us: Dictionary = {}
var t_bars: int = 0


func _process(delta: float) -> void:
	bench_frames += 1
	super._process(delta)


func draw_layer(layer: String, canvas: Control) -> void:
	var s := Time.get_ticks_usec()
	super.draw_layer(layer, canvas)
	layer_us[layer] = int(layer_us.get(layer, 0)) + Time.get_ticks_usec() - s


func _update_bar_multimesh(chart: Chart, beat: float, shape_key: String) -> void:
	var s := Time.get_ticks_usec()
	super._update_bar_multimesh(chart, beat, shape_key)
	t_bars += Time.get_ticks_usec() - s


func draw_overlay(canvas: Control) -> void:
	var started := Time.get_ticks_usec()
	super.draw_overlay(canvas)
	draw_us = Time.get_ticks_usec() - started
	total_us += draw_us
	draw_count += 1


func _draw_paths(canvas: DrawSink, chart: Chart, t: float, pre: float) -> void:
	var s := Time.get_ticks_usec()
	super._draw_paths(canvas, chart, t, pre)
	t_paths += Time.get_ticks_usec() - s


func _draw_holds(canvas: DrawSink, chart: Chart, t: float, pre: float) -> void:
	var s := Time.get_ticks_usec()
	super._draw_holds(canvas, chart, t, pre)
	t_holds += Time.get_ticks_usec() - s


func _draw_notes(canvas: DrawSink, chart: Chart, t: float, pre: float) -> void:
	var s := Time.get_ticks_usec()
	super._draw_notes(canvas, chart, t, pre)
	t_notes += Time.get_ticks_usec() - s


func _draw_hud_live(canvas: Control, chart: Chart, t: float) -> void:
	var s := Time.get_ticks_usec()
	super._draw_hud_live(canvas, chart, t)
	t_hud += Time.get_ticks_usec() - s


func _draw_hud_static(canvas: Control, chart: Chart, t: float) -> void:
	var s := Time.get_ticks_usec()
	super._draw_hud_static(canvas, chart, t)
	t_hud += Time.get_ticks_usec() - s


func _draw_cursor(canvas: Control, chart: Chart, t: float) -> void:
	var s := Time.get_ticks_usec()
	super._draw_cursor(canvas, chart, t)
	t_cursor += Time.get_ticks_usec() - s


func _draw_track_hover(canvas: Control, chart: Chart, t: float) -> void:
	var s := Time.get_ticks_usec()
	super._draw_track_hover(canvas, chart, t)
	t_track += Time.get_ticks_usec() - s


func _draw_track_hits(canvas: Control, beat: float) -> void:
	var s := Time.get_ticks_usec()
	super._draw_track_hits(canvas, beat)
	var used := Time.get_ticks_usec() - s
	t_fx += used
	t_fx_hits += used


func _draw_note_pops(canvas: Control) -> void:
	var s := Time.get_ticks_usec()
	super._draw_note_pops(canvas)
	var used := Time.get_ticks_usec() - s
	t_fx += used
	t_fx_pops += used


func _draw_pulses(canvas: Control) -> void:
	var s := Time.get_ticks_usec()
	super._draw_pulses(canvas)
	var used := Time.get_ticks_usec() - s
	t_fx += used
	t_fx_pulses += used


## 采样开始前清空，避免 warmup 帧稀释每帧成本。
func reset_bench() -> void:
	t_paths = 0
	t_holds = 0
	t_notes = 0
	t_hud = 0
	t_cursor = 0
	t_track = 0
	t_fx = 0
	t_fx_hits = 0
	t_fx_pops = 0
	t_fx_pulses = 0
	t_other = 0
	draw_us = 0
	draw_count = 0
	total_us = 0
	bench_frames = 0
	layer_us.clear()
	t_bars = 0


func summary() -> String:
	var f := float(maxi(1, bench_frames)) * 1000.0
	var parts := PackedStringArray()
	var keys: Array = layer_us.keys()
	keys.sort()
	for key in keys:
		parts.append("%s=%.2f" % [key, float(layer_us[key]) / f])
	return "paths=%.2f holds=%.2f notes=%.2f fx=%.2f hits=%.2f pops=%.2f pulses=%.2f hud=%.2f cursor=%.2f track=%.2f bars=%.2f [%s]" % [
		float(t_paths) / f, float(t_holds) / f, float(t_notes) / f, float(t_fx) / f,
		float(t_fx_hits) / f, float(t_fx_pops) / f, float(t_fx_pulses) / f,
		float(t_hud) / f, float(t_cursor) / f, float(t_track) / f, float(t_bars) / f,
		" ".join(parts),
	]
