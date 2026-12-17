class_name StoryboardEditor
extends Control

## 故事板编辑器：全屏工作区（预览 / 对象 / 属性 / 时间轴），不再用受限的弹窗。
## 支持：新建 / 编辑对象（Sprite、Layer、Origin、位置）、给对象加命令
## （F 淡入淡出 / M 移动 / MX / MY / S 缩放 / V 矢量缩放 / R 旋转 / C 颜色 / P,A 加色 /
## P,H 水平翻转 / P,V 垂直翻转），
## 保存成 .osb 并挂到当前谱面，或导出到任意路径。

signal saved(path: String)
## 时间轴拖动播放头时发出，主界面据此跳转预览。
signal seek_requested(ms: float)
## 编辑过程中（拖动时间轴、加删命令/对象）发出，主界面据此实时刷新预览。
signal edited()
## 播放/暂停：主界面负责起停音频。silent = 只在预览里放画面。
signal play_requested(ms: float, silent: bool)
signal pause_requested()
## 播放中切换「静音」，主界面立刻改音量。
signal mute_changed(silent: bool)
## 打开/关闭（主界面据此隐藏/恢复主编辑区）。
signal opened()
## 打开流程开始（先显示编辑器外壳，大故事板解析仍在加载线程进行）。
signal opening()
signal closed()

## 播放到末尾时的动作。
const TRANSPORT_KEEP := 0
const TRANSPORT_RESTART := 1
const TRANSPORT_STOP := 2

const LAYERS := ["Background", "Fail", "Pass", "Foreground", "Overlay", "Video"]
const ORIGINS := ["左上", "上中", "右上", "左中", "居中", "右中", "左下", "下中", "右下"]
const COMMANDS := [
	["F 淡入淡出 (alpha)", "alpha"],
	["M 移动 (x,y)", "move"],
	["MX 横向移动", "x"],
	["MY 纵向移动", "y"],
	["S 缩放", "scale"],
	["V 矢量缩放 (x,y)", "vector"],
	["R 旋转（度）", "rotation"],
	["C 颜色 (0-255)", "colour"],
	["P,A 加色", "additive"],
	["P,H 水平翻转", "flip_h"],
	["P,V 垂直翻转", "flip_v"],
]

var _app: Node = null
var _board: Storyboard = null
var _chart: Chart = null
var _opening_chart: Chart
var _opening_generation := 0
var _shell_shown := false
var _open_jobs: Array[Thread] = []
var _dir := ""
var _selected := -1

var _objects: ItemList = null
var _commands: ItemList = null
var _path_edit: LineEdit = null
var _layer_option: OptionButton = null
var _origin_option: OptionButton = null
var _pos_x: SpinBox = null
var _pos_y: SpinBox = null
var _kind_option: OptionButton = null
var _start_spin: SpinBox = null
var _end_spin: SpinBox = null
var _from_a: SpinBox = null
var _from_b: SpinBox = null
var _from_c: SpinBox = null
var _to_a: SpinBox = null
var _to_b: SpinBox = null
var _to_c: SpinBox = null
var _easing: SpinBox = null
var _easing_option: OptionButton = null
var _easing_curve: Control = null
var _apply_button: Button = null
var _cancel_edit_button: Button = null
var _value_row: Control = null
var _readout: Label = null
## 命令列表显示下标 → sprite.commands 下标（块内命令不列出）。
var _cmd_map: Array[int] = []
## 正在编辑的命令在 sprite.commands 里的下标；-1 = 新增模式。
var _cmd_editing := -1
var _dirty := false

var _status: Label = null
var _pending_texts: Array = []
var _options_populated := false
var _export_dialog: FileDialog = null
var _add_dialog: FileDialog = null
## 关闭提示只能有一个；再按 Esc/关闭不再叠对话框。
var _close_dialog: ConfirmationDialog = null
const TimelineScript := preload("res://charter/storyboard_timeline.gd")
const CanvasScript := preload("res://charter/storyboard_canvas.gd")
var _timeline = null
## 可视化画布：点选 / 拖动 sprite。
var _canvas = null
var _drag_undo_pushed := false
var _drag_last_delta := Vector2.ZERO
## Esc 取消拖拽时恢复到这里（拖动开始时/第一次移动前抓的局部状态快照）。
var _drag_snapshot: Dictionary = {}
var _drag_dirty_before := false
var _redo_before_drag: Array = []
var _syncing_selection := false
## 撤销/重做快照：只存受影响的 sprite 状态或对象表引用，不再整谱序列化/重解析。
var _undo: Array = []
var _redo: Array = []
## 命令面板缓存：按 sprite 下标缓存最近一次生成的描述文本，命中 generation 才复用。
var _command_text_cache: Dictionary = {}
## 拖动期间合并 edited 信号，松手时只通知主界面一次。
var _edited_pending := false
var _snap_option: OptionButton = null
## 素材库：故事板目录里的图片，点两下加一个 Sprite。
var _library: ItemList = null
## 预览播放：播放头由主界面的音频时间驱动（不再自己数拍）。
var _playing := false
var _loop := true
var _silent := false
var _play_button: Button = null

var _title_label: Label = null
var _time_label: Label = null
var _fps_label: Label = null
var _inspector: Control = null
var _filter_edit: LineEdit = null
## 对象列表显示下标 → sprite 下标（有筛选时两者不同）。
var _obj_map: Array[int] = []
var _thumb_cache: Dictionary = {}
var _last_readout_msec := 0
## 素材库缩略图后台解码：任务数有界，主线程按时间预算上传图标。
const THUMB_CACHE_LIMIT := 96
const THUMB_PENDING_LIMIT := 2
var _thumb_queue: Array[String] = []
var _thumb_pending: Dictionary = {}
var _thumb_decoded: Dictionary = {}
var _thumb_mutex: Mutex = Mutex.new()
var _library_paths: Array[String] = []
var _library_generation := 0
## 对象列表超过阈值时分帧填充，避免打开 3936 行的谱面卡死主线程。
const OBJECT_SYNC_LIMIT := 256
const OBJECT_CHUNK_BUDGET_USEC := 2500
var _object_chunk_cursor := -1
var _object_pending_select := -1
## 对象列表选中同步：sprite 下标 → 行下标（O(1)）。
var _sprite_row := PackedInt32Array()


func _init() -> void:
	_app = null
	_build_ui()
	hide()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hide()
	# 占位文本离树时量尺寸要走系统中文字体（~40ms）；进树套上主题后再设几乎免费。
	_filter_edit.placeholder_text = "按文件名 / 图层筛选"
	_populate_options()
	for entry in _pending_texts:
		if is_instance_valid(entry[0]):
			entry[0].text = entry[1]
	_pending_texts.clear()


## OptionButton 选项在进树前添加会让整棵树排版卡 200ms+；进树后再填几乎免费。
func _populate_options() -> void:
	if _options_populated:
		return
	_options_populated = true
	var layer_selected := _layer_option.selected
	for layer in LAYERS:
		_layer_option.add_item(layer)
	_layer_option.selected = clampi(layer_selected, 0, LAYERS.size() - 1)
	var origin_selected := _origin_option.selected
	for origin in ORIGINS:
		_origin_option.add_item(origin)
	_origin_option.selected = clampi(origin_selected, 0, ORIGINS.size() - 1)
	var kind_selected := _kind_option.selected
	for pair in COMMANDS:
		_kind_option.add_item(String(pair[0]))
	_kind_option.selected = clampi(kind_selected, 0, COMMANDS.size() - 1)
	var easing_selected := _easing_option.selected
	for id in 36:
		_easing_option.add_item("%d %s" % [id, Storyboard.Easing.name_of(id)])
	_easing_option.selected = clampi(easing_selected, 0, 35)
	for label in ["关", "1/1 拍", "1/2 拍", "1/4 拍", "1/8 拍"]:
		_snap_option.add_item(label)
	_snap_option.selected = 3


func _set_dirty(on: bool) -> void:
	_dirty = on
	if _title_label != null:
		_title_label.text = "故事板编辑器 *" if on else "故事板编辑器"


## 有未保存改动时先问一句，别让人一键关掉半小时的活。
## 提示只能有一个：Esc/关闭连按不会叠出第二层。
func _request_close() -> void:
	if is_instance_valid(_close_dialog):
		return
	if not _dirty:
		_close()
		return
	var dialog := ConfirmationDialog.new()
	_close_dialog = dialog
	dialog.title = "还有未保存的改动"
	dialog.dialog_text = "关闭会丢掉这次的修改。要保存吗？"
	dialog.ok_button_text = "保存并关闭"
	dialog.cancel_button_text = "继续编辑"
	dialog.add_button("不保存并关闭", true, "discard")
	add_child(dialog)
	dialog.tree_exited.connect(func() -> void:
		if _close_dialog == dialog:
			_close_dialog = null)
	dialog.confirmed.connect(func() -> void:
		_on_save()
		if _dirty:
			# 保存失败：提示留在屏幕上，别把编辑器也关掉。
			dialog.dialog_text = "保存失败：%s\n可以重试，或选择不保存并关闭。" % _status.text
			dialog.popup_centered()
			return
		dialog.queue_free()
		_close())
	dialog.custom_action.connect(func(action: StringName) -> void:
		if String(action) != "discard":
			return
		_set_dirty(false)
		dialog.queue_free()
		_close())
	dialog.canceled.connect(func() -> void: dialog.queue_free())
	dialog.close_requested.connect(func() -> void: dialog.queue_free())
	dialog.popup_centered()


func _close() -> void:
	if not visible:
		return
	_opening_generation += 1
	_opening_chart = null
	_shell_shown = false
	_stop_playback()
	_flush_edited()
	_reset_thumb_jobs()
	_thumb_cache.clear()
	if _library != null:
		_library.clear()
	_library_paths.clear()
	hide()
	closed.emit()


## Esc 先关未保存提示（等于“继续编辑”），再按层级取消，最后才退出编辑器。
func _handle_escape() -> void:
	if is_instance_valid(_close_dialog):
		_close_dialog.hide()
		_close_dialog.queue_free()
		return
	if not _cancel_current():
		_request_close()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	# 输入框里打字时不要抢键。
	var focus := get_viewport().gui_get_focus_owner()
	var typing := focus is LineEdit or focus is SpinBox
	if key.keycode == KEY_S and key.ctrl_pressed:
		_on_save()
		get_viewport().set_input_as_handled()
		return
	if key.keycode == KEY_Z and key.ctrl_pressed:
		if key.shift_pressed:
			_on_redo()
		else:
			_on_undo()
		get_viewport().set_input_as_handled()
		return
	if key.keycode == KEY_ESCAPE:
		_handle_escape()
		get_viewport().set_input_as_handled()
		return
	if typing:
		return
	if key.keycode == KEY_SPACE:
		_toggle_play()
		get_viewport().set_input_as_handled()
	elif key.keycode == KEY_DELETE:
		if _commands.has_focus():
			_on_remove_command()
		else:
			_on_remove_sprite()
		get_viewport().set_input_as_handled()
	elif key.keycode == KEY_LEFT or key.keycode == KEY_RIGHT:
		var step := 1000.0 / maxf(1.0, Engine.get_frames_per_second())
		_seek_to(maxf(0.0, _timeline.playhead_ms + (-step if key.keycode == KEY_LEFT else step)))
		get_viewport().set_input_as_handled()


