class_name DrawSink
extends RefCounted

## 一批文字只排一次版：`draw_string` 每次都重新排版（200 个关键帧标签实测 0.68ms/帧）。
## 同一串文字按（字体, 字号, 对齐, 宽度）缓存成 TextLine，之后直接提交已排好的行。
## 字形、位置与 draw_string 逐像素相同：draw_string 就是「建 TextLine → 按基线摆 → draw」，
## 而 TextLine.draw 的 pos 是行顶，所以这里减去这一行的 ascent（= 引擎内部那一步）。
## 文字变了（拖动的关键帧、跳秒数）只是这一条重排，其余照常命中。
class LabelCache:
	extends RefCounted
	var _fonts: Dictionary = {}
	var _count := 0

	func draw(canvas: CanvasItem, font: Font, pos: Vector2, text: String, font_size: int,
			color: Color, alignment: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT,
			width: float = -1.0) -> void:
		var font_key := font.get_instance_id()
		var by_size: Dictionary = _fonts.get(font_key, {})
		var by_align: Dictionary = by_size.get(font_size, {})
		var by_width: Dictionary = by_align.get(alignment, {})
		var by_key: Dictionary = by_width.get(width, {})
		var key := text
		var entry: Array = by_key.get(key, [])
		var line: TextLine
		var ascent: float
		if entry.is_empty():
			if _count > 2048:
				_fonts.clear()
				by_size.clear()
				by_align.clear()
				by_width.clear()
				by_key.clear()
				_count = 0
			line = TextLine.new()
			# 语言/宽度/对齐必须和 draw_string 内部一致：CJK 的排版宽度跟语言有关，
			# 差一点就会让最后一个字被裁掉。宽度/对齐变了要另排一份，不能共用。
			# draw_string 建 TextLine 时会设 OVERRUN_TRIM_CHAR（按宽度裁掉放不下的字）。
			line.text_overrun_behavior = TextServer.OVERRUN_TRIM_CHAR
			line.add_string(text, font, font_size, TranslationServer.get_tool_locale())
			line.width = width
			line.alignment = alignment
			ascent = line.get_line_ascent()
			by_key[key] = [line, ascent]
			by_width[width] = by_key
			by_align[alignment] = by_width
			by_size[font_size] = by_align
			_fonts[font_key] = by_size
			_count += 1
		else:
			line = entry[0]
			ascent = entry[1]
		line.draw(canvas.get_canvas_item(), pos - Vector2(0.0, ascent), color)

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
var _white_uv := Vector2(0.5, 0.0)
var _xform := Transform2D.IDENTITY
var _moved := false


static func create(canvas: CanvasItem, draw_atlas: Dictionary) -> DrawSink:
	var sink := DrawSink.new()
	sink.target = canvas
	sink._batch = null if draw_atlas.is_empty() else NativeDraw.new_batch()
	if sink._batch != null:
		sink.atlas = draw_atlas
		# 纯色图元（折线/圆/多边形）采样纯白图块的中心。
		# 原生 submit/clear 会把 UV 重置成 (0.5,0)，每次 flush 后都要补回来，
		# 否则后续 star/polyline_stack 会采到图集里的透明纹素。
		sink._white_uv = (draw_atlas["tile"]["white"] as Rect2).get_center()
		sink._restore_white_uv()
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
		_restore_white_uv()
		return
	_batch.submit(target.get_canvas_item(), tex.get_rid())
	_restore_white_uv()


func _restore_white_uv() -> void:
	if _batch != null:
		_batch.set_white_uv(_white_uv.x, _white_uv.y)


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


## 一批带独立 UV 的贴图四边形（故事板图集）：points/colors/uvs 每 4 个一张。
func quads_uv(points: PackedVector2Array, colors: PackedColorArray,
		uvs: PackedVector2Array, texture: Texture2D) -> bool:
	if _batch == null or _moved or points.size() < 4 or texture == null:
		return false
	_bind(texture)
	_batch.quads_uv(points, colors, uvs, texture.get_rid())
	return true


## 一段共用同一 UV 矩形的贴图四边形（uv4 一张的四个角）。
func quads_uv_rect(points: PackedVector2Array, colors: PackedColorArray,
		uv4: PackedVector2Array, texture: Texture2D) -> bool:
	if _batch == null or _moved or points.size() < 4 or uv4.size() < 4 or texture == null:
		return false
	_bind(texture)
	_batch.quads_uv_rect(points, colors, uv4, texture.get_rid())
	return true


## 一组四边形（箭头/履带纹），colors 每 4 个一份（每张图一个颜色）。
func quads(points: PackedVector2Array, colors: PackedColorArray, section: String) -> bool:
	if _batch == null or _moved or points.size() < 4:
		return false
	var tile := _section(section)
	_bind(atlas["tex"])
	_batch.quads(points, colors, tile.position, tile.end)
	return true


