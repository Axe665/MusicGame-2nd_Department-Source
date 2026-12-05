class_name HitSfx
extends Node

## Shared hit-sound pool for editor playback and playtest.

const VOLUME_DB := -3.0
const KIND_DB := {"don": -3.0, "hold_end": -4.0, "path": -3.5, "anchor": -2.0, "bell": -4.0, "tail": -3.5, "slide": 0.0}
const PATHS := {
	"don": "res://audio/sfx/tap_don.ogg",
	"hold_end": "res://audio/sfx/hold_end.ogg",
	"path": "res://audio/sfx/path.wav",
	"anchor": "res://audio/sfx/anchor.wav",
	"bell": "res://audio/sfx/bell.ogg",
	"tail": "res://audio/sfx/path_tail.wav",
	# 星星可以开始划的提示音（比 path 头音更高更亮）。
	"slide": "res://audio/sfx/slide.wav",
}
## 自定义「音符开头」音效（用户口中的 hit）覆盖的 kind：tap（don）、hold 头、path 头。
## 尾音、锚点、滑键提示音、铃音不在其中。
const HEAD_KINDS := ["don", "path"]
## 开头音效与 Path 启动音的「截停」：新的同类提示音直接停掉上一声（Majdata 的 restart 行为）。
## 同一帧内的合键（间隔 ≤ 这个毫秒数）不互相截断，否则双押等同时按下的音符只响一个。
const HIT_CUT_GRACE_MS := 8
## 每种音色独立一组播放器：Estella 的 EstellaAudio 按采样池 4 个、osu 按 Sample 池，
## 共享轮转会让密集段的开头音抢掉还在响的尾音。原生层同音色可叠 6 声部，回退池保持一致。
const PLAYERS_PER_KIND := 6

var _streams: Dictionary = {}
var _tick_stream: AudioStreamWAV = null
var _tick_player: AudioStreamPlayer = null
var _players: Array[AudioStreamPlayer] = []
var _pools: Dictionary = {}
var _pool_index: Dictionary = {}
var _index: int = 0
## 最近一次真正触发播放的播放器（测试和诊断用）。
var last_player: AudioStreamPlayer = null
## 预排层的 seek/stop 次数（测试和诊断用）。
var native_resets: int = 0
## 静音打击音：true 时 play()/play_tick() 直接不发声（编辑器和试玩一致）。
var muted: bool = false
## 自定义开头音效（user:// 路径）。空 = 用内置 don/path；加载失败也退回内置。
var custom_head_path: String = ""
var _custom_head: AudioStream = null
var _custom_head_key: String = ""
## 同一路径重新选了内容不同的文件时，靠修改时间判断要不要重新加载。
var _custom_head_mtime: int = 0
## 自定义「Path 启动音」（slide：星星可以开始划的提示音）。
var custom_slide_path: String = ""
var _custom_slide: AudioStream = null
var _custom_slide_key: String = ""
var _custom_slide_mtime: int = 0
## 「截停」用：上一次音符开头音效 / Path 启动音占用的播放器与开始时刻。
var _last_head_player: AudioStreamPlayer = null
var _last_head_ms: int = -1000
var _last_slide_player: AudioStreamPlayer = null
var _last_slide_ms: int = -1000
## 原生打击音层（BASS 替代）：一个 TamakiHitStream 负责按采样帧混音。
## 扩展缺失/无显示/测试时保持 false，走上面的 AudioStreamPlayer 回退。
var _native_enabled: bool = false
var _native_external: bool = false
var _native_stream: AudioStream = null
var _native_player: AudioStreamPlayer = null
var _native_ready: bool = false
var _native_task: int = -1
var _native_ids: Dictionary = {}
var _native_pcm: Dictionary = {}
var _native_paths: Dictionary = {}
var _last_head_native_id: int = -1
var _last_slide_native_id: int = -1


