#include "tamaki_media_client.h"

#include "media_ring.h"

#include <godot_cpp/classes/os.hpp>
#include <godot_cpp/classes/project_settings.hpp>
#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#else
#include <cerrno>
#include <csignal>
#include <fcntl.h>
#include <poll.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

using namespace godot;

namespace {

using Clock = std::chrono::steady_clock;

static double mono_now() {
	return std::chrono::duration<double>(Clock::now().time_since_epoch()).count();
}

static std::string to_std(const String &s) {
	CharString utf8 = s.utf8();
	return std::string(utf8.get_data());
}

#if defined(_WIN32)
static std::wstring to_wide(const std::string &s) {
	int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
	std::wstring w(static_cast<size_t>(n), L'\0');
	if (n > 0) {
		MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &w[0], n);
	}
	return w;
}
#endif

static bool helper_file_exists(const std::string &path) {
	if (path.empty()) return false;
#if defined(_WIN32)
	std::wstring w = to_wide(path);
	DWORD attr = GetFileAttributesW(w.c_str());
	return attr != INVALID_FILE_ATTRIBUTES && !(attr & FILE_ATTRIBUTE_DIRECTORY);
#else
	struct stat st;
	if (stat(path.c_str(), &st) != 0) return false;
	return S_ISREG(st.st_mode) && access(path.c_str(), X_OK) == 0;
#endif
}

static std::string resolve_helper_path() {
	const char *env = std::getenv("TAMAKI_MEDIA_HELPER");
	if (env && *env) {
		std::string p(env);
		if (helper_file_exists(p)) return p;
	}
#if defined(_WIN32)
	const char *platform = "win64";
	const char *exe = "tamaki_media.exe";
#else
	const char *platform = "linux64";
	const char *exe = "tamaki_media";
#endif
	std::vector<std::string> candidates;
	if (ProjectSettings *ps = ProjectSettings::get_singleton()) {
		String res = ps->globalize_path(String("res://addons/tamaki_media/bin/") + String(platform) + "/" + String(exe));
		candidates.push_back(to_std(res));
	}
	if (OS *os = OS::get_singleton()) {
		std::string exe_dir = to_std(os->get_executable_path().get_base_dir());
		candidates.push_back(exe_dir + "/addons/tamaki_media/bin/" + platform + "/" + exe);
		candidates.push_back(exe_dir + "/tamaki_media/bin/" + platform + "/" + exe);
		candidates.push_back(exe_dir + "/" + exe);
	}
	candidates.push_back(std::string("addons/tamaki_media/bin/") + platform + "/" + exe);
	candidates.push_back(std::string("./addons/tamaki_media/bin/") + platform + "/" + exe);
	for (const std::string &c : candidates) {
		if (helper_file_exists(c)) return c;
	}
	return "";
}

struct MappedRing {
	TmedRingHeader *hdr = nullptr;
	uint8_t *base = nullptr;
	size_t bytes = 0;
	std::string name;
#if defined(_WIN32)
	HANDLE mapping = nullptr;
#else
	int fd = -1;
#endif
	uint32_t width = 0;
	uint32_t height = 0;
	uint32_t slot_count = 0;
	uint32_t slot_stride = 0;
	uint32_t data_offset = 0;
	uint64_t duration_ms = 0;

	void close() {
#if defined(_WIN32)
		if (base) UnmapViewOfFile(base);
		if (mapping) CloseHandle(mapping);
		mapping = nullptr;
#else
		if (base) munmap(base, bytes);
		if (fd >= 0) ::close(fd);
		fd = -1;
		if (!name.empty()) shm_unlink(name.c_str());
#endif
		base = nullptr;
		hdr = nullptr;
		bytes = 0;
		name.clear();
	}

