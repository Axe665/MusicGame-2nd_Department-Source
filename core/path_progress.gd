class_name PathProgress
extends RefCounted

## Checkpoint model, following osu! slider ticks instead of maimai's ordered
## zones: the path is sampled into a polyline and the interior gates are
## checkpoints. The cursor only has to be near a checkpoint at some point;
## order and the space between checkpoints do not matter. The tail is a separate
## timing judgement, and the erase visual still follows the cursor.
const SAMPLE_SPACING := 0.06
const GATE_SPACING := 0.85
const CONTACT_RADIUS := 0.25
const CORNER_RADIUS := 0.34

## 擦除投影只向前看这么多（按轨迹参数）。短于整条轨迹的回环不会在头部
## 命中时把尾段误当成“最近的投影”。
const ERASE_LOOKAHEAD := 0.35
## 擦除回退到整条剩余轨迹时，只接受明显沿前进方向的投影；反向/垂直交叉不擦。
const ERASE_FORWARD_DOT := 0.3
## 视觉擦除 / 星头跟手的时间常数：约 40ms 贴住手的位置（1 - e^(-40/14) ≈ 95%）。
## 星头就是擦除前沿，所以这个值直接决定手和星头之间的滞后。
const ERASE_TIME_CONSTANT_MS := 14.0
## 擦除边的最大速度（轨迹长度/秒）。只用来兜住鼠标瞬移/坏采样，
## 正常滑动（几倍轨迹/秒以内）不会被它拖住。
const ERASE_MAX_RATE := 10.0

var points := PackedVector2Array()
var parameters := PackedFloat32Array()
var distances := PackedFloat32Array()
var gates := PackedInt32Array()
var gate_radii := PackedFloat32Array()
var length := 0.0
var contact_radius := CONTACT_RADIUS
## 中段检查点（gates 去掉头尾）的命中表；与顺序无关，命中一次即算。
var _checkpoint_hits := PackedByteArray()
var _hit_count := 0
## 擦除目标（0..1，单调不回退）：由鼠标在轨迹上的连续投影更新。
var fraction := 0.0
## 画面上实际用的擦除位置：以 100ms 左右的 ease-out 追向 fraction，
## 让削除边缘连续移动，而不是按输入采样一帧跳一大段。
var visual_fraction := 0.0
var _visual_ms := -INF
## 头部命中时的鼠标位置：光标还停在这附近时不擦，等真正移动再开始。
var erase_anchor := Vector2.INF
var previous := Vector2.INF
var previous_ms := -INF
var _screen_points := PackedVector2Array()
var _from := Vector2.INF
var _to := Vector2.INF
var _from_ms := 0.0
var _to_ms := 0.0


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
	gates.clear()
	gate_radii.clear()
	_checkpoint_hits.clear()
	_hit_count = 0
	length = 0.0
	fraction = 0.0
	visual_fraction = 0.0
	_visual_ms = -INF
	erase_anchor = Vector2.INF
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
		if a.length_squared() > 0.000001 and b.length_squared() > 0.000001 \
				and a.normalized().dot(b.normalized()) < 0.8:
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
	var targets: Array[float] = []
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
		var t := 0.0 if span <= 0.000001 \
			else clampf((target - float(cumulative[edge])) / span, 0.0, 1.0)
		points.append(source[edge].lerp(source[edge + 1], t))
		distances.append(target)
		parameters.append(lerpf(source_parameters[edge], source_parameters[edge + 1], t)
			if source_parameters.size() == source.size() else target / length)
		var is_gate := false
		for gate in gate_targets:
			if absf(gate - target) < 0.00001:
				is_gate = true
		if is_gate:
			gates.append(points.size() - 1)
			var radius := contact_radius
			for corner in corners:
				if absf(corner - target) < 0.00001:
					radius = maxf(radius, minf(CORNER_RADIUS, length * 0.24))
			gate_radii.append(radius)
	# 头（第一个 gate）和尾（最后一个 gate）单独判；中间的才是检查点。
	_checkpoint_hits.resize(maxi(0, gates.size() - 2))
	_checkpoint_hits.fill(0)


