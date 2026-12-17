#ifndef TAMAKI_STORYBOARD_SAMPLER_H
#define TAMAKI_STORYBOARD_SAMPLER_H

#include <godot_cpp/classes/multi_mesh.hpp>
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

#include <cmath>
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
		int from_offset = 0;
		int from_len = 0;
		int to_offset = 0;
		int to_len = 0;
		// P,A/H/V 省略结束时间：从 start 一直生效到 sprite 结束/下一条同类命令。
		bool open_end = false;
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
		// 热字段集中在前：采样只碰这些，初/终态移到并排数组里。
		Vector2 base;
		double start_time = 0.0;
		double end_time = -1.0;
		double first_ms = 0.0;
		double last_ms = 0.0;
		double frame_delay = 0.0;
		int origin = 0;
		int texture_index = -1;
		int order = 0;
		int layer_id = 1;
		int frames = 0;
		int loop_type = 0;
		bool has_commands = false;
		bool has_alpha = false;
		bool background_layer = false;
		bool can_be_additive = false;
		uint16_t kind_mask = 0;
		int offset[11] = { 0 };
		int count[11] = { 0 };
		int cursor[11] = { -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 };
	};

	std::vector<Command> commands;
	// 所有命令的 from/to 数值平铺在一块：避免每条命令两个小 vector 的指针跳转与碎片。
	std::vector<double> command_values;
	std::vector<Sprite> sprites;
	std::vector<State> initial_states;
	std::vector<State> final_states;
	std::vector<uint8_t> initial_visible_flags;
	std::vector<uint8_t> final_visible_flags;
	// 500ms 时间桶 + 长驻列表（对照 osu! storyboard / RhyDive 的 500ms bucket）：
	// 3936 个 sprite 里每个时刻只活跃几百个，draw/sample 不再逐帧求值全部对象。
	std::map<int, std::vector<int>> buckets;
	std::vector<int> persistent_indices;
	std::vector<int> active_indices;
	std::vector<std::vector<int>> active_layers;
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
	// 批量 MultiMesh 路径：每个 pass 的静态索引顺序（与调用方 _mm_indices 完全一致）和
	// 是否只收 additive，加上按活跃桶缓存的活跃索引列表与复用缓冲。
	std::vector<std::vector<int>> pass_order;
	std::vector<uint8_t> pass_additive;
	std::vector<std::vector<int>> active_pass;
	std::vector<PackedFloat32Array> pass_buffers;
	std::vector<MultiMesh *> pass_meshes;
	struct EvalPlan {
		struct Scalar {
			double start = 0.0;
			double end = 0.0;
			double a = 0.0;
			double b = 0.0;
			int easing = 0;
			uint8_t valid = 0;
		};
		// 常用标量插值（X/Y/SCALE/ROTATION/ALPHA）内联在 plan 里，避免每帧再跳 commands/command_values。
		Scalar scalar[5];
		double from_ms = 0.0;
		double until_ms = -1.0e300;
		Vector2 base;
		Vector2 move_val;
		Vector2 vector_val = Vector2(1, 1);
		double x_val = 0.0;
		double y_val = 0.0;
		double scale_val = 1.0;
		double rotation_val = 0.0;
		double alpha_val = 1.0;
		Color colour_val = Color(1, 1, 1);
		int active_cmd[11] = { 0 };
		uint16_t kind_mask = 0;
		uint16_t active_mask = 0;
		bool has_alpha = false;
		bool additive_val = false;
		bool flip_h_val = false;
		bool flip_v_val = false;
	};
	static int scalar_slot_for(int p_kind) {
		switch (p_kind) {
			case 1: return 0; // X
			case 2: return 1; // Y
			case 3: return 2; // SCALE
			case 5: return 3; // ROTATION
			case 7: return 4; // ALPHA
			default: return -1;
		}
	}
	static double eval_scalar(const EvalPlan::Scalar &p_s, double p_ms);
	std::vector<EvalPlan> plans;
	std::vector<uint8_t> plan_valid;
	std::vector<uint8_t> plan_supported;
	bool build_plan(int p_index, double p_ms, double &r_until_ms);
	State eval_plan(int p_index, double p_ms, bool &r_visible) const;
	bool fill_pass(const int *p_indices, int p_index_count, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
			Vector2 p_view_size, bool p_skip_background, int p_capacity, float *r_dst,
			int &r_count, int &r_needed, bool &r_overflow, const float *p_uvs,
			int p_uv_limit, bool p_use_plan = false);
	// 同一帧 normal / additive / 前景几个 pass 共用一次求值结果。
	std::vector<State> state_cache;
	std::vector<uint8_t> state_cache_visible;
	std::vector<uint32_t> state_cache_stamp;
	// 旋转角到 sin/cos 的逐 sprite 缓存：静止状态跨帧直接复用，避免每帧重算三角函数。
	std::vector<double> rot_cache_deg;
	std::vector<real_t> rot_cache_cos;
	std::vector<real_t> rot_cache_sin;
	std::vector<uint8_t> rot_cache_valid;
	uint32_t state_cache_now = 1;
	double state_cache_ms = -1.0e300;
	// 跨帧静态缓存：某段时间内所有命令都在端点、状态不变时直接复用，不重跑 fill_state。
	std::vector<State> static_state;
	std::vector<double> static_from_ms;
	std::vector<double> static_until_ms;
	std::vector<uint8_t> static_valid;

	const Command *command_at(Sprite &p_sprite, int p_kind, double p_ms) const;
	int pick_indices(const int *p_indices, int p_count, Vector2 p_point, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset);
	int draw_indices(const int *p_indices, int p_count, const RID &p_canvas, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
			Vector2 p_view_size);
	State sample_state(Sprite &p_sprite, int p_index, double p_ms, bool &r_visible,
			double *r_next_ms = nullptr) const;
	void fill_state(Sprite &p_sprite, double p_ms, double p_alpha, State &r_out,
			double *r_next_ms = nullptr) const;
	double sample_float(const Command &p_command, double p_ms, double p_fallback) const;
	Vector2 sample_vec2(const Command &p_command, double p_ms, Vector2 p_fallback) const;
	Color sample_colour(const Command &p_command, double p_ms) const;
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
	// 单 sprite 数值修改原地同步：命令条数/时间段不变时只重写数值并清该对象缓存；
	// 结构变了返回 false，由调用方退回 setup() 完整重建。
	bool update_sprite(int p_index, Object *p_sprite, int p_texture_index = -1);
	// 单个 sprite 在 ms 的状态（含 visible/flip 后的 scale/frame/additive）。
	Dictionary sample_sprite(int p_index, double p_ms);
	// 在一层 sprite 下标里按屏幕坐标拾取最上层对象（order 大者优先），未命中返回 -1。
	int pick(Vector2 p_point, const PackedInt32Array &p_indices, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset, Vector2 p_view_size);
	// 按 Storyboard.LAYERS 顺序的图层号，只遍历该层当前时间桶的活跃对象。
	int pick_layer_id(Vector2 p_point, int p_layer, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset, Vector2 p_view_size);
	// 贴图数组和尺寸只在纹理代次变化时刷新，draw_layer 不再逐 sprite 查 Resource。
	bool set_textures(const Array &p_textures, const PackedVector2Array &p_sizes,
			const PackedFloat64Array &p_boost, int p_version);
	// 直接向 CanvasItem 提交一层故事板：C++ 里完成求值、剔除、变换和贴图。
	int draw_layer(const RID &p_canvas, const PackedInt32Array &p_indices, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
			Vector2 p_view_size);
	int draw_layer_id(const RID &p_canvas, int p_layer, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
			Vector2 p_view_size);
	// 读数用：当前时刻可见对象总数与隐藏层过滤后的可见数量 [visible, total]。
	PackedInt32Array counts_visible(double p_ms, int p_hidden_mask);
	// 直接填写 MultiMesh (TRANSFORM_2D + COLOR + CUSTOM_DATA 图集 UV) 缓冲：
	// 返回 {count, needed, overflow, buffer}；未配置图集时 count = -1。
	bool set_atlas_uv(const PackedFloat32Array &p_uv_rects, int p_version);
	Dictionary fill_multimesh(const PackedInt32Array &p_indices, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
			Vector2 p_view_size, int p_capacity, bool p_skip_background);
	// 一次调用填完所有 pass 并直接设置 MultiMesh：返回 [count..., fill_us, apply_us]，
	// 失败（未配置/图集就绪前/pass 数不匹配）返回空数组。
	bool set_multimesh_passes(const Array &p_indices_list, const PackedByteArray &p_additive_flags);
	PackedInt32Array fill_multimeshes(const Array &p_meshes, double p_ms,
			real_t p_field_scale, Vector2 p_field_offset, Vector2 p_view_size,
			bool p_skip_background);
	int sprite_count() const;
	void clear();

	TamakiStoryboardSampler();
	~TamakiStoryboardSampler();
};

} // namespace godot

#endif // TAMAKI_STORYBOARD_SAMPLER_H