	bool open(const std::string &shm_name, uint32_t expect_w, uint32_t expect_h, std::string &err) {
		close();
		name = shm_name;
		size_t mapped_size = 0;
#if defined(_WIN32)
		std::wstring wname = to_wide(shm_name);
		mapping = OpenFileMappingW(FILE_MAP_READ, FALSE, wname.c_str());
		if (!mapping) {
			err = "OpenFileMapping failed";
			return false;
		}
		base = static_cast<uint8_t *>(MapViewOfFile(mapping, FILE_MAP_READ, 0, 0, 0));
		if (!base) {
			err = "MapViewOfFile failed";
			CloseHandle(mapping);
			mapping = nullptr;
			return false;
		}
		MEMORY_BASIC_INFORMATION mbi;
		if (VirtualQuery(base, &mbi, sizeof(mbi)) != 0) mapped_size = mbi.RegionSize;
#else
		fd = shm_open(shm_name.c_str(), O_RDWR, 0);
		if (fd < 0) {
			err = "shm_open failed";
			return false;
		}
		struct stat st;
		if (fstat(fd, &st) != 0) {
			err = "shm fstat failed";
			close();
			return false;
		}
		mapped_size = static_cast<size_t>(st.st_size);
		void *p = mmap(nullptr, mapped_size, PROT_READ, MAP_SHARED, fd, 0);
		if (p == MAP_FAILED) {
			err = "shm mmap failed";
			close();
			return false;
		}
		base = static_cast<uint8_t *>(p);
#endif
		bytes = mapped_size;
		if (bytes < sizeof(TmedRingHeader)) {
			err = "shared memory too small";
			close();
			return false;
		}
		hdr = reinterpret_cast<TmedRingHeader *>(base);
		if (hdr->magic != TMED_MAGIC || hdr->version != TMED_VERSION ||
				hdr->pixel_format != TMED_FORMAT_RGBA8) {
			err = "shared memory header mismatch";
			close();
			return false;
		}
		width = hdr->width;
		height = hdr->height;
		slot_count = hdr->slot_count;
		slot_stride = hdr->slot_stride;
		data_offset = hdr->data_offset;
		if (width == 0 || height == 0 || width > 8192 || height > 8192 ||
				width != expect_w || height != expect_h ||
				slot_count == 0 || slot_count > TMED_SLOT_COUNT ||
				slot_stride < width * height * 4u ||
				data_offset < sizeof(TmedRingHeader) ||
				static_cast<uint64_t>(data_offset) + static_cast<uint64_t>(slot_stride) * slot_count > bytes) {
			err = "shared memory layout invalid";
			close();
			return false;
		}
		duration_ms = hdr->duration_ms;
		return true;
	}

	uint8_t *slot_ptr(uint32_t slot) const {
		return base + data_offset + static_cast<size_t>(slot) * slot_stride;
	}
};

struct ChildProcess {
#if defined(_WIN32)
	HANDLE process = nullptr;
	DWORD pid = 0;
	HANDLE in_write = nullptr;
	HANDLE out_read = nullptr;
	HANDLE thread = nullptr;
#else
	pid_t pid = -1;
	int in_fd = -1;
	int out_fd = -1;
	bool out_eof = false;
#endif

