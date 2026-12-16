#include "tamaki_hitmix.h"

#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <memory>

using namespace godot;

namespace {

constexpr int NOW_RING = 128;
constexpr int SCHED_RING = 1024;
constexpr int PER_SAMPLE = 6;
// 效果链：set_lowpass 的 cutoff 用 15ms 线性斜坡；duck 的包络自己按进入/恢复时长插值。
constexpr float LOWPASS_SMOOTH_SEC = 0.015f;
constexpr int EFFECTS_CONTROL_SAMPLES = 16;
// 与 core/audio_mix.gd 的 LIMITER_LOOKAHEAD_MS 保持一致：混音输出比 playhead 晚这么多。
constexpr double LIMITER_LOOKAHEAD_SEC = 0.005;
constexpr float LIMITER_CEILING_DB = -0.3f;
// tempo（WSOLA）：30ms 窗、15ms 合成跳距、10ms 搜索半径、4× 抽取做 NCC。
// 参数来自 /tmp/opencode/tempo 的扫描；rate==1 时不进入这条路径。
constexpr double WSOLA_WIN_SEC = 0.030;
constexpr double WSOLA_SEARCH_SEC = 0.010;
constexpr int WSOLA_DECIM = 4;

using hitmix::Bank;
using hitmix::Event;
using hitmix::Layer;
using hitmix::Sample;
using hitmix::Voice;

// 主线程持有 Layer，避免 playback 在音频线程析构时释放 PCM/ring。
std::vector<std::shared_ptr<hitmix::Layer>> g_layer_keepalive;
// 流式环只换不删：音频线程拿着裸指针，主线程换环后旧环留在这里直到进程结束（每个 ≤2MB）。
std::vector<std::unique_ptr<hitmix::MusicRing>> g_ring_keepalive;

constexpr double M_PI_CONST = 3.14159265358979323846;

// 1024 点 radix-2 FFT 的位反转与旋转因子；Hann 窗单独存（相干增益 0.5）。
struct FftTables {
	int rev[hitmix::FFT_SIZE];
	float cos_t[hitmix::FFT_SIZE / 2];
	float sin_t[hitmix::FFT_SIZE / 2];
	float hann[hitmix::FFT_SIZE];
	FftTables() {
		const int n = hitmix::FFT_SIZE;
		int bits = 0;
		while ((1 << bits) < n) {
			bits++;
		}
		for (int i = 0; i < n; i++) {
			int r = 0;
			for (int b = 0; b < bits; b++) {
				r |= ((i >> b) & 1) << (bits - 1 - b);
			}
			rev[i] = r;
			hann[i] = 0.5f - 0.5f * std::cos(2.0f * (float)M_PI_CONST * (float)i / (float)(n - 1));
		}
		for (int k = 0; k < n / 2; k++) {
			const double a = 2.0 * M_PI_CONST * (double)k / (double)n;
			cos_t[k] = (float)std::cos(a);
			sin_t[k] = (float)std::sin(a);
		}
	}
};

const FftTables &fft_tables() {
	static const FftTables tables;
	return tables;
}

// 原地 FFT（已做位反转）；输入是加窗后的实数序列，im 初始为 0。
void fft_1024(float *re, float *im) {
	const FftTables &t = fft_tables();
	constexpr int N = hitmix::FFT_SIZE;
	for (int i = 0; i < N; i++) {
		const int j = t.rev[i];
		if (i < j) {
			std::swap(re[i], re[j]);
			std::swap(im[i], im[j]);
		}
	}
	for (int len = 2; len <= N; len <<= 1) {
		const int half = len >> 1;
		const int step = N / len;
		for (int i = 0; i < N; i += len) {
			for (int j = 0; j < half; j++) {
				const float wr = t.cos_t[j * step];
				const float wi = -t.sin_t[j * step];
				const int a = i + j;
				const int b = a + half;
				const float xr = re[b] * wr - im[b] * wi;
				const float xi = re[b] * wi + im[b] * wr;
				re[b] = re[a] - xr;
				im[b] = im[a] - xi;
				re[a] += xr;
				im[a] += xi;
			}
		}
	}
}

// 0.9 以下保持线性（正常音量音色不变），以上用 tanh 软拐点渐近到 1.0，避免硬削产生方波谐波。
inline float soft_limit(float p_x) {
	constexpr float KNEE = 0.9f;
	constexpr float RANGE = 1.0f - KNEE;
	const float a = std::fabs(p_x);
	if (a <= KNEE) {
		return p_x;
	}
	return std::copysign(KNEE + RANGE * std::tanh((a - KNEE) / RANGE), p_x);
}

// RBJ cookbook 二阶低通（Q 形式），系数已按 a0 归一。cutoff 夹在 [10, nyquist]。
inline void lowpass_coeffs(double p_cutoff, double p_q, double p_rate,
		float &r_b0, float &r_b1, float &r_b2, float &r_a1, float &r_a2) {
	const double c = std::clamp(p_cutoff, 10.0, std::max(10.0, p_rate * 0.5 - 1.0));
	const double w0 = 2.0 * M_PI_CONST * c / p_rate;
	const double cw = std::cos(w0);
	const double alpha = std::sin(w0) / (2.0 * std::max(0.05, p_q));
	const double a0 = 1.0 + alpha;
	r_b0 = (float)(((1.0 - cw) * 0.5) / a0);
	r_b1 = (float)((1.0 - cw) / a0);
	r_b2 = r_b0;
	r_a1 = (float)((-2.0 * cw) / a0);
	r_a2 = (float)((1.0 - alpha) / a0);
}

inline void ring_push(std::atomic<uint32_t> &head, std::atomic<uint32_t> &tail, Event *ring, int size, const Event &event) {
	const uint32_t h = head.load(std::memory_order_relaxed);
	const uint32_t t = tail.load(std::memory_order_acquire);
	if (h - t >= (uint32_t)size) {
		return; // full: drop rather than block the main thread
	}
	ring[h % size] = event;
	head.store(h + 1, std::memory_order_release);
}

} // namespace

void TamakiHitStream::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_layer_id"), &TamakiHitStream::get_layer_id);
	ClassDB::bind_method(D_METHOD("get_live_bank_count"), &TamakiHitStream::get_live_bank_count);
	ClassDB::bind_method(D_METHOD("set_length", "seconds"), &TamakiHitStream::set_length);
	ClassDB::bind_method(D_METHOD("set_sample", "sample_id", "pcm", "rate"), &TamakiHitStream::set_sample);
	ClassDB::bind_method(D_METHOD("cut_sample", "sample_id"), &TamakiHitStream::cut_sample);
	ClassDB::bind_method(D_METHOD("clear_scheduled_hits"), &TamakiHitStream::clear_scheduled_hits);
	ClassDB::bind_method(D_METHOD("push_hit", "sample_id", "pitch", "gain", "pan"), &TamakiHitStream::push_hit, DEFVAL(0.0f));
	ClassDB::bind_method(D_METHOD("push_hit_at", "sample_id", "at_sec", "pitch", "gain", "pan"), &TamakiHitStream::push_hit_at, DEFVAL(0.0f));
	ClassDB::bind_method(D_METHOD("reset_at", "sec"), &TamakiHitStream::reset_at);
	ClassDB::bind_method(D_METHOD("set_music", "pcm", "rate"), &TamakiHitStream::set_music);
	ClassDB::bind_method(D_METHOD("clear_music"), &TamakiHitStream::clear_music);
	ClassDB::bind_method(D_METHOD("get_music_seconds"), &TamakiHitStream::get_music_seconds);
	ClassDB::bind_method(D_METHOD("set_music_stream", "rate", "seconds"), &TamakiHitStream::set_music_stream);
	ClassDB::bind_method(D_METHOD("push_music_pcm", "pcm", "generation"), &TamakiHitStream::push_music_pcm);
	ClassDB::bind_method(D_METHOD("end_music_stream", "generation"), &TamakiHitStream::end_music_stream);
	ClassDB::bind_method(D_METHOD("reset_music_stream"), &TamakiHitStream::reset_music_stream);
	ClassDB::bind_method(D_METHOD("clear_music_stream"), &TamakiHitStream::clear_music_stream);
	ClassDB::bind_method(D_METHOD("get_music_stream_generation"), &TamakiHitStream::get_music_stream_generation);
	ClassDB::bind_method(D_METHOD("get_music_resident_bytes"), &TamakiHitStream::get_music_resident_bytes);
	ClassDB::bind_method(D_METHOD("get_music_buffered_frames"), &TamakiHitStream::get_music_buffered_frames);
}

