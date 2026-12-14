class_name NoteBand
extends RefCounted

## 贴图条带：把一条折线扩成三角带，一次 canvas_item_add_triangle_array 提交。
## 不用 draw_multimesh：canvas 的绘制命令是延迟执行的，共用一个 MultiMesh 缓冲时
## 一帧里所有条带都会画成最后一次 flush 的形状（#202 里音符条带消失的根因）。


## 纯几何：返回 {points, uvs, colors, indices}，便于测试。
## half 是半宽；closed = true 时首尾相接（整圈 Seek 弧带）。
static func build_strip(points: PackedVector2Array, half: float, closed: bool = false) -> Dictionary:
	var count := points.size()
	var verts := PackedVector2Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	if count < 2:
		return {"points": verts, "uvs": uvs, "indices": indices}
	verts.resize(count * 2)
	uvs.resize(count * 2)
	var walked := PackedFloat32Array()
	walked.resize(count)
	var total := 0.0
	for i in count:
		if i > 0:
			total += points[i - 1].distance_to(points[i])
		walked[i] = total
	for i in count:
		var prev := points[(i - 1 + count) % count] if closed else points[maxi(i - 1, 0)]
		var next := points[(i + 1) % count] if closed else points[mini(i + 1, count - 1)]
		var tangent := (next - prev).normalized()
		var normal := Vector2(-tangent.y, tangent.x)
		# 斜接：拐角处沿法线多伸一点，贴图边缘才不会在弯道内侧挤成缺口。
		var miter := 1.0
		if i > 0 and i < count - 1:
			var incoming := (points[i] - points[i - 1]).normalized()
			var outgoing := (points[i + 1] - points[i]).normalized()
			var average := Vector2(-(incoming.y + outgoing.y), incoming.x + outgoing.x)
			if average.length_squared() > 0.0001:
				normal = average.normalized()
				miter = clampf(1.0 / maxf(0.4, normal.dot(Vector2(-outgoing.y, outgoing.x))), 1.0, 1.8)
		var offset := normal * half * miter
		verts[i * 2] = points[i] + offset
		verts[i * 2 + 1] = points[i] - offset
		var u := walked[i] / total if total > 0.0 else 0.0
		uvs[i * 2] = Vector2(u, 1.0)
		uvs[i * 2 + 1] = Vector2(u, 0.0)
	for i in count - 1:
		var b := i * 2
		indices.append_array(PackedInt32Array([b, b + 1, b + 2, b + 1, b + 3, b + 2]))
	if closed:
		var last := (count - 1) * 2
		indices.append_array(PackedInt32Array([last, last + 1, 0, last + 1, 1, 0]))
	return {"points": verts, "uvs": uvs, "indices": indices}


## 一条等宽带：half_width 为半宽，texture 沿宽度方向采样（v 从内到外）。
static func draw(canvas: CanvasItem, points: PackedVector2Array, width: float, texture: Texture2D, color: Color, closed: bool = false) -> void:
	if points.size() < 2 or width <= 0.0:
		return
	# 每根 Tap/Hold 头每帧都重建条带；纯几何搬进原生层，GDScript 只做一次提交。
	var strip := NativeDraw.strip(points, width * 0.5, closed)
	if strip.is_empty():
		strip = build_strip(points, width * 0.5, closed)
	_submit(canvas, strip, texture, color)


## 已建好的条带直接提交：几何可以跨帧复用（Path 轨迹每帧只有颜色/进度在变）。
static func draw_strip(canvas: CanvasItem, strip: Dictionary, texture: Texture2D, color: Color) -> void:
	_submit(canvas, strip, texture, color)