func _ready() -> void:
	if AudioServer.get_bus_index("SFX") < 0:
		AudioServer.add_bus()
		var index := AudioServer.bus_count - 1
		AudioServer.set_bus_name(index, "SFX")
		AudioServer.set_bus_send(index, "Master")
	for key in PATHS:
		var stream: AudioStream = load(String(PATHS[key]))
		if stream != null:
			_streams[key] = stream
		var pool: Array[AudioStreamPlayer] = []
		for i in PLAYERS_PER_KIND:
			var player := _new_player()
			# 采样在池里预先绑定，命中时不用再切 stream（切流会重启同一播放器）。
			player.stream = stream
			pool.append(player)
			_players.append(player)
		_pools[key] = pool


func _new_player() -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.bus = "SFX"
	player.volume_db = VOLUME_DB
	add_child(player)
	return player


## 原生层是否可用（扩展已加载）。headless/CI 默认不启用，保证回退路径可测。
func native_available() -> bool:
	return ClassDB.class_exists("TamakiHitStream")


func set_native_enabled(value: bool) -> void:
	var wanted := value and native_available()
	if not wanted:
		_native_enabled = false
		_native_external = false
		if _native_player != null:
			_native_player.stop()
		return
	_native_enabled = true
	if _native_stream == null:
		_native_stream = ClassDB.instantiate("TamakiHitStream")
	if _native_stream == null:
		_native_enabled = false
		return
	if not _native_ready and _native_task < 0:
		_native_paths.clear()
		for kind in PATHS:
			_native_paths[kind] = stream_path_for(String(kind))
		var paths := _native_paths.duplicate()
		_native_task = WorkerThreadPool.add_task(_native_load_worker.bind(paths), false, "hitmix pcm")
		set_process(true)


func _process(_delta: float) -> void:
	if _native_task < 0:
		set_process(false)
		return
	if WorkerThreadPool.is_task_completed(_native_task):
		WorkerThreadPool.wait_for_task_completion(_native_task)
		_native_task = -1
		_apply_native_bank()
		set_process(false)


## 后台解出 48k 单声道 PCM；paths 是主线程快照，worker 不碰 Node 字段。
func _native_load_worker(paths: Dictionary) -> void:
	var pcm: Dictionary = {}
	for kind in paths:
		var samples := AudioPCM.load_mono(String(paths[kind]), 48000)
		if samples.is_empty():
			continue
		pcm[kind] = pcm16(samples)
	_native_pcm = pcm


static func pcm16(samples: PackedFloat32Array) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, roundi(clampf(samples[i], -1.0, 1.0) * 32767.0))
	return data


func _apply_native_bank() -> void:
	if _native_stream == null:
		return
	_native_ids.clear()
	var id := 0
	for kind in PATHS:
		var bytes: PackedByteArray = _native_pcm.get(kind, PackedByteArray())
		if bytes.is_empty():
			continue
		_native_ids[kind] = id
		_native_stream.call("set_sample", id, bytes, 48000)
		id += 1
	_native_ready = not _native_ids.is_empty()
	if _native_ready:
		if not custom_head_path.is_empty():
			_refresh_native_sample("don")
			_refresh_native_sample("path")
		if not custom_slide_path.is_empty():
			_refresh_native_sample("slide")


## 试玩准备阶段等待后台 PCM 完成；超时/扩展缺失返回 false，调用方回退。
func ensure_native_ready() -> bool:
	if not _native_enabled:
		return false
	if _native_ready:
		return true
	var deadline := Time.get_ticks_msec() + 3000
	while _native_task >= 0 and is_inside_tree() and Time.get_ticks_msec() < deadline:
		if WorkerThreadPool.is_task_completed(_native_task):
			WorkerThreadPool.wait_for_task_completion(_native_task)
			_native_task = -1
			_apply_native_bank()
			break
		await get_tree().process_frame
	# 超时后后台任务继续跑；本次试玩先用回退，不把 READY 卡死。
	return _native_ready


func get_native_stream(music_length_sec: float = 0.0) -> AudioStream:
	if not _native_ready or _native_stream == null:
		return null
	if music_length_sec > 0.0:
		_native_stream.call("set_length", music_length_sec)
	return _native_stream


func set_external_playback(value: bool) -> void:
	_native_external = value
	if value and _native_player != null:
		_native_player.stop()


## 统一混音：把 BGM 交给同一个原生层，之后 play()/play_at() 的打击音与它共用一个播放头。
func set_music(pcm: PackedByteArray, rate: int) -> bool:
	if _native_stream == null or not _native_stream.has_method("set_music"):
		return false
	_native_stream.call("set_music", pcm, rate)
	return true


