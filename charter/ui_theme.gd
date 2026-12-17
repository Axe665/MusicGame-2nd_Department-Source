class_name UITheme
extends RefCounted

## 校验提示浮层宽度：画布的 30%，夹在 [180, 260]；窄画布也不会超过可用宽度。
static func validation_popup_width(canvas_width: float) -> float:
	return minf(260.0, maxf(180.0, canvas_width * 0.3))


const BG := Color("#0B0C10")
const PANEL := Color("#12141A")
const RAISED := Color("#191C24")
const RAISED_HOVER := Color("#232834")
const BORDER := Color("#2A2F3A")
const BORDER_BRIGHT := Color("#3D4453")
const INK := Color("#F2F0EA")
const MUTED := Color("#9AA0AC")
const FAINT := Color("#6B7280")
const CORAL := Color("#F2583E")
const CORAL_DARK := Color("#A83828")
const PINK := Color("#FF6FAE")
const CYAN := Color("#5FD8CF")
const GOLD := Color("#F0C36A")
## Hold 专用（和 Tap 的粉红同族，和 Bell 的金色拉开）：按住的键位一眼能认出来。
const HOLD := Color("#FF5D7A")
## 金键（Bell）：亮黄核心。刻意和 Hold 的琥珀 #F2A65A 拉开。
const KEY_YELLOW := Color("#FFD84D")
const ACCENT := Color("#FFDE00")
const ACCENT_DARK := Color("#C9A800")
const CARD := Color("#DCDAD2")
const CARD_INK := Color("#111315")
const FONT_REGULAR := preload("res://assets/fonts/NotoSansSC-Regular.ttf")
const FONT_BOLD := preload("res://assets/fonts/NotoSansSC-Bold.ttf")
const FONT_MONO := preload("res://assets/fonts/NotoSansMono-Regular.ttf")
const AMBER := Color("#F2A65A")
const MINT := Color("#6FE3A8")
## Seek 的弧色：淡彩一档，靠近 Frutiger Aero 的水感（原来的 #22C3FF / #FF8A1F 更刺眼）。
const SEEK_IN := Color("#7FD9FF")
const SEEK_OUT := Color("#FFB067")
const VIOLET := Color("#9C8CFF")
const RED := Color("#D94B3D")
const GREEN := Color("#86C97A")
## 超过 100% 的 SS 评级：冷银，和 S+ 的金色分开。
const SILVER := Color("#D5DCE6")
const WHITE := Color("#FFFFFF")


## 等宽字体没有中文字形。挂上正文字体做显式 fallback：否则 Godot 每次排版都会去
## 系统字体里找兜底，实测让「进度 42%」这种短文本单次排版花 ~18ms（一帧卡死）。
## 试玩评级色：HUD 与结算页共用一套，改档位只改这里。
static func rank_color(rank: String) -> Color:
	match rank:
		"SS": return SILVER
		"S+": return ACCENT
		"S": return GOLD
		"A": return MINT
		"B": return CYAN
		"C": return AMBER
		"D": return FAINT
	return MUTED


static func prepare_fonts() -> void:
	# const preload 不能直接写属性；先取一份引用再改，改的是同一个资源。
	var mono: Font = FONT_MONO
	if mono != null and mono.fallbacks.is_empty():
		mono.fallbacks = [FONT_REGULAR]


