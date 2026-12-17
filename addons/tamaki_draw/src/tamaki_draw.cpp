#include "tamaki_draw.h"

#include <cmath>
#include <cstring>
#include <vector>

#include <godot_cpp/core/math.hpp>

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/multi_mesh.hpp>
#include <godot_cpp/classes/geometry2d.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

using namespace godot;

namespace {

// 与 Camera3D::unproject_position 同一条公式：相机逆变换 → 投影 → NDC → 像素。
// 相机矩阵和投影矩阵由调用方每帧算一次，这里只做逐点乘加。
inline Vector2 project_world(const Vector3 &p_world, const Transform3D &p_camera_inv,
		const Projection &p_projection, const Vector2 &p_viewport_size) {
	const Vector3 local = p_camera_inv.xform(p_world);
	// 与 Projection::xform(Vector4) 同一表达式，内联省掉每点一次跨编译单元调用。
	const Vector4 clip(
			p_projection.columns[0][0] * local.x + p_projection.columns[1][0] * local.y +
					p_projection.columns[2][0] * local.z + p_projection.columns[3][0],
			p_projection.columns[0][1] * local.x + p_projection.columns[1][1] * local.y +
					p_projection.columns[2][1] * local.z + p_projection.columns[3][1],
			p_projection.columns[0][2] * local.x + p_projection.columns[1][2] * local.y +
					p_projection.columns[2][2] * local.z + p_projection.columns[3][2],
			p_projection.columns[0][3] * local.x + p_projection.columns[1][3] * local.y +
					p_projection.columns[2][3] * local.z + p_projection.columns[3][3]);
	if (clip.w == 0.0) {
		return Vector2();
	}
	const double inv_w = 1.0 / clip.w;
	const double x = clip.x * inv_w;
	const double y = clip.y * inv_w;
	return Vector2((real_t)((x * 0.5 + 0.5) * p_viewport_size.x),
			(real_t)((-y * 0.5 + 0.5) * p_viewport_size.y));
}

// 与 Preview3D._fx_ring_point 逐元素相同：查表、缺口判断、线性插值。
inline bool sample_ring(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
		double p_angle, double p_scale, Vector2 &r_point) {
	const int count = p_ring.size();
	if (count == 0 || p_gaps.size() != count) {
		return false;
	}
	const double u = Math::fposmod(p_angle, 360.0) / 360.0 * (double)count;
	const int index = (int)u % count;
	if (p_gaps[index] != 0) {
		return false;
	}
	const real_t q = (real_t)(u - Math::floor(u));
	r_point = p_ring[index].lerp(p_ring[(index + 1) % count], q) * (real_t)p_scale;
	return true;
}

// Vector2 的 length/normalized/dot/cross 在 godot-cpp 里是跨编译单元函数；热路径改用同一
// 公式的内联版，逐位结果相同，省掉每点多次函数调用。
inline real_t v2_length_squared(const Vector2 &p_v) {
	return p_v.x * p_v.x + p_v.y * p_v.y;
}

inline real_t v2_length(const Vector2 &p_v) {
	return Math::sqrt(p_v.x * p_v.x + p_v.y * p_v.y);
}

inline real_t v2_distance_to(const Vector2 &p_a, const Vector2 &p_b) {
	return Math::sqrt((p_a.x - p_b.x) * (p_a.x - p_b.x) +
			(p_a.y - p_b.y) * (p_a.y - p_b.y));
}

inline Vector2 v2_normalized(const Vector2 &p_v) {
	Vector2 out = p_v;
	real_t l = out.x * out.x + out.y * out.y;
	if (l != 0) {
		l = Math::sqrt(l);
		out.x /= l;
		out.y /= l;
	}
	return out;
}

inline real_t v2_dot(const Vector2 &p_a, const Vector2 &p_b) {
	return p_a.x * p_b.x + p_a.y * p_b.y;
}

inline real_t v2_cross(const Vector2 &p_a, const Vector2 &p_b) {
	return p_a.x * p_b.y - p_a.y * p_b.x;
}

inline bool v2_is_zero_approx(const Vector2 &p_v) {
	return Math::is_zero_approx(p_v.x) && Math::is_zero_approx(p_v.y);
}

inline bool v2_is_equal_approx(const Vector2 &p_a, const Vector2 &p_b) {
	return Math::is_equal_approx(p_a.x, p_b.x) && Math::is_equal_approx(p_a.y, p_b.y);
}

// ── 抗锯齿折线批 ──────────────────────────────────────────────────
// 下面是 RendererCanvasCull::canvas_item_add_polyline 的逐行移植：一条 AA 折线在引擎里
// 是「中间带 + 左羽化 + 右羽化」三个 triangle strip（三个 draw）。这里把三个 strip 展开成
// 索引三角形，一帧里几十条折线合成一个 triangle array。顶点值、颜色、三角形顺序都不变，
// 所以像素不变（tests/test_runner.gd 的 test_native_aa_batch_diff 守住这条）。
const float AA_FEATHER = 1.25f;

// 与 RendererCanvasCull::canvas_item_get_compensated_antialiasing_width 逐位相同
// （引擎里这条 remap 走 float 重载，所以全程用 float）。
inline float compensated_aa_width(float p_width) {
	if (p_width > 0.0f) {
		if (p_width <= (AA_FEATHER * 2.0f + CMP_EPSILON)) {
			return p_width * 0.5f;
		} else if (p_width <= (AA_FEATHER * 4.0f + CMP_EPSILON)) {
			const float from = AA_FEATHER * 2.0f;
			const float to = AA_FEATHER * 4.0f;
			const float low = p_width * 0.5f;
			const float high = p_width - AA_FEATHER * 0.5f;
			const float weight = (p_width - from) / (to - from);
			return low + (high - low) * weight;
		}
		return p_width - AA_FEATHER * 0.5f;
	}
	return p_width;
}

struct StripBuf {
	std::vector<Vector2> pts;
	std::vector<Color> cols;
	std::vector<Vector2> uvs;
	// 条带长度累计的临时缓冲，跟着条带复用，避免每条带分配一次 PackedFloat32Array。
	std::vector<float> walked;

	void clear() {
		pts.clear();
		cols.clear();
		uvs.clear();
	}
};

struct DrawBatch {
	std::vector<Vector2> pts;
	std::vector<Color> cols;
	std::vector<Vector2> uvs;
	std::vector<int32_t> idx;
	bool with_uvs = true;
	// 折线顶点的固定 uv（图集里的采样位置）。条带自带 uv，不受它影响。
	real_t uv_u = 0.5f;
	real_t uv_v = 0.0f;
	// 单条折线的临时缓冲，跨折线复用。
	StripBuf scratch;
	// AA 折线的左右羽化带和弧点缓冲，也跨调用复用。
	StripBuf left_scratch;
	StripBuf right_scratch;
	std::vector<Vector2> arc_points;

	int append_verts(const StripBuf &p_strip);
	// triangle strip 展开（引擎的 AA 三带）。
	void add_strip(const StripBuf &p_strip);
	// 四边形带（NoteBand.strip 的拓扑：每段两个三角形）。
	void add_band(const StripBuf &p_strip);
	void add_polyline(const Vector2 *p_points, int p_count, const Color *p_colors,
			int p_color_count, real_t p_width, bool p_aa);
	Dictionary to_dict() const;
	void clear_all();
};

int DrawBatch::append_verts(const StripBuf &p_strip) {
	const int base = (int)pts.size();
	pts.insert(pts.end(), p_strip.pts.begin(), p_strip.pts.end());
	cols.insert(cols.end(), p_strip.cols.begin(), p_strip.cols.end());
	if (with_uvs) {
		uvs.insert(uvs.end(), p_strip.uvs.begin(), p_strip.uvs.end());
	}
	return base;
}

void DrawBatch::add_strip(const StripBuf &p_strip) {
	const int count = (int)p_strip.pts.size();
	if (count < 3) {
		return;
	}
	const int base = append_verts(p_strip);
	for (int i = 0; i + 2 < count; ++i) {
		// 三角带：偶数段 (i, i+1, i+2)，奇数段换一次绕序。
		if ((i & 1) != 0) {
			idx.push_back(base + i + 1);
			idx.push_back(base + i);
			idx.push_back(base + i + 2);
		} else {
			idx.push_back(base + i);
			idx.push_back(base + i + 1);
			idx.push_back(base + i + 2);
		}
	}
}

void DrawBatch::add_band(const StripBuf &p_strip) {
	const int count = (int)p_strip.pts.size();
	if (count < 4) {
		return;
	}
	const int base = append_verts(p_strip);
	for (int i = 0; i < count / 2 - 1; ++i) {
		const int b = base + i * 2;
		idx.push_back(b);
		idx.push_back(b + 1);
		idx.push_back(b + 2);
		idx.push_back(b + 1);
		idx.push_back(b + 3);
		idx.push_back(b + 2);
	}
}

void DrawBatch::clear_all() {
	pts.clear();
	cols.clear();
	uvs.clear();
	idx.clear();
	uv_u = 0.5f;
	uv_v = 0.0f;
}

Dictionary DrawBatch::to_dict() const {
	PackedVector2Array out_pts;
	PackedColorArray out_cols;
	PackedVector2Array out_uvs;
	PackedInt32Array out_idx;
	out_pts.resize((int)pts.size());
	out_cols.resize((int)cols.size());
	out_idx.resize((int)idx.size());
	if (!pts.empty()) {
		memcpy(out_pts.ptrw(), pts.data(), pts.size() * sizeof(Vector2));
		memcpy(out_cols.ptrw(), cols.data(), cols.size() * sizeof(Color));
		memcpy(out_idx.ptrw(), idx.data(), idx.size() * sizeof(int32_t));
	}
	if (with_uvs) {
		out_uvs.resize((int)uvs.size());
		if (!uvs.empty()) {
			memcpy(out_uvs.ptrw(), uvs.data(), uvs.size() * sizeof(Vector2));
		}
	}
	Dictionary out;
	out["points"] = out_pts;
	out["colors"] = out_cols;
	out["uvs"] = out_uvs;
	out["indices"] = out_idx;
	return out;
}

// 与 compute_polyline_edge_offset_clamped 逐位相同。
inline Vector2 polyline_edge_offset_clamped(const Vector2 &p_segment_dir, const Vector2 &p_prev_dir) {
	Vector2 bisector = v2_normalized(p_prev_dir * v2_length(p_segment_dir) -
			p_segment_dir * v2_length(p_prev_dir));
	float length = 1.0f;
	const float angle = std::atan2(v2_cross(bisector, p_prev_dir), v2_dot(bisector, p_prev_dir));
	const float sin_angle = std::sin(angle);
	if (!Math::is_zero_approx(sin_angle) && !v2_is_equal_approx(p_segment_dir, p_prev_dir)) {
		length = 1.0f / sin_angle;
		length = CLAMP(length, -3.0f, 3.0f);
	} else {
		bisector = p_segment_dir.orthogonal();
	}
	if (v2_is_zero_approx(bisector)) {
		bisector = p_segment_dir.orthogonal();
	}
	return bisector * length;
}

// 与 compute_polyline_segment_dir 逐位相同。
inline Vector2 polyline_segment_dir(const Vector2 *p_points, int p_count, int p_index,
		const Vector2 &p_prev_dir) {
	if (p_index == p_count - 1) {
		return p_prev_dir;
	}
	Vector2 dir = v2_normalized(p_points[p_index + 1] - p_points[p_index]);
	if (v2_is_zero_approx(dir)) {
		dir = p_prev_dir;
	}
	return dir;
}

void DrawBatch::add_polyline(const Vector2 *p_points, int p_count, const Color *p_colors,
		int p_color_count, real_t p_width, bool p_aa) {
	if (p_count < 2 || (p_aa && p_width < 0.0f)) {
		return;
	}
	if (p_aa) {
		p_width = compensated_aa_width(p_width);
	}
	const bool loop = v2_is_equal_approx(p_points[0], p_points[p_count - 1]);
	Vector2 first_segment_dir;
	Vector2 last_segment_dir;
	for (int i = 1; i < p_count; ++i) {
		first_segment_dir = v2_normalized(p_points[i] - p_points[i - 1]);
		if (!v2_is_zero_approx(first_segment_dir)) {
			break;
		}
	}
	for (int i = p_count - 1; i >= 1; --i) {
		last_segment_dir = v2_normalized(p_points[i] - p_points[i - 1]);
		if (!v2_is_zero_approx(last_segment_dir)) {
			break;
		}
	}

	// AA：中间带 + 左右羽化；非 AA：一条 2N 顶点的带。
	const int main_count = p_aa ? (loop ? p_count * 2 : p_count * 2 + 4) : p_count * 2;
	const int side_count = p_aa ? (loop ? p_count * 2 : p_count * 2 + 5) : 0;
	StripBuf &mid = scratch;
	StripBuf &left = left_scratch;
	StripBuf &right = right_scratch;
	mid.pts.assign(main_count, Vector2());
	mid.cols.assign(main_count, Color());
	if (p_aa) {
		left.pts.assign(side_count, Vector2());
		left.cols.assign(side_count, Color());
		right.pts.assign(side_count, Vector2());
		right.cols.assign(side_count, Color());
	}

	const real_t border_size = p_width < 1.0f ? AA_FEATHER * p_width : AA_FEATHER;
	Color color = Color(1, 1, 1, 1);
	Color color2 = Color(1, 1, 1, 0);
	Vector2 prev_segment_dir;
	for (int i = 0; i < p_count; ++i) {
		const bool is_first = (i == 0);
		const bool is_last = (i == p_count - 1);
		const Vector2 segment_dir = polyline_segment_dir(p_points, p_count, i, prev_segment_dir);
		if (is_first && loop) {
			prev_segment_dir = last_segment_dir;
		} else if (is_last && loop) {
			prev_segment_dir = first_segment_dir;
		}

		Vector2 base_edge_offset;
		if (is_first && !loop) {
			base_edge_offset = first_segment_dir.orthogonal();
		} else if (is_last && !loop) {
			base_edge_offset = last_segment_dir.orthogonal();
		} else {
			base_edge_offset = polyline_edge_offset_clamped(segment_dir, prev_segment_dir);
		}

		const Vector2 edge_offset = base_edge_offset * (p_width * 0.5f);
		const Vector2 border = base_edge_offset * border_size;
		const Vector2 pos = p_points[i];
		const int j = p_aa ? (i * 2 + (loop ? 0 : 2)) : (i * 2);

		mid.pts[j] = pos + edge_offset;
		mid.pts[j + 1] = pos - edge_offset;
		if (i < p_color_count) {
			color = p_colors[i];
			color2 = Color(color.r, color.g, color.b, 0);
		}
		mid.cols[j] = color;
		mid.cols[j + 1] = color;

		if (p_aa) {
			left.pts[j] = pos + edge_offset;
			left.pts[j + 1] = pos + edge_offset + border;
			right.pts[j] = pos - edge_offset;
			right.pts[j + 1] = pos - edge_offset - border;
			left.cols[j] = color;
			left.cols[j + 1] = color2;
			right.cols[j] = color;
			right.cols[j + 1] = color2;

			if (is_first && !loop) {
				const Vector2 begin_border = -segment_dir * border_size;
				mid.pts[0] = pos + edge_offset + begin_border;
				mid.pts[1] = pos - edge_offset + begin_border;
				mid.cols[0] = color2;
				mid.cols[1] = color2;
				left.pts[0] = pos + edge_offset + begin_border;
				left.pts[1] = pos + edge_offset + begin_border + border;
				left.cols[0] = color2;
				left.cols[1] = color2;
				right.pts[0] = pos - edge_offset + begin_border;
				right.pts[1] = pos - edge_offset + begin_border - border;
				right.cols[0] = color2;
				right.cols[1] = color2;
			}

			if (is_last && !loop) {
				const Vector2 end_border = prev_segment_dir * border_size;
				const int end_index = p_count * 2 + 2;
				mid.pts[end_index] = pos + edge_offset + end_border;
				mid.pts[end_index + 1] = pos - edge_offset + end_border;
				mid.cols[end_index] = color2;
				mid.cols[end_index + 1] = color2;
				// 末端角的三角形从边缘角出发，避免两个三角形之间出现斜接缝。
				left.pts[end_index] = pos + edge_offset;
				left.pts[end_index + 1] = pos + edge_offset + end_border + border;
				left.pts[end_index + 2] = pos + edge_offset + end_border;
				left.cols[end_index] = color;
				left.cols[end_index + 1] = color2;
				left.cols[end_index + 2] = color2;
				right.pts[end_index] = pos - edge_offset;
				right.pts[end_index + 1] = pos - edge_offset + end_border - border;
				right.pts[end_index + 2] = pos - edge_offset + end_border;
				right.cols[end_index] = color;
				right.cols[end_index + 1] = color2;
				right.cols[end_index + 2] = color2;
			}
		}

		prev_segment_dir = segment_dir;
	}

	// 引擎的提交顺序：中间带 → 左羽化 → 右羽化。
	mid.uvs.assign(mid.pts.size(), Vector2(uv_u, uv_v));
	add_strip(mid);
	if (p_aa) {
		left.uvs.assign(left.pts.size(), Vector2(uv_u, uv_v));
		right.uvs.assign(right.pts.size(), Vector2(uv_u, uv_v));
		add_strip(left);
		add_strip(right);
	}
}

// 与 NoteBand.strip 逐位相同：等宽折线扩成四边形带，v_plus/v_minus 是两侧的采样行。
void build_band_strip_raw(const Vector2 *p_points, int count, real_t p_half, bool p_closed,
		real_t p_v_plus, real_t p_v_minus, real_t p_u, StripBuf &r_strip) {
	if (count < 2) {
		return;
	}
	r_strip.pts.resize(count * 2);
	r_strip.uvs.resize(count * 2);
	double total = 0.0;
	if (p_u < 0.0) {
		r_strip.walked.resize(count);
		for (int i = 0; i < count; ++i) {
			if (i > 0) {
				total += v2_distance_to(p_points[i - 1], p_points[i]);
			}
			r_strip.walked[i] = (float)total;
		}
	}
	for (int i = 0; i < count; ++i) {
		const Vector2 prev = p_closed ? p_points[(i - 1 + count) % count] : p_points[MAX(i - 1, 0)];
		const Vector2 next = p_closed ? p_points[(i + 1) % count] : p_points[MIN(i + 1, count - 1)];
		const Vector2 tangent = v2_normalized(next - prev);
		Vector2 normal = Vector2(-tangent.y, tangent.x);
		real_t miter = 1.0;
		if (i > 0 && i < count - 1) {
			const Vector2 incoming = v2_normalized(p_points[i] - p_points[i - 1]);
			const Vector2 outgoing = v2_normalized(p_points[i + 1] - p_points[i]);
			const Vector2 average = Vector2(-(incoming.y + outgoing.y), incoming.x + outgoing.x);
			if (v2_length_squared(average) > 0.0001) {
				normal = v2_normalized(average);
				miter = (real_t)CLAMP(1.0 / MAX(0.4, (double)v2_dot(normal, Vector2(-outgoing.y, outgoing.x))), 1.0, 1.8);
			}
		}
		const Vector2 offset = normal * p_half * miter;
		r_strip.pts[i * 2] = p_points[i] + offset;
		r_strip.pts[i * 2 + 1] = p_points[i] - offset;
		const double u = p_u >= 0.0 ? (double)p_u : (total > 0.0 ? (double)r_strip.walked[i] / total : 0.0);
		r_strip.uvs[i * 2] = Vector2((real_t)u, p_v_plus);
		r_strip.uvs[i * 2 + 1] = Vector2((real_t)u, p_v_minus);
	}
}

// 同一组点同时展开两条等宽条带（音符色芯 + 白边）：切线/法线/miter 只算一次，
// 每个条带的顶点公式和 build_band_strip_raw 逐位相同。
void build_two_band_strips_raw(const Vector2 *p_points, int count,
		real_t p_half_a, real_t p_v_plus_a, real_t p_v_minus_a, real_t p_u_a, StripBuf &r_a,
		real_t p_half_b, real_t p_v_plus_b, real_t p_v_minus_b, real_t p_u_b, StripBuf &r_b) {
	if (count < 2) {
		return;
	}
	r_a.pts.resize(count * 2);
	r_a.uvs.resize(count * 2);
	r_b.pts.resize(count * 2);
	r_b.uvs.resize(count * 2);
	double total = 0.0;
	if (p_u_a < 0.0 || p_u_b < 0.0) {
		r_a.walked.resize(count);
		for (int i = 0; i < count; ++i) {
			if (i > 0) {
				total += v2_distance_to(p_points[i - 1], p_points[i]);
			}
			r_a.walked[i] = (float)total;
		}
	}
	for (int i = 0; i < count; ++i) {
		const Vector2 prev = p_points[MAX(i - 1, 0)];
		const Vector2 next = p_points[MIN(i + 1, count - 1)];
		const Vector2 tangent = v2_normalized(next - prev);
		Vector2 normal = Vector2(-tangent.y, tangent.x);
		real_t miter = 1.0;
		if (i > 0 && i < count - 1) {
			const Vector2 incoming = v2_normalized(p_points[i] - p_points[i - 1]);
			const Vector2 outgoing = v2_normalized(p_points[i + 1] - p_points[i]);
			const Vector2 average = Vector2(-(incoming.y + outgoing.y), incoming.x + outgoing.x);
			if (v2_length_squared(average) > 0.0001) {
				normal = v2_normalized(average);
				miter = (real_t)CLAMP(1.0 / MAX(0.4, (double)v2_dot(normal, Vector2(-outgoing.y, outgoing.x))), 1.0, 1.8);
			}
		}
		const Vector2 point = p_points[i];
		const Vector2 offset_a = normal * p_half_a * miter;
		r_a.pts[i * 2] = point + offset_a;
		r_a.pts[i * 2 + 1] = point - offset_a;
		const Vector2 offset_b = normal * p_half_b * miter;
		r_b.pts[i * 2] = point + offset_b;
		r_b.pts[i * 2 + 1] = point - offset_b;
		const double u_a = p_u_a >= 0.0 ? (double)p_u_a
				: (total > 0.0 ? (double)r_a.walked[i] / total : 0.0);
		r_a.uvs[i * 2] = Vector2((real_t)u_a, p_v_plus_a);
		r_a.uvs[i * 2 + 1] = Vector2((real_t)u_a, p_v_minus_a);
		const double u_b = p_u_b >= 0.0 ? (double)p_u_b
				: (total > 0.0 ? (double)r_a.walked[i] / total : 0.0);
		r_b.uvs[i * 2] = Vector2((real_t)u_b, p_v_plus_b);
		r_b.uvs[i * 2 + 1] = Vector2((real_t)u_b, p_v_minus_b);
	}
}

void build_band_strip(const PackedVector2Array &p_points, real_t p_half, bool p_closed,
		real_t p_v_plus, real_t p_v_minus, real_t p_u, StripBuf &r_strip) {
	build_band_strip_raw(p_points.ptr(), p_points.size(), p_half, p_closed, p_v_plus,
			p_v_minus, p_u, r_strip);
}

// ── 通用 2D 图元批 ────────────────────────────────────────────────
// 一层的所有几何按提交顺序展开成一份索引三角形，一次 canvas_item_add_triangle_array。
// 每种图元的顶点/索引都与对应引擎命令逐位相同（draw_polyline / draw_line / draw_arc /
// draw_circle / draw_colored_polygon / draw_texture_rect），只是共用一张贴图、一份数组。

// 与 RendererCanvasCull::canvas_item_add_ellipse（antialiased=false）逐位相同：
// 每圆 64 段（i*TAU/64）+ 圆心存最后，三角形 (圆心, i, i+1)。
inline void batch_add_circle(DrawBatch &r_batch, const Vector2 &p_center, double p_radius,
		const Color &p_color) {
	const double step = Math_TAU / 64.0;
	const int base = (int)r_batch.pts.size();
	for (int i = 0; i <= 64; ++i) {
		const double angle = (double)i * step;
		r_batch.pts.push_back(p_center + Vector2((real_t)Math::cos(angle), (real_t)Math::sin(angle)) *
						(real_t)p_radius);
		r_batch.cols.push_back(p_color);
		r_batch.uvs.push_back(Vector2());
	}
	r_batch.pts.push_back(p_center);
	r_batch.cols.push_back(p_color);
	r_batch.uvs.push_back(Vector2());
	const int center = base + 65;
	for (int i = 0; i < 64; ++i) {
		r_batch.idx.push_back(center);
		r_batch.idx.push_back(base + i);
		r_batch.idx.push_back(base + i + 1);
	}
}

// 与 CanvasItem::draw_ellipse_arc → draw_polyline 逐位相同（半径的两个轴相等）。
inline void batch_add_arc(DrawBatch &r_batch, const Vector2 &p_center, double p_radius,
		double p_start, double p_end, int p_count, double p_width, const Color &p_color,
		bool p_aa) {
	const int count = MAX(p_count, 2);
	const real_t delta = (real_t)CLAMP(p_end - p_start, -Math_TAU, Math_TAU);
	std::vector<Vector2> &points = r_batch.arc_points;
	points.resize(count);
	for (int i = 0; i < count; ++i) {
		const real_t theta = ((real_t)i / (real_t)(count - 1)) * delta + (real_t)p_start;
		points[i] = p_center + Vector2((real_t)p_radius * Math::cos(theta),
							   (real_t)p_radius * Math::sin(theta));
	}
	r_batch.add_polyline(points.data(), count, &p_color, 1, (real_t)p_width, p_aa);
}

} // namespace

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
		StripBuf buf;
		build_band_strip(p_points, (real_t)p_half, p_closed, 1.0f, 0.0f, -1.0f, buf);
		verts.resize(count * 2);
		uvs.resize(count * 2);
		memcpy(verts.ptrw(), buf.pts.data(), buf.pts.size() * sizeof(Vector2));
		memcpy(uvs.ptrw(), buf.uvs.data(), buf.uvs.size() * sizeof(Vector2));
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


