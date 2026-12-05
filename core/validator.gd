class_name Validator
extends RefCounted

const EPS := 0.001
## 无理检测的 splash 阈值：Path 经过同角度音符后 <0.2s 警告、<0.12s 错误。
const SPLASH_WARN_MS := 200.0
const SPLASH_ERROR_MS := 120.0
## 「同一角度」的判定容差（度）。45° 一轨的谱面上，15° 仍只覆盖不到半轨；
## 用中心角而不是整条弧相交，避免把两颗很宽但分处两处的 Tap 误判成重叠。
const SAME_ANGLE_DEG := 15.0
const PATH_HIT_WINDOW_DEG := SAME_ANGLE_DEG
## 单条规则最多报这么多条，避免坏谱把检查页刷爆。
const MAX_RULE_ISSUES := 40


## full=false 时跳过两段 O(n²)/重采样的检查（事件两两重叠、9 拍 × 96 点可玩性），
## 编辑过程中每改一格都跑得起；闲时或保存前再跑 full=true 补齐。
## impossible=false 时跳过无理/非法音符检测（用户关掉检查页时）。
static func validate(chart: Chart, full: bool = true, impossible: bool = true) -> Array[Dictionary]:
	var issues: Array[Dictionary] = []
	_check_timing(chart, issues)
	_check_shapes(chart, issues)
	_check_shape_keys(chart, issues)
	_check_events(chart, issues, full)
	_check_view_states(chart, issues)
	_check_regions(chart, issues)
	_check_notes(chart, issues)
	if impossible:
		_check_impossible(chart, issues)
	if full:
		_check_playability(chart, issues)
	return issues


static func errors(issues: Array) -> Array[Dictionary]:
	return issues.filter(func(item: Dictionary) -> bool: return item.get("level", "") == "error")


static func warnings(issues: Array) -> Array[Dictionary]:
	return issues.filter(func(item: Dictionary) -> bool: return item.get("level", "") == "warning")


static func _add(issues: Array[Dictionary], level: String, message: String, target: String = "", extra: Dictionary = {}) -> void:
	var item := {"level": level, "message": message, "target": target}
	item.merge(extra, true)
	issues.append(item)


static func _check_timing(chart: Chart, issues: Array[Dictionary]) -> void:
	if chart.timing.points.is_empty():
		_add(issues, "error", "至少需要一个 BPM 点", "timing")
		return
	var first := chart.timing.points[0]
	if first.beat > 0.0001:
		_add(issues, "error", "第一个 BPM 点必须不晚于第 0 小节", "timing")
	for point in chart.timing.points:
		# 下限 1：osu 里 4000ms/拍（15 BPM）这类收尾演出速度是合法的，不能拦试玩。
		# 上限 4000：舞萌谱面常用 1000+ 的 BPM 段做演出（例如 ANU 的 2020 BPM）。
		if point.bpm < 1.0 or point.bpm > 4000.0:
			_add(issues, "error", "BPM %.1f 越界（1–4000）" % point.bpm, "timing")
		if point.beats_per_bar < 1 or point.beats_per_bar > 16:
			_add(issues, "error", "拍号分子 %d 越界（1–16）" % point.beats_per_bar, "timing")
	var previous_signature := -INF
	for signature in chart.timing.signatures:
		if signature.beat < -0.0001:
			_add(issues, "error", "拍号关键帧不能在第 0 拍之前", "timing")
		if signature.beat <= previous_signature + 0.0001:
			_add(issues, "error", "拍号关键帧的拍必须递增", "timing")
		previous_signature = signature.beat
		if signature.numerator < 1 or signature.numerator > TimeSignature.MAX_NUMERATOR:
			_add(issues, "error", "拍号分子 %d 越界（1–%d）" % [signature.numerator, TimeSignature.MAX_NUMERATOR], "timing")
		if not signature.denominator in TimeSignature.VALID_DENOMINATORS:
			_add(issues, "error", "拍号分母 %d 不受支持（1/2/4/8/16/32/64）" % signature.denominator, "timing")


