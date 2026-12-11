extends SceneTree

const Tracker = preload("res://core/path_progress.gd")
var passed := 0
var failed := 0


func _initialize() -> void:
	call_deferred("_run")


func check(condition: bool, label: String) -> void:
	if condition:
		passed += 1
	else:
		failed += 1
		push_error("FAIL " + label)


func _run() -> void:
	_test_tracker()
	_test_tail_visual()
	_test_erase_visual()
	_test_erase_overlap()
	_test_tail_entry()
	_test_scan_model()
	_test_folded_path_coverage()
	_test_tail_gap_fill()
	_test_forgiving_corridor()
	root.size = Vector2i(1600, 900)
	var app := root.get_node_or_null("App")
	if app != null:
		app.playtest_offset_ms = 0.0
	await _test_playtest()
	await _test_input_coalescing()
	await _test_tap_like_path()
	await _test_bell_judgement()
	await _test_bell_chain()
	await _test_seek_wysiwyg()
	await _test_press_interval()
	await _test_real_motion()
	await _test_catchup_beat_sync()
	print("Path judgement: %d passed, %d failed" % [passed, failed])
	quit(1 if failed else 0)


func _tracker(points: Array[Vector2]) -> PathProgress:
	var tracker := Tracker.new()
	tracker.configure(PackedVector2Array(points))
	return tracker


func _feed(tracker: PathProgress, point: Vector2, ms: float, start_ms := 0.0) -> void:
	tracker.feed(point, ms, tracker.points, 0.025, start_ms)


## Clearing the last judgement group must not erase the visual tail; the player
## still has to reach the tail ring.
func _test_tail_visual() -> void:
	var straight := _tracker([Vector2.ZERO, Vector2.RIGHT])
	straight.confirm_head()
	_feed(straight, Vector2(0.5, 0), 1000.0)
	_feed(straight, Vector2(0.8, 0), 1100.0)
	check(straight.body_ready(), "the last group clears before the tail")
	check(straight.fraction < 0.95, "clearing the last group keeps the tail visible")
	straight.mark_complete()
	check(straight.fraction > 0.99, "the tail is erased only after completion")


## 头部命中只清判定组，不应擦轨迹；擦除位置跟随鼠标的连续投影并做 100ms 缓动。
## 多层 Path 堆叠：反向叠层不能被另一条的滑动擦掉；同向叠层仍可正常擦。
func _test_erase_overlap() -> void:
	var pts := PackedVector2Array([Vector2(0, 0), Vector2(50, 0), Vector2(100, 0)])
	var params := PackedFloat32Array([0.0, 0.5, 1.0])
	var forward := Tracker.new()
	forward.configure(pts, params)
	var t := 0.0
	for i in 11:
		forward.feed(Vector2(10.0 * float(i), 0), t, forward.points, 5.0, 0.0)
		t += 16.0
	check(forward.fraction > 0.99, "a forward swipe erases its own path")
	var reverse := Tracker.new()
	reverse.configure(PackedVector2Array([Vector2(100, 0), Vector2(50, 0), Vector2(0, 0)]), params)
	t = 0.0
	for i in 11:
		reverse.feed(Vector2(10.0 * float(i), 0), t, reverse.points, 5.0, 0.0)
		t += 16.0
	check(reverse.fraction < 0.01, "a reverse-stacked path is not erased by the other path's swipe")
	var twin := Tracker.new()
	twin.configure(pts, params)
	t = 0.0
	for i in 11:
		twin.feed(Vector2(10.0 * float(i), 0), t, twin.points, 5.0, 0.0)
		t += 16.0
	check(twin.fraction > 0.99, "same-direction overlapping paths still both erase")


func _test_erase_visual() -> void:
	var straight := _tracker([Vector2.ZERO, Vector2.RIGHT])
	straight.confirm_head()
	check(is_zero_approx(straight.fraction), "confirming the head leaves the trail intact")
	_feed(straight, Vector2.ZERO, 1000.0)
	check(is_zero_approx(straight.fraction), "a cursor sitting on the head erases nothing")
	_feed(straight, Vector2(0.2, 0), 1010.0)
	check(straight.fraction > 0.15 and straight.fraction < 0.25,
		"continuous projection erases only up to the cursor")
	straight.advance_visual(1010.0)
	check(is_zero_approx(straight.visual_fraction), "the first visual tick only anchors the clock")
	straight.advance_visual(1050.0)
	check(straight.visual_fraction > 0.0 and straight.visual_fraction < straight.fraction,
		"the visual erase eases toward the target")
	straight.advance_visual(1060.0)
	check(straight.visual_fraction > straight.fraction * 0.9,
		"the visual erase catches most of the target in about 50ms")
	straight.advance_visual(1150.0)
	check(straight.visual_fraction > straight.fraction * 0.98,
		"the visual erase catches the target")
	var erased := straight.fraction
	_feed(straight, Vector2(0.1, 0), 1200.0)
	check(straight.fraction >= erased, "moving backwards keeps the erased trail")
	check(Tracker.visual_step(0.0, 1.0, 0.0) == 0.0, "no time means no easing")
	check(Tracker.visual_step(0.0, 1.0, 100.0) > 0.9, "100ms ease-out covers most of the gap")
	# 切角/快速滑动让目标一帧跳很远时，擦除边按 2.5 倍轨迹/秒封顶。
	var jump := _tracker([Vector2.ZERO, Vector2.RIGHT])
	jump.fraction = 1.0
	jump.visual_fraction = 0.0
	jump.advance_visual(0.0)
	jump.advance_visual(16.0)
	check(jump.visual_fraction <= 0.17, "one frame cannot jump the whole path")
	jump.advance_visual(200.0)
	check(jump.visual_fraction > 0.99, "the capped erase still catches the target")
	var anchored := _tracker([Vector2.ZERO, Vector2.RIGHT])
	anchored.confirm_head(Vector2(0.2, 0))
	_feed(anchored, Vector2(0.2, 0), 1000.0)
	check(is_zero_approx(anchored.fraction), "a cursor parked on the head-hit point erases nothing")
	_feed(anchored, Vector2(0.3, 0), 1010.0)
	check(anchored.fraction > 0.2, "moving away from the head-hit point starts erasing")


## 尾判参考是“星星进入尾区”：直线路径上应从末端往前一个尾区半径处进入。
func _test_tail_entry() -> void:
	var straight := _tracker([Vector2.ZERO, Vector2.RIGHT])
	var entry := straight.tail_entry_parameter(straight.points, 0.2)
	check(entry >= 0.75 and entry <= 0.85, "tail entry sits one tail radius before the end")
	check(straight.tail_entry_parameter(straight.points, 0.0) == 1.0, "zero tail radius falls back to the end")
	check(straight.tail_entry_parameter(PackedVector2Array(), 0.2) == 1.0, "missing projection falls back to the end")


