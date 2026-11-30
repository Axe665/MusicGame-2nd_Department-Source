class_name ResultsView
extends Control

## 试玩结算页：三环（封面 / 五档占比 / 评级刻度）＋ 右列数字 ＋ 底部动作。
## 只管显示与入场动画；动作通过 action(id) 交回 Playtest，音频通过信号交给它播。
## 版式按 1600×900 设计，整体等比缩放居中，窗口比例变化时不会把环拉成椭圆。

signal action(id: String)
## 准确率滚动时的 tick；参数是音高。
signal roll_tick(pitch: float)
## 评级徽章落下的一声。
signal badge_landed

const DESIGN := Vector2(1600.0, 900.0)
## lazer 的节奏：200ms 出现 + 450ms 延迟 + 3000ms 准确率滚动。
const INTRO_SEC := 3.65
const RING_RECT := Rect2(24.0, 30.0, 720.0, 720.0)
const RIGHT_RECT := Rect2(800.0, 34.0, 744.0, 724.0)
const PANEL_RECT := Rect2(24.0, 408.0, 1552.0, 352.0)

const BAND_FROM := [0.0, 60.0, 70.0, 80.0, 90.0, 95.0]
const BAND_TO := [60.0, 70.0, 80.0, 90.0, 95.0, 100.0]
const BAND_LABEL := ["D", "C", "B", "A", "S", "S+"]
const TIER_ORDER := ["PERFECT", "GREAT", "GOOD", "BAD", "MISS"]

const ACTION_TEXT := {
	"apply_bias": "把本局偏差写进本谱面",
	"replay": "回放本局",
	"export_replay": "导出回放",
	"export_video": "导出视频",
	"retry": "重试",
	"exit": "返回编辑器（Esc）",
	"toggle_analysis": "展开分析",
	"toggle_log": "事件日志",
	"screenshot": "保存截图",
}


## 准确率在评级环上的位置 0–1：六档各占 60°，档内按阈值区间推进。
static func grade_fraction(accuracy: float) -> float:
	if accuracy < 0.0:
		return 0.0
	for i in BAND_FROM.size():
		var low := float(BAND_FROM[i])
		var high := float(BAND_TO[i])
		if accuracy < high or i == BAND_FROM.size() - 1:
			var t := clampf((accuracy - low) / maxf(0.001, high - low), 0.0, 1.0)
			return (float(i) + t) / float(BAND_FROM.size())
	return 1.0


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	_backdrop = Control.new()
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_backdrop)
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var base := ColorRect.new()
	base.color = UITheme.BG
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop.add_child(base)
	base.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop_image = TextureRect.new()
	_backdrop_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_backdrop_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_backdrop_image.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_backdrop_image.modulate = Color(1, 1, 1, 0.90)
	_backdrop_image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop.add_child(_backdrop_image)
	_backdrop_image.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# 模糊在缩略图上做：SubViewport 只渲染一次，屏幕上只拉伸结果。
	_backdrop_viewport = SubViewport.new()
	_backdrop_viewport.disable_3d = true
	_backdrop_viewport.transparent_bg = false
	_backdrop_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_backdrop.add_child(_backdrop_viewport)
	_backdrop_source = TextureRect.new()
	_backdrop_source.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_backdrop_source.stretch_mode = TextureRect.STRETCH_SCALE
	_backdrop_source.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	var blur := ShaderMaterial.new()
	blur.shader = preload("res://charter/backdrop_blur.gdshader")
	_backdrop_source.material = blur
	_backdrop_viewport.add_child(_backdrop_source)
	_backdrop_image.texture = _backdrop_viewport.get_texture()
	var tint := ColorRect.new()
	tint.color = Color(0.02, 0.025, 0.035, 0.66)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop.add_child(tint)
	tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_build_design()
	resized.connect(_layout)
	_layout()
	set_process(false)


func _build_design() -> void:
	_design = Control.new()
	_design.size = DESIGN
	_design.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_design)

	_ring = GradeRing.new()
	_ring.position = RING_RECT.position
	_ring.size = RING_RECT.size
	_ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_design.add_child(_ring)
	# 谱面信息放到封面里，右侧不再重复一份。
	_title = _ring.song_title
	_artist = _ring.song_artist
	_meta = _ring.song_meta

	_build_right_column()
	_build_footer()
	_build_panels()


