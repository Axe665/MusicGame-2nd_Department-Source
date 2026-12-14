class_name NoteSkin
extends RefCounted

## 音符贴图提供者：先把现在的程序化外观烘成纹理，绘制全部走贴图。
## 以后做皮肤时，同一份纹理名换成 PNG 即可（白色/灰度 + alpha，绘制时用颜色染色）。

const BAND_H := 64
const TEX := 64

static var _cache := {}
static var _white: ImageTexture


static func white() -> Texture2D:
	if _white == null:
		var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		image.fill(Color.WHITE)
		_white = ImageTexture.create_from_image(image)
	return _white


## 条带横截面：白边 + 透明核心（核心单独用色块画）+ 高光。
## 按实际宽度烘焙，保证核心宽度与白边位置对得上；外沿就是带宽本身。
## 外沿高度由 band_outer() 给绘制侧，两边必须用同一个值。
static func band_outer(_skin: Dictionary, width: float) -> float:
	return width


static func band_edge(skin: Dictionary, width: float) -> Texture2D:
	var id := String(skin.get("id", "sticker"))
	var key := "band:%s:%d:%d" % [id, roundi(width * 2.0), roundi(float(skin["gloss"]) * 8.0)]
	if _cache.has(key):
		return _cache[key]
	var gloss := float(skin["gloss"])
	# 外沿就是带宽：原来的黑色外圈已经去掉，只留白边和色芯。
	var half := band_outer(skin, width) * 0.5
	var core_half := maxf(3.0, width * 0.62) * 0.5
	var gloss_half := maxf(1.5, width * 0.16) * 0.5
	var img := Image.create(1, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		var v := (float(y) + 0.5) / float(BAND_H) * 2.0 - 1.0
		var d := absf(v) * half
		var color := Color(0, 0, 0, 0)
		if d <= gloss_half:
			color = Color(1, 1, 0.94, 0.34 * gloss)
		elif d <= core_half:
			color = Color(1, 1, 1, 0.0)
		elif d <= half:
			color = Color(1, 1, 1, 0.92)
		img.set_pixel(0, y, color)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## 柔光/阴影/核心都用同一张 1×1 白图染色，这里只保留入口，方便以后换纹理。
static func band_core() -> Texture2D:
	return white()


## 色芯 + 白边合批用的图集：按列拼，不按行拼——横截面的 64 行和 v=0..1 都保持原样，## 所以白边每个像素采样到的纹素和单独一张 1×64 贴图逐位相同（按行拼会多出半纹素偏差）。
## 0..3 列纯白（色芯/底光），4..7 列是 band_edge 的横截面。
## 返回 [texture, core_u, edge_u]：u 取各自列的中心，v 不变。
const ATLAS_COLS := 8
const ATLAS_WHITE_COLS := 4


static func band_atlas(skin: Dictionary, width: float) -> Array:
	var id := String(skin.get("id", "sticker"))
	var key := "atlas:%s:%d:%d" % [id, roundi(width * 2.0), roundi(float(skin["gloss"]) * 8.0)]
	if _cache.has(key):
		return _cache[key]
	var edge := band_edge(skin, width).get_image()
	var img := Image.create(ATLAS_COLS, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		var section := edge.get_pixel(0, y)
		for x in ATLAS_WHITE_COLS:
			img.set_pixel(x, y, Color(1, 1, 1, 1))
		for x in range(ATLAS_WHITE_COLS, ATLAS_COLS):
			img.set_pixel(x, y, section)
	var tex := ImageTexture.create_from_image(img)
	# 列 1 和列 5 的纹素中心。
	var out := [tex, 1.5 / float(ATLAS_COLS), (float(ATLAS_WHITE_COLS) + 1.5) / float(ATLAS_COLS)]
	_cache[key] = out
	return out


# ── 合批图集（一层一次提交用） ─────────────────────────────────────
# 一层 2D 几何要合成一个 triangle array 就只能用一张贴图。这里把横截面（1×64，按列
# 铺满 64 列，u 取列中心）和字形（64×64 或 18×18 的菱形）并排放在一张 64 行高的图里。
# 每个图块**底部对齐**、四周各补一圈复制纹素（上、左、右各 1 纹素；h=64 的图块没有上边
# 因为图块本身就贴着图集上沿），所以：
#   - v 区间映射到该图块自己的行：v0=(64-h)/64、v1=1，采样行和单独一张 h 行贴图逐位相同，
#     越过边界的采样采到的是复制纹素，等于 clamp；
#   - 横向按整数纹素偏移，u 区间同样逐纹素对齐。
# 因此图集采样逐像素不变。
const DRAW_TILE := 64


static func draw_atlas(skin: Dictionary, widths: Dictionary) -> Dictionary:
	var note_w := float(widths.get("note", 18.0))
	var path_w := float(widths.get("path", 12.0))
	var hold_w := float(widths.get("hold", 16.0))
	var anchor_r := float(widths.get("anchor", 9.0))
	var bell_r := float(widths.get("bell", anchor_r))
	var key := "atlas2:%s:%d:%d:%d:%d:%d" % [String(skin.get("id", "sticker")),
		roundi(note_w * 2.0), roundi(path_w * 2.0), roundi(hold_w * 2.0), roundi(anchor_r * 2.0),
		roundi(bell_r * 2.0)]
	if _cache.has(key):
		return _cache[key]
	var dot := dot_core()
	var ring := ring_line()
	var soft := soft_dot()
	var ball := path_ball_base()
	var ball_ring := path_ball_ring()
	var arrow := path_arrow()
	var mark := chevron()
	var diamond := diamond_fill(anchor_r * 0.40)
	var shell := diamond_shell(anchor_r)
	var diamond_b := diamond_fill(bell_r * 0.40)
	var shell_b := diamond_shell(bell_r)
	var note_tex := band_edge(skin, note_w)
	var path_tex := path_edge(path_w)
	var hold_tex := hold_gradient()
	var cap_tex := hold_cap_edge(hold_w, 0.0)
	var limit_in := limit_body_inner()
	var limit_out := limit_body_outer()
	var tiles := [
		["white", _solid_tile(), null],
		["note_edge", _section_tile(note_tex), note_tex],
		["path_edge", _section_tile(path_tex), path_tex],
		["hold_grad", _section_tile(hold_tex), hold_tex],
		["hold_cap", _section_tile(cap_tex), cap_tex],
		["limit_inner", _section_tile(limit_in), limit_in],
		["limit_outer", _section_tile(limit_out), limit_out],
		["dot_core", dot.get_image(), dot],
		["ring_line", ring.get_image(), ring],
		["soft_dot", soft.get_image(), soft],
		["path_ball_base", ball.get_image(), ball],
		["path_ball_ring", ball_ring.get_image(), ball_ring],
		["path_arrow", arrow.get_image(), arrow],
		["chevron", mark.get_image(), mark],
		["diamond_fill", diamond.get_image(), diamond],
		["diamond_shell", shell.get_image(), shell],
		["diamond_fill_bell", diamond_b.get_image(), diamond_b],
		["diamond_shell_bell", shell_b.get_image(), shell_b],
	]
	var atlas_w := 1
	for entry in tiles:
		atlas_w += (entry[1] as Image).get_width() + 2
	var img := Image.create(atlas_w, DRAW_TILE, false, Image.FORMAT_RGBA8)
	var inv_w := 1.0 / float(atlas_w)
	var uv := {}
	var tile := {}
	var x := 1
	for entry in tiles:
		var block: Image = entry[1]
		var w := block.get_width()
		var h := block.get_height()
		var y := DRAW_TILE - h
		img.blit_rect(block, Rect2i(0, 0, w, h), Vector2i(x, y))
		img.blit_rect(block, Rect2i(0, 0, 1, h), Vector2i(x - 1, y))
		img.blit_rect(block, Rect2i(w - 1, 0, 1, h), Vector2i(x + w, y))
		if y > 0:
			img.blit_rect(block, Rect2i(0, 0, w, 1), Vector2i(x, y - 1))
			img.set_pixel(x - 1, y - 1, block.get_pixel(0, 0))
			img.set_pixel(x + w, y - 1, block.get_pixel(w - 1, 0))
		var rect := Rect2(float(x) * inv_w, float(y) / float(DRAW_TILE), float(w) * inv_w,
			float(h) / float(DRAW_TILE))
		tile[entry[0]] = rect
		if entry[2] != null:
			uv[entry[2]] = rect
		x += w + 2
	var tex := ImageTexture.create_from_image(img)
	var out := {"tex": tex, "tile": tile, "uv": uv,
		"width": {"note_edge": note_w, "path_edge": path_w, "hold_cap": hold_w}}
	_cache[key] = out
	return out


static func _solid_tile() -> Image:
	var img := Image.create(DRAW_TILE, DRAW_TILE, false, Image.FORMAT_RGBA8)
	img.fill(Color(1, 1, 1, 1))
	return img


## 1×64 横截面铺成 64×64（每一列相同）：u 取列中心时采样和单列贴图一致，v 仍是 0..1。
static func _section_tile(texture: Texture2D) -> Image:
	var column := texture.get_image()
	var img := Image.create(DRAW_TILE, DRAW_TILE, false, Image.FORMAT_RGBA8)
	for x in DRAW_TILE:
		img.blit_rect(column, Rect2i(0, 0, 1, BAND_H), Vector2i(x, 0))
	return img


# ── 静态字形 ─────────────────────────────────────────────────────
# 全部按半径烘成白色/灰度 + alpha，绘制时用颜色染色；以后皮肤换同名 PNG 即可。

static func _unit_star() -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in 10:
		var angle := -PI * 0.5 + TAU * float(i) / 10.0
		var radius := 1.0 if i % 2 == 0 else 0.45
		points.append(Vector2(cos(angle), sin(angle)) * radius)
	return points


static func _unit_diamond() -> PackedVector2Array:
	return PackedVector2Array([Vector2(0, -1), Vector2(1, 0), Vector2(0, 1), Vector2(-1, 0)])


static func _unit_hex() -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in 6:
		var angle := -PI * 0.5 + TAU * float(i) / 6.0
		points.append(Vector2(cos(angle), sin(angle)))
	return points


static func _scaled(poly: PackedVector2Array, factor: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	points.resize(poly.size())
	for i in poly.size():
		points[i] = poly[i] * factor
	return points


static func _polyline_distance(point: Vector2, poly: PackedVector2Array, closed: bool) -> float:
	var best := INF
	var count := poly.size()
	var last := count if closed else count - 1
	for i in last:
		var a := poly[i]
		var b := poly[(i + 1) % count]
		var closest := Geometry2D.get_closest_point_to_segment(point, a, b)
		best = minf(best, point.distance_to(closest))
	return best


static func _bake(size: int, key: String, sampler: Callable) -> Texture2D:
	if _cache.has(key):
		return _cache[key]
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := float(size) * 0.5
	var scale := center - 1.0
	const SUB := 2
	for y in size:
		for x in size:
			var r := 0.0
			var g := 0.0
			var b := 0.0
			var a := 0.0
			for sy in SUB:
				for sx in SUB:
					var p := Vector2(float(x) + (float(sx) + 0.5) / float(SUB),
						float(y) + (float(sy) + 0.5) / float(SUB))
					var color: Color = sampler.call((p - Vector2(center, center)) / scale)
					var ca := color.a
					r += color.r * ca
					g += color.g * ca
					b += color.b * ca
					a += ca
			var n := float(SUB * SUB)
			if a <= 0.0001:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
			else:
				img.set_pixel(x, y, Color(r / a, g / a, b / a, a / n))
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


static func _glyph_size(radius: float, extra: float) -> int:
	return maxi(8, int(ceil((radius + extra) * 2.0 + 2.0)))


## 半径落到 2px 桶：贴图只烘一次，绘制时按桶大小贴，避免每帧新半径都重烘。
static func _snap(radius: float) -> float:
	return maxf(3.0, roundf(radius * 0.5) * 2.0)


static func star_fill(radius: float) -> Texture2D:
	radius = _snap(radius)
	var key := "star_fill:%d" % roundi(radius * 2.0)
	return _bake(_glyph_size(radius, 1.0), key, func(u: Vector2) -> Color:
		return Color(1, 1, 1, 1) if Geometry2D.is_point_in_polygon(u, _unit_star()) else Color(0, 0, 0, 0))


static func star_shell(radius: float) -> Texture2D:
	radius = _snap(radius)
	var key := "star_shell:%d" % roundi(radius * 2.0)
	var outer := _scaled(_unit_star(), 1.0 + 3.6 / radius)
	var middle := _scaled(_unit_star(), 1.0 + 1.2 / radius)
	var core := _unit_star()
	return _bake(_glyph_size(radius, 5.0), key, func(u: Vector2) -> Color:
		if not Geometry2D.is_point_in_polygon(u, outer):
			return Color(0, 0, 0, 0)
		if Geometry2D.is_point_in_polygon(u, core):
			if u.length() <= 0.24:
				return Color(0, 0, 0, 0.82)
			if _polyline_distance(u, core, true) * radius <= 0.7:
				return Color(0.07, 0.08, 0.09, 1.0)
			return Color(0, 0, 0, 0)
		if not Geometry2D.is_point_in_polygon(u, middle):
			return Color(0, 0, 0, 0.68)
		return Color(1, 1, 1, 0.96))


## 编辑器时间轴用的细线星形（只描边 + 中心点）。
static func star_outline(radius: float) -> Texture2D:
	radius = _snap(radius)
	var key := "star_line:%d" % roundi(radius * 2.0)
	var core := _unit_star()
	return _bake(_glyph_size(radius, 2.0), key, func(u: Vector2) -> Color:
		if u.length() <= 1.8 / radius:
			return Color(1, 1, 1, 1)
		return Color(1, 1, 1, 1) if _polyline_distance(u, core, true) * radius <= 1.0 else Color(0, 0, 0, 0))


static func diamond_fill(radius: float) -> Texture2D:
	radius = _snap(radius)
	var key := "diamond_fill:%d" % roundi(radius * 2.0)
	var core := _unit_diamond()
	return _bake(_glyph_size(radius, 1.0), key, func(u: Vector2) -> Color:
		return Color(1, 1, 1, 1) if Geometry2D.is_point_in_polygon(u, core) else Color(0, 0, 0, 0))


static func diamond_shell(radius: float) -> Texture2D:
	radius = _snap(radius)
	var key := "diamond_shell:%d" % roundi(radius * 2.0)
	var outer := _unit_diamond()
	var white := _scaled(_unit_diamond(), 0.78)
	var core := _scaled(_unit_diamond(), 0.40)
	return _bake(_glyph_size(radius, 3.0), key, func(u: Vector2) -> Color:
		if Geometry2D.is_point_in_polygon(u, core):
			return Color(0, 0, 0, 0)
		if Geometry2D.is_point_in_polygon(u, white):
			return Color(1, 1, 1, 0.96)
		if Geometry2D.is_point_in_polygon(u, outer):
			return Color(0, 0, 0, 0.62)
		return Color(0, 0, 0, 0))


static func diamond_outline(radius: float) -> Texture2D:
	radius = _snap(radius)
	var key := "diamond_line:%d" % roundi(radius * 2.0)
	var core := _unit_diamond()
	return _bake(_glyph_size(radius, 2.0), key, func(u: Vector2) -> Color:
		if u.length() <= 2.0 / radius:
			return Color(1, 1, 1, 1)
		return Color(1, 1, 1, 1) if _polyline_distance(u, core, true) * radius <= 1.0 else Color(0, 0, 0, 0))


static func hex_fill(radius: float) -> Texture2D:
	radius = _snap(radius)
	var key := "hex_fill:%d" % roundi(radius * 2.0)
	var core := _unit_hex()
	return _bake(_glyph_size(radius, 1.0), key, func(u: Vector2) -> Color:
		return Color(1, 1, 1, 1) if Geometry2D.is_point_in_polygon(u, core) else Color(0, 0, 0, 0))


## 预览里的圆角金头：黑圆底 + 白六边形描边 + 深色中心 + 白点；六边形内部透明，让色块透出。
static func hex_shell(radius: float, center_color: Color, dot_color: Color) -> Texture2D:
	radius = _snap(radius)
	var key := "hex_shell:%d:%s:%s" % [roundi(radius * 2.0), center_color.to_html(), dot_color.to_html()]
	var core := _unit_hex()
	return _bake(_glyph_size(radius, 4.0), key, func(u: Vector2) -> Color:
		if u.length() <= 0.20:
			return dot_color
		if u.length() <= 0.34:
			return center_color
		if Geometry2D.is_point_in_polygon(u, core):
			if _polyline_distance(u, core, true) * radius <= 1.3:
				return Color(1, 1, 1, 0.96)
			return Color(0, 0, 0, 0)
		return Color(0, 0, 0, 0.62) if u.length() <= 1.0 + 3.0 / radius else Color(0, 0, 0, 0))


## 编辑器时间轴的六边形：只留深色描边和中心点，填充色由绘制时染色。
static func hex_outline(radius: float, line_color: Color) -> Texture2D:
	radius = _snap(radius)
	var key := "hex_line:%d:%s" % [roundi(radius * 2.0), line_color.to_html()]
	var core := _unit_hex()
	return _bake(_glyph_size(radius, 2.0), key, func(u: Vector2) -> Color:
		if u.length() <= 0.35:
			return line_color
		if Geometry2D.is_point_in_polygon(u, core):
			return line_color if _polyline_distance(u, core, true) * radius <= 0.75 else Color(0, 0, 0, 0)
		return Color(0, 0, 0, 0))


# ── 条带 / 轨迹 / 红区用的整段纹理 ─────────────────────────────
# 全部白色 + alpha，绘制时用顶点色染色；以后皮肤换同名 PNG 即可。

## Hold 身体：从内缘 0.07 到外缘 0.42 的透明度渐变（世界计划式，内暗外亮）。
static func hold_gradient() -> Texture2D:
	if _cache.has("hold_gradient"):
		return _cache["hold_gradient"]
	var img := Image.create(1, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		var v := float(y) / float(BAND_H - 1)
		img.set_pixel(0, y, Color(1, 1, 1, lerpf(0.07, 0.42, v)))
	var tex := ImageTexture.create_from_image(img)
	_cache["hold_gradient"] = tex
	return tex


## Path 轨迹：黑描边 + 透明核心（轨迹色单独用染色条画）。
static func path_edge(width: float) -> Texture2D:
	var key := "path_edge:%d" % roundi(width * 2.0)
	if _cache.has(key):
		return _cache[key]
	var half := width * 0.5
	var core_half := half - 2.0
	var img := Image.create(1, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		var v := (float(y) + 0.5) / float(BAND_H) * 2.0 - 1.0
		var d := absf(v) * half
		img.set_pixel(0, y, Color(0, 0, 0, 0.0) if d <= core_half else Color(0, 0, 0, 0.55))
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## 轨迹/履带的方向箭头（V 形），tip 朝 +x，单位框 [-1,1]。
static func chevron() -> Texture2D:
	return _bake(64, "chevron", func(u: Vector2) -> Color:
		var v := PackedVector2Array([Vector2(-1.0, 0.80), Vector2(0.12, 0.0), Vector2(-1.0, -0.80)])
		var d := _polyline_distance(u, v, false)
		return Color(1, 1, 1, 1.0 - smoothstep(0.26, 0.33, d)))


## Seek 箭头的壳：tip 在原点，箭尾到 (-1, ±0.42)；黑边 + 白边，空心给主题色。
static func seek_arrow() -> Texture2D:
	if _cache.has("seek_arrow"):
		return _cache["seek_arrow"]
	var shape := PackedVector2Array([
		Vector2(0.0, 0.0), Vector2(-1.0, 0.42), Vector2(-1.0, 0.218),
		Vector2(-0.58, 0.0), Vector2(-1.0, -0.218), Vector2(-1.0, -0.42),
	])
	var centre := Vector2.ZERO
	for p in shape:
		centre += p
	centre /= float(shape.size())
	var outer := _scaled_about(shape, centre, 1.0)
	var white := _scaled_about(shape, centre, 0.88)
	var core := _scaled_about(shape, centre, 0.70)
	var tex := _bake(64, "seek_arrow", func(u: Vector2) -> Color:
		if Geometry2D.is_point_in_polygon(u, outer):
			if Geometry2D.is_point_in_polygon(u, white):
				return Color(0, 0, 0, 0) if Geometry2D.is_point_in_polygon(u, core) else Color(1, 1, 1, 0.95)
			return Color(0.03, 0.04, 0.07, 0.88)
		return Color(0, 0, 0, 0))
	_cache["seek_arrow"] = tex
	return tex


static func _scaled_about(points: PackedVector2Array, centre: Vector2, k: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in points:
		out.append(centre + (p - centre) * k)
	return out


## Limit 墙：外沿（亮）→ 内沿（暗）的两段渐变，v=0 是每段的起始边。
static func limit_body_outer() -> Texture2D:
	if _cache.has("limit_outer"):
		return _cache["limit_outer"]
	var img := Image.create(1, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		var v := float(y) / float(BAND_H - 1)
		img.set_pixel(0, y, Color(0.96, 0.12, 0.22, lerpf(0.96, 0.94, v)))
		img.set_pixel(0, y, Color(0.96, 0.12, 0.22, 0.96).lerp(Color(0.55, 0.045, 0.11, 0.94), v))
	var tex := ImageTexture.create_from_image(img)
	_cache["limit_outer"] = tex
	return tex


static func limit_body_inner() -> Texture2D:
	if _cache.has("limit_inner"):
		return _cache["limit_inner"]
	var img := Image.create(1, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		var v := float(y) / float(BAND_H - 1)
		img.set_pixel(0, y, Color(0.34, 0.020, 0.075, 0.92).lerp(Color(0.13, 0.012, 0.045, 0.62), v))
	var tex := ImageTexture.create_from_image(img)
	_cache["limit_inner"] = tex
	return tex



# ── 端点圆头 / 小球 / 指示器 ────────────────────────────────────

## 纯色圆盘：Hold 圆头、Path 球芯、落点环的底色。
static func dot_core() -> Texture2D:
	return _bake(64, "dot_core", func(u: Vector2) -> Color:
		return Color(1, 1, 1, 1.0 - smoothstep(0.93, 0.98, u.length())))


## 细圆环：Hold 圆头的白边、Path 尾环和落点环。
static func ring_line() -> Texture2D:
	return _bake(64, "ring_line", func(u: Vector2) -> Color:
		var d := absf(u.length() - 0.88)
		return Color(1, 1, 1, 1.0 - smoothstep(0.100, 0.140, d)))


## 柔光圆点：Hold 尾端、Path 尾点的外发光。
static func soft_dot() -> Texture2D:
	return _bake(64, "soft_dot", func(u: Vector2) -> Color:
		var r := clampf(u.length(), 0.0, 1.0)
		return Color(1, 1, 1, pow(1.0 - r, 1.6)))


## Hold 圆头条的横截面：白边 + 透明色芯；外沿就是带宽本身。
## Hold 圆头条的外沿高度；和 band_outer 一样，绘制侧必须用同一个值。
static func hold_cap_outer(width: float, _edge: float) -> float:
	return width


static func hold_cap_edge(width: float, _edge: float) -> Texture2D:
	var key := "hold_cap:%d" % roundi(width * 2.0)
	if _cache.has(key):
		return _cache[key]
	var half := width * 0.5
	var core_half := width * 0.31
	var img := Image.create(1, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		var v := (float(y) + 0.5) / float(BAND_H) * 2.0 - 1.0
		var d := absf(v) * half
		var color := Color(0, 0, 0, 0)
		if d <= core_half:
			color = Color(1, 1, 1, 0.0)
		elif d <= half:
			color = Color(1, 1, 1, 0.92)
		img.set_pixel(0, y, color)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


static func path_ball_base() -> Texture2D:
	return _bake(64, "path_ball_base", func(u: Vector2) -> Color:
		var r := u.length()
		if r < 0.76 or r > 1.0:
			return Color(0, 0, 0, 0)
		return Color(0.04, 0.055, 0.093, 0.98))


## Path 头球的白亮环（0.89R）。
static func path_ball_ring() -> Texture2D:
	return _bake(64, "path_ball_ring", func(u: Vector2) -> Color:
		var d := absf(u.length() - 0.89)
		return Color(1, 1, 1, 1.0 - smoothstep(0.055, 0.090, d)))


## Path 头球的方向箭头：tip 朝 +x，单位框 [-1,1]。
static func path_arrow() -> Texture2D:
	var shape := PackedVector2Array([
		Vector2(0.43, 0.0), Vector2(-0.33, 0.33), Vector2(-0.14, 0.0), Vector2(-0.33, -0.33),
	])
	return _bake(64, "path_arrow", func(u: Vector2) -> Color:
		return Color(1, 1, 1, 1.0) if Geometry2D.is_point_in_polygon(u, shape) else Color(0, 0, 0, 0))