func _test_tracker() -> void:
	var straight := _tracker([Vector2.ZERO, Vector2.RIGHT])
	_feed(straight, Vector2.ZERO, 1000.0)
	_feed(straight, Vector2.RIGHT, 2000.0)
	check(straight.coverage > 0.99, "one fast movement crosses all straight checkpoints")
	check(straight.finish_contact(1700.0, 2250.0, 0.025) >= 1950.0 and straight.finish_contact(1700.0, 2250.0, 0.025) <= 2000.0,
		"finish uses interpolated contact time, rather than rendered frame time")
	check(not is_finite(straight.finish_contact(2100.0, 2250.0, 0.025)), "leaving before the window cannot cause a later hit")
	_feed(straight, Vector2.RIGHT, 2200.0)
	check(is_finite(straight.finish_contact(2100.0, 2250.0, 0.025)), "remaining at the end supplies fresh contact")

	var bend := _tracker([Vector2.ZERO, Vector2(0, 1), Vector2.ONE, Vector2.RIGHT])
	_feed(bend, Vector2.ZERO, 1000.0)
	_feed(bend, Vector2.RIGHT, 2000.0)
	check(bend.coverage < 0.2, "direct head-to-tail shortcut cannot clear a U bend")
	check(not is_finite(bend.finish_contact(1700.0, 2250.0, 0.025)), "tail contact needs ordered body coverage")
	_feed(bend, Vector2.ZERO, 2100.0)
	_feed(bend, Vector2(0, 1), 2200.0)
	_feed(bend, Vector2.ONE, 2300.0)
	_feed(bend, Vector2.RIGHT, 2400.0)
	check(bend.coverage > 0.99, "returning to the missed region allows recovery")

	var retrace := _tracker([Vector2.ZERO, Vector2.RIGHT, Vector2(0.2, 0)])
	_feed(retrace, Vector2.ZERO, 0.0)
	_feed(retrace, Vector2(2, 0), 100.0)
	check(retrace.progress < 0.95 and not retrace.body_ready(), "one outward sweep cannot also clear an earlier return intersection")
	_feed(retrace, Vector2(0.2, 0), 200.0)
	check(retrace.coverage > 0.99, "actual return movement clears a retraced path")

	var loop := _tracker([Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.UP, Vector2.ZERO])
	for i in 20:
		_feed(loop, Vector2.ZERO, float(i * 100))
	check(loop.coverage < 0.1, "waiting at a closed loop's shared head and tail cannot finish it")
	for point in [Vector2.RIGHT, Vector2.ONE, Vector2.UP, Vector2.ZERO]:
		_feed(loop, point, loop.previous_ms + 100.0)
	check(loop.coverage > 0.99, "closed loop can be completed in order")

	var discontinuity := _tracker([Vector2.ZERO, Vector2.RIGHT])
	_feed(discontinuity, Vector2.ZERO, 0.0)
	discontinuity.reset_motion()
	_feed(discontinuity, Vector2.RIGHT, 1000.0)
	check(discontinuity.coverage < 0.2, "pause discontinuity does not invent a swept segment")
	check(discontinuity.previous == Vector2.RIGHT, "first movement after reset becomes a new origin")

	var waiting := _tracker([Vector2.ZERO, Vector2.RIGHT])
	_feed(waiting, Vector2.ZERO, 0.0, 900.0)
	_feed(waiting, Vector2.RIGHT, 1000.0, 900.0)
	check(waiting.next_index == 0, "pre-start movement is clipped rather than credited to the path")

	var off_track := _tracker([Vector2.ZERO, Vector2.RIGHT])
	_feed(off_track, Vector2(0, 0.2), 0.0)
	_feed(off_track, Vector2(1, 0.2), 1000.0)
	check(off_track.coverage == 0.0, "parallel movement outside the corridor gets no progress")

	var uneven := Tracker.new()
	uneven.configure(PackedVector2Array([Vector2.ZERO, Vector2(0.01, 0), Vector2.RIGHT]), PackedFloat32Array([0.0, 0.8, 1.0]))
	_feed(uneven, Vector2.ZERO, 0.0)
	_feed(uneven, Vector2(0.5, 0), 100.0)
	check(uneven.fraction > 0.8 and uneven.progress <= 0.51, "erasure maps arc progress back to authored beat parameters")
	check(uneven.gates.size() <= 6, "short routes use few ordered regions despite fine corridor geometry")
	var sparse_long := _tracker([Vector2.ZERO, Vector2(2, 0)])
	check(sparse_long.gates.size() <= 6, "a two-radius straight route has only a few mandatory regions")
	check(uneven.points[0] == Vector2.ZERO and uneven.points[-1] == Vector2.RIGHT,
		"sparser regions preserve both endpoints")
	check(absf(float(uneven.distances[uneven.required_index]) / uneven.length - 0.8) < 0.0001,
		"corridor retains an 80-percent coverage marker")
	var invalid := _tracker([Vector2.ZERO, Vector2.INF, Vector2.RIGHT])
	check(invalid.points.is_empty(), "invalid geometry cannot be joined across a gap")
	var zero := _tracker([Vector2.ZERO, Vector2.ZERO])
	check(zero.points.is_empty(), "zero-length paths cannot auto-complete")
	var short_path := _tracker([Vector2.ZERO, Vector2(0.1, 0)])
	short_path.feed(Vector2.ZERO, 0.0, short_path.points, short_path.contact_radius, 0.0)
	check(short_path.coverage < 0.2, "parking at the head cannot swallow the short body")
	short_path.feed(Vector2(0.1, 0), 100.0, short_path.points, short_path.contact_radius, 0.0)
	check(short_path.coverage > 0.99, "short paths still accept a fast ordered movement")
	check(Tracker.circle_interval(Vector2(-1, 1), Vector2(1, 1), Vector2.ZERO, 1.0).x == 0.5, "tangent contact is accepted")
	var missed := _tracker([Vector2.ZERO, Vector2.RIGHT])
	_feed(missed, Vector2.ZERO, 0.0)
	_feed(missed, Vector2(0.3, 0), 80.0)
	missed.reset_motion()
	_feed(missed, Vector2(0.45, 0), 100.0)
	check(missed.progress >= 0.44, "a small missing section can rejoin without returning to an old point")
	var corner := _tracker([Vector2.ZERO, Vector2(0, 0.14), Vector2(1, 0.14)])
	_feed(corner, Vector2.ZERO, 0.0)
	corner.reset_motion()
	_feed(corner, Vector2(0.14, 0.14), 100.0)
	check(corner.progress < 0.5, "a rounded small corner cannot skip the remaining route")


func _chart() -> Chart:
	var chart := DemoChart.make_empty({"title": "path judgement regression", "bpm": 120.0})
	chart.notes.clear()
	var note := Note.new("path", 2.0, 0.0, 60.0)
	note.id = 1
	note.end_beat = 6.0
	note.trace_pts = [
		{"db": 0.0, "x": 1.0, "y": 0.0},
		{"db": 2.0, "x": 0.0, "y": 0.8},
		{"db": 4.0, "x": -0.7, "y": 0.0},
	]
	note.tail_angle = 180.0
	chart.notes.append(note)
	return chart


func _wide_feed(tracker: PathProgress, point: Vector2, ms: float, start_ms := 0.0) -> void:
	tracker.feed(point, ms, tracker.points, tracker.contact_radius, start_ms)