func _build_right_column() -> void:
	var column := VBoxContainer.new()
	column.position = RIGHT_RECT.position
	column.size = RIGHT_RECT.size
	column.add_theme_constant_override("separation", 10)
	_design.add_child(column)

	# 评级徽章：右列的主角，放在最上面；准确率降到它下面。
	_grade_row = HBoxContainer.new()
	_grade_row.add_theme_constant_override("separation", 0)
	column.add_child(_grade_row)
	_badge = PanelContainer.new()
	_badge.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_badge_style = StyleBoxFlat.new()
	_badge_style.set_corner_radius_all(10)
	_badge_style.content_margin_left = 24.0
	_badge_style.content_margin_right = 28.0
	_badge_style.content_margin_top = 0.0
	_badge_style.content_margin_bottom = 0.0
	_badge.add_theme_stylebox_override("panel", _badge_style)
	_grade_row.add_child(_badge)
	_grade = Label.new()
	_grade.text = "—"
	_grade.add_theme_font_override("font", UITheme.bold_font())
	_grade.add_theme_font_size_override("font_size", 72)
	_grade.add_theme_color_override("font_color", UITheme.CARD_INK)
	_badge.add_child(_grade)

	# 准确率 + 个人最佳
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 6)
	column.add_child(top)
	_accuracy = Label.new()
	_accuracy.text = "—"
	UITheme.style_mono(_accuracy, 64, UITheme.INK)
	top.add_child(_accuracy)
	var percent := Label.new()
	percent.text = "%"
	UITheme.style_mono(percent, 22, UITheme.MUTED)
	percent.size_flags_vertical = Control.SIZE_SHRINK_END
	top.add_child(percent)
	var push := Control.new()
	push.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(push)
	_best = Button.new()
	_best.flat = true
	_best.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_best.add_theme_font_override("font", UITheme.mono_font())
	_best.add_theme_font_size_override("font_size", 15)
	_best.add_theme_color_override("font_color", UITheme.CYAN)
	_best.visible = false
	_best.pressed.connect(func() -> void: action.emit("play_best"))
	top.add_child(_best)

	# 标记
	var badge_row := HBoxContainer.new()
	badge_row.add_theme_constant_override("separation", 10)
	column.add_child(badge_row)
	_badge_row = badge_row
	badge_row.add_child(_chip_label("全连", "FC", UITheme.MINT))
	badge_row.add_child(_chip_label("全 P", "AP", UITheme.ACCENT))
	badge_row.add_child(_chip_label("镜像", "MIRROR", UITheme.VIOLET))
	badge_row.add_child(_chip_label("自动演示", "AUTO", UITheme.AMBER))
	badge_row.add_child(_chip_label("回放", "REPLAY", UITheme.CYAN))

	# 关键数字
	var stats := HBoxContainer.new()
	stats.add_theme_constant_override("separation", 26)
	column.add_child(stats)
	_combo = _stat(stats, "最大连击")
	_ur = _stat(stats, "不稳定率 UR")
	_bias = _stat(stats, "平均偏差 ms")
	_limit = _stat(stats, "Limit 断连")
	_path_line = Label.new()
	UITheme.style_mono(_path_line, 13, UITheme.MUTED)
	column.add_child(_path_line)

	# 五档明细
	var tiers := VBoxContainer.new()
	tiers.add_theme_constant_override("separation", 5)
	column.add_child(tiers)
	for tier in TIER_ORDER:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		tiers.add_child(row)
		_tier_rows[tier] = row
		var name := Label.new()
		name.text = tier
		name.custom_minimum_size = Vector2(92, 0)
		UITheme.style_mono(name, 12, UITheme.MUTED)
		row.add_child(name)
		var bar := TierBar.new()
		bar.custom_minimum_size = Vector2(0, 8)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(bar)
		var count := Label.new()
		count.custom_minimum_size = Vector2(86, 0)
		count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		UITheme.style_mono(count, 19, UITheme.INK)
		row.add_child(count)
		_tier_bars[tier] = bar
		_tier_counts[tier] = count

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(spacer)

	_apply_bias = _button(column, "apply_bias")
	_apply_bias.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_bias.custom_minimum_size = Vector2(0, 42)

	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 10)
	column.add_child(row2)
	_action_row = row2
	for id in ["replay", "export_replay", "export_video"]:
		var button := _button(row2, id)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0, 44)


func _build_footer() -> void:
	var footer := HBoxContainer.new()
	footer.position = Vector2(24.0, 792.0)
	footer.size = Vector2(1552.0, 48.0)
	footer.add_theme_constant_override("separation", 10)
	_design.add_child(footer)
	_footer = footer
	_button(footer, "retry").custom_minimum_size = Vector2(150, 44)
	_button(footer, "exit").custom_minimum_size = Vector2(230, 44)
	var push := Control.new()
	push.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(push)
	_button(footer, "toggle_analysis").custom_minimum_size = Vector2(150, 44)
	_button(footer, "toggle_log").custom_minimum_size = Vector2(180, 44)
	_button(footer, "screenshot").custom_minimum_size = Vector2(150, 44)

	_status = Label.new()
	_status.position = Vector2(24.0, 758.0)
	_status.size = Vector2(1552.0, 26.0)
	_status.clip_text = true
	UITheme.style_label(_status, 13, UITheme.CYAN)
	_design.add_child(_status)


