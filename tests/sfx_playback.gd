extends SceneTree

var passed := 0
var failed := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, label: String) -> void:
	if condition:
		passed += 1
	else:
		failed += 1
		push_error(label)


func _run() -> void:
	var app := root.get_node("App")
	app.mute_hit_sfx = false
	# 本机保存过自定义开头音效时也要跑内置音，否则下面「Path 头与 Tap 同源」的断言会被带偏。
	app.hit_sfx_custom_head = ""
	app.path_sfx_custom = ""
	var editor = load("res://charter/main.tscn").instantiate()
	root.add_child(editor)
	editor.set_process(false)
	editor._sfx.set_native_enabled(false)
	var capture := AudioEffectCapture.new()
	capture.buffer_length = 0.5
	var bus := AudioServer.get_bus_index("SFX")
	AudioServer.add_bus_effect(bus, capture)
	await create_timer(0.3).timeout
	for kind in HitSfx.PATHS:
		for player in editor._sfx._players:
			player.stop()
		await create_timer(0.05).timeout
		capture.clear_buffer()
		editor._sfx.play(kind)
		await create_timer(0.25).timeout
		var peak := 0.0
		for frame in capture.get_buffer(capture.get_frames_available()):
			peak = maxf(peak, maxf(absf(frame.x), absf(frame.y)))
		_check(peak > 0.001, "%s produces audio on SFX bus" % kind)
	# Both imported and native charts must retain crossed events after a slow frame.
	var fixture := "user://sfx_maidata.txt"
	var file := FileAccess.open(fixture, FileAccess.WRITE)
	file.store_string("&title=SFX\n&wholebpm=120\n&inote_1=(120){4}1,2h[4:1],3-5[4:1],E\n")
	file.close()
	var imported := SimaiIO.import_maidata(fixture, 1)
	_check(imported != null, "simai sound fixture imports")
	var custom := DemoChart.make_empty({"bpm": 120.0})
	custom.notes.clear()
	for i in 3:
		var note := Note.new("tap", 0.25 * float(i + 1), 90.0, 60.0)
		note.id = i + 1
		custom.notes.append(note)
	for chart in [custom, imported]:
		if chart == null:
			continue
		for player in editor._sfx._players:
			player.stop()
		await create_timer(0.05).timeout
		capture.clear_buffer()
		app.set_chart(chart, "", false)
		editor._build_sfx_events()
		editor._sfx_last_beat = 0.0
		editor._sfx_event_index = 0
		var expected := 0
		for event in editor._sfx_events:
			if float(event["beat"]) <= 1.0:
				expected += 1
		var before: int = editor._sfx._index
		editor._fire_editor_sfx(1.0)
		_check(expected > 0 and editor._sfx._index - before == expected, "slow frame plays all crossed chart events")
		_check(await _await_peak(capture) > 0.001, "editor chart events reach SFX bus")
		before = editor._sfx._index
		editor._fire_editor_sfx(1.0)
		_check(editor._sfx._index == before, "same beat never duplicates sounds")
		# 起划提示音落在第 3 拍、滑条尾落在第 4 拍；跳到两者之间，不该补播任何一声。
		editor._rebase_playback(3.5)
		before = editor._sfx._index
		editor._fire_editor_sfx(3.5)
		_check(editor._sfx._index == before, "explicit seek skips earlier sounds")
	app.mute_hit_sfx = true
	for player in editor._sfx._players:
		player.stop()
	var playtest := Playtest.new()
	root.add_child(playtest)
	playtest.set_process(false)
	playtest._sfx.set_native_enabled(false)
	app.mute_hit_sfx = true
	app.appearance_changed.emit()
	_check(playtest._sfx.muted, "playtest applies live mute setting")
	app.mute_hit_sfx = false
	app.appearance_changed.emit()
	_check(not playtest._sfx.muted, "playtest applies live unmute setting")
	for chart in [custom, imported]:
		if chart == null:
			continue
		playtest.setup(chart, 0.0, "")
		playtest._preview.time_beat = 0.0
		await process_frame
		var note: Note = chart.notes[0]
		var stamp: float = chart.timing.beat_to_chart_ms(note.beat)
		playtest._preview.prepare_playtest_frame(note.beat, 0.016)
		var point := playtest._preview.note_head_screen(note, note.beat)
		playtest._key_presses.append({"time": stamp, "mouse": point, "angle": note.angle, "key": KEY_A})
		playtest._assign_presses(stamp, note.beat)
		var before: int = playtest._sfx._index
		capture.clear_buffer()
		playtest._judge_tap(note, stamp, note.beat)
		_check(playtest._hit_count == 1, "playtest accepts chart hit")
		_check(playtest._sfx._index == before + 1, "playtest chart hit triggers sound")
		_check(await _await_peak(capture) > 0.001, "playtest chart hit reaches SFX bus")
	# Head contact and slide start are separate audible events during the wait.
	for width in [60.0, 75.0]:
		var chart := DemoChart.make_empty({"bpm": 120.0})
		chart.notes.clear()
		var note := Note.new("path", 2.0, 0.0, width)
		note.end_beat = 6.0
		note.wait_beat = 1.0
		note.tail_angle = 180.0
		note.generate_path_shape()
		chart.notes.append(note)
		playtest.setup(chart, 0.0, "")
		playtest._preview.prepare_playtest_frame(2.0, 0.016)
		var point := playtest._preview.note_head_screen(note, 2.0)
		playtest._press_assignments[note.id] = {"time": 1000.0, "mouse": point}
		var before: int = playtest._sfx._index
		capture.clear_buffer()
		playtest._judge_path(note, 1000.0, 2.0, point)
		_check(playtest._sfx._index == before + 1, "Path head hit triggers exactly one sound")
		var player: AudioStreamPlayer = playtest._sfx.last_player
		_check(player.stream == playtest._sfx._streams["don"], "Path head uses the tap sound")
		_check(await _await_peak(capture) > 0.001, "Path head hit reaches SFX bus")
		playtest._judge_path(note, 1010.0, 2.02, point)
		_check(playtest._sfx._index == before + 1, "judged Path head never repeats its sound")
		playtest._judge_path(note, 1500.0, 3.0, point)
		_check(playtest._sfx._index == before + 2 and bool(playtest._states[note.id]["slide_cued"]), "waiting still ends with a separate slide cue")
		app.set_chart(chart, "", false)
		editor._build_sfx_events()
		_check(editor._sfx_events.size() == 3, "editor preview builds head, slide and tail events for Path")
		_check(editor._sfx_events[0]["kind"] == "don", "editor Path head matches the tap sound too")
		_check(editor._sfx_events[1]["kind"] == "slide" and is_equal_approx(float(editor._sfx_events[1]["beat"]), 3.0), "editor preview cues the Path start sound at beat + wait")
		_check(editor._sfx_events[2]["kind"] == "tail", "editor preview still cues the Path tail")
	# 关闭轨迹的 Path 等同 Tap：只判头，预览里也不该有起划提示音。
	var flat_chart := DemoChart.make_empty({"bpm": 120.0})
	flat_chart.notes.clear()
	var flat := Note.new("path", 2.0, 0.0, 60.0)
	flat.end_beat = 6.0
	flat.wait_beat = 1.0
	flat.show_trail = false
	flat_chart.notes.append(flat)
	app.set_chart(flat_chart, "", false)
	editor._build_sfx_events()
	var flat_kinds: Array = []
	for event in editor._sfx_events:
		flat_kinds.append(String(event["kind"]))
	_check(not flat_kinds.has("slide"), "Path with trail disabled has no editor slide cue")
	# 自定义「音符开头」音效：只换 tap/hold/path 头用的采样，其它 kind 和音量基准不动。
	var fixture_wav := _write_test_wav("user://sfx_custom_head_test.wav")
	_check(not fixture_wav.is_empty(), "custom hit wav fixture written")
	app.set_hit_sfx_custom_head(fixture_wav)
	var stored: String = app.hit_sfx_custom_head
	_check(stored.begins_with("user://sfx/") and FileAccess.file_exists(ProjectSettings.globalize_path(stored)), "custom hit copied into user sfx dir")
	_check(editor._sfx.has_custom_head() and playtest._sfx.has_custom_head(), "editor and playtest pick up custom hit")
	for player in editor._sfx._players:
		player.stop()
	editor._sfx.play("don")
	var head_player: AudioStreamPlayer = _last_player(editor._sfx)
	_check(head_player.stream == editor._sfx._custom_head, "custom hit replaces the don sample")
	_check(is_equal_approx(head_player.volume_db, HitSfx.VOLUME_DB), "custom hit uses one volume base instead of per-kind db")
	editor._sfx.play("anchor")
	var anchor_player: AudioStreamPlayer = _last_player(editor._sfx)
	_check(anchor_player.stream == editor._sfx._streams["anchor"], "custom hit leaves anchor on the builtin sample")
	_check(editor._sfx.stream_path_for("path") == stored, "custom hit is used for path heads")
	_check(editor._sfx.stream_path_for("tail") == String(HitSfx.PATHS["tail"]), "custom hit leaves path tails on the builtin sample")
	editor._sfx.set_muted(false)
	editor._sfx.play("path")
	var default_player: AudioStreamPlayer = _last_player(editor._sfx)
	_check(is_equal_approx(default_player.volume_db, HitSfx.VOLUME_DB), "custom hit uses the single default volume")
	_check(is_equal_approx(default_player.pitch_scale, 1.0), "custom hit no longer shifts pitch")
	var before_mute: int = int(editor._sfx._index)
	editor._sfx.set_muted(true)
	editor._sfx.play("path")
	_check(editor._sfx._index == before_mute, "muted hit sfx does not play")
	editor._sfx.set_muted(false)
	_check(await _await_peak(capture) > 0.001, "custom hit reaches SFX bus")
	app.appearance_changed.emit()
	app.set_hit_sfx_custom_head("")
	_check(app.hit_sfx_custom_head.is_empty(), "restoring default clears the stored path")
	_check(not editor._sfx.has_custom_head() and not playtest._sfx.has_custom_head(), "restoring default drops the custom hit everywhere")
	_check(not FileAccess.file_exists(ProjectSettings.globalize_path(stored)), "restoring default removes the copied file")
	# 自定义「Path 启动音」（slide）：独立于开头音效，只换星星起划提示音。
	var slide_wav := _write_test_wav("user://sfx_custom_slide_test.wav")
	_check(not slide_wav.is_empty(), "custom slide wav fixture written")
	app.set_path_sfx_custom(slide_wav)
	var slide_stored: String = app.path_sfx_custom
	_check(slide_stored.begins_with("user://sfx/path-"), "custom slide copied into its own file")
	_check(editor._sfx.has_custom_slide() and playtest._sfx.has_custom_slide(), "editor and playtest pick up custom slide")
	_check(editor._sfx.stream_path_for("slide") == slide_stored, "custom slide is used for the slide cue")
	_check(editor._sfx.stream_path_for("don") == String(HitSfx.PATHS["don"]), "custom slide leaves note heads on the builtin sample")
	for player in editor._sfx._players:
		player.stop()
	editor._sfx.play("slide")
	var slide_player: AudioStreamPlayer = _last_player(editor._sfx)
	_check(slide_player.stream == editor._sfx._custom_slide, "custom slide replaces the slide sample")
	_check(is_equal_approx(slide_player.volume_db, float(HitSfx.KIND_DB["slide"])), "custom slide keeps the prompt loudness")
	_check(await _await_peak(capture) > 0.001, "custom slide reaches SFX bus")
	app.set_path_sfx_custom("")
	_check(app.path_sfx_custom.is_empty(), "restoring default clears the slide path")
	_check(not editor._sfx.has_custom_slide() and not playtest._sfx.has_custom_slide(), "restoring default drops the custom slide everywhere")
	_check(not FileAccess.file_exists(ProjectSettings.globalize_path(slide_stored)), "restoring default removes the copied slide file")
	# 「截停」：连续命中时上一声立即停；同一帧的合键保留叠加。
	# 断言的是不变量「两声不会同时响」：CI 上没有音频设备时播放器状态更新会滞后，
	# 按「上一声必须已停」逐对象判断会把驱动差异当成功能 bug。
	for player in editor._sfx._players:
		player.stop()
	await create_timer(0.1).timeout
	editor._sfx.play("don")
	var first_hit: AudioStreamPlayer = _last_player(editor._sfx)
	await create_timer(0.03).timeout
	editor._sfx.play("don")
	var second_hit: AudioStreamPlayer = _last_player(editor._sfx)
	var heads_playing := 0
	for player in editor._sfx._players:
		if player.playing:
			heads_playing += 1
	_check(heads_playing <= 1, "next hit cuts the previous head sfx (playing=%d, same_player=%s)" % [
		heads_playing, first_hit == second_hit])
	for player in editor._sfx._players:
		player.stop()
	editor._sfx.play("don")
	var chord_a: AudioStreamPlayer = _last_player(editor._sfx)
	editor._sfx.play("path")
	var chord_b: AudioStreamPlayer = _last_player(editor._sfx)
	_check(chord_a != chord_b and chord_a.playing, "same-frame chord keeps both head sfx")
	# 尾音不参与截停：path 尾再响一次，前一声不该被停。
	for player in editor._sfx._players:
		player.stop()
	editor._sfx.play("tail")
	var tail_a: AudioStreamPlayer = _last_player(editor._sfx)
	await create_timer(0.02).timeout
	editor._sfx.play("tail")
	_check(tail_a.playing, "path tails are not cut by the next tail")
	# 分池后开头音不能抢走仍在响的尾音播放器。
	editor._sfx.play("don")
	_check(_last_player(editor._sfx) != tail_a, "tap head does not steal the playing tail player")
	_check(editor._sfx._pools.size() == HitSfx.PATHS.size(), "every sfx kind has its own player pool")
	# Path 启动音同样截停：连续起划只留最后一声，同一帧的多个起划保留叠加。
	for player in editor._sfx._players:
		player.stop()
	editor._sfx.play("slide")
	var slide_a: AudioStreamPlayer = _last_player(editor._sfx)
	await create_timer(0.03).timeout
	editor._sfx.play("slide")
	var slide_b: AudioStreamPlayer = _last_player(editor._sfx)
	var slides_playing := 0
	for player in editor._sfx._players:
		if player.playing:
			slides_playing += 1
	_check(slides_playing <= 1, "next Path start cue cuts the previous slide sfx (playing=%d, same_player=%s)" % [
		slides_playing, slide_a == slide_b])
	for player in editor._sfx._players:
		player.stop()
	editor._sfx.play("slide")
	var cue_a: AudioStreamPlayer = _last_player(editor._sfx)
	editor._sfx.play("slide")
	var cue_b: AudioStreamPlayer = _last_player(editor._sfx)
	_check(cue_a != cue_b and cue_a.playing, "same-frame Path starts keep both slide sfx")
	# 设置窗口的「音频」页要同时列出两行（入口曾经只加在 Inspector 里，用户找不到）。
	editor._open_settings()
	_check(editor._sfx_head_label != null and editor._sfx_slide_label != null, "settings audio page lists both sfx rows")
	_check(editor._sfx_slide_label.text == "内置（slide）", "slide row shows the builtin label by default")
	# 原生打击音层：扩展存在时必须能出峰值，并保持 AudioStreamPlayer 的触发语义。
	# AUTO 预排的时间换算：50ms 在 48k 下必须仍是 2400 帧。
	_check(is_equal_approx(Playtest.sfx_sec_for(1000.0, 2.0, 1050.0, 1.0), 2.05),
		"AUTO sfx time anchor maps 50ms to 0.05s")
	_check(is_equal_approx(Playtest.sfx_sec_for(1000.0, 2.0, 1050.0, 1.5), 2.0 + 0.05 / 1.5),
		"AUTO sfx time respects stream rate")
	# AUTO 预排表：tap/path/bell 都有，anchor 不预排，按 ms 升序。
	var ev_chart := DemoChart.make_empty({"bpm": 120.0})
	ev_chart.notes.clear()
	var ev_tap := Note.new("tap", 1.0, 0.0, 60.0)
	ev_tap.id = 1
	var ev_path := Note.new("path", 2.0, 90.0, 60.0)
	ev_path.id = 2
	ev_path.end_beat = 3.0
	ev_path.tail_angle = 180.0
	var ev_bell := Note.new("bell", 4.0, 180.0, 60.0)
	ev_bell.id = 3
	var ev_anchor := Note.new("anchor", 5.0, 270.0, 60.0)
	ev_anchor.id = 4
	ev_chart.notes.append_array([ev_tap, ev_path, ev_bell, ev_anchor])
	playtest.auto_play = true
	playtest.setup(ev_chart, 0.0, "")
	playtest.auto_play = false
	var ev_kinds: Array[String] = []
	var ev_last := -INF
	for event in playtest._sfx_events:
		ev_kinds.append(String(event["kind"]))
		_check(float(event["ms"]) >= ev_last, "AUTO sfx events are sorted by chart time")
		ev_last = float(event["ms"])
	_check(ev_kinds == ["don", "don", "slide", "tail", "bell"], "AUTO sfx table covers tap/path/bell and skips anchor")
	# 预排开启时 _play_hit 不能再即时出声；anchor 不在预排集合里，仍走即时。
	playtest._sfx_pre_scheduled = true
	var before_pre: int = playtest._sfx._index
	playtest._play_hit("don")
	_check(playtest._sfx._index == before_pre, "AUTO pre-scheduled don is not played twice")
	playtest._play_hit("anchor")
	_check(playtest._sfx._index == before_pre + 1, "AUTO anchor still uses the immediate path")
	playtest._sfx_pre_scheduled = false
	# 回放：press 不带 kind，不能提前排程；命中真正发生时才按当前音频时间排。
	playtest._replay_hits.clear()
	playtest._sfx_events.clear()
	playtest._sfx_event_cursor = 0
	playtest._sfx_anchor_ms = 0.0
	playtest._sfx_anchor_sec = 0.0
	playtest._sfx_pump_cooldown = 0
	playtest.replay_mode = true
	playtest._sfx_pre_scheduled = true
	var replay_immediate: int = playtest._sfx._index
	var replay_last := -INF
	playtest._last_chart_ms = 500.0
	playtest._play_hit("don", 1.0)
	playtest._last_chart_ms = 750.0
	playtest._play_hit("tail", 1.0)
	_check(playtest._sfx._index == replay_immediate, "replay hits queue instead of playing immediately")
	_check(playtest._sfx_events.size() == 2, "replay queues exactly the hits that happened")
	for event in playtest._sfx_events:
		_check(float(event["ms"]) >= replay_last, "replay sfx events are queued in chart-time order")
		replay_last = float(event["ms"])
	var replay_at := -INF
	for event in playtest._sfx_events:
		var at := Playtest.sfx_sec_for(0.0, 0.0, float(event["ms"]), 1.0)
		_check(at >= replay_at, "replay pre-scheduled at_sec is monotonic")
		replay_at = at
	# seek：回放重建判定状态时清空在途事件，锚点重排游标。
	playtest._init_states()
	_check(playtest._sfx_events.is_empty() and playtest._sfx_event_cursor == 0,
		"replay seek clears queued sfx and cursor")
	playtest._sfx_events = [{"ms": 100.0, "kind": "don", "pitch": 1.0},
		{"ms": 2000.0, "kind": "bell", "pitch": 1.0}]
	playtest._set_sfx_anchor(1500.0, 1.5)
	_check(playtest._sfx_event_cursor == 1, "replay seek rebases the sfx cursor")
	# 新回放带命中表：载入即整表预排（升序），命中发生时不再即时补排。
	playtest._sfx_events.clear()
	playtest._replay_hits = [
		{"t": 1200.0, "k": "bell", "p": 1.0},
		{"t": 500.0, "k": "don", "p": 0.99},
		{"t": 900.0, "k": "slide", "p": 1.0},
	]
	playtest._timeline_start_ms = 0.0
	playtest._build_replay_sfx_events()
	_check(playtest._sfx_events.size() == 3, "a replay hit table preschedules every hit")
	var prescheduled_ms := -INF
	for event in playtest._sfx_events:
		_check(float(event["ms"]) >= prescheduled_ms, "replay hit table is sorted by chart time")
		prescheduled_ms = float(event["ms"])
	_check(String(playtest._sfx_events[0]["kind"]) == "don"
		and String(playtest._sfx_events[2]["kind"]) == "bell",
		"replay hit table keeps the recorded kinds in order")
	var tabled: int = playtest._sfx_events.size()
	var prescheduled_before: int = playtest._sfx._index
	playtest._play_hit("don", 1.0)
	playtest._play_hit("anchor")
	_check(playtest._sfx._index == prescheduled_before, "a prescheduled replay hit is not played twice")
	_check(playtest._sfx_events.size() == tabled, "a prescheduled replay hit is not queued again")
	# seek：命中表与判定状态无关，保留整表；游标按新位置跳过已经过去的命中。
	playtest._init_states()
	_check(playtest._sfx_events.size() == tabled, "replay seek keeps the recorded hit table")
	playtest._set_sfx_anchor(1000.0, 1.0)
	_check(playtest._sfx_event_cursor == 2, "replay seek rebases past hit sounds")
	# 录制：实际命中写进回放，MISS 根本不经过 _play_hit。
	playtest._sfx_events.clear()
	playtest._replay_hits.clear()
	playtest._sfx_pre_scheduled = false
	playtest._sfx.set_muted(true)
	var rec := Replay.new()
	playtest._record = rec
	playtest._recording = true
	playtest._play_hit("don", 1.02)
	playtest._play_hit("tail")
	playtest._recording = false
	playtest._record = null
	playtest._sfx.set_muted(false)
	_check(rec.hits.size() == 2, "live hits are recorded into the replay")
	if rec.hits.size() == 2:
		_check(String(rec.hits[0]["k"]) == "don" and is_equal_approx(float(rec.hits[0]["p"]), 1.02),
			"a recorded hit keeps its kind and pitch")
		_check(float(rec.hits[1]["t"]) >= float(rec.hits[0]["t"]), "recorded hits keep chart-time order")
	var saved := rec.to_dict()
	var restored := Replay.from_dict(saved)
	_check(restored != null and restored.hits.size() == 2, "the replay hit table survives save/load")
	var legacy := saved.duplicate(true)
	legacy.erase("hits")
	var old := Replay.from_dict(legacy)
	_check(old != null and old.hits.is_empty(), "an old replay without a hit table still loads")
	playtest.replay_mode = false
	playtest._sfx_pre_scheduled = false
	# MISS 不进预排表（回放和试玩共用 _judge_tap）；这里复用 ev_chart 的状态。
	playtest._sfx_events.clear()
	var miss_before: int = playtest._sfx_events.size()
	playtest._judge_tap(ev_tap, 100000.0, 1.0)
	_check(playtest._miss_count == 1 and playtest._sfx_events.size() == miss_before,
		"a MISS never queues a hit sound")

	if ClassDB.class_exists("TamakiHitStream"):
		var native_sfx := HitSfx.new()
		root.add_child(native_sfx)
		await process_frame
		native_sfx.set_native_enabled(true)
		var native_ok: bool = await native_sfx.ensure_native_ready()
		_check(native_ok, "native hit layer prepares its PCM bank")
		_check(native_sfx.get_native_stream(10.0) != null, "native hit layer exposes a stream")
		capture.clear_buffer()
		var before_native: int = native_sfx._index
		native_sfx.play("don")
		_check(native_sfx._index == before_native + 1, "native hit layer counts a trigger")
		_check(await _await_peak(capture) > 0.001, "native hit layer reaches the SFX bus")
		native_sfx.free()
		await create_timer(0.1).timeout
		capture.clear_buffer()
		# 采样级调度：两次相隔 50ms 的命中必须正好差 2400 帧 @48k。
		var layered = ClassDB.instantiate("TamakiHitStream")
		layered.call("set_length", 1.0)
		layered.call("set_sample", 0, _write_test_pcm(), 48000)
		var native_player := AudioStreamPlayer.new()
		native_player.bus = "SFX"
		native_player.stream = layered
		root.add_child(native_player)
		await process_frame
		native_player.play()
		capture.clear_buffer()
		layered.call("cut_sample", 0)
		await create_timer(0.1).timeout
		_check(_capture_peak(capture) < 0.001, "cut_sample does not spawn a duplicate voice")
		capture.clear_buffer()
		# 用当前播放位置之后的绝对时间，避免慢机器上 0.10s 已经过去、事件被当成迟到丢弃。
		var at := maxf(0.2, native_player.get_playback_position() + 0.05)
		layered.call("push_hit_at", 0, at, 1.0, 1.0)
		layered.call("push_hit_at", 0, at + 0.05, 1.0, 1.0)
		await create_timer(0.6).timeout
		var onsets: Array[int] = []
		var armed := true
		var buf := capture.get_buffer(capture.get_frames_available())
		for i in buf.size():
			var value: float = maxf(absf(buf[i].x), absf(buf[i].y))
			if value > 0.02 and armed:
				if onsets.is_empty() or i - onsets[onsets.size() - 1] > 1500:
					onsets.append(i)
				armed = false
			elif value < 0.001:
				armed = true
		_check(onsets.size() >= 2 and absi(onsets[1] - onsets[0] - 2400) <= 2,
			"native layer schedules hits on exact sample frames (onsets=%s)" % str(onsets))
		native_player.free()
		# 倍速预排：at_sec 以播放头的输出帧时间为基准，谱面秒要除以 playback_rate。
		# 离线渲染没有 BGM，不触发 lookahead limiter，命中必须落在目标采样帧上。
		for rate in [1.5, 0.75, 1.0]:
			var target_sec := Playtest.sfx_sec_for(0.0, 0.0, 4000.0, rate)
			_check(absf(target_sec - 4.0 / rate) < 1e-9,
				"sfx_sec_for maps chart time to the output playhead at %.2fx (%.4fs)" % [float(rate), target_sec])
			var sched = ClassDB.instantiate("TamakiHitStream")
			sched.call("set_sample", 0, _write_const_pcm(0.05, 0.5), 48000)
			var sched_pb = sched.instantiate_playback()
			sched_pb.call("start_offline", 0.0)
			sched.call("push_hit_at", 0, target_sec, 1.0, 1.0)
			var target_frame := int(round(target_sec * 48000.0))
			var pcm: PackedByteArray = sched_pb.call("render_offline", target_frame + 600)
			var onset := -1
			var k := 0
			while k + 3 < pcm.size():
				if absf(float(pcm.decode_s16(k)) / 32768.0) > 0.01:
					onset = k / 4
					break
				k += 4
			_check(onset >= 0 and absi(onset - target_frame) <= 1,
				"prescheduled hit is sample-aligned at %.2fx (onset=%d target=%d)" % [float(rate), onset, target_frame])
		# _pump_sfx 必须按 playback_rate 换算；_audio_stream_rate 只在预拉伸的旧路径里碰巧相等。
		var probe_sfx = ProbeSfx.new()
		var pump_player := AudioStreamPlayer.new()
		pump_player.stream = layered
		root.add_child(pump_player)
		await process_frame
		pump_player.play()
		var prev_sfx = playtest._sfx
		var prev_hit = playtest._hit_player
		var prev_stream_rate: float = playtest._audio_stream_rate
		var prev_rate: float = playtest.playback_rate
		playtest._sfx = probe_sfx
		playtest._hit_player = pump_player
		playtest._sfx_anchor_ms = 0.0
		playtest._sfx_anchor_sec = 0.0
		for rate in [1.5, 0.75, 1.0]:
			playtest.playback_rate = float(rate)
			playtest._audio_stream_rate = 1.0
			playtest._sfx_events = [{"ms": 4000.0, "kind": "don", "pitch": 1.0}]
			playtest._sfx_event_cursor = 0
			playtest._sfx_pump_cooldown = 0
			playtest._sfx_pre_scheduled = true
			probe_sfx.pushed.clear()
			playtest._pump_sfx(3500.0)
			var expect_at: float = 4.0 / float(rate)
			_check(probe_sfx.pushed.size() == 1 and absf(probe_sfx.pushed[0] - expect_at) < 1e-6,
				"_pump_sfx divides chart time by playback_rate (%.2fx -> %.4fs, want %.4fs)" % [
					rate, probe_sfx.pushed[0] if probe_sfx.pushed.size() > 0 else -1.0, expect_at])
		playtest._sfx = prev_sfx
		playtest._hit_player = prev_hit
		playtest._audio_stream_rate = prev_stream_rate
		playtest.playback_rate = prev_rate
		playtest._sfx_pre_scheduled = false
		playtest._sfx_events.clear()
		playtest._sfx_event_cursor = 0
		pump_player.free()
		probe_sfx.free()
		# 每音色 6 声部：6 个同采样同时命中必须全部出声，峰值明显高于 4 路。
		# 0.4s 同相位 tone、幅度 0.6、每路 0.1 gain → 4 路 ≈ 0.24，6 路 ≈ 0.36。
		var tone = ClassDB.instantiate("TamakiHitStream")
		tone.call("set_length", 10.0)
		tone.call("set_sample", 0, _write_tone_pcm(0.4, 0.6), 48000)
		var tone_player := AudioStreamPlayer.new()
		tone_player.bus = "SFX"
		tone_player.stream = tone
		root.add_child(tone_player)
		await process_frame
		tone_player.play()
		var four_peak := await _chord_peak(tone, tone_player, capture, 4)
		var six_peak := await _chord_peak(tone, tone_player, capture, 6)
		print("native chord peak: 4 voices=%.3f, 6 voices=%.3f" % [four_peak, six_peak])
		_check(six_peak > 0.30, "native layer mixes 6 voices of one sample (peak=%.3f)" % six_peak)
		_check(six_peak > four_peak * 1.2, "6 voices are clearly louder than 4 (4=%.3f, 6=%.3f)" % [four_peak, six_peak])
		# 线性插值：24k 源在 48k 输出下 step=0.5。最近邻只会输出 0/±1，
		# 线性插值应在相邻源采样之间留下 ±0.5 的中间值。
		var interp = ClassDB.instantiate("TamakiHitStream")
		interp.call("set_length", 1.0)
		interp.call("set_sample", 0, _write_step_pcm(), 24000)
		var interp_player := AudioStreamPlayer.new()
		interp_player.bus = "SFX"
		interp_player.stream = interp
		root.add_child(interp_player)
		await process_frame
		interp_player.play()
		capture.clear_buffer()
		var interp_at := maxf(0.2, interp_player.get_playback_position() + 0.05)
		interp.call("push_hit_at", 0, interp_at, 1.0, 1.0)
		await create_timer(0.3).timeout
		var interp_peak := 0.0
		var mids := 0
		for frame in capture.get_buffer(capture.get_frames_available()):
			var a := absf(frame.x)
			interp_peak = maxf(interp_peak, a)
			if a > 0.25 and a < 0.75:
				mids += 1
		_check(interp_peak > 0.9, "native interpolation tone plays (peak=%.3f)" % interp_peak)
		_check(mids > 0, "native resampler interpolates between source samples (mids=%d)" % mids)
		interp_player.free()
		# 换采样不能把旧 bank 留在停用声部里：停掉播放后连换 20 次，只该剩当前这一个 bank。
		tone_player.stop()
		await create_timer(0.05).timeout
		var banks_before: int = tone.call("get_live_bank_count")
		for i in 20:
			tone.call("set_sample", 0, _write_tone_pcm(0.02, 0.3), 48000)
		var banks_after: int = tone.call("get_live_bank_count")
		_check(banks_after - banks_before <= 2, "hot-swapping samples releases old banks (delta=%d)" % (banks_after - banks_before))
		# 在响的声部要替旧 bank 续命，采样播完后必须放掉（不能等下一次换采样才清）。
		var voice_stream = ClassDB.instantiate("TamakiHitStream")
		voice_stream.call("set_length", 10.0)
		voice_stream.call("set_sample", 0, _write_tone_pcm(0.4, 0.6), 48000)
		var voice_player := AudioStreamPlayer.new()
		voice_player.bus = "SFX"
		voice_player.stream = voice_stream
		root.add_child(voice_player)
		await process_frame
		voice_player.play(0.0)
		var bank_base: int = voice_stream.call("get_live_bank_count")
		voice_stream.call("push_hit_at", 0, 0.1, 1.0, 0.1)
		await create_timer(0.2).timeout
		for i in 20:
			voice_stream.call("set_sample", 0, _write_tone_pcm(0.02, 0.3), 48000)
		var bank_during: int = voice_stream.call("get_live_bank_count")
		await create_timer(0.6).timeout
		var bank_end: int = voice_stream.call("get_live_bank_count")
		_check(bank_during - bank_base >= 1, "a sounding voice keeps its old bank alive across a swap (delta=%d)" % (bank_during - bank_base))
		_check(bank_end - bank_base == 0, "finished voices release their bank (delta=%d)" % (bank_end - bank_base))
		voice_player.free()
		# 采样计数：get_playhead_frames() 返回真正混出的帧（不是秒），增量应跟着 mix_rate 走。
		var probe_stream = ClassDB.instantiate("TamakiHitStream")
		probe_stream.call("set_length", 10.0)
		probe_stream.call("set_sample", 0, _write_test_pcm(), 48000)
		var probe_player := AudioStreamPlayer.new()
		probe_player.bus = "SFX"
		probe_player.stream = probe_stream
		root.add_child(probe_player)
		await process_frame
		probe_player.play(0.0)
		var mix_rate: float = AudioServer.get_mix_rate()
		var frames_a := -1
		for i in 40:
			await create_timer(0.01).timeout
			frames_a = _playhead_frames(probe_player)
			if frames_a > 0:
				break
		if frames_a > 0:
			# 无头 Dummy 驱动按 4096 帧（~85ms）一块出帧，50ms 内可能一格都不走；
			# 用 1s 窗口比较“帧数 ≈ 经过时间 × mix_rate”，等价且不受块粒度影响。
			var t0 := Time.get_ticks_usec()
			await create_timer(1.0).timeout
			var elapsed := (Time.get_ticks_usec() - t0) / 1000000.0
			var frames_b := _playhead_frames(probe_player)
			var delta := frames_b - frames_a
			var expected := elapsed * mix_rate
			print("native playhead frames: delta=%d expected=%d (%.1fms)" % [
				delta, int(expected), elapsed * 1000.0])
			_check(absf(delta - expected) <= expected * 0.2,
				"native playhead counts real mixed frames (delta=%d, expected=%d, %.1fms)" % [
					delta, int(expected), elapsed * 1000.0])
			# reset_at / seek 后归零：计数在重置前只增不减，出现回退即已归零。
			var before_reset := _playhead_frames(probe_player)
			probe_stream.call("reset_at", 0.0)
			_check(await _await_frames_below(probe_player, before_reset),
				"native reset_at zeroes the mixed frame counter (was %d)" % before_reset)
			for i in 10:
				await create_timer(0.01).timeout
			var before_seek := _playhead_frames(probe_player)
			probe_player.seek(0.0)
			_check(before_seek > 0 and await _await_frames_below(probe_player, before_seek),
				"native seek zeroes the mixed frame counter (was %d)" % before_seek)
		else:
			print("native playhead frames do not advance on this audio driver; frame assertion skipped")
			_check(true, "native playhead frame counter unavailable (skipped)")
		probe_player.free()
		# 统一混音：BGM+打击音在同一段 _mix() 里，只有一个采样计数器。
		# 同一份输入离线渲染两次必须字节一致，导出的确定性才有依据。
		var mix_stream = ClassDB.instantiate("TamakiHitStream")
		mix_stream.call("set_sample", 0, _write_test_pcm(), 48000)
		mix_stream.call("set_music", _write_stereo_pcm(1.0, 48000, 220.0), 48000)
		var first := _render_offline_chunks(mix_stream, [800, 800, 400])
		var second := _render_offline_chunks(mix_stream, [800, 800, 400])
		var whole := _render_offline_chunks(mix_stream, [2000])
		_check(int(first["frames"]) == 2000, "unified mixer counts every mixed frame (got %d)" % int(first["frames"]))
		_check((first["bytes"] as PackedByteArray).size() == 2000 * 4,
			"unified mixer renders s16 stereo for the requested frames")
		_check(_pcm_peak(first["bytes"]) > 0.01, "unified mixer renders music and hits")
		_check(first["bytes"] == second["bytes"], "same input renders byte-identical audio twice")
		_check(first["bytes"] == whole["bytes"], "frame chunking does not change the mix")
		# 采样率切换：音乐按自己的 rate 重采样到设备 mix rate，不能崩也不能停。
		var alt_stream = ClassDB.instantiate("TamakiHitStream")
		alt_stream.call("set_sample", 0, _write_test_pcm(), 48000)
		alt_stream.call("set_music", _write_stereo_pcm(0.5, 44100, 220.0), 44100)
		var alt = _render_offline_chunks(alt_stream, [480])
		_check((alt["bytes"] as PackedByteArray).size() == 480 * 4
			and int(alt["frames"]) == 480, "mixer survives a sample-rate change")
		# 流式解码：固定容量 ring 的常驻 PCM 与曲长无关；10 分钟的数据走一遍仍是环大小。
		var mem = ClassDB.instantiate("TamakiHitStream")
		_check(bool(mem.call("set_music_stream", 48000, 600.0)), "streaming BGM allocates its ring")
		var ring_bytes := int(mem.call("get_music_resident_bytes"))
		_check(ring_bytes <= 2 * 1024 * 1024 and ring_bytes > 0,
			"streaming BGM resident PCM is bounded by the ring (%d bytes)" % ring_bytes)
		var mem_pb = mem.instantiate_playback()
		mem_pb.call("start_offline", 0.0)
		var stream_gen := int(mem.call("get_music_stream_generation"))
		var stream_chunk := _write_stereo_pcm(0.25, 48000, 440.0, 0.5)
		var streamed_frames := 0
		for i in 2400: # 600 秒，每步 0.25 秒
			var off := 0
			while off < stream_chunk.size():
				var accepted := int(mem.call("push_music_pcm", stream_chunk.slice(off), stream_gen))
				if accepted <= 0:
					break
				off += accepted * 4
			streamed_frames += (mem_pb.call("render_offline", 12000) as PackedByteArray).size() / 4
		_check(streamed_frames == 600 * 48000, "streaming BGM renders the full 10 minutes")
		_check(int(mem.call("get_music_resident_bytes")) == ring_bytes,
			"10 minutes of streaming does not grow resident PCM (%d bytes)" % ring_bytes)
		_check(int(mem_pb.call("get_music_underruns")) == 0,
			"producer staying ahead leaves no underrun (%d)" % int(mem_pb.call("get_music_underruns")))
		var starved = ClassDB.instantiate("TamakiHitStream")
		starved.call("set_music_stream", 48000, 1.0)
		var starved_pb = starved.instantiate_playback()
		starved_pb.call("start_offline", 0.0)
		starved_pb.call("render_offline", 4800)
		_check(int(starved_pb.call("get_music_underruns")) > 0,
			"an empty ring fills silence and counts an underrun")
		# 原生循环：生产者每圈推恰好 len 帧，播放头越过曲长也不停，第 2/3 圈逐字节相同。
		var loop_stream = ClassDB.instantiate("TamakiHitStream")
		loop_stream.call("set_music_stream", 48000, 0.25)
		loop_stream.call("set_loop", true)
		var lap := _write_stereo_pcm(0.25, 48000, 440.0, 0.2)
		var loop_pb = loop_stream.instantiate_playback()
		loop_pb.call("start_offline", 0.0)
		var loop_gen := int(loop_stream.call("get_music_stream_generation"))
		var laps: Array[PackedByteArray] = []
		for n in 3:
			var off := 0
			while off < lap.size():
				var accepted := int(loop_stream.call("push_music_pcm", lap.slice(off), loop_gen))
				if accepted <= 0:
					break
				off += accepted * 4
			laps.append(loop_pb.call("render_offline", 12000))
		_check(lap.size() == 12000 * 4, "one loop lap is exactly 0.25s of PCM")
		_check(int(loop_pb.call("get_playhead_frames")) == 36000,
			"looped playhead keeps counting past the stream length (got %d)" % int(loop_pb.call("get_playhead_frames")))
		_check(bool(loop_pb.call("is_playing")), "loop keeps _is_playing() true past the length")
		_check(int(loop_pb.call("get_music_underruns")) == 0,
			"loop producer keeping one lap ahead leaves no underrun")
		_check(_pcm_peak(laps[2]) > 0.05, "looped laps are not silence")
		_check(laps[1] == laps[2], "looped laps render byte-identical audio")
		var loop_lookahead := int(round(float(loop_pb.call("get_limiter_lookahead_ms")) * 0.001 * 48000.0))
		_check(laps[0].slice(loop_lookahead * 4) == laps[1].slice(loop_lookahead * 4),
			"first and second laps match after the limiter lookahead")
		var no_loop = ClassDB.instantiate("TamakiHitStream")
		no_loop.call("set_music_stream", 48000, 0.25)
		var no_loop_pb = no_loop.instantiate_playback()
		no_loop_pb.call("start_offline", 0.0)
		no_loop.call("push_music_pcm", lap, int(no_loop.call("get_music_stream_generation")))
		no_loop_pb.call("render_offline", 12000)
		var after_end: PackedByteArray = no_loop_pb.call("render_offline", 4800)
		_check(not bool(no_loop_pb.call("is_playing")),
			"without the loop flag the stream still stops at its length")
		_check(_pcm_peak(after_end) < 1e-6, "past-the-end render without loop is silence")
		# tempo（WSOLA）：非 1× 改变时长、音高不变；rate=1 走原旁路。
		var tempo_tone := _write_stereo_pcm(2.0, 48000, 440.0, 0.5)
		var tempo_one := _render_stream_rate(tempo_tone, 1.0, 24000, 800)
		var tempo_one_alt := _render_stream_rate(tempo_tone, 1.0, 24000, 512)
		var tempo_one_whole := _render_stream_rate(tempo_tone, 1.0, 24000, 4096)
		_check(tempo_one.size() == 24000 * 4 and _pcm_peak(tempo_one) > 0.3,
			"tempo rate=1 renders the tone")
		_check(tempo_one == tempo_one_alt and tempo_one == tempo_one_whole,
			"tempo rate=1 bypass is independent of render block size")
		_check(_peak_hz(tempo_one, 4096, 4000, 48000.0, 380.0, 500.0, 2.0) == 440.0,
			"tempo rate=1 keeps the 440Hz pitch")
		for tempo_rate in [0.75, 1.5]:
			var tempo_pcm := _render_stream_rate(tempo_tone, tempo_rate, 24000, 800)
			var tempo_alt := _render_stream_rate(tempo_tone, tempo_rate, 24000, 512)
			var tempo_peak := _peak_hz(tempo_pcm, 4096, 4000, 48000.0, 380.0, 500.0, 2.0)
			_check(_pcm_peak(tempo_pcm) > 0.2, "tempo %.2fx is not silence" % tempo_rate)
			_check(absf(tempo_peak - 440.0) <= 440.0 * 0.02,
				"tempo %.2fx keeps the pitch at 440Hz (peak %.0fHz)" % [tempo_rate, tempo_peak])
			_check(tempo_pcm == tempo_alt,
				"tempo %.2fx is independent of render block size" % tempo_rate)
			_check(tempo_pcm == _render_stream_rate(tempo_tone, tempo_rate, 24000, 800),
				"tempo %.2fx render is deterministic" % tempo_rate)
		# 非 1× 的结尾按“源时长 / rate”判停；0.75× 不能在源 100% 处（输出 2.0s）提前静音。
		var tempo_long := _render_stream_rate(tempo_tone, 0.75, 120000, 4800)
		_check(tempo_long.size() == 120000 * 4
			and _pcm_rms(tempo_long, 117600, 120000) > 0.05,
			"tempo 0.75x keeps playing past the source length in output time")
		# seek：清掉旧源历史与 OLA 尾，前 50ms 不能再出现旧内容。
		var seek_stream = ClassDB.instantiate("TamakiHitStream")
		seek_stream.call("set_music_stream", 48000, 2.0)
		var seek_gen := int(seek_stream.call("get_music_stream_generation"))
		seek_stream.call("push_music_pcm", _write_stereo_pcm(1.0, 48000, 220.0, 0.5), seek_gen)
		var seek_pb = seek_stream.instantiate_playback()
		seek_pb.call("start_offline", 0.0)
		seek_pb.call("render_offline", 24000, 0.75)
		seek_stream.call("reset_music_stream")
		seek_gen = int(seek_stream.call("get_music_stream_generation"))
		seek_stream.call("push_music_pcm", _write_stereo_pcm(1.0, 48000, 880.0, 0.5), seek_gen)
		seek_pb.call("start_offline", 0.0)
		var seek_after: PackedByteArray = seek_pb.call("render_offline", 2400, 0.75)
		_check(_peak_hz(seek_after, 2048, 0, 48000.0, 850.0, 910.0, 2.0) == 880.0,
			"tempo seek starts on the new content")
		_check(_dft_mag(seek_after, 2048, 0, 48000.0, 220.0)
				< _dft_mag(seek_after, 2048, 0, 48000.0, 880.0) * 0.2,
			"tempo seek leaves no old WSOLA history")
		# underrun：空环补静音、计数，但输出时间轴照常前进；随后推数据能恢复出声。
		var ws_starved = ClassDB.instantiate("TamakiHitStream")
		ws_starved.call("set_music_stream", 48000, 1.0)
		var ws_starved_pb = ws_starved.instantiate_playback()
		ws_starved_pb.call("start_offline", 0.0)
		ws_starved_pb.call("render_offline", 4800, 0.75)
		_check(int(ws_starved_pb.call("get_music_underruns")) > 0,
			"tempo underrun fills silence and counts")
		ws_starved.call("push_music_pcm", _write_stereo_pcm(0.5, 48000, 440.0, 0.5),
			int(ws_starved.call("get_music_stream_generation")))
		var ws_recovered: PackedByteArray = ws_starved_pb.call("render_offline", 4800, 0.75)
		_check(_pcm_peak(ws_recovered) > 0.05, "tempo resumes after an underrun")
		_check(int(ws_starved_pb.call("get_playhead_frames")) == 9600,
			"tempo underrun keeps the output timeline (got %d)" % int(ws_starved_pb.call("get_playhead_frames")))
		# Master 前瞻限幅：正常音量只延迟 lookahead，满幅叠加不越过 1.0。
		var quiet = ClassDB.instantiate("TamakiHitStream")
		quiet.call("set_music", _write_stereo_pcm(1.0, 48000, 220.0), 48000)
		var quiet_pb = quiet.instantiate_playback()
		quiet_pb.call("start_offline", 0.0)
		var lookahead := int(round(float(quiet_pb.call("get_limiter_lookahead_ms")) * 0.001 * 48000.0))
		var quiet_pcm := PackedByteArray()
		for i in 8:
			quiet_pcm.append_array(quiet_pb.call("render_offline", 800))
		var quiet_diff := 0.0
		for n in range(lookahead, 6000):
			var expect := sin(TAU * 220.0 * float(n - lookahead) / 48000.0) * 0.25
			quiet_diff = maxf(quiet_diff,
				absf(float(quiet_pcm.decode_s16(n * 4)) / 32768.0 - expect))
		_check(lookahead > 0, "limiter reports a non-zero lookahead (%d frames)" % lookahead)
		_check(quiet_diff < 0.01, "quiet mix is unchanged apart from lookahead (diff=%.4f)" % quiet_diff)
		var loud = ClassDB.instantiate("TamakiHitStream")
		loud.call("set_music", _write_stereo_pcm(1.0, 48000, 220.0, 1.0), 48000)
		loud.call("set_sample", 0, _write_tone_pcm(1.0, 1.0), 48000)
		var loud_pb = loud.instantiate_playback()
		loud_pb.call("start_offline", 0.0)
		loud.call("push_hit_at", 0, 0.0, 1.0, 1.0)
		var loud_pcm: PackedByteArray = loud_pb.call("render_offline", 9600)
		var loud_peak := 0.0
		var i2 := 0
		while i2 + 3 < loud_pcm.size():
			loud_peak = maxf(loud_peak, absf(float(loud_pcm.decode_s16(i2)) / 32768.0))
			loud_peak = maxf(loud_peak, absf(float(loud_pcm.decode_s16(i2 + 2)) / 32768.0))
			i2 += 4
		_check(loud_peak <= 1.0 and loud_peak > 0.9,
			"full-scale music plus hit never exceeds 1.0 (peak=%.3f)" % loud_peak)
		# 效果链：300Hz 二阶低通 + duck 包络（统一混音末级、限幅之前）。
		var dry_sine = ClassDB.instantiate("TamakiHitStream")
		dry_sine.call("set_music", _write_stereo_pcm(1.0, 48000, 1000.0, 0.5), 48000)
		var dry_sine_pb = dry_sine.instantiate_playback()
		dry_sine_pb.call("start_offline", 0.0)
		var dry_sine_pcm: PackedByteArray = dry_sine_pb.call("render_offline", 9600)
		var wet_sine = ClassDB.instantiate("TamakiHitStream")
		wet_sine.call("set_music", _write_stereo_pcm(1.0, 48000, 1000.0, 0.5), 48000)
		var wet_sine_pb = wet_sine.instantiate_playback()
		wet_sine_pb.call("start_offline", 0.0)
		wet_sine_pb.call("set_lowpass", 300.0, 0.7071)
		var wet_sine_pcm: PackedByteArray = wet_sine_pb.call("render_offline", 9600)
		var dry_rms := _pcm_rms(dry_sine_pcm, 4800, 9600)
		var wet_rms := _pcm_rms(wet_sine_pcm, 4800, 9600)
		var sine_drop_db := 20.0 * log(maxf(1e-9, dry_rms) / maxf(1e-9, wet_rms)) / log(10.0)
		print("lowpass 1kHz sine @300Hz: %.1f dB (dry %.4f -> wet %.4f)" % [
			sine_drop_db, dry_rms, wet_rms])
		_check(sine_drop_db > 15.0 and sine_drop_db < 26.0,
			"300 Hz lowpass attenuates a 1 kHz sine by %.1f dB" % sine_drop_db)
		# 方波：基频在 cutoff 之上，三次以上谐波应该几乎消失。
		var dry_square = ClassDB.instantiate("TamakiHitStream")
		dry_square.call("set_music", _write_square_pcm(1.0, 48000, 1000.0, 0.4), 48000)
		var dry_square_pb = dry_square.instantiate_playback()
		dry_square_pb.call("start_offline", 0.0)
		dry_square_pb.call("render_offline", 9600)
		var dry_amps: PackedFloat32Array = dry_square_pb.call("get_amplitudes")
		var wet_square = ClassDB.instantiate("TamakiHitStream")
		wet_square.call("set_music", _write_square_pcm(1.0, 48000, 1000.0, 0.4), 48000)
		var wet_square_pb = wet_square.instantiate_playback()
		wet_square_pb.call("start_offline", 0.0)
		wet_square_pb.call("set_lowpass", 300.0, 0.7071)
		wet_square_pb.call("render_offline", 9600) # 覆盖 15ms 接入斜坡 + 5ms 限幅延迟
		var wet_amps: PackedFloat32Array = wet_square_pb.call("get_amplitudes")
		var hf_dry := _band_energy(dry_amps, 2000.0, 24000.0)
		var hf_wet := _band_energy(wet_amps, 2000.0, 24000.0)
		var hf_drop_db := 20.0 * log(maxf(1e-9, hf_dry) / maxf(1e-9, hf_wet)) / log(10.0)
		print("lowpass 1kHz square @300Hz: >2kHz energy %.1f dB (%.4f -> %.4f)" % [
			hf_drop_db, hf_dry, hf_wet])
		_check(hf_drop_db > 20.0,
			"300 Hz lowpass removes the square harmonics above 2 kHz (%.1f dB)" % hf_drop_db)
		# 旁路：cutoff=0 / nyquist-1 与完全不接滤波器逐字节相同。
		for cutoff in [0.0, -50.0, 23999.0]:
			var bypass = ClassDB.instantiate("TamakiHitStream")
			bypass.call("set_music", _write_stereo_pcm(1.0, 48000, 1000.0, 0.5), 48000)
			var bypass_pb = bypass.instantiate_playback()
			bypass_pb.call("start_offline", 0.0)
			bypass_pb.call("set_lowpass", cutoff)
			_check((bypass_pb.call("render_offline", 9600) as PackedByteArray) == dry_sine_pcm,
				"lowpass bypass (cutoff=%.0f) is byte-identical to no filter" % cutoff)
		# 关掉低通后（15ms 平滑结束）的尾部也回到逐字节相同的干声。
		var dry_long = ClassDB.instantiate("TamakiHitStream")
		dry_long.call("set_music", _write_stereo_pcm(1.0, 48000, 1000.0, 0.5), 48000)
		var dry_long_pb = dry_long.instantiate_playback()
		dry_long_pb.call("start_offline", 0.0)
		var dry_long_pcm: PackedByteArray = dry_long_pb.call("render_offline", 24000)
		var toggle = ClassDB.instantiate("TamakiHitStream")
		toggle.call("set_music", _write_stereo_pcm(1.0, 48000, 1000.0, 0.5), 48000)
		var toggle_pb = toggle.instantiate_playback()
		toggle_pb.call("start_offline", 0.0)
		toggle_pb.call("set_lowpass", 300.0, 0.7071)
		toggle_pb.call("render_offline", 9600)
		toggle_pb.call("set_lowpass", 0.0)
		var toggle_tail: PackedByteArray = toggle_pb.call("render_offline", 14400)
		# 关掉后经过 15ms 斜坡 + 5ms 限幅延迟，后 100ms 应与干声逐字节相同。
		_check(toggle_tail.slice(toggle_tail.size() - 4800 * 4)
				== dry_long_pcm.slice(dry_long_pcm.size() - 4800 * 4),
			"disabling the lowpass returns to byte-identical dry audio")
		# duck：音量 0.25 + 300Hz 同时插值，进入/恢复过程相邻采样差不超过一个正弦的斜率。
		var duck_stream = ClassDB.instantiate("TamakiHitStream")
		duck_stream.call("set_music", _write_stereo_pcm(2.0, 48000, 1000.0, 0.5), 48000)
		var duck_pb = duck_stream.instantiate_playback()
		duck_pb.call("start_offline", 0.0)
		var duck_pre: PackedByteArray = duck_pb.call("render_offline", 4800)
		duck_pb.call("duck", 0.25, 300.0, 100.0, 500.0)
		var duck_attack: PackedByteArray = duck_pb.call("render_offline", 12000)
		var duck_held: PackedByteArray = duck_pb.call("render_offline", 4800)
		var duck_db := 20.0 * log(maxf(1e-9, _pcm_rms(duck_held, 0, 4800))
			/ maxf(1e-9, _pcm_rms(duck_pre, 0, 4800))) / log(10.0)
		print("duck level: %.1f dB (target volume 0.25 + 300Hz lowpass)" % duck_db)
		_check(duck_db < -25.0, "duck drops the tone by %.1f dB" % duck_db)
		_check(is_equal_approx(float(duck_pb.call("get_duck_volume")), 0.25),
			"duck reports the target volume")
		var attack_step := _pcm_max_delta(duck_attack)
		_check(attack_step < 0.12, "duck attack has no click (max step %.3f)" % attack_step)
		duck_pb.call("unduck", 500.0)
		var duck_release: PackedByteArray = duck_pb.call("render_offline", 30000)
		var release_step := _pcm_max_delta(duck_release)
		_check(release_step < 0.12, "duck release has no click (max step %.3f)" % release_step)
		_check(is_equal_approx(float(duck_pb.call("get_duck_volume")), 1.0),
			"unduck restores the target volume")
		# 暂停→恢复：暂停不推进播放头，恢复后接着上一帧走，接缝处没有台阶。
		var paused_pb = duck_stream.instantiate_playback()
		paused_pb.call("start_offline", 0.0)
		paused_pb.call("set_lowpass", 300.0, 0.7071)
		paused_pb.call("render_offline", 4800)
		paused_pb.call("duck", 0.25, 300.0, 100.0, 500.0)
		var before_pause: PackedByteArray = paused_pb.call("render_offline", 4800)
		paused_pb.call("unduck", 500.0) # 暂停期间只改目标，不渲染
		var after_pause: PackedByteArray = paused_pb.call("render_offline", 4800)
		var seam := before_pause.slice(before_pause.size() - 400) \
			+ after_pause.slice(0, 400)
		_check(_pcm_max_delta(seam) < 0.12,
			"pause/resume resumes without a step (max step %.3f)" % _pcm_max_delta(seam))
		# 采样声像：等功率，pan=0 与旧四参数调用逐字节相同。
		var pan_modes := [-1.0, 1.0, 0.0]
		for pan in pan_modes:
			var panned = ClassDB.instantiate("TamakiHitStream")
			panned.call("set_sample", 0, _write_tone_pcm(0.2, 0.8), 48000)
			var panned_pb = panned.instantiate_playback()
			panned_pb.call("start_offline", 0.0)
			panned.call("push_hit_at", 0, 0.0, 1.0, 1.0, pan)
			var panned_pcm: PackedByteArray = panned_pb.call("render_offline", 4800)
			var peak_l := 0.0
			var peak_r := 0.0
			var pi := 0
			while pi + 3 < panned_pcm.size():
				peak_l = maxf(peak_l, absf(float(panned_pcm.decode_s16(pi)) / 32768.0))
				peak_r = maxf(peak_r, absf(float(panned_pcm.decode_s16(pi + 2)) / 32768.0))
				pi += 4
			if pan < 0.0:
				_check(peak_r < 1e-5 and peak_l > 0.1, "pan=-1 silences the right channel")
			elif pan > 0.0:
				_check(peak_l < 1e-5 and peak_r > 0.1, "pan=+1 silences the left channel")
			else:
				_check(absf(peak_l - peak_r) < 1e-6 and peak_l > 0.1, "pan=0 keeps both channels")
				var legacy_pan = ClassDB.instantiate("TamakiHitStream")
				legacy_pan.call("set_sample", 0, _write_tone_pcm(0.2, 0.8), 48000)
				var legacy_pb = legacy_pan.instantiate_playback()
				legacy_pb.call("start_offline", 0.0)
				legacy_pan.call("push_hit_at", 0, 0.0, 1.0, 1.0)
				var legacy_pcm: PackedByteArray = legacy_pb.call("render_offline", 4800)
				_check(panned_pcm == legacy_pcm, "pan=0 is byte-identical to the 4-argument call")
		# FFT 振幅/频谱（对齐 lazer 的每块电平 + 256 频段语义）。
		var spectrum = ClassDB.instantiate("TamakiHitStream")
		spectrum.call("set_music", _write_stereo_pcm(1.0, 48000, 1000.0, 0.5), 48000)
		var spectrum_pb = spectrum.instantiate_playback()
		spectrum_pb.call("start_offline", 0.0)
		spectrum_pb.call("render_offline", 2048)
		var amps: PackedFloat32Array = spectrum_pb.call("get_amplitudes")
		var best_band := 0
		for band in range(2, amps.size()):
			if amps[band] > amps[2 + best_band]:
				best_band = band - 2
		_check(amps.size() == 258, "amplitudes expose L/R plus 256 bands (got %d)" % amps.size())
		_check(absf(amps[0] - 0.5) < 0.05 and absf(amps[1] - 0.5) < 0.05,
			"L/R peaks follow the 1 kHz tone (%.3f/%.3f)" % [amps[0], amps[1]])
		_check(absi(best_band - 10) <= 1,
			"1 kHz lands in the matching band %d/256" % best_band)
		var half_spectrum = ClassDB.instantiate("TamakiHitStream")
		half_spectrum.call("set_music", _write_stereo_pcm(1.0, 48000, 1000.0, 0.25), 48000)
		var half_pb = half_spectrum.instantiate_playback()
		half_pb.call("start_offline", 0.0)
		half_pb.call("render_offline", 2048)
		var half_amps: PackedFloat32Array = half_pb.call("get_amplitudes")
		_check(absf(half_amps[2 + best_band] / maxf(1e-6, amps[2 + best_band]) - 0.5) < 0.06,
			"half amplitude halves the band magnitude")
		var silent_spectrum = ClassDB.instantiate("TamakiHitStream")
		var silent_pb = silent_spectrum.instantiate_playback()
		silent_pb.call("start_offline", 0.0)
		silent_pb.call("render_offline", 2048)
		var silent_amps: PackedFloat32Array = silent_pb.call("get_amplitudes")
		var silent_sum := 0.0
		for value in silent_amps:
			silent_sum += absf(value)
		_check(silent_sum < 1e-6, "silence reports zero level and zero bands")
		if MediaIO.has_ffmpeg():
			# 导出路径：默认就是统一混音；同一份回放两次导出字节相同，长度恰好覆盖视频时长。
			_check(AudioMix.export_setting() == "engine", "export defaults to the unified mixer")
			var music_path := ProjectSettings.globalize_path("user://mix_test_music.wav")
			var music_file := FileAccess.open(music_path, FileAccess.WRITE)
			music_file.store_buffer(AudioMix.wav_bytes(_write_stereo_pcm(1.0, 48000, 220.0), 48000))
			music_file.close()
			var events := [{"t": 100.0, "k": "don", "p": 1.0},
				{"t": 450.0, "k": "bell", "p": 1.0}]
			var out_a := ProjectSettings.globalize_path("user://mix_a.wav")
			var out_b := ProjectSettings.globalize_path("user://mix_b.wav")
			var ok_a: bool = AudioMix.render_wav(music_path, events, 0.0, 1000.0, 0.0, 60, out_a)
			var ok_b: bool = AudioMix.render_wav(music_path, events, 0.0, 1000.0, 0.0, 60, out_b)
			_check(ok_a and ok_b, "engine export renders a wav")
			if ok_a and ok_b:
				var bytes_a := FileAccess.get_file_as_bytes(out_a)
				var bytes_b := FileAccess.get_file_as_bytes(out_b)
				_check(bytes_a.size() == 44 + 48000 * 4,
					"exported wav covers exactly the video span (%d bytes)" % bytes_a.size())
				_check(bytes_a == bytes_b, "same replay exports byte-identical wav")
			for path in [music_path, out_a, out_b]:
				DirAccess.remove_absolute(path)
			# 循环解码：-ss/-t 解出的区间必须与整段解码同偏移逐字节相同；反复喂同一份字节，
			# 第 2/3 圈（限幅状态稳定后）逐字节一致。
			var loop_src := ProjectSettings.globalize_path("user://loop_src.wav")
			var loop_file := FileAccess.open(loop_src, FileAccess.WRITE)
			loop_file.store_buffer(AudioMix.wav_bytes(_write_stereo_pcm(2.0, 48000, 123.0, 0.4), 48000))
			loop_file.close()
			var full_pcm := AudioMix.decode_stereo(loop_src, 48000)
			var part_pcm := AudioMix.decode_range(loop_src, 48000, 0.5, 0.25)
			_check(part_pcm.size() == 12000 * 4,
				"loop range decodes exactly round(len*rate) frames (%d)" % part_pcm.size())
			_check(part_pcm == full_pcm.slice(24000 * 4, 36000 * 4),
				"PCM loop range is sample-exact against a full decode")
			# OGG 的 -ss 也必须是采样式精确：否则区间循环的第一帧会偏。
			var loop_ogg := ProjectSettings.globalize_path("user://loop_src.ogg")
			OS.execute(MediaIO.exe(), ["-hide_banner", "-loglevel", "error", "-y", "-i", loop_src,
				"-c:a", "libvorbis", loop_ogg], [], true, false)
			if FileAccess.file_exists(loop_ogg):
				var ogg_full := AudioMix.decode_stereo(loop_ogg, 48000)
				var ogg_part := AudioMix.decode_range(loop_ogg, 48000, 0.5, 0.25)
				_check(ogg_part == ogg_full.slice(24000 * 4, 36000 * 4),
					"OGG loop range is sample-exact against a full decode")
			else:
				print("ffmpeg has no vorbis encoder; OGG loop seek assertion skipped")
			var decoder_stream = ClassDB.instantiate("TamakiHitStream")
			decoder_stream.call("set_music_stream", 48000, 0.25)
			decoder_stream.call("set_loop", true)
			var decoder_pb = decoder_stream.instantiate_playback()
			decoder_pb.call("start_offline", 0.0)
			var decoder := AudioMix.StreamDecoder.new()
			var started: bool = decoder.start_loop(decoder_stream, loop_src, 48000, 0.5, 0.25)
			_check(started, "loop decoder starts")
			var decoded_laps: Array[PackedByteArray] = []
			# 第一圈前先等区间解码进内存（ffmpeg 冷启动约 50–300ms）。
			await create_timer(0.6).timeout
			for n in 3:
				decoded_laps.append(decoder_pb.call("render_offline", 12000))
				await create_timer(0.1).timeout
			decoder.stop()
			_check(int(decoder_pb.call("get_playhead_frames")) == 36000,
				"loop decoder keeps the playhead monotonic across laps")
			_check(_pcm_peak(decoded_laps[1]) > 0.05 and decoded_laps[1] == decoded_laps[2],
				"decoder feeds identical bytes every lap")
			_check(int(decoder_pb.call("get_music_underruns")) == 0,
				"loop decoder keeps the ring fed")
			for path in [loop_src, loop_ogg]:
				DirAccess.remove_absolute(path)
		# AUTO 预排走公共 play_at/_pump_sfx：0.5s 的目标必须在原生层响一次。
		playtest._sfx.set_native_enabled(true)
		if await playtest._sfx.ensure_native_ready():
			var auto_native = playtest._sfx.get_native_stream(5.0)
			var auto_player := AudioStreamPlayer.new()
			auto_player.bus = "SFX"
			auto_player.stream = auto_native
			root.add_child(auto_player)
			playtest._hit_player = auto_player
			playtest._sfx.set_external_playback(true)
			await process_frame
			auto_player.play(0.0)
			capture.clear_buffer()
			playtest._sfx_pre_scheduled = true
			playtest._sfx_anchor_ms = 0.0
			playtest._sfx_anchor_sec = 0.0
			playtest._sfx_events = [{"ms": 500.0, "kind": "don", "pitch": 1.0}]
			playtest._sfx_event_cursor = 0
			playtest._sfx_pump_cooldown = 0
			playtest._pump_sfx(0.0)
			await create_timer(0.7).timeout
			_check(_capture_peak(capture) > 0.001, "AUTO pre-scheduled hit reaches SFX bus")
			# --audio-debug 的 CSV：手动置位后调一次 tick，确认两个播放头的帧数都写出来了。
			playtest._audio = auto_player
			playtest._audio_debug = true
			playtest._audio_debug_last_ms = 0
			playtest._debug_audio_tick()
			var debug_csv := FileAccess.open("user://audio_debug.csv", FileAccess.READ)
			var rows: PackedStringArray = debug_csv.get_as_text().split("\n", false) if debug_csv != null else []
			_check(rows.size() == 2 and String(rows[0]).begins_with("t_ms,hit_frames,bgm_frames"),
				"audio-debug csv records hit and bgm frames")
			playtest._audio = null
			playtest._audio_debug = false
			playtest._audio_debug_file = null
			DirAccess.remove_absolute(ProjectSettings.globalize_path("user://audio_debug.csv"))
			playtest._sfx_pre_scheduled = false
			playtest._hit_player = null
			playtest._sfx.set_external_playback(false)
			auto_player.free()
			# 统一混音的实机路径（无头 Dummy 驱动）：一个播放器、一个计数器；
			# 设备切换重锚后仍在放，不能崩。
			if MediaIO.has_ffmpeg():
				var live_music := ProjectSettings.globalize_path("user://unified_live.wav")
				var live_file := FileAccess.open(live_music, FileAccess.WRITE)
				live_file.store_buffer(AudioMix.wav_bytes(_write_stereo_pcm(3.0, 48000, 220.0), 48000))
				live_file.close()
				var live_chart := DemoChart.make_empty({"bpm": 120.0, "audio": live_music})
				live_chart.notes.clear()
				var live_note := Note.new("tap", 1.0, 90.0, 60.0)
				live_note.id = 1
				live_chart.notes.append(live_note)
				ProjectSettings.set_setting("audio/engine", "unified")
				playtest._sfx.set_native_enabled(true)
				# 本用例前面把 Playtest 的 _process 关了；这里要让它自己走时钟。
				playtest.set_process(true)
				playtest.setup(live_chart, 0.0, "")
				# 时间轴从负拍起跑：前奏静音要等谱面走到音频 0 秒才 play()。
				await create_timer(2.4).timeout
				_check(playtest._unified, "unified engine engages when enabled")
				_check(playtest._audio != null and playtest._audio == playtest._hit_player,
					"unified mode has a single playback head")
				_check(playtest._audio != null and playtest._audio.stream != null
						and playtest._audio.stream == playtest._sfx._native_stream,
					"unified BGM and hits come from one TamakiHitPlayback")
				if playtest._audio != null:
					var live_pb = playtest._audio.get_stream_playback()
					var f0 := int(live_pb.call("get_mix_frames")) if live_pb != null else -1
					await create_timer(0.4).timeout
					var live_pb2 = playtest._audio.get_stream_playback()
					var f1 := int(live_pb2.call("get_mix_frames")) if live_pb2 != null else -1
					_check(f0 >= 0 and f1 > f0,
						"unified live mix advances one frame counter (%d -> %d)" % [f0, f1])
					# 同一个播放头：BGM 与打击音的帧数不可能分叉（Δ≡0）。
					var one_pos := float(live_pb2.call("get_playback_position"))
					_check(absi(int(round(one_pos * float(AudioServer.get_mix_rate()))) - f1) <= 1,
						"unified BGM and hits share one frame counter (Δ=0)")
					if playtest._sfx._native_stream != null:
						var resident := int(playtest._sfx._native_stream.call("get_music_resident_bytes"))
						var underruns := int(live_pb2.call("get_music_underruns")) if live_pb2 != null else -1
						print("unified streaming: resident=%d underruns=%d" % [resident, underruns])
						_check(resident > 0 and resident <= 2 * 1024 * 1024,
							"unified live BGM streams through a bounded ring (%d bytes)" % resident)
						_check(underruns >= 0 and underruns <= 2,
							"unified live BGM keeps up with the ring (underruns=%d)" % underruns)
					playtest._on_audio_device_changed("Default")
					await create_timer(0.3).timeout
					_check(playtest._audio != null and playtest._audio.playing,
						"device change re-anchors unified playback without crashing")
					playtest._audio.stop()
				playtest.set_process(false)
				ProjectSettings.set_setting("audio/engine", "unified")
				DirAccess.remove_absolute(live_music)
			else:
				_check(true, "unified live path skipped (needs ffmpeg)")
		# 编辑器设备切换：按最后听到的拍重排音源，并重开延迟窗口。
		app.set_chart(ev_chart, "", false)
		editor._playing = true
		editor._seeking = false
		editor._audio.stream = editor._sfx._streams["don"]
		editor._play_clock.start(0.0, Time.get_ticks_usec())
		editor._play_clock.update(Time.get_ticks_usec(), true, 0.0, 0.0, 0.02, 0.0)
		editor._play_clock._latency_frozen = true
		editor._audio.play(0.0)
		app.set_playhead(1.0)
		editor._on_audio_device_changed("Default")
		_check(not editor._play_clock._latency_frozen,
			"editor device switch reopens the latency window")
		_check(not editor._play_clock.anchored, "editor device switch reanchors the clock")
		_check(is_equal_approx(editor._play_start_chart_ms, ev_chart.timing.beat_to_chart_ms(1.0)),
			"editor device switch rebases to the last heard beat")
		_check(editor._audio.playing, "editor device switch restarts playback")
		editor._audio.stop()
		editor._playing = false
		# 编辑器播放：按 1 秒窗口预排，同拍不重复；seek 清游标并清掉旧预排。
		editor._sfx.set_native_enabled(true)
		if await editor._sfx.ensure_native_ready():
			app.set_chart(ev_chart, "", false)
			editor._build_sfx_events()
			editor._sfx_event_index = 0
			editor._sfx_last_beat = -INF
			editor._playing = true
			editor._seeking = false
			editor._audio.stream = editor._sfx._streams["don"]
			editor._audio.play(0.0)
			_check(editor._audio.playing, "editor audio is running for preschedule")
			var beat_now := 1.0
			var horizon_ms: float = ev_chart.timing.beat_to_chart_ms(beat_now) + editor.SFX_PREROLL_MS
			var expected_index := 0
			for event in editor._sfx_events:
				if float(event["beat"]) <= beat_now + 0.0001 \
						or ev_chart.timing.beat_to_chart_ms(float(event["beat"])) <= horizon_ms:
					expected_index += 1
			editor._fire_editor_sfx(beat_now)
			_check(editor._sfx_event_index == expected_index and expected_index > editor._first_sfx_event(beat_now),
				"editor playback preschedules events up to 1s ahead")
			_check(editor._sfx._native_player != null and editor._sfx._native_player.playing,
				"editor preschedule drives the native player")
			var after_pre: int = editor._sfx_event_index
			editor._fire_editor_sfx(beat_now)
			_check(editor._sfx_event_index == after_pre, "editor preschedule never duplicates a beat")
			var last_at := -INF
			for event in editor._sfx_events:
				var event_at: float = editor.editor_sfx_sec(float(event["beat"]), ev_chart.timing, ev_chart.offset_ms)
				_check(event_at >= last_at, "editor prescheduled at_sec is monotonic")
				last_at = event_at
			var resets_before: int = editor._sfx.native_resets
			editor._rebase_playback(4.0)
			_check(editor._sfx_event_index == editor._first_sfx_event(4.0),
				"editor seek clears the prescheduled cursor")
			_check(editor._sfx.native_resets > resets_before, "editor seek re-anchors the native layer")
			editor._audio.stop()
			editor._playing = false
			# seek 必须清共享 sched 环：新位置拉起后，旧位置排进去的未来事件不能响。
			editor._sfx.seek_native(0.0)
			await create_timer(0.05).timeout
			editor._sfx.play_at("don", 0.5)
			var stale_before: int = editor._sfx.native_resets
			editor._sfx.seek_native(0.0)
			_check(editor._sfx.native_resets > stale_before, "editor seek counts a native reset")
			# 先等 reset 在音频线程落地，再清 capture；0.5s 的旧事件若没被清掉会在下面响。
			await create_timer(0.1).timeout
			capture.clear_buffer()
			await create_timer(0.6).timeout
			_check(_capture_peak(capture) < 0.001, "editor seek drops stale pre-scheduled hits")
			editor._sfx.stop_native()
			editor._sfx.set_native_enabled(false)
		else:
			_check(true, "editor native layer unavailable; preschedule skipped")
	else:
		_check(true, "native hit layer unavailable; fallback path only")
	AudioServer.remove_bus_effect(bus, 0)
	playtest.free()
	editor.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(fixture))
	print("SFX playback: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)

## 无头/Dummy 音频按缓冲周期出帧，固定等 0.2s 会抖；等到真的出帧为止。
func _await_peak(capture: AudioEffectCapture, timeout_sec := 1.0) -> float:
	var waited := 0.0
	while waited < timeout_sec:
		await create_timer(0.05).timeout
		waited += 0.05
		var peak := _capture_peak(capture)
		if peak > 0.001:
			return peak
	return 0.0


## 原生 playback 的采样计数；没有扩展/playback 时返回 -1。
func _playhead_frames(player: AudioStreamPlayer) -> int:
	var playback := player.get_stream_playback()
	if playback == null or not playback.has_method("get_playhead_frames"):
		return -1
	return int(playback.call("get_playhead_frames"))


## 等计数回退到 threshold 以下（reset/seek 在音频线程的下一个 block 生效）。
func _await_frames_below(player: AudioStreamPlayer, threshold: int) -> bool:
	for i in 60:
		await process_frame
		if _playhead_frames(player) < threshold:
			return true
	return false


## 池是轮转的，_index 会一直涨；不能用 _index - 1 直接当下标。
func _last_player(sfx: HitSfx) -> AudioStreamPlayer:
	return sfx.last_player


func _capture_peak(capture: AudioEffectCapture) -> float:
	var peak := 0.0
	for frame in capture.get_buffer(capture.get_frames_available()):
		peak = maxf(peak, maxf(absf(frame.x), absf(frame.y)))
	return peak


func _write_test_pcm() -> PackedByteArray:
	var rate := 48000
	var frames := int(rate * 0.05)
	var data := PackedByteArray()
	data.resize(frames * 2)
	for i in frames:
		var t := float(i) / float(rate)
		var sample := sin(TAU * 1000.0 * t) * exp(-t * 200.0) * 0.6
		data.encode_s16(i * 2, int(clampf(sample, -1.0, 1.0) * 32767.0))
	return data


## 同一采样同时砸 voices 声（每路 0.1 gain），返回这段的峰值。
func _chord_peak(stream, player: AudioStreamPlayer, capture: AudioEffectCapture, voices: int) -> float:
	capture.clear_buffer()
	var at := maxf(0.2, player.get_playback_position() + 0.05)
	for i in voices:
		stream.call("push_hit_at", 0, at, 1.0, 0.1)
	await create_timer(0.5).timeout
	return _capture_peak(capture)


## 24k 方波状 [0, +1, 0, -1]：48k 输出 step=0.5，可区分线性插值与最近邻。
## 离线渲染指定帧序列：同一个 stream 新建 playback，从 0 起播并排一颗打击音。
func _render_offline_chunks(stream, chunks: Array) -> Dictionary:
	var playback = stream.instantiate_playback()
	playback.call("start_offline", 0.0)
	stream.call("push_hit_at", 0, 0.01, 1.0, 0.8)
	var bytes := PackedByteArray()
	for frames in chunks:
		bytes.append_array(playback.call("render_offline", int(frames)))
	return {"bytes": bytes, "frames": int(playback.call("get_mix_frames"))}


## 流式 BGM 以指定 rate 离线渲染固定帧数：先填满 ring（测试数据全部预推），再按 chunk 出帧。
func _render_stream_rate(pcm: PackedByteArray, rate: float, frames: int, chunk: int) -> PackedByteArray:
	var stream = ClassDB.instantiate("TamakiHitStream")
	stream.call("set_music_stream", 48000, 2.0)
	var gen := int(stream.call("get_music_stream_generation"))
	var off := 0
	while off < pcm.size():
		var accepted := int(stream.call("push_music_pcm", pcm.slice(off), gen))
		if accepted <= 0:
			break
		off += accepted * 4
	var playback = stream.instantiate_playback()
	playback.call("start_offline", 0.0)
	var out := PackedByteArray()
	var left := frames
	while left > 0:
		var n := mini(chunk, left)
		out.append_array(playback.call("render_offline", n, rate))
		left -= n
	return out


## 左声道 [start, start+n) 在单频点的 DFT 幅度（够用的峰值检测，不引入 FFT 依赖）。
func _dft_mag(bytes: PackedByteArray, n: int, start: int, rate: float, freq: float) -> float:
	var re := 0.0
	var im := 0.0
	for i in n:
		var idx := (start + i) * 4
		if idx + 3 >= bytes.size():
			break
		var v := float(bytes.decode_s16(idx)) / 32768.0
		var w := TAU * freq * float(i) / rate
		re += v * cos(w)
		im -= v * sin(w)
	return sqrt(re * re + im * im)


## 在 [lo, hi] 内按 step 扫单频 DFT，返回峰值频率。
func _peak_hz(bytes: PackedByteArray, n: int, start: int, rate: float,
		lo: float, hi: float, step: float) -> float:
	var best := lo
	var best_mag := -1.0
	var f := lo
	while f <= hi:
		var mag := _dft_mag(bytes, n, start, rate, f)
		if mag > best_mag:
			best_mag = mag
			best = f
		f += step
	return best


func _pcm_peak(bytes: PackedByteArray) -> float:
	var peak := 0.0
	var i := 0
	while i + 1 < bytes.size():
		peak = maxf(peak, absf(float(bytes.decode_s16(i)) / 32768.0))
		i += 2
	return peak


## 左声道 [from_frame, to_frame) 的 RMS。
func _pcm_rms(bytes: PackedByteArray, from_frame: int, to_frame: int) -> float:
	var sum := 0.0
	var count := 0
	var i := from_frame * 4
	var end := mini(to_frame * 4, bytes.size())
	while i + 3 < end:
		var v := float(bytes.decode_s16(i)) / 32768.0
		sum += v * v
		count += 1
		i += 4
	return sqrt(sum / maxf(1.0, float(count)))


## 相邻采样差（左右声道取大）：爆音/zipper 的判据。
func _pcm_max_delta(bytes: PackedByteArray) -> float:
	var worst := 0.0
	var prev_l := 0.0
	var prev_r := 0.0
	var first := true
	var i := 0
	while i + 3 < bytes.size():
		var l := float(bytes.decode_s16(i)) / 32768.0
		var r := float(bytes.decode_s16(i + 2)) / 32768.0
		if not first:
			worst = maxf(worst, maxf(absf(l - prev_l), absf(r - prev_r)))
		first = false
		prev_l = l
		prev_r = r
		i += 4
	return worst


## 频谱里 [from_hz, to_hz) 的幅度和（频段宽 nyquist/256 = 93.75Hz @48k）。
func _band_energy(amps: PackedFloat32Array, from_hz: float, to_hz: float) -> float:
	var width := 24000.0 / 256.0
	var total := 0.0
	for band in range(2, amps.size()):
		var low := float(band - 2) * width
		if low >= from_hz and low < to_hz:
			total += amps[band] * amps[band]
	return sqrt(total)


## 1kHz 方波 → s16le 立体声交错（奇次谐波，用来量低通对高频的衰减）。
func _write_square_pcm(seconds: float, rate: int, freq: float, amp: float) -> PackedByteArray:
	var frames := int(float(rate) * seconds)
	var data := PackedByteArray()
	data.resize(frames * 4)
	for i in frames:
		var phase := fmod(float(i) * freq / float(rate), 1.0)
		var sample := int(clampf(amp if phase < 0.5 else -amp, -1.0, 1.0) * 32767.0)
		data.encode_s16(i * 4, sample)
		data.encode_s16(i * 4 + 2, sample)
	return data


## 单声道正弦 → s16le 立体声交错，给统一混音的 BGM 用。
func _write_stereo_pcm(seconds: float, rate: int, freq: float, amp: float = 0.25) -> PackedByteArray:
	var frames := int(float(rate) * seconds)
	var data := PackedByteArray()
	data.resize(frames * 4)
	for i in frames:
		var sample := int(sin(TAU * freq * float(i) / float(rate)) * amp * 32767.0)
		data.encode_s16(i * 4, sample)
		data.encode_s16(i * 4 + 2, sample)
	return data


func _write_step_pcm() -> PackedByteArray:
	var rate := 24000
	var frames := int(rate * 0.1)
	var data := PackedByteArray()
	data.resize(frames * 2)
	for i in frames:
		var sample: float = [0.0, 1.0, 0.0, -1.0][i % 4]
		data.encode_s16(i * 2, roundi(sample * 32767.0))
	return data


## 固定幅度、同相位的正弦音：多声部同时命中时峰值就是各路 gain 之和。
func _write_tone_pcm(seconds: float, amp: float) -> PackedByteArray:
	var rate := 48000
	var frames := int(rate * seconds)
	var data := PackedByteArray()
	data.resize(frames * 2)
	for i in frames:
		var sample := sin(TAU * 440.0 * float(i) / float(rate)) * amp
		data.encode_s16(i * 2, int(clampf(sample, -1.0, 1.0) * 32767.0))
	return data


## 生成一个 44.1k / 16 位单声道 wav，当作「用户自己选的音效」。
func _write_test_wav(path: String) -> String:
	var rate := 44100
	var count := 2205
	var data := PackedByteArray()
	data.resize(count * 2)
	for i in count:
		data.encode_s16(i * 2, int(sin(TAU * 440.0 * float(i) / float(rate)) * 12000.0))
	var header := PackedByteArray()
	header.resize(44)
	header.encode_u32(0, 0x46464952)  # RIFF
	header.encode_u32(4, 36 + data.size())
	header.encode_u32(8, 0x45564157)  # WAVE
	header.encode_u32(12, 0x20746D66)  # "fmt "
	header.encode_u32(16, 16)
	header.encode_u16(20, 1)
	header.encode_u16(22, 1)
	header.encode_u32(24, rate)
	header.encode_u32(28, rate * 2)
	header.encode_u16(32, 2)
	header.encode_u16(34, 16)
	header.encode_u32(36, 0x61746164)  # data
	header.encode_u32(40, data.size())
	var file := FileAccess.open(ProjectSettings.globalize_path(path), FileAccess.WRITE)
	if file == null:
		return ""
	file.store_buffer(header)
	file.store_buffer(data)
	file.close()
	return path


## 直流采样：第一帧就非零，离线渲染里用来定位命中起始帧。
func _write_const_pcm(seconds: float, amp: float) -> PackedByteArray:
	var rate := 48000
	var frames := int(rate * seconds)
	var data := PackedByteArray()
	data.resize(frames * 2)
	for i in frames:
		data.encode_s16(i * 2, int(clampf(amp, -1.0, 1.0) * 32767.0))
	return data


## 只记录 play_at 的打击层，用来断言 _pump_sfx 送进原生层的 at_sec。
class ProbeSfx extends HitSfx:
	var pushed: Array[float] = []

	func play_at(_kind: String, at_sec: float, _pitch: float = 1.0, _db_offset: float = 0.0) -> bool:
		pushed.append(at_sec)
		return true
