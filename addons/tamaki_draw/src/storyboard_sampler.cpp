#include "storyboard_sampler.h"

#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/texture2d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/rect2.hpp>
#include <godot_cpp/variant/transform2d.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>

using namespace godot;

namespace {

const char *KINDS[11] = {
	"move", "x", "y", "scale", "vector", "rotation", "colour", "alpha",
	"additive", "flip_h", "flip_v"
};

enum Kind {
	MOVE = 0,
	X = 1,
	Y = 2,
	SCALE = 3,
	VECTOR = 4,
	ROTATION = 5,
	COLOUR = 6,
	ALPHA = 7,
	ADDITIVE = 8,
	FLIP_H = 9,
	FLIP_V = 10
};

const double ELASTIC_CONST = 2.0 * Math_PI / 0.3;
const double ELASTIC_CONST2 = 0.3 / 4.0;
const double BACK_CONST = 1.70158;
const double BACK_CONST2 = 1.70158 * 1.525;
const double BOUNCE_CONST = 1.0 / 2.75;
const double EXPO_OFFSET = 0.0009765625;
const int LAYER_COUNT = 6;

int layer_id_for(const String &p_layer) {
	if (p_layer == "Video") return 0;
	if (p_layer == "Background") return 1;
	if (p_layer == "Fail") return 2;
	if (p_layer == "Pass") return 3;
	if (p_layer == "Foreground") return 4;
	if (p_layer == "Overlay") return 5;
	return 1;
}

double offset_half() {
	return std::pow(2.0, -10.0) * std::sin((0.5 - ELASTIC_CONST2) * ELASTIC_CONST);
}

double offset_quarter() {
	return std::pow(2.0, -10.0) * std::sin((0.25 - ELASTIC_CONST2) * ELASTIC_CONST);
}

double offset_in_out() {
	return std::pow(2.0, -10.0) * std::sin((1.0 - ELASTIC_CONST2 * 1.5) * ELASTIC_CONST / 1.5);
}

double progress_of(const TamakiStoryboardSampler::Command &p_command, double p_ms) {
	const double span = p_command.end - p_command.start;
	if (span <= 0.0001) {
		return 1.0;
	}
	const double value = (p_ms - p_command.start) / span;
	return value < 0.0 ? 0.0 : (value > 1.0 ? 1.0 : value);
}

} // namespace

TamakiStoryboardSampler::TamakiStoryboardSampler() {}
TamakiStoryboardSampler::~TamakiStoryboardSampler() {}

void TamakiStoryboardSampler::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "sprites", "texture_index"), &TamakiStoryboardSampler::setup,
			DEFVAL(PackedInt32Array()));
	ClassDB::bind_method(D_METHOD("sample", "ms"), &TamakiStoryboardSampler::sample);
	ClassDB::bind_method(D_METHOD("update_sprite", "index", "sprite", "texture_index"),
			&TamakiStoryboardSampler::update_sprite, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("sample_sprite", "index", "ms"),
			&TamakiStoryboardSampler::sample_sprite);
	ClassDB::bind_method(D_METHOD("pick", "point", "indices", "ms", "field_scale",
			"field_offset", "view_size"), &TamakiStoryboardSampler::pick);
	ClassDB::bind_method(D_METHOD("pick_layer_id", "point", "layer", "ms", "field_scale",
			"field_offset", "view_size"), &TamakiStoryboardSampler::pick_layer_id);
	ClassDB::bind_method(D_METHOD("set_textures", "textures", "sizes", "boost", "version"),
			&TamakiStoryboardSampler::set_textures);
	ClassDB::bind_method(D_METHOD("draw_layer", "canvas", "indices", "ms", "field_scale",
			"field_offset", "additive_only", "view_size"),
			&TamakiStoryboardSampler::draw_layer);
	ClassDB::bind_method(D_METHOD("draw_layer_id", "canvas", "layer", "ms", "field_scale",
			"field_offset", "additive_only", "view_size"),
			&TamakiStoryboardSampler::draw_layer_id);
	ClassDB::bind_method(D_METHOD("counts_visible", "ms", "hidden_mask"),
			&TamakiStoryboardSampler::counts_visible);
	ClassDB::bind_method(D_METHOD("set_atlas_uv", "uv_rects", "version"),
			&TamakiStoryboardSampler::set_atlas_uv);
	ClassDB::bind_method(D_METHOD("fill_multimesh", "indices", "ms", "field_scale",
			"field_offset", "additive_only", "view_size", "capacity", "skip_background"),
			&TamakiStoryboardSampler::fill_multimesh, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("set_multimesh_passes", "indices_list", "additive_flags"),
			&TamakiStoryboardSampler::set_multimesh_passes);
	ClassDB::bind_method(D_METHOD("fill_multimeshes", "meshes", "ms", "field_scale",
			"field_offset", "view_size", "skip_background"),
			&TamakiStoryboardSampler::fill_multimeshes);
	ClassDB::bind_method(D_METHOD("sprite_count"), &TamakiStoryboardSampler::sprite_count);
	ClassDB::bind_method(D_METHOD("clear"), &TamakiStoryboardSampler::clear);
}

void TamakiStoryboardSampler::clear() {
	commands.clear();
	command_values.clear();
	sprites.clear();
	initial_states.clear();
	final_states.clear();
	initial_visible_flags.clear();
	final_visible_flags.clear();
	buckets.clear();
	persistent_indices.clear();
	active_indices.clear();
	active_layers.clear();
	active_mark.clear();
	active_bucket = -2147483647;
	active_cache_ms = -1.0e300;
	sprite_background.clear();
	sprite_can_additive.clear();
	sprite_origin.clear();
	sprite_texture_index.clear();
	atlas_uvs = PackedFloat32Array();
	atlas_version = -1;
	atlas_ready = false;
	state_cache.clear();
	state_cache_visible.clear();
	state_cache_stamp.clear();
	rot_cache_deg.clear();
	rot_cache_cos.clear();
	rot_cache_sin.clear();
	rot_cache_valid.clear();
	state_cache_now = 1;
	state_cache_ms = -1.0e300;
	static_state.clear();
	static_from_ms.clear();
	static_until_ms.clear();
	static_valid.clear();
	plans.clear();
	plan_valid.clear();
	plan_supported.clear();
	pass_order.clear();
	pass_additive.clear();
	active_pass.clear();
	pass_buffers.clear();
	pass_meshes.clear();
	configured = false;
}

int TamakiStoryboardSampler::sprite_count() const {
	return (int)sprites.size();
}

bool TamakiStoryboardSampler::setup(const Array &p_sprites,
		const PackedInt32Array &p_texture_index) {
	clear();
	sprites.reserve(p_sprites.size());
	const bool has_texture_index = p_texture_index.size() >= p_sprites.size();
	std::vector<double> sprites_first_alpha;
	std::vector<double> sprites_last_alpha;
	sprites_first_alpha.reserve(p_sprites.size());
	sprites_last_alpha.reserve(p_sprites.size());
	for (int i = 0; i < p_sprites.size(); i++) {
		Object *obj = p_sprites[i];
		if (obj == nullptr) {
			return false;
		}
		Sprite sprite;
		sprite.base = obj->get("pos");
		sprite.origin = obj->get("origin");
		sprite.order = obj->get("order");
		const String layer = obj->get("layer");
		sprite.layer_id = layer_id_for(layer);
		sprite.background_layer = layer == "Background" || layer == "Video";
		sprite.texture_index = has_texture_index ? p_texture_index[i] : -1;
		Array command_list = obj->get("commands");
		sprite.has_commands = !command_list.is_empty();
		sprite.start_time = obj->get("start_time");
		sprite.end_time = obj->get("end_time");
		sprite.first_ms = obj->get("first_ms");
		sprite.last_ms = obj->get("last_ms");
		const double first_alpha = obj->get("first_alpha");
		const double last_alpha = obj->get("last_alpha");
		sprites_first_alpha.push_back(first_alpha);
		sprites_last_alpha.push_back(last_alpha);
		sprite.frames = obj->get("frames");
		sprite.frame_delay = obj->get("frame_delay");
		sprite.loop_type = obj->get("loop_type");

		Dictionary timeline = obj->get("timeline");
		sprite.has_alpha = timeline.has("alpha");
		for (int kind = 0; kind < 11; kind++) {
			Array list = timeline.get(KINDS[kind], Array());
			sprite.offset[kind] = (int)commands.size();
			sprite.count[kind] = list.size();
			sprite.cursor[kind] = -1;
			for (int c = 0; c < list.size(); c++) {
				Object *cmd = list[c];
				if (cmd == nullptr) {
					return false;
				}
				Command command;
				command.start = cmd->get("start");
				command.end = cmd->get("end");
				command.easing = cmd->get("easing");
				command.open_end = (bool)cmd->get("open_end");
				Array from = cmd->get("from");
				Array to = cmd->get("to");
				command.from_offset = (int)command_values.size();
				command.from_len = (int)from.size();
				for (int k = 0; k < from.size(); k++) {
					command_values.push_back(from[k]);
				}
				command.to_offset = (int)command_values.size();
				command.to_len = (int)to.size();
				for (int k = 0; k < to.size(); k++) {
					command_values.push_back(to[k]);
				}
				commands.push_back(command);
			}
		}
		sprite.can_be_additive = sprite.count[ADDITIVE] > 0;
		uint16_t mask = 0;
		for (int kind = 0; kind < 11; kind++) {
			if (sprite.count[kind] > 0) {
				mask |= (uint16_t)(1u << kind);
			}
		}
		sprite.kind_mask = mask;
		sprites.push_back(std::move(sprite));
	}
	sprite_background.resize(sprites.size());
	sprite_can_additive.resize(sprites.size());
	sprite_origin.resize(sprites.size());
	sprite_texture_index.resize(sprites.size());
	for (int i = 0; i < (int)sprites.size(); i++) {
		sprite_background[i] = sprites[i].background_layer ? 1 : 0;
		sprite_can_additive[i] = sprites[i].can_be_additive ? 1 : 0;
		sprite_origin[i] = (uint8_t)sprites[i].origin;
		sprite_texture_index[i] = sprites[i].texture_index;
	}
	state_cache.resize(sprites.size());
	state_cache_visible.assign(sprites.size(), 0);
	state_cache_stamp.assign(sprites.size(), 0);
	rot_cache_deg.assign(sprites.size(), 0.0);
	rot_cache_cos.assign(sprites.size(), (real_t)1.0);
	rot_cache_sin.assign(sprites.size(), (real_t)0.0);
	rot_cache_valid.assign(sprites.size(), 0);
	static_state.resize(sprites.size());
	static_from_ms.assign(sprites.size(), 0.0);
	static_until_ms.assign(sprites.size(), -1.0e300);
	static_valid.assign(sprites.size(), 0);
	plans.resize(sprites.size());
	plan_valid.assign(sprites.size(), 0);
	plan_supported.assign(sprites.size(), 1);
	initial_states.resize(sprites.size());
	final_states.resize(sprites.size());
	initial_visible_flags.assign(sprites.size(), 0);
	final_visible_flags.assign(sprites.size(), 0);

	// 终态/初态在 setup 里各算一次：播放时绝大多数对象都停在这两端。
	for (int index = 0; index < (int)sprites.size(); index++) {
		Sprite &sprite = sprites[index];
		if (!sprite.has_commands) {
			continue;
		}
		// 初/终 alpha 只在 setup 用一次，挂在各 sprite 的 atomic/临时表里没必要。
		const double init_alpha = sprites_first_alpha[index];
		const double end_alpha = sprites_last_alpha[index];
		for (int kind = 0; kind < 11; kind++) {
			sprite.cursor[kind] = -1;
		}
		fill_state(sprite, sprite.first_ms, init_alpha, initial_states[index]);
		initial_visible_flags[index] = init_alpha > 0.004 ? 1 : 0;
		fill_state(sprite, sprite.last_ms + 0.0001, end_alpha, final_states[index]);
		final_visible_flags[index] = end_alpha > 0.004 ? 1 : 0;
		for (int kind = 0; kind < 11; kind++) {
			sprite.cursor[kind] = -1;
		}
	}
	// 时间桶：空命令/起点晚于终点不会可见，和 GDScript build_index 一致。
	const double bucket_ms = 500.0;
	const double max_span_ms = 20000.0;
	active_mark.assign(sprites.size(), 0);
	active_cache_ms = -1.0e300;
	for (int i = 0; i < (int)sprites.size(); i++) {
		const Sprite &sprite = sprites[i];
		if (!sprite.has_commands || sprite.end_time < sprite.start_time) {
			continue;
		}
		if (sprite.end_time - sprite.start_time > max_span_ms) {
			persistent_indices.push_back(i);
			continue;
		}
		const int from_bucket = (int)std::floor(sprite.start_time / bucket_ms);
		const int to_bucket = (int)std::floor(sprite.end_time / bucket_ms);
		for (int b = from_bucket; b <= to_bucket; b++) {
			buckets[b].push_back(i);
		}
	}
	configured = true;
	return true;
}