## Esc 的取消层级：拖拽/框选 → 命令编辑 → 选中 → 交给关闭提示。
func _cancel_current() -> bool:
	if _timeline != null and _timeline.cancel_drag():
		_finish_drag_cancel()
		return true
	if _canvas != null and _canvas.cancel_interaction():
		_finish_drag_cancel()
		return true
	if _cmd_editing >= 0:
		_cancel_command_edit()
		return true
	if _selected >= 0 or (_canvas != null and not _canvas.selected_items.is_empty()):
		_clear_selection()
		return true
	return false


func _clear_selection() -> void:
	_selected = -1
	_object_pending_select = -1
	if _objects != null:
		_objects.deselect_all()
	if _canvas != null:
		_canvas.selected = -1
		_canvas.selected_items.clear()
		_canvas.queue_redraw()
	if _timeline != null:
		_timeline.set_selected(-1)
	_commands.clear()
	_cmd_map.clear()
	_inspector.visible = false
	_reset_command_fields()
	_status.text = "已取消选择"


## 第一次真正拖动时抓受影响 sprite 的状态并压 undo；单纯按下/单击不产生撤销记录。
func _begin_drag_snapshot(indices: Array = []) -> void:
	if _drag_undo_pushed or _board == null:
		return
	var targets: Array = indices
	if targets.is_empty():
		if _timeline != null and _timeline._drag_sprite != null:
			var dragged := _board.sprites.find(_timeline._drag_sprite)
			if dragged >= 0:
				targets = [dragged]
		elif _selected >= 0 and _selected < _board.sprites.size():
			targets = [_selected]
	_drag_dirty_before = _dirty
	_redo_before_drag = _redo.duplicate()
	_set_dirty(true)
	var entry := _capture_patch(targets)
	_drag_snapshot = entry
	_undo.append(entry)
	if _undo.size() > 50:
		_undo.pop_front()
	_redo.clear()
	_drag_undo_pushed = true


func _end_drag_snapshot(emit_pending_edited: bool = true) -> void:
	_drag_undo_pushed = false
	_drag_last_delta = Vector2.ZERO
	_drag_snapshot = {}
	_redo_before_drag.clear()
	if emit_pending_edited:
		_flush_edited()
	else:
		_edited_pending = false
	if _board != null and _board.use_native and not _board.native_ready():
		# 拖动新增命令/改时间会整体 invalidate 原生求值器；拖完只重建一次。
		_board.warm_native()
		_canvas.queue_redraw()


func _queue_edited() -> void:
	if _drag_undo_pushed:
		_edited_pending = true
	else:
		edited.emit()


func _flush_edited() -> void:
	if _edited_pending:
		_edited_pending = false
		edited.emit()


## Esc 取消拖动：撤销刚才压进去的快照，把数据和脏标记都恢复到拖动前。
func _finish_drag_cancel() -> void:
	if _drag_undo_pushed:
		if not _undo.is_empty():
			_undo.pop_back()
		_redo = _redo_before_drag.duplicate()
		if not _drag_snapshot.is_empty():
			_restore_patch(_drag_snapshot)
			_refresh_objects()
			_set_dirty(_drag_dirty_before)
		_status.text = "已取消拖动"
	_end_drag_snapshot(false)
	_update_readout()


## 列表 / 时间轴 / 画布选中同一个 sprite 时走这里。
## jump=true 只给对象列表用：点名字跳到对象出现的位置。
func _select_sprite(index: int, jump: bool = false) -> void:
	if _board == null or index < 0 or index >= _board.sprites.size():
		return
	var changed := _selected != index
	_selected = index
	_object_pending_select = -1
	var list_index := _list_index_of(index)
	if list_index >= 0 and list_index < _objects.item_count:
		_syncing_selection = true
		_objects.deselect_all()
		_objects.select(list_index, false)
		_syncing_selection = false
	elif list_index >= 0:
		_object_pending_select = list_index
	if changed:
		_fill_inspector(index)
		_timeline.set_selected(index)
		if _canvas != null:
			_canvas.ensure_selected(index)
		_refresh_commands()
	elif _timeline.selected_index != index:
		_timeline.set_selected(index)
	if jump:
		_jump_to_sprite(index)
	if changed:
		_update_readout()


## 属性面板回填（选中对象时）。
func _fill_inspector(index: int) -> void:
	if index < 0 or index >= _board.sprites.size():
		_inspector.visible = false
		return
	_inspector.visible = true
	var sprite := _board.sprites[index] as Storyboard.Sprite
	if _path_edit.text != sprite.path:
		_path_edit.text = sprite.path
	var layer_index := maxi(0, LAYERS.find(sprite.layer))
	if _layer_option.selected != layer_index:
		_layer_option.selected = layer_index
	var origin_index := clampi(sprite.origin, 0, ORIGINS.size() - 1)
	if _origin_option.selected != origin_index:
		_origin_option.selected = origin_index
	if not is_equal_approx(_pos_x.value, sprite.pos.x):
		_pos_x.value = sprite.pos.x
	if not is_equal_approx(_pos_y.value, sprite.pos.y):
		_pos_y.value = sprite.pos.y


## 对象被播放头甩出生命周期时跳到它出现的位置，否则画布一片空白。
func _jump_to_sprite(index: int) -> void:
	if index < 0 or index >= _board.sprites.size():
		return
	var sprite := _board.sprites[index] as Storyboard.Sprite
	var ms := float(_timeline.playhead_ms)
	if sprite.commands.size() > 0 and (ms < sprite.start_time - 1.0 or ms > sprite.end_time + 1.0):
		_seek_to(sprite.start_time)


func _on_timeline_command(index: int, command: Storyboard.Command) -> void:
	if _selected != index:
		_select_sprite(index)
	if _selected < 0 or _selected >= _board.sprites.size():
		return
	var sprite := _board.sprites[_selected] as Storyboard.Sprite
	var command_index := sprite.commands.find(command)
	var display_index := _cmd_map.find(command_index)
	if display_index >= 0:
		_commands.select(display_index)
		_on_command_selected(display_index)


func _main_node() -> Node:
	var parent := get_parent()
	return parent if parent != null and parent.has_method("is_playing") else null


func _main_is_playing() -> bool:
	var main := _main_node()
	return main != null and bool(main.is_playing())