void TamakiHitPlayback::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_playhead_frames"), &TamakiHitPlayback::get_playhead_frames);
	ClassDB::bind_method(D_METHOD("get_mix_frames"), &TamakiHitPlayback::get_mix_frames);
	ClassDB::bind_method(D_METHOD("get_mix_blocks"), &TamakiHitPlayback::get_mix_blocks);
	ClassDB::bind_method(D_METHOD("get_last_block_frames"), &TamakiHitPlayback::get_last_block_frames);
	ClassDB::bind_method(D_METHOD("get_max_block_gap_ms"), &TamakiHitPlayback::get_max_block_gap_ms);
	ClassDB::bind_method(D_METHOD("set_gains", "music", "sfx"), &TamakiHitPlayback::set_gains);
	ClassDB::bind_method(D_METHOD("start_offline", "from_sec"), &TamakiHitPlayback::start_offline);
	ClassDB::bind_method(D_METHOD("render_offline", "frames", "rate"), &TamakiHitPlayback::render_offline, DEFVAL(1.0f));
	ClassDB::bind_method(D_METHOD("get_music_underruns"), &TamakiHitPlayback::get_music_underruns);
	ClassDB::bind_method(D_METHOD("get_amplitudes"), &TamakiHitPlayback::get_amplitudes);
	ClassDB::bind_method(D_METHOD("set_limiter_release", "release_ms"), &TamakiHitPlayback::set_limiter_release);
	ClassDB::bind_method(D_METHOD("get_limiter_lookahead_ms"), &TamakiHitPlayback::get_limiter_lookahead_ms);
	ClassDB::bind_method(D_METHOD("set_lowpass", "cutoff_hz", "q"), &TamakiHitPlayback::set_lowpass, DEFVAL(0.7071f));
	ClassDB::bind_method(D_METHOD("get_lowpass_cutoff"), &TamakiHitPlayback::get_lowpass_cutoff);
	ClassDB::bind_method(D_METHOD("duck", "volume_scale", "cutoff_hz", "attack_ms", "release_ms"), &TamakiHitPlayback::duck);
	ClassDB::bind_method(D_METHOD("unduck", "release_ms"), &TamakiHitPlayback::unduck);
	ClassDB::bind_method(D_METHOD("get_duck_volume"), &TamakiHitPlayback::get_duck_volume);
}

void TamakiHitPlayback::set_layer(hitmix::Layer *p_layer, float p_mix_rate, double p_length) {
	layer = p_layer;
	mix_rate = std::max(1.0f, p_mix_rate);
	length_sec = p_length;
	reset_analysis();
	alloc_wsola();
	reset_wsola();
}

// 只在主线程（set_layer / 实例化）分配；之后 reset 只清零，不在音频回调里分配。
void TamakiHitPlayback::alloc_wsola() {
	hitmix::WsolaState &s = ws;
	const double sr = (double)mix_rate;
	s.w = std::max(16, (int)llround(WSOLA_WIN_SEC * sr));
	s.h = s.w / 2;
	s.r = std::max(1, (int)llround(WSOLA_SEARCH_SEC * sr));
	s.decim = WSOLA_DECIM;
	// 需要保留 [nominal - (H+2R), nominal + W + R] 的源历史；2W+4R 留足余量。
	// 历史环取 2 的幂，读路径用掩码代替整数取模（搜索每帧要读上万次）。
	int need = 2 * s.w + 4 * s.r + 64;
	s.hist_len = 1;
	while (s.hist_len < need) {
		s.hist_len <<= 1;
	}
	s.dec_len = s.hist_len / s.decim;
	s.hist_l.assign((size_t)s.hist_len, 0.0f);
	s.hist_r.assign((size_t)s.hist_len, 0.0f);
	s.hist_mono.assign((size_t)s.hist_len, 0.0f);
	s.dec.assign((size_t)s.dec_len, 0.0f);
	s.ola_l.assign((size_t)s.w, 0.0f);
	s.ola_r.assign((size_t)s.w, 0.0f);
	s.ola_w.assign((size_t)s.w, 0.0f);
	// 周期 Hann：w[j] + w[j+H] == 1，50% 叠加不需要逐样本归一化。
	s.win.resize((size_t)s.w);
	for (int j = 0; j < s.w; j++) {
		s.win[(size_t)j] = (float)(0.5 - 0.5 * std::cos(2.0 * M_PI_CONST * (double)j / (double)s.w));
	}
	s.wcorr.resize((size_t)s.h);
	for (int j = 0; j < s.h; j++) {
		s.wcorr[(size_t)j] = (float)(0.5 - 0.5 * std::cos(2.0 * M_PI_CONST * (double)j / (double)s.h));
	}
	s.allocated = true;
}

// seek / 换曲 / 速率变化：丢弃源历史、OLA 尾和位置；rate=0 表示下个 block 重新激活。
void TamakiHitPlayback::reset_wsola() {
	if (!ws.allocated) {
		alloc_wsola();
	}
	hitmix::WsolaState &s = ws;
	s.rate = 0.0;
	s.pulled = 0;
	s.s_prev = 0;
	s.gen = 0;
	s.delivered = 0;
	s.dec_acc = 0.0f;
	s.dec_count = 0;
	std::fill(s.hist_l.begin(), s.hist_l.end(), 0.0f);
	std::fill(s.hist_r.begin(), s.hist_r.end(), 0.0f);
	std::fill(s.hist_mono.begin(), s.hist_mono.end(), 0.0f);
	std::fill(s.dec.begin(), s.dec.end(), 0.0f);
	std::fill(s.ola_l.begin(), s.ola_l.end(), 0.0f);
	std::fill(s.ola_r.begin(), s.ola_r.end(), 0.0f);
	std::fill(s.ola_w.begin(), s.ola_w.end(), 0.0f);
}

void TamakiHitPlayback::_start(double p_from_pos) {
	playhead.store((int64_t)llround(p_from_pos * mix_rate));
	mixed_frames.store(0);
	active = true;
	offline = false;
	stop_requested.store(false);
	// 声部里的 bank 只在混音线程释放：主线程 reset 可能回收掉音频线程正在用的旧 bank。
	drop_voices.store(true);
	seen_generation = layer ? layer->reset_generation.load() : 1;
	// 主线程只在起播前 set_music；这里拷一份引用，混音线程后续不再持锁。
	std::shared_ptr<const hitmix::Music> snapshot;
	if (layer != nullptr) {
		std::lock_guard<std::mutex> lock(layer->music_mutex);
		snapshot = layer->music;
	}
	music = snapshot;
	music_pos = music ? p_from_pos * (double)music->rate : 0.0;
	// 流式环在下一个 block 重新取（主线程可能刚 seek/换解码位置）。
	ring = nullptr;
	seen_stream_gen = 0;
	ring_pos = 0.0;
	reset_limiter();
	reset_analysis();
	reset_effects();
	reset_wsola();
}

void TamakiHitPlayback::_stop() {
	active = false;
	stop_requested.store(true);
	drop_voices.store(true);
}

void TamakiHitPlayback::drop_voices_now() {
	for (Voice &v : voices) {
		v.active = false;
		v.bank.reset();
	}
}

int64_t TamakiHitPlayback::get_playhead_frames() const {
	return mixed_frames.load(std::memory_order_relaxed);
}

int64_t TamakiHitPlayback::get_mix_frames() const {
	return mixed_frames.load(std::memory_order_relaxed);
}

int64_t TamakiHitPlayback::get_mix_blocks() const {
	return mix_blocks.load(std::memory_order_relaxed);
}

int32_t TamakiHitPlayback::get_last_block_frames() const {
	return last_block_frames.load(std::memory_order_relaxed);
}

double TamakiHitPlayback::get_max_block_gap_ms() const {
	return (double)max_block_gap_ns.load(std::memory_order_relaxed) / 1000000.0;
}

void TamakiHitPlayback::set_gains(float p_music, float p_sfx) {
	music_gain.store(std::max(0.0f, p_music), std::memory_order_relaxed);
	sfx_gain.store(std::max(0.0f, p_sfx), std::memory_order_relaxed);
}

// 音乐长度优先：统一流用音乐决定结尾，回退路径仍用 set_length()。
static double playback_length(const std::shared_ptr<const hitmix::Music> &music, double length_sec) {
	if (music != nullptr && music->rate > 0) {
		return (double)music->frames / (double)music->rate;
	}
	return length_sec;
}

