class_name DrawSink
extends RefCounted

## 一层的 2D 绘制汇总：按提交顺序把图元攒成一份几何，flush() 时一次
## canvas_item_add_triangle_array 提交。方法名和签名故意跟 CanvasItem.draw_* 一样，
## 因此一层里的绘制代码只把 canvas 换成 sink，字节不变。
##
## 原生 batch 不可用（旧库 / 平台没有预编译库）时 atlas 为空，每个方法直接转发给
## CanvasItem —— 和合批之前的逐条绘制完全相同，游戏不崩、画面不变。

var target: CanvasItem
var atlas: Dictionary = {}
var _tex: Texture2D = null
var _ops: Array = []
var _uv := Vector2(0.5, 0.5)
var _live := false
var _moved := false


static func create(canvas: CanvasItem, draw_atlas: Dictionary) -> DrawSink:
	var sink := DrawSink.new()
	sink.target = canvas
	sink._live = not draw_atlas.is_empty() and NativeDraw.draw_batch_available()
	if sink._live:
		sink.atlas = draw_atlas
		# 纯色图元（折线/圆/多边形）采样纯白图块的中心。
		sink._uv = (draw_atlas["tile"]["white"] as Rect2).get_center()
	return sink


## 一批几何一次提交。没有原生批次时是空操作（每个方法已经直接画过了）。
func flush() -> void:
	if _ops.is_empty():
		_tex = null
		return
	var batch := NativeDraw.draw_batch(_ops, _uv.x, _uv.y)
	_ops.clear()
	var tex := _tex
	_tex = null
	if batch.is_empty() or (batch["points"] as PackedVector2Array).is_empty():
		return
	RenderingServer.canvas_item_add_triangle_array(target.get_canvas_item(), batch["indices"],
		batch["points"], batch["colors"], batch["uvs"], [], [], tex.get_rid())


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


func draw_line(from: Vector2, to: Vector2, color: Color, width: float = -1.0,
		antialiased: bool = false) -> void:
	if not _live:
		target.draw_line(from, to, color, width, antialiased)
		return
	# 引擎的 draw_line 是同一个四边形（顶点顺序不同），顶点集合和颜色完全相同。
	draw_polyline(PackedVector2Array([from, to]), color, width, antialiased)


func draw_polyline(points: PackedVector2Array, color: Color, width: float = -1.0,
		antialiased: bool = false) -> void:
	if not _live:
		target.draw_polyline(points, color, width, antialiased)
		return
	if points.size() < 2:
		return
	_bind(atlas["tex"])
	_ops.append({"t": "poly", "p": points, "c": color, "w": width, "aa": antialiased})


func draw_polyline_colors(points: PackedVector2Array, colors: PackedColorArray,
		width: float = -1.0, antialiased: bool = false) -> void:
	if not _live:
		target.draw_polyline_colors(points, colors, width, antialiased)
		return
	if points.size() < 2:
		return
	_bind(atlas["tex"])
	_ops.append({"t": "polyc", "p": points, "c": colors, "w": width, "aa": antialiased})


func draw_circle(position: Vector2, radius: float, color: Color, filled: bool = true,
		width: float = -1.0, antialiased: bool = false) -> void:
	if not _live or not filled or width >= 0.0 or antialiased:
		flush()
		target.draw_circle(position, radius, color, filled, width, antialiased)
		return
	_bind(atlas["tex"])
	_ops.append({"t": "circle", "at": position, "r": radius, "c": color})


func draw_arc(center: Vector2, radius: float, start_angle: float, end_angle: float,
		point_count: int, color: Color, width: float = -1.0, antialiased: bool = false) -> void:
	if not _live:
		target.draw_arc(center, radius, start_angle, end_angle, point_count, color, width,
			antialiased)
		return
	_bind(atlas["tex"])
	_ops.append({"t": "arc", "at": center, "r": radius, "a0": start_angle, "a1": end_angle,
		"n": point_count, "w": width, "c": color, "aa": antialiased})


func draw_colored_polygon(points: PackedVector2Array, color: Color,
		uvs: PackedVector2Array = PackedVector2Array(), texture: Texture2D = null) -> void:
	if not _live or texture != null or not uvs.is_empty() or points.size() < 3:
		flush()
		target.draw_colored_polygon(points, color, uvs, texture)
		return
	_bind(atlas["tex"])
	_ops.append({"t": "polygon", "p": points, "c": color})


