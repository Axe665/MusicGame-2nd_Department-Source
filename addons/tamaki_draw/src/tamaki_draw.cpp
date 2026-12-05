#include "tamaki_draw.h"

#include <cmath>

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

using namespace godot;

TamakiDraw *TamakiDraw::singleton = nullptr;

TamakiDraw *TamakiDraw::get_singleton() {
	if (singleton == nullptr) {
		singleton = memnew(TamakiDraw);
		Engine::get_singleton()->register_singleton("TamakiDraw", singleton);
	}
	return singleton;
}

TamakiDraw::TamakiDraw() {}

TamakiDraw::~TamakiDraw() {
	if (singleton == this) {
		Engine::get_singleton()->unregister_singleton("TamakiDraw");
		singleton = nullptr;
	}
}

bool TamakiDraw::available() const {
	return true;
}

// 这里和下面的 strip/chevrons 都是 charter/ 里 GDScript 实现的逐元素移植：
// Vector2 运算留在 real_t（float32），只有 GDScript 里本来是 double 的中间量
// （width * 0.5、i / count、弧长累加、clamp 阈值）才用 double，避免双重舍入差异。
Array TamakiDraw::ribbon(const PackedVector2Array &p_ring, const PackedVector2Array &p_normals,
		const PackedByteArray &p_gaps, double p_width, double p_z, bool p_with_uvs) const {
	const int count = MIN(MIN(p_ring.size(), p_normals.size()), p_gaps.size());
	const double half = p_width * 0.5;
	PackedVector3Array vertices;
	PackedVector2Array uvs;
	vertices.resize(count * 6);
	if (p_with_uvs) {
		uvs.resize(count * 6);
	}
	int used = 0;
	for (int i = 0; i < count; ++i) {
		const int next = (i + 1) % count;
		if (p_gaps[i] != 0 || p_gaps[next] != 0) {
			continue;
		}
		const Vector2 pa = p_ring[i];
		const Vector2 pb = p_ring[next];
		if ((pb - pa).length_squared() < 0.000001) {
			continue;
		}
		const Vector2 na = p_normals[i] * half;
		const Vector2 nb = p_normals[next] * half;
		const Vector2 v0 = pa + na;
		const Vector2 v1 = pa - na;
		const Vector2 v2 = pb + nb;
		const Vector2 v3 = pb - nb;
		vertices[used] = Vector3(v0.x, v0.y, (real_t)p_z);
		vertices[used + 1] = Vector3(v1.x, v1.y, (real_t)p_z);
		vertices[used + 2] = Vector3(v2.x, v2.y, (real_t)p_z);
		vertices[used + 3] = Vector3(v1.x, v1.y, (real_t)p_z);
		vertices[used + 4] = Vector3(v3.x, v3.y, (real_t)p_z);
		vertices[used + 5] = Vector3(v2.x, v2.y, (real_t)p_z);
		if (p_with_uvs) {
			const double u0 = (double)i / (double)count;
			const double u1 = (double)(i + 1) / (double)count;
			uvs[used] = Vector2(u0, 1.0);
			uvs[used + 1] = Vector2(u0, 0.0);
			uvs[used + 2] = Vector2(u1, 1.0);
			uvs[used + 3] = Vector2(u0, 0.0);
			uvs[used + 4] = Vector2(u1, 0.0);
			uvs[used + 5] = Vector2(u1, 1.0);
		}
		used += 6;
	}
	vertices.resize(used);
	if (p_with_uvs) {
		uvs.resize(used);
	}
	Array out;
	out.push_back(vertices);
	out.push_back(uvs);
	return out;
}

