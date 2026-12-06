extends Control

## 性能基线：一条命令打出编辑器 / 环编辑器 / 游玩的帧时间与结构指标。
##
## 参数必须放在独立的 `--` 之后（Godot 会吃掉之前的参数）：
##   godot --headless --path . res://tests/perf_harness.tscn -- \
##       --scenario=all --notes=10000 --keys=200 --frames=120 --warmup=30
##
## 可选：
##   --chart=res://charts/demo.json   用真实谱面代替合成压力谱（编辑器场景）
##   --baseline=res://tests/perf_baseline.json   回退判定，超容差退出码 1
##   --budget-ms=16.7                 交互场景 frame_p95 的绝对预算
##   --probe-clock                    按固定毫秒推进时间，而不是每帧固定 1/60 拍
##   --probe-step-ms=16.7             --probe-clock 的步长（默认 1000/60）
##
## 输出稳定、可 grep：`PERF <scenario>.<metric>=<number>`，末尾 `PERF_TOTAL ok=`。
## 每个场景额外输出 pipeline_compilations / vram_mb / tex_mb 的增量（warmup 前 → 采样后）。
## headless 下没有光栅化，测的是「我们要改的那部分 CPU」；draw call 计数需要
## 有渲染器（xvfb / 真机），此时额外打印 draw_calls_2d。

const PerfChart = preload("res://tests/perf_chart.gd")


## 在 _draw 里把 5 个 storyboard 图层各画一遍并计时（draw_* 只能在 _draw 内调）。
class StoryboardProbe:
	extends Control
	var preview: Preview3D
	var total_us := 0
	var draws := 0

	func _draw() -> void:
		var started := Time.get_ticks_usec()
		preview.draw_storyboard_background(self)
		preview.draw_storyboard_additive_background(self)
		preview.draw_storyboard_front(self)
		preview.draw_storyboard_overlay(self)
		preview.draw_storyboard_additive_front(self)
		total_us += Time.get_ticks_usec() - started
		draws += 1

var _notes := 10000
var _keys := 200
var _sample_frames := 120
var _warmup := 30
var _chart_path := ""
var _baseline_path := ""
var _budget_ms := 0.0
## 探针时钟：关闭时时间仍按每帧 1/60 拍推进（旧行为）。
var _probe_clock := false
var _probe_step_ms := 1000.0 / 60.0
## --preset=high|mid|low|ultra 和重复的 --set=key=value，用来模拟用户画质选择。
var _preset := ""
var _overrides: Dictionary = {}
var _main: Control = null
var _failures: Array[String] = []
var _metrics: Dictionary = {}
## headless 主循环本身有个固定地板（与场景无关），扣掉它才是我们代码的开销。
var _floor_ms := 0.0
## 本机算力标定：同一份固定工作量的耗时，用来把基线和当前机器对齐。
var _calibration_ms := 0.0


func _ready() -> void:
	_parse_args()
	Engine.max_fps = 0
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	await _measure_floor()
	_measure_calibration()
	_print_meta()
	for scenario in _scenario_list():
		await _run(scenario)
	if not _baseline_path.is_empty():
		_compare_baseline()
	var failed := _failures.size()
	for failure in _failures:
		print("PERF_FAIL %s" % failure)
	print("PERF_TOTAL ok=%d scenarios=%d failed=%d" % [1 if failed == 0 else 0, _scenario_list().size(), failed])
	get_tree().quit(1 if failed > 0 else 0)


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		var text := String(arg)
		if not text.begins_with("--"):
			continue
		var pair := text.substr(2).split("=", true, 1)
		var key := pair[0]
		var value := pair[1] if pair.size() > 1 else ""
		match key:
			"notes":
				_notes = int(value)
			"keys":
				_keys = int(value)
			"frames":
				_sample_frames = int(value)
			"warmup":
				_warmup = int(value)
			"chart":
				_chart_path = value
			"baseline":
				_baseline_path = value
			"budget-ms":
				_budget_ms = float(value)
			"probe-clock":
				_probe_clock = true
			"probe-step-ms":
				_probe_step_ms = float(value)
			"preset":
				_preset = value
			"set":
				var kv := value.split("=", true, 1)
				if kv.size() == 2:
					_overrides[kv[0]] = kv[1]


