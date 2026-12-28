#include "settings.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <sstream>

namespace vrplayer {
namespace {
std::string escape_json(const std::string& value) {
    std::string out;
    out.reserve(value.size() + 8);
    for (const char ch : value) {
        switch (ch) {
            case '"':
                out += "\\\"";
                break;
            case '\\':
                out += "\\\\";
                break;
            case '\n':
                out += "\\n";
                break;
            case '\r':
                out += "\\r";
                break;
            case '\t':
                out += "\\t";
                break;
            default:
                if (static_cast<unsigned char>(ch) < 0x20) {
                    out += ' ';
                } else {
                    out += ch;
                }
                break;
        }
    }
    return out;
}

void skip_ws(const std::string& text, std::size_t& pos) {
    while (pos < text.size() && std::isspace(static_cast<unsigned char>(text[pos]))) {
        ++pos;
    }
}

bool parse_string(const std::string& text, std::size_t& pos, std::string& out) {
    skip_ws(text, pos);
    if (pos >= text.size() || text[pos] != '"') {
        return false;
    }
    ++pos;
    out.clear();
    while (pos < text.size()) {
        const char ch = text[pos++];
        if (ch == '"') {
            return true;
        }
        if (ch == '\\') {
            if (pos >= text.size()) {
                return false;
            }
            const char esc = text[pos++];
            switch (esc) {
                case '"':
                    out += '"';
                    break;
                case '\\':
                    out += '\\';
                    break;
                case 'n':
                    out += '\n';
                    break;
                case 'r':
                    out += '\r';
                    break;
                case 't':
                    out += '\t';
                    break;
                default:
                    out += esc;
                    break;
            }
        } else {
            out += ch;
        }
    }
    return false;
}

bool parse_number(const std::string& text, std::size_t& pos, double& out) {
    skip_ws(text, pos);
    const char* start = text.c_str() + pos;
    char* end = nullptr;
    const double value = std::strtod(start, &end);
    if (end == start) {
        return false;
    }
    pos += static_cast<std::size_t>(end - start);
    out = value;
    return std::isfinite(out);
}

bool parse_bool(const std::string& text, std::size_t& pos, bool& out) {
    skip_ws(text, pos);
    if (text.compare(pos, 4, "true") == 0) {
        pos += 4;
        out = true;
        return true;
    }
    if (text.compare(pos, 5, "false") == 0) {
        pos += 5;
        out = false;
        return true;
    }
    return false;
}

void skip_value(const std::string& text, std::size_t& pos) {
    skip_ws(text, pos);
    if (pos >= text.size()) {
        return;
    }
    const char ch = text[pos];
    if (ch == '"') {
        std::string ignored;
        parse_string(text, pos, ignored);
        return;
    }
    if (ch == '[' || ch == '{') {
        const char open = ch;
        const char close = ch == '[' ? ']' : '}';
        int depth = 0;
        while (pos < text.size()) {
            const char c = text[pos++];
            if (c == '"') {
                --pos;
                std::string ignored;
                parse_string(text, pos, ignored);
                continue;
            }
            if (c == open) {
                ++depth;
            } else if (c == close) {
                --depth;
                if (depth <= 0) {
                    return;
                }
            }
        }
        return;
    }
    while (pos < text.size() && text[pos] != ',' && text[pos] != '}' && text[pos] != ']') {
        ++pos;
    }
}
}  // namespace

std::string serialize_settings(const PlayerSettings& settings) {
    std::ostringstream out;
    out << "{\n";
    out << "  \"version\": " << settings.version << ",\n";
    out << "  \"volume_percent\": " << settings.volume_percent << ",\n";
    out << "  \"muted\": " << (settings.muted ? "true" : "false") << ",\n";
    out << "  \"loop\": " << (settings.loop ? "true" : "false") << ",\n";
    out << "  \"auto_pause_on_presence_loss\": "
        << (settings.auto_pause_on_presence_loss ? "true" : "false") << ",\n";
    out << "  \"last_folder\": \"" << escape_json(settings.last_folder) << "\",\n";
    const auto write_paths = [&out](const char* key, const std::vector<std::string>& paths) {
        out << "  \"" << key << "\": [";
        for (std::size_t i = 0; i < paths.size(); ++i) {
            if (i != 0) {
                out << ", ";
            }
            out << "\"" << escape_json(paths[i]) << "\"";
        }
        out << "]";
    };
    write_paths("recents", settings.recents);
    out << ",\n";
    write_paths("favorite_folders", settings.favorite_folders);
    out << ",\n";
    write_paths("favorite_media", settings.favorite_media);
    out << "\n}\n";
    return out.str();
}

PlayerSettings parse_settings(const std::string& text, bool* ok) {
    PlayerSettings settings;
    bool valid = true;
    std::size_t pos = 0;
    skip_ws(text, pos);
    if (pos >= text.size() || text[pos] != '{') {
        if (ok) {
            *ok = false;
        }
        return settings;
    }
    ++pos;
    while (pos < text.size()) {
        skip_ws(text, pos);
        if (pos >= text.size() || text[pos] == '}') {
            break;
        }
        if (text[pos] == ',') {
            ++pos;
            continue;
        }
        std::string key;
        if (!parse_string(text, pos, key)) {
            valid = false;
            break;
        }
        skip_ws(text, pos);
        if (pos >= text.size() || text[pos] != ':') {
            valid = false;
            break;
        }
        ++pos;
        skip_ws(text, pos);
        if (key == "version") {
            double value = 0.0;
            if (parse_number(text, pos, value)) {
                settings.version = static_cast<int>(value);
            } else {
                skip_value(text, pos);
                valid = false;
            }
        } else if (key == "volume_percent") {
            double value = 100.0;
            if (parse_number(text, pos, value)) {
                settings.volume_percent = std::clamp(value, 0.0, 100.0);
            } else {
                skip_value(text, pos);
                valid = false;
            }
        } else if (key == "muted") {
            bool value = false;
            if (parse_bool(text, pos, value)) {
                settings.muted = value;
            } else {
                skip_value(text, pos);
                valid = false;
            }
        } else if (key == "loop") {
            bool value = true;
            if (parse_bool(text, pos, value)) {
                settings.loop = value;
            } else {
                skip_value(text, pos);
                valid = false;
            }
        } else if (key == "auto_pause_on_presence_loss") {
            bool value = true;
            if (parse_bool(text, pos, value)) {
                settings.auto_pause_on_presence_loss = value;
            } else {
                skip_value(text, pos);
                valid = false;
            }
        } else if (key == "last_folder") {
            std::string value;
            if (parse_string(text, pos, value)) {
                settings.last_folder = value;
            } else {
                skip_value(text, pos);
                valid = false;
            }
        } else if (key == "recents" || key == "favorite_folders" || key == "favorite_media") {
            auto& paths = key == "recents" ? settings.recents :
                          key == "favorite_folders" ? settings.favorite_folders : settings.favorite_media;
            skip_ws(text, pos);
            if (pos >= text.size() || text[pos] != '[') {
                skip_value(text, pos);
                valid = false;
                continue;
            }
            ++pos;
            while (pos < text.size()) {
                skip_ws(text, pos);
                if (pos < text.size() && text[pos] == ']') {
                    ++pos;
                    break;
                }
                if (pos < text.size() && text[pos] == ',') {
                    ++pos;
                    continue;
                }
                std::string value;
                if (!parse_string(text, pos, value)) {
                    skip_value(text, pos);
                    valid = false;
                    break;
                }
                if (!value.empty() && (key != "recents" || paths.size() < 64)) {
                    paths.push_back(value);
                }
            }
        } else {
            skip_value(text, pos);
        }
    }

    // Migration/normalization. Version 1 is the current schema; older or
    // missing versions are accepted with defaults for absent fields.
    if (settings.version < 1) {
        settings.version = 1;
    }
    settings.volume_percent = std::round(std::clamp(settings.volume_percent, 0.0, 100.0) / 5.0) * 5.0;
    if (ok) {
        *ok = valid;
    }
    return settings;
}

}  // namespace vrplayer
