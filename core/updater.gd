class_name Updater
extends Node

## 自动更新：查 GitHub Releases → 下载 zip → 校验 SHA256 → 解压到 user://update/staged
## → 点「重启完成更新」时替换安装目录里的文件并重启。
##
## 只有导出成品能用（编辑器里跑源码没有“安装目录”，macOS 版没做签名也不自更新）。
## 版本比较只看 Release tag 尾部的构建号，见 core/version.gd。

signal state_changed(state: String, message: String)
signal update_available(info: Dictionary)
signal update_ready(info: Dictionary)
signal progress_changed(got: int, total: int)

const REPO := "Axe665/MusicGame-2nd_Department-Source"
const API_LATEST := "https://api.github.com/repos/%s/releases/latest"
const UPDATE_DIR := "user://update"
const PKG_PATH := "user://update/pkg.zip"
const STAGED_DIR := "user://update/staged"
const MARKER := "user://update/staged.json"
const SUMS_ASSET := "SHA256SUMS"
const USER_AGENT := "Tamaki3ChartEditor"
const CHECK_INTERVAL_MS := 24 * 60 * 60 * 1000

var last_error := ""
var _busy := false
## 下载期间禁止再次发起：更新窗口关掉再打开、连点按钮都不能起第二个下载。
var _downloading := false


## 当前构建是否支持自更新：编辑器（跑源码）、macOS、其它平台都不支持。
func is_supported() -> bool:
	if OS.has_feature("editor"):
		return false
	if DisplayServer.get_name() == "headless":
		return false
	var platform := OS.get_name()
	return platform == "Linux" or platform == "Windows"


## 下载资产用的平台后缀：发布包叫 ...-linux.zip / ...-windows.zip。
static func platform_suffix() -> String:
	return "-windows.zip" if OS.get_name() == "Windows" else "-linux.zip"


## 解析代理地址：http://host:port、host:port、带账号的 URL 都接受。
## Godot 的 HTTPRequest 只支持 HTTP CONNECT，SOCKS 直接忽略。
static func parse_proxy(raw: String) -> Array:
	var text := raw.strip_edges()
	if text.is_empty():
		return []
	var scheme := "http"
	if text.to_lower().begins_with("socks"):
		return []
	if text.contains("://"):
		var split := text.split("://", true, 1)
		scheme = split[0].to_lower()
		text = split[1]
	text = text.get_slice("/", 0)
	var at := text.rfind("@")
	if at >= 0:
		text = text.substr(at + 1)
	var host := text
	var port := 443 if scheme == "https" else 80
	if text.begins_with("["):
		var close := text.find("]")
		if close < 0:
			return []
		host = text.substr(1, close - 1)
		if text.substr(close + 1, 1) == ":":
			port = int(text.substr(close + 2))
	elif text.contains(":"):
		host = text.get_slice(":", 0)
		port = int(text.get_slice(":", 1))
	if host.is_empty() or port <= 0 or port > 65535:
		return []
	return [host, port]


## 系统代理：Godot 不会自动读 HTTPS_PROXY/HTTP_PROXY，没套代理时直连 GitHub
## 只有几十 KB/s，进度条看起来像卡住。优先 HTTPS_PROXY，SOCKS 跳过。
static func system_proxy() -> Array:
	for key in ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"]:
		var parsed := parse_proxy(OS.get_environment(key))
		if not parsed.is_empty():
			return parsed
	var host := String(ProjectSettings.get_setting("network/http_proxy/host", ""))
	var port := int(ProjectSettings.get_setting("network/http_proxy/port", 0))
	if not host.is_empty() and port > 0:
		return [host, port]
	return []


func _new_http(timeout: float) -> HTTPRequest:
	var http := HTTPRequest.new()
	http.timeout = timeout
	var proxy := system_proxy()
	if not proxy.is_empty():
		http.set_http_proxy(String(proxy[0]), int(proxy[1]))
		http.set_https_proxy(String(proxy[0]), int(proxy[1]))
	return http


## 下载地址优先用 GitHub API 的资产地址。browser_download_url 会 302 到
## release-assets.githubusercontent.com，Godot 的 HTTPRequest 在这条跨域跳转上
## 连接失败（result=2 / HTTP 0），进度条永远 0；API 地址 + octet-stream 正常。
static func asset_url(asset: Dictionary) -> String:
	var api := String(asset.get("url", ""))
	return api if not api.is_empty() else String(asset.get("browser_download_url", ""))


