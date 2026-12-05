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

using hitmix::Bank;
using hitmix::Event;
using hitmix::Layer;
using hitmix::Sample;
using hitmix::Voice;

// 主线程持有 Layer，避免 playback 在音频线程析构时释放 PCM/ring。
std::vector<std::shared_ptr<hitmix::Layer>> g_layer_keepalive;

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
	ClassDB::bind_method(D_METHOD("push_hit", "sample_id", "pitch", "gain"), &TamakiHitStream::push_hit);
	ClassDB::bind_method(D_METHOD("push_hit_at", "sample_id", "at_sec", "pitch", "gain"), &TamakiHitStream::push_hit_at);
	ClassDB::bind_method(D_METHOD("reset_at", "sec"), &TamakiHitStream::reset_at);
	ClassDB::bind_method(D_METHOD("set_music", "pcm", "rate"), &TamakiHitStream::set_music);
	ClassDB::bind_method(D_METHOD("clear_music"), &TamakiHitStream::clear_music);
	ClassDB::bind_method(D_METHOD("get_music_seconds"), &TamakiHitStream::get_music_seconds);
}

void TamakiHitPlayback::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_playhead_frames"), &TamakiHitPlayback::get_playhead_frames);
	ClassDB::bind_method(D_METHOD("get_mix_frames"), &TamakiHitPlayback::get_mix_frames);
	ClassDB::bind_method(D_METHOD("get_mix_blocks"), &TamakiHitPlayback::get_mix_blocks);
	ClassDB::bind_method(D_METHOD("get_last_block_frames"), &TamakiHitPlayback::get_last_block_frames);
	ClassDB::bind_method(D_METHOD("get_max_block_gap_ms"), &TamakiHitPlayback::get_max_block_gap_ms);
	ClassDB::bind_method(D_METHOD("set_gains", "music", "sfx"), &TamakiHitPlayback::set_gains);
	ClassDB::bind_method(D_METHOD("start_offline", "from_sec"), &TamakiHitPlayback::start_offline);
	ClassDB::bind_method(D_METHOD("render_offline", "frames"), &TamakiHitPlayback::render_offline);
}

void TamakiHitPlayback::set_layer(hitmix::Layer *p_layer, float p_mix_rate, double p_length) {
	layer = p_layer;
	mix_rate = std::max(1.0f, p_mix_rate);
	length_sec = p_length;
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
	const double length = playback_length(music, length_sec);
	if (length > 0.0) {
		return (double)playhead.load() / mix_rate < length;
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
	}

	const double length = playback_length(music, length_sec);
	if (length > 0.0 && (double)playhead.load() / mix_rate >= length) {
		drop_voices_now();
		return 0;
	}

	// BGM 先混进同一个 buffer；打击音仍按原速，p_rate_scale 只作用于音乐。
	const float mgain = music_gain.load(std::memory_order_relaxed);
	if (music != nullptr && mgain > 0.0f && music->frames > 0) {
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
		v.gain = e.gain;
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
			p_buffer[out].left += sample * (v.gain * hgain);
			p_buffer[out].right += sample * (v.gain * hgain);
			pos += v.step;
		}
		v.pos = pos;
		if ((int64_t)v.pos >= frames) {
			// 播完立刻放掉 bank：换过自定义音效的旧 bank 不会跟着停用声部常驻。
			v.active = false;
			v.bank.reset();
		}
	}

	// 密集和弦可能叠加超过 1.0；在块末尾软限幅，避免驱动硬削。
	for (int32_t i = 0; i < p_frames; i++) {
		p_buffer[i].left = soft_limit(p_buffer[i].left);
		p_buffer[i].right = soft_limit(p_buffer[i].right);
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

PackedByteArray TamakiHitPlayback::render_offline(int32_t p_frames) {
	PackedByteArray out;
	if (p_frames <= 0 || !active) {
		return out;
	}
	std::vector<AudioFrame> buffer((size_t)p_frames);
	_mix(buffer.data(), 1.0f, p_frames);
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

void TamakiHitStream::push_hit(int p_sample_id, float p_pitch, float p_gain) {
	Event e;
	e.sample_id = p_sample_id;
	e.target = -1;
	e.pitch = p_pitch;
	e.gain = p_gain;
	ring_push(layer->now_head, layer->now_tail, layer->now, NOW_RING, e);
}

void TamakiHitStream::push_hit_at(int p_sample_id, double p_at_sec, float p_pitch, float p_gain) {
	Event e;
	e.sample_id = p_sample_id;
	e.target = (int64_t)llround(p_at_sec * (double)AudioServer::get_singleton()->get_mix_rate());
	e.pitch = p_pitch;
	e.gain = p_gain;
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
	std::lock_guard<std::mutex> lock(layer->music_mutex);
	layer->music.reset();
}

double TamakiHitStream::get_music_seconds() const {
	std::lock_guard<std::mutex> lock(layer->music_mutex);
	if (layer->music == nullptr || layer->music->rate <= 0) {
		return 0.0;
	}
	return (double)layer->music->frames / (double)layer->music->rate;
}

void TamakiHitStream::reset_at(double p_sec) {
	const int64_t frame = std::max<int64_t>(0, (int64_t)llround(p_sec * (double)AudioServer::get_singleton()->get_mix_rate()));
	layer->reset_seek.store(frame, std::memory_order_release);
	layer->reset_generation.fetch_add(1);
}