PackedVector2Array TamakiDraw::project_ring(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
		const PackedFloat64Array &p_angles, const PackedFloat64Array &p_scales,
		const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
		const Projection &p_projection, const Vector2 &p_viewport_size) const {
	const int count = p_angles.size();
	PackedVector2Array out;
	out.resize(count);
	const Transform3D camera_inv = p_camera_transform.affine_inverse();
	for (int i = 0; i < count; ++i) {
		Vector2 design;
		if (!sample_ring(p_ring, p_gaps, p_angles[i], i < p_scales.size() ? p_scales[i] : 1.0, design)) {
			out[i] = Vector2(INFINITY, INFINITY);
			continue;
		}
		const Vector3 world = p_ring_transform.xform(Vector3(design.x, design.y, 0.0));
		out[i] = project_world(world, camera_inv, p_projection, p_viewport_size);
	}
	return out;
}

PackedVector2Array TamakiDraw::project_points(const PackedVector2Array &p_points,
		const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
		const Projection &p_projection, const Vector2 &p_viewport_size) const {
	const int count = p_points.size();
	PackedVector2Array out;
	out.resize(count);
	const Transform3D camera_inv = p_camera_transform.affine_inverse();
	for (int i = 0; i < count; ++i) {
		const Vector2 design = p_points[i];
		if (!Math::is_finite(design.x) || !Math::is_finite(design.y)) {
			out[i] = Vector2(INFINITY, INFINITY);
			continue;
		}
		const Vector3 world = p_ring_transform.xform(Vector3(design.x, design.y, 0.0));
		out[i] = project_world(world, camera_inv, p_projection, p_viewport_size);
	}
	return out;
}

Dictionary TamakiDraw::bar_instances(const PackedVector2Array &p_boundary,
		const PackedByteArray &p_gaps, const PackedFloat64Array &p_progresses,
		const PackedColorArray &p_colors, int p_capacity,
		const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
		const Projection &p_projection, const Vector2 &p_viewport_size) const {
	Dictionary out;
	out["count"] = 0;
	PackedFloat32Array buffer;
	const int stride = 12;
	if (p_capacity <= 0 || p_boundary.is_empty()) {
		out["buffer"] = buffer;
		return out;
	}
	const int point_count = p_boundary.size();
	const int gap_count = p_gaps.size();
	const int bars = MIN(p_progresses.size(), p_colors.size());
	const Transform3D camera_inv = p_camera_transform.affine_inverse();
	buffer.resize(p_capacity * stride);
	float *dst = buffer.ptrw();
	memset(dst, 0, (size_t)p_capacity * stride * sizeof(float));
	int count = 0;
	for (int b = 0; b < bars && count < p_capacity; ++b) {
		const double progress = p_progresses[b];
		const Color color = p_colors[b];
		const real_t progress_f = (real_t)progress;
		bool previous_valid = false;
		Vector2 previous;
		for (int i = 0; i < point_count && count < p_capacity; ++i) {
			if (i < gap_count && p_gaps[i] != 0) {
				previous_valid = false;
				continue;
			}
			const Vector2 design = p_boundary[i] * progress_f;
			Vector2 point;
			if (!Math::is_finite(design.x) || !Math::is_finite(design.y)) {
				point = Vector2(INFINITY, INFINITY);
			} else {
				const Vector3 world = p_ring_transform.xform(Vector3(design.x, design.y, 0.0));
				point = project_world(world, camera_inv, p_projection, p_viewport_size);
			}
			const bool valid = Math::is_finite(point.x) && Math::is_finite(point.y)
					&& point.x < 1.0e9f && point.y < 1.0e9f;
			if (!valid) {
				previous_valid = false;
				continue;
			}
			if (previous_valid) {
				const Vector2 delta = point - previous;
				const real_t length = v2_length(delta);
				if (length >= 0.01f) {
					// 与 Transform2D(angle, scale, skew=0, origin) 同一组公式；cos/sin 只算一次。
					const real_t angle = Math::atan2(delta.y, delta.x);
					const real_t cr = Math::cos(angle);
					const real_t sr = Math::sin(angle);
					const real_t sx = length + 1.0f;
					const real_t sy = 3.0f;
					const Vector2 origin = (previous + point) * 0.5f;
					const int base = count * stride;
					dst[base + 0] = cr * sx;
					dst[base + 1] = -sr * sy;
					dst[base + 2] = 0.0f;
					dst[base + 3] = origin.x;
					dst[base + 4] = sr * sx;
					dst[base + 5] = cr * sy;
					dst[base + 6] = 0.0f;
					dst[base + 7] = origin.y;
					dst[base + 8] = color.r;
					dst[base + 9] = color.g;
					dst[base + 10] = color.b;
					dst[base + 11] = color.a;
					count++;
				}
			}
			previous = point;
			previous_valid = true;
		}
	}
	out["count"] = count;
	out["buffer"] = buffer;
	return out;
}


void TamakiDraw::fill_caps(Object *p_shell, Object *p_core, const PackedVector2Array &p_pos,
		const PackedFloat32Array &p_rad, const PackedColorArray &p_col,
		const PackedFloat32Array &p_alpha) const {
	MultiMesh *shell = Object::cast_to<MultiMesh>(p_shell);
	MultiMesh *core = Object::cast_to<MultiMesh>(p_core);
	if (shell == nullptr || core == nullptr) {
		return;
	}
	const int count = MIN(p_pos.size(), MIN(p_rad.size(), MIN(p_col.size(), p_alpha.size())));
	const int capacity = shell->get_instance_count();
	if (capacity >= count && capacity > 0) {
		// 一次写两个 2D Transform+Color 缓冲（布局同 bar_instances），比逐实例调用省。
		PackedFloat32Array shell_buf;
		PackedFloat32Array core_buf;
		shell_buf.resize(capacity * 12);
		core_buf.resize(capacity * 12);
		float *sh = shell_buf.ptrw();
		float *co = core_buf.ptrw();
		for (int i = 0; i < count; ++i) {
			const real_t diameter = (real_t)((double)p_rad[i] * 2.0);
			const real_t alpha = (real_t)(double)p_alpha[i];
			const int base = i * 12;
			sh[base + 0] = diameter;
			sh[base + 1] = 0.0f;
			sh[base + 2] = 0.0f;
			sh[base + 3] = p_pos[i].x;
			sh[base + 4] = 0.0f;
			sh[base + 5] = diameter;
			sh[base + 6] = 0.0f;
			sh[base + 7] = p_pos[i].y;
			sh[base + 8] = 1.0f;
			sh[base + 9] = 1.0f;
			sh[base + 10] = 1.0f;
			sh[base + 11] = alpha;
			const Color c = p_col[i];
			memcpy(co + base, sh + base, 8 * sizeof(float));
			co[base + 8] = c.r;
			co[base + 9] = c.g;
			co[base + 10] = c.b;
			co[base + 11] = alpha;
		}
		shell->set_buffer(shell_buf);
		core->set_buffer(core_buf);
		return;
	}
	for (int i = 0; i < count; ++i) {
		const real_t diameter = (real_t)((double)p_rad[i] * 2.0);
		// 等价于 Transform2D(0, Vector2(d, d), 0, pos)，直接填列省掉构造函数里的 4 次三角。
		Transform2D xf;
		xf.columns[0] = Vector2(diameter, (real_t)0.0);
		xf.columns[1] = Vector2((real_t)0.0, diameter);
		xf.columns[2] = p_pos[i];
		const real_t alpha = (real_t)(double)p_alpha[i];
		shell->set_instance_transform_2d(i, xf);
		shell->set_instance_color(i, Color(1, 1, 1, alpha));
		core->set_instance_transform_2d(i, xf);
		const Color c = p_col[i];
		core->set_instance_color(i, Color(c.r, c.g, c.b, alpha));
	}
}