## "v0.1-beta.3" → 3；"v0.1-beta" → 0；解析不出 → -1。
static func parse_build(tag: String) -> int:
	var value := tag.strip_edges()
	var i := value.length()
	while i > 0:
		var code := value.unicode_at(i - 1)
		if code < 48 or code > 57:
			break
		i -= 1
	if i == value.length():
		return 0 if not value.is_empty() else -1
	return int(value.substr(i))


## 相对路径是否安全（不允许绝对路径、盘符、`..`）——更新包来自网络，必须挡。
static func safe_relative(path: String) -> bool:
	var p := path.replace("\\", "/").strip_edges()
	if p.is_empty() or p.begins_with("/") or p.contains(":"):
		return false
	for part in p.split("/", false):
		if part == "..":
			return false
	return true


## 包里的公共顶层目录（我们的 zip 是 <名字>-<平台>/ 一整个文件夹）；
## 顶层文件混在一起时返回空串，表示不剥。
static func common_root(files: PackedStringArray) -> String:
	var root := ""
	for path in files:
		var clean := path.replace("\\", "/")
		if not clean.contains("/"):
			return ""
		var first := String(clean.split("/", false)[0])
		if root.is_empty():
			root = first
		elif root != first:
			return ""
	return root


func staged_update_exists() -> bool:
	return FileAccess.file_exists(MARKER) and DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(STAGED_DIR))


func staged_info() -> Dictionary:
	if not FileAccess.file_exists(MARKER):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MARKER))
	return parsed if parsed is Dictionary else {}


## 查最新 Release。返回 {ok, newer, tag, build, notes, asset_url, asset_name, size, sha_url}。
func check() -> Dictionary:
	if _busy:
		return {"ok": false, "error": "已经在检查了"}
	_busy = true
	state_changed.emit("checking", "正在检查更新…")
	var text := await _request_text(API_LATEST % REPO)
	_busy = false
	if text.is_empty():
		state_changed.emit("idle", last_error)
		return {"ok": false, "error": last_error}
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		last_error = "更新信息解析失败"
		state_changed.emit("idle", last_error)
		return {"ok": false, "error": last_error}
	var data: Dictionary = parsed
	var tag := String(data.get("tag_name", ""))
	var build := parse_build(tag)
	var info := {
		"ok": true,
		"tag": tag,
		"build": build,
		"current_build": AppVersion.BUILD,
		"newer": build > AppVersion.BUILD,
		"notes": String(data.get("body", "")),
		"published": String(data.get("published_at", "")),
		"asset_url": "",
		"asset_name": "",
		"size": 0,
		"sha_url": "",
	}
	var suffix := platform_suffix()
	for raw in data.get("assets", []):
		if not raw is Dictionary:
			continue
		var asset: Dictionary = raw
		var name := String(asset.get("name", ""))
		if name.ends_with(suffix):
			info["asset_url"] = asset_url(asset)
			info["asset_name"] = name
			info["size"] = int(asset.get("size", 0))
		elif name == SUMS_ASSET:
			info["sha_url"] = asset_url(asset)
	if String(info["asset_url"]).is_empty():
		info["ok"] = false
		info["error"] = "这个版本没有 %s 的更新包" % suffix
		last_error = String(info["error"])
		state_changed.emit("idle", last_error)
		return info
	if bool(info["newer"]):
		update_available.emit(info)
	state_changed.emit("idle", "检查完成")
	return info


func is_downloading() -> bool:
	return _downloading


## 是否值得下载：检查结果必须是「有更新的版本 + 有下载地址」。
## 已经是最新版时，窗口里的按钮只是「重新检查」，不能顺手把同一个包再下一遍。
static func wants_download(info: Dictionary) -> bool:
	return bool(info.get("ok", false)) and bool(info.get("newer", false)) \
		and not String(info.get("asset_url", "")).is_empty()


