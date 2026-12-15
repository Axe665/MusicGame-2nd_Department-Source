class_name OsuIO
extends RefCounted

static var last_error: String = ""

const STD_STREAM_STEP := 45.0
const STD_JUMP_DISTANCE := 128.0


## 列出 .osz 里的难度。
##
## [param star_hints] 是「难度名 → 星数」，在线导入时由 osu! 接口带下来；
## 有星数时按星数升序排列（osu 那边的习惯），没有就保持文件顺序。
static func list_osz_difficulties(path: String, star_hints: Dictionary = {}) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var zip := ZIPReader.new()
	if zip.open(path) != OK:
		last_error = "无法打开 .osz：%s" % path
		return result
	var file_index := 0
	for name in zip.get_files():
		if name.get_extension().to_lower() != "osu":
			continue
		var text := zip.read_file(name).get_string_from_utf8()
		var meta := _read_osu_meta(text)
		var version := String(meta.get("version", ""))
		# index 是「压缩包里的原始顺序」，import_osz 按它取 .osu；不支持的模式只跳过、不占位。
		var current_index := file_index
		file_index += 1
		# 导入只认 osu!std；mania/catch/taiko 难度不出现在列表里。
		if int(meta.get("mode", 0)) != 0:
			continue
		result.append({
			"index": current_index,
			"file": name,
			"title": String(meta.get("title", name.get_file().get_basename())),
			"artist": String(meta.get("artist", "")),
			"creator": String(meta.get("creator", "")),
			"version": version,
			"stars": float(star_hints.get(version, -1.0)),
		})
	zip.close()
	return sort_by_stars(result)


## 读取 .osz 里第一个 .osu 的 BeatmapSetID（本地导入时用它去镜像站查星数）。
static func read_beatmap_set_id(path: String) -> int:
	if not FileAccess.file_exists(path):
		return 0
	var zip := ZIPReader.new()
	if zip.open(path) != OK:
		return 0
	var result := 0
	for name in zip.get_files():
		if name.get_extension().to_lower() != "osu":
			continue
		var text := zip.read_file(name).get_string_from_utf8()
		result = _read_beatmap_set_id(text)
		break
	zip.close()
	return result


static func _read_beatmap_set_id(text: String) -> int:
	var section := ""
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.begins_with("[") and line.ends_with("]"):
			section = line.substr(1, line.length() - 2)
			continue
		if section != "Metadata":
			continue
		var split := line.split(":", true, 1)
		if split.size() < 2:
			continue
		if split[0].strip_edges() == "BeatmapSetID":
			return int(split[1].strip_edges())
	return 0


## 从镜像站取「难度名 → 星数」。
## 先用 sayobot（和下载源同一家，字段是 version/star），失败再试 osu.direct（difficulty_rating）。
static func fetch_star_hints(set_id: int, timeout_s: float = 8.0) -> Dictionary:
	if set_id <= 0:
		return {}
	var urls := [
		"https://api.sayobot.cn/v2/beatmapinfo?0=%d" % set_id,
		"https://osu.direct/api/v2/s/%d" % set_id,
	]
	for url in urls:
		var response := await _http_text(url, timeout_s)
		if not bool(response.get("reachable", false)):
			# 连不上就直接放弃，别让离线导入干等两个镜像
			break
		var text := String(response.get("text", ""))
		if text.is_empty():
			continue
		var hints := hints_from_json(JSON.parse_string(text))
		if not hints.is_empty():
			return hints
	return {}


## 把镜像站返回的 JSON 解析成「难度名 → 星数」（抽出来便于测试）。
static func hints_from_json(parsed: Variant) -> Dictionary:
	var hints := {}
	var sources: Array = []
	if parsed is Dictionary:
		sources.append(parsed)
		var data: Variant = (parsed as Dictionary).get("data", null)
		if data is Dictionary:
			sources.append(data)
	for source in sources:
		var block: Dictionary = source
		for item in block.get("bid_data", []):
			if item is Dictionary and item.has("version") and item.has("star"):
				var map: Dictionary = item
				hints[String(map["version"])] = float(map["star"])
		for item in block.get("beatmaps", []):
			if item is Dictionary and item.has("version"):
				var map: Dictionary = item
				var rating := float(map.get("difficulty_rating", 0.0))
				if rating > 0.0:
					hints[String(map["version"])] = rating
	return hints


## 返回 {"reachable": 是否连上并拿到 200, "text": 正文}。
static func _http_text(url: String, timeout_s: float) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return {"reachable": false, "text": ""}
	var http := HTTPRequest.new()
	http.timeout = timeout_s
	tree.root.add_child(http)
	if http.request(url) != OK:
		http.queue_free()
		return {"reachable": false, "text": ""}
	var result: Array = await http.request_completed
	http.queue_free()
	if result.size() < 4:
		return {"reachable": false, "text": ""}
	var connected := int(result[0]) == HTTPRequest.RESULT_SUCCESS
	if not connected or int(result[1]) != 200:
		return {"reachable": connected, "text": ""}
	var body: PackedByteArray = result[3]
	return {"reachable": true, "text": body.get_string_from_utf8()}


## 按星数升序；没有星数（<=0）的排到最后，各自保持原顺序。
static func sort_by_stars(entries: Array) -> Array[Dictionary]:
	var ranked: Array[Dictionary] = []
	var unknown: Array[Dictionary] = []
	for item in entries:
		if not item is Dictionary:
			continue
		var entry: Dictionary = item
		if float(entry.get("stars", -1.0)) > 0.0:
			ranked.append(entry)
		else:
			unknown.append(entry)
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("stars", 0.0)) < float(b.get("stars", 0.0)))
	var result: Array[Dictionary] = []
	result.append_array(ranked)
	result.append_array(unknown)
	return result


