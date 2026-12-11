class_name PlaytestPB
extends RefCounted

## 本地个人最佳：一张谱面（路径 + 难度）一条，附最佳回放文件。
## 记录里带音符数，谱面改过以后旧成绩自动失效，不会拿旧记录误导。

const PATH := "user://playtest_pb.json"
const REPLAY_DIR := "user://replays"
## v2：音符数改用稳定的谱面音符总数；旧记录（判定样本数口径）作废。
const SCHEMA := 2

## 测试把它指向临时文件；正常运行保持空。
static var path_override: String = ""
static var replay_dir_override: String = ""


static func storage_path() -> String:
	return path_override if not path_override.is_empty() else PATH


## 谱面路径为空（还没存过盘）时不记成绩。
static func key(chart_path: String, difficulty: String) -> String:
	var clean := chart_path.strip_edges()
	if clean.is_empty():
		return ""
	return "%s|%s" % [clean, difficulty.strip_edges()]


## 每张谱面只留一份最佳回放：文件名由键的哈希决定，新纪录直接覆盖。
static func replay_dir() -> String:
	return replay_dir_override if not replay_dir_override.is_empty() else REPLAY_DIR


static func replay_path(chart_key: String) -> String:
	return "%s/%s.replay" % [replay_dir(), chart_key.md5_text()]


static func load_all() -> Dictionary:
	var path := storage_path()
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		return {}
	var data: Dictionary = parsed
	if int(data.get("schema_version", 0)) < SCHEMA:
		# 旧口径（判定样本数）和新口径（谱面音符总数）对不上，旧 PB 和最佳回放一起作废。
		_clear_legacy()
		return {}
	var entries: Variant = data.get("entries", {})
	return entries if entries is Dictionary else {}


static func _clear_legacy() -> void:
	var path := ProjectSettings.globalize_path(storage_path())
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(path + ".tmp")
	var dir := ProjectSettings.globalize_path(replay_dir())
	if not DirAccess.dir_exists_absolute(dir):
		return
	for file in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(file))
	DirAccess.remove_absolute(dir)


## 取一条仍然有效的记录；音符数对不上就当没有。
static func entry(chart_key: String, note_count: int) -> Dictionary:
	if chart_key.is_empty():
		return {}
	var stored: Variant = load_all().get(chart_key, null)
	if not stored is Dictionary:
		return {}
	var value: Dictionary = stored
	if int(value.get("note_count", -1)) != note_count:
		return {}
	return value


## 先写临时文件再改名：写一半崩了也不会留下半截 JSON。
static func put(chart_key: String, value: Dictionary) -> bool:
	if chart_key.is_empty():
		return false
	var entries := load_all()
	entries[chart_key] = value
	var path := storage_path()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify({"schema_version": SCHEMA, "entries": entries}, "\t"))
	file.close()
	var moved := DirAccess.rename_absolute(ProjectSettings.globalize_path(temp),
		ProjectSettings.globalize_path(path))
	if moved != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp))
		return false
	return true
