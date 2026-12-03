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

## 每种音效自己的播放器池：长音（Path/Tail）满员时只轮换同类，
## 不会把正在响的 Tap 顶掉（EstellaAudio 的 per-audio pool 做法）。
const POOL_SIZE := 4
## 可选素材：仓库没有也不影响现有行为，放进去就自动启用。
const HOLD_LOOP_PATH := "res://audio/sfx/hold_loop.ogg"
const MISS_PATH := "res://audio/sfx/miss.ogg"
const HOLD_DB := -8.0
const HOLD_FADE_SEC := 0.25

var _streams: Dictionary = {}
var _tick_stream: AudioStreamWAV = null
var _tick_player: AudioStreamPlayer = null
## 所有播放器的扁平列表，测试/停音用；实际选池走 _pools。
var _players: Array[AudioStreamPlayer] = []
var _pools: Dictionary = {}
var _pool_cursors: Dictionary = {}
var _index: int = 0
var _last_player: AudioStreamPlayer = null
## 可选 hold 循环 / MISS 音：素材不存在时保持 null，调用方不需要分支。
var _hold_stream: AudioStream = null
var _hold_player: AudioStreamPlayer = null
var _hold_tween: Tween = null
var _miss_stream: AudioStream = null
var _miss_player: AudioStreamPlayer = null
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


func _ready() -> void:
	# 打击音单独一条 Hit 总线：只压 hitsound 时不用连带压低其它 SFX。
	if AudioServer.get_bus_index("Hit") < 0:
		AudioServer.add_bus()
		var index := AudioServer.bus_count - 1
		AudioServer.set_bus_name(index, "Hit")
		AudioServer.set_bus_send(index, "Master")
	for key in PATHS:
		var stream: AudioStream = load(String(PATHS[key]))
		if stream != null:
			_streams[key] = stream
		var pool: Array[AudioStreamPlayer] = []
		for i in POOL_SIZE:
			var player := AudioStreamPlayer.new()
			player.bus = "Hit"
			player.volume_db = VOLUME_DB
			add_child(player)
			pool.append(player)
			_players.append(player)
		_pools[key] = pool
	_hold_stream = _load_optional(HOLD_LOOP_PATH)
	if _hold_stream != null:
		_hold_stream = _make_loopable(_hold_stream)
		_hold_player = AudioStreamPlayer.new()
		_hold_player.bus = "Hit"
		_hold_player.volume_db = HOLD_DB
		_hold_player.stream = _hold_stream
		add_child(_hold_player)
	_miss_stream = _load_optional(MISS_PATH)
	if _miss_stream != null:
		_miss_player = AudioStreamPlayer.new()
		_miss_player.bus = "Hit"
		_miss_player.volume_db = VOLUME_DB
		_miss_player.stream = _miss_stream
		add_child(_miss_player)


static func _load_optional(path: String) -> AudioStream:
	if not ResourceLoader.exists(path):
		return null
	return load(path) as AudioStream


## 让 wav/ogg 都能无缝循环；素材本身要已经做成可循环的长度。
static func _make_loopable(stream: AudioStream) -> AudioStream:
	if stream is AudioStreamWAV:
		var wav := stream as AudioStreamWAV
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = 0
	elif stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true
	elif stream is AudioStreamMP3:
		(stream as AudioStreamMP3).loop = true
	return stream


## 试玩每帧同步一次：有 hold 在按就起循环，最后一条松手后 0.25s 淡出。
## 没放 hold_loop.ogg 时完全不动现有行为。
func set_hold_active(active: bool) -> void:
	if _hold_stream == null or _hold_player == null:
		return
	if muted:
		active = false
	if active:
		if _hold_tween != null:
			_hold_tween.kill()
			_hold_tween = null
			_hold_player.volume_db = HOLD_DB
		if not _hold_player.playing:
			_hold_player.volume_db = HOLD_DB
			_hold_player.play()
		return
	if not _hold_player.playing or _hold_tween != null:
		return
	_hold_tween = create_tween()
	_hold_tween.tween_property(_hold_player, "volume_db", -60.0, HOLD_FADE_SEC)
	_hold_tween.tween_callback(func() -> void:
		_hold_player.stop()
		_hold_player.volume_db = HOLD_DB
		_hold_tween = null)


func set_muted(value: bool) -> void:
	muted = value
	if muted:
		set_hold_active(false)


## 指定自定义开头音效；传空字符串恢复内置音。文件丢失或格式不支持时静默退回内置，
## 但路径会保留，用户换回该文件后无需重新选择。
func set_custom_head(path: String) -> void:
	path = path.strip_edges()
	custom_head_path = path
	if path.is_empty():
		_custom_head_key = ""
		_custom_head_mtime = 0
		_custom_head = null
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
		return
	_custom_head = stream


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
		return
	_custom_slide = stream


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
	if kind in HEAD_KINDS and not custom_head_path.is_empty():
		return custom_head_path
	if kind == "slide" and not custom_slide_path.is_empty():
		return custom_slide_path
	if kind == "miss":
		return MISS_PATH
	return String(PATHS.get(kind, ""))


func play(kind: String, pitch: float = 1.0, db_offset: float = 0.0) -> void:
	if muted:
		return
	if kind == "miss":
		_play_miss(db_offset)
		return
	var custom := kind in HEAD_KINDS and _custom_head != null
	var custom_slide := kind == "slide" and _custom_slide != null
	var stream: AudioStream = _custom_head if custom else (_custom_slide if custom_slide else _streams.get(kind))
	var pool: Array = _pools.get(kind, [])
	if stream == null or pool.is_empty():
		return
	var cursor := int(_pool_cursors.get(kind, 0))
	var player: AudioStreamPlayer = pool[cursor % pool.size()]
	_pool_cursors[kind] = cursor + 1
	_index += 1
	_last_player = player
	# 「截停」：开头音效和 Path 启动音各自成组，上一声还在响就直接停掉，连打不会叠成一片。
	# 同帧合键（间隔 ≤ HIT_CUT_GRACE_MS）保留叠加，双押不会只响一个。
	if kind in HEAD_KINDS:
		_last_head_ms = _cut_previous(player, _last_head_player, _last_head_ms)
		_last_head_player = player
	elif kind == "slide":
		_last_slide_ms = _cut_previous(player, _last_slide_player, _last_slide_ms)
		_last_slide_player = player
	player.stream = stream
	# 自定义开头音效统一用一个音量基准，避免 don/path 两档不同音量把同一采样拆成两种响度；
	# Path 启动音只有 slide 一种 kind，仍用它的 0dB 基准，换采样不改变提示音的响度。
	var base_db: float = VOLUME_DB if custom else float(KIND_DB.get(kind, VOLUME_DB))
	player.volume_db = base_db + db_offset
	player.pitch_scale = pitch
	player.play()


## MISS 音单独一个播放器：不参与 per-kind 池，也不会顶掉 Tap/Path。
## 5 秒节流在 Playtest 里做（离线导出也走同一道闸）。
func _play_miss(db_offset: float) -> void:
	if _miss_player == null:
		return
	_miss_player.volume_db = VOLUME_DB + db_offset
	_miss_player.play()


## 停掉上一声同类提示音（开头音效 / Path 启动音各自成组），返回这一声的开始时刻。
## 同帧合键落在宽限内，保留叠加而不是互相截断。
func _cut_previous(player: AudioStreamPlayer, previous: AudioStreamPlayer, previous_ms: int) -> int:
	var now := Time.get_ticks_msec()
	if previous != null and previous != player and now - previous_ms > HIT_CUT_GRACE_MS:
		previous.stop()
	return now