static func _read_osu_meta(text: String) -> Dictionary:
	var result := {"mode": 0, "title": "", "artist": "", "creator": "", "version": ""}
	var section := ""
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.begins_with("[") and line.ends_with("]"):
			section = line.substr(1, line.length() - 2)
			continue
		if line.is_empty() or line.begins_with("//"):
			continue
		var split := line.split(":", true, 1)
		if split.size() < 2:
			continue
		var key := split[0].strip_edges()
		var value := split[1].strip_edges()
		match section:
			"General":
				if key == "Mode":
					result["mode"] = int(value)
			"Metadata":
				match key:
					"Title":
						result["title"] = value
					"Artist":
						result["artist"] = value
					"Creator":
						result["creator"] = value
					"Version":
						result["version"] = value
	return result


static func import_osz(path: String, difficulty_index: int = 0) -> Dictionary:
	last_error = ""
	var zip := ZIPReader.new()
	if zip.open(path) != OK:
		last_error = "无法打开 .osz：%s" % path
		return {}
	var files := zip.get_files()
	var charts: Array[String] = []
	for name in files:
		if name.get_extension().to_lower() == "osu":
			charts.append(name)
	if charts.is_empty():
		zip.close()
		last_error = ".osz 中没有 .osu 文件"
		return {}
	if difficulty_index < 0 or difficulty_index >= charts.size():
		difficulty_index = 0
	var chosen := charts[difficulty_index]
	var text := zip.read_file(chosen).get_string_from_utf8()
	if text.is_empty():
		zip.close()
		last_error = "无法读取 %s" % chosen
		return {}
	var parsed := parse_osu(text, path.get_file())
	if parsed.is_empty():
		zip.close()
		last_error = "解析失败：%s" % last_error
		return {}
	var chart: Chart = parsed["chart"]
	var report: Array[String] = parsed["report"]
	if charts.size() > 1:
		report.append("压缩包内有 %d 个难度，已导入第 %d 个：%s" % [charts.size(), difficulty_index + 1, chosen])
	report.append_array(_extract_assets(zip, files, chart, chosen, import_dir(charts)))
	zip.close()
	chart.refresh_ids()
	report.append("完成：%d 个音符，%d 个 BPM 点，offset %.0f ms" % [chart.notes.size(), chart.timing.points.size(), chart.offset_ms])
	return {"chart": chart, "report": "\n".join(report)}


