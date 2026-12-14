class_name DrawSink
extends RefCounted

## 一层的 2D 绘制汇总：按提交顺序把图元攒成一份几何，flush() 时一次
## canvas_item_add_triangle_array 提交。方法名和签名故意跟 CanvasItem.draw_* 一样，
## 因此一层里的绘制代码只把 canvas 换成 sink，字节不变。
##
## 几何在原生层组装（TamakiDrawBatch）：每个图元一次跨语言调用、只传 Packed 数组，
## 没有逐图元的 Dictionary；提交也在原生层，顶点/索引数组不再回传 GDScript。
## 原生 batch 不可用（旧库 / 平台没有预编译库）时 atlas 为空，每个方法直接转发给
## CanvasItem —— 和合批之前的逐条绘制完全相同，游戏不崩、画面不变。

var target: CanvasItem
var atlas: Dictionary = {}
var _batch: Object = null
var _tex: Texture2D = null
var _xform := Transform2D.IDENTITY
var _moved := false


static func create(canvas: CanvasItem, draw_atlas: Dictionary) -> DrawSink:
	var sink := DrawSink.new()
	sink.target = canvas
	sink._batch = null if draw_atlas.is_empty() else NativeDraw.new_batch()
	if sink._batch != null:
		sink.atlas = draw_atlas
		# 纯色图元（折线/圆/多边形）采样纯白图块的中心。
		var white: Vector2 = (draw_atlas["tile"]["white"] as Rect2).get_center()
		sink._batch.set_white_uv(white.x, white.y)
	return sink


## 批次里还有没有图元（调试/测试用）。
func pending() -> int:
	return 0 if _batch == null else int(_batch.size())


## 一批几何一次提交。没有原生批次时是空操作（每个方法已经直接画过了）。
func flush() -> void:
	if _batch == null or int(_batch.size()) == 0:
		_tex = null
		return
	var tex := _tex
	_tex = null
	if tex == null:
		_batch.clear()
		return
	_batch.submit(target.get_canvas_item(), tex.get_rid())


## 还没合批的提交（NoteBand.*）用的 CanvasItem：原生不可用时就是 target 本身。
func direct() -> CanvasItem:
	return target


func _bind(tex: Texture2D) -> void:
	if tex != _tex:
		flush()
		_tex = tex


func _section(section: String) -> Rect2:
	return atlas["tile"].get(section, Rect2(0, 0, 1, 1))


func _white() -> Rect2:
	return atlas["tile"].get("white", Rect2(0, 0, 1, 1))


## 变换下无法合批的图元（文字等）：只对这一次绘制用引擎的变换，随后立刻复位，
## 保证提交批次时 CanvasItem 的变换始终是单位矩阵。
func _forward_transformed(draw: Callable) -> void:
	flush()
	var origin := _xform.origin
	target.draw_set_transform(origin, _xform.get_rotation(), _xform.get_scale())
	draw.call()
	target.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func draw_line(from: Vector2, to: Vector2, color: Color, width: float = -1.0,
		antialiased: bool = false) -> void:
	if _batch == null or _moved:
		_forward_or_plain(func() -> void: target.draw_line(from, to, color, width, antialiased))
		return
	# 引擎的 draw_line 是同一个四边形（顶点顺序不同），顶点集合和颜色完全相同。
	_bind(atlas["tex"])
	_batch.polyline(PackedVector2Array([from, to]), color, width, antialiased)


func draw_polyline(points: PackedVector2Array, color: Color, width: float = -1.0,
		antialiased: bool = false) -> void:
	if _batch == null or _moved:
		_forward_or_plain(func() -> void: target.draw_polyline(points, color, width, antialiased))
		return
	if points.size() < 2:
		return
	_bind(atlas["tex"])
	_batch.polyline(points, color, width, antialiased)


func draw_polyline_colors(points: PackedVector2Array, colors: PackedColorArray,
		width: float = -1.0, antialiased: bool = false) -> void:
	if _batch == null or _moved:
		_forward_or_plain(func() -> void:
			target.draw_polyline_colors(points, colors, width, antialiased))
		return
	if points.size() < 2:
		return
	_bind(atlas["tex"])
	_batch.polyline_colors(points, colors, width, antialiased)


