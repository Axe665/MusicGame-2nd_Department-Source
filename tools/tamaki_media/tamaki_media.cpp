// tamaki_media: out-of-process FFmpeg video decoder with a bounded shared
// memory frame ring. Stage 1 of the rendering architecture RFC.
//
// Protocol (line based, UTF-8):
//   stdin : open <path> | play | pause | seek <ms> | rate <float> |
//           loop <0|1> | quit
//   stdout: READY width=.. height=.. stride=.. slots=.. shm=.. hw=.. duration_ms=..
//           ERROR <message>
// Logs go to stderr. The helper is intentionally a separate process so a
// decoder/driver crash cannot take down the Godot editor.

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "media_ring.h"

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/hwcontext.h>
#include <libavutil/imgutils.h>
#include <libavutil/pixdesc.h>
#include <libswscale/swscale.h>
}

#if defined(_WIN32)
#include <windows.h>
#else
#include <csignal>
#include <dlfcn.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

using Clock = std::chrono::steady_clock;

static double now_seconds() {
	return std::chrono::duration<double>(Clock::now().time_since_epoch()).count();
}

static void log_msg(const std::string &msg) {
	std::fprintf(stderr, "[tamaki_media] %s\n", msg.c_str());
	std::fflush(stderr);
}

static void send_line(const std::string &line) {
	std::fputs(line.c_str(), stdout);
	std::fputc('\n', stdout);
	std::fflush(stdout);
}

