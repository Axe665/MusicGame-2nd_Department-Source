class_name StoryboardCanvas
extends Control

## 故事板画布：按当前播放头把 .osb 画出来，点选 / Ctrl 多选 / 框选 / 拖动。
## 坐标映射和 Preview3D 一致（场心恒为 320,240；宽屏只是左右多露）。
##
## 和游戏预览的差别：编辑器要看到安全框外的东西（超宽背景、被 M 命令推到画外的
## 元素），框外盖一层暗色蒙版；框外不可点，避免误拖。

## 选择变化（可能是多个）。空数组 = 取消选择。
signal selection_changed(indices: Array)
## 拖动中：bases 是按下时每个对象的位置（故事板单位），delta 是相对按下点的位移。
signal dragged(indices: Array, bases: Array, delta: Vector2)
signal released()

var board: Storyboard = null
var chart: Chart = null
var dir := ""
var playhead_ms := 0.0
## 主选中项（属性面板用）；selected_items 是全部选中。
var selected := -1
var selected_items: Array[int] = []
## 图层显隐/锁定（只在画布上过滤，不影响数据）。
var hidden_layers: Dictionary = {}
var locked_layers: Dictionary = {}
## 画布缩放/平移（1 = 适配；滚轮缩放，中键拖动）。
var zoom := 1.0
var pan := Vector2.ZERO
var show_grid := true
## field = 严格按实际游玩裁剪矩形；content = 连超宽背景一起适配。
var fit_mode := "field"
## 「适配内容」时算一次的包围盒（播放中不重算，免得画面每帧缩放跳动）。
var _bounds_cache := Rect2()
var _bounds_valid := false

var _index_of: Dictionary = {}
var _items: Array[Dictionary] = []
var _normal_items: Dictionary = {}
var _additive_items: Dictionary = {}
var _texture_generation: int = -1
var _texture_keepalive_ms: int = -500
var _native_board: Storyboard = null
var _native_structure_version := -1
var _native_use_native := false
var _native_ready := false
var _native_paths := PackedStringArray()
var _native_textures: Array = []
var _native_sizes := PackedVector2Array()
var _native_boost := PackedFloat64Array()
var _native_tex_generation := -1
var _native_layer_indices: Dictionary = {}
var _fit_pending: Dictionary = {}
var _fit_texture_sizes: Dictionary[String, Vector2] = {}
var _fit_ms: float = 0.0
var _wide_cache := -1
var _drag_indices: Array[int] = []
var _drag_bases: Array[Vector2] = []
var _drag_origin := Vector2.ZERO
var _dragging := false
var _marquee := Rect2()
var _marquee_active := false
var _marquee_from := Vector2.ZERO
var _marquee_additive := false
## 按下但还没决定是「点选 / 拖动 / 框选」：移动超过阈值才升级。
var _pending := false
var _press_point := Vector2.ZERO
var _pressed_hit := -1
var _pressed_additive := false
## 加色层：同一 CanvasItem 不能混两种混合模式，所以 P,A 单独一个 ADD 子节点。
var _add_layer: Control = null
## 蒙版层：框外压暗；在加色层上面，保证框外的加色元素也一起暗掉。
var _mask_layer: Control = null
## 选择框/框选层：在蒙版上面。
var _ui_layer: Control = null
var _panning := false
var _pan_from := Vector2.ZERO
var _pan_origin := Vector2.ZERO
## 鼠标所在的设计坐标（读数用；-1 = 不在画布上）。
var mouse_design := Vector2(-1, -1)
## 悬停变化（编辑器更新读数用）。
var _on_hover_changed: Callable = Callable()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	custom_minimum_size = Vector2(480, 300)
	tooltip_text = "点选 / Ctrl 点加选 / 空白处拖框选；拖动写进当前时刻的移动关键帧；滚轮缩放，中键平移"


