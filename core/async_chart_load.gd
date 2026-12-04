extends RefCounted

## 把单谱 JSON 的解析与 Chart 构建放到 WorkerThreadPool，主线程只轮询。
## 连续打开时只记最后一个请求：正在跑的旧任务照常跑完，但结果按 token 丢弃。
## 工程集 / 三文件谱 / .lbp 不走这里，它们还带素材复制。

var path: String = ""
var chart: Chart = null
var error: String = ""

var _task: int = -1
## 每次 begin 递增；旧任务完成时 token 不匹配就不再写结果。
var _generation: int = 0
var _pending_path: String = ""
var _has_pending: bool = false


func begin(p: String) -> bool:
	_generation += 1
	chart = null
	error = ""
	# 同一时间只让一个解析任务跑：连续打开时把旧任务排空，最后一张先等它结束。
	# 这样 ChartIO 的静态进度/错误不会被两个 Worker 同时写。
	if _task >= 0:
		_pending_path = p
		_has_pending = true
		return true
	_has_pending = false
	_pending_path = ""
	_start(p)
	return true


## 0 = 还在跑，1 = 成功，2 = 失败。
func poll() -> int:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return 0
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if _has_pending:
		_has_pending = false
		var next := _pending_path
		_pending_path = ""
		_start(next)
		return 0
	return 1 if chart != null else 2


func _start(p: String) -> void:
	path = p
	chart = null
	error = ""
	ChartIO.parse_done = 0
	ChartIO.parse_total = 0
	_task = WorkerThreadPool.add_task(_run.bind(_generation, p), false, "chart parse")


func _run(token: int, p: String) -> void:
	if token != _generation:
		return
	var file := FileAccess.open(p, FileAccess.READ)
	if file == null:
		if token == _generation:
			error = "无法读取：%s" % p
		return
	var text := file.get_as_text()
	file.close()
	# 读文件的这段时间里可能已经又点开了别的谱面，先丢旧的再解析。
	if token != _generation:
		return
	var parsed := ChartIO.from_json(text)
	if token != _generation:
		return
	if parsed == null:
		error = ChartIO.last_error
		return
	# 和同步 load_chart 保持一致：单文件谱不挂工程目录。
	parsed.project_dir = ""
	parsed.project_main_path = ""
	chart = parsed