## 一层四边形按“每组一种颜色”提交（counts/colors 每组一项）。
func quads_spans(points: PackedVector2Array, counts: PackedInt32Array,
		colors: PackedColorArray, section: String) -> bool:
	if _batch == null or _moved or points.size() < 4 or counts.is_empty():
		return false
	var tile := _section(section)
	_bind(atlas["tex"])
	_batch.quads_spans(points, counts, colors, tile.position, tile.end)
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


## 整层条带：每段从 points 直接建 strip（不再传 uvs/indices）。
## offsets 是每段起止；halves/colors/us 逐段对应。
func band_runs(points: PackedVector2Array, offsets: PackedInt32Array,
		halves: PackedFloat64Array, colors: PackedColorArray, us: PackedFloat64Array,
		vms: PackedFloat64Array, vps: PackedFloat64Array) -> bool:
	if _batch == null or _moved or points.is_empty() or offsets.size() < 2:
		return false
	_bind(atlas["tex"])
	_batch.band_runs(points, offsets, halves, colors, us, vms, vps)
	return true


## band_merged 的整层版：每段一条可选底光 + 色芯 + 白边。
func band_merged_runs(points: PackedVector2Array, offsets: PackedInt32Array,
		core_halves: PackedFloat64Array, edge_halves: PackedFloat64Array,
		core_colors: PackedColorArray, edge_colors: PackedColorArray,
		glow_widths: PackedFloat64Array, glow_colors: PackedColorArray,
		core_u: float, core_v: float, edge_u: float, edge_vm: float,
		edge_vp: float) -> bool:
	if _batch == null or _moved or points.is_empty() or offsets.size() < 2:
		return false
	_bind(atlas["tex"])
	_batch.band_merged_runs(points, offsets, core_halves, edge_halves, core_colors,
		edge_colors, glow_widths, glow_colors, core_u, core_v, edge_u, edge_vm, edge_vp)
	return true


## 整层内外成对条带（Hold 身体）：每段 inner/outer 点数相同。
func pairs_runs(inner: PackedVector2Array, inner_offsets: PackedInt32Array,
		outer: PackedVector2Array, outer_offsets: PackedInt32Array,
		colors: PackedColorArray, section: String) -> bool:
	if _batch == null or _moved or inner.is_empty() or outer.is_empty():
		return false
	if inner_offsets.size() < 2 or inner_offsets.size() != outer_offsets.size():
		return false
	var tile := _section(section)
	_bind(atlas["tex"])
	_batch.pairs_runs(inner, inner_offsets, outer, outer_offsets, colors,
		tile.get_center().x, tile.position.y, tile.end.y)
	return true


## 整层折线：offsets 是每条折线的起止，宽度/颜色逐条对应。
func polylines_runs(points: PackedVector2Array, offsets: PackedInt32Array,
		widths: PackedFloat64Array, colors: PackedColorArray, antialiased: bool) -> bool:
	if _batch == null or _moved or points.is_empty() or offsets.size() < 2:
		return false
	_bind(atlas["tex"])
	_batch.polylines_runs(points, offsets, widths, colors, antialiased)
	return true


## 整层线段（每 2 个点一条）。
func lines(points: PackedVector2Array, widths: PackedFloat64Array,
		colors: PackedColorArray) -> bool:
	if points.size() < 2:
		return false
	if _batch == null or _moved:
		if _moved:
			_forward_transformed(func() -> void:
				for i in points.size() / 2:
					target.draw_line(points[i * 2], points[i * 2 + 1],
						colors[mini(i, colors.size() - 1)], widths[mini(i, widths.size() - 1)], false))
		else:
			for i in points.size() / 2:
				target.draw_line(points[i * 2], points[i * 2 + 1],
					colors[mini(i, colors.size() - 1)], widths[mini(i, widths.size() - 1)], false)
		return true
	_bind(atlas["tex"])
	_batch.lines(points, widths, colors)
	return true


## 整层圆弧（每项中心/半径/起止角/段数/宽度/颜色）。
func arcs(centers: PackedVector2Array, radii: PackedFloat64Array,
		starts: PackedFloat64Array, ends: PackedFloat64Array, counts: PackedInt32Array,
		widths: PackedFloat64Array, colors: PackedColorArray,
		antialiased: bool) -> bool:
	if centers.is_empty():
		return false
	if _batch == null or _moved:
		var draw := func() -> void:
			for i in centers.size():
				target.draw_arc(centers[i], radii[mini(i, radii.size() - 1)],
					starts[mini(i, starts.size() - 1)], ends[mini(i, ends.size() - 1)],
					counts[mini(i, counts.size() - 1)], colors[mini(i, colors.size() - 1)],
					widths[mini(i, widths.size() - 1)], antialiased)
		if _moved:
			_forward_transformed(draw)
		else:
			draw.call()
		return true
	_bind(atlas["tex"])
	_batch.arcs(centers, radii, starts, ends, counts, widths, colors, antialiased)
	return true