func _scenario_list() -> Array[String]:
	var requested := "all"
	for arg in OS.get_cmdline_user_args():
		var text := String(arg)
		if text.begins_with("--scenario="):
			requested = text.split("=", true, 1)[1]
	if requested == "all":
		return ["editor_idle", "ring_idle", "ring_scrub", "ring_playback", "ring_all_zoom", "ring_key_drag", "playtest", "playtest_swipe", "playtest_fx"]
	var result: Array[String] = []
	for name in requested.split(",", false):
		result.append(name)
	return result


func _print_meta() -> void:
	print("PERF_META preset=%s overrides=%s" % [_preset, JSON.stringify(_overrides)])
	print("PERF_META godot=%s renderer=%s display=%s max_fps=%d floor_ms=%.2f calibration_ms=%.2f chart=%s notes=%d keys=%d probe_clock=%s probe_step_ms=%.3f" % [
		Engine.get_version_info()["string"], RenderingServer.get_video_adapter_name(),
		DisplayServer.get_name(), Engine.max_fps, _floor_ms, _calibration_ms,
		_chart_path if not _chart_path.is_empty() else "synthetic",
		_notes, _keys, "fixed" if _probe_clock else "off", _probe_step_ms])


## 固定工作量的耗时（2000 音符谱面序列化）：用来校正不同机器的算力差异，
## 否则在慢 runner 上基线永远超，门禁就成了摆设。
func _measure_calibration() -> void:
	var probe := PerfChart.make(2000, 20)
	var samples: Array[float] = []
	for i in 3:
		var started := Time.get_ticks_usec()
		var size := JSON.stringify(ChartIO.chart_to_dict(probe)).length()
		samples.append(float(Time.get_ticks_usec() - started) / 1000.0 + float(size) * 0.0)
	samples.sort()
	_calibration_ms = samples[1]


## 空场景的帧间隔 = 引擎/平台地板，各场景扣掉它。
func _measure_floor() -> void:
	Engine.max_fps = 0
	var probe := Control.new()
	add_child(probe)
	await _frames(6)
	var times: Array[float] = []
	var prev := Time.get_ticks_usec()
	for i in 20:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		times.append(float(now - prev) / 1000.0)
		prev = now
	times.sort()
	_floor_ms = times[times.size() / 2]
	probe.queue_free()
	await _frames(2)


func _run(scenario: String) -> void:
	# 计数器跨场景累加，所以每个场景量的是自己的增量（warmup 也在内）。
	var before := _render_counters()
	match scenario:
		"editor_idle":
			await _with_editor(func() -> String: return "editor_idle")
		"ring_idle":
			await _with_ring("idle")
		"ring_scrub":
			await _with_ring("scrub")
		"ring_playback":
			await _with_ring("playback")
		"ring_all_zoom":
			await _with_ring("all_zoom")
		"ring_key_drag":
			await _with_ring("key_drag")
		"playtest":
			await _with_playtest()
		"playtest_swipe":
			await _with_playtest_swipe()
		"playtest_fx":
			await _with_playtest_fx()
		_:
			print("PERF_SKIP unknown scenario %s" % scenario)
	_print_render_delta(scenario, before)


## 渲染侧只读计数：5 类管线编译 + 显存/纹理内存。
## headless 没有光栅化，全部返回 0，但照常输出，解析端不必区分。
func _render_counters() -> Dictionary:
	return {
		"canvas": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS),
		"mesh": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH),
		"surface": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE),
		"draw": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW),
		"specialization": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION),
		"vram": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED),
		"tex": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED),
	}


