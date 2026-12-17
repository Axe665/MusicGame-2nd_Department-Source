#include "tamaki_media_client.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

#ifndef _WIN32
#include <csignal>
#endif

using namespace godot;

namespace {

void initialize_tamaki_media(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
#ifndef _WIN32
	// Writing to a helper whose stdin pipe closed must not kill the editor.
	std::signal(SIGPIPE, SIG_IGN);
#endif
	ClassDB::register_class<TamakiMedia>();
}

void uninitialize_tamaki_media(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
}

} // namespace

extern "C" {
GDExtensionBool GDE_EXPORT tamaki_media_library_init(
		GDExtensionInterfaceGetProcAddress p_get_proc_address,
		GDExtensionClassLibraryPtr p_library,
		GDExtensionInitialization *r_initialization) {
	GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
	init_obj.register_initializer(initialize_tamaki_media);
	init_obj.register_terminator(uninitialize_tamaki_media);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