bool TamakiStoryboardSampler::update_sprite(int p_index, Object *p_sprite,
		int p_texture_index) {
	if (!configured || p_index < 0 || p_index >= (int)sprites.size() || p_sprite == nullptr) {
		return false;
	}
	Sprite &sprite = sprites[p_index];
	const String layer = p_sprite->get("layer");
	const int layer_id = layer_id_for(layer);
	const bool background_layer = layer == "Background" || layer == "Video";
	Array command_list = p_sprite->get("commands");
	const bool has_commands = !command_list.is_empty();
	const double start_time = p_sprite->get("start_time");
	const double end_time = p_sprite->get("end_time");
	const double first_ms = p_sprite->get("first_ms");
	const double last_ms = p_sprite->get("last_ms");
	const int frames = p_sprite->get("frames");
	const double frame_delay = p_sprite->get("frame_delay");
	const int loop_type = p_sprite->get("loop_type");
	Dictionary timeline = p_sprite->get("timeline");
	const bool has_alpha = timeline.has("alpha");
	if (has_commands != sprite.has_commands || start_time != sprite.start_time
			|| end_time != sprite.end_time || first_ms != sprite.first_ms
			|| last_ms != sprite.last_ms || frames != sprite.frames
			|| frame_delay != sprite.frame_delay || loop_type != sprite.loop_type
			|| background_layer != sprite.background_layer || layer_id != sprite.layer_id
			|| has_alpha != sprite.has_alpha) {
		return false;
	}
	// 先完整校验命令结构，任何变化都退回 setup() 整体重建。
	for (int kind = 0; kind < 11; kind++) {
		Array list = timeline.get(KINDS[kind], Array());
		if (list.size() != sprite.count[kind]) {
			return false;
		}
		const int base = sprite.offset[kind];
		for (int c = 0; c < list.size(); c++) {
			Object *cmd = list[c];
			if (cmd == nullptr) {
				return false;
			}
			const Command &existing = commands[base + c];
			Array from = cmd->get("from");
			Array to = cmd->get("to");
			if (existing.start != (double)cmd->get("start")
					|| existing.end != (double)cmd->get("end")
					|| existing.easing != (int)cmd->get("easing")
					|| existing.open_end != (bool)cmd->get("open_end")
					|| from.size() != existing.from_len || to.size() != existing.to_len) {
				return false;
			}
		}
	}
	sprite.base = p_sprite->get("pos");
	sprite.origin = p_sprite->get("origin");
	sprite.order = p_sprite->get("order");
	sprite.background_layer = background_layer;
	sprite.layer_id = layer_id;
	sprite.texture_index = p_texture_index;
	sprite.can_be_additive = sprite.count[ADDITIVE] > 0;
	for (int kind = 0; kind < 11; kind++) {
		Array list = timeline.get(KINDS[kind], Array());
		const int base = sprite.offset[kind];
		for (int c = 0; c < list.size(); c++) {
			Object *cmd = list[c];
			Command &existing = commands[base + c];
			Array from = cmd->get("from");
			Array to = cmd->get("to");
			for (int k = 0; k < existing.from_len; k++) {
				command_values[existing.from_offset + k] = from[k];
			}
			for (int k = 0; k < existing.to_len; k++) {
				command_values[existing.to_offset + k] = to[k];
			}
		}
	}
	const double first_alpha = p_sprite->get("first_alpha");
	const double last_alpha = p_sprite->get("last_alpha");
	for (int kind = 0; kind < 11; kind++) {
		sprite.cursor[kind] = -1;
	}
	if (sprite.has_commands) {
		fill_state(sprite, sprite.first_ms, first_alpha, initial_states[p_index]);
		initial_visible_flags[p_index] = first_alpha > 0.004 ? 1 : 0;
		fill_state(sprite, sprite.last_ms + 0.0001, last_alpha, final_states[p_index]);
		final_visible_flags[p_index] = last_alpha > 0.004 ? 1 : 0;
	} else {
		initial_states[p_index] = State();
		final_states[p_index] = State();
		initial_visible_flags[p_index] = 0;
		final_visible_flags[p_index] = 0;
	}
	for (int kind = 0; kind < 11; kind++) {
		sprite.cursor[kind] = -1;
	}
	sprite_background[p_index] = sprite.background_layer ? 1 : 0;
	sprite_can_additive[p_index] = sprite.can_be_additive ? 1 : 0;
	sprite_origin[p_index] = (uint8_t)sprite.origin;
	sprite_texture_index[p_index] = sprite.texture_index;
	state_cache_ms = -1.0e300;
	state_cache_now++;
	if (state_cache_now == 0) {
		std::fill(state_cache_stamp.begin(), state_cache_stamp.end(), 0);
		state_cache_now = 1;
	}
	plan_valid[p_index] = 0;
	plan_supported[p_index] = 1;
	static_valid[p_index] = 0;
	rot_cache_valid[p_index] = 0;
	active_bucket = -2147483647;
	active_cache_ms = -1.0e300;
	return true;
}

Dictionary TamakiStoryboardSampler::sample_sprite(int p_index, double p_ms) {
	Dictionary out;
	if (!configured || p_index < 0 || p_index >= (int)sprites.size()) {
		return out;
	}
	Sprite &sprite = sprites[p_index];
	bool visible = false;
	const State state = sample_state(sprite, p_index, p_ms, visible);
	out["visible"] = visible;
	out["pos"] = state.pos;
	out["scale"] = state.scale;
	out["rotation"] = state.rotation;
	out["alpha"] = state.alpha;
	out["colour"] = state.colour;
	out["frame"] = state.frame;
	out["additive"] = state.additive;
	out["origin"] = sprite.origin;
	out["order"] = sprite.order;
	return out;
}

