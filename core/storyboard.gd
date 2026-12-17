class_name Storyboard
extends RefCounted

## osu! storyboard（.osb / .osu 内联 [Events]）的解析与求值。
## 移植自 ppy/osu 的 LegacyStoryboardDecoder + Storyboards/Commands/*，
## 以及 osu-framework 的 DefaultEasingFunction。
##
## 解析时就把 L（loop）展开成每一轮的绝对时间段，运行时只做二分查找 + 插值。

## 绘制顺序（先画的在下）：Video 在 Background 后面（对照 lazer 的 layer depth）。
const LAYERS := ["Video", "Background", "Fail", "Pass", "Foreground", "Overlay"]
const FIELD_WIDTH := 640.0
const FIELD_HEIGHT := 480.0
const FIELD_WIDTH_WIDE := 854.0
## osu! 宽屏场以 320,240 为中心，左右各多 107；640 场从 0 开始。
const FIELD_ORIGIN_WIDE := -107.0


## 故事板设计坐标里的安全框；编辑器和试玩/导出共用这一份。
static func field_rect(wide: bool) -> Rect2:
	if wide:
		return Rect2(FIELD_ORIGIN_WIDE, 0.0, FIELD_WIDTH_WIDE, FIELD_HEIGHT)
	return Rect2(0.0, 0.0, FIELD_WIDTH, FIELD_HEIGHT)
const MAX_SEGMENTS_PER_KIND := 2048
## 热路径的命令种类下标：和 timeline 的字符串键一一对应。
const MOVE := 0
const X := 1
const Y := 2
const SCALE := 3
const VECTOR := 4
const ROTATION := 5
const COLOUR := 6
const ALPHA := 7
const ADDITIVE := 8
const FLIP_H := 9
const FLIP_V := 10
const KINDS := ["move", "x", "y", "scale", "vector", "rotation", "colour", "alpha", "additive", "flip_h", "flip_v"]
## 一个可见对象的绘制状态。每个 Sprite 自持一份、原地更新，避免每帧分配。
class State:
	## 静态字段在 build() 时拷一份：绘制阶段不再回查 Sprite，也就不会和 Sprite 互成引用环。
	var path := ""
	var layer := "Background"
	var origin := 0
	var pos := Vector2.ZERO
	var scale := Vector2.ONE
	var rotation := 0.0
	var alpha := 1.0
	var colour := Color.WHITE
	var additive := false
	var frame := 0

## 一帧按绘制顺序排好的可见对象。列表被 sample_flat() 复用，调用方要当场用完。
class Frame:
	var states: Array = []
	var sprites: Array = []
	var count := 0

## 一条命令：时间已展开为绝对 ms。
class Command:
	var kind_name := ""
	var start: float = 0.0
	var end: float = 0.0
	## 原文件省略结束时间（如 `P,0,481,,A`）：开关命令持续到 sprite 结束/下一条同类命令。
	var open_end := false
	var easing: int = 0
	var from: Array = []
	var to: Array = []
	## 来自 L/T 块（或由它展开）：编辑器不单独列出，保存时也不重复写。
	var in_block := false

	func progress(ms: float) -> float:
		var span := end - start
		if span <= 0.0001:
			return 1.0
		return clampf((ms - start) / span, 0.0, 1.0)


