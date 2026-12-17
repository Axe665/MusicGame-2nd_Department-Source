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
## 兼容旧调用方/测试的字典采样缓存；内部热路径用下面的扁平 State 数组。
var _items: Array[Dictionary] = []
var _normal_items: Dictionary = {}
var _additive_items: Dictionary = {}
var _texture_generation: int = -1
var _texture_keepalive_ms: int = -500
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

## ── 采样 / 几何缓存 ────────────────────────────────────────────────
var _sample_ms := -INF
var _sample_generation := -1
var _sample_states: Array = []
var _sample_sprites: Array = []
var _state_slots := PackedInt32Array()
var _state_layers := PackedInt32Array()
var _state_indices := PackedInt32Array()
## 每个去重后的素材路径解析一次，sprite 只存槽位下标。
var _slot_full := PackedStringArray()
var _slot_textures: Array = []
var _slot_sizes := PackedVector2Array()
var _slot_boost := PackedFloat64Array()
var _sprite_slot := PackedInt32Array()
var _sprite_layer := PackedInt32Array()
var _layer_indices: Dictionary = {}
var _additive_layers: Dictionary = {}
var _any_additive := false
var _geom_generation := -1
var _geom_sampler_serial := -1
var _native_textures_generation := -1
var _native_textures_serial := -1
var _use_native_draw := true
var _additive_drawn := false
var _mask_sig: Array = []
var _ui_sig: Array = []
var _ring_radius_cache := -1.0
var _ring_chart: Chart = null
var _ring_version := -1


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
	_ring_radius_cache = -1.0
	_ring_chart = null
	_ring_version = -1
	_mask_sig = []
	queue_redraw()


## 试玩判定环在设计坐标里的半径：和 Preview3D 的相机取景同一套公式。
func ring_radius_design() -> float:
	var version := chart.ring_version if chart != null else -1
	if _ring_radius_cache >= 0.0 and _ring_chart == chart and _ring_version == version:
		return _ring_radius_cache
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
	_ring_radius_cache = Preview3D.PLAY_RING_TARGET / (max_radius * 1.06) * 240.0
	_ring_chart = chart
	_ring_version = version
	return _ring_radius_cache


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
	_ensure_sample(ms)
	var limit := Rect2(field_bounds_in.position - field_bounds_in.size, field_bounds_in.size * 3.0)
	for k in _sample_states.size():
		var state := _sample_states[k] as Storyboard.State
		if state.alpha <= 0.004:
			continue
		var slot := _state_slots[k]
		if slot < 0 or slot >= _slot_full.size():
			continue
		var full := _slot_full[slot]
		if not _fit_texture_sizes.has(full):
			if not Preview3D._tex_cache.has(full):
				Preview3D.request_storyboard_texture(full)
				_fit_pending[full] = true
				continue
			_remember_fit_texture_size(full)
		var size_design: Vector2 = _fit_texture_sizes[full]
		if size_design == Vector2.ZERO:
			continue
		var anchor := _anchor_for(state.origin, size_design)
		var sprite_scale: Vector2 = state.scale
		var pos: Vector2 = state.pos
		var corners := [
			Vector2(-anchor.x, -anchor.y) * sprite_scale,
			Vector2(size_design.x - anchor.x, -anchor.y) * sprite_scale,
			Vector2(size_design.x - anchor.x, size_design.y - anchor.y) * sprite_scale,
			Vector2(-anchor.x, size_design.y - anchor.y) * sprite_scale,
		]
		var rot := deg_to_rad(state.rotation)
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
	_normal_items.clear()
	_additive_items.clear()
	_fit_pending.clear()
	_fit_texture_sizes.clear()
	_bounds_valid = false
	_sample_ms = -INF
	_sample_generation = -1
	_sample_states.clear()
	_sample_sprites.clear()
	_state_slots = PackedInt32Array()
	_state_layers = PackedInt32Array()
	_state_indices = PackedInt32Array()
	_slot_full = PackedStringArray()
	_slot_textures.clear()
	_slot_sizes = PackedVector2Array()
	_slot_boost = PackedFloat64Array()
	_sprite_slot = PackedInt32Array()
	_sprite_layer = PackedInt32Array()
	_layer_indices.clear()
	_additive_layers.clear()
	_any_additive = false
	# 置 true：换板后让加色子层重画一次，清掉上一块板的加色残留。
	_additive_drawn = true
	_geom_generation = -1
	_geom_sampler_serial = -1
	_native_textures_generation = -1
	_native_textures_serial = -1
	_mask_sig = []
	_ui_sig = []
	if board != null:
		for i in board.sprites.size():
			_index_of[board.sprites[i]] = i
		_build_slots()
		_refresh_geometry()
	queue_redraw()


