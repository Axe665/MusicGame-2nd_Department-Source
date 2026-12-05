class_name AudioMix
extends RefCounted

## 统一 BGM+打击音混音的 GDScript 侧：流式解码、离线渲染、WAV 封装。
##
## 混音本身在 addons/tamaki_hitmix 的同一个 AudioStreamPlayback::_mix() 里：
## 起播后只有它递增 mix_frames，BGM、打击音、时钟、导出都读这一个计数器。
##
## 实时统一模式用 StreamDecoder 把 ffmpeg 的解码结果喂进原生 0.25–2 秒 SPSC ring，
## 常驻 PCM 与曲长无关；离线导出仍整曲解码（set_music），保证同一输入逐字节可复现。

const CACHE_DIR := "user://mix_cache"
## 导出固定 48k：不受设备采样率影响，同一份回放两次渲染字节一致。
const RENDER_RATE := 48000
const PREROLL_SEC := 1.0
## Master 前瞻限幅的延迟；与 addons/tamaki_hitmix/src/tamaki_hitmix.cpp 的
## LIMITER_LOOKAHEAD_SEC 一致。统一模式下要算进 latency_ms。
const LIMITER_LOOKAHEAD_MS := 5.0


## 流式解码线程：ffmpeg stdout → 原生环。生产者每条流只有一个。
class StreamDecoder:
	extends RefCounted

	const CHUNK := 65536 # 16k 帧 @ 立体声 s16

	var _thread: Thread = null
	var _pid: int = -1
	var _stream: Object = null
	var _stopped := true

	## 重新起一条解码流；先停掉上一条（seek 也走这里）。
	func start(stream: Object, path: String, rate: int, offset_sec: float = 0.0) -> bool:
		stop()
		if stream == null or rate <= 0 or not MediaIO.has_ffmpeg():
			return false
		var resolved := AudioPCM.resolve(path)
		if resolved.is_empty():
			return false
		var generation := int(stream.call("get_music_stream_generation"))
		if generation == 0:
			return false
		var args := ["-hide_banner", "-nostdin", "-loglevel", "error"]
		if offset_sec > 0.0:
			args.append_array(["-ss", "%.6f" % offset_sec])
		args.append_array(["-i", resolved, "-vn", "-f", "s16le", "-ac", "2",
			"-ar", str(rate), "pipe:1"])
		var proc := OS.execute_with_pipe(MediaIO.exe(), args, false)
		var pipe: FileAccess = proc.get("stdio")
		if pipe == null:
			return false
		_stream = stream
		_pid = int(proc.get("pid", -1))
		_stopped = false
		_thread = Thread.new()
		if _thread.start(_pump.bind(stream, generation, pipe)) != OK:
			stop()
			return false
		return true

	func _pump(stream: Object, generation: int, pipe: FileAccess) -> void:
		while true:
			var data := pipe.get_buffer(CHUNK)
			if data.is_empty():
				# 管道是非阻塞的：空读只说明“暂时没数据”，只有进程退出才是 EOF。
				if _stopped or _pid <= 0 or not OS.is_process_running(_pid):
					break
				OS.delay_msec(5)
				continue
			var offset := 0
			while offset < data.size() and not _stopped:
				var frames := int(stream.call("push_music_pcm", data.slice(offset), generation))
				if frames <= 0:
					# 环满：让音频线程先消费；不阻塞混音回调，也不用锁。
					OS.delay_msec(2)
				else:
					offset += frames * 4
			if _stopped:
				return
		stream.call("end_music_stream", generation)

	## 循环模式：先把 [start_sec, start_sec + length_sec] 解进内存，再由这条线程反复推
	## 同一份字节。每圈恰好 len_frames 帧，第 N 圈和第 N+1 圈逐字节相同，接缝无间隙。
	func start_loop(stream: Object, path: String, rate: int, start_sec: float, length_sec: float,
			phase_sec: float = 0.0) -> bool:
		stop()
		if stream == null or rate <= 0 or length_sec <= 0.0 or not MediaIO.has_ffmpeg():
			return false
		var resolved := AudioPCM.resolve(path)
		if resolved.is_empty():
			return false
		var generation := int(stream.call("get_music_stream_generation"))
		if generation == 0:
			return false
		var proc := OS.execute_with_pipe(MediaIO.exe(),
			AudioMix.range_args(resolved, rate, start_sec, length_sec), false)
		var pipe: FileAccess = proc.get("stdio")
		if pipe == null:
			return false
		_stream = stream
		_pid = int(proc.get("pid", -1))
		_stopped = false
		_thread = Thread.new()
		if _thread.start(_pump_loop.bind(stream, generation, pipe, rate, length_sec, phase_sec)) != OK:
			stop()
			return false
		return true

	func _pump_loop(stream: Object, generation: int, pipe: FileAccess, rate: int,
			length_sec: float, phase_sec: float) -> void:
		# 先把区间整段解进内存；stop() 会杀掉 ffmpeg，不会卡住调用方等解码。
		var pcm := PackedByteArray()
		while not _stopped:
			var data := pipe.get_buffer(CHUNK)
			if data.is_empty():
				if _pid <= 0 or not OS.is_process_running(_pid):
					break
				OS.delay_msec(2)
				continue
			pcm.append_array(data)
		if _stopped:
			return
		_pid = -1
		pcm.resize(roundi(length_sec * float(rate)) * 4)
		if pcm.is_empty():
			stream.call("end_music_stream", generation)
			return
		var loop_frames := pcm.size() / 4
		var phase_frames := posmod(roundi(phase_sec * float(rate)), loop_frames)
		var offset := phase_frames * 4
		# 每圈推恰好 len 帧，第 N 圈与第 N+1 圈逐字节相同，接缝无间隙。
		# 从圈内相位起播时，第一圈只推后半段，之后回到完整的一圈。
		while not _stopped:
			while offset < pcm.size() and not _stopped:
				var chunk := pcm.slice(offset, mini(CHUNK, pcm.size() - offset))
				var frames := int(stream.call("push_music_pcm", chunk, generation))
				if frames <= 0:
					OS.delay_msec(2)
				else:
					offset += frames * 4
			offset = 0

	## 杀掉 ffmpeg（管道 EOF），等线程退出。seek/重开/退出都先调它。
	func stop() -> void:
		_stopped = true
		if _pid > 0:
			OS.kill(_pid)
			_pid = -1
		if _thread != null:
			_thread.wait_to_finish()
			_thread = null
		_stream = null


