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
var _texture_generation: int = -1
var _texture_keepalive_ms: int = -500
## path → [texture, 尺寸, boost]：绘制时不再每帧做路径拼接和贴图查表。
var _draw_textures: Dictionary = {}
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
## 静态层：背景 + 网格。只有一个 CanvasItem 能画在所有子节点下面，所以放在最前。
var _static_layer: Control = null
## 普通混合的故事板层：随播放头重画，静态层不用陪着重画。
var _sprite_layer: Control = null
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
## 采样结果按 (图层, 加色) 归一次桶：普通/加色两遍合成、6 个图层各扫一遍全是白跑。
## 键 = 谱面代数 + 播放头 + state 数；invalidate() 会把代数 +1。
var _bucket_board: Storyboard = null
var _bucket_generation := -1
var _bucket_ms := -INF
var _bucket_count := -1
var _buckets: Array = []
## 图层名 → 序号（顺序必须和 Storyboard.LAYERS 一致；每条 state 一次 find 会是 200 次字符串比较）。
const LAYER_INDEX := {
	"Video": 0, "Background": 1, "Fail": 2, "Pass": 3, "Foreground": 4, "Overlay": 5,
}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	custom_minimum_size = Vector2(480, 300)
	tooltip_text = "点选 / Ctrl 点加选 / 空白处拖框选；拖动写进当前时刻的移动关键帧；滚轮缩放，中键平移"


func _ready() -> void:
	resized.connect(queue_redraw)
	_static_layer = StaticLayer.new()
	_static_layer.canvas = self
	_static_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_static_layer)
	_static_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_sprite_layer = SpriteLayer.new()
	_sprite_layer.canvas = self
	_sprite_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_sprite_layer)
	_sprite_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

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
	var frame := board.sample_flat(ms)
	for k in frame.count:
		var state := frame.states[k] as Storyboard.State
		var sprite := frame.sprites[k] as Storyboard.Sprite
		if state.alpha <= 0.004 or sprite == null:
			continue
		var full: String = Preview3D.storyboard_frame_asset_path(dir, state.path,
			state.animation, state.frame)
		if not _fit_texture_sizes.has(full):
			if not Preview3D._tex_cache.has(full):
				Preview3D.request_storyboard_texture(full)
				_fit_pending[full] = true
				continue
			_remember_fit_texture_size(full)
		var size_design: Vector2 = _fit_texture_sizes[full]
		if size_design == Vector2.ZERO:
			continue
		var anchor := Preview3D._storyboard_anchor(state.origin, size_design)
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
	_draw_textures.clear()
	_wide_cache = -1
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
	# 静态层/蒙版只跟布局走；播放头移动只重画会动的层。
	if _sprite_layer != null:
		_sprite_layer.queue_redraw()
	if _add_layer != null:
		_add_layer.queue_redraw()
	if _ui_layer != null and (not selected_items.is_empty() or _marquee_active):
		_ui_layer.queue_redraw()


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


func _texture_entry(full: String) -> Dictionary:
	return Preview3D.storyboard_texture_entry(full)


func _remember_fit_texture_size(full: String) -> void:
	var entry := _texture_entry(full)
	var texture: Texture2D = entry.get("tex")
	# 保存设计尺寸，让贴图在其他异步加载完成前也可以被缓存淘汰。
	var boost := float(Preview3D._tex_boost.get(full, 1.0))
	_fit_texture_sizes[full] = entry.get("size", texture.get_size() if texture != null else Vector2.ZERO) * boost


func _process(_delta: float) -> void:
	if not is_visible_in_tree() or board == null or dir.is_empty():
		return
	var now: int = Time.get_ticks_msec()
	if now - _texture_keepalive_ms >= 500:
		_texture_keepalive_ms = now
		var frame := board.sample_flat(playhead_ms)
		for k in frame.count:
			var state := frame.states[k] as Storyboard.State
			if not hidden_layers.has(state.layer):
				Preview3D.keep_storyboard_texture(Preview3D.storyboard_frame_asset_path(dir,
					state.path, state.animation, state.frame), now)
				if state.animation:
					Preview3D.keep_storyboard_texture(
						Preview3D.storyboard_asset_path(dir, state.path), now)
	Preview3D.pump_storyboard_textures()
	if _texture_generation != Preview3D._tex_generation:
		_texture_generation = Preview3D._tex_generation
		_draw_textures.clear()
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