## 一个可绘制对象（Sprite / Animation）。
class Sprite:
	var path := ""
	var layer := "Background"
	var origin := 0
	var pos := Vector2.ZERO
	var frames := 0
	var frame_delay := 0.0
	var loop_type := 0
	## Animation 与 Sprite 的区别只在文件写法，渲染都按帧序列画。
	var animation := false
	var commands: Array = []
	## 未展开的 loop 块：[{start, count, commands}]
	var loops: Array = []
	## 保存用的原始顺序：cmd / loop / trigger / raw。
	## 编辑器的结构化模型是 source of truth，但 L/T 只读，必须原样回写。
	var blocks: Array = []
	## kind_name -> Array[Command]，解析结束时构建。
	var timeline: Dictionary = {}
	var first_ms := INF
	var last_ms := -INF
	## 文件里的顺序：同图层内靠后的画在上面，必须保留。
	var order: int = 0
	## 生命周期（对齐 lazer 的 StoryboardSprite.StartTime / EndTimeForDisplay）：
	## 对象只在这段时间里存在，窗口外根本不画。
	var start_time: float = 0.0
	var end_time: float = 0.0
	## 第一个 alpha 命令的起始值 / 最后一个 alpha 命令的终值（窗口外快速剔除用）。
	var first_alpha := 1.0
	var last_alpha := 1.0
	## 每帧热路径用的预计算：只有一条命令的属性可以完全跳过二分查找。
	var _single: Dictionary = {}
	## 同一份数据按整数下标再存一份：热路径不再按字符串查 Dictionary。
	var _lists: Array = []
	var _ones: Array = []
	var _cursor_ids := PackedInt32Array()
	## 热路径：自持一份状态原地更新；首尾常量再各缓存一份，直接复用对象本身。
	var _state := State.new()
	var _fast_final: State = null
	var _fast_initial: State = null
	var _has_move := false
	var _has_x := false
	var _has_y := false
	var _has_scale := false
	var _has_vector := false
	var _has_rotation := false
	var _has_colour := false
	var _has_additive := false
	var _has_flip_h := false
	var _has_flip_v := false

	## 编辑器加命令：同时记进 blocks，保存时不会丢。
	func add(command: Command) -> void:
		add_render_only(command)
		blocks.append({"kind": "cmd", "command": command})

	## 只进渲染时间轴（loop 展开的副本、T 块里的命令）。
	func add_render_only(command: Command) -> void:
		commands.append(command)
		first_ms = minf(first_ms, command.start)
		last_ms = maxf(last_ms, command.end)

	func build() -> void:
		# 命令改了以后终态/初态缓存必须重算，否则拖完对象还停在旧位置。
		_final_ready = false
		_initial_ready = false
		_cursor.clear()
		# first_ms/last_ms 是分桶和快速路径的边界，命令改时间/删除后必须一起重算。
		first_ms = INF
		last_ms = -INF
		for command in commands:
			first_ms = minf(first_ms, (command as Command).start)
			last_ms = maxf(last_ms, (command as Command).end)
		timeline.clear()
		for command in commands:
			if not timeline.has(command.kind_name):
				timeline[command.kind_name] = []
			(timeline[command.kind_name] as Array).append(command)
		for key in timeline.keys():
			var list: Array = timeline[key]
			list.sort_custom(func(a: Command, b: Command) -> bool: return a.start < b.start)
			if list.size() > MAX_SEGMENTS_PER_KIND:
				list.resize(MAX_SEGMENTS_PER_KIND)
		_single.clear()
		for key in timeline.keys():
			var list: Array = timeline[key]
			if list.size() == 1:
				_single[key] = list[0]
		_lists.resize(KINDS.size())
		_ones.resize(KINDS.size())
		_cursor_ids.resize(KINDS.size())
		for i in KINDS.size():
			var row: Array = timeline.get(KINDS[i], [])
			_lists[i] = row
			_ones[i] = row[0] if row.size() == 1 else null
			_cursor_ids[i] = -1
		_fast_final = null
		_fast_initial = null
		_state.path = path
		_state.layer = layer
		_state.origin = origin
		_has_move = timeline.has("move")
		_has_x = timeline.has("x")
		_has_y = timeline.has("y")
		_has_scale = timeline.has("scale")
		_has_vector = timeline.has("vector")
		_has_rotation = timeline.has("rotation")
		_has_colour = timeline.has("colour")
		_has_additive = timeline.has("additive")
		_has_flip_h = timeline.has("flip_h")
		_has_flip_v = timeline.has("flip_v")
		first_alpha = 1.0
		last_alpha = 1.0
		var alpha_list: Array = timeline.get("alpha", [])
		if not alpha_list.is_empty():
			first_alpha = float((alpha_list[0] as Command).from[0])
			last_alpha = float((alpha_list[alpha_list.size() - 1] as Command).to[0])
		# StartTime / EndTimeForDisplay
		var earliest := INF
		var latest := -INF
		for command in commands:
			earliest = minf(earliest, (command as Command).start)
			latest = maxf(latest, (command as Command).end)
		if commands.is_empty():
			start_time = 0.0
			end_time = -1.0
		elif not alpha_list.is_empty():
			var first_alpha_command: Command = alpha_list[0]
			var first_visible: Command = null
			for command in alpha_list:
				var c := command as Command
				if float(c.from[0]) > 0.0 or float(c.to[0]) > 0.0:
					first_visible = c
					break
			if float(first_alpha_command.from[0]) == 0.0 and first_visible != null:
				start_time = first_visible.start
			else:
				start_time = earliest
			end_time = latest
		else:
			start_time = earliest
			end_time = latest

	func visible_at(ms: float) -> bool:
		# 没有命令的 sprite 在 osu 里 IsDrawable = false，不画。
		if commands.is_empty():
			return false
		return ms >= start_time and ms <= end_time

	## 终态 / 初态缓存：命令全部结束（或还没开始）的对象状态是常量，
	## 每帧重算 700 个常驻对象太贵，这里缓存一份直接复用。
	var _final_state: Dictionary = {}
	var _final_ready := false
	var _initial_state: Dictionary = {}
	var _initial_ready := false

	func state_at(ms: float, alpha: float) -> Dictionary:
		if commands.is_empty():
			if not _final_ready:
				_final_state = Storyboard.object_state(self, 0.0, alpha)
				_final_ready = true
			return _final_state
		if ms >= last_ms:
			if not _final_ready:
				_final_state = Storyboard.object_state(self, last_ms + 0.0001, last_alpha)
				_final_ready = true
			return _final_state
		if ms <= first_ms:
			if not _initial_ready:
				_initial_state = Storyboard.object_state(self, first_ms, first_alpha)
				_initial_ready = true
			return _initial_state
		return Storyboard.object_state(self, ms, alpha)

	## 每个属性的上一条命令下标：播放时时间单调前进，绝大多数帧都停在同一段里，
	## 命中缓存就是 O(1)，不用每帧二分。seek / 倒放时回退到二分。
	var _cursor: Dictionary = {}

	## 找到 ms 时刻生效的命令（带上一条命中缓存）。
	## ms 早于第一条命令时必须返回第一条：osu 的取值规则是「夹到第一关键帧」，
	## 否则 sprite 会先按默认值画（例如纯白 px.png 遮幅在 C 命令之前是白条）。
	func command_at(kind: String, ms: float) -> Command:
		var list: Array = timeline.get(kind, [])
		var count := list.size()
		if count == 0:
			return null
		var cached := int(_cursor.get(kind, -1))
		if cached >= 0 and cached < count:
			var c := list[cached] as Command
			if c.start <= ms and (cached + 1 >= count or (list[cached + 1] as Command).start > ms):
				return c
			# 只跳了一两条（60/120Hz 播放、或两个视图差几 ms）就顺着走，别二分。
			for step in range(1, 4):
				var forward := cached + step
				if forward < count:
					var f := list[forward] as Command
					if f.start <= ms and (forward + 1 >= count or (list[forward + 1] as Command).start > ms):
						_cursor[kind] = forward
						return f
				var backward := cached - step
				if backward >= 0:
					var b := list[backward] as Command
					if b.start <= ms and (backward + 1 >= count or (list[backward + 1] as Command).start > ms):
						_cursor[kind] = backward
						return b
		var lo := 0
		var hi := count - 1
		var found := -1
		# 小表直接线性（比二分少几次分支）。
		if count <= 6:
			for i in count:
				if (list[i] as Command).start <= ms:
					found = i
				else:
					break
		else:
			while lo <= hi:
				var mid := (lo + hi) / 2
				if (list[mid] as Command).start <= ms:
					found = mid
					lo = mid + 1
				else:
					hi = mid - 1
		var result := found if found >= 0 else 0
		_cursor[kind] = result
		return list[result]

	## 单分量命令插值（不分配数组）。
	func sample_float(kind: String, ms: float, fallback: float) -> float:
		var command := command_at(kind, ms)
		if command == null or command.from.is_empty():
			return fallback
		var a := float(command.from[0])
		var b := float(command.to[0]) if not command.to.is_empty() else a
		var progress := command.progress(ms)
		if progress >= 1.0:
			return b
		return lerpf(a, b, progress if command.easing == 0 else Easing.apply(command.easing, progress))

	## 开关型参数（P,A / P,H / P,V）：只在命令区间内为真，区间外回到 false。
	## sample_float 会把终值一直带下去，加色/翻转就会变成永久生效。
	func sample_flag(kind: String, ms: float) -> bool:
		var list: Array = timeline.get(kind, [])
		if list.is_empty():
			return false
		var active: Command = null
		for entry in list:
			if (entry as Command).start <= ms:
				active = entry
			else:
				break
		if active == null:
			return false
		return active.open_end or ms <= active.end

	## 双分量命令插值（M / V）。
	func sample_vec2(kind: String, ms: float, fallback: Vector2) -> Vector2:
		var command := command_at(kind, ms)
		if command == null or command.from.is_empty():
			return fallback
		var a := Vector2(float(command.from[0]), float(command.from[1]) if command.from.size() > 1 else float(command.from[0]))
		var b := a
		if command.to.size() > 0:
			b = Vector2(float(command.to[0]), float(command.to[1]) if command.to.size() > 1 else float(command.to[0]))
		var progress := command.progress(ms)
		if progress >= 1.0:
			return b
		return a.lerp(b, progress if command.easing == 0 else Easing.apply(command.easing, progress))

	## 颜色命令插值（C 的 RGB 三段）。
	func sample_colour(ms: float) -> Color:
		var command := command_at("colour", ms)
		if command == null or command.from.size() < 3:
			return Color.WHITE
		var a := Color(float(command.from[0]), float(command.from[1]), float(command.from[2]))
		var b := a
		if command.to.size() >= 3:
			b = Color(float(command.to[0]), float(command.to[1]), float(command.to[2]))
		var progress := command.progress(ms)
		if progress >= 1.0:
			return b
		return a.lerp(b, progress if command.easing == 0 else Easing.apply(command.easing, progress))

	## 整数下标版的命令查找：逻辑和 command_at() 完全一样，只是不再查 Dictionary。
	func command_at_id(id: int, ms: float) -> Command:
		var list: Array = _lists[id]
		var count := list.size()
		if count == 0:
			return null
		var cached := _cursor_ids[id]
		if cached >= 0 and cached < count:
			var c := list[cached] as Command
			if c.start <= ms and (cached + 1 >= count or (list[cached + 1] as Command).start > ms):
				return c
			for step in range(1, 4):
				var forward := cached + step
				if forward < count:
					var f := list[forward] as Command
					if f.start <= ms and (forward + 1 >= count or (list[forward + 1] as Command).start > ms):
						_cursor_ids[id] = forward
						return f
				var backward := cached - step
				if backward >= 0:
					var b := list[backward] as Command
					if b.start <= ms and (backward + 1 >= count or (list[backward + 1] as Command).start > ms):
						_cursor_ids[id] = backward
						return b
		var lo := 0
		var hi := count - 1
		var found := -1
		if count <= 6:
			for i in count:
				if (list[i] as Command).start <= ms:
					found = i
				else:
					break
		else:
			while lo <= hi:
				var mid := (lo + hi) / 2
				if (list[mid] as Command).start <= ms:
					found = mid
					lo = mid + 1
				else:
					hi = mid - 1
		var result := found if found >= 0 else 0
		_cursor_ids[id] = result
		return list[result]


	func sample_float_id(id: int, ms: float, fallback: float) -> float:
		var command := command_at_id(id, ms)
		if command == null:
			return fallback
		return Storyboard.sample_float_command(command, ms, fallback)


	func sample_vec2_id(id: int, ms: float, fallback: Vector2) -> Vector2:
		var command := command_at_id(id, ms)
		if command == null:
			return fallback
		return Storyboard.sample_vec2_command(command, ms, fallback)


	func sample_colour_id(id: int, ms: float) -> Color:
		var command := command_at_id(id, ms)
		if command == null:
			return Color.WHITE
		return Storyboard.sample_colour_command(command, ms)


	func sample_flag_id(id: int, ms: float) -> bool:
		var command := command_at_id(id, ms)
		if command == null:
			return false
		return ms >= command.start and (command.open_end or ms <= command.end)


	## 热路径：算出 ms 时刻的状态，原地写进 target。
	func _fill_state(ms: float, alpha: float, target: State) -> void:
		var pos := self.pos
		var command: Command = _ones[MOVE]
		if command != null:
			pos = Storyboard.sample_vec2_command(command, ms, pos)
		elif _has_move:
			pos = sample_vec2_id(MOVE, ms, pos)
		command = _ones[X]
		if command != null:
			pos.x = Storyboard.sample_float_command(command, ms, pos.x)
		elif _has_x:
			pos.x = sample_float_id(X, ms, pos.x)
		command = _ones[Y]
		if command != null:
			pos.y = Storyboard.sample_float_command(command, ms, pos.y)
		elif _has_y:
			pos.y = sample_float_id(Y, ms, pos.y)
		var scale := Vector2.ONE
		command = _ones[SCALE]
		if command != null:
			var uniform := Storyboard.sample_float_command(command, ms, 1.0)
			scale = Vector2(uniform, uniform)
		elif _has_scale:
			scale = Vector2.ONE * sample_float_id(SCALE, ms, 1.0)
		command = _ones[VECTOR]
		if command != null:
			scale = Storyboard.sample_vec2_command(command, ms, scale)
		elif _has_vector:
			scale = sample_vec2_id(VECTOR, ms, scale)
		var rotation := 0.0
		command = _ones[ROTATION]
		if command != null:
			rotation = Storyboard.sample_float_command(command, ms, 0.0)
		elif _has_rotation:
			rotation = sample_float_id(ROTATION, ms, 0.0)
		var colour := Color.WHITE
		command = _ones[COLOUR]
		if command != null:
			colour = Storyboard.sample_colour_command(command, ms)
		elif _has_colour:
			colour = sample_colour_id(COLOUR, ms)
		var additive := false
		command = _ones[ADDITIVE]
		if command != null:
			additive = ms >= command.start and (command.open_end or ms <= command.end)
		elif _has_additive:
			additive = sample_flag_id(ADDITIVE, ms)
		command = _ones[FLIP_H]
		if command != null:
			if ms >= command.start and (command.open_end or ms <= command.end):
				scale.x = -scale.x
		elif _has_flip_h and sample_flag_id(FLIP_H, ms):
			scale.x = -scale.x
		command = _ones[FLIP_V]
		if command != null:
			if ms >= command.start and (command.open_end or ms <= command.end):
				scale.y = -scale.y
		elif _has_flip_v and sample_flag_id(FLIP_V, ms):
			scale.y = -scale.y
		var index := 0
		if frames > 1 and frame_delay > 0.0:
			var elapsed := maxf(0.0, ms - first_ms)
			index = int(elapsed / frame_delay)
			if loop_type == 1:
				index = mini(index, frames - 1)
			else:
				index = index % frames
		target.pos = pos
		target.scale = scale
		target.rotation = rotation
		target.alpha = alpha
		target.colour = colour
		target.additive = additive
		target.frame = index


	func _copy_meta(target: State) -> void:
		target.path = path
		target.layer = layer
		target.origin = origin


	## 热路径入口：不可见/全透明返回 null；首尾常量直接返回缓存对象，不再算。
	func state_fast(ms: float) -> State:
		if commands.is_empty() or ms < start_time or ms > end_time:
			return null
		if ms >= last_ms:
			if _fast_final == null:
				_fast_final = State.new()
				_copy_meta(_fast_final)
				_fill_state(last_ms + 0.0001, last_alpha, _fast_final)
			return _fast_final if last_alpha > 0.004 else null
		if ms <= first_ms:
			if _fast_initial == null:
				_fast_initial = State.new()
				_copy_meta(_fast_initial)
				_fill_state(first_ms, first_alpha, _fast_initial)
			return _fast_initial if first_alpha > 0.004 else null
		var alpha := sample_float_id(ALPHA, ms, 1.0)
		if alpha <= 0.004:
			return null
		_fill_state(ms, alpha, _state)
		return _state


	## 某一类命令在 ms 时刻的插值结果（各分量分别插值）。
	func sample(kind: String, ms: float) -> Array:
		var list: Array = timeline.get(kind, [])
		if list.is_empty():
			return []
		var lo := 0
		var hi := list.size() - 1
		var found := -1
		while lo <= hi:
			var mid := (lo + hi) / 2
			var command: Command = list[mid]
			if command.start <= ms:
				found = mid
				lo = mid + 1
			else:
				hi = mid - 1
		if found < 0:
			var first: Command = list[0]
			return first.from
		var current: Command = list[found]
		var t := current.progress(ms)
		if t >= 1.0:
			return current.to
		var eased := t if current.easing == 0 else Easing.apply(current.easing, t)
		var out: Array = []
		for i in current.from.size():
			var a := float(current.from[i])
			var b := float(current.to[i]) if i < current.to.size() else a
			out.append(lerpf(a, b, eased))
		return out


