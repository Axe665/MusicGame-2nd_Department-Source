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
	ClassDB::bind_method(D_METHOD("set_textures", "textures", "sizes", "boost", "version"),
			&TamakiStoryboardSampler::set_textures);
	ClassDB::bind_method(D_METHOD("draw_layer", "canvas", "indices", "ms", "field_scale",
			"field_offset", "additive_only", "view_size"),
			&TamakiStoryboardSampler::draw_layer);
	ClassDB::bind_method(D_METHOD("set_atlas_uv", "uv_rects", "version"),
			&TamakiStoryboardSampler::set_atlas_uv);
	ClassDB::bind_method(D_METHOD("fill_multimesh", "indices", "ms", "field_scale",
			"field_offset", "additive_only", "view_size", "capacity", "skip_background"),
			&TamakiStoryboardSampler::fill_multimesh, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("sprite_count"), &TamakiStoryboardSampler::sprite_count);
	ClassDB::bind_method(D_METHOD("clear"), &TamakiStoryboardSampler::clear);
}

void TamakiStoryboardSampler::clear() {
	commands.clear();
	sprites.clear();
	buckets.clear();
	persistent_indices.clear();
	active_indices.clear();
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
	state_cache_now = 1;
	state_cache_ms = -1.0e300;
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
	for (int i = 0; i < p_sprites.size(); i++) {
		Object *obj = p_sprites[i];
		if (obj == nullptr) {
			return false;
		}
		Sprite sprite;
		sprite.base = obj->get("pos");
		sprite.origin = obj->get("origin");
		const String layer = obj->get("layer");
		sprite.background_layer = layer == "Background" || layer == "Video";
		sprite.texture_index = has_texture_index ? p_texture_index[i] : -1;
		Array command_list = obj->get("commands");
		sprite.has_commands = !command_list.is_empty();
		sprite.start_time = obj->get("start_time");
		sprite.end_time = obj->get("end_time");
		sprite.first_ms = obj->get("first_ms");
		sprite.last_ms = obj->get("last_ms");
		sprite.first_alpha = obj->get("first_alpha");
		sprite.last_alpha = obj->get("last_alpha");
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
				Array from = cmd->get("from");
				Array to = cmd->get("to");
				command.from.reserve(from.size());
				for (int k = 0; k < from.size(); k++) {
					command.from.push_back(from[k]);
				}
				command.to.reserve(to.size());
				for (int k = 0; k < to.size(); k++) {
					command.to.push_back(to[k]);
				}
				commands.push_back(std::move(command));
			}
		}
		sprite.can_be_additive = sprite.count[ADDITIVE] > 0;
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

	// 终态/初态在 setup 里各算一次：播放时绝大多数对象都停在这两端。
	for (Sprite &sprite : sprites) {
		if (!sprite.has_commands) {
			continue;
		}
		for (int kind = 0; kind < 11; kind++) {
			sprite.cursor[kind] = -1;
		}
		fill_state(sprite, sprite.first_ms, sprite.first_alpha, sprite.initial_state);
		sprite.initial_visible = sprite.first_alpha > 0.004;
		fill_state(sprite, sprite.last_ms + 0.0001, sprite.last_alpha, sprite.final_state);
		sprite.final_visible = sprite.last_alpha > 0.004;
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
		double p_fallback) {
	if (p_command.from.empty()) {
		return p_fallback;
	}
	const double a = p_command.from[0];
	const double b = p_command.to.empty() ? a : p_command.to[0];
	const double progress = progress_of(p_command, p_ms);
	if (progress >= 1.0) {
		return b;
	}
	const double weight = p_command.easing == 0 ? progress : apply_easing(p_command.easing, progress);
	return a + (b - a) * weight;
}