func _build_ui() -> void:
	# 容器重排子面板时会立刻量整棵子树的文本；先把各子面板文字清空再挂进去，
	# 打开后逐帧还原，避免建树和首次显示各卡一帧。
	var clear_text := func(node: Node) -> void:
		_pending_texts.append_array(UITheme.take_tree_text(node))

	var background := ColorRect.new()
	background.color = Color(0.045, 0.05, 0.065, 1.0)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	margin.add_child(column)

	# ── 顶部：标题 / 传送 / 保存 ─────────────────────────────────────
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	_title_label = Label.new()
	_title_label.text = "故事板编辑器"
	UITheme.style_section(_title_label)
	header.add_child(_title_label)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	header.add_child(_transport_button("◀ 撤销", "Ctrl+Z", _on_undo))
	header.add_child(_transport_button("重做 ▶", "Ctrl+Shift+Z", _on_redo))
	header.add_child(_button("保存并应用", _on_save, 110))
	header.add_child(_button("导出 .osb…", _on_export, 100))
	header.add_child(_button("关闭", _request_close, 64))
	clear_text.call(header)
	column.add_child(header)

	_status = Label.new()
	UITheme.style_mono(_status, 10, UITheme.MUTED)
	column.add_child(_status)

	# ── 主体：对象 / 预览 / 属性 ─────────────────────────────────────
	var body := HSplitContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(body)

	# 左：对象列表 + 素材库
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2i(330, 0)
	left.add_theme_constant_override("separation", 4)
	var left_title := Label.new()
	left_title.text = "对象"
	UITheme.style_section(left_title)
	left.add_child(left_title)
	_filter_edit = LineEdit.new()
	_filter_edit.text_changed.connect(func(_text: String) -> void: _refresh_objects())
	left.add_child(_filter_edit)
	_objects = ItemList.new()
	_objects.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_objects.select_mode = ItemList.SELECT_MULTI
	_objects.item_selected.connect(_on_object_selected)
	left.add_child(_objects)
	var obj_row := HBoxContainer.new()
	left.add_child(obj_row)
	var add_button := _button("添加图片…", _on_add_sprite, 0)
	add_button.tooltip_text = "选一张图片，复制进故事板目录并在播放头处新建一个 Foreground 对象"
	obj_row.add_child(add_button)
	var copy_button := _button("复制", _on_duplicate_sprite, 0)
	copy_button.tooltip_text = "复制选中对象（连同命令）"
	obj_row.add_child(copy_button)
	var remove_button := _button("删除", _on_remove_sprite, 0)
	remove_button.tooltip_text = "删除选中对象（Delete）"
	obj_row.add_child(remove_button)
	var up_button := _button("▲", func() -> void: _move_order(1), 30)
	up_button.tooltip_text = "在同图层里往前一层（更晚绘制，盖住别人）"
	obj_row.add_child(up_button)
	var down_button := _button("▼", func() -> void: _move_order(-1), 30)
	down_button.tooltip_text = "在同图层里往后一层"
	obj_row.add_child(down_button)
	var library_title := Label.new()
	library_title.text = "素材库（双击加到画布）"
	library_title.add_theme_font_size_override("font_size", 10)
	left.add_child(library_title)
	_library = ItemList.new()
	_library.custom_minimum_size = Vector2i(0, 92)
	_library.size_flags_vertical = Control.SIZE_SHRINK_END
	_library.item_activated.connect(_on_library_pick)
	left.add_child(_library)
	var library_row := HBoxContainer.new()
	left.add_child(library_row)
	library_row.add_child(_button("刷新素材", _refresh_library, 0))
	clear_text.call(left)
	body.add_child(left)

	# 中：画布
	var center := VBoxContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.add_theme_constant_override("separation", 4)
	var canvas_tools := HBoxContainer.new()
	center.add_child(canvas_tools)
	canvas_tools.add_child(_button("适配安全框", func() -> void: _canvas.fit_field(), 0))
	canvas_tools.add_child(_button("适配内容", func() -> void: _canvas.fit_content(), 0))
	var grid_check := CheckBox.new()
	grid_check.text = "网格"
	grid_check.button_pressed = true
	grid_check.tooltip_text = "安全框内每 32 设计像素一条细线"
	grid_check.toggled.connect(func(on: bool) -> void:
		if _canvas != null:
			_canvas.show_grid = on
			_canvas.queue_redraw())
	canvas_tools.add_child(grid_check)
	_readout = Label.new()
	_readout.add_theme_font_size_override("font_size", 10)
	_readout.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	canvas_tools.add_child(_readout)
	_canvas = CanvasScript.new()
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.selection_changed.connect(_on_canvas_selection)
	_canvas.dragged.connect(_on_canvas_drag)
	_canvas.released.connect(func() -> void:
		_end_drag_snapshot()
		_update_readout())
	_canvas._on_hover_changed = func() -> void: _update_readout()
	center.add_child(_canvas)
	clear_text.call(center)
	body.add_child(center)

	# 右：属性（选中才显示）
	_inspector = VBoxContainer.new()
	_inspector.custom_minimum_size = Vector2i(360, 0)
	_inspector.visible = false
	var inspector_scroll := ScrollContainer.new()
	inspector_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_inspector.add_child(inspector_scroll)
	var props := VBoxContainer.new()
	props.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	props.add_theme_constant_override("separation", 4)
	inspector_scroll.add_child(props)
	var prop_title := Label.new()
	prop_title.text = "属性"
	props.add_child(prop_title)
	var grid := GridContainer.new()
	grid.columns = 2
	props.add_child(grid)
	grid.add_child(_label("图片路径"))
	_path_edit = LineEdit.new()
	_path_edit.custom_minimum_size = Vector2i(220, 0)
	grid.add_child(_path_edit)
	grid.add_child(_label("图层"))
	_layer_option = OptionButton.new()
	grid.add_child(_layer_option)
	grid.add_child(_label("原点"))
	_origin_option = OptionButton.new()
	grid.add_child(_origin_option)
	grid.add_child(_label("位置 X / Y"))
	var pos_row := HBoxContainer.new()
	_pos_x = _spin(-4000.0, 4000.0, 1.0, 320.0)
	_pos_y = _spin(-4000.0, 4000.0, 1.0, 240.0)
	pos_row.add_child(_pos_x)
	pos_row.add_child(_pos_y)
	grid.add_child(pos_row)
	grid.add_child(_button("应用属性", _on_apply_props, 0))

	var cmd_title := Label.new()
	cmd_title.text = "命令（时间 ms；L/T 块只读）"
	props.add_child(cmd_title)
	_commands = ItemList.new()
	_commands.custom_minimum_size = Vector2i(0, 120)
	_commands.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_commands.item_selected.connect(_on_command_selected)
	props.add_child(_commands)

	var cmd_grid := GridContainer.new()
	cmd_grid.columns = 4
	props.add_child(cmd_grid)
	cmd_grid.add_child(_label("类型"))
	_kind_option = OptionButton.new()
	_kind_option.item_selected.connect(func(_i: int) -> void: _update_value_fields(_current_kind()))
	cmd_grid.add_child(_kind_option)
	cmd_grid.add_child(_label("开始 ms"))
	_start_spin = _spin(0.0, 600000.0, 10.0, 0.0)
	cmd_grid.add_child(_start_spin)
	cmd_grid.add_child(_label("结束 ms"))
	_end_spin = _spin(0.0, 600000.0, 10.0, 1000.0)
	cmd_grid.add_child(_end_spin)

	var ease_row := HBoxContainer.new()
	props.add_child(ease_row)
	ease_row.add_child(_label("缓动"))
	_easing_option = OptionButton.new()
	_easing_option.item_selected.connect(func(_i: int) -> void: _easing_curve.queue_redraw())
	ease_row.add_child(_easing_option)
	_easing_curve = Control.new()
	_easing_curve.custom_minimum_size = Vector2i(120, 24)
	_easing_curve.tooltip_text = "这条曲线就是 0→1 的缓动形状"
	_easing_curve.draw.connect(_draw_easing_curve)
	ease_row.add_child(_easing_curve)

	var from_row := HBoxContainer.new()
	props.add_child(from_row)
	from_row.add_child(_label("from"))
	_from_a = _spin(-4000.0, 4000.0, 1.0, 0.0)
	_from_b = _spin(-4000.0, 4000.0, 1.0, 0.0)
	_from_c = _spin(-4000.0, 4000.0, 1.0, 0.0)
	from_row.add_child(_from_a)
	from_row.add_child(_from_b)
	from_row.add_child(_from_c)
	var to_row := HBoxContainer.new()
	props.add_child(to_row)
	to_row.add_child(_label("to  "))
	_to_a = _spin(-4000.0, 4000.0, 1.0, 0.0)
	_to_b = _spin(-4000.0, 4000.0, 1.0, 0.0)
	_to_c = _spin(-4000.0, 4000.0, 1.0, 0.0)
	to_row.add_child(_to_a)
	to_row.add_child(_to_b)
	to_row.add_child(_to_c)
	_value_row = from_row

	var cmd_buttons := HBoxContainer.new()
	props.add_child(cmd_buttons)
	_apply_button = Button.new()
	_apply_button.text = "添加命令"
	_apply_button.pressed.connect(_on_apply_command)
	cmd_buttons.add_child(_apply_button)
	_cancel_edit_button = _button("取消编辑 / 新建", _cancel_command_edit, 0)
	_cancel_edit_button.tooltip_text = "退出“更新命令”模式，回到从播放头添加新命令"
	_cancel_edit_button.visible = false
	cmd_buttons.add_child(_cancel_edit_button)
	cmd_buttons.add_child(_button("删除命令", _on_remove_command, 0))
	var anchor_row := HBoxContainer.new()
	props.add_child(anchor_row)
	anchor_row.add_child(_button("◀ 锚点", func() -> void: _jump_anchor(-1), 0))
	anchor_row.add_child(_button("+ 锚点", _add_anchor, 0))
	anchor_row.add_child(_button("− 锚点", _remove_anchor, 0))
	anchor_row.add_child(_button("锚点 ▶", func() -> void: _jump_anchor(1), 0))
	clear_text.call(_inspector)
	body.add_child(_inspector)

	# ── 底部：播放条 + 时间轴 + 操作说明（和环编辑器同一套排布）─────────
	var transport := HBoxContainer.new()
	transport.add_theme_constant_override("separation", 6)
	_play_button = Button.new()
	_play_button.text = "▶ 播放"
	_play_button.tooltip_text = "从播放头开始播放（走主界面音频，时间轴和画布跟着动画走）"
	_play_button.pressed.connect(_toggle_play)
	transport.add_child(_play_button)
	transport.add_child(_transport_button("◀◀", "回到开头", func() -> void: _seek_to(0.0)))
	transport.add_child(_transport_button("◀ 关键帧", "跳到当前对象上一个关键帧", func() -> void: _jump_anchor(-1)))
	transport.add_child(_transport_button("关键帧 ▶", "跳到当前对象下一个关键帧", func() -> void: _jump_anchor(1)))
	transport.add_child(_transport_button("▶▶", "跳到结尾", func() -> void: _seek_to(_timeline.span_ms if _timeline != null else 0.0)))
	var loop_check := CheckBox.new()
	loop_check.text = "循环"
	loop_check.button_pressed = true
	loop_check.tooltip_text = "播到故事板末尾自动回到开头"
	loop_check.toggled.connect(func(on: bool) -> void: _loop = on)
	transport.add_child(loop_check)
	var snap_label := Label.new()
	snap_label.text = "吸附"
	UITheme.style_mono(snap_label, 10, UITheme.MUTED)
	transport.add_child(snap_label)
	_snap_option = OptionButton.new()
	_snap_option.add_theme_font_size_override("font_size", 10)
	_snap_option.tooltip_text = "拖动命令条/播放头时吸附到拍点"
	_snap_option.item_selected.connect(func(index: int) -> void:
		var divisors := [0.0, 1.0, 2.0, 4.0, 8.0]
		if _timeline != null:
			_timeline.snap_divisor = float(divisors[clampi(index, 0, divisors.size() - 1)])
			_timeline.queue_redraw())
	transport.add_child(_snap_option)
	var mute_check := CheckBox.new()
	mute_check.text = "静音"
	mute_check.tooltip_text = "只关预览音频，不动设置里的音量"
	mute_check.toggled.connect(func(on: bool) -> void:
		_silent = on
		mute_changed.emit(on))
	transport.add_child(mute_check)
	_fps_label = Label.new()
	UITheme.style_mono(_fps_label, 10, UITheme.MUTED)
	_fps_label.tooltip_text = "编辑器帧率；故事板采样跟随「画质 → 帧率上限」"
	transport.add_child(_fps_label)
	var transport_spacer := Control.new()
	transport_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	transport.add_child(transport_spacer)
	_time_label = Label.new()
	UITheme.style_mono(_time_label, 12, UITheme.CYAN)
	_time_label.text = "0:00.000 / 0:00.000"
	transport.add_child(_time_label)
	clear_text.call(transport)
	column.add_child(transport)

	_timeline = TimelineScript.new()
	_timeline.custom_minimum_size = Vector2i(0, 250)
	_timeline.size_flags_vertical = Control.SIZE_SHRINK_END
	_timeline.seek.connect(func(ms: float) -> void:
		_canvas.set_playhead(ms)
		seek_requested.emit(ms)
		_update_readout(ms))
	_timeline.sprite_picked.connect(func(index: int) -> void: _select_sprite(index))
	_timeline.command_picked.connect(_on_timeline_command)
	_timeline.layer_visibility_changed.connect(func(layer: String, visible: bool) -> void:
		_canvas.set_layer_visible(layer, visible)
		_update_readout())
	_timeline.layer_lock_changed.connect(func(layer: String, locked: bool) -> void:
		_canvas.set_layer_locked(layer, locked)
		_update_readout())
	_timeline.drag_started.connect(func() -> void: _end_drag_snapshot(false))
	_timeline.drag_moved.connect(func() -> void: _begin_drag_snapshot())
	_timeline.drag_finished.connect(func() -> void:
		if _board != null:
			_board.invalidate()
		_refresh_command_text()
		_canvas.queue_redraw()
		_end_drag_snapshot()
		_update_readout())
	_timeline.changed.connect(func() -> void:
		if _board != null:
			_board.invalidate()
		_canvas.queue_redraw()
		_set_dirty(true)
		_queue_edited())
	column.add_child(_timeline)

	var help := Label.new()
	help.text = "点标尺/空白跳到该时间 单击对象条只选中 双击对象条跳到起点 拖条改时间 眼睛=显隐 锁=只读 箭头=展开图层 滚轮滚动 / Ctrl+滚轮缩放 / Shift+滚轮平移"
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	UITheme.style_mono(help, 10, UITheme.FAINT)
	clear_text.call(help)
	column.add_child(help)


func _button(text: String, target: Callable, width: int = 0) -> Button:
	var button := Button.new()
	button.text = text
	button.add_theme_font_size_override("font_size", 12)
	if width > 0:
		button.custom_minimum_size = Vector2i(width, 0)
	button.pressed.connect(target)
	return button


func _transport_button(text: String, tip: String, target: Callable) -> Button:
	var button := _button(text, target)
	button.tooltip_text = tip
	button.add_theme_font_size_override("font_size", 10)
	return button


func _label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	UITheme.style_mono(label, 11, UITheme.MUTED)
	return label


func _spin(low: float, high: float, step: float, value: float) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = low
	spin.max_value = high
	spin.step = step
	spin.value = value
	spin.custom_minimum_size = Vector2i(96, 0)
	return spin

## 后台线程里解析并在同一线程预热原生采样器，避免第一帧主线程 setup 卡顿。
static func _load_board_file(path: String) -> Storyboard:
	var loaded := Storyboard.load_file(path)
	if loaded != null:
		loaded.warm_native()
	return loaded