## osu! 的缓动函数（移植自 osu-framework DefaultEasingFunction）。
class Easing:
	## 编辑器下拉用：只有编号是协议的一部分，名字仅作提示。
	static func name_of(id: int) -> String:
		return "线性" if id == 0 else "缓动 #%d" % id

	const ELASTIC_CONST := 2.0 * PI / 0.3
	const ELASTIC_CONST2 := 0.3 / 4.0
	const BACK_CONST := 1.70158
	const BACK_CONST2 := 1.70158 * 1.525
	const BOUNCE_CONST := 1.0 / 2.75
	const EXPO_OFFSET := 0.0009765625

	static func _offset_half() -> float:
		return pow(2.0, -10.0) * sin((0.5 - ELASTIC_CONST2) * ELASTIC_CONST)

	static func _offset_quarter() -> float:
		return pow(2.0, -10.0) * sin((0.25 - ELASTIC_CONST2) * ELASTIC_CONST)

	static func _offset_in_out() -> float:
		return pow(2.0, -10.0) * sin((1.0 - ELASTIC_CONST2 * 1.5) * ELASTIC_CONST / 1.5)

	static func apply(id: int, t: float) -> float:
		t = clampf(t, 0.0, 1.0)
		match id:
			0:
				return t
			1, 4:
				return t * (2.0 - t)
			2, 3:
				return t * t
			5:
				return t * t * 2.0 if t < 0.5 else 1.0 - (1.0 - t) * (1.0 - t) * 2.0
			6:
				return t * t * t
			7:
				var u := 1.0 - t
				return 1.0 - u * u * u
			8:
				if t < 0.5:
					return t * t * t * 4.0
				var u8 := 1.0 - t
				return 1.0 - u8 * u8 * u8 * 4.0
			9:
				return t * t * t * t
			10:
				var u10 := 1.0 - t
				return 1.0 - u10 * u10 * u10 * u10
			11:
				if t < 0.5:
					return t * t * t * t * 8.0
				var u11 := 1.0 - t
				return 1.0 - u11 * u11 * u11 * u11 * 8.0
			12:
				return t * t * t * t * t
			13:
				var u13 := 1.0 - t
				return 1.0 - u13 * u13 * u13 * u13 * u13
			14:
				if t < 0.5:
					return t * t * t * t * t * 16.0
				var u14 := 1.0 - t
				return 1.0 - u14 * u14 * u14 * u14 * u14 * 16.0
			15:
				return 1.0 - cos(t * PI * 0.5)
			16:
				return sin(t * PI * 0.5)
			17:
				return 0.5 - 0.5 * cos(PI * t)
			18:
				return pow(2.0, 10.0 * (t - 1.0)) + EXPO_OFFSET * (t - 1.0)
			19:
				return -pow(2.0, -10.0 * t) + 1.0 + EXPO_OFFSET * t
			20:
				if t < 0.5:
					return 0.5 * (pow(2.0, 20.0 * t - 10.0) + EXPO_OFFSET * (2.0 * t - 1.0))
				return 1.0 - 0.5 * (pow(2.0, -20.0 * t + 10.0) + EXPO_OFFSET * (-2.0 * t + 1.0))
			21:
				return 1.0 - sqrt(maxf(0.0, 1.0 - t * t))
			22:
				var u22 := 1.0 - t
				return sqrt(maxf(0.0, 1.0 - u22 * u22))
			23:
				var x := t * 2.0
				if x < 1.0:
					return 0.5 - 0.5 * sqrt(maxf(0.0, 1.0 - x * x))
				x -= 2.0
				return 0.5 * sqrt(maxf(0.0, 1.0 - x * x)) + 0.5
			24:
				return -pow(2.0, -10.0 + 10.0 * t) * sin((1.0 - ELASTIC_CONST2 - t) * ELASTIC_CONST) + pow(2.0, -11.0) * (1.0 - t)
			25:
				return pow(2.0, -10.0 * t) * sin((t - ELASTIC_CONST2) * ELASTIC_CONST) + 1.0 - pow(2.0, -11.0) * t
			26:
				return pow(2.0, -10.0 * t) * sin((0.5 * t - ELASTIC_CONST2) * ELASTIC_CONST) + 1.0 - _offset_half() * t
			27:
				return pow(2.0, -10.0 * t) * sin((0.25 * t - ELASTIC_CONST2) * ELASTIC_CONST) + 1.0 - _offset_quarter() * t
			28:
				var x28 := t * 2.0
				if x28 < 1.0:
					return -0.5 * (pow(2.0, -10.0 + 10.0 * x28) * sin((1.0 - ELASTIC_CONST2 * 1.5 - x28) * ELASTIC_CONST / 1.5) - _offset_in_out() * (1.0 - x28))
				x28 -= 1.0
				return 0.5 * (pow(2.0, -10.0 * x28) * sin((x28 - ELASTIC_CONST2 * 1.5) * ELASTIC_CONST / 1.5) - _offset_in_out() * x28) + 1.0
			29:
				return t * t * ((BACK_CONST + 1.0) * t - BACK_CONST)
			30:
				var u30 := 1.0 - t
				return u30 * u30 * ((BACK_CONST + 1.0) * u30 + BACK_CONST) + 1.0
			31:
				var x31 := t * 2.0
				if x31 < 1.0:
					return 0.5 * x31 * x31 * ((BACK_CONST2 + 1.0) * x31 - BACK_CONST2)
				x31 -= 2.0
				return 0.5 * (x31 * x31 * ((BACK_CONST2 + 1.0) * x31 + BACK_CONST2) + 2.0)
			32:
				var u32 := 1.0 - t
				if u32 < BOUNCE_CONST:
					return 1.0 - 7.5625 * u32 * u32
				if u32 < 2.0 * BOUNCE_CONST:
					u32 -= 1.5 * BOUNCE_CONST
					return 1.0 - (7.5625 * u32 * u32 + 0.75)
				if u32 < 2.5 * BOUNCE_CONST:
					u32 -= 2.25 * BOUNCE_CONST
					return 1.0 - (7.5625 * u32 * u32 + 0.9375)
				u32 -= 2.625 * BOUNCE_CONST
				return 1.0 - (7.5625 * u32 * u32 + 0.984375)
			33:
				var u33 := t
				if u33 < BOUNCE_CONST:
					return 7.5625 * u33 * u33
				if u33 < 2.0 * BOUNCE_CONST:
					u33 -= 1.5 * BOUNCE_CONST
					return 7.5625 * u33 * u33 + 0.75
				if u33 < 2.5 * BOUNCE_CONST:
					u33 -= 2.25 * BOUNCE_CONST
					return 7.5625 * u33 * u33 + 0.9375
				u33 -= 2.625 * BOUNCE_CONST
				return 7.5625 * u33 * u33 + 0.984375
			34:
				if t < 0.5:
					return 0.5 - 0.5 * apply(33, 1.0 - t * 2.0)
				return apply(33, (t - 0.5) * 2.0) * 0.5 + 0.5
			35:
				var u35 := 1.0 - t
				return u35 * pow(u35, 10.0) + 1.0
		return t