PackedVector2Array TamakiDraw::local_points(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
		const PackedVector2Array &p_locals, const Transform3D &p_ring_transform,
		const Transform3D &p_camera_transform, const Projection &p_projection,
		const Vector2 &p_viewport_size) const {
	const int count = p_locals.size();
	PackedVector2Array out;
	out.resize(count);
	const Transform3D camera_inv = p_camera_transform.affine_inverse();
	for (int i = 0; i < count; ++i) {
		const Vector2 local = p_locals[i];
		const real_t radius = local.length();
		Vector2 design;
		if (radius > 0.0001) {
			const double deg = Math::fposmod(Math::rad_to_deg(Math::atan2((double)local.y, (double)local.x)), 360.0);
			if (!sample_ring(p_ring, p_gaps, deg, (double)radius, design)) {
				out[i] = Vector2(INFINITY, INFINITY);
				continue;
			}
		}
		const Vector3 world = p_ring_transform.xform(Vector3(design.x, design.y, 0.0));
		out[i] = project_world(world, camera_inv, p_projection, p_viewport_size);
	}
	return out;
}

Array TamakiDraw::arc_runs(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
		double p_start_deg, double p_span_deg, int p_steps, double p_scale, double p_pull,
		bool p_split, const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
		const Projection &p_projection, const Vector2 &p_viewport_size) const {
	Array out;
	const int steps = MAX(p_steps, 1);
	PackedVector2Array run;
	run.resize(steps + 1);
	int used = 0;
	const Transform3D camera_inv = p_camera_transform.affine_inverse();
	const Vector2 center = project_world(p_ring_transform.xform(Vector3(0, 0, 0)), camera_inv,
			p_projection, p_viewport_size);
	for (int i = 0; i <= steps; ++i) {
		const double angle = p_start_deg + p_span_deg * (double)i / (double)steps;
		Vector2 design;
		bool valid = sample_ring(p_ring, p_gaps, angle, p_scale, design);
		Vector2 point = Vector2(INFINITY, INFINITY);
		if (valid) {
			const Vector3 world = p_ring_transform.xform(Vector3(design.x, design.y, 0.0));
			point = project_world(world, camera_inv, p_projection, p_viewport_size);
			valid = Math::is_finite(point.x) && Math::is_finite(point.y);
		}
		if (!valid) {
			if (p_split) {
				if (used >= 2) {
					PackedVector2Array piece;
					piece.resize(used);
					for (int k = 0; k < used; ++k) {
						piece[k] = run[k];
					}
					out.push_back(piece);
				}
				used = 0;
			}
			continue;
		}
		if (p_pull != 1.0) {
			point = center.lerp(point, (real_t)p_pull);
		}
		run[used++] = point;
	}
	if (used >= 2) {
		PackedVector2Array piece;
		piece.resize(used);
		for (int k = 0; k < used; ++k) {
			piece[k] = run[k];
		}
		out.push_back(piece);
	}
	return out;
}

Dictionary TamakiDraw::arc_runs_layer(const PackedVector2Array &p_ring,
		const PackedByteArray &p_gaps, const PackedFloat64Array &p_starts,
		const PackedFloat64Array &p_spans, const PackedInt32Array &p_steps,
		const PackedFloat64Array &p_scales, const PackedFloat64Array &p_pulls, bool p_split,
		const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
		const Projection &p_projection, const Vector2 &p_viewport_size) const {
	const int elements = MIN(p_starts.size(), p_spans.size());
	std::vector<Vector2> &points = arc_layer_points;
	std::vector<int32_t> &offsets = arc_layer_offsets;
	std::vector<int32_t> &runs = arc_layer_runs;
	std::vector<Vector2> &run = arc_layer_run;
	points.clear();
	offsets.clear();
	runs.clear();
	run.clear();
	offsets.push_back(0);
	const Transform3D camera_inv = p_camera_transform.affine_inverse();
	const Vector2 center = project_world(p_ring_transform.xform(Vector3(0, 0, 0)), camera_inv,
			p_projection, p_viewport_size);
	const auto flush_run = [&](int p_element) {
		if (run.size() >= 2) {
			points.insert(points.end(), run.begin(), run.end());
			offsets.push_back((int32_t)points.size());
			runs.push_back(p_element);
		}
		run.clear();
	};
	for (int e = 0; e < elements; ++e) {
		const int steps = MAX(p_steps.size() > e ? p_steps[e] : 1, 1);
		const double scale = p_scales.size() > e ? p_scales[e] : 1.0;
		const double pull = p_pulls.size() > e ? p_pulls[e] : 1.0;
		for (int i = 0; i <= steps; ++i) {
			const double angle = p_starts[e] + p_spans[e] * (double)i / (double)steps;
			Vector2 design;
			bool valid = sample_ring(p_ring, p_gaps, angle, scale, design);
			Vector2 point = Vector2(INFINITY, INFINITY);
			if (valid) {
				const Vector3 world = p_ring_transform.xform(Vector3(design.x, design.y, 0.0));
				point = project_world(world, camera_inv, p_projection, p_viewport_size);
				valid = Math::is_finite(point.x) && Math::is_finite(point.y);
			}
			if (!valid) {
				if (p_split) {
					flush_run(e);
				}
				continue;
			}
			if (pull != 1.0) {
				point = center.lerp(point, (real_t)pull);
			}
			run.push_back(point);
		}
		flush_run(e);
	}
	PackedVector2Array out_points;
	out_points.resize((int)points.size());
	if (!points.empty()) {
		memcpy(out_points.ptrw(), points.data(), points.size() * sizeof(Vector2));
	}
	PackedInt32Array out_offsets;
	out_offsets.resize((int)offsets.size());
	if (!offsets.empty()) {
		memcpy(out_offsets.ptrw(), offsets.data(), offsets.size() * sizeof(int32_t));
	}
	PackedInt32Array out_runs;
	out_runs.resize((int)runs.size());
	if (!runs.empty()) {
		memcpy(out_runs.ptrw(), runs.data(), runs.size() * sizeof(int32_t));
	}
	Dictionary out;
	out["points"] = out_points;
	out["offsets"] = out_offsets;
	out["runs"] = out_runs;
	return out;
}

PackedVector2Array TamakiDraw::circle_points(double p_radius, double p_start_rad, double p_span_rad,
		int p_steps, const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
		const Projection &p_projection, const Vector2 &p_viewport_size) const {
	const int steps = MAX(p_steps, 1);
	PackedVector2Array out;
	out.resize(steps + 1);
	const Transform3D camera_inv = p_camera_transform.affine_inverse();
	for (int i = 0; i <= steps; ++i) {
		const double angle = p_start_rad + p_span_rad * (double)i / (double)steps;
		const Vector2 design = Vector2(Math::cos(angle), Math::sin(angle)) * (real_t)p_radius;
		const Vector3 world = p_ring_transform.xform(Vector3(design.x, design.y, 0.0));
		const Vector2 point = project_world(world, camera_inv, p_projection, p_viewport_size);
		if (!Math::is_finite(point.x) || !Math::is_finite(point.y)) {
			return PackedVector2Array();
		}
		out[i] = point;
	}
	return out;
}

PackedVector2Array TamakiDraw::arc_grid(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
		const PackedFloat64Array &p_bases, double p_half_span, int p_steps,
		const PackedFloat64Array &p_scales, const Transform3D &p_ring_transform,
		const Transform3D &p_camera_transform, const Projection &p_projection,
		const Vector2 &p_viewport_size) const {
	const int lights = p_bases.size();
	const int bands = p_scales.size();
	const int steps = MAX(p_steps, 1);
	PackedVector2Array out;
	if (lights <= 0 || bands <= 0) {
		return out;
	}
	out.resize(lights * bands * (steps + 1));
	const Transform3D camera_inv = p_camera_transform.affine_inverse();
	int at = 0;
	for (int l = 0; l < lights; ++l) {
		for (int b = 0; b < bands; ++b) {
			for (int i = 0; i <= steps; ++i) {
				const double q = (double)i / (double)steps * 2.0 - 1.0;
				const double angle = p_bases[l] + q * p_half_span;
				Vector2 design;
				if (!sample_ring(p_ring, p_gaps, angle, p_scales[b], design)) {
					out[at++] = Vector2(INFINITY, INFINITY);
					continue;
				}
				const Vector3 world = p_ring_transform.xform(Vector3(design.x, design.y, 0.0));
				out[at++] = project_world(world, camera_inv, p_projection, p_viewport_size);
			}
		}
	}
	return out;
}

Array TamakiDraw::glow_lines(const PackedVector2Array &p_projected, int p_steps,
		const PackedFloat64Array &p_light_alpha, const PackedColorArray &p_light_colors,
		const PackedFloat64Array &p_band_lighten, const PackedFloat64Array &p_band_alpha) const {
	Array out;
	const int steps = MAX(p_steps, 1);
	const int band_count = p_band_alpha.size();
	const int line_size = steps + 1;
	if (band_count <= 0 || p_projected.size() < line_size) {
		return out;
	}
	const int light_count = p_projected.size() / (line_size * band_count);
	for (int l = 0; l < light_count; ++l) {
		const real_t light_alpha = l < p_light_alpha.size() ? (real_t)p_light_alpha[l] : 1.0f;
		const Color light_color = l < p_light_colors.size() ? p_light_colors[l] : Color(1, 1, 1, 1);
		for (int b = 0; b < band_count; ++b) {
			const real_t lighten = b < p_band_lighten.size() ? (real_t)p_band_lighten[b] : 0.0f;
			const real_t band_alpha = b < p_band_alpha.size() ? (real_t)p_band_alpha[b] : 1.0f;
			PackedVector2Array points;
			PackedColorArray colors;
			points.resize(line_size);
			colors.resize(line_size);
			int used = 0;
			const int base = (l * band_count + b) * line_size;
			for (int i = 0; i <= steps; ++i) {
				const Vector2 point = p_projected[base + i];
				if (!Math::is_finite(point.x) || !Math::is_finite(point.y) || point.x >= 1.0e9 || point.y >= 1.0e9) {
					continue;
				}
				const double q = (double)i / (double)steps * 2.0 - 1.0;
				const double envelope = Math::pow(MAX(0.0, Math::cos(q * Math_PI * 0.5)), 1.4);
				points[used] = point;
				const Color tint = light_color.lightened(lighten);
				colors[used] = Color(tint.r, tint.g, tint.b, band_alpha * light_alpha * (real_t)envelope);
				++used;
			}
			if (used >= 2) {
				points.resize(used);
				colors.resize(used);
				Dictionary line;
				line["band"] = b;
				line["points"] = points;
				line["colors"] = colors;
				out.push_back(line);
			}
		}
	}
	return out;
}

Array TamakiDraw::wedges(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
		double p_base_deg, double p_span_deg, int p_samples, double p_scale, double p_inner,
		const Color &p_color, double p_alpha, const Transform3D &p_ring_transform,
		const Transform3D &p_camera_transform, const Projection &p_projection,
		const Vector2 &p_viewport_size) const {
	Array out;
	const int samples = MAX(p_samples, 1);
	PackedVector2Array points;
	PackedColorArray colors;
	points.resize(samples + 1);
	colors.resize(samples + 1);
	int used = 0;
	const Transform3D camera_inv = p_camera_transform.affine_inverse();
	const Vector2 center = project_world(p_ring_transform.xform(Vector3(0, 0, 0)), camera_inv,
			p_projection, p_viewport_size);
	const double half = CLAMP(p_span_deg, 1.0, 359.0) * 0.5;
	const auto flush = [&]() {
		if (used < 2) {
			return;
		}
		PackedVector2Array polygon;
		PackedColorArray polygon_colors;
		polygon.resize(used * 2);
		polygon_colors.resize(used * 2);
		for (int i = 0; i < used; ++i) {
			polygon[i] = points[i];
			polygon_colors[i] = colors[i];
		}
		for (int i = used - 1; i >= 0; --i) {
			const int at = used + (used - 1 - i);
			polygon[at] = center + (points[i] - center) * (real_t)p_inner;
			const Color c = colors[i];
			polygon_colors[at] = Color(c.r, c.g, c.b, 0.0);
		}
		Dictionary poly;
		poly["points"] = polygon;
		poly["colors"] = polygon_colors;
		out.push_back(poly);
	};
	for (int i = 0; i <= samples; ++i) {
		const double q = (double)i / (double)samples * 2.0 - 1.0;
		Vector2 design;
		if (!sample_ring(p_ring, p_gaps, p_base_deg + q * half, p_scale, design)) {
			flush();
			used = 0;
			continue;
		}
		const Vector3 world = p_ring_transform.xform(Vector3(design.x, design.y, 0.0));
		const Vector2 point = project_world(world, camera_inv, p_projection, p_viewport_size);
		if (!Math::is_finite(point.x) || !Math::is_finite(point.y)) {
			flush();
			used = 0;
			continue;
		}
		const double envelope = Math::pow(MAX(0.0, Math::cos(q * Math_PI * 0.5)), 1.5);
		points[used] = point;
		colors[used] = Color(p_color.r, p_color.g, p_color.b, (real_t)(p_alpha * envelope));
		++used;
	}
	flush();
	return out;
}

PackedVector2Array TamakiDraw::affine_arc(const Vector2 &p_center, const Vector2 &p_x_axis,		const Vector2 &p_y_axis, double p_radius, double p_start_rad, double p_span_rad,
		int p_steps) const {
	const int steps = MAX(p_steps, 1);
	PackedVector2Array out;
	out.resize(steps + 1);
	for (int i = 0; i <= steps; ++i) {
		const double angle = p_start_rad + p_span_rad * (double)i / (double)steps;
		const Vector2 design = Vector2(Math::cos(angle), Math::sin(angle)) * (real_t)p_radius;
		out[i] = p_center + p_x_axis * design.x + p_y_axis * design.y;
	}
	return out;
}

Dictionary TamakiDraw::pairs(const PackedVector2Array &p_inner, const PackedVector2Array &p_outer) const {
	const int count = MIN(p_inner.size(), p_outer.size());
	PackedVector2Array verts;
	PackedVector2Array uvs;
	PackedInt32Array indices;
	if (count >= 2) {
		verts.resize(count * 2);
		uvs.resize(count * 2);
		indices.resize((count - 1) * 6);
		int at = 0;
		for (int i = 0; i < count; ++i) {
			verts[i * 2] = p_inner[i];
			verts[i * 2 + 1] = p_outer[i];
			uvs[i * 2] = Vector2(0.0, 0.0);
			uvs[i * 2 + 1] = Vector2(1.0, 1.0);
		}
		for (int i = 0; i < count - 1; ++i) {
			const int b = i * 2;
			indices[at++] = b;
			indices[at++] = b + 1;
			indices[at++] = b + 2;
			indices[at++] = b + 1;
			indices[at++] = b + 3;
			indices[at++] = b + 2;
		}
	}
	Dictionary out;
	out["points"] = verts;
	out["uvs"] = uvs;
	out["indices"] = indices;
	return out;
}

PackedVector2Array TamakiDraw::spiky(const Vector2 &p_center, double p_spin, double p_outer, double p_inner,
		int p_count) const {
	const int count = MAX(p_count, 1);
	PackedVector2Array out;
	out.resize(count * 2);
	for (int i = 0; i < count; ++i) {
		const double outer_angle = p_spin + Math_TAU * (double)i / (double)count;
		const double inner_angle = p_spin + Math_TAU * ((double)i + 0.5) / (double)count;
		out[i * 2] = p_center + Vector2(Math::cos(outer_angle), Math::sin(outer_angle)) * (real_t)p_outer;
		out[i * 2 + 1] = p_center + Vector2(Math::cos(inner_angle), Math::sin(inner_angle)) * (real_t)p_inner;
	}
	return out;
}