func _ready() -> void:
	var layer := AdditiveLayer.new()
	layer.canvas = self
	add_child(layer)
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_add_layer = layer

	_mask_layer = MaskLayer.new()
	_mask_layer.canvas = self
	_mask_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_mask_layer)
	_mask_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_ui_layer = UiLayer.new()
	_ui_layer.canvas = self
	_ui_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_ui_layer)
	_ui_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _wide() -> bool:
	if _wide_cache >= 0:
		return _wide_cache == 1
	# 和 Preview3D 用同一套判定：谱面 metadata 优先，再按内容猜。
	# 只查 metadata 或只查 pos 都会让编辑器和试玩各画一个场。
	var wide := false
	if chart != null and bool(chart.metadata.get("widescreen", false)):
		wide = true
	elif board != null:
		wide = Preview3D._detect_wide(board)
	_wide_cache = 1 if wide else 0
	return wide


func field_width() -> float:
	return Storyboard.field_rect(_wide()).size.x


## 设计坐标里的安全框（宽屏 -107..747，4:3 0..640）。
func field_bounds() -> Rect2:
	return Storyboard.field_rect(_wide())


func set_chart(value: Chart) -> void:
	chart = value
	_wide_cache = -1
	queue_redraw()


## 试玩判定环在设计坐标里的半径：和 Preview3D 的相机取景同一套公式。
func ring_radius_design() -> float:
	var max_radius := 0.0
	if chart != null:
		var used := {chart.default_shape_id: true}
		for key in chart.sorted_shape_keys():
			used[String(key.get("shape_id", ""))] = true
		for shape_id in used:
			var shape: BoundaryShape = chart.get_shape(String(shape_id))
			if shape == null:
				continue
			for data in shape.sample_points(32):
				max_radius = maxf(max_radius, (data.point as Vector2).length())
	max_radius = maxf(520.0, max_radius * Preview3D.PLAY_RING_SCALE)
	return Preview3D.PLAY_RING_TARGET / (max_radius * 1.06) * 240.0


## 设计坐标 → 画布坐标的缩放/偏移。fit_mode = content 时把安全框和当前可见
## 对象的包围盒一起装进画布，超宽背景才看得到。
func _layout() -> Dictionary:
	var bounds := field_bounds()
	if fit_mode == "content" and _bounds_valid:
		bounds = _bounds_cache
	var scale := minf(size.x / maxf(1.0, bounds.size.x),
		size.y / maxf(1.0, bounds.size.y)) * zoom
	# field 模式固定设计 320,240 居中；content 模式才按内容包围盒居中。
	var center := Vector2(320.0, 240.0) if fit_mode == "field" else bounds.get_center()
	var offset := size * 0.5 - center * scale + pan
	return {"scale": scale, "offset": offset, "bounds": bounds}


## 安全框 + 当前播放头可见对象的包围盒；限制在安全框 3 倍以内，
## 免得某个被 M 命令丢到 10000 的 sprite 把整张画布缩成一点。
func _compute_content_bounds(field_bounds_in: Rect2, ms: float) -> Rect2:
	var bounds := field_bounds_in
	if board == null or dir.is_empty():
		return bounds
	var limit := Rect2(field_bounds_in.position - field_bounds_in.size, field_bounds_in.size * 3.0)
	for item in board.sample(ms):
		if float(item.get("alpha", 0.0)) <= 0.004:
			continue
		var sprite = item.get("sprite")
		if sprite == null:
			continue
		var full: String = Preview3D.storyboard_asset_path(dir, String(item["path"]))
		if not _fit_texture_sizes.has(full):
			if not Preview3D._tex_cache.has(full):
				Preview3D.request_storyboard_texture(full)
				_fit_pending[full] = true
				continue
			_remember_fit_texture_size(full)
		var size_design: Vector2 = _fit_texture_sizes[full]
		if size_design == Vector2.ZERO:
			continue
		var anchor := Preview3D._storyboard_anchor(int(item["origin"]), size_design)
		var sprite_scale: Vector2 = item["scale"]
		var pos: Vector2 = item["pos"]
		var corners := [
			Vector2(-anchor.x, -anchor.y) * sprite_scale,
			Vector2(size_design.x - anchor.x, -anchor.y) * sprite_scale,
			Vector2(size_design.x - anchor.x, size_design.y - anchor.y) * sprite_scale,
			Vector2(-anchor.x, size_design.y - anchor.y) * sprite_scale,
		]
		var rot := deg_to_rad(float(item["rotation"]))
		var box := Rect2(pos, Vector2.ZERO)
		for corner in corners:
			box = box.expand(pos + (corner as Vector2).rotated(rot))
		box = box.intersection(limit)
		if box.has_area():
			bounds = bounds.merge(box)
	return bounds