var sprites: Array = []
var background_offset := Vector2.ZERO
var widescreen := true
var source_name := ""
var referenced_files: Array[String] = []
var last_error := ""
## 不属于 Sprite/Animation 的 depth-0 行（背景 0,0、"视频 1,0"、采样 2,0 …）原样保留。
var event_lines: Array[String] = []
## [Events] 以外的段（目前见到的只有 [Variables]）原样保留。
var extra_sections: Array = []

## ── 运行时索引（性能） ────────────────────────────────────────────
## 3936 个 sprite 每帧全量求值太重：按 500ms 分桶，只查当前桶 + 常驻列表。
const BUCKET_MS := 500.0
## 一个 sprite 的可见跨度超过这个值就丢进常驻列表，避免桶里塞太多。
const BUCKET_MAX_SPAN_MS := 20000.0
var _buckets: Dictionary = {}
var _persistent: Array = []
var _index_ready := false
## 同一帧里背景层和前景层会用同一个 ms 查两次，缓存一次结果。
var _cache_ms := -INF
var _cache_result: Array[Dictionary] = []
## 热路径结果：复用同一份扁平数组和 Frame，避免每帧几百次分配。
var _flat_ms := -INF
var _flat_frame := Frame.new()
var _flat_states: Array = []
var _flat_sprites: Array = []
## 编辑代次：每次 invalidate/invalidate_values 加一，画布据此判断采样/几何缓存是否失效。
var generation := 0
## 原生求值器：可用时每帧只算一次 C++，GDScript 只把结果写回 State。
## 测试或扩展缺失时设为 false，退回下面的 GDScript 采样。
var use_native := true
var _sampler: Object = null
var _sampler_ready := false
## 已修改但还没同步进原生求值器的 sprite 下标。
var _sampler_dirty: Dictionary = {}
## 每建一次原生求值器加一；画布用它在重建后重传贴图。
var sampler_serial := 0
## 每个 sprite 的贴图编号；同一条 path 共用一个编号，贴图按编号打包传给原生层。
var _texture_paths := PackedStringArray()
var _texture_index := PackedInt32Array()


func build_index() -> void:
	_buckets.clear()
	_persistent.clear()
	for sprite in sprites:
		var s := sprite as Sprite
		if s.commands.is_empty():
			continue
		var span := s.end_time - s.start_time
		if span > BUCKET_MAX_SPAN_MS:
			_persistent.append(s)
			continue
		var from_bucket := int(floor(s.start_time / BUCKET_MS))
		var to_bucket := int(floor(s.end_time / BUCKET_MS))
		for b in range(from_bucket, to_bucket + 1):
			if not _buckets.has(b):
				_buckets[b] = []
			(_buckets[b] as Array).append(s)
	_index_ready = true


## 索引统计（调试/测试用）。
## 编辑后调用：索引与采样缓存都要重算（否则改完还画旧状态）。
func invalidate() -> void:
	generation += 1
	_index_ready = false
	_buckets.clear()
	_persistent.clear()
	_cache_ms = -INF
	_cache_result = []
	_flat_ms = -INF
	_flat_states.clear()
	_flat_sprites.clear()
	_flat_frame.count = 0
	_sampler = null
	_sampler_ready = false
	_sampler_dirty.clear()
	_texture_paths = PackedStringArray()
	_texture_index = PackedInt32Array()


## 只改了命令数值（拖动位置等，时间跨度/对象列表没变）：
## 保留分桶索引和贴图槽，只清采样缓存并临时禁用原生求值器，
## 编辑拖动时不会每帧重建 3936 个 sprite 的原生采样器。
## 显式 warm_native() 或 invalidate() 才会重建。
func invalidate_values() -> void:
	generation += 1
	_cache_ms = -INF
	_cache_result = []
	_flat_ms = -INF
	_flat_states.clear()
	_flat_sprites.clear()
	_flat_frame.count = 0
	_sampler = null
	_sampler_ready = true


## 只改了少量 sprite 的命令数值（画布拖动位置等，命令条数和时间段没变）：
## 保留原生求值器，标记脏 sprite，下次采样前用 C++ update_sprite() 原地同步。
## 结构变了（加/删命令、改时间）仍要调用 invalidate() 重建索引。
func invalidate_sprite(index: int) -> void:
	if index < 0 or index >= sprites.size():
		return
	generation += 1
	_cache_ms = -INF
	_cache_result = []
	_flat_ms = -INF
	_flat_states.clear()
	_flat_sprites.clear()
	_flat_frame.count = 0
	if _sampler != null and _sampler_ready:
		_sampler_dirty[index] = true


func invalidate_sprites(indices: Array) -> void:
	var any := false
	for raw in indices:
		var index := int(raw)
		if index < 0 or index >= sprites.size():
			continue
		if _sampler != null and _sampler_ready:
			_sampler_dirty[index] = true
		any = true
	if not any:
		return
	generation += 1
	_cache_ms = -INF
	_cache_result = []
	_flat_ms = -INF
	_flat_states.clear()
	_flat_sprites.clear()
	_flat_frame.count = 0


## 原生求值器当前是否就绪（不触发 60ms 级别的懒建）。
func native_ready() -> bool:
	return use_native and _sampler_ready and _sampler != null


## 同 path 的 sprite 共用一个贴图槽。路径顺序就是返回数组的顺序。
func _ensure_texture_index() -> void:
	if _texture_index.size() == sprites.size():
		return
	var seen: Dictionary = {}
	_texture_paths = PackedStringArray()
	_texture_index = PackedInt32Array()
	_texture_index.resize(sprites.size())
	for i in sprites.size():
		var path: String = (sprites[i] as Sprite).path
		var slot := int(seen.get(path, -1))
		if slot < 0:
			slot = _texture_paths.size()
			seen[path] = slot
			_texture_paths.append(path)
		_texture_index[i] = slot


## 去重后的 storyboard 素材路径；预览按这个顺序解析并传贴图。
func texture_paths() -> PackedStringArray:
	_ensure_texture_index()
	return _texture_paths


## 当前库是否支持直接提交一层故事板（比 GDScript 逐 sprite draw_* 快）。
func has_native_draw() -> bool:
	if not _ensure_sampler():
		return false
	return _sampler.has_method("draw_layer")


## 当前原生库是否支持按图层号取活跃对象（新版 GDExtension；旧库走全量 indices 回退）。
func has_native_layer_api() -> bool:
	if _sampler == null:
		return false
	return _sampler.has_method("draw_layer_id") and _sampler.has_method("pick_layer_id") \
		and _sampler.has_method("counts_visible")


## 当前库是否支持原生 MultiMesh 缓冲填充（图集 UV 进 CUSTOM_DATA）。
func has_native_multimesh() -> bool:
	if not _ensure_sampler():
		return false
	return _sampler.has_method("fill_multimesh") and _sampler.has_method("set_atlas_uv")


## 已建好的原生求值器（没有则 null），供 MultiMesh 路径直接调用避免每帧包一层。
func native_sampler() -> Object:
	if not _ensure_sampler():
		return null
	return _sampler


## 当前库是否支持一次调用填完所有 MultiMesh pass。
func has_native_multimesh_batch() -> bool:
	if not _ensure_sampler():
		return false
	return _sampler.has_method("fill_multimeshes") and _sampler.has_method("set_multimesh_passes")