func _print_render_delta(scenario: String, before: Dictionary) -> void:
	var after := _render_counters()
	var parts: Array[String] = []
	for key in ["canvas", "mesh", "surface", "draw", "specialization"]:
		parts.append(str(int(after[key]) - int(before[key])))
	print("PERF %s.pipeline_compilations=%s" % [scenario, ",".join(parts)])
	print("PERF %s.vram_mb=%.2f" % [scenario, float(int(after["vram"]) - int(before["vram"])) / 1048576.0])
	print("PERF %s.tex_mb=%.2f" % [scenario, float(int(after["tex"]) - int(before["tex"])) / 1048576.0])


## 第 count 帧应处的拍偏移。默认沿用每帧 1/60 拍；--probe-clock 时按固定
## 毫秒步长换算，使同一组 --notes/--keys/--frames 逐帧可复现。
func _beat_offset(count: int, chart: Chart) -> float:
	if not _probe_clock:
		return float(count) / 60.0
	var bpm := chart.timing.bpm_at(400.0)
	if bpm <= 0.0:
		bpm = 120.0
	return float(count) * _probe_step_ms / 1000.0 * bpm / 60.0


func _chart() -> Chart:
	if not _chart_path.is_empty() and FileAccess.file_exists(_chart_path):
		var loaded := ChartIO.load_chart(_chart_path)
		if loaded != null:
			return loaded
	return PerfChart.make(_notes, _keys)


## 编辑器整树：建一次，跑 idle 与（可选的）拖动。
func _with_editor(scrub: Callable) -> void:
	var app := get_node_or_null("/root/App")
	var chart := _chart()
	app.chart = chart
	app.chart_path = ""
	_main = load("res://charter/main.tscn").instantiate()
	add_child(_main)
	await _frames(_warmup)
	await _sample(String(scrub.call()))
	if _main != null:
		_main.queue_free()
		_main = null
	await _frames(4)


func _with_ring(mode: String) -> void:
	var app := get_node_or_null("/root/App")
	var chart := _chart()
	app.chart = chart
	app.chart_path = ""
	_main = load("res://charter/main.tscn").instantiate()
	add_child(_main)
	await _frames(_warmup)
	_main._open_ring_workspace()
	var workspace: RingWorkspace = _main._ring_workspace
	workspace.seek(float(chart.shape_keys[0].get("beat", 0.0)) if not chart.shape_keys.is_empty() else 0.0)
	await _frames(_warmup)
	match mode:
		"scrub":
			workspace._timeline._drag_kind = "playhead"
			var key_count := chart.shape_keys.size()
			var beats_per_step := 0.25
			await _sample("ring_scrub", func(index: int) -> void:
				var beat := float(index) * beats_per_step
				if key_count > 1:
					beat = fposmod(beat, float(key_count) * 4.0 - 0.5)
				workspace.seek(beat))
			workspace._timeline._drag_kind = ""
			workspace.finish_scrub()
		"playback":
			await _sample("ring_playback", func(index: int) -> void:
				workspace.seek(_beat_offset(index + 1, chart)))
		"all_zoom":
			workspace.fit_all_timeline()
			await _frames(2)
			await _sample("ring_all_zoom", func(_index: int) -> void:
				# 强制静态内容层每帧重画：模拟缩放/滚动时的最坏情况。
				workspace._timeline.invalidate())
		"key_drag":
			if not chart.shape_keys.is_empty():
				var key: Dictionary = chart.shape_keys[0]
				workspace._timeline._select_only("shape", int(key.get("id", 0)))
				workspace.begin_key_drag(key)
				await _sample("ring_key_drag", func(index: int) -> void:
					# 真实拖动每帧都有输入；不刷新活动时间会被静止降帧误判成 10fps。
					_main._last_activity_ms = Time.get_ticks_msec()
					workspace.drag_to(2.0 + float(index) * 0.25))
				workspace.end_drag()
			else:
				await _sample("ring_key_drag")
		_:
			await _sample("ring_idle")
	_main.queue_free()
	_main = null
	await _frames(4)