## 安全框在画布上的矩形（框外压暗、命中判定都按它）。
func field_rect() -> Rect2:
	var layout := _layout()
	var bounds := field_bounds()
	var scale: float = layout["scale"]
	return Rect2((layout["offset"] as Vector2) + bounds.position * scale, bounds.size * scale)


## 滚轮缩放：光标下的设计点保持不动。
func _zoom_at(point: Vector2, factor: float) -> void:
	var old := _layout()
	var design: Vector2 = (point - (old["offset"] as Vector2)) / maxf(0.0001, float(old["scale"]))
	zoom = clampf(zoom * factor, 0.2, 8.0)
	var changed := _layout()
	var landed: Vector2 = (changed["offset"] as Vector2) + design * float(changed["scale"])
	pan += point - landed
	queue_redraw()


func fit_field() -> void:
	fit_mode = "field"
	_bounds_valid = false
	_fit_pending.clear()
	_fit_texture_sizes.clear()
	zoom = 1.0
	pan = Vector2.ZERO
	queue_redraw()


func fit_content() -> void:
	fit_mode = "content"
	_fit_pending.clear()
	_fit_texture_sizes.clear()
	_fit_ms = playhead_ms
	_bounds_cache = _compute_content_bounds(field_bounds(), _fit_ms)
	if _fit_pending.is_empty():
		_fit_texture_sizes.clear()
	_bounds_valid = true
	zoom = 1.0
	pan = Vector2.ZERO
	queue_redraw()


func set_board(value: Storyboard, path: String) -> void:
	board = value
	dir = path
	_index_of.clear()
	_wide_cache = -1
	_items = []
	_reset_native()
	_fit_pending.clear()
	_fit_texture_sizes.clear()
	_bounds_valid = false
	if board != null:
		for i in board.sprites.size():
			_index_of[board.sprites[i]] = i
	queue_redraw()


func set_playhead(ms: float) -> void:
	if playhead_ms == ms:
		return
	playhead_ms = ms
	_items = []
	queue_redraw()


func set_selected(index: int) -> void:
	selected = index
	selected_items.clear()
	if index >= 0:
		selected_items.append(index)
	queue_redraw()


func ensure_selected(index: int) -> void:
	selected = index
	if index >= 0 and not selected_items.has(index):
		selected_items.clear()
		selected_items.append(index)
	queue_redraw()


func set_layer_visible(layer: String, visible: bool) -> void:
	if visible:
		hidden_layers.erase(layer)
	else:
		hidden_layers[layer] = true
	queue_redraw()


func set_layer_locked(layer: String, locked: bool) -> void:
	if locked:
		locked_layers[layer] = true
	else:
		locked_layers.erase(layer)
	queue_redraw()


func _texture(full: String) -> Texture2D:
	return Preview3D.storyboard_texture(full)


func _reset_native() -> void:
	_native_board = null
	_native_structure_version = -1
	_native_use_native = false
	_native_ready = false
	_native_paths = PackedStringArray()
	_native_textures.clear()
	_native_sizes = PackedVector2Array()
	_native_boost = PackedFloat64Array()
	_native_tex_generation = -1
	_native_layer_indices.clear()


## 原生直绘就绪：只有结构变化/首次打开才重建素材与图层索引；
## 拖拽命令走 invalidate_sprite() 不会递增 structure_version。
func _ensure_native_layout() -> bool:
	if board == null or dir.is_empty() or not board.use_native:
		if _native_use_native or _native_board != board:
			_reset_native()
			_native_board = board
			_native_structure_version = board.structure_version if board != null else -1
		return false
	if _native_board == board and _native_structure_version == board.structure_version \
			and _native_use_native:
		return _native_ready
	_reset_native()
	_native_board = board
	_native_structure_version = board.structure_version
	_native_use_native = true
	if not board.has_native_draw() or not board.has_native_pick():
		return false
	var refs := board.texture_paths()
	_native_paths.resize(refs.size())
	for i in refs.size():
		_native_paths[i] = Preview3D.storyboard_asset_path(dir, refs[i])
	var buckets: Dictionary = {}
	for i in board.sprites.size():
		var layer_name: String = (board.sprites[i] as Storyboard.Sprite).layer
		if not buckets.has(layer_name):
			buckets[layer_name] = []
		(buckets[layer_name] as Array).append(i)
	for layer_name in buckets:
		_native_layer_indices[layer_name] = PackedInt32Array(buckets[layer_name])
	_native_ready = true
	return true