## 每个 pass 的静态 sprite 下标顺序和 additive 标记，只在换谱/重建索引时传一次。
func configure_multimesh_passes(indices_list: Array, additive_flags: PackedByteArray) -> bool:
	if not has_native_multimesh_batch():
		return false
	return bool(_sampler.set_multimesh_passes(indices_list, additive_flags))


## 一次填完所有 pass 并直接写回 MultiMesh：返回 [count..., fill_us, apply_us]。
func fill_multimeshes(meshes: Array, ms: float, field_scale: float, field_offset: Vector2,
		view_size: Vector2, skip_background: bool) -> PackedInt32Array:
	if not _ensure_sampler() or _sampler == null:
		return PackedInt32Array()
	return _sampler.fill_multimeshes(meshes, ms, field_scale, field_offset,
		view_size, skip_background)


## 图集 UV 只在图集重建时传一次：每槽 4 个 float (u0, v0, du, dv)。
func set_atlas_uv(uv_rects: PackedFloat32Array, version: int) -> bool:
	if not _ensure_sampler() or not _sampler.has_method("set_atlas_uv"):
		return false
	return bool(_sampler.call("set_atlas_uv", uv_rects, version))


## 原生填 MultiMesh 缓冲：返回 {count, needed, overflow, buffer}；失败 count = -1。
func fill_multimesh(indices: PackedInt32Array, ms: float, field_scale: float,
		field_offset: Vector2, additive_only: bool, view_size: Vector2, capacity: int,
		skip_background: bool) -> Dictionary:
	if not has_native_multimesh():
		return {"count": -1}
	return _sampler.call("fill_multimesh", indices, ms, field_scale, field_offset,
		additive_only, view_size, capacity, skip_background)


## 贴图只在缓存代次变化时交给原生层一次；之后 draw_layer 不再逐 sprite 查 Resource。
func set_textures(textures: Array, sizes: PackedVector2Array, boost: PackedFloat64Array,
		version: int) -> bool:
	if not _ensure_sampler() or not _sampler.has_method("set_textures"):
		return false
	_sampler.call("set_textures", textures, sizes, boost, version)
	return true


## 原生层直接画一层；成功返回绘制数量，失败返回 -1（调用方走 GDScript 回退）。
func draw_layer(canvas_rid: RID, indices: PackedInt32Array, ms: float,
		field_scale: float, field_offset: Vector2, additive_only: bool,
		view_size: Vector2) -> int:
	if not has_native_draw():
		return -1
	return int(_sampler.call("draw_layer", canvas_rid, indices, ms, field_scale, field_offset,
		additive_only, view_size))


## 原生层只遍历该图层的活跃对象直接绘制；旧库返回 -1，由调用方走 draw_layer/GDScript 回退。
func draw_layer_id(canvas_rid: RID, layer: int, ms: float, field_scale: float,
		field_offset: Vector2, additive_only: bool, view_size: Vector2) -> int:
	if not has_native_layer_api():
		return -1
	return int(_sampler.call("draw_layer_id", canvas_rid, layer, ms, field_scale, field_offset,
		additive_only, view_size))


## 按图层号在原生活跃列表里拾取；旧库返回 -1。
func pick_layer_id(layer: int, point: Vector2, ms: float, field_scale: float,
		field_offset: Vector2, view_size: Vector2) -> int:
	if not _ensure_sampler() or not has_native_layer_api():
		return -1
	return int(_sampler.call("pick_layer_id", point, layer, ms, field_scale, field_offset,
		view_size))


## 原生读数：隐藏位掩码按 Storyboard.LAYERS 顺序；返回 (visible, total)，不可用返回 (-1, -1)。
func counts_native(ms: float, hidden_mask: int) -> Vector2i:
	if not _ensure_sampler() or not has_native_layer_api():
		return Vector2i(-1, -1)
	var counts: PackedInt32Array = _sampler.call("counts_visible", ms, hidden_mask)
	if counts.size() < 2:
		return Vector2i(-1, -1)
	return Vector2i(counts[0], counts[1])


## 原生层是否支持把单个 sprite 的数值修改原地同步（不重建求值器）。
func has_native_update() -> bool:
	if not _ensure_sampler() or _sampler == null:
		return false
	return _sampler.has_method("update_sprite")


## 原生层是否支持按坐标拾取（编辑器画布命中）。
func has_native_pick() -> bool:
	return use_native and _sampler_ready and _sampler != null and _sampler.has_method("pick")


## 在一层 sprite 下标里按坐标拾取最上层对象；未命中返回 -1。
func pick(point: Vector2, indices: PackedInt32Array, ms: float, field_scale: float,
		field_offset: Vector2, view_size: Vector2) -> int:
	if not _ensure_sampler() or _sampler == null or not _sampler.has_method("pick"):
		return -1
	return int(_sampler.call("pick", point, indices, ms, field_scale, field_offset, view_size))


## 原生求一个 sprite 在当前时刻的状态（测试/读数用）；没有原生层返回空字典。
func sample_sprite(index: int, ms: float) -> Dictionary:
	if not _ensure_sampler() or _sampler == null or not _sampler.has_method("sample_sprite"):
		return {}
	return _sampler.call("sample_sprite", index, ms)


## 换谱/准备阶段预热原生求值器：大谱面 setup 要几十毫秒，别留到第一帧游玩。
func warm_native() -> void:
	if _sampler_ready and _sampler == null:
		_sampler_ready = false
	_ensure_sampler()


## 懒建原生求值器：解析完成后第一次采样时 setup 一次，之后每帧 sample。
func _ensure_sampler() -> bool:
	if _sampler_ready:
		if _sampler != null and not _sampler_dirty.is_empty():
			if not _flush_sampler_dirty():
				return false
		return _sampler != null
	_sampler_ready = true
	if not use_native:
		return false
	var sampler := NativeDraw.storyboard_sampler()
	if sampler == null:
		return false
	_ensure_texture_index()
	if not bool(sampler.setup(sprites, _texture_index)):
		return false
	_sampler = sampler
	_sampler_dirty.clear()
	sampler_serial += 1
	return true


func _flush_sampler_dirty() -> bool:
	if _sampler == null:
		return false
	if not _sampler.has_method("update_sprite"):
		# 旧版 GDExtension 没有增量接口：退回完整重建。
		_sampler = null
		_sampler_ready = false
		_sampler_dirty.clear()
		return false
	_ensure_texture_index()
	var dirty: Dictionary = _sampler_dirty
	_sampler_dirty = {}
	for raw in dirty.keys():
		var index := int(raw)
		if index < 0 or index >= sprites.size():
			continue
		if _texture_index.size() <= index:
			_sampler = null
			_sampler_ready = false
			return false
		if not bool(_sampler.call("update_sprite", index, sprites[index], _texture_index[index])):
			# 结构或时间段变了，增量同步不适用：下次采样走回退，等 warm_native()/重建。
			_sampler = null
			_sampler_ready = true
			return false
	return true


func index_stats() -> Dictionary:
	if not _index_ready:
		build_index()
	var bucket_sizes := 0
	for key in _buckets.keys():
		bucket_sizes = maxi(bucket_sizes, (_buckets[key] as Array).size())
	return {"buckets": _buckets.size(), "persistent": _persistent.size(), "max_bucket": bucket_sizes}


## 谱面背景图是否被 storyboard 的 Background 层替代（对照 lazer Storyboard.ReplacesBackground）。
## 谱面包会给素材加 "00_" 前缀避免重名，比较前先剥掉——否则包里的谱面背景永远
## 被认为“没被替代”，静态底图会垫在故事板下面，黑屏/淡入全被一张图挡住。
func replaces_background(background_file: String) -> bool:
	if background_file.is_empty():
		return false
	var target := _asset_base_name(background_file.get_file())
	for sprite in sprites:
		var s := sprite as Sprite
		if s.layer == "Background" and _asset_base_name(s.path.get_file()) == target:
			return true
	return false


static func _asset_base_name(file_name: String) -> String:
	var clean := file_name.to_lower()
	while clean.length() > 3 and clean[2] == "_" \
			and clean[0] >= "0" and clean[0] <= "9" \
			and clean[1] >= "0" and clean[1] <= "9":
		clean = clean.substr(3)
	return clean


## 从文本解析（.osb 或 .osu 的 [Events] 段都可）。
## 无损原则：Sprite/Animation 类型、L/T 块、P,* 参数、背景/视频事件行、[Variables]
## 都要能原样写回；渲染用的 commands 是展开后的副本（in_block = true）。
static func load_file(path: String) -> Storyboard:
	var text: String = FileAccess.get_file_as_string(path)
	return parse(text, path.get_file()) if not text.is_empty() else null