	bool spawn(const std::string &exe, bool force_software, std::string &err) {
#if defined(_WIN32)
		SECURITY_ATTRIBUTES sa;
		std::memset(&sa, 0, sizeof(sa));
		sa.nLength = sizeof(sa);
		sa.bInheritHandle = TRUE;
		HANDLE in_read = nullptr, out_write = nullptr;
		if (!CreatePipe(&in_read, &in_write, &sa, 0) ||
				!CreatePipe(&out_read, &out_write, &sa, 0)) {
			err = "CreatePipe failed";
			return false;
		}
		SetHandleInformation(in_write, HANDLE_FLAG_INHERIT, 0);
		SetHandleInformation(out_read, HANDLE_FLAG_INHERIT, 0);
		std::wstring wexe = to_wide(exe);
		std::wstring cmd = L"\"" + wexe + L"\"";
		if (force_software) cmd += L" --software";
		std::vector<wchar_t> cmdline(cmd.begin(), cmd.end());
		cmdline.push_back(L'\0');
		STARTUPINFOW si;
		std::memset(&si, 0, sizeof(si));
		si.cb = sizeof(si);
		si.dwFlags = STARTF_USESTDHANDLES;
		si.hStdInput = in_read;
		si.hStdOutput = out_write;
		si.hStdError = GetStdHandle(STD_ERROR_HANDLE);
		PROCESS_INFORMATION pi;
		std::memset(&pi, 0, sizeof(pi));
		BOOL ok = CreateProcessW(nullptr, cmdline.data(), nullptr, nullptr, TRUE,
				CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi);
		CloseHandle(in_read);
		CloseHandle(out_write);
		if (!ok) {
			err = "CreateProcess failed";
			CloseHandle(in_write);
			CloseHandle(out_read);
			in_write = nullptr;
			out_read = nullptr;
			return false;
		}
		process = pi.hProcess;
		thread = pi.hThread;
		pid = pi.dwProcessId;
		return true;
#else
		int in_pipe[2], out_pipe[2];
		if (pipe(in_pipe) != 0 || pipe(out_pipe) != 0) {
			err = "pipe failed";
			return false;
		}
		pid_t child = fork();
		if (child < 0) {
			err = "fork failed";
			close(in_pipe[0]); close(in_pipe[1]);
			close(out_pipe[0]); close(out_pipe[1]);
			return false;
		}
		if (child == 0) {
			dup2(in_pipe[0], STDIN_FILENO);
			dup2(out_pipe[1], STDOUT_FILENO);
			close(in_pipe[0]); close(in_pipe[1]);
			close(out_pipe[0]); close(out_pipe[1]);
			if (force_software) setenv("TAMAKI_MEDIA_SOFTWARE", "1", 1);
			execl(exe.c_str(), exe.c_str(), static_cast<char *>(nullptr));
			_exit(127);
		}
		close(in_pipe[0]);
		close(out_pipe[1]);
		pid = child;
		in_fd = in_pipe[1];
		out_fd = out_pipe[0];
		int flags = fcntl(out_fd, F_GETFL, 0);
		if (flags >= 0) fcntl(out_fd, F_SETFL, flags | O_NONBLOCK);
		return true;
#endif
	}

	void write_line(const std::string &line) {
		std::string data = line + "\n";
#if defined(_WIN32)
		if (!in_write) return;
		DWORD written = 0;
		WriteFile(in_write, data.data(), static_cast<DWORD>(data.size()), &written, nullptr);
#else
		if (in_fd < 0) return;
		size_t off = 0;
		while (off < data.size()) {
			ssize_t n = write(in_fd, data.data() + off, data.size() - off);
			if (n > 0) {
				off += static_cast<size_t>(n);
			} else if (n < 0 && errno == EINTR) {
				continue;
			} else {
				break;
			}
		}
#endif
	}

	bool read_available(std::string &out) {
		bool got = false;
#if defined(_WIN32)
		if (!out_read) {
			// Fall through: the caller handles EOF by checking process liveness.
			return false;
		}
		for (;;) {
			DWORD avail = 0;
			if (!PeekNamedPipe(out_read, nullptr, 0, nullptr, &avail, nullptr) || avail == 0) break;
			char buf[8192];
			DWORD want = std::min<DWORD>(avail, sizeof(buf));
			DWORD nread = 0;
			if (!ReadFile(out_read, buf, want, &nread, nullptr) || nread == 0) break;
			out.append(buf, nread);
			got = true;
			if (nread < sizeof(buf)) break;
		}
#else
		if (out_fd < 0) return false;
		char buf[8192];
		for (;;) {
			ssize_t n = read(out_fd, buf, sizeof(buf));
			if (n > 0) {
				out.append(buf, static_cast<size_t>(n));
				got = true;
			} else if (n == 0) {
				out_eof = true;
				break;
			} else if (errno == EINTR) {
				continue;
			} else if (errno == EAGAIN || errno == EWOULDBLOCK) {
				break;
			} else {
				out_eof = true;
				break;
			}
		}
#endif
		return got;
	}

