class_name NoteBatch
extends RefCounted

## 把一帧内同一种贴片四边形写进一个 MultiMesh，最后 flush 一次。
## 贴图可以是 1×1 白图（纯色层），也可以是 NoteSkin 里的横截面纹理。

static var _white: ImageTexture

var _multi := MultiMesh.new()
var _count := 0
var _capacity := 0


func _init() -> void:
	_multi.transform_format = MultiMesh.TRANSFORM_2D
	_multi.use_colors = true
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	_multi.mesh = quad


static func white() -> Texture2D:
	if _white == null:
		var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		image.set_pixel(0, 0, Color.WHITE)
		_white = ImageTexture.create_from_image(image)
	return _white


func count() -> int:
	return _count


func add_quad(center: Vector2, quad_size: Vector2, angle: float, color: Color) -> void:
	if quad_size.x <= 0.0 or quad_size.y <= 0.0:
		return
	if _count >= _capacity:
		_capacity = maxi(64, _capacity * 2 if _capacity > 0 else 64)
		_multi.instance_count = _capacity
	_multi.set_instance_transform_2d(_count, Transform2D(angle, quad_size, 0.0, center))
	_multi.set_instance_color(_count, color)
	_count += 1


## 一段线：长度沿 a→b，宽度垂直。
func add_segment(a: Vector2, b: Vector2, width: float, color: Color) -> void:
	var delta := b - a
	var length := delta.length()
	if length <= 0.0001 or width <= 0.0:
		return
	add_quad((a + b) * 0.5, Vector2(length, width), delta.angle(), color)


func flush(canvas: CanvasItem, texture: Texture2D = null) -> void:
	if _count <= 0:
		return
	_multi.visible_instance_count = _count
	canvas.draw_multimesh(_multi, texture if texture != null else white())
	_count = 0
