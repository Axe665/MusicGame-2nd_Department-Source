#ifndef TAMAKI_DRAW_H
#define TAMAKI_DRAW_H

#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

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

	TamakiDraw();
	~TamakiDraw();
};

} // namespace godot

#endif // TAMAKI_DRAW_H
