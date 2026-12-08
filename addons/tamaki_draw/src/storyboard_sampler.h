#ifndef TAMAKI_STORYBOARD_SAMPLER_H
#define TAMAKI_STORYBOARD_SAMPLER_H

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/color.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/vector2.hpp>

#include <vector>

namespace godot {

// osu! storyboard 的逐帧状态求值。解析后一次性 setup()，之后每帧 sample()
// 返回一排 Packed 数组，GDScript 只负责把值写回 State 和提交绘制。
class TamakiStoryboardSampler : public RefCounted {
	GDCLASS(TamakiStoryboardSampler, RefCounted)

public:
	struct Command {
		double start = 0.0;
		double end = 0.0;
		int easing = 0;
		std::vector<double> from;
		std::vector<double> to;
	};

	struct State {
		Vector2 pos;
		Vector2 scale = Vector2(1, 1);
		double rotation = 0.0;
		double alpha = 1.0;
		Color colour = Color(1, 1, 1);
		int frame = 0;
		bool additive = false;
	};

private:
	struct Sprite {
		Vector2 base;
		bool has_commands = false;
		bool has_alpha = false;
		double start_time = 0.0;
		double end_time = -1.0;
		double first_ms = 0.0;
		double last_ms = 0.0;
		double first_alpha = 1.0;
		double last_alpha = 1.0;
		int frames = 0;
		double frame_delay = 0.0;
		int loop_type = 0;
		int offset[11] = { 0 };
		int count[11] = { 0 };
		int cursor[11] = { -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 };
		State final_state;
		bool final_visible = false;
		State initial_state;
		bool initial_visible = false;
	};

	std::vector<Command> commands;
	std::vector<Sprite> sprites;
	bool configured = false;
	// 每帧复用同一组 Packed 数组：调用方当场消费，下一帧可以原地重写。
	PackedInt32Array out_indices;
	PackedVector2Array out_positions;
	PackedVector2Array out_scales;
	PackedFloat64Array out_rotations;
	PackedFloat64Array out_alphas;
	PackedColorArray out_colours;
	PackedInt32Array out_frames;
	PackedByteArray out_additive;

	const Command *command_at(Sprite &p_sprite, int p_kind, double p_ms) const;
	State sample_state(Sprite &p_sprite, double p_ms, bool &r_visible) const;
	void fill_state(Sprite &p_sprite, double p_ms, double p_alpha, State &r_out) const;
	static double sample_float(const Command &p_command, double p_ms, double p_fallback);
	static Vector2 sample_vec2(const Command &p_command, double p_ms, Vector2 p_fallback);
	static Color sample_colour(const Command &p_command, double p_ms);
	static double apply_easing(int p_id, double p_t);

protected:
	static void _bind_methods();

public:
	bool setup(const Array &p_sprites);
	Dictionary sample(double p_ms);
	int sprite_count() const;
	void clear();

	TamakiStoryboardSampler();
	~TamakiStoryboardSampler();
};

} // namespace godot

#endif // TAMAKI_STORYBOARD_SAMPLER_H
