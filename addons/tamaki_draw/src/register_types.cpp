#include "storyboard_sampler.h"
#include "tamaki_draw.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

using namespace godot;

namespace {

void initialize_tamaki_draw(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	ClassDB::register_class<TamakiDraw>();
	ClassDB::register_class<TamakiStoryboardSampler>();
	ClassDB::register_class<TamakiDrawBatch>();
	TamakiDraw::get_singleton();
}

void uninitialize_tamaki_draw(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	if (TamakiDraw::get_singleton() != nullptr) {
		memdelete(TamakiDraw::get_singleton());
	}
}

} // namespace

extern "C" {
GDExtensionBool GDE_EXPORT tamaki_draw_library_init(
		GDExtensionInterfaceGetProcAddress p_get_proc_address,
		GDExtensionClassLibraryPtr p_library,
		GDExtensionInitialization *r_initialization) {
	GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
	init_obj.register_initializer(initialize_tamaki_draw);
	init_obj.register_terminator(uninitialize_tamaki_draw);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