PackedVector2Array TamakiDraw::chevron(const Vector2 &p_tip, const Vector2 &p_direction, double p_depth) const {
	const Vector2 back = p_tip - p_direction * (real_t)p_depth;
	const Vector2 wing = p_direction.orthogonal() * (real_t)(0.42 * p_depth);
	PackedVector2Array out;
	out.resize(6);
	out[0] = p_tip;
	out[1] = back + wing;
	out[2] = back + wing * 0.52f;
	out[3] = p_tip - p_direction * (real_t)(0.58 * p_depth);
	out[4] = back - wing * 0.52f;
	out[5] = back - wing;
	return out;
}

PackedVector2Array TamakiDraw::chevron_quads(const PackedVector2Array &p_points,
		const PackedVector2Array &p_directions, double p_size) const {
	const int count = MIN(p_points.size(), p_directions.size());
	PackedVector2Array out;
	out.resize(count * 4);
	int at = 0;
	for (int i = 0; i < count; ++i) {
		const Vector2 dir = p_directions[i].normalized();
		if (dir.length_squared() < 0.1f) {
			continue;
		}
		const Vector2 along = dir * (real_t)p_size;
		const Vector2 across = Vector2(-dir.y, dir.x) * (real_t)p_size;
		const Vector2 point = p_points[i];
		out[at++] = point - along - across;
		out[at++] = point + along - across;
		out[at++] = point + along + across;
		out[at++] = point - along + across;
	}
	out.resize(at);
	return out;
}

Dictionary TamakiDraw::path_metrics(const PackedVector2Array &p_points, const Array &p_erased) const {
	const int count = p_points.size();
	PackedFloat64Array distances;
	distances.resize(count);
	Array runs;
	PackedInt32Array starts;
	double distance = 0.0;
	PackedVector2Array run;
	const auto valid = [](const Vector2 &p) {
		return Math::is_finite(p.x) && Math::is_finite(p.y) && p.x < 1.0e9 && p.y < 1.0e9;
	};
	for (int i = 0; i < count; ++i) {
		const Vector2 point = p_points[i];
		if (i > 0 && valid(point) && valid(p_points[i - 1])) {
			distance += (double)point.distance_to(p_points[i - 1]);
		}
		distances[i] = distance;
		const bool hidden = i < p_erased.size() && p_erased[i].booleanize();
		if (hidden || !valid(point)) {
			if (run.size() > 1) {
				runs.push_back(run);
				starts.push_back(i - run.size());
			}
			run.clear();
			continue;
		}
		run.push_back(point);
	}
	if (run.size() > 1) {
		runs.push_back(run);
		starts.push_back(count - run.size());
	}
	Dictionary out;
	out["distances"] = distances;
	out["runs"] = runs;
	out["starts"] = starts;
	return out;
}

PackedVector2Array TamakiDraw::scale_points(const PackedVector2Array &p_points, const Vector2 &p_center,
		double p_factor) const {
	const int count = p_points.size();
	PackedVector2Array out;
	out.resize(count);
	for (int i = 0; i < count; ++i) {
		out[i] = p_center + (p_points[i] - p_center) * (real_t)p_factor;
	}
	return out;
}

Dictionary TamakiDraw::sparks(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
		const PackedFloat64Array &p_angles, const PackedFloat64Array &p_radii,
		const PackedFloat64Array &p_sizes, const PackedFloat64Array &p_ages,
		const PackedFloat64Array &p_lives, const PackedColorArray &p_colors,
		const PackedVector2Array &p_octagon,
		const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
		const Projection &p_projection, const Vector2 &p_viewport_size) const {
	const int count = p_angles.size();
	const int corners = p_octagon.size();
	PackedVector2Array verts;
	PackedColorArray colors;
	PackedInt32Array indices;
	if (count > 0 && corners >= 3) {
		verts.resize(count * corners);
		colors.resize(count * corners);
		indices.resize(count * (corners - 2) * 3);
		const Transform3D camera_inv = p_camera_transform.affine_inverse();
		int v = 0;
		int idx = 0;
		for (int i = 0; i < count; ++i) {
			Vector2 design;
			const double radius = i < p_radii.size() ? p_radii[i] : 1.0;
			if (!sample_ring(p_ring, p_gaps, p_angles[i], radius, design)) {
				continue;
			}
			const Vector3 world = p_ring_transform.xform(Vector3(design.x, design.y, 0.0));
			const Vector2 p = project_world(world, camera_inv, p_projection, p_viewport_size);
			if (!Math::is_finite(p.x) || !Math::is_finite(p.y) || p.x >= 1.0e9 || p.y >= 1.0e9) {
				continue;
			}
			const double life = i < p_lives.size() ? MAX(p_lives[i], 0.001) : 0.001;
			const double fade = 1.0 - (i < p_ages.size() ? p_ages[i] : 0.0) / life;
			const Color source = i < p_colors.size() ? p_colors[i] : Color(1, 1, 1, 1);
			const Color tint(source.r, source.g, source.b, (real_t)(fade * 0.85));
			const real_t size = (real_t)(i < p_sizes.size() ? p_sizes[i] : 0.0);
			const int base = v;
			for (int c = 0; c < corners; ++c) {
				verts[v] = p + p_octagon[c] * size;
				colors[v] = tint;
				++v;
			}
			for (int k = 0; k < corners - 2; ++k) {
				indices[idx++] = base;
				indices[idx++] = base + k + 1;
				indices[idx++] = base + k + 2;
			}
		}
		verts.resize(v);
		colors.resize(v);
		indices.resize(idx);
	}
	Dictionary out;
	out["points"] = verts;
	out["colors"] = colors;
	out["indices"] = indices;
	return out;
}

Dictionary TamakiDraw::rects(const PackedVector4Array &p_rects, const PackedColorArray &p_colors) const {
	// 每个矩形 4 顶点 / 6 索引，顶点坐标和颜色逐位等于 CanvasItem.draw_rect 的四边形，
	// 所以整批一次提交和逐条 draw_rect 的画面完全一致（只有提交次数变少）。
	const int count = MIN(p_rects.size(), p_colors.size());
	PackedVector2Array verts;
	PackedColorArray colors;
	PackedInt32Array indices;
	verts.resize(count * 4);
	colors.resize(count * 4);
	indices.resize(count * 6);
	int v = 0;
	int idx = 0;
	for (int i = 0; i < count; ++i) {
		const Vector4 r = p_rects[i];
		const Vector2 high = Vector2(r.x + r.z, r.y + r.w);
		const Color color = p_colors[i];
		verts[v] = Vector2(r.x, r.y);
		verts[v + 1] = Vector2(high.x, r.y);
		verts[v + 2] = high;
		verts[v + 3] = Vector2(r.x, high.y);
		colors[v] = color;
		colors[v + 1] = color;
		colors[v + 2] = color;
		colors[v + 3] = color;
		indices[idx++] = v;
		indices[idx++] = v + 1;
		indices[idx++] = v + 2;
		indices[idx++] = v;
		indices[idx++] = v + 2;
		indices[idx++] = v + 3;
		v += 4;
	}
	Dictionary out;
	out["points"] = verts;
	out["colors"] = colors;
	out["indices"] = indices;
	return out;
}

Dictionary TamakiDraw::circles(const PackedVector2Array &p_centers,
		const PackedFloat64Array &p_radii, const PackedColorArray &p_colors) const {
	// 一批实心圆，顶点和索引与引擎 draw_circle（canvas_item_add_ellipse）逐位相同：
	// 每圆 65 个边点（i*TAU/64，第 65 个是接缝重复点）+ 圆心存最后，
	// 三角形 (圆心, i, i+1)。一个圆一个扇形，直接喂 canvas_item_add_triangle_array。
	const int count = MIN(p_centers.size(), MIN(p_radii.size(), p_colors.size()));
	PackedVector2Array verts;
	PackedColorArray colors;
	PackedInt32Array indices;
	if (count > 0) {
		verts.resize(count * 66);
		colors.resize(count * 66);
		indices.resize(count * 64 * 3);
		int v = 0;
		int idx = 0;
		for (int c = 0; c < count; ++c) {
			const Vector2 center = p_centers[c];
			const real_t radius = (real_t)p_radii[c];
			const Color color = p_colors[c];
			const int base = v;
			for (int i = 0; i <= 64; ++i) {
				const double angle = (double)i * Math_TAU / 64.0;
				verts[v] = center + Vector2((real_t)Math::cos(angle), (real_t)Math::sin(angle)) * radius;
				colors[v] = color;
				++v;
			}
			verts[v] = center;
			colors[v] = color;
			++v;
			const int center_index = base + 65;
			for (int i = 0; i < 64; ++i) {
				indices[idx++] = center_index;
				indices[idx++] = base + i;
				indices[idx++] = base + i + 1;
			}
		}
	}
	Dictionary out;
	out["points"] = verts;
	out["colors"] = colors;
	out["indices"] = indices;
	return out;
}

// ── AA 折线合批 ───────────────────────────────────────────────────
// offsets 每两条一组：第 s 条折线是 points[offsets[2s] .. offsets[2s+1])。
// 折线之间可以共用点（同一段弧上叠几条不同宽度的描边），不必复制点。
Dictionary TamakiDraw::aa_batch(const PackedVector2Array &p_points,
		const PackedInt32Array &p_offsets, const PackedFloat64Array &p_widths,
		const PackedColorArray &p_colors) const {
	DrawBatch batch;
	const int strokes = MIN(MIN(p_offsets.size() / 2, p_widths.size()), p_colors.size());
	for (int s = 0; s < strokes; ++s) {
		const int from = p_offsets[s * 2];
		const int to = p_offsets[s * 2 + 1];
		if (from < 0 || to > p_points.size() || to < from) {
			continue;
		}
		batch.add_polyline(p_points.ptr() + from, to - from, p_colors.ptr() + s, 1,
				(real_t)p_widths[s], true);
	}
	return batch.to_dict();
}

Dictionary TamakiDraw::aa_stack(const PackedVector2Array &p_points,
		const PackedFloat64Array &p_widths, const PackedColorArray &p_colors) const {
	DrawBatch batch;
	const int strokes = MIN(p_widths.size(), p_colors.size());
	for (int s = 0; s < strokes; ++s) {
		batch.add_polyline(p_points.ptr(), p_points.size(), p_colors.ptr() + s, 1,
				(real_t)p_widths[s], true);
	}
	return batch.to_dict();
}

Dictionary TamakiDraw::glow_lines_aa(const PackedVector2Array &p_projected, int p_steps,
		const PackedFloat64Array &p_light_alpha, const PackedColorArray &p_light_colors,
		const PackedFloat64Array &p_band_lighten, const PackedFloat64Array &p_band_alpha,
		const PackedFloat64Array &p_band_widths) const {
	DrawBatch batch;
	const int steps = MAX(p_steps, 1);
	const int band_count = p_band_alpha.size();
	const int line_size = steps + 1;
	if (band_count <= 0 || p_projected.size() < line_size) {
		return batch.to_dict();
	}
	const int light_count = p_projected.size() / (line_size * band_count);
	PackedVector2Array line_points;
	PackedColorArray line_colors;
	line_points.resize(line_size);
	line_colors.resize(line_size);
	for (int l = 0; l < light_count; ++l) {
		const real_t light_alpha = l < p_light_alpha.size() ? (real_t)p_light_alpha[l] : 1.0f;
		const Color light_color = l < p_light_colors.size() ? p_light_colors[l] : Color(1, 1, 1, 1);
		for (int b = 0; b < band_count; ++b) {
			const real_t lighten = b < p_band_lighten.size() ? (real_t)p_band_lighten[b] : 0.0f;
			const real_t band_alpha = b < p_band_alpha.size() ? (real_t)p_band_alpha[b] : 1.0f;
			const real_t width = b < p_band_widths.size() ? (real_t)p_band_widths[b] : 1.0f;
			int used = 0;
			const int base = (l * band_count + b) * line_size;
			for (int i = 0; i <= steps; ++i) {
				const Vector2 point = p_projected[base + i];
				if (!Math::is_finite(point.x) || !Math::is_finite(point.y) || point.x >= 1.0e9 || point.y >= 1.0e9) {
					continue;
				}
				const double q = (double)i / (double)steps * 2.0 - 1.0;
				const double envelope = Math::pow(MAX(0.0, Math::cos(q * Math_PI * 0.5)), 1.4);
				line_points[used] = point;
				const Color tint = light_color.lightened(lighten);
				line_colors[used] = Color(tint.r, tint.g, tint.b, band_alpha * light_alpha * (real_t)envelope);
				++used;
			}
			if (used >= 2) {
				batch.add_polyline(line_points.ptr(), used, line_colors.ptr(), used, width, true);
			}
		}
	}
	return batch.to_dict();
}

Dictionary TamakiDraw::band_merge(const PackedVector2Array &p_points, double p_core_half,
		double p_edge_half, const Color &p_core_color, const Color &p_edge_color, double p_core_u,
		double p_edge_u, double p_glow_width, const Color &p_glow_color) const {
	// 一条音符条带 = 底光（非 AA 单带）+ 色芯 + 白边，一次 triangle array 提交。
	// 图集按列拼：色芯/底光采样纯白列，白边采样横截面列且 v 仍是 0..1，
	// 所以白边采到的纹素和原来单独一张 1×64 贴图完全相同。
	DrawBatch batch;
	batch.uv_u = (real_t)p_core_u;
	batch.uv_v = 0.5f;
	if (p_glow_width > 0.0) {
		batch.add_polyline(p_points.ptr(), p_points.size(), &p_glow_color, 1,
				(real_t)p_glow_width, false);
	}
	StripBuf buf;
	build_band_strip(p_points, (real_t)p_core_half, false, 0.5f, 0.5f, (real_t)p_core_u, buf);
	buf.cols.assign(buf.pts.size(), p_core_color);
	batch.add_band(buf);
	build_band_strip(p_points, (real_t)p_edge_half, false, 1.0f, 0.0f, (real_t)p_edge_u, buf);
	buf.cols.assign(buf.pts.size(), p_edge_color);
	batch.add_band(buf);
	return batch.to_dict();
}