int TamakiStoryboardSampler::pick_indices(const int *p_indices, int p_count, Vector2 p_point,
		double p_ms, real_t p_field_scale, Vector2 p_field_offset) {
	int best = -1;
	int best_order = -2147483647;
	for (int k = 0; k < p_count; k++) {
		const int index = p_indices[k];
		if (index < 0 || index >= (int)sprites.size()) {
			continue;
		}
		if (active_mark[index] == 0) {
			continue;
		}
		Sprite &sprite = sprites[index];
		const int tex_index = sprite.texture_index;
		if (tex_index < 0 || tex_index >= (int)texture_sizes.size()
				|| tex_index >= (int)texture_rids.size()
				|| !texture_rids[tex_index].is_valid()) {
			continue;
		}
		const Vector2 size = texture_sizes[tex_index];
		if (size.x <= 0.0f || size.y <= 0.0f) {
			continue;
		}
		bool visible = false;
		const State state = sample_state(sprite, index, p_ms, visible);
		if (!visible) {
			continue;
		}
		const real_t boost = tex_index < (int)texture_boost.size()
				? texture_boost[tex_index] : (real_t)1.0f;
		const Vector2 pos = p_field_offset + state.pos * p_field_scale;
		const Vector2 sprite_scale = state.scale * p_field_scale * boost;
		const double rotation = state.rotation * Math_PI / 180.0;
		const Vector2 anchor = anchor_for(sprite.origin, size);
		Vector2 local = (p_point - pos).rotated(-(real_t)rotation);
		local.x /= MAX(0.001f, sprite_scale.x);
		local.y /= MAX(0.001f, sprite_scale.y);
		if (!Rect2(-anchor, size).has_point(local)) {
			continue;
		}
		if (best < 0 || sprite.order >= best_order) {
			best_order = sprite.order;
			best = index;
		}
	}
	return best;
}

int TamakiStoryboardSampler::pick(Vector2 p_point, const PackedInt32Array &p_indices,
		double p_ms, real_t p_field_scale, Vector2 p_field_offset, Vector2 p_view_size) {
	if (!configured || sprites.empty() || texture_sizes.empty()) {
		return -1;
	}
	if (p_ms != active_cache_ms) {
		rebuild_active(p_ms);
	}
	return pick_indices(p_indices.ptr(), p_indices.size(), p_point, p_ms, p_field_scale,
			p_field_offset);
}

int TamakiStoryboardSampler::pick_layer_id(Vector2 p_point, int p_layer, double p_ms,
		real_t p_field_scale, Vector2 p_field_offset, Vector2 p_view_size) {
	if (!configured || sprites.empty() || texture_sizes.empty()
			|| p_layer < 0 || p_layer >= LAYER_COUNT) {
		return -1;
	}
	if (p_ms != active_cache_ms) {
		rebuild_active(p_ms);
	}
	const std::vector<int> &indices = active_layers[p_layer];
	if (indices.empty()) {
		return -1;
	}
	return pick_indices(indices.data(), (int)indices.size(), p_point, p_ms, p_field_scale,
			p_field_offset);
}

void TamakiStoryboardSampler::rebuild_active(double p_ms) {
	const int bucket_id = (int)std::floor(p_ms / 500.0);
	if (bucket_id == active_bucket) {
		active_cache_ms = p_ms;
		return;
	}
	active_bucket = bucket_id;
	for (const int index : active_indices) {
		if (index >= 0 && index < (int)active_mark.size()) {
			active_mark[index] = 0;
		}
	}
	active_indices.clear();
	const auto found = buckets.find(bucket_id);
	const std::vector<int> *bucket = found != buckets.end() ? &found->second : nullptr;
	size_t i = 0;
	size_t j = 0;
	while (i < persistent_indices.size() || (bucket != nullptr && j < bucket->size())) {
		int index;
		if (bucket == nullptr || j >= bucket->size()
				|| (i < persistent_indices.size() && persistent_indices[i] < (*bucket)[j])) {
			index = persistent_indices[i++];
		} else {
			index = (*bucket)[j++];
		}
		active_indices.push_back(index);
		if (index >= 0 && index < (int)active_mark.size()) {
			active_mark[index] = 1;
		}
	}
	active_pass.resize(pass_order.size());
	for (size_t p = 0; p < pass_order.size(); p++) {
		std::vector<int> &dst = active_pass[p];
		dst.clear();
		for (const int index : pass_order[p]) {
			if (active_mark[index] != 0) {
				dst.push_back(index);
			}
		}
	}
	active_layers.resize(LAYER_COUNT);
	for (std::vector<int> &layer : active_layers) {
		layer.clear();
	}
	for (const int index : active_indices) {
		const int layer = sprites[index].layer_id;
		if (layer >= 0 && layer < LAYER_COUNT) {
			active_layers[layer].push_back(index);
		}
	}
	active_cache_ms = p_ms;
}

const TamakiStoryboardSampler::Command *TamakiStoryboardSampler::command_at(
		Sprite &p_sprite, int p_kind, double p_ms) const {
	const int count = p_sprite.count[p_kind];
	if (count == 0) {
		return nullptr;
	}
	const Command *list = commands.data() + p_sprite.offset[p_kind];
	int cached = p_sprite.cursor[p_kind];
	if (cached >= 0 && cached < count) {
		if (list[cached].start <= p_ms &&
				(cached + 1 >= count || list[cached + 1].start > p_ms)) {
			return &list[cached];
		}
		for (int step = 1; step < 4; step++) {
			const int forward = cached + step;
			if (forward < count && list[forward].start <= p_ms &&
					(forward + 1 >= count || list[forward + 1].start > p_ms)) {
				p_sprite.cursor[p_kind] = forward;
				return &list[forward];
			}
			const int backward = cached - step;
			if (backward >= 0 && list[backward].start <= p_ms &&
					(backward + 1 >= count || list[backward + 1].start > p_ms)) {
				p_sprite.cursor[p_kind] = backward;
				return &list[backward];
			}
		}
	}
	int found = -1;
	if (count <= 6) {
		for (int i = 0; i < count; i++) {
			if (list[i].start <= p_ms) {
				found = i;
			} else {
				break;
			}
		}
	} else {
		int lo = 0;
		int hi = count - 1;
		while (lo <= hi) {
			const int mid = (lo + hi) / 2;
			if (list[mid].start <= p_ms) {
				found = mid;
				lo = mid + 1;
			} else {
				hi = mid - 1;
			}
		}
	}
	const int result = found >= 0 ? found : 0;
	p_sprite.cursor[p_kind] = result;
	return &list[result];
}

double TamakiStoryboardSampler::sample_float(const Command &p_command, double p_ms,
		double p_fallback) const {
	if (p_command.from_len <= 0) {
		return p_fallback;
	}
	const double *values = command_values.data();
	const double a = values[p_command.from_offset];
	const double b = p_command.to_len <= 0 ? a : values[p_command.to_offset];
	if (p_command.end - p_command.start <= 0.0001 || p_ms >= p_command.end) {
		return b;
	}
	if (p_command.easing == 0 && p_ms <= p_command.start) {
		return a;
	}
	const double progress = progress_of(p_command, p_ms);
	if (progress >= 1.0) {
		return b;
	}
	const double weight = p_command.easing == 0 ? progress : apply_easing(p_command.easing, progress);
	return a + (b - a) * weight;
}

Vector2 TamakiStoryboardSampler::sample_vec2(const Command &p_command, double p_ms,
		Vector2 p_fallback) const {
	if (p_command.from_len <= 0) {
		return p_fallback;
	}
	const double *values = command_values.data();
	const double ax = values[p_command.from_offset];
	const double ay = p_command.from_len > 1 ? values[p_command.from_offset + 1] : ax;
	const Vector2 a((real_t)ax, (real_t)ay);
	Vector2 b = a;
	if (p_command.to_len > 0) {
		const double bx = values[p_command.to_offset];
		const double by = p_command.to_len > 1 ? values[p_command.to_offset + 1] : bx;
		b = Vector2((real_t)bx, (real_t)by);
	}
	if (p_command.end - p_command.start <= 0.0001 || p_ms >= p_command.end) {
		return b;
	}
	if (p_command.easing == 0 && p_ms <= p_command.start) {
		return a;
	}
	const double progress = progress_of(p_command, p_ms);
	if (progress >= 1.0) {
		return b;
	}
	const double weight = p_command.easing == 0 ? progress : apply_easing(p_command.easing, progress);
	return a.lerp(b, (real_t)weight);
}

Color TamakiStoryboardSampler::sample_colour(const Command &p_command, double p_ms) const {
	if (p_command.from_len < 3) {
		return Color(1, 1, 1);
	}
	const double *values = command_values.data();
	const Color a((float)values[p_command.from_offset], (float)values[p_command.from_offset + 1],
			(float)values[p_command.from_offset + 2]);
	Color b = a;
	if (p_command.to_len >= 3) {
		b = Color((float)values[p_command.to_offset], (float)values[p_command.to_offset + 1],
				(float)values[p_command.to_offset + 2]);
	}
	if (p_command.end - p_command.start <= 0.0001 || p_ms >= p_command.end) {
		return b;
	}
	if (p_command.easing == 0 && p_ms <= p_command.start) {
		return a;
	}
	const double progress = progress_of(p_command, p_ms);
	if (progress >= 1.0) {
		return b;
	}
	const double weight = p_command.easing == 0 ? progress : apply_easing(p_command.easing, progress);
	return a.lerp(b, (float)weight);
}