func _test_scan_model() -> void:
	var long_path := _tracker([Vector2.ZERO, Vector2(4, 0)])
	check(long_path.group_count > Tracker.NO_SKIP_GROUP_LIMIT, "long slides open the two-group window")
	var short_path := _tracker([Vector2.ZERO, Vector2.RIGHT])
	check(short_path.group_count <= Tracker.NO_SKIP_GROUP_LIMIT, "short slides never allow skipping")
	var u_turn := _tracker([Vector2.ZERO, Vector2(0, 1), Vector2.ONE, Vector2.RIGHT])
	_wide_feed(u_turn, Vector2.ZERO, 0.0)
	_wide_feed(u_turn, Vector2.RIGHT, 100.0)
	check(not u_turn.body_ready() and u_turn.remaining_groups() > 1,
		"one jump cannot consume a whole U turn")
	var straight := _tracker([Vector2.ZERO, Vector2(4, 0)])
	_wide_feed(straight, Vector2.ZERO, 0.0)
	_wide_feed(straight, Vector2(4, 0), 1000.0)
	check(straight.body_ready(), "a continuous sweep clears every group")
	check(straight.coverage > 0.99, "a continuous sweep keeps full corridor coverage")
	# 停在两组的交界点：只是擦到下一组的入口，零位移不会把任何东西清掉。
	# 长滑条允许跳组也照样不推进——跳组要求光标真的落到下一组里面。
	var parked := _tracker([Vector2.ZERO, Vector2(3, 0)])
	var boundary := parked.points[int(parked.gates[1])]
	for i in 6:
		parked.feed(boundary, 100.0 + float(i * 16), parked.points, parked.contact_radius, 0.0)
	check(parked.next_gate == 0 and parked.cleared[0] == 0,
		"parking on a group boundary clears nothing")
	# 长滑条跳组：越过一组落到最后一组上，被跳过的那组不算覆盖率。
	var hop := _tracker([Vector2.ZERO, Vector2(3, 0)])
	hop.confirm_head()
	_wide_feed(hop, Vector2(1.2, 0), 100.0)
	hop.reset_motion()
	_wide_feed(hop, Vector2(2.9, 0), 200.0)
	check(hop.next_gate == 2 and hop.cleared[1] != 0, "leaving into the next group clears the first one")
	_wide_feed(hop, Vector2(2.9, 0), 300.0)
	check(hop.body_ready() and hop.cleared[2] != 0 and hop.group_on[2] == 0,
		"a long slide skips one group through the window")
	check(hop.coverage < Tracker.FULL_COVERAGE,
		"a skipped group stays uncovered instead of backfilling the corridor")
	# 反向小抖动：已经进入的短组不因后退被判离开，也不会点亮前方组。
	var wiggle := _tracker([Vector2.ZERO, Vector2.RIGHT])
	wiggle.confirm_head()
	_wide_feed(wiggle, Vector2(0.34, 0), 100.0)
	_wide_feed(wiggle, Vector2(0.45, 0), 160.0)
	_wide_feed(wiggle, Vector2(0.36, 0), 220.0)
	_wide_feed(wiggle, Vector2(0.44, 0), 280.0)
	check(wiggle.next_gate == 1 and wiggle.cleared[1] == 0,
		"a reverse wiggle inside a short group does not clear it")
	check(wiggle.group_on[1] != 0 and wiggle.group_off[1] == 0,
		"the entered group stays On through the wiggle")
	check(wiggle.group_on[2] == 0, "backward movement does not enter the group ahead")
	# 短滑条不能跳过没进过的组：光标只在第二组里也不推进。
	var blocked := _tracker([Vector2.ZERO, Vector2.RIGHT])
	blocked.confirm_head()
	blocked.reset_motion()
	_wide_feed(blocked, Vector2(0.9, 0), 100.0)
	check(blocked.next_gate == 1 and blocked.cleared[1] == 0,
		"a short slide cannot skip a group it never entered")
	blocked.reset_motion()
	_wide_feed(blocked, Vector2(0.34, 0), 200.0)
	_wide_feed(blocked, Vector2(0.9, 0), 260.0)
	check(blocked.next_gate >= 2, "entering the first group still unlocks the next one")


## 折返路径（V / 手绘回环）：两条臂在顶点附近互相进入判定走廊。前面的臂
## 还没进组时，不能因为“离后一条臂很近”就把前面的组当跳组清掉。
func _test_folded_path_coverage() -> void:
	var note := Note.new("path", 0.0, 0.0, 60.0)
	note.end_beat = 1.0
	note.wait_beat = 0.5
	note.trace_pts = [
		{"x": -0.9239, "y": 0.3827, "db": 0.0},
		{"x": -0.8084, "y": 0.3348, "db": 0.0625},
		{"x": -0.6929, "y": 0.2870, "db": 0.125},
		{"x": -0.4619, "y": 0.1913, "db": 0.25},
		{"x": -0.2310, "y": 0.0957, "db": 0.375},
		{"x": 0.0, "y": 0.0, "db": 0.5},
		{"x": -0.0478, "y": 0.1155, "db": 0.5625},
		{"x": -0.0957, "y": 0.2310, "db": 0.625},
		{"x": -0.1913, "y": 0.4619, "db": 0.75},
		{"x": -0.2870, "y": 0.6929, "db": 0.875},
		{"x": -0.3348, "y": 0.8084, "db": 0.9375},
		{"x": -0.3827, "y": 0.9239, "db": 1.0},
	]
	var folded := Tracker.for_note(note)
	folded.confirm_head()
	for i in folded.points.size():
		var ms := (0.5 + 0.5 * float(folded.parameters[i])) * 1000.0
		folded.feed(folded.points[i], ms, folded.points, folded.contact_radius, 500.0)
	check(folded.body_ready(), "an exact folded stroke clears every group")
	check(folded.coverage >= Tracker.FULL_COVERAGE,
		"an exact folded stroke keeps enough coverage for FULL")


## 尾区白圈和 coverage 口径对齐：只补最后一组里没划到的弧长，前面跳过的组不补。
func _test_tail_gap_fill() -> void:
	var straight := _tracker([Vector2.ZERO, Vector2(4, 0)])
	straight.confirm_head()
	for x in [0.5, 1.2, 2.0, 2.8, 3.5]:
		_wide_feed(straight, Vector2(x, 0), 100.0 + x * 10.0)
	check(straight.body_ready(), "the final group is entered before the stop point")
	check(straight.coverage < Tracker.FULL_COVERAGE,
		"the untraced tail gap keeps coverage below FULL")
	straight.cover_tail_gap()
	check(straight.coverage >= 0.99, "tail contact fills the final group's gap")
	var hop := _tracker([Vector2.ZERO, Vector2(3, 0)])
	hop.confirm_head()
	_wide_feed(hop, Vector2(1.2, 0), 100.0)
	hop.reset_motion()
	_wide_feed(hop, Vector2(2.9, 0), 200.0)
	hop.cover_tail_gap()
	check(hop.coverage < Tracker.FULL_COVERAGE,
		"a skipped group stays uncovered after the tail fill")