func open_for(chart: Chart, can_open: Callable = Callable()) -> void:
	if _opening_chart == chart:
		return
	var directory: String = String(chart.metadata.get("storyboard", ""))
	var board: Storyboard = null
	_opening_chart = chart
	_opening_generation += 1
	var generation := _opening_generation
	if not directory.is_empty():
		# 先把编辑器外壳显示出来，解析/预热留在加载线程；大故事板（3936 sprite）冷解析约 0.5s。
		_show_opening_shell(chart, directory)
		var path: String = directory.path_join("storyboard.osb")
		var job := Thread.new()
		if is_inside_tree() and job.start(_load_board_file.bind(path), Thread.PRIORITY_NORMAL) == OK:
			_open_jobs.append(job)
			while job.is_alive():
				await get_tree().process_frame
				if not is_inside_tree():
					return
				if generation != _opening_generation:
					return
			board = job.wait_to_finish()
			_open_jobs.erase(job)
		else:
			board = _load_board_file(path)
	if _opening_chart != chart or generation != _opening_generation:
		return
	_opening_chart = null
	if can_open.is_valid() and not bool(can_open.call()):
		_abort_opening_shell()
		return
	_reset_thumb_jobs()
	_thumb_cache.clear()
	_library_paths.clear()
	_library_generation += 1
	if _library != null:
		_library.clear()
	_chart = chart
	_dir = directory
	_board = board
	if _board == null:
		_board = Storyboard.create_blank()
	_command_text_cache.clear()
	_selected = -1
	_timeline.hidden_layers.clear()
	_timeline.locked_layers.clear()
	_timeline.expanded.clear()
	_canvas.hidden_layers.clear()
	_canvas.locked_layers.clear()
	_timeline.set_chart(chart)
	_timeline.set_board(_board)
	_timeline.set_zoom(0.0, 0.0)
	_canvas.set_chart(chart)
	_canvas.set_board(_board, _canvas_dir())
	_canvas.set_selected(-1)
	_timeline.set_selected(-1)
	_refresh_objects(false)
	_inspector.visible = false
	_undo.clear()
	_redo.clear()
	_edited_pending = false
	_set_dirty(false)
	_shell_shown = false
	if _status != null:
		_status.text = ""
	show()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var osb_ms := 0.0
	var app := _app_node()
	if app != null:
		osb_ms = chart.beat_to_ms(float(app.playhead_beat)) - chart.offset_ms
	_timeline.set_playhead(osb_ms)
	_canvas.set_playhead(osb_ms)
	# 默认严格按实际游玩画面（320,240 居中、宽屏 -107..747），不再默认缩到内容包围盒。
	_canvas.fit_field()
	_reset_command_fields()
	# 打开时不要打断正在播放的音频；只有暂停时才让主预览跟过来。
	if not _main_is_playing():
		seek_requested.emit(osb_ms)
	_update_readout(osb_ms)
	if _time_label != null:
		_time_label.text = "%s / %s" % [_fmt_time_ms(osb_ms), _fmt_time_ms(_timeline.span_ms)]
	call_deferred("_refresh_library_next_frame")
	opened.emit()


## 打开大故事板时先显示空白外壳和加载提示，避免点击后 0.5s 无反馈。
func _show_opening_shell(chart: Chart, directory: String) -> void:
	_reset_thumb_jobs()
	_thumb_cache.clear()
	_library_paths.clear()
	_library_generation += 1
	if _library != null:
		_library.clear()
	_chart = chart
	_dir = directory
	_board = Storyboard.create_blank()
	_command_text_cache.clear()
	_selected = -1
	_timeline.hidden_layers.clear()
	_timeline.locked_layers.clear()
	_timeline.expanded.clear()
	_canvas.hidden_layers.clear()
	_canvas.locked_layers.clear()
	_timeline.set_chart(chart)
	_timeline.set_board(_board)
	_timeline.set_zoom(0.0, 0.0)
	_canvas.set_chart(chart)
	_canvas.set_board(_board, _canvas_dir())
	_canvas.set_selected(-1)
	_timeline.set_selected(-1)
	_refresh_objects(false)
	_inspector.visible = false
	_undo.clear()
	_redo.clear()
	_edited_pending = false
	_set_dirty(false)
	if _status != null:
		_status.text = "正在解析故事板…"
	show()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_timeline.set_playhead(0.0)
	_canvas.set_playhead(0.0)
	_canvas.fit_field()
	_reset_command_fields()
	_update_readout(0.0)
	if _time_label != null:
		_time_label.text = "%s / %s" % [_fmt_time_ms(0.0), _fmt_time_ms(_timeline.span_ms)]
	_shell_shown = true
	opening.emit()


func _abort_opening_shell() -> void:
	_opening_chart = null
	if not _shell_shown:
		return
	_shell_shown = false
	hide()
	closed.emit()


## 晚一帧刷新素材库，别和打开后的首帧排版/绘制撞在同一帧。
func _refresh_library_next_frame() -> void:
	await get_tree().process_frame
	if is_inside_tree():
		_refresh_library()


func _exit_tree() -> void:
	for job in _open_jobs:
		job.wait_to_finish()
	_open_jobs.clear()
	_reset_thumb_jobs()


## 对话框尺寸：不超出窗口，也不超出屏幕可用区域（含标题栏/面板余量）。
static func fit_size(viewport: Vector2) -> Vector2i:
	var usable := DisplayServer.screen_get_usable_rect().size
	var width := mini(int(viewport.x), usable.x)
	var height := mini(int(viewport.y), usable.y)
	return Vector2i(clampi(width - 60, 640, 1100), clampi(height - 90, 420, 900))


func _refresh_objects(rebuild_timeline: bool = true) -> void:
	var keep := _selected
	var filter := _filter_edit.text.strip_edges().to_lower() if _filter_edit != null else ""
	_objects.clear()
	_obj_map.clear()
	_object_chunk_cursor = -1
	_object_pending_select = -1
	var count := _board.sprites.size() if _board != null else 0
	_sprite_row.resize(count)
	_sprite_row.fill(-1)
	for i in count:
		var s := _board.sprites[i] as Storyboard.Sprite
		if not filter.is_empty() and not ("%s %s" % [s.path, s.layer]).to_lower().contains(filter):
			continue
		_sprite_row[i] = _obj_map.size()
		_obj_map.append(i)
	if _obj_map.size() <= OBJECT_SYNC_LIMIT:
		for row in _obj_map.size():
			_objects.add_item(_object_line(int(_obj_map[row])))
	else:
		_object_chunk_cursor = 0
	if rebuild_timeline:
		_command_text_cache.clear()
		if _timeline != null:
			_timeline.set_board(_board)
			_timeline.set_selected(-1)
		if _canvas != null:
			_canvas.set_chart(_chart)
			_canvas.set_board(_board, _canvas_dir())
			_canvas.set_selected(-1)
	_selected = -1
	if keep >= 0:
		var list_index := _list_index_of(keep)
		if list_index >= 0:
			if list_index < _objects.item_count:
				_syncing_selection = true
				_objects.select(list_index, false)
				_syncing_selection = false
			else:
				_object_pending_select = list_index
			_selected = keep
			_fill_inspector(keep)
			if _timeline != null:
				_timeline.set_selected(keep)
			if _canvas != null:
				_canvas.ensure_selected(keep)
	_refresh_commands()
	_inspector.visible = _selected >= 0


func _object_line(index: int) -> String:
	var s := _board.sprites[index] as Storyboard.Sprite
	var visible_commands := 0
	for command in s.commands:
		if not (command as Storyboard.Command).in_block:
			visible_commands += 1
	var line := "%s  [%s]  %s ~ %s  %d 条命令" % [
		s.path.get_file() if not s.path.is_empty() else "(未填路径)", s.layer,
		_fmt_ms(s.start_time), _fmt_ms(s.end_time), visible_commands]
	if s.commands.is_empty():
		line += "  ⚠ 无命令（不会显示）"
	return line


func _list_index_of(sprite_index: int) -> int:
	if sprite_index < 0 or sprite_index >= _sprite_row.size():
		return -1
	return _sprite_row[sprite_index]


## 大对象列表分帧填充：每帧最多花几百微秒，选中/筛选仍立即响应。
func _process_object_chunk() -> void:
	if _object_chunk_cursor < 0 or _object_chunk_cursor >= _obj_map.size():
		_object_chunk_cursor = -1
		return
	var start := Time.get_ticks_usec()
	while _object_chunk_cursor < _obj_map.size():
		var sprite_index := int(_obj_map[_object_chunk_cursor])
		_objects.add_item(_object_line(sprite_index))
		_object_chunk_cursor += 1
		if _object_pending_select == _objects.item_count - 1:
			_syncing_selection = true
			_objects.select(_object_pending_select, false)
			_syncing_selection = false
			_object_pending_select = -1
		if Time.get_ticks_usec() - start >= OBJECT_CHUNK_BUDGET_USEC:
			break
	if _object_chunk_cursor >= _obj_map.size():
		_object_chunk_cursor = -1


static func _fmt_time_ms(ms: float) -> String:
	var total := maxf(0.0, ms)
	var minutes := int(total / 60000.0)
	var seconds := int(fmod(total, 60000.0) / 1000.0)
	var millis := int(fmod(total, 1000.0))
	return "%d:%02d.%03d" % [minutes, seconds, millis]


static func _fmt_ms(ms: float) -> String:
	if ms < 0.0:
		return "—"
	return "%.1fs" % (ms / 1000.0)

func _refresh_commands() -> void:
	_cmd_editing = -1
	if _apply_button != null:
		_apply_button.text = "添加命令"
	_commands.deselect_all()
	if _selected < 0 or _selected >= _board.sprites.size():
		_commands.clear()
		_cmd_map.clear()
		_reset_command_fields()
		return
	var sprite := _board.sprites[_selected] as Storyboard.Sprite
	var generation := _board.generation
	var command_count := sprite.commands.size()
	var entry: Dictionary = _command_text_cache.get(_selected, {})
	if entry.is_empty() or int(entry.get("generation", -1)) != generation \
			or int(entry.get("command_count", -1)) != command_count:
		var texts: Array[String] = []
		var map: Array[int] = []
		for i in command_count:
			var command := sprite.commands[i] as Storyboard.Command
			# L 展开出来的副本不单独列出（它们在时间轴上仍然参与绘制）。
			if command.in_block:
				continue
			map.append(i)
			texts.append(_describe(command))
		entry = {
			"generation": generation,
			"command_count": command_count,
			"blocks": sprite.loops.size(),
			"map": map,
			"texts": texts,
		}
		_command_text_cache[_selected] = entry
	var map: Array[int] = entry["map"]
	var texts: Array[String] = entry["texts"]
	_cmd_map.assign(map)
	if _commands.item_count != texts.size():
		_commands.clear()
		for text in texts:
			_commands.add_item(text)
	else:
		for i in texts.size():
			if _commands.get_item_text(i) != texts[i]:
				_commands.set_item_text(i, texts[i])
	var blocks := int(entry.get("blocks", 0))
	if blocks > 0:
		_status.text = "这个对象还有 %d 个 L 循环块（只读，原样保存）" % blocks
	_reset_command_fields()


## 拖动命令条时只改文字，不重建列表（否则每次鼠标移动都会清掉当前编辑项）。
func _refresh_command_text() -> void:
	if _selected < 0 or _selected >= _board.sprites.size():
		return
	var sprite := _board.sprites[_selected] as Storyboard.Sprite
	for i in mini(_cmd_map.size(), _commands.item_count):
		var real := _cmd_map[i]
		if real >= 0 and real < sprite.commands.size():
			_commands.set_item_text(i, _describe(sprite.commands[real] as Storyboard.Command))