func _with_playtest() -> void:
	var chart := _chart()
	var sb_dir := ""
	for arg in OS.get_cmdline_user_args():
		var text := String(arg)
		if text.begins_with("--storyboard="):
			sb_dir = text.split("=", true, 1)[1]
	if not sb_dir.is_empty():
		chart.metadata["storyboard"] = sb_dir
	var preview: Preview3D = load("res://tests/bench_preview.gd").new()
	add_child(preview)
	preview.position = Vector2.ZERO
	preview.size = Vector2(1280, 720)
	preview.chart_override = chart
	preview.follow_app = false
	preview.playtest_mode = true
	preview.show_hud = true
	preview.show_notes = true
	preview.show_storyboard = not sb_dir.is_empty()
	preview.show_storyboard_background = true
	# 落在密集段：0 拍附近只有一两颗音符，测不出每帧成本。
	preview.time_beat = 400.0
	_apply_preview_settings(preview)
	await _frames(_warmup)
	var probe: StoryboardProbe = null
	if not sb_dir.is_empty():
		probe = StoryboardProbe.new()
		probe.preview = preview
		probe.size = Vector2(1280, 720)
		add_child(probe)
	preview.reset_bench()
	await _sample("playtest", func(index: int) -> void:
		preview.time_beat = 400.0 + _beat_offset(index + 1, chart)
		if probe != null:
			probe.queue_redraw())
	if probe != null:
		print("PERF playtest.storyboard_textures=%d" % preview._tex_cache.size())
		var sb_ms := float(probe.total_us) / float(maxi(1, probe.draws)) / 1000.0
		_metrics["playtest.storyboard_ms"] = sb_ms
		print("PERF playtest.storyboard_ms=%.2f" % sb_ms)
		print("PERF playtest.storyboard_draws=%d" % probe.draws)
		probe.queue_free()
	# 覆盖层每帧重建的纯 CPU 成本（和帧间隔分开：帧间隔有引擎地板）。
	var draws := maxi(1, int(preview.draw_count))
	var overlay_ms := float(preview.total_us) / float(draws) / 1000.0
	_metrics["playtest.overlay_ms"] = overlay_ms
	_metrics["playtest.overlay_draws"] = float(preview.draw_count)
	print("PERF playtest.overlay_ms=%.2f" % overlay_ms)
	print("PERF playtest.overlay_draws=%d" % int(preview.draw_count))
	print("PERF playtest.sections %s" % preview.summary())
	preview.queue_free()
	await _frames(4)


## 快速划动：每帧约 12°（≈720°/s），按住 + 粒子全开，量轨道层重建和粒子更新的成本。
func _with_playtest_swipe() -> void:
	var chart := _chart()
	var preview: Preview3D = load("res://tests/bench_preview.gd").new()
	add_child(preview)
	preview.position = Vector2.ZERO
	preview.size = Vector2(1280, 720)
	preview.chart_override = chart
	preview.follow_app = false
	preview.playtest_mode = true
	preview.show_hud = true
	preview.show_notes = true
	preview.track_glow = true
	preview.track_particles = true
	preview.custom_cursor_visible = true
	preview.mouse_inside = true
	preview.mouse_screen = Vector2(640, 360)
	preview.track_pressed = true
	preview.time_beat = 400.0
	_apply_preview_settings(preview)
	await _frames(_warmup)
	var center := Vector2(640, 360)
	preview.reset_bench()
	await _sample("playtest_swipe", func(index: int) -> void:
		preview.time_beat = 400.0 + _beat_offset(index + 1, chart)
		var angle := deg_to_rad(float(index) * 12.0)
		preview.mouse_screen = center + Vector2(cos(angle), sin(angle) * 0.82) * 300.0)
	var draws := maxi(1, int(preview.draw_count))
	var overlay_ms := float(preview.total_us) / float(draws) / 1000.0
	_metrics["playtest_swipe.overlay_ms"] = overlay_ms
	print("PERF playtest_swipe.overlay_ms=%.2f" % overlay_ms)
	print("PERF playtest_swipe.overlay_draws=%d" % int(preview.draw_count))
	print("PERF playtest_swipe.sections %s" % preview.summary())
	preview.queue_free()
	await _frames(4)


