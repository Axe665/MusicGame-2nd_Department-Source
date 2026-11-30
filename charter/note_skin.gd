class_name NoteSkin
extends RefCounted

## 音符贴图提供者：先把现在的程序化外观烘成纹理，绘制全部走贴图。
## 以后做皮肤时，同一份纹理名换成 PNG 即可（白色/灰度 + alpha，绘制时用颜色染色）。

const BAND_H := 64
const TEX := 64

static var _cache := {}
static var _white: ImageTexture
## 当前皮肤目录；空 = 全走程序化烘焙（兜底）。
static var _dir := ""
## 组件名 → 覆盖 PNG（没有就是 null）；_fitted 是按目标尺寸缩放后的副本。
static var _overrides := {}
static var _fitted := {}
static var _core_ratios := {}


## 切到某个皮肤目录，清空覆盖缓存。dir 为空 = 全用程序化烘焙。
static func use(dir: String) -> void:
	_dir = dir
	_overrides.clear()
	_fitted.clear()
	_core_ratios.clear()


## 重扫皮肤后调用：留在同一个目录，但重新读一遍 PNG。
static func reload() -> void:
	_overrides.clear()
	_fitted.clear()
	_core_ratios.clear()


## 组件覆盖图：skins/<id>/<组件名>.png；文件名和下面的函数名一一对应。
static func _override(name: String) -> Texture2D:
	if _overrides.has(name):
		return _overrides[name]
	var tex: Texture2D = null
	if not _dir.is_empty():
		var path := _dir.path_join(name + ".png")
		if FileAccess.file_exists(path):
			var image := Image.load_from_file(path)
			if image != null:
				tex = ImageTexture.create_from_image(image)
	_overrides[name] = tex
	return tex


## 图形类覆盖图按请求尺寸缩放；和程序化烘焙一样按目标尺寸缓存。
static func _fit(tex: Texture2D, key: String, size: int) -> Texture2D:
	if _fitted.has(key):
		return _fitted[key]
	var image := tex.get_image()
	if image != null and (image.get_width() != size or image.get_height() != size):
		image = image.duplicate()
		image.resize(size, size, Image.INTERPOLATE_LANCZOS)
	var out: Texture2D = ImageTexture.create_from_image(image) if image != null else tex
	_fitted[key] = out
	return out


## 剖面 PNG 中间透明色芯占高度的比例；没有覆盖时返回 -1，调用方沿用旧算法。
## 染色条要正好落在透明区里，否则某些宽度下会从色芯边缘漏出底色。
static func core_ratio(name: String) -> float:
	if _core_ratios.has(name):
		return _core_ratios[name]
	var ratio := -1.0
	var tex := _override(name)
	var image: Image = tex.get_image() if tex != null else null
	if image != null and image.get_height() > 2:
		var x := image.get_width() / 2
		var mid := image.get_height() / 2
		if image.get_pixel(x, mid).a >= 0.05:
			ratio = 0.0
		else:
			var top := mid
			while top > 0 and image.get_pixel(x, top - 1).a < 0.05:
				top -= 1
			var bottom := mid
			while bottom < image.get_height() - 1 and image.get_pixel(x, bottom + 1).a < 0.05:
				bottom += 1
			ratio = float(bottom - top + 1) / float(image.get_height())
	_core_ratios[name] = ratio
	return ratio


## 剖面按 height 绘制时染色色芯应占的宽度；没有覆盖就返回 fallback。
static func profile_core(name: String, height: float, fallback: float) -> float:
	var ratio := core_ratio(name)
	return height * ratio if ratio >= 0.0 else fallback


static func white() -> Texture2D:
	if _white == null:
		var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		image.fill(Color.WHITE)
		_white = ImageTexture.create_from_image(image)
	return _white