## 一个 State 的绘制参数（画、命中、框选共用一套）。
func _item_geometry(state: Storyboard.State, layout: Dictionary) -> Dictionary:
	var full: String = Preview3D.storyboard_frame_asset_path(dir, state.path,
		state.animation, state.frame)
	var entry := _texture_entry(full)
	if entry.is_empty() and state.animation:
		var base_full := Preview3D.storyboard_asset_path(dir, state.path)
		if base_full != full:
			full = base_full
			entry = _texture_entry(full)
	if entry.is_empty():
		return {}
	var texture: Texture2D = entry["tex"]
	var sprite_size: Vector2 = entry["size"]
	var scale: float = layout["scale"]
	var offset: Vector2 = layout["offset"]
	return {
		"texture": texture,
		"size": sprite_size,
		"anchor": Preview3D._storyboard_anchor(state.origin, sprite_size),
		"pos": offset + state.pos * scale,
		"scale": state.scale * scale * float(Preview3D._tex_boost.get(full, 1.0)),
		"rotation": deg_to_rad(state.rotation),
		"colour": state.colour,
		"alpha": state.alpha,
	}


## 父节点自己不画：一次整面重画（缩放/换谱/外部 queue_redraw）要求所有层跟着重画。
func _draw() -> void:
	if _static_layer != null:
		_static_layer.queue_redraw()
	if _sprite_layer != null:
		_sprite_layer.queue_redraw()
	if _add_layer != null:
		_add_layer.queue_redraw()
	if _mask_layer != null:
		_mask_layer.queue_redraw()
	if _ui_layer != null:
		_ui_layer.queue_redraw()


## 背景 + 网格。只随布局/网格开关变化，播放头移动时不再重画。
func _draw_static(ci: Control) -> void:
	ci.draw_rect(Rect2(Vector2.ZERO, ci.size), Color(0.03, 0.04, 0.06))
	if not show_grid or board == null or dir.is_empty():
		return
	var layout := _layout()
	var scale: float = layout["scale"]
	var offset: Vector2 = layout["offset"]
	# 网格和场框画在故事板下面，和 osu 的 Design 页一样每 32 设计像素一条。
	var step := 32.0 * scale
	if step < 4.0:
		return
	var field := field_bounds()
	var grid_colour := Color(1, 1, 1, 0.05)
	var x0: float = offset.x + field.position.x * scale
	var y0: float = offset.y + field.position.y * scale
	var x1: float = x0 + field.size.x * scale
	var y1: float = y0 + field.size.y * scale
	var x := x0
	while x <= x1 + 0.5:
		ci.draw_line(Vector2(x, y0), Vector2(x, y1), grid_colour, 1.0)
		x += step
	var y := y0
	while y <= y1 + 0.5:
		ci.draw_line(Vector2(x0, y), Vector2(x1, y), grid_colour, 1.0)
		y += step


