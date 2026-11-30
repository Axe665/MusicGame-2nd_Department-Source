class_name NoteSkins
extends RefCounted

## 外部皮肤库：skins/<id>/skin.json + 同名 PNG。目录和文件名跟 NoteSkin 的函数一一对应，
## 缺图时由 NoteSkin 程序化烘焙兜底；整个 skins/ 丢了也还能画音符。
## 只在 skin.json 存在的子目录里找，没有 manifest 的文件夹直接跳过。

## 兜底参数就是街机贴纸的手感：皮肤文件缺失时外观不变。
const FALLBACK := {
	"label": "默认",
	"scale": 1.28,
	"band": 1.20,
	"outline": 1.55,
	"glow": 0.15,
	"gloss": 0.0,
}

static var _all := {}
static var _scanned := false


## 皮肤根目录：编辑器里是项目的 res://skins，打包后是 exe 同目录的 skins。
static func root() -> String:
	if OS.has_feature("editor"):
		return ProjectSettings.globalize_path("res://skins")
	return OS.get_executable_path().get_base_dir().path_join("skins")


## 重扫目录：设置页打开和试玩 F6 时调用，改完皮肤文件不用重启。
static func rescan() -> void:
	_all.clear()
	_scanned = false
	NoteSkin.reload()


## id → {id, label, scale, band, outline, glow, gloss, dir}
static func all() -> Dictionary:
	if not _scanned:
		_all = scan_dir(root())
		_scanned = true
	return _all


## 找不到就静默回退：旧设置里的 candy / neon / glass、被删掉的皮肤都走这里。
static func get_skin(id: String) -> Dictionary:
	var list := all()
	if list.has(id):
		return list[id]
	var pick := "sticker" if list.has("sticker") else ""
	if pick.is_empty() and not list.is_empty():
		pick = String(list.keys()[0])
	if not pick.is_empty():
		return list[pick]
	var fallback: Dictionary = FALLBACK.duplicate()
	fallback["id"] = "fallback"
	fallback["dir"] = ""
	return fallback


## 扫一个目录里的皮肤；测试也走这里，不依赖真实安装目录。
static func scan_dir(root_dir: String) -> Dictionary:
	var out := {}
	var names := DirAccess.get_directories_at(root_dir)
	names.sort()
	for name in names:
		var skin_dir := root_dir.path_join(name)
		var config := _read_config(skin_dir.path_join("skin.json"))
		if config.is_empty():
			continue
		out[name] = {
			"id": name,
			"label": String(config.get("label", name)),
			"dir": skin_dir,
			"scale": _number(config, "scale", float(FALLBACK["scale"]), 0.5, 2.5),
			"band": _number(config, "band", float(FALLBACK["band"]), 0.5, 2.0),
			"outline": _number(config, "outline", float(FALLBACK["outline"]), 0.0, 3.0),
			"glow": _number(config, "glow", float(FALLBACK["glow"]), 0.0, 4.0),
			"gloss": _number(config, "gloss", float(FALLBACK["gloss"]), 0.0, 2.0),
		}
	return out


static func _read_config(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return data if data is Dictionary else {}


## 作者手写 json：非数字或越界都夹回可用范围，坏文件不能把音符画没。
static func _number(config: Dictionary, key: String, fallback: float, low: float, high: float) -> float:
	var value: Variant = config.get(key, fallback)
	if not (value is float or value is int):
		return fallback
	return clampf(float(value), low, high)