Dictionary TamakiDraw::draw_batch(const Array &p_ops, double p_uv_u, double p_uv_v) const {
	// 一层 2D 几何整批：ops 按绘制顺序排列，输出一份 triangle array。
	// 图集里的采样位置由调用方给（u / vm / vp），这里只负责顶点、颜色、索引和顺序。
	// p_uv_u/p_uv_v 是纯色图元（折线/圆/多边形）采样的白色纹素：常数 uv，不插值。
	DrawBatch batch;
	batch.uv_u = (real_t)p_uv_u;
	batch.uv_v = (real_t)p_uv_v;
	StripBuf band_buf;
	for (int i = 0; i < p_ops.size(); ++i) {
		const Dictionary op = p_ops[i];
		const String kind = String(op.get("t", String()));
		if (kind == "poly" || kind == "polyc") {
			const PackedVector2Array points = op.get("p", PackedVector2Array());
			if (points.size() < 2) {
				continue;
			}
			const real_t width = (real_t)(double)op.get("w", -1.0);
			const bool aa = (bool)op.get("aa", false);
			if (kind == "poly") {
				const Color color = op.get("c", Color(1, 1, 1, 1));
				batch.add_polyline(points.ptr(), points.size(), &color, 1, width, aa);
			} else {
				const PackedColorArray colors = op.get("c", PackedColorArray());
				batch.add_polyline(points.ptr(), points.size(), colors.ptr(), colors.size(), width, aa);
			}
		} else if (kind == "band") {
			const PackedVector2Array points = op.get("p", PackedVector2Array());
			if (points.size() < 2) {
				continue;
			}
			StripBuf &buf = band_buf;
			build_band_strip(points, (real_t)(double)op.get("half", 0.0),
					(bool)op.get("closed", false), (real_t)(double)op.get("vp", 1.0),
					(real_t)(double)op.get("vm", 0.0), (real_t)(double)op.get("u", 0.5), buf);
			buf.cols.assign(buf.pts.size(), op.get("c", Color(1, 1, 1, 1)));
			batch.add_band(buf);
		} else if (kind == "pairs") {
			const PackedVector2Array inner = op.get("a", PackedVector2Array());
			const PackedVector2Array outer = op.get("b", PackedVector2Array());
			const int count = MIN(inner.size(), outer.size());
			if (count < 2) {
				continue;
			}
			const real_t u = (real_t)(double)op.get("u", 0.5);
			const Vector2 uv_in((real_t)u, (real_t)(double)op.get("vm", 0.0));
			const Vector2 uv_out((real_t)u, (real_t)(double)op.get("vp", 1.0));
			const Color color = op.get("c", Color(1, 1, 1, 1));
			const int base = (int)batch.pts.size();
			for (int k = 0; k < count; ++k) {
				batch.pts.push_back(inner[k]);
				batch.pts.push_back(outer[k]);
				batch.cols.push_back(color);
				batch.cols.push_back(color);
				batch.uvs.push_back(uv_in);
				batch.uvs.push_back(uv_out);
			}
			for (int k = 0; k < count - 1; ++k) {
				const int b = base + k * 2;
				batch.idx.push_back(b);
				batch.idx.push_back(b + 1);
				batch.idx.push_back(b + 2);
				batch.idx.push_back(b + 1);
				batch.idx.push_back(b + 3);
				batch.idx.push_back(b + 2);
			}
		} else if (kind == "strip") {
			// 已经算好的条带（Path 轨迹缓存）：只把 v 从 0..1 重映射到图集的行区间。
			const PackedVector2Array points = op.get("p", PackedVector2Array());
			const PackedVector2Array uvs = op.get("uvs", PackedVector2Array());
			const PackedInt32Array indices = op.get("i", PackedInt32Array());
			if (points.is_empty() || uvs.size() != points.size() || indices.is_empty()) {
				continue;
			}
			const real_t u = (real_t)(double)op.get("u", 0.5);
			const real_t vm = (real_t)(double)op.get("vm", 0.0);
			const real_t vp = (real_t)(double)op.get("vp", 1.0);
			const Color color = op.get("c", Color(1, 1, 1, 1));
			const int base = (int)batch.pts.size();
			for (int k = 0; k < points.size(); ++k) {
				batch.pts.push_back(points[k]);
				batch.cols.push_back(color);
				batch.uvs.push_back(Vector2(u, vm + uvs[k].y * (vp - vm)));
			}
			for (int k = 0; k < indices.size(); ++k) {
				batch.idx.push_back(base + indices[k]);
			}
		} else if (kind == "quads") {
			// 展开好的四边形（箭头/履带纹）：每 4 个点一张图，uv 铺满图集里的图块。
			const PackedVector2Array points = op.get("p", PackedVector2Array());
			PackedColorArray colors = op.get("c", PackedColorArray());
			const int count = points.size() / 4;
			if (count < 1) {
				continue;
			}
			const Vector2 uv_min = op.get("uvmin", Vector2(0, 0));
			const Vector2 uv_max = op.get("uvmax", Vector2(1, 1));
			const int base = (int)batch.pts.size();
			for (int k = 0; k < count; ++k) {
				const int at = k * 4;
				batch.pts.push_back(points[at]);
				batch.pts.push_back(points[at + 1]);
				batch.pts.push_back(points[at + 2]);
				batch.pts.push_back(points[at + 3]);
				batch.uvs.push_back(Vector2(uv_min.x, uv_min.y));
				batch.uvs.push_back(Vector2(uv_max.x, uv_min.y));
				batch.uvs.push_back(Vector2(uv_max.x, uv_max.y));
				batch.uvs.push_back(Vector2(uv_min.x, uv_max.y));
				for (int c = 0; c < 4; ++c) {
					batch.cols.push_back(at + c < colors.size() ? colors[at + c] : Color(1, 1, 1, 1));
				}
				batch.idx.push_back(base + at);
				batch.idx.push_back(base + at + 1);
				batch.idx.push_back(base + at + 2);
				batch.idx.push_back(base + at);
				batch.idx.push_back(base + at + 2);
				batch.idx.push_back(base + at + 3);
			}
		} else if (kind == "quad") {
			const PackedVector2Array points = op.get("p", PackedVector2Array());
			const PackedVector2Array uvs = op.get("uv", PackedVector2Array());
			if (points.size() != 4 || uvs.size() != 4) {
				continue;
			}
			const int base = (int)batch.pts.size();
			const Color color = op.get("c", Color(1, 1, 1, 1));
			for (int k = 0; k < 4; ++k) {
				batch.pts.push_back(points[k]);
				batch.cols.push_back(color);
				batch.uvs.push_back(uvs[k]);
			}
			batch.idx.push_back(base);
			batch.idx.push_back(base + 1);
			batch.idx.push_back(base + 2);
			batch.idx.push_back(base);
			batch.idx.push_back(base + 2);
			batch.idx.push_back(base + 3);
		} else if (kind == "polygon") {
			// 与 canvas_item_add_polygon 相同：用引擎自己的三角化，所以三角形完全一致。
			const PackedVector2Array points = op.get("p", PackedVector2Array());
			if (points.size() < 3) {
				continue;
			}
			const PackedInt32Array triangles = Geometry2D::get_singleton()->triangulate_polygon(points);
			if (triangles.is_empty()) {
				continue;
			}
			const int base = (int)batch.pts.size();
			const Color color = op.get("c", Color(1, 1, 1, 1));
			for (int k = 0; k < points.size(); ++k) {
				batch.pts.push_back(points[k]);
				batch.cols.push_back(color);
				batch.uvs.push_back(Vector2(batch.uv_u, batch.uv_v));
			}
			for (int k = 0; k < triangles.size(); ++k) {
				batch.idx.push_back(base + triangles[k]);
			}
		} else if (kind == "circle") {
			batch_add_circle(batch, op.get("at", Vector2()), (double)op.get("r", 0.0),
					op.get("c", Color(1, 1, 1, 1)));
		} else if (kind == "arc") {
			batch_add_arc(batch, op.get("at", Vector2()), (double)op.get("r", 0.0),
					(double)op.get("a0", 0.0), (double)op.get("a1", 0.0), (int)op.get("n", 32),
					(double)op.get("w", 1.0), op.get("c", Color(1, 1, 1, 1)),
					(bool)op.get("aa", false));
		}
	}
	return batch.to_dict();
}


// ── 有状态的图元批（一层一次提交）─────────────────────────────────
// 每个方法只接收 Packed 数组，几何直接追加到 DrawBatch；submit() 在原生层提交，
// 不再把顶点/索引数组回传 GDScript。与 draw_batch(ops) 的逐图元代码一一对应。
struct BatchState {
	DrawBatch batch;
	StripBuf band_buf;
	StripBuf band_buf2;
	// note_layer / pops_layer 的临时数组跨帧复用，避免每帧多次堆分配。
	std::vector<Vector2> cap_pos;
	std::vector<real_t> cap_rad;
	std::vector<Color> cap_col;
	std::vector<real_t> cap_alpha;
	std::vector<Vector2> centers;
	std::vector<Vector2> run;
	std::vector<Vector2> pop_scaled;
	std::vector<Vector2> pop_centers;
	std::vector<real_t> pop_radii;
	std::vector<Color> pop_tints;
};

TamakiDrawBatch::TamakiDrawBatch() {
	state = memnew(BatchState);
}

TamakiDrawBatch::~TamakiDrawBatch() {
	if (state != nullptr) {
		memdelete(static_cast<BatchState *>(state));
		state = nullptr;
	}
}

BatchState *batch_state(void *p_state) {
	return static_cast<BatchState *>(p_state);
}

void TamakiDrawBatch::set_white_uv(double p_u, double p_v) {
	BatchState *s = batch_state(state);
	s->batch.uv_u = (real_t)p_u;
	s->batch.uv_v = (real_t)p_v;
}

void TamakiDrawBatch::clear() {
	batch_state(state)->batch.clear_all();
}

int64_t TamakiDrawBatch::size() const {
	const BatchState *s = static_cast<const BatchState *>(state);
	return (int64_t)s->batch.idx.size() / 3;
}

void TamakiDrawBatch::polyline(const PackedVector2Array &p_points, const Color &p_color,
		double p_width, bool p_antialiased) {
	if (p_points.size() < 2) {
		return;
	}
	batch_state(state)->batch.add_polyline(p_points.ptr(), p_points.size(), &p_color, 1,
			(real_t)p_width, p_antialiased);
}

void TamakiDrawBatch::polyline_colors(const PackedVector2Array &p_points,
		const PackedColorArray &p_colors, double p_width, bool p_antialiased) {
	if (p_points.size() < 2) {
		return;
	}
	batch_state(state)->batch.add_polyline(p_points.ptr(), p_points.size(), p_colors.ptr(),
			p_colors.size(), (real_t)p_width, p_antialiased);
}

void TamakiDrawBatch::polyline_stack(const PackedVector2Array &p_points,
		const PackedFloat64Array &p_widths, const PackedColorArray &p_colors) {
	if (p_points.size() < 2) {
		return;
	}
	DrawBatch &b = batch_state(state)->batch;
	const int strokes = MIN(p_widths.size(), p_colors.size());
	for (int i = 0; i < strokes; ++i) {
		b.add_polyline(p_points.ptr(), p_points.size(), p_colors.ptr() + i, 1,
				(real_t)p_widths[i], true);
	}
}

void TamakiDrawBatch::band(const PackedVector2Array &p_points, double p_half, double p_u,
		double p_vm, double p_vp, const Color &p_color) {
	if (p_points.size() < 2) {
		return;
	}
	StripBuf buf;
	build_band_strip(p_points, (real_t)p_half, false, (real_t)p_vp, (real_t)p_vm, (real_t)p_u, buf);
	buf.cols.assign(buf.pts.size(), p_color);
	batch_state(state)->batch.add_band(buf);
}

void TamakiDrawBatch::pairs(const PackedVector2Array &p_inner, const PackedVector2Array &p_outer,
		double p_u, double p_vm, double p_vp, const Color &p_color) {
	const int count = MIN(p_inner.size(), p_outer.size());
	if (count < 2) {
		return;
	}
	DrawBatch &b = batch_state(state)->batch;
	const Vector2 uv_in((real_t)p_u, (real_t)p_vm);
	const Vector2 uv_out((real_t)p_u, (real_t)p_vp);
	const int base = (int)b.pts.size();
	for (int k = 0; k < count; ++k) {
		b.pts.push_back(p_inner[k]);
		b.pts.push_back(p_outer[k]);
		b.cols.push_back(p_color);
		b.cols.push_back(p_color);
		b.uvs.push_back(uv_in);
		b.uvs.push_back(uv_out);
	}
	for (int k = 0; k < count - 1; ++k) {
		const int q = base + k * 2;
		b.idx.push_back(q);
		b.idx.push_back(q + 1);
		b.idx.push_back(q + 2);
		b.idx.push_back(q + 1);
		b.idx.push_back(q + 3);
		b.idx.push_back(q + 2);
	}
}

void TamakiDrawBatch::strip(const PackedVector2Array &p_points, const PackedVector2Array &p_uvs,
		const PackedInt32Array &p_indices, double p_u, double p_vm, double p_vp,
		const Color &p_color) {
	if (p_points.is_empty() || p_uvs.size() != p_points.size() || p_indices.is_empty()) {
		return;
	}
	DrawBatch &b = batch_state(state)->batch;
	const real_t u = (real_t)p_u;
	const real_t vm = (real_t)p_vm;
	const real_t range = (real_t)p_vp - vm;
	const int base = (int)b.pts.size();
	for (int k = 0; k < p_points.size(); ++k) {
		b.pts.push_back(p_points[k]);
		b.cols.push_back(p_color);
		b.uvs.push_back(Vector2(u, vm + p_uvs[k].y * range));
	}
	for (int k = 0; k < p_indices.size(); ++k) {
		b.idx.push_back(base + p_indices[k]);
	}
}

void TamakiDrawBatch::band_runs(const PackedVector2Array &p_points,
		const PackedInt32Array &p_offsets, const PackedFloat64Array &p_halves,
		const PackedColorArray &p_colors, const PackedFloat64Array &p_us,
		const PackedFloat64Array &p_vms, const PackedFloat64Array &p_vps) {
	BatchState *s = batch_state(state);
	DrawBatch &b = s->batch;
	const int bands = MAX(0, p_offsets.size() - 1);
	for (int i = 0; i < bands; ++i) {
		const int start = CLAMP(p_offsets[i], 0, p_points.size());
		const int end = CLAMP(p_offsets[i + 1], start, p_points.size());
		const int count = end - start;
		if (count < 2) {
			continue;
		}
		StripBuf &buf = s->band_buf;
		build_band_strip_raw(p_points.ptr() + start, count,
				(real_t)(p_halves.is_empty() ? 1.0 : p_halves[MIN(i, p_halves.size() - 1)]), false,
				(real_t)(p_vps.is_empty() ? 1.0 : p_vps[MIN(i, p_vps.size() - 1)]),
				(real_t)(p_vms.is_empty() ? 0.0 : p_vms[MIN(i, p_vms.size() - 1)]),
				(real_t)(p_us.is_empty() ? -1.0 : p_us[MIN(i, p_us.size() - 1)]), buf);
		buf.cols.assign(buf.pts.size(),
				p_colors.is_empty() ? Color(1, 1, 1, 1) : p_colors[MIN(i, p_colors.size() - 1)]);
		b.add_band(buf);
	}
}

void TamakiDrawBatch::band_merged_runs(const PackedVector2Array &p_points,
		const PackedInt32Array &p_offsets, const PackedFloat64Array &p_core_halves,
		const PackedFloat64Array &p_edge_halves, const PackedColorArray &p_core_colors,
		const PackedColorArray &p_edge_colors, const PackedFloat64Array &p_glow_widths,
		const PackedColorArray &p_glow_colors, double p_core_u, double p_core_v,
		double p_edge_u, double p_edge_vm, double p_edge_vp) {
	BatchState *s = batch_state(state);
	DrawBatch &b = s->batch;
	const int runs = MAX(0, p_offsets.size() - 1);
	for (int i = 0; i < runs; ++i) {
		const int start = CLAMP(p_offsets[i], 0, p_points.size());
		const int end = CLAMP(p_offsets[i + 1], start, p_points.size());
		const int count = end - start;
		if (count < 2) {
			continue;
		}
		const Color core_color = p_core_colors.is_empty() ? Color(1, 1, 1, 1)
				: p_core_colors[MIN(i, p_core_colors.size() - 1)];
		const Color edge_color = p_edge_colors.is_empty() ? Color(1, 1, 1, 1)
				: p_edge_colors[MIN(i, p_edge_colors.size() - 1)];
		const double glow_width = p_glow_widths.is_empty() ? 0.0
				: p_glow_widths[MIN(i, p_glow_widths.size() - 1)];
		if (glow_width > 0.0) {
			const Color glow_color = p_glow_colors.is_empty() ? Color(0, 0, 0, 0)
					: p_glow_colors[MIN(i, p_glow_colors.size() - 1)];
			b.add_polyline(p_points.ptr() + start, count, &glow_color, 1, (real_t)glow_width, false);
		}
		StripBuf &buf = s->band_buf;
		build_band_strip_raw(p_points.ptr() + start, count,
				(real_t)(p_core_halves.is_empty() ? 1.0
						: p_core_halves[MIN(i, p_core_halves.size() - 1)]), false,
				(real_t)p_core_v, (real_t)p_core_v, (real_t)p_core_u, buf);
		buf.cols.assign(buf.pts.size(), core_color);
		b.add_band(buf);
		build_band_strip_raw(p_points.ptr() + start, count,
				(real_t)(p_edge_halves.is_empty() ? 1.0
						: p_edge_halves[MIN(i, p_edge_halves.size() - 1)]), false,
				(real_t)p_edge_vp, (real_t)p_edge_vm, (real_t)p_edge_u, buf);
		buf.cols.assign(buf.pts.size(), edge_color);
		b.add_band(buf);
	}
}

void TamakiDrawBatch::pairs_runs(const PackedVector2Array &p_inner,
		const PackedInt32Array &p_inner_offsets, const PackedVector2Array &p_outer,
		const PackedInt32Array &p_outer_offsets, const PackedColorArray &p_colors, double p_u,
		double p_vm, double p_vp) {
	DrawBatch &b = batch_state(state)->batch;
	const int runs = MAX(0, MIN(p_inner_offsets.size(), p_outer_offsets.size()) - 1);
	const Vector2 uv_in((real_t)p_u, (real_t)p_vm);
	const Vector2 uv_out((real_t)p_u, (real_t)p_vp);
	for (int i = 0; i < runs; ++i) {
		const int inner_start = CLAMP(p_inner_offsets[i], 0, p_inner.size());
		const int inner_end = CLAMP(p_inner_offsets[i + 1], inner_start, p_inner.size());
		const int outer_start = CLAMP(p_outer_offsets[i], 0, p_outer.size());
		const int outer_end = CLAMP(p_outer_offsets[i + 1], outer_start, p_outer.size());
		const int count = MIN(inner_end - inner_start, outer_end - outer_start);
		if (count < 2) {
			continue;
		}
		const Color color = i < p_colors.size() ? p_colors[i] : Color(1, 1, 1, 1);
		const int base = (int)b.pts.size();
		for (int k = 0; k < count; ++k) {
			b.pts.push_back(p_inner[inner_start + k]);
			b.pts.push_back(p_outer[outer_start + k]);
			b.cols.push_back(color);
			b.cols.push_back(color);
			b.uvs.push_back(uv_in);
			b.uvs.push_back(uv_out);
		}
		for (int k = 0; k < count - 1; ++k) {
			const int q = base + k * 2;
			b.idx.push_back(q);
			b.idx.push_back(q + 1);
			b.idx.push_back(q + 2);
			b.idx.push_back(q + 1);
			b.idx.push_back(q + 3);
			b.idx.push_back(q + 2);
		}
	}
}

