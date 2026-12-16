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

#include <cmath>
#include <algorithm>
#include <unordered_set>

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

int layer_index_of(const String &p_layer) {
	if (p_layer == "Video") {
		return 0;
	}
	if (p_layer == "Fail") {
		return 2;
	}
	if (p_layer == "Pass") {
		return 3;
	}
	if (p_layer == "Foreground") {
		return 4;
	}
	if (p_layer == "Overlay") {
		return 5;
	}
	return 1;
}

} // namespace

TamakiStoryboardSampler::TamakiStoryboardSampler() {}
TamakiStoryboardSampler::~TamakiStoryboardSampler() {}

void TamakiStoryboardSampler::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "sprites", "texture_index"), &TamakiStoryboardSampler::setup,
			DEFVAL(PackedInt32Array()));
	ClassDB::bind_method(D_METHOD("sample", "ms"), &TamakiStoryboardSampler::sample);
	ClassDB::bind_method(D_METHOD("sample_sprite", "index", "ms"),
			&TamakiStoryboardSampler::sample_sprite);
	ClassDB::bind_method(D_METHOD("counts", "ms", "hidden_mask"),
			&TamakiStoryboardSampler::counts, DEFVAL(0));
	ClassDB::bind_method(D_METHOD("visible_texture_indices", "ms", "hidden_mask"),
			&TamakiStoryboardSampler::visible_texture_indices, DEFVAL(0));
	ClassDB::bind_method(D_METHOD("pick", "point", "ms", "layer_mask"),
			&TamakiStoryboardSampler::pick, DEFVAL(63));
	ClassDB::bind_method(D_METHOD("pick_rect", "rect", "ms", "layer_mask"),
			&TamakiStoryboardSampler::pick_rect, DEFVAL(63));
	ClassDB::bind_method(D_METHOD("update_sprite", "index", "sprite", "texture_index"),
			&TamakiStoryboardSampler::update_sprite, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("set_textures", "textures", "sizes", "boost", "version"),
			&TamakiStoryboardSampler::set_textures);
	ClassDB::bind_method(D_METHOD("draw_layer", "canvas", "indices", "ms", "field_scale",
			"field_offset", "additive_only", "view_size"),
			&TamakiStoryboardSampler::draw_layer);
	ClassDB::bind_method(D_METHOD("sprite_count"), &TamakiStoryboardSampler::sprite_count);
	ClassDB::bind_method(D_METHOD("clear"), &TamakiStoryboardSampler::clear);
}

void TamakiStoryboardSampler::clear() {
	sprites.clear();
	configured = false;
	texture_rids.clear();
	texture_sizes.clear();
	texture_boost.clear();
	texture_version = -1;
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
		if (!load_sprite(obj, has_texture_index ? p_texture_index[i] : -1, sprite)) {
			return false;
		}
		sprites.push_back(std::move(sprite));
	}

	// 终态/初态在 setup 里各算一次：播放时绝大多数对象都停在这两端。
	for (Sprite &sprite : sprites) {
		finalize_sprite(sprite);
	}
	configured = true;
	return true;
}

bool TamakiStoryboardSampler::load_sprite(Object *p_obj, int p_texture_index, Sprite &r_sprite) {
	if (p_obj == nullptr) {
		return false;
	}
	r_sprite.base = p_obj->get("pos");
	r_sprite.origin = p_obj->get("origin");
	r_sprite.texture_index = p_texture_index;
	const String layer = p_obj->get("layer");
	r_sprite.layer = layer_index_of(layer);
	r_sprite.order = p_obj->get("order");
	Array command_list = p_obj->get("commands");
	r_sprite.has_commands = !command_list.is_empty();
	r_sprite.start_time = p_obj->get("start_time");
	r_sprite.end_time = p_obj->get("end_time");
	r_sprite.first_ms = p_obj->get("first_ms");
	r_sprite.last_ms = p_obj->get("last_ms");
	r_sprite.first_alpha = p_obj->get("first_alpha");
	r_sprite.last_alpha = p_obj->get("last_alpha");
	r_sprite.frames = p_obj->get("frames");
	r_sprite.frame_delay = p_obj->get("frame_delay");
	r_sprite.loop_type = p_obj->get("loop_type");

	Dictionary timeline = p_obj->get("timeline");
	r_sprite.has_alpha = timeline.has("alpha");
	r_sprite.commands.clear();
	for (int kind = 0; kind < 11; kind++) {
		Array list = timeline.get(KINDS[kind], Array());
		r_sprite.offset[kind] = (int)r_sprite.commands.size();
		r_sprite.count[kind] = list.size();
		r_sprite.cursor[kind] = -1;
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
			r_sprite.commands.push_back(std::move(command));
		}
	}
	r_sprite.can_be_additive = r_sprite.count[ADDITIVE] > 0;
	return true;
}