static func parse_osu(text: String, source_name: String = "") -> Dictionary:
	last_error = ""
	var clean := text.strip_edges()
	if clean.begins_with("\ufeff"):
		clean = clean.trim_prefix("\ufeff")
	var lines := clean.split("\n")
	if lines.is_empty() or not lines[0].strip_edges().begins_with("osu file format v"):
		last_error = "不是 .osu 文件"
		return {}
	var section := ""
	var general: Dictionary = {}
	var metadata: Dictionary = {}
	var difficulty: Dictionary = {}
	var timing_raw: Array[Dictionary] = []
	var objects_raw: Array[Dictionary] = []
	var events: Array[String] = []
	for raw_line in lines:
		var line := raw_line.strip_edges()
		if line.is_empty() or line.begins_with("//"):
			continue
		if line.begins_with("[") and line.ends_with("]"):
			section = line.substr(1, line.length() - 2)
			continue
		if section in ["General", "Metadata", "Difficulty"]:
			var split := line.split(":", true, 1)
			if split.size() < 2:
				continue
			var key := split[0].strip_edges()
			var value := split[1].strip_edges()
			if section == "General":
				general[key] = value
			elif section == "Metadata":
				metadata[key] = value
			else:
				difficulty[key] = value
		elif section == "TimingPoints":
			var parts := line.split(",")
			if parts.size() < 2:
				continue
			var entry := {
				"time": float(parts[0]),
				"beat_length": float(parts[1]),
				"meter": int(float(parts[2])) if parts.size() > 2 else 4,
				"uninherited": int(float(parts[6])) if parts.size() > 6 else 1,
			}
			timing_raw.append(entry)
		elif section == "Events":
			events.append(line)
		elif section == "HitObjects":
			var fields := line.split(",")
			if fields.size() < 5:
				continue
			objects_raw.append({
				"x": float(fields[0]),
				"y": float(fields[1]),
				"time": float(fields[2]),
				"type": int(fields[3]),
				"hit_sound": int(fields[4]),
				"fields": fields,
			})
	var mode := int(general.get("Mode", "0"))
	if mode != 0:
		last_error = "只支持 osu!std，当前 Mode=%d" % mode
		return {}
	var slider_multiplier := float(difficulty.get("SliderMultiplier", "1.4"))
	slider_multiplier = maxf(slider_multiplier, 0.1)
	var circle_size := float(difficulty.get("CircleSize", "5"))
	var circle_radius := clampf(54.4 - 4.48 * circle_size, 8.0, 64.0)
	var meta := {
		"title": String(metadata.get("Title", metadata.get("TitleUnicode", source_name.get_basename()))),
		"artist": String(metadata.get("Artist", metadata.get("ArtistUnicode", ""))),
		"creator": String(metadata.get("Creator", "")),
		"version": String(metadata.get("Version", "Imported")),
		"tags": String(metadata.get("Tags", "")),
		"license": "",
		"audio": "",
		"bpm": 120.0,
		"difficulty": String(metadata.get("Version", "Imported")),
		# osu 的宽屏故事板用 854x480 坐标场；不记这个标志会把整张图右移 107 单位。
		"widescreen": String(general.get("WidescreenStoryboard", "0")).strip_edges() == "1",
	}
	var chart := DemoChart.make_empty(meta)
	# make_empty 只拷通用字段；宽屏故事板坐标场标记必须留给预览/编辑器/存盘。
	chart.metadata["widescreen"] = bool(meta.get("widescreen", false))
	chart.timing.points.clear()
	var red_points: Array[Dictionary] = []
	for entry in timing_raw:
		if int(entry["uninherited"]) == 1 and float(entry["beat_length"]) > 0.0:
			red_points.append(entry)
	red_points.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["time"]) < float(b["time"]))
	if red_points.is_empty():
		chart.timing.points.append(TimingPoint.new(0.0, 120.0, 4))
		chart.offset_ms = 0.0
		chart.timing.offset_ms = 0.0
	else:
		var first_time: float = float(red_points[0]["time"])
		var previous_time := first_time
		var previous_beat_length: float = float(red_points[0]["beat_length"])
		var beat := 0.0
		for i in red_points.size():
			var entry: Dictionary = red_points[i]
			if i > 0:
				beat += (float(entry["time"]) - previous_time) / maxf(0.001, previous_beat_length)
				previous_time = float(entry["time"])
				previous_beat_length = float(entry["beat_length"])
			chart.timing.points.append(TimingPoint.new(
				beat,
				60000.0 / maxf(0.001, float(entry["beat_length"])),
				maxi(1, int(entry["meter"]))
			))
		chart.offset_ms = -first_time
		chart.timing.offset_ms = chart.offset_ms
	chart.timing.sort_points()
	# 时间轴已经换成谱面自己的 BPM；组 0 的 BPM 点必须跟着走，否则时间页的
	# BPM 列表还停在 make_empty 时的 120，和实际播放速度对不上。
	chart.sync_group_bpm_points(0, chart.timing.points.duplicate())
	var report: Array[String] = []
	report.append("来源：%s" % source_name)
	report.append("模式：osu!std")
	report.append("BPM 点：%d；offset：%.0f ms；SliderMultiplier：%.2f" % [chart.timing.points.size(), chart.offset_ms, slider_multiplier])
	objects_raw.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["time"]) < float(b["time"]))
	var std_counts := _convert_std_continuous(objects_raw, chart, timing_raw, slider_multiplier, circle_radius, difficulty)
	var deduped := _dedupe_std_simultaneous(chart, std_counts)
	var snapped := ConvertOptimizer.snap_heads_to_path_tails(chart)
	var shift := _shift_chart_to_zero(chart)
	chart.refresh_ids()
	report.append("保留：Tap %d，Path %d，Hold %d；跳过：spinner %d，无效 %d" % [std_counts["tap"], std_counts["path"], std_counts["hold"], std_counts["spinner"], std_counts["invalid"]])
	report.append("Sentakki 转换：circle → 环上 Tap；slider → 段库 Path；lazy/短 → Hold；流向按相邻中点，大跳按两端道差，Path 直接推进到相对终点道。")
	report.append("同刻去重：删除 %d 个；尾判撞头判：吸附 %d 个（鼠标只有一只）。" % [deduped, snapped])
	if shift > 0.001:
		report.append("已整体平移 %.2f 拍，使最早 note 落在 beat 0；offset 调整为 %.0f ms。" % [shift, chart.offset_ms])
	if int(std_counts["spinner"]) > 0:
		report.append("注意：spinner 没有头尾，按设计不导入。")
	return {"chart": chart, "report": report, "_events": events, "_general": general}


static func _shift_chart_to_zero(chart: Chart) -> float:
	if chart == null or chart.notes.is_empty():
		return 0.0
	var min_beat := INF
	for note in chart.notes:
		min_beat = minf(min_beat, note.beat)
	if min_beat >= -0.0001:
		return 0.0
	var delta := -min_beat
	var bpm := maxf(0.001, chart.timing.bpm_at(0.0))
	var meter := chart.timing.beats_per_bar_at(0.0)
	var offset_delta := delta * 60000.0 / bpm
	for point in chart.timing.points:
		point.beat += delta
	for note in chart.notes:
		note.beat += delta
		note.end_beat += delta
	chart.timing.points.append(TimingPoint.new(0.0, bpm, meter))
	chart.timing.sort_points()
	chart.offset_ms += offset_delta
	chart.timing.offset_ms = chart.offset_ms
	return delta


## 鼠标只有一只：同一毫秒的多个 Sentakki 音符只留一个。
## 优先级 Path > Hold > Tap；同优先级取离上一颗（含 Path 尾巴）最近的那颗。
static func _dedupe_std_simultaneous(chart: Chart, counts: Dictionary) -> int:
	var ordered := chart.sorted_notes()
	var kept: Array[Note] = []
	var dropped := 0
	var i := 0
	while i < ordered.size():
		var group: Array[Note] = [ordered[i]]
		var group_ms := chart.timing.beat_to_chart_ms(ordered[i].beat)
		var j := i + 1
		while j < ordered.size() and absf(chart.timing.beat_to_chart_ms(ordered[j].beat) - group_ms) < 1.0:
			group.append(ordered[j])
			j += 1
		var best: Note = group[0]
		var best_score := _std_dedupe_score(best, kept)
		for k in range(1, group.size()):
			var score := _std_dedupe_score(group[k], kept)
			if score > best_score:
				best = group[k]
				best_score = score
		kept.append(best)
		for note in group:
			if note == best:
				continue
			chart.notes.erase(note)
			if counts.has(note.type):
				counts[note.type] = maxi(0, int(counts[note.type]) - 1)
			dropped += 1
		i = j
	return dropped