func _build_panels() -> void:
	_analysis = PanelContainer.new()
	_analysis.position = PANEL_RECT.position
	_analysis.size = PANEL_RECT.size
	_analysis.add_theme_stylebox_override("panel", _panel_style())
	_analysis.visible = false
	_design.add_child(_analysis)
	var charts := HBoxContainer.new()
	charts.add_theme_constant_override("separation", 18)
	_analysis.add_child(charts)
	var left := _chart_column(charts, "判定偏差分布（±150ms）")
	_timing_chart = TimingChart.new()
	_timing_chart.custom_minimum_size = Vector2(700, 260)
	_timing_chart.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_child(_timing_chart)
	var right := _chart_column(charts, "判定散布（上 Late / 下 Early）")
	_scatter_chart = JudgeScatter.new()
	_scatter_chart.custom_minimum_size = Vector2(700, 260)
	_scatter_chart.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_child(_scatter_chart)

	_log_panel = PanelContainer.new()
	_log_panel.position = PANEL_RECT.position
	_log_panel.size = PANEL_RECT.size
	_log_panel.add_theme_stylebox_override("panel", _panel_style())
	_log_panel.visible = false
	_design.add_child(_log_panel)
	_log_text = RichTextLabel.new()
	_log_text.bbcode_enabled = false
	_log_text.scroll_active = true
	_log_text.add_theme_font_override("normal_font", UITheme.mono_font())
	_log_text.add_theme_font_size_override("normal_font_size", 13)
	_log_text.add_theme_color_override("default_color", UITheme.MUTED)
	_log_panel.add_child(_log_text)


func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = UITheme.PANEL
	style.border_color = UITheme.BORDER_BRIGHT
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.content_margin_left = 14.0
	style.content_margin_right = 14.0
	style.content_margin_top = 12.0
	style.content_margin_bottom = 12.0
	return style


func _chart_column(parent: HBoxContainer, title: String) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 4)
	parent.add_child(column)
	var label := Label.new()
	label.text = title
	UITheme.style_mono(label, 12, UITheme.MUTED)
	column.add_child(label)
	return column


func _style_button(button: Button) -> void:
	button.add_theme_font_size_override("font_size", 14)
	button.clip_text = true


func _button(parent: Control, id: String) -> Button:
	var button := Button.new()
	button.text = String(ACTION_TEXT.get(id, id))
	_style_button(button)
	button.pressed.connect(func() -> void: action.emit(id))
	parent.add_child(button)
	_buttons[id] = button
	return button


func _chip_label(_caption: String, text: String, color: Color) -> Control:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(color.r, color.g, color.b, 0.14)
	style.border_color = Color(color.r, color.g, color.b, 0.45)
	style.set_border_width_all(1)
	style.set_corner_radius_all(3)
	style.content_margin_left = 8.0
	style.content_margin_right = 8.0
	style.content_margin_top = 2.0
	style.content_margin_bottom = 2.0
	panel.add_theme_stylebox_override("panel", style)
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var label := Label.new()
	label.text = text
	UITheme.style_mono(label, 12, color)
	panel.add_child(label)
	panel.visible = false
	_chips[text] = panel
	return panel


func _stat(parent: HBoxContainer, caption: String) -> Label:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	parent.add_child(box)
	var value := Label.new()
	value.text = "—"
	UITheme.style_mono(value, 26, UITheme.INK)
	box.add_child(value)
	var label := Label.new()
	label.text = caption
	UITheme.style_label(label, 12, UITheme.FAINT)
	box.add_child(label)
	_stat_boxes.append(box)
	return value


## 把谱面封面贴到模糊 pass 上。封面已经在 playtest 里缩到约 512px。
func _apply_backdrop(texture: Texture2D) -> void:
	_backdrop_texture = texture
	_backdrop_image.visible = texture != null
	if texture == null:
		return
	var tex_size := texture.get_size()
	if tex_size.x < 1.0 or tex_size.y < 1.0:
		_backdrop_image.visible = false
		return
	_backdrop_viewport.size = Vector2i(int(tex_size.x), int(tex_size.y))
	_backdrop_source.size = tex_size
	_backdrop_source.texture = texture
	_refresh_backdrop_blur()