## 条带横截面：黑描边 + 白边 + 透明核心（核心单独用色块画）+ 高光。
## 按实际宽度烘焙，保证核心宽度与白边位置对得上。
static func band_edge(skin: Dictionary, width: float) -> Texture2D:
	var over := _override("band_edge")
	if over != null:
		return over
	var id := String(skin.get("id", "candy"))
	var key := "band:%s:%d:%d:%d" % [id, roundi(width * 2.0),
		roundi(float(skin["outline"]) * 8.0), roundi(float(skin["gloss"]) * 8.0)]
	if _cache.has(key):
		return _cache[key]
	var outline := float(skin["outline"])
	var gloss := float(skin["gloss"])
	var outer := width + 5.0 * outline
	var half := outer * 0.5
	var white_half := width * 0.5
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
		elif d <= white_half:
			color = Color(1, 1, 1, 0.92)
		elif d <= half:
			color = Color(0, 0, 0, 0.62 * outline)
		img.set_pixel(0, y, color)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## 柔光/阴影/核心都用同一张 1×1 白图染色，这里只保留入口，方便以后换纹理。
static func band_core() -> Texture2D:
	return white()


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
	var over := _override("star_fill")
	if over != null:
		return _fit(over, key, _glyph_size(radius, 1.0))
	return _bake(_glyph_size(radius, 1.0), key, func(u: Vector2) -> Color:
		return Color(1, 1, 1, 1) if Geometry2D.is_point_in_polygon(u, _unit_star()) else Color(0, 0, 0, 0))


static func star_shell(radius: float) -> Texture2D:
	radius = _snap(radius)
	var key := "star_shell:%d" % roundi(radius * 2.0)
	var over := _override("star_shell")
	if over != null:
		return _fit(over, key, _glyph_size(radius, 5.0))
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
	var over := _override("star_outline")
	if over != null:
		return _fit(over, key, _glyph_size(radius, 2.0))
	var core := _unit_star()
	return _bake(_glyph_size(radius, 2.0), key, func(u: Vector2) -> Color:
		if u.length() <= 1.8 / radius:
			return Color(1, 1, 1, 1)
		return Color(1, 1, 1, 1) if _polyline_distance(u, core, true) * radius <= 1.0 else Color(0, 0, 0, 0))


static func diamond_fill(radius: float) -> Texture2D:
	radius = _snap(radius)
	var key := "diamond_fill:%d" % roundi(radius * 2.0)
	var over := _override("diamond_fill")
	if over != null:
		return _fit(over, key, _glyph_size(radius, 1.0))
	var core := _unit_diamond()
	return _bake(_glyph_size(radius, 1.0), key, func(u: Vector2) -> Color:
		return Color(1, 1, 1, 1) if Geometry2D.is_point_in_polygon(u, core) else Color(0, 0, 0, 0))


static func diamond_shell(radius: float) -> Texture2D:
	radius = _snap(radius)
	var key := "diamond_shell:%d" % roundi(radius * 2.0)
	var over := _override("diamond_shell")
	if over != null:
		return _fit(over, key, _glyph_size(radius, 3.0))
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
	var over := _override("diamond_outline")
	if over != null:
		return _fit(over, key, _glyph_size(radius, 2.0))
	var core := _unit_diamond()
	return _bake(_glyph_size(radius, 2.0), key, func(u: Vector2) -> Color:
		if u.length() <= 2.0 / radius:
			return Color(1, 1, 1, 1)
		return Color(1, 1, 1, 1) if _polyline_distance(u, core, true) * radius <= 1.0 else Color(0, 0, 0, 0))


static func hex_fill(radius: float) -> Texture2D:
	radius = _snap(radius)
	var key := "hex_fill:%d" % roundi(radius * 2.0)
	var over := _override("hex_fill")
	if over != null:
		return _fit(over, key, _glyph_size(radius, 1.0))
	var core := _unit_hex()
	return _bake(_glyph_size(radius, 1.0), key, func(u: Vector2) -> Color:
		return Color(1, 1, 1, 1) if Geometry2D.is_point_in_polygon(u, core) else Color(0, 0, 0, 0))