## 一遍只画一种混合：加色元素交给 ADD 子节点（和 Preview3D 的分层方式一致）。
## 同图层里相邻、同贴图的 sprite 合成一次三角形提交；顺序和混合方式不变。
func _draw_items(ci: Control, additive_only: bool) -> void:
	if board == null or dir.is_empty():
		return
	var frame := board.sample_flat(playhead_ms)
	var layout := _layout()
	var scale: float = layout["scale"]
	var offset: Vector2 = layout["offset"]
	var view := ci.size
	# 原生批次可用时把同贴图的 sprite 攒成一次提交；旧平台（macOS）退回逐张绘制。
	var sink := DrawSink.create(ci, {"tile": {"white": Rect2(0.0, 0.0, 1.0, 1.0)}})
	var batched := sink._batch != null
	# 先画的在下：Video → Background → Fail → Pass → Foreground → Overlay。
	var buckets := _buckets_for(frame)
	for layer in Storyboard.LAYERS:
		if hidden_layers.has(layer):
			continue
		var points := PackedVector2Array()
		var tints := PackedColorArray()
		var run := QuadUvRun.new()
		var run_texture: Texture2D = null
		var slot := int(LAYER_INDEX.get(layer, 1)) * 2 + (1 if additive_only else 0)
		for k in (buckets[slot] as Array[int]):
			var state := frame.states[k] as Storyboard.State
			var ref := Storyboard.frame_reference(state.path, state.animation, state.frame)
			# 热路径不建 Dictionary，也不重复拼路径/查贴图：按 path 缓存一次。
			var cached = _draw_textures.get(ref)
			var texture: Texture2D
			var sprite_size: Vector2
			var boost: float
			var uv_rect: Rect2
			var region: Rect2i

			if cached == null:
				var full: String = Preview3D.storyboard_frame_asset_path(dir, state.path,
					state.animation, state.frame)
				var entry := _texture_entry(full)
				if entry.is_empty() and state.animation:
					var base_full := Preview3D.storyboard_asset_path(dir, state.path)
					if base_full != full:
						full = base_full
						entry = _texture_entry(full)
				texture = entry.get("tex")
				if texture == null:
					continue
				sprite_size = entry.get("size", Vector2(texture.get_width(), texture.get_height()))
				boost = float(Preview3D._tex_boost.get(full, 1.0))
				uv_rect = entry.get("uv", Rect2(0, 0, 1, 1))
				region = entry.get("region", Rect2i())
				_draw_textures[ref] = [texture, sprite_size, boost, region, uv_rect]
			else:
				texture = cached[0]
				sprite_size = cached[1]
				boost = cached[2]
				region = cached[3]
				uv_rect = cached[4]
			var sprite_scale: Vector2 = state.scale * scale * boost
			var rot := deg_to_rad(state.rotation)
			var anchor := Preview3D._storyboard_anchor(state.origin, sprite_size)
			var pos: Vector2 = offset + state.pos * scale
			if not Preview3D.storyboard_sprite_intersects(view, pos, sprite_size, anchor, sprite_scale, rot):
				continue
			var tint := Preview3D.storyboard_item_colour(state.colour, state.alpha,
				state.additive, sprite_size, sprite_scale, view)
			if not batched:
				ci.draw_set_transform(pos, rot, sprite_scale)
				ci.draw_texture_rect_region(texture, Rect2(-anchor, sprite_size), region, tint)
				continue
			if texture != run_texture:
				_flush_sprites(sink, points, tints, run, run_texture)
				points = PackedVector2Array()
				tints = PackedColorArray()
				run = QuadUvRun.new()
				run_texture = texture
			var tl := Vector2(-anchor.x, -anchor.y) * sprite_scale
			var tr := Vector2(sprite_size.x - anchor.x, -anchor.y) * sprite_scale
			var br := Vector2(sprite_size.x - anchor.x, sprite_size.y - anchor.y) * sprite_scale
			var bl := Vector2(-anchor.x, sprite_size.y - anchor.y) * sprite_scale
			if rot == 0.0:
				points.append(pos + tl)
				points.append(pos + tr)
				points.append(pos + br)
				points.append(pos + bl)
			else:
				# 四个角共用一次 sin/cos：以前每个角都调 rotated()，一帧 800 次三角函数。
				var c := cos(rot)
				var s := sin(rot)
				points.append(pos + Vector2(tl.x * c - tl.y * s, tl.x * s + tl.y * c))
				points.append(pos + Vector2(tr.x * c - tr.y * s, tr.x * s + tr.y * c))
				points.append(pos + Vector2(br.x * c - br.y * s, br.x * s + br.y * c))
				points.append(pos + Vector2(bl.x * c - bl.y * s, bl.x * s + bl.y * c))
			tints.append(tint)
			tints.append(tint)
			tints.append(tint)
			tints.append(tint)
			run.add(uv_rect)
		if batched:
			_flush_sprites(sink, points, tints, run, run_texture)
	if batched:
		sink.flush()
	else:
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## 同一贴图连续四边形共用 UV 矩形；切到不同 UV 时补出前面每张的 UV，
## 并保证当前这张也追加它自己的 UV（以前复用了第一张，图集里后面全画错）。
class QuadUvRun:
	var constant := true
	var uv := Rect2()
	var uv4 := PackedVector2Array()
	var quads := 0
	var uvs := PackedVector2Array()

	func add(uv_rect: Rect2) -> void:
		var current := _uv4(uv_rect)
		if quads == 0:
			uv = uv_rect
			uv4 = current
		elif constant and uv_rect != uv:
			uvs = PackedVector2Array()
			for q in quads:
				uvs.append_array(uv4)
			uvs.append_array(current)
			constant = false
			uv4 = current
		elif not constant:
			uvs.append_array(current)
		quads += 1

	static func _uv4(uv_rect: Rect2) -> PackedVector2Array:
		var uv_end := uv_rect.position + uv_rect.size
		return PackedVector2Array([uv_rect.position,
			Vector2(uv_end.x, uv_rect.position.y), uv_end,
			Vector2(uv_rect.position.x, uv_end.y)])