static func _std_dedupe_score(note: Note, kept: Array[Note]) -> float:
	var priority := 3.0 if note.type == "path" else (2.0 if note.type == "hold" else 1.0)
	var distance := 0.0
	if not kept.is_empty():
		var previous: Note = kept[-1]
		var previous_angle := previous.tail_angle if previous.type == "path" else previous.angle
		distance = absf(JudgeMath.angle_delta(previous_angle, note.angle))
	# 优先级远大于角度差：同刻先保星星，其次再比谁更顺。
	return priority * 1000.0 - distance


static func _convert_std_continuous(objects_raw: Array, chart: Chart, timing_raw: Array[Dictionary], slider_multiplier: float, circle_radius: float, difficulty: Dictionary) -> Dictionary:
	var counts := {"tap": 0, "path": 0, "hold": 0, "spinner": 0, "invalid": 0}
	var play: Array[Dictionary] = []
	for object in objects_raw:
		var type := int(object["type"])
		if type & 8:
			counts["spinner"] += 1
			continue
		if type & 128 or (not (type & 1) and not (type & 2)):
			counts["invalid"] += 1
			continue
		var pos := Vector2(float(object["x"]), float(object["y"]))
		var beat := chart.timing.audio_ms_to_beat(float(object["time"]))
		var is_slider := (type & 2) != 0
		var end_pos := pos
		var duration := 0.0
		var repeats := 1
		var lazy := false
		var raw: Array[Vector2] = []
		if is_slider:
			var fields: Array = object["fields"]
			if fields.size() < 8:
				counts["invalid"] += 1
				continue
			repeats = maxi(1, int(fields[6]))
			duration = _slider_beats(object, chart, timing_raw, slider_multiplier)
			raw = _std_slider_curve(object)
			if raw.size() < 2:
				counts["invalid"] += 1
				continue
			end_pos = raw[-1] if repeats % 2 == 1 else pos
			var scoring_distance := 100.0 * slider_multiplier * _slider_velocity_at(float(object["time"]), timing_raw)
			var tick_distance := scoring_distance / maxf(0.01, float(difficulty.get("SliderTickRate", "1")))
			var progress := _std_lazy_event_progress(float(fields[7]), tick_distance, repeats)
			lazy = _std_is_lazy(raw, pos, circle_radius, progress)
		play.append({
			"pos": pos, "end_pos": end_pos, "beat": beat, "time": float(object["time"]),
			"is_slider": is_slider, "duration": duration, "repeats": repeats,
			"lazy": lazy, "raw": raw,
		})
	if play.is_empty():
		return counts
	play.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["beat"]) < float(b["beat"]))

	var rng := RandomNumberGenerator.new()
	rng.seed = _std_seed(difficulty)
	var current_lane := _std_closest_lane(_std_compass_angle(play[0]["pos"]))
	var stream_dir := 0
	for i in play.size():
		var current: Dictionary = play[i]
		var beat := float(current["beat"])
		var u := _std_lane_u(current_lane)
		var note: Note = null
		var is_path := false
		var end_beat := beat
		var tail_u := u
		var wait_beats := 0.0
		var relative_end_lane := 0
		if bool(current["is_slider"]):
			var duration_beats := float(current["duration"])
			var beat_length := 60000.0 / maxf(1.0, chart.timing.bpm_at(beat))
			var duration_ms := duration_beats * beat_length
			var slide_wait := 1.0
			var can_slide := not bool(current["lazy"]) and duration_ms > 0.0
			if can_slide:
				while slide_wait * beat_length >= duration_ms - 50.0:
					slide_wait /= 2.0
					if slide_wait < 0.5:
						can_slide = false
						break
			if can_slide:
				var velocity := slider_multiplier * _slider_velocity_at(float(current["time"]), timing_raw)
				var move_ms := duration_ms - slide_wait * beat_length
				var parts := SentakkiSlide.choose_parts(move_ms, velocity, rng, true, SentakkiSlide.MAX_PARTS)
				if not parts.is_empty():
					for part in parts:
						relative_end_lane += int(part["lanes"])
					tail_u = fposmod(u - float(relative_end_lane) * 45.0, 360.0)
					var trace := SentakkiSlide.trace_from_parts(u, parts, duration_beats, wait_beats)
					if _std_slide_valid(trace, tail_u, parts, move_ms, velocity):
						end_beat = beat + duration_beats
						wait_beats = slide_wait
						note = Note.new("path", beat, u, 60.0)
						note.end_beat = end_beat
						note.wait_beat = wait_beats
						note.tail_angle = tail_u
						note.tail_width = 52.0
						note.tolerance = 0.24
						note.samples_per_beat = 4.0
						note.space = "plane"
						note.trace_pts = trace
						counts["path"] += 1
						is_path = true
			if not is_path:
				# Sentakki 的 Hold 用滑条完整时长，不夹到下一颗音符。
				end_beat = beat + duration_beats
				note = Note.new("hold", beat, u, 60.0)
				note.end_beat = end_beat
				counts["hold"] += 1
		if note == null:
			note = Note.new("tap", beat, u, 60.0)
			end_beat = beat
			counts["tap"] += 1
		note.id = chart.next_note_id()
		chart.notes.append(note)
		current["end_beat"] = end_beat

		# Sentakki updateCurrentLane()：下一颗是否在 1 拍内、是否大跳、
		# 流向取相邻音符中点，Path 直接推进到自己的相对终点道。
		if i + 1 >= play.size():
			continue
		var next: Dictionary = play[i + 1]
		if float(next["beat"]) - end_beat > 1.0:
			current_lane = _std_closest_lane(_std_compass_angle(next["pos"]))
			stream_dir = 0
			continue
		var previous: Dictionary = play[i - 1] if i > 0 else {}
		if _std_is_jump(current["end_pos"], next["pos"]):
			stream_dir = 0
			current_lane = posmod(current_lane + _std_jump_offset(current, previous, next), 8)
			continue
		var overlapping_end := _std_overlapping(current["end_pos"], next["pos"], circle_radius)
		if previous.is_empty() or float(previous.get("end_beat", previous.get("beat", -INF))) < beat - 1.0:
			var second_next: Dictionary = play[i + 2] if i + 2 < play.size() else {}
			if not second_next.is_empty():
				stream_dir = _std_stream_direction(next, previous, second_next, stream_dir)
			else:
				stream_dir = _std_stream_direction(current, {}, next, stream_dir)
		else:
			stream_dir = _std_stream_direction(current, previous, next, stream_dir)
		if is_path:
			if _std_overlapping(current["pos"], next["pos"], circle_radius):
				continue
			current_lane = posmod(current_lane + relative_end_lane, 8)
		else:
			current_lane = posmod(current_lane + stream_dir, 8)
		if not overlapping_end:
			current_lane = posmod(current_lane + (1 if stream_dir == 0 else stream_dir), 8)
	return counts