static std::string trim_ws(const std::string &s) {
	size_t a = 0, b = s.size();
	while (a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r' || s[a] == '\n')) a++;
	while (b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r' || s[b - 1] == '\n')) b--;
	return s.substr(a, b - a);
}

// ---------------------------------------------------------------------------
// Shared memory ring

struct FrameRing {
	TmedRingHeader *hdr = nullptr;
	uint8_t *base = nullptr;
	size_t bytes = 0;
	std::string name;
#if defined(_WIN32)
	HANDLE mapping = nullptr;
#else
	int fd = -1;
#endif
	uint64_t seq = 0;

	bool create(uint32_t width, uint32_t height, const std::string &shm_name) {
		name = shm_name;
		uint32_t stride = tmed_slot_stride(width, height);
		uint32_t offset = tmed_data_offset();
		bytes = static_cast<size_t>(offset) + static_cast<size_t>(stride) * TMED_SLOT_COUNT;
#if defined(_WIN32)
		std::wstring wname(shm_name.begin(), shm_name.end());
		mapping = CreateFileMappingW(INVALID_HANDLE_VALUE, nullptr, PAGE_READWRITE,
				static_cast<DWORD>(bytes >> 32), static_cast<DWORD>(bytes & 0xffffffffu), wname.c_str());
		if (!mapping) return false;
		base = static_cast<uint8_t *>(MapViewOfFile(mapping, FILE_MAP_ALL_ACCESS, 0, 0, bytes));
		if (!base) {
			CloseHandle(mapping);
			mapping = nullptr;
			return false;
		}
#else
		fd = shm_open(shm_name.c_str(), O_CREAT | O_EXCL | O_RDWR, 0600);
		if (fd < 0) return false;
		if (ftruncate(fd, static_cast<off_t>(bytes)) != 0) {
			close(fd);
			shm_unlink(shm_name.c_str());
			fd = -1;
			return false;
		}
		void *p = mmap(nullptr, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
		if (p == MAP_FAILED) {
			close(fd);
			shm_unlink(shm_name.c_str());
			fd = -1;
			return false;
		}
		base = static_cast<uint8_t *>(p);
#endif
		std::memset(base, 0, bytes);
		hdr = reinterpret_cast<TmedRingHeader *>(base);
		hdr->magic = TMED_MAGIC;
		hdr->version = TMED_VERSION;
		hdr->header_size = static_cast<uint32_t>(sizeof(TmedRingHeader));
		hdr->data_offset = offset;
		hdr->width = width;
		hdr->height = height;
		hdr->slot_count = TMED_SLOT_COUNT;
		hdr->slot_stride = stride;
		hdr->pixel_format = TMED_FORMAT_RGBA8;
		hdr->generation = 1;
		hdr->latest_slot = 0;
		hdr->latest_seq = 0;
		hdr->latest_pts_ms = 0;
		hdr->duration_ms = 0;
		hdr->position_ms = 0;
		for (uint32_t i = 0; i < TMED_SLOT_COUNT; i++) {
			hdr->slots[i].state = TMED_SLOT_EMPTY;
		}
		return true;
	}

	uint8_t *slot_data(uint32_t slot) {
		return base + hdr->data_offset + static_cast<size_t>(slot) * hdr->slot_stride;
	}

	void write_frame(const uint8_t *rgba, uint32_t generation, int64_t pts_ms, bool set_position) {
		seq++;
		uint32_t slot = static_cast<uint32_t>((seq - 1) % hdr->slot_count);
		TmedSlotMeta *meta = &hdr->slots[slot];
		tmed_store_u32(&meta->state, TMED_SLOT_WRITING);
		std::memcpy(slot_data(slot), rgba,
				static_cast<size_t>(hdr->width) * hdr->height * 4u);
		meta->pts_ms = static_cast<uint64_t>(pts_ms);
		meta->generation = generation;
		tmed_store_u64(&meta->seq, seq);
		tmed_store_u32(&meta->state, TMED_SLOT_READY);
		tmed_store_u32(&hdr->latest_slot, slot);
		tmed_store_i64(&hdr->latest_pts_ms, pts_ms);
		tmed_store_u32(&hdr->generation, generation);
		if (set_position) {
			tmed_store_i64(&hdr->position_ms, pts_ms);
		}
		tmed_store_u64(&hdr->latest_seq, seq);
	}

	void set_flags(uint32_t mask, bool on) {
		if (!hdr) return;
		uint32_t cur = tmed_load_u32(&hdr->flags);
		uint32_t next = on ? (cur | mask) : (cur & ~mask);
		if (next != cur) tmed_store_u32(&hdr->flags, next);
	}

	void destroy() {
#if defined(_WIN32)
		if (base) UnmapViewOfFile(base);
		if (mapping) CloseHandle(mapping);
		base = nullptr;
		mapping = nullptr;
#else
		if (base) munmap(base, bytes);
		if (fd >= 0) close(fd);
		if (!name.empty()) shm_unlink(name.c_str());
		base = nullptr;
		fd = -1;
#endif
		hdr = nullptr;
	}
};

// ---------------------------------------------------------------------------
// Decoder

#if defined(__linux__)
// The bundled EIRTeam FFmpeg build has VAAPI compiled without a default
// display factory, so create the VADisplay ourselves via libva-drm and hand it
// to av_hwdevice_ctx_init().
struct TamakiVAAPIDeviceContext {
	void *display;
	unsigned int driver_quirks;
};
struct TamakiVAAPIDevicePriv {
	int drm_fd;
};

static AVBufferRef *create_linux_vaapi_device(std::string &why) {
	static void *va_drm_lib = nullptr;
	static void *va_lib = nullptr;
	static bool symbols_tried = false;
	using GetDisplayDRMFn = void *(*)(int);
	using VaInitializeFn = int (*)(void *, int *, int *);
	static GetDisplayDRMFn get_display_drm = nullptr;
	static VaInitializeFn va_initialize = nullptr;
	if (!symbols_tried) {
		symbols_tried = true;
		va_drm_lib = dlopen("libva-drm.so.2", RTLD_NOW | RTLD_GLOBAL);
		if (!va_drm_lib) va_drm_lib = dlopen("libva-drm.so.1", RTLD_NOW | RTLD_GLOBAL);
		va_lib = dlopen("libva.so.2", RTLD_NOW | RTLD_GLOBAL);
		if (va_drm_lib) get_display_drm = reinterpret_cast<GetDisplayDRMFn>(
				dlsym(va_drm_lib, "vaGetDisplayDRM"));
		if (va_lib) va_initialize = reinterpret_cast<VaInitializeFn>(
				dlsym(va_lib, "vaInitialize"));
	}
	if (!get_display_drm || !va_initialize) {
		why = "libva-drm/libva not loadable";
		return nullptr;
	}
	for (int idx = 128; idx < 136; idx++) {
		std::string node = "/dev/dri/renderD" + std::to_string(idx);
		int fd = open(node.c_str(), O_RDWR);
		if (fd < 0) continue;
		void *display = get_display_drm(fd);
		if (!display) {
			close(fd);
			why = "vaGetDisplayDRM failed for " + node;
			continue;
		}
		int major = 0, minor = 0;
		int vr = va_initialize(display, &major, &minor);
		if (vr != 0) {
			close(fd);
			why = "vaInitialize failed for " + node + " (" + std::to_string(vr) + ")";
			continue;
		}
		AVBufferRef *ref = av_hwdevice_ctx_alloc(AV_HWDEVICE_TYPE_VAAPI);
		if (!ref) {
			close(fd);
			why = "av_hwdevice_ctx_alloc failed";
			return nullptr;
		}
		AVHWDeviceContext *dev_ctx = reinterpret_cast<AVHWDeviceContext *>(ref->data);
		auto *va_ctx = reinterpret_cast<TamakiVAAPIDeviceContext *>(dev_ctx->hwctx);
		va_ctx->display = display;
		auto *priv = static_cast<TamakiVAAPIDevicePriv *>(av_mallocz(sizeof(TamakiVAAPIDevicePriv)));
		if (!priv) {
			av_buffer_unref(&ref);
			close(fd);
			why = "VAAPI private data allocation failed";
			return nullptr;
		}
		priv->drm_fd = fd;
		dev_ctx->user_opaque = priv;
		int ir = av_hwdevice_ctx_init(ref);
		if (ir < 0) {
			av_buffer_unref(&ref);
			char ebuf[AV_ERROR_MAX_STRING_SIZE] = {0};
			av_strerror(ir, ebuf, sizeof(ebuf));
			why = std::string("av_hwdevice_ctx_init failed (") + ebuf + ")";
			continue;
		}
		return ref;
	}
	if (why.empty()) why = "no /dev/dri/renderD* node";
	return nullptr;
}
#endif

static AVPixelFormat get_hw_pix_fmt(AVCodecContext *ctx, const AVPixelFormat *fmts) {
	const void *opaque = ctx->opaque;
	AVPixelFormat want = opaque ? *static_cast<const AVPixelFormat *>(opaque) : AV_PIX_FMT_NONE;
	for (const AVPixelFormat *p = fmts; *p != AV_PIX_FMT_NONE; p++) {
		if (*p == want) return *p;
	}
	return fmts[0];
}

class Decoder {
public:
	AVFormatContext *fmt = nullptr;
	AVCodecContext *ctx = nullptr;
	AVBufferRef *hw_device = nullptr;
	AVPacket *pkt = nullptr;
	AVFrame *frame = nullptr;
	AVFrame *sw_frame = nullptr;
	SwsContext *sws = nullptr;
	int video_stream = -1;
	AVPixelFormat hw_pix_fmt = AV_PIX_FMT_NONE;
	int width = 0;
	int height = 0;
	int64_t duration_ms = 0;
	int64_t start_ms = 0;
	int64_t last_pts_ms = 0;
	bool is_hw = false;
	bool hw_available = false;
	std::string hw_name;
	std::string fallback_reason;
	std::string input_path;

	~Decoder() { close(); }

	void close() {
		if (sws) sws_freeContext(sws);
		sws = nullptr;
		if (frame) av_frame_free(&frame);
		if (sw_frame) av_frame_free(&sw_frame);
		if (pkt) av_packet_free(&pkt);
		if (ctx) avcodec_free_context(&ctx);
		if (hw_device) av_buffer_unref(&hw_device);
		if (fmt) avformat_close_input(&fmt);
		video_stream = -1;
		hw_pix_fmt = AV_PIX_FMT_NONE;
		is_hw = false;
	}

	bool open_format(const std::string &path, std::string &why) {
		input_path = path;
		int ret = avformat_open_input(&fmt, path.c_str(), nullptr, nullptr);
		if (ret < 0) {
			why = "avformat_open_input: " + av_err(ret);
			return false;
		}
		ret = avformat_find_stream_info(fmt, nullptr);
		if (ret < 0) {
			why = "avformat_find_stream_info: " + av_err(ret);
			return false;
		}
		video_stream = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
		if (video_stream < 0) {
			why = "no video stream";
			return false;
		}
		AVStream *st = fmt->streams[video_stream];
		width = st->codecpar->width;
		height = st->codecpar->height;
		if (width <= 0 || height <= 0) {
			why = "invalid video dimensions";
			return false;
		}
		if (st->duration != AV_NOPTS_VALUE && st->duration > 0) {
			duration_ms = av_rescale_q(st->duration, st->time_base, AVRational{1, 1000});
		} else if (fmt->duration != AV_NOPTS_VALUE && fmt->duration > 0) {
			duration_ms = fmt->duration / 1000;
		} else {
			duration_ms = 0;
		}
		if (st->start_time != AV_NOPTS_VALUE) {
			start_ms = av_rescale_q(st->start_time, st->time_base, AVRational{1, 1000});
		} else {
			start_ms = 0;
		}
		return true;
	}

	bool open_decoder(bool try_hw, std::string &why) {
		AVStream *st = fmt->streams[video_stream];
		const AVCodec *codec = avcodec_find_decoder(st->codecpar->codec_id);
		if (!codec) {
			why = "no decoder for codec";
			return false;
		}
		if (try_hw) {
#if defined(__linux__)
			AVHWDeviceType type = AV_HWDEVICE_TYPE_VAAPI;
			hw_name = "vaapi";
#elif defined(_WIN32)
			AVHWDeviceType type = AV_HWDEVICE_TYPE_D3D11VA;
			hw_name = "d3d11va";
#else
			AVHWDeviceType type = AV_HWDEVICE_TYPE_NONE;
			hw_name = "none";
#endif
			if (type == AV_HWDEVICE_TYPE_NONE) {
				why = "no hwaccel on this platform";
			} else {
				int ret = 0;
#if defined(__linux__)
				hw_device = create_linux_vaapi_device(why);
				ret = hw_device ? 0 : -1;
#else
				ret = av_hwdevice_ctx_create(&hw_device, type, nullptr, nullptr, 0);
#endif
				if (ret < 0) {
					if (why.empty()) why = std::string(hw_name) + " device: " + av_err(ret);
				} else {
					const AVCodecHWConfig *cfg = nullptr;
					for (int i = 0;; i++) {
						const AVCodecHWConfig *c = avcodec_get_hw_config(codec, i);
						if (!c) break;
						if ((c->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX) && c->device_type == type) {
							cfg = c;
							break;
						}
					}
					if (!cfg) {
						why = std::string(hw_name) + ": decoder has no hw config";
						av_buffer_unref(&hw_device);
					} else {
						hw_pix_fmt = cfg->pix_fmt;
						is_hw = true;
					}
				}
			}
		} else {
			is_hw = false;
			hw_pix_fmt = AV_PIX_FMT_NONE;
		}
		if (try_hw && !is_hw) {
			if (why.empty()) why = std::string(hw_name) + " init failed";
			return false;
		}
		ctx = avcodec_alloc_context3(codec);
		if (!ctx) {
			why = "avcodec_alloc_context3 failed";
			return false;
		}
		int ret = avcodec_parameters_to_context(ctx, st->codecpar);
		if (ret < 0) {
			why = "avcodec_parameters_to_context: " + av_err(ret);
			return false;
		}
		ctx->pkt_timebase = st->time_base;
		if (is_hw) {
			ctx->hw_device_ctx = av_buffer_ref(hw_device);
			ctx->opaque = &hw_pix_fmt;
			ctx->get_format = get_hw_pix_fmt;
		}
		ret = avcodec_open2(ctx, codec, nullptr);
		if (ret < 0) {
			why = std::string(is_hw ? hw_name + " " : "software ") + "avcodec_open2: " + av_err(ret);
			return false;
		}
		pkt = av_packet_alloc();
		frame = av_frame_alloc();
		sw_frame = av_frame_alloc();
		if (!pkt || !frame || !sw_frame) {
			why = "frame allocation failed";
			return false;
		}
		return true;
	}

	static std::string av_err(int err) {
		char buf[AV_ERROR_MAX_STRING_SIZE] = {0};
		av_strerror(err, buf, sizeof(buf));
		return std::string(buf);
	}

	int64_t pts_of(const AVFrame *f, int64_t fallback) const {
		AVStream *st = fmt ? fmt->streams[video_stream] : nullptr;
		int64_t ts = f->best_effort_timestamp;
		if (ts == AV_NOPTS_VALUE) ts = f->pts;
		if (ts == AV_NOPTS_VALUE || !st) return fallback;
		int64_t ms = av_rescale_q(ts, st->time_base, AVRational{1, 1000});
		ms -= start_ms;
		return ms < 0 ? 0 : ms;
	}

	// Returns 1 on a frame (in *out, owned by decoder), 0 on EOF, -1 on error.
	int next_frame(const AVFrame **out, int64_t &pts_ms, std::string &err) {
		bool sent_drain = false;
		for (;;) {
			if (sw_frame) av_frame_unref(sw_frame);
			if (frame) av_frame_unref(frame);
			int ret = avcodec_receive_frame(ctx, frame);
			if (ret == 0) {
				AVFrame *use = frame;
				if (is_hw && frame->format == hw_pix_fmt) {
					ret = av_hwframe_transfer_data(sw_frame, frame, 0);
					if (ret < 0) {
						err = "av_hwframe_transfer_data: " + av_err(ret);
						return -1;
					}
					sw_frame->pts = frame->pts;
					sw_frame->best_effort_timestamp = frame->best_effort_timestamp;
					use = sw_frame;
				}
				pts_ms = pts_of(use, last_pts_ms);
				if (pts_ms < last_pts_ms) pts_ms = last_pts_ms;
				last_pts_ms = pts_ms;
				*out = use;
				return 1;
			}
			if (ret == AVERROR_EOF) return 0;
			if (ret != AVERROR(EAGAIN)) {
				err = "avcodec_receive_frame: " + av_err(ret);
				return -1;
			}
			if (sent_drain) return 0;
			for (;;) {
				av_packet_unref(pkt);
				int r = av_read_frame(fmt, pkt);
				if (r < 0) {
					if (r == AVERROR_EOF) {
						avcodec_send_packet(ctx, nullptr);
						sent_drain = true;
						break;
					}
					err = "av_read_frame: " + av_err(r);
					return -1;
				}
				if (pkt->stream_index != video_stream) {
					av_packet_unref(pkt);
					continue;
				}
				r = avcodec_send_packet(ctx, pkt);
				av_packet_unref(pkt);
				if (r < 0 && r != AVERROR(EAGAIN)) {
					err = "avcodec_send_packet: " + av_err(r);
					return -1;
				}
				break;
			}
		}
	}

	bool seek_ms(int64_t ms) {
		AVStream *st = fmt->streams[video_stream];
		int64_t target = ms + start_ms;
		int64_t ts = av_rescale_q(target, AVRational{1, 1000}, st->time_base);
		int ret = av_seek_frame(fmt, video_stream, ts, AVSEEK_FLAG_BACKWARD);
		if (ret < 0) {
			// A failed seek should not wedge playback: restart from the beginning.
			ret = av_seek_frame(fmt, video_stream, start_ms, AVSEEK_FLAG_BACKWARD);
		}
		avcodec_flush_buffers(ctx);
		last_pts_ms = 0;
		if (pkt) av_packet_unref(pkt);
		return ret >= 0;
	}

	static inline uint8_t to_u8(float v) {
		if (v < 0.0f) v = 0.0f;
		if (v > 1.0f) v = 1.0f;
		// The legacy EIRTeam GPU shader stores float rgba into rgba8 (round to
		// nearest); nearbyintf matches that conversion for pixel parity.
		long r = std::lrintf(v * 255.0f);
		if (r < 0) r = 0;
		if (r > 255) r = 255;
		return static_cast<uint8_t>(r);
	}

	// Reproduces the legacy EIRTeam.FFmpeg YUV->RGBA shader exactly:
	//   r = y + 1.403*v, g = y - 0.344*u - 0.714*v, b = y + 1.770*u
	// using raw plane values (no limited/full range rescale) and nearest chroma.
	bool convert(const AVFrame *f, uint8_t *out) {
		const int w = f->width;
		const int h = f->height;
		if (w != width || h != height) return false;
		const AVPixelFormat fmt_px = static_cast<AVPixelFormat>(f->format);
		if (fmt_px == AV_PIX_FMT_NV12) {
			const uint8_t *yplane = f->data[0];
			const uint8_t *uvplane = f->data[1];
			const int ystride = f->linesize[0];
			const int uvstride = f->linesize[1];
			for (int y = 0; y < h; y++) {
				const uint8_t *yr = yplane + y * ystride;
				const uint8_t *uvr = uvplane + (y >> 1) * uvstride;
				uint8_t *dst = out + static_cast<size_t>(y) * w * 4u;
				for (int x = 0; x < w; x++) {
					float yf = yr[x] / 255.0f;
					int cx = (x >> 1) * 2;
					float u = uvr[cx] / 255.0f - 0.5f;
					float v = uvr[cx + 1] / 255.0f - 0.5f;
					dst[0] = to_u8(yf + 1.403f * v);
					dst[1] = to_u8(yf - 0.344f * u - 0.714f * v);
					dst[2] = to_u8(yf + 1.770f * u);
					dst[3] = 255;
					dst += 4;
				}
			}
			return true;
		}
		if (fmt_px == AV_PIX_FMT_YUV420P || fmt_px == AV_PIX_FMT_YUVJ420P) {
			const uint8_t *yplane = f->data[0];
			const uint8_t *uplane = f->data[1];
			const uint8_t *vplane = f->data[2];
			const int ystride = f->linesize[0];
			const int ustride = f->linesize[1];
			const int vstride = f->linesize[2];
			for (int y = 0; y < h; y++) {
				const uint8_t *yr = yplane + y * ystride;
				const uint8_t *ur = uplane + (y >> 1) * ustride;
				const uint8_t *vr = vplane + (y >> 1) * vstride;
				uint8_t *dst = out + static_cast<size_t>(y) * w * 4u;
				for (int x = 0; x < w; x++) {
					float yf = yr[x] / 255.0f;
					int cx = x >> 1;
					float u = ur[cx] / 255.0f - 0.5f;
					float v = vr[cx] / 255.0f - 0.5f;
					dst[0] = to_u8(yf + 1.403f * v);
					dst[1] = to_u8(yf - 0.344f * u - 0.714f * v);
					dst[2] = to_u8(yf + 1.770f * u);
					dst[3] = 255;
					dst += 4;
				}
			}
			return true;
		}
		// Rare formats (10-bit, 4:4:4, ...) use swscale as a safe fallback.
		sws = sws_getCachedContext(sws, w, h, fmt_px, w, h, AV_PIX_FMT_RGBA,
				SWS_BILINEAR, nullptr, nullptr, nullptr);
		if (!sws) return false;
		uint8_t *dst_data[4] = {out, nullptr, nullptr, nullptr};
		int dst_linesize[4] = {w * 4, 0, 0, 0};
		int scaled = sws_scale(sws, f->data, f->linesize, 0, h, dst_data, dst_linesize);
		return scaled > 0;
	}

	// Opens format + decoder and validates hw/software by decoding and
	// converting the first frame.
	bool open_validated(const std::string &path, bool try_hw, std::vector<uint8_t> &first_rgba,
			int64_t &first_pts, std::string &why) {
		if (!open_format(path, why)) {
			close();
			return false;
		}
		if (!open_decoder(try_hw, why)) {
			close();
			return false;
		}
		const AVFrame *f = nullptr;
		int r = next_frame(&f, first_pts, why);
		if (r != 1) {
			if (r == 0) why = "no video frames";
			close();
			return false;
		}
		first_rgba.resize(static_cast<size_t>(width) * height * 4u);
		if (!convert(f, first_rgba.data())) {
			const char *pname = av_get_pix_fmt_name(static_cast<AVPixelFormat>(f->format));
			why = std::string("unsupported pixel format ") + (pname ? pname : "?");
			close();
			return false;
		}
		return true;
	}
};

// ---------------------------------------------------------------------------
// Playback state / worker

struct PlaybackState {
	std::mutex m;
	std::condition_variable cv;
	bool quit = false;
	bool paused = true;
	bool loop = false;
	bool eof = false;
	double rate = 1.0;
	int64_t origin_ms = 0;
	double origin_sec = 0.0;
	int64_t frozen_ms = 0;
	bool seek_requested = false;
	int64_t seek_target_ms = 0;
	uint64_t epoch = 0;

	double clock_ms_locked() const {
		if (paused || eof) return static_cast<double>(frozen_ms);
		return static_cast<double>(origin_ms) + (now_seconds() - origin_sec) * 1000.0 * rate;
	}

	int64_t take_position_locked() const {
		return static_cast<int64_t>(std::llround(clock_ms_locked()));
	}

	void reset_clock_locked(int64_t ms) {
		origin_ms = ms;
		origin_sec = now_seconds();
		frozen_ms = ms;
	}
};

class Worker {
public:
	PlaybackState &st;
	Decoder &dec;
	FrameRing &ring;
	uint32_t generation = 1;
	int64_t last_pts = 0;
	std::string error;

	Worker(PlaybackState &s, Decoder &d, FrameRing &r) : st(s), dec(d), ring(r) {}

	void run() {
		AVFrame *pending = av_frame_alloc();
		AVFrame *lookahead = av_frame_alloc();
		bool has_pending = false;
		bool has_lookahead = false;
		int64_t pending_pts = 0;
		int64_t lookahead_pts = 0;
		auto fail = [&](const std::string &msg) {
			error = msg;
			log_msg("decode error: " + msg);
			if (ring.hdr) ring.set_flags(TMED_FLAG_EOF, true);
			send_line("ERROR " + msg);
			std::lock_guard<std::mutex> lk(st.m);
			st.eof = true;
		};
		// Seek and leave the frame at/before target in pending; any decoded
		// frame just after target is kept in lookahead so no frame is dropped.
		auto seek_and_fill = [&](int64_t target) -> bool {
			av_frame_unref(pending);
			av_frame_unref(lookahead);
			has_pending = false;
			has_lookahead = false;
			dec.seek_ms(target);
			for (;;) {
				const AVFrame *f = nullptr;
				int64_t pts = 0;
				std::string err;
				int r = dec.next_frame(&f, pts, err);
				if (r < 0) {
					fail(err);
					return false;
				}
				if (r == 0) {
					// Target at/after EOF: keep the last decoded frame before EOF.
					if (has_lookahead) {
						av_frame_move_ref(pending, lookahead);
						pending_pts = lookahead_pts;
						has_pending = true;
						has_lookahead = false;
					}
					return has_pending;
				}
				if (pts >= target) {
					// Match gdffmpeg seeks: show the first frame at/after the target.
					av_frame_unref(pending);
					av_frame_ref(pending, f);
					pending_pts = pts;
					has_pending = true;
					return true;
				}
				av_frame_unref(lookahead);
				av_frame_ref(lookahead, f);
				lookahead_pts = pts;
				has_lookahead = true;
			}
		};
		for (;;) {
			std::unique_lock<std::mutex> lk(st.m);
			if (st.quit) break;
			if (st.seek_requested) {
				int64_t target = st.seek_target_ms;
				st.seek_requested = false;
				st.eof = false;
				ring.set_flags(TMED_FLAG_EOF, false);
				generation++;
				st.reset_clock_locked(target);
				st.epoch++;
				bool was_paused = st.paused;
				lk.unlock();
				ring.set_flags(TMED_FLAG_PAUSED, was_paused);
				tmed_store_i64(&ring.hdr->position_ms, target);
				ring.set_flags(TMED_FLAG_EOF, false);
				tmed_store_u32(&ring.hdr->generation, generation);
				bool got = seek_and_fill(target);
				if (got) {
					std::vector<uint8_t> rgba(static_cast<size_t>(ring.hdr->width) * ring.hdr->height * 4u);
					if (dec.convert(pending, rgba.data())) {
						ring.write_frame(rgba.data(), generation, pending_pts, !was_paused);
						last_pts = pending_pts;
					}
				}
				lk.lock();
				if (!was_paused && !got && !st.eof) {
					// seek reached EOF
				}
				continue;
			}
			if (st.eof) {
				st.cv.wait(lk, [&] {
					return st.quit || st.seek_requested || st.loop;
				});
				if (st.loop && !st.seek_requested && !st.quit) {
					st.eof = false;
					st.seek_requested = true;
					st.seek_target_ms = 0;
					st.reset_clock_locked(0);
					ring.set_flags(TMED_FLAG_EOF, false);
				}
				continue;
			}
			if (st.paused) {
				st.cv.wait(lk, [&] {
					return st.quit || st.seek_requested || !st.paused;
				});
				continue;
			}
			// Playing: make sure we have the next frame.
			if (!has_pending) {
				int status = 0;
				std::string decode_err;
				av_frame_unref(pending);
				if (has_lookahead) {
					av_frame_move_ref(pending, lookahead);
					pending_pts = lookahead_pts;
					has_lookahead = false;
					status = 1;
				} else {
					lk.unlock();
					const AVFrame *f = nullptr;
					int64_t pts = 0;
					int r = dec.next_frame(&f, pts, decode_err);
					if (r == 1) {
						av_frame_ref(pending, f);
						pending_pts = pts;
						status = 1;
					} else if (r == 0) {
						status = 0;
					} else {
						status = -1;
					}
					lk.lock();
				}
				if (status == 1) {
					has_pending = true;
				} else if (status == 0) {
					// EOF: freeze at end unless looping.
					if (dec.duration_ms > 0) st.frozen_ms = dec.duration_ms;
					else st.frozen_ms = st.take_position_locked();
					if (st.loop) {
						st.eof = false;
						st.seek_requested = true;
						st.seek_target_ms = 0;
						st.reset_clock_locked(0);
					} else {
						st.eof = true;
						ring.set_flags(TMED_FLAG_EOF, true);
						tmed_store_i64(&ring.hdr->position_ms, st.frozen_ms);
					}
				} else {
					lk.unlock();
					fail(decode_err);
					lk.lock();
					break;
				}
				continue;
			}
			// Have a pending frame; pace it against the playback clock.
			double pos_now = st.clock_ms_locked();
			double rate = st.rate > 0.01 ? st.rate : 1.0;
			double due_delay_ms = (static_cast<double>(pending_pts) - pos_now) / rate;
			if (due_delay_ms > 1.0) {
				uint64_t ep = st.epoch;
				auto deadline = Clock::now() + std::chrono::microseconds(
						static_cast<int64_t>(due_delay_ms * 1000.0));
				st.cv.wait_until(lk, deadline, [&] {
					return st.quit || st.seek_requested || st.paused || st.epoch != ep || st.rate != rate;
				});
				continue;
			}
			if (pos_now - static_cast<double>(pending_pts) > 150.0) {
				// Too far behind: drop to catch up, bounded by ring size.
				has_pending = false;
				av_frame_unref(pending);
				continue;
			}
			lk.unlock();
			std::vector<uint8_t> rgba(static_cast<size_t>(ring.hdr->width) * ring.hdr->height * 4u);
			if (!dec.convert(pending, rgba.data())) {
				fail("convert failed");
				lk.lock();
				break;
			}
			ring.write_frame(rgba.data(), generation, pending_pts, true);
			last_pts = pending_pts;
			lk.lock();
			has_pending = false;
			av_frame_unref(pending);
		}
		av_frame_free(&pending);
		av_frame_free(&lookahead);
	}
};

// ---------------------------------------------------------------------------
// Helper process state

struct Helper {
	PlaybackState state;
	std::unique_ptr<Decoder> decoder;
	FrameRing ring;
	std::unique_ptr<Worker> worker;
	std::thread worker_thread;
	bool opened = false;
	bool force_software = false;
	uint32_t shm_counter = 0;
	int64_t duration_ms = 0;

	bool open_video(const std::string &path, std::string &err) {
		close_video();
		uint32_t generation_base = 1;
		Decoder *dec = nullptr;
		std::vector<uint8_t> first_rgba;
		int64_t first_pts = 0;
		std::string hw_reason;

		auto attempt = [&](bool try_hw) -> bool {
			auto d = std::make_unique<Decoder>();
			std::string why;
			if (!d->open_validated(path, try_hw, first_rgba, first_pts, why)) {
				hw_reason = why;
				d->close();
				return false;
			}
			dec = d.release();
			decoder.reset(dec);
			return true;
		};

		bool hw_ok = false;
		if (!force_software) {
			hw_ok = attempt(true);
			if (!hw_ok) {
				std::string msg = "hwaccel " + (decoder && !decoder->hw_name.empty() ? decoder->hw_name : std::string("auto"));
#if defined(__linux__)
				msg = "hwaccel vaapi unavailable (" + hw_reason + "); fallback=software";
#elif defined(_WIN32)
				msg = "hwaccel d3d11va unavailable (" + hw_reason + "); fallback=software";
#else
				msg = "hwaccel unavailable (" + hw_reason + "); fallback=software";
#endif
				log_msg(msg);
			}
		}
		if (!hw_ok) {
			if (!attempt(false)) {
				err = "software decode failed: " + hw_reason;
				return false;
			}
			log_msg("decode backend=software path=" + path);
		} else {
#if defined(__linux__)
			log_msg("hwaccel=vaapi active path=" + path);
#elif defined(_WIN32)
			log_msg("hwaccel=d3d11va active path=" + path);
#else
			log_msg("hwaccel=active path=" + path);
#endif
		}
		decoder->fallback_reason = hw_reason;
		if (decoder->width > 0) {
			const char *pname = av_get_pix_fmt_name(static_cast<AVPixelFormat>(
					decoder->sw_frame ? decoder->sw_frame->format : 0));
			log_msg("decode backend=" + std::string(decoder->is_hw ? decoder->hw_name : "software") + " " +
					std::to_string(decoder->width) + "x" + std::to_string(decoder->height) +
					" pix_fmt=" + (pname ? std::string(pname) : std::string("?")));
		}
		duration_ms = decoder->duration_ms;

		shm_counter++;
		std::string shm_name;
#if defined(_WIN32)
		shm_name = "Local\\tamaki_media_" + std::to_string(GetCurrentProcessId()) + "_" + std::to_string(shm_counter);
#else
		shm_name = "/tamaki_media_" + std::to_string(getpid()) + "_" + std::to_string(shm_counter);
#endif
		if (!ring.create(static_cast<uint32_t>(decoder->width), static_cast<uint32_t>(decoder->height), shm_name)) {
			err = "shared memory creation failed";
			decoder->close();
			decoder.reset();
			return false;
		}
		ring.hdr->duration_ms = static_cast<uint64_t>(std::max<int64_t>(0, duration_ms));
		ring.hdr->flags = 0;
		if (decoder->is_hw) ring.hdr->flags |= TMED_FLAG_HW;
		ring.hdr->flags |= TMED_FLAG_PAUSED;
		tmed_store_i64(&ring.hdr->position_ms, first_pts);
		ring.seq = 0;
		ring.write_frame(first_rgba.data(), generation_base, first_pts, true);
		ring.hdr->generation = generation_base;

		{
			std::lock_guard<std::mutex> lk(state.m);
			state.quit = false;
			state.paused = true;
			state.loop = false;
			state.eof = false;
			state.rate = 1.0;
			state.origin_ms = first_pts;
			state.frozen_ms = first_pts;
			state.origin_sec = now_seconds();
			state.seek_requested = false;
			state.seek_target_ms = 0;
			state.epoch = 0;
		}
		worker = std::make_unique<Worker>(state, *decoder, ring);
		worker->generation = generation_base;
		worker->last_pts = first_pts;
		worker_thread = std::thread([this] { worker->run(); });
		opened = true;
		send_line("READY width=" + std::to_string(decoder->width) + " height=" + std::to_string(decoder->height) +
				" stride=" + std::to_string(ring.hdr->slot_stride) + " slots=" + std::to_string(TMED_SLOT_COUNT) +
				" shm=" + shm_name + " hw=" + std::string(decoder->is_hw ? decoder->hw_name : "software") +
				" duration_ms=" + std::to_string(duration_ms) +
				" data_offset=" + std::to_string(ring.hdr->data_offset));
		log_msg("ready " + std::to_string(decoder->width) + "x" + std::to_string(decoder->height) +
				" backend=" + (decoder->is_hw ? decoder->hw_name : "software") +
				" duration_ms=" + std::to_string(duration_ms));
		return true;
	}

	void close_video() {
		if (worker_thread.joinable()) {
			{
				std::lock_guard<std::mutex> lk(state.m);
				state.quit = true;
				state.cv.notify_all();
			}
			worker_thread.join();
		}
		worker.reset();
		if (opened) {
			ring.destroy();
			opened = false;
		}
		decoder.reset();
	}
};

int main(int argc, char **argv) {
#if defined(_WIN32)
	SetConsoleOutputCP(CP_UTF8);
#else
	std::signal(SIGPIPE, SIG_IGN);
#endif
	Helper helper;
	for (int i = 1; i < argc; i++) {
		std::string arg = argv[i];
		if (arg == "--software" || arg == "--force-software") helper.force_software = true;
	}
	if (const char *env = std::getenv("TAMAKI_MEDIA_SOFTWARE")) {
		if (env[0] == '1' || env[0] == 'y' || env[0] == 'Y' || env[0] == 't' || env[0] == 'T') {
			helper.force_software = true;
		}
	}
	log_msg(std::string("starting software_forced=") + (helper.force_software ? "1" : "0"));

	std::string line;
	while (std::getline(std::cin, line)) {
		line = trim_ws(line);
		if (line.empty()) continue;
		if (line == "quit") {
			break;
		} else if (line == "play") {
			std::lock_guard<std::mutex> lk(helper.state.m);
			if (!helper.opened) continue;
			if (helper.state.paused) {
				helper.state.paused = false;
				helper.state.eof = false;
				helper.state.origin_ms = helper.state.frozen_ms;
				helper.state.origin_sec = now_seconds();
			}
			helper.state.epoch++;
			helper.ring.set_flags(TMED_FLAG_PAUSED, false);
			helper.ring.set_flags(TMED_FLAG_EOF, false);
			helper.state.cv.notify_all();
		} else if (line == "pause") {
			std::lock_guard<std::mutex> lk(helper.state.m);
			if (!helper.opened) continue;
			if (!helper.state.paused) {
				helper.state.frozen_ms = helper.state.take_position_locked();
				helper.state.paused = true;
			}
			helper.state.epoch++;
			helper.ring.set_flags(TMED_FLAG_PAUSED, true);
			tmed_store_i64(&helper.ring.hdr->position_ms, helper.state.frozen_ms);
			helper.state.cv.notify_all();
		} else if (line.rfind("seek ", 0) == 0) {
			int64_t target = 0;
			try {
				target = static_cast<int64_t>(std::llround(std::stod(line.substr(5))));
			} catch (...) {
				continue;
			}
			target = std::max<int64_t>(0, target);
			if (helper.duration_ms > 0) target = std::min(target, helper.duration_ms);
			{
				std::lock_guard<std::mutex> lk(helper.state.m);
				if (!helper.opened) continue;
				helper.state.seek_requested = true;
				helper.state.seek_target_ms = target;
				helper.state.eof = false;
				helper.state.frozen_ms = target;
				helper.state.epoch++;
				helper.ring.set_flags(TMED_FLAG_EOF, false);
				helper.ring.set_flags(TMED_FLAG_PAUSED, helper.state.paused);
				tmed_store_i64(&helper.ring.hdr->position_ms, target);
				helper.state.cv.notify_all();
			}
		} else if (line.rfind("rate ", 0) == 0) {
			double r = 1.0;
			try {
				r = std::stod(line.substr(5));
			} catch (...) {
				continue;
			}
			if (!(r > 0.0)) r = 0.1;
			if (r > 4.0) r = 4.0;
			{
				std::lock_guard<std::mutex> lk(helper.state.m);
				if (!helper.opened) continue;
				if (!helper.state.paused) {
					helper.state.frozen_ms = helper.state.take_position_locked();
					helper.state.origin_ms = helper.state.frozen_ms;
					helper.state.origin_sec = now_seconds();
				}
				helper.state.rate = r;
				helper.state.epoch++;
				helper.state.cv.notify_all();
			}
		} else if (line.rfind("loop ", 0) == 0) {
			bool on = line.substr(5) == "1" || line.substr(5) == "true";
			{
				std::lock_guard<std::mutex> lk(helper.state.m);
				if (!helper.opened) continue;
				helper.state.loop = on;
				helper.ring.set_flags(TMED_FLAG_LOOP, on);
				helper.state.epoch++;
				helper.state.cv.notify_all();
			}
		} else if (line.rfind("open ", 0) == 0) {
			std::string path = trim_ws(line.substr(5));
			std::string err;
			if (!helper.open_video(path, err)) {
				send_line("ERROR " + err);
				log_msg("open failed: " + err);
			}
		}
	}
	{
		std::lock_guard<std::mutex> lk(helper.state.m);
		helper.state.quit = true;
		helper.state.cv.notify_all();
	}
	helper.close_video();
	return 0;
}
