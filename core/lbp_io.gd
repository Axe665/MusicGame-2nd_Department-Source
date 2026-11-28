class_name LBPIO
extends RefCounted

static var last_error: String = ""
## 导出成功但有东西没打包（素材路径不存在）时写这里，调用方可以当警告提示。
static var last_warning: String = ""


static func export_to_file(chart: Chart, path: String) -> Error:
	if chart == null:
		last_error = "没有谱面"
		return ERR_INVALID_PARAMETER
	var text := export_chart(chart)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		last_error = "无法写入 %s：%s" % [path, error_string(FileAccess.get_open_error())]
		return FileAccess.get_open_error()
	file.store_string(text)
	file.close()
	return OK


static func export_chart(chart: Chart) -> String:
	var lines: Array[String] = ["lbp file format v2", ""]
	lines.append("[General]")
	lines.append("FormatVersion: 2.1")
	lines.append("Mode: Ring")
	lines.append("Audio: %s" % _clean(chart.audio_path))
	lines.append("Background: %s" % _clean(String(chart.metadata.get("background", ""))))
	lines.append("PreviewTime: 0")
	lines.append("Offset: %s" % _num(chart.offset_ms))
	lines.append("JudgeProfile: standard")
	lines.append("Difficulty: %s" % _clean(chart.difficulty))
	lines.append("")
	if not chart.video_path.is_empty():
		lines.append("[Video]")
		lines.append("Path: %s" % _clean(chart.video_path))
		lines.append("Offset: %s" % _num(chart.video_offset_ms))
		lines.append("FPS: %s" % _num(chart.video_fps))
		lines.append("Muted: 1")
		lines.append("Loop: 0")
		lines.append("Opacity: %s" % _num(chart.video_opacity))
		lines.append("")
	lines.append("[Metadata]")
	lines.append("Title: %s" % _clean(String(chart.metadata.get("title", ""))))
	lines.append("Artist: %s" % _clean(String(chart.metadata.get("artist", ""))))
	lines.append("Creator: %s" % _clean(String(chart.metadata.get("creator", ""))))
	lines.append("Version: %s" % _clean(String(chart.metadata.get("version", chart.difficulty))))
	lines.append("Tags: %s" % _clean(String(chart.metadata.get("tags", ""))))
	lines.append("License: %s" % _clean(String(chart.metadata.get("license", ""))))
	lines.append("")
	lines.append("[TimingPoints]")
	var timing := chart.timing.points.duplicate()
	timing.sort_custom(func(a: TimingPoint, b: TimingPoint) -> bool: return a.beat < b.beat)
	for point in timing:
		lines.append("%s,%s,%d" % [_beat(chart, point.beat), _num(point.bpm), point.beats_per_bar])
	lines.append("")
	lines.append("[BoundaryShapes]")
	for shape in chart.sorted_shapes():
		lines.append("shape,%s,%d" % [shape.id, 1 if shape.closed else 0])
		var segments := shape.sorted_segments()
		for segment in segments:
			var suffix := ",1" if segment.gap else ""
			lines.append("seg,%s,%s,%s,%s,%s,%s,%s,%s,%s%s" % [
				shape.id, _num(segment.u0), _num(segment.u1),
				_num(segment.p0.x), _num(segment.p0.y),
				_num(segment.p1.x), _num(segment.p1.y),
				segment.ix, segment.iy, suffix,
			])
	lines.append("")
	if not chart.shape_keys.is_empty():
		lines.append("[BoundaryKeys]")
		var keys := chart.sorted_shape_keys()
		for key in keys:
			lines.append("key,%s,%s,%s" % [
				_beat(chart, float(key.get("beat", 0.0))),
				String(key.get("shape_id", "")),
				String(key.get("easing", "in-out")),
			])
		lines.append("")
	if not chart.events.is_empty():
		lines.append("[BoundaryEvents]")
		var events := chart.events.duplicate()
		events.sort_custom(func(a: BoundaryEvent, b: BoundaryEvent) -> bool: return a.start_beat < b.start_beat)
		for event in events:
			lines.append("event,%s,%s,%s,%s..%s,%s,%s,%s,%s,%s,%s" % [
				event.id, _beat(chart, event.start_beat), _beat(chart, event.end_beat),
				_num(event.target_u0), _num(event.target_u1),
				event.from_shape, event.to_shape, event.easing, event.end_behavior,
				_num(event.restore_duration), event.restore_easing,
			])
		lines.append("")
	if not chart.view_states.is_empty():
		lines.append("[ViewStates]")
		var states := chart.view_states.duplicate()
		states.sort_custom(func(a: ViewState, b: ViewState) -> bool: return a.beat < b.beat)
		for state in states:
			lines.append("ring,%s,%s,%s,%s,%s,%s,%s" % [
				_beat(chart, state.beat), _num(state.zoom), _num(state.tilt_x), _num(state.tilt_y),
				_num(state.ellipse), _num(state.rotation), state.easing,
			])
		lines.append("")
	if not chart.regions.is_empty():
		lines.append("[Regions]")
		var regions := chart.regions.duplicate()
		regions.sort_custom(func(a: Region, b: Region) -> bool: return a.start_beat < b.start_beat)
		for region in regions:
			var suffix := ",shape=%s" % region.shape if not region.shape.is_empty() else ""
			lines.append("region,%d,%s,%s,%s,%s,%s%s" % [
				region.id, region.kind, _beat(chart, region.start_beat), _beat(chart, region.end_beat),
				_num(region.angle), _num(region.width), suffix,
			])
		lines.append("")
	if not chart.palette.is_empty():
		lines.append("[Palette]")
		for index in range(chart.palette.size()):
			var group := chart.palette_group(index + 1)
			var parts: Array[String] = ["group", str(index + 1), _clean(chart.palette_name(index + 1))]
			for key in Chart.PALETTE_TYPES:
				var text := String(group.get(key, String(Chart.PALETTE_DEFAULTS[key])))
				if not Color.html_is_valid(text):
					text = String(Chart.PALETTE_DEFAULTS[key])
				parts.append("%s=%s" % [key, text])
			lines.append(",".join(parts))
		lines.append("")
	lines.append("[Notes]")
	var notes := chart.notes.duplicate()
	notes.sort_custom(func(a: Note, b: Note) -> bool:
		if is_equal_approx(a.beat, b.beat):
			return a.id < b.id
		return a.beat < b.beat
	)
	for note in notes:
		lines.append(_note_line(chart, note))
	lines.append("")
	lines.append("[Editor]")
	lines.append("snap=%d" % int(chart.editor.get("snap", 4)))
	lines.append("zoom=%s" % _num(float(chart.editor.get("zoom", 1.0))))
	lines.append("waveform=%d" % (1 if bool(chart.editor.get("waveform", true)) else 0))
	lines.append("hud=%d" % (1 if bool(chart.editor.get("hud", true)) else 0))
	lines.append("playhead=%s" % _beat(chart, float(chart.editor.get("playhead", 0.0))))
	lines.append("")
	return "\n".join(lines)