## 下载 + 校验 + 解压到 user://update/staged，成功后发 update_ready。
func download_and_stage(info: Dictionary) -> bool:
	if _downloading:
		last_error = "已经在下载了"
		return false
	_downloading = true
	var ok: bool = await _download_and_stage(info)
	_downloading = false
	return ok


func _download_and_stage(info: Dictionary) -> bool:
	var url := String(info.get("asset_url", ""))
	if url.is_empty():
		last_error = "没有下载地址"
		return false
	var target := ProjectSettings.globalize_path(PKG_PATH)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(UPDATE_DIR))
	if FileAccess.file_exists(target):
		DirAccess.remove_absolute(target)
	state_changed.emit("downloading", "正在下载更新…")
	progress_changed.emit(0, int(info.get("size", 0)))
	if not await _download(url, target):
		state_changed.emit("failed", last_error)
		return false
	# 有 SHA256SUMS 就必须对得上；没有就只靠文件大小，失败不动用户文件。
	var sha_url := String(info.get("sha_url", ""))
	if not sha_url.is_empty():
		var sums := await _request_text(sha_url, "application/octet-stream")
		if sums.is_empty() or not _verify_sha(sums, String(info.get("asset_name", "")), target):
			last_error = "更新包校验失败（SHA256 对不上）"
			state_changed.emit("failed", last_error)
			return false
	state_changed.emit("staging", "正在解压更新…")
	_clear_dir(STAGED_DIR)
	if not _extract(target, STAGED_DIR):
		state_changed.emit("failed", last_error)
		return false
	var marker := {
		"tag": String(info.get("tag", "")),
		"build": int(info.get("build", 0)),
		"at": int(Time.get_unix_time_from_system()),
	}
	var handle := FileAccess.open(MARKER, FileAccess.WRITE)
	if handle != null:
		handle.store_string(JSON.stringify(marker, "\t"))
		handle.close()
	state_changed.emit("ready", "更新已下载，重启后生效")
	update_ready.emit(info)
	return true


## 把暂存的文件覆盖到安装目录，然后启动新版本并退出。
## 运行中的可执行文件不能直接覆盖（Windows 直接拒绝），所以先改名成 .old。
func apply_and_restart() -> bool:
	if not staged_update_exists():
		last_error = "没有已下载的更新"
		return false
	var exe := OS.get_executable_path()
	var install := exe.get_base_dir()
	var backup := exe + ".old"
	if FileAccess.file_exists(backup):
		DirAccess.remove_absolute(backup)
	if DirAccess.rename_absolute(exe, backup) != OK:
		last_error = "无法替换正在运行的程序（目录不可写？）"
		return false
	if not _copy_tree(STAGED_DIR, install):
		# 至少把原来的可执行文件放回去，别留下一个不能启动的目录。
		DirAccess.rename_absolute(backup, exe)
		last_error = "写入新版本失败，已保留旧版本"
		return false
	# 复制会丢掉执行位（zip 里也不一定保留），装完统一补一次；
	# 不依赖文件名后缀，发布包改名也不会变成「双击没反应」。
	if OS.get_name() != "Windows":
		OS.execute("chmod", ["+x", exe], [], false)
	_clear_dir(STAGED_DIR)
	if FileAccess.file_exists(MARKER):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(MARKER))
	var pid := OS.create_process(exe, PackedStringArray())
	if pid <= 0:
		last_error = "新版本已就位，请手动重新打开"
		return false
	get_tree().quit()
	return true


# ---------------------------------------------------------------- 网络