## 特效全开：PERFECT 光扇 + 命中脉冲 + 粒子，每帧都有命中（各项预算打满）。
## 量的是「复杂谱面 + 全部特效」这一档：以前每个火花/光带各自求边界，帧时间会尖出去。
func _with_playtest_fx() -> void:
	var chart := _chart()
	var preview: Preview3D = load("res://tests/bench_preview.gd").new()
	add_child(preview)
	preview.position = Vector2.ZERO
	preview.size = Vector2(1280, 720)
	preview.chart_override = chart
	preview.follow_app = false
	preview.playtest_mode = true
	preview.show_hud = true
	preview.show_notes = true
	preview.show_perfect_fx = true
	preview.track_glow = true
	preview.track_particles = true
	preview.custom_cursor_visible = true
	preview.mouse_inside = true
	preview.mouse_screen = Vector2(640, 360)
	preview.track_pressed = true
	preview.time_beat = 400.0
	_apply_preview_settings(preview)
	await _frames(_warmup)
	var center := Vector2(640, 360)
	preview.reset_bench()
	await _sample("playtest_fx", func(index: int) -> void:
		var beat := 400.0 + _beat_offset(index + 1, chart)
		preview.time_beat = beat
		var angle := fposmod(float(index) * 7.0, 360.0)
		preview.mouse_screen = center + Vector2(cos(deg_to_rad(angle)), sin(deg_to_rad(angle)) * 0.82) * 300.0
		var note := Note.new("tap", beat, angle, 60.0)
		note.id = 900000
		preview.add_note_pop("tap", note, beat)
		preview.add_track_hit(angle, Color(1, 0.8, 0.9), 30.0)
		preview.add_hit_pulse(center + Vector2(cos(deg_to_rad(angle)), sin(deg_to_rad(angle))) * 210.0,
			Color(1, 0.8, 0.9), "PERFECT", "tap", ""))
	var draws := maxi(1, int(preview.draw_count))
	var overlay_ms := float(preview.total_us) / float(draws) / 1000.0
	_metrics["playtest_fx.overlay_ms"] = overlay_ms
	print("PERF playtest_fx.overlay_ms=%.2f" % overlay_ms)
	print("PERF playtest_fx.overlay_draws=%d" % int(preview.draw_count))
	print("PERF playtest_fx.sections %s" % preview.summary())
	preview.queue_free()
	await _frames(4)


## 用户画质预设只影响表现层，不改判定。值取自 charter/app.gd 的 apply_quality_preset。
func _apply_preview_settings(preview: Preview3D) -> void:
	match _preset:
		"ultra":
			preview.note_detail_fine = true
			preview.note_glow = true
			preview.cursor_trail_mode = "long"
			preview.fx_budget = "full"
			preview.ring_3d_scale = "high"
			preview.msaa_3d_level = 2
			_apply_2d_msaa(8)
		"high":
			preview.note_detail_fine = true
			preview.note_glow = true
			preview.cursor_trail_mode = "long"
			preview.fx_budget = "full"
			preview.ring_3d_scale = "high"
			preview.msaa_3d_level = 1
			_apply_2d_msaa(2)
		"mid":
			preview.note_detail_fine = true
			preview.note_glow = true
			preview.cursor_trail_mode = "short"
			preview.fx_budget = "light"
			preview.ring_3d_scale = "mid"
			preview.msaa_3d_level = 1
			_apply_2d_msaa(2)
		"low":
			preview.note_detail_fine = false
			preview.note_glow = false
			preview.cursor_trail_mode = "off"
			preview.fx_budget = "light"
			preview.ring_3d_scale = "low"
			preview.msaa_3d_level = 0
			_apply_2d_msaa(0)
	for key in _overrides:
		var value := String(_overrides[key])
		match key:
			"fx_budget":
				preview.fx_budget = value
			"track_glow":
				preview.track_glow = value != "off" and value != "false" and value != "0"
			"track_particles":
				preview.track_particles = value != "off" and value != "false" and value != "0"
			"note_glow":
				preview.note_glow = value != "off" and value != "false" and value != "0"
			"note_detail_fine":
				preview.note_detail_fine = value != "off" and value != "false" and value != "0"
			"cursor_trail":
				preview.cursor_trail_mode = value
			"path_style":
				preview.path_style = value
			"show_hud":
				preview.show_hud = value != "off" and value != "false" and value != "0"
			"show_perfect_fx":
				preview.show_perfect_fx = value != "off" and value != "false" and value != "0"
			"bar_lines":
				preview.bar_lines_visible = value != "off" and value != "false" and value != "0"
			"ring_3d_scale":
				preview.ring_3d_scale = value
			"msaa_3d":
				preview.msaa_3d_level = int(value)
			"use_3d_ring":
				preview.use_3d_ring = value != "off" and value != "false" and value != "0"
			"aa_2d":
				_apply_2d_msaa(int(value))
	preview.apply_ring_quality()