bool TamakiHitPlayback::_is_playing() const {
	if (!active) {
		return false;
	}
	const hitmix::MusicRing *r = layer != nullptr ? layer->stream.load(std::memory_order_acquire) : nullptr;
	double length = length_sec;
	if (ring != nullptr && ring->rate > 0 && ring->length_frames > 0) {
		length = (double)ring->length_frames / (double)ring->rate;
	} else if (r != nullptr && r->rate > 0 && r->length_frames > 0) {
		length = (double)r->length_frames / (double)r->rate;
	} else {
		length = playback_length(music, length_sec);
	}
	if (length > 0.0) {
		const double scale = std::max(0.01f, rate_scale.load(std::memory_order_relaxed));
		return (double)playhead.load() / mix_rate < length / (double)scale;
	}
	return true;
}

double TamakiHitPlayback::_get_playback_position() const {
	return (double)playhead.load() / mix_rate;
}

void TamakiHitPlayback::_seek(double p_position) {
	pending_seek.store(std::max<int64_t>(0, (int64_t)llround(p_position * mix_rate)));
}

int32_t TamakiHitPlayback::_mix(AudioFrame *p_buffer, float p_rate_scale, int32_t p_frames) {
	if (p_frames <= 0) {
		return 0;
	}
	rate_scale.store(p_rate_scale, std::memory_order_relaxed);
	std::memset(p_buffer, 0, sizeof(AudioFrame) * p_frames);
	if (drop_voices.exchange(false)) {
		drop_voices_now();
	}
	if (!layer || !active) {
		return 0;
	}

	Layer &l = *layer;
	// 起播后才发现音乐（主线程 set_music 晚于 _start）：在块边界补一次引用。
	if (music == nullptr) {
		std::lock_guard<std::mutex> lock(l.music_mutex);
		if (l.music != nullptr) {
			music = l.music;
			music_pos = ((double)playhead.load() / mix_rate) * (double)music->rate;
		}
	}
	if (stop_requested.exchange(false)) {
		drop_voices_now();
	}
	const uint32_t generation = l.reset_generation.load();
	const int64_t reset = l.reset_seek.exchange(-1);
	if (generation != seen_generation || reset >= 0) {
		seen_generation = generation;
		mixed_frames.store(0);
		if (reset >= 0) {
			const int64_t at = std::max<int64_t>(0, reset);
			playhead.store(at);
			music_pos = music ? ((double)at / mix_rate) * (double)music->rate : 0.0;
		}
		l.now_tail.store(l.now_head.load());
		l.sched_tail.store(l.sched_head.load());
		drop_voices_now();
		reset_limiter();
		reset_analysis();
		reset_effects();
		reset_wsola();
	}
	// 停播/切谱只丢未来的预排事件，保留 now 环：下一次即时打击音不能被吞掉。
	if (l.clear_sched.exchange(false, std::memory_order_acq_rel)) {
		l.sched_tail.store(l.sched_head.load(std::memory_order_acquire),
			std::memory_order_release);
	}

	const int64_t seek = pending_seek.exchange(-1);
	if (seek >= 0) {
		const int64_t at = std::max<int64_t>(0, seek);
		mixed_frames.store(0);
		playhead.store(at);
		music_pos = music ? ((double)at / mix_rate) * (double)music->rate : 0.0;
		l.now_tail.store(l.now_head.load());
		l.sched_tail.store(l.sched_head.load());
		drop_voices_now();
		reset_limiter();
		reset_analysis();
		reset_effects();
		reset_wsola();
	}

	// 流式 BGM：环指针按块取一次。generation 变化说明主线程刚 seek 并重新定位了生产者，
	// 这里只重置小数相位；环里的旧数据由主线程 reset_music_stream() 丢到 head。
	hitmix::MusicRing *r = l.stream.load(std::memory_order_acquire);
	if (r != ring) {
		ring = r;
		ring_pos = 0.0;
		reset_wsola();
	}
	if (ring != nullptr) {
		const uint32_t stream_gen = ring->generation.load(std::memory_order_acquire);
		if (stream_gen != seen_stream_gen) {
			seen_stream_gen = stream_gen;
			ring_pos = 0.0;
			// 解码器换位置（seek / 换曲）：滤波器和 WSOLA 历史都属于上一段信号，必须清。
			reset_effects();
			reset_wsola();
		}
	}

	const double length = (ring != nullptr && ring->rate > 0 && ring->length_frames > 0)
			? (double)ring->length_frames / (double)ring->rate
			: playback_length(music, length_sec);
	// 非 1× 时源 30s 会占 30/rate 输出秒；按输出时长判结尾，否则 0.75× 会提前 25% 截断。
	const double out_length = length / (double)std::max(0.01f, p_rate_scale);
	if (length > 0.0 && (double)playhead.load() / mix_rate >= out_length) {
		drop_voices_now();
		return 0;
	}

	// BGM 先混进同一个 buffer；打击音仍按原速，p_rate_scale 只作用于音乐。
	const float mgain = music_gain.load(std::memory_order_relaxed);
	if (ring != nullptr) {
		mix_stream(p_buffer, p_frames, p_rate_scale);
	} else if (music != nullptr && mgain > 0.0f && music->frames > 0) {
		const double mstep = ((double)music->rate / (double)mix_rate)
				* (double)std::max(0.01f, p_rate_scale);
		const int64_t mframes = music->frames;
		const float scale = mgain * (1.0f / 32768.0f);
		double pos = music_pos;
		for (int32_t i = 0; i < p_frames; i++) {
			const int64_t idx = (int64_t)pos;
			if (idx >= mframes) {
				break;
			}
			if (idx >= 0) {
				const int16_t *p0 = music->pcm.data() + idx * 2;
				const int16_t *p1 = music->pcm.data()
						+ (idx + 1 < mframes ? idx + 1 : idx) * 2;
				const float frac = (float)(pos - (double)idx);
				p_buffer[i].left += (p0[0] + (p1[0] - p0[0]) * frac) * scale;
				p_buffer[i].right += (p0[1] + (p1[1] - p0[1]) * frac) * scale;
			}
			pos += mstep;
		}
		music_pos = pos;
	}
	// 当块有 BGM 才启用 Master 限幅；legacy 的纯打击音流保持原样（不加延迟）。
	const float hgain = sfx_gain.load(std::memory_order_relaxed);

	// 每个 block 只取一次 bank 引用：换 bank 时旧采样仍由各声部自己的 shared_ptr 保活。
	std::shared_ptr<const Bank> bank;
	{
		std::lock_guard<std::mutex> lock(l.bank_mutex);
		bank = l.bank;
	}
	const int64_t block_start = playhead.load();
	const int64_t block_end = block_start + p_frames;

	auto spawn = [&](const Event &e) {
		if (e.cut) {
			for (Voice &v : voices) {
				if (v.active && v.sample_id == e.sample_id) {
					v.active = false;
					v.bank.reset();
				}
			}
			return;
		}
		if (bank == nullptr || e.sample_id < 0 || e.sample_id >= hitmix::MAX_SAMPLES) {
			return;
		}
		const Sample &s = bank->samples[e.sample_id];
		if (!s.valid || s.frames <= 0 || e.pitch <= 0.0f) {
			return;
		}
		const double step = ((double)s.rate / (double)mix_rate) * (double)e.pitch;
		if (step <= 0.0) {
			return;
		}
		int64_t start = e.target < 0 ? block_start : e.target;
		double offset = 0.0;
		if (start < block_start) {
			// 迟到的事件按源采样位置跳过已经过去的部分，不能用输出帧当源帧。
			offset = (double)(block_start - start) * step;
			start = block_start;
		}
		if (offset >= (double)s.frames) {
			return;
		}

		int same = 0;
		int free_slot = -1;
		int oldest_same = -1;
		int oldest_any = -1;
		for (int i = 0; i < hitmix::MAX_VOICES; i++) {
			Voice &v = voices[i];
			if (!v.active) {
				if (free_slot < 0) {
					free_slot = i;
				}
				continue;
			}
			if (v.sample_id == e.sample_id) {
				same++;
				if (oldest_same < 0 || v.start_frame < voices[oldest_same].start_frame) {
					oldest_same = i;
				}
			}
			if (oldest_any < 0 || v.start_frame < voices[oldest_any].start_frame) {
				oldest_any = i;
			}
		}
		if (same >= PER_SAMPLE) {
			free_slot = oldest_same;
		} else if (free_slot < 0) {
			free_slot = oldest_any;
		}
		if (free_slot < 0) {
			return;
		}

		Voice &v = voices[free_slot];
		v.active = true;
		v.sample_id = e.sample_id;
		v.start_frame = start;
		v.pos = offset;
		// 等功率声像；pan=0 时两个系数都是 1.0，和没有 pan 的旧路径逐位相同。
		const float pan = std::clamp(e.pan, -1.0f, 1.0f);
		v.gain_left = e.gain * std::sqrt(1.0f - pan);
		v.gain_right = e.gain * std::sqrt(1.0f + pan);
		v.step = step;
		v.bank = bank;
	};

	uint32_t tail = l.now_tail.load(std::memory_order_relaxed);
	const uint32_t now_head = l.now_head.load(std::memory_order_acquire);
	while (tail != now_head) {
		spawn(l.now[tail % NOW_RING]);
		tail++;
	}
	l.now_tail.store(tail, std::memory_order_release);

	tail = l.sched_tail.load(std::memory_order_relaxed);
	const uint32_t sched_head = l.sched_head.load(std::memory_order_acquire);
	while (tail != sched_head) {
		const Event &e = l.sched[tail % SCHED_RING];
		if (e.target > block_end) {
			break;
		}
		spawn(e);
		tail++;
	}
	l.sched_tail.store(tail, std::memory_order_release);

	for (Voice &v : voices) {
		if (!v.active || v.bank == nullptr) {
			continue;
		}
		const Sample &s = v.bank->samples[v.sample_id];
		if (!s.valid) {
			v.active = false;
			v.bank.reset();
			continue;
		}
		// reset 会放掉这份引用，之后不能再碰 s；先把长度取出来。
		const int64_t frames = s.frames;
		const int64_t out0 = std::max<int64_t>(0, v.start_frame - block_start);
		double pos = v.pos;
		for (int64_t out = out0; out < p_frames; out++) {
			const int64_t idx = (int64_t)pos;
			if (idx >= frames) {
				break;
			}
			const uint8_t *p0 = s.pcm.data() + idx * 2;
			const float s0 = (float)(int16_t)(p0[0] | (p0[1] << 8));
			// 分数位置线性插值；越过末采样时复制最后一个，避免补 0 造成尾部爆音。
			const int64_t next = idx + 1 < frames ? idx + 1 : idx;
			const uint8_t *p1 = s.pcm.data() + next * 2;
			const float s1 = (float)(int16_t)(p1[0] | (p1[1] << 8));
			const float frac = (float)(pos - (double)idx);
			const float sample = (s0 + (s1 - s0) * frac) * (1.0f / 32768.0f);
			p_buffer[out].left += sample * (v.gain_left * hgain);
			p_buffer[out].right += sample * (v.gain_right * hgain);
			pos += v.step;
		}
		v.pos = pos;
		if ((int64_t)v.pos >= frames) {
			// 播完立刻放掉 bank：换过自定义音效的旧 bank 不会跟着停用声部常驻。
			v.active = false;
			v.bank.reset();
		}
	}

	// 效果链：duck 音量 + 低通，挂在限幅之前（与 lazer 的 mixer 效果链位置一致）。
	apply_effects(p_buffer, p_frames);

	// Master 前瞻限幅：lookahead 帧的延迟 + 滑动窗口峰值 + 释放。只在有 BGM 的统一混音里启用。
	if (limit_lookahead > 0 && (ring != nullptr || music != nullptr)) {
		const float release_ms = std::max(0.0f, limit_release_ms.load(std::memory_order_relaxed));
		const float rel = release_ms <= 0.0f
				? 0.0f
				: std::exp(-1.0f / (release_ms * 0.001f * mix_rate));
		const int cap = (int)limit_peak.size();
		for (int32_t i = 0; i < p_frames; i++) {
			const float in_l = p_buffer[i].left;
			const float in_r = p_buffer[i].right;
			const float a = std::max(std::fabs(in_l), std::fabs(in_r));
			// 单调队列维护最近 lookahead 个输入的峰值。
			while (limit_tail != limit_head) {
				const int back = (int)((limit_tail - 1) % (uint64_t)cap);
				if (limit_peak[back] > a) {
					break;
				}
				limit_tail--;
			}
			const int slot = (int)(limit_tail % (uint64_t)cap);
			limit_peak[slot] = a;
			limit_seq[slot] = limit_index;
			limit_tail++;
			while (limit_head != limit_tail
					&& limit_seq[(int)(limit_head % (uint64_t)cap)] + (uint64_t)limit_lookahead <= limit_index) {
				limit_head++;
			}
			const float peak = limit_peak[(int)(limit_head % (uint64_t)cap)];
			const float target = peak > limit_ceiling ? limit_ceiling / peak : 1.0f;
			if (target < limit_gain) {
				limit_gain = target; // 攻击即时
			} else {
				limit_gain += (target - limit_gain) * (1.0f - rel);
			}
			const float out_l = limit_l[(size_t)limit_pos];
			const float out_r = limit_r[(size_t)limit_pos];
			limit_l[(size_t)limit_pos] = in_l;
			limit_r[(size_t)limit_pos] = in_r;
			limit_pos = (limit_pos + 1) % limit_lookahead;
			p_buffer[i].left = std::clamp(out_l * limit_gain, -limit_ceiling, limit_ceiling);
			p_buffer[i].right = std::clamp(out_r * limit_gain, -limit_ceiling, limit_ceiling);
			limit_index++;
		}
	}

	// 密集和弦可能叠加超过 1.0；在块末尾软限幅，避免驱动硬削。
	for (int32_t i = 0; i < p_frames; i++) {
		p_buffer[i].left = soft_limit(p_buffer[i].left);
		p_buffer[i].right = soft_limit(p_buffer[i].right);
	}

	// 实时振幅/频谱（对齐 lazer 的 ChannelGetLevel + FFT 语义：每块 L/R 峰值 + 256 个线性频段）。
	{
		const FftTables &t = fft_tables();
		float peak_l = 0.0f;
		float peak_r = 0.0f;
		const int32_t n = p_frames;
		if (n >= hitmix::FFT_SIZE) {
			for (int32_t i = 0; i < hitmix::FFT_SIZE; i++) {
				const AudioFrame &f = p_buffer[n - hitmix::FFT_SIZE + i];
				fft_hist[i] = (f.left + f.right) * 0.5f;
			}
			fft_write = 0;
		} else {
			for (int32_t i = 0; i < n; i++) {
				fft_hist[(fft_write + (uint32_t)i) % hitmix::FFT_SIZE] =
						(p_buffer[i].left + p_buffer[i].right) * 0.5f;
			}
			fft_write = (fft_write + (uint32_t)n) % hitmix::FFT_SIZE;
		}
		for (int32_t i = 0; i < n; i++) {
			peak_l = std::max(peak_l, std::fabs(p_buffer[i].left));
			peak_r = std::max(peak_r, std::fabs(p_buffer[i].right));
		}
		float re[hitmix::FFT_SIZE];
		float im[hitmix::FFT_SIZE];
		for (int i = 0; i < hitmix::FFT_SIZE; i++) {
			re[i] = fft_hist[(fft_write + (uint32_t)i) % hitmix::FFT_SIZE] * t.hann[i];
			im[i] = 0.0f;
		}
		fft_1024(re, im);
		const uint32_t v0 = amp_seq.load(std::memory_order_relaxed);
		amp_seq.store(v0 + 1, std::memory_order_release); // 奇数 = 写入中
		float *dst = amp_buf[((v0 + 1u) >> 1) & 1u];
		dst[0] = peak_l;
		dst[1] = peak_r;
		const float norm = 4.0f / (float)hitmix::FFT_SIZE; // Hann 相干增益 0.5 → 满幅正弦 ≈ 1.0
		for (int b = 0; b < hitmix::FFT_BANDS; b++) {
			float mag = 0.0f;
			for (int k = 2 * b; k < 2 * b + 2; k++) {
				mag = std::max(mag, std::sqrt(re[k] * re[k] + im[k] * im[k]) * norm);
			}
			dst[2 + b] = mag;
		}
		amp_seq.store(v0 + 2, std::memory_order_release); // 偶数 = 可读
	}

	playhead.store(block_end);
	mixed_frames.fetch_add(p_frames, std::memory_order_relaxed);
	// 设备回调节奏只做观测：离线渲染不参与，避免把主线程循环算成回调抖动。
	if (!offline) {
		last_block_frames.store(p_frames, std::memory_order_relaxed);
		mix_blocks.fetch_add(1, std::memory_order_relaxed);
		const int64_t ns = std::chrono::duration_cast<std::chrono::nanoseconds>(
				std::chrono::steady_clock::now().time_since_epoch())
								   .count();
		const int64_t prev = last_block_ns.exchange(ns, std::memory_order_relaxed);
		if (prev > 0 && ns > prev) {
			const int64_t gap = ns - prev;
			int64_t old = max_block_gap_ns.load(std::memory_order_relaxed);
			while (gap > old
					&& !max_block_gap_ns.compare_exchange_weak(old, gap,
							std::memory_order_relaxed)) {
			}
		}
	}
	return p_frames;
}