## lazer 的结算背景是 BlurSigma=10 的高斯模糊；这里把「屏幕上的 10px」换算到
## 缩略图空间，生成一维高斯权重，跑一次半径 8 的二维卷积（SubViewport 只渲染一次）。
func _refresh_backdrop_blur() -> void:
	if _backdrop_texture == null or _backdrop_source == null or _backdrop_source.material == null:
		return
	if not is_inside_tree():
		return
	var tex_size := _backdrop_texture.get_size()
	if tex_size.x < 1.0 or tex_size.y < 1.0:
		return
	var view := get_viewport_rect().size
	var screen_scale := maxf(view.x / tex_size.x, view.y / tex_size.y)
	var sigma := clampf(10.0 / maxf(screen_scale, 0.001), 0.3, 5.0)
	var mat := _backdrop_source.material as ShaderMaterial
	mat.set_shader_parameter("weights", _gaussian_weights(sigma))
	mat.set_shader_parameter("texel", Vector2(1.0 / tex_size.x, 1.0 / tex_size.y))
	_backdrop_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func _layout() -> void:
	if _design == null:
		return
	var k: float = minf(size.x / DESIGN.x, size.y / DESIGN.y) if size.x > 1.0 and size.y > 1.0 else 1.0
	_design.scale = Vector2(k, k)
	_base_pos = (size - DESIGN * k) * 0.5
	_design.position = _base_pos
	# 窗口大小变了，屏幕上同样的模糊量需要换算到缩略图空间。
	_refresh_backdrop_blur()


## ── 数据 ────────────────────────────────────────────────────────
func show_data(data: Dictionary) -> void:
	_data = data
	visible = true
	_analysis.visible = false
	_log_panel.visible = false
	_buttons["toggle_analysis"].text = "展开分析"
	_toggle_open = ""

	_apply_backdrop(data.get("backdrop", null))
	_ring.set_result(
		float(data.get("accuracy", -1.0)),
		data.get("tiers", {}),
		int(data.get("judged", 0)),
		data.get("cover", null),
		String(data.get("grade", "—"))
	)

	_target_accuracy = maxf(0.0, float(data.get("accuracy", -1.0)))
	var band := String(data.get("grade", "—"))
	_grade.text = band
	_badge_style.bg_color = UITheme.rank_color(band)
	_badge_style.border_color = UITheme.rank_color(band)

	_title.text = String(data.get("title", "未命名谱面"))
	_artist.text = String(data.get("artist", ""))
	var level := float(data.get("level", -1.0))
	var meta := String(data.get("difficulty", ""))
	if level > 0.0:
		meta += "  %.1f★" % level
	if not String(data.get("creator", "")).is_empty():
		meta += "  " + String(data.get("creator", ""))
	_meta.text = meta
	_ring.queue_redraw()

	_set_chip("FC", bool(data.get("fc", false)))
	_set_chip("AP", bool(data.get("ap", false)))
	_set_chip("MIRROR", String(data.get("mirror", "off")) != "off")
	_set_chip("AUTO", bool(data.get("auto", false)))
	_set_chip("REPLAY", bool(data.get("replay", false)))

	_combo.text = "%d" % int(data.get("max_combo", 0))
	_ur.text = "%.2f" % float(data.get("ur", 0.0))
	_bias.text = "%+.1f" % float(data.get("bias", 0.0))
	_limit.text = "%d" % int(data.get("limit_breaks", 0))
	_path_line.text = "Path  FULL %d    FRAY %d    LOST %d" % [
		int(data.get("path_full", 0)), int(data.get("path_fray", 0)), int(data.get("path_lost", 0)),
	]

	var tiers: Dictionary = data.get("tiers", {})
	var peak := 1
	for tier in TIER_ORDER:
		peak = maxi(peak, int(tiers.get(tier, 0)))
	for tier in TIER_ORDER:
		var value := int(tiers.get(tier, 0))
		var bar: TierBar = _tier_bars[tier]
		bar.ratio = float(value) / float(peak)
		bar.fill_color = JudgeScatter.tier_color(tier)
		bar.queue_redraw()
		(_tier_counts[tier] as Label).text = "%d" % value

	var best: Dictionary = data.get("best", {})
	if best.is_empty():
		_best.visible = false
	else:
		_best.visible = true
		var delta := float(best.get("delta", 0.0))
		var can_play := bool(best.get("can_play", false))
		var head := "新纪录" if bool(best.get("new_record", false)) else "最佳"
		_best.text = head + (" %.2f%%  %+.2f%%" % [float(best.get("accuracy", 0.0)), delta] if not is_zero_approx(delta) else " %.2f%%" % float(best.get("accuracy", 0.0)))
		if can_play:
			_best.text += "  ▶"
		_best.disabled = not can_play
		_best.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if can_play else Control.CURSOR_ARROW
		_best.tooltip_text = "播放这次最佳回放" if can_play else "最佳回放已失效（谱面改过或文件被删）"

	var actions: Dictionary = data.get("actions", {})
	for id in _buttons.keys():
		var entry: Dictionary = actions.get(id, {})
		var button: Button = _buttons[id]
		button.text = String(entry.get("text", ACTION_TEXT.get(id, id)))
		button.disabled = not bool(entry.get("enabled", true))
		button.tooltip_text = String(entry.get("tooltip", ""))

	_log_text.text = "\n".join(data.get("log", []))
	_status.text = String(data.get("status", ""))

	var errors: Array[float] = []
	for value in data.get("errors", []):
		errors.append(float(value))
	_timing_chart.set_errors(errors)
	_scatter_chart.set_hits(data.get("hits", []), float(data.get("span_ms", 0.0)))

	_start_intro(bool(data.get("reduce_motion", false)))


