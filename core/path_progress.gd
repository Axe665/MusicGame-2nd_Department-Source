class_name PathProgress
extends RefCounted

## Ordered path groups judged through a two-group window, adapted from
## MajdataView/MajdataPlay's SlideArea rule. Groups come from the path geometry
## (arc length + corners), not from maimai's physical sensor layout, so any plane
## curve or deformed ring works.
const SAMPLE_SPACING := 0.06
const GATE_SPACING := 0.85
const CONTACT_RADIUS := 0.25
const CORNER_RADIUS := 0.34
## Short slides (three groups or fewer) may not skip: the first group has to be
## actually entered before the window looks at the second one.
const NO_SKIP_GROUP_LIMIT := 3
## Body finished with less corridor actually traced than this is only FRAY.
## Skipped groups stay uncovered, so "jump most of the body" can never be FULL.
const FULL_COVERAGE := 0.9
## Moving backwards may not count as entering a group ahead. The movement threshold
## only gates the direction test (a still cursor has no direction), so slow strokes
## still count. Already-On groups are never dropped by a backward wiggle, only by
## leaving the corridor.
const REVERSE_MOVE_RATIO := 0.05
const REVERSE_DOT := -0.1
const REJOIN_DISTANCE := 0.45
const REJOIN_GRACE_MS := 180.0

var points := PackedVector2Array()
var parameters := PackedFloat32Array()
var distances := PackedFloat32Array()
var mandatory := PackedByteArray()
var gates := PackedInt32Array()
var gate_radii := PackedFloat32Array()
var cleared := PackedByteArray()
var covered := PackedByteArray()
var length := 0.0
var contact_radius := CONTACT_RADIUS
var group_count := 0
## Per-group window state (Majdata's SlideArea): On = cursor inside the group,
## Off = it was inside and left. A group is finished on On && Off, the last one
## on On alone.
var group_on := PackedByteArray()
var group_off := PackedByteArray()
var next_gate := 0
var next_index := 0
var required_index := 0
## 擦除目标（0..1，单调不回退）：由鼠标在轨迹上的连续投影更新。
var fraction := 0.0
## 画面上实际用的擦除位置：以 100ms 左右的 ease-out 追向 fraction，
## 让削除边缘连续移动，而不是按判定组/输入采样一帧跳一大段。
var visual_fraction := 0.0
var _visual_ms := -INF
## 头部命中时的鼠标位置：光标还停在这附近时不擦，等真正移动再开始。
var erase_anchor := Vector2.INF
var coverage := 0.0
var progress := 0.0
## 擦除投影只向前看这么多（按轨迹参数）。短于整条轨迹的回环不会在头部
## 命中时把尾段误当成“最近的投影”；更大的跳跃交给判定组清掉时的回退。
const ERASE_LOOKAHEAD := 0.35
## 擦除回退到整条剩余轨迹时，只接受明显沿前进方向的投影；反向/垂直交叉不擦。
const ERASE_FORWARD_DOT := 0.3
## 视觉擦除 / 星头跟手的时间常数：约 40ms 贴住手的位置（1 - e^(-40/14) ≈ 95%）。
## 星头就是擦除前沿，所以这个值直接决定手和星头之间的滞后。
const ERASE_TIME_CONSTANT_MS := 14.0
## 擦除边的最大速度（轨迹长度/秒）。只用来兜住鼠标瞬移/坏采样，
## 正常滑动（几倍轨迹/秒以内）不会被它拖住。
const ERASE_MAX_RATE := 10.0
var previous := Vector2.INF
var previous_ms := -INF
var _furthest := 0.0
var _covered_length := 0.0
var _covered_to := 0.0
var _away_since := -INF
var _screen_points := PackedVector2Array()
var _from := Vector2.INF
var _to := Vector2.INF
var _from_ms := 0.0
var _to_ms := 0.0
var _pending_tail_exit := -INF