void TamakiHitPlayback::reset_limiter() {
	const int la = std::max(1, (int)llround(LIMITER_LOOKAHEAD_SEC * (double)mix_rate));
	if ((int)limit_l.size() != la) {
		limit_l.assign((size_t)la, 0.0f);
		limit_r.assign((size_t)la, 0.0f);
		limit_peak.assign((size_t)la + 1, 0.0f);
		limit_seq.assign((size_t)la + 1, 0);
	}
	std::fill(limit_l.begin(), limit_l.end(), 0.0f);
	std::fill(limit_r.begin(), limit_r.end(), 0.0f);
	limit_lookahead = la;
	limit_head = 0;
	limit_tail = 0;
	limit_pos = 0;
	limit_index = 0;
	limit_gain = 1.0f;
	limit_ceiling = std::pow(10.0f, LIMITER_CEILING_DB / 20.0f);
}

void TamakiHitPlayback::reset_analysis() {
	for (int i = 0; i < hitmix::FFT_SIZE; i++) {
		fft_hist[i] = 0.0f;
	}
	for (int i = 0; i < 2; i++) {
		for (int b = 0; b < 2 + hitmix::FFT_BANDS; b++) {
			amp_buf[i][b] = 0.0f;
		}
	}
	fft_write = 0;
}