	bool alive() {
#if defined(_WIN32)
		if (!process) return false;
		return WaitForSingleObject(process, 0) == WAIT_TIMEOUT;
#else
		if (pid <= 0) return false;
		int status = 0;
		pid_t r = waitpid(pid, &status, WNOHANG);
		if (r == pid) {
			pid = -1;
			return false;
		}
		if (r < 0 && errno == ECHILD) {
			pid = -1;
			return false;
		}
		return true;
#endif
	}

	void close_pipes() {
#if defined(_WIN32)
		if (in_write) CloseHandle(in_write);
		in_write = nullptr;
		if (out_read) CloseHandle(out_read);
		out_read = nullptr;
#else
		if (in_fd >= 0) close(in_fd);
		in_fd = -1;
		if (out_fd >= 0) close(out_fd);
		out_fd = -1;
#endif
	}

	void stop() {
#if defined(_WIN32)
		if (in_write) {
			write_line("quit");
			CloseHandle(in_write);
			in_write = nullptr;
		}
		if (process) {
			if (WaitForSingleObject(process, 800) == WAIT_TIMEOUT) {
				TerminateProcess(process, 1);
				WaitForSingleObject(process, INFINITE);
			}
			CloseHandle(process);
			process = nullptr;
		}
		if (thread) {
			CloseHandle(thread);
			thread = nullptr;
		}
		pid = 0;
		close_pipes();
#else
		if (pid > 0) write_line("quit");
		if (in_fd >= 0) {
			close(in_fd);
			in_fd = -1;
		}
		if (pid > 0) {
			bool reaped = false;
			int status = 0;
			for (int i = 0; i < 160; i++) {
				pid_t r = waitpid(pid, &status, WNOHANG);
				if (r == pid || (r < 0 && errno == ECHILD)) {
					reaped = true;
					break;
				}
				std::this_thread::sleep_for(std::chrono::milliseconds(5));
			}
			if (!reaped) {
				kill(pid, SIGTERM);
				for (int i = 0; i < 60; i++) {
					pid_t r = waitpid(pid, &status, WNOHANG);
					if (r == pid || (r < 0 && errno == ECHILD)) {
						reaped = true;
						break;
					}
					std::this_thread::sleep_for(std::chrono::milliseconds(5));
				}
			}
			if (!reaped) {
				kill(pid, SIGKILL);
				waitpid(pid, &status, 0);
			}
			pid = -1;
		}
		if (out_fd >= 0) {
			close(out_fd);
			out_fd = -1;
		}
#endif
	}
};

} // namespace

struct TamakiMedia::Impl {
	ChildProcess proc;
	MappedRing ring;
	Ref<Image> image;
	PackedByteArray staging;
	std::string read_buf;
	std::string error;
	std::string helper_path;
	std::string open_path;
	bool ready = false;
	bool stopped = true;
	bool force_software = false;
	bool hw = false;
	bool desired_paused = true;
	bool loop = false;
	double rate = 1.0;
	int64_t last_position_ms = 0;
	uint64_t last_seq = 0;
	int restart_attempts = 0;
	double last_restart_time = -100.0;
	int open_timeout_ms = 5000;

	~Impl() { stop(); }

	void process_lines(bool *got_ready, std::string *ready_line) {
		size_t nl = 0;
		while ((nl = read_buf.find('\n')) != std::string::npos) {
			std::string line = read_buf.substr(0, nl);
			read_buf.erase(0, nl + 1);
			if (!line.empty() && line.back() == '\r') line.pop_back();
			if (line.rfind("ERROR ", 0) == 0) {
				error = line.substr(6);
			} else if (line.rfind("READY ", 0) == 0 && got_ready && ready_line) {
				*got_ready = true;
				*ready_line = line;
			}
		}
	}

	void pump_output() {
		std::string fresh;
		if (proc.read_available(fresh)) read_buf += fresh;
		process_lines(nullptr, nullptr);
	}

