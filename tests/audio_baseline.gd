extends SceneTree

## 手工基线：真实窗口 + 真实音频设备跑 N 秒 AUTO，写 user://audio_debug.csv。
##
##   godot --path . --script res://tests/audio_baseline.gd -- --seconds=60
##
## 不是 CI 用例：headless 的 dummy 驱动不产生真实设备回调，数字没有意义。
## 打击音每 500ms 一颗（120BPM 的每拍），整段都有可观测的 BGM/打击音相对偏移。

const DEFAULT_SECONDS := 60.0
const CLICK_BEAT_STEP := 1.0
const CHART_BPM := 120.0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var seconds := DEFAULT_SECONDS
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seconds="):
			seconds = maxf(5.0, String(arg).trim_prefix("--seconds=").to_float())
	var music := await _build_music(seconds + 10.0)
	if music.is_empty():
		push_error("[baseline] 需要 ffmpeg 生成循环音乐")
		quit(1)
		return
	var chart := DemoChart.make_empty({"bpm": CHART_BPM, "audio": music})
	chart.notes.clear()
	var beat := 0.0
	while chart.timing.beat_to_chart_ms(beat) < seconds * 1000.0:
		var note := Note.new("tap", beat, 90.0, 60.0)
		note.id = int(beat * 10.0)
		chart.notes.append(note)
		beat += CLICK_BEAT_STEP
	var playtest := Playtest.new()
	playtest.auto_play = true
	root.add_child(playtest)
	# _ready() 会按命令行重设；这里强制打开，免得忘了 --audio-debug。
	playtest._audio_debug = true
	await playtest.setup(chart, 0.0, "")
	await create_timer(seconds).timeout
	print("[baseline] csv=", ProjectSettings.globalize_path("user://audio_debug.csv"))
	quit(0)


## 把示例曲循环成足够长的 48k/16bit 立体声 WAV：基线要跑满一分钟，示例音频只有 8 秒。
func _build_music(seconds: float) -> String:
	if not MediaIO.has_ffmpeg():
		return ""
	var name := "baseline_music_%d.wav" % int(seconds)
	var target := ProjectSettings.globalize_path("user://" + name)
	if FileAccess.file_exists(target):
		return "user://" + name
	var source := ProjectSettings.globalize_path("res://charts/夜に駆ける（示例）/music.wav")
	var code := OS.execute(MediaIO.exe(), [
		"-hide_banner", "-loglevel", "error", "-y",
		"-stream_loop", "40", "-i", source, "-t", "%.3f" % seconds,
		"-ar", "48000", "-ac", "2", "-c:a", "pcm_s16le", target,
	], [], true, false)
	return "user://" + name if code == 0 and FileAccess.file_exists(target) else ""