static func _std_seed(difficulty: Dictionary) -> int:
	var cs := float(difficulty.get("CircleSize", "5"))
	var od := float(difficulty.get("OverallDifficulty", "5"))
	var ar := float(difficulty.get("ApproachRate", str(od)))
	var hp := float(difficulty.get("DrainRate", "5"))
	return int(roundf(hp + cs)) * 20 + int(od * 41.2) + int(roundf(ar))


## osu 的 y 轴向下；Sentakki 用罗盘角（0 = 上，顺时针）。
static func _std_compass_angle(point: Vector2) -> float:
	return fposmod(rad_to_deg(atan2(point.y - 192.0, point.x - 256.0)) + 90.0, 360.0)


static func _std_compass_between(from: Vector2, to: Vector2) -> float:
	return fposmod(rad_to_deg(atan2(to.y - from.y, to.x - from.x)) + 90.0, 360.0)


## Sentakki getClosestLaneFor：道 0 在 22.5°，平手时取先找到的。
static func _std_closest_lane(compass: float) -> int:
	var best := 0
	var best_delta := INF
	for lane in 8:
		var delta := absf(JudgeMath.angle_delta(22.5 + float(lane) * 45.0, compass))
		if delta < best_delta:
			best_delta = delta
			best = lane
	return best


## 道号 → 设计角（0 = 右，逆时针）。
static func _std_lane_u(lane: int) -> float:
	return fposmod(90.0 - (22.5 + float(lane) * 45.0), 360.0)


static func _std_is_jump(end_pos: Vector2, next_pos: Vector2) -> bool:
	return end_pos.distance_squared_to(next_pos) >= STD_JUMP_DISTANCE * STD_JUMP_DISTANCE


static func _std_overlapping(a: Vector2, b: Vector2, circle_radius: float) -> bool:
	return a.distance_squared_to(b) <= pow(circle_radius * 2.0, 2.0)


## Sentakki getStreamDirection：取当前终点 + 上一点终点 + 下一点（+ 当前起点）
## 的中点，比较中点指向当前终点与下一点的角差符号。
static func _std_stream_direction(original: Dictionary, previous: Dictionary, next: Dictionary, fallback: int) -> int:
	if next.is_empty():
		return fallback
	var midpoint := _std_midpoint_of(original, previous, next)
	var current_angle := _std_compass_between(midpoint, original["end_pos"])
	var next_angle := _std_compass_between(midpoint, next["pos"])
	var delta := JudgeMath.angle_delta(current_angle, next_angle)
	var magnitude := absf(delta)
	if magnitude <= 5.0:
		return fallback
	if absf(magnitude - 180.0) <= 5.0:
		return 0
	return 1 if delta > 0.0 else -1


static func _std_midpoint_of(current: Dictionary, previous: Dictionary, next: Dictionary) -> Vector2:
	var total := Vector2.ZERO
	var count := 0
	total += current["end_pos"]
	count += 1
	if not previous.is_empty():
		total += previous["end_pos"]
		count += 1
	total += next["pos"]
	count += 1
	if current["pos"] != current["end_pos"]:
		total += current["pos"]
		count += 1
	if count > 2:
		return total / float(count)
	return Vector2(256.0, 192.0)