## 同一折线上的多条描边一次追加（外圈/芯/高光）。
func polyline_stack(points: PackedVector2Array, widths: PackedFloat64Array,
		colors: PackedColorArray) -> void:
	if _batch == null or _moved:
		if _moved:
			_forward_transformed(func() -> void:
				for i in widths.size():
					target.draw_polyline(points, colors[i], widths[i], true))
		else:
			for i in widths.size():
				target.draw_polyline(points, colors[i], widths[i], true)
		return
	if points.size() < 2:
		return
	_bind(atlas["tex"])
	_batch.polyline_stack(points, widths, colors)


func draw_circle(position: Vector2, radius: float, color: Color, filled: bool = true,
		width: float = -1.0, antialiased: bool = false) -> void:
	if _batch == null or _moved or not filled or width >= 0.0 or antialiased:
		_forward_or_plain(func() -> void:
			target.draw_circle(position, radius, color, filled, width, antialiased))
		return
	_bind(atlas["tex"])
	_batch.circles(PackedVector2Array([position]), PackedFloat64Array([radius]),
		PackedColorArray([color]))


## 一批实心圆（爆点的圆头/中心）一次追加。
func circles(centers: PackedVector2Array, radii: PackedFloat64Array,
		colors: PackedColorArray) -> void:
	if _batch == null or _moved:
		if _moved:
			_forward_transformed(func() -> void:
				for i in centers.size():
					target.draw_circle(centers[i], radii[i], colors[i]))
		else:
			for i in centers.size():
				target.draw_circle(centers[i], radii[i], colors[i])
		return
	if centers.is_empty():
		return
	_bind(atlas["tex"])
	_batch.circles(centers, radii, colors)


func draw_arc(center: Vector2, radius: float, start_angle: float, end_angle: float,
		point_count: int, color: Color, width: float = -1.0, antialiased: bool = false) -> void:
	if _batch == null or _moved:
		_forward_or_plain(func() -> void:
			target.draw_arc(center, radius, start_angle, end_angle, point_count, color, width,
				antialiased))
		return
	_bind(atlas["tex"])
	_batch.arc(center, radius, start_angle, end_angle, point_count, width, color, antialiased)


func draw_colored_polygon(points: PackedVector2Array, color: Color,
		uvs: PackedVector2Array = PackedVector2Array(), texture: Texture2D = null) -> void:
	if _batch == null or _moved or texture != null or not uvs.is_empty() or points.size() < 3:
		_forward_or_plain(func() -> void:
			target.draw_colored_polygon(points, color, uvs, texture))
		return
	_bind(atlas["tex"])
	_batch.polygon(points, color)


func draw_texture_rect(texture: Texture2D, rect: Rect2, tile: bool = false,
		modulate: Color = Color(1, 1, 1, 1), transpose: bool = false) -> void:
	if _batch == null or tile or transpose:
		_forward_or_plain(func() -> void:
			target.draw_texture_rect(texture, rect, tile, modulate, transpose))
		return
	var source: Rect2 = atlas["uv"].get(texture, Rect2(0, 0, 1, 1))
	if atlas["uv"].has(texture):
		_bind(atlas["tex"])
	else:
		_bind(texture)
	if _moved:
		# 旋转/缩放的贴图块（Path 箭头、Seek 箭头）：仿射在原生层算进 4 个角点，
		# 和引擎的 draw_set_transform 是同一个变换，所以像素一致、且不再单独提交。
		_batch.quad_transformed(_xform.origin, rect.size, _xform.get_rotation(), source, modulate)
		return
	var from := rect.position
	var to := rect.end
	_batch.quad(PackedVector2Array([from, Vector2(to.x, from.y), to, Vector2(from.x, to.y)]),
		PackedVector2Array([source.position, Vector2(source.end.x, source.position.y),
			source.end, Vector2(source.position.x, source.end.y)]), modulate)


## 旋转/缩放过的贴图（Path 方向箭头、Seek 箭头）：记下仿射，贴图块在批次里算。
func draw_set_transform(position: Vector2, rotation: float = 0.0,
		scale: Vector2 = Vector2(1, 1)) -> void:
	_xform = Transform2D(rotation, scale, 0.0, position)
	_moved = _xform != Transform2D.IDENTITY


func draw_string(font: Font, pos: Vector2, text: String,
		alignment: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT, width: float = -1.0,
		font_size: int = 16, modulate: Color = Color(1, 1, 1, 1)) -> void:
	_forward_or_plain(func() -> void:
		target.draw_string(font, pos, text, alignment, width, font_size, modulate))