## 一条音符的色芯 + 白边（+ 可选底光）合成一次提交。
## atlas 是 NoteSkin.band_atlas() 的返回值 [texture, core_u, edge_u]：
## 两个横截面共用这张按列拼的图集，色芯采样纯白列，所以只需一次 canvas_item_add_triangle_array。
## 原生后端不可用时返回 false，调用方按原来的三次提交逐条画（顺序与画面不变）。
static func draw_merged(canvas: CanvasItem, points: PackedVector2Array, core_width: float,
		edge_width: float, atlas: Array, core_color: Color, edge_color: Color,
		glow_width: float = 0.0, glow_color: Color = Color(0, 0, 0, 0)) -> bool:
	if points.size() < 2:
		return false
	if not NativeDraw.band_merge_available():
		return false
	var batch := NativeDraw.band_merge(points, core_width * 0.5, edge_width * 0.5,
		core_color, edge_color, atlas[1], atlas[2], glow_width, glow_color)
	if batch.is_empty() or (batch["points"] as PackedVector2Array).is_empty():
		return false
	RenderingServer.canvas_item_add_triangle_array(canvas.get_canvas_item(), batch["indices"],
		batch["points"], batch["colors"], batch["uvs"], [], [], (atlas[0] as Texture2D).get_rid())
	return true


## 内外两条边已知的带（Hold 身体、Limit 墙）：inner/outer 一一对应，v=0 在 inner。
static func draw_pairs(canvas: CanvasItem, inner: PackedVector2Array, outer: PackedVector2Array, texture: Texture2D, color: Color) -> void:
	var count := mini(inner.size(), outer.size())
	if count < 2:
		return
	var strip := NativeDraw.pairs(inner, outer)
	if strip.is_empty():
		var verts := PackedVector2Array()
		var uvs := PackedVector2Array()
		var indices := PackedInt32Array()
		verts.resize(count * 2)
		uvs.resize(count * 2)
		for i in count:
			verts[i * 2] = inner[i]
			verts[i * 2 + 1] = outer[i]
			uvs[i * 2] = Vector2(0.0, 0.0)
			uvs[i * 2 + 1] = Vector2(1.0, 1.0)
		for i in count - 1:
			var b := i * 2
			indices.append_array(PackedInt32Array([b, b + 1, b + 2, b + 1, b + 3, b + 2]))
		strip = {"points": verts, "uvs": uvs, "indices": indices}
	_submit(canvas, strip, texture, color)


## 一组带各自颜色的旋转贴图片（箭头/履带纹），一次提交。
## points 是已经摊平的 4N 个角点（每 4 个一张图），UV/索引只跟 N 有关，
## 按 N 缓存复用；每帧只重填颜色。避开了每张图各建一个数组的开销。
static func draw_quads_flat(canvas: CanvasItem, points: PackedVector2Array,
		tints: PackedColorArray, texture: Texture2D) -> void:
	var count := points.size() / 4
	if count < 1:
		return
	var colors := PackedColorArray()
	colors.resize(count * 4)
	for i in count:
		var tint := tints[i] if i < tints.size() else Color.WHITE
		var b := i * 4
		colors[b] = tint
		colors[b + 1] = tint
		colors[b + 2] = tint
		colors[b + 3] = tint
	_submit_arrays(canvas, points, _quad_uvs(count), colors, _quad_indices(count), texture)


static var _quad_uv_cache := {}
static var _quad_index_cache := {}
static var _solid_color_cache := {}


## 一段同色四边形：按 (颜色, 数量) 缓存颜色数组，避免每帧逐顶点重填。
static func _solid_colors(color: Color, count: int) -> PackedColorArray:
	# 淡入淡出时颜色每帧都变；缓存超过上限就清空，避免整局累积。
	if _solid_color_cache.size() > 512:
		_solid_color_cache.clear()
	var key := color.to_rgba32()
	var by_count: Dictionary = _solid_color_cache.get(key, {})
	if by_count.has(count):
		return by_count[count]
	var colors := PackedColorArray()
	colors.resize(count * 4)
	colors.fill(color)
	by_count[count] = colors
	_solid_color_cache[key] = by_count
	return colors