// 只读 SPSC 环：underrun 直接补静音并记一次，不等待、不重试。
void TamakiHitPlayback::mix_stream(AudioFrame *p_buffer, int32_t p_frames, float p_rate_scale) {
	const double rate = (double)std::max(0.01f, p_rate_scale);
	// rate==1 走原来的逐样本路径：逐位一致、零额外成本；非 1× 才进 WSOLA。
	if (std::fabs(rate - 1.0) < 1e-3) {
		if (ws.rate != 0.0) {
			reset_wsola();
		}
		mix_stream_bypass(p_buffer, p_frames);
		return;
	}
	if (!ws.allocated) {
		alloc_wsola();
	}
	if (std::fabs(ws.rate - rate) > 1e-9) {
		reset_wsola();
		ws.rate = rate;
	}
	mix_stream_wsola(p_buffer, p_frames);
}

// 原 varispeed 路径（rate==1 时就是逐帧复制）：保留它作为旁路，导出与 1× 回放逐字节不变。
void TamakiHitPlayback::mix_stream_bypass(AudioFrame *p_buffer, int32_t p_frames) {
	const float mgain = music_gain.load(std::memory_order_relaxed);
	const double step = 1.0;
	const float scale = mgain * (1.0f / 32768.0f);
	const uint32_t cap = ring->capacity;
	const uint64_t head = ring->head.load(std::memory_order_acquire);
	uint64_t tail = ring->tail.load(std::memory_order_relaxed);
	const uint64_t available = head > tail ? head - tail : 0;
	double pos = ring_pos;
	int32_t i = 0;
	while (i < p_frames) {
		const uint64_t idx = (uint64_t)pos;
		if (idx + 1 > available) {
			break;
		}
		const uint32_t a = (uint32_t)((tail + idx) % cap);
		// 环尾只剩一帧时复制末帧，和整曲路径一致，避免把正常结尾记成 underrun。
		const uint32_t b = (uint32_t)((tail + (idx + 1 < available ? idx + 1 : idx)) % cap);
		const float frac = (float)(pos - (double)idx);
		const float l0 = (float)ring->pcm[(size_t)a * 2];
		const float r0 = (float)ring->pcm[(size_t)a * 2 + 1];
		const float l1 = (float)ring->pcm[(size_t)b * 2];
		const float r1 = (float)ring->pcm[(size_t)b * 2 + 1];
		p_buffer[i].left += (l0 + (l1 - l0) * frac) * scale;
		p_buffer[i].right += (r0 + (r1 - r0) * frac) * scale;
		pos += step;
		i++;
	}
	if (i < p_frames) {
		ring->underruns.fetch_add(1, std::memory_order_relaxed);
	}
	const uint64_t consumed = std::min<uint64_t>((uint64_t)pos, available);
	tail += consumed;
	ring_pos = pos - (double)consumed;
	const uint64_t observed = ring->tail.load(std::memory_order_relaxed);
	if (tail < observed) {
		// 主线程在块中途 seek 并丢到了 head：不要用旧 tail 覆盖。
		tail = observed;
		ring_pos = 0.0;
	}
	ring->tail.store(tail, std::memory_order_release);
}

// tempo：输出按 rate 加速/减速、音高不变。所有位置由合成帧号 k 绝对推导，与块大小无关。
// 源历史/合成位置在 seek、generation 变化时清空。
void TamakiHitPlayback::mix_stream_wsola(AudioFrame *p_buffer, int32_t p_frames) {
	hitmix::WsolaState &s = ws;
	const float mgain = music_gain.load(std::memory_order_relaxed);
	const float scale = mgain; // 历史已是 -1..1 的 float，不再除 32768
	const double rate = s.rate;
	const uint32_t cap = ring->capacity;
	const uint64_t head = ring->head.load(std::memory_order_acquire);
	uint64_t tail = ring->tail.load(std::memory_order_relaxed);
	bool missing = false;
	int64_t dec_ready = 0; // 已完整拉入的抽取组数（generate 里更新）

	auto hist_l = [&](int64_t x) -> float { return s.hist_l[(size_t)(x & (s.hist_len - 1))]; };
	auto hist_r = [&](int64_t x) -> float { return s.hist_r[(size_t)(x & (s.hist_len - 1))]; };
	auto mono_at = [&](int64_t x) -> float {
		if (x < 0 || x >= s.pulled) {
			return 0.0f;
		}
		return s.hist_mono[(size_t)(x & (s.hist_len - 1))];
	};
	auto dec_at = [&](int64_t q) -> float {
		// 组 [qD, qD+D) 必须已经完整拉入，否则按静音处理（正常不会命中）。
		if (q < 0 || q >= dec_ready) {
			return 0.0f;
		}
		return s.dec[(size_t)(q & (s.dec_len - 1))];
	};
	// 顺序把源拉进历史环；环空写 0 并记 underrun，时间轴仍由合成帧号前进。
	auto pull_to = [&](int64_t end) {
		while (s.pulled < end) {
			int16_t l = 0;
			int16_t r = 0;
			if (tail < head) {
				const uint32_t idx = (uint32_t)(tail % cap);
				l = ring->pcm[(size_t)idx * 2];
				r = ring->pcm[(size_t)idx * 2 + 1];
				tail++;
			} else {
				missing = true;
			}
			const int slot = (int)(s.pulled & (s.hist_len - 1));
			const float fl = (float)l * (1.0f / 32768.0f);
			const float fr = (float)r * (1.0f / 32768.0f);
			s.hist_l[(size_t)slot] = fl;
			s.hist_r[(size_t)slot] = fr;
			const float m = 0.5f * (fl + fr);
			s.hist_mono[(size_t)slot] = m;
			s.dec_acc += m;
			if (++s.dec_count == s.decim) {
				const int64_t q = s.pulled / s.decim;
				s.dec[(size_t)(q & (s.dec_len - 1))] = s.dec_acc / (float)s.decim;
				s.dec_acc = 0.0f;
				s.dec_count = 0;
			}
			s.pulled++;
		}
	};

	auto generate = [&]() {
		const int64_t k = s.gen;
		const int64_t nominal = (int64_t)llround((double)k * (double)s.h * rate);
		int64_t src = 0;
		if (k > 0) {
			pull_to(nominal + s.w + s.r + 4 * s.decim + 4);
			dec_ready = s.pulled / s.decim;
			const int64_t t0i = s.s_prev + s.h; // 模板 = 上一帧的自然延续
			const int64_t aq = (nominal / s.decim) * s.decim;
			const int lim = std::max(1, s.r / s.decim);
			int bestm = 0;
			double best = -2.0;
			for (int m = -lim; m <= lim; m++) {
				const int64_t cand = aq + (int64_t)m * s.decim;
				if (cand < 0) {
					continue;
				}
				const int64_t cd = cand / s.decim;
				const int64_t td = t0i / s.decim;
				double xy = 0.0, xx = 0.0, yy = 0.0;
				const int n = s.h / s.decim;
				for (int j = 0; j < n; j++) {
					const float w = s.wcorr[(size_t)std::min(s.h - 1, j * s.decim)];
					const double x = (double)dec_at(cd + j) * w;
					const double y = (double)dec_at(td + j) * w;
					xy += x * y;
					xx += x * x;
					yy += y * y;
				}
				const double score = xy / std::sqrt(xx * yy + 1e-12);
				if (score > best) {
					best = score;
					bestm = m;
				}
			}
			const int64_t coarse = aq + (int64_t)bestm * s.decim;
			// 全速 ±D 精修，消除抽取量化误差。
			int64_t refine_best = coarse;
			double refine_score = -2.0;
			for (int64_t cand = coarse - s.decim; cand <= coarse + s.decim; cand++) {
				if (cand < 0) {
					continue;
				}
				double xy = 0.0, xx = 0.0, yy = 0.0;
				for (int j = 0; j < s.h; j++) {
					const float w = s.wcorr[(size_t)j];
					const double x = (double)mono_at(cand + j) * w;
					const double y = (double)mono_at(t0i + j) * w;
					xy += x * y;
					xx += x * x;
					yy += y * y;
				}
				const double score = xy / std::sqrt(xx * yy + 1e-12);
				if (score > refine_score) {
					refine_score = score;
					refine_best = cand;
				}
			}
			src = refine_score < -1.5 ? nominal : refine_best;
		}
		pull_to(std::max<int64_t>(src, nominal) + s.w + 4 * s.decim + 4);
		const int64_t o = k * (int64_t)s.h;
		for (int j = 0; j < s.w; j++) {
			const int64_t abs = o + j;
			if (abs < s.delivered) {
				continue; // 已交付的位置不再累加；环别名会覆盖未来帧的槽位
			}
			// 第一帧前半段没有重叠伙伴，直接给 1，避免开头淡入。
			const float g = (k == 0 && j < s.h) ? 1.0f : s.win[(size_t)j];
			const int slot = (int)(abs % s.w);
			s.ola_l[(size_t)slot] += hist_l(src + j) * g;
			s.ola_r[(size_t)slot] += hist_r(src + j) * g;
			s.ola_w[(size_t)slot] += g;
		}
		s.s_prev = src;
		s.gen++;
	};

	int32_t i = 0;
	const int64_t target = s.delivered + p_frames;
	while (i < p_frames) {
		while (s.gen * (int64_t)s.h <= s.delivered) {
			generate();
		}
		const int64_t complete = s.gen * (int64_t)s.h;
		const int64_t upto = std::min<int64_t>(target, complete);
		while (s.delivered < upto) {
			const int slot = (int)(s.delivered % s.w);
			const float wsum = s.ola_w[(size_t)slot];
			float norm = 1.0f;
			if (wsum > 1e-4f && std::fabs(wsum - 1.0f) > 1e-4f) {
				norm = 1.0f / wsum; // 只有首尾边界不是 1
			}
			p_buffer[i].left += s.ola_l[(size_t)slot] * norm * scale;
			p_buffer[i].right += s.ola_r[(size_t)slot] * norm * scale;
			s.ola_l[(size_t)slot] = 0.0f;
			s.ola_r[(size_t)slot] = 0.0f;
			s.ola_w[(size_t)slot] = 0.0f;
			s.delivered++;
			i++;
		}
	}
	if (missing) {
		ring->underruns.fetch_add(1, std::memory_order_relaxed);
	}
	const uint64_t observed = ring->tail.load(std::memory_order_relaxed);
	if (tail < observed) {
		tail = observed;
		ring_pos = 0.0;
	}
	ring->tail.store(tail, std::memory_order_release);
}

int64_t TamakiHitPlayback::get_music_underruns() const {
	const hitmix::MusicRing *r = layer != nullptr ? layer->stream.load(std::memory_order_acquire) : nullptr;
	return r != nullptr ? r->underruns.load(std::memory_order_relaxed) : 0;
}

PackedFloat32Array TamakiHitPlayback::get_amplitudes() {
	PackedFloat32Array out;
	out.resize(2 + hitmix::FFT_BANDS);
	float *dst = out.ptrw();
	for (int attempt = 0; attempt < 8; attempt++) {
		const uint32_t v1 = amp_seq.load(std::memory_order_acquire);
		if ((v1 & 1u) != 0u) {
			continue;
		}
		const float *src = amp_buf[((v1 >> 1) + 1u) & 1u];
		std::memcpy(dst, src, sizeof(float) * (size_t)(2 + hitmix::FFT_BANDS));
		const uint32_t v2 = amp_seq.load(std::memory_order_acquire);
		if (v1 == v2) {
			break;
		}
	}
	return out;
}

void TamakiHitPlayback::set_limiter_release(float p_release_ms) {
	limit_release_ms.store(std::max(0.0f, p_release_ms), std::memory_order_relaxed);
}

double TamakiHitPlayback::get_limiter_lookahead_ms() const {
	return (double)limit_lookahead / (double)std::max(1.0f, mix_rate) * 1000.0;
}

// 只写目标值：音频线程在下一个 block 边界接上。cutoff <= 0 表示旁路。
void TamakiHitPlayback::set_lowpass(float p_cutoff_hz, float p_q) {
	lp_cutoff_to.store(std::max(0.0f, p_cutoff_hz), std::memory_order_relaxed);
	lp_q.store(std::clamp(p_q, 0.05f, 10.0f), std::memory_order_relaxed);
}

float TamakiHitPlayback::get_lowpass_cutoff() const {
	return lp_cutoff_to.load(std::memory_order_relaxed);
}

void TamakiHitPlayback::duck(float p_volume_scale, float p_cutoff_hz, float p_attack_ms, float p_release_ms) {
	duck_gain_to.store(std::clamp(p_volume_scale, 0.0f, 4.0f), std::memory_order_relaxed);
	duck_cutoff_to.store(std::max(0.0f, p_cutoff_hz), std::memory_order_relaxed);
	duck_ramp_ms.store(std::max(1.0f, p_attack_ms), std::memory_order_relaxed);
	duck_release_ms.store(std::max(1.0f, p_release_ms), std::memory_order_relaxed);
	duck_generation.fetch_add(1, std::memory_order_acq_rel);
}

void TamakiHitPlayback::unduck(float p_release_ms) {
	const float ms = p_release_ms > 0.0f
			? p_release_ms
			: duck_release_ms.load(std::memory_order_relaxed);
	duck_gain_to.store(1.0f, std::memory_order_relaxed);
	duck_cutoff_to.store(0.0f, std::memory_order_relaxed); // 0 = 只保留 set_lowpass 的 cutoff
	duck_ramp_ms.store(std::max(1.0f, ms), std::memory_order_relaxed);
	duck_generation.fetch_add(1, std::memory_order_acq_rel);
}

float TamakiHitPlayback::get_duck_volume() const {
	return duck_gain_to.load(std::memory_order_relaxed);
}

// 起播/seek：清滤波器记忆并按当前目标归位（seek 时不重放一遍进入包络）。
void TamakiHitPlayback::reset_effects() {
	const float nyquist = std::max(10.0f, mix_rate * 0.5f);
	const float base = lp_cutoff_to.load(std::memory_order_relaxed);
	lp_base_cut = (base > 0.0f && base < nyquist - 1.0f) ? base : nyquist;
	lp_base_to = lp_base_cut;
	lp_base_left = 0;
	lp_base_step = 0.0f;
	const float duck_cut = duck_cutoff_to.load(std::memory_order_relaxed);
	lp_duck_cut = (duck_cut > 0.0f && duck_cut < nyquist - 1.0f) ? duck_cut : nyquist;
	lp_duck_gain = std::clamp(duck_gain_to.load(std::memory_order_relaxed), 0.0f, 4.0f);
	lp_duck_left = 0;
	lp_duck_gain_step = 0.0f;
	lp_duck_cut_step = 0.0f;
	lp_coef_tick = 0;
	lp_active = false;
	lp_z1[0] = 0.0f;
	lp_z1[1] = 0.0f;
	lp_z2[0] = 0.0f;
	lp_z2[1] = 0.0f;
	seen_duck_generation = duck_generation.load(std::memory_order_acquire);
}

// 统一混音末级（限幅之前）：duck 音量 × 二阶低通。cutoff >= nyquist-1 时整段旁路，
// 旁路路径不碰采样，输出与没接滤波器逐位相同。
void TamakiHitPlayback::apply_effects(AudioFrame *p_buffer, int32_t p_frames) {
	const float nyquist = std::max(10.0f, mix_rate * 0.5f);
	const float bypass_hz = nyquist - 1.0f;
	// cutoff >= nyquist-1（或 <= 0）= 关闭，与 lazer AudioFilter 在 MAX_LOWPASS_CUTOFF 摘掉一致。
	const float base = lp_cutoff_to.load(std::memory_order_relaxed);
	const float base_to = (base > 0.0f && base < bypass_hz) ? base : nyquist;
	const float q = std::clamp(lp_q.load(std::memory_order_relaxed), 0.05f, 10.0f);

	const uint32_t duck_gen = duck_generation.load(std::memory_order_acquire);
	if (duck_gen != seen_duck_generation) {
		seen_duck_generation = duck_gen;
		const float gain_to = std::clamp(duck_gain_to.load(std::memory_order_relaxed), 0.0f, 4.0f);
		const float cut = duck_cutoff_to.load(std::memory_order_relaxed);
		const float cut_to = (cut > 0.0f && cut < bypass_hz) ? cut : nyquist;
		const float ms = std::max(1.0f, duck_ramp_ms.load(std::memory_order_relaxed));
		lp_duck_left = std::max(1, (int)llround((double)ms * 0.001 * (double)mix_rate));
		lp_duck_gain_step = (gain_to - lp_duck_gain) / (float)lp_duck_left;
		lp_duck_cut_step = (cut_to - lp_duck_cut) / (float)lp_duck_left;
	}

	// set_lowpass 的 cutoff 用 15ms 线性斜坡（每 block 检查目标是否变化），避免系数跳变。
	if (base_to != lp_base_to) {
		lp_base_to = base_to;
		lp_base_left = std::max(1, (int)llround((double)LOWPASS_SMOOTH_SEC * (double)mix_rate));
		lp_base_step = (base_to - lp_base_cut) / (float)lp_base_left;
	}
	for (int32_t i = 0; i < p_frames; i++) {
		if (lp_base_left > 0) {
			lp_base_cut += lp_base_step;
			if (--lp_base_left == 0) {
				lp_base_cut = lp_base_to;
			}
		}
		if (lp_duck_left > 0) {
			lp_duck_gain += lp_duck_gain_step;
			lp_duck_cut += lp_duck_cut_step;
			if (--lp_duck_left == 0) {
				lp_duck_gain = std::clamp(duck_gain_to.load(std::memory_order_relaxed), 0.0f, 4.0f);
				const float cut = duck_cutoff_to.load(std::memory_order_relaxed);
				lp_duck_cut = (cut > 0.0f && cut < bypass_hz) ? cut : nyquist;
			}
		}
		const float cutoff = std::min(lp_base_cut, lp_duck_cut);
		const bool active = cutoff < bypass_hz;
		bool engaged = false;
		if (active != lp_active) {
			lp_active = active;
			lp_coef_tick = 0;
			engaged = active;
		}
		float out[2] = { p_buffer[i].left, p_buffer[i].right };
		if (lp_active) {
			if (lp_coef_tick <= 0) {
				lowpass_coeffs((double)cutoff, (double)q, (double)mix_rate,
						lp_b0, lp_b1, lp_b2, lp_a1, lp_a2);
				lp_coef_tick = EFFECTS_CONTROL_SAMPLES;
			}
			lp_coef_tick--;
			if (engaged) {
				// 从旁路接入：把状态设成“这段信号一直保持当前值”的稳态，y[0] == x，
				// 否则零状态起步会在低幅 cutoff 上产生半幅度台阶（爆音）。
				for (int ch = 0; ch < 2; ch++) {
					lp_z1[ch] = (1.0f - lp_b0) * out[ch];
					lp_z2[ch] = (lp_b2 - lp_a2) * out[ch];
				}
			}
			for (int ch = 0; ch < 2; ch++) {
				const float x = out[ch];
				const float y = lp_b0 * x + lp_z1[ch];
				lp_z1[ch] = lp_b1 * x - lp_a1 * y + lp_z2[ch];
				lp_z2[ch] = lp_b2 * x - lp_a2 * y;
				out[ch] = y;
			}
		}
		if (lp_duck_gain != 1.0f) {
			out[0] *= lp_duck_gain;
			out[1] *= lp_duck_gain;
		}
		p_buffer[i].left = out[0];
		p_buffer[i].right = out[1];
	}
}

void TamakiHitPlayback::start_offline(double p_from_sec) {
	_start(std::max(0.0, p_from_sec));
	offline = true; // _start() 会清掉，离线标记必须在它之后
	if (layer != nullptr) {
		// 离线渲染必须从干净状态开始：清掉上一局残留的预排和声部。
		layer->now_tail.store(layer->now_head.load());
		layer->sched_tail.store(layer->sched_head.load());
	}
	drop_voices_now();
	mix_blocks.store(0);
	max_block_gap_ns.store(0);
	last_block_ns.store(0);
}

PackedByteArray TamakiHitPlayback::render_offline(int32_t p_frames, float p_rate) {
	PackedByteArray out;
	if (p_frames <= 0 || !active) {
		return out;
	}
	std::vector<AudioFrame> buffer((size_t)p_frames);
	_mix(buffer.data(), p_rate, p_frames);
	out.resize(p_frames * 4); // s16le stereo
	uint8_t *dst = out.ptrw();
	for (int32_t i = 0; i < p_frames; i++) {
		const float l = std::clamp(buffer[i].left, -1.0f, 1.0f);
		const float r = std::clamp(buffer[i].right, -1.0f, 1.0f);
		const int16_t ls = (int16_t)llround(l * 32767.0f);
		const int16_t rs = (int16_t)llround(r * 32767.0f);
		dst[i * 4 + 0] = (uint8_t)(ls & 0xFF);
		dst[i * 4 + 1] = (uint8_t)((ls >> 8) & 0xFF);
		dst[i * 4 + 2] = (uint8_t)(rs & 0xFF);
		dst[i * 4 + 3] = (uint8_t)((rs >> 8) & 0xFF);
	}
	return out;
}

TamakiHitStream::TamakiHitStream() {
	layer = std::make_shared<hitmix::Layer>();
	g_layer_keepalive.push_back(layer);
}

TamakiHitStream::~TamakiHitStream() = default;

double TamakiHitStream::_get_length() const {
	hitmix::MusicRing *r = layer->stream.load(std::memory_order_acquire);
	if (r != nullptr && r->rate > 0 && r->length_frames > 0) {
		return (double)r->length_frames / (double)r->rate;
	}
	std::lock_guard<std::mutex> lock(layer->music_mutex);
	if (layer->music != nullptr && layer->music->rate > 0) {
		return (double)layer->music->frames / (double)layer->music->rate;
	}
	return length_sec;
}

bool TamakiHitStream::_is_monophonic() const {
	return true;
}

Ref<AudioStreamPlayback> TamakiHitStream::_instantiate_playback() const {
	Ref<TamakiHitPlayback> playback;
	playback.instantiate();
	playback->set_layer(layer.get(), (float)AudioServer::get_singleton()->get_mix_rate(), length_sec);
	return playback;
}

int TamakiHitStream::get_layer_id() const {
	return 0;
}

int TamakiHitStream::get_live_bank_count() const {
	return hitmix::live_banks.load(std::memory_order_relaxed);
}

void TamakiHitStream::set_length(double p_seconds) {
	length_sec = std::max(0.0, p_seconds);
}

void TamakiHitStream::set_sample(int p_sample_id, const PackedByteArray &p_pcm, int p_rate) {
	if (p_sample_id < 0 || p_sample_id >= hitmix::MAX_SAMPLES) {
		return;
	}
	std::shared_ptr<const Bank> old;
	{
		std::lock_guard<std::mutex> lock(layer->bank_mutex);
		old = layer->bank;
	}
	// 整 bank 拷贝在锁外做；持锁时间只有两次 shared_ptr 赋值。
	hitmix::live_banks.fetch_add(1, std::memory_order_relaxed);
	std::shared_ptr<Bank> next(old ? new Bank(*old) : new Bank(), hitmix::BankDeleter());
	Sample &s = next->samples[p_sample_id];
	s.valid = p_pcm.size() >= 2;
	s.rate = std::max(1, p_rate);
	s.frames = p_pcm.size() / 2;
	s.pcm.assign(p_pcm.ptr(), p_pcm.ptr() + p_pcm.size());
	{
		std::lock_guard<std::mutex> lock(layer->bank_mutex);
		layer->bank = next;
	}
}

