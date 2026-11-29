class_name PathEdit
extends RefCounted

## 滑行速度的单位是「环半径 / 拍」。默认 1.5 拍走完 1 个环半径。
const DEFAULT_SPEED := 1.0 / 1.5
const MIN_SPEED := 0.15
const MAX_SPEED := 4.0
## 一段 Path 至少留这么长，避免速度拉满时 end_beat 撞上 beat。
const MIN_SLIDE := 0.0625


## 轨迹在归一化平面上的总长度（环半径 = 1）。
static func trace_length(points: Array[Dictionary]) -> float:
	var total := 0.0
	for i in range(1, points.size()):
		var a := Vector2(float(points[i - 1].get("x", 0.0)), float(points[i - 1].get("y", 0.0)))
		var b := Vector2(float(points[i].get("x", 0.0)), float(points[i].get("y", 0.0)))
		total += a.distance_to(b)
	return total


static func note_length(note: Note) -> float:
	return trace_length(note.trace_pts) if note != null and note.type == "path" else 0.0


## 当前速度；长度或滑动段为 0 时回退默认值。
static func speed_of(note: Note) -> float:
	if note == null or note.type != "path":
		return DEFAULT_SPEED
	var length := note_length(note)
	var slide := slide_span(note)
	if length <= 0.0001 or slide <= 0.0001:
		return DEFAULT_SPEED
	return clampf(length / slide, MIN_SPEED, MAX_SPEED)


## 等待拍之后真正滑动的拍数。
static func slide_span(note: Note) -> float:
	var total := maxf(0.0, note.duration())
	return maxf(0.0, total - clampf(note.wait_beat, 0.0, total))


## 按速度算结束拍；等待拍保持不变。
static func end_beat_for(note: Note, speed: float) -> float:
	var length := note_length(note)
	if length <= 0.0001:
		return note.end_beat
	var wait := clampf(note.wait_beat, 0.0, maxf(0.0, note.duration()))
	return note.beat + wait + maxf(MIN_SLIDE, length / clampf(speed, MIN_SPEED, MAX_SPEED))


## 把某一段之后的所有 part 整体平移，保持首尾相接。
static func shift_after(chart: Chart, note: Note, delta: float) -> void:
	if chart == null or note == null or absf(delta) <= 0.000001:
		return
	var chain := chart.path_chain(note)
	var found := false
	for part in chain:
		if part == note:
			found = true
			continue
		if found:
			part.beat += delta
			part.end_beat += delta


## 改速度 = 改结束拍；后面的 part 跟着平移。返回实际结束拍。
static func apply_speed(chart: Chart, note: Note, speed: float, snap: Callable = Callable()) -> float:
	if note == null or note.type != "path" or note_length(note) <= 0.0001:
		return note.end_beat if note != null else 0.0
	var target := end_beat_for(note, speed)
	if snap.is_valid():
		target = float(snap.call(target))
	var old_end := note.end_beat
	note.rescale_path_end(maxf(note.beat + MIN_SLIDE, target))
	shift_after(chart, note, note.end_beat - old_end)
	return note.end_beat


## 改结束拍 = 反推速度；同样平移后面的 part。
static func apply_end_beat(chart: Chart, note: Note, end_beat: float, snap: Callable = Callable()) -> float:
	if note == null or note.type != "path":
		return end_beat
	var target := end_beat
	if snap.is_valid():
		target = float(snap.call(target))
	var old_end := note.end_beat
	note.rescale_path_end(maxf(note.beat + MIN_SLIDE, target))
	shift_after(chart, note, note.end_beat - old_end)
	return note.end_beat
