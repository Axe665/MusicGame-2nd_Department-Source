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