func _test_forgiving_corridor() -> void:
	var wide := _tracker([Vector2.ZERO, Vector2(2, 0)])
	for i in 21:
		_wide_feed(wide, Vector2(float(i) / 10.0, 0.18), float(i * 50))
	check(wide.body_ready() and wide.coverage > 0.9, "a naturally offset stroke inside the wide corridor completes")
	var outside := _tracker([Vector2.ZERO, Vector2(2, 0)])
	for i in 21:
		_wide_feed(outside, Vector2(float(i) / 10.0, 0.5), float(i * 50))
	check(outside.coverage == 0.0, "unrelated parallel movement outside the corridor gets no credit")
	var rounded := _tracker([Vector2.ZERO, Vector2(0, 1), Vector2.ONE, Vector2.RIGHT])
	var stroke := [Vector2.ZERO, Vector2(0, 0.6), Vector2(0.15, 0.85), Vector2(0.85, 0.85), Vector2(1, 0.6), Vector2.RIGHT]
	for i in stroke.size():
		_wide_feed(rounded, stroke[i], float(i * 100))
	check(rounded.body_ready(), "rounded U turns pass without touching exact vertices")
	var shortcut := _tracker([Vector2.ZERO, Vector2(0, 1), Vector2.ONE, Vector2.RIGHT])
	_wide_feed(shortcut, Vector2.ZERO, 0.0)
	_wide_feed(shortcut, Vector2.RIGHT, 100.0)
	check(not shortcut.body_ready(), "wide corridor still rejects skipping the whole U")
	var rejoin := _tracker([Vector2.ZERO, Vector2(3, 0)])
	_wide_feed(rejoin, Vector2.ZERO, 0.0)
	_wide_feed(rejoin, Vector2(0.9, 0), 100.0)
	_wide_feed(rejoin, Vector2(0.9, 0.6), 140.0)
	_wide_feed(rejoin, Vector2(1.2, 0.6), 180.0)
	_wide_feed(rejoin, Vector2(1.2, 0.05), 220.0)
	_wide_feed(rejoin, Vector2(3, 0.05), 500.0)
	check(rejoin.body_ready(), "briefly leaving and rejoining ahead does not freeze progress")
	var repeat := _tracker([Vector2.ZERO, Vector2(3, 0)])
	_wide_feed(repeat, Vector2.ZERO, 0.0)
	_wide_feed(repeat, Vector2(0.5, 0), 100.0)
	var once := repeat.coverage
	for i in 20:
		_wide_feed(repeat, Vector2(0.1 if i % 2 == 0 else 0.5, 0), 200.0 + float(i * 10))
	check(absf(repeat.coverage - once) < 0.0001, "repeating the same part cannot inflate actual coverage")
	var early := _tracker([Vector2.ZERO, Vector2.RIGHT])
	_wide_feed(early, Vector2.ZERO, 1000.0)
	_wide_feed(early, Vector2.RIGHT, 1800.0)
	check(not is_finite(early.finish_contact(1780, 2250, 0.18, 2000)), "early arrival waits instead of forcing a GOOD")
	_wide_feed(early, Vector2.RIGHT, 2000.0)
	var completed := early.finish_contact(1780, 2250, 0.18, 2000)
	check(completed >= 1920 and completed <= 2000, "remaining at the tail earns a real contact in the perfect window")
	var left := _tracker([Vector2.ZERO, Vector2.RIGHT])
	_wide_feed(left, Vector2.ZERO, 1000.0)
	_wide_feed(left, Vector2.RIGHT, 1800.0)
	left.finish_contact(1780, 2250, 0.18, 2000)
	_wide_feed(left, Vector2(1, 1), 1850.0)
	check(left.finish_contact(1780, 2250, 0.18, 2000) < 1920, "leaving early cannot fabricate a perfect tail")
	var tiny_turn := _tracker([Vector2.ZERO, Vector2(0.8, 0), Vector2(0.7, 0)])
	_wide_feed(tiny_turn, Vector2.ZERO, 0.0)
	_wide_feed(tiny_turn, Vector2(0.8, 0), 1000.0)
	check(tiny_turn.body_ready() and is_finite(tiny_turn.finish_contact(900, 1100, tiny_turn.contact_radius)),
		"entering a short final turn's end region does not require exact endpoint projection")
	# Approximate local coordinates reconstructed from the real #289 play log,
	# sampled every 200ms. This deliberately includes inward cutting and a wait.
	var recorded := _tracker([Vector2(1,0),Vector2(0.96,0.28),Vector2(0.85,0.53),Vector2(0.67,0.74),Vector2(0.43,0.9),Vector2(0.17,0.98),Vector2(-0.11,0.99),Vector2(-0.38,0.92),Vector2(-0.62,0.78),Vector2(-0.81,0.58),Vector2(-0.94,0.33),Vector2(-0.95,0.31),Vector2(-1,0.06),Vector2(-1,0)])
	recorded.confirm_head()
	var human := [Vector2(1.098,0.003),Vector2(1.097,0.195),Vector2(0.62,0.769),Vector2(-0.127,0.809),Vector2(-0.706,0.732),Vector2(-0.862,0.268)]
	var times := [0.0,201.1,409.2,629.6,835.7,1050.2]
	for i in human.size():
		_wide_feed(recorded, human[i], times[i], 240.0)
	check(recorded.progress > 0.85 and recorded.body_ready(), "recorded inward-cutting arc can progress past the old 36-percent stall")


func _reset(run: Playtest, chart: Chart) -> void:
	run.auto_play = false
	run.setup(chart, 0.0, "")
	run.set_process(false)
	run._preview.mouse_tilt = false
	run._preview.prepare_playtest_frame(2.0, 0.0)
	for state in run._states.values():
		state["head_judged"] = true
		state["head_hit"] = true


func _at(run: Playtest, ms: float, point: Vector2, visual_ms := -INF) -> void:
	var beat := run.chart.timing.chart_ms_to_beat(visual_ms if is_finite(visual_ms) else ms)
	run._preview.prepare_playtest_frame(beat, 0.0)
	run._assign_presses(ms, beat)
	run._judge_path(run.chart.notes[0], ms, beat, point)
	run._path_motion_samples.clear()


