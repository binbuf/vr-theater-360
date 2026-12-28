#if defined(__linux__) && !defined(__ANDROID__)

#include "desktop_locations.h"

#include <godot_cpp/classes/xml_parser.hpp>

#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <mntent.h>
#include <string>
#include <string_view>
#include <unistd.h>

namespace vrplayer {
namespace {
using godot::String;
namespace fs = std::filesystem;

fs::path user_dir(const char* variable, const fs::path& fallback) {
    const char* value = std::getenv(variable);
    return value && value[0] == '/' ? fs::path(value) : fallback;
}

void bookmark(DesktopLocations& out, String url, const String& label) {
    // Local file URIs include paths on mounted shares. Do not try to mount
    // remote URIs or pass an authority, username or password to a decoder.
    if (url.begins_with("file://localhost/")) {
        url = url.trim_prefix("file://localhost");
    } else if (url.begins_with("file:///")) {
        url = url.trim_prefix("file://");
    } else {
        return;
    }
    if (url.contains("%00") || url.begins_with("//")) {
        return;
    }
    const String path = url.replace("+", "%2B").uri_decode();
    std::error_code ec;
    if (fs::is_directory(path.utf8().get_data(), ec)) {
        out.add("Shortcuts", label, path);
    }
}

void gtk_bookmarks(DesktopLocations& out, const fs::path& file) {
    std::ifstream input(file);
    for (std::string line; std::getline(input, line);) {
        const auto split = line.find(' ');
        const String label = split == std::string::npos ? String() : String::utf8(line.c_str() + split + 1);
        bookmark(out, String::utf8(line.substr(0, split).c_str()).strip_edges(), label.strip_edges());
    }
}

void kde_places(DesktopLocations& out, const fs::path& file) {
    godot::Ref<godot::XMLParser> xml;
    xml.instantiate();
    if (xml->open(String::utf8(file.c_str())) != godot::OK) {
        return;
    }
    String url, title, field;
    bool hidden = false;
    while (xml->read() == godot::OK) {
        switch (xml->get_node_type()) {
            case godot::XMLParser::NODE_ELEMENT:
                field = xml->get_node_name();
                if (field == "bookmark") {
                    url = xml->get_named_attribute_value_safe("href");
                    title = String();
                    hidden = false;
                    if (xml->is_empty()) {
                        bookmark(out, url, title);
                    }
                }
                break;
            case godot::XMLParser::NODE_TEXT:
                if (field == "title") {
                    title = xml->get_node_data();
                } else if (field == "IsHidden") {
                    hidden = xml->get_node_data().strip_edges() == "true";
                }
                break;
            case godot::XMLParser::NODE_ELEMENT_END:
                if (xml->get_node_name() == "bookmark" && !hidden) {
                    bookmark(out, url, title);
                }
                field = String();
                break;
            default:
                break;
        }
    }
}

void mounts(DesktopLocations& out, const fs::path& gvfs) {
    // getmntent_r decodes escaped spaces, tabs and backslashes in mount paths.
    if (FILE* table = setmntent("/proc/self/mounts", "r")) {
        mntent entry{};
        char buffer[16384];
        while (getmntent_r(table, &entry, buffer, sizeof(buffer))) {
            const std::string_view type(entry.mnt_type);
            const std::string_view path(entry.mnt_dir);
            const bool network = type == "cifs" || type == "smb3" || type == "smbfs" ||
                type == "nfs" || type == "nfs4" || type == "fuse.sshfs" || type == "sshfs" ||
                type == "davfs" || type == "fuse.davfs" || type == "fuse.rclone" || type == "9p";
            if (network || path.starts_with("/media/") || path.starts_with("/run/media/") ||
                path.starts_with("/mnt/")) {
                out.add(network ? "Network" : "Drives", {}, String::utf8(entry.mnt_dir));
            }
        }
        endmntent(table);
    }
    // GNOME exposes individual shares as children of one FUSE mount.
    std::error_code ec;
    for (fs::directory_iterator it(gvfs, ec), end; !ec && it != end; it.increment(ec)) {
        if (it->is_directory(ec)) {
            out.add("Network", {}, String::utf8(it->path().c_str()));
        }
    }
}
}  // namespace

void DesktopLocations::collect() {
    const auto home = user_dir("HOME", {});
    if (!home.empty()) {
        const auto config = user_dir("XDG_CONFIG_HOME", home / ".config");
        gtk_bookmarks(*this, config / "gtk-4.0/bookmarks");
        gtk_bookmarks(*this, config / "gtk-3.0/bookmarks");
        gtk_bookmarks(*this, home / ".gtk-bookmarks");
        kde_places(*this, user_dir("XDG_DATA_HOME", home / ".local/share") / "user-places.xbel");
    }
    mounts(*this, user_dir("XDG_RUNTIME_DIR", "/run/user/" + std::to_string(getuid())) / "gvfs");
}
}  // namespace vrplayer
#endif