void TamakiStoryboardSampler::fill_state(
		Sprite &p_sprite, double p_ms, double p_alpha, State &r_out,
		double *r_next_ms) const {
	double next_ms = r_next_ms != nullptr ? *r_next_ms : 1.0e300;
	const Command *base_commands = commands.data();
	auto note_command = [&](const Command *p_command, int p_kind, bool p_boolean) {
		if (r_next_ms == nullptr || p_command == nullptr) {
			return;
		}
		if (p_ms < p_command->start) {
			if (p_command->start < next_ms) next_ms = p_command->start;
			return;
		}
		if (p_boolean) {
			if (p_ms <= p_command->end) {
				if (p_command->end < next_ms) next_ms = p_command->end;
				return;
			}
		} else if (p_command->end - p_command->start > 0.0001 && p_ms < p_command->end) {
			if (p_ms < next_ms) next_ms = p_ms;
			return;
		}
		const Command *list = base_commands + p_sprite.offset[p_kind];
		const int idx = (int)(p_command - list);
		if (idx + 1 < p_sprite.count[p_kind] && list[idx + 1].start < next_ms) {
			next_ms = list[idx + 1].start;
		}
	};
	Vector2 pos = p_sprite.base;
	const Command *command = (p_sprite.kind_mask & (1u << MOVE)) ? command_at(p_sprite, MOVE, p_ms) : nullptr;
	if (command != nullptr) {
		note_command(command, MOVE, false);
		pos = sample_vec2(*command, p_ms, pos);
	}
	command = (p_sprite.kind_mask & (1u << X)) ? command_at(p_sprite, X, p_ms) : nullptr;
	if (command != nullptr) {
		note_command(command, X, false);
		pos.x = (real_t)sample_float(*command, p_ms, pos.x);
	}
	command = (p_sprite.kind_mask & (1u << Y)) ? command_at(p_sprite, Y, p_ms) : nullptr;
	if (command != nullptr) {
		note_command(command, Y, false);
		pos.y = (real_t)sample_float(*command, p_ms, pos.y);
	}
	Vector2 scale((real_t)1, (real_t)1);
	command = (p_sprite.kind_mask & (1u << SCALE)) ? command_at(p_sprite, SCALE, p_ms) : nullptr;
	if (command != nullptr) {
		note_command(command, SCALE, false);
		const real_t uniform = (real_t)sample_float(*command, p_ms, 1.0);
		scale = Vector2(uniform, uniform);
	}
	command = (p_sprite.kind_mask & (1u << VECTOR)) ? command_at(p_sprite, VECTOR, p_ms) : nullptr;
	if (command != nullptr) {
		note_command(command, VECTOR, false);
		scale = sample_vec2(*command, p_ms, scale);
	}
	double rotation = 0.0;
	command = (p_sprite.kind_mask & (1u << ROTATION)) ? command_at(p_sprite, ROTATION, p_ms) : nullptr;
	if (command != nullptr) {
		note_command(command, ROTATION, false);
		rotation = sample_float(*command, p_ms, 0.0);
	}
	Color colour(1, 1, 1);
	command = (p_sprite.kind_mask & (1u << COLOUR)) ? command_at(p_sprite, COLOUR, p_ms) : nullptr;
	if (command != nullptr) {
		note_command(command, COLOUR, false);
		colour = sample_colour(*command, p_ms);
	}
	bool additive = false;
	command = (p_sprite.kind_mask & (1u << ADDITIVE)) ? command_at(p_sprite, ADDITIVE, p_ms) : nullptr;
	if (command != nullptr) {
		note_command(command, ADDITIVE, true);
		additive = p_ms >= command->start && (command->open_end || p_ms <= command->end);
	}
	command = (p_sprite.kind_mask & (1u << FLIP_H)) ? command_at(p_sprite, FLIP_H, p_ms) : nullptr;
	if (command != nullptr) {
		note_command(command, FLIP_H, true);
		if (p_ms >= command->start && (command->open_end || p_ms <= command->end)) {
			scale.x = -scale.x;
		}
	}
	command = (p_sprite.kind_mask & (1u << FLIP_V)) ? command_at(p_sprite, FLIP_V, p_ms) : nullptr;
	if (command != nullptr) {
		note_command(command, FLIP_V, true);
		if (p_ms >= command->start && (command->open_end || p_ms <= command->end)) {
			scale.y = -scale.y;
		}
	}
	if (r_next_ms != nullptr && p_sprite.frames > 1 && p_sprite.frame_delay > 0.0) {
		next_ms = p_ms;
	}
	int index = 0;
	if (p_sprite.frames > 1 && p_sprite.frame_delay > 0.0) {
		const double elapsed = p_ms - p_sprite.first_ms;
		index = (int)((elapsed > 0.0 ? elapsed : 0.0) / p_sprite.frame_delay);
		if (p_sprite.loop_type == 1) {
			index = index < p_sprite.frames - 1 ? index : p_sprite.frames - 1;
		} else {
			index = index % p_sprite.frames;
		}
	}
	r_out.pos = pos;
	r_out.scale = scale;
	r_out.rotation = rotation;
	r_out.alpha = p_alpha;
	r_out.colour = colour;
	r_out.additive = additive;
	r_out.frame = index;
	if (r_next_ms != nullptr) {
		*r_next_ms = next_ms;
	}
}

TamakiStoryboardSampler::State TamakiStoryboardSampler::sample_state(
		Sprite &p_sprite, int p_index, double p_ms, bool &r_visible, double *r_next_ms) const {
	State state;
	if (!p_sprite.has_commands || p_ms < p_sprite.start_time || p_ms > p_sprite.end_time) {
		r_visible = false;
		return state;
	}
	if (p_ms >= p_sprite.last_ms) {
		r_visible = final_visible_flags[p_index] != 0;
		return final_states[p_index];
	}
	if (p_ms <= p_sprite.first_ms) {
		r_visible = initial_visible_flags[p_index] != 0;
		return initial_states[p_index];
	}
	double alpha = 1.0;
	double next_ms = 1.0e300;
	if (p_sprite.has_alpha) {
		const Command *alpha_command = command_at(p_sprite, ALPHA, p_ms);
		alpha = sample_float(*alpha_command, p_ms, 1.0);
		if (r_next_ms != nullptr && alpha_command != nullptr) {
			if (p_ms < alpha_command->start) {
				next_ms = alpha_command->start;
			} else if (alpha_command->end - alpha_command->start > 0.0001
					&& p_ms < alpha_command->end) {
				next_ms = p_ms;
			} else {
				const Command *list = commands.data() + p_sprite.offset[ALPHA];
				const int idx = (int)(alpha_command - list);
				if (idx + 1 < p_sprite.count[ALPHA] && list[idx + 1].start < next_ms) {
					next_ms = list[idx + 1].start;
				}
			}
		}
		if (alpha <= 0.004) {
			r_visible = false;
			return state;
		}
	}
	fill_state(p_sprite, p_ms, alpha, state, r_next_ms != nullptr ? &next_ms : nullptr);
	if (r_next_ms != nullptr) {
		*r_next_ms = next_ms;
	}
	r_visible = true;
	return state;
}

Vector2 TamakiStoryboardSampler::anchor_for(int p_origin, Vector2 p_size) {
	switch (p_origin) {
		case 1:
			return Vector2(p_size.x * 0.5f, 0.0f);
		case 2:
			return Vector2(p_size.x, 0.0f);
		case 3:
			return Vector2(0.0f, p_size.y * 0.5f);
		case 4:
			return p_size * 0.5f;
		case 5:
			return Vector2(p_size.x, p_size.y * 0.5f);
		case 6:
			return Vector2(0.0f, p_size.y);
		case 7:
			return Vector2(p_size.x * 0.5f, p_size.y);
		case 8:
			return p_size;
		default:
			return Vector2();
	}
}

Color TamakiStoryboardSampler::item_colour(const Color &p_base, double p_alpha, bool p_additive,
		Vector2 p_size, Vector2 p_scale, Vector2 p_canvas) {
	Color colour = p_base;
	if (colour.r > 0.94f && colour.g > 0.94f && colour.b > 0.94f) {
		if (p_size.x * p_size.y <= 16.0f && p_scale.x > p_canvas.x * 0.5f) {
			colour = Color(0.0f, 0.0f, 0.0f, colour.a);
		}
	}
	colour.a = (float)CLAMP(p_alpha, 0.0, 1.0) * colour.a;
	if (p_additive) {
		colour.a *= 0.35f;
	}
	return colour;
}

bool TamakiStoryboardSampler::sprite_intersects(Vector2 p_view, Vector2 p_pos, Vector2 p_size,
		Vector2 p_anchor, Vector2 p_scale, double p_rotation) {
	// 和 Vector2::rotated / length 同一套 float 运算，内联避免每次跨库调用。
	const Vector2 local = (p_size * 0.5f - p_anchor) * p_scale;
	const real_t angle = (real_t)p_rotation;
	const real_t sine = std::sin(angle);
	const real_t cosine = std::cos(angle);
	const Vector2 center = p_pos + Vector2(local.x * cosine - local.y * sine,
			local.x * sine + local.y * cosine);
	const Vector2 extent = p_size * p_scale;
	const real_t radius = std::sqrt(extent.x * extent.x + extent.y * extent.y) * 0.5f + 4.0f;
	const real_t min_x = -radius;
	const real_t min_y = -radius;
	const real_t max_x = min_x + (p_view.x + radius * 2.0f);
	const real_t max_y = min_y + (p_view.y + radius * 2.0f);
	return !(center.x < min_x || center.y < min_y || center.x >= max_x || center.y >= max_y);
}

bool TamakiStoryboardSampler::set_textures(const Array &p_textures,
		const PackedVector2Array &p_sizes, const PackedFloat64Array &p_boost, int p_version) {
	if (p_version == texture_version) {
		return true;
	}
	texture_version = p_version;
	texture_rids.clear();
	texture_sizes.clear();
	texture_boost.clear();
	texture_rids.reserve(p_textures.size());
	for (int i = 0; i < p_textures.size(); i++) {
		Texture2D *texture = Object::cast_to<Texture2D>(p_textures[i]);
		texture_rids.push_back(texture != nullptr ? texture->get_rid() : RID());
		texture_sizes.push_back(i < p_sizes.size() ? p_sizes[i] : Vector2());
		texture_boost.push_back(i < p_boost.size() ? (real_t)p_boost[i] : (real_t)1.0);
	}
	return true;
}

bool TamakiStoryboardSampler::set_atlas_uv(const PackedFloat32Array &p_uv_rects, int p_version) {
	if (p_version == atlas_version) {
		return atlas_ready;
	}
	atlas_version = p_version;
	atlas_uvs = p_uv_rects;
	atlas_ready = atlas_uvs.size() >= 4 && (atlas_uvs.size() % 4) == 0;
	return atlas_ready;
}

