#pragma once

#include <godot_cpp/classes/audio_frame.hpp>
#include <godot_cpp/classes/audio_server.hpp>
#include <godot_cpp/classes/audio_stream.hpp>
#include <godot_cpp/classes/audio_stream_playback.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <vector>

namespace godot {

namespace hitmix {
constexpr int MAX_SAMPLES = 16;
constexpr int MAX_VOICES = 32;
constexpr int FFT_SIZE = 1024;
constexpr int FFT_BANDS = 256;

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
	// 已含等功率声像系数：pan=0 时等于事件 gain（与没有 pan 时的乘法顺序逐位相同）。
	float gain_left = 1.0f;
	float gain_right = 1.0f;
	// 声部自己持有一份 bank 引用：热换采样后旧 bank 仍随声部存活，最后一个引用释放时自动回收。
	std::shared_ptr<const Bank> bank;
};

struct Event {
	int sample_id = -1;
	int64_t target = -1;
	float pitch = 1.0f;
	float gain = 1.0f;
	float pan = 0.0f; // -1 左 .. +1 右，等功率，0 为原样
	bool cut = false;
};

// 预解码的 BGM：s16le 立体声，采样率是解码时的 rate。统一混音时由同一个
// AudioStreamPlayback::_mix() 和打击音相加，输出采样率变化时按 rate/mix_rate 重采样。
struct Music {
	int64_t frames = 0;
	int rate = 48000;
	std::vector<int16_t> pcm; // interleaved L,R
};

// 流式 BGM：固定容量的单生产者/单消费者环，PCM 已是输出采样率（s16le 立体声）。
// 生产者是 GDScript 解码线程（push_music_pcm），消费者是音频线程（_mix 只读）。
struct MusicRing {
	std::vector<int16_t> pcm; // interleaved L,R
	uint32_t capacity = 0; // frames
	int rate = 48000;
	int64_t length_frames = 0;
	std::atomic<uint64_t> head{ 0 }; // 生产者发布的帧数
	std::atomic<uint64_t> tail{ 0 }; // 音频线程已消费的帧数
	std::atomic<uint32_t> generation{ 1 };
	std::atomic<bool> eof{ false };
	std::atomic<int64_t> underruns{ 0 };
};

// tempo（变速不变调）：流式 BGM 的源消费状态。WSOLA 只改“读源”这一步，
// 滤波/限幅仍在它之后；rate==1 时整段旁路，不碰这些缓冲。
struct WsolaState {
	bool allocated = false;
	double rate = 0.0; // 0 = 未激活
	int w = 0; // 窗长（帧）
	int h = 0; // 合成跳距 = w/2
	int r = 0; // 搜索半径
	int decim = 4; // NCC 抽取倍数
	int hist_len = 0; // 源历史环（帧）
	int dec_len = 0; // 抽取 mono 环（组）
	int64_t pulled = 0; // 已拉入历史的源帧数（从 reset 起算）
	int64_t s_prev = 0; // 上一合成帧的源起点
	int64_t gen = 0; // 已生成的合成帧数
	int64_t delivered = 0; // 已交付的输出帧数
	std::vector<float> hist_l;
	std::vector<float> hist_r;
	std::vector<float> hist_mono;
	std::vector<float> dec; // 4× 盒式抽取 mono，按组
	std::vector<float> ola_l;
	std::vector<float> ola_r;
	std::vector<float> ola_w; // 窗和（仅边界 != 1 时用来归一化）
	std::vector<float> win;
	std::vector<float> wcorr;
	float dec_acc = 0.0f;
	int dec_count = 0;
};

struct Layer {
	// 只在每个 mix block 开始拷一次引用、主线程换 bank 时写一次；拷贝/赋值都在锁内，锁外做整 bank 拷贝。
	std::mutex bank_mutex;
	std::shared_ptr<const Bank> bank;
	// BGM 和打击音共用这一层：起播/块开始拷引用，之后混音线程不再持锁。
	std::mutex music_mutex;
	std::shared_ptr<const Music> music;
	// 流式解码环：指针只换不删（旧环留在 keepalive 里），音频线程无锁读。
	std::atomic<hitmix::MusicRing *> stream{ nullptr };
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
	// 流式 BGM：环指针按块取一次，gen 变化时丢弃已在环里的旧位置数据。
	hitmix::MusicRing *ring = nullptr;
	uint32_t seen_stream_gen = 0;
	double ring_pos = 0.0;
	hitmix::WsolaState ws;
	std::atomic<float> music_gain{ 1.0f };
	std::atomic<float> sfx_gain{ 1.0f };
	// 最近一次 _mix 的速率：长度判定要把它换算成输出时长（源 30s @0.75 => 输出 40s）。
	std::atomic<float> rate_scale{ 1.0f };
	// 原生循环（对齐 BASS BassFlags.Loop）：生产者反复喂同一段 PCM，混音器到长度不停。
	std::atomic<bool> loop_enabled{ false };
	// Master 前瞻限幅：lookahead 帧的延迟线 + 滑动窗口峰值 + 释放。离线渲染同样走它。
	std::vector<float> limit_l;
	std::vector<float> limit_r;
	std::vector<float> limit_peak; // 单调队列的 |x|
	std::vector<uint64_t> limit_seq;
	int limit_head = 0;
	int limit_tail = 0;
	int limit_pos = 0;
	int limit_lookahead = 0;
	uint64_t limit_index = 0;
	float limit_gain = 1.0f;
	float limit_ceiling = 0.0f; // 由 dBFS 换算，见 _mix 初始化
	std::atomic<float> limit_release_ms{ 80.0f };
	// 效果链（统一混音末级、限幅之前）：RBJ 二阶低通 + duck 包络。
	// 控制端只写目标值，音频线程按 15ms 平滑 cutoff、按 duck 的进入/恢复时长插值音量与 cutoff。
	std::atomic<float> lp_cutoff_to{ 0.0f }; // 目标 cutoff；0/负 = 关闭
	std::atomic<float> lp_q{ 0.7071f };
	std::atomic<float> duck_gain_to{ 1.0f };
	std::atomic<float> duck_cutoff_to{ 0.0f }; // duck 期间的目标 cutoff；0/负 = 不额外低通
	std::atomic<float> duck_ramp_ms{ 100.0f };
	std::atomic<float> duck_release_ms{ 500.0f };
	std::atomic<uint32_t> duck_generation{ 0 };
	uint32_t seen_duck_generation = 0;
	float lp_base_cut = 0.0f;
	float lp_base_to = 0.0f;
	int lp_base_left = 0;
	float lp_base_step = 0.0f;
	float lp_duck_cut = 0.0f;
	float lp_duck_gain = 1.0f;
	int lp_duck_left = 0;
	float lp_duck_gain_step = 0.0f;
	float lp_duck_cut_step = 0.0f;
	int lp_coef_tick = 0;
	bool lp_active = false;
	float lp_b0 = 1.0f;
	float lp_b1 = 0.0f;
	float lp_b2 = 0.0f;
	float lp_a1 = 0.0f;
	float lp_a2 = 0.0f;
	float lp_z1[2] = { 0.0f, 0.0f };
	float lp_z2[2] = { 0.0f, 0.0f };
	// 实时振幅/频谱：1024 点 Hann 窗 FFT，双缓冲发布。
	float fft_hist[hitmix::FFT_SIZE];
	uint32_t fft_write = 0;
	std::atomic<uint32_t> amp_seq{ 0 };
	float amp_buf[2][2 + hitmix::FFT_BANDS];
	bool offline = false;
	// 设备回调观测（--audio-debug 基线）：块数、块长、最大块间隔。
	std::atomic<int64_t> mix_blocks{ 0 };
	std::atomic<int32_t> last_block_frames{ 0 };
	std::atomic<int64_t> last_block_ns{ 0 };
	std::atomic<int64_t> max_block_gap_ns{ 0 };
	uint32_t seen_generation = 1;
	hitmix::Voice voices[hitmix::MAX_VOICES];

