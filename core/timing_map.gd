class_name TimingMap
extends RefCounted

const MAX_BEAT_SUBDIVISIONS := 64
const MAX_ANGLE_DIVISIONS := 360

var points: Array[TimingPoint] = []
## Time-signature keyframes. Empty = legacy mode: use each TimingPoint's
## `beats_per_bar` as an x/4 meter, which keeps old charts byte-stable.
var signatures: Array[TimeSignature] = []
var offset_ms: float = 0.0


func _init() -> void:
	points = [TimingPoint.new(0.0, 120.0, 4)]


## 已排好且无重复拍时直接返回：这个函数每帧被调几千次，排序+去重不能每次真做。
func _points_ready() -> bool:
	if points.is_empty():
		return false
	for i in range(1, points.size()):
		if points[i].beat <= points[i - 1].beat:
			return false
	return true


func sort_points() -> void:
	if _points_ready():
		return
	points.sort_custom(func(a: TimingPoint, b: TimingPoint) -> bool: return a.beat < b.beat)
	if points.is_empty():
		points = [TimingPoint.new(0.0, 120.0, 4)]
	var deduped: Array[TimingPoint] = []
	for point in points:
		if not deduped.is_empty() and is_equal_approx(deduped[-1].beat, point.beat):
			deduped[-1] = point
		else:
			deduped.append(point)
	points = deduped


func bpm_at(beat: float) -> float:
	var result := 120.0
	for point in points:
		if point.beat <= beat + 0.0001:
			result = point.bpm
		else:
			break
	return result


func _legacy_beats_per_bar_at(beat: float) -> int:
	var result := 4
	for point in points:
		if point.beat <= beat + 0.0001:
			result = point.beats_per_bar
		else:
			break
	return maxi(result, 1)


## 分子（每小节多少个分母单位）。旧谱没有 signatures 时沿用 BPM 点的 x/4。
func beats_per_bar_at(beat: float) -> int:
	if signatures.is_empty():
		return _legacy_beats_per_bar_at(beat)
	return maxi(1, signature_at(beat).numerator)


func beat_unit_at(beat: float) -> float:
	if signatures.is_empty():
		return 1.0
	return signature_at(beat).unit_beats()


## 一小节等于多少个四分音符（6/8 → 3，与 3/4 同为 3 拍，但拍线细分不同）。
func bar_length_at(beat: float) -> float:
	if signatures.is_empty():
		return float(_legacy_beats_per_bar_at(beat))
	return signature_at(beat).bar_beats()


func is_signature_line(beat: float) -> bool:
	if signatures.is_empty():
		# 旧谱：拍线固定在整数拍，无需构造临时拍号数组。
		return absf(beat - roundf(beat)) <= 0.001
	var sig := signature_at(beat)
	var unit := sig.unit_beats()
	if unit <= 0.0001:
		return false
	return absf(beat - (sig.beat + roundf((beat - sig.beat) / unit) * unit)) <= 0.001


func bar_start_beat(beat: float) -> float:
	if signatures.is_empty():
		var length := bar_length_at(beat)
		return floorf(beat / length + 0.000001) * length
	var rows := _effective_signatures()
	var last := rows[0]
	for row in rows:
		if row.beat <= beat + 0.0001:
			last = row
		else:
			break
	var length := maxf(0.0001, last.bar_beats())
	return last.beat + floorf((beat - last.beat) / length + 0.000001) * length


## 第 bar_index 个小节（从 0 起）的起始拍。与 bar_index_at/beat_lines 使用同一套
## 「拍号切换处不足一小节也算一小节」的计数，parse_beat 才能正确反推。
func bar_start_for_index(bar_index: int) -> float:
	var rows := _effective_signatures()
	var bars := 0.0
	for i in rows.size():
		var row := rows[i]
		var next := rows[i + 1].beat if i + 1 < rows.size() else INF
		var length := maxf(0.0001, row.bar_beats())
		var count := INF if next == INF else float(maxi(0, int(ceilf((next - row.beat) / length - 0.000001))))
		if float(bar_index) < bars + count:
			return row.beat + (float(bar_index) - bars) * length
		bars += count
	return rows[-1].beat + (float(bar_index) - bars) * maxf(0.0001, rows[-1].bar_beats())