void TamakiStoryboardSampler::finalize_sprite(Sprite &r_sprite) const {
	if (!r_sprite.has_commands) {
		r_sprite.initial_visible = false;
		r_sprite.final_visible = false;
		return;
	}
	for (int kind = 0; kind < 11; kind++) {
		r_sprite.cursor[kind] = -1;
	}
	fill_state(r_sprite, r_sprite.first_ms, r_sprite.first_alpha, r_sprite.initial_state);
	r_sprite.initial_visible = r_sprite.first_alpha > 0.004;
	fill_state(r_sprite, r_sprite.last_ms + 0.0001, r_sprite.last_alpha, r_sprite.final_state);
	r_sprite.final_visible = r_sprite.last_alpha > 0.004;
	for (int kind = 0; kind < 11; kind++) {
		r_sprite.cursor[kind] = -1;
	}
}

bool TamakiStoryboardSampler::update_sprite(int p_index, Object *p_sprite, int p_texture_index) {
	if (p_index < 0 || p_index >= (int)sprites.size() || !configured) {
		return false;
	}
	Sprite sprite;
	if (!load_sprite(p_sprite, p_texture_index, sprite)) {
		return false;
	}
	sprites[p_index] = std::move(sprite);
	finalize_sprite(sprites[p_index]);
	return true;
}

const TamakiStoryboardSampler::Command *TamakiStoryboardSampler::command_at(
		Sprite &p_sprite, int p_kind, double p_ms) const {
	const int count = p_sprite.count[p_kind];
	if (count == 0) {
		return nullptr;
	}
	const Command *list = p_sprite.commands.data() + p_sprite.offset[p_kind];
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
	int drawn = 0;
	for (int k = 0; k < p_indices.size(); k++) {
		const int index = p_indices[k];
		if (index < 0 || index >= (int)sprites.size()) {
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

	for (int i = 0; i < (int)sprites.size(); i++) {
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

Dictionary TamakiStoryboardSampler::sample_sprite(int p_index, double p_ms) {
	Dictionary out;
	if (!configured || p_index < 0 || p_index >= (int)sprites.size()) {
		return out;
	}
	bool visible = false;
	const State state = sample_state(sprites[p_index], p_ms, visible);
	if (!visible) {
		return out;
	}
	out["pos"] = state.pos;
	out["scale"] = state.scale;
	out["rotation"] = state.rotation;
	out["alpha"] = state.alpha;
	out["colour"] = state.colour;
	out["frame"] = state.frame;
	out["additive"] = state.additive;
	return out;
}

Vector2i TamakiStoryboardSampler::counts(double p_ms, int p_hidden_mask) {
	int total = 0;
	int shown = 0;
	if (!configured) {
		return Vector2i(total, shown);
	}
	for (int i = 0; i < (int)sprites.size(); i++) {
		bool visible = false;
		sample_state(sprites[i], p_ms, visible);
		if (!visible) {
			continue;
		}
		total++;
		if ((p_hidden_mask & (1 << sprites[i].layer)) == 0) {
			shown++;
		}
	}
	return Vector2i(total, shown);
}

PackedInt32Array TamakiStoryboardSampler::visible_texture_indices(double p_ms, int p_hidden_mask) {
	PackedInt32Array out;
	if (!configured) {
		return out;
	}
	std::unordered_set<int> seen;
	for (int i = 0; i < (int)sprites.size(); i++) {
		Sprite &sprite = sprites[i];
		if (p_hidden_mask & (1 << sprite.layer)) {
			continue;
		}
		bool visible = false;
		sample_state(sprite, p_ms, visible);
		if (!visible || sprite.texture_index < 0) {
			continue;
		}
		if (seen.insert(sprite.texture_index).second) {
			out.push_back(sprite.texture_index);
		}
	}
	return out;
}

int TamakiStoryboardSampler::pick(Vector2 p_point, double p_ms, int p_layer_mask) {
	if (!configured) {
		return -1;
	}
	int best_index[6] = { -1, -1, -1, -1, -1, -1 };
	int best_order[6] = { -1, -1, -1, -1, -1, -1 };
	for (int i = 0; i < (int)sprites.size(); i++) {
		Sprite &sprite = sprites[i];
		if ((p_layer_mask & (1 << sprite.layer)) == 0) {
			continue;
		}
		const int tex_index = sprite.texture_index;
		if (tex_index < 0 || tex_index >= (int)texture_sizes.size() ||
				tex_index >= (int)texture_rids.size() ||
				!texture_rids[tex_index].is_valid()) {
			continue;
		}
		const Vector2 size = texture_sizes[tex_index];
		if (size.x <= 0.0f || size.y <= 0.0f) {
			continue;
		}
		bool visible = false;
		const State state = sample_state(sprite, p_ms, visible);
		if (!visible) {
			continue;
		}
		const Vector2 anchor = anchor_for(sprite.origin, size);
		const real_t boost = tex_index < (int)texture_boost.size() ? texture_boost[tex_index] : (real_t)1.0;
		const Vector2 sprite_scale = state.scale * boost;
		const double rotation = state.rotation * Math_PI / 180.0;
		Vector2 local = (p_point - state.pos).rotated((real_t)-rotation);
		local.x /= std::max((real_t)0.001, sprite_scale.x);
		local.y /= std::max((real_t)0.001, sprite_scale.y);
		if (!Rect2(-anchor, size).has_point(local)) {
			continue;
		}
		if (sprite.order >= best_order[sprite.layer]) {
			best_order[sprite.layer] = sprite.order;
			best_index[sprite.layer] = i;
		}
	}
	for (int layer = 5; layer >= 0; layer--) {
		if (best_index[layer] >= 0) {
			return best_index[layer];
		}
	}
	return -1;
}

PackedInt32Array TamakiStoryboardSampler::pick_rect(const Rect2 &p_rect, double p_ms,
		int p_layer_mask) {
	PackedInt32Array out;
	if (!configured) {
		return out;
	}
	struct Hit {
		int layer;
		int order;
		int index;
	};
	std::vector<Hit> hits;
	for (int i = 0; i < (int)sprites.size(); i++) {
		Sprite &sprite = sprites[i];
		if ((p_layer_mask & (1 << sprite.layer)) == 0) {
			continue;
		}
		const int tex_index = sprite.texture_index;
		if (tex_index < 0 || tex_index >= (int)texture_sizes.size() ||
				tex_index >= (int)texture_rids.size() ||
				!texture_rids[tex_index].is_valid()) {
			continue;
		}
		const Vector2 size = texture_sizes[tex_index];
		if (size.x <= 0.0f || size.y <= 0.0f) {
			continue;
		}
		bool visible = false;
		const State state = sample_state(sprite, p_ms, visible);
		if (!visible) {
			continue;
		}
		const real_t boost = tex_index < (int)texture_boost.size() ? texture_boost[tex_index] : (real_t)1.0;
		const Vector2 sprite_scale = state.scale * boost;
		const double rotation = state.rotation * Math_PI / 180.0;
		const Vector2 anchor = anchor_for(sprite.origin, size);
		const Vector2 corners[4] = {
			Vector2(-anchor.x, -anchor.y),
			Vector2(size.x - anchor.x, -anchor.y),
			Vector2(size.x - anchor.x, size.y - anchor.y),
			Vector2(-anchor.x, size.y - anchor.y),
		};
		Rect2 bounds(state.pos, Vector2());
		for (const Vector2 &corner : corners) {
			bounds = bounds.expand(state.pos + (corner * sprite_scale).rotated((real_t)rotation));
		}
		if (p_rect.intersects(bounds)) {
			hits.push_back({ sprite.layer, sprite.order, i });
		}
	}
	std::sort(hits.begin(), hits.end(), [](const Hit &a, const Hit &b) {
		if (a.layer != b.layer) {
			return a.layer < b.layer;
		}
		if (a.order != b.order) {
			return a.order < b.order;
		}
		return a.index < b.index;
	});
	for (const Hit &hit : hits) {
		out.push_back(hit.index);
	}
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