func _test_playtest() -> void:
	var chart := _chart()
	var note := chart.notes[0]
	var run := Playtest.new()
	run.path_input_logging = false
	root.add_child(run)
	await process_frame
	_reset(run, chart)
	check(not run._preview.show_path_judgement, "judgement regions are hidden by default")
	var display := InputEventKey.new()
	display.keycode = KEY_F10
	display.pressed = true
	run._input(display)
	check(run._preview.show_path_judgement and run._path_judgement_toggle.button_pressed, "F10 enables regions and synchronizes the pause switch")
	var debug := run._preview.path_judgement_debug(note, 2.0)
	var live: PathProgress = run._states[1]["path_tracker"]
	check(debug["points"] == run._preview.path_judgement_points(live.points, 2.0), "visible regions use the exact live judgement coordinates")
	check(absf(float(debug["radius"]) - live.contact_radius * run._preview.path_judgement_scale()) < 0.001, "visible radii match actual contact tolerance")
	check(debug["mandatory"] == live.mandatory and int(debug["required"]) == live.required_index, "overlay marks the live mandatory and completion checkpoints")
	check(int(debug["group_count"]) == live.group_count and debug["on"] == live.group_on,
		"overlay reads the live group count and window state")
	run._path_judgement_toggle.button_pressed = false
	check(not run._preview.show_path_judgement, "pause switch can disable judgement regions")
	run._set_paused(true)
	run._input(display)
	check(run._preview.show_path_judgement, "F10 remains usable while paused")
	run._set_paused(false)
	run._set_path_judgement_visible(false)
	var head := run._preview.path_point(note, 0.0, 2.0)
	var tail := run._preview.path_point(note, 4.0, 2.0)
	_at(run, 1000.0, head)
	_at(run, 2800.0, head)
	var tracker: PathProgress = run._states[1]["path_tracker"]
	check(tracker.coverage < 0.2, "playtest waiting at the head leaves the body unconfirmed")
	check(not run._preview.path_erased(note, 2.0), "music time alone does not erase the middle")
	_at(run, 3000.0, tail)
	check(not bool(run._states[1]["tail_hit"]), "playtest rejects jumping directly to the tail")
	var tail_ref := float(run._states[1].get("path_tail_ref_ms", 3351.0))
	_at(run, tail_ref + 1.0, tail)
	check(bool(run._states[1]["tail_judged"]) and int(run._path_fray) == 1 and run._miss_count == 1,
		"tail contact after the reference settles FRAY immediately")

	_reset(run, chart)
	_at(run, 1000.0, head)
	tracker = run._states[1]["path_tracker"]
	for group in range(tracker.group_count - 1):
		tracker.cleared[group] = 1
	tracker.next_gate = tracker.group_count - 1
	_at(run, 3351.0, head)
	check(bool(run._states[1]["tail_judged"]) and int(run._path_fray) == 1 and run._miss_count == 1,
		"missing only the last group is FRAY, not a free GOOD")

	_reset(run, chart)
	head = run._preview.path_point(note, 0.0, 2.0)
	tail = run._preview.path_point(note, 4.0, 2.0)
	_at(run, 1000.0, head)
	var bend := run._preview.path_point(note, 2.0, 6.0)
	run._queue_path_motion(head, 2900.0)
	run._queue_path_motion(bend, 2950.0)
	run._queue_path_motion(tail, 3000.0)
	_at(run, 3300.0, tail + Vector2(400, 300))
	check(bool(run._states[1]["tail_hit"]), "input batch preserves a full fast slide between frames")
	check(int(run._path_full) == 1 and run._judged_total == 1,
		"fast slide completes the tail FULL share")
	var tail_labels: Array[String] = []
	for pulse in run._preview._pulses:
		tail_labels.append(String(pulse["label"]))
	check(tail_labels == ["FULL"], "tail emits only the status label, not a stacked tier label")
	check(float(run._states[1]["path_finish_ms"]) <= 3000.0, "a delayed frame still accepts contact recorded before the deadline")
	check(run._preview.path_erased(note, 2.0), "confirmed movement erases the actual middle")
	var hits := run._hit_count
	_at(run, 3120.0, tail)
	check(run._hit_count == hits, "tail is scored exactly once")

	# 头漏掉不结束整颗：身体还能从起点继续，尾判照样能 FULL。
	_reset(run, chart)
	run._states[1]["head_judged"] = false
	run._states[1]["head_hit"] = false
	head = run._preview.path_point(note, 0.0, 2.0)
	tail = run._preview.path_point(note, 4.0, 2.0)
	bend = run._preview.path_point(note, 2.0, 6.0)
	var head_ms := float(run._states[1]["target_ms"])
	_at(run, head_ms + Playtest.HIT_WINDOW_MS + 1.0, head)
	check(bool(run._states[1]["head_judged"]) and not bool(run._states[1]["head_hit"]),
		"a missed head does not end the whole Path")
	check((run._states[1]["path_tracker"] as PathProgress).next_gate > 0,
		"a missed head still unlocks the body from group 0")
	run._queue_path_motion(head, head_ms + 140.0)
	run._queue_path_motion(bend, 2000.0)
	run._queue_path_motion(tail, 3000.0)
	_at(run, 3000.0, tail)
	check(bool(run._states[1]["tail_hit"]) and run._path_full == 1,
		"a missed head can still earn a FULL tail")
	check(absf(run._accuracy() - 50.0) < 0.001, "head MISS + tail FULL scores only the tail half")

	_reset(run, chart)
	_at(run, 1000.0, head)
	run._queue_path_motion(bend, 2000.0)
	run._set_paused(true)
	check(run._path_motion_samples.is_empty(), "pause clears pending path input")
	tracker = run._states[1]["path_tracker"]
	check(not tracker.previous.is_finite(), "pause disconnects the previous position")
	var event := InputEventMouseMotion.new()
	event.position = Vector2(500, 500)
	run._input(event)
	check(run._path_motion_samples.is_empty(), "paused mouse movements are ignored")
	run._set_paused(false)
	_at(run, 3000.0, tail)
	check(not bool(run._states[1]["tail_hit"]), "resume cannot sweep from the pre-pause head to the tail")

	_reset(run, chart)
	var wanted := Vector2(220, 330)
	event.position = run._preview.get_global_transform_with_canvas() * wanted
	run._input(event)
	check(run._path_motion_samples.size() == 1, "actual mouse input is collected")
	check((run._path_motion_samples[0]["point"] as Vector2).distance_to(wanted) < 0.01, "mouse event uses preview-local coordinates")
	for i in Playtest.PATH_INPUT_CAPACITY + 1:
		run._queue_path_motion(Vector2(i, 0), 1000.0 + i)
	check(run._path_motion_samples.size() <= Playtest.PATH_INPUT_CAPACITY, "input memory is bounded during a stalled frame")
	check(bool(run._path_motion_samples[0].get("break", false)), "overflow cuts the movement across discarded samples")

	var second := Note.from_dict(note.to_dict())
	second.id = 2
	chart.notes.append(second)
	_reset(run, chart)
	run.auto_play = true
	for ms in [1000.0, 2000.0]:
		for path in chart.notes:
			run._judge_path(path, ms, chart.timing.chart_ms_to_beat(ms), Vector2.INF)
	check(not bool(run._states[1]["tail_hit"]) and not bool(run._states[2]["tail_hit"]), "AUTO does not finish before the tail zone")
	for path in chart.notes:
		run._judge_path(path, 2960.0, 5.92, Vector2.INF)
	check(bool(run._states[1]["tail_hit"]) and bool(run._states[2]["tail_hit"]), "AUTO completes simultaneous paths through ordered checks")
	check(run._path_full == 2 and run._judged_total == 2, "AUTO keeps both tails FULL")

	_reset(run, chart)
	run._queue_path_motion(head, 1000.0)
	run._queue_path_motion(bend, 2950.0)
	run._queue_path_motion(tail, 3000.0)
	for path in chart.notes:
		run._judge_path(path, 3000.0, 6.0, tail)
	check(bool(run._states[1]["tail_hit"]) and bool(run._states[2]["tail_hit"]), "one real movement can confirm two genuinely overlapping paths")
	check(run._preview.path_sector_cuts.is_empty(), "guide balls no longer erase unrelated path sectors")
	second.trace_pts[1]["y"] = -0.8
	_reset(run, chart)
	run._queue_path_motion(head, 1000.0)
	run._queue_path_motion(bend, 2950.0)
	run._queue_path_motion(tail, 3000.0)
	for path in chart.notes:
		run._judge_path(path, 3000.0, 6.0, tail)
	check(bool(run._states[1]["tail_hit"]) and not bool(run._states[2]["tail_hit"]), "sharing endpoints does not clear a different middle route")
	_reset(run, chart)
	tracker = run._states[1]["path_tracker"]
	check(tracker.coverage == 0.0 and run._preview.path_cuts.is_empty(), "restart resets judgement and visual progress")
	check(not run._preview.is_processing(), "preview geometry is advanced by the playtest once per frame")
	# 身体走完但覆盖率不到 9 成（跳过太多组）：尾判只能是 FRAY，不是 FULL。
	tracker.next_gate = tracker.group_count
	tracker.coverage = PathProgress.FULL_COVERAGE - 0.05
	run._states[1]["path_finish_ms"] = 2000.0
	check(run._path_tail_state(run._states[1], tracker) == "FRAY",
		"a finished body with low coverage is FRAY")
	tracker.coverage = 1.0
	check(run._path_tail_state(run._states[1], tracker) == "FULL",
		"a finished body with real coverage is FULL")
	var short_chart := _chart()
	var short_note := short_chart.notes[0]
	short_note.end_beat = 2.4
	short_note.generate_path_shape()
	_reset(run, short_chart)
	var app := root.get_node_or_null("App")
	if app != null:
		app.playtest_offset_ms = -49.0
	for i in 21:
		var visual_ms := 1000.0 + float(i) * 10.0
		var beat := visual_ms / 500.0
		var point := run._preview.path_point(short_note, beat - short_note.beat, beat)
		_at(run, visual_ms - 49.0, point, visual_ms)
	check(bool(run._states[1]["tail_hit"]), "negative scoring offset cannot delay spatial tracking past a short path's head")
	if app != null:
		app.playtest_offset_ms = 0.0
	_reset(run, short_chart)
	run._states[1]["head_judged"] = false
	run._states[1]["head_hit"] = false
	var off_center_head := run._preview.path_point(short_note, short_note.duration() * 0.12, short_note.beat)
	run._key_presses.append(Playtest.auto_press_payload(1000.0, off_center_head, short_note.angle, KEY_A))
	_at(run, 1000.0, off_center_head)
	check(bool(run._states[1]["head_hit"]), "head accepts its normal hit-area tolerance")
	check(run._judged_total == 0, "the Path head adds no note count")
	check(run._accuracy_sum > 0.0, "the Path head adds its half accuracy weight")
	check(run._preview.path_cuts.is_empty(), "hitting the head does not erase the trail")
	tracker = run._states[1]["path_tracker"]
	check(tracker.next_index > 1, "accepted off-centre head does not leave the body blocked at checkpoint zero")
	var ahead := run._preview.path_point(short_note, short_note.duration() * 0.35, 2.4)
	_at(run, 1200.0, ahead)
	check(run._preview.path_erased(short_note, short_note.duration() * 0.1),
		"moving along the body starts erasing near the head")
	check(not run._preview.path_erased(short_note, short_note.duration() * 0.6),
		"continuous erase does not jump to the far end")
	run.path_input_logging = true
	_reset(run, short_chart)
	var log_path := run._path_input_log_path
	_at(run, 1000.0, run._preview.path_point(short_note, 0.0, 2.0))
	run._close_path_input_log()
	var lines := FileAccess.get_file_as_string(log_path).strip_edges().split("\n")
	var kinds: Array[String] = []
	var frame: Dictionary = {}
	for line in lines:
		var record: Dictionary = JSON.parse_string(line)
		kinds.append(String(record.get("kind", "")))
		if record.get("kind") == "frame":
			frame = record
	check(kinds.has("session") and kinds.has("geometry") and kinds.has("frame") and kinds.has("session_end"), "play log preserves metadata, geometry, contact and a closed session")
	check(frame.has("target") and frame.has("cursor") and frame.has("radius") and frame.has("coverage"), "play log contains evidence needed to distinguish coordinate and checkpoint failures")
	check(run._path_input_log == null, "closing capture releases its file handle")
	var toggle := InputEventKey.new()
	toggle.keycode = KEY_F9
	toggle.pressed = true
	run._input(toggle)
	check(not run.path_input_logging, "F9 disables diagnostic capture")
	run._input(toggle)
	check(run.path_input_logging and run._path_input_log != null, "F9 can restart diagnostic capture during play")
	run.queue_free()
	await process_frame