func bar_index_at(beat: float) -> int:
	if signatures.is_empty():
		return maxi(0, floori(beat / maxf(0.0001, bar_length_at(beat)) + 0.000001))
	var rows := _effective_signatures()
	var bars := 0
	for i in rows.size():
		var row := rows[i]
		var next := rows[i + 1].beat if i + 1 < rows.size() else INF
		var length := maxf(0.0001, row.bar_beats())
		if beat + 0.0001 < next:
			return bars + maxi(0, floori((beat - row.beat) / length + 0.000001))
		# 拍号在下一段中途切换时，剩下不足一小节的部分也算一小节，否则
		# 切换点会和前一段的最后小节共用同一个编号。
		bars += maxi(0, int(ceilf((next - row.beat) / length - 0.000001)))
	return bars


## Time signature in effect at `beat`. Falls back to the BPM point's x/4 meter.
func signature_at(beat: float) -> TimeSignature:
	if signatures.is_empty():
		return TimeSignature.new(0.0, _legacy_beats_per_bar_at(beat), 4)
	sort_signatures()
	if signatures[0].beat > beat + 0.0001:
		return TimeSignature.new(0.0, _legacy_beats_per_bar_at(0.0), 4)
	var last := signatures[0]
	for row in signatures:
		if row.beat <= beat + 0.0001:
			last = row
		else:
			break
	return last


## Empty signature list with a 4/4 lead-in when the first keyframe starts late.
func _effective_signatures() -> Array[TimeSignature]:
	if not signatures.is_empty():
		sort_signatures()
		if signatures[0].beat <= 0.0001:
			return signatures
		var rows: Array[TimeSignature] = [TimeSignature.new(0.0, _legacy_beats_per_bar_at(0.0), 4)]
		rows.append_array(signatures)
		return rows
	var rows: Array[TimeSignature] = []
	var previous := 4
	for point in points:
		var meter := maxi(1, point.beats_per_bar)
		if rows.is_empty() and point.beat > 0.0001 and meter != 4:
			rows.append(TimeSignature.new(0.0, 4, 4))
		if meter != previous or rows.is_empty():
			rows.append(TimeSignature.new(maxf(0.0, point.beat), meter, 4))
			previous = meter
	if rows.is_empty():
		rows.append(TimeSignature.new(0.0, 4, 4))
	return rows


func _signatures_sorted() -> bool:
	for i in range(1, signatures.size()):
		if signatures[i].beat <= signatures[i - 1].beat:
			return false
	return true


func sort_signatures() -> void:
	if _signatures_sorted():
		return
	signatures.sort_custom(func(a: TimeSignature, b: TimeSignature) -> bool: return a.beat < b.beat)
	var deduped: Array[TimeSignature] = []
	for row in signatures:
		if not deduped.is_empty() and absf(deduped[-1].beat - row.beat) <= 0.001:
			deduped[-1] = row
		else:
			deduped.append(row)
	signatures = deduped


## Turn legacy per-point `beats_per_bar` values into explicit x/4 keyframes.
func ensure_signatures() -> void:
	if not signatures.is_empty():
		sort_signatures()
		return
	signatures = _effective_signatures()
	sort_signatures()


func set_signature(beat: float, numerator: int, denominator: int) -> TimeSignature:
	ensure_signatures()
	for row in signatures:
		if absf(row.beat - beat) <= 0.001:
			row.beat = beat
			row.numerator = numerator
			row.denominator = denominator
			sort_signatures()
			return row
	var row := TimeSignature.new(beat, numerator, denominator)
	signatures.append(row)
	sort_signatures()
	return row


func remove_signature_at(beat: float) -> bool:
	if signatures.is_empty():
		return false
	for i in signatures.size():
		if absf(signatures[i].beat - beat) <= 0.001:
			signatures.remove_at(i)
			return true
	return false