static func _std_jump_offset(current: Dictionary, previous: Dictionary, next: Dictionary) -> int:
	var midpoint := _std_midpoint_of(current, previous, next)
	var angle1 := _std_compass_between(midpoint, current["end_pos"])
	var angle2 := _std_compass_between(midpoint, next["pos"])
	return _std_closest_lane(angle2) - _std_closest_lane(angle1)


## Sentakki isLazySlider 的事件规则：只有 tick / repeat / 尾判这些事件点需要
## 移动光标，事件之间的弧线鼓出 cutoff 不算。事件进度见 _std_lazy_event_progress。
static func _std_is_lazy(raw: Array[Vector2], start: Vector2, circle_radius: float, event_progress: Array[float]) -> bool:
	if raw.size() < 2 or event_progress.is_empty():
		return false
	var cumulative: Array[float] = [0.0]
	var total := 0.0
	for i in range(1, raw.size()):
		total += raw[i].distance_to(raw[i - 1])
		cumulative.append(total)
	if total <= 0.0:
		return false
	var limit_squared := pow(circle_radius * 2.4, 2.0)
	for progress in event_progress:
		if _std_point_at_progress(raw, cumulative, total, progress).distance_squared_to(start) > limit_squared:
			return false
	return true


## Sentakki 的 SliderEventGenerator：tick 距离是 k×tickDistance（不算整段长度），
## 每段末端的 repeat 和最后的尾判都落在路径终点（进度 1.0）。
## pathDistance 是 .osu 里声明的像素长度；<=0 视为非 lazy。
static func _std_lazy_event_progress(path_distance: float, tick_distance: float, span_count: int) -> Array[float]:
	var result: Array[float] = []
	if path_distance <= 0.0 or tick_distance <= 0.0 or span_count < 1:
		return result
	var k := 1
	# shortcut: 事件数封顶 4096（恶意 tickrate / 路径长度），真实谱面远达不到。
	while result.size() < 4096 and float(k) * tick_distance < path_distance - 0.001:
		result.append(float(k) * tick_distance / path_distance)
		k += 1
	result.append(1.0)
	return result


## 按弧长比例取采样曲线上的点（进度 0..1）。
static func _std_point_at_progress(raw: Array[Vector2], cumulative: Array[float], total: float, progress: float) -> Vector2:
	var target := clampf(progress, 0.0, 1.0) * total
	var low := 0
	var high := cumulative.size() - 1
	while low + 1 < high:
		var mid := (low + high) / 2
		if cumulative[mid] <= target:
			low = mid
		else:
			high = mid
	var span := cumulative[high] - cumulative[low]
	var t := 0.0 if span <= 0.000001 else (target - cumulative[low]) / span
	return raw[low].lerp(raw[high], t)


## 段链生成后的后置校验。trace_pts 用单位圆坐标（环半径 = 1），
## 尾点容差 = 2% 轨迹弧长 + 0.002；分段时长按 choose_parts 的口径
## （min_ms × (1 + 1/velocity)）累加，不得超过可用滑动时长。失败就退回 Hold。
static func _std_slide_valid(trace: Array[Dictionary], tail_u: float, parts: Array, move_ms: float, velocity: float) -> bool:
	if trace.size() < 2:
		return false
	var first := Vector2(float(trace[0]["x"]), float(trace[0]["y"]))
	var last := first
	if not is_finite(first.x) or not is_finite(first.y):
		return false
	var total := 0.0
	for i in range(1, trace.size()):
		var point := Vector2(float(trace[i]["x"]), float(trace[i]["y"]))
		if not is_finite(point.x) or not is_finite(point.y):
			return false
		total += point.distance_to(last)
		last = point
	if total <= 0.001:
		return false
	var intended := Vector2(cos(deg_to_rad(tail_u)), sin(deg_to_rad(tail_u)))
	if last.distance_to(intended) > total * 0.02 + 0.002:
		return false
	var factor := 1.0 + 1.0 / maxf(0.25, velocity)
	var sum_ms := 0.0
	for part in parts:
		var part_ms := float(part["min_ms"]) * factor
		if part_ms <= 0.0:
			return false
		sum_ms += part_ms
	return sum_ms <= move_ms


static func _std_slider_curve(object: Dictionary) -> Array[Vector2]:
	var fields: Array = object["fields"]
	var pieces := String(fields[5]).split("|")
	var kind := String(pieces[0])
	var control: Array[Vector2] = [Vector2(float(object["x"]), float(object["y"]))]
	for i in range(1, pieces.size()):
		var xy := pieces[i].split(":")
		if xy.size() >= 2:
			control.append(Vector2(float(xy[0]), float(xy[1])))
	if control.size() < 2:
		return control
	match kind:
		"L":
			return _sample_linear(control)
		"C":
			return _sample_catmull(control)
		"P":
			return _sample_perfect(control)
		_:
			return _sample_bezier(control)


static func _sample_linear(points: Array[Vector2]) -> Array[Vector2]:
	var result: Array[Vector2] = []
	for i in points.size() - 1:
		var a := points[i]
		var b := points[i + 1]
		if a.distance_to(b) < 0.001:
			continue
		for step in 8:
			result.append(a.lerp(b, float(step) / 8.0))
	result.append(points[-1])
	return result


