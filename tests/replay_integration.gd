extends Node

## 回放全链路冒烟：构造录制输入 → Playtest.setup 进入回放 → 拖到结尾结算。
## 这一层覆盖“事件能分派”之外的东西：时间轴、判定、结算和进度条真正跑一遍。

var _failed := 0


func _ready() -> void:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.metadata["title"] = "replay-check"
	chart.metadata["version"] = "1"
	var note := Note.new("tap", 1.0, 90.0, 60.0)
	note.id = 0
	chart.notes.append(note)
	chart.refresh_ids()
	var hit_ms := chart.timing.beat_to_chart_ms(1.0)
	var replay := Replay.new()
	replay.coords = Replay.COORDS_UNIT
	replay.chart_path = "user://replay_integration_chart.json"
	replay.chart_hash = Replay.hash_chart(chart)
	replay.start_beat = 0.0
	replay.settings = {"title": "replay-check", "version": "1", "offset_ms": 0.0, "mirror": "off", "rate": 1.25}
	replay.add_move(hit_ms - 50.0, Vector2(0.5, 0.5))
	replay.add_press(hit_ms, hit_ms - 8.0, hit_ms + 8.0, 65, Vector2(0.5, 0.5), 90.0, 0.25, true)
	replay.add_release(hit_ms + 60.0, 65)
	# 录制时命中的打击音：回放载入后整表预排，不再等命中那一刻。
	replay.add_hit(hit_ms, "don", 1.0)
	var run := Playtest.new()
	add_child(run)
	await get_tree().process_frame
	run._build_ui()
	run.replay_source = replay
	await run.setup(chart, 0.0, replay.chart_path)
	await get_tree().process_frame
	_check(run.replay_mode, "setup enters replay mode")
	_check(run._running, "replay starts without countdown")
	_check(is_equal_approx(run.playback_rate, 1.25), "replay uses the recorded speed")
	_check(run._preview.custom_cursor_visible, "replay keeps the custom cursor visible")
	_check(run._preview.auto_cursor.is_finite(), "replay uses the recorded cursor")
	_check(run._replay_hits.size() == 1, "replay loads the recorded hit table")
	_check(run._sfx_events.size() == 1 and is_equal_approx(float(run._sfx_events[0]["ms"]), hit_ms),
		"replay preschedules the recorded hit at its chart time")
	_check(run._sfx_events.size() == 1 and String(run._sfx_events[0]["kind"]) == "don",
		"prescheduled replay hit keeps its kind")
	# 回放拖动：先快进到 0.8，再拖回 0.3，时钟必须真的跟回去（不能停在前面的位置）。
	run._seek_replay(0.8)
	await get_tree().process_frame
	var forward_ms: float = run._replay_ms
	run._seek_replay(0.3)
	await get_tree().process_frame
	var backwards_target: float = run._replay_start_ms + 0.3 * (run._replay_total_ms - run._replay_start_ms)
	_check(run._replay_ms < forward_ms - 100.0, "scrubbing backwards moves the replay clock backwards")
	_check(absf(run._replay_ms - backwards_target) < 120.0,
		"scrubbing backwards lands near the requested position")
	_check(run._sfx_events.size() == 1, "scrubbing keeps the recorded hit table")
	# 前进时已经判成 hit 的音符，在 Preview3D 里会被直接跳过绘制。
	# 后退重算必须连这些画面状态一起清掉，否则音符看起来永远消失。
	_check(String(run._preview.note_state(0)) not in ["hit", "miss"],
		"scrubbing backwards restores notes the forward pass had retired")

	run._seek_replay(1.0)
	await get_tree().process_frame
	_check(run._finished, "replay reaches the results screen")
	var perfect_like := int(run._tier_counts.get("CRITICAL", 0)) + int(run._tier_counts.get("PERFECT", 0))
	_check(perfect_like == 1, "recorded press judges as PERFECT")
	_check(is_equal_approx(run._accuracy(), 102.0), "one CRITICAL is 102% accuracy")
	_check(run._base_expected == 1 and run._expected_total() == 1,
		"the replay projects one expected sample")
	_check(Playtest._rating(run._accuracy()) == "SS", "102% is SS")
	_check(Playtest._rating(100.0) == "S+", "100.00% stays S+")
	_check(run._sfx_events.size() == perfect_like,
		"prescheduled hits match the judged hit count")
	_check(run._replay_index == 2, "events up to the end are dispatched once")
	_check(is_equal_approx(run._replay_ms, run._replay_total_ms),
		"replay ends at the chart end (ms=%.1f total=%.1f)" % [run._replay_ms, run._replay_total_ms])
	# 从播放头继续：头判窗口已经过去的音符直接跳过，不能一进局就判 MISS。
	var mid_chart := Chart.new()
	mid_chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var long_hold := Note.new("hold", 1.0, 90.0, 60.0)
	long_hold.end_beat = 100.0
	long_hold.id = 0
	mid_chart.notes.append(long_hold)
	var later_tap := Note.new("tap", 40.0, 90.0, 60.0)
	later_tap.end_beat = 0.0
	later_tap.id = 1
	mid_chart.notes.append(later_tap)
	mid_chart.refresh_ids()
	var mid := Playtest.new()
	add_child(mid)
	await get_tree().process_frame
	mid._build_ui()
	await mid.setup(mid_chart, 30.0, "")
	_check(bool(mid._states[long_hold.id]["done"]), "a note whose head already passed is skipped")
	_check(not bool(mid._states[later_tap.id]["done"]), "a note after the start point is still judged")
	_check(mid._base_expected == 1 and mid._expected_total() == 1,
		"the expected total only counts notes from the current start")
	# 播放头停在最后一颗之后（或末尾空拍区）时，继续游玩必须还能玩：
	# 起点之后没有音符就退回开头，否则整局都没有可判定的音符。
	_check(is_equal_approx(Playtest.playable_start_beat(mid_chart, 30.0), 30.0),
		"continue keeps a playhead that still has notes after it")
	_check(is_equal_approx(Playtest.playable_start_beat(mid_chart, 40.0), 40.0),
		"continue keeps a playhead exactly on a note")
	_check(is_equal_approx(Playtest.playable_start_beat(mid_chart, 41.0), 0.0),
		"continue past the last note restarts from the beginning")
	_check(is_equal_approx(Playtest.playable_start_beat(mid_chart, 1000.0), 0.0),
		"continue far past the chart restarts from the beginning")

	if _failed > 0:
		push_error("replay_integration: %d failed" % _failed)
	get_tree().quit(1 if _failed > 0 else 0)


func _check(condition: bool, message: String) -> void:
	if condition:
		print("[replay] PASS ", message)
	else:
		_failed += 1
		push_error("[replay] FAIL " + message)