func _set_chip(key: String, value: bool) -> void:
	var chip: Control = _chips.get(key, null)
	if chip != null:
		chip.visible = value


func set_status(text: String) -> void:
	_status.text = text


func set_action(id: String, text: String, enabled: bool, tooltip: String = "") -> void:
	var button: Button = _buttons.get(id, null)
	if button == null:
		return
	button.text = text
	button.disabled = not enabled
	button.tooltip_text = tooltip


## ── 入场 ────────────────────────────────────────────────────────
func _start_intro(reduce_motion: bool) -> void:
	_apply_intro(0.0)
	if reduce_motion:
		finish_intro()
		return
	_intro_time = 0.0
	_intro_active = true
	_last_tick_step = -1
	_last_tick_ms = 0
	_badge_landed = false
	set_process(true)


func finish_intro() -> void:
	_intro_active = false
	_intro_time = INTRO_SEC
	_apply_intro(INTRO_SEC)
	set_process(false)


func _process(delta: float) -> void:
	if not _intro_active or not visible:
		return
	_intro_time += delta
	_apply_intro(_intro_time)
	if _intro_time >= INTRO_SEC:
		finish_intro()
		return
	if not _badge_landed and _intro_time >= 1.5:
		_badge_landed = true
		badge_landed.emit()


func _apply_intro(t: float) -> void:
	var appear := _quint_out(clampf(t / 0.25, 0.0, 1.0))
	_backdrop.modulate.a = appear
	var content := _quint_out(clampf((t - 0.12) / 0.28, 0.0, 1.0))
	_design.modulate.a = content
	_design.position = _base_pos + Vector2(0.0, 16.0 * (1.0 - content))
	_ring.reveal = _quint_out(clampf((t - 0.15) / 0.8, 0.0, 1.0))
	var roll := clampf((t - 0.45) / 3.0, 0.0, 1.0)
	var eased := 1.0 - pow(1.0 - roll, 10.0)
	_ring.donut_reveal = eased
	var shown := _target_accuracy * eased
	_accuracy.text = "%.2f" % shown if _target_accuracy > 0.0 else "—"
	_ring.shown_accuracy = shown
	_ring.queue_redraw()
	# tick 跟显示的数字走：数字变一位才响，和游标/读数的速度一致。
	if _intro_active:
		var step := int(floor(shown * 100.0 + 0.0001))
		if step != _last_tick_step:
			_last_tick_step = step
			var now := Time.get_ticks_msec()
			if now - _last_tick_ms >= 14:
				_last_tick_ms = now
				roll_tick.emit(1.0 + 0.3 * eased)

	var badge := _quint_out(clampf((t - 1.5) / 0.22, 0.0, 1.0))
	_badge.modulate.a = badge
	_badge_row.modulate.a = badge
	if _badge.size.x > 0.0:
		_badge.pivot_offset = _badge.size * 0.5
		_badge.scale = Vector2.ONE * lerpf(1.35, 1.0, badge)

	for i in _stat_boxes.size():
		var start := 1.9 + float(i) * 0.2
		(_stat_boxes[i] as Control).modulate.a = _quint_out(clampf((t - start) / 0.25, 0.0, 1.0))
	_path_line.modulate.a = _quint_out(clampf((t - 2.1) / 0.3, 0.0, 1.0))
	for tier in TIER_ORDER:
		(_tier_rows[tier] as Control).modulate.a = _quint_out(clampf((t - 2.2) / 0.3, 0.0, 1.0))
	_footer.modulate.a = _quint_out(clampf((t - 2.5) / 0.35, 0.0, 1.0))
	var actions_alpha := _quint_out(clampf((t - 2.5) / 0.35, 0.0, 1.0))
	if _apply_bias != null:
		_apply_bias.modulate.a = actions_alpha
	if _action_row != null:
		_action_row.modulate.a = actions_alpha


static func _quint_out(x: float) -> float:
	return 1.0 - pow(1.0 - x, 5.0)


func _input(event: InputEvent) -> void:
	if not _intro_active or not visible:
		return
	var key := event as InputEventKey
	var click := event as InputEventMouseButton
	var pressed := (key != null and key.pressed and not key.echo) or (click != null and click.pressed)
	if pressed:
		finish_intro()
		get_viewport().set_input_as_handled()


func toggle_panel(which: String) -> void:
	var open := "" if _toggle_open == which else which
	_toggle_open = open
	_analysis.visible = open == "analysis"
	_log_panel.visible = open == "log"
	_buttons["toggle_analysis"].text = "收起分析" if open == "analysis" else "展开分析"