static func parse(text: String, source_name_in: String = "") -> Storyboard:
	var sb := Storyboard.new()
	sb.source_name = source_name_in
	if text.begins_with(String.chr(0xFEFF)):
		text = text.substr(1)
	var clean := text.replace("\r\n", "\n").replace("\r", "\n")
	var lines := clean.split("\n")
	var variables := _collect_variables(lines)
	var current: Sprite = null
	var loop: Dictionary = {}
	var trigger: Dictionary = {}
	var in_events := false
	var has_sections := false
	for line in lines:
		var raw := line.strip_edges()
		if raw.is_empty() or raw.begins_with("//"):
			continue
		if raw.begins_with("[") and raw.ends_with("]"):
			has_sections = true
			var section := raw.substr(1, raw.length() - 2)
			in_events = section.to_lower() == "events"
			current = null
			loop = {}
			trigger = {}
			if not in_events:
				sb.extra_sections.append({"name": section, "lines": []})
			continue
		if has_sections and not in_events:
			if not sb.extra_sections.is_empty():
				(sb.extra_sections[-1]["lines"] as Array).append(raw)
			continue
		var depth := 0
		for ch in line:
			if ch == " " or ch == "_":
				depth += 1
			else:
				break
		var parsed_line := _substitute_variables(raw, variables)
		var parts := _split_csv(parsed_line)
		if depth == 0:
			loop = {}
			trigger = {}
			current = null
			var type := String(parts[0]).strip_edges()
			# osu! 事件别名：4=Sprite, 6=Animation, 1=Video, 0=Background, 2=Break, 3=Colour, 5=Sample。
			match type:
				"4":
					type = "Sprite"
				"6":
					type = "Animation"
				"1":
					type = "Video"
			if type == "Sprite" and parts.size() >= 6:
				current = Sprite.new()
				current.layer = _clean_layer(parts[1])
				current.origin = _clean_origin(parts[2])
				current.path = _clean_path(parts[3])
				current.pos = Vector2(_float(parts[4]), _float(parts[5]))
				current.order = sb.sprites.size()
				sb.sprites.append(current)
				sb._note_reference(current.path)
			elif type == "Animation" and parts.size() >= 8:
				current = Sprite.new()
				current.animation = true
				current.layer = _clean_layer(parts[1])
				current.origin = _clean_origin(parts[2])
				current.path = _clean_path(parts[3])
				current.pos = Vector2(_float(parts[4]), _float(parts[5]))
				current.frames = maxi(1, int(_float_at(parts, 6, 1.0)))
				current.frame_delay = maxf(1.0, _float_at(parts, 7, 100.0))
				current.loop_type = int(_float_at(parts, 8, 0.0))
				current.order = sb.sprites.size()
				sb.sprites.append(current)
				sb._note_reference(current.path)
			elif type == "0" and parts.size() > 4:
				sb.background_offset = Vector2(_float(parts[3]), _float(parts[4]))
				sb.event_lines.append(raw)
			else:
				sb.event_lines.append(raw)
			continue
		if current == null:
			continue
		# 深度 1 = sprite 级命令；更深 = L/T 块的子命令。
		# 关键：sprite 级命令必须结束当前 L/T 块，否则同缩进的后续命令会被吞进循环。
		if depth <= 1:
			loop = {}
		var kind := String(parts[0]).strip_edges()
		if depth == 1 and kind == "L" and parts.size() >= 3:
			loop = {"start": _float(parts[1]), "count": maxi(0, int(_float(parts[2]))), "commands": []}
			current.loops.append(loop)
			trigger = {}
			current.blocks.append({"kind": "loop", "loop": loop})
			continue
		if depth == 1 and kind == "T":
			trigger = {"header": raw, "commands": []}
			loop = {}
			current.blocks.append({"kind": "trigger", "trigger": trigger})
			continue
		if depth >= 2 and (kind == "L" or kind == "T"):
			# 嵌套块：记成原文，不参与渲染。
			current.blocks.append({"kind": "raw", "text": raw})
			continue
		var command := _parse_command(parts)
		if command == null:
			current.blocks.append({"kind": "raw", "text": raw})
			continue
		if not trigger.is_empty():
			# T 块只在 Passing/Failing 演出里生效；编辑器和试玩都不该全程播放。
			(trigger["commands"] as Array).append(command)
		elif not loop.is_empty():
			command.in_block = true
			(loop["commands"] as Array).append(command)
		else:
			current.add(command)
	for sprite in sb.sprites:
		_expand_loops(sprite)
		(sprite as Sprite).build()
	return sb


## RhyDive/稳定版都接受带引号的逗号路径；简单的 CSV 拆分会把它截断。
static func _split_csv(line: String) -> PackedStringArray:
	var out := PackedStringArray()
	var current := ""
	var quoted := false
	for i in line.length():
		var ch := line[i]
		if ch == "\"":
			quoted = not quoted
			current += ch
		elif ch == "," and not quoted:
			out.append(current)
			current = ""
		else:
			current += ch
	out.append(current)
	return out


## [Variables] 里的 `$name = value`，按变量名长度降序替换（避免 $a 吃掉 $ab）。
static func _collect_variables(lines: PackedStringArray) -> Array:
	var found: Dictionary = {}
	var in_variables := false
	for line in lines:
		var raw := line.strip_edges()
		if raw.is_empty() or raw.begins_with("//"):
			continue
		if raw.begins_with("[") and raw.ends_with("]"):
			in_variables = raw.substr(1, raw.length() - 2).to_lower() == "variables"
			continue
		if not in_variables:
			continue
		var eq := raw.find("=")
		if eq <= 0:
			continue
		var key := raw.substr(0, eq).strip_edges()
		if not key.begins_with("$") or key.length() < 2:
			continue
		found[key] = raw.substr(eq + 1).strip_edges()
	if found.is_empty():
		return []
	var pairs: Array = []
	for key: String in found.keys():
		pairs.append([key, found[key]])
	pairs.sort_custom(func(a: Array, b: Array) -> bool: return String(a[0]).length() > String(b[0]).length())
	return pairs


static func _substitute_variables(line: String, variables: Array) -> String:
	if variables.is_empty() or not line.contains("$"):
		return line
	for pair in variables:
		line = line.replace(String(pair[0]), String(pair[1]))
	return line


## 把每个 L 块展开成绝对时间的命令。
static func _expand_loops(sprite: Sprite) -> void:
	for loop in sprite.loops:
		var commands: Array = (loop as Dictionary)["commands"]
		if commands.is_empty() or int((loop as Dictionary)["count"]) <= 0:
			continue
		var length := 0.0
		for command in commands:
			length = maxf(length, (command as Command).end)
		if length <= 0.0:
			continue
		var start := float((loop as Dictionary)["start"])
		for iteration in int((loop as Dictionary)["count"]):
			var offset := start + float(iteration) * length
			for command in commands:
				var copy := Command.new()
				copy.kind_name = (command as Command).kind_name
				copy.start = (command as Command).start + offset
				copy.end = (command as Command).end + offset
				copy.easing = (command as Command).easing
				copy.from = (command as Command).from
				copy.to = (command as Command).to
				copy.in_block = true
				sprite.add_render_only(copy)


## 编辑改完 L 块的原始命令后重建展开副本（保留非块内命令）。
static func rebuild_loop_commands(sprite: Sprite) -> void:
	var kept: Array = []
	for entry in sprite.commands:
		var c := entry as Command
		if not c.in_block:
			kept.append(c)
	sprite.commands = kept
	_expand_loops(sprite)


## 删除一条命令时同步移掉 blocks/loops 里的引用，否则保存会把删掉的命令写回去。
static func remove_command(sprite: Sprite, command: Command) -> void:
	sprite.commands.erase(command)
	var kept_blocks: Array = []
	var loop_changed := false
	for block in sprite.blocks:
		var entry := block as Dictionary
		match String(entry.get("kind", "")):
			"cmd":
				if entry.get("command") != command:
					kept_blocks.append(entry)
			"loop":
				var commands: Array = (entry["loop"] as Dictionary)["commands"]
				if commands.has(command):
					commands.erase(command)
					loop_changed = true
				kept_blocks.append(entry)
			"trigger":
				var commands: Array = (entry["trigger"] as Dictionary)["commands"]
				if commands.has(command):
					commands.erase(command)
				kept_blocks.append(entry)
			_:
				kept_blocks.append(entry)
	sprite.blocks = kept_blocks
	for loop in sprite.loops:
		var commands: Array = (loop as Dictionary)["commands"]
		if commands.has(command):
			commands.erase(command)
			loop_changed = true
	if loop_changed:
		rebuild_loop_commands(sprite)


