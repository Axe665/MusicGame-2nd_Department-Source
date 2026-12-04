#include "tamaki_hitmix.h"

#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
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
}

void TamakiHitPlayback::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_playhead_frames"), &TamakiHitPlayback::get_playhead_frames);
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
	stop_requested.store(false);
	// 声部里的 bank 只在混音线程释放：主线程 reset 可能回收掉音频线程正在用的旧 bank。
	drop_voices.store(true);
	seen_generation = layer ? layer->reset_generation.load() : 1;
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

bool TamakiHitPlayback::_is_playing() const {
	if (!active) {
		return false;
	}
	if (length_sec > 0.0) {
		return (double)playhead.load() / mix_rate < length_sec;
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
	(void)p_rate_scale; // 打击音层固定原速；pitch 由每个事件自己的 e.pitch 控制。

	Layer &l = *layer;
	if (stop_requested.exchange(false)) {
		drop_voices_now();
	}
	const uint32_t generation = l.reset_generation.load();
	const int64_t reset = l.reset_seek.exchange(-1);
	if (generation != seen_generation || reset >= 0) {
		seen_generation = generation;
		mixed_frames.store(0);
		if (reset >= 0) {
			playhead.store(std::max<int64_t>(0, reset));
		}
		l.now_tail.store(l.now_head.load());
		l.sched_tail.store(l.sched_head.load());
		drop_voices_now();
	}

	const int64_t seek = pending_seek.exchange(-1);
	if (seek >= 0) {
		mixed_frames.store(0);
		playhead.store(std::max<int64_t>(0, seek));
		l.now_tail.store(l.now_head.load());
		l.sched_tail.store(l.sched_head.load());
		drop_voices_now();
	}

	if (length_sec > 0.0 && (double)playhead.load() / mix_rate >= length_sec) {
		drop_voices_now();
		return 0;
	}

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
			p_buffer[out].left += sample * v.gain;
			p_buffer[out].right += sample * v.gain;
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
	return p_frames;
}

TamakiHitStream::TamakiHitStream() {
	layer = std::make_shared<hitmix::Layer>();
	g_layer_keepalive.push_back(layer);
}

TamakiHitStream::~TamakiHitStream() = default;

double TamakiHitStream::_get_length() const {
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

void TamakiHitStream::reset_at(double p_sec) {
	const int64_t frame = std::max<int64_t>(0, (int64_t)llround(p_sec * (double)AudioServer::get_singleton()->get_mix_rate()));
	layer->reset_seek.store(frame, std::memory_order_release);
	layer->reset_generation.fetch_add(1);
}
