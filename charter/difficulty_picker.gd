class_name DifficultyPicker
extends HBoxContainer

## 预设难度名；也可以直接在输入框里写别的名字。
const PRESETS := ["SAFE", "CRITICAL", "ILLICIT", "RESONANT"]

var edit: LineEdit


func _init() -> void:
	add_theme_constant_override("separation", 6)
	edit = LineEdit.new()
	# 中文占位/选项等控件进树后再设，否则首次打开会同步排版 50ms 左右。
	edit.set_deferred("placeholder_text", "难度名")
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(edit)
	var preset := OptionButton.new()
	add_child(preset)
	for name in ["预设"] + PRESETS:
		UITheme.defer_item(preset, name)
	preset.tooltip_text = "选一个预设名字，或直接在左边输入"
	preset.item_selected.connect(func(index: int) -> void:
		if index > 0 and index <= PRESETS.size():
			edit.text = PRESETS[index - 1]
	)