	bool wait_for_ready(std::string &ready_line) {
		double deadline = mono_now() + static_cast<double>(open_timeout_ms) / 1000.0;
		for (;;) {
			std::string fresh;
			if (proc.read_available(fresh)) read_buf += fresh;
			bool got_ready = false;
			process_lines(&got_ready, &ready_line);
			if (got_ready) return true;
			if (!error.empty()) return false;
			if (!proc.alive()) {
				std::string tail;
				if (proc.read_available(tail)) read_buf += tail;
				process_lines(nullptr, nullptr);
				if (!error.empty()) return false;
				if (error.empty()) error = "helper exited during open";
				return false;
			}
			if (mono_now() >= deadline) {
				if (error.empty()) error = "helper timed out during open";
				return false;
			}
#if defined(_WIN32)
			std::this_thread::sleep_for(std::chrono::milliseconds(5));
#else
			int timeout = static_cast<int>(std::max(0.0, (deadline - mono_now()) * 1000.0));
			timeout = std::min(timeout, 50);
			struct pollfd pfd;
			pfd.fd = proc.out_fd;
			pfd.events = POLLIN;
			pfd.revents = 0;
			poll(&pfd, 1, timeout);
#endif
		}
	}

	static bool parse_field(const std::string &line, const std::string &key, std::string &out) {
		std::string needle = key + "=";
		size_t pos = line.find(" " + needle);
		if (pos == std::string::npos) {
			if (line.rfind(needle, 0) == 0) pos = 0;
			else return false;
		} else {
			pos += 1;
		}
		pos += needle.size();
		size_t end = line.find(' ', pos);
		if (end == std::string::npos) end = line.size();
		out = line.substr(pos, end - pos);
		return true;
	}

	bool start_helper(bool force_sw) {
		helper_path = resolve_helper_path();
		if (helper_path.empty()) {
			error = "tamaki_media helper executable not found";
			return false;
		}
		if (!proc.spawn(helper_path, force_sw, error)) return false;
		proc.write_line("open " + open_path);
		std::string line;
		if (!wait_for_ready(line)) {
			proc.stop();
			return false;
		}
		std::string sw, sh, sd;
		int w = 0, h = 0;
		if (!parse_field(line, "width", sw) || !parse_field(line, "height", sh) ||
				!parse_field(line, "shm", sd)) {
			error = "malformed READY line";
			proc.stop();
			return false;
		}
		w = std::atoi(sw.c_str());
		h = std::atoi(sh.c_str());
		std::string map_err;
		if (!ring.open(sd, static_cast<uint32_t>(w), static_cast<uint32_t>(h), map_err)) {
			error = map_err;
			proc.stop();
			return false;
		}
		std::string hw_name;
		if (parse_field(line, "hw", hw_name)) {
			hw = hw_name != "software";
		} else {
			hw = (tmed_load_u32(&ring.hdr->flags) & TMED_FLAG_HW) != 0;
		}
		ready = true;
		stopped = false;
		last_seq = 0;
		last_position_ms = 0;
		return true;
	}

	void stop() {
		stopped = true;
		ready = false;
		ring.close();
		proc.stop();
		read_buf.clear();
		image = Ref<Image>();
		staging.clear();
		desired_paused = true;
	}

	bool ensure_alive() {
		if (stopped || open_path.empty()) return false;
		pump_output();
		if (proc.alive()) return true;
		if (!error.empty()) return false;
		if (restart_attempts >= 2) {
			error = "tamaki_media helper exited repeatedly";
			return false;
		}
		if (mono_now() - last_restart_time < 0.5) {
			error = "tamaki_media helper crashed";
			return false;
		}
		last_restart_time = mono_now();
		restart_attempts++;
		int64_t resume_ms = get_position_locked();
		ring.close();
		proc.stop();
		ready = false;
		read_buf.clear();
		if (!start_helper(force_software)) return false;
		if (rate != 1.0) proc.write_line("rate " + std::to_string(rate));
		if (loop) proc.write_line("loop 1");
		if (resume_ms > 0) {
			last_position_ms = resume_ms;
			proc.write_line("seek " + std::to_string(resume_ms));
		}
		if (!desired_paused) proc.write_line("play");
		return true;
	}

