class_name NativeDraw
extends RefCounted

## 原生几何模块（addons/tamaki_draw）的可选后端。库没加载、符号缺失或平台不支持时
## available() 为 false，调用点必须回退到 GDScript 实现（Preview3D.ribbon_*）。
static var _backend: Object = null
static var _probed := false


static func available() -> bool:
	if not _probed:
		_probed = true
		if Engine.has_singleton("TamakiDraw"):
			var backend: Object = Engine.get_singleton("TamakiDraw")
			if backend != null and backend.has_method("ribbon"):
				_backend = backend
	return _backend != null


## 返回 [PackedVector3Array vertices, PackedVector2Array uvs]；不可用时返回空数组。
## with_uvs=false 时 uvs 为空（拓扑没变、只刷新顶点时省一次分配）。
static func ribbon(ring: PackedVector2Array, normals: PackedVector2Array,
		gaps: PackedByteArray, width: float, z: float = 0.0, with_uvs: bool = true) -> Array:
	if not available():
		return []
	return _backend.ribbon(ring, normals, gaps, width, z, with_uvs)


## 条带三角网格：{points, uvs, indices}，与 NoteBand.build_strip 逐元素相同。
## 不可用时返回空字典。
static func strip(points: PackedVector2Array, half: float, closed: bool = false) -> Dictionary:
	if not available():
		return {}
	return _backend.strip(points, half, closed)


## 箭头/履带采样：{fractions, points, directions}，与 Preview3D._chevron_samples 逐点相同。
## 没有采样点时仍返回三个空数组；只有后端不可用才返回空字典。
static func chevrons(points: PackedVector2Array, spacing: float, min_gap: float,
		offset: float = 0.0, full_total: float = 0.0) -> Dictionary:
	if not available():
		return {}
	return _backend.chevrons(points, spacing, min_gap, offset, full_total)


## 环采样 + 透视投影一次算完：angles/scales 与返回的屏幕点一一对应，
## 缺口处返回 Vector2.INF。逐元素等于 GDScript 的 _fx_ring_point + project_design。
static func project_ring(ring: PackedVector2Array, gaps: PackedByteArray,
		angles: PackedFloat64Array, scales: PackedFloat64Array,
		ring_transform: Transform3D, camera_transform: Transform3D,
		projection: Projection, viewport_size: Vector2) -> PackedVector2Array:
	if not available() or not _backend.has_method("project_ring"):
		return PackedVector2Array()
	return _backend.project_ring(ring, gaps, angles, scales, ring_transform,
		camera_transform, projection, viewport_size)


## 任意设计坐标点整批投影；和 project_design 同一条相机公式。
static func project_points(points: PackedVector2Array, ring_transform: Transform3D,
		camera_transform: Transform3D, projection: Projection,
		viewport_size: Vector2) -> PackedVector2Array:
	if not available() or not _backend.has_method("project_points"):
		return PackedVector2Array()
	return _backend.project_points(points, ring_transform, camera_transform, projection, viewport_size)


## 小节线 MultiMesh 顶点缓冲：返回 {buffer, count}（2D Transform2D + Color，12 float/实例）。
static func bar_instances(boundary: PackedVector2Array, gaps: PackedByteArray,
		progresses: PackedFloat64Array, colors: PackedColorArray, capacity: int,
		ring_transform: Transform3D, camera_transform: Transform3D,
		projection: Projection, viewport_size: Vector2) -> Dictionary:
	if not available() or not _backend.has_method("bar_instances"):
		return {}
	return _backend.bar_instances(boundary, gaps, progresses, colors, capacity,
		ring_transform, camera_transform, projection, viewport_size)


## 把本帧圆头参数写进两个 MultiMesh；扩展没有该方法时返回 false，调用方逐实例写。
static func fill_caps(shell: MultiMesh, core: MultiMesh, pos: PackedVector2Array,
		rad: PackedFloat32Array, col: PackedColorArray,
		alpha: PackedFloat32Array) -> bool:
	if not available() or not _backend.has_method("fill_caps"):
		return false
	_backend.fill_caps(shell, core, pos, rad, col, alpha)
	return true


