#include "register_types.h"

#include "vr_player_core.h"

#include <gdextension_interface.h>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

using namespace godot;

void initialize_vrplayer_core_module(ModuleInitializationLevel p_level) {
    if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
        return;
    }
    GDREGISTER_CLASS(VRPlayerCore);
    GDREGISTER_CLASS(VRHomeCore);
    GDREGISTER_CLASS(VRMediaCore);
}

void uninitialize_vrplayer_core_module(ModuleInitializationLevel p_level) {
    if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
        return;
    }
}

extern "C" {
GDExtensionBool GDE_EXPORT vrplayer_core_library_init(GDExtensionInterfaceGetProcAddress p_get_proc_address,
                                                      GDExtensionClassLibraryPtr p_library,
                                                      GDExtensionInitialization* r_initialization) {
    GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
    init_obj.register_initializer(initialize_vrplayer_core_module);
    init_obj.register_terminator(uninitialize_vrplayer_core_module);
    init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return init_obj.init();
}
}