	void mix_stream(AudioFrame *p_buffer, int32_t p_frames, float p_rate_scale);
	void mix_stream_bypass(AudioFrame *p_buffer, int32_t p_frames);
	void mix_stream_wsola(AudioFrame *p_buffer, int32_t p_frames);
	void reset_wsola();
	void alloc_wsola();
	void apply_effects(AudioFrame *p_buffer, int32_t p_frames);
	void reset_effects();
	void reset_limiter();
	void reset_analysis();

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
	void set_loop(bool p_on);
	bool is_looped() const;
	// 离线渲染用同一段 _mix()；不打开也不依赖 AudioServer/设备。
	void start_offline(double p_from_sec);
	godot::PackedByteArray render_offline(int32_t p_frames, float p_rate = 1.0f);
	// 流式 BGM 的欠载次数：每个出现缺样本的 block 记一次，只增不减。
	int64_t get_music_underruns() const;
	// [0]=L 峰值 [1]=R 峰值 [2..257]=256 个线性频段（0..Nyquist，最大幅度归一化到 1）。
	godot::PackedFloat32Array get_amplitudes();
	void set_limiter_release(float p_release_ms);
	double get_limiter_lookahead_ms() const;
	// 效果链：cutoff >= nyquist-1 或 <= 0 时旁路（与 lazer 的 AudioFilter 一致）。
	void set_lowpass(float p_cutoff_hz, float p_q = 0.7071f);
	float get_lowpass_cutoff() const;
	// 音量 + cutoff 同时插值；attack_ms 为进入时长，release_ms 留给 unduck()。
	void duck(float p_volume_scale, float p_cutoff_hz, float p_attack_ms, float p_release_ms);
	void unduck(float p_release_ms);
	float get_duck_volume() const;

	void set_layer(hitmix::Layer *p_layer, float p_mix_rate, double p_length);
};

class TamakiHitStream : public AudioStream {
	GDCLASS(TamakiHitStream, AudioStream)

	std::shared_ptr<hitmix::Layer> layer;
	double length_sec = 0.0;
	// 原生循环：起播时复制给 playback；playback 上的 set_loop() 可运行时切换。
	bool loop_enabled = false;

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
	void set_loop(bool p_on);
	bool is_looped() const;
	void set_sample(int p_sample_id, const PackedByteArray &p_pcm, int p_rate);
	void cut_sample(int p_sample_id);
	void push_hit(int p_sample_id, float p_pitch, float p_gain, float p_pan = 0.0f);
	void push_hit_at(int p_sample_id, double p_at_sec, float p_pitch, float p_gain, float p_pan = 0.0f);
	void reset_at(double p_sec);
	// 统一混音：把整段 BGM 交给同一个 playback 混。pcm 是 s16le 立体声交错。
	void set_music(const PackedByteArray &p_pcm, int p_rate);
	void clear_music();
	double get_music_seconds() const;

	// 流式 BGM：只分配固定长度的环，之后由 push_music_pcm 边解边喂。
	bool set_music_stream(int p_rate, double p_seconds);
	int push_music_pcm(const PackedByteArray &p_pcm, int64_t p_generation);
	void end_music_stream(int64_t p_generation);
	// seek：作废旧位置的数据并让生产者重新定位（生产者用新的 generation 推送）。
	void reset_music_stream();
	void clear_music_stream();
	int64_t get_music_stream_generation() const;
	int get_music_resident_bytes() const;
};

} // namespace godot