## 全谱小节长度一致时返回长度，否则 0（混合拍号不分带）。
func uniform_bar_length() -> float:
	if signatures.is_empty():
		if points.is_empty():
			return 4.0
		var first := maxi(1, points[0].beats_per_bar)
		for point in points:
			if maxi(1, point.beats_per_bar) != first:
				return 0.0
		return float(first)
	var rows := _effective_signatures()
	var first := rows[0].bar_beats()
	for row in rows:
		if absf(row.bar_beats() - first) > 0.0001:
			return 0.0
	return first


## 全谱拍号一致时返回分子，否则返回 0（混合拍号没法用整数小节分带）。
func uniform_beats_per_bar() -> int:
	if signatures.is_empty():
		if points.is_empty():
			return 4
		var first := maxi(1, points[0].beats_per_bar)
		for point in points:
			if maxi(1, point.beats_per_bar) != first:
				return 0
		return first
	if uniform_bar_length() <= 0.0:
		return 0
	return beats_per_bar_at(0.0)


func beat_to_chart_ms(beat: float) -> float:
	sort_points()
	return beat_to_ms_sorted(beat)


## 与 beat_to_chart_ms 相同，但假设 points 已经排好序（调用方先跑一次 sort_points）。
## 波形这类每帧按行查几百个拍的循环用它，省掉重复排序。
func beat_to_ms_sorted(beat: float) -> float:
	if beat < 0.0:
		return beat * 60000.0 / maxf(0.001, bpm_at(0.0))
	var cursor := 0.0
	var ms := 0.0
	var bpm := bpm_at(0.0)
	for point in points:
		if point.beat <= 0.0:
			bpm = point.bpm
			continue
		if point.beat >= beat:
			break
		ms += (point.beat - cursor) * 60000.0 / maxf(0.001, bpm)
		cursor = point.beat
		bpm = point.bpm
	ms += (beat - cursor) * 60000.0 / maxf(0.001, bpm)
	return ms


func chart_ms_to_beat(ms: float) -> float:
	sort_points()
	if ms < 0.0:
		return ms * maxf(0.001, bpm_at(0.0)) / 60000.0
	var cursor := 0.0
	var bpm := bpm_at(0.0)
	var remaining := ms
	for point in points:
		if point.beat <= 0.0:
			bpm = point.bpm
			continue
		var span_ms := (point.beat - cursor) * 60000.0 / maxf(0.001, bpm)
		if remaining <= span_ms:
			return cursor + remaining * maxf(0.001, bpm) / 60000.0
		remaining -= span_ms
		cursor = point.beat
		bpm = point.bpm
	return cursor + remaining * maxf(0.001, bpm) / 60000.0


func beat_to_audio_ms(beat: float) -> float:
	return beat_to_chart_ms(beat) - offset_ms


func audio_ms_to_beat(audio_ms: float) -> float:
	return chart_ms_to_beat(audio_ms + offset_ms)


## 某个音符“从圆心开始飞出”的拍号。
## 预读是固定毫秒（`pre_ms`），这里按毫秒反推成拍号：变 BPM 的段落里
## 这根“起飞拍号”不会跟着当前 BPM 变，所以音符不会在 BPM 变化那一拍忽然提前/消失。
func spawn_beat(target_beat: float, pre_ms: float) -> float:
	return chart_ms_to_beat(beat_to_chart_ms(target_beat) - maxf(0.0, pre_ms))


## 0..1 的接近进度：直接按毫秒算，所以跨 BPM 段也是恒速。
func approach(target_beat: float, current_beat: float, pre_ms: float) -> float:
	var target_ms := beat_to_chart_ms(target_beat)
	var current_ms := beat_to_chart_ms(current_beat)
	var span := maxf(0.001, maxf(0.0, pre_ms))
	return clampf((current_ms - (target_ms - span)) / span, 0.0, 1.0)