## ── 环 ──────────────────────────────────────────────────────────
class GradeRing:
	extends Control

	## 外圈评级刻度的扫开进度 0–1。
	var reveal := 0.0
	## 内圈五档占比环的扫开进度 0–1。
	var donut_reveal := 0.0
	var accuracy := -1.0
	## 入场时指针跟着滚动的数值走；-1 = 用最终准确率。
	var shown_accuracy := -1.0
	var tiers: Dictionary = {}
	var judged := 0
	var cover: Texture2D = null
	var grade := "—"
	var song_title: Label
	var song_artist: Label
	var song_meta: Label
	var _cover_rect: TextureRect = null
	var _cover_clip: CoverClip = null
	var _cover_scrim: TextureRect = null

	func _init() -> void:
		# 用父节点画一个圆形、clip_children 裁子节点。shader 的 UV 在
		# KEEP_ASPECT_COVERED 下不是 0–1，宽图会被裁成圆角方块。
		_cover_clip = CoverClip.new()
		add_child(_cover_clip)
		_cover_rect = TextureRect.new()
		_cover_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_cover_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		_cover_rect.mouse_filter = MOUSE_FILTER_IGNORE
		_cover_rect.visible = false
		_cover_clip.add_child(_cover_rect)
		_cover_rect.set_anchors_and_offsets_preset(PRESET_FULL_RECT)

		var scrim_mat := ShaderMaterial.new()
		scrim_mat.shader = load("res://charter/cover_scrim.gdshader")
		_cover_scrim = TextureRect.new()
		_cover_scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_cover_scrim.stretch_mode = TextureRect.STRETCH_SCALE
		_cover_scrim.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		_cover_scrim.material = scrim_mat
		_cover_scrim.mouse_filter = MOUSE_FILTER_IGNORE
		_cover_scrim.visible = false
		_cover_clip.add_child(_cover_scrim)
		_cover_scrim.set_anchors_and_offsets_preset(PRESET_FULL_RECT)

		song_title = Label.new()
		song_title.clip_text = true
		song_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		song_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		song_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		song_title.mouse_filter = MOUSE_FILTER_IGNORE
		song_title.add_theme_font_override("font", UITheme.bold_font())
		song_title.add_theme_font_size_override("font_size", 23)
		song_title.add_theme_color_override("font_color", UITheme.INK)
		song_title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.62))
		song_title.add_theme_constant_override("outline_size", 3)
		_cover_clip.add_child(song_title)
		song_artist = Label.new()
		song_artist.clip_text = true
		song_artist.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		song_artist.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		song_artist.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		song_artist.mouse_filter = MOUSE_FILTER_IGNORE
		song_artist.add_theme_font_override("font", UITheme.FONT_REGULAR)
		song_artist.add_theme_font_size_override("font_size", 14)
		song_artist.add_theme_color_override("font_color", Color(1, 1, 1, 0.86))
		song_artist.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.55))
		song_artist.add_theme_constant_override("outline_size", 2)
		_cover_clip.add_child(song_artist)
		song_meta = Label.new()
		song_meta.clip_text = true
		song_meta.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		song_meta.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		song_meta.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		song_meta.mouse_filter = MOUSE_FILTER_IGNORE
		song_meta.add_theme_font_override("font", UITheme.mono_font())
		song_meta.add_theme_font_size_override("font_size", 11)
		song_meta.add_theme_color_override("font_color", Color(1, 1, 1, 0.66))
		song_meta.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.55))
		song_meta.add_theme_constant_override("outline_size", 2)
		_cover_clip.add_child(song_meta)
		song_title.visible = false
		song_artist.visible = false
		song_meta.visible = false

	func set_result(p_accuracy: float, p_tiers: Dictionary, p_judged: int,
			p_cover: Texture2D, p_grade: String) -> void:
		accuracy = p_accuracy
		tiers = p_tiers
		judged = p_judged
		cover = p_cover
		grade = p_grade
		_cover_rect.texture = p_cover
		_cover_rect.visible = p_cover != null
		song_title.visible = p_cover != null
		song_artist.visible = p_cover != null
		song_meta.visible = p_cover != null
		_cover_scrim.visible = p_cover != null
		_refresh_cover_blur()
		queue_redraw()

	func _refresh_cover_blur() -> void:
		# 封面在 CPU 上缩到 64px、跑两次盒式模糊，再拉回 192px；
		# 不依赖 SubViewport 的首帧时机，结果稳定，且只有换封面时才重算。
		_cover_scrim.texture = ResultsView.frosted_cover(cover)

	func _draw() -> void:
		var center := size * 0.5
		var radius := minf(size.x, size.y) * 0.5
		var band_radius := radius - 30.0
		var band_width := 18.0
		var font := UITheme.mono_font()
		var band_count := ResultsView.BAND_LABEL.size()

		# 外圈：六档各 60°，当前档整色，其余压暗。
		for i in band_count:
			var start := -PI * 0.5 + TAU * float(i) / float(band_count)
			var end := start + TAU / float(band_count)
			var sweep := clampf(reveal * float(band_count) - float(i), 0.0, 1.0)
			if sweep <= 0.0:
				continue
			var drawn_end := start + (end - start) * sweep
			var color := ResultsView._band_color(i)
			var active := _band_index(accuracy) == i
			var alpha := 1.0 if active else 0.4
			draw_arc(center, band_radius, start + 0.012, drawn_end - 0.012, 40,
				Color(color.r, color.g, color.b, alpha), band_width, true)
			if sweep >= 1.0:
				draw_line(center + Vector2.from_angle(start) * (band_radius - 26.0),
					center + Vector2.from_angle(start) * (band_radius + 26.0),
					Color(1, 1, 1, 0.18), 1.5, true)
				var mid := (start + end) * 0.5
				var text_pos := center + Vector2.from_angle(mid) * (band_radius - 32.0)
				draw_string(font, text_pos + Vector2(-9, 5), ResultsView.BAND_LABEL[i],
					HORIZONTAL_ALIGNMENT_LEFT, -1, 14,
					Color(color.r, color.g, color.b, alpha if active else 0.68))

		# 指针：准确率在环上的位置。
		var pointer_value := shown_accuracy if shown_accuracy >= 0.0 else accuracy
		if pointer_value >= 0.0 and reveal > 0.0:
			var angle := -PI * 0.5 + TAU * ResultsView.grade_fraction(pointer_value)
			var dir := Vector2.from_angle(angle)
			var side := Vector2(-dir.y, dir.x)
			# 浮标整块落在刻度外侧，指尖朝环心；高 14px、宽 14px。
			var outer := band_radius + band_width * 0.5
			var points := PackedVector2Array([
				center + dir * (outer + 2.0),
				center + dir * (outer + 16.0) + side * 7.0,
				center + dir * (outer + 16.0) - side * 7.0,
			])
			draw_colored_polygon(points, UITheme.ACCENT)

		# 内圈：五档占比。
		var donut_radius := radius - 108.0
		var donut_width := 24.0
		draw_arc(center, donut_radius, 0.0, TAU, 96, Color(1, 1, 1, 0.06), donut_width, true)
		var total := 0
		for tier in ResultsView.TIER_ORDER:
			total += int(tiers.get(tier, 0))
		if total > 0 and donut_reveal > 0.0:
			var angle := -PI * 0.5
			var allowed := TAU * donut_reveal
			for tier in ResultsView.TIER_ORDER:
				var value := int(tiers.get(tier, 0))
				if value <= 0:
					continue
				var span := TAU * float(value) / float(total)
				var drawn := minf(span, maxf(0.0, allowed))
				if drawn > 0.0:
					draw_arc(center, donut_radius, angle, angle + drawn, 64,
						JudgeScatter.tier_color(tier), donut_width, true)
				angle += span
				allowed -= span

		# 封面圆：没有封面时用评级字母占位。
		var cover_radius := donut_radius - donut_width * 0.5 - 12.0
		draw_circle(center, cover_radius + 2.0, Color(1, 1, 1, 0.05))
		var cover_rect := Rect2(center - Vector2(cover_radius, cover_radius),
			Vector2(cover_radius, cover_radius) * 2.0)
		if _cover_clip.position != cover_rect.position or _cover_clip.size != cover_rect.size:
			_cover_clip.position = cover_rect.position
			_cover_clip.size = cover_rect.size
			_cover_clip.radius = cover_radius
			_cover_clip.queue_redraw()
		_cover_clip.visible = cover != null
		if cover != null:
			# 文字压在封面底部。位置是 CoverClip 的局部坐标（0,0 = 封面左上）。
			var text_w := cover_rect.size.x * 0.72
			var left := (cover_rect.size.x - text_w) * 0.5
			var bottom := cover_rect.size.y - 26.0
			song_meta.position = Vector2(left, bottom - 16.0)
			song_meta.size = Vector2(text_w, 16.0)
			song_artist.position = Vector2(left, bottom - 36.0)
			song_artist.size = Vector2(text_w, 20.0)
			song_title.position = Vector2(left, bottom - 66.0)
			song_title.size = Vector2(text_w, 30.0)
		if cover == null:
			draw_string(UITheme.bold_font(), center + Vector2(-70, 44), grade,
				HORIZONTAL_ALIGNMENT_LEFT, 140, 96, Color(1, 1, 1, 0.10))
		draw_arc(center, cover_radius + 2.0, 0.0, TAU, 96, Color(1, 1, 1, 0.10), 1.0, true)

	func _band_index(value: float) -> int:
		if value < 0.0:
			return -1
		for i in ResultsView.BAND_FROM.size():
			if value < float(ResultsView.BAND_TO[i]) or i == ResultsView.BAND_FROM.size() - 1:
				return i
		return -1