## 统一混音的流式 BGM：只分配固定长度的环，解码由 AudioMix.StreamDecoder 喂。
func start_music_stream(seconds: float) -> bool:
	if _native_stream == null or not _native_stream.has_method("set_music_stream"):
		return false
	return bool(_native_stream.call("set_music_stream", int(AudioServer.get_mix_rate()), seconds))


## seek 前调用：丢弃环里旧位置的数据，解码线程随后用新 generation 从新位置喂。
func reset_music_stream() -> void:
	if _native_stream != null and _native_stream.has_method("reset_music_stream"):
		_native_stream.call("reset_music_stream")


## 回退到两播放器前必须清掉音乐，否则打击音播放器会顺带把 BGM 也放出来。
func clear_music() -> void:
	if _native_stream != null and _native_stream.has_method("clear_music"):
		_native_stream.call("clear_music")


func reset_native(sec: float) -> void:
	if _native_stream != null:
		_native_stream.call("reset_at", sec)


## 预排需要内部原生播放器：试玩用外部播放器（自己起播/seek），不能再动它。
func can_schedule() -> bool:
	return _native_enabled and _native_ready and _native_stream != null and not _native_external


## 编辑器 transport：让原生层跟着音乐一起起播/跳转。预排的 at_sec 是绝对流时间，
## 两边的 playhead 必须对齐，否则音效会整体提前或延后。清空旧预排由 seek 完成。
func seek_native(sec: float) -> bool:
	if not can_schedule():
		return false
	native_resets += 1
	# 先停旧 playback，避免它在新位置消费/保留旧 sched；再 reset 清环并重设 playhead。
	if _native_player != null:
		_native_player.stop()
	_native_stream.call("reset_at", maxf(0.0, sec))
	_ensure_native_player()
	_native_player.play(maxf(0.0, sec))
	return true


func stop_native() -> void:
	if _native_player != null:
		_native_player.stop()
	# 停播后 sched 环里可能还排着未来 1s 的打击音；下一次 play() 会从 0 重新拉起
	# 同一个播放器，不丢掉它们，切谱/切难度后会突然响上一张谱的声音。
	# 只清预排、不 reset_at：reset 会把随后第一下即时打击音一起吞掉（切谱后无声）。
	if _native_stream != null and not _native_external:
		if _native_stream.has_method("clear_scheduled_hits"):
			_native_stream.call("clear_scheduled_hits")
	native_resets += 1


## 切谱/切难度/停播时彻底清场：原生层、回退播放器池和结算 tick 都停掉，
## 不然上一张谱的尾巴、已经排进未来 1s 的预排音会留到新谱上。
func stop_all() -> void:
	for player in _players:
		player.stop()
	if _tick_player != null:
		_tick_player.stop()
	_last_head_player = null
	_last_head_native_id = -1
	_last_slide_player = null
	_last_slide_native_id = -1
	stop_native()


func _ensure_native_player() -> void:
	if _native_external or not _native_ready or _native_stream == null:
		return
	if _native_player == null:
		_native_player = _new_player()
		_native_player.stream = _native_stream
		_native_player.volume_db = 0.0
	if not _native_player.playing:
		_native_player.play()


func _refresh_native_sample(kind: String) -> void:
	_native_paths[kind] = stream_path_for(kind)
	if not _native_ready or _native_stream == null:
		return
	var id := int(_native_ids.get(kind, -1))
	if id < 0:
		return
	var samples := AudioPCM.load_mono(String(_native_paths[kind]), 48000)
	if samples.is_empty():
		# 自定义 OGG/MP3 在无 ffmpeg 时解不出来：丢掉 native id，让 play() 回退到
		# AudioStreamPlayer（它用 Godot 原生解码，能播这个文件）。
		_native_ids.erase(kind)
		push_warning("HitSfx: 原生层无法解码 %s，回退到 AudioStreamPlayer。" % _native_paths[kind])
		return
	_native_stream.call("set_sample", id, pcm16(samples), 48000)


func _exit_tree() -> void:
	if _native_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_native_task)
		_native_task = -1


func set_muted(value: bool) -> void:
	muted = value