static func _parse_command(parts: PackedStringArray) -> Command:
	if parts.size() < 4:
		return null
	var kind_text := String(parts[0]).strip_edges()
	var easing := int(_float(parts[1]))
	var start := _float(parts[2])
	var end_text := String(parts[3]).strip_edges()
	var end := _float(end_text) if not end_text.is_empty() else start
	if end < start:
		end = start
	var command := Command.new()
	command.start = start
	command.end = end
	if kind_text == "P" and end_text.is_empty():
		command.open_end = true
	command.easing = easing
	match kind_text:
		"F":
			command.kind_name = "alpha"
			command.from = [_float_at(parts, 4, 1.0)]
			command.to = [_float_at(parts, 5, float(command.from[0]))]
		"S":
			command.kind_name = "scale"
			command.from = [_float_at(parts, 4, 1.0)]
			command.to = [_float_at(parts, 5, float(command.from[0]))]
		"V":
			command.kind_name = "vector"
			var x0 := _float_at(parts, 4, 1.0)
			var y0 := _float_at(parts, 5, 1.0)
			command.from = [x0, y0]
			command.to = [_float_at(parts, 6, x0), _float_at(parts, 7, y0)]
		"R":
			command.kind_name = "rotation"
			var r0 := _float_at(parts, 4, 0.0)
			command.from = [rad_to_deg(r0)]
			command.to = [rad_to_deg(_float_at(parts, 5, r0))]
		"M":
			command.kind_name = "move"
			var mx := _float_at(parts, 4, 0.0)
			var my := _float_at(parts, 5, 0.0)
			command.from = [mx, my]
			command.to = [_float_at(parts, 6, mx), _float_at(parts, 7, my)]
		"MX":
			command.kind_name = "x"
			command.from = [_float_at(parts, 4, 0.0)]
			command.to = [_float_at(parts, 5, float(command.from[0]))]
		"MY":
			command.kind_name = "y"
			command.from = [_float_at(parts, 4, 0.0)]
			command.to = [_float_at(parts, 5, float(command.from[0]))]
		"C":
			command.kind_name = "colour"
			var r0c := _float_at(parts, 4, 255.0)
			var g0c := _float_at(parts, 5, 255.0)
			var b0c := _float_at(parts, 6, 255.0)
			command.from = [r0c / 255.0, g0c / 255.0, b0c / 255.0]
			command.to = [_float_at(parts, 7, r0c) / 255.0, _float_at(parts, 8, g0c) / 255.0, _float_at(parts, 9, b0c) / 255.0]
		"P":
			var flag := String(parts[4]).strip_edges() if parts.size() > 4 else ""
			match flag:
				"A":
					command.kind_name = "additive"
					# osu 语义：参数出现即在这个区间生效，不是淡出。
					command.from = [1.0]
					command.to = [1.0]
				"H":
					command.kind_name = "flip_h"
					command.from = [1.0]
					command.to = [1.0]
				"V":
					command.kind_name = "flip_v"
					command.from = [1.0]
					command.to = [1.0]
				_:
					return null
		_:
			return null
	return command


static func _float(text: String) -> float:
	var value := text.strip_edges()
	return float(value) if not value.is_empty() else 0.0


static func _float_at(parts: PackedStringArray, index: int, fallback: float = 0.0) -> float:
	if index < 0 or index >= parts.size():
		return fallback
	var value := String(parts[index]).strip_edges()
	if value.is_empty():
		return fallback
	return float(value)


static func _clean_path(value: String) -> String:
	var path := value.strip_edges()
	if path.begins_with("\"") and path.ends_with("\"") and path.length() >= 2:
		path = path.substr(1, path.length() - 2)
	return path.replace("\\", "/").strip_edges()


static func _clean_layer(value: String) -> String:
	var layer := value.strip_edges()
	if layer in LAYERS:
		return layer
	var lower := layer.to_lower()
	for known in LAYERS:
		if String(known).to_lower() == lower:
			return String(known)
	return "Background"


static func _clean_origin(value: String) -> int:
	match value.strip_edges():
		"TopLeft":
			return 0
		"TopCentre":
			return 1
		"TopRight":
			return 2
		"CentreLeft":
			return 3
		"Centre":
			return 4
		"CentreRight":
			return 5
		"BottomLeft":
			return 6
		"BottomCentre":
			return 7
		"BottomRight":
			return 8
	return 0


func _note_reference(path: String) -> void:
	if path.is_empty():
		return
	if not referenced_files.has(path):
		referenced_files.append(path)


## 写回 .osb 文本（供故事板编辑器保存 / 导出）。
## 必须无损：对象类型、L/T 块、P,* 参数、背景/视频事件行、[Variables] 全部保留。
func to_osb_text() -> String:
	var lines: Array[String] = ["[Events]"]
	for raw in event_lines:
		lines.append(raw)
	for sprite in sprites:
		var s := sprite as Sprite
		if s.animation:
			lines.append('Animation,%s,%s,"%s",%s,%s,%d,%s,%d' % [
				s.layer, _origin_name(s.origin), s.path, _fmt(s.pos.x), _fmt(s.pos.y),
				maxi(1, s.frames), _fmt(s.frame_delay), s.loop_type])
		else:
			lines.append('Sprite,%s,%s,"%s",%s,%s' % [
				s.layer, _origin_name(s.origin), s.path, _fmt(s.pos.x), _fmt(s.pos.y)])
		for block in s.blocks:
			match String(block.get("kind", "")):
				"cmd":
					var text := _command_text(block["command"] as Command)
					if not text.is_empty():
						lines.append(" " + text)
				"loop":
					var loop: Dictionary = block["loop"]
					lines.append(" L,%s,%d" % [_fmt(float(loop["start"])), int(loop["count"])])
					for command in loop["commands"]:
						lines.append("  " + _command_text(command as Command))
				"trigger":
					var trigger: Dictionary = block["trigger"]
					lines.append(" " + String(trigger["header"]))
					for command in trigger["commands"]:
						lines.append("  " + _command_text(command as Command))
				"raw":
					lines.append(" " + String(block["text"]))
	for extra in extra_sections:
		# 独立 .osb 只允许 [Variables]；把 .osu 的 [General]/[Editor] 抄进去会污染文件。
		if String((extra as Dictionary)["name"]).to_lower() != "variables":
			continue
		lines.append("")
		lines.append("[%s]" % String((extra as Dictionary)["name"]))
		for raw in (extra as Dictionary)["lines"]:
			lines.append(String(raw))
	return "\n".join(lines) + "\n"


static func _command_text(command: Command) -> String:
	var kind := command.kind_name
	var letter := ""
	var flag := ""
	match kind:
		"alpha":
			letter = "F"
		"scale":
			letter = "S"
		"rotation":
			letter = "R"
		"move":
			letter = "M"
		"x":
			letter = "MX"
		"y":
			letter = "MY"
		"vector":
			letter = "V"
		"colour":
			letter = "C"
		"additive":
			letter = "P"
			flag = "A"
		"flip_h":
			letter = "P"
			flag = "H"
		"flip_v":
			letter = "P"
			flag = "V"
		_:
			return ""
	var end_text := "" if command.open_end else _fmt(command.end)
	var head := "%s,%d,%s,%s" % [letter, command.easing, _fmt(command.start), end_text]
	if not flag.is_empty():
		# osu 的写法是 P,<easing>,<start>,<end>,<A|H|V>；参数在最后一位，
		# 之前把 A 拼进包头会让重解析读到 parts[4]="1000" 而整条命令消失。
		return "%s,%s" % [head, flag]
	match kind:
		"rotation":
			return "%s,%s,%s" % [head, _fmt(float(command.from[0]) * PI / 180.0), _fmt(float(command.to[0]) * PI / 180.0)]
		"alpha", "scale", "x", "y":
			return "%s,%s,%s" % [head, _fmt(float(command.from[0])), _fmt(float(command.to[0]))]
		"move", "vector":
			return "%s,%s,%s,%s,%s" % [head, _fmt(float(command.from[0])), _fmt(float(command.from[1])), _fmt(float(command.to[0])), _fmt(float(command.to[1]))]
		"colour":
			return "%s,%d,%d,%d,%d,%d,%d" % [head,
				roundi(float(command.from[0]) * 255.0), roundi(float(command.from[1]) * 255.0), roundi(float(command.from[2]) * 255.0),
				roundi(float(command.to[0]) * 255.0), roundi(float(command.to[1]) * 255.0), roundi(float(command.to[2]) * 255.0)]
	return head


static func _origin_name(origin: int) -> String:
	match origin:
		1:
			return "TopCentre"
		2:
			return "TopRight"
		3:
			return "CentreLeft"
		4:
			return "Centre"
		5:
			return "CentreRight"
		6:
			return "BottomLeft"
		7:
			return "BottomCentre"
		8:
			return "BottomRight"
	return "TopLeft"


static func _fmt(value: float) -> String:
	if absf(value - roundf(value)) < 0.0005:
		return "%d" % roundi(value)
	return "%.5f" % value


## 新建一个空故事板（编辑器的「新建」用）。
static func create_blank() -> Storyboard:
	return Storyboard.new()


## 编辑器：加一个 sprite。
func add_sprite(path: String, layer: String = "Background", origin: int = 4, pos: Vector2 = Vector2(320, 240)) -> Sprite:
	var sprite := Sprite.new()
	sprite.path = path
	sprite.layer = layer
	sprite.origin = origin
	sprite.pos = pos
	sprite.order = sprites.size()
	sprites.append(sprite)
	_note_reference(path)
	invalidate()
	return sprite