static func build() -> Theme:
	prepare_fonts()
	var theme := Theme.new()
	var regular: Font = FONT_REGULAR
	var bold: Font = load("res://assets/fonts/NotoSansSC-Bold.ttf")
	var mono: Font = load("res://assets/fonts/NotoSansMono-Regular.ttf")
	theme.default_font = regular
	theme.default_font_size = 14

	theme.set_font("font", "Label", regular)
	theme.set_font_size("font_size", "Label", 14)
	theme.set_color("font_color", "Label", INK)

	theme.set_font("font", "Button", regular)
	theme.set_font_size("font_size", "Button", 13)
	theme.set_color("font_color", "Button", INK)
	theme.set_color("font_hover_color", "Button", WHITE)
	theme.set_color("font_pressed_color", "Button", BG)
	theme.set_color("font_disabled_color", "Button", FAINT)
	theme.set_stylebox("normal", "Button", _box(RAISED, BORDER, 6, 8, 4))
	theme.set_stylebox("hover", "Button", _box(RAISED_HOVER, BORDER_BRIGHT, 6, 8, 4))
	theme.set_stylebox("pressed", "Button", _box(ACCENT, ACCENT, 6, 8, 4))
	theme.set_stylebox("disabled", "Button", _box(PANEL, Color("#222630"), 6, 8, 4))
	theme.set_stylebox("focus", "Button", _box(Color(0, 0, 0, 0), ACCENT, 6, 8, 4, 1))

	for type_name in ["OptionButton", "MenuButton", "CheckButton"]:
		theme.set_font("font", type_name, regular)
		theme.set_font_size("font_size", type_name, 13)
		theme.set_color("font_color", type_name, INK)
		theme.set_color("font_hover_color", type_name, WHITE)
		theme.set_color("font_pressed_color", type_name, BG)
		theme.set_color("font_disabled_color", type_name, FAINT)
		theme.set_stylebox("normal", type_name, _box(RAISED, BORDER, 6, 8, 4))
		theme.set_stylebox("hover", type_name, _box(RAISED_HOVER, BORDER_BRIGHT, 6, 8, 4))
		theme.set_stylebox("pressed", type_name, _box(ACCENT, ACCENT, 6, 8, 4))
		theme.set_stylebox("disabled", type_name, _box(PANEL, Color("#222630"), 6, 8, 4))
		theme.set_stylebox("focus", type_name, _box(Color(0, 0, 0, 0), ACCENT, 6, 8, 4, 1))

	theme.set_font("font", "LineEdit", regular)
	theme.set_font_size("font_size", "LineEdit", 13)
	theme.set_color("font_color", "LineEdit", INK)
	theme.set_color("font_placeholder_color", "LineEdit", FAINT)
	theme.set_color("caret_color", "LineEdit", ACCENT)
	theme.set_color("selection_color", "LineEdit", Color(CYAN.r, CYAN.g, CYAN.b, 0.25))
	theme.set_stylebox("normal", "LineEdit", _box(RAISED, BORDER, 5, 7, 3))
	theme.set_stylebox("focus", "LineEdit", _box(RAISED, ACCENT, 5, 7, 3, 1))
	theme.set_stylebox("read_only", "LineEdit", _box(PANEL, BORDER, 5, 7, 3))

	theme.set_font("font", "SpinBox", regular)
	theme.set_font_size("font_size", "SpinBox", 13)
	theme.set_color("font_color", "SpinBox", INK)
	theme.set_color("font_placeholder_color", "SpinBox", FAINT)

	theme.set_font("font", "CheckBox", regular)
	theme.set_font_size("font_size", "CheckBox", 13)
	theme.set_color("font_color", "CheckBox", INK)
	theme.set_color("font_hover_color", "CheckBox", WHITE)
	theme.set_color("font_pressed_color", "CheckBox", WHITE)
	theme.set_color("font_disabled_color", "CheckBox", FAINT)

	theme.set_stylebox("panel", "PanelContainer", _box(PANEL, BORDER, 8, 10, 8))
	theme.set_stylebox("panel", "Panel", _box(PANEL, BORDER, 8, 10, 8))

	theme.set_stylebox("panel", "TabContainer", _box(PANEL, BORDER, 8, 8, 8))
	theme.set_stylebox("tab_selected", "TabContainer", _box(ACCENT, ACCENT, 6, 12, 6))
	theme.set_stylebox("tab_unselected", "TabContainer", _box(PANEL, BORDER, 6, 12, 6))
	theme.set_stylebox("tab_hovered", "TabContainer", _box(RAISED_HOVER, BORDER_BRIGHT, 6, 12, 6))
	theme.set_stylebox("tab_disabled", "TabContainer", _box(PANEL, BORDER, 6, 12, 6))
	theme.set_color("font_selected_color", "TabContainer", BG)
	theme.set_color("font_unselected_color", "TabContainer", MUTED)
	theme.set_color("font_hovered_color", "TabContainer", INK)
	theme.set_font("font", "TabContainer", regular)
	theme.set_font_size("font_size", "TabContainer", 13)

	theme.set_font("font", "ItemList", regular)
	theme.set_font_size("font_size", "ItemList", 13)
	theme.set_color("font_color", "ItemList", INK)
	theme.set_color("font_selected_color", "ItemList", WHITE)
	theme.set_color("guide_color", "ItemList", BORDER)
	theme.set_stylebox("panel", "ItemList", _box(PANEL, BORDER, 6, 6, 4))
	theme.set_stylebox("selected", "ItemList", _box(Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.18), ACCENT, 4, 6, 3))
	theme.set_stylebox("selected_focus", "ItemList", _box(Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.24), ACCENT, 4, 6, 3))
	theme.set_stylebox("cursor", "ItemList", _box(Color(0, 0, 0, 0), CYAN, 4, 6, 3, 1))
	theme.set_stylebox("cursor_unfocused", "ItemList", _box(Color(0, 0, 0, 0), BORDER_BRIGHT, 4, 6, 3, 1))

	theme.set_font("font", "PopupMenu", regular)
	theme.set_font_size("font_size", "PopupMenu", 13)
	theme.set_color("font_color", "PopupMenu", INK)
	theme.set_color("font_hover_color", "PopupMenu", WHITE)
	theme.set_stylebox("panel", "PopupMenu", _box(RAISED, BORDER_BRIGHT, 6, 8, 6))
	theme.set_stylebox("hover", "PopupMenu", _box(Color(CYAN.r, CYAN.g, CYAN.b, 0.18), Color(0, 0, 0, 0), 4, 6, 3))

	theme.set_stylebox("background", "ProgressBar", _box(RAISED, BORDER, 4, 0, 0))
	theme.set_stylebox("fill", "ProgressBar", _box(ACCENT, Color(0, 0, 0, 0), 4, 0, 0))
	theme.set_font("font", "ProgressBar", regular)
	theme.set_font_size("font_size", "ProgressBar", 11)
	theme.set_color("font_color", "ProgressBar", INK)

	var line := StyleBoxLine.new()
	line.color = BORDER
	line.thickness = 1
	theme.set_stylebox("separator", "HSeparator", line)
	theme.set_stylebox("separator", "VSeparator", line)

	theme.set_stylebox("panel", "TooltipPanel", _box(RAISED, BORDER_BRIGHT, 5, 8, 5))
	theme.set_font("font", "TooltipLabel", regular)
	theme.set_font_size("font_size", "TooltipLabel", 12)
	theme.set_color("font_color", "TooltipLabel", INK)

	theme.set_font("font", "Window", regular)
	theme.set_font_size("font_size", "Window", 14)
	theme.set_stylebox("panel", "Window", _box(PANEL, BORDER_BRIGHT, 8, 12, 10))

	# Keep the mono face for timing readouts; apply per-node via helper.
	return theme


