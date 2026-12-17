extends RefCounted

## 把谱面 / 工程集 / 三文件套组 / .lbp 的解析放到 WorkerThreadPool，主线程只轮询。
## 连续打开时每次 begin 都立刻起新任务，结果只认最后一个；旧任务跑完就丢。
## 解析状态（error/done/total）跟着每个任务走，多个 Worker 同时跑也不会互相覆盖
## ChartIO / LBPIO 的静态进度与错误。
## Worker 里只做纯解析：不实例化 Node、不碰 SceneTree、不加载 Texture/Resource。
## 素材复制（.lbp 解包）和音频准备仍由主线程在应用结果时完成。

const KIND_UNKNOWN := -1
const KIND_CHART := 0
const KIND_PROJECT := 1
const KIND_SET := 2
const KIND_THREE := 3
const KIND_LBP := 4


## 单个后台任务的私有状态，ChartIO / LBPIO 后台调用只写它。
class ParseState:
	var error: String = ""
	var done: int = 0
	var total: int = 0


class Job:
	var path: String = ""
	var kind: int = KIND_UNKNOWN
	var state := ParseState.new()
	var chart: Chart = null
	var data: Dictionary = {}
	var task: int = -1


var path: String = ""
var kind: int = KIND_UNKNOWN
var chart: Chart = null
## 工程集 / 套组 / 包的结果，形状和对应同步 API 一致。
var data: Dictionary = {}
var error: String = ""

var _latest: Job = null
var _jobs: Array = []
## 被更新的 begin 顶掉的旧任务：不阻塞主线程，交给后续轮询/静态回收等它自己完成。
static var _stale_jobs: Array = []


## 这个路径能不能后台解析；KIND_UNKNOWN 表示保持同步路径。
static func kind_for(p: String) -> int:
	if p.is_empty():
		return KIND_UNKNOWN
	if DirAccess.dir_exists_absolute(p):
		if ChartIO.is_project_path(p):
			# 旧 .tmc / main.json 工程打开时要写 set.json 再删旧文件，留同步。
			var dir := ChartIO.project_dir_for(p)
			return KIND_PROJECT if FileAccess.file_exists(dir.path_join(ChartIO.PROJECT_FILE)) else KIND_UNKNOWN
		if ChartIO.is_three_file_path(p):
			return KIND_THREE
		return KIND_UNKNOWN
	if not FileAccess.file_exists(p):
		return KIND_UNKNOWN
	if ChartIO.is_project_path(p):
		# 打开的是工程里的某个文件（如 main.json）：按工程目录处理。
		var dir := ChartIO.project_dir_for(p)
		return KIND_PROJECT if FileAccess.file_exists(dir.path_join(ChartIO.PROJECT_FILE)) else KIND_UNKNOWN
	if ChartIO.is_set_file(p):
		return KIND_SET
	if LBPIO.is_package(p):
		return KIND_LBP
	return KIND_CHART if p.to_lower().ends_with(".json") else KIND_UNKNOWN


static func can_open(p: String) -> bool:
	return kind_for(p) != KIND_UNKNOWN


func begin(p: String, k: int = KIND_UNKNOWN) -> bool:
	reap_stale_jobs()
	var job := Job.new()
	job.path = p
	job.kind = k if k != KIND_UNKNOWN else kind_for(p)
	path = p
	kind = job.kind
	chart = null
	data = {}
	error = ""
	_latest = job
	_jobs.append(job)
	if job.kind == KIND_UNKNOWN:
		job.state.error = "无法异步打开：%s" % p
	else:
		job.task = WorkerThreadPool.add_task(_run.bind(job), false, "chart parse")
	return true


## 0 = 还在跑，1 = 成功，2 = 失败。
func poll() -> int:
	if _latest == null:
		return 2
	# 先收掉已完成的旧任务；没跑完的旧任务绝不 wait（大谱解析会冻住主线程）。
	for i in range(_jobs.size() - 1, -1, -1):
		var job: Job = _jobs[i]
		if job.task < 0:
			_jobs.remove_at(i)
			continue
		if job == _latest or not WorkerThreadPool.is_task_completed(job.task):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		job.task = -1
		_jobs.remove_at(i)
	if _latest.task >= 0:
		if not WorkerThreadPool.is_task_completed(_latest.task):
			reap_stale_jobs()
			return 0
		WorkerThreadPool.wait_for_task_completion(_latest.task)
		_latest.task = -1
		_jobs.erase(_latest)
		# 最新结果先交出去；还在跑的旧任务交给静态回收，完成后释放。
		for job in _jobs:
			if job.task >= 0:
				_stale_jobs.append(job)
		_jobs.clear()
	reap_stale_jobs()
	chart = _latest.chart
	data = _latest.data
	error = _latest.state.error
	var ok := chart != null or not data.is_empty()
	if not data.is_empty():
		ok = bool(data.get("ok", true))
	if not ok:
		if error.is_empty():
			error = String(data.get("error", ""))
		if error.is_empty():
			error = "打开失败：%s" % path
	return 1 if ok else 2


## 主线程每帧调用：只回收已经完成的旧任务，绝不阻塞等待还在跑的解析。
static func reap_stale_jobs() -> void:
	for i in range(_stale_jobs.size() - 1, -1, -1):
		var job: Job = _stale_jobs[i]
		if job.task < 0:
			_stale_jobs.remove_at(i)
		elif WorkerThreadPool.is_task_completed(job.task):
			WorkerThreadPool.wait_for_task_completion(job.task)
			job.task = -1
			_stale_jobs.remove_at(i)


## 0..1，当前任务的音符构建进度；没有可报告的进度时返回 0。
func progress() -> float:
	if _latest == null or _latest.state.total <= 0:
		return 0.0
	return clampf(float(_latest.state.done) / float(_latest.state.total), 0.0, 1.0)


func _run(job: Job) -> void:
	match job.kind:
		KIND_CHART:
			var file := FileAccess.open(job.path, FileAccess.READ)
			if file == null:
				job.state.error = "无法读取：%s" % job.path
				return
			var text := file.get_as_text()
			file.close()
			var parser := JSON.new()
			if parser.parse(text) != OK:
				job.state.error = "JSON 解析失败：%s（第 %d 行）" % [parser.get_error_message(), parser.get_error_line()]
				return
			var raw: Variant = parser.data
			if not (raw is Dictionary):
				job.state.error = "谱面根节点必须是对象"
				return
			# 约定后缀之外的大套组也能在后台认出来，和同步 load_chart 的格式嗅探一致。
			if ChartIO.is_set_dict(raw):
				job.kind = KIND_SET
				job.data = ChartIO.set_from_dict(raw, job.path.get_base_dir(), job.state)
				return
			var parsed := ChartIO.chart_from_dict(raw, job.state)
			if parsed == null:
				return
			# 和同步 load_chart 保持一致：单文件谱不挂工程目录。
			parsed.project_dir = ""
			parsed.project_main_path = ""
			job.chart = parsed
		KIND_PROJECT:
			job.data = ChartIO.load_project(job.path, job.state)
		KIND_SET:
			job.data = ChartIO.load_set(job.path, "", job.state)
		KIND_THREE:
			job.chart = ChartIO.load_three_file(job.path, job.state)
		KIND_LBP:
			job.data = LBPIO.read_package_data(job.path, job.state)