static func _check_shapes(chart: Chart, issues: Array[Dictionary]) -> void:
	if chart.shapes.is_empty():
		_add(issues, "error", "至少需要一个边界形状", "shape")
		return
	if chart.get_default_shape() == null:
		_add(issues, "error", "默认边界形状不存在", "shape")
	for shape in chart.sorted_shapes():
		for message in shape.validate():
			_add(issues, "error", message, "shape:" + shape.id)


static func _check_shape_keys(chart: Chart, issues: Array[Dictionary]) -> void:
	var previous := -INF
	for key in chart.sorted_shape_keys():
		var beat := float(key.get("beat", 0.0))
		if beat < 0.0:
			_add(issues, "error", "形状关键帧不能在第 0 拍之前", "key")
		if beat <= previous + 0.0001:
			_add(issues, "error", "形状关键帧的拍必须递增", "key")
		previous = beat
		if chart.get_shape(String(key.get("shape_id", ""))) == null:
			_add(issues, "error", "形状关键帧引用了不存在的形状", "key")


static func _check_events(chart: Chart, issues: Array[Dictionary], full: bool = true) -> void:
	for event in chart.events:
		if event.id.is_empty():
			_add(issues, "error", "BoundaryEvent 缺少 id", "event")
		if event.end_beat <= event.start_beat + EPS:
			_add(issues, "error", "事件 %s 的结束拍必须晚于开始拍" % event.id, "event:" + event.id)
		if event.target_u0 < 0.0 or event.target_u1 > 1.0 or event.target_u1 <= event.target_u0 + 0.00001:
			_add(issues, "error", "事件 %s 的 target 区间非法" % event.id, "event:" + event.id)
		if chart.get_shape(event.from_shape) == null or chart.get_shape(event.to_shape) == null:
			_add(issues, "error", "事件 %s 引用了不存在的形状" % event.id, "event:" + event.id)
		if event.end_behavior != "restore" and event.end_behavior != "hold":
			_add(issues, "error", "事件 %s 的 endBehavior 必须是 restore/hold" % event.id, "event:" + event.id)
		if event.restore_duration < 0.0:
			_add(issues, "error", "事件 %s 的恢复时长不能为负" % event.id, "event:" + event.id)
		if full:
			_check_event_morph(chart, event, issues)
	if not full:
		return
	for i in chart.events.size():
		for j in range(i + 1, chart.events.size()):
			var a := chart.events[i]
			var b := chart.events[j]
			if _ranges_overlap(a.target_u0, a.target_u1, b.target_u0, b.target_u1) and _event_times_overlap(a, b):
				_add(issues, "error", "事件 %s 与 %s 的 target/时间重叠" % [a.id, b.id], "event:" + a.id)


static func _check_event_morph(chart: Chart, event: BoundaryEvent, issues: Array[Dictionary]) -> void:
	var end_time := event.end_beat
	if event.end_behavior == "restore":
		end_time += maxf(0.0, event.restore_duration)
	if end_time <= event.start_beat + 0.001:
		return
	for i in 9:
		var t := lerpf(event.start_beat, end_time, float(i) / 8.0)
		var points := BoundaryRuntime.eval_shape(chart, t, 96)
		if BoundaryShape.runs_self_intersects(points, chart.get_default_shape().closed):
			_add(issues, "error", "事件 %s 在 %s 拍附近造成环线自交" % [event.id, chart.timing.format_beat(t)], "event:" + event.id)
			return
		# 凹形与局部收放都允许；只拦自交。


static func _event_times_overlap(a: BoundaryEvent, b: BoundaryEvent) -> bool:
	var a_end := a.end_beat + (a.restore_duration if a.end_behavior == "restore" else 0.0)
	var b_end := b.end_beat + (b.restore_duration if b.end_behavior == "restore" else 0.0)
	return not (a_end <= b.start_beat + EPS or b_end <= a.start_beat + EPS)


static func _ranges_overlap(a0: float, a1: float, b0: float, b1: float) -> bool:
	return not (a1 <= b0 + 0.00001 or b1 <= a0 + 0.00001)


static func _check_view_states(chart: Chart, issues: Array[Dictionary]) -> void:
	for state in chart.view_states:
		if state.zoom < 0.75 or state.zoom > 1.4:
			_add(issues, "warning", "视角 %.2f 超出 0.75–1.4 建议范围" % state.zoom, "view")
		if state.ellipse < 0.5 or state.ellipse > 1.5:
			_add(issues, "warning", "椭圆系数 %.2f 偏离较大" % state.ellipse, "view")
		if state.dolly < 0.6 or state.dolly > 1.6:
			_add(issues, "warning", "镜头推拉 %.2f 超出 0.6–1.6 建议范围" % state.dolly, "view")