func _refresh_native_textures() -> bool:
	if not _native_ready:
		return false
	if _native_tex_generation == Preview3D._tex_generation:
		return true
	_native_tex_generation = Preview3D._tex_generation
	_native_textures.clear()
	_native_sizes.resize(_native_paths.size())
	_native_boost.resize(_native_paths.size())
	for i in _native_paths.size():
		var texture: Texture2D = Preview3D.storyboard_texture(_native_paths[i], false)
		_native_textures.append(texture)
		_native_sizes[i] = texture.get_size() if texture != null else Vector2.ZERO
		_native_boost[i] = float(Preview3D._tex_boost.get(_native_paths[i], 1.0))
	if not board.set_textures(_native_textures, _native_sizes, _native_boost, _native_tex_generation):
		_native_tex_generation = -1
		return false
	return true


func _native_draw_ready() -> bool:
	return _ensure_native_layout() and _refresh_native_textures()


func _hidden_layer_mask(include_locked: bool = false) -> int:
	var mask := 0
	for i in Storyboard.LAYERS.size():
		var layer: String = Storyboard.LAYERS[i]
		if hidden_layers.has(layer) or (include_locked and locked_layers.has(layer)):
			mask |= 1 << i
	return mask


func _native_selected_geometry(index: int, layout: Dictionary) -> Dictionary:
	if board == null or index < 0 or index >= board.sprites.size():
		return {}
	var state := board.sample_sprite(index, playhead_ms)
	if state.is_empty():
		return {}
	var sprite := board.sprites[index] as Storyboard.Sprite
	var full := Preview3D.storyboard_asset_path(dir, sprite.path)
	var texture := _texture(full)
	if texture == null:
		return {}
	var sprite_size := Vector2(texture.get_width(), texture.get_height())
	var scale: float = layout["scale"]
	var offset: Vector2 = layout["offset"]
	return {
		"pos": offset + (state["pos"] as Vector2) * scale,
		"scale": (state["scale"] as Vector2) * scale * float(Preview3D._tex_boost.get(full, 1.0)),
		"rotation": deg_to_rad(float(state["rotation"])),
		"size": sprite_size,
		"anchor": Preview3D._storyboard_anchor(sprite.origin, sprite_size),
	}


func _remember_fit_texture_size(full: String) -> void:
	var texture: Texture2D = _texture(full)
	# 保存设计尺寸，让贴图在其他异步加载完成前也可以被缓存淘汰。
	var boost := float(Preview3D._tex_boost.get(full, 1.0))
	_fit_texture_sizes[full] = texture.get_size() * boost if texture != null else Vector2.ZERO


func _process(_delta: float) -> void:
	if not is_visible_in_tree() or board == null or dir.is_empty():
		return
	var now: int = Time.get_ticks_msec()
	if now - _texture_keepalive_ms >= 500:
		_texture_keepalive_ms = now
		if _ensure_native_layout() and board.has_native_pick():
			var slots := board.visible_texture_indices(playhead_ms, hidden_layers)
			for slot in slots:
				if slot >= 0 and slot < _native_paths.size():
					Preview3D.keep_storyboard_texture(_native_paths[slot], now)
		else:
			for item in _items:
				if not hidden_layers.has(String(item["layer"])):
					Preview3D.keep_storyboard_texture(Preview3D.storyboard_asset_path(dir, String(item["path"])), now)
	Preview3D.pump_storyboard_textures()
	if _texture_generation != Preview3D._tex_generation:
		_texture_generation = Preview3D._tex_generation
		queue_redraw()
	if _fit_pending.is_empty():
		return
	for full: String in _fit_pending.keys():
		if Preview3D._tex_cache.has(full):
			_remember_fit_texture_size(full)
			_fit_pending.erase(full)
	if not _fit_pending.is_empty():
		Preview3D.request_storyboard_texture(_fit_pending.keys()[0])
		return
	_bounds_cache = _compute_content_bounds(field_bounds(), _fit_ms)
	_fit_texture_sizes.clear()
	queue_redraw()