double TamakiStoryboardSampler::eval_scalar(const EvalPlan::Scalar &p_s, double p_ms) {
	if (p_s.end - p_s.start <= 0.0001 || p_ms >= p_s.end) {
		return p_s.b;
	}
	if (p_s.easing == 0 && p_ms <= p_s.start) {
		return p_s.a;
	}
	double value = (p_ms - p_s.start) / (p_s.end - p_s.start);
	if (value < 0.0) {
		value = 0.0;
	} else if (value > 1.0) {
		value = 1.0;
	}
	if (value >= 1.0) {
		return p_s.b;
	}
	const double weight = p_s.easing == 0 ? value : apply_easing(p_s.easing, value);
	return p_s.a + (p_s.b - p_s.a) * weight;
}

bool TamakiStoryboardSampler::build_plan(int p_index, double p_ms, double &r_until_ms) {
	Sprite &sprite = sprites[p_index];
	EvalPlan &plan = plans[p_index];
	plan.from_ms = p_ms;
	plan.active_mask = 0;
	plan.kind_mask = sprite.kind_mask;
	plan.has_alpha = sprite.has_alpha;
	plan.base = sprite.base;
	for (int si = 0; si < 5; si++) {
		plan.scalar[si].valid = 0;
	}
	double next_ms = 1.0e300;
	const Command *cmd_by_kind[11] = { nullptr };
	auto next_start_of = [&](const Command *p_cmd, int p_kind) -> double {
		if (p_cmd == nullptr) {
			return 1.0e300;
		}
		const Command *list = commands.data() + sprite.offset[p_kind];
		const int cmd_index = (int)(p_cmd - list);
		if (cmd_index + 1 < sprite.count[p_kind]) {
			return list[cmd_index + 1].start;
		}
		return 1.0e300;
	};
	const uint16_t mask = sprite.kind_mask;
	for (int kind = 0; kind < 11; kind++) {
		if (kind == ALPHA || !(mask & (1u << kind))) {
			continue;
		}
		const Command *cmd = command_at(sprite, kind, p_ms);
		cmd_by_kind[kind] = cmd;
		if (cmd == nullptr) {
			continue;
		}
		const bool boolean = kind == ADDITIVE || kind == FLIP_H || kind == FLIP_V;
		double boundary = 1.0e300;
		if (boolean) {
			if (p_ms < cmd->start) {
				boundary = cmd->start;
			} else if (cmd->open_end || p_ms <= cmd->end) {
				boundary = cmd->open_end ? 1.0e300
						: std::nextafter(cmd->end, 1.0e300);
				const double next_start = next_start_of(cmd, kind);
				if (next_start < boundary) {
					boundary = next_start;
				}
			} else {
				boundary = next_start_of(cmd, kind);
			}
		} else {
			const bool active = cmd->end - cmd->start > 0.0001 && p_ms >= cmd->start
					&& p_ms < cmd->end;
			if (active) {
				plan.active_mask |= (uint16_t)(1u << kind);
				plan.active_cmd[kind] = (int)(cmd - commands.data());
				const int slot = scalar_slot_for(kind);
				if (slot >= 0 && cmd->from_len >= 1) {
					const double *vals = command_values.data();
					EvalPlan::Scalar &sc = plan.scalar[slot];
					sc.start = cmd->start;
					sc.end = cmd->end;
					sc.a = vals[cmd->from_offset];
					sc.b = cmd->to_len > 0 ? vals[cmd->to_offset] : sc.a;
					sc.easing = cmd->easing;
					sc.valid = 1;
				}
				boundary = cmd->end;
				const double next_start = next_start_of(cmd, kind);
				if (next_start < boundary) {
					boundary = next_start;
				}
			} else if (p_ms < cmd->start) {
				boundary = cmd->start;
			} else {
				boundary = next_start_of(cmd, kind);
			}
		}
		if (boundary < next_ms) {
			next_ms = boundary;
		}
	}
	if (sprite.has_alpha) {
		const Command *acmd = (mask & (1u << ALPHA)) ? command_at(sprite, ALPHA, p_ms) : nullptr;
		cmd_by_kind[ALPHA] = acmd;
		if (acmd != nullptr) {
			const bool active = acmd->end - acmd->start > 0.0001 && p_ms >= acmd->start
					&& p_ms < acmd->end;
			double boundary;
			if (active) {
				plan.active_mask |= (uint16_t)(1u << ALPHA);
				plan.active_cmd[ALPHA] = (int)(acmd - commands.data());
				if (acmd->from_len >= 1) {
					const double *vals = command_values.data();
					EvalPlan::Scalar &sc = plan.scalar[4];
					sc.start = acmd->start;
					sc.end = acmd->end;
					sc.a = vals[acmd->from_offset];
					sc.b = acmd->to_len > 0 ? vals[acmd->to_offset] : sc.a;
					sc.easing = acmd->easing;
					sc.valid = 1;
				}
				boundary = acmd->end;
				const double next_start = next_start_of(acmd, ALPHA);
				if (next_start < boundary) {
					boundary = next_start;
				}
			} else if (p_ms < acmd->start) {
				boundary = acmd->start;
			} else {
				boundary = next_start_of(acmd, ALPHA);
			}
			if (boundary < next_ms) {
				next_ms = boundary;
			}
		}
	}
	if (next_ms <= p_ms) {
		return false;
	}
	// 端点/布尔类把当前值缓存进 plan；active 的每帧只重算插值命令。
	for (int kind = 0; kind < 11; kind++) {
		if (kind == ALPHA || (plan.active_mask & (1u << kind))) {
			continue;
		}
		const Command *cmd = cmd_by_kind[kind];
		if (cmd == nullptr) {
			continue;
		}
		// X/Y/VECTOR 的 fallback 依赖同一属性前一 kind 的（可能是 active 的）结果，不能独立缓存。
		if ((kind == X || kind == Y || kind == VECTOR) && cmd->from_len <= 0) {
			return false;
		}
		switch (kind) {
			case MOVE:
				plan.move_val = sample_vec2(*cmd, p_ms, sprite.base);
				break;
			case X:
				plan.x_val = sample_float(*cmd, p_ms, sprite.base.x);
				break;
			case Y:
				plan.y_val = sample_float(*cmd, p_ms, sprite.base.y);
				break;
			case SCALE:
				plan.scale_val = sample_float(*cmd, p_ms, 1.0);
				break;
			case VECTOR:
				plan.vector_val = sample_vec2(*cmd, p_ms, Vector2(1, 1));
				break;
			case ROTATION:
				plan.rotation_val = sample_float(*cmd, p_ms, 0.0);
				break;
			case COLOUR:
				plan.colour_val = sample_colour(*cmd, p_ms);
				break;
			case ADDITIVE:
				plan.additive_val = p_ms >= cmd->start && (cmd->open_end || p_ms <= cmd->end);
				break;
			case FLIP_H:
				plan.flip_h_val = p_ms >= cmd->start && (cmd->open_end || p_ms <= cmd->end);
				break;
			case FLIP_V:
				plan.flip_v_val = p_ms >= cmd->start && (cmd->open_end || p_ms <= cmd->end);
				break;
			default:
				break;
		}
	}
	if (sprite.has_alpha && !(plan.active_mask & (1u << ALPHA))) {
		const Command *acmd = cmd_by_kind[ALPHA];
		plan.alpha_val = acmd != nullptr ? sample_float(*acmd, p_ms, 1.0) : 1.0;
	}
	r_until_ms = next_ms;
	return true;
}

TamakiStoryboardSampler::State TamakiStoryboardSampler::eval_plan(int p_index, double p_ms,
		bool &r_visible) const {
	const EvalPlan &plan = plans[p_index];
	State state;
	double alpha = 1.0;
	if (plan.has_alpha) {
		if (plan.active_mask & (1u << ALPHA)) {
			const EvalPlan::Scalar &sc = plan.scalar[4];
			alpha = sc.valid ? eval_scalar(sc, p_ms)
					: sample_float(commands[plan.active_cmd[ALPHA]], p_ms, 1.0);
		} else {
			alpha = plan.alpha_val;
		}
		if (alpha <= 0.004) {
			r_visible = false;
			return state;
		}
	}
	const uint16_t mask = plan.kind_mask;
	const uint16_t active = plan.active_mask;
	Vector2 pos = plan.base;
	if (mask & (1u << MOVE)) {
		if (active & (1u << MOVE)) {
			pos = sample_vec2(commands[plan.active_cmd[MOVE]], p_ms, pos);
		} else {
			pos = plan.move_val;
		}
	}
	if (mask & (1u << X)) {
		if (active & (1u << X)) {
			const EvalPlan::Scalar &sc = plan.scalar[0];
			pos.x = (real_t)(sc.valid ? eval_scalar(sc, p_ms)
					: sample_float(commands[plan.active_cmd[X]], p_ms, pos.x));
		} else {
			pos.x = (real_t)plan.x_val;
		}
	}
	if (mask & (1u << Y)) {
		if (active & (1u << Y)) {
			const EvalPlan::Scalar &sc = plan.scalar[1];
			pos.y = (real_t)(sc.valid ? eval_scalar(sc, p_ms)
					: sample_float(commands[plan.active_cmd[Y]], p_ms, pos.y));
		} else {
			pos.y = (real_t)plan.y_val;
		}
	}
	Vector2 scale((real_t)1, (real_t)1);
	if (mask & (1u << SCALE)) {
		if (active & (1u << SCALE)) {
			const EvalPlan::Scalar &sc = plan.scalar[2];
			const double value = sc.valid ? eval_scalar(sc, p_ms)
					: sample_float(commands[plan.active_cmd[SCALE]], p_ms, 1.0);
			const real_t uniform = (real_t)value;
			scale = Vector2(uniform, uniform);
		} else {
			scale = Vector2((real_t)plan.scale_val, (real_t)plan.scale_val);
		}
	}
	if (mask & (1u << VECTOR)) {
		if (active & (1u << VECTOR)) {
			scale = sample_vec2(commands[plan.active_cmd[VECTOR]], p_ms, scale);
		} else {
			scale = plan.vector_val;
		}
	}
	double rotation = 0.0;
	if (mask & (1u << ROTATION)) {
		if (active & (1u << ROTATION)) {
			const EvalPlan::Scalar &sc = plan.scalar[3];
			rotation = sc.valid ? eval_scalar(sc, p_ms)
					: sample_float(commands[plan.active_cmd[ROTATION]], p_ms, 0.0);
		} else {
			rotation = plan.rotation_val;
		}
	}
	Color colour(1, 1, 1);
	if (mask & (1u << COLOUR)) {
		if (active & (1u << COLOUR)) {
			colour = sample_colour(commands[plan.active_cmd[COLOUR]], p_ms);
		} else {
			colour = plan.colour_val;
		}
	}
	const bool additive = (mask & (1u << ADDITIVE)) && plan.additive_val;
	if ((mask & (1u << FLIP_H)) && plan.flip_h_val) {
		scale.x = -scale.x;
	}
	if ((mask & (1u << FLIP_V)) && plan.flip_v_val) {
		scale.y = -scale.y;
	}
	state.pos = pos;
	state.scale = scale;
	state.rotation = rotation;
	state.alpha = alpha;
	state.colour = colour;
	state.additive = additive;
	state.frame = 0;
	r_visible = true;
	return state;
}