static func _note_line(chart: Chart, note: Note) -> String:
	var options := _note_options(note)
	match note.type:
		"tap":
			return "tap,%s,%s,%s%s" % [_beat(chart, note.beat), _num(note.angle), _num(note.arc_width()), options]
		"hold":
			var suffix := ""
			if not note.visual_pts.is_empty():
				suffix += ",body=%s" % _points(note.visual_pts)
			return "hold,%s,%s,%s,%s%s%s" % [_beat(chart, note.beat), _num(note.angle), _num(note.arc_width()), _beat(chart, note.end_beat), suffix, options]
		"path":
			var suffix := ",tol=%s,samples=%s" % [_num(note.tolerance), _num(note.samples_per_beat)]
			if note.wait_beat > 0.0:
				suffix += ",wait=%s" % _num(note.wait_beat)
			if not note.visual_pts.is_empty():
				suffix += ",visual=%s" % _points(note.visual_pts)
			if not note.trace_pts.is_empty():
				suffix += ",pts=%s" % _trace_points(note.trace_pts)
			if note.path_speed != 1.0:
				suffix += ",speed=%s" % _num(note.path_speed)
			if note.path_custom_shape:
				suffix += ",shape=free"
			if not note.show_trail:
				suffix += ",trail=0"
			if note.has_trail_color:
				suffix += ",trailrgb=#%s" % note.trail_color.to_html(false)
			if not note.path_gaps.is_empty():
				var ranges: Array[String] = []
				for gap in note.path_gaps:
					ranges.append("%s:%s" % [_num(float(gap.get("from", 0.0))), _num(float(gap.get("to", 0.0)))])
				suffix += ",erase=%s" % "|".join(ranges)
			return "path,%s,%s,%s,%s,%s,%s%s%s" % [
				_beat(chart, note.beat), _num(note.angle), _num(note.width),
				_beat(chart, note.end_beat), _num(note.tail_angle), _num(note.tail_width),
				suffix, options,
			]
		"seek":
			var suffix := ""
			if not is_equal_approx(note.seek_width(), 360.0):
				suffix = ",width=%s,angle=%s" % [_num(note.seek_width()), _num(fposmod(note.angle, 360.0))]
			return "seek,%s,%d%s%s" % [_beat(chart, note.beat), 1 if note.seek_orien == 1 else 0, suffix, options]
		"anchor":
			var suffix := ""
			if note.anchor_pair >= 0:
				suffix += ",pair=%d" % note.anchor_pair
			if not note.pair_id.is_empty():
				suffix += ",pairId=%s" % _clean(note.pair_id)
			return "anchor,%s,%s%s%s" % [_beat(chart, note.beat), _num(note.angle), suffix, options]
		"bell":
			var suffix := ",width=%s" % _num(note.bell_width())
			return "bell,%s,%s,%s%s%s" % [_beat(chart, note.beat), _num(note.center_u), _num(note.radius), suffix, options]
	return "tap,%s,%s,%s%s" % [_beat(chart, note.beat), _num(note.angle), _num(note.width), options]