## 每个 sprite 的素材路径解析一次并建立每层下标列表。
func _build_slots() -> void:
	var refs := board.texture_paths()
	var slot_count := refs.size()
	_slot_full.resize(slot_count)
	for i in slot_count:
		_slot_full[i] = Preview3D.storyboard_asset_path(dir, refs[i])
	var count := board.sprites.size()
	_sprite_slot.resize(count)
	_sprite_layer.resize(count)
	var buckets: Dictionary = {}
	var texture_index := board._texture_index
	for i in count:
		var sprite := board.sprites[i] as Storyboard.Sprite
		var slot := texture_index[i] if i < texture_index.size() else -1
		_sprite_slot[i] = slot
		var layer_id := Storyboard.LAYERS.find(sprite.layer)
		if layer_id < 0:
			layer_id = Storyboard.LAYERS.find("Background")
		_sprite_layer[i] = layer_id
		if not buckets.has(layer_id):
			buckets[layer_id] = []
		(buckets[layer_id] as Array).append(i)
		if not sprite.commands.is_empty() and sprite.timeline.has("additive"):
			_any_additive = true
			_additive_layers[sprite.layer] = true
	for layer_id in buckets:
		_layer_indices[Storyboard.LAYERS[layer_id]] = PackedInt32Array(buckets[layer_id])


## 贴图代次变化时刷新槽位几何（只读缓存，不在 set_board/测试路径里排后台任务）。
func _refresh_geometry() -> void:
	var slot_count := _slot_full.size()
	_slot_textures.resize(slot_count)
	_slot_sizes.resize(slot_count)
	_slot_boost.resize(slot_count)
	for i in slot_count:
		var full := _slot_full[i]
		var texture: Texture2D = Preview3D._tex_cache.get(full, null)
		_slot_textures[i] = texture
		_slot_sizes[i] = texture.get_size() if texture != null else Vector2.ZERO
		_slot_boost[i] = float(Preview3D._tex_boost.get(full, 1.0))
	_geom_generation = Preview3D._tex_generation
	_geom_sampler_serial = board.sampler_serial if board != null else -1


func _sync_geometry() -> void:
	if board == null:
		return
	if _geom_generation != Preview3D._tex_generation or _geom_sampler_serial != board.sampler_serial:
		_refresh_geometry()


func _ensure_sample(ms: float) -> void:
	if board == null:
		_sample_ms = ms
		_sample_generation = -1
		_sample_states.clear()
		_sample_sprites.clear()
		_state_slots = PackedInt32Array()
		_state_layers = PackedInt32Array()
		_state_indices = PackedInt32Array()
		return
	var gen := board.generation
	if _sample_ms == ms and _sample_generation == gen:
		return
	_sample_ms = ms
	_sample_generation = gen
	var frame := board.sample_flat(ms, board.native_ready())
	var count := frame.count
	_sample_states.resize(count)
	_sample_sprites.resize(count)
	_state_slots.resize(count)
	_state_layers.resize(count)
	_state_indices.resize(count)
	var states := frame.states
	var sprites := frame.sprites
	for k in count:
		var sprite := sprites[k] as Storyboard.Sprite
		_sample_states[k] = states[k]
		_sample_sprites[k] = sprite
		var index := int(_index_of.get(sprite, -1))
		_state_indices[k] = index
		if index >= 0:
			_state_slots[k] = _sprite_slot[index]
			_state_layers[k] = _sprite_layer[index]
		else:
			_state_slots[k] = -1
			_state_layers[k] = -1


## 编辑器读数用：当前时刻可见数量（隐藏层过滤后, 总数）。不构造字典。
func counts_at(ms: float) -> Vector2i:
	if board == null:
		return Vector2i.ZERO
	if board.native_ready() and board.has_native_layer_api():
		var hidden_mask := 0
		for layer_index in Storyboard.LAYERS.size():
			if hidden_layers.has(Storyboard.LAYERS[layer_index]):
				hidden_mask |= 1 << layer_index
		var native := board.counts_native(ms, hidden_mask)
		if native.x >= 0:
			return native
	_ensure_sample(ms)
	var total := _sample_states.size()
	var visible := total
	if not hidden_layers.is_empty():
		visible = 0
		for k in total:
			var lid := _state_layers[k]
			if lid >= 0 and not hidden_layers.has(Storyboard.LAYERS[lid]):
				visible += 1
	return Vector2i(visible, total)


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
		_ensure_sample(playhead_ms)
		for k in _sample_states.size():
			var lid := _state_layers[k]
			if lid < 0 or hidden_layers.has(Storyboard.LAYERS[lid]):
				continue
			var slot := _state_slots[k]
			if slot >= 0 and slot < _slot_full.size():
				Preview3D.keep_storyboard_texture(_slot_full[slot], now)
	Preview3D.pump_storyboard_textures()
	if _geometry_generation_diff():
		_refresh_geometry()
		queue_redraw()
	# 逐帧补排缺失贴图（Preview3D 限制并发 2 张，主线程只做缓存查询）。
	if Preview3D._tex_pending.size() < 2:
		for full in _slot_full:
			if not Preview3D._tex_cache.has(full):
				Preview3D.request_storyboard_texture(full)
				if Preview3D._tex_pending.size() >= 2:
					break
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