Dictionary TamakiDraw::strip(const PackedVector2Array &p_points, double p_half, bool p_closed) const {
	PackedVector2Array verts;
	PackedVector2Array uvs;
	PackedInt32Array indices;
	const int count = p_points.size();
	if (count >= 2) {
		verts.resize(count * 2);
		uvs.resize(count * 2);
		PackedFloat32Array walked;
		walked.resize(count);
		double total = 0.0;
		for (int i = 0; i < count; ++i) {
			if (i > 0) {
				total += p_points[i - 1].distance_to(p_points[i]);
			}
			walked[i] = (float)total;
		}
		for (int i = 0; i < count; ++i) {
			const Vector2 prev = p_closed ? p_points[(i - 1 + count) % count] : p_points[MAX(i - 1, 0)];
			const Vector2 next = p_closed ? p_points[(i + 1) % count] : p_points[MIN(i + 1, count - 1)];
			const Vector2 tangent = (next - prev).normalized();
			Vector2 normal = Vector2(-tangent.y, tangent.x);
			real_t miter = 1.0;
			if (i > 0 && i < count - 1) {
				const Vector2 incoming = (p_points[i] - p_points[i - 1]).normalized();
				const Vector2 outgoing = (p_points[i + 1] - p_points[i]).normalized();
				const Vector2 average = Vector2(-(incoming.y + outgoing.y), incoming.x + outgoing.x);
				if (average.length_squared() > 0.0001) {
					normal = average.normalized();
					miter = (real_t)CLAMP(1.0 / MAX(0.4, (double)normal.dot(Vector2(-outgoing.y, outgoing.x))), 1.0, 1.8);
				}
			}
			const Vector2 offset = normal * (real_t)p_half * miter;
			verts[i * 2] = p_points[i] + offset;
			verts[i * 2 + 1] = p_points[i] - offset;
			const double u = total > 0.0 ? (double)walked[i] / total : 0.0;
			uvs[i * 2] = Vector2(u, 1.0);
			uvs[i * 2 + 1] = Vector2(u, 0.0);
		}
		indices.resize((count - 1) * 6 + (p_closed ? 6 : 0));
		int at = 0;
		for (int i = 0; i < count - 1; ++i) {
			const int b = i * 2;
			indices[at++] = b;
			indices[at++] = b + 1;
			indices[at++] = b + 2;
			indices[at++] = b + 1;
			indices[at++] = b + 3;
			indices[at++] = b + 2;
		}
		if (p_closed) {
			const int last = (count - 1) * 2;
			indices[at++] = last;
			indices[at++] = last + 1;
			indices[at++] = 0;
			indices[at++] = last + 1;
			indices[at++] = 1;
			indices[at++] = 0;
		}
	}
	Dictionary out;
	out["points"] = verts;
	out["uvs"] = uvs;
	out["indices"] = indices;
	return out;
}

Dictionary TamakiDraw::chevrons(const PackedVector2Array &p_points, double p_spacing, double p_min_gap,
		double p_offset, double p_full_total) const {
	PackedFloat64Array fractions;
	PackedVector2Array points_out;
	PackedVector2Array directions;
	if (p_points.size() >= 2 && p_spacing > 0.1) {
		PackedFloat64Array lengths;
		double total = 0.0;
		for (int i = 0; i < p_points.size() - 1; ++i) {
			const double span = p_points[i].distance_to(p_points[i + 1]);
			lengths.push_back(span);
			total += span;
		}
		if (total >= 0.5) {
			const double full = p_full_total > 0.0 ? p_full_total : p_offset + total;
			const double step = MAX(p_spacing, full / 48.0);
			PackedVector2Array placed;
			int edge = 0;
			double cursor = 0.0;
			int k = (int)ceil((p_offset - step * 0.5) / step);
			while (true) {
				const double absolute = ((double)k + 0.5) * step;
				const double target = absolute - p_offset;
				k += 1;
				if (target > total) {
					break;
				}
				if (target < 0.0) {
					continue;
				}
				while (edge < lengths.size() - 1 && cursor + lengths[edge] < target) {
					cursor += lengths[edge];
					edge += 1;
				}
				const double q = lengths[edge] <= 0.0001 ? 0.0 : (target - cursor) / lengths[edge];
				const Vector2 spot = p_points[edge].lerp(p_points[edge + 1], (real_t)q);
				bool crowded = false;
				for (int p = 0; p < placed.size(); ++p) {
					if ((double)placed[p].distance_to(spot) < p_min_gap) {
						crowded = true;
						break;
					}
				}
				if (crowded) {
					continue;
				}
				placed.push_back(spot);
				const double fraction = CLAMP(absolute / full, 0.0, 1.0);
				int tangent_edge = edge;
				double tangent_start = cursor;
				while (tangent_edge < lengths.size() && lengths[tangent_edge] <= 0.01) {
					tangent_start += lengths[tangent_edge];
					tangent_edge += 1;
				}
				Vector2 sample_point;
				Vector2 sample_direction;
				if (tangent_edge < lengths.size()) {
					const double weight = (target - tangent_start) / lengths[tangent_edge];
					sample_point = p_points[tangent_edge].lerp(p_points[tangent_edge + 1], (real_t)weight);
					sample_direction = p_points[tangent_edge + 1] - p_points[tangent_edge];
				} else {
					sample_point = p_points[p_points.size() - 1];
					sample_direction = p_points[p_points.size() - 1] - p_points[p_points.size() - 2];
				}
				fractions.push_back(fraction);
				points_out.push_back(sample_point);
				directions.push_back(sample_direction);
			}
		}
	}
	Dictionary out;
	out["fractions"] = fractions;
	out["points"] = points_out;
	out["directions"] = directions;
	return out;
}

void TamakiDraw::_bind_methods() {
	ClassDB::bind_method(D_METHOD("available"), &TamakiDraw::available);
	ClassDB::bind_method(D_METHOD("ribbon", "ring", "normals", "gaps", "width", "z", "with_uvs"), &TamakiDraw::ribbon,
			DEFVAL(true));
	ClassDB::bind_method(D_METHOD("strip", "points", "half", "closed"), &TamakiDraw::strip);
	ClassDB::bind_method(D_METHOD("chevrons", "points", "spacing", "min_gap", "offset", "full_total"),
			&TamakiDraw::chevrons);
}