static func _check_regions(chart: Chart, issues: Array[Dictionary]) -> void:
	for region in chart.regions:
		if region.kind != "limit":
			_add(issues, "error", "区域 %d 的类型非法（只支持 limit）" % region.id, "region:%d" % region.id)
		if region.end_beat <= region.start_beat + EPS:
			_add(issues, "error", "红区 %d 的结束拍必须晚于开始拍" % region.id, "region:%d" % region.id)
		if region.duration() > 4.0 + EPS:
			_add(issues, "error", "红区 %d 超过 4 拍上限" % region.id, "region:%d" % region.id)
		if region.width < 0.0 or region.width > 360.0:
			_add(issues, "error", "红区 %d 的宽度越界" % region.id, "region:%d" % region.id)
		if not region.shape.is_empty() and chart.get_shape(region.shape) == null:
			_add(issues, "error", "红区 %d 引用了不存在的形状" % region.id, "region:%d" % region.id)


static func _check_notes(chart: Chart, issues: Array[Dictionary]) -> void:
	var seen_ids := {}
	var default_shape := chart.get_default_shape()
	# 缺口检查以前每颗音符都 point_at() 扫一遍全部分段；同角度音符很多，按 u 缓存。
	var gap_by_u := {}
	for note in chart.notes:
		if seen_ids.has(note.id):
			_add(issues, "error", "音符 id %d 重复" % note.id, "note:%d" % note.id)
		seen_ids[note.id] = true
		if not Note.TYPES.has(note.type):
			_add(issues, "error", "音符 %d 的类型 %s 未知" % [note.id, note.type], "note:%d" % note.id)
		if note.width < 0.0 or note.width > 360.0:
			_add(issues, "error", "音符 %d 的宽度越界" % note.id, "note:%d" % note.id)
		match note.type:
			"hold":
				if note.end_beat <= note.beat + EPS:
					_add(issues, "error", "Hold %d 的结束拍必须晚于头部" % note.id, "note:%d" % note.id)
			"path":
				if note.end_beat <= note.beat + EPS:
					_add(issues, "error", "Path %d 的尾部时间必须晚于头部" % note.id, "note:%d" % note.id)
				if note.tolerance < 0.0 or note.tolerance > 1.0:
					_add(issues, "error", "Path %d 的容差越界" % note.id, "note:%d" % note.id)
				if note.samples_per_beat <= 0.0:
					_add(issues, "error", "Path %d 的采样密度必须为正" % note.id, "note:%d" % note.id)
				if not note.trace_pts.is_empty() and note.trace_pts.size() < 2:
					_add(issues, "error", "Path %d 的平面点不足 2 个" % note.id, "note:%d" % note.id)
				for point in note.trace_pts:
					var x := float(point.get("x", 0.0))
					var y := float(point.get("y", 0.0))
					if sqrt(x * x + y * y) > 1.05:
						_add(issues, "error", "Path %d 的点越出环内平面" % note.id, "note:%d" % note.id)
						break
			"bell":
				if note.radius <= 0.0:
					_add(issues, "error", "Bell %d 的半径必须为正" % note.id, "note:%d" % note.id)
				if note.center_u < 0.0 or note.center_u >= 1.0:
					_add(issues, "error", "Bell %d 的中心 u 越界" % note.id, "note:%d" % note.id)
			"anchor":
				# 双押配置：单颗 Anchor 不再成立，必须同拍反向成对。
				if _anchor_partner(chart, note) == null:
					_add(issues, "error", "Anchor %d 必须与同拍反向的另一颗配对" % note.id, "note:%d" % note.id)
		if (note.space != "plane" or note.type == "path") and default_shape != null:
			var u := note.center_u if note.type == "bell" else fposmod(note.angle, 360.0) / 360.0
			if not gap_by_u.has(u):
				gap_by_u[u] = bool(default_shape.point_at(u).get("gap", false))
			if bool(gap_by_u[u]):
				_add(issues, "error", "音符 %d 落在缺口段上" % note.id, "note:%d" % note.id)
	# 同拍最多一对（双押）；第三颗 Anchor 直接拒绝。
	var anchor_counts := {}
	for note in chart.notes:
		if note.type != "anchor":
			continue
		var key := "%.4f" % note.beat
		anchor_counts[key] = int(anchor_counts.get(key, 0)) + 1
	for key in anchor_counts:
		if int(anchor_counts[key]) > 2:
			_add(issues, "error", "同拍 Anchor 超过双押上限（%s 拍有 %d 颗，最多 2 颗）" % [key, int(anchor_counts[key])], "notes")