## 一个 item 的绘制参数（画、命中、框选共用一套）。
func _item_geometry(item: Dictionary, layout: Dictionary) -> Dictionary:
	var full: String = Preview3D.storyboard_asset_path(dir, String(item["path"]))
	var texture := _texture(full)
	if texture == null:
		return {}
	var sprite_size := Vector2(texture.get_width(), texture.get_height())
	var scale: float = layout["scale"]
	var offset: Vector2 = layout["offset"]
	return {
		"texture": texture,
		"size": sprite_size,
		"anchor": Preview3D._storyboard_anchor(int(item["origin"]), sprite_size),
		"pos": offset + (item["pos"] as Vector2) * scale,
		"scale": item["scale"] * scale * float(Preview3D._tex_boost.get(full, 1.0)),
		"rotation": deg_to_rad(float(item["rotation"])),
		"colour": item["colour"],
		"alpha": float(item["alpha"]),
	}


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.03, 0.04, 0.06))
	_normal_items.clear()
	_additive_items.clear()
	if board == null or dir.is_empty():
		return
	var layout := _layout()
	var scale: float = layout["scale"]
	var offset: Vector2 = layout["offset"]
	# 网格和场框画在故事板下面，和 osu 的 Design 页一样每 32 设计像素一条。
	if show_grid:
		var step := 32.0 * scale
		if step >= 4.0:
			var field := field_bounds()
			var grid_colour := Color(1, 1, 1, 0.05)
			var x0: float = offset.x + field.position.x * scale
			var y0: float = offset.y + field.position.y * scale
			var x1: float = x0 + field.size.x * scale
			var y1: float = y0 + field.size.y * scale
			var x := x0
			while x <= x1 + 0.5:
				draw_line(Vector2(x, y0), Vector2(x, y1), grid_colour, 1.0)
				x += step
			var y := y0
			while y <= y1 + 0.5:
				draw_line(Vector2(x0, y), Vector2(x1, y), grid_colour, 1.0)
				y += step
	if not _native_draw_ready():
		_prepare_fallback_items()
	_draw_items(self, false)
	if _add_layer != null:
		(_add_layer as AdditiveLayer).queue_redraw()
	if _mask_layer != null:
		_mask_layer.queue_redraw()
	if _ui_layer != null:
		_ui_layer.queue_redraw()


## 一遍只画一种混合：加色元素交给 ADD 子节点（和 Preview3D 的分层方式一致）。
func _draw_items(ci: Control, additive_only: bool) -> void:
	var layout := _layout()
	var view := ci.size
	if _native_draw_ready():
		var native_scale: float = layout["scale"]
		var native_offset: Vector2 = layout["offset"]
		var native_ok := true
		for layer in Storyboard.LAYERS:
			if hidden_layers.has(layer):
				continue
			var indices: PackedInt32Array = _native_layer_indices.get(layer, PackedInt32Array())
			if indices.is_empty():
				continue
			var drew := board.draw_layer(ci.get_canvas_item(), indices, playhead_ms,
				native_scale, native_offset, additive_only, view)
			if drew < 0:
				native_ok = false
				break
		if native_ok:
			return
		# 原生层中途失败：重新采样并分组，不能拿上一帧（或空）的缓存回退。
		_prepare_fallback_items()
	var groups: Dictionary = _additive_items if additive_only else _normal_items
	# 先画的在下：Video → Background → Fail → Pass → Foreground → Overlay。
	for layer in Storyboard.LAYERS:
		if hidden_layers.has(layer):
			continue
		for item: Dictionary in groups.get(layer, []):
			var geo := _item_geometry(item, layout)
			if geo.is_empty():
				continue
			var pos: Vector2 = geo["pos"]
			var sprite_size: Vector2 = geo["size"]
			var sprite_scale: Vector2 = geo["scale"]
			var rot: float = geo["rotation"]
			var anchor: Vector2 = geo["anchor"]
			if not Preview3D.storyboard_sprite_intersects(view, pos, sprite_size, anchor, sprite_scale, rot):
				continue
			var colour := Preview3D.storyboard_item_colour(item["colour"], float(item["alpha"]),
				bool(item.get("additive", false)), sprite_size, sprite_scale, view)
			ci.draw_set_transform(pos, rot, sprite_scale)
			ci.draw_texture(geo["texture"], -anchor, colour)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## GDScript 回退路径的可见对象分组；原生绘制正常时不会走到。