class CoverClip:
	extends Control

	var radius := 0.0

	func _init() -> void:
		clip_children = CLIP_CHILDREN_ONLY
		mouse_filter = MOUSE_FILTER_IGNORE

	func _draw() -> void:
		draw_circle(size * 0.5, radius if radius > 0.0 else minf(size.x, size.y) * 0.5, Color.WHITE)


class TierBar:
	extends Control

	var ratio := 0.0
	var fill_color := Color.WHITE

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.06))
		var width: float = size.x * clampf(ratio, 0.0, 1.0)
		if width > 0.0:
			draw_rect(Rect2(Vector2.ZERO, Vector2(width, size.y)), fill_color)


## 半径 8 的一维高斯权重（17 个），sigma 以纹理像素为单位。
## 结算环封面的磨砂版本：中心方形裁剪 → 64px → 盒式模糊 → 192px。
## 缓存按源封面实例，重复打开结算页不重算。
static var _frost_cache: Dictionary = {}


static func frosted_cover(cover: Texture2D) -> Texture2D:
	if cover == null:
		return null
	var key := cover.get_instance_id()
	if _frost_cache.has(key):
		return _frost_cache[key]
	var img := cover.get_image()
	if img == null:
		_frost_cache[key] = cover
		return cover
	var side := mini(img.get_width(), img.get_height())
	if side <= 0:
		return cover
	img = img.get_region(Rect2i((img.get_width() - side) / 2, (img.get_height() - side) / 2, side, side))
	img.resize(64, 64, Image.INTERPOLATE_BILINEAR)
	img = _blur_box(img, 2)
	img.resize(192, 192, Image.INTERPOLATE_BILINEAR)
	var tex := ImageTexture.create_from_image(img)
	_frost_cache[key] = tex
	return tex