	int64_t get_position_locked() const {
		if (ring.hdr) return tmed_load_i64(&ring.hdr->position_ms);
		return last_position_ms;
	}
};

void TamakiMedia::_bind_methods() {
	ClassDB::bind_method(D_METHOD("open", "path", "force_software"), &TamakiMedia::open, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("stop"), &TamakiMedia::stop);
	ClassDB::bind_method(D_METHOD("play"), &TamakiMedia::play);
	ClassDB::bind_method(D_METHOD("pause"), &TamakiMedia::pause);
	ClassDB::bind_method(D_METHOD("seek_ms", "ms"), &TamakiMedia::seek_ms);
	ClassDB::bind_method(D_METHOD("set_rate", "rate"), &TamakiMedia::set_rate);
	ClassDB::bind_method(D_METHOD("set_loop", "loop"), &TamakiMedia::set_loop);
	ClassDB::bind_method(D_METHOD("poll_frame"), &TamakiMedia::poll_frame);
	ClassDB::bind_method(D_METHOD("is_alive"), &TamakiMedia::is_alive);
	ClassDB::bind_method(D_METHOD("is_ready"), &TamakiMedia::is_ready);
	ClassDB::bind_method(D_METHOD("is_hw"), &TamakiMedia::is_hw);
	ClassDB::bind_method(D_METHOD("has_error"), &TamakiMedia::has_error);
	ClassDB::bind_method(D_METHOD("is_eof"), &TamakiMedia::is_eof);
	ClassDB::bind_method(D_METHOD("is_paused"), &TamakiMedia::is_paused);
	ClassDB::bind_method(D_METHOD("get_error"), &TamakiMedia::get_error);
	ClassDB::bind_method(D_METHOD("get_helper_path"), &TamakiMedia::get_helper_path);
	ClassDB::bind_method(D_METHOD("get_width"), &TamakiMedia::get_width);
	ClassDB::bind_method(D_METHOD("get_height"), &TamakiMedia::get_height);
	ClassDB::bind_method(D_METHOD("get_seq"), &TamakiMedia::get_seq);
	ClassDB::bind_method(D_METHOD("get_generation"), &TamakiMedia::get_generation);
	ClassDB::bind_method(D_METHOD("get_pts_ms"), &TamakiMedia::get_pts_ms);
	ClassDB::bind_method(D_METHOD("get_position_ms"), &TamakiMedia::get_position_ms);
	ClassDB::bind_method(D_METHOD("get_duration_ms"), &TamakiMedia::get_duration_ms);
}

TamakiMedia::TamakiMedia() : impl(std::make_unique<Impl>()) {}
TamakiMedia::~TamakiMedia() = default;

bool TamakiMedia::open(const String &path, bool force_software) {
	impl->stop();
	impl->error.clear();
	impl->open_path = to_std(path);
	impl->force_software = force_software;
	impl->rate = 1.0;
	impl->loop = false;
	impl->desired_paused = true;
	impl->restart_attempts = 0;
	if (impl->open_path.empty()) {
		impl->error = "empty path";
		return false;
	}
	return impl->start_helper(force_software);
}

void TamakiMedia::stop() {
	impl->stop();
}

void TamakiMedia::play() {
	impl->desired_paused = false;
	impl->last_position_ms = impl->get_position_locked();
	if (impl->ready) impl->proc.write_line("play");
}

void TamakiMedia::pause() {
	if (impl->ready) impl->last_position_ms = impl->get_position_locked();
	impl->desired_paused = true;
	if (impl->ready) impl->proc.write_line("pause");
}

void TamakiMedia::seek_ms(int64_t ms) {
	if (ms < 0) ms = 0;
	impl->last_position_ms = ms;
	if (impl->ready) impl->proc.write_line("seek " + std::to_string(ms));
}

void TamakiMedia::set_rate(double rate) {
	if (!(rate > 0.0)) rate = 0.1;
	impl->rate = rate;
	if (impl->ready) impl->proc.write_line("rate " + std::to_string(rate));
}