static func for_note(note: Note) -> PathProgress:
	var tracker := PathProgress.new()
	var source := PackedVector2Array()
	var times := PackedFloat32Array()
	var total := maxf(0.000001, note.duration())
	if not note.trace_pts.is_empty():
		source.append(note.path_local_at(0.0))
		times.append(0.0)
		for point in note.trace_pts:
			source.append(Vector2(float(point.get("x", 0.0)), float(point.get("y", 0.0))))
			times.append(clampf(float(point.get("db", 0.0)) / total, 0.0, 1.0))
		source.append(note.path_local_at(total))
		times.append(1.0)
	else:
		for i in 129:
			var t := float(i) / 128.0
			source.append(note.path_local_at(total * t))
			times.append(t)
	tracker.configure(source, times)
	return tracker


func configure(source: PackedVector2Array, source_parameters := PackedFloat32Array()) -> void:
	points.clear()
	parameters.clear()
	distances.clear()
	mandatory.clear()
	gates.clear()
	gate_radii.clear()
	cleared.clear()
	covered.clear()
	length = 0.0
	group_count = 0
	next_gate = 0
	next_index = 0
	required_index = 0
	fraction = 0.0
	visual_fraction = 0.0
	_visual_ms = -INF
	erase_anchor = Vector2.INF
	coverage = 0.0
	progress = 0.0
	_furthest = 0.0
	_covered_length = 0.0
	_covered_to = 0.0
	reset_motion()
	if source.size() < 2:
		return
	var cumulative := PackedFloat32Array([0.0])
	for i in source.size():
		if not source[i].is_finite():
			return
		if i > 0:
			length += source[i - 1].distance_to(source[i])
			cumulative.append(length)
	if length <= 0.000001:
		return
	contact_radius = minf(CONTACT_RADIUS, length * 0.18)
	var corners: Array[float] = []
	for i in range(1, source.size() - 1):
		var a := source[i] - source[i - 1]
		var b := source[i + 1] - source[i]
		if a.length_squared() > 0.000001 and b.length_squared() > 0.000001 and a.normalized().dot(b.normalized()) < 0.8:
			corners.append(float(cumulative[i]))
	var gate_targets: Array[float] = [0.0, length]
	var gate_step := minf(GATE_SPACING, length / 3.0)
	var d := gate_step
	while d < length - 0.00001:
		var close_to_corner := false
		for corner in corners:
			if absf(corner - d) < minf(0.25, length * 0.08):
				close_to_corner = true
		if not close_to_corner:
			gate_targets.append(d)
		d += gate_step
	gate_targets.append_array(corners)
	gate_targets.sort()
	var targets: Array[float] = [0.0, length * 0.80, length]
	targets.append_array(gate_targets)
	var spacing := maxf(length / 1024.0, minf(SAMPLE_SPACING, length / 24.0))
	d = spacing
	while d < length:
		targets.append(d)
		d += spacing
	targets.sort()
	var edge := 0
	for target in targets:
		if not distances.is_empty() and target - float(distances[-1]) < 0.00001:
			continue
		while edge < source.size() - 2 and float(cumulative[edge + 1]) <= target:
			edge += 1
		var span := float(cumulative[edge + 1] - cumulative[edge])
		var t := 0.0 if span <= 0.000001 else clampf((target - float(cumulative[edge])) / span, 0.0, 1.0)
		points.append(source[edge].lerp(source[edge + 1], t))
		distances.append(target)
		parameters.append(lerpf(source_parameters[edge], source_parameters[edge + 1], t) if source_parameters.size() == source.size() else target / length)
		var is_gate := false
		for gate in gate_targets:
			if absf(gate - target) < 0.00001:
				is_gate = true
		mandatory.append(1 if is_gate else 0)
		if is_gate:
			gates.append(points.size() - 1)
			var radius := contact_radius
			for corner in corners:
				if absf(corner - target) < 0.00001:
					radius = maxf(radius, minf(CORNER_RADIUS, length * 0.24))
			gate_radii.append(radius)
		if target < length * 0.80 - 0.00001:
			required_index = points.size()
	covered.resize(maxi(0, points.size() - 1))
	covered.fill(0)
	cleared.resize(maxi(0, gates.size() - 1))
	cleared.fill(0)
	group_count = cleared.size()
	group_on.resize(group_count)
	group_on.fill(0)
	group_off.resize(group_count)
	group_off.fill(0)