func _prepare_fallback_items() -> void:
	_items = board.sample(playhead_ms)
	_normal_items.clear()
	_additive_items.clear()
	for item in _items:
		var layer: String = item["layer"]
		var layers: Dictionary = _additive_items if bool(item.get("additive", false)) else _normal_items
		if not layers.has(layer):
			layers[layer] = []
		(layers[layer] as Array).append(item)


## 框外压暗 + 高亮安全框。
func _draw_mask(ci: Control) -> void:
	var field := field_rect()
	if field.size.x <= 1.0 or field.size.y <= 1.0:
		return
	var shade := Color(0.0, 0.0, 0.0, 0.62)
	ci.draw_rect(Rect2(0.0, 0.0, size.x, maxf(0.0, field.position.y)), shade)
	ci.draw_rect(Rect2(0.0, field.end.y, size.x, maxf(0.0, size.y - field.end.y)), shade)
	ci.draw_rect(Rect2(0.0, field.position.y, maxf(0.0, field.position.x), field.size.y), shade)
	ci.draw_rect(Rect2(field.end.x, field.position.y, maxf(0.0, size.x - field.end.x), field.size.y), shade)
	ci.draw_rect(field, Color(0.32, 0.85, 0.82, 0.55), false, 1.5)
	ci.draw_line(Vector2(field.position.x, field.get_center().y), Vector2(field.end.x, field.get_center().y),
		Color(0.32, 0.85, 0.82, 0.18), 1.0)
	ci.draw_line(Vector2(field.get_center().x, field.position.y), Vector2(field.get_center().x, field.end.y),
		Color(0.32, 0.85, 0.82, 0.18), 1.0)
	# 判定环/舞台的圆形参考：让作者看到实际可玩区域，而不是只有安全框四角。
	var ring_radius := ring_radius_design() * float(_layout()["scale"])
	if ring_radius > 1.0:
		ci.draw_arc(field.get_center(), ring_radius, 0.0, TAU, 96,
			Color(0.37, 0.92, 0.86, 0.38), 1.5, true)


## 选中框 + 框选矩形。
func _draw_ui(ci: Control) -> void:
	var layout := _layout()
	if _ensure_native_layout():
		for index in selected_items:
			var geo := _native_selected_geometry(int(index), layout)
			if geo.is_empty():
				continue
			_draw_selection_box(ci, geo)
	else:
		for item in _items:
			var sprite = item.get("sprite")
			if sprite == null or not selected_items.has(int(_index_of.get(sprite, -1))):
				continue
			var geo := _item_geometry(item, layout)
			if geo.is_empty():
				continue
			_draw_selection_box(ci, geo)
	if _marquee_active and not (_marquee.size.x < 2.0 and _marquee.size.y < 2.0):
		ci.draw_rect(_marquee, Color(0.37, 0.92, 0.86, 0.12))
		ci.draw_rect(_marquee, Color(0.37, 0.92, 0.86, 0.85), false, 1.0)


func _draw_selection_box(ci: Control, geo: Dictionary) -> void:
	var scale: Vector2 = geo["scale"]
	var thin := 2.0 / maxf(0.001, maxf(scale.x, scale.y))
	ci.draw_set_transform(geo["pos"], float(geo["rotation"]), scale)
	ci.draw_rect(Rect2(-(geo["anchor"] as Vector2), geo["size"]),
		Color(1.0, 0.85, 0.2, 0.95), false, thin)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## 点在哪个对象上（逆序 = 最上层优先）；-1 表示空白或框外。