## 指定自定义开头音效；传空字符串恢复内置音。文件丢失或格式不支持时静默退回内置，
## 但路径会保留，用户换回该文件后无需重新选择。
func set_custom_head(path: String) -> void:
	path = path.strip_edges()
	custom_head_path = path
	if path.is_empty():
		_custom_head_key = ""
		_custom_head_mtime = 0
		_custom_head = null
		_refresh_native_sample("don")
		_refresh_native_sample("path")
		return
	var mtime := FileAccess.get_modified_time(path)
	if path == _custom_head_key and mtime == _custom_head_mtime:
		return
	_custom_head_key = path
	_custom_head_mtime = mtime
	_custom_head = null
	var stream := ChartIO.audio_stream_from_path(path)
	if stream == null:
		push_warning("HitSfx: 无法加载自定义开头音效 %s，回退到内置音。" % path)
		_refresh_native_sample("don")
		_refresh_native_sample("path")
		return
	_custom_head = stream
	_refresh_native_sample("don")
	_refresh_native_sample("path")


func has_custom_head() -> bool:
	return _custom_head != null


## 指定自定义「Path 启动音」（slide）；传空字符串恢复内置。加载失败静默退回内置，
## 但路径保留，用户把文件放回原位后无需重新选择。
func set_custom_slide(path: String) -> void:
	path = path.strip_edges()
	custom_slide_path = path
	if path.is_empty():
		_custom_slide_key = ""
		_custom_slide_mtime = 0
		_custom_slide = null
		_refresh_native_sample("slide")
		return
	var mtime := FileAccess.get_modified_time(path)
	if path == _custom_slide_key and mtime == _custom_slide_mtime:
		return
	_custom_slide_key = path
	_custom_slide_mtime = mtime
	_custom_slide = null
	var stream := ChartIO.audio_stream_from_path(path)
	if stream == null:
		push_warning("HitSfx: 无法加载自定义 Path 启动音效 %s，回退到内置音。" % path)
		_refresh_native_sample("slide")
		return
	_custom_slide = stream
	_refresh_native_sample("slide")


func has_custom_slide() -> bool:
	return _custom_slide != null


## 某个 kind 实际使用的采样来源（导出混音用它解码）。
## 结算页准确率滚动的 tick：运行时合成 12ms 的短音，不占素材。
func play_tick(pitch: float = 1.0, db_offset: float = -14.0) -> void:
	if muted:
		return
	if _tick_stream == null:
		_tick_stream = _make_tick()
	if _tick_player == null:
		_tick_player = AudioStreamPlayer.new()
		_tick_player.bus = "SFX"
		add_child(_tick_player)
	_tick_player.stream = _tick_stream
	_tick_player.pitch_scale = clampf(pitch, 0.5, 2.0)
	_tick_player.volume_db = db_offset
	_tick_player.play()