## from_beat → to_beat 之间，current_beat 走到哪儿了（按毫秒比例，跨 BPM 恒速）。
func ms_fraction(from_beat: float, to_beat: float, current_beat: float) -> float:
	var start_ms := beat_to_chart_ms(from_beat)
	var end_ms := beat_to_chart_ms(to_beat)
	var now_ms := beat_to_chart_ms(current_beat)
	return clampf((now_ms - start_ms) / maxf(0.001, end_ms - start_ms), 0.0, 1.0)


static func parse_positive_int(text: String, max_value: int) -> int:
	## Shared editor input rule: only positive integers within the drawable
	## range are accepted; anything else returns 0.
	var clean := text.strip_edges()
	if clean.is_empty() or not clean.is_valid_int():
		return 0
	var value := int(clean)
	if value < 1 or value > max_value:
		return 0
	return value


static func parse_beat_subdivision(text: String) -> int:
	return parse_positive_int(text, MAX_BEAT_SUBDIVISIONS)


## 角度等分数：360 必须能被 N 整除（12 → 30°，24 → 15°）。不合法返回 0。
static func parse_angle_divisions(text: String) -> int:
	var value := parse_positive_int(text, MAX_ANGLE_DIVISIONS)
	if value < 2 or 360 % value != 0:
		return 0
	return value


static func is_angle_division(value: int) -> bool:
	return value >= 2 and value <= MAX_ANGLE_DIVISIONS and 360 % value == 0


## 最近的合法等分数（输入 7 → 8，输入 11 → 12），用来提示用户。
static func nearest_angle_divisions(value: int) -> int:
	if is_angle_division(value):
		return value
	var best := 12
	var best_delta := 1 << 30
	for n in range(2, MAX_ANGLE_DIVISIONS + 1):
		if 360 % n != 0:
			continue
		var delta := absi(n - value)
		if delta <= best_delta:
			best_delta = delta
			best = n
	return best


static func normalize_bpm(value: float) -> float:
	## Keep at most three decimals. A BPM whose rounded fraction has only one
	## decimal digit is rounded to the nearest integer, as requested by the
	## new-chart import flow.
	var rounded := roundf(value * 1000.0) / 1000.0
	var fraction := absf(rounded - roundf(rounded))
	var thousandths := int(roundf(fraction * 1000.0))
	if thousandths > 0 and thousandths % 100 == 0:
		return roundf(rounded)
	return rounded


static func normalize_offset_ms(value: float) -> float:
	var rounded := roundf(value * 1000.0) / 1000.0
	return 0.0 if is_zero_approx(rounded) else rounded


static func beat_subdivision_offsets(divisions: int) -> PackedFloat32Array:
	## Offsets inside one beat, excluding the beat line itself. For example
	## 4 returns [0.25, 0.5, 0.75], i.e. 4−1 thin lines split the beat in 4.
	var offsets := PackedFloat32Array()
	var count := clampi(divisions, 1, MAX_BEAT_SUBDIVISIONS)
	if count <= 1:
		return offsets
	var step := 1.0 / float(count)
	for index in range(1, count):
		offsets.append(step * float(index))
	return offsets


## 角度格线在 u∈(0,1) 上的位置：N 等分就有 N−1 条内部线。
static func angle_line_offsets(divisions: int) -> PackedFloat32Array:
	var offsets := PackedFloat32Array()
	var n := divisions if is_angle_division(divisions) else 12
	for index in range(1, n):
		offsets.append(float(index) / float(n))
	return offsets


static func nearest_beat_subdivision(beat: float, divisions: int) -> float:
	## Nearest horizontal 小节线 position: beat lines plus the N−1 fine lines
	## configured by the 小节线 input. The whole grid is recalculated from the
	## current N so changing the input immediately changes the snap targets.
	var count := clampi(divisions, 1, MAX_BEAT_SUBDIVISIONS)
	var step := 1.0 / float(count)
	return roundf(beat / step) * step