func _request_text(url: String, accept: String = "application/vnd.github+json") -> String:
	var http := _new_http(30.0)
	add_child(http)
	var headers := PackedStringArray([
		"User-Agent: %s" % USER_AGENT,
		"Accept: %s" % accept,
	])
	if http.request(url, headers) != OK:
		http.queue_free()
		last_error = "无法发起请求"
		return ""
	var state := {"done": false, "code": 0, "body": ""}
	http.request_completed.connect(func(_result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
		state["done"] = true
		state["code"] = code
		state["body"] = body.get_string_from_utf8()
	)
	while not state["done"]:
		await get_tree().process_frame
		if not is_inside_tree():
			http.queue_free()
			return ""
	http.queue_free()
	if int(state["code"]) != 200:
		last_error = "更新服务返回 %d" % int(state["code"])
		return ""
	return String(state["body"])


func _download(url: String, target_abs: String) -> bool:
	var http := _new_http(1200.0)
	http.download_file = target_abs
	add_child(http)
	var headers := PackedStringArray([
		"User-Agent: %s" % USER_AGENT,
		"Accept: application/octet-stream",
	])
	if http.request(url, headers) != OK:
		http.queue_free()
		last_error = "下载请求失败"
		return false
	var state := {"done": false, "code": 0, "result": 0}
	http.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
		state["done"] = true
		state["code"] = code
		state["result"] = result
	)
	var last_report := 0
	while not state["done"]:
		await get_tree().process_frame
		if not is_inside_tree():
			http.queue_free()
			return false
		var got := http.get_downloaded_bytes()
		if got - last_report >= 256 * 1024:
			last_report = got
			progress_changed.emit(got, http.get_body_size())
	http.queue_free()
	if int(state["code"]) != 200 or not FileAccess.file_exists(target_abs):
		last_error = "下载失败（HTTP %d，连接结果 %d）" % [int(state["code"]), int(state["result"])]
		return false
	return true


func _verify_sha(sums_text: String, asset_name: String, target_abs: String) -> bool:
	var expected := ""
	for line in sums_text.split("\n", false):
		var parts := String(line).strip_edges().split(" ", false)
		if parts.size() >= 2 and String(parts[parts.size() - 1]).strip_edges() == asset_name:
			expected = String(parts[0]).strip_edges().to_lower()
			break
	if expected.is_empty():
		return false
	return _sha256_file(target_abs) == expected


static func _sha256_file(path_abs: String) -> String:
	var file := FileAccess.open(path_abs, FileAccess.READ)
	if file == null:
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var chunk := file.get_buffer(1 << 20)
	while not chunk.is_empty():
		ctx.update(chunk)
		chunk = file.get_buffer(1 << 20)
	file.close()
	return ctx.finish().hex_encode().to_lower()


# ---------------------------------------------------------------- 文件

## 解压 zip：剥掉公共顶层目录，拒绝不安全路径。
func _extract(src_abs: String, dest_dir: String) -> bool:
	var zip := ZIPReader.new()
	if zip.open(src_abs) != OK:
		last_error = "更新包打不开"
		return false
	var files := zip.get_files()
	var root := common_root(files)
	var written := 0
	for raw_path in files:
		var path := String(raw_path)
		var rel := path.replace("\\", "/")
		if not root.is_empty():
			rel = rel.substr(root.length() + 1)
		if not safe_relative(rel):
			continue
		var data := zip.read_file(path)
		if data.is_empty():
			continue
		var target := dest_dir.path_join(rel)
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(target.get_base_dir()))
		var out := FileAccess.open(target, FileAccess.WRITE)
		if out == null:
			continue
		out.store_buffer(data)
		out.close()
		written += 1
	zip.close()
	if written == 0:
		last_error = "更新包里没有可写入的文件"
		return false
	return true


func _copy_tree(from_dir: String, to_dir: String) -> bool:
	var dir := DirAccess.open(from_dir)
	if dir == null:
		last_error = "暂存目录不见了"
		return false
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name.begins_with("."):
			name = dir.get_next()
			continue
		var src := from_dir.path_join(name)
		var dst := to_dir.path_join(name)
		if dir.current_is_dir():
			DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dst))
			if not _copy_tree(src, dst):
				dir.list_dir_end()
				return false
		else:
			# 可执行文件要保留执行位；FileAccess 复制会丢掉权限。
			if DirAccess.copy_absolute(ProjectSettings.globalize_path(src), ProjectSettings.globalize_path(dst)) != OK:
				last_error = "无法写入 %s" % name
				dir.list_dir_end()
				return false
			if name.get_extension() == "x86_64" or name.ends_with(".x86_64"):
				OS.execute("chmod", ["+x", ProjectSettings.globalize_path(dst)], [], false)
		name = dir.get_next()
	dir.list_dir_end()
	return true


func _clear_dir(path: String) -> void:
	var abs := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if dir.current_is_dir():
			_clear_dir(path.path_join(name))
		else:
			DirAccess.remove_absolute(abs.path_join(name))
		name = dir.get_next()
	dir.list_dir_end()
