#pragma once

#include <godot_cpp/classes/audio_frame.hpp>
#include <godot_cpp/classes/audio_server.hpp>
#include <godot_cpp/classes/audio_stream.hpp>
#include <godot_cpp/classes/audio_stream_playback.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <vector>

namespace godot {

namespace hitmix {
constexpr int MAX_SAMPLES = 16;
constexpr int MAX_VOICES = 32;

struct Sample {
	bool valid = false;
	int rate = 48000;
	int frames = 0;
	std::vector<uint8_t> pcm; // mono s16le
};

struct Bank {
	Sample samples[MAX_SAMPLES];
};

// 只为泄漏回归测试：活着的 Bank 数量（换采样后旧 bank 必须在最后一个引用释放时消失）。
inline std::atomic<int> live_banks{ 0 };
struct BankDeleter {
	void operator()(Bank *p_bank) const {
		live_banks.fetch_sub(1, std::memory_order_relaxed);
		delete p_bank;
	}
};

struct Voice {
	bool active = false;
	int sample_id = -1;
	int64_t start_frame = 0;
	double pos = 0.0;
	double step = 1.0;
	float gain = 1.0f;
	// 声部自己持有一份 bank 引用：热换采样后旧 bank 仍随声部存活，最后一个引用释放时自动回收。
	std::shared_ptr<const Bank> bank;
};

struct Event {
	int sample_id = -1;
	int64_t target = -1;
	float pitch = 1.0f;
	float gain = 1.0f;
	bool cut = false;
};

struct Layer {
	// 只在每个 mix block 开始拷一次引用、主线程换 bank 时写一次；拷贝/赋值都在锁内，锁外做整 bank 拷贝。
	std::mutex bank_mutex;
	std::shared_ptr<const Bank> bank;
	std::atomic<uint32_t> now_head{ 0 };
	std::atomic<uint32_t> now_tail{ 0 };
	Event now[128];
	std::atomic<uint32_t> sched_head{ 0 };
	std::atomic<uint32_t> sched_tail{ 0 };
	Event sched[1024];
	std::atomic<uint32_t> reset_generation{ 1 };
	std::atomic<int64_t> reset_seek{ -1 };
};
} // namespace hitmix

class TamakiHitPlayback : public AudioStreamPlayback {
	GDCLASS(TamakiHitPlayback, AudioStreamPlayback)

	hitmix::Layer *layer = nullptr;
	float mix_rate = 48000.0f;
	double length_sec = 0.0;
	std::atomic<int64_t> playhead{ 0 };
	// 自 _start / seek / reset 以来真正混出的帧数。playhead 会被 seek 跳变，这个不会。
	std::atomic<int64_t> mixed_frames{ 0 };
	std::atomic<int64_t> pending_seek{ -1 };
	std::atomic<bool> active{ false };
	std::atomic<bool> stop_requested{ false };
	std::atomic<bool> drop_voices{ false };
	uint32_t seen_generation = 1;
	hitmix::Voice voices[hitmix::MAX_VOICES];

protected:
	static void _bind_methods();

public:
	void _start(double p_from_pos) override;
	void _stop() override;
	bool _is_playing() const override;
	double _get_playback_position() const override;
	void _seek(double p_position) override;
	int32_t _mix(AudioFrame *p_buffer, float p_rate_scale, int32_t p_frames) override;
	void drop_voices_now();
	int64_t get_playhead_frames() const;

	void set_layer(hitmix::Layer *p_layer, float p_mix_rate, double p_length);
};

class TamakiHitStream : public AudioStream {
	GDCLASS(TamakiHitStream, AudioStream)

	std::shared_ptr<hitmix::Layer> layer;
	double length_sec = 0.0;

protected:
	static void _bind_methods();

public:
	TamakiHitStream();
	~TamakiHitStream() override;

	double _get_length() const override;
	bool _is_monophonic() const override;
	Ref<AudioStreamPlayback> _instantiate_playback() const override;

	int get_layer_id() const;
	int get_live_bank_count() const;
	void set_length(double p_seconds);
	void set_sample(int p_sample_id, const PackedByteArray &p_pcm, int p_rate);
	void cut_sample(int p_sample_id);
	void push_hit(int p_sample_id, float p_pitch, float p_gain);
	void push_hit_at(int p_sample_id, double p_at_sec, float p_pitch, float p_gain);
	void reset_at(double p_sec);
};

} // namespace godot