## (图层, 加色) 索引桶。每次采样只归一次：原来普通/加色两遍、六个图层各扫一遍，
## 每帧要在 200 个 state 上做 2400 次「是不是这一层」的判断。
func _buckets_for(frame: Storyboard.Frame) -> Array:
	if board == _bucket_board and _bucket_generation == board.generation \
			and _bucket_ms == playhead_ms and _bucket_count == frame.count:
		return _buckets
	_bucket_board = board
	_bucket_generation = board.generation
	_bucket_ms = playhead_ms
	_bucket_count = frame.count
	_buckets = []
	_buckets.resize(Storyboard.LAYERS.size() * 2)
	for i in _buckets.size():
		var bucket: Array[int] = []
		_buckets[i] = bucket
	for k in frame.count:
		var state := frame.states[k] as Storyboard.State
		var slot := int(LAYER_INDEX.get(state.layer, 1)) * 2 + (1 if state.additive else 0)
		(_buckets[slot] as Array[int]).append(k)
	return _buckets


func _flush_sprites(sink: DrawSink, points: PackedVector2Array, tints: PackedColorArray,
		run: QuadUvRun, texture: Texture2D) -> void:
	if points.is_empty() or texture == null:
		return
	if run.constant:
		sink.quads_uv_rect(points, tints, run.uv4, texture)
	else:
		sink.quads_uv(points, tints, run.uvs, texture)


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
	if board != null and not selected_items.is_empty():
		_draw_selection(ci, board.sample_flat(playhead_ms))
	if _marquee_active and not (_marquee.size.x < 2.0 and _marquee.size.y < 2.0):
		ci.draw_rect(_marquee, Color(0.37, 0.92, 0.86, 0.12))
		ci.draw_rect(_marquee, Color(0.37, 0.92, 0.86, 0.85), false, 1.0)


func _draw_selection(ci: Control, frame: Storyboard.Frame) -> void:
	var layout := _layout()
	for k in frame.count:
		var sprite := frame.sprites[k] as Storyboard.Sprite
		if sprite == null or not selected_items.has(int(_index_of.get(sprite, -1))):
			continue
		var geo := _item_geometry(frame.states[k] as Storyboard.State, layout)
		if geo.is_empty():
			continue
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
	var layout := _layout()
	var frame := board.sample_flat(playhead_ms) if board != null else null
	if frame == null:
		return -1
	# 从最上层往下找；同层里 order 最大的压在最上面，先命中它。
	for layer_index in range(Storyboard.LAYERS.size() - 1, -1, -1):
		var layer: String = Storyboard.LAYERS[layer_index]
		if hidden_layers.has(layer) or locked_layers.has(layer):
			continue
		var best := -1
		var best_order := -1
		for k in frame.count:
			var state := frame.states[k] as Storyboard.State
			if state.layer != layer:
				continue
			var sprite := frame.sprites[k] as Storyboard.Sprite
			if sprite == null:
				continue
			var geo := _item_geometry(state, layout)
			if geo.is_empty():
				continue
			var local := (point - (geo["pos"] as Vector2)).rotated(-float(geo["rotation"]))
			var sprite_scale: Vector2 = geo["scale"]
			local.x /= maxf(0.001, sprite_scale.x)
			local.y /= maxf(0.001, sprite_scale.y)
			if not Rect2(-(geo["anchor"] as Vector2), geo["size"]).has_point(local):
				continue
			var order := int(sprite.order)
			if order >= best_order:
				best_order = order
				best = int(_index_of.get(sprite, -1))
		if best >= 0:
			return best
	return -1


## 旋转后对象的轴对齐包围盒（框选用）。
func _item_bounds(state: Storyboard.State, layout: Dictionary) -> Rect2:
	var geo := _item_geometry(state, layout)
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
	var frame := board.sample_flat(playhead_ms) if board != null else null
	if frame != null:
		for k in frame.count:
			var state := frame.states[k] as Storyboard.State
			if hidden_layers.has(state.layer) or locked_layers.has(state.layer):
				continue
			var sprite := frame.sprites[k] as Storyboard.Sprite
			if sprite == null:
				continue
			if _marquee.intersects(_item_bounds(state, layout)):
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


class StaticLayer extends Control:
	var canvas = null

	func _draw() -> void:
		if canvas != null:
			canvas._draw_static(self)


class SpriteLayer extends Control:
	var canvas = null

	func _draw() -> void:
		if canvas != null:
			canvas._draw_items(self, false)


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