void TamakiDrawBatch::polylines_runs(const PackedVector2Array &p_points,
		const PackedInt32Array &p_offsets, const PackedFloat64Array &p_widths,
		const PackedColorArray &p_colors, bool p_antialiased) {
	DrawBatch &b = batch_state(state)->batch;
	const int lines = MAX(0, p_offsets.size() - 1);
	for (int i = 0; i < lines; ++i) {
		const int start = CLAMP(p_offsets[i], 0, p_points.size());
		const int end = CLAMP(p_offsets[i + 1], start, p_points.size());
		const int count = end - start;
		if (count < 2) {
			continue;
		}
		const Color color = i < p_colors.size() ? p_colors[i] : Color(1, 1, 1, 1);
		b.add_polyline(p_points.ptr() + start, count, &color, 1,
				(real_t)(i < p_widths.size() ? p_widths[i] : 1.0), p_antialiased);
	}
}

void TamakiDrawBatch::lines(const PackedVector2Array &p_points,
		const PackedFloat64Array &p_widths, const PackedColorArray &p_colors) {
	DrawBatch &b = batch_state(state)->batch;
	const int count = p_points.size() / 2;
	for (int i = 0; i < count; ++i) {
		const Color color = i < p_colors.size() ? p_colors[i] : Color(1, 1, 1, 1);
		b.add_polyline(p_points.ptr() + i * 2, 2, &color, 1,
				(real_t)(i < p_widths.size() ? p_widths[i] : 1.0), false);
	}
}

void TamakiDrawBatch::arcs(const PackedVector2Array &p_centers,
		const PackedFloat64Array &p_radii, const PackedFloat64Array &p_starts,
		const PackedFloat64Array &p_ends, const PackedInt32Array &p_counts,
		const PackedFloat64Array &p_widths, const PackedColorArray &p_colors,
		bool p_antialiased) {
	DrawBatch &b = batch_state(state)->batch;
	const int count = p_centers.size();
	for (int i = 0; i < count; ++i) {
		if (i >= p_radii.size() || i >= p_starts.size() || i >= p_ends.size()) {
			break;
		}
		const Color color = i < p_colors.size() ? p_colors[i] : Color(1, 1, 1, 1);
		batch_add_arc(b, p_centers[i], p_radii[i], p_starts[i], p_ends[i],
				i < p_counts.size() ? p_counts[i] : 16,
				(real_t)(i < p_widths.size() ? p_widths[i] : -1.0), color, p_antialiased);
	}
}

void batch_add_atlas_quad(DrawBatch &r_batch, const Vector2 &p_center, const Vector2 &p_size,
		const Rect2 &p_uv, const Color &p_color) {
	const Vector2 half = p_size * 0.5f;
	const Vector2 from = p_center - half;
	const Vector2 to = p_center + half;
	const Vector2 uv_end = p_uv.position + p_uv.size;
	const int base = (int)r_batch.pts.size();
	r_batch.pts.push_back(from);
	r_batch.pts.push_back(Vector2(to.x, from.y));
	r_batch.pts.push_back(to);
	r_batch.pts.push_back(Vector2(from.x, to.y));
	r_batch.uvs.push_back(p_uv.position);
	r_batch.uvs.push_back(Vector2(uv_end.x, p_uv.position.y));
	r_batch.uvs.push_back(uv_end);
	r_batch.uvs.push_back(Vector2(p_uv.position.x, uv_end.y));
	for (int k = 0; k < 4; ++k) {
		r_batch.cols.push_back(p_color);
	}
	r_batch.idx.push_back(base);
	r_batch.idx.push_back(base + 1);
	r_batch.idx.push_back(base + 2);
	r_batch.idx.push_back(base);
	r_batch.idx.push_back(base + 2);
	r_batch.idx.push_back(base + 3);
}

Dictionary TamakiDrawBatch::note_layer(const PackedVector2Array &p_ring,
		const PackedByteArray &p_gaps, const PackedFloat64Array &p_starts,
		const PackedFloat64Array &p_spans, const PackedInt32Array &p_steps,
		const PackedFloat64Array &p_scales, const PackedInt32Array &p_kinds,
		const PackedColorArray &p_tints, const PackedFloat64Array &p_alphas,
		const PackedVector2Array &p_link_a, const PackedVector2Array &p_link_b,
		const PackedFloat64Array &p_partner_alphas, double p_core_half, double p_edge_half,
		double p_band_width, double p_glow, double p_glow_mul, double p_white_u,
		double p_white_v, double p_edge_u, double p_edge_v0, double p_edge_v1,
		double p_link_width, double p_cap_scale, const Dictionary &p_glyphs,
		const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
		const Projection &p_projection, const Vector2 &p_viewport_size) {
	BatchState *s = batch_state(state);
	DrawBatch &b = s->batch;
	const int count = MIN(p_starts.size(), p_spans.size());
	std::vector<Vector2> &cap_pos = s->cap_pos;
	std::vector<real_t> &cap_rad = s->cap_rad;
	std::vector<Color> &cap_col = s->cap_col;
	std::vector<real_t> &cap_alpha = s->cap_alpha;
	std::vector<Vector2> &centers = s->centers;
	std::vector<Vector2> &run = s->run;
	StripBuf &strip_buf = s->band_buf;
	StripBuf &strip_buf2 = s->band_buf2;
	cap_pos.clear();
	cap_rad.clear();
	cap_col.clear();
	cap_alpha.clear();
	centers.clear();
	run.clear();
	const Transform3D camera_inv = p_camera_transform.affine_inverse();
	const Vector2 screen_center = project_world(p_ring_transform.xform(Vector3(0, 0, 0)),
			camera_inv, p_projection, p_viewport_size);
	const bool has_glow = p_glow > 0.01 && p_glow_mul > 0.01;
	const double glow_width = has_glow ? p_band_width + 18.0 * p_glow_mul : 0.0;
	// 菱形图块只在真的有 Anchor/Bell 时才从 Dictionary 取，纯 Tap 层省掉 8 次字典查询。
	bool glyphs_ready = false;
	Rect2 anchor_fill_uv;
	Vector2 anchor_fill_size;
	Rect2 anchor_shell_uv;
	Vector2 anchor_shell_size;
	Rect2 bell_fill_uv;
	Vector2 bell_fill_size;
	Rect2 bell_shell_uv;
	Vector2 bell_shell_size;
	const auto ensure_glyphs = [&]() {
		if (glyphs_ready) {
			return;
		}
		anchor_fill_uv = p_glyphs.get("anchor_fill_uv", Rect2(0, 0, 1, 1));
		anchor_fill_size = p_glyphs.get("anchor_fill_size", Vector2(0, 0));
		anchor_shell_uv = p_glyphs.get("anchor_shell_uv", Rect2(0, 0, 1, 1));
		anchor_shell_size = p_glyphs.get("anchor_shell_size", Vector2(0, 0));
		bell_fill_uv = p_glyphs.get("bell_fill_uv", Rect2(0, 0, 1, 1));
		bell_fill_size = p_glyphs.get("bell_fill_size", Vector2(0, 0));
		bell_shell_uv = p_glyphs.get("bell_shell_uv", Rect2(0, 0, 1, 1));
		bell_shell_size = p_glyphs.get("bell_shell_size", Vector2(0, 0));
		glyphs_ready = true;
	};
	const auto flush_run = [&](int p_element, int &r_longest, Vector2 &r_center) {
		if (run.size() >= 2) {
			if ((int)run.size() >= r_longest) {
				r_longest = (int)run.size();
				r_center = run[run.size() / 2];
			}
			const Color tint = p_tints.is_empty() ? Color(1, 1, 1, 1)
					: p_tints[MIN(p_element, p_tints.size() - 1)];
			const double alpha = p_alphas.is_empty() ? 1.0
					: p_alphas[MIN(p_element, p_alphas.size() - 1)];
			const Color core(tint.r, tint.g, tint.b, (real_t)(0.94 * alpha));
			const Color edge(1, 1, 1, (real_t)alpha);
			if (glow_width > 0.0) {
				const Color glow_color(tint.r, tint.g, tint.b,
						(real_t)(0.10 * p_glow * p_glow_mul * alpha));
				b.add_polyline(run.data(), (int)run.size(), &glow_color, 1,
						(real_t)glow_width, false);
			}
			StripBuf &buf_core = strip_buf;
			StripBuf &buf_edge = strip_buf2;
			build_two_band_strips_raw(run.data(), (int)run.size(),
					(real_t)p_core_half, (real_t)p_white_v, (real_t)p_white_v,
					(real_t)p_white_u, buf_core,
					(real_t)p_edge_half, (real_t)p_edge_v1, (real_t)p_edge_v0,
					(real_t)p_edge_u, buf_edge);
			buf_core.cols.assign(buf_core.pts.size(), core);
			b.add_band(buf_core);
			buf_edge.cols.assign(buf_edge.pts.size(), edge);
			b.add_band(buf_edge);
			cap_pos.push_back(run[0]);
			cap_pos.push_back(run[run.size() - 1]);
			cap_rad.push_back((real_t)(12.0 * p_cap_scale));
			cap_rad.push_back((real_t)(12.0 * p_cap_scale));
			cap_col.push_back(tint);
			cap_col.push_back(tint);
			cap_alpha.push_back((real_t)alpha);
			cap_alpha.push_back((real_t)alpha);
		}
		run.clear();
	};
	for (int e = 0; e < count; ++e) {
		const int steps = MAX(p_steps.size() > e ? p_steps[e] : 1, 1);
		const double scale = p_scales.size() > e ? p_scales[e] : 1.0;
		const int kind = p_kinds.size() > e ? p_kinds[e] : 0;
		int longest = 0;
		Vector2 center = Vector2(INFINITY, INFINITY);
		// 双押线在条带下面，和旧路径的绘制顺序一致。
		if (kind == 1 && e < p_link_a.size() && e < p_link_b.size()
				&& Math::is_finite(p_link_a[e].x) && Math::is_finite(p_link_b[e].x)) {
			const Color tint = p_tints.is_empty() ? Color(1, 1, 1, 1)
					: p_tints[MIN(e, p_tints.size() - 1)];
			const double alpha = p_alphas.is_empty() ? 1.0
					: p_alphas[MIN(e, p_alphas.size() - 1)];
			const double partner_alpha = p_partner_alphas.size() > e ? p_partner_alphas[e] : alpha;
			const double line_alpha = MIN(alpha, partner_alpha);
			const Color tip(tint.r, tint.g, tint.b, (real_t)(0.80 * line_alpha));
			const Color middle(tint.r, tint.g, tint.b, (real_t)(0.24 * line_alpha));
			const Vector2 start = p_link_a[e];
			const Vector2 end = p_link_b[e];
			const Vector2 pts[4] = { start, start.lerp(end, 0.20f), start.lerp(end, 0.80f),
				end };
			const Color cols[4] = { tip, middle, middle, tip };
			b.add_polyline(pts, 4, cols, 4, (real_t)p_link_width, true);
		}
		for (int i = 0; i <= steps; ++i) {
			const double angle = p_starts[e] + p_spans[e] * (double)i / (double)steps;
			Vector2 design;
			bool valid = sample_ring(p_ring, p_gaps, angle, scale, design);
			Vector2 point = Vector2(INFINITY, INFINITY);
			if (valid) {
				const Vector3 world = p_ring_transform.xform(Vector3(design.x, design.y, 0.0));
				point = project_world(world, camera_inv, p_projection, p_viewport_size);
				valid = Math::is_finite(point.x) && Math::is_finite(point.y);
			}
			if (!valid) {
				flush_run(e, longest, center);
				continue;
			}
			run.push_back(point);
		}
		flush_run(e, longest, center);
		centers.push_back(center);
		if (longest > 0) {
			const Color tint = p_tints.is_empty() ? Color(1, 1, 1, 1)
					: p_tints[MIN(e, p_tints.size() - 1)];
			const double alpha = p_alphas.is_empty() ? 1.0
					: p_alphas[MIN(e, p_alphas.size() - 1)];
			cap_pos.push_back(center);
			cap_rad.push_back((real_t)(8.0 * p_cap_scale));
			cap_col.push_back(tint);
			cap_alpha.push_back((real_t)alpha);
			if (kind == 1 || kind == 2) {
				ensure_glyphs();
				const Rect2 fill_uv = kind == 1 ? anchor_fill_uv : bell_fill_uv;
				const Vector2 fill_size = kind == 1 ? anchor_fill_size : bell_fill_size;
				const Rect2 shell_uv = kind == 1 ? anchor_shell_uv : bell_shell_uv;
				const Vector2 shell_size = kind == 1 ? anchor_shell_size : bell_shell_size;
				batch_add_atlas_quad(b, center, fill_size, fill_uv,
						Color(tint.r, tint.g, tint.b, (real_t)alpha));
				batch_add_atlas_quad(b, center, shell_size, shell_uv,
						Color(1, 1, 1, (real_t)alpha));
			}
		}
	}
	PackedVector2Array out_pos;
	out_pos.resize((int)cap_pos.size());
	if (!cap_pos.empty()) {
		memcpy(out_pos.ptrw(), cap_pos.data(), cap_pos.size() * sizeof(Vector2));
	}
	PackedFloat64Array out_rad;
	out_rad.resize((int)cap_rad.size());
	for (int i = 0; i < (int)cap_rad.size(); ++i) {
		out_rad[i] = cap_rad[i];
	}
	PackedColorArray out_col;
	out_col.resize((int)cap_col.size());
	if (!cap_col.empty()) {
		memcpy(out_col.ptrw(), cap_col.data(), cap_col.size() * sizeof(Color));
	}
	PackedFloat64Array out_alpha;
	out_alpha.resize((int)cap_alpha.size());
	for (int i = 0; i < (int)cap_alpha.size(); ++i) {
		out_alpha[i] = cap_alpha[i];
	}
	PackedVector2Array out_centers;
	out_centers.resize((int)centers.size());
	if (!centers.empty()) {
		memcpy(out_centers.ptrw(), centers.data(), centers.size() * sizeof(Vector2));
	}
	Dictionary out;
	out["cap_pos"] = out_pos;
	out["cap_rad"] = out_rad;
	out["cap_col"] = out_col;
	out["cap_alpha"] = out_alpha;
	out["centers"] = out_centers;
	return out;
}

void TamakiDrawBatch::star(const Vector2 &p_point, double p_radius, const Color &p_color,
		double p_alpha) {
	DrawBatch &b = batch_state(state)->batch;
	PackedVector2Array base;
	base.resize(10);
	for (int i = 0; i < 10; ++i) {
		const double angle = -Math_PI * 0.5 + Math_TAU * (double)i / 10.0;
		const double radius = (i % 2 == 0) ? p_radius : p_radius * 0.45;
		base[i] = p_point + Vector2((real_t)(Math::cos(angle) * radius),
				(real_t)(Math::sin(angle) * radius));
	}
	const PackedInt32Array triangles = Geometry2D::get_singleton()->triangulate_polygon(base);
	if (triangles.is_empty()) {
		return;
	}
	const double scales[3] = { 1.05, 1.0, 0.86 };
	const Color colors[3] = { Color(0, 0, 0, (real_t)(0.80 * p_alpha)),
		Color(1, 1, 1, (real_t)p_alpha),
		Color(p_color.r, p_color.g, p_color.b, (real_t)p_alpha) };
	for (int s = 0; s < 3; ++s) {
		const int vert_base = (int)b.pts.size();
		for (int i = 0; i < base.size(); ++i) {
			b.pts.push_back(p_point + (base[i] - p_point) * (real_t)scales[s]);
			b.cols.push_back(colors[s]);
			b.uvs.push_back(Vector2(b.uv_u, b.uv_v));
		}
		for (int k = 0; k < triangles.size(); ++k) {
			b.idx.push_back(vert_base + triangles[k]);
		}
	}
	batch_add_circle(b, p_point, p_radius * 0.22, Color(0, 0, 0, (real_t)(0.82 * p_alpha)));
}