bool TamakiStoryboardSampler::fill_pass(const int *p_indices, int p_index_count, double p_ms,
		real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
		Vector2 p_view_size, bool p_skip_background, int p_capacity, float *r_dst,
		int &r_count, int &r_needed, bool &r_overflow, const float *p_uvs, int p_uv_limit,
		bool p_use_plan) {
	const int stride = 16;
	const int sprite_count = (int)sprites.size();
	int count = r_count;
	int needed = r_needed;
	bool overflow = r_overflow;
	for (int k = 0; k < p_index_count; k++) {
		if (k + 6 < p_index_count) {
			const int next_index = p_indices[k + 6];
			if (next_index >= 0 && next_index < (int)sprites.size()) {
				const char *hot = (const char *)&sprites[next_index];
				__builtin_prefetch(hot, 0, 1);
				__builtin_prefetch(hot + 64, 0, 1);
				__builtin_prefetch(hot + 128, 0, 1);
			}
		}
		const int index = p_indices[k];
		if (index < 0 || index >= sprite_count) {
			continue;
		}
		if (active_mark[index] == 0) {
			continue;
		}
		if (p_skip_background && sprite_background[index] != 0) {
			continue;
		}
		if (p_additive_only && sprite_can_additive[index] == 0) {
			continue;
		}
		bool visible = false;
		const State *state_ptr = nullptr;
		if (state_cache_stamp[index] == state_cache_now) {
			visible = state_cache_visible[index] != 0;
			state_ptr = &state_cache[index];
		} else if (static_valid[index] != 0 && p_ms >= static_from_ms[index]
				&& p_ms < static_until_ms[index]) {
			// 静态状态本来就常驻，不再每帧拷进状态缓存；同一帧的其它 pass 会再走这个分支。
			visible = true;
			state_ptr = &static_state[index];
		} else if (p_use_plan && plan_valid[index] != 0 && p_ms >= plans[index].from_ms
				&& p_ms < plans[index].until_ms) {
			State sampled = eval_plan(index, p_ms, visible);
			state_cache[index] = sampled;
			state_cache_visible[index] = visible ? 1 : 0;
			state_cache_stamp[index] = state_cache_now;
			state_ptr = &state_cache[index];
		} else if (p_use_plan && plan_supported[index] != 0) {
			Sprite &sprite = sprites[index];
			if (!sprite.has_commands || p_ms < sprite.start_time || p_ms > sprite.end_time) {
				visible = false;
				state_cache[index] = State();
			} else if (p_ms >= sprite.last_ms) {
				visible = final_visible_flags[index] != 0;
				state_cache[index] = final_states[index];
			} else if (p_ms <= sprite.first_ms) {
				visible = initial_visible_flags[index] != 0;
				state_cache[index] = initial_states[index];
			} else {
				double until_ms = 0.0;
				if (build_plan(index, p_ms, until_ms)) {
					plans[index].from_ms = p_ms;
					plans[index].until_ms = until_ms;
					if (plans[index].active_mask == 0) {
						double next_ms = until_ms;
						State sampled = sample_state(sprites[index], index, p_ms, visible, &next_ms);
						state_cache[index] = sampled;
						if (visible && until_ms > p_ms) {
							static_state[index] = sampled;
							static_from_ms[index] = p_ms;
							static_until_ms[index] = until_ms;
							static_valid[index] = 1;
							plan_valid[index] = 0;
						} else {
							plan_valid[index] = 1;
						}
					} else {
						plan_valid[index] = 1;
						State sampled = eval_plan(index, p_ms, visible);
						state_cache[index] = sampled;
					}
				} else {
					plan_supported[index] = 0;
					plan_valid[index] = 0;
					state_cache[index] = sample_state(sprites[index], index, p_ms, visible);
				}
			}
			state_cache_visible[index] = visible ? 1 : 0;
			state_cache_stamp[index] = state_cache_now;
			state_ptr = &state_cache[index];
		} else {
			double next_ms = -1.0e300;
			State sampled = sample_state(sprites[index], index, p_ms, visible, &next_ms);
			if (visible && next_ms > p_ms) {
				static_state[index] = sampled;
				static_from_ms[index] = p_ms;
				static_until_ms[index] = next_ms;
				static_valid[index] = 1;
			}
			state_cache[index] = sampled;
			state_cache_visible[index] = visible ? 1 : 0;
			state_cache_stamp[index] = state_cache_now;
			state_ptr = &state_cache[index];
		}
		const State &state = *state_ptr;
		if (!visible || state.additive != p_additive_only) {
			continue;
		}
		const int tex_index = sprite_texture_index[index];
		if (tex_index < 0 || tex_index >= (int)texture_rids.size()) {
			continue;
		}
		if (!texture_rids[tex_index].is_valid()) {
			continue;
		}
		const int uv_base = tex_index * 4;
		if (uv_base < 0 || uv_base + 3 >= p_uv_limit) {
			continue;
		}
		const real_t uv_w = p_uvs[uv_base + 2];
		const real_t uv_h = p_uvs[uv_base + 3];
		if (uv_w <= 0.0f || uv_h <= 0.0f) {
			continue;
		}
		const Vector2 size = texture_sizes[tex_index];
		if (size.x <= 0.0f || size.y <= 0.0f) {
			continue;
		}
		const Vector2 pos = p_field_offset + state.pos * p_field_scale;
		const Vector2 sprite_scale = state.scale * p_field_scale * texture_boost[tex_index];
		const Vector2 anchor = anchor_for((int)sprite_origin[index], size);
		real_t cr;
		real_t sr;
		if (rot_cache_valid[index] != 0 && rot_cache_deg[index] == state.rotation) {
			cr = rot_cache_cos[index];
			sr = rot_cache_sin[index];
		} else {
			const double rotation = state.rotation * Math_PI / 180.0;
			cr = (real_t)std::cos(rotation);
			sr = (real_t)std::sin(rotation);
			rot_cache_deg[index] = state.rotation;
			rot_cache_cos[index] = cr;
			rot_cache_sin[index] = sr;
			rot_cache_valid[index] = 1;
		}
		const Vector2 local_center = (size * 0.5f - anchor) * sprite_scale;
		const Vector2 center = pos + Vector2(local_center.x * cr - local_center.y * sr,
				local_center.x * sr + local_center.y * cr);
		const Vector2 extent = size * sprite_scale;
		const real_t radius = std::sqrt(extent.x * extent.x + extent.y * extent.y) * 0.5f + 4.0f;
		const real_t min_x = -radius;
		const real_t min_y = -radius;
		const real_t max_x = min_x + (p_view_size.x + radius * 2.0f);
		const real_t max_y = min_y + (p_view_size.y + radius * 2.0f);
		if (center.x < min_x || center.y < min_y || center.x >= max_x || center.y >= max_y) {
			continue;
		}
		const Color colour = item_colour(state.colour, state.alpha, state.additive,
				size, sprite_scale, p_view_size);
		needed++;
		if (count >= p_capacity) {
			overflow = true;
			continue;
		}
		const real_t rx = size.x * sprite_scale.x;
		const real_t ry = size.y * sprite_scale.y;
		const int base = count * stride;
		r_dst[base + 0] = cr * rx;
		r_dst[base + 1] = -sr * ry;
		r_dst[base + 2] = 0.0f;
		r_dst[base + 3] = center.x;
		r_dst[base + 4] = sr * rx;
		r_dst[base + 5] = cr * ry;
		r_dst[base + 6] = 0.0f;
		r_dst[base + 7] = center.y;
		r_dst[base + 8] = colour.r;
		r_dst[base + 9] = colour.g;
		r_dst[base + 10] = colour.b;
		r_dst[base + 11] = colour.a;
		r_dst[base + 12] = p_uvs[uv_base + 0];
		r_dst[base + 13] = p_uvs[uv_base + 1];
		r_dst[base + 14] = uv_w;
		r_dst[base + 15] = uv_h;
		count++;
	}
	r_count = count;
	r_needed = needed;
	r_overflow = overflow;
	return overflow;
}

Dictionary TamakiStoryboardSampler::fill_multimesh(const PackedInt32Array &p_indices,
		double p_ms, real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
		Vector2 p_view_size, int p_capacity, bool p_skip_background) {
	Dictionary out;
	out["count"] = -1;
	out["needed"] = 0;
	out["overflow"] = false;
	if (!configured || !atlas_ready || p_capacity <= 0) {
		return out;
	}
	const int stride = 16;
	const int buffer_size = p_capacity * stride;
	if (mm_buffer.size() != buffer_size) {
		mm_buffer.resize(buffer_size);
	}
	float *dst = mm_buffer.ptrw();
	if (p_ms != active_cache_ms) {
		rebuild_active(p_ms);
	}
	if (p_ms != state_cache_ms) {
		state_cache_ms = p_ms;
		state_cache_now++;
		if (state_cache_now == 0) {
			std::fill(state_cache_stamp.begin(), state_cache_stamp.end(), 0);
			state_cache_now = 1;
		}
	}
	const float *uv_ptr = atlas_uvs.ptr();
	const int uv_limit = (int)atlas_uvs.size();
	int count = 0;
	int needed = 0;
	bool overflow = false;
	fill_pass(p_indices.ptr(), (int)p_indices.size(), p_ms, p_field_scale, p_field_offset,
			p_additive_only, p_view_size, p_skip_background, p_capacity, dst,
			count, needed, overflow, uv_ptr, uv_limit);
	out["count"] = count;
	out["needed"] = needed;
	out["overflow"] = overflow;
	out["buffer"] = mm_buffer;
	return out;
}

bool TamakiStoryboardSampler::set_multimesh_passes(const Array &p_indices_list,
		const PackedByteArray &p_additive_flags) {
	if (p_indices_list.is_empty()) {
		return false;
	}
	const int pass_count = (int)p_indices_list.size();
	const int flag_count = (int)p_additive_flags.size();
	pass_order.clear();
	pass_additive.clear();
	pass_order.resize(pass_count);
	pass_additive.resize(pass_count);
	pass_buffers.clear();
	pass_buffers.resize(pass_count);
	pass_meshes.resize(pass_count);
	for (int p = 0; p < pass_count; p++) {
		PackedInt32Array indices = p_indices_list[p];
		const int n = (int)indices.size();
		const int *src = indices.ptr();
		std::vector<int> &dst = pass_order[p];
		dst.resize(n);
		for (int k = 0; k < n; k++) {
			dst[k] = src[k];
		}
		pass_additive[p] = p < flag_count && p_additive_flags[p] != 0 ? 1 : 0;
	}
	active_pass.resize(pass_count);
	for (auto &list : active_pass) {
		list.clear();
	}
	active_bucket = -2147483647;
	active_cache_ms = -1.0e300;
	return true;
}

PackedInt32Array TamakiStoryboardSampler::fill_multimeshes(const Array &p_meshes, double p_ms,
		real_t p_field_scale, Vector2 p_field_offset, Vector2 p_view_size,
		bool p_skip_background) {
	PackedInt32Array out;
	const int pass_count = (int)pass_order.size();
	if (!configured || !atlas_ready || pass_count <= 0 || p_meshes.size() != pass_count) {
		return out;
	}
	for (int p = 0; p < pass_count; p++) {
		Object *obj = p_meshes[p];
		pass_meshes[p] = obj != nullptr ? Object::cast_to<MultiMesh>(obj) : nullptr;
	}
	using clock = std::chrono::steady_clock;
	double fill_ns = 0.0;
	double apply_ns = 0.0;
	const int stride = 16;
	if (p_ms != active_cache_ms) {
		rebuild_active(p_ms);
	}
	if (p_ms != state_cache_ms) {
		state_cache_ms = p_ms;
		state_cache_now++;
		if (state_cache_now == 0) {
			std::fill(state_cache_stamp.begin(), state_cache_stamp.end(), 0);
			state_cache_now = 1;
		}
	}
	const float *uv_ptr = atlas_uvs.ptr();
	const int uv_limit = (int)atlas_uvs.size();
	out.resize(pass_count + 2);
	int32_t *out_ptr = out.ptrw();
	for (int p = 0; p < pass_count; p++) {
		const int32_t pass_size = (int32_t)pass_order[p].size();
		MultiMesh *mm = pass_meshes[p];
		if (pass_size <= 0 || mm == nullptr) {
			if (mm != nullptr) {
				auto t0 = clock::now();
				if (mm->get_visible_instance_count() != 0) {
					mm->set_visible_instance_count(0);
				}
				apply_ns += std::chrono::duration<double, std::nano>(clock::now() - t0).count();
			}
			out_ptr[p] = 0;
			continue;
		}
		int cap = 0;
		{
			auto t0 = clock::now();
			cap = mm->get_instance_count();
			if (cap <= 0) {
				cap = pass_size < 512 ? pass_size : 512;
				if (cap <= 0) {
					cap = 1;
				}
			}
			apply_ns += std::chrono::duration<double, std::nano>(clock::now() - t0).count();
		}
		int count = 0;
		int needed = 0;
		bool overflow = false;
		for (int attempt = 0; attempt < 2; attempt++) {
			{
				auto t0 = clock::now();
				const int current_cap = mm->get_instance_count();
				if (current_cap != cap) {
					mm->set_visible_instance_count(0);
					mm->set_instance_count(cap);
				}
				apply_ns += std::chrono::duration<double, std::nano>(clock::now() - t0).count();
			}
			PackedFloat32Array &buffer = pass_buffers[p];
			if (buffer.size() != cap * stride) {
				buffer.resize(cap * stride);
			}
			float *dst = buffer.ptrw();
			count = 0;
			needed = 0;
			overflow = false;
			auto t0 = clock::now();
			const std::vector<int> &indices = active_pass[p];
			fill_pass(indices.empty() ? nullptr : indices.data(), (int)indices.size(), p_ms,
					p_field_scale, p_field_offset, pass_additive[p] != 0, p_view_size,
					p_skip_background, cap, dst, count, needed, overflow, uv_ptr, uv_limit, true);
			fill_ns += std::chrono::duration<double, std::nano>(clock::now() - t0).count();
			if (!overflow) {
				break;
			}
			// 与旧 GDScript 的重试规则一致：装满后扩到 max(needed, cap*2)，不超过该 pass 索引数。
			int next_cap = needed > cap * 2 ? needed : cap * 2;
			if (next_cap > pass_size) {
				next_cap = pass_size > 0 ? pass_size : 1;
			}
			if (next_cap <= cap) {
				break;
			}
			cap = next_cap;
		}
		if (overflow) {
			count = 0;
		}
		out_ptr[p] = count;
		{
			auto t0 = clock::now();
			if (count > 0) {
				PackedFloat32Array &buffer = pass_buffers[p];
				mm->set_buffer(buffer);
				mm->set_visible_instance_count(count);
			} else if (mm->get_visible_instance_count() != 0) {
				mm->set_visible_instance_count(0);
			}
			apply_ns += std::chrono::duration<double, std::nano>(clock::now() - t0).count();
		}
	}
	out_ptr[pass_count] = (int32_t)(fill_ns / 1000.0);
	out_ptr[pass_count + 1] = (int32_t)(apply_ns / 1000.0);
	return out;
}