static func _sample_bezier(control: Array[Vector2]) -> Array[Vector2]:
	var segments: Array = []
	var current: Array[Vector2] = []
	for point in control:
		if not current.is_empty() and current[-1].distance_to(point) < 0.001:
			if current.size() >= 2:
				segments.append(current)
			current.clear()
			current.append(point)
			continue
		current.append(point)
	if current.size() >= 2:
		segments.append(current)
	if segments.is_empty():
		return control
	var result: Array[Vector2] = []
	for segment in segments:
		var seg: Array = segment
		if seg.size() == 2:
			for step in 8:
				result.append((seg[0] as Vector2).lerp(seg[1], float(step) / 8.0))
		else:
			var steps := maxi(12, seg.size() * 6)
			for step in steps:
				result.append(_bezier_point(seg, float(step) / float(steps)))
	result.append(control[-1])
	return result


static func _bezier_point(control: Array, t: float) -> Vector2:
	var points: Array = control.duplicate()
	for level in range(points.size() - 1, 0, -1):
		for i in level:
			points[i] = (points[i] as Vector2).lerp(points[i + 1] as Vector2, t)
	return points[0] as Vector2


static func _sample_catmull(control: Array[Vector2]) -> Array[Vector2]:
	var result: Array[Vector2] = []
	var count := control.size()
	if count < 2:
		return control
	for i in count - 1:
		var p0 := control[maxi(0, i - 1)]
		var p1 := control[i]
		var p2 := control[i + 1]
		var p3 := control[mini(count - 1, i + 2)]
		if p1.distance_to(p2) < 0.001:
			continue
		for step in 12:
			result.append(_catmull_point(p0, p1, p2, p3, float(step) / 12.0))
	result.append(control[-1])
	return result


static func _catmull_point(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)


static func _sample_perfect(control: Array[Vector2]) -> Array[Vector2]:
	if control.size() < 3:
		return _sample_linear(control)
	var points: Array[Vector2] = []
	for point in control:
		if points.is_empty() or points[-1].distance_to(point) > 0.001:
			points.append(point)
		if points.size() == 3:
			break
	if points.size() < 3:
		return _sample_linear(control)
	var center := _circumcenter(points[0], points[1], points[2])
	if not center.is_finite() or center == Vector2(INF, INF):
		return _sample_linear(control)
	var radius := points[0].distance_to(center)
	if radius < 0.001:
		return _sample_linear(control)
	var a0 := atan2(points[0].y - center.y, points[0].x - center.x)
	var a1 := atan2(points[1].y - center.y, points[1].x - center.x)
	var a2 := atan2(points[2].y - center.y, points[2].x - center.x)
	var ccw := fposmod(a1 - a0, TAU) <= fposmod(a2 - a0, TAU)
	if ccw:
		if a2 < a0:
			a2 += TAU
	else:
		if a2 > a0:
			a2 -= TAU
	var result: Array[Vector2] = []
	for step in 32:
		var angle := lerpf(a0, a2, float(step) / 32.0)
		result.append(center + Vector2(cos(angle), sin(angle)) * radius)
	for i in range(3, control.size()):
		var previous := result[-1]
		var next := control[i]
		for step in 8:
			result.append(previous.lerp(next, float(step) / 8.0))
		result.append(next)
	result.append(control[-1])
	return result


static func _circumcenter(a: Vector2, b: Vector2, c: Vector2) -> Vector2:
	var d := 2.0 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y))
	if absf(d) < 0.0001:
		return Vector2(INF, INF)
	var a2 := a.length_squared()
	var b2 := b.length_squared()
	var c2 := c.length_squared()
	var ux := (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d
	var uy := (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d
	return Vector2(ux, uy)


static func _slider_beats(object: Dictionary, chart: Chart, timing_raw: Array[Dictionary], slider_multiplier: float) -> float:
	var slides := maxi(1, int(object["fields"][6])) if object["fields"].size() >= 8 else 1
	return _slider_one_pass_beats(object, timing_raw, slider_multiplier) * float(slides)


static func _slider_one_pass_beats(object: Dictionary, timing_raw: Array[Dictionary], slider_multiplier: float) -> float:
	var fields: Array = object["fields"]
	if fields.size() < 8:
		return 0.0
	var length := maxf(0.0, float(fields[7]))
	var sv := _slider_velocity_at(float(object["time"]), timing_raw)
	return length / maxf(0.001, slider_multiplier * 100.0 * sv)


static func _slider_velocity_at(time: float, timing_raw: Array[Dictionary]) -> float:
	var sv := 1.0
	var sorted := timing_raw.duplicate()
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["time"]) < float(b["time"]))
	for entry in sorted:
		if float(entry["time"]) > time + 0.001:
			break
		if int(entry["uninherited"]) == 1:
			sv = 1.0
		else:
			var beat_length := float(entry["beat_length"])
			if beat_length < 0.0:
				sv = -100.0 / beat_length
	return maxf(0.01, sv)


## 同一份 .osz 的所有难度共用一个素材目录：音频 / 曲绘 / 故事板只解一次。
## 按难度分别取目录时，7 个难度会把同一套素材各存一份（用户遇到过 64MB 的导出包）。
static func import_dir(charts: Array[String]) -> String:
	var key := ""
	for name in charts:
		key += String(name) + "\n"
	var base := "chart"
	if not charts.is_empty():
		base = charts[0].get_file().get_basename().validate_filename()
	return "user://imports/%s_%s" % [base, key.md5_text().substr(0, 8)]