## Path 本地极坐标（半径 + 角度）整批查环表并投影；缺口返回 INF。
static func local_points(ring: PackedVector2Array, gaps: PackedByteArray,
		locals: PackedVector2Array, ring_transform: Transform3D, camera_transform: Transform3D,
		projection: Projection, viewport_size: Vector2) -> PackedVector2Array:
	if not available() or not _backend.has_method("local_points"):
		return PackedVector2Array()
	return _backend.local_points(ring, gaps, locals, ring_transform, camera_transform,
		projection, viewport_size)


## 环表按角度区间采样 + 投影；返回按缺口切开的 run 数组。
static func arc_runs(ring: PackedVector2Array, gaps: PackedByteArray, start_deg: float,
		span_deg: float, steps: int, scale: float, pull: float, split: bool,
		ring_transform: Transform3D, camera_transform: Transform3D, projection: Projection,
		viewport_size: Vector2) -> Array:
	if not available() or not _backend.has_method("arc_runs"):
		return []
	return _backend.arc_runs(ring, gaps, start_deg, span_deg, steps, scale, pull, split,
		ring_transform, camera_transform, projection, viewport_size)


## 整层一次采样：逐元素 starts/spans/steps/scales/pulls，返回
## {points, offsets, runs}；offsets 是每段起止，runs 把段映射回元素下标。
## 缺口切段与 arc_runs(split) 相同。不可用时返回空字典，调用方走逐元素回退。
static func arc_runs_layer(ring: PackedVector2Array, gaps: PackedByteArray,
		starts: PackedFloat64Array, spans: PackedFloat64Array, steps: PackedInt32Array,
		scales: PackedFloat64Array, pulls: PackedFloat64Array, split: bool,
		ring_transform: Transform3D, camera_transform: Transform3D, projection: Projection,
		viewport_size: Vector2) -> Dictionary:
	if not available() or not _backend.has_method("arc_runs_layer"):
		return {}
	return _backend.arc_runs_layer(ring, gaps, starts, spans, steps, scales, pulls, split,
		ring_transform, camera_transform, projection, viewport_size)


## 理想圆（设计半径）投影：Seek 预警弧、Bezel 圆环。
static func circle_points(radius: float, start_rad: float, span_rad: float, steps: int,
		ring_transform: Transform3D, camera_transform: Transform3D, projection: Projection,
		viewport_size: Vector2) -> PackedVector2Array:
	if not available() or not _backend.has_method("circle_points"):
		return PackedVector2Array()
	return _backend.circle_points(radius, start_rad, span_rad, steps, ring_transform,
		camera_transform, projection, viewport_size)


## 屏幕仿射变换下的圆弧（舞台刻度环）。
static func affine_arc(center: Vector2, x_axis: Vector2, y_axis: Vector2, radius: float,
		start_rad: float, span_rad: float, steps: int) -> PackedVector2Array:
	if not available() or not _backend.has_method("affine_arc"):
		return PackedVector2Array()
	return _backend.affine_arc(center, x_axis, y_axis, radius, start_rad, span_rad, steps)


## 轨道光带网格：每盏灯 × 每条带 × steps+1 个点，一次查表 + 投影。
static func arc_grid(ring: PackedVector2Array, gaps: PackedByteArray, bases: PackedFloat64Array,
		half_span: float, steps: int, scales: PackedFloat64Array, ring_transform: Transform3D,
		camera_transform: Transform3D, projection: Projection,
		viewport_size: Vector2) -> PackedVector2Array:
	if not available() or not _backend.has_method("arc_grid"):
		return PackedVector2Array()
	return _backend.arc_grid(ring, gaps, bases, half_span, steps, scales, ring_transform,
		camera_transform, projection, viewport_size)


## 轨道光带的逐点颜色/余弦包络：返回 [{band, points, colors}] 每盏灯每条带一条。
static func glow_lines(projected: PackedVector2Array, steps: int, light_alpha: PackedFloat64Array,
		light_colors: PackedColorArray, band_lighten: PackedFloat64Array,
		band_alpha: PackedFloat64Array) -> Array:
	if not available() or not _backend.has_method("glow_lines"):
		return []
	return _backend.glow_lines(projected, steps, light_alpha, light_colors, band_lighten, band_alpha)


