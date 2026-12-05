class_name AudioMix
extends RefCounted

## 统一 BGM+打击音混音的 GDScript 侧：解码、离线渲染、WAV 封装。
##
## 混音本身在 addons/tamaki_hitmix 的同一个 AudioStreamPlayback::_mix() 里：
## 起播后只有它递增 mix_frames，BGM、打击音、时钟、导出都读这一个计数器。
##
## 已知边界（下一轮）：整曲解码成 s16 立体声常驻内存，2 分钟约 23MB，10 分钟约 115MB。
## 后续换成解码线程 + SPSC ring 后这里只负责喂 ring，不改变调用方。

const CACHE_DIR := "user://mix_cache"
## 导出固定 48k：不受设备采样率影响，同一份回放两次渲染字节一致。
const RENDER_RATE := 48000
const PREROLL_SEC := 1.0


## 第 index 个视频帧要渲染的采样数。逐帧取样加累加器，长视频不会累积舍入漂移。
static func frames_for_video_frame(index: int, rate: int, fps: float) -> int:
	if fps <= 0.0:
		return 0
	return roundi(float(index + 1) * float(rate) / fps) \
		- roundi(float(index) * float(rate) / fps)


static func has_native() -> bool:
	return ClassDB.class_exists("TamakiHitStream")


## audio/engine 项目设置 + `--audio-engine=legacy|unified` 命令行覆盖。
static func engine_setting() -> String:
	var value := String(ProjectSettings.get_setting("audio/engine", "legacy"))
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--audio-engine="):
			value = String(arg).trim_prefix("--audio-engine=")
	return "unified" if value == "unified" else "legacy"


## audio/export_engine 项目设置 + `--audio-export=legacy|engine` 命令行覆盖。
static func export_setting() -> String:
	var value := String(ProjectSettings.get_setting("audio/export_engine", "legacy"))
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--audio-export="):
			value = String(arg).trim_prefix("--audio-export=")
	return "engine" if value == "engine" else "legacy"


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