static func _note_options(note: Note) -> String:
	var options: Array[String] = []
	if note.color != 0:
		options.append("color=%d" % note.color)
	if note.has_custom_color:
		# 自定义色：color 槽位没有 RGB，附加 rgb= 给能读的编辑器，不认识的会忽略。
		options.append("rgb=#%s" % note.custom_color.to_html(false))
	if note.lock:
		options.append("lock=1")
	if options.is_empty():
		return ""
	return ";" + ";".join(options)


static func _points(points: Array[Dictionary]) -> String:
	var result: Array[String] = []
	for point in points:
		result.append("(%s,%s)" % [_num(float(point.get("db", 0.0))), _num(float(point.get("da", 0.0)))])
	return "".join(result)


static func _trace_points(points: Array[Dictionary]) -> String:
	var result: Array[String] = []
	for point in points:
		result.append("(%s,%s,%s)" % [
			_num(float(point.get("x", 0.0))), _num(float(point.get("y", 0.0))),
			_num(float(point.get("db", 0.0))),
		])
	return "".join(result)


static func _beat(chart: Chart, beat: float) -> String:
	return chart.timing.format_beat(beat, 16)


static func _num(value: float) -> String:
	return "%.3f" % value


static func _clean(value: String) -> String:
	return value.replace("\r", " ").replace("\n", " ").strip_edges()


# ── 可解压的 .lbp 包 ────────────────────────────────────────────────────────
# 单个 zip：manifest.json + chart.json（完整 JSON，能往返）+ assets/（音频/曲绘/
# 视频/故事板）。纯文本 LBP 是有损旁路，这里只负责“能带走、能读回来”。
# v2：从难度组导出时整组都打进包（charts/*.json + manifest.difficulties），
# 重开还是整组；v1 单谱包照旧能读。
const PACK_FORMAT := "tamaki3-pack"
const PACK_VERSION := 2
const PACK_CHART := "chart.json"
const PACK_MANIFEST := "manifest.json"
const PACK_CHARTS := "charts/"