func _apply_2d_msaa(level: int) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var viewport := get_viewport()
	if viewport == null:
		return
	viewport.msaa_2d = clampi(level / 2, 0, 3) if level > 0 else Viewport.MSAA_DISABLED


## 采样：每帧先执行 step（可选），再记一次帧间隔与结构计数。
func _sample(tag: String, step: Callable = Callable()) -> void:
	# main.tscn/_apply_visual_options 会按用户设置重设帧率上限与垂直同步，采样前再钉一次。
	Engine.max_fps = 0
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var times: Array[float] = []
	var prev := Time.get_ticks_usec()
	for i in _sample_frames:
		if step.is_valid():
			step.call(i)
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		times.append(float(now - prev) / 1000.0)
		prev = now
	times.sort()
	var p50: float = times[times.size() / 2]
	var p95: float = times[mini(times.size() - 1, int(float(times.size()) * 0.95))]
	var worst: float = times[times.size() - 1]
	var rows := {
		"frames": float(_sample_frames),
		"frame_p50_ms": p50,
		"frame_p95_ms": p95,
		"frame_max_ms": worst,
		"work_p50_ms": maxf(0.0, p50 - _floor_ms),
		"work_p95_ms": maxf(0.0, p95 - _floor_ms),
		"process_ms": Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		"nodes": Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		"objects": Performance.get_monitor(Performance.OBJECT_COUNT),
		"resources": Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
		"orphans": Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT),
		"memory_mb": Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
		"draw_calls_2d": float(_canvas_draw_calls()),
	}
	for key in rows:
		_metrics["%s.%s" % [tag, key]] = rows[key]
		print("PERF %s.%s=%s" % [tag, key, _fmt(rows[key])])
	if _budget_ms > 0.0 and p95 > _budget_ms:
		_failures.append("%s.frame_p95_ms=%.2f > budget %.2f" % [tag, p95, _budget_ms])


func _canvas_draw_calls() -> int:
	if DisplayServer.get_name() == "headless":
		return 0
	return get_viewport().get_render_info(Viewport.RENDER_INFO_TYPE_CANVAS,
		Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)


func _compare_baseline() -> void:
	if not FileAccess.file_exists(_baseline_path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(_baseline_path))
	if parsed is not Dictionary:
		return
	var baseline: Dictionary = parsed
	# 基线是在某台机上量的；按算力标定把容差一起缩放，慢机器不会假红。
	var scale := 1.0
	var base_calibration := float(baseline.get("calibration_ms", 0.0))
	if base_calibration > 0.0 and _calibration_ms > 0.0:
		scale = clampf(_calibration_ms / base_calibration, 0.5, 10.0)
	var rows: Dictionary = baseline.get("metrics", {})
	var overrides: Dictionary = baseline.get("tolerances", {})
	for key in rows:
		if not _metrics.has(key):
			continue
		var base := float(rows[key])
		if base <= 0.0:
			continue
		# 单指标可覆盖容差：UI 帧时间在 CI 上的抖动远大于 JSON 序列化标定。
		var tolerance := float(overrides.get(key, baseline.get("tolerance", 1.5)))
		var limit := base * tolerance * scale
		if float(_metrics[key]) > limit:
			_failures.append("%s=%.2f > baseline %.2f × %.2f" % [key, float(_metrics[key]), base, tolerance])


func _fmt(value: float) -> String:
	return "%.2f" % value


func _frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame
