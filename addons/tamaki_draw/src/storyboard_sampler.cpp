#include "storyboard_sampler.h"

#include "tamaki_draw.h"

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
#include <cstring>

#include <godot_cpp/classes/ref.hpp>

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

double normalize_alpha(double p_alpha) {
	return p_alpha > 1.0 ? std::fmod(p_alpha, 1.0) : p_alpha;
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
	ClassDB::bind_method(D_METHOD("setup_frames", "sprites", "texture_index"),
			&TamakiStoryboardSampler::setup_frames, DEFVAL(PackedInt32Array()));
	ClassDB::bind_method(D_METHOD("sample", "ms"), &TamakiStoryboardSampler::sample);
	ClassDB::bind_method(D_METHOD("set_textures", "textures", "sizes", "boost", "version",
			"uv_pos", "uv_size"), &TamakiStoryboardSampler::set_textures);
	ClassDB::bind_method(D_METHOD("draw_layers", "canvas", "indices", "ms", "field_scale",
			"field_offset", "view_size"),
			&TamakiStoryboardSampler::draw_layers);
	ClassDB::bind_method(D_METHOD("draw_layer", "canvas", "indices", "ms", "field_scale",
			"field_offset", "additive_only", "view_size"),
			&TamakiStoryboardSampler::draw_layer);
	ClassDB::bind_method(D_METHOD("sprite_count"), &TamakiStoryboardSampler::sprite_count);
	ClassDB::bind_method(D_METHOD("clear"), &TamakiStoryboardSampler::clear);
}

void TamakiStoryboardSampler::clear() {
	commands.clear();
	sprites.clear();
	configured = false;
}

int TamakiStoryboardSampler::sprite_count() const {
	return (int)sprites.size();
}

bool TamakiStoryboardSampler::setup(const Array &p_sprites,
		const PackedInt32Array &p_texture_index) {
	return setup_impl(p_sprites, p_texture_index);
}

bool TamakiStoryboardSampler::setup_frames(const Array &p_sprites,
		const PackedInt32Array &p_texture_index) {
	return setup_impl(p_sprites, p_texture_index);
}

bool TamakiStoryboardSampler::setup_impl(const Array &p_sprites,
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
		sprite.earliest_ms = obj->get("earliest_transform_ms");
		PackedInt32Array slots = obj->get("texture_slots");
		for (int f = 0; f < slots.size(); f++) {
			sprite.texture_slots.push_back(slots[f]);
		}
		sprite.base_texture_index = obj->get("base_texture_index");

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
				if ((kind == ADDITIVE || kind == FLIP_H || kind == FLIP_V) &&
						command.start == command.end) {
					sprite.flag_permanent[kind] = true;
				}
				commands.push_back(std::move(command));
			}
		}
		sprites.push_back(std::move(sprite));
	}

	// 终态/初态在 setup 里各算一次：播放时绝大多数对象都停在这两端。
	for (Sprite &sprite : sprites) {
		if (!sprite.has_commands) {
			continue;
		}
		for (int kind = 0; kind < 11; kind++) {
			sprite.cursor[kind] = -1;
		}
		const double first_alpha = normalize_alpha(sprite.first_alpha);
		const double last_alpha = normalize_alpha(sprite.last_alpha);
		fill_state(sprite, sprite.first_ms, first_alpha, sprite.initial_state);
		sprite.initial_visible = first_alpha > 0.004;
		fill_state(sprite, sprite.last_ms + 0.0001, last_alpha, sprite.final_state);
		sprite.final_visible = last_alpha > 0.004;
		for (int kind = 0; kind < 11; kind++) {
			sprite.cursor[kind] = -1;
		}
	}
	configured = true;
	return true;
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