func _cancel_command_edit() -> void:
	_cmd_editing = -1
	if _commands != null:
		_commands.deselect_all()
	_reset_command_fields()
	_status.text = "已退出命令编辑（回到添加命令）"


## 新增命令的默认区间：当前播放头 → +500ms（两者都按当前吸附走）。
func _reset_command_fields() -> void:
	if _start_spin == null or _timeline == null:
		return
	_cmd_editing = -1
	if _apply_button != null:
		_apply_button.text = "添加命令"
	if _cancel_edit_button != null:
		_cancel_edit_button.visible = false
	var ms := float(_timeline.playhead_ms)
	_start_spin.value = _timeline.snap_ms(ms)
	_end_spin.value = maxf(_start_spin.value, _timeline.snap_ms(ms + 500.0))

static func _describe(command: Storyboard.Command) -> String:
	var kind := command.kind_name
	var pair := "%s → %s" % [_fmt_values(command.from), _fmt_values(command.to)]
	return "%s  %dms~%dms  %s  %s" % [kind, int(command.start), int(command.end), pair,
		Storyboard.Easing.name_of(command.easing)]

static func _fmt_values(values: Array) -> String:
	var parts: Array[String] = []
	for value in values:
		parts.append("%.2f" % float(value))
	return ",".join(parts)


func _on_object_selected(index: int) -> void:
	if _syncing_selection:
		return
	if index < 0 or index >= _obj_map.size():
		_selected = -1
		_inspector.visible = false
		return
	_select_sprite(int(_obj_map[index]), true)


func _seek_to(ms: float) -> void:
	_timeline.set_playhead(ms)
	_canvas.set_playhead(ms)
	seek_requested.emit(ms)
	_update_readout(ms)
	if _cmd_editing < 0:
		_reset_command_fields()
	if _time_label != null:
		_time_label.text = "%s / %s" % [_fmt_time_ms(ms), _fmt_time_ms(_timeline.span_ms)]


func _update_readout(ms: float = -1.0) -> void:
	if _readout == null:
		return
	var at := float(_timeline.playhead_ms) if ms < 0.0 else ms
	var count := 0
	var total := 0
	if _board != null:
		if _canvas != null:
			var counts: Vector2i = _canvas.counts_at(at)
			count = counts.x
			total = counts.y
		else:
			var frame := _board.sample_flat(at, _board.native_ready())
			for k in frame.count:
				var state := frame.states[k] as Storyboard.State
				total += 1
				if not _canvas.hidden_layers.has(state.layer):
					count += 1
	var zoom: float = _canvas.zoom if _canvas != null else 1.0
	var mouse_text := "x — y —"
	if _canvas != null and _canvas.mouse_design.x >= 0.0:
		mouse_text = "x %d  y %d" % [roundi(_canvas.mouse_design.x), roundi(_canvas.mouse_design.y)]
	var text := "  %s  %s  可见 %d / %d  缩放 %d%%" % [
		_fmt_ms(at), mouse_text, count, total, roundi(zoom * 100.0)]
	if _readout.text != text:
		_readout.text = text


func _refresh_library() -> void:
	if _library == null:
		return
	_reset_thumb_jobs()
	_library_generation += 1
	_library.clear()
	_library_paths.clear()
	_thumb_queue.clear()
	var dir := _canvas_dir()
	if dir.is_empty() or not DirAccess.dir_exists_absolute(dir):
		return
	var names := DirAccess.get_files_at(dir)
	names.sort()
	for file_name in names:
		if not (file_name.get_extension().to_lower() in ["png", "jpg", "jpeg", "webp"]):
			continue
		_library.add_item(file_name)
		_library.set_item_metadata(_library.item_count - 1, file_name)
		var full := dir + "/" + file_name
		_library_paths.append(full)
		if _thumb_cache.has(full):
			_library.set_item_icon(_library.item_count - 1, _thumb_cache[full])
		elif _library.item_count <= 200:
			_thumb_queue.append(full)


## 素材缩略图（官方 Sprite Library 也是带图的）。32px 足够认图。

func _thumb(path: String) -> Texture2D:
	if _thumb_cache.has(path):
		return _thumb_cache[path]
	var texture: Texture2D = null
	var image := _decode_thumb_image(path)
	if image != null and not image.is_empty():
		texture = ImageTexture.create_from_image(image)
	_cache_thumb(path, texture)
	return texture


## 后台线程只解码+缩放到 32px；ImageTexture 在 _process 主线程按预算创建上传。
func _decode_thumb_image(path: String) -> Image:
	if not FileAccess.file_exists(path):
		return null
	var image := Image.load_from_file(ProjectSettings.globalize_path(path))
	if image != null and not image.is_empty():
		image.resize(32, maxi(1, roundi(32.0 * float(image.get_height()) / float(maxi(1, image.get_width())))),
			Image.INTERPOLATE_BILINEAR)
	else:
		image = null
	return image


func _thumb_worker(path: String) -> void:
	var image := _decode_thumb_image(path)
	_thumb_mutex.lock()
	_thumb_decoded[path] = image
	_thumb_mutex.unlock()


func _cache_thumb(path: String, texture: Texture2D) -> void:
	if not _thumb_cache.has(path):
		while _thumb_cache.size() >= THUMB_CACHE_LIMIT:
			_thumb_cache.erase(_thumb_cache.keys()[0])
	_thumb_cache[path] = texture


func _reset_thumb_jobs() -> void:
	for path: String in _thumb_pending.keys():
		WorkerThreadPool.wait_for_task_completion(int(_thumb_pending[path]))
	_thumb_pending.clear()
	_thumb_mutex.lock()
	_thumb_decoded.clear()
	_thumb_mutex.unlock()
	_thumb_queue.clear()


func _pump_thumbnails() -> void:
	if _library == null:
		return
	# 收已完成任务（每帧最多 2 张上传，避免主线程一次性建几百个纹理）。
	var uploaded := 0
	for path: String in _thumb_pending.keys():
		var task: int = _thumb_pending[path]
		if not WorkerThreadPool.is_task_completed(task):
			continue
		WorkerThreadPool.wait_for_task_completion(task)
		_thumb_pending.erase(path)
		_thumb_mutex.lock()
		var image: Image = _thumb_decoded.get(path, null)
		_thumb_decoded.erase(path)
		_thumb_mutex.unlock()
		var texture: Texture2D = null
		if image != null and not image.is_empty():
			texture = ImageTexture.create_from_image(image)
		_cache_thumb(path, texture)
		var row := _library_paths.find(path)
		if row >= 0 and row < _library.item_count:
			_library.set_item_icon(row, texture)
		uploaded += 1
		if uploaded >= 2:
			break
	# 有界并发：最多 THUMB_PENDING_LIMIT 个后台任务。
	while _thumb_pending.size() < THUMB_PENDING_LIMIT and not _thumb_queue.is_empty():
		var next: String = _thumb_queue.pop_front()
		if _thumb_cache.has(next):
			continue
		_thumb_pending[next] = WorkerThreadPool.add_task(_thumb_worker.bind(next), false, "storyboard thumbnail")
	# 队列空后可以清掉解码结果里已不在当前库的遗留项。
	if _thumb_pending.is_empty() and _thumb_queue.is_empty():
		_thumb_mutex.lock()
		for key in _thumb_decoded.keys():
			if not _thumb_cache.has(String(key)):
				_thumb_decoded.erase(key)
		_thumb_mutex.unlock()


func _on_library_pick(index: int) -> void:
	if _board == null or _library == null:
		return
	var file_name := String(_library.get_item_metadata(index))
	if file_name.is_empty():
		return
	_add_sprite_from_asset(file_name, "Foreground")


## 画布上新增一个可见对象：默认 Foreground、居中，并在播放头处淡入。
func _add_sprite_from_asset(file_name: String, layer: String = "Foreground") -> void:
	if _board == null or file_name.is_empty():
		return
	_push_structure_undo()
	var ms := float(_timeline.playhead_ms)
	var sprite := _board.add_sprite(file_name, layer, 4, Vector2(320, 240))
	# 没有 alpha 命令的对象在 osu 和本编辑器里都不画；加进来就该立刻看见。
	_board.add_command(sprite, "alpha", 0, ms, ms + 400.0, [0.0], [1.0])
	_board.invalidate()
	_refresh_objects()
	_select_sprite(_board.sprites.size() - 1)
	_canvas.queue_redraw()
	_status.text = "已添加 %s（%s 居中 %s 起淡入）" % [file_name, layer, _fmt_ms(ms)]
	_set_dirty(true)
	edited.emit()


## 把外部图片复制进故事板目录（.osb 只认相对路径）。
func _copy_asset(path: String) -> String:
	var dir := _ensure_edit_dir()
	if dir.is_empty():
		return ""
	var target := dir + "/" + path.get_file()
	if ProjectSettings.globalize_path(target) == ProjectSettings.globalize_path(path):
		return path.get_file()
	if FileAccess.file_exists(target):
		# 同名但内容不同：加个后缀，别覆盖别人的素材。
		var stem := path.get_file().get_basename()
		var ext := path.get_extension()
		var index := 2
		while FileAccess.file_exists(dir + "/%s_%d.%s" % [stem, index, ext]):
			index += 1
		target = dir + "/%s_%d.%s" % [stem, index, ext]
	var out := FileAccess.open(target, FileAccess.WRITE)
	if out == null:
		return ""
	out.store_buffer(FileAccess.get_file_as_bytes(path))
	out.close()
	return target.get_file()


func _add_image_file(path: String) -> void:
	if _board == null:
		return
	var file_name := _copy_asset(path)
	if file_name.is_empty():
		_status.text = "复制图片失败：%s" % path
		return
	_refresh_library()
	_add_sprite_from_asset(file_name, "Foreground")
	_canvas.fit_content()

func _canvas_dir() -> String:
	if not _dir.is_empty():
		return _dir
	return String(_chart.audio_path).get_base_dir() if _chart != null else ""


## 画布框选 / Ctrl 点选后同步列表与属性面板。
func _on_canvas_selection(indices: Array) -> void:
	_syncing_selection = true
	_objects.deselect_all()
	_selected = -1
	for sprite_index in indices:
		var list_index := _list_index_of(int(sprite_index))
		if list_index >= 0 and list_index < _objects.item_count:
			_objects.select(list_index, false)
		if _selected < 0:
			_selected = int(sprite_index)
	_syncing_selection = false
	if _selected >= 0:
		_fill_inspector(_selected)
		_timeline.set_selected(_selected)
		_refresh_commands()
	else:
		_commands.clear()
		_inspector.visible = false
	_status.text = "已选 %d 个对象" % indices.size()
	_update_readout()