## 最近的角度格线位置，**包含 0 和 1 两条边**（0° 与 360° 是同一个接缝，两边都能放）。
static func nearest_angle_u(u: float, divisions: int) -> float:
	var n := divisions if is_angle_division(divisions) else 12
	return clampf(roundf(u * float(n)) / float(n), 0.0, 1.0)


func format_beat(beat: float, divide: int = 0) -> String:
	var sig := signature_at(beat)
	var unit := sig.unit_beats()
	var bar := bar_index_at(beat)
	var within := beat - bar_start_beat(beat)
	var step := roundi(within / maxf(0.0001, unit))
	var denominator := divide if divide > 0 else sig.denominator
	# 小节号从 1 起，和编辑器左侧标尺一致。
	return "%d:%d:%d" % [bar + 1, step, denominator]


func parse_beat(text: String) -> float:
	var clean := text.strip_edges()
	if clean.contains(":"):
		var parts := clean.split(":")
		if parts.size() >= 2:
			var bar := float(parts[0])
			var numerator := float(parts[1])
			var denominator := float(parts[2]) if parts.size() > 2 else float(signature_at(0.0).denominator)
			return bar_start_for_index(int(bar) - 1) + numerator * (4.0 / maxf(0.001, denominator))
	return float(clean)


## Beat lines with bar/beat classification for the canvas ruler.
## Every denominator unit gets a line; signature changes always start a bar.
## 返回 5 份平行数组：[beat, bar, unit, denominator, bar_line]。
## 画布网格一屏要几百拍，每拍建一个 Dictionary 实测 0.4ms，所以热路径用打包版。
func beat_lines_packed(from_beat: float, to_beat: float, max_count: int = 4096) -> Array:
	var beats := PackedFloat64Array()
	var bars_out := PackedInt32Array()
	var units := PackedInt32Array()
	var denominators := PackedInt32Array()
	var bar_flags := PackedByteArray()
	if to_beat < from_beat:
		return [beats, bars_out, units, denominators, bar_flags]
	var rows := _effective_signatures()
	var bars := 0
	for i in rows.size():
		var row := rows[i]
		var next := rows[i + 1].beat if i + 1 < rows.size() else INF
		var unit := maxf(0.0001, row.unit_beats())
		var length := maxf(0.0001, row.bar_beats())
		if next <= from_beat + 0.0001:
			bars += maxi(0, int(ceilf((next - row.beat) / length - 0.000001)))
			continue
		if row.beat > to_beat + 0.0001:
			break
		var start := maxf(from_beat, row.beat)
		var index := ceilf((start - row.beat) / unit - 0.000001)
		var beat := row.beat + index * unit
		while beat <= to_beat + 0.0001 and beat < next - 0.000001:
			var within := beat - row.beat
			var bar_offset := floorf(within / length + 0.000001) * length
			beats.append(snappedf(beat, 0.000001))
			bars_out.append(bars + int(roundf(bar_offset / length)))
			units.append(int(roundf((within - bar_offset) / unit)) + 1)
			denominators.append(row.denominator)
			bar_flags.append(1 if absf(within - bar_offset) <= 0.0001 else 0)
			if beats.size() >= max_count:
				return [beats, bars_out, units, denominators, bar_flags]
			beat += unit
		bars += maxi(0, int(ceilf((minf(next, to_beat + unit) - row.beat) / length - 0.000001)))
	return [beats, bars_out, units, denominators, bar_flags]


## beat_lines 的字典版：给条目少的调用方（预览/事件轨/测试）保留原来的返回值。
func beat_lines(from_beat: float, to_beat: float, max_count: int = 4096) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var packed := beat_lines_packed(from_beat, to_beat, max_count)
	var beats: PackedFloat64Array = packed[0]
	var bars: PackedInt32Array = packed[1]
	var units: PackedInt32Array = packed[2]
	var denominators: PackedInt32Array = packed[3]
	var bar_flags: PackedByteArray = packed[4]
	for i in beats.size():
		result.append({
			"beat": beats[i],
			"bar": bars[i],
			"unit": units[i],
			"denominator": denominators[i],
			"bar_line": bar_flags[i] != 0,
		})
	return result