## 第 index 个视频帧要渲染的采样数。逐帧取样加累加器，长视频不会累积舍入漂移。
static func frames_for_video_frame(index: int, rate: int, fps: float) -> int:
	if fps <= 0.0:
		return 0
	return roundi(float(index + 1) * float(rate) / fps) \
		- roundi(float(index) * float(rate) / fps)


static func has_native() -> bool:
	return ClassDB.class_exists("TamakiHitStream")


## audio/engine 项目设置 + `--audio-engine=legacy|unified` 命令行覆盖。
## 默认 unified；legacy 保留一版作为回退开关。
static func engine_setting() -> String:
	var value := String(ProjectSettings.get_setting("audio/engine", "unified"))
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--audio-engine="):
			value = String(arg).trim_prefix("--audio-engine=")
	return "unified" if value == "unified" else "legacy"


## audio/export_engine 项目设置 + `--audio-export=legacy|engine` 命令行覆盖。
## 默认 engine：导出和试玩走同一个 _mix()；legacy 保留一版作为回退开关。
static func export_setting() -> String:
	var value := String(ProjectSettings.get_setting("audio/export_engine", "engine"))
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--audio-export="):
			value = String(arg).trim_prefix("--audio-export=")
	return "engine" if value == "engine" else "legacy"


## ffmpeg 参数：把 [start, start+len] 解成 s16le 立体声 @ rate。
static func range_args(resolved: String, rate: int, start_sec: float, length_sec: float) -> Array:
	var args := ["-hide_banner", "-nostdin", "-loglevel", "error"]
	if start_sec > 0.0:
		args.append_array(["-ss", "%.6f" % start_sec])
	args.append_array(["-i", resolved, "-t", "%.6f" % length_sec, "-vn",
		"-f", "s16le", "-ac", "2", "-ar", str(rate), "pipe:1"])
	return args