## Path 星头：三层五角星 + 中心圆，一次追加。
func star(point: Vector2, radius: float, color: Color, alpha: float) -> bool:
	if _batch == null or _moved or radius <= 0.0:
		return false
	_bind(atlas["tex"])
	_batch.star(point, radius, color, alpha)
	return true


## 一整层 Hold 身体：成对条带 + 外/内弧线 + 两侧径向边，一次提交。
func hold_body_layer(inner: PackedVector2Array, inner_offsets: PackedInt32Array,
		outer: PackedVector2Array, outer_offsets: PackedInt32Array,
		body_colors: PackedColorArray, outer_white: PackedColorArray,
		outer_tint: PackedColorArray, inner_tint: PackedColorArray,
		inner_white: PackedColorArray, edge_colors: PackedColorArray,
		has_tail: PackedByteArray, has_edge: PackedByteArray, section: String) -> bool:
	if _batch == null or _moved or inner_offsets.size() < 2 or outer_offsets.size() < 2:
		return false
	var tile := _section(section)
	_bind(atlas["tex"])
	_batch.hold_body_layer(inner, inner_offsets, outer, outer_offsets, body_colors,
		outer_white, outer_tint, inner_tint, inner_white, edge_colors, has_tail, has_edge,
		tile.get_center().x, tile.position.y, tile.end.y)
	return true


## 一整层 Hold 头/尾：高亮线 + 白边/色芯 + 两端盘环 + 上沿高光。
func hold_cap_layer(a: PackedVector2Array, b: PackedVector2Array,
		fades: PackedFloat64Array, tints: PackedColorArray, highlight: PackedByteArray,
		band_w: float, outer_w: float, ns: float) -> bool:
	if _batch == null or _moved or a.is_empty():
		return false
	var atlas_data := {
		"hold_cap": _section("hold_cap"),
		"white": _white().get_center(),
		"dot_core": _section("dot_core"),
		"ring_line": _section("ring_line"),
	}
	_bind(atlas["tex"])
	_batch.hold_cap_layer(a, b, fades, tints, highlight, band_w, outer_w, ns, atlas_data)
	return true


## 整层音符：采样条带 + 菱形；返回需要 MultiMesh 提交的圆头参数。
func note_layer(ring: PackedVector2Array, gaps: PackedByteArray, starts: PackedFloat64Array,
		spans: PackedFloat64Array, steps: PackedInt32Array, scales: PackedFloat64Array,
		kinds: PackedInt32Array, tints: PackedColorArray, alphas: PackedFloat64Array,
		link_a: PackedVector2Array, link_b: PackedVector2Array,
		partner_alphas: PackedFloat64Array, core_half: float, edge_half: float,
		band_width: float, glow: float, glow_mul: float, white_u: float, white_v: float,
		edge_u: float, edge_v0: float, edge_v1: float, link_width: float, cap_scale: float,
		glyphs: Dictionary, ring_transform: Transform3D, camera_transform: Transform3D,
		projection: Projection, viewport_size: Vector2) -> Dictionary:
	if _batch == null or _moved or starts.is_empty():
		return {}
	_bind(atlas["tex"])
	return _batch.note_layer(ring, gaps, starts, spans, steps, scales, kinds, tints, alphas,
		link_a, link_b, partner_alphas, core_half, edge_half, band_width, glow, glow_mul,
		white_u, white_v, edge_u, edge_v0, edge_v1, link_width, cap_scale, glyphs,
		ring_transform, camera_transform, projection, viewport_size)


## 一层的命中爆点（Tap/Hold）：整条胶囊 + 三圈端点 + 中心点 + 白闪。
func pops_layer(points: PackedVector2Array, offsets: PackedInt32Array,
		centers: PackedVector2Array, ages: PackedFloat64Array, secs: PackedFloat64Array,
		widths: PackedFloat64Array, caps: PackedFloat64Array, colors: PackedColorArray,
		scale_max: float, flash_sec: float) -> bool:
	if _batch == null or _moved or points.is_empty() or offsets.size() < 2:
		return false
	_bind(atlas["tex"])
	_batch.pops_layer(points, offsets, centers, ages, secs, widths, caps, colors, scale_max,
		flash_sec)
	return true


## 当前图集里某段的 u 中心 / v 区间（整层条带调用方取采样列）。
func section_u(section: String) -> float:
	return _section(section).get_center().x


func section_v(section: String) -> Vector2:
	var tile := _section(section)
	return Vector2(tile.position.y, tile.end.y)


func white_uv() -> Vector2:
	return _white().get_center()


## 内外两条边已知的带（Hold 身体）：v 从内缘 0 到外缘 1。
func pairs(inner: PackedVector2Array, outer: PackedVector2Array, section: String,
		color: Color) -> bool:
	if _batch == null or _moved or inner.size() < 2 or outer.size() < 2:
		return false
	var tile := _section(section)
	_bind(atlas["tex"])
	_batch.pairs(inner, outer, tile.get_center().x, tile.position.y, tile.end.y, color)
	return true