void TamakiDrawBatch::hold_body_layer(const PackedVector2Array &p_inner,
		const PackedInt32Array &p_inner_offsets, const PackedVector2Array &p_outer,
		const PackedInt32Array &p_outer_offsets, const PackedColorArray &p_body_colors,
		const PackedColorArray &p_outer_white, const PackedColorArray &p_outer_tint,
		const PackedColorArray &p_inner_tint, const PackedColorArray &p_inner_white,
		const PackedColorArray &p_edge_colors, const PackedByteArray &p_has_tail,
		const PackedByteArray &p_has_edge, double p_u, double p_v0, double p_v1) {
	DrawBatch &b = batch_state(state)->batch;
	const int count = MAX(0, MIN(p_inner_offsets.size(), p_outer_offsets.size()) - 1);
	const Vector2 uv_in((real_t)p_u, (real_t)p_v0);
	const Vector2 uv_out((real_t)p_u, (real_t)p_v1);
	for (int i = 0; i < count; ++i) {
		const int inner_start = CLAMP(p_inner_offsets[i], 0, p_inner.size());
		const int inner_end = CLAMP(p_inner_offsets[i + 1], inner_start, p_inner.size());
		const int outer_start = CLAMP(p_outer_offsets[i], 0, p_outer.size());
		const int outer_end = CLAMP(p_outer_offsets[i + 1], outer_start, p_outer.size());
		const int pairs = MIN(inner_end - inner_start, outer_end - outer_start);
		if (pairs >= 2) {
			const Color color = p_body_colors.is_empty() ? Color(1, 1, 1, 1)
					: p_body_colors[MIN(i, p_body_colors.size() - 1)];
			const int base = (int)b.pts.size();
			for (int k = 0; k < pairs; ++k) {
				b.pts.push_back(p_inner[inner_start + k]);
				b.pts.push_back(p_outer[outer_start + k]);
				b.cols.push_back(color);
				b.cols.push_back(color);
				b.uvs.push_back(uv_in);
				b.uvs.push_back(uv_out);
			}
			for (int k = 0; k < pairs - 1; ++k) {
				const int q = base + k * 2;
				b.idx.push_back(q);
				b.idx.push_back(q + 1);
				b.idx.push_back(q + 2);
				b.idx.push_back(q + 1);
				b.idx.push_back(q + 3);
				b.idx.push_back(q + 2);
			}
		}
		const int outer_count = outer_end - outer_start;
		if (outer_count >= 2) {
			const Color white = p_outer_white.is_empty() ? Color(1, 1, 1, 1)
					: p_outer_white[MIN(i, p_outer_white.size() - 1)];
			const Color tint = p_outer_tint.is_empty() ? Color(1, 1, 1, 1)
					: p_outer_tint[MIN(i, p_outer_tint.size() - 1)];
			b.add_polyline(p_outer.ptr() + outer_start, outer_count, &white, 1, 2.0f, false);
			b.add_polyline(p_outer.ptr() + outer_start, outer_count, &tint, 1, 1.0f, false);
		}
		const bool tail = i < p_has_tail.size() && p_has_tail[i] != 0;
		const int inner_count = inner_end - inner_start;
		if (tail && inner_count >= 2) {
			const Color tint = p_inner_tint.is_empty() ? Color(1, 1, 1, 1)
					: p_inner_tint[MIN(i, p_inner_tint.size() - 1)];
			const Color white = p_inner_white.is_empty() ? Color(1, 1, 1, 1)
					: p_inner_white[MIN(i, p_inner_white.size() - 1)];
			b.add_polyline(p_inner.ptr() + inner_start, inner_count, &tint, 1, 3.0f, false);
			b.add_polyline(p_inner.ptr() + inner_start, inner_count, &white, 1, 1.2f, false);
		}
		const bool edge = i < p_has_edge.size() && p_has_edge[i] != 0;
		if (edge && pairs > 1) {
			const Color color = p_edge_colors.is_empty() ? Color(1, 1, 1, 1)
					: p_edge_colors[MIN(i, p_edge_colors.size() - 1)];
			const Vector2 line[2] = { p_outer[outer_start], p_inner[inner_start] };
			b.add_polyline(line, 2, &color, 1, 1.0f, false);
			const Vector2 line2[2] = { p_outer[outer_end - 1], p_inner[inner_end - 1] };
			b.add_polyline(line2, 2, &color, 1, 1.0f, false);
		}
	}
}

void TamakiDrawBatch::hold_cap_layer(const PackedVector2Array &p_a,
		const PackedVector2Array &p_b, const PackedFloat64Array &p_fades,
		const PackedColorArray &p_tints, const PackedByteArray &p_highlight, double p_band_w,
		double p_outer_w, double p_ns, const Dictionary &p_atlas) {
	BatchState *s = batch_state(state);
	DrawBatch &b = s->batch;
	StripBuf &cap_buf = s->band_buf;
	const int count = MIN(p_a.size(), p_b.size());
	const Rect2 hold_uv = p_atlas.get("hold_cap", Rect2(0, 0, 1, 1));
	const Vector2 white = p_atlas.get("white", Vector2(0.5, 0.5));
	const Rect2 dot_uv = p_atlas.get("dot_core", Rect2(0, 0, 1, 1));
	const Rect2 ring_uv = p_atlas.get("ring_line", Rect2(0, 0, 1, 1));
	for (int i = 0; i < count; ++i) {
		const double fade = p_fades.is_empty() ? 1.0 : p_fades[MIN(i, p_fades.size() - 1)];
		const Color tint = p_tints.is_empty() ? Color(1, 1, 1, 1)
				: p_tints[MIN(i, p_tints.size() - 1)];
		const bool highlight = i < p_highlight.size() && p_highlight[i] != 0;
		const Vector2 a = p_a[i];
		const Vector2 c = p_b[i];
		if (highlight) {
			const Vector2 line[2] = { a, c };
			const Color tint_line(tint.r, tint.g, tint.b, (real_t)(0.22 * fade));
			const Color white_line(1, 1, 1, (real_t)(0.30 * fade));
			b.add_polyline(line, 2, &tint_line, 1, (real_t)(30.0 * p_ns), false);
			b.add_polyline(line, 2, &white_line, 1, (real_t)(24.0 * p_ns), false);
		}
		const Color cap_color(1, 1, 1, (real_t)fade);
		const Vector2 points[2] = { a, c };
		StripBuf &buf = cap_buf;
		build_band_strip_raw(points, 2, (real_t)(p_outer_w * 0.5), false,
				(real_t)hold_uv.position.y, (real_t)(hold_uv.position.y + hold_uv.size.y),
				(real_t)hold_uv.get_center().x, buf);
		buf.cols.assign(buf.pts.size(), cap_color);
		b.add_band(buf);
		const Color core_color(tint.r, tint.g, tint.b, (real_t)(0.95 * fade));
		build_band_strip_raw(points, 2, (real_t)(p_band_w * 0.31), false,
				(real_t)white.y, (real_t)white.y, (real_t)white.x, buf);
		buf.cols.assign(buf.pts.size(), core_color);
		b.add_band(buf);
		for (int k = 0; k < 2; ++k) {
			batch_add_atlas_quad(b, points[k], Vector2((real_t)p_band_w, (real_t)p_band_w), dot_uv,
					Color(tint.r, tint.g, tint.b, (real_t)(0.95 * fade)));
			batch_add_atlas_quad(b, points[k], Vector2((real_t)p_band_w, (real_t)p_band_w), ring_uv,
					Color(1, 1, 1, (real_t)(0.92 * fade)));
		}
		const Vector2 line[2] = { a + Vector2(0, (real_t)(-p_band_w * 0.18)),
			c + Vector2(0, (real_t)(-p_band_w * 0.18)) };
		const Color line_color(1, 1, (real_t)0.94, (real_t)(0.45 * fade));
		b.add_polyline(line, 2, &line_color, 1, (real_t)(p_band_w * 0.18), false);
	}
}

void TamakiDrawBatch::pops_layer(const PackedVector2Array &p_points,
		const PackedInt32Array &p_offsets, const PackedVector2Array &p_centers,
		const PackedFloat64Array &p_ages, const PackedFloat64Array &p_secs,
		const PackedFloat64Array &p_widths,
		const PackedFloat64Array &p_caps, const PackedColorArray &p_colors,
		double p_scale_max, double p_flash_sec) {
	BatchState *s = batch_state(state);
	DrawBatch &b = s->batch;
	const int pops = MAX(0, p_offsets.size() - 1);
	std::vector<Vector2> &scaled = s->pop_scaled;
	std::vector<Vector2> &centers = s->pop_centers;
	std::vector<real_t> &radii = s->pop_radii;
	std::vector<Color> &tints = s->pop_tints;
	for (int i = 0; i < pops; ++i) {
		const int start = CLAMP(p_offsets[i], 0, p_points.size());
		const int end = CLAMP(p_offsets[i + 1], start, p_points.size());
		const int count = end - start;
		if (count < 2) {
			continue;
		}
		const double age = i < p_ages.size() ? p_ages[i] : 0.0;
		const double sec = i < p_secs.size() ? p_secs[i] : 0.24;
		const double t = CLAMP(sec > 0.0 ? age / sec : 1.0, 0.0, 1.0);
		const double alpha = 1.0 - t;
		if (alpha <= 0.01) {
			continue;
		}
		const double scale = 1.0 + (p_scale_max - 1.0) * (1.0 - std::pow(1.0 - t, 2.0));
		const Color color = p_colors.is_empty() ? Color(1, 1, 1, 1)
				: p_colors[MIN(i, p_colors.size() - 1)];
		const double width = (i < p_widths.size() ? p_widths[i] : 1.0) * scale;
		const double cap = (i < p_caps.size() ? p_caps[i] : 1.0) * scale;
		const double flash = CLAMP(1.0 - (p_flash_sec > 0.0 ? age / p_flash_sec : 1.0), 0.0, 1.0);
		scaled.resize(count);
		const Vector2 center = i < p_centers.size() ? p_centers[i] : p_points[start];
		for (int k = 0; k < count; ++k) {
			scaled[k] = center + (p_points[start + k] - center) * (real_t)scale;
		}
		// 三层 AA 折线：黑边、白边、色芯（顺序与 _aa_stack 相同）。
		const Color black(Color(0, 0, 0, 0.55 * alpha));
		const Color white(Color(1, 1, 1, 0.92 * alpha));
		const Color core(color.r, color.g, color.b, (real_t)(0.94 * alpha));
		const real_t stroke_widths[3] = { (real_t)(width + 5.0 * scale), (real_t)width,
			(real_t)MAX(3.0, width * 0.62) };
		const Color stroke_colors[3] = { black, white, core };
		for (int s = 0; s < 3; ++s) {
			b.add_polyline(scaled.data(), count, &stroke_colors[s], 1, stroke_widths[s], true);
		}
		// 两端圆头（黑/白/色）与中心点。
		centers.clear();
		radii.clear();
		tints.clear();
		const Vector2 ends[2] = { scaled[0], scaled[count - 1] };
		for (int e = 0; e < 2; ++e) {
			centers.push_back(ends[e]);
			centers.push_back(ends[e]);
			centers.push_back(ends[e]);
			radii.push_back((real_t)(cap * 2.0));
			radii.push_back((real_t)(cap * 1.58));
			radii.push_back((real_t)cap);
			tints.push_back(Color(0, 0, 0, 0.66 * alpha));
			tints.push_back(Color(1, 1, 1, 0.94 * alpha));
			tints.push_back(Color(color.r, color.g, color.b, 0.95 * alpha));
		}
		const Vector2 middle = scaled[count / 2];
		centers.push_back(middle);
		centers.push_back(middle);
		centers.push_back(middle);
		radii.push_back((real_t)(cap * 1.33));
		radii.push_back((real_t)cap);
		radii.push_back((real_t)(cap * 0.5));
		tints.push_back(Color(0, 0, 0, 0.55 * alpha));
		tints.push_back(Color(1, 1, 1, 0.96 * alpha));
		tints.push_back(Color(color.r, color.g, color.b, alpha));
		for (int c = 0; c < (int)centers.size(); ++c) {
			batch_add_circle(b, centers[c], radii[c], tints[c]);
		}
		if (flash > 0.0) {
			const Color flash_color(1, 1, 1, 0.50 * flash);
			b.add_polyline(scaled.data(), count, &flash_color, 1,
					(real_t)MAX(2.0, width * 0.30), true);
		}
	}
}

void TamakiDrawBatch::quads(const PackedVector2Array &p_points, const PackedColorArray &p_colors,
		const Vector2 &p_uv_min, const Vector2 &p_uv_max) {	const int count = p_points.size() / 4;
	if (count < 1) {
		return;
	}
	DrawBatch &b = batch_state(state)->batch;
	const int base = (int)b.pts.size();
	for (int k = 0; k < count; ++k) {
		const int at = k * 4;
		b.pts.push_back(p_points[at]);
		b.pts.push_back(p_points[at + 1]);
		b.pts.push_back(p_points[at + 2]);
		b.pts.push_back(p_points[at + 3]);
		b.uvs.push_back(Vector2(p_uv_min.x, p_uv_min.y));
		b.uvs.push_back(Vector2(p_uv_max.x, p_uv_min.y));
		b.uvs.push_back(Vector2(p_uv_max.x, p_uv_max.y));
		b.uvs.push_back(Vector2(p_uv_min.x, p_uv_max.y));
		for (int c = 0; c < 4; ++c) {
			b.cols.push_back(at + c < p_colors.size() ? p_colors[at + c] : Color(1, 1, 1, 1));
		}
		b.idx.push_back(base + at);
		b.idx.push_back(base + at + 1);
		b.idx.push_back(base + at + 2);
		b.idx.push_back(base + at);
		b.idx.push_back(base + at + 2);
		b.idx.push_back(base + at + 3);
	}
}

void TamakiDrawBatch::quads_spans(const PackedVector2Array &p_points,
		const PackedInt32Array &p_counts, const PackedColorArray &p_colors,
		const Vector2 &p_uv_min, const Vector2 &p_uv_max) {
	DrawBatch &b = batch_state(state)->batch;
	int at = 0;
	const int total = p_points.size() / 4;
	for (int g = 0; g < p_counts.size(); ++g) {
		const Color color = p_colors.is_empty() ? Color(1, 1, 1, 1)
				: p_colors[MIN(g, p_colors.size() - 1)];
		const int quads = MIN(p_counts[g], total - at);
		for (int k = 0; k < quads; ++k) {
			const int base = at * 4;
			b.pts.push_back(p_points[base]);
			b.pts.push_back(p_points[base + 1]);
			b.pts.push_back(p_points[base + 2]);
			b.pts.push_back(p_points[base + 3]);
			b.uvs.push_back(Vector2(p_uv_min.x, p_uv_min.y));
			b.uvs.push_back(Vector2(p_uv_max.x, p_uv_min.y));
			b.uvs.push_back(Vector2(p_uv_max.x, p_uv_max.y));
			b.uvs.push_back(Vector2(p_uv_min.x, p_uv_max.y));
			for (int c = 0; c < 4; ++c) {
				b.cols.push_back(color);
			}
			const int vbase = (int)b.pts.size() - 4;
			b.idx.push_back(vbase);
			b.idx.push_back(vbase + 1);
			b.idx.push_back(vbase + 2);
			b.idx.push_back(vbase);
			b.idx.push_back(vbase + 2);
			b.idx.push_back(vbase + 3);
			++at;
		}
	}
}

void TamakiDrawBatch::quad(const PackedVector2Array &p_points, const PackedVector2Array &p_uvs,
		const Color &p_color) {
	if (p_points.size() != 4 || p_uvs.size() != 4) {
		return;
	}
	DrawBatch &b = batch_state(state)->batch;
	const int base = (int)b.pts.size();
	for (int k = 0; k < 4; ++k) {
		b.pts.push_back(p_points[k]);
		b.cols.push_back(p_color);
		b.uvs.push_back(p_uvs[k]);
	}
	b.idx.push_back(base);
	b.idx.push_back(base + 1);
	b.idx.push_back(base + 2);
	b.idx.push_back(base);
	b.idx.push_back(base + 2);
	b.idx.push_back(base + 3);
}