## [param entries] App.difficulties：多于一个难度时整组打包，重开恢复难度下拉。
## [param index] 当前编辑的是第几个难度（包里的 chart.json 写这一份）。
static func export_package(chart: Chart, path: String, entries: Array = [], index: int = 0) -> Error:
	if chart == null:
		last_error = "没有谱面"
		return ERR_INVALID_PARAMETER
	# 难度组：entries 有缺项就退回单谱包，不赌索引对得上。
	var rows: Array[Dictionary] = []
	for item in entries:
		var other: Chart = (item as Dictionary).get("chart", null) if item is Dictionary else null
		if other == null:
			rows.clear()
			break
		rows.append({
			"name": String((item as Dictionary).get("name", other.metadata.get("version", "难度"))),
			"stars": float((item as Dictionary).get("stars", -1.0)),
			"chart": other,
		})
	if rows.size() < 2:
		rows = [{"name": String(chart.metadata.get("version", chart.difficulty)), "stars": -1.0, "chart": chart}]
		index = 0
	else:
		index = 0
		for i in rows.size():
			if rows[i]["chart"] == chart:
				index = i
	var datas: Array[Dictionary] = []
	for row in rows:
		datas.append(_pack_dict(row["chart"]))
	last_warning = ""
	var missing: Array[String] = []
	var files: Array[String] = []
	var sb_dirs: Array[String] = []
	for data in datas:
		var general: Dictionary = data.get("general", {})
		var metadata: Dictionary = data.get("metadata", {})
		for key in ["audio", "video"]:
			var value := String(general.get(key, ""))
			if value.is_empty() or files.has(value):
				continue
			if FileAccess.file_exists(value):
				files.append(value)
			elif not missing.has(value.get_file()):
				missing.append(value.get_file())
		var cover := String(metadata.get("background", ""))
		if not cover.is_empty() and not files.has(cover):
			if FileAccess.file_exists(cover):
				files.append(cover)
			elif not missing.has(cover.get_file()):
				missing.append(cover.get_file())
		var sb_dir := String(metadata.get("storyboard", ""))
		if not sb_dir.is_empty() and not sb_dirs.has(sb_dir):
			if DirAccess.dir_exists_absolute(sb_dir):
				sb_dirs.append(sb_dir)
			elif not missing.has(sb_dir.get_file()):
				missing.append(sb_dir.get_file())
	if not missing.is_empty():
		last_warning = "素材文件不在磁盘上，没有打进包：%s" % ", ".join(missing)

	# 写临时文件再改名：导出中断不会留下半个包。
	var temp := path + ".tmp"
	var packer := ZIPPacker.new()
	var err := packer.open(temp)
	if err != OK:
		last_error = "无法写入 %s：%s" % [path, error_string(err)]
		return err

	# 素材按绝对路径去重后统一映射，所有难度共用同一份。
	var file_map := {}
	var file_index := 0
	for src in files:
		var dst := "assets/%02d_%s" % [file_index, _pack_name(src.get_file())]
		file_index += 1
		if _pack_write(packer, dst, FileAccess.get_file_as_bytes(src)) != OK:
			packer.close()
			last_error = "打包失败：%s" % src.get_file()
			return ERR_CANT_CREATE
		file_map[src] = dst
	var sb_map := {}
	for i in sb_dirs.size():
		var dst_dir := "assets/sb" if i == 0 else "assets/sb%d" % (i + 1)
		var sb_files: Array[Dictionary] = []
		_pack_walk(sb_dirs[i], dst_dir + "/", sb_files)
		for item in sb_files:
			var src := String(item.get("src", ""))
			if _pack_write(packer, String(item.get("dst", "")),
					FileAccess.get_file_as_bytes(src)) != OK:
				packer.close()
				last_error = "打包故事板失败：%s" % src.get_file()
				return ERR_CANT_CREATE
		sb_map[sb_dirs[i]] = dst_dir
	for data in datas:
		var general: Dictionary = data.get("general", {})
		var metadata: Dictionary = data.get("metadata", {})
		for key in ["audio", "video"]:
			var value := String(general.get(key, ""))
			if file_map.has(value):
				general[key] = file_map[value]
		var cover := String(metadata.get("background", ""))
		if file_map.has(cover):
			metadata["background"] = file_map[cover]
		var sb_dir := String(metadata.get("storyboard", ""))
		if sb_map.has(sb_dir):
			metadata["storyboard"] = sb_map[sb_dir]

	var manifest := {
		"format": PACK_FORMAT,
		"version": PACK_VERSION,
		"chart": PACK_CHART,
		"title": String((datas[index].get("metadata", {}) as Dictionary).get("title", "")),
		"difficulty": chart.difficulty,
	}
	if datas.size() > 1:
		var rows_meta: Array[Dictionary] = []
		for i in datas.size():
			var name := "%s%02d.json" % [PACK_CHARTS, i]
			rows_meta.append({"name": String(rows[i]["name"]), "stars": float(rows[i]["stars"]), "chart": name})
			# 包里的 version 和难度名保持一致（.set.json 读回来也是这么覆盖的），
			# 这样「导出 → 重开 → 再导出」的内容哈希不会变。
			(datas[i].get("metadata", {}) as Dictionary)["version"] = String(rows[i]["name"])
			if _pack_write(packer, name, JSON.stringify(datas[i], "\t").to_utf8_buffer()) != OK:
				packer.close()
				last_error = "打包失败：写不进谱面"
				return ERR_CANT_CREATE
		manifest["difficulties"] = rows_meta
		manifest["index"] = index
	if _pack_write(packer, PACK_CHART, JSON.stringify(datas[index], "\t").to_utf8_buffer()) != OK \
			or _pack_write(packer, PACK_MANIFEST, JSON.stringify(manifest, "\t").to_utf8_buffer()) != OK:
		packer.close()
		last_error = "打包失败：写不进谱面"
		return ERR_CANT_CREATE
	packer.close()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	err = DirAccess.rename_absolute(ProjectSettings.globalize_path(temp), ProjectSettings.globalize_path(path))
	if err != OK:
		last_error = "无法写入 %s：%s" % [path, error_string(err)]
	return err