## 有变换时只给这一次绘制套上引擎变换；否则直接 flush + 前转。
func _forward_or_plain(draw: Callable) -> void:
	if _moved:
		_forward_transformed(draw)
	else:
		flush()
		draw.call()


## 一批整张贴图的四边形（故事板 sprite）：points 每 4 个一张，colors 每 4 个一份。
## 旋转/非等比缩放的角点由调用方算好；同一贴图连续调用会合批，换贴图先 flush，顺序不变。
## 没有原生批次时返回 false，调用方按原来的 draw_set_transform + draw_texture 逐张画。
func sprites(points: PackedVector2Array, colors: PackedColorArray, texture: Texture2D) -> bool:
	if _batch == null or _moved or points.size() < 4 or texture == null:
		return false
	_bind(texture)
	_batch.quads(points, colors, Vector2.ZERO, Vector2.ONE)
	return true


## 一组四边形（箭头/履带纹），colors 每 4 个一份（每张图一个颜色）。
func quads(points: PackedVector2Array, colors: PackedColorArray, section: String) -> bool:
	if _batch == null or _moved or points.size() < 4:
		return false
	var tile := _section(section)
	_bind(atlas["tex"])
	_batch.quads(points, colors, tile.position, tile.end)
	return true


## 一小组箭头（位置 + 方向 + 尺寸）：4 个角点在原生层展开。
func chevrons(points: PackedVector2Array, directions: PackedVector2Array,
		sizes: PackedFloat64Array, colors: PackedColorArray) -> bool:
	if _batch == null or _moved or points.is_empty():
		return false
	var tile := _section("chevron")
	_bind(atlas["tex"])
	_batch.chevrons(points, directions, sizes, colors, tile.position, tile.end)
	return true


## 音符条带：底光 + 色芯 + 白边（见 NoteBand.draw_merged）。
## 返回 false 表示没有原生批次（或宽度不在图集里），调用方按以前的方式逐次提交。
func band_merged(points: PackedVector2Array, core_width: float, edge_width: float,
		core_color: Color, edge_color: Color, glow_width: float, glow_color: Color,
		section: String = "note_edge") -> bool:
	if _batch == null or _moved or points.size() < 2:
		return false
	# 横截面是按当前缩放烘的固定列；宽度变了（Seek 的厚度动画）就只能走旧路径。
	if absf(float(atlas["width"].get(section, -1.0)) - edge_width) > 0.51:
		return false
	_bind(atlas["tex"])
	var white := _white()
	var uv := white.get_center()
	if glow_width > 0.0:
		_batch.polyline(points, glow_color, glow_width, false)
	_batch.band(points, core_width * 0.5, uv.x, uv.y, uv.y, core_color)
	var tile := _section(section)
	_batch.band(points, edge_width * 0.5, tile.get_center().x, tile.position.y, tile.end.y,
		edge_color)
	return true


## 一条横截面带（Hold 圆头条外沿等）：width 是全宽，和 NoteBand.draw 一致。
func section_band(points: PackedVector2Array, width: float, section: String,
		color: Color) -> bool:
	if _batch == null or _moved or points.size() < 2:
		return false
	var tile := _section(section)
	if section != "white" \
			and absf(float(atlas["width"].get(section, -1.0)) - width) > 0.51:
		return false
	_bind(atlas["tex"])
	_batch.band(points, width * 0.5, tile.get_center().x, tile.position.y, tile.end.y, color)
	return true


## 已建好的条带（Path 轨迹缓存）：v 从 0..1 重映射到图集图块的行区间。
func strip(band: Dictionary, section: String, color: Color) -> bool:
	if _batch == null or _moved:
		return false
	var tile := _section(section)
	_bind(atlas["tex"])
	_batch.strip(band["points"], band["uvs"], band["indices"], tile.get_center().x,
		tile.position.y, tile.end.y, color)
	return true


## 内外两条边已知的带（Hold 身体）：v 从内缘 0 到外缘 1。
func pairs(inner: PackedVector2Array, outer: PackedVector2Array, section: String,
		color: Color) -> bool:
	if _batch == null or _moved or inner.size() < 2 or outer.size() < 2:
		return false
	var tile := _section(section)
	_bind(atlas["tex"])
	_batch.pairs(inner, outer, tile.get_center().x, tile.position.y, tile.end.y, color)
	return true
