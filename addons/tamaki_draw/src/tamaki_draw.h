#ifndef TAMAKI_DRAW_H
#define TAMAKI_DRAW_H

#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector4_array.hpp>
#include <godot_cpp/variant/projection.hpp>
#include <godot_cpp/variant/transform3d.hpp>

namespace godot {

class TamakiDraw : public Object {
	GDCLASS(TamakiDraw, Object)

	static TamakiDraw *singleton;

protected:
	static void _bind_methods();

public:
	static TamakiDraw *get_singleton();

	bool available() const;

	Array ribbon(const PackedVector2Array &p_ring, const PackedVector2Array &p_normals,
			const PackedByteArray &p_gaps, double p_width, double p_z, bool p_with_uvs) const;

	Dictionary strip(const PackedVector2Array &p_points, double p_half, bool p_closed) const;

	Dictionary chevrons(const PackedVector2Array &p_points, double p_spacing, double p_min_gap,
			double p_offset, double p_full_total) const;

	PackedVector2Array project_ring(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
			const PackedFloat64Array &p_angles, const PackedFloat64Array &p_scales,
			const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
			const Projection &p_projection, const Vector2 &p_viewport_size) const;

	PackedVector2Array project_points(const PackedVector2Array &p_points,
			const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
			const Projection &p_projection, const Vector2 &p_viewport_size) const;

	PackedVector2Array local_points(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
			const PackedVector2Array &p_locals, const Transform3D &p_ring_transform,
			const Transform3D &p_camera_transform, const Projection &p_projection,
			const Vector2 &p_viewport_size) const;

	Array arc_runs(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
			double p_start_deg, double p_span_deg, int p_steps, double p_scale, double p_pull,
			bool p_split, const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
			const Projection &p_projection, const Vector2 &p_viewport_size) const;

	PackedVector2Array circle_points(double p_radius, double p_start_rad, double p_span_rad,
			int p_steps, const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
			const Projection &p_projection, const Vector2 &p_viewport_size) const;

	PackedVector2Array arc_grid(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
			const PackedFloat64Array &p_bases, double p_half_span, int p_steps,
			const PackedFloat64Array &p_scales, const Transform3D &p_ring_transform,
			const Transform3D &p_camera_transform, const Projection &p_projection,
			const Vector2 &p_viewport_size) const;

	Array glow_lines(const PackedVector2Array &p_projected, int p_steps,
			const PackedFloat64Array &p_light_alpha, const PackedColorArray &p_light_colors,
			const PackedFloat64Array &p_band_lighten, const PackedFloat64Array &p_band_alpha) const;

	Array wedges(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
			double p_base_deg, double p_span_deg, int p_samples, double p_scale, double p_inner,
			const Color &p_color, double p_alpha, const Transform3D &p_ring_transform,
			const Transform3D &p_camera_transform, const Projection &p_projection,
			const Vector2 &p_viewport_size) const;

	PackedVector2Array affine_arc(const Vector2 &p_center, const Vector2 &p_x_axis,
			const Vector2 &p_y_axis, double p_radius, double p_start_rad, double p_span_rad,
			int p_steps) const;

	Dictionary pairs(const PackedVector2Array &p_inner, const PackedVector2Array &p_outer) const;

	PackedVector2Array spiky(const Vector2 &p_center, double p_spin, double p_outer, double p_inner,
			int p_count) const;

	PackedVector2Array chevron(const Vector2 &p_tip, const Vector2 &p_direction, double p_depth) const;

	PackedVector2Array chevron_quads(const PackedVector2Array &p_points,
			const PackedVector2Array &p_directions, double p_size) const;

	Dictionary path_metrics(const PackedVector2Array &p_points, const Array &p_erased) const;

	PackedVector2Array scale_points(const PackedVector2Array &p_points, const Vector2 &p_center,
			double p_factor) const;

	Dictionary rects(const PackedVector4Array &p_rects, const PackedColorArray &p_colors) const;

	Dictionary circles(const PackedVector2Array &p_centers, const PackedFloat64Array &p_radii,
			const PackedColorArray &p_colors) const;

	Dictionary aa_batch(const PackedVector2Array &p_points, const PackedInt32Array &p_offsets,
			const PackedFloat64Array &p_widths, const PackedColorArray &p_colors) const;

	Dictionary aa_stack(const PackedVector2Array &p_points, const PackedFloat64Array &p_widths,
			const PackedColorArray &p_colors) const;

	Dictionary glow_lines_aa(const PackedVector2Array &p_projected, int p_steps,
			const PackedFloat64Array &p_light_alpha, const PackedColorArray &p_light_colors,
			const PackedFloat64Array &p_band_lighten, const PackedFloat64Array &p_band_alpha,
			const PackedFloat64Array &p_band_widths) const;

	Dictionary band_merge(const PackedVector2Array &p_points, double p_core_half,
			double p_edge_half, const Color &p_core_color, const Color &p_edge_color,
			double p_core_u, double p_edge_u, double p_glow_width,
			const Color &p_glow_color) const;

	Dictionary draw_batch(const Array &p_ops, double p_uv_u, double p_uv_v) const;

	Dictionary sparks(const PackedVector2Array &p_ring, const PackedByteArray &p_gaps,
			const PackedFloat64Array &p_angles, const PackedFloat64Array &p_radii,
			const PackedFloat64Array &p_sizes, const PackedFloat64Array &p_ages,
			const PackedFloat64Array &p_lives, const PackedColorArray &p_colors,
			const PackedVector2Array &p_octagon,
			const Transform3D &p_ring_transform, const Transform3D &p_camera_transform,
			const Projection &p_projection, const Vector2 &p_viewport_size) const;

	TamakiDraw();
	~TamakiDraw();
};

} // namespace godot

#endif // TAMAKI_DRAW_H