## 同上，但颜色按段给出：groups = [[start_quad, end_quad], ...]，
## 每段一个颜色。段数少时比逐只箭头写 4 个颜色快得多。
static func draw_quads_flat_groups(canvas: CanvasItem, points: PackedVector2Array,
		groups: Array, colors_in: PackedColorArray, texture: Texture2D) -> void:
	var count := points.size() / 4
	if count < 1:
		return
	_submit_arrays(canvas, points, _quad_uvs(count), quad_colors(groups, colors_in, count),
		_quad_indices(count), texture)


## 按段展开成每张图 4 个顶点的颜色数组（合批图元也用它）。
static func quad_colors(groups: Array, colors_in: PackedColorArray, count: int) -> PackedColorArray:
	if count < 1:
		return PackedColorArray()
	if groups.size() > 12:
		var colors := PackedColorArray()
		colors.resize(count * 4)
		for i in count:
			var tint := colors_in[mini(i, colors_in.size() - 1)] if not colors_in.is_empty() else Color.WHITE
			var b := i * 4
			colors[b] = tint
			colors[b + 1] = tint
			colors[b + 2] = tint
			colors[b + 3] = tint
		return colors
	var out := PackedColorArray()
	for gi in groups.size():
		var span: Vector2i = groups[gi]
		var amount := maxi(0, span.y - span.x)
		if amount == 0:
			continue
		out.append_array(_solid_colors(colors_in[gi] if gi < colors_in.size() else Color.WHITE, amount))
	return out


static func _quad_uvs(count: int) -> PackedVector2Array:
	if _quad_uv_cache.size() > 256:
		_quad_uv_cache.clear()
	if _quad_uv_cache.has(count):
		return _quad_uv_cache[count]
	var uvs := PackedVector2Array()
	uvs.resize(count * 4)
	for i in count:
		var b := i * 4
		uvs[b] = Vector2(0, 0)
		uvs[b + 1] = Vector2(1, 0)
		uvs[b + 2] = Vector2(1, 1)
		uvs[b + 3] = Vector2(0, 1)
	_quad_uv_cache[count] = uvs
	return uvs


static func _quad_indices(count: int) -> PackedInt32Array:
	if _quad_index_cache.size() > 256:
		_quad_index_cache.clear()
	if _quad_index_cache.has(count):
		return _quad_index_cache[count]
	var indices := PackedInt32Array()
	indices.resize(count * 6)
	for i in count:
		var b := i * 4
		var at := i * 6
		indices[at] = b
		indices[at + 1] = b + 1
		indices[at + 2] = b + 2
		indices[at + 3] = b
		indices[at + 4] = b + 2
		indices[at + 5] = b + 3
	_quad_index_cache[count] = indices
	return indices


## 一组四边面片（Limit 警示条纹、箭头等），一次提交。
static func draw_quads(canvas: CanvasItem, quads: Array, texture: Texture2D, color: Color) -> void:
	if quads.is_empty():
		return
	var verts := PackedVector2Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for quad in quads:
		var base := verts.size()
		verts.append_array(quad)
		uvs.append_array(PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]))
		indices.append_array(PackedInt32Array([base, base + 1, base + 2, base, base + 2, base + 3]))
	_submit(canvas, {"points": verts, "uvs": uvs, "indices": indices}, texture, color)


static func _submit(canvas: CanvasItem, strip: Dictionary, texture: Texture2D, color: Color) -> void:
	var points: PackedVector2Array = strip["points"]
	if points.is_empty():
		return
	var colors := PackedColorArray()
	colors.resize(points.size())
	colors.fill(color)
	_submit_arrays(canvas, points, strip["uvs"], colors, strip["indices"], texture)


static func _submit_arrays(canvas: CanvasItem, points: PackedVector2Array, uvs: PackedVector2Array,
		colors: PackedColorArray, indices: PackedInt32Array, texture: Texture2D) -> void:
	if points.is_empty():
		return
	var tex := texture if texture != null else NoteSkin.white()
	RenderingServer.canvas_item_add_triangle_array(canvas.get_canvas_item(),
		indices, points, colors, uvs, [], [], tex.get_rid())