func _geometry_generation_diff() -> bool:
	if _geom_generation != Preview3D._tex_generation:
		return true
	return board != null and _geom_sampler_serial != board.sampler_serial


## 一个 item 的绘制参数（兼容旧调用；内部热路径不再建字典）。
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
	if board == null or dir.is_empty():
		_queue_children()
		return
	_sync_geometry()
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
	_draw_items(self, false)
	_queue_children()


## 只刷新真正需要重画的子层：加色只在有加色对象时、蒙版只在布局/缩放/判定环变化时、
## 选择框只在选中/框选/布局/播放头与选中对象变化时。
func _queue_children() -> void:
	if _add_layer != null and is_instance_valid(_add_layer):
		var additive_visible := _any_additive and _has_visible_additive_layer()
		if additive_visible:
			_add_layer.queue_redraw()
			_additive_drawn = true
		elif _additive_drawn:
			_additive_drawn = false
			_add_layer.queue_redraw()
	if _mask_layer != null and is_instance_valid(_mask_layer):
		var mask_sig := _mask_signature()
		if mask_sig != _mask_sig:
			_mask_sig = mask_sig
			_mask_layer.queue_redraw()
	if _ui_layer != null and is_instance_valid(_ui_layer):
		var ui_sig := _ui_signature()
		if ui_sig != _ui_sig:
			_ui_sig = ui_sig
			_ui_layer.queue_redraw()


func _has_visible_additive_layer() -> bool:
	for layer_name: String in _additive_layers:
		if not hidden_layers.has(layer_name):
			return true
	return false


func _mask_signature() -> Array:
	var bounds := field_bounds()
	if fit_mode == "content" and _bounds_valid:
		bounds = _bounds_cache
	return [size.x, size.y, zoom, pan.x, pan.y, fit_mode,
		bounds.position.x, bounds.position.y, bounds.size.x, bounds.size.y,
		_wide_cache, ring_radius_design()]


func _ui_signature() -> Array:
	var layout := _layout()
	var offset: Vector2 = layout["offset"]
	var sig: Array = [size.x, size.y, float(layout["scale"]), offset.x, offset.y,
		_marquee_active, _marquee.position.x, _marquee.position.y, _marquee.size.x, _marquee.size.y]
	if not selected_items.is_empty():
		sig.append(board.generation if board != null else -1)
		sig.append(playhead_ms)
		sig.append_array(selected_items)
	return sig


## 一遍只画一种混合：加色元素交给 ADD 子节点（和 Preview3D 的分层方式一致）。
func _draw_items(ci: Control, additive_only: bool) -> void:
	if board == null or dir.is_empty():
		return
	var layout := _layout()
	var scale: float = layout["scale"]
	var offset: Vector2 = layout["offset"]
	if _can_native_draw() and _draw_native(ci, additive_only, scale, offset):
		return
	_ensure_sample(playhead_ms)
	_sync_geometry()
	var view := ci.size
	var count := _sample_states.size()
	for layer_id in Storyboard.LAYERS.size():
		var layer_name: String = Storyboard.LAYERS[layer_id]
		if hidden_layers.has(layer_name):
			continue
		for k in count:
			if _state_layers[k] != layer_id:
				continue
			var state := _sample_states[k] as Storyboard.State
			if state.additive != additive_only:
				continue
			var slot := _state_slots[k]
			if slot < 0 or slot >= _slot_textures.size():
				continue
			var texture: Texture2D = _slot_textures[slot]
			if texture == null:
				continue
			var sprite_size := _slot_sizes[slot]
			var anchor := _anchor_for(state.origin, sprite_size)
			var pos := offset + state.pos * scale
			var sprite_scale: Vector2 = state.scale * scale * _slot_boost[slot]
			var rotation := deg_to_rad(state.rotation)
			if not Preview3D.storyboard_sprite_intersects(view, pos, sprite_size, anchor, sprite_scale, rotation):
				continue
			var colour := Preview3D.storyboard_item_colour(state.colour, state.alpha, state.additive,
				sprite_size, sprite_scale, view)
			ci.draw_set_transform(pos, rotation, sprite_scale)
			ci.draw_texture(texture, -anchor, colour)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _can_native_draw() -> bool:
	return _use_native_draw and board != null and board.native_ready() \
		and board.has_method("draw_layer") and not _slot_full.is_empty()