Vector2 TamakiStoryboardSampler::sample_vec2(const Command &p_command, double p_ms,
		Vector2 p_fallback) {
	if (p_command.from.empty()) {
		return p_fallback;
	}
	const double ax = p_command.from[0];
	const double ay = p_command.from.size() > 1 ? p_command.from[1] : ax;
	const Vector2 a((real_t)ax, (real_t)ay);
	Vector2 b = a;
	if (!p_command.to.empty()) {
		const double bx = p_command.to[0];
		const double by = p_command.to.size() > 1 ? p_command.to[1] : bx;
		b = Vector2((real_t)bx, (real_t)by);
	}
	const double progress = progress_of(p_command, p_ms);
	if (progress >= 1.0) {
		return b;
	}
	const double weight = p_command.easing == 0 ? progress : apply_easing(p_command.easing, progress);
	return a.lerp(b, (real_t)weight);
}

Color TamakiStoryboardSampler::sample_colour(const Command &p_command, double p_ms) {
	if (p_command.from.size() < 3) {
		return Color(1, 1, 1);
	}
	const Color a((float)p_command.from[0], (float)p_command.from[1], (float)p_command.from[2]);
	Color b = a;
	if (p_command.to.size() >= 3) {
		b = Color((float)p_command.to[0], (float)p_command.to[1], (float)p_command.to[2]);
	}
	const double progress = progress_of(p_command, p_ms);
	if (progress >= 1.0) {
		return b;
	}
	const double weight = p_command.easing == 0 ? progress : apply_easing(p_command.easing, progress);
	return a.lerp(b, (float)weight);
}