## 预览里的圆角金头：黑圆底 + 白六边形描边 + 深色中心 + 白点；六边形内部透明，让色块透出。
static func hex_shell(radius: float, center_color: Color, dot_color: Color) -> Texture2D:
	radius = _snap(radius)
	var key := "hex_shell:%d:%s:%s" % [roundi(radius * 2.0), center_color.to_html(), dot_color.to_html()]
	var over := _override("hex_shell")
	if over != null:
		return _fit(over, key, _glyph_size(radius, 4.0))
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
	var over := _override("hex_outline")
	if over != null:
		return _fit(over, key, _glyph_size(radius, 2.0))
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
	var over := _override("hold_gradient")
	if over != null:
		return over
	if _cache.has("hold_gradient"):
		return _cache["hold_gradient"]
	var img := Image.create(1, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		var v := float(y) / float(BAND_H - 1)
		img.set_pixel(0, y, Color(1, 1, 1, lerpf(0.07, 0.42, v)))
	var tex := ImageTexture.create_from_image(img)
	_cache["hold_gradient"] = tex
	return tex


## 弯 Hold 的细胶囊：黑边 + 白边 + 透明色芯（色芯单独用染色条画）。
static func bent_edge(width: float) -> Texture2D:
	var over := _override("bent_edge")
	if over != null:
		return over
	var key := "bent_edge:%d" % roundi(width * 2.0)
	if _cache.has(key):
		return _cache[key]
	var half := width * 0.5
	var white_half := width * 3.0 / 11.0
	var core_half := width * 1.5 / 11.0
	var img := Image.create(1, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		var v := (float(y) + 0.5) / float(BAND_H) * 2.0 - 1.0
		var d := absf(v) * half
		var color := Color(0, 0, 0, 0)
		if d <= core_half:
			color = Color(1, 1, 1, 0.0)
		elif d <= white_half:
			color = Color(1, 1, 1, 0.90)
		else:
			color = Color(0, 0, 0, 0.55)
		img.set_pixel(0, y, color)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## Path 轨迹：黑描边 + 透明核心（轨迹色单独用染色条画）。
static func path_edge(width: float) -> Texture2D:
	var over := _override("path_edge")
	if over != null:
		return over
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
	var over := _override("chevron")
	if over != null:
		return over
	return _bake(64, "chevron", func(u: Vector2) -> Color:
		var v := PackedVector2Array([Vector2(-1.0, 0.80), Vector2(0.12, 0.0), Vector2(-1.0, -0.80)])
		var d := _polyline_distance(u, v, false)
		return Color(1, 1, 1, 1.0 - smoothstep(0.26, 0.33, d)))


## Seek 箭头的壳：tip 在原点，箭尾到 (-1, ±0.42)；黑边 + 白边，空心给主题色。
static func seek_arrow() -> Texture2D:
	var over := _override("seek_arrow")
	if over != null:
		return over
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
	var over := _override("limit_body_outer")
	if over != null:
		return over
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
	var over := _override("limit_body_inner")
	if over != null:
		return over
	if _cache.has("limit_inner"):
		return _cache["limit_inner"]
	var img := Image.create(1, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		var v := float(y) / float(BAND_H - 1)
		img.set_pixel(0, y, Color(0.34, 0.020, 0.075, 0.92).lerp(Color(0.13, 0.012, 0.045, 0.62), v))
	var tex := ImageTexture.create_from_image(img)
	_cache["limit_inner"] = tex
	return tex


## Limit 警示条纹：中间实、两侧软，沿墙的径向铺（u 是横向）。
static func limit_stripe() -> Texture2D:
	var over := _override("limit_stripe")
	if over != null:
		return over
	if _cache.has("limit_stripe"):
		return _cache["limit_stripe"]
	var img := Image.create(8, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		for x in 8:
			var v := absf((float(x) + 0.5) / 4.0 - 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, clampf(1.0 - v, 0.0, 1.0)))
	var tex := ImageTexture.create_from_image(img)
	_cache["limit_stripe"] = tex
	return tex


# ── 端点圆头 / 小球 / 指示器 ────────────────────────────────────

## 纯色圆盘：Hold 圆头、Path 球芯、落点环的底色。
static func dot_core() -> Texture2D:
	var over := _override("dot_core")
	if over != null:
		return over
	return _bake(64, "dot_core", func(u: Vector2) -> Color:
		return Color(1, 1, 1, 1.0 - smoothstep(0.93, 0.98, u.length())))


## 细圆环：Hold 圆头的白边、Path 尾环和落点环。
static func ring_line() -> Texture2D:
	var over := _override("ring_line")
	if over != null:
		return over
	return _bake(64, "ring_line", func(u: Vector2) -> Color:
		var d := absf(u.length() - 0.88)
		return Color(1, 1, 1, 1.0 - smoothstep(0.100, 0.140, d)))


## 柔光圆点：Hold 尾端、Path 尾点的外发光。
static func soft_dot() -> Texture2D:
	var over := _override("soft_dot")
	if over != null:
		return over
	return _bake(64, "soft_dot", func(u: Vector2) -> Color:
		var r := clampf(u.length(), 0.0, 1.0)
		return Color(1, 1, 1, pow(1.0 - r, 1.6)))


## Hold 圆头条的横截面：黑描边 + 白边 + 透明色芯；edge 是黑边的像素宽。
static func hold_cap_edge(width: float, edge: float) -> Texture2D:
	var over := _override("hold_cap_edge")
	if over != null:
		return over
	var key := "hold_cap:%d:%d" % [roundi(width * 2.0), roundi(edge * 2.0)]
	if _cache.has(key):
		return _cache[key]
	var half := (width + edge * 2.0) * 0.5
	var white_half := width * 0.5
	var core_half := width * 0.31
	var img := Image.create(1, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		var v := (float(y) + 0.5) / float(BAND_H) * 2.0 - 1.0
		var d := absf(v) * half
		var color := Color(0, 0, 0, 0)
		if d <= core_half:
			color = Color(1, 1, 1, 0.0)
		elif d <= white_half:
			color = Color(1, 1, 1, 0.92)
		else:
			color = Color(0, 0, 0, 0.55)
		img.set_pixel(0, y, color)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## Hold 尾端：一条柔光横截面（中间最亮，向两侧淡出），宽度是两倍带宽。
static func hold_tail_glow(width: float) -> Texture2D:
	var over := _override("hold_tail_glow")
	if over != null:
		return over
	var key := "hold_tail:%d" % roundi(width * 2.0)
	if _cache.has(key):
		return _cache[key]
	var img := Image.create(1, BAND_H, false, Image.FORMAT_RGBA8)
	for y in BAND_H:
		var v := (float(y) + 0.5) / float(BAND_H) * 2.0 - 1.0
		var d := absf(v) * width * 2.0
		var a := 0.30 * pow(maxf(0.0, 1.0 - minf(d / width, 1.0)), 1.2)
		a += 0.04 * maxf(0.0, 1.0 - minf(d / (width * 2.0), 1.0))
		img.set_pixel(0, y, Color(1, 1, 1, a))
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## Path 头球：深色外圈（0.77–1.0R），中间留给染色球芯。
static func path_ball_base() -> Texture2D:
	var over := _override("path_ball_base")
	if over != null:
		return over
	return _bake(64, "path_ball_base", func(u: Vector2) -> Color:
		var r := u.length()
		if r < 0.76 or r > 1.0:
			return Color(0, 0, 0, 0)
		return Color(0.04, 0.055, 0.093, 0.98))


## Path 头球的白亮环（0.89R）。
static func path_ball_ring() -> Texture2D:
	var over := _override("path_ball_ring")
	if over != null:
		return over
	return _bake(64, "path_ball_ring", func(u: Vector2) -> Color:
		var d := absf(u.length() - 0.89)
		return Color(1, 1, 1, 1.0 - smoothstep(0.055, 0.090, d)))


## Path 头球的方向箭头：tip 朝 +x，单位框 [-1,1]。
static func path_arrow() -> Texture2D:
	var over := _override("path_arrow")
	if over != null:
		return over
	var shape := PackedVector2Array([
		Vector2(0.43, 0.0), Vector2(-0.33, 0.33), Vector2(-0.14, 0.0), Vector2(-0.33, -0.33),
	])
	return _bake(64, "path_arrow", func(u: Vector2) -> Color:
		return Color(1, 1, 1, 1.0) if Geometry2D.is_point_in_polygon(u, shape) else Color(0, 0, 0, 0))
