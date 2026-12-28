#pragma once

#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/variant.hpp>

namespace vrplayer {

// One worker-local snapshot. Never keep OS handles or shell objects in the UI.
struct DesktopLocations {
    godot::Array entries;

    void add(const godot::String& group, const godot::String& label, const godot::String& path) {
        godot::Dictionary entry;
        entry["group"] = group;
        entry["label"] = label;
        entry["path"] = path;
        entries.push_back(entry);
    }

#if defined(_WIN32) || defined(__APPLE__) || (defined(__linux__) && !defined(__ANDROID__))
    void collect();
#else
    void collect() {}
#endif
};

}  // namespace vrplayer