## The slide head counts as the first judgement group (maimai's A-zone exemption).
## It is marked cleared but not covered: the player still has to trace the body.
func confirm_head(anchor: Vector2 = Vector2.INF) -> void:
	if group_count > 0 and cleared[0] == 0:
		cleared[0] = 1
		next_gate = 1
		next_index = mini(points.size(), int(gates[1])) if gates.size() > 1 else points.size()
		# 头部命中只清判定组，不动擦除位置：轨迹要等鼠标真正划过才开始消失。
		erase_anchor = anchor


func reset_motion() -> void:
	previous = Vector2.INF
	previous_ms = -INF
	_pending_tail_exit = -INF
	_away_since = -INF


func body_ready() -> bool:
	return group_count > 0 and next_gate >= group_count


## The tail was actually reached/judged; only then may the visual erase the
## remaining tail segment. Coverage stays the traced value.
func mark_complete() -> void:
	fraction = 1.0
	visual_fraction = 1.0
	erase_anchor = Vector2.INF
	progress = 1.0


## Tail contact fills only the untraced part of the final group, so stopping on
## the visible tail ring can still reach FULL. Earlier groups skipped by the
## player stay uncovered; this must not backfill the whole path.
func cover_tail_gap() -> void:
	if length <= 0.0 or group_count <= 0:
		return
	if _covered_to < _group_start(group_count - 1) - 0.000001:
		return
	if _covered_to < length:
		_covered_length = minf(length, _covered_length + length - _covered_to)
		_covered_to = length
	coverage = minf(1.0, _covered_length / length)


## Path parameter where the guide star first enters the tail circle. This is
## maimai's "star enters the last zone" reference, measured on the same
## projected geometry the player sees.
func tail_entry_parameter(projected: PackedVector2Array, radius: float) -> float:
	if projected.size() < 2 or parameters.is_empty() or radius <= 0.0:
		return 1.0
	var tail := projected[projected.size() - 1]
	if not tail.is_finite():
		return 1.0
	var entry := projected.size() - 1
	for i in range(projected.size() - 2, -1, -1):
		if not projected[i].is_finite() or projected[i].distance_to(tail) > radius:
			break
		entry = i
	return clampf(parameters[clampi(entry, 0, parameters.size() - 1)], 0.0, 1.0)


## Completion is judged by tail timing only; body groups never cap the tier.
func remaining_groups() -> int:
	return maxi(0, group_count - next_gate)


func feed(point: Vector2, ms: float, projected: PackedVector2Array, radius: float, start_ms: float, _coordinate_scale := 0.0) -> void:
	if not point.is_finite() or projected.size() != points.size() or ms < previous_ms:
		reset_motion()
		return
	var from := previous if previous.is_finite() else point
	var from_ms := previous_ms if previous.is_finite() else ms
	previous = point
	previous_ms = ms
	if ms < start_ms or points.size() < 2:
		return
	if from_ms < start_ms:
		from = from.lerp(point, clampf((start_ms - from_ms) / maxf(0.000001, ms - from_ms), 0.0, 1.0))
		from_ms = start_ms
	_from = from
	_to = point
	_from_ms = from_ms
	_to_ms = ms
	_screen_points = projected
	# Split long mouse jumps so a fast sweep still visits every group it crosses.
	var jump := from.distance_to(point)
	var steps := clampi(ceili(jump / maxf(0.00001, radius * 0.45)), 1, 128)
	var moving := jump > radius * REVERSE_MOVE_RATIO
	var direction := (point - from).normalized() if moving else Vector2.ZERO
	for step in range(1, steps + 1):
		_scan_groups(from.lerp(point, float(step) / float(steps)), projected, radius, direction, moving)
	# 连续投影只认“鼠标在判定走廊里”的位置：不在轨迹附近就停在原地。
	_update_erase_target(point, projected, radius)