## 头部命中只设置擦除锚点：轨迹要等鼠标真正划过才开始消失。
func confirm_head(anchor: Vector2 = Vector2.INF) -> void:
	erase_anchor = anchor


func reset_motion() -> void:
	previous = Vector2.INF
	previous_ms = -INF


## The tail was actually reached/judged; only then may the visual erase the
## remaining tail segment.
func mark_complete() -> void:
	fraction = 1.0
	visual_fraction = 1.0
	erase_anchor = Vector2.INF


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


func checkpoint_count() -> int:
	return _checkpoint_hits.size()


func checkpoint_hits() -> int:
	return _hit_count


## 检查点完成率。没有中段检查点的短滑条直接算 1.0（尾判独立）。
func completion_ratio() -> float:
	if _checkpoint_hits.is_empty():
		return 1.0
	return float(_hit_count) / float(_checkpoint_hits.size())


func feed(point: Vector2, ms: float, projected: PackedVector2Array, radius: float,
		start_ms: float, _coordinate_scale := 0.0) -> void:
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
	_check_checkpoints(from, point, projected, radius)
	# 连续投影只认“鼠标在判定走廊里”的位置：不在轨迹附近就停在原地。
	_update_erase_target(point, projected, radius)


## 中段检查点只看“这一段鼠标轨迹有没有进过它的半径”，与顺序、星星位置、
## 停留时间都无关；一次快速扫过也能穿过多个点。
func _check_checkpoints(from: Vector2, to: Vector2, projected: PackedVector2Array,
		radius: float) -> void:
	if _checkpoint_hits.is_empty():
		return
	for slot in _checkpoint_hits.size():
		if _checkpoint_hits[slot] != 0:
			continue
		var gate_index := slot + 1
		var gate_point := projected[clampi(int(gates[gate_index]), 0, projected.size() - 1)]
		if not gate_point.is_finite():
			continue
		var use_radius := radius
		if contact_radius > 0.000001 and gate_index < gate_radii.size():
			use_radius = radius * (float(gate_radii[gate_index]) / contact_radius)
		var closest := Geometry2D.get_closest_point_to_segment(gate_point, from, to)
		if gate_point.distance_to(closest) <= use_radius:
			_checkpoint_hits[slot] = 1
			_hit_count += 1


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
		# 附近。这时才退回到剩余轨迹找最近点，但只接受明显正向的投影；
		# 反向叠层/垂直交叉不会再把前缀擦光。
		var far := _nearest_parameter(point, projected, maxi(0, start - 1), 1.0)
		if float(far["distance"]) <= radius:
			var tangent: Vector2 = far["tangent"]
			if tangent != Vector2.ZERO and forward.dot(tangent) > ERASE_FORWARD_DOT:
				best = float(far["parameter"])
	if best > fraction + 0.000001:
		fraction = clampf(best, 0.0, 1.0)


## 从 from_index 起、参数不超过 limit 的轨迹段里找离 point 最近的点。
## 返回 {parameter, distance, tangent}；distance 可能超过判定半径，由调用方筛选。
func _nearest_parameter(point: Vector2, projected: PackedVector2Array, from_index: int,
		limit: float) -> Dictionary:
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


## 尾区接触的判定：返回光标进尾区的时刻（限制在窗口内）。
## 早于参考时刻进区并停留到参考时刻 → 返回参考时刻（早到等窗）；
## 早进早退（没等到参考）不算完成，可以之后再进；晚到返回实际进区时刻。
func finish_contact(window_from: float, window_to: float, tail_radius: float,
		target_ms := INF, _perfect_ms := 0.0) -> float:
	if _screen_points.is_empty():
		return INF
	var interval := circle_interval(_from, _to, _screen_points[-1], tail_radius)
	if interval.x > interval.y:
		return INF
	var begin := maxf(window_from, lerpf(_from_ms, _to_ms, interval.x))
	var end := minf(window_to, lerpf(_from_ms, _to_ms, interval.y))
	if begin > end:
		return INF
	if is_finite(target_ms) and begin < target_ms:
		return target_ms if end >= target_ms else INF
	return begin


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