static func _anchor_partner(chart: Chart, note: Note) -> Note:
	return chart.anchor_partner(note)


static func _check_impossible(chart: Chart, issues: Array[Dictionary]) -> void:
	var counts := {}
	var points := _judgement_points(chart)
	_check_same_beat_overlap(chart, points, issues, counts)
	_check_arc_time_overlap(chart, issues, counts)
	_check_path_sweep(chart, points, issues, counts)
	_check_note_bounds(chart, issues, counts)


## 判定点：头/尾都算。Seek 是滚轮操作，不参与同角度重叠；Bell 按 ring 上的 u。
static func _judgement_points(chart: Chart) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for note in chart.notes:
		if not chart.note_enabled(note):
			continue
		match note.type:
			"tap", "hold", "anchor":
				result.append(_point(note, note.beat, note.angle, note.arc_width()))
			"bell":
				result.append(_point(note, note.beat, fposmod(note.center_u, 1.0) * 360.0, note.bell_width()))
			"path":
				result.append(_point(note, note.beat, note.path_head_angle(), maxf(0.0, note.width), "head"))
				if note.end_beat > note.beat + EPS:
					result.append(_point(note, note.end_beat, note.tail_angle, maxf(0.0, note.tail_width), "tail"))
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if absf(float(a["beat"]) - float(b["beat"])) <= 0.00001:
			return int(a["id"]) < int(b["id"])
		return float(a["beat"]) < float(b["beat"]))
	return result


static func _point(note: Note, beat: float, angle: float, width: float, kind: String = "hit") -> Dictionary:
	return {"note": note, "id": note.id, "beat": beat, "angle": fposmod(angle, 360.0), "width": maxf(0.0, width), "kind": kind}


static func _same_angle(a: Dictionary, b: Dictionary) -> bool:
	return JudgeMath.angle_distance(float(a["angle"]), float(b["angle"])) <= SAME_ANGLE_DEG


static func _same_angle_values(a_angle: float, b_angle: float) -> bool:
	return JudgeMath.angle_distance(a_angle, b_angle) <= SAME_ANGLE_DEG


static func _head_angle(note: Note) -> float:
	return note.path_head_angle() if note.type == "path" else note.angle


static func _add_impossible(chart: Chart, issues: Array[Dictionary], counts: Dictionary,
		code: String, level: String, message: String, beat: float, ids: Array) -> void:
	if int(counts.get(code, 0)) >= MAX_RULE_ISSUES:
		return
	counts[code] = int(counts.get(code, 0)) + 1
	var extra := {"code": "impossible." + code, "beat": beat, "notes": ids.duplicate()}
	if ids.is_empty():
		_add(issues, level, message, "beat:%.3f" % beat, extra)
	else:
		_add(issues, level, message, "note:%d" % int(ids[0]), extra)


## 同一拍、同角度（中心角相差 ≤15°）的多个判定音符：一只手不可能同时打两处。
static func _check_same_beat_overlap(chart: Chart, points: Array[Dictionary], issues: Array[Dictionary], counts: Dictionary) -> void:
	var i := 0
	while i < points.size():
		var beat := float(points[i]["beat"])
		var group: Array[Dictionary] = []
		var j := i
		while j < points.size() and absf(float(points[j]["beat"]) - beat) <= 0.001:
			group.append(points[j])
			j += 1
		i = j
		if group.size() < 2:
			continue
		for a in range(group.size()):
			for b in range(a + 1, group.size()):
				var first: Dictionary = group[a]
				var second: Dictionary = group[b]
				if int(first["id"]) == int(second["id"]):
					continue
				# Path 尾不是独立按键：链式接续和 osu 转换出的「滑条尾 + 圆」
				# 都允许同拍同角度，不当作双押冲突；只检查头/判定的实体音符。
				var a_kind := String(first.get("kind", "hit"))
				var b_kind := String(second.get("kind", "hit"))
				if a_kind == "tail" or b_kind == "tail":
					continue
				if not _same_angle(first, second):
					continue
				_add_impossible(chart, issues, counts, "duplicate", "error",
					"第 %s 拍有同角度判定音符重叠（id %d 与 %d）" % [
						chart.timing.format_beat(beat), int(first["id"]), int(second["id"])],
					beat, [int(first["id"]), int(second["id"])])
				break