void TamakiHitStream::cut_sample(int p_sample_id) {
	Event e;
	e.sample_id = p_sample_id;
	e.target = -1;
	e.cut = true;
	ring_push(layer->now_head, layer->now_tail, layer->now, NOW_RING, e);
}

void TamakiHitStream::clear_scheduled_hits() {
	layer->clear_sched.store(true, std::memory_order_release);
}

void TamakiHitStream::push_hit(int p_sample_id, float p_pitch, float p_gain, float p_pan) {
	Event e;
	e.sample_id = p_sample_id;
	e.target = -1;
	e.pitch = p_pitch;
	e.gain = p_gain;
	e.pan = p_pan;
	ring_push(layer->now_head, layer->now_tail, layer->now, NOW_RING, e);
}

void TamakiHitStream::push_hit_at(int p_sample_id, double p_at_sec, float p_pitch, float p_gain, float p_pan) {
	Event e;
	e.sample_id = p_sample_id;
	e.target = (int64_t)llround(p_at_sec * (double)AudioServer::get_singleton()->get_mix_rate());
	e.pitch = p_pitch;
	e.gain = p_gain;
	e.pan = p_pan;
	ring_push(layer->sched_head, layer->sched_tail, layer->sched, SCHED_RING, e);
}

void TamakiHitStream::set_music(const PackedByteArray &p_pcm, int p_rate) {
	if (p_rate <= 0 || p_pcm.size() < 4) {
		return;
	}
	const int64_t frames = p_pcm.size() / 4; // 立体声 s16：每帧 4 字节
	auto next = std::make_shared<hitmix::Music>();
	next->frames = frames;
	next->rate = p_rate;
	next->pcm.resize((size_t)frames * 2);
	std::memcpy(next->pcm.data(), p_pcm.ptr(), (size_t)frames * 4);
	std::lock_guard<std::mutex> lock(layer->music_mutex);
	layer->music = next;
}

void TamakiHitStream::clear_music() {
	clear_music_stream();
	std::lock_guard<std::mutex> lock(layer->music_mutex);
	layer->music.reset();
}

double TamakiHitStream::get_music_seconds() const {
	const hitmix::MusicRing *r = layer->stream.load(std::memory_order_acquire);
	if (r != nullptr && r->rate > 0 && r->length_frames > 0) {
		return (double)r->length_frames / (double)r->rate;
	}
	std::lock_guard<std::mutex> lock(layer->music_mutex);
	if (layer->music == nullptr || layer->music->rate <= 0) {
		return 0.0;
	}
	return (double)layer->music->frames / (double)layer->music->rate;
}

// 只分配固定长度的环：容量取 0.25–2 秒，之后内存与曲长无关。
bool TamakiHitStream::set_music_stream(int p_rate, double p_seconds) {
	if (p_rate <= 0 || p_seconds <= 0.0) {
		return false;
	}
	const int64_t want = std::clamp<int64_t>((int64_t)llround(p_seconds * (double)p_rate),
			p_rate / 4, (int64_t)p_rate * 2);
	hitmix::MusicRing *r = layer->stream.load(std::memory_order_acquire);
	if (r == nullptr || r->rate != p_rate || (int64_t)r->capacity != want) {
		auto next = std::make_unique<hitmix::MusicRing>();
		next->rate = p_rate;
		next->capacity = (uint32_t)want;
		next->pcm.assign((size_t)want * 2, 0);
		r = next.get();
		g_ring_keepalive.push_back(std::move(next)); // 主线程；旧环留给可能还在读的音频线程
		layer->stream.store(r, std::memory_order_release);
	}
	r->length_frames = (int64_t)llround(p_seconds * (double)p_rate);
	r->eof.store(false, std::memory_order_relaxed);
	r->underruns.store(0, std::memory_order_relaxed);
	r->tail.store(r->head.load(std::memory_order_acquire), std::memory_order_release);
	r->generation.fetch_add(1, std::memory_order_acq_rel);
	return true;
}

// 解码线程是唯一生产者：写进环尾并发布 head，满了只返回已接受的帧数（不阻塞、不等待）。
int TamakiHitStream::push_music_pcm(const PackedByteArray &p_pcm, int64_t p_generation) {
	hitmix::MusicRing *r = layer->stream.load(std::memory_order_acquire);
	if (r == nullptr || (int64_t)r->generation.load(std::memory_order_acquire) != p_generation) {
		return 0; // seek 后旧解码线程的剩余数据直接丢
	}
	const int64_t frames = (int64_t)p_pcm.size() / 4;
	if (frames <= 0) {
		return 0;
	}
	const uint64_t head = r->head.load(std::memory_order_relaxed);
	const uint64_t tail = r->tail.load(std::memory_order_acquire);
	const uint64_t used = head > tail ? head - tail : 0;
	if (used >= r->capacity) {
		return 0;
	}
	const int64_t n = std::min<int64_t>(frames, (int64_t)(r->capacity - used));
	const uint32_t start = (uint32_t)(head % r->capacity);
	const uint32_t first = (uint32_t)std::min<int64_t>(n, (int64_t)(r->capacity - start));
	const int16_t *src = (const int16_t *)p_pcm.ptr();
	std::memcpy(r->pcm.data() + (size_t)start * 2, src, (size_t)first * 4);
	if (n > first) {
		std::memcpy(r->pcm.data(), src + (size_t)first * 2, (size_t)(n - first) * 4);
	}
	r->head.store(head + (uint64_t)n, std::memory_order_release);
	return (int)n;
}

void TamakiHitStream::end_music_stream(int64_t p_generation) {
	hitmix::MusicRing *r = layer->stream.load(std::memory_order_acquire);
	if (r != nullptr && (int64_t)r->generation.load(std::memory_order_acquire) == p_generation) {
		r->eof.store(true, std::memory_order_release);
	}
}

// seek：丢到 head 并作废旧 generation，解码线程用新 generation 从新位置重新喂。
void TamakiHitStream::reset_music_stream() {
	hitmix::MusicRing *r = layer->stream.load(std::memory_order_acquire);
	if (r == nullptr) {
		return;
	}
	r->tail.store(r->head.load(std::memory_order_acquire), std::memory_order_release);
	r->generation.fetch_add(1, std::memory_order_acq_rel);
	r->eof.store(false, std::memory_order_relaxed);
}

void TamakiHitStream::clear_music_stream() {
	layer->stream.store(nullptr, std::memory_order_release);
}

int64_t TamakiHitStream::get_music_stream_generation() const {
	hitmix::MusicRing *r = layer->stream.load(std::memory_order_acquire);
	return r != nullptr ? (int64_t)r->generation.load(std::memory_order_acquire) : 0;
}

int TamakiHitStream::get_music_resident_bytes() const {
	int bytes = 0;
	hitmix::MusicRing *r = layer->stream.load(std::memory_order_acquire);
	if (r != nullptr) {
		bytes += (int)(r->pcm.size() * sizeof(int16_t));
	}
	std::lock_guard<std::mutex> lock(layer->music_mutex);
	if (layer->music != nullptr) {
		bytes += (int)(layer->music->pcm.size() * sizeof(int16_t));
	}
	return bytes;
}

// 环里还有多少帧没被音频线程消费：起播前的「垫满」判据。
// 不能用生产者的累计推送数——reset_music_stream() 会把 tail 追到 head 清空环，累计数却不动。
int TamakiHitStream::get_music_buffered_frames() const {
	hitmix::MusicRing *r = layer->stream.load(std::memory_order_acquire);
	if (r == nullptr) {
		return 0;
	}
	const uint64_t head = r->head.load(std::memory_order_acquire);
	const uint64_t tail = r->tail.load(std::memory_order_acquire);
	return head > tail ? (int)(head - tail) : 0;
}

void TamakiHitStream::reset_at(double p_sec) {
	const int64_t frame = std::max<int64_t>(0, (int64_t)llround(p_sec * (double)AudioServer::get_singleton()->get_mix_rate()));
	layer->reset_seek.store(frame, std::memory_order_release);
	layer->reset_generation.fetch_add(1);
}