## 解出 [start_sec, start_sec + length_sec] 的 s16le 立体声 PCM，并截断/补静音到
## 恰好 round(length_sec * rate) 帧。循环点用整数帧算长度，不按秒攒，避免逐圈漂移。
static func decode_range(path: String, rate: int, start_sec: float, length_sec: float) -> PackedByteArray:
	if path.is_empty() or rate <= 0 or length_sec <= 0.0 or not MediaIO.has_ffmpeg():
		return PackedByteArray()
	var resolved := AudioPCM.resolve(path)
	if resolved.is_empty():
		return PackedByteArray()
	var proc := OS.execute_with_pipe(MediaIO.exe(),
		range_args(resolved, rate, start_sec, length_sec), false)
	var pipe: FileAccess = proc.get("stdio")
	if pipe == null:
		return PackedByteArray()
	var pid := int(proc.get("pid", -1))
	var pcm := PackedByteArray()
	while true:
		var data := pipe.get_buffer(StreamDecoder.CHUNK)
		if data.is_empty():
			if pid <= 0 or not OS.is_process_running(pid):
				break
			OS.delay_msec(2)
			continue
		pcm.append_array(data)
	# 重采样/容器时间戳可能多给或少给一两帧：以整数帧长度为准。
	pcm.resize(roundi(length_sec * float(rate)) * 4)
	return pcm


## 把任意 Godot 能播的音频解成 s16le 立体声交错 @ rate。解码结果按路径/修改时间缓存。
static func decode_stereo(path: String, rate: int) -> PackedByteArray:
	if path.is_empty() or rate <= 0:
		return PackedByteArray()
	var resolved := AudioPCM.resolve(path)
	if resolved.is_empty() or not MediaIO.has_ffmpeg():
		return PackedByteArray()
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var size := 0
	var source := FileAccess.open(resolved, FileAccess.READ)
	if source != null:
		size = source.get_length()
		source.close()
	var digest := ("%s|%d|%d|%d" % [resolved, FileAccess.get_modified_time(resolved), size, rate]).md5_text()
	var cache := "%s/%s.pcm" % [CACHE_DIR, digest]
	if FileAccess.file_exists(cache):
		var cached := FileAccess.get_file_as_bytes(cache)
		if not cached.is_empty():
			return cached
	var args := ["-hide_banner", "-loglevel", "error", "-y", "-i", resolved,
		"-vn", "-f", "s16le", "-ac", "2", "-ar", str(rate), ProjectSettings.globalize_path(cache)]
	var code := OS.execute(MediaIO.exe(), args, [], true, false)
	if code != 0 or not FileAccess.file_exists(cache):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(cache)


## 总线滑杆（Music/SFX）换算成引擎增益；静音就是 0。
static func bus_gain(bus_name: String) -> float:
	var index := AudioServer.get_bus_index(bus_name)
	if index < 0:
		# 总线不存在时 AudioStreamPlayer 会送到 Master；增益按原样。
		return 1.0
	if AudioServer.is_bus_mute(index):
		return 0.0
	return db_to_linear(AudioServer.get_bus_volume_db(index))


## 效果链：暂停菜单/弹窗时压低 BGM。数值对齐 lazer MusicController.Duck 的默认值。
const DUCK_VOLUME := 0.25
const DUCK_CUTOFF_HZ := 300.0
const DUCK_ATTACK_MS := 100.0
const DUCK_RESTORE_MS := 500.0


## 只有统一混音的 playback 有这条效果链；legacy 的 BGM 是 Godot 的 AudioStreamPlayer。
static func duck_playback(player: AudioStreamPlayer, volume_scale := DUCK_VOLUME,
		cutoff_hz := DUCK_CUTOFF_HZ, attack_ms := DUCK_ATTACK_MS,
		release_ms := DUCK_RESTORE_MS) -> bool:
	if player == null or not player.playing:
		return false
	var playback := player.get_stream_playback()
	if playback == null or not playback.has_method("duck"):
		return false
	playback.call("duck", volume_scale, cutoff_hz, attack_ms, release_ms)
	return true