## 同角度的时间区间重叠：hold×hold、path×path、path×hold。
static func _check_arc_time_overlap(chart: Chart, issues: Array[Dictionary], counts: Dictionary) -> void:
	var timed: Array[Note] = []
	for note in chart.notes:
		if not chart.note_enabled(note):
			continue
		if note.type in ["hold", "path"] and note.end_beat > note.beat + EPS:
			timed.append(note)
	timed.sort_custom(func(a: Note, b: Note) -> bool: return a.beat < b.beat)
	var active: Array[Note] = []
	for note in timed:
		var keep: Array[Note] = []
		for other in active:
			if other.end_beat > note.beat + EPS:
				keep.append(other)
		active = keep
		for other in active:
			if absf(other.beat - note.beat) <= EPS:
				continue
			if not _same_angle_values(_head_angle(note), _head_angle(other)):
				continue
			_add_impossible(chart, issues, counts, "overlap", "error",
				"第 %s 拍 %s %d 与 %s %d 同角度时间重叠" % [
					chart.timing.format_beat(note.beat), _type_label(note.type), note.id,
					_type_label(other.type), other.id],
				note.beat, [note.id, other.id])
		active.append(note)


static func _type_label(note_type: String) -> String:
	match note_type:
		"hold": return "Hold"
		"path": return "Path"
		_: return note_type.capitalize()


## Path 轨迹经过同角度音符的时刻：0.12s 内错误，0.2s 内警告。
static func _check_path_sweep(chart: Chart, points: Array[Dictionary], issues: Array[Dictionary], counts: Dictionary) -> void:
	var candidates: Array[Dictionary] = []
	var beats := PackedFloat64Array()
	var candidate_ms := PackedFloat64Array()
	for point in points:
		var note: Note = point["note"]
		if note.type == "path":
			continue
		candidates.append(point)
		beats.append(float(point["beat"]))
		candidate_ms.append(chart.timing.beat_to_chart_ms(float(point["beat"])))
	if candidates.is_empty():
		return
	for note in chart.notes:
		if note.type != "path" or not chart.note_enabled(note):
			continue
		var hits := {}
		var samples := _path_samples(chart, note)
		for sample in samples:
			var sample_beat := float(sample["beat"])
			var sample_ms := chart.timing.beat_to_chart_ms(sample_beat)
			var warn_beats := chart.timing.chart_ms_to_beat(sample_ms + SPLASH_WARN_MS) - sample_beat
			var first := beats.bsearch(sample_beat - warn_beats)
			while first < beats.size() and beats[first] <= sample_beat + warn_beats:
				var candidate: Dictionary = candidates[first]
				var other: Note = candidate["note"]
				var delta_ms := absf(candidate_ms[first] - sample_ms)
				first += 1
				if other.id == note.id:
					continue
				# 同拍重叠已经由 duplicate 规则报过；Path 头/尾的同一拍也不当作
				# 「轨迹经过」，否则 osu 滑条尾 + 圆会被误报。
				if absf(other.beat - note.beat) <= EPS or absf(other.beat - note.end_beat) <= EPS:
					continue
				if delta_ms < 0.5 or delta_ms > SPLASH_WARN_MS:
					continue
				if not JudgeMath.in_arc(float(sample["angle"]), float(candidate["angle"]), float(candidate["width"])):
					continue
				if JudgeMath.angle_distance(float(sample["angle"]), float(candidate["angle"])) > PATH_HIT_WINDOW_DEG:
					continue
				var key := "%d" % other.id
				# 同一条 Path 只保留时间差最小的一次经过。
				if not hits.has(key) or delta_ms < float(hits[key]["delta"]):
					hits[key] = {"delta": delta_ms, "note": other}
		for key in hits:
			var hit: Dictionary = hits[key]
			var other: Note = hit["note"]
			var delta_ms := float(hit["delta"])
			var level := "error" if delta_ms < SPLASH_ERROR_MS else "warning"
			_add_impossible(chart, issues, counts, "splash", level,
				"Path %d 轨迹经过 %s %d（同角度，相差 %.0f ms）" % [
					note.id, _type_label(other.type), other.id, delta_ms],
				other.beat, [note.id, other.id])
	return