## 画布拖动：所有选中对象一起动，改当前时刻生效的移动关键帧；没有就改默认位置。
## delta 是「相对按下点的总位移」，这里只应用增量，否则每帧都会累加。
func _on_canvas_drag(indices: Array, _bases: Array, delta: Vector2) -> void:
	if _board == null or indices.is_empty():
		return
	if not _drag_undo_pushed:
		_begin_drag_snapshot(indices)
	var step := delta - _drag_last_delta
	_drag_last_delta = delta
	if step == Vector2.ZERO:
		return
	var timing_changed := false
	for raw in indices:
		var index := int(raw)
		if index < 0 or index >= _board.sprites.size():
			continue
		if _shift_sprite(_board.sprites[index] as Storyboard.Sprite, step):
			timing_changed = true
	if timing_changed:
		_board.invalidate()
	else:
		_board.invalidate_sprites(indices)
	_sync_inspector_labels(indices)
	if timing_changed:
		_timeline.queue_redraw()
	_canvas.queue_redraw()
	_queue_edited()


## 拖动只改选中对象的移动关键帧数值，不必每帧重填整个属性面板。
func _sync_inspector_labels(indices: Array) -> void:
	var index := int(indices[0]) if not indices.is_empty() else -1
	if index < 0 or index >= _board.sprites.size():
		return
	var sprite := _board.sprites[index] as Storyboard.Sprite
	if not is_equal_approx(_pos_x.value, sprite.pos.x):
		_pos_x.value = sprite.pos.x
	if not is_equal_approx(_pos_y.value, sprite.pos.y):
		_pos_y.value = sprite.pos.y


## 返回 true 表示新增了命令（时间索引变了，需要完整 invalidate）。
func _shift_sprite(sprite: Storyboard.Sprite, delta: Vector2) -> bool:
	var ms := float(_timeline.playhead_ms)
	var touched := false
	for command in sprite.commands:
		var c := command as Storyboard.Command
		# 解析器写入的是 "move"/"x"/"y"，不是文件名里的大写命令字母。
		if c.in_block or not (c.kind_name in ["move", "x", "y"]):
			continue
		if ms < c.start - 0.5 or ms > c.end + 0.5:
			continue
		c.from = _shift_values(c.from, delta, c.kind_name)
		c.to = _shift_values(c.to, delta, c.kind_name)
		touched = true
	# L / T 块里的原始命令不在 sprite.commands 的顶层对象里：也要一起改，否则保存重建后拖动丢失。
	var loop_touched := false
	for block in sprite.blocks:
		var kind := String((block as Dictionary).get("kind", ""))
		if kind == "loop":
			var loop: Dictionary = (block as Dictionary)["loop"]
			if _shift_loop_commands(loop, ms, delta):
				touched = true
				loop_touched = true
		elif kind == "trigger":
			var trigger: Dictionary = (block as Dictionary)["trigger"]
			for command in trigger["commands"]:
				var tc := command as Storyboard.Command
				if not (tc.kind_name in ["move", "x", "y"]):
					continue
				if ms < tc.start - 0.5 or ms > tc.end + 0.5:
					continue
				tc.from = _shift_values(tc.from, delta, tc.kind_name)
				tc.to = _shift_values(tc.to, delta, tc.kind_name)
				touched = true
	if loop_touched:
		Storyboard.rebuild_loop_commands(sprite)
	if not touched:
		# 播放头处没有移动关键帧：就地补一条零时长 M，否则改了 pos 也会被 M 覆盖、画面不动。
		var pos := sprite.pos
		if sprite.timeline.has("move"):
			pos = sprite.sample_vec2("move", ms, pos)
		_board.add_command(sprite, "move", 0, ms, ms,
			[pos.x, pos.y], [pos.x + delta.x, pos.y + delta.y])
		return true
	sprite.build()
	return false


## 循环块里的原始命令时间是相对循环起始的；播放头落在任意一轮区间里就平移。
func _shift_loop_commands(loop: Dictionary, ms: float, delta: Vector2) -> bool:
	var commands: Array = loop["commands"]
	if commands.is_empty() or int(loop["count"]) <= 0:
		return false
	var length := 0.0
	for command in commands:
		length = maxf(length, (command as Storyboard.Command).end)
	if length <= 0.0:
		return false
	var loop_start := float(loop["start"])
	var touched := false
	for command in commands:
		var c := command as Storyboard.Command
		if not (c.kind_name in ["move", "x", "y"]):
			continue
		var active := false
		for iteration in int(loop["count"]):
			var offset := loop_start + float(iteration) * length
			if ms >= c.start + offset - 0.5 and ms <= c.end + offset + 0.5:
				active = true
				break
		if not active:
			continue
		c.from = _shift_values(c.from, delta, c.kind_name)
		c.to = _shift_values(c.to, delta, c.kind_name)
		touched = true
	return touched

func _add_anchor() -> void:
	if _board == null or _selected < 0 or _selected >= _board.sprites.size():
		_status.text = "先选一个对象"
		return
	var sprite := _board.sprites[_selected] as Storyboard.Sprite
	var kind := _current_kind()
	var ms := float(_timeline.playhead_ms)
	var values := _kind_values(sprite, kind, ms)
	_push_patch_undo([_selected])
	_board.add_command(sprite, kind, 0, ms, ms, values, values)
	_board.invalidate()
	_refresh_commands()
	_timeline.queue_redraw()
	_canvas.queue_redraw()
	_set_dirty(true)
	edited.emit()
	_status.text = "%.0fms 加了 %s 锚点" % [ms, kind]


func _remove_anchor() -> void:
	if _board == null or _selected < 0 or _selected >= _board.sprites.size():
		_status.text = "先选一个对象"
		return
	var sprite := _board.sprites[_selected] as Storyboard.Sprite
	var ms := float(_timeline.playhead_ms)
	var kind := _current_kind()
	var best := -1
	var best_distance := 2.0
	for i in sprite.commands.size():
		var command := sprite.commands[i] as Storyboard.Command
		if command.in_block or command.kind_name != kind:
			continue
		var distance := absf(command.start - ms)
		if distance <= best_distance:
			best_distance = distance
			best = i
	if best < 0:
		_status.text = "%.0fms 附近没有 %s 锚点" % [ms, kind]
		return
	_push_patch_undo([_selected])
	Storyboard.remove_command(sprite, sprite.commands[best] as Storyboard.Command)
	sprite.build()
	_board.invalidate()
	_refresh_commands()
	_timeline.queue_redraw()
	_canvas.queue_redraw()
	_set_dirty(true)
	edited.emit()
	_status.text = "删掉了 %.0fms 的 %s 锚点" % [ms, kind]

func _jump_anchor(direction: int) -> void:
	if _board == null or _selected < 0 or _selected >= _board.sprites.size():
		return
	var sprite := _board.sprites[_selected] as Storyboard.Sprite
	var starts: Array[float] = []
	for command in sprite.commands:
		starts.append((command as Storyboard.Command).start)
	starts.sort()
	var ms := float(_timeline.playhead_ms)
	var target := -1.0
	if direction > 0:
		for value in starts:
			if value > ms + 0.5:
				target = value
				break
	else:
		for i in range(starts.size() - 1, -1, -1):
			if starts[i] < ms - 0.5:
				target = starts[i]
				break
	if target < 0.0:
		return
	_timeline.set_playhead(target)
	_canvas.set_playhead(target)
	seek_requested.emit(target)


static func _kind_values(sprite: Storyboard.Sprite, kind: String, ms: float) -> Array:
	var state := Storyboard.object_state(sprite, ms, 1.0)
	var pos: Vector2 = state["pos"]
	var scale: Vector2 = state["scale"]
	var colour: Color = state["colour"]
	match kind:
		"alpha":
			return [sprite.sample_float("alpha", ms, 1.0)]
		"move":
			return [pos.x, pos.y]
		"x":
			return [pos.x]
		"y":
			return [pos.y]
		"scale":
			return [(scale.x + scale.y) * 0.5]
		"vector":
			return [scale.x, scale.y]
		"rotation":
			return [float(state["rotation"])]
		"colour":
			return [colour.r * 255.0, colour.g * 255.0, colour.b * 255.0]
		"additive":
			return [1.0 if bool(state["additive"]) else 0.0]
		"flip_h":
			return [1.0 if scale.x < 0.0 else 0.0]
		"flip_v":
			return [1.0 if scale.y < 0.0 else 0.0]
	return [0.0]


static func _shift_values(values: Array, delta: Vector2, kind: String) -> Array:
	var out := values.duplicate()
	if kind != "y" and out.size() > 0:
		out[0] = float(out[0]) + delta.x
	if kind != "x" and out.size() > 1:
		out[1] = float(out[1]) + delta.y
	return out

## ── 轻量撤销/重做 ────────────────────────────────────────────────
## 快照只记录受影响的 sprite 或对象表引用，不再整谱 to_osb_text/parse（3986 个对象
## 时一次序列化/解析要 100~400ms，拖动第一步和撤销都会被卡住）。

static func _encode_command(command: Storyboard.Command) -> Array:
	return [command.kind_name, command.start, command.end, command.easing,
		command.from.duplicate(), command.to.duplicate(), command.in_block]


static func _decode_command(data: Array) -> Storyboard.Command:
	var command := Storyboard.Command.new()
	command.kind_name = String(data[0])
	command.start = float(data[1])
	command.end = float(data[2])
	command.easing = int(data[3])
	command.from = (data[4] as Array).duplicate()
	command.to = (data[5] as Array).duplicate()
	command.in_block = bool(data[6])
	return command


static func _encode_block(block: Dictionary) -> Dictionary:
	match String(block.get("kind", "")):
		"cmd":
			return {"k": "cmd", "c": _encode_command(block["command"] as Storyboard.Command)}
		"loop":
			var loop: Dictionary = block["loop"]
			var cmds: Array = []
			for command in loop["commands"]:
				cmds.append(_encode_command(command as Storyboard.Command))
			return {"k": "loop", "start": float(loop.get("start", 0.0)),
				"count": int(loop.get("count", 0)), "cmds": cmds}
		"trigger":
			var trigger: Dictionary = block["trigger"]
			var cmds: Array = []
			for command in trigger["commands"]:
				cmds.append(_encode_command(command as Storyboard.Command))
			return {"k": "trigger", "header": String(trigger.get("header", "")), "cmds": cmds}
		"raw":
			return {"k": "raw", "text": String(block.get("text", ""))}
	return {"k": "raw", "text": ""}


static func _encode_sprite(sprite: Storyboard.Sprite) -> Dictionary:
	var blocks: Array = []
	for block in sprite.blocks:
		blocks.append(_encode_block(block as Dictionary))
	return {"path": sprite.path, "layer": sprite.layer, "origin": sprite.origin,
		"pos": sprite.pos, "frames": sprite.frames, "frame_delay": sprite.frame_delay,
		"loop_type": sprite.loop_type, "animation": sprite.animation,
		"order": sprite.order, "blocks": blocks}