// 旋转/缩放的贴图块：Transform2D(angle, center) 作用在 size×size 的方块上。
// 引擎走 canvas_item 的 draw_set_transform，等效于同一个仿射变换，所以像素不变。
void TamakiDrawBatch::quad_transformed(const Vector2 &p_center, const Vector2 &p_size,
		double p_angle, const Rect2 &p_uv, const Color &p_color) {
	const real_t c = (real_t)Math::cos(p_angle);
	const real_t s = (real_t)Math::sin(p_angle);
	const Vector2 half = p_size * 0.5f;
	const Vector2 local[4] = { Vector2(-half.x, -half.y), Vector2(half.x, -half.y),
		Vector2(half.x, half.y), Vector2(-half.x, half.y) };
	const Vector2 uv_end = p_uv.position + p_uv.size;
	const Vector2 uv[4] = { p_uv.position, Vector2(uv_end.x, p_uv.position.y), uv_end,
		Vector2(p_uv.position.x, uv_end.y) };
	DrawBatch &b = batch_state(state)->batch;
	const int base = (int)b.pts.size();
	for (int k = 0; k < 4; ++k) {
		const Vector2 scaled = Vector2(local[k].x * c - local[k].y * s,
				local[k].x * s + local[k].y * c);
		b.pts.push_back(p_center + scaled);
		b.cols.push_back(p_color);
		b.uvs.push_back(uv[k]);
	}
	b.idx.push_back(base);
	b.idx.push_back(base + 1);
	b.idx.push_back(base + 2);
	b.idx.push_back(base);
	b.idx.push_back(base + 2);
	b.idx.push_back(base + 3);
}

void TamakiDrawBatch::polygon(const PackedVector2Array &p_points, const Color &p_color) {
	if (p_points.size() < 3) {
		return;
	}
	const PackedInt32Array triangles = Geometry2D::get_singleton()->triangulate_polygon(p_points);
	if (triangles.is_empty()) {
		return;
	}
	DrawBatch &b = batch_state(state)->batch;
	const int base = (int)b.pts.size();
	for (int k = 0; k < p_points.size(); ++k) {
		b.pts.push_back(p_points[k]);
		b.cols.push_back(p_color);
		b.uvs.push_back(Vector2(b.uv_u, b.uv_v));
	}
	for (int k = 0; k < triangles.size(); ++k) {
		b.idx.push_back(base + triangles[k]);
	}
}

void TamakiDrawBatch::circles(const PackedVector2Array &p_centers,
		const PackedFloat64Array &p_radii, const PackedColorArray &p_colors) {
	DrawBatch &b = batch_state(state)->batch;
	const int count = MIN(p_centers.size(), MIN(p_radii.size(), p_colors.size()));
	for (int c = 0; c < count; ++c) {
		batch_add_circle(b, p_centers[c], p_radii[c], p_colors[c]);
	}
}

void TamakiDrawBatch::arc(const Vector2 &p_center, double p_radius, double p_start, double p_end,
		int p_count, double p_width, const Color &p_color, bool p_antialiased) {
	batch_add_arc(batch_state(state)->batch, p_center, p_radius, p_start, p_end, p_count, p_width,
			p_color, p_antialiased);
}

// 一小组箭头/履带四边形：方向与尺寸在原生层展开成 4 个角点，uv 铺满给定图块。
void TamakiDrawBatch::chevrons(const PackedVector2Array &p_points,
		const PackedVector2Array &p_directions, const PackedFloat64Array &p_sizes,
		const PackedColorArray &p_colors, const Vector2 &p_uv_min, const Vector2 &p_uv_max) {
	const int count = MIN(p_points.size(), p_directions.size());
	DrawBatch &b = batch_state(state)->batch;
	for (int k = 0; k < count; ++k) {
		const Vector2 dir = p_directions[k].normalized();
		if (dir.length_squared() < 0.1) {
			continue;
		}
		const real_t half = (real_t)(k < p_sizes.size() ? MAX(1.0, p_sizes[k]) : 1.0);
		const Vector2 along = dir * half;
		const Vector2 across = Vector2(-dir.y, dir.x) * half;
		const Vector2 point = p_points[k];
		const Color color = k < p_colors.size() ? p_colors[k] : Color(1, 1, 1, 1);
		const int base = (int)b.pts.size();
		b.pts.push_back(point - along - across);
		b.pts.push_back(point + along - across);
		b.pts.push_back(point + along + across);
		b.pts.push_back(point - along + across);
		b.uvs.push_back(Vector2(p_uv_min.x, p_uv_min.y));
		b.uvs.push_back(Vector2(p_uv_max.x, p_uv_min.y));
		b.uvs.push_back(Vector2(p_uv_max.x, p_uv_max.y));
		b.uvs.push_back(Vector2(p_uv_min.x, p_uv_max.y));
		for (int c = 0; c < 4; ++c) {
			b.cols.push_back(color);
		}
		b.idx.push_back(base);
		b.idx.push_back(base + 1);
		b.idx.push_back(base + 2);
		b.idx.push_back(base);
		b.idx.push_back(base + 2);
		b.idx.push_back(base + 3);
	}
}

Dictionary TamakiDrawBatch::to_arrays() const {
	return batch_state(state)->batch.to_dict();
}

void TamakiDrawBatch::submit(const RID &p_canvas, const RID &p_texture) {
	BatchState *s = batch_state(state);
	const int count = (int)s->batch.pts.size();
	if (count == 0 || s->batch.idx.empty() || !p_canvas.is_valid()) {
		s->batch.clear_all();
		return;
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	if (rs == nullptr) {
		s->batch.clear_all();
		return;
	}
	PackedVector2Array points;
	PackedColorArray colors;
	PackedVector2Array uvs;
	PackedInt32Array indices;
	points.resize(count);
	colors.resize(count);
	uvs.resize(count);
	indices.resize((int)s->batch.idx.size());
	memcpy(points.ptrw(), s->batch.pts.data(), count * sizeof(Vector2));
	memcpy(colors.ptrw(), s->batch.cols.data(), count * sizeof(Color));
	memcpy(uvs.ptrw(), s->batch.uvs.data(), count * sizeof(Vector2));
	memcpy(indices.ptrw(), s->batch.idx.data(), s->batch.idx.size() * sizeof(int32_t));
	rs->canvas_item_add_triangle_array(p_canvas, indices, points, colors, uvs, PackedInt32Array(),
			PackedFloat32Array(), p_texture);
	s->batch.clear_all();
}

void TamakiDrawBatch::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_white_uv", "u", "v"), &TamakiDrawBatch::set_white_uv);
	ClassDB::bind_method(D_METHOD("clear"), &TamakiDrawBatch::clear);
	ClassDB::bind_method(D_METHOD("size"), &TamakiDrawBatch::size);
	ClassDB::bind_method(D_METHOD("polyline", "points", "color", "width", "antialiased"),
			&TamakiDrawBatch::polyline);
	ClassDB::bind_method(D_METHOD("polyline_colors", "points", "colors", "width", "antialiased"),
			&TamakiDrawBatch::polyline_colors);
	ClassDB::bind_method(D_METHOD("polyline_stack", "points", "widths", "colors"),
			&TamakiDrawBatch::polyline_stack);
	ClassDB::bind_method(D_METHOD("band", "points", "half", "u", "vm", "vp", "color"),
			&TamakiDrawBatch::band);
	ClassDB::bind_method(D_METHOD("pairs", "inner", "outer", "u", "vm", "vp", "color"),
			&TamakiDrawBatch::pairs);
	ClassDB::bind_method(D_METHOD("strip", "points", "uvs", "indices", "u", "vm", "vp", "color"),
			&TamakiDrawBatch::strip);
	ClassDB::bind_method(D_METHOD("band_runs", "points", "offsets", "halves", "colors", "us",
			"vms", "vps"), &TamakiDrawBatch::band_runs);
	ClassDB::bind_method(D_METHOD("band_merged_runs", "points", "offsets", "core_halves",
			"edge_halves", "core_colors", "edge_colors", "glow_widths", "glow_colors",
			"core_u", "core_v", "edge_u", "edge_vm", "edge_vp"),
			&TamakiDrawBatch::band_merged_runs);
	ClassDB::bind_method(D_METHOD("pairs_runs", "inner", "inner_offsets", "outer",
			"outer_offsets", "colors", "u", "vm", "vp"), &TamakiDrawBatch::pairs_runs);
	ClassDB::bind_method(D_METHOD("polylines_runs", "points", "offsets", "widths", "colors",
			"antialiased"), &TamakiDrawBatch::polylines_runs);
	ClassDB::bind_method(D_METHOD("lines", "points", "widths", "colors"),
			&TamakiDrawBatch::lines);
	ClassDB::bind_method(D_METHOD("arcs", "centers", "radii", "starts", "ends", "counts",
			"widths", "colors", "antialiased"), &TamakiDrawBatch::arcs);
	ClassDB::bind_method(D_METHOD("quads", "points", "colors", "uv_min", "uv_max"),
			&TamakiDrawBatch::quads);
	ClassDB::bind_method(D_METHOD("quads_spans", "points", "counts", "colors", "uv_min", "uv_max"),
			&TamakiDrawBatch::quads_spans);
	ClassDB::bind_method(D_METHOD("star", "point", "radius", "color", "alpha"),
			&TamakiDrawBatch::star);
	ClassDB::bind_method(D_METHOD("hold_body_layer", "inner", "inner_offsets", "outer",
			"outer_offsets", "body_colors", "outer_white", "outer_tint", "inner_tint",
			"inner_white", "edge_colors", "has_tail", "has_edge", "u", "v0", "v1"),
			&TamakiDrawBatch::hold_body_layer);
	ClassDB::bind_method(D_METHOD("hold_cap_layer", "a", "b", "fades", "tints", "highlight",
			"band_w", "outer_w", "ns", "atlas"), &TamakiDrawBatch::hold_cap_layer);
	ClassDB::bind_method(D_METHOD("note_layer", "ring", "gaps", "starts", "spans", "steps",
			"scales", "kinds", "tints", "alphas", "link_a", "link_b", "partner_alphas",
			"core_half", "edge_half", "band_width", "glow", "glow_mul", "white_u", "white_v",
			"edge_u", "edge_v0", "edge_v1", "link_width", "cap_scale", "glyphs",
			"ring_transform", "camera_transform", "projection", "viewport_size"),
			&TamakiDrawBatch::note_layer);
	ClassDB::bind_method(D_METHOD("pops_layer", "points", "offsets", "centers", "ages", "secs",
			"widths", "caps", "colors", "scale_max", "flash_sec"),
			&TamakiDrawBatch::pops_layer);
	ClassDB::bind_method(D_METHOD("quad", "points", "uvs", "color"), &TamakiDrawBatch::quad);
	ClassDB::bind_method(D_METHOD("quad_transformed", "center", "size", "angle", "uv", "color"),
			&TamakiDrawBatch::quad_transformed);
	ClassDB::bind_method(D_METHOD("polygon", "points", "color"), &TamakiDrawBatch::polygon);
	ClassDB::bind_method(D_METHOD("circles", "centers", "radii", "colors"),
			&TamakiDrawBatch::circles);
	ClassDB::bind_method(D_METHOD("arc", "center", "radius", "start", "end", "count", "width",
			"color", "antialiased"), &TamakiDrawBatch::arc);
	ClassDB::bind_method(D_METHOD("chevrons", "points", "directions", "sizes", "colors", "uv_min",
			"uv_max"), &TamakiDrawBatch::chevrons);
	ClassDB::bind_method(D_METHOD("to_arrays"), &TamakiDrawBatch::to_arrays);
	ClassDB::bind_method(D_METHOD("submit", "canvas", "texture"), &TamakiDrawBatch::submit);
}


void TamakiDraw::_bind_methods() {
	ClassDB::bind_method(D_METHOD("available"), &TamakiDraw::available);
	ClassDB::bind_method(D_METHOD("ribbon", "ring", "normals", "gaps", "width", "z", "with_uvs"), &TamakiDraw::ribbon,
			DEFVAL(true));
	ClassDB::bind_method(D_METHOD("strip", "points", "half", "closed"), &TamakiDraw::strip);
	ClassDB::bind_method(D_METHOD("chevrons", "points", "spacing", "min_gap", "offset", "full_total"),
			&TamakiDraw::chevrons);
	ClassDB::bind_method(D_METHOD("project_ring", "ring", "gaps", "angles", "scales", "ring_transform",
			"camera_transform", "projection", "viewport_size"), &TamakiDraw::project_ring);
	ClassDB::bind_method(D_METHOD("project_points", "points", "ring_transform",
			"camera_transform", "projection", "viewport_size"), &TamakiDraw::project_points);
	ClassDB::bind_method(D_METHOD("bar_instances", "boundary", "gaps", "progresses", "colors",
			"capacity", "ring_transform", "camera_transform", "projection", "viewport_size"),
			&TamakiDraw::bar_instances);
	ClassDB::bind_method(D_METHOD("fill_caps", "shell", "core", "pos", "rad", "col", "alpha"),
			&TamakiDraw::fill_caps);
	ClassDB::bind_method(D_METHOD("local_points", "ring", "gaps", "locals", "ring_transform",
			"camera_transform", "projection", "viewport_size"), &TamakiDraw::local_points);
	ClassDB::bind_method(D_METHOD("arc_runs", "ring", "gaps", "start_deg", "span_deg", "steps",
			"scale", "pull", "split", "ring_transform", "camera_transform", "projection",
			"viewport_size"), &TamakiDraw::arc_runs);
	ClassDB::bind_method(D_METHOD("arc_runs_layer", "ring", "gaps", "starts", "spans", "steps",
			"scales", "pulls", "split", "ring_transform", "camera_transform", "projection",
			"viewport_size"), &TamakiDraw::arc_runs_layer);
	ClassDB::bind_method(D_METHOD("circle_points", "radius", "start_rad", "span_rad", "steps",
			"ring_transform", "camera_transform", "projection", "viewport_size"),
			&TamakiDraw::circle_points);
	ClassDB::bind_method(D_METHOD("arc_grid", "ring", "gaps", "bases", "half_span", "steps",
			"scales", "ring_transform", "camera_transform", "projection", "viewport_size"),
			&TamakiDraw::arc_grid);
	ClassDB::bind_method(D_METHOD("glow_lines", "projected", "steps", "light_alpha", "light_colors",
			"band_lighten", "band_alpha"), &TamakiDraw::glow_lines);
	ClassDB::bind_method(D_METHOD("wedges", "ring", "gaps", "base_deg", "span_deg", "samples",
			"scale", "inner", "color", "alpha", "ring_transform", "camera_transform", "projection",
			"viewport_size"), &TamakiDraw::wedges);
	ClassDB::bind_method(D_METHOD("affine_arc", "center", "x_axis", "y_axis", "radius",
			"start_rad", "span_rad", "steps"), &TamakiDraw::affine_arc);
	ClassDB::bind_method(D_METHOD("pairs", "inner", "outer"), &TamakiDraw::pairs);
	ClassDB::bind_method(D_METHOD("spiky", "center", "spin", "outer", "inner", "count"),
			&TamakiDraw::spiky);
	ClassDB::bind_method(D_METHOD("chevron", "tip", "direction", "depth"), &TamakiDraw::chevron);
	ClassDB::bind_method(D_METHOD("chevron_quads", "points", "directions", "size"),
			&TamakiDraw::chevron_quads);
	ClassDB::bind_method(D_METHOD("path_metrics", "points", "erased"), &TamakiDraw::path_metrics);
	ClassDB::bind_method(D_METHOD("scale_points", "points", "center", "factor"),
			&TamakiDraw::scale_points);
	ClassDB::bind_method(D_METHOD("rects", "rects", "colors"), &TamakiDraw::rects);
	ClassDB::bind_method(D_METHOD("circles", "centers", "radii", "colors"), &TamakiDraw::circles);
	ClassDB::bind_method(D_METHOD("aa_batch", "points", "offsets", "widths", "colors"),
			&TamakiDraw::aa_batch);
	ClassDB::bind_method(D_METHOD("aa_stack", "points", "widths", "colors"), &TamakiDraw::aa_stack);
	ClassDB::bind_method(D_METHOD("glow_lines_aa", "projected", "steps", "light_alpha",
			"light_colors", "band_lighten", "band_alpha", "band_widths"), &TamakiDraw::glow_lines_aa);
	ClassDB::bind_method(D_METHOD("band_merge", "points", "core_half", "edge_half", "core_color",
			"edge_color", "core_u", "edge_u", "glow_width", "glow_color"),
			&TamakiDraw::band_merge);
	ClassDB::bind_method(D_METHOD("draw_batch", "ops", "uv_u", "uv_v"), &TamakiDraw::draw_batch,
			DEFVAL(0.5), DEFVAL(0.5));
	ClassDB::bind_method(D_METHOD("sparks", "ring", "gaps", "angles", "radii", "sizes", "ages", "lives",
			"colors", "octagon", "ring_transform", "camera_transform", "projection", "viewport_size"),
			&TamakiDraw::sparks);
}