## 把光标在轨迹上的最近点写成擦除目标。正常情况只看擦除边前方
## ERASE_LOOKAHEAD 的一小段（闭环的尾段不会在头部命中时被误擦）；
## 这一段完全不在手附近时，才退回整条剩余轨迹找最近点，切角/快滑也能跟上。
func _update_erase_target(point: Vector2, projected: PackedVector2Array, radius: float) -> void:
	if projected.size() != points.size() or points.size() < 2 or parameters.size() != points.size():
		return
	# 头部命中时鼠标可能落在星头的容差边缘（离轨迹起点一段）。光标还停在
	# 那里时不算“划过”，否则一按就擦掉一小段。
	if erase_anchor.is_finite():
		if point.distance_to(erase_anchor) <= maxf(0.001, radius * 0.10):
			return
		erase_anchor = Vector2.INF
	var limit := minf(1.0, fraction + ERASE_LOOKAHEAD)
	var start := 0
	for i in range(parameters.size() - 1):
		if float(parameters[i + 1]) > fraction + 0.000001:
			start = i
			break
	var movement := _to - _from
	var moving := movement.length() > radius * 0.15
	var forward := movement.normalized() if moving else Vector2.ZERO
	# 擦除前沿不能越过下一个未清判定组；否则一条叠在后面的 Path 会把整段前缀擦掉。
	var gate_limit := 1.0
	if next_gate < group_count:
		var gate_at := mini(next_gate + 1, gates.size() - 1)
		gate_limit = float(parameters[clampi(int(gates[gate_at]), 0, parameters.size() - 1)])
	# 只认离手最近的投影，不再取判定半径内最远的点：星头贴在手下面。
	var best := fraction
	var near := _nearest_parameter(point, projected, maxi(0, start - 1), limit)
	if float(near["distance"]) <= radius:
		var tangent: Vector2 = near["tangent"]
		var backwards := moving and tangent != Vector2.ZERO and forward.dot(tangent) < -ERASE_FORWARD_DOT
		if not backwards:
			best = float(near["parameter"])
	elif moving:
		# 切角/快速滑动：手已经落在更后面的一段上，前方这一小段完全不在手
		# 附近。这时才退回到剩余轨迹找最近点，但只接受明显正向、且没越过
		# 下一个未清判定组的投影；反向叠层/垂直交叉不会再把前缀擦光。
		var far := _nearest_parameter(point, projected, maxi(0, start - 1),
			minf(1.0, gate_limit))
		if float(far["distance"]) <= radius:
			var tangent: Vector2 = far["tangent"]
			if tangent != Vector2.ZERO and forward.dot(tangent) > ERASE_FORWARD_DOT:
				best = float(far["parameter"])
	if best > fraction + 0.000001:
		fraction = clampf(best, 0.0, 1.0)


