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

// 预解码的 BGM：s16le 立体声，采样率是解码时的 rate。统一混音时由同一个
// AudioStreamPlayback::_mix() 和打击音相加，输出采样率变化时按 rate/mix_rate 重采样。
struct Music {
	int64_t frames = 0;
	int rate = 48000;
	std::vector<int16_t> pcm; // interleaved L,R
};

struct Layer {
	// 只在每个 mix block 开始拷一次引用、主线程换 bank 时写一次；拷贝/赋值都在锁内，锁外做整 bank 拷贝。
	std::mutex bank_mutex;
	std::shared_ptr<const Bank> bank;
	// BGM 和打击音共用这一层：起播/块开始拷引用，之后混音线程不再持锁。
	std::mutex music_mutex;
	std::shared_ptr<const Music> music;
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
	std::shared_ptr<const hitmix::Music> music;
	double music_pos = 0.0; // 音乐源帧（不是输出帧）
	std::atomic<float> music_gain{ 1.0f };
	std::atomic<float> sfx_gain{ 1.0f };
	bool offline = false;
	// 设备回调观测（--audio-debug 基线）：块数、块长、最大块间隔。
	std::atomic<int64_t> mix_blocks{ 0 };
	std::atomic<int32_t> last_block_frames{ 0 };
	std::atomic<int64_t> last_block_ns{ 0 };
	std::atomic<int64_t> max_block_gap_ns{ 0 };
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
	// 唯一采样计数器：只有 _mix() 递增，seek 归零。
	int64_t get_mix_frames() const;
	int64_t get_mix_blocks() const;
	int32_t get_last_block_frames() const;
	double get_max_block_gap_ms() const;
	void set_gains(float p_music, float p_sfx);
	// 离线渲染用同一段 _mix()；不打开也不依赖 AudioServer/设备。
	void start_offline(double p_from_sec);
	godot::PackedByteArray render_offline(int32_t p_frames);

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
	// 统一混音：把整段 BGM 交给同一个 playback 混。pcm 是 s16le 立体声交错。
	void set_music(const PackedByteArray &p_pcm, int p_rate);
	void clear_music();
	double get_music_seconds() const;
};

} // namespace godot
