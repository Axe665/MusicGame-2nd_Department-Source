class_name WaveformJob
extends RefCounted

## 在 WorkerThreadPool 上算波形峰值，调用方每帧 poll()，不要在主线程等。
## AudioPCM 解码不碰音频服务器，可以安全跨线程；结果只在 poll() 返回 1 后读。
##
## 没有取消：谱面换掉后让旧任务跑完，调用方丢弃 stale 结果再开新任务即可。

var path: String = ""
var peaks := PackedFloat32Array()

var _task: int = -1


func begin(p: String) -> bool:
	if _task >= 0 or p.is_empty():
		return false
	path = p
	peaks = PackedFloat32Array()
	_task = WorkerThreadPool.add_task(_run, false, "waveform peaks")
	return true


## 0 = 还在跑，1 = 完成，2 = 没有任务或解码失败。
func poll() -> int:
	if _task < 0:
		return 2
	if not WorkerThreadPool.is_task_completed(_task):
		return 0
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	return 1 if not peaks.is_empty() else 2


func _run() -> void:
	peaks = AudioPCM.peaks(path)