## 单份谱面 → 包内 JSON：优先打包实际读得到的音频（audio_source 可能已失效）。
static func _pack_dict(chart: Chart) -> Dictionary:
	var data := ChartIO.chart_to_dict(chart)
	var general: Dictionary = data.get("general", {})
	# chart_to_dict 优先写 metadata.audio_source（原始文件）；它可能已经被移走，
	# 而 chart.audio_path 指向项目内还存在的副本。导出必须打包实际能读到的那个。
	var audio := String(general.get("audio", ""))
	if not FileAccess.file_exists(audio) and not chart.audio_path.is_empty() \
			and FileAccess.file_exists(chart.audio_path):
		general["audio"] = chart.audio_path
	# 包是自包含的：不把可能失效的原始路径带进去，导入后再导出也不会再丢音频。
	var metadata: Dictionary = data.get("metadata", {})
	metadata["audio_source"] = ""
	return data


## 读包：{"entries": [{"name", "stars", "chart"}], "index": int}；打不开返回空字典。
static func read_package(path: String) -> Dictionary:
	last_error = ""
	var zip := ZIPReader.new()
	if zip.open(path) != OK:
		last_error = "不是可读的谱面包：%s" % path.get_file()
		return {}
	var manifest = JSON.parse_string(zip.read_file(PACK_MANIFEST).get_string_from_utf8())
	if not (manifest is Dictionary) or String((manifest as Dictionary).get("format", "")) != PACK_FORMAT:
		zip.close()
		last_error = "不是 Tamaki 谱面包"
		return {}
	var current = JSON.parse_string(zip.read_file(PACK_CHART).get_string_from_utf8())
	if not (current is Dictionary):
		zip.close()
		last_error = "谱面包里的谱面损坏"
		return {}
	# 按包内容取目录：同一份谱重复导出/导入（哪怕文件名前缀变了）仍然落到同一个目录，
	# 素材换过则内容 hash 变化，自动换新目录，不会沿用旧素材。
	var stamp := _pack_stamp(zip)
	if stamp.is_empty():
		stamp = FileAccess.get_md5(path)
	if stamp.is_empty():
		stamp = path.md5_text()
	var base := "user://imports/lbp_%s" % stamp.substr(0, 8)
	for name in zip.get_files():
		if name == PACK_MANIFEST or name == PACK_CHART or name.begins_with(PACK_CHARTS) \
				or not _pack_safe(name):
			continue
		var target := base + "/" + name
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(target.get_base_dir()))
		var file := FileAccess.open(target, FileAccess.WRITE)
		if file != null:
			file.store_buffer(zip.read_file(name))
			file.close()

	# 难度组：manifest 带 difficulties 时整组读回来；没有就读 chart.json 这一份。
	var datas: Array[Dictionary] = []
	var names: Array[String] = []
	var stars: Array[float] = []
	var index := 0
	var rows: Variant = (manifest as Dictionary).get("difficulties", [])
	if rows is Array and (rows as Array).size() > 1:
		var wanted := int((manifest as Dictionary).get("index", 0))
		for item in (rows as Array):
			if not (item is Dictionary):
				continue
			var file := String((item as Dictionary).get("chart", ""))
			if file.is_empty() or not _pack_safe(file) or not zip.file_exists(file):
				continue
			var raw = JSON.parse_string(zip.read_file(file).get_string_from_utf8())
			if not (raw is Dictionary):
				continue
			if datas.size() == wanted:
				index = datas.size()
			datas.append(raw)
			names.append(String((item as Dictionary).get("name", "难度")))
			stars.append(float((item as Dictionary).get("stars", -1.0)))
	if datas.is_empty():
		datas.append(current)
		names.append(String((manifest as Dictionary).get("difficulty", "")))
		stars.append(-1.0)
		index = 0
	zip.close()
	var entries: Array = []
	for i in datas.size():
		var chart := ChartIO.chart_from_dict(_unpack_dict(datas[i], base))
		if chart == null:
			continue
		var name := names[i] if not names[i].is_empty() else String(chart.metadata.get("version", "难度"))
		# 不覆盖 metadata.version：单谱包要保持原样才能「导出 → 重开 → 再导出」稳定；
		# 难度组包在导出时已经把 version 写成难度名了。
		entries.append({"name": name, "stars": stars[i], "chart": chart})
	if entries.is_empty():
		last_error = "谱面包里的谱面无法解析"
		return {}
	return {"entries": entries, "index": clampi(index, 0, entries.size() - 1)}