static func _blur_box(img: Image, radius: int) -> Image:
	var w := img.get_width()
	var h := img.get_height()
	var tmp := Image.create(w, h, false, img.get_format())
	for y in h:
		for x in w:
			var sum := Color(0, 0, 0, 0)
			var n := 0.0
			for k in range(-radius, radius + 1):
				sum += img.get_pixel(clampi(x + k, 0, w - 1), y)
				n += 1.0
			tmp.set_pixel(x, y, Color(sum.r / n, sum.g / n, sum.b / n, sum.a / n))
	var out := Image.create(w, h, false, img.get_format())
	for y in h:
		for x in w:
			var sum := Color(0, 0, 0, 0)
			var n := 0.0
			for k in range(-radius, radius + 1):
				sum += tmp.get_pixel(x, clampi(y + k, 0, h - 1))
				n += 1.0
			out.set_pixel(x, y, Color(sum.r / n, sum.g / n, sum.b / n, sum.a / n))
	return out


static func _gaussian_weights(sigma: float) -> PackedFloat32Array:
	var weights := PackedFloat32Array()
	var total := 0.0
	for i in 17:
		var offset := float(i - 8)
		var w := exp(-offset * offset / (2.0 * sigma * sigma))
		weights.append(w)
		total += w
	for i in weights.size():
		weights[i] /= total
	return weights


static func _band_color(index: int) -> Color:
	match index:
		0: return UITheme.FAINT
		1: return UITheme.AMBER
		2: return UITheme.CYAN
		3: return UITheme.MINT
		4: return UITheme.GOLD
		5: return UITheme.ACCENT
	return UITheme.MUTED


var _design: Control
var _backdrop: Control
var _backdrop_image: TextureRect
var _backdrop_viewport: SubViewport
var _backdrop_source: TextureRect
var _backdrop_texture: Texture2D
var _ring: GradeRing
var _accuracy: Label
var _grade: Label
var _badge: PanelContainer
var _badge_style: StyleBoxFlat
var _grade_row: HBoxContainer
var _best: Button
var _title: Label
var _artist: Label
var _meta: Label
var _combo: Label
var _ur: Label
var _bias: Label
var _limit: Label
var _path_line: Label
var _tier_bars: Dictionary = {}
var _tier_counts: Dictionary = {}
var _chips: Dictionary = {}
var _buttons: Dictionary = {}
var _footer: HBoxContainer
var _status: Label
var _analysis: PanelContainer
var _log_panel: PanelContainer
var _log_text: RichTextLabel
var _timing_chart: TimingChart
var _scatter_chart: JudgeScatter
var _apply_bias: Button
var _action_row: HBoxContainer
var _badge_row: HBoxContainer
var _stat_boxes: Array[Control] = []
var _tier_rows: Dictionary = {}
var _data: Dictionary = {}
var _target_accuracy := 0.0
var _intro_time := 0.0
var _intro_active := false
var _base_pos := Vector2.ZERO
var _last_tick_step := -1
var _last_tick_ms := 0
var _badge_landed := false
var _toggle_open := ""