## 高频鼠标：一帧最多保留 16 个 motion，按顺序喂给 Path；按键事件不被合并、顺序不变。
func _test_input_coalescing() -> void:
	var chart := _chart()
	var run := Playtest.new()
	run.path_input_logging = false
	root.add_child(run)
	await process_frame
	_reset(run, chart)
	var to_screen := run._preview.get_global_transform_with_canvas()
	var wanted := Vector2(420, 260)
	for i in 100:
		var motion := InputEventMouseMotion.new()
		motion.position = to_screen * (wanted + Vector2(float(i), 0.0))
		run._input(motion)
	check(run._path_motion_samples.size() == Playtest.LIVE_MOTION_PER_FRAME,
		"100 same-frame motions keep the capped 16 path samples (got %d)" % run._path_motion_samples.size())
	var last := wanted + Vector2(99, 0)
	check((run._path_motion_samples[-1]["point"] as Vector2).distance_to(last) < 0.01,
		"the capped sample keeps the latest position")

	# 中间夹按键：按键样本用它自己的位置，后面的移动不能覆盖它。
	run._clear_path_motion_samples()
	var app := root.get_node_or_null("App")
	var mouse_keys_before := bool(app.mouse_keys) if app != null else true
	if app != null:
		app.mouse_keys = true
	var before := Vector2(200, 180)
	var press_at := Vector2(260, 210)
	var after := Vector2(320, 240)
	for p in [before, before + Vector2(4, 0)]:
		var move := InputEventMouseMotion.new()
		move.position = to_screen * p
		run._input(move)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = to_screen * press_at
	run._input(click)
	var tail_move := InputEventMouseMotion.new()
	tail_move.position = to_screen * after
	run._input(tail_move)
	check(run._path_motion_samples.size() == 4,
		"two motions, a press and a tail motion keep four samples (got %d)" % run._path_motion_samples.size())
	check((run._path_motion_samples[0]["point"] as Vector2).distance_to(before) < 0.01,
		"the first motion keeps its own position")
	check((run._path_motion_samples[1]["point"] as Vector2).distance_to(before + Vector2(4, 0)) < 0.01,
		"the second motion keeps its own position")
	check((run._path_motion_samples[2]["point"] as Vector2).distance_to(press_at) < 0.01,
		"the press sample keeps the click position")
	check((run._path_motion_samples[3]["point"] as Vector2).distance_to(after) < 0.01,
		"motion after the press is not merged backwards")
	var presses: Array = run._key_presses
	check(not presses.is_empty() and (presses[-1]["mouse"] as Vector2).distance_to(press_at) < 0.01,
		"press judgement uses the click-time position")
	check((run._path_motion_samples[-1]["point"] as Vector2).distance_to(after) < 0.01,
		"the final path position matches the raw event stream")
	if app != null:
		app.mouse_keys = mouse_keys_before
	run.queue_free()
	await process_frame


## 金键：窗口内光标在场只预备，到判定线才结算；越界才是 MISS，且不进 BIA。
func _test_tap_like_path() -> void:
	var chart := _chart()
	var note := chart.notes[0]
	note.show_trail = false
	var run := Playtest.new()
	run.path_input_logging = false
	root.add_child(run)
	await process_frame
	run.setup(chart, 0.0, "")
	run.set_process(false)
	run._preview.mouse_tilt = false
	var tms := chart.timing.beat_to_chart_ms(note.beat)
	run._states[note.id]["head_judged"] = false
	run._press_assignments[note.id] = {"time": tms, "lo": tms, "hi": tms}
	run._judge_path(note, tms, note.beat, Vector2.INF)
	check(bool(run._states[note.id]["done"]), "tap-like path completes at the head")
	check(bool(run._states[note.id]["tail_judged"]), "tap-like path has no tail phase")
	check(int(run._tier_counts["CRITICAL"]) + int(run._tier_counts["PERFECT"]) == 1, "tap-like path scores one head judgement")
	check(run._preview.path_cuts.is_empty(), "tap-like path never erases a trail")
	run.setup(chart, 0.0, "")
	run.set_process(false)
	run._states[note.id]["head_judged"] = false
	var late := tms + 500.0
	run._judge_path(note, late, chart.timing.chart_ms_to_beat(late), Vector2.INF)
	check(bool(run._states[note.id]["done"]) and not bool(run._states[note.id]["head_hit"]), "tap-like path misses after the head window")
	run.queue_free()