static func import_package(path: String) -> Chart:
	var pack := read_package(path)
	if pack.is_empty():
		return null
	var entries: Array = pack["entries"]
	return entries[clampi(int(pack["index"]), 0, entries.size() - 1)]["chart"]


## 包内素材路径统一指向本次解包目录。
static func _unpack_dict(data: Dictionary, base: String) -> Dictionary:
	var general: Dictionary = data.get("general", {})
	for key in ["audio", "video"]:
		general[key] = _unpack_path(String(general.get(key, "")), base)
	var metadata: Dictionary = data.get("metadata", {})
	metadata["background"] = _unpack_path(String(metadata.get("background", "")), base)
	metadata["storyboard"] = _unpack_path(String(metadata.get("storyboard", "")), base)
	return data


static func is_package(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var magic := file.get_buffer(2)
	file.close()
	return magic.size() == 2 and magic[0] == 0x50 and magic[1] == 0x4B


static func _pack_write(packer: ZIPPacker, name: String, bytes: PackedByteArray) -> Error:
	var err := packer.start_file(name)
	if err != OK:
		return err
	err = packer.write_file(bytes)
	packer.close_file()
	return err


## 反复导出/导入会给素材叠上一层 "00_" 前缀；剥掉它，文件名不会越滚越长。
static func _pack_name(name: String) -> String:
	var clean := name.validate_filename().strip_edges()
	while clean.length() > 3 and clean[2] == "_" \
			and clean[0] >= "0" and clean[0] <= "9" \
			and clean[1] >= "0" and clean[1] <= "9":
		clean = clean.substr(3)
	return clean if not clean.is_empty() else "asset"


## 故事板可能带子目录：递归收集，保留相对结构。
static func _pack_walk(dir: String, prefix: String, out: Array[Dictionary]) -> void:
	for name in DirAccess.get_files_at(dir):
		out.append({"src": dir.path_join(name), "dst": prefix + _pack_name(name)})
	for sub in DirAccess.get_directories_at(dir):
		if sub.begins_with("."):
			continue
		_pack_walk(dir.path_join(sub), prefix + _pack_name(sub) + "/", out)


## 包内容指纹：谱面 JSON + 所有素材的字节，与压缩包文件名/时间无关。
static func _pack_stamp(zip: ZIPReader) -> String:
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_MD5) != OK:
		return ""
	var names := zip.get_files()
	names.sort()
	for name in names:
		if name == PACK_MANIFEST or not _pack_safe(name):
			continue
		if not zip.file_exists(name):
			continue
		var label := String(name).to_utf8_buffer()
		var bytes := zip.read_file(name)
		if not label.is_empty():
			ctx.update(label)
		if not bytes.is_empty():
			ctx.update(bytes)
	return ctx.finish().hex_encode()


## 包内路径只允许相对、正斜杠；挡住 zip-slip（../、绝对路径、盘符）。
static func _pack_safe(name: String) -> bool:
	return not name.contains("..") and not name.begins_with("/") and not name.contains("\\") \
		and not name.contains(":")


static func _unpack_path(value: String, base: String) -> String:
	if value.begins_with("assets/"):
		return base + "/" + value
	return value