## 轨道柔光楔形：外缘正向 + 内缘反向的多边形；返回 [{points, colors}]，按缺口切段。
static func wedges(ring: PackedVector2Array, gaps: PackedByteArray, base_deg: float,
		span_deg: float, samples: int, scale: float, inner: float, color: Color, alpha: float,
		ring_transform: Transform3D, camera_transform: Transform3D, projection: Projection,
		viewport_size: Vector2) -> Array:
	if not available() or not _backend.has_method("wedges"):
		return []
	return _backend.wedges(ring, gaps, base_deg, span_deg, samples, scale, inner, color, alpha,
		ring_transform, camera_transform, projection, viewport_size)


## 两条一一对应的边 → 三角带（Hold 身体、Limit 墙）。
static func pairs(inner: PackedVector2Array, outer: PackedVector2Array) -> Dictionary:
	if not available() or not _backend.has_method("pairs"):
		return {}
	return _backend.pairs(inner, outer)


## 星形/爆点尖角多边形：外/内半径交替，返回 2×count 个点。
static func spiky(center: Vector2, spin: float, outer: float, inner: float, count: int) -> PackedVector2Array:
	if not available() or not _backend.has_method("spiky"):
		return PackedVector2Array()
	return _backend.spiky(center, spin, outer, inner, count)


## Seek 箭形：6 个多边形角点。
static func chevron(tip: Vector2, direction: Vector2, depth: float) -> PackedVector2Array:
	if not available() or not _backend.has_method("chevron"):
		return PackedVector2Array()
	return _backend.chevron(tip, direction, depth)


## 箭头/履带纹：采样点 + 方向 → 展开的四边形角点（4 个/只）。
static func chevron_quads(points: PackedVector2Array, directions: PackedVector2Array,
		size: float) -> PackedVector2Array:
	if not available() or not _backend.has_method("chevron_quads"):
		return PackedVector2Array()
	return _backend.chevron_quads(points, directions, size)


## 实心矩形整批三角化：{points, colors, indices}（每矩形 4 顶点 / 6 索引）。
## 顶点坐标与颜色和逐条 draw_rect 的四边形逐位相同。不可用时返回空字典。
static func rects(rects: PackedVector4Array, colors: PackedColorArray) -> Dictionary:
	if not available() or not _backend.has_method("rects"):
		return {}
	return _backend.rects(rects, colors)


## 一批实心圆：{points, colors, indices}，每圆 65 个边点（第 65 个是接缝重复点）+ 圆心存最后，
## 三角形 (圆心, i, i+1)，和 draw_circle 的 canvas_item_add_ellipse 逐位相同。
## 画法：RenderingServer.canvas_item_add_triangle_array（draw_polygon 会重新三角化自交多边形）。
## 旧库没有 circles 或后端不可用时返回空字典，调用方退回逐圆 draw_circle。
static func circles_available() -> bool:
	return available() and _backend.has_method("circles")


static func circles(centers: PackedVector2Array, radii: PackedFloat64Array,
		colors: PackedColorArray) -> Dictionary:
	if not circles_available():
		return {}
	return _backend.circles(centers, radii, colors)


## 轨迹采样：累计弧长 + 按擦除/无效点切 run。返回 {distances, runs, starts}。
static func path_metrics(points: PackedVector2Array, erased: Array) -> Dictionary:
	if not available() or not _backend.has_method("path_metrics"):
		return {}
	return _backend.path_metrics(points, erased)


## 以 center 为中心缩放一组点（命中爆点的整条音符放大）。
static func scale_points(points: PackedVector2Array, center: Vector2, factor: float) -> PackedVector2Array:
	if not available() or not _backend.has_method("scale_points"):
		return PackedVector2Array()
	return _backend.scale_points(points, center, factor)



## 火花顶点/颜色/索引整批生成；返回空字典表示后端不可用，调用方走 GDScript。
static func sparks(ring: PackedVector2Array, gaps: PackedByteArray,
		angles: PackedFloat64Array, radii: PackedFloat64Array,
		sizes: PackedFloat64Array, ages: PackedFloat64Array,
		lives: PackedFloat64Array, colors: PackedColorArray, octagon: PackedVector2Array,
		ring_transform: Transform3D, camera_transform: Transform3D,
		projection: Projection, viewport_size: Vector2) -> Dictionary:
	if not available() or not _backend.has_method("sparks"):
		return {}
	return _backend.sparks(ring, gaps, angles, radii, sizes, ages, lives, colors,
		octagon, ring_transform, camera_transform, projection, viewport_size)


