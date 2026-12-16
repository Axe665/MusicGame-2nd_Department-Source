#ifndef TAMAKI_STORYBOARD_SAMPLER_H
#define TAMAKI_STORYBOARD_SAMPLER_H

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/color.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/rid.hpp>
#include <godot_cpp/variant/vector2.hpp>

#include <map>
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
		int origin = 0;
		int texture_index = -1;
		bool has_commands = false;
		bool has_alpha = false;
		bool background_layer = false;
		double start_time = 0.0;
		double end_time = -1.0;
		double first_ms = 0.0;
		double last_ms = 0.0;
		double first_alpha = 1.0;
		double last_alpha = 1.0;
		int frames = 0;
		double frame_delay = 0.0;
		int loop_type = 0;
		bool can_be_additive = false;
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
	// 500ms 时间桶 + 长驻列表（对照 osu! storyboard / RhyDive 的 500ms bucket）：
	// 3936 个 sprite 里每个时刻只活跃几百个，draw/sample 不再逐帧求值全部对象。
	std::map<int, std::vector<int>> buckets;
	std::vector<int> persistent_indices;
	std::vector<int> active_indices;
	std::vector<uint8_t> active_mark;
	int active_bucket = -2147483647;
	double active_cache_ms = -1.0e300;
	// MultiMesh 快速路径用的轻量逐 sprite 字段，避免过滤时碰大 Sprite 结构。
	std::vector<uint8_t> sprite_background;
	std::vector<uint8_t> sprite_can_additive;
	std::vector<uint8_t> sprite_origin;
	std::vector<int> sprite_texture_index;
	void rebuild_active(double p_ms);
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
	// 贴图按去重后的素材编号缓存；纹理代次变化时由 set_textures() 整体刷新。
	std::vector<RID> texture_rids;
	std::vector<Vector2> texture_sizes;
	std::vector<real_t> texture_boost;
	int texture_version = -1;
	// MultiMesh 图集：每个素材槽 4 个 float (u0, v0, du, dv)，由 set_atlas_uv() 整体刷新。
	PackedFloat32Array atlas_uvs;
	int atlas_version = -1;
	bool atlas_ready = false;
	PackedFloat32Array mm_buffer;
	// 同一帧 normal / additive / 前景几个 pass 共用一次求值结果。
	std::vector<State> state_cache;
	std::vector<uint8_t> state_cache_visible;
	std::vector<uint32_t> state_cache_stamp;
	uint32_t state_cache_now = 1;
	double state_cache_ms = -1.0e300;

	const Command *command_at(Sprite &p_sprite, int p_kind, double p_ms) const;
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
	Dictionary sample(double p_ms);
	// 贴图数组和尺寸只在纹理代次变化时刷新，draw_layer 不再逐 sprite 查 Resource。
	bool set_textures(const Array &p_textures, const PackedVector2Array &p_sizes,
			const PackedFloat64Array &p_boost, int p_version);
	// 直接向 CanvasItem 提交一层故事板：C++ 里完成求值、剔除、变换和贴图。
	int draw_layer(const RID &p_canvas, const PackedInt32Array &p_indices, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
			Vector2 p_view_size);
	// 直接填写 MultiMesh (TRANSFORM_2D + COLOR + CUSTOM_DATA 图集 UV) 缓冲：
	// 返回 {count, needed, overflow, buffer}；未配置图集时 count = -1。
	bool set_atlas_uv(const PackedFloat32Array &p_uv_rects, int p_version);
	Dictionary fill_multimesh(const PackedInt32Array &p_indices, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
			Vector2 p_view_size, int p_capacity, bool p_skip_background);
	int sprite_count() const;
	void clear();

	TamakiStoryboardSampler();
	~TamakiStoryboardSampler();
};

} // namespace godot

#endif // TAMAKI_STORYBOARD_SAMPLER_H