func _test_bell_judgement() -> void:
	var chart := DemoChart.make_empty({"title": "bell judgement", "bpm": 120.0})
	chart.notes.clear()
	var band := Note.new("bell", 2.0, 90.0, 45.0)
	band.id = 1
	band.center_u = 0.25
	band.bell_radius = 1.0
	band.radius = 50.0
	var dot := Note.new("bell", 4.0, 0.0, 45.0)
	dot.id = 2
	dot.center_u = 0.0
	dot.bell_radius = 0.0
	dot.radius = 50.0
	chart.notes = [band, dot]
	var run := Playtest.new()
	run.path_input_logging = false
	root.add_child(run)
	await process_frame
	run.setup(chart, 0.0, "")
	run.set_process(false)
	var beat := 2.0
	run._preview.prepare_playtest_frame(beat, 0.0)
	var target := chart.timing.beat_to_chart_ms(beat)
	var screen: Dictionary = run._preview.bell_screen(band, beat)
	check(not screen.is_empty(), "a gold band has a screen shape")
	var point: Vector2 = screen["center"]
	var center: Vector2 = run._preview.project_design(Vector2.ZERO)
	var inward: Vector2 = (center - point).normalized()
	check(run._preview.bell_contains(band, beat, point + inward * 54.0), "54px off the band still counts")
	check(not run._preview.bell_contains(band, beat, point + inward * 56.0), "56px off the band is outside")
	# 旧的圆心 Bell（bell_radius = 0）也并到外环：圆心不算，环上才算。
	var legacy: Dictionary = run._preview.bell_screen(dot, 4.0)
	check(not legacy.is_empty(), "a legacy center bell still has a ring shape")
	check(not run._preview.bell_contains(dot, 4.0, center), "a legacy center bell is no longer judged at the center")
	check(run._preview.bell_contains(dot, 4.0, legacy["center"]), "a legacy center bell is judged on the ring")
	# 飞入中的 Bell 按可见位置判定：贴住画出来的位置才算，不能只看判定环。
	var early := beat - 0.2
	run._preview.prepare_playtest_frame(early, 0.0)
	var ring_points: Array = run._preview.bell_band_points(band, early, 1.0)
	var ring_center: Vector2 = ring_points[ring_points.size() / 2]
	check(run._preview.bell_contains(band, early, ring_center + inward * 55.0),
		"the flying-in bell is judged where it is drawn")
	check(run._preview.bell_contains(band, early, ring_center),
		"standing on the ring early still counts")
	check(not run._preview.bell_contains(band, early, ring_center + inward * 120.0),
		"far inside the ring is still outside")
	run._preview.prepare_playtest_frame(beat, 0.0)
	var inner := point + inward * 200.0
	var outer := point - inward * 200.0
	check(run._preview.bell_swept_contains(band, beat, inner, outer),
		"a fast sweep across the gold band counts")
	check(not run._preview.bell_swept_contains(band, beat, inner, point + inward * 300.0),
		"a sweep that stays away from the band does not count")
	run._judge_bell(band, target - 109.0, beat, inner)
	check(not bool(run._states[1]["armed"]), "a cursor away from the gold note does not arm it")
	# 一帧内从内侧跨到外侧：采样点没落在金键上，但扫过的线段穿过了。
	run._judge_bell(band, target - 105.0, beat, outer)
	check(bool(run._states[1]["armed"]) and not bool(run._states[1]["done"]),
		"a single frame sweeping across the gold note arms it")
	run._judge_bell(band, target, beat, point)
	check(bool(run._states[1]["done"]), "the gold note resolves on the judgement line")
	check(int(run._tier_counts.get("PERFECT", 0)) == 1,
		"sweeping across the gold note 105ms early still scores PERFECT")
	check(run._combo == 1, "a gold note adds combo")
	check(run._errors.size() == 0, "a gold note feeds no timing sample")
	run.queue_free()
	await process_frame

	# 停在键上也只是“在场”，到线统一 PERFECT，不再按最近接触时刻分档。
	var parked := Playtest.new()
	parked.path_input_logging = false
	root.add_child(parked)
	await process_frame
	parked.setup(chart, 0.0, "")
	parked.set_process(false)
	parked._preview.prepare_playtest_frame(beat, 0.0)
	parked._judge_bell(band, target - 105.0, beat, point)
	parked._judge_bell(band, target - 40.0, beat, point)
	parked._judge_bell(band, target, beat, point)
	check(bool(parked._states[1]["done"]), "a parked cursor still resolves on the line")
	check(int(parked._tier_counts.get("PERFECT", 0)) == 1,
		"a parked cursor scores PERFECT")
	check(parked._errors.size() == 0, "a parked cursor feeds no timing sample")
	parked.queue_free()
	await process_frame

	var miss := Playtest.new()
	miss.path_input_logging = false
	root.add_child(miss)
	await process_frame
	miss.setup(chart, 0.0, "")
	miss.set_process(false)
	miss._preview.prepare_playtest_frame(beat, 0.0)
	var far := point + (point - center) * 2.0
	miss._judge_bell(band, target - 111.0, beat, far)
	miss._judge_bell(band, target + 109.0, beat, far)
	check(not bool(miss._states[1]["done"]), "the late window is still open")
	miss._judge_bell(band, target + 111.0, beat, far)
	check(bool(miss._states[1]["done"]) and miss._miss_count == 1, "an absent gold note misses after the window")
	check(int(miss._tier_counts["MISS"]) == 1, "a missed gold note is judged")
	check(miss._combo == 0, "a missed gold note breaks combo")
	miss.queue_free()
	await process_frame


## Real Input.parse_input_event delivery, including viewport stretch and GUI
## input, instead of calling _input or assigning the cached cursor directly.
## 扫键串：一次扫过去时，后面的铃可以提前锁上，到自己的判定线才结算。
func _test_bell_chain() -> void:
	var chart := DemoChart.make_empty({"bpm": 257.0})
	chart.notes.clear()
	var bells: Array[Note] = []
	var angles := [0.0, 45.0, 90.0, 135.0]
	for i in 4:
		var bell := Note.new("bell", 0.125 * float(i), angles[i], 30.0)
		bell.id = i + 1
		bell.center_u = angles[i] / 360.0
		bell.bell_radius = 1.0
		chart.notes.append(bell)
		bells.append(bell)
	var far := Note.new("bell", 1.25, 0.0, 30.0)
	far.id = 5
	far.center_u = 0.0
	far.bell_radius = 1.0
	chart.notes.append(far)
	var run := Playtest.new()
	run.path_input_logging = false
	root.add_child(run)
	await process_frame
	run.setup(chart, 0.0, "")
	run.set_process(false)
	var first_target: float = run._states[bells[0].id]["target_ms"]
	var last := bells[3]
	var last_target: float = run._states[last.id]["target_ms"]
	run._preview.prepare_playtest_frame(last.beat, 0.0)
	var point: Vector2 = run._preview.bell_screen(last, last.beat)["center"]
	var early := first_target - 100.0
	check(early < last_target - 110.0, "the early contact is outside the note's own window")
	run._judge_bell(last, early, last.beat, point)
	check(bool(run._states[last.id]["armed"]), "a sweep chain arms later bells early")
	run._judge_bell(last, last_target, last.beat, point)
	check(bool(run._states[last.id]["done"]), "the early-armed chain bell still resolves on its line")
	run._preview.prepare_playtest_frame(far.beat, 0.0)
	var far_point: Vector2 = run._preview.bell_screen(far, far.beat)["center"]
	var far_target: float = run._states[far.id]["target_ms"]
	run._judge_bell(far, far_target - 200.0, far.beat, far_point)
	check(not bool(run._states[far.id]["armed"]), "a bell away from the chain keeps its own window")
	# 扫链里的铃空间容差放到 75px，链外仍是 55px。
	var chain_bell := bells[2]
	run._preview.prepare_playtest_frame(chain_bell.beat, 0.0)
	var chain_point: Vector2 = run._preview.bell_screen(chain_bell, chain_bell.beat)["center"]
	var center: Vector2 = run._preview.project_design(Vector2.ZERO)
	var inward: Vector2 = (center - chain_point).normalized()
	run._judge_bell(chain_bell, float(run._states[chain_bell.id]["target_ms"]) - 100.0,
		chain_bell.beat, chain_point + inward * 70.0)
	check(bool(run._states[chain_bell.id]["armed"]), "a chain bell tolerates 70px off the band")
	run._judge_bell(far, far_target - 100.0, far.beat, far_point + (center - far_point).normalized() * 70.0)
	check(not bool(run._states[far.id]["armed"]), "a bell outside the chain keeps the 55px band")
	run.queue_free()
	await process_frame



## Seek 所见即所得：上侧弧认下滑、拒绝上滑；整圈两向都认。
func _test_seek_wysiwyg() -> void:
	var chart := DemoChart.make_empty({"bpm": 120.0})
	chart.notes.clear()
	var top := Note.new("seek", 2.0, 90.0)
	top.id = 1
	top.width = 60.0
	top.seek_orien = 0
	var full := Note.new("seek", 4.0, 0.0)
	full.id = 2
	full.width = 360.0
	full.seek_orien = 0
	chart.notes.assign([top, full])
	var run := Playtest.new()
	run.path_input_logging = false
	root.add_child(run)
	await process_frame
	run.setup(chart, 0.0, "")
	run.set_process(false)
	run._preview.prepare_playtest_frame(2.0, 0.0)
	var target := float(run._states[1]["target_ms"])
	var point: Vector2 = run._preview.seek_screen(top, 2.0)
	for _tick in 2:
		run._seek_presses.append({"time": target, "orien": 0, "mouse": point})
	run._judge_seek(top, target, 2.0)
	check(not bool(run._states[1]["done"]), "an upper seek rejects an up scroll")
	run._seek_presses.clear()
	for _tick in 2:
		run._seek_presses.append({"time": target, "orien": 1, "mouse": point})
	run._judge_seek(top, target, 2.0)
	check(bool(run._states[1]["done"]), "an upper seek accepts a two-notch down flick")
	var full_target := float(run._states[2]["target_ms"])
	for _tick in 2:
		run._seek_presses.append({"time": full_target, "orien": 1})
	run._judge_seek(full, full_target, 4.0)
	check(bool(run._states[2]["done"]), "a full-circle seek accepts either scroll direction")
	run.queue_free()
	await process_frame


