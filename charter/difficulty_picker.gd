class_name DifficultyPicker
extends HBoxContainer

## 预设难度名；也可以直接在输入框里写别的名字。
const PRESETS := ["SAFE", "CRITICAL", "ILLICIT", "RESONANT"]

var edit: LineEdit


func _init() -> void:
	add_theme_constant_override("separation", 6)
	edit = LineEdit.new()
	edit.placeholder_text = "难度名"
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(edit)
	var preset := OptionButton.new()
	preset.add_item("预设")
	for name in PRESETS:
		preset.add_item(name)
	preset.tooltip_text = "选一个预设名字，或直接在左边输入"
	preset.item_selected.connect(func(index: int) -> void:
		if index > 0 and index <= PRESETS.size():
			edit.text = PRESETS[index - 1]
	)
	add_child(preset)