int TamakiStoryboardSampler::draw_indices(const int *p_indices, int p_count,
		const RID &p_canvas, double p_ms, real_t p_field_scale, Vector2 p_field_offset,
		bool p_additive_only, Vector2 p_view_size) {
	if (!configured || !p_canvas.is_valid()) {
		return 0;
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	if (rs == nullptr) {
		return 0;
	}
	if (p_ms != active_cache_ms) {
		rebuild_active(p_ms);
	}
	int drawn = 0;
	for (int k = 0; k < p_count; k++) {
		const int index = p_indices[k];
		if (index < 0 || index >= (int)sprites.size()) {
			continue;
		}
		if (active_mark[index] == 0) {
			continue;
		}
		Sprite &sprite = sprites[index];
		// 加色 pass 只扫带 additive 命令的对象：普通 sprite 的 additive 恒为 false，
		// 不必为它们逐帧求值一遍完整状态。
		if (p_additive_only && !sprite.can_be_additive) {
			continue;
		}
		bool visible = false;
		const State state = sample_state(sprite, index, p_ms, visible);
		if (!visible || state.additive != p_additive_only) {
			continue;
		}
		const int tex_index = sprite.texture_index;
		if (tex_index < 0 || tex_index >= (int)texture_rids.size()) {
			continue;
		}
		const RID texture_rid = texture_rids[tex_index];
		if (!texture_rid.is_valid()) {
			continue;
		}
		const Vector2 size = texture_sizes[tex_index];
		const Vector2 pos = p_field_offset + state.pos * p_field_scale;
		const Vector2 sprite_scale = state.scale * p_field_scale * texture_boost[tex_index];
		const double rotation = state.rotation * Math_PI / 180.0;
		const Vector2 anchor = anchor_for(sprite.origin, size);
		if (!sprite_intersects(p_view_size, pos, size, anchor, sprite_scale, rotation)) {
			continue;
		}
		const Color colour = item_colour(state.colour, state.alpha, state.additive,
				size, sprite_scale, p_view_size);
		rs->canvas_item_add_set_transform(p_canvas,
				Transform2D((real_t)rotation, sprite_scale, 0.0f, pos));
		rs->canvas_item_add_texture_rect(p_canvas, Rect2(-anchor, size), texture_rid, false, colour);
		drawn++;
	}
	rs->canvas_item_add_set_transform(p_canvas, Transform2D());
	return drawn;
}

int TamakiStoryboardSampler::draw_layer(const RID &p_canvas, const PackedInt32Array &p_indices,
		double p_ms, real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
		Vector2 p_view_size) {
	return draw_indices(p_indices.ptr(), p_indices.size(), p_canvas, p_ms, p_field_scale,
			p_field_offset, p_additive_only, p_view_size);
}

int TamakiStoryboardSampler::draw_layer_id(const RID &p_canvas, int p_layer, double p_ms,
		real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
		Vector2 p_view_size) {
	if (p_layer < 0 || p_layer >= LAYER_COUNT) {
		return -1;
	}
	if (!configured || !p_canvas.is_valid()) {
		return 0;
	}
	if (p_ms != active_cache_ms) {
		rebuild_active(p_ms);
	}
	const std::vector<int> &indices = active_layers[p_layer];
	if (indices.empty()) {
		RenderingServer *rs = RenderingServer::get_singleton();
		if (rs != nullptr) {
			rs->canvas_item_add_set_transform(p_canvas, Transform2D());
		}
		return 0;
	}
	return draw_indices(indices.data(), (int)indices.size(), p_canvas, p_ms, p_field_scale,
			p_field_offset, p_additive_only, p_view_size);
}

PackedInt32Array TamakiStoryboardSampler::counts_visible(double p_ms, int p_hidden_mask) {
	PackedInt32Array out;
	if (!configured) {
		return out;
	}
	if (p_ms != active_cache_ms) {
		rebuild_active(p_ms);
	}
	int total = 0;
	int visible = 0;
	for (const int index : active_indices) {
		bool state_visible = false;
		sample_state(sprites[index], index, p_ms, state_visible);
		if (!state_visible) {
			continue;
		}
		total++;
		const int layer = sprites[index].layer_id;
		if (layer < 0 || layer >= LAYER_COUNT || (p_hidden_mask & (1 << layer)) == 0) {
			visible++;
		}
	}
	out.push_back(visible);
	out.push_back(total);
	return out;
}

Dictionary TamakiStoryboardSampler::sample(double p_ms) {
	Dictionary out;
	if (!configured) {
		return out;
	}
	out_indices.clear();
	out_positions.clear();
	out_scales.clear();
	out_rotations.clear();
	out_alphas.clear();
	out_colours.clear();
	out_frames.clear();
	out_additive.clear();

	if (p_ms != active_cache_ms) {
		rebuild_active(p_ms);
	}
	for (const int i : active_indices) {
		bool visible = false;
		const State state = sample_state(sprites[i], i, p_ms, visible);
		if (!visible) {
			continue;
		}
		out_indices.push_back(i);
		out_positions.push_back(state.pos);
		out_scales.push_back(state.scale);
		out_rotations.push_back(state.rotation);
		out_alphas.push_back(state.alpha);
		out_colours.push_back(state.colour);
		out_frames.push_back(state.frame);
		out_additive.push_back(state.additive ? 1 : 0);
	}

	out["count"] = out_indices.size();
	out["indices"] = out_indices;
	out["pos"] = out_positions;
	out["scale"] = out_scales;
	out["rotation"] = out_rotations;
	out["alpha"] = out_alphas;
	out["colour"] = out_colours;
	out["frame"] = out_frames;
	out["additive"] = out_additive;
	return out;
}

double TamakiStoryboardSampler::apply_easing(int p_id, double p_t) {
	p_t = p_t < 0.0 ? 0.0 : (p_t > 1.0 ? 1.0 : p_t);
	switch (p_id) {
		case 0:
			return p_t;
		case 1:
		case 4:
			return p_t * (2.0 - p_t);
		case 2:
		case 3:
			return p_t * p_t;
		case 5:
			return p_t < 0.5 ? p_t * p_t * 2.0 : 1.0 - (1.0 - p_t) * (1.0 - p_t) * 2.0;
		case 6:
			return p_t * p_t * p_t;
		case 7: {
			const double u = 1.0 - p_t;
			return 1.0 - u * u * u;
		}
		case 8: {
			if (p_t < 0.5) {
				return p_t * p_t * p_t * 4.0;
			}
			const double u = 1.0 - p_t;
			return 1.0 - u * u * u * 4.0;
		}
		case 9:
			return p_t * p_t * p_t * p_t;
		case 10: {
			const double u = 1.0 - p_t;
			return 1.0 - u * u * u * u;
		}
		case 11: {
			if (p_t < 0.5) {
				return p_t * p_t * p_t * p_t * 8.0;
			}
			const double u = 1.0 - p_t;
			return 1.0 - u * u * u * u * 8.0;
		}
		case 12:
			return p_t * p_t * p_t * p_t * p_t;
		case 13: {
			const double u = 1.0 - p_t;
			return 1.0 - u * u * u * u * u;
		}
		case 14: {
			if (p_t < 0.5) {
				return p_t * p_t * p_t * p_t * p_t * 16.0;
			}
			const double u = 1.0 - p_t;
			return 1.0 - u * u * u * u * u * 16.0;
		}
		case 15:
			return 1.0 - std::cos(p_t * Math_PI * 0.5);
		case 16:
			return std::sin(p_t * Math_PI * 0.5);
		case 17:
			return 0.5 - 0.5 * std::cos(Math_PI * p_t);
		case 18:
			return std::pow(2.0, 10.0 * (p_t - 1.0)) + EXPO_OFFSET * (p_t - 1.0);
		case 19:
			return -std::pow(2.0, -10.0 * p_t) + 1.0 + EXPO_OFFSET * p_t;
		case 20: {
			if (p_t < 0.5) {
				return 0.5 * (std::pow(2.0, 20.0 * p_t - 10.0) + EXPO_OFFSET * (2.0 * p_t - 1.0));
			}
			return 1.0 - 0.5 * (std::pow(2.0, -20.0 * p_t + 10.0) + EXPO_OFFSET * (-2.0 * p_t + 1.0));
		}
		case 21:
			return 1.0 - std::sqrt(std::fmax(0.0, 1.0 - p_t * p_t));
		case 22: {
			const double u = 1.0 - p_t;
			return std::sqrt(std::fmax(0.0, 1.0 - u * u));
		}
		case 23: {
			double x = p_t * 2.0;
			if (x < 1.0) {
				return 0.5 - 0.5 * std::sqrt(std::fmax(0.0, 1.0 - x * x));
			}
			x -= 2.0;
			return 0.5 * std::sqrt(std::fmax(0.0, 1.0 - x * x)) + 0.5;
		}
		case 24:
			return -std::pow(2.0, -10.0 + 10.0 * p_t) *
							std::sin((1.0 - ELASTIC_CONST2 - p_t) * ELASTIC_CONST) +
					std::pow(2.0, -11.0) * (1.0 - p_t);
		case 25:
			return std::pow(2.0, -10.0 * p_t) * std::sin((p_t - ELASTIC_CONST2) * ELASTIC_CONST) +
					1.0 - std::pow(2.0, -11.0) * p_t;
		case 26:
			return std::pow(2.0, -10.0 * p_t) *
							std::sin((0.5 * p_t - ELASTIC_CONST2) * ELASTIC_CONST) +
					1.0 - offset_half() * p_t;
		case 27:
			return std::pow(2.0, -10.0 * p_t) *
							std::sin((0.25 * p_t - ELASTIC_CONST2) * ELASTIC_CONST) +
					1.0 - offset_quarter() * p_t;
		case 28: {
			double x = p_t * 2.0;
			if (x < 1.0) {
				return -0.5 * (std::pow(2.0, -10.0 + 10.0 * x) *
											std::sin((1.0 - ELASTIC_CONST2 * 1.5 - x) * ELASTIC_CONST / 1.5) -
									offset_in_out() * (1.0 - x));
			}
			x -= 1.0;
			return 0.5 * (std::pow(2.0, -10.0 * x) *
									std::sin((x - ELASTIC_CONST2 * 1.5) * ELASTIC_CONST / 1.5) -
							offset_in_out() * x) +
					1.0;
		}
		case 29:
			return p_t * p_t * ((BACK_CONST + 1.0) * p_t - BACK_CONST);
		case 30: {
			const double u = 1.0 - p_t;
			return u * u * ((BACK_CONST + 1.0) * u + BACK_CONST) + 1.0;
		}
		case 31: {
			double x = p_t * 2.0;
			if (x < 1.0) {
				return 0.5 * x * x * ((BACK_CONST2 + 1.0) * x - BACK_CONST2);
			}
			x -= 2.0;
			return 0.5 * (x * x * ((BACK_CONST2 + 1.0) * x + BACK_CONST2) + 2.0);
		}
		case 32: {
			double u = 1.0 - p_t;
			if (u < BOUNCE_CONST) {
				return 1.0 - 7.5625 * u * u;
			}
			if (u < 2.0 * BOUNCE_CONST) {
				u -= 1.5 * BOUNCE_CONST;
				return 1.0 - (7.5625 * u * u + 0.75);
			}
			if (u < 2.5 * BOUNCE_CONST) {
				u -= 2.25 * BOUNCE_CONST;
				return 1.0 - (7.5625 * u * u + 0.9375);
			}
			u -= 2.625 * BOUNCE_CONST;
			return 1.0 - (7.5625 * u * u + 0.984375);
		}
		case 33: {
			double u = p_t;
			if (u < BOUNCE_CONST) {
				return 7.5625 * u * u;
			}
			if (u < 2.0 * BOUNCE_CONST) {
				u -= 1.5 * BOUNCE_CONST;
				return 7.5625 * u * u + 0.75;
			}
			if (u < 2.5 * BOUNCE_CONST) {
				u -= 2.25 * BOUNCE_CONST;
				return 7.5625 * u * u + 0.9375;
			}
			u -= 2.625 * BOUNCE_CONST;
			return 7.5625 * u * u + 0.984375;
		}
		case 34:
			if (p_t < 0.5) {
				return 0.5 - 0.5 * apply_easing(33, 1.0 - p_t * 2.0);
			}
			return apply_easing(33, (p_t - 0.5) * 2.0) * 0.5 + 0.5;
		case 35: {
			const double u = 1.0 - p_t;
			return u * std::pow(u, 10.0) + 1.0;
		}
		default:
			return p_t;
	}
}