static func _decode_into_sprite(sprite: Storyboard.Sprite, data: Dictionary) -> void:
	sprite.path = String(data.get("path", ""))
	sprite.layer = String(data.get("layer", "Background"))
	sprite.origin = int(data.get("origin", 0))
	sprite.pos = data.get("pos", Vector2.ZERO) as Vector2
	sprite.frames = int(data.get("frames", 0))
	sprite.frame_delay = float(data.get("frame_delay", 0.0))
	sprite.loop_type = int(data.get("loop_type", 0))
	sprite.animation = bool(data.get("animation", false))
	sprite.order = int(data.get("order", 0))
	sprite.blocks.clear()
	sprite.commands.clear()
	sprite.loops.clear()
	for raw in data.get("blocks", []):
		var block := raw as Dictionary
		match String(block.get("k", "")):
			"cmd":
				var command := _decode_command(block["c"] as Array)
				sprite.blocks.append({"kind": "cmd", "command": command})
				sprite.commands.append(command)
			"loop":
				var commands: Array = []
				for command_data in block["cmds"]:
					commands.append(_decode_command(command_data as Array))
				var loop := {"start": float(block.get("start", 0.0)),
					"count": int(block.get("count", 0)), "commands": commands}
				sprite.loops.append(loop)
				sprite.blocks.append({"kind": "loop", "loop": loop})
			"trigger":
				var commands: Array = []
				for command_data in block["cmds"]:
					commands.append(_decode_command(command_data as Array))
				var trigger := {"header": String(block.get("header", "")), "commands": commands}
				sprite.blocks.append({"kind": "trigger", "trigger": trigger})
			"raw":
				sprite.blocks.append({"kind": "raw", "text": String(block.get("text", ""))})
	Storyboard._expand_loops(sprite)
	sprite.build()


func _capture_patch(indices: Array) -> Dictionary:
	var clean: Array[int] = []
	var states: Array = []
	for raw in indices:
		var index := int(raw)
		if index < 0 or index >= _board.sprites.size() or clean.has(index):
			continue
		clean.append(index)
		states.append(_encode_sprite(_board.sprites[index] as Storyboard.Sprite))
	return {"type": "patch", "indices": clean, "states": states, "after": null}


func _capture_patch_states(indices: Array) -> Array:
	var states: Array = []
	for raw in indices:
		var index := int(raw)
		if index >= 0 and index < _board.sprites.size():
			states.append(_encode_sprite(_board.sprites[index] as Storyboard.Sprite))
		else:
			states.append({})
	return states


func _restore_patch(entry: Dictionary) -> void:
	var indices: Array = entry.get("indices", [])
	var states: Array = entry.get("states", [])
	for k in indices.size():
		var index := int(indices[k])
		if index < 0 or index >= _board.sprites.size():
			continue
		_decode_into_sprite(_board.sprites[index] as Storyboard.Sprite, states[k] as Dictionary)
	if _board != null:
		_board.invalidate()


func _capture_structure() -> Dictionary:
	var refs: Array[String] = []
	refs.assign(_board.referenced_files)
	var orders := PackedInt32Array()
	orders.resize(_board.sprites.size())
	for i in _board.sprites.size():
		orders[i] = (_board.sprites[i] as Storyboard.Sprite).order
	return {"sprites": _board.sprites.duplicate(), "orders": orders, "referenced_files": refs}


func _restore_structure(state: Dictionary) -> void:
	_board.sprites = (state.get("sprites", []) as Array).duplicate()
	var orders: PackedInt32Array = state.get("orders", PackedInt32Array())
	for i in mini(_board.sprites.size(), orders.size()):
		(_board.sprites[i] as Storyboard.Sprite).order = orders[i]
	_board.referenced_files.clear()
	_board.referenced_files.assign(state.get("referenced_files", []))
	if _board != null:
		_board.invalidate()


func _push_patch_undo(indices: Array) -> Dictionary:
	if _board == null:
		return {}
	_set_dirty(true)
	var entry := _capture_patch(indices)
	_undo.append(entry)
	if _undo.size() > 50:
		_undo.pop_front()
	_redo.clear()
	return entry


func _push_structure_undo() -> Dictionary:
	if _board == null:
		return {}
	_set_dirty(true)
	var entry := {"type": "structure", "before": _capture_structure(), "after": null}
	_undo.append(entry)
	if _undo.size() > 50:
		_undo.pop_front()
	_redo.clear()
	return entry


func _apply_undo_entry(entry: Dictionary) -> void:
	if String(entry.get("type", "")) == "structure":
		if entry.get("after") == null:
			entry["after"] = _capture_structure()
		_restore_structure(entry["before"] as Dictionary)
	else:
		if entry.get("after") == null:
			entry["after"] = _capture_patch_states(entry.get("indices", []))
		_restore_patch(entry)


func _apply_redo_entry(entry: Dictionary) -> void:
	if String(entry.get("type", "")) == "structure":
		if entry.get("after") != null:
			_restore_structure(entry["after"] as Dictionary)
	else:
		if entry.get("after") != null:
			var entry_after: Dictionary = {"indices": entry.get("indices", []), "states": entry["after"]}
			_restore_patch(entry_after)


func _on_undo() -> void:
	if _undo.is_empty():
		_status.text = "没有可撤销的操作"
		return
	var entry: Dictionary = _undo.pop_back()
	_apply_undo_entry(entry)
	_redo.append(entry)
	_refresh_objects()
	_set_dirty(true)
	edited.emit()
	_status.text = "已撤销"


func _on_redo() -> void:
	if _redo.is_empty():
		_status.text = "没有可重做的操作"
		return
	var entry: Dictionary = _redo.pop_back()
	_apply_redo_entry(entry)
	_undo.append(entry)
	_refresh_objects()
	_set_dirty(true)
	edited.emit()
	_status.text = "已重做"


func _ensure_add_dialog() -> FileDialog:
	if _add_dialog == null:
		_add_dialog = FileDialog.new()
		_add_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_add_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_add_dialog.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; 故事板图片"])
		_add_dialog.title = "添加故事板图片"
		_add_dialog.file_selected.connect(_add_image_file)
		add_child(_add_dialog)
	return _add_dialog


func _on_add_sprite() -> void:
	if _board == null:
		return
	# 先复制进故事板目录再建对象：直接写一个不存在的路径，画布上什么都看不到。
	var dir := _canvas_dir()
	var dialog := _ensure_add_dialog()
	dialog.current_dir = ProjectSettings.globalize_path(dir) if not dir.is_empty() else OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	dialog.popup_centered(Vector2i(820, 560))


func _on_duplicate_sprite() -> void:
	if _selected < 0 or _selected >= _board.sprites.size():
		_status.text = "先选一个对象"
		return
	_push_structure_undo()
	var source := _board.sprites[_selected] as Storyboard.Sprite
	var copy := _board.add_sprite(source.path, source.layer, source.origin, source.pos)
	copy.animation = source.animation
	copy.frames = source.frames
	copy.frame_delay = source.frame_delay
	copy.loop_type = source.loop_type
	copy.blocks.clear()
	copy.loops.clear()
	for block in source.blocks:
		copy.blocks.append(_clone_block(block))
	for block in copy.blocks:
		match String((block as Dictionary).get("kind", "")):
			"cmd":
				copy.commands.append((block as Dictionary)["command"])
			"loop":
				copy.loops.append((block as Dictionary)["loop"])
	Storyboard._expand_loops(copy)
	copy.build()
	_board.invalidate()
	_selected = _board.sprites.size() - 1
	_refresh_objects()
	_select_sprite(_selected)
	_set_dirty(true)
	edited.emit()


static func _clone_command(source: Storyboard.Command) -> Storyboard.Command:
	var copy := Storyboard.Command.new()
	copy.kind_name = source.kind_name
	copy.start = source.start
	copy.end = source.end
	copy.easing = source.easing
	copy.from = source.from.duplicate()
	copy.to = source.to.duplicate()
	copy.in_block = source.in_block
	return copy


static func _clone_block(block: Dictionary) -> Dictionary:
	match String(block.get("kind", "")):
		"cmd":
			return {"kind": "cmd", "command": _clone_command(block["command"] as Storyboard.Command)}
		"loop":
			var source_loop: Dictionary = block["loop"]
			var loop := {"start": float(source_loop.get("start", 0.0)),
				"count": int(source_loop.get("count", 0)), "commands": []}
			for command in source_loop["commands"]:
				(loop["commands"] as Array).append(_clone_command(command as Storyboard.Command))
			return {"kind": "loop", "loop": loop}
		"trigger":
			var source_trigger: Dictionary = block["trigger"]
			var trigger := {"header": String(source_trigger.get("header", "")), "commands": []}
			for command in source_trigger["commands"]:
				(trigger["commands"] as Array).append(_clone_command(command as Storyboard.Command))
			return {"kind": "trigger", "trigger": trigger}
		"raw":
			return {"kind": "raw", "text": String(block.get("text", ""))}
	return block.duplicate(true)


func _on_remove_sprite() -> void:
	if _selected < 0 or _selected >= _board.sprites.size():
		_status.text = "先选一个对象"
		return
	_push_structure_undo()
	_board.sprites.remove_at(_selected)
	for i in _board.sprites.size():
		(_board.sprites[i] as Storyboard.Sprite).order = i
	_board.invalidate()
	_selected = -1
	_refresh_objects()
	_canvas.queue_redraw()
	_set_dirty(true)
	edited.emit()
	_status.text = "已删除对象"


func _on_apply_props() -> void:
	if _selected < 0 or _selected >= _board.sprites.size():
		_status.text = "先选一个对象"
		return
	_push_patch_undo([_selected])
	var sprite := _board.sprites[_selected] as Storyboard.Sprite
	sprite.path = _path_edit.text.strip_edges()
	sprite.layer = LAYERS[clampi(_layer_option.selected, 0, LAYERS.size() - 1)]
	sprite.origin = clampi(_origin_option.selected, 0, ORIGINS.size() - 1)
	sprite.pos = Vector2(_pos_x.value, _pos_y.value)
	sprite.build()
	_board.invalidate()
	_refresh_objects()
	_timeline.queue_redraw()
	_canvas.queue_redraw()
	_set_dirty(true)
	edited.emit()
	_update_readout()
	_status.text = "属性已更新"


func _current_kind() -> String:
	return String(COMMANDS[clampi(_kind_option.selected, 0, COMMANDS.size() - 1)][1])


## 按命令类型显示/隐藏参数框：C 要 6 个分量，M/V 要 2+2，开关型不要数值。
func _update_value_fields(kind: String) -> void:
	var two := kind in ["move", "vector"]
	var three := kind == "colour"
	var none := kind in ["additive", "flip_h", "flip_v"]
	_from_b.visible = two or three
	_to_b.visible = two or three
	_from_c.visible = three
	_to_c.visible = three
	_from_a.visible = not none
	_to_a.visible = not none


func _draw_easing_curve() -> void:
	if _easing_curve == null:
		return
	var box := _easing_curve.size
	_easing_curve.draw_rect(Rect2(Vector2.ZERO, box), Color(0, 0, 0, 0.35))
	var id := clampi(_easing_option.selected, 0, 35) if _easing_option != null else 0
	var points := PackedVector2Array()
	for i in 33:
		var t := float(i) / 32.0
		points.append(Vector2(t * box.x, box.y - clampf(Storyboard.Easing.apply(id, t), 0.0, 1.0) * box.y))
	_easing_curve.draw_polyline(points, Color(0.45, 0.95, 0.85), 1.5)