func _draw_native(ci: Control, additive_only: bool, scale: float, offset: Vector2) -> bool:
	_refresh_native_textures()
	var canvas_rid := ci.get_canvas_item()
	if not canvas_rid.is_valid():
		return false
	var view := ci.size
	var layer_api := board.has_native_layer_api()
	for layer_index in Storyboard.LAYERS.size():
		var layer_name: String = Storyboard.LAYERS[layer_index]
		if hidden_layers.has(layer_name):
			continue
		if additive_only and not _additive_layers.has(layer_name):
			continue
		var indices: PackedInt32Array = _layer_indices.get(layer_name, PackedInt32Array())
		if indices.is_empty():
			continue
		if layer_api:
			if board.draw_layer_id(canvas_rid, layer_index, playhead_ms, scale, offset, additive_only, view) < 0:
				return false
		elif board.draw_layer(canvas_rid, indices, playhead_ms, scale, offset, additive_only, view) < 0:
			return false
	return true


func _refresh_native_textures() -> void:
	if board == null or not board.native_ready():
		return
	_sync_geometry()
	if _native_textures_generation == Preview3D._tex_generation and _native_textures_serial == board.sampler_serial:
		return
	if board.set_textures(_slot_textures, _slot_sizes, _slot_boost, Preview3D._tex_generation):
		_native_textures_generation = Preview3D._tex_generation
		_native_textures_serial = board.sampler_serial


static func _anchor_for(origin: int, sprite_size: Vector2) -> Vector2:
	match origin:
		0:
			return Vector2.ZERO
		1:
			return Vector2(sprite_size.x * 0.5, 0.0)
		2:
			return Vector2(sprite_size.x, 0.0)
		3:
			return Vector2(0.0, sprite_size.y * 0.5)
		4:
			return sprite_size * 0.5
		5:
			return Vector2(sprite_size.x, sprite_size.y * 0.5)
		6:
			return Vector2(0.0, sprite_size.y)
		7:
			return Vector2(sprite_size.x * 0.5, sprite_size.y)
		8:
			return sprite_size
	return Vector2.ZERO


## 框外压暗 + 高亮安全框。
func _draw_mask(ci: Control) -> void:
	var layout := _layout()
	var scale: float = layout["scale"]
	var offset: Vector2 = layout["offset"]
	var bounds := field_bounds()
	var field := Rect2(offset + bounds.position * scale, bounds.size * scale)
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
	var ring_radius := ring_radius_design() * scale
	if ring_radius > 1.0:
		ci.draw_arc(field.get_center(), ring_radius, 0.0, TAU, 96,
			Color(0.37, 0.92, 0.86, 0.38), 1.5, true)


## 选中框 + 框选矩形。
func _draw_ui(ci: Control) -> void:
	if board == null:
		return
	var layout := _layout()
	var scale: float = layout["scale"]
	var offset: Vector2 = layout["offset"]
	if not selected_items.is_empty():
		_ensure_sample(playhead_ms)
		_sync_geometry()
		for k in _sample_states.size():
			var index := _state_indices[k]
			if index < 0 or not selected_items.has(index):
				continue
			var slot := _state_slots[k]
			if slot < 0 or slot >= _slot_textures.size() or _slot_textures[slot] == null:
				continue
			var state := _sample_states[k] as Storyboard.State
			var sprite_size := _slot_sizes[slot]
			var anchor := _anchor_for(state.origin, sprite_size)
			var pos := offset + state.pos * scale
			var sprite_scale: Vector2 = state.scale * scale * _slot_boost[slot]
			var rotation := deg_to_rad(state.rotation)
			var thin := 2.0 / maxf(0.001, maxf(sprite_scale.x, sprite_scale.y))
			ci.draw_set_transform(pos, rotation, sprite_scale)
			ci.draw_rect(Rect2(-anchor, sprite_size), Color(1.0, 0.85, 0.2, 0.95), false, thin)
			ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if _marquee_active and not (_marquee.size.x < 2.0 and _marquee.size.y < 2.0):
		ci.draw_rect(_marquee, Color(0.37, 0.92, 0.86, 0.12))
		ci.draw_rect(_marquee, Color(0.37, 0.92, 0.86, 0.85), false, 1.0)


