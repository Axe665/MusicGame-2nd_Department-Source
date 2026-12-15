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
#include <godot_cpp/variant/rid.hpp>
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
		bool anchor_h = false;
		bool anchor_v = false;
	};

private:
	struct Sprite {
		Vector2 base;
		int origin = 0;
		int texture_index = -1;
		bool has_commands = false;
		bool has_alpha = false;
		double start_time = 0.0;
		double end_time = -1.0;
		double first_ms = 0.0;
		double last_ms = 0.0;
		double first_alpha = 1.0;
		double last_alpha = 1.0;
		double earliest_ms = 0.0;
		int frames = 0;
		double frame_delay = 0.0;
		int loop_type = 0;
		bool flag_permanent[11] = { false };
		std::vector<int> texture_slots;
		int base_texture_index = -1;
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
	PackedByteArray out_anchors;
	// 贴图按去重后的素材编号缓存；纹理代次变化时由 set_textures() 整体刷新。
	std::vector<RID> texture_rids;
	std::vector<Vector2> texture_sizes;
	std::vector<real_t> texture_boost;
	// 每张素材在图集里的归一化 UV 位置/尺寸。
	std::vector<Vector2> texture_uv_pos;
	std::vector<Vector2> texture_uv_size;
	int texture_version = -1;

	const Command *command_at(Sprite &p_sprite, int p_kind, double p_ms) const;
	bool flag_active(Sprite &p_sprite, int p_kind, double p_ms) const;
	State sample_state(Sprite &p_sprite, double p_ms, bool &r_visible) const;
	void fill_state(Sprite &p_sprite, double p_ms, double p_alpha, State &r_out) const;
	static double sample_float(const Command &p_command, double p_ms, double p_fallback);
	static Vector2 sample_vec2(const Command &p_command, double p_ms, Vector2 p_fallback);
	static Color sample_colour(const Command &p_command, double p_ms);
	static double apply_easing(int p_id, double p_t);
	static Vector2 anchor_for(int p_origin, Vector2 p_size);
	static Color item_colour(const Color &p_base, double p_alpha, bool p_additive,
			Vector2 p_size, Vector2 p_scale, Vector2 p_canvas);
	static bool sprite_intersects(Vector2 p_view, Vector2 p_pos, Vector2 p_size,
			Vector2 p_anchor, Vector2 p_scale, double p_rotation);

protected:
	static void _bind_methods();

public:
	bool setup(const Array &p_sprites, const PackedInt32Array &p_texture_index = PackedInt32Array());
	bool setup_frames(const Array &p_sprites, const PackedInt32Array &p_texture_index = PackedInt32Array());
	Dictionary sample(double p_ms);
	// 贴图数组和尺寸只在纹理代次变化时刷新，draw_layer 不再逐 sprite 查 Resource。
	bool set_textures(const Array &p_textures, const PackedVector2Array &p_sizes,
			const PackedFloat64Array &p_boost, int p_version,
			const PackedVector2Array &p_uv_pos = PackedVector2Array(),
			const PackedVector2Array &p_uv_size = PackedVector2Array());
	// 直接向 CanvasItem 提交一层故事板：C++ 里完成求值、剔除、变换和贴图。
	// 顶点颜色 alpha 为负表示 P,A 加色，配合预乘混合着色器保持同层文件顺序。
	int draw_layers(const RID &p_canvas, const PackedInt32Array &p_indices, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset, Vector2 p_view_size);
	int draw_layer(const RID &p_canvas, const PackedInt32Array &p_indices, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
			Vector2 p_view_size);
	bool setup_impl(const Array &p_sprites, const PackedInt32Array &p_texture_index);
	int sprite_count() const;
	void clear();

	TamakiStoryboardSampler();
	~TamakiStoryboardSampler();
};

} // namespace godot

#endif // TAMAKI_STORYBOARD_SAMPLER_H