## 编辑器：给 sprite 加一条命令（时间用绝对 ms）。
func add_command(sprite: Sprite, kind: String, easing: int, start: float, end: float, from: Array, to: Array) -> Command:
	var command := Command.new()
	command.kind_name = kind
	command.easing = easing
	command.start = start
	command.end = end
	command.from = from
	command.to = to
	sprite.add(command)
	sprite.build()
	invalidate()
	return command


## 热路径采样：按图层顺序排好，返回可复用的 State 对象列表。
## 返回的 Frame 会被复用，调用方要当场用完；预览/试玩走这条，编辑器画布走 sample()。
func sample_flat(ms: float, use_sampler: bool = true) -> Frame:
	if ms == _flat_ms:
		return _flat_frame
	_flat_ms = ms
	if use_sampler and _ensure_sampler():
		var native: Dictionary = _sampler.sample(ms)
		if not native.is_empty():
			var count := int(native.get("count", 0))
			var indices: PackedInt32Array = native.get("indices", PackedInt32Array())
			var positions: PackedVector2Array = native.get("pos", PackedVector2Array())
			var scales: PackedVector2Array = native.get("scale", PackedVector2Array())
			var rotations: PackedFloat64Array = native.get("rotation", PackedFloat64Array())
			var alphas: PackedFloat64Array = native.get("alpha", PackedFloat64Array())
			var colours: PackedColorArray = native.get("colour", PackedColorArray())
			var frames: PackedInt32Array = native.get("frame", PackedInt32Array())
			var additive: PackedByteArray = native.get("additive", PackedByteArray())
			if indices.size() >= count and positions.size() >= count \
					and scales.size() >= count and rotations.size() >= count \
					and alphas.size() >= count and colours.size() >= count \
					and frames.size() >= count and additive.size() >= count:
				_flat_states.clear()
				_flat_sprites.clear()
				for i in count:
					var sprite := sprites[indices[i]] as Sprite
					var state := sprite._state
					state.pos = positions[i]
					state.scale = scales[i]
					state.rotation = rotations[i]
					state.alpha = alphas[i]
					state.colour = colours[i]
					state.frame = frames[i]
					state.additive = additive[i] != 0
					_flat_states.append(state)
					_flat_sprites.append(sprite)
				_flat_frame.states = _flat_states
				_flat_frame.sprites = _flat_sprites
				_flat_frame.count = count
				return _flat_frame
	if not _index_ready:
		build_index()
	var bucket: Array = _buckets.get(int(floor(ms / BUCKET_MS)), [])
	_flat_states.clear()
	_flat_sprites.clear()
	var n := 0
	# 两个列表各自按文件顺序排好，这里归并一次，保证同图层里的遮挡关系不变。
	var i := 0
	var j := 0
	while i < _persistent.size() or j < bucket.size():
		var a: Sprite = _persistent[i] if i < _persistent.size() else null
		var b: Sprite = bucket[j] if j < bucket.size() else null
		var s: Sprite
		if b == null or (a != null and a.order <= b.order):
			s = a
			i += 1
		else:
			s = b
			j += 1
		var state := s.state_fast(ms)
		if state != null:
			_flat_states.append(state)
			_flat_sprites.append(s)
			n += 1
	_flat_frame.states = _flat_states
	_flat_frame.sprites = _flat_sprites
	_flat_frame.count = n
	return _flat_frame


## 时刻 ms 的可见对象（已按图层顺序排好）。编辑器画布/测试用，比 sample_flat 多一层字典。
func sample(ms: float) -> Array[Dictionary]:
	if ms == _cache_ms:
		return _cache_result
	# 原生求值器已就绪时直接用；编辑后失效则走 GDScript 回退，避免主线程重建。
	var frame := sample_flat(ms, native_ready())
	_cache_ms = ms
	var result: Array[Dictionary] = []
	for k in frame.count:
		var state := frame.states[k] as State
		var s := frame.sprites[k] as Sprite
		result.append({
			"path": s.path,
			"layer": s.layer,
			"origin": s.origin,
			"pos": state.pos,
			"scale": state.scale,
			"rotation": state.rotation,
			"alpha": state.alpha,
			"colour": state.colour,
			"additive": state.additive,
			"frame": state.frame,
			"sprite": s,
		})
	_cache_result = result
	return result


## 只有一条命令时的插值：跳过分组查找，直接算 from→to。
static func sample_float_command(command: Command, ms: float, fallback: float) -> float:
	if command.from.is_empty():
		return fallback
	var a := float(command.from[0])
	var b := float(command.to[0]) if not command.to.is_empty() else a
	var progress := command.progress(ms)
	if progress >= 1.0:
		return b
	return lerpf(a, b, progress if command.easing == 0 else Easing.apply(command.easing, progress))


static func sample_vec2_command(command: Command, ms: float, fallback: Vector2) -> Vector2:
	if command.from.is_empty():
		return fallback
	var a := Vector2(float(command.from[0]), float(command.from[1]) if command.from.size() > 1 else float(command.from[0]))
	var b := a
	if command.to.size() > 0:
		b = Vector2(float(command.to[0]), float(command.to[1]) if command.to.size() > 1 else float(command.to[0]))
	var progress := command.progress(ms)
	if progress >= 1.0:
		return b
	return a.lerp(b, progress if command.easing == 0 else Easing.apply(command.easing, progress))


static func sample_colour_command(command: Command, ms: float) -> Color:
	if command.from.size() < 3:
		return Color.WHITE
	var a := Color(float(command.from[0]), float(command.from[1]), float(command.from[2]))
	var b := a
	if command.to.size() >= 3:
		b = Color(float(command.to[0]), float(command.to[1]), float(command.to[2]))
	var progress := command.progress(ms)
	if progress >= 1.0:
		return b
	return a.lerp(b, progress if command.easing == 0 else Easing.apply(command.easing, progress))


## 单个对象在 ms 时刻的状态（测试直接用它）。
static func object_state(sprite: Sprite, ms: float, alpha: float) -> Dictionary:
	var pos := sprite.pos
	var one: Command = sprite._single.get("move", null)
	if one != null:
		pos = sample_vec2_command(one, ms, pos)
	elif sprite._has_move:
		pos = sprite.sample_vec2("move", ms, pos)
	one = sprite._single.get("x", null)
	if one != null:
		pos.x = sample_float_command(one, ms, pos.x)
	elif sprite._has_x:
		pos.x = sprite.sample_float("x", ms, pos.x)
	one = sprite._single.get("y", null)
	if one != null:
		pos.y = sample_float_command(one, ms, pos.y)
	elif sprite._has_y:
		pos.y = sprite.sample_float("y", ms, pos.y)
	var scale := Vector2.ONE
	one = sprite._single.get("scale", null)
	if one != null:
		scale = Vector2.ONE * sample_float_command(one, ms, 1.0)
	elif sprite._has_scale:
		scale = Vector2.ONE * sprite.sample_float("scale", ms, 1.0)
	one = sprite._single.get("vector", null)
	if one != null:
		scale = sample_vec2_command(one, ms, scale)
	elif sprite._has_vector:
		scale = sprite.sample_vec2("vector", ms, scale)
	var rotation := 0.0
	one = sprite._single.get("rotation", null)
	if one != null:
		rotation = sample_float_command(one, ms, 0.0)
	elif sprite._has_rotation:
		rotation = sprite.sample_float("rotation", ms, 0.0)
	var colour := Color.WHITE
	one = sprite._single.get("colour", null)
	if one != null:
		colour = sample_colour_command(one, ms)
	elif sprite._has_colour:
		colour = sprite.sample_colour(ms)
	var additive := false
	one = sprite._single.get("additive", null)
	if one != null:
		additive = ms >= one.start and (one.open_end or ms <= one.end)
	elif sprite._has_additive:
		additive = sprite.sample_flag("additive", ms)
	one = sprite._single.get("flip_h", null)
	if one != null:
		if ms >= one.start and (one.open_end or ms <= one.end): scale.x = -scale.x
	elif sprite._has_flip_h and sprite.sample_flag("flip_h", ms):
		scale.x = -scale.x
	one = sprite._single.get("flip_v", null)
	if one != null:
		if ms >= one.start and (one.open_end or ms <= one.end): scale.y = -scale.y
	elif sprite._has_flip_v and sprite.sample_flag("flip_v", ms):
		scale.y = -scale.y
	var frame := 0
	if sprite.frames > 1 and sprite.frame_delay > 0.0:
		var elapsed := maxf(0.0, ms - sprite.first_ms)
		frame = int(elapsed / sprite.frame_delay)
		if sprite.loop_type == 1:
			frame = mini(frame, sprite.frames - 1)
		else:
			frame = frame % sprite.frames
	return {
		"path": sprite.path,
		"layer": sprite.layer,
		"origin": sprite.origin,
		"pos": pos,
		"scale": scale,
		"rotation": rotation,
		"alpha": alpha,
		"colour": colour,
		"additive": additive,
		"frame": frame,
	}