## 点在哪个对象上（逆序 = 最上层优先）；-1 表示空白或框外。
func _hit(point: Vector2) -> int:
	if not field_rect().has_point(point):
		return -1
	if board == null:
		return -1
	_sync_geometry()
	var layout := _layout()
	var scale: float = layout["scale"]
	var offset: Vector2 = layout["offset"]
	var layer_api := board.has_native_layer_api()
	if _use_native_draw and board.native_ready() and (layer_api or board.has_native_pick()) \
			and not _slot_full.is_empty():
		_refresh_native_textures()
		for layer_index in range(Storyboard.LAYERS.size() - 1, -1, -1):
			var layer_name: String = Storyboard.LAYERS[layer_index]
			if hidden_layers.has(layer_name) or locked_layers.has(layer_name):
				continue
			if layer_api:
				var picked_layer := board.pick_layer_id(layer_index, point, playhead_ms, scale, offset, size)
				if picked_layer >= 0:
					return picked_layer
				continue
			var indices: PackedInt32Array = _layer_indices.get(layer_name, PackedInt32Array())
			if indices.is_empty():
				continue
			var picked := board.pick(point, indices, playhead_ms, scale, offset, size)
			if picked >= 0:
				return picked
		return -1
	_ensure_sample(playhead_ms)
	# 从最上层往下找；同层里 order 最大的压在最上面，先命中它。
	for layer_index in range(Storyboard.LAYERS.size() - 1, -1, -1):
		var layer_name: String = Storyboard.LAYERS[layer_index]
		if hidden_layers.has(layer_name) or locked_layers.has(layer_name):
			continue
		var best := -1
		var best_order := -1
		for k in _sample_states.size():
			if _state_layers[k] != layer_index:
				continue
			var index := _state_indices[k]
			if index < 0:
				continue
			var slot := _state_slots[k]
			if slot < 0 or slot >= _slot_textures.size() or _slot_textures[slot] == null:
				continue
			var state := _sample_states[k] as Storyboard.State
			var sprite_size := _slot_sizes[slot]
			var anchor := _anchor_for(state.origin, sprite_size)
			var pos := offset + state.pos * scale
			var sprite_scale: Vector2 = state.scale * scale * _slot_boost[slot]
			var rotation := deg_to_rad(state.rotation)
			var local := (point - pos).rotated(-rotation)
			local.x /= maxf(0.001, sprite_scale.x)
			local.y /= maxf(0.001, sprite_scale.y)
			if not Rect2(-anchor, sprite_size).has_point(local):
				continue
			var order := int((_sample_sprites[k] as Storyboard.Sprite).order)
			if order >= best_order:
				best_order = order
				best = index
		if best >= 0:
			return best
	return -1


## 旋转后对象的轴对齐包围盒（兼容旧调用；热路径用 _state_bounds）。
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


func _state_bounds(k: int, scale: float, offset: Vector2) -> Rect2:
	var slot := _state_slots[k]
	if slot < 0 or slot >= _slot_textures.size() or _slot_textures[slot] == null:
		return Rect2()
	var state := _sample_states[k] as Storyboard.State
	var sprite_size := _slot_sizes[slot]
	var anchor := _anchor_for(state.origin, sprite_size)
	var pos := offset + state.pos * scale
	var sprite_scale: Vector2 = state.scale * scale * _slot_boost[slot]
	var rot := deg_to_rad(state.rotation)
	var corners := [
		Vector2(-anchor.x, -anchor.y), Vector2(sprite_size.x - anchor.x, -anchor.y),
		Vector2(sprite_size.x - anchor.x, sprite_size.y - anchor.y), Vector2(-anchor.x, sprite_size.y - anchor.y),
	]
	var bounds := Rect2(pos, Vector2.ZERO)
	for corner in corners:
		bounds = bounds.expand(pos + (corner as Vector2).rotated(rot) * sprite_scale)
	return bounds


func _commit_marquee() -> void:
	if _marquee.size.length() < 3.0 or board == null:
		return
	_ensure_sample(playhead_ms)
	_sync_geometry()
	var layout := _layout()
	var scale: float = layout["scale"]
	var offset: Vector2 = layout["offset"]
	var hits: Array[int] = []
	for k in _sample_states.size():
		var lid := _state_layers[k]
		if lid < 0:
			continue
		var layer_name: String = Storyboard.LAYERS[lid]
		if hidden_layers.has(layer_name) or locked_layers.has(layer_name):
			continue
		var index := _state_indices[k]
		if index < 0:
			continue
		if _marquee.intersects(_state_bounds(k, scale, offset)):
			if not hits.has(index):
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