func _hit(point: Vector2) -> int:
	if not field_rect().has_point(point):
		return -1
	if _native_draw_ready():
		var native_layout := _layout()
		var design: Vector2 = (point - (native_layout["offset"] as Vector2)) / maxf(0.0001, float(native_layout["scale"]))
		var native_hit := board.pick(design, playhead_ms, hidden_layers, locked_layers)
		if native_hit != Storyboard.NATIVE_UNAVAILABLE:
			return native_hit
	if _items.is_empty() and board != null:
		_items = board.sample(playhead_ms)
	var layout := _layout()
	# 从最上层往下找；同层里 order 最大的压在最上面，先命中它。
	for layer_index in range(Storyboard.LAYERS.size() - 1, -1, -1):
		var layer: String = Storyboard.LAYERS[layer_index]
		if hidden_layers.has(layer) or locked_layers.has(layer):
			continue
		var best := -1
		var best_order := -1
		for item in _items:
			if String(item["layer"]) != layer:
				continue
			var sprite = item.get("sprite")
			if sprite == null:
				continue
			var geo := _item_geometry(item, layout)
			if geo.is_empty():
				continue
			var local := (point - (geo["pos"] as Vector2)).rotated(-float(geo["rotation"]))
			var sprite_scale: Vector2 = geo["scale"]
			local.x /= maxf(0.001, sprite_scale.x)
			local.y /= maxf(0.001, sprite_scale.y)
			if not Rect2(-(geo["anchor"] as Vector2), geo["size"]).has_point(local):
				continue
			var order := int((sprite as Storyboard.Sprite).order)
			if order >= best_order:
				best_order = order
				best = int(_index_of.get(sprite, -1))
		if best >= 0:
			return best
	return -1


## 旋转后对象的轴对齐包围盒（框选用）。
func _item_bounds(item: Dictionary, layout: Dictionary) -> Rect2:
	var geo := _item_geometry(item, layout)
	if geo.is_empty():
		return Rect2()
	var anchor: Vector2 = geo["anchor"]
	var sprite_size: Vector2 = geo["size"]
	var pos: Vector2 = geo["pos"]
	var sprite_scale: Vector2 = geo["scale"]
	var rot: float = geo["rotation"]
	var corners := [
		Vector2(-anchor.x, -anchor.y), Vector2(sprite_size.x - anchor.x, -anchor.y),
		Vector2(sprite_size.x - anchor.x, sprite_size.y - anchor.y), Vector2(-anchor.x, sprite_size.y - anchor.y),
	]
	var bounds := Rect2(pos, Vector2.ZERO)
	for corner in corners:
		bounds = bounds.expand(pos + (corner as Vector2).rotated(rot) * sprite_scale)
	return bounds


