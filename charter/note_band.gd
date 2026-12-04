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
	var strip := build_strip(points, width * 0.5, closed)
	_submit(canvas, strip, texture, color)


## 已建好的条带直接提交：几何可以跨帧复用（Path 轨迹每帧只有颜色/进度在变）。
static func draw_strip(canvas: CanvasItem, strip: Dictionary, texture: Texture2D, color: Color) -> void:
	_submit(canvas, strip, texture, color)


## 内外两条边已知的带（Hold 身体、Limit 墙）：inner/outer 一一对应，v=0 在 inner。
static func draw_pairs(canvas: CanvasItem, inner: PackedVector2Array, outer: PackedVector2Array, texture: Texture2D, color: Color) -> void:
	var count := mini(inner.size(), outer.size())
	if count < 2:
		return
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
	_submit(canvas, {"points": verts, "uvs": uvs, "indices": indices}, texture, color)


## 一组带各自颜色的旋转贴图片（箭头/履带纹），一次提交。
## 每个 quad 是 4 个已旋转好的角点，uv 固定铺满整张贴图。
static func draw_quads_tinted(canvas: CanvasItem, quads: Array, tints: PackedColorArray, texture: Texture2D) -> void:
	var verts := PackedVector2Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for i in quads.size():
		var quad: PackedVector2Array = quads[i]
		if quad.size() < 4:
			continue
		var base := verts.size()
		verts.append_array(PackedVector2Array([quad[0], quad[1], quad[2], quad[3]]))
		uvs.append_array(PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]))
		var tint := tints[i] if i < tints.size() else Color.WHITE
		for k in 4:
			colors.append(tint)
		indices.append_array(PackedInt32Array([base, base + 1, base + 2, base, base + 2, base + 3]))
	_submit_arrays(canvas, verts, uvs, colors, indices, texture)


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