## 点命令行：把所有字段回填，按钮变成「更新命令」。
func _on_command_selected(display_index: int) -> void:
	if _selected < 0 or _selected >= _board.sprites.size():
		return
	if display_index < 0 or display_index >= _cmd_map.size():
		return
	var sprite := _board.sprites[_selected] as Storyboard.Sprite
	var real := _cmd_map[display_index]
	var command := sprite.commands[real] as Storyboard.Command
	_cmd_editing = real
	_kind_option.selected = 0
	for i in COMMANDS.size():
		if String(COMMANDS[i][1]) == command.kind_name:
			_kind_option.selected = i
			break
	_easing_option.selected = clampi(command.easing, 0, 35)
	_start_spin.value = command.start
	_end_spin.value = command.end
	var kind := command.kind_name
	var from := command.from
	var to := command.to
	_from_a.value = 0.0
	_from_b.value = 0.0
	_from_c.value = 0.0
	_to_a.value = 0.0
	_to_b.value = 0.0
	_to_c.value = 0.0
	match kind:
		"move", "vector":
			if from.size() >= 2:
				_from_a.value = float(from[0])
				_from_b.value = float(from[1])
			if to.size() >= 2:
				_to_a.value = float(to[0])
				_to_b.value = float(to[1])
		"colour":
			if from.size() >= 3:
				_from_a.value = float(from[0]) * 255.0
				_from_b.value = float(from[1]) * 255.0
				_from_c.value = float(from[2]) * 255.0
			if to.size() >= 3:
				_to_a.value = float(to[0]) * 255.0
				_to_b.value = float(to[1]) * 255.0
				_to_c.value = float(to[2]) * 255.0
		"additive", "flip_h", "flip_v":
			pass
		_:
			if from.size() >= 1:
				_from_a.value = float(from[0])
			if to.size() >= 1:
				_to_a.value = float(to[0])
	_update_value_fields(kind)
	_apply_button.text = "更新命令"
	if _cancel_edit_button != null:
		_cancel_edit_button.visible = true
	_easing_curve.queue_redraw()
	_status.text = "正在编辑：%s（改完点「更新命令」，或点「取消编辑 / 新建」）" % kind


func _on_apply_command() -> void:
	if _selected < 0 or _selected >= _board.sprites.size():
		_status.text = "先选一个对象"
		return
	var sprite := _board.sprites[_selected] as Storyboard.Sprite
	var kind := _current_kind()
	var start := _start_spin.value
	var end := maxf(start, _end_spin.value)
	if _cmd_editing < 0:
		# 新命令按吸附落点；改旧命令时尊重用户手填的 ms。
		start = _timeline.snap_ms(start)
		end = maxf(start, _timeline.snap_ms(end))
	var easing := clampi(_easing_option.selected, 0, 35)
	var from_values: Array = [0.0]
	var to_values: Array = [0.0]
	match kind:
		"move", "vector":
			from_values = [_from_a.value, _from_b.value]
			to_values = [_to_a.value, _to_b.value]
		"colour":
			from_values = [clampf(_from_a.value / 255.0, 0.0, 1.0), clampf(_from_b.value / 255.0, 0.0, 1.0), clampf(_from_c.value / 255.0, 0.0, 1.0)]
			to_values = [clampf(_to_a.value / 255.0, 0.0, 1.0), clampf(_to_b.value / 255.0, 0.0, 1.0), clampf(_to_c.value / 255.0, 0.0, 1.0)]
		"additive", "flip_h", "flip_v":
			from_values = [1.0]
			to_values = [1.0]
		_:
			from_values = [_from_a.value]
			to_values = [_to_a.value]
	_push_patch_undo([_selected])
	if _cmd_editing >= 0 and _cmd_editing < sprite.commands.size():
		var command := sprite.commands[_cmd_editing] as Storyboard.Command
		command.kind_name = kind
		command.easing = easing
		command.start = start
		command.end = end
		command.from = from_values
		command.to = to_values
		sprite.build()
		_board.invalidate()
		_status.text = "已更新 %s" % kind
	else:
		_board.add_command(sprite, kind, easing, start, end, from_values, to_values)
		_board.invalidate()
		_status.text = "已添加 %s" % kind
	_refresh_commands()
	_timeline.queue_redraw()
	_canvas.queue_redraw()
	_set_dirty(true)
	edited.emit()

func _on_remove_command() -> void:
	var picked := _commands.get_selected_items()
	if picked.is_empty() or _selected < 0 or _selected >= _board.sprites.size():
		return
	if picked[0] >= _cmd_map.size():
		return
	_push_patch_undo([_selected])
	var sprite := _board.sprites[_selected] as Storyboard.Sprite
	Storyboard.remove_command(sprite, sprite.commands[_cmd_map[picked[0]]] as Storyboard.Command)
	sprite.build()
	_board.invalidate()
	_refresh_commands()
	if _timeline != null:
		_timeline.queue_redraw()
	_canvas.queue_redraw()
	_set_dirty(true)
	edited.emit()


## 同图层内调整绘制顺序：+1 = 往前（更晚画 = 盖住别人）。
func _move_order(direction: int) -> void:
	if _selected < 0 or _selected >= _board.sprites.size():
		_status.text = "先选一个对象"
		return
	var sprite := _board.sprites[_selected] as Storyboard.Sprite
	var target := -1
	if direction > 0:
		for i in range(_selected + 1, _board.sprites.size()):
			if (_board.sprites[i] as Storyboard.Sprite).layer == sprite.layer:
				target = i
				break
	else:
		for i in range(_selected - 1, -1, -1):
			if (_board.sprites[i] as Storyboard.Sprite).layer == sprite.layer:
				target = i
				break
	if target < 0:
		_status.text = "同图层里已经到头了"
		return
	_push_structure_undo()
	_board.sprites.remove_at(_selected)
	_board.sprites.insert(target, sprite)
	for i in _board.sprites.size():
		(_board.sprites[i] as Storyboard.Sprite).order = i
	_board.invalidate()
	_selected = target
	_refresh_objects()
	_select_sprite(target)
	_set_dirty(true)
	_status.text = "已%s一层" % ("上移" if direction > 0 else "下移")
	edited.emit()

static func transport_action(ms: float, total_ms: float, loop: bool) -> int:
	if ms < total_ms:
		return TRANSPORT_KEEP
	return TRANSPORT_RESTART if loop else TRANSPORT_STOP


func _toggle_play() -> void:
	if _main_is_playing():
		pause_requested.emit()
		return
	if _chart == null:
		return
	# 状态由主界面回传，按钮文字在 _process 里改；这里只负责发请求。
	play_requested.emit(float(_timeline.playhead_ms), _silent)


func _stop_playback() -> void:
	if _main_is_playing():
		pause_requested.emit()
	_playing = false
	if _play_button != null:
		_play_button.text = "▶ 播放"


## 播放中：播放头跟着主界面的谱面时间走，时间轴和画布一起动。
## _init 里节点还没入树，/root/App 还没法解析；第一次用到时再取。
func _app_node() -> Node:
	if _app == null or not is_instance_valid(_app):
		_app = get_node_or_null("/root/App")
	return _app


func _process(_delta: float) -> void:
	if not visible:
		return
	_process_object_chunk()
	_pump_thumbnails()
	if _chart == null or _app_node() == null:
		return
	var playing := _main_is_playing()
	if _play_button != null:
		_play_button.text = "❚❚ 暂停" if playing else "▶ 播放"
	if not playing:
		_playing = false
		if _fps_label != null:
			_fps_label.text = "%d FPS" % int(Engine.get_frames_per_second())
		return
	_playing = true
	# osb 时间和 chart 时间差一个 offset；主界面播放时 playhead_beat 是 chart 拍。
	var osb_ms := _chart.beat_to_ms(float(_app_node().playhead_beat)) - _chart.offset_ms
	var total := _chart.beat_to_ms(_chart.content_end_beat()) - _chart.offset_ms
	if _timeline != null and _timeline.span_ms > total:
		total = _timeline.span_ms
	match transport_action(osb_ms, total, _loop):
		TRANSPORT_RESTART:
			_seek_to(0.0)
			play_requested.emit(0.0, _silent)
		TRANSPORT_STOP:
			_timeline.set_playhead(total)
			_canvas.set_playhead(total)
			pause_requested.emit()
			_playing = false
		_:
			_timeline.set_playhead(osb_ms)
			_canvas.set_playhead(osb_ms)
			# 读数里要 sample 一次整张故事板，别每帧都做。
			var now := Time.get_ticks_msec()
			if now - _last_readout_msec >= 100:
				_last_readout_msec = now
				_update_readout(osb_ms)
	if _time_label != null:
		_time_label.text = "%s / %s" % [_fmt_time_ms(osb_ms), _fmt_time_ms(total)]
	if _fps_label != null:
		_fps_label.text = "%d FPS" % int(Engine.get_frames_per_second())


## 导入目录只读：第一次保存/加图时把素材复制到我们自己的编辑目录，不动原谱。
## 返回当前可写目录。
func _ensure_edit_dir() -> String:
	if not _dir.is_empty() and not _dir.begins_with("user://imports/"):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
		return _dir
	var key := "untitled"
	if _chart != null:
		key = (String(_chart.metadata.get("title", "")) + "|" + String(_chart.metadata.get("version", ""))).md5_text().substr(0, 10)
	var target := "user://storyboards/edit_%s" % key
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(target))
	if not _dir.is_empty():
		_copy_dir_flat(_dir, target, 0)
	_dir = target
	_thumb_cache.clear()
	if _canvas != null:
		_canvas.set_board(_board, _canvas_dir())
	return _dir


## 把源目录的素材拍平复制到编辑目录（子目录也一起收）。
## 以前只拷贝根目录：素材放在 sb/ 下的故事板，编辑后一张图都加载不到。
func _copy_dir_flat(source: String, target: String, depth: int) -> void:
	if depth > 4:
		return
	var dir := DirAccess.open(source)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if not entry.begins_with("."):
			var full := source.path_join(entry)
			if dir.current_is_dir():
				_copy_dir_flat(full, target, depth + 1)
			elif entry != "storyboard.osb":
				var destination := target.path_join(entry)
				if not FileAccess.file_exists(destination):
					var out := FileAccess.open(destination, FileAccess.WRITE)
					if out != null:
						out.store_buffer(FileAccess.get_file_as_bytes(full))
						out.close()
		entry = dir.get_next()
	dir.list_dir_end()


func _on_save() -> void:
	if _board == null:
		_status.text = "还没有对象"
		return
	_ensure_edit_dir()
	var path := _dir + "/storyboard.osb"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_status.text = "写不了 %s" % path
		return
	file.store_string(_board.to_osb_text())
	file.close()
	_set_dirty(false)
	saved.emit(path)
	_refresh_library()
	_status.text = "已保存：%d 个对象 → %s" % [_board.sprites.size(), path]


func _ensure_export_dialog() -> FileDialog:
	if _export_dialog == null:
		_export_dialog = FileDialog.new()
		_export_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
		_export_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_export_dialog.filters = PackedStringArray(["*.osb ; osu! storyboard"])
		_export_dialog.file_selected.connect(_export_to)
		add_child(_export_dialog)
	return _export_dialog


func _on_export() -> void:
	var dialog := _ensure_export_dialog()
	dialog.current_file = "storyboard.osb"
	dialog.popup_centered(Vector2i(800, 600))


func _export_to(path: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_status.text = "写不了 %s" % path
		return
	file.store_string(_board.to_osb_text())
	file.close()
	_status.text = "已导出 %s" % path
