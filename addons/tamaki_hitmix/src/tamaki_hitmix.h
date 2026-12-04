#pragma once

#include <godot_cpp/classes/audio_frame.hpp>
#include <godot_cpp/classes/audio_server.hpp>
#include <godot_cpp/classes/audio_stream.hpp>
#include <godot_cpp/classes/audio_stream_playback.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>

#include <atomic>
#include <cstdint>
#include <memory>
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

struct Voice {
	bool active = false;
	int sample_id = -1;
	int64_t start_frame = 0;
	double pos = 0.0;
	double step = 1.0;
	float gain = 1.0f;
	Bank *bank = nullptr;
};

struct Event {
	int sample_id = -1;
	int64_t target = -1;
	float pitch = 1.0f;
	float gain = 1.0f;
	bool cut = false;
};

struct Layer {
	std::shared_ptr<Bank> bank_owner;
	std::atomic<Bank *> bank_raw{ nullptr };
	std::vector<std::shared_ptr<Bank>> retired_banks;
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
	std::atomic<int64_t> pending_seek{ -1 };
	std::atomic<bool> active{ false };
	std::atomic<bool> stop_requested{ false };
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
	void set_length(double p_seconds);
	void set_sample(int p_sample_id, const PackedByteArray &p_pcm, int p_rate);
	void cut_sample(int p_sample_id);
	void push_hit(int p_sample_id, float p_pitch, float p_gain);
	void push_hit_at(int p_sample_id, double p_at_sec, float p_pitch, float p_gain);
	void reset_at(double p_sec);
};

} // namespace godot