func _commit_marquee() -> void:
	if _marquee.size.length() < 3.0:
		return
	var layout := _layout()
	var hits: Array[int] = []
	if _native_draw_ready():
		var scale: float = layout["scale"]
		var offset: Vector2 = layout["offset"]
		var design_rect := Rect2((_marquee.position - offset) / maxf(0.0001, scale),
			_marquee.size / maxf(0.0001, scale))
		for index in board.pick_rect(design_rect, playhead_ms, hidden_layers, locked_layers):
			if index >= 0 and not hits.has(index):
				hits.append(index)
	else:
		for item in _items:
			if hidden_layers.has(String(item["layer"])) or locked_layers.has(String(item["layer"])):
				continue
			var sprite = item.get("sprite")
			if sprite == null:
				continue
			if _marquee.intersects(_item_bounds(item, layout)):
				var index := int(_index_of.get(sprite, -1))
				if index >= 0 and not hits.has(index):
					hits.append(index)
	if not _marquee_additive:
		selected_items.clear()
	for index in hits:
		if not selected_items.has(index):
			selected_items.append(index)
	selected = selected_items[0] if not selected_items.is_empty() else -1
	selection_changed.emit(selected_items)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom_at(button.position, 1.15)
			accept_event()
			return
		if button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_at(button.position, 1.0 / 1.15)
			accept_event()
			return
		if button.button_index == MOUSE_BUTTON_MIDDLE:
			_panning = button.pressed
			if _panning:
				_pan_from = button.position
				_pan_origin = pan
			accept_event()
			return
	if event is InputEventMouseMotion:
		var hover := _layout()
		mouse_design = ((event as InputEventMouseMotion).position - (hover["offset"] as Vector2)) / maxf(0.0001, float(hover["scale"]))
		if _on_hover_changed.is_valid():
			_on_hover_changed.call()
	if event is InputEventMouseMotion and _panning:
		var motion := event as InputEventMouseMotion
		pan = _pan_origin + (motion.position - _pan_from)
		queue_redraw()
		accept_event()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_pending = true
			_press_point = event.position as Vector2
			_pressed_hit = _hit(_press_point)
			_pressed_additive = bool(event.ctrl_pressed) or bool(event.shift_pressed)
			# 按下就选中：否则拖动未选中的对象会去拖上一次选中的东西。
			if _pressed_hit >= 0 and not _pressed_additive:
				_toggle_or_select(_pressed_hit, false)
			accept_event()
			return
		if _pending:
			_pending = false
			if _pressed_hit >= 0:
				_toggle_or_select(_pressed_hit, _pressed_additive)
			elif not _pressed_additive:
				selected_items.clear()
				selected = -1
				selection_changed.emit(selected_items)
			queue_redraw()
			accept_event()
			return
		if _marquee_active:
			_marquee_active = false
			_commit_marquee()
			queue_redraw()
			accept_event()
			return
		if _dragging:
			_dragging = false
			_drag_indices.clear()
			_drag_bases.clear()
			released.emit()
			accept_event()
		return
	if event is InputEventMouseMotion:
		var position := event.position as Vector2
		if _pending:
			if (position - _press_point).length() < 6.0:
				return
			_pending = false
			# Ctrl/Shift 拖动、或在空白处拖动 = 框选；普通拖动对象 = 移动。
			if _pressed_hit < 0 or _pressed_additive:
				_marquee_active = true
				_marquee_additive = _pressed_additive
				_marquee_from = _press_point
				_marquee = Rect2(_press_point, Vector2.ZERO).expand(position)
				queue_redraw()
				accept_event()
				return
			_dragging = true
			_drag_origin = _press_point
			_drag_indices.clear()
			for index in selected_items:
				_drag_indices.append(index)
			_drag_bases.clear()
			for index in _drag_indices:
				_drag_bases.append((board.sprites[index] as Storyboard.Sprite).pos)
			queue_redraw()
			accept_event()
			return
		if _marquee_active:
			_marquee = Rect2(_marquee_from, Vector2.ZERO).expand(position)
			queue_redraw()
			accept_event()
			return
		if _dragging:
			var scale: float = _layout()["scale"]
			var delta: Vector2 = (position - _drag_origin) / maxf(0.0001, scale)
			dragged.emit(_drag_indices, _drag_bases, delta)
			accept_event()


## Esc 取消当前的按下/拖动/框选/平移。返回 true 表示有交互被取消。
func cancel_interaction() -> bool:
	var active := _pending or _dragging or _marquee_active or _panning
	_pending = false
	_dragging = false
	_marquee_active = false
	_panning = false
	_drag_indices.clear()
	_drag_bases.clear()
	_marquee = Rect2()
	queue_redraw()
	return active


func _toggle_or_select(hit: int, additive: bool) -> void:
	if additive:
		if selected_items.has(hit):
			selected_items.erase(hit)
			selected = selected_items[0] if not selected_items.is_empty() else -1
		else:
			selected_items.append(hit)
			selected = hit
	elif not selected_items.has(hit):
		selected_items.clear()
		selected_items.append(hit)
	else:
		selected = hit
	selection_changed.emit(selected_items)
	queue_redraw()


class AdditiveLayer extends Control:
	var canvas = null

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		var mat := CanvasItemMaterial.new()
		mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		material = mat

	func _draw() -> void:
		if canvas != null:
			canvas._draw_items(self, true)


class MaskLayer extends Control:
	var canvas = null

	func _draw() -> void:
		if canvas != null:
			canvas._draw_mask(self)


class UiLayer extends Control:
	var canvas = null

	func _draw() -> void:
		if canvas != null:
			canvas._draw_ui(self)