## 抗锯齿折线合批：offsets 每两条一组，第 s 条折线是 points[offsets[2s] .. offsets[2s+1])。
## 折线之间可以共用点（同一段弧上叠几条不同宽度的描边），不必复制点。
## 返回 {points, colors, uvs, indices}，UV 落在 v=0（默认白色贴图行）。
## 几何和引擎抗锯齿三带逐顶点相同（见 addons/tamaki_draw/README.md）。
static func aa_batch_available() -> bool:
	return available() and _backend.has_method("aa_batch")


static func aa_batch(points: PackedVector2Array, offsets: PackedInt32Array,
		widths: PackedFloat64Array, colors: PackedColorArray) -> Dictionary:
	if not aa_batch_available():
		return {}
	return _backend.aa_batch(points, offsets, widths, colors)


## 同一条折线上的多条描边（描边/填充/高光）合成一批：widths/colors 一一对应。
static func aa_stack_available() -> bool:
	return available() and _backend.has_method("aa_stack")


static func aa_stack(points: PackedVector2Array, widths: PackedFloat64Array,
		colors: PackedColorArray) -> Dictionary:
	if not aa_stack_available():
		return {}
	return _backend.aa_stack(points, widths, colors)


## 轨道光带整批 AA：和 glow_lines 同样的几何/颜色，但直接输出一个 triangle array。
static func glow_lines_aa(projected: PackedVector2Array, steps: int,
		light_alpha: PackedFloat64Array, light_colors: PackedColorArray,
		band_lighten: PackedFloat64Array, band_alpha: PackedFloat64Array,
		band_widths: PackedFloat64Array) -> Dictionary:
	if not available() or not _backend.has_method("glow_lines_aa"):
		return {}
	return _backend.glow_lines_aa(projected, steps, light_alpha, light_colors, band_lighten,
		band_alpha, band_widths)


## 音符条带合批：底光（glow_width<=0 时不画）+ 色芯 + 白边，一张按列拼的图集一次提交。## core_u/edge_u 是图集里纯白列和横截面列的采样位置。返回 {points, colors, uvs, indices}。
static func band_merge_available() -> bool:
	return available() and _backend.has_method("band_merge")


static func band_merge(points: PackedVector2Array, core_half: float, edge_half: float,
		core_color: Color, edge_color: Color, core_u: float, edge_u: float,
		glow_width: float, glow_color: Color) -> Dictionary:
	if not band_merge_available():
		return {}
	return _backend.band_merge(points, core_half, edge_half, core_color, edge_color, core_u,
		edge_u, glow_width, glow_color)


## 一层 2D 图元整批：ops 按绘制顺序排列，返回一份 {points, colors, uvs, indices}，
## 一次 canvas_item_add_triangle_array 提交。每种图元的顶点/索引和对应的引擎 draw_*
## 命令逐位相同（见 addons/tamaki_draw/README.md 的「图元批」）。
## uv 是纯色图元（折线/圆/多边形）采样的白色纹素位置，必须落在纯白图块里。
static func draw_batch_available() -> bool:
	return available() and _backend.has_method("draw_batch")


static func draw_batch(ops: Array, uv_u: float = 0.5, uv_v: float = 0.5) -> Dictionary:
	if not draw_batch_available():
		return {}
	return _backend.draw_batch(ops, uv_u, uv_v)


## 有状态的图元批（TamakiDrawBatch）：一层里每个图元一次调用、只传 Packed 数组，
## submit() 在原生层直接提交。旧库没有这个类时返回 null，调用方走逐条绘制。
static func batch_class() -> bool:
	return available() and ClassDB.class_exists("TamakiDrawBatch")


static func new_batch() -> Object:
	if not batch_class():
		return null
	var batch: Object = ClassDB.instantiate("TamakiDrawBatch")
	if batch == null or not batch.has_method("submit"):
		return null
	return batch


## storyboard 逐帧状态求值器（TamakiStoryboardSampler）。旧库没有这个类时返回 null，
## 调用方回退到 GDScript 的 sample_flat()。
static func storyboard_sampler() -> Object:
	if not available():
		return null
	if not ClassDB.class_exists("TamakiStoryboardSampler"):
		return null
	var sampler: Object = ClassDB.instantiate("TamakiStoryboardSampler")
	if sampler == null or not sampler.has_method("setup") or not sampler.has_method("sample"):
		return null
	return sampler