void TamakiMedia::set_loop(bool loop) {
	impl->loop = loop;
	if (impl->ready) impl->proc.write_line(std::string("loop ") + (loop ? "1" : "0"));
}

Ref<Image> TamakiMedia::poll_frame() {
	if (!impl->ready) return Ref<Image>();
	impl->pump_output();
	if (!impl->ensure_alive()) return Ref<Image>();
	MappedRing &ring = impl->ring;
	if (!ring.hdr) return Ref<Image>();
	const uint32_t slot_bytes = ring.width * ring.height * 4u;
	for (int attempt = 0; attempt < 3; attempt++) {
		uint64_t seq = tmed_load_u64(&ring.hdr->latest_seq);
		if (seq == 0 || seq == impl->last_seq) return Ref<Image>();
		uint32_t slot = tmed_load_u32(&ring.hdr->latest_slot);
		if (slot >= ring.slot_count) continue;
		TmedSlotMeta &meta = ring.hdr->slots[slot];
		if (tmed_load_u32(&meta.state) != TMED_SLOT_READY) continue;
		if (tmed_load_u64(&meta.seq) != seq) continue;
		if (impl->staging.size() != static_cast<int64_t>(slot_bytes)) {
			impl->staging.resize(static_cast<int64_t>(slot_bytes));
		}
		std::memcpy(impl->staging.ptrw(), ring.slot_ptr(slot), slot_bytes);
		if (tmed_load_u32(&meta.state) != TMED_SLOT_READY ||
				tmed_load_u64(&meta.seq) != seq) {
			continue;
		}
		impl->last_seq = seq;
		if (!impl->image.is_valid()) {
			impl->image = Image::create(static_cast<int32_t>(ring.width), static_cast<int32_t>(ring.height),
					false, Image::FORMAT_RGBA8);
		}
		impl->image->set_data(static_cast<int32_t>(ring.width), static_cast<int32_t>(ring.height),
				false, Image::FORMAT_RGBA8, impl->staging);
		return impl->image;
	}
	return Ref<Image>();
}

bool TamakiMedia::is_alive() {
	if (impl->stopped) return false;
	impl->pump_output();
	return impl->ensure_alive();
}

bool TamakiMedia::is_ready() const { return impl->ready; }
bool TamakiMedia::is_hw() const { return impl->hw; }
bool TamakiMedia::has_error() const { return !impl->error.empty(); }
bool TamakiMedia::is_eof() const {
	if (!impl->ring.hdr) return false;
	return (tmed_load_u32(&impl->ring.hdr->flags) & TMED_FLAG_EOF) != 0;
}
bool TamakiMedia::is_paused() const {
	if (!impl->ring.hdr) return impl->desired_paused;
	return (tmed_load_u32(&impl->ring.hdr->flags) & TMED_FLAG_PAUSED) != 0;
}
String TamakiMedia::get_error() const { return String::utf8(impl->error.c_str()); }
String TamakiMedia::get_helper_path() const { return String::utf8(impl->helper_path.c_str()); }
int TamakiMedia::get_width() const { return static_cast<int>(impl->ring.width); }
int TamakiMedia::get_height() const { return static_cast<int>(impl->ring.height); }
int64_t TamakiMedia::get_seq() const {
	if (!impl->ring.hdr) return 0;
	return static_cast<int64_t>(tmed_load_u64(&impl->ring.hdr->latest_seq));
}
int64_t TamakiMedia::get_generation() const {
	if (!impl->ring.hdr) return 0;
	return static_cast<int64_t>(tmed_load_u32(&impl->ring.hdr->generation));
}
int64_t TamakiMedia::get_pts_ms() const {
	if (!impl->ring.hdr) return 0;
	return tmed_load_i64(&impl->ring.hdr->latest_pts_ms);
}
int64_t TamakiMedia::get_position_ms() const {
	if (!impl->ring.hdr) return impl->last_position_ms;
	return tmed_load_i64(&impl->ring.hdr->position_ms);
}
int64_t TamakiMedia::get_duration_ms() const {
	return static_cast<int64_t>(impl->ring.duration_ms);
}