## 轨迹采样：按毫秒均分，最多 24 点；取平面位置的角度，跟手绘轨迹一致。
static func _path_samples(chart: Chart, note: Note) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var total := note.duration()
	var wait := note.slide_wait()
	var move := total - wait
	if move <= 0.0001:
		return result
	var start_ms := chart.timing.beat_to_chart_ms(note.beat + wait)
	var end_ms := chart.timing.beat_to_chart_ms(note.beat + total)
	var count := clampi(ceili((end_ms - start_ms) / 80.0), 2, 24)
	for i in count + 1:
		var relative := wait + move * float(i) / float(count)
		var local := note.path_local_at(relative)
		var angle := note.angle
		if local.length_squared() > 0.000001:
			angle = rad_to_deg(atan2(local.y, local.x))
		result.append({"beat": note.beat + relative, "angle": fposmod(angle, 360.0)})
	return result


## 数值越界 / 负数 / 等待超过总时长。
static func _check_note_bounds(chart: Chart, issues: Array[Dictionary], counts: Dictionary) -> void:
	for note in chart.notes:
		if not chart.note_enabled(note):
			continue
		var fields := [note.beat, note.end_beat, note.angle, note.width, note.tail_angle, note.tail_width,
			note.wait_beat, note.center_u]
		var finite := true
		for value in fields:
			if not is_finite(float(value)):
				finite = false
				break
		if not finite:
			_add_impossible(chart, issues, counts, "bounds", "error",
				"音符 %d 含非法数值（NaN/INF）" % note.id, note.beat, [note.id])
			continue
		if note.beat < -EPS:
			_add_impossible(chart, issues, counts, "bounds", "error",
				"音符 %d 的拍位为负数（%.3f）" % [note.id, note.beat], note.beat, [note.id])
		if note.type == "path" and note.wait_beat > note.duration() + EPS:
			_add_impossible(chart, issues, counts, "wait", "warning",
				"Path %d 的等待 %.2f 拍超过总时长 %.2f 拍，会被截断" % [
					note.id, note.wait_beat, note.duration()], note.beat, [note.id])


static func _check_playability(chart: Chart, issues: Array[Dictionary]) -> void:
	# 按拍预分组，避免每个拍点都扫描全部音符（10k 音符时会退化成 O(n²)）。
	var groups: Dictionary = {}
	for note in chart.notes:
		if not chart.note_enabled(note):
			continue
		if note.type in ["tap", "hold", "path"]:
			var key := snappedf(note.beat, 0.001)
			if not groups.has(key):
				groups[key] = []
			groups[key].append(note)
		if note.type == "path":
			var tail_key := snappedf(note.end_beat, 0.001)
			if not groups.has(tail_key):
				groups[tail_key] = []
			groups[tail_key].append(note)
	for beat_key in groups.keys():
		var beat := float(beat_key)
		var lists := JudgeMath.intervals_for_notes(groups[beat_key], beat)
		if lists.is_empty():
			continue
		var common := JudgeMath.intersect_all(lists)
		if common.is_empty():
			_add(issues, "error", "第 %s 拍同刻目标没有公共角度" % chart.timing.format_beat(beat), "beat:%.3f" % beat)
			continue
		var safe := JudgeMath.subtract(common, JudgeMath.red_intervals(chart.regions, beat))
		if JudgeMath.total_length(safe) <= 0.001:
			_add(issues, "error", "第 %s 拍减去 Limit 区后没有安全落脚点" % chart.timing.format_beat(beat), "beat:%.3f" % beat)