static func _box(
	bg: Color,
	border: Color,
	radius: int,
	margin_x: int,
	margin_y: int,
	border_width: int = 1
) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = border
	box.border_width_left = border_width
	box.border_width_top = border_width
	box.border_width_right = border_width
	box.border_width_bottom = border_width
	box.corner_radius_top_left = radius
	box.corner_radius_top_right = radius
	box.corner_radius_bottom_left = radius
	box.corner_radius_bottom_right = radius
	box.content_margin_left = margin_x
	box.content_margin_right = margin_x
	box.content_margin_top = margin_y
	box.content_margin_bottom = margin_y
	return box


static func mono_font() -> Font:
	prepare_fonts()
	return FONT_MONO


static func bold_font() -> Font:
	return FONT_BOLD


## 中文文本在 Button / CheckBox / OptionButton 进树时会同步量一次最小尺寸
## （实测 50–70ms/条，整页能到秒级）。延迟到本帧末、控件已在树里再赋，代价消失。
## 控件若在延迟执行前被释放，Godot 会安全跳过。
static func defer_text(control: Control, text: String) -> void:
	control.set_deferred("text", text)


## 同上：带中文的 OptionButton 选项也要等控件进树后再 add_item。
static func defer_item(option: OptionButton, text: String) -> void:
	option.call_deferred("add_item", text)


## 整棵已经建好（通常还不在树里）的子控件统一处理：先把 text 清空，
## 进树后一次回调里全部还原。逐条 set_deferred 实测要 1s（每个都触发一轮重排），
## 批量还原只付一轮（约 140ms）。
## 只碰 Label / Button 系 / RichTextLabel，不动 LineEdit 的用户输入。
static func defer_tree_text(root: Node) -> void:
	var pending: Array = []
	_collect_tree_text(root, pending)
	if pending.is_empty():
		return
	var apply := func() -> void:
		for entry in pending:
			if is_instance_valid(entry[0]):
				entry[0].text = entry[1]
	apply.call_deferred()


## 同上，但不清空后立刻还原：返回一个“恢复文本”的回调，调用方自己挑时机
## （例如隐藏的全屏工作区：先让它在空文本下完成第一次排版，打开时再还原）。
static func take_tree_text(root: Node) -> Array:
	var pending: Array = []
	_collect_tree_text(root, pending)
	return pending


static func stash_tree_text(root: Node) -> Callable:
	var pending := take_tree_text(root)
	if pending.is_empty():
		return Callable()
	return func() -> void:
		for entry in pending:
			if is_instance_valid(entry[0]):
				entry[0].text = entry[1]


static func _collect_tree_text(node: Node, pending: Array) -> void:
	if node is Label or node is Button or node is RichTextLabel:
		var text := String(node.get("text"))
		if not text.is_empty():
			node.set("text", "")
			pending.append([node, text])
	for child in node.get_children():
		_collect_tree_text(child, pending)


static func style_label(label: Label, size: int = 14, color: Color = INK) -> Label:
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label


static func style_mono(label: Label, size: int = 13, color: Color = INK) -> Label:
	label.add_theme_font_override("font", mono_font())
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label


static func style_section(label: Label) -> Label:
	label.add_theme_font_override("font", bold_font())
	label.add_theme_font_size_override("font_size", 15)
	label.add_theme_color_override("font_color", INK)
	return label