static func _extract_assets(zip: ZIPReader, files: PackedStringArray, chart: Chart, chosen: String, target_dir: String) -> Array[String]:
	var report: Array[String] = []
	var main := chosen
	var text := zip.read_file(main).get_string_from_utf8()
	var general := _key_values(text, "General")
	var audio_name := String(general.get("AudioFilename", ""))
	var found_audio := _find_file(files, audio_name)
	if not found_audio.is_empty():
		var target := target_dir + "/" + found_audio.get_file()
		_write_zip_file(zip, found_audio, target)
		chart.audio_path = target
		report.append("音频：%s" % target)
	else:
		report.append("音频：未找到 %s" % audio_name)
	var events := _lines_in_section(text, "Events")
	for line in events:
		var parts := line.split(",")
		if parts.size() >= 3 and parts[0].strip_edges() == "0":
			var background := parts[2].strip_edges().trim_prefix("\"").trim_suffix("\"")
			var found := _find_file(files, background)
			if not found.is_empty():
				var target := target_dir + "/" + found.get_file()
				_write_zip_file(zip, found, target)
				chart.metadata["background"] = target
				report.append("背景：%s" % target)
			break
	for line in events:
		var parts := line.split(",")
		if parts.size() >= 3 and parts[0].strip_edges() == "Video":
			var video := parts[2].strip_edges().trim_prefix("\"").trim_suffix("\"")
			var found := _find_file(files, video)
			if not found.is_empty():
				var target := target_dir + "/" + found.get_file()
				_write_zip_file(zip, found, target)
				chart.video_path = target
				report.append("视频：%s（直接解码）" % target)
			break
	# ── storyboard：内联 [Events]（primary）和共享 .osb 都要解析并合并 ──
	var sb_text := ""
	var sb_name := ""
	var osb_text := ""
	for name in files:
		if name.get_extension().to_lower() == "osb":
			sb_name = name
			osb_text = zip.read_file(name).get_string_from_utf8()
			break
	var inline_text := _inline_storyboard(text)
	if not inline_text.is_empty() and not osb_text.is_empty():
		sb_text = inline_text + "\n" + osb_text
	elif not inline_text.is_empty():
		sb_text = inline_text
	else:
		sb_text = osb_text
	var sb_dir := target_dir + "/sb"
	if sb_name.is_empty():
		# 内联 [Events] 可能每个难度都不一样：单独放，免得共用目录里互相覆盖。
		sb_dir = "%s/sb_%s" % [target_dir, chosen.md5_text().substr(0, 8)]
	if not sb_text.is_empty():
		var board := Storyboard.parse(sb_text, sb_name, _osu_format_version(text))
		if not board.sprites.is_empty():
			DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(sb_dir))
			var copied := 0
			var missing := 0
			for ref in board.referenced_files:
				var found := _find_file(files, ref)
				if found.is_empty():
					missing += 1
					continue
				_write_zip_file(zip, found, sb_dir + "/" + found.get_file())
				copied += 1
			var handle := FileAccess.open(sb_dir + "/storyboard.osb", FileAccess.WRITE)
			if handle != null:
				handle.store_string(sb_text)
				handle.close()
			chart.metadata["storyboard"] = sb_dir
			report.append("故事板：%d 个对象 / %d 张素材（缺 %d）" % [board.sprites.size(), copied, missing])
	return report


## 从 .osu 的内联 [Events] / [Variables] 抽出整个故事板块（声明 + 命令 + 背景行）。
## 只挑 Sprite/Animation 行会丢掉所有命令，导入后对象就永远不可见。
static func _inline_storyboard(text: String) -> String:
	var lines: Array[String] = []
	var section := ""
	var emitted := ""
	for raw_line in text.split("\n"):
		var line := raw_line.rstrip("\r")
		var stripped := line.strip_edges()
		if stripped.begins_with("[") and stripped.ends_with("]"):
			section = stripped.substr(1, stripped.length() - 2).to_lower()
			continue
		if section != "events" and section != "variables":
			continue
		if stripped.is_empty():
			continue
		if section != emitted:
			lines.append("[%s]" % ("Events" if section == "events" else "Variables"))
			emitted = section
		lines.append(line)
	return "\n".join(lines)


static func _osu_format_version(text: String) -> int:
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges().to_lower()
		if line.begins_with("osu file format v"):
			return int(line.substr("osu file format v".length()))
		if line.begins_with("["):
			break
	return 0


static func _find_file(files: PackedStringArray, wanted: String) -> String:
	if wanted.is_empty():
		return ""
	var target := wanted.replace("\\", "/").to_lower()
	for name in files:
		if name.replace("\\", "/").get_file().to_lower() == target.get_file():
			return name
	return ""


static func _write_zip_file(zip: ZIPReader, name: String, target: String) -> void:
	var data := zip.read_file(name)
	if data.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(target.get_base_dir()))
	var file := FileAccess.open(target, FileAccess.WRITE)
	if file != null:
		file.store_buffer(data)
		file.close()


static func _key_values(text: String, section_name: String) -> Dictionary:
	var result := {}
	var section := ""
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.begins_with("[") and line.ends_with("]"):
			section = line.substr(1, line.length() - 2)
			continue
		if section != section_name or line.is_empty() or line.begins_with("//"):
			continue
		var split := line.split(":", true, 1)
		if split.size() >= 2:
			result[split[0].strip_edges()] = split[1].strip_edges()
	return result


static func _lines_in_section(text: String, section_name: String) -> Array[String]:
	var result: Array[String] = []
	var section := ""
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.begins_with("[") and line.ends_with("]"):
			section = line.substr(1, line.length() - 2)
			continue
		if section == section_name and not line.is_empty() and not line.begins_with("//"):
			result.append(line)
	return result