static func _make_tick() -> AudioStreamWAV:
	const RATE := 32000
	const SECONDS := 0.012
	var frames := int(RATE * SECONDS)
	var data := PackedByteArray()
	data.resize(frames * 2)
	for i in frames:
		var t := float(i) / float(RATE)
		var sample := sin(TAU * 2400.0 * t) * exp(-t * 240.0) * 0.5
		data.encode_s16(i * 2, int(clampf(sample, -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.stereo = false
	wav.data = data
	return wav


func stream_path_for(kind: String) -> String:
	return path_for(kind, custom_head_path, custom_slide_path)


## 某个 kind 实际使用的采样路径。导出/离线渲染没有自定义音效的加载状态，只能看路径。
static func path_for(kind: String, head_path: String, slide_path: String) -> String:
	if kind in HEAD_KINDS and not head_path.is_empty():
		return head_path
	if kind == "slide" and not slide_path.is_empty():
		return slide_path
	return String(PATHS.get(kind, ""))


## 某个 kind 的基础音量（dB）。自定义开头音效统一用 VOLUME_DB，don/path 不拆成两档响度。
static func base_db(kind: String, head_path: String) -> float:
	if kind in HEAD_KINDS and not head_path.is_empty():
		return VOLUME_DB
	return float(KIND_DB.get(kind, VOLUME_DB))


func _base_db(kind: String) -> float:
	return base_db(kind, custom_head_path if _custom_head != null else "")


## 预排：at_sec 是原生打击层的播放时间轴（不是谱面 ms），必须非降序提交。
## 只给 AUTO/回放这类“目标时间已知”的路径用；实时输入仍走 play()。
func play_at(kind: String, at_sec: float, pitch: float = 1.0, db_offset: float = 0.0) -> bool:
	if muted or at_sec < 0.0 or not _native_enabled or not _native_ready or _native_stream == null:
		return false
	var native_id := int(_native_ids.get(kind, -1))
	if native_id < 0:
		return false
	_native_stream.call("push_hit_at", native_id, at_sec, pitch, db_to_linear(_base_db(kind) + db_offset))
	_ensure_native_player()
	return true


## UI / 结算音必须走 Godot 播放器池：统一混音模式下打击音是塞进正在播放的
## 原生流里的，歌曲结束后那个流已经停了，push_hit 不会有人消费 → 结算音消失。
func play_ui(kind: String, pitch: float = 1.0, db_offset: float = 0.0) -> void:
	var native := _native_enabled
	_native_enabled = false
	play(kind, pitch, db_offset)
	_native_enabled = native


func play(kind: String, pitch: float = 1.0, db_offset: float = 0.0) -> void:
	if muted:
		return
	var custom := kind in HEAD_KINDS and _custom_head != null
	var custom_slide := kind == "slide" and _custom_slide != null
	var base_db := _base_db(kind)
	if _native_enabled and _native_ready and _native_stream != null:
		var native_id := int(_native_ids.get(kind, -1))
		if native_id >= 0:
			_index += 1
			var now := Time.get_ticks_msec()
			if kind in HEAD_KINDS:
				if _last_head_native_id >= 0 and now - _last_head_ms > HIT_CUT_GRACE_MS:
					_native_stream.call("cut_sample", _last_head_native_id)
				_last_head_native_id = native_id
				_last_head_ms = now
			elif kind == "slide":
				if _last_slide_native_id >= 0 and now - _last_slide_ms > HIT_CUT_GRACE_MS:
					_native_stream.call("cut_sample", _last_slide_native_id)
				_last_slide_native_id = native_id
				_last_slide_ms = now
			_native_stream.call("push_hit", native_id, pitch, db_to_linear(base_db + db_offset))
			_ensure_native_player()
			last_player = null
			return
	var stream: AudioStream = _custom_head if custom else (_custom_slide if custom_slide else _streams.get(kind))
	var pool: Array = _pools.get(kind, [])
	if stream == null or pool.is_empty():
		return
	var cursor := int(_pool_index.get(kind, 0))
	_pool_index[kind] = cursor + 1
	var player: AudioStreamPlayer = pool[cursor % pool.size()]
	_index += 1
	# 「截停」：开头音效和 Path 启动音各自成组，上一声还在响就直接停掉，连打不会叠成一片。
	# 同帧合键（间隔 ≤ HIT_CUT_GRACE_MS）保留叠加，双押不会只响一个。
	if kind in HEAD_KINDS:
		_last_head_ms = _cut_previous(player, _last_head_player, _last_head_ms)
		_last_head_player = player
	elif kind == "slide":
		_last_slide_ms = _cut_previous(player, _last_slide_player, _last_slide_ms)
		_last_slide_player = player
	if player.stream != stream:
		player.stream = stream
	# 自定义开头音效统一用一个音量基准，避免 don/path 两档不同音量把同一采样拆成两种响度；
	# Path 启动音只有 slide 一种 kind，仍用它的 0dB 基准，换采样不改变提示音的响度。
	player.volume_db = base_db + db_offset
	player.pitch_scale = pitch
	last_player = player
	player.play()


## 停掉上一声同类提示音（开头音效 / Path 启动音各自成组），返回这一声的开始时刻。
## 同帧合键落在宽限内，保留叠加而不是互相截断。
func _cut_previous(player: AudioStreamPlayer, previous: AudioStreamPlayer, previous_ms: int) -> int:
	var now := Time.get_ticks_msec()
	if previous != null and previous != player and now - previous_ms > HIT_CUT_GRACE_MS:
		previous.stop()
	return now