bool TamakiStoryboardSampler::flag_active(Sprite &p_sprite, int p_kind, double p_ms) const {
	if (p_sprite.flag_permanent[p_kind]) {
		return true;
	}
	const Command *command = command_at(p_sprite, p_kind, p_ms);
	return command != nullptr && p_ms >= command->start && p_ms < command->end;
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
	const Command *command = command_at(p_sprite, X, p_ms);
	if (command != nullptr) {
		pos.x = (real_t)sample_float(*command, p_ms, pos.x);
	}
	command = command_at(p_sprite, Y, p_ms);
	if (command != nullptr) {
		pos.y = (real_t)sample_float(*command, p_ms, pos.y);
	}
	double uniform = 1.0;
	command = command_at(p_sprite, SCALE, p_ms);
	if (command != nullptr) {
		uniform = sample_float(*command, p_ms, 1.0);
	}
	Vector2 vector((real_t)1, (real_t)1);
	command = command_at(p_sprite, VECTOR, p_ms);
	if (command != nullptr) {
		vector = sample_vec2(*command, p_ms, Vector2(1, 1));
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
	const bool additive = flag_active(p_sprite, ADDITIVE, p_ms);
	const bool flip_h = flag_active(p_sprite, FLIP_H, p_ms);
	const bool flip_v = flag_active(p_sprite, FLIP_V, p_ms);
	Vector2 scale = Vector2((real_t)uniform, (real_t)uniform) * vector;
	if (flip_h) {
		scale.x = -scale.x;
	}
	if (flip_v) {
		scale.y = -scale.y;
	}
	int index = 0;
	if (p_sprite.frames > 1 && p_sprite.frame_delay > 0.0) {
		const double elapsed = p_ms - p_sprite.earliest_ms;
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
	r_out.alpha = normalize_alpha(p_alpha);
	r_out.colour = colour;
	r_out.additive = additive;
	r_out.frame = index;
	r_out.anchor_h = flip_h != (vector.x < 0.0f);
	r_out.anchor_v = flip_v != (vector.y < 0.0f);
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
		alpha = normalize_alpha(sample_float(*command_at(p_sprite, ALPHA, p_ms), p_ms, 1.0));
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
	(void)p_size;
	(void)p_scale;
	(void)p_canvas;
	Color colour = p_base;
	colour.a = (float)CLAMP(p_alpha, 0.0, 1.0) * colour.a;
	if (p_additive) {
		// 负 alpha 是着色器里的加色标记（预乘混合下 alpha=0 且 rgb 叠加）。
		colour.a = -colour.a;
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
		const PackedVector2Array &p_sizes, const PackedFloat64Array &p_boost, int p_version,
		const PackedVector2Array &p_uv_pos, const PackedVector2Array &p_uv_size) {
	if (p_version == texture_version) {
		return true;
	}
	texture_version = p_version;
	texture_rids.clear();
	texture_sizes.clear();
	texture_boost.clear();
	texture_uv_pos.clear();
	texture_uv_size.clear();
	texture_rids.reserve(p_textures.size());
	for (int i = 0; i < p_textures.size(); i++) {
		Texture2D *texture = Object::cast_to<Texture2D>(p_textures[i]);
		texture_rids.push_back(texture != nullptr ? texture->get_rid() : RID());
		texture_sizes.push_back(i < p_sizes.size() ? p_sizes[i] : Vector2());
		texture_boost.push_back(i < p_boost.size() ? (real_t)p_boost[i] : (real_t)1.0);
		texture_uv_pos.push_back(i < p_uv_pos.size() ? p_uv_pos[i] : Vector2(0, 0));
		texture_uv_size.push_back(i < p_uv_size.size() ? p_uv_size[i] : Vector2(1, 1));
	}
	return true;
}

int TamakiStoryboardSampler::draw_layers(const RID &p_canvas, const PackedInt32Array &p_indices,
		double p_ms, real_t p_field_scale, Vector2 p_field_offset, Vector2 p_view_size) {
	if (!configured || !p_canvas.is_valid()) {
		return 0;
	}
	Ref<TamakiDrawBatch> batch;
	batch.instantiate();
	if (!batch.is_valid()) {
		return 0;
	}
	std::vector<Vector2> pts;
	std::vector<Color> cols;
	std::vector<Vector2> uvs;
	RID current_texture;
	int drawn = 0;
	const auto flush = [&]() {
		if (pts.empty() || !current_texture.is_valid()) {
			pts.clear();
			cols.clear();
			uvs.clear();
			return;
		}
		PackedVector2Array out_pts;
		out_pts.resize((int)pts.size());
		memcpy(out_pts.ptrw(), pts.data(), pts.size() * sizeof(Vector2));
		PackedColorArray out_cols;
		out_cols.resize((int)cols.size());
		memcpy(out_cols.ptrw(), cols.data(), cols.size() * sizeof(Color));
		PackedVector2Array out_uvs;
		out_uvs.resize((int)uvs.size());
		memcpy(out_uvs.ptrw(), uvs.data(), uvs.size() * sizeof(Vector2));
		batch->quads_uv(out_pts, out_cols, out_uvs, current_texture);
		batch->submit(p_canvas, current_texture);
		pts.clear();
		cols.clear();
		uvs.clear();
	};
	for (int k = 0; k < p_indices.size(); k++) {
		const int index = p_indices[k];
		if (index < 0 || index >= (int)sprites.size()) {
			continue;
		}
		Sprite &sprite = sprites[index];
		bool visible = false;
		const State state = sample_state(sprite, p_ms, visible);
		if (!visible) {
			continue;
		}
		int tex_index = sprite.texture_index;
		if (!sprite.texture_slots.empty()) {
			int frame = state.frame;
			if (frame < 0) {
				frame = 0;
			}
			if (frame >= (int)sprite.texture_slots.size()) {
				frame %= (int)sprite.texture_slots.size();
			}
			tex_index = sprite.texture_slots[frame];
		}
		if (tex_index < 0 || tex_index >= (int)texture_rids.size()
				|| !texture_rids[tex_index].is_valid()) {
			if (sprite.base_texture_index >= 0
					&& sprite.base_texture_index < (int)texture_rids.size()
					&& texture_rids[sprite.base_texture_index].is_valid()) {
				tex_index = sprite.base_texture_index;
			}
		}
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
		Vector2 anchor = anchor_for(sprite.origin, size);
		if (state.anchor_h) {
			anchor.x = size.x - anchor.x;
		}
		if (state.anchor_v) {
			anchor.y = size.y - anchor.y;
		}
		if (!sprite_intersects(p_view_size, pos, size, anchor, sprite_scale, rotation)) {
			continue;
		}
		if (texture_rid != current_texture) {
			flush();
			current_texture = texture_rid;
		}
		const Color colour = item_colour(state.colour, state.alpha, state.additive,
				size, sprite_scale, p_view_size);
		const Transform2D xform((real_t)rotation, sprite_scale, 0.0f, pos);
		const Vector2 local[4] = {
			Vector2(-anchor.x, -anchor.y),
			Vector2(size.x - anchor.x, -anchor.y),
			Vector2(size.x - anchor.x, size.y - anchor.y),
			Vector2(-anchor.x, size.y - anchor.y),
		};
		const Vector2 uv_pos = tex_index < (int)texture_uv_pos.size()
				? texture_uv_pos[tex_index] : Vector2(0, 0);
		const Vector2 uv_size = tex_index < (int)texture_uv_size.size()
				? texture_uv_size[tex_index] : Vector2(1, 1);
		const Vector2 uv[4] = {
			uv_pos,
			Vector2(uv_pos.x + uv_size.x, uv_pos.y),
			uv_pos + uv_size,
			Vector2(uv_pos.x, uv_pos.y + uv_size.y),
		};
		for (int c = 0; c < 4; ++c) {
			pts.push_back(xform.xform(local[c]));
			cols.push_back(colour);
			uvs.push_back(uv[c]);
		}
		drawn++;
	}
	flush();
	return drawn;
}

int TamakiStoryboardSampler::draw_layer(const RID &p_canvas, const PackedInt32Array &p_indices,
		double p_ms, real_t p_field_scale, Vector2 p_field_offset, bool p_additive_only,
		Vector2 p_view_size) {
	(void)p_additive_only;
	return draw_layers(p_canvas, p_indices, p_ms, p_field_scale, p_field_offset, p_view_size);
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
	out_anchors.clear();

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
		out_anchors.push_back((state.anchor_h ? 1 : 0) | (state.anchor_v ? 2 : 0));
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
	out["anchor"] = out_anchors;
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
			const double u = p_t - 1.0;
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
			const double u = p_t - 1.0;
			return u * std::pow(u, 10.0) + 1.0;
		}
		default:
			return p_t;
	}
}