## 按键时刻只知道落在一帧的区间里：判定要按区间里最靠近判定线的点算，
## 而且在窗口边缘只要区间碰到就算数（低帧率不掉档、不掉 MISS）。
func _test_press_interval() -> void:
	var press := {"time": 70.0, "lo": 60.0, "hi": 80.0}
	check(is_equal_approx(Playtest.press_error(press, 0.0), 60.0), "a frame-wide press is judged at its best point")
	check(is_equal_approx(Playtest.press_error(press, 100.0), -20.0), "the best point follows the target side")
	check(is_equal_approx(Playtest.press_error({"time": 8.0}, 5.0), 3.0), "an exact press keeps its old error")
	var chart := DemoChart.make_empty({"bpm": 240.0})
	chart.notes.clear()
	var tap := Note.new("tap", 1.0, 0.0, 30.0)
	tap.id = 1
	chart.notes.append(tap)
	var run := Playtest.new()
	run.path_input_logging = false
	root.add_child(run)
	await process_frame
	run.setup(chart, 0.0, "")
	run.set_process(false)
	run._last_frame_ms = 33.0
	run._last_judge_ms = 967.0
	var span: Vector2 = run._input_interval(1000.0)
	check(is_equal_approx(span.y - span.x, 33.0), "a press spans the judge-clock gap")
	run._last_judge_ms = 0.0
	check(is_equal_approx(run._input_interval(1000.0).x, 1000.0 - Playtest.INPUT_SPAN_MAX_MS), "a long stall stops widening at the cap")
	run._preview.prepare_playtest_frame(1.0, 0.0)
	var point: Vector2 = run._preview.note_head_screen(tap, 1.0)
	var target: float = run._states[1]["target_ms"]
	var window := Playtest.HIT_WINDOW_MS
	run._key_presses.append({"time": target + window - 5.0 + 10.0, "lo": target + window - 5.0,
		"hi": target + window + 15.0, "mouse": point, "angle": 0.0, "u": 0.0, "valid": true, "key": KEY_A})
	run._assign_presses(target + window + 10.0, 1.0)
	check(run._press_assignments.has(1), "a press whose frame span still touches the window is assigned")
	run._judge_tap(tap, target + window + 10.0, 1.0)
	check(bool(run._states[1]["done"]), "the edge press resolves instead of missing")
	check(int(run._tier_counts.get("BAD", 0)) == 1, "the edge press is graded BAD, not a free PERFECT")
	run._states[1]["done"] = false
	run._press_assignments.clear()
	run._key_presses.clear()
	run._key_presses.append({"time": target + window + 20.0, "lo": target + window + 10.0,
		"hi": target + window + 30.0, "mouse": point, "angle": 0.0, "u": 0.0, "valid": true, "key": KEY_A})
	run._assign_presses(target + window + 20.0, 1.0)
	check(not run._press_assignments.has(1), "a press fully outside the window is still ignored")
	run.queue_free()
	await process_frame


func _test_real_motion() -> void:
	var app := root.get_node("App")
	app.playtest_offset_ms = -49.0
	var chart := _chart()
	var note := chart.notes[0]
	var run := Playtest.new()
	run.path_input_logging = false
	run.bench_mode = true
	root.add_child(run)
	await process_frame
	run.setup(chart, 0.0, "")
	run.set_process(false)
	run._preview.mouse_tilt = false
	var received := 0
	var max_error := 0.0
	for i in 25:
		var visual_ms := 1000.0 + 2000.0 * float(i) / 24.0
		var beat := visual_ms / 500.0
		run._preview.prepare_playtest_frame(beat, 0.0)
		var wanted := run._preview.path_point(note, beat - note.beat, beat)
		var motion := InputEventMouseMotion.new()
		motion.position = run._preview.get_screen_transform() * wanted
		motion.global_position = motion.position
		run._last_chart_ms = -INF
		run._clock.start(visual_ms, Time.get_ticks_usec())
		Input.parse_input_event(motion)
		await process_frame
		if i == 0:
			var press := InputEventKey.new()
			press.keycode = KEY_A
			press.physical_keycode = KEY_A
			press.pressed = true
			Input.parse_input_event(press)
		var now := run._chart_ms()
		for sample in run._path_motion_samples:
			received += 1
			max_error = maxf(max_error, (sample["point"] as Vector2).distance_to(wanted))
		run._assign_presses(now - 49.0, now / 500.0)
		run._judge_path(note, now - 49.0, now / 500.0, run._preview.get_local_mouse_position())
		run._path_motion_samples.clear()
	check(received >= 25, "real mouse events reach the Path input buffer")
	check(max_error < 0.05, "real viewport input matches displayed path coordinates")
	check(bool(run._states[1]["head_hit"]), "real key input hits the Path head")
	check(bool(run._states[1]["tail_hit"]), "real mouse input completes the body with negative scoring offset")
	var release := InputEventKey.new()
	release.keycode = KEY_A
	release.physical_keycode = KEY_A
	release.pressed = false
	Input.parse_input_event(release)
	run.queue_free()
	await process_frame
	app.playtest_offset_ms = 0.0


## 卡顿后的时钟行为：判定只认音频拍；画面落后不超过 VISUAL_SNAP_MS 时逐帧追，
## 超过就直落回音频（否则画的和判的会差快一秒）。
func _test_catchup_beat_sync() -> void:
	var chart := _chart()
	var run := Playtest.new()
	run.path_input_logging = false
	root.add_child(run)
	await process_frame
	run.setup(chart, 0.0, "")
	run.set_process(false)
	run._preview.mouse_tilt = false
	var base_ms := chart.timing.beat_to_chart_ms(2.0)
	run._visual_ms = base_ms
	run._last_chart_ms = -INF
	run._clock.start(base_ms, Time.get_ticks_usec())
	run._process(1.0 / 60.0)
	check(is_equal_approx(run._preview.time_beat, run._judge_beat_now),
		"a normal frame judges at the drawn beat")
	# 小卡顿 100ms：画面逐帧追，判定仍按音频拍。
	run._clock.start(base_ms + 100.0, Time.get_ticks_usec())
	run._process(1.0 / 60.0)
	var lag := run._last_chart_ms - run._visual_ms
	check(lag > 20.0, "a 100ms hitch leaves the display behind the audio clock")
	check(is_equal_approx(run._judge_beat_now, chart.timing.chart_ms_to_beat(run._last_chart_ms)),
		"judgement uses the audio beat while the display catches up")
	var frames := 0
	while frames < 60 and run._last_chart_ms - run._visual_ms > 0.001:
		frames += 1
		run._clock.start(run._last_chart_ms + 1000.0 / 60.0, Time.get_ticks_usec())
		run._process(1.0 / 60.0)
	check(frames > 1, "a short hitch takes more than one frame to catch up")
	check(is_equal_approx(run._visual_ms, run._last_chart_ms), "the display converges to the audio clock")
	# 长卡顿 500ms：直接落回音频，画面不再落后。
	var before := run._last_chart_ms
	run._clock.start(before + 500.0, Time.get_ticks_usec())
	run._process(1.0 / 60.0)
	check(absf(run._last_chart_ms - run._visual_ms) < 1.0,
		"a long hitch snaps the display to the audio clock")
	check(is_equal_approx(run._judge_beat_now, chart.timing.chart_ms_to_beat(run._last_chart_ms)),
		"judgement follows the audio clock through a long hitch")
	check(absf(run._last_chart_ms - run._visual_ms) <= VisualClock.SNAP_MS,
		"the display clock rejoins the audio clock")
	run.queue_free()
	await process_frame