static func unduck_playback(player: AudioStreamPlayer, release_ms := DUCK_RESTORE_MS) -> bool:
	if player == null or not player.playing:
		return false
	var playback := player.get_stream_playback()
	if playback == null or not playback.has_method("unduck"):
		return false
	playback.call("unduck", release_ms)
	return true


static func wav_bytes(pcm: PackedByteArray, rate: int) -> PackedByteArray:
	var header := PackedByteArray()
	header.resize(44)
	header.encode_u32(0, 0x46464952)  # RIFF
	header.encode_u32(4, 36 + pcm.size())
	header.encode_u32(8, 0x45564157)  # WAVE
	header.encode_u32(12, 0x20746D66)  # "fmt "
	header.encode_u32(16, 16)
	header.encode_u16(20, 1)
	header.encode_u16(22, 2)
	header.encode_u32(24, rate)
	header.encode_u32(28, rate * 4)
	header.encode_u16(32, 4)
	header.encode_u16(34, 16)
	header.encode_u32(36, 0x61746164)  # data
	header.encode_u32(40, pcm.size())
	return header + pcm


## 用原生混音器离线渲染 [start_ms, start_ms + span] 成一条 s16 立体声 WAV。
## 同一份事件/音频渲染两次字节一致（不读墙钟、不打开设备）。
static func render_wav(audio_path: String, events: Array, start_ms: float, span_ms: float,
		offset_ms: float, fps: int, out_path: String,
		head_path: String = "", slide_path: String = "") -> bool:
	if not has_native() or fps <= 0:
		return false
	var stream: AudioStream = ClassDB.instantiate("TamakiHitStream")
	if stream == null:
		return false
	var ids := {}
	var id := 0
	for kind in HitSfx.PATHS:
		var samples := AudioPCM.load_mono(HitSfx.path_for(String(kind), head_path, slide_path),
			RENDER_RATE)
		if samples.is_empty():
			continue
		ids[kind] = id
		stream.call("set_sample", id, HitSfx.pcm16(samples), RENDER_RATE)
		id += 1
	var music := decode_stereo(audio_path, RENDER_RATE)
	if music.is_empty():
		return false
	stream.call("set_music", music, RENDER_RATE)
	var playback := stream.instantiate_playback()
	if playback == null:
		return false
	var source_t0 := (start_ms - offset_ms) / 1000.0
	var pad := 0
	if source_t0 < 0.0:
		# 视频比音频早开始：前面补静音，时间轴仍以视频第 0 帧为准。
		pad = roundi(-source_t0 * float(RENDER_RATE))
		source_t0 = 0.0
	playback.call("start_offline", source_t0)
	var sorted_events: Array = events.duplicate()
	sorted_events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("t", 0.0)) < float(b.get("t", 0.0)))
	var cursor := 0
	var rendered := 0
	var total := VideoExport.frame_total(span_ms, fps)
	var pcm := PackedByteArray()
	pcm.resize(pad * 4)  # 已按 0 初始化
	for frame in total:
		var horizon := source_t0 + float(rendered) / float(RENDER_RATE) + PREROLL_SEC
		while cursor < sorted_events.size():
			var event: Dictionary = sorted_events[cursor]
			var at := (float(event.get("t", 0.0)) - offset_ms) / 1000.0
			if at > horizon:
				break
			cursor += 1
			var kind := String(event.get("k", ""))
			if not ids.has(kind) or at < source_t0 - 0.001:
				continue
			var base_db := HitSfx.base_db(kind, head_path)
			stream.call("push_hit_at", int(ids[kind]), at,
				maxf(0.05, float(event.get("p", 1.0))), db_to_linear(base_db))
		pcm.append_array(playback.call("render_offline",
			frames_for_video_frame(frame, RENDER_RATE, float(fps))))
		rendered += frames_for_video_frame(frame, RENDER_RATE, float(fps))
	var file := FileAccess.open(ProjectSettings.globalize_path(out_path), FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(wav_bytes(pcm, RENDER_RATE))
	file.close()
	return true
