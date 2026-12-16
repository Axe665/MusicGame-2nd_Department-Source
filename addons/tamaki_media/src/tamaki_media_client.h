#ifndef TAMAKI_MEDIA_CLIENT_H
#define TAMAKI_MEDIA_CLIENT_H

#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include <cstdint>
#include <memory>

namespace godot {

class TamakiMedia : public RefCounted {
	GDCLASS(TamakiMedia, RefCounted)

	struct Impl;
	std::unique_ptr<Impl> impl;

protected:
	static void _bind_methods();

public:
	TamakiMedia();
	~TamakiMedia();

	bool open(const String &path, bool force_software = false);
	void stop();
	void play();
	void pause();
	void seek_ms(int64_t ms);
	void set_rate(double rate);
	void set_loop(bool loop);

	Ref<Image> poll_frame();

	bool is_alive();
	bool is_ready() const;
	bool is_hw() const;
	bool has_error() const;
	bool is_eof() const;
	bool is_paused() const;
	String get_error() const;
	String get_helper_path() const;

	int get_width() const;
	int get_height() const;
	int64_t get_seq() const;
	int64_t get_generation() const;
	int64_t get_pts_ms() const;
	int64_t get_position_ms() const;
	int64_t get_duration_ms() const;
};

} // namespace godot

#endif