void TamakiStoryboardSampler::fill_state(
		Sprite &p_sprite, double p_ms, double p_alpha, State &r_out) const {
	Vector2 pos = p_sprite.base;
	const Command *command = command_at(p_sprite, MOVE, p_ms);
	if (command != nullptr) {
		pos = sample_vec2(*command, p_ms, pos);
	}
	command = command_at(p_sprite, X, p_ms);
	if (command != nullptr) {
		pos.x = (real_t)sample_float(*command, p_ms, pos.x);
	}
	command = command_at(p_sprite, Y, p_ms);
	if (command != nullptr) {
		pos.y = (real_t)sample_float(*command, p_ms, pos.y);
	}
	Vector2 scale((real_t)1, (real_t)1);
	command = command_at(p_sprite, SCALE, p_ms);
	if (command != nullptr) {
		const real_t uniform = (real_t)sample_float(*command, p_ms, 1.0);
		scale = Vector2(uniform, uniform);
	}
	command = command_at(p_sprite, VECTOR, p_ms);
	if (command != nullptr) {
		scale = sample_vec2(*command, p_ms, scale);
	}
	double rotation = 0.0;
	command = command_at(p_sprite, ROTATION, p_ms);
	if (command != nullptr) {
		rotation = sample_float(*command, p_ms, 0.0);
	}
	Color colour(1, 1, 1);
	command = command_at(p_sprite, COLOUR, p_ms);
	if (command != nullptr) {
		colour = sample_colour(*command, p_ms);
	}
	bool additive = false;
	command = command_at(p_sprite, ADDITIVE, p_ms);
	if (command != nullptr) {
		additive = p_ms >= command->start && p_ms <= command->end;
	}
	command = command_at(p_sprite, FLIP_H, p_ms);
	if (command != nullptr && p_ms >= command->start && p_ms <= command->end) {
		scale.x = -scale.x;
	}
	command = command_at(p_sprite, FLIP_V, p_ms);
	if (command != nullptr && p_ms >= command->start && p_ms <= command->end) {
		scale.y = -scale.y;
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
}

TamakiStoryboardSampler::State TamakiStoryboardSampler::sample_state(
		Sprite &p_sprite, double p_ms, bool &r_visible) const {
	State state;
	if (!p_sprite.has_commands || p_ms < p_sprite.start_time || p_ms > p_sprite.end_time) {
		r_visible = false;
		return state;
	}
	if (p_ms >= p_sprite.last_ms) {
		r_visible = p_sprite.final_visible;
		return p_sprite.final_state;
	}
	if (p_ms <= p_sprite.first_ms) {
		r_visible = p_sprite.initial_visible;
		return p_sprite.initial_state;
	}
	double alpha = 1.0;
	if (p_sprite.has_alpha) {
		alpha = sample_float(*command_at(p_sprite, ALPHA, p_ms), p_ms, 1.0);
		if (alpha <= 0.004) {
			r_visible = false;
			return state;
		}
	}
	fill_state(p_sprite, p_ms, alpha, state);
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
	const Vector2 center = p_pos + ((p_size * 0.5f - p_anchor) * p_scale).rotated((real_t)p_rotation);
	const real_t radius = (p_size * p_scale).length() * 0.5f + 4.0f;
	return Rect2(Vector2(), p_view).grow(radius).has_point(center);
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
	mm_buffer.resize(p_capacity * stride);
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
	int count = 0;
	int needed = 0;
	bool overflow = false;
	const int uv_limit = atlas_uvs.size();
	for (int k = 0; k < p_indices.size(); k++) {
		const int index = p_indices[k];
		if (index < 0 || index >= (int)sprites.size()) {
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
		} else {
			State sampled = sample_state(sprites[index], p_ms, visible);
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
		if (uv_base < 0 || uv_base + 3 >= uv_limit) {
			continue;
		}
		const real_t uv_w = atlas_uvs[uv_base + 2];
		const real_t uv_h = atlas_uvs[uv_base + 3];
		if (uv_w <= 0.0f || uv_h <= 0.0f) {
			continue;
		}
		const Vector2 size = texture_sizes[tex_index];
		if (size.x <= 0.0f || size.y <= 0.0f) {
			continue;
		}
		const Vector2 pos = p_field_offset + state.pos * p_field_scale;
		const Vector2 sprite_scale = state.scale * p_field_scale * texture_boost[tex_index];
		const double rotation = state.rotation * Math_PI / 180.0;
		const Vector2 anchor = anchor_for((int)sprite_origin[index], size);
		if (!sprite_intersects(p_view_size, pos, size, anchor, sprite_scale, rotation)) {
			continue;
		}
		const Color colour = item_colour(state.colour, state.alpha, state.additive,
				size, sprite_scale, p_view_size);
		needed++;
		if (count >= p_capacity) {
			overflow = true;
			continue;
		}
		const real_t cr = (real_t)std::cos(rotation);
		const real_t sr = (real_t)std::sin(rotation);
		const Vector2 local_center = (size * 0.5f - anchor) * sprite_scale;
		const Vector2 center = pos + Vector2(local_center.x * cr - local_center.y * sr,
				local_center.x * sr + local_center.y * cr);
		const real_t rx = size.x * sprite_scale.x;
		const real_t ry = size.y * sprite_scale.y;
		const int base = count * stride;
		dst[base + 0] = cr * rx;
		dst[base + 1] = -sr * ry;
		dst[base + 2] = 0.0f;
		dst[base + 3] = center.x;
		dst[base + 4] = sr * rx;
		dst[base + 5] = cr * ry;
		dst[base + 6] = 0.0f;
		dst[base + 7] = center.y;
		dst[base + 8] = colour.r;
		dst[base + 9] = colour.g;
		dst[base + 10] = colour.b;
		dst[base + 11] = colour.a;
		dst[base + 12] = atlas_uvs[uv_base + 0];
		dst[base + 13] = atlas_uvs[uv_base + 1];
		dst[base + 14] = uv_w;
		dst[base + 15] = uv_h;
		count++;
	}
	out["count"] = count;
	out["needed"] = needed;
	out["overflow"] = overflow;
	out["buffer"] = mm_buffer;
	return out;
}

int TamakiStoryboardSampler::draw_layer(const RID &p_canvas, const PackedInt32Array &p_indices,
		double p_ms, real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
		Vector2 p_view_size) {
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
	for (int k = 0; k < p_indices.size(); k++) {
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
		const State state = sample_state(sprite, p_ms, visible);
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
		const State state = sample_state(sprites[i], p_ms, visible);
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