## 从 from_index 起、参数不超过 limit 的轨迹段里找离 point 最近的点。
## 返回 {parameter, distance, tangent}；distance 可能超过判定半径，由调用方筛选。
func _nearest_parameter(point: Vector2, projected: PackedVector2Array, from_index: int, limit: float) -> Dictionary:
	var best_parameter := INF
	var best_distance := INF
	var best_tangent := Vector2.ZERO
	for i in range(from_index, projected.size() - 1):
		if float(parameters[i]) > limit + 0.000001:
			break
		var a := projected[i]
		var b := projected[i + 1]
		if not a.is_finite() or not b.is_finite():
			continue
		var closest := Geometry2D.get_closest_point_to_segment(point, a, b)
		var distance := point.distance_to(closest)
		if distance >= best_distance:
			continue
		var ab := b - a
		var t := 0.0 if ab.length_squared() <= 0.000001 \
			else clampf((closest - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
		best_parameter = lerpf(float(parameters[i]), float(parameters[i + 1]), t)
		best_distance = distance
		best_tangent = ab.normalized() if ab.length_squared() > 0.000001 else Vector2.ZERO
	return {"parameter": best_parameter, "distance": best_distance, "tangent": best_tangent}


## 100ms 左右的 ease-out：视觉擦除位置追向 fraction，单帧不会跳一整段。
static func visual_step(current: float, target: float, delta_ms: float) -> float:
	if target <= current:
		return current
	var alpha := 1.0 - exp(-maxf(0.0, delta_ms) / ERASE_TIME_CONSTANT_MS)
	return lerpf(current, target, alpha)


## 每帧调用一次（判定循环里按谱面时间），推进画面上的擦除位置。
func advance_visual(ms: float) -> void:
	if not is_finite(_visual_ms):
		_visual_ms = ms
		return
	if ms < _visual_ms:
		_visual_ms = ms
	var delta := maxf(0.0, ms - _visual_ms)
	_visual_ms = ms
	if visual_fraction >= fraction - 0.000001:
		visual_fraction = fraction
		return
	var next := visual_step(visual_fraction, fraction, delta)
	var cap := ERASE_MAX_RATE * delta / 1000.0
	visual_fraction = minf(next, visual_fraction + cap)
	if fraction - visual_fraction <= 0.0005:
		visual_fraction = fraction


## Ordered two-group window, ported from MajdataPlay's SlideBase judge-queue loop:
## judge the current group with the cursor state; if a second group exists and the
## current one is skippable (long slide) or already On, judge the second too. A
## finished second clears two, an On second clears the current one as skipped, and
## otherwise only an already finished current group clears. One group at most per
## sample, so parking on a boundary cannot double-clear.
func _scan_groups(point: Vector2, projected: PackedVector2Array, radius: float,
		direction: Vector2, moving: bool) -> void:
	if next_gate >= group_count:
		# 身体已清完：继续记录尾组的真实接触，覆盖率不因结算被拔高。
		if group_count > 0:
			_check_group(group_count - 1, point, projected, radius, direction, moving)
		return
	var first := next_gate
	_check_group(first, point, projected, radius, direction, moving)
	if first + 1 < group_count and (_skippable() or group_on[first] != 0):
		var second := first + 1
		# A folded/self-intersecting trace can put a later group's corridor within
		# reach of the current branch. Only accept that contact when the cursor's
		# nearest forward point is actually there; otherwise the current group
		# would be skipped and its corridor rolled out of coverage.
		var guard := INF
		if group_on[first] == 0:
			var ahead := _group_closest(second, point, projected)
			if float(ahead["distance"]) <= _group_radius(second, radius) \
					and float(ahead["path_distance"]) > _furthest + radius:
				guard = float(_forward_closest(point, projected)["path_distance"])
		_check_group(second, point, projected, radius, direction, moving, guard)
		if _group_finished(second):
			_advance(2)
			return
		if group_on[second] != 0:
			_advance(1)
			return
	if _group_finished(first):
		_advance(1)


## Update one group's On/Off from corridor contact. Entering requires the closest
## point to be past the group's entry: touching the shared boundary point is not
## entering the next group (the last group is the tail target and is exempt).
## A backward movement never enters a group ahead, short groups included; an
## already-On group stays On until it is actually left, so a reverse wiggle inside
## it never clears it.
func _check_group(index: int, point: Vector2, projected: PackedVector2Array, radius: float,
		direction: Vector2, moving: bool, guard_distance := INF) -> void:
	var closest := _group_closest(index, point, projected)
	var use_radius := _group_radius(index, radius)
	var inside := float(closest["distance"]) <= use_radius
	if inside and group_on[index] == 0 and index + 1 < group_count:
		var tangent: Vector2 = closest.get("tangent", Vector2.ZERO)
		if moving and tangent != Vector2.ZERO and direction.dot(tangent) < REVERSE_DOT:
			inside = false
		elif float(closest.get("path_distance", 0.0)) <= _group_start(index) + 0.000001:
			inside = false
		elif is_finite(guard_distance) \
				and float(closest.get("path_distance", 0.0)) > guard_distance + use_radius:
			inside = false
	if inside:
		group_on[index] = 1
		_touch(closest)
	elif group_on[index] != 0:
		group_off[index] = 1


## Corner groups get the wider CORNER_RADIUS the docs promise; the caller passes
## a screen-scaled radius, so scale the design-space ratio instead of using it raw.
func _group_radius(index: int, radius: float) -> float:
	if contact_radius <= 0.000001:
		return radius
	var design := contact_radius
	if index >= 0 and index < gate_radii.size():
		design = maxf(design, float(gate_radii[index]))
	if index + 1 >= 0 and index + 1 < gate_radii.size():
		design = maxf(design, float(gate_radii[index + 1]))
	return radius * (design / contact_radius)


func _skippable() -> bool:
	return group_count > NO_SKIP_GROUP_LIMIT


func _group_finished(index: int) -> bool:
	if index + 1 >= group_count:
		return group_on[index] != 0
	return group_on[index] != 0 and group_off[index] != 0


func _group_start(index: int) -> float:
	return float(distances[clampi(int(gates[index]), 0, distances.size() - 1)])


func _group_end(index: int) -> float:
	return float(distances[clampi(int(gates[index + 1]), 0, distances.size() - 1)]) \
		if index + 1 < gates.size() else length


## Corridor coverage follows actual contact: extend the covered run up to the
## closest point the cursor reached. Jumps over a group are invisible here; a
## skipped group's share is rolled back in _advance().
func _touch(closest: Dictionary) -> void:
	var hit := float(closest.get("path_distance", 0.0))
	_furthest = maxf(_furthest, hit)
	if hit > _covered_to + 0.000001:
		for edge in range(covered.size()):
			if float(distances[edge + 1]) <= _covered_to + 0.000001:
				continue
			if float(distances[edge]) >= hit - 0.000001:
				break
			if covered[edge] == 0:
				covered[edge] = 1
				_covered_length += float(distances[edge + 1] - distances[edge])
		_covered_to = hit
	progress = clampf(_furthest / length, 0.0, 1.0) if length > 0.0 else 0.0
	coverage = minf(1.0, _covered_length / length) if length > 0.0 else 0.0


## Clear the next `count` groups. A group cleared without contact is a skip: its
## corridor is rolled back out of the covered run so a later sample on the far
## side cannot backfill the part the player never traced.
func _advance(count: int) -> void:
	var stop := mini(next_gate + count, group_count)
	for group in range(next_gate, stop):
		cleared[group] = 1
		if group_on[group] == 0:
			_uncover_group(group)
			_covered_to = maxf(_covered_to, _group_end(group))
	next_gate = stop
	next_index = points.size() if next_gate >= group_count else int(gates[next_gate])
	if next_gate >= group_count:
		progress = 1.0
	else:
		progress = clampf(_furthest / length, 0.0, 1.0)
	coverage = minf(1.0, _covered_length / length)
	# fraction deliberately stays at the last touched point; the visual tail is
	# only erased by mark_complete() after the tail is judged.


func _uncover_group(index: int) -> void:
	var start := _group_start(index)
	var finish := _group_end(index)
	for edge in range(covered.size()):
		if float(distances[edge + 1]) <= start + 0.000001:
			continue
		if float(distances[edge]) >= finish - 0.000001:
			break
		if covered[edge] != 0:
			covered[edge] = 0
			_covered_length = maxf(0.0, _covered_length - float(distances[edge + 1] - distances[edge]))


## Nearest point on the not-yet-cleared part of the path. Used only to tell a
## genuine forward contact from a later branch that happens to pass nearby.
func _forward_closest(point: Vector2, projected: PackedVector2Array) -> Dictionary:
	var result := {"distance": INF, "path_distance": 0.0}
	var start := int(gates[clampi(next_gate, 0, maxi(0, gates.size() - 1))]) if gates.size() > 0 else 0
	for i in range(start, projected.size() - 1):
		if not _valid(projected, i) or not _valid(projected, i + 1):
			continue
		var closest := Geometry2D.get_closest_point_to_segment(point, projected[i], projected[i + 1])
		var distance := point.distance_to(closest)
		if distance >= float(result["distance"]):
			continue
		var a := projected[i]
		var b := projected[i + 1]
		var ab := b - a
		var t := 0.0 if ab.length_squared() <= 0.000001 \
			else clampf((closest - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
		result["distance"] = distance
		result["path_distance"] = lerpf(float(distances[i]), float(distances[i + 1]), t)
	return result


func _group_closest(index: int, point: Vector2, projected: PackedVector2Array) -> Dictionary:
	var start := int(gates[index])
	var finish := int(gates[index + 1]) if index + 1 < gates.size() else points.size() - 1
	var result := {"distance": INF, "local": Vector2.ZERO, "parameter": 0.0,
		"path_distance": 0.0, "tangent": Vector2.ZERO}
	if finish <= start:
		if _valid(projected, start):
			return {"distance": point.distance_to(projected[start]), "local": points[start],
				"parameter": parameters[start], "path_distance": float(distances[start]),
				"edge": start, "tangent": Vector2.ZERO}
		return result
	for i in range(start, finish):
		if not _valid(projected, i) or not _valid(projected, i + 1):
			continue
		var closest := Geometry2D.get_closest_point_to_segment(point, projected[i], projected[i + 1])
		var distance := point.distance_to(closest)
		if distance >= float(result["distance"]):
			continue
		var a := projected[i]
		var b := projected[i + 1]
		var ab := b - a
		var t := 0.0 if ab.length_squared() <= 0.000001 else clampf((closest - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
		result["distance"] = distance
		result["local"] = points[i].lerp(points[i + 1], t)
		result["parameter"] = lerpf(parameters[i], parameters[i + 1], t)
		result["path_distance"] = lerpf(float(distances[i]), float(distances[i + 1]), t)
		result["edge"] = i
		result["tangent"] = ab.normalized() if ab.length_squared() > 0.000001 else Vector2.ZERO
	return result


static func _valid(points_array: PackedVector2Array, index: int) -> bool:
	return index >= 0 and index < points_array.size() and points_array[index].is_finite()


## Coverage unlocks nothing; completion is the last group's contact. Holding an
## early arrival until the perfect window avoids a forced early GOOD.
func finish_contact(window_from: float, window_to: float, tail_radius: float, target_ms := INF, perfect_ms := 80.0) -> float:
	if not body_ready():
		return INF
	var begin := INF
	var end := -INF
	var interval := circle_interval(_from, _to, _screen_points[-1], tail_radius)
	var t := maxf(interval.x, 0.0)
	if is_finite(t) and t <= interval.y:
		begin = maxf(window_from, lerpf(_from_ms, _to_ms, t))
		end = minf(window_to, lerpf(_from_ms, _to_ms, interval.y))
	if begin <= end:
		if not is_finite(target_ms):
			return begin
		_pending_tail_exit = end
		var score_from := target_ms - perfect_ms
		if begin <= score_from and end >= score_from:
			return score_from
		if begin > score_from:
			return begin
		if _to.distance_to(_screen_points[-1]) <= tail_radius and _to_ms < score_from:
			return INF
	if is_finite(_pending_tail_exit) and _pending_tail_exit >= window_from:
		return _pending_tail_exit
	return INF


static func circle_interval(from: Vector2, to: Vector2, center: Vector2, radius: float) -> Vector2:
	if not from.is_finite() or not to.is_finite() or not center.is_finite() or radius <= 0.0:
		return Vector2(INF, -INF)
	var direction := to - from
	var offset := from - center
	var a := direction.length_squared()
	var c := offset.length_squared() - radius * radius
	if a <= 0.000001:
		return Vector2(0.0, 1.0) if c <= 0.0 else Vector2(INF, -INF)
	var b := offset.dot(direction)
	var discriminant := b * b - a * c
	if discriminant < 0.0:
		return Vector2(INF, -INF)
	var root := sqrt(discriminant)
	var begin := maxf(0.0, (-b - root) / a)
	var end := minf(1.0, (-b + root) / a)
	return Vector2(begin, end) if begin <= end else Vector2(INF, -INF)