func draw_texture_rect(texture: Texture2D, rect: Rect2, tile: bool = false,
		modulate: Color = Color(1, 1, 1, 1), transpose: bool = false) -> void:
	if not _live or tile or transpose or _moved:
		flush()
		target.draw_texture_rect(texture, rect, tile, modulate, transpose)
		return
	var source: Rect2 = atlas["uv"].get(texture, Rect2(0, 0, 1, 1))
	if atlas["uv"].has(texture):
		_bind(atlas["tex"])
	else:
		_bind(texture)
	var from := rect.position
	var to := rect.end
	_ops.append({"t": "quad",
		"p": PackedVector2Array([from, Vector2(to.x, from.y), to, Vector2(from.x, to.y)]),
		"uv": PackedVector2Array([source.position, Vector2(source.end.x, source.position.y),
			source.end, Vector2(source.position.x, source.end.y)]),
		"c": modulate})


## 旋转/缩放过的贴图（Path 方向箭头、Seek 箭头）：交给引擎自己变换，顺序不变。
func draw_set_transform(position: Vector2, rotation: float = 0.0,
		scale: Vector2 = Vector2(1, 1)) -> void:
	flush()
	_moved = not (position == Vector2.ZERO and rotation == 0.0 and scale == Vector2.ONE)
	target.draw_set_transform(position, rotation, scale)


func draw_string(font: Font, pos: Vector2, text: String,
		alignment: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT, width: float = -1.0,
		font_size: int = 16, modulate: Color = Color(1, 1, 1, 1)) -> void:
	flush()
	target.draw_string(font, pos, text, alignment, width, font_size, modulate)


## 音符条带：底光 + 色芯 + 白边（见 NoteBand.draw_merged）。
## 返回 false 表示没有原生批次（或宽度不在图集里），调用方按以前的方式逐次提交。
func band_merged(points: PackedVector2Array, core_width: float, edge_width: float,
		core_color: Color, edge_color: Color, glow_width: float, glow_color: Color,
		section: String = "note_edge") -> bool:
	if not _live or points.size() < 2:
		return false
	# 横截面是按当前缩放烘的固定列；宽度变了（Seek 的厚度动画）就只能走旧路径。
	if absf(float(atlas["width"].get(section, -1.0)) - edge_width) > 0.51:
		return false
	_bind(atlas["tex"])
	var white := _white()
	var uv := Vector2(white.get_center().x, white.get_center().y)
	if glow_width > 0.0:
		_ops.append({"t": "poly", "p": points, "c": glow_color, "w": glow_width, "aa": false})
	_ops.append({"t": "band", "p": points, "half": core_width * 0.5, "vm": uv.y, "vp": uv.y,
		"u": uv.x, "c": core_color})
	var tile := _section(section)
	_ops.append({"t": "band", "p": points, "half": edge_width * 0.5, "vm": tile.position.y,
		"vp": tile.end.y, "u": tile.get_center().x, "c": edge_color})
	return true


## 一条横截面带（Hold 圆头条外沿等）：width 是全宽，和 NoteBand.draw 一致。
func section_band(points: PackedVector2Array, width: float, section: String,
		color: Color) -> bool:
	if not _live or points.size() < 2:
		return false
	var tile := _section(section)
	if section != "white" \
			and absf(float(atlas["width"].get(section, -1.0)) - width) > 0.51:
		return false
	_bind(atlas["tex"])
	_ops.append({"t": "band", "p": points, "half": width * 0.5, "vm": tile.position.y,
		"vp": tile.end.y, "u": tile.get_center().x, "c": color})
	return true


## 已建好的条带（Path 轨迹缓存）：v 从 0..1 重映射到图集图块的行区间。
func strip(band: Dictionary, section: String, color: Color) -> bool:
	if not _live:
		return false
	var tile := _section(section)
	_bind(atlas["tex"])
	_ops.append({"t": "strip", "p": band["points"], "uvs": band["uvs"], "i": band["indices"],
		"u": tile.get_center().x, "vm": tile.position.y, "vp": tile.end.y, "c": color})
	return true


## 内外两条边已知的带（Hold 身体）：v 从内缘 0 到外缘 1。
func pairs(inner: PackedVector2Array, outer: PackedVector2Array, section: String,
		color: Color) -> bool:
	if not _live or inner.size() < 2 or outer.size() < 2:
		return false
	var tile := _section(section)
	_bind(atlas["tex"])
	_ops.append({"t": "pairs", "a": inner, "b": outer, "u": tile.get_center().x,
		"vm": tile.position.y, "vp": tile.end.y, "c": color})
	return true


## 一组四边形（箭头/履带纹），colors 每 4 个一份（每张图一个颜色）。
func quads(points: PackedVector2Array, colors: PackedColorArray, section: String) -> bool:
	if not _live or points.size() < 4:
		return false
	var tile := _section(section)
	_bind(atlas["tex"])
	_ops.append({"t": "quads", "p": points, "c": colors,
		"uvmin": tile.position, "uvmax": tile.end})
	return true
