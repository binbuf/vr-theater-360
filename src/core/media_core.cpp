#include "media_core.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <set>

namespace vrplayer {
namespace {
const std::vector<std::string> kFfmpegVideo = {
    "avi", "flv", "h264", "m4v", "mkv", "mod", "mov", "mp4", "mpeg", "mpg", "ogv", "webm", "wmv",
};
const std::vector<std::string> kImages = {"png", "bmp", "tga", "webp", "jpg", "jpeg", "mpo"};

std::string lower_copy(const std::string& value) {
    std::string out;
    out.reserve(value.size());
    for (const unsigned char ch : value) {
        out.push_back(static_cast<char>(std::tolower(ch)));
    }
    return out;
}

bool is_digit(char ch) {
    return ch >= '0' && ch <= '9';
}

// Natural, case-insensitive comparison. A numeric run compares by value; ties
// fall back to raw case-sensitive comparison so the order is deterministic.
int natural_compare(const std::string& a, const std::string& b) {
    std::size_t i = 0;
    std::size_t j = 0;
    while (i < a.size() && j < b.size()) {
        const unsigned char ca = static_cast<unsigned char>(a[i]);
        const unsigned char cb = static_cast<unsigned char>(b[j]);
        if (is_digit(static_cast<char>(ca)) && is_digit(static_cast<char>(cb))) {
            std::size_t i0 = i;
            std::size_t j0 = j;
            while (i < a.size() && is_digit(a[i]) && a[i] == '0') {
                ++i;
            }
            while (j < b.size() && is_digit(b[j]) && b[j] == '0') {
                ++j;
            }
            const std::size_t istart = i;
            const std::size_t jstart = j;
            while (i < a.size() && is_digit(a[i])) {
                ++i;
            }
            while (j < b.size() && is_digit(b[j])) {
                ++j;
            }
            const std::size_t ilen = i - istart;
            const std::size_t jlen = j - jstart;
            if (ilen != jlen) {
                return ilen < jlen ? -1 : 1;
            }
            const int cmp = a.compare(istart, ilen, b, jstart, jlen);
            if (cmp != 0) {
                return cmp < 0 ? -1 : 1;
            }
            // Equal numeric values; continue after the runs.
            (void)i0;
            (void)j0;
            continue;
        }
        const int la = std::tolower(ca);
        const int lb = std::tolower(cb);
        if (la != lb) {
            return la < lb ? -1 : 1;
        }
        ++i;
        ++j;
    }
    if (i != a.size() || j != b.size()) {
        return i == a.size() ? -1 : 1;
    }
    if (a == b) {
        return 0;
    }
    return a < b ? -1 : 1;
}

bool contains_case_insensitive(const std::vector<std::string>& values, const std::string& ext) {
    for (const std::string& value : values) {
        if (lower_copy(value) == ext) {
            return true;
        }
    }
    return false;
}
}  // namespace

namespace {
// Sample matching eye regions with small horizontal shifts for binocular
// disparity. Reject mirrored halves and low-contrast or unrelated images.
struct Frame {
    std::span<const std::uint8_t> data;
    int w, h;

    double pixel(int x, int y) const { return data[y * w + x]; }

    double similarity(bool vertical, bool mirror, int shift) const {
        const int width = vertical ? w : w / 2;
        const int height = vertical ? h / 2 : h;
        const int margin = std::max(2, width / 16);
        double a = 0, b = 0, aa = 0, bb = 0, ab = 0, difference = 0, n = 0;
        for (int y = 0; y < height; y += std::max(1, height / 48)) {
            for (int x = margin; x < width - margin; x += std::max(1, width / 48)) {
                const double left = pixel(x, y);
                const int other = (mirror ? width - 1 - x : x) + shift;
                const double right = pixel(other + (vertical ? 0 : width), y + (vertical ? height : 0));
                a += left;
                b += right;
                aa += left * left;
                bb += right * right;
                ab += left * right;
                difference += std::abs(left - right);
                ++n;
            }
        }
        if (n < 16 || difference > 16 * n || n * aa - a * a < 36 * n * n ||
            n * bb - b * b < 36 * n * n) return -1;
        return (n * ab - a * b) / std::sqrt((n * aa - a * a) * (n * bb - b * b));
    }

    double stereo_score(bool vertical) const {
        const int limit = std::max(1, (vertical ? w : w / 2) / 32);
        double best = -1, mirror = -1;
        for (int shift = -limit; shift <= limit; ++shift) {
            best = std::max(best, similarity(vertical, false, shift));
            mirror = std::max(mirror, similarity(vertical, true, shift));
        }
        return best >= 0.90 && best - mirror >= 0.05 ? best : -1;
    }

    double variance(int y, int width, double& mean) const {
        double sum = 0, squares = 0;
        for (int x = 0; x < width; ++x) {
            const double value = pixel(x, y) / 255.0;
            sum += value;
            squares += value * value;
        }
        mean = sum / width;
        return squares / width - mean * mean;
    }
};
}  // namespace

std::string photo_tags(std::span<const std::uint8_t> header) {
    if (header.empty()) return {};
    const std::string text(reinterpret_cast<const char*>(header.data()),
                           std::min<std::size_t>(header.size(), 256 * 1024));
    // Only accept namespaced attributes or simple text elements, never expand XML entities.
    const auto tag = [&](const std::string& key, const std::string& value) {
        return text.find(key + "=\"" + value + "\"") != std::string::npos ||
               text.find(key + "='" + value + "'") != std::string::npos ||
               text.find("<" + key + ">" + value + "</" + key + ">") != std::string::npos;
    };
    std::string tags;
    if (tag("GPano:ProjectionType", "equirectangular") || tag("GSpherical:ProjectionType", "equirectangular"))
        tags = "_360";
    if (tag("GSpherical:StereoMode", "top-bottom")) tags += "_TB";
    if (tag("GSpherical:StereoMode", "left-right")) tags += "_LR";
    if (tag("GSpherical:StereoMode", "mono")) tags += "_mono";
    return tags;
}

DisplayFormat detect_format(const std::string& name, std::span<const std::uint8_t> pixels,
                            int width, int height, const std::string& metadata) {
    DisplayFormat result;
    int projection = -1, layout = -1;
    const auto packing = [&](const std::string& t) {
        const int previous = layout;
        if (t == "sbs" || t == "hsbs" || t == "fsbs" || t == "sbs3d" || t == "3dh" ||
            t == "sidebyside" || t == "lr" || t == "rl") layout = 0;
        else if (t == "tb" || t == "ou" || t == "htb" || t == "ftb" || t == "hou" ||
                 t == "fou" || t == "tb3d" || t == "3dv" || t == "topbottom" ||
                 t == "overunder" || t == "bt") layout = 1;
        else if (t == "mono" || t == "2d") layout = 2;
        else return false;
        const bool order = t == "lr" || t == "rl" || t == "bt";
        if (previous != layout || !order)
            result.half_resolution = t == "hsbs" || t == "htb" || t == "hou";
        if (previous != layout || order) result.swap = t == "bt" || t == "rl";
        return true;
    };
    std::string base = lower_copy(name.substr(name.find_last_of("/\\") + 1));
    base.resize(std::min(base.size(), base.find_last_of('.')));
    for (char& c : base) if (!std::isalnum(static_cast<unsigned char>(c))) c = ' ';
    base = " " + base + " ";
    if (base.find(" side by side ") != std::string::npos) layout = 0;
    if (base.find(" top and bottom ") != std::string::npos || base.find(" top bottom ") != std::string::npos ||
        base.find(" over under ") != std::string::npos) layout = 1;
    if (base.find(" dual fisheye ") != std::string::npos) projection = 5;
    const bool dual = projection == 5;
    std::string token;
    for (char c : base) {
        if (c != ' ') { token += c; continue; }
        std::string t;
        t.swap(token);
        if (t.empty() || packing(t)) continue;
        if (t == "flat") projection = 0;
        else if (t == "eac" || t == "eac360" || t == "360eac") projection = 3;
        else if (t == "dfisheye" || t == "dualfisheye" || t == "dualfe") projection = 5;
        else if (t == "fisheye" || t == "fe180" || t == "180fisheye") {
            if (projection != 5) projection = 4;
        } else if (t == "cubemap" || t == "c3x2" || t == "c6x1" || t == "c1x6" || t == "cross4x3" || t == "cross3x4") {
            projection = 6;
            if (t != "cubemap") result.cube_layout = t == "c6x1" ? 1 : t == "c1x6" ? 2 : t == "cross4x3" ? 3 : t == "cross3x4" ? 4 : 0;
        } else if (projection < 0 && (t == "360x180" || t == "equirect" || t == "equirectangular")) projection = 2;
        else if (projection < 0 && (t == "180x180" || t == "180x360")) projection = 1;
        else {
            if (t.starts_with("vr")) t.erase(0, 2);
            const bool fish = t.starts_with("fisheye") || t.starts_with("mkx") || t.starts_with("fe");
            if (fish) t.erase(0, t.starts_with("fisheye") ? 7 : t.starts_with("mkx") ? 3 : 2);
            if (t.size() < 3 || !is_digit(t[0]) || !is_digit(t[1]) || !is_digit(t[2])) continue;
            const int angle = (t[0] - '0') * 100 + (t[1] - '0') * 10 + t[2] - '0';
            if (angle != 360 && (angle < 180 || angle > 220 || angle % 5 != 0)) continue;
            const auto tail = t.substr(3);
            if (!tail.empty() && tail != "3d" && tail != "fisheye" && !packing(tail)) continue;
            if (angle != 360) result.fov = angle;
            if (projection != 5 && (fish || tail == "fisheye")) projection = 4;
            else if (projection < 0) projection = angle == 360 ? 2 : 1;
        }
    }
    if (dual) projection = 5;
    // Explicit filename choices win independently; embedded stream tags fill the gaps.
    if (!metadata.empty() && (projection < 0 || layout < 0)) {
        const auto tags = detect_format(metadata + ".tags", {}, 0, 0);
        if (projection < 0 && tags.projection != 0) projection = tags.projection;
        if (layout < 0 && (tags.stereo || metadata.find("_mono") != std::string::npos)) {
            layout = tags.stereo ? tags.layout : 2;
            result.swap = tags.swap;
        }
    }
    result.complete_hints = projection >= 0 && layout >= 0;
    result.informative = projection >= 0 || layout >= 0;
    const Frame frame{pixels, width, height};
    const bool sampled = width >= 32 && height >= 16 && width <= 384 && height <= 384 &&
                         pixels.size() == static_cast<std::size_t>(width * height);
    if (sampled && layout < 0) {
        // Half-resolution packing can put stacked views in a wide frame.
        const double sbs = frame.stereo_score(false);
        const double tb = frame.stereo_score(true);
        if (std::max(sbs, tb) >= 0.9) layout = tb > sbs ? 1 : 0;
    }
    result.stereo = layout == 0 || layout == 1;
    result.layout = layout == 1 ? 1 : 0;
    if (sampled && !result.complete_hints) {
        // A single filename hint does not resolve the other dimension.
        // A black opening frame should trigger another sample.
        double mean = 0;
        result.informative = frame.variance(height / 3, width, mean) > 0.002;
    }
    if (projection >= 0) {
        result.projection = projection;
    } else if (sampled) {
        const int w = layout == 0 ? width / 2 : width;
        const int h = layout == 1 ? height / 2 : height;
        double mean = 0, middle = 0, top = 0, bottom = 0;
        for (int y = h / 4; y < 3 * h / 4; ++y) middle += frame.variance(y, w, mean);
        middle /= 3 * h / 4 - h / 4;
        result.informative = result.informative || middle > 0.002;
        const double threshold = std::max(0.0012, middle * 0.12);
        // Convergent poles distinguish equirectangular video from ordinary
        // widescreen content. Exclude dark letterbox bars.
        if (middle > 0.002 && frame.variance(0, w, top) < threshold &&
            frame.variance(h - 1, w, bottom) < threshold && top > 0.06 && bottom > 0.06) {
            double seam = 0, adjacent = 0;
            for (int y = 0; y < h; ++y) {
                seam += std::abs(frame.pixel(0, y) - frame.pixel(w - 1, y));
                adjacent += std::abs(frame.pixel(w / 2, y) - frame.pixel(w / 2 - 1, y));
            }
            const double aspect = result.half_resolution ? static_cast<double>(width) / height
                                                         : static_cast<double>(w) / h;
            result.projection = (aspect >= 1.65 || (aspect > 1.35 && seam <= std::min(10.0 * h, 1.4 * adjacent))) ? 2 : 1;
        }
    }
    return result;
}

MediaCapabilities capabilities_for_preset(const std::string& preset) {
    MediaCapabilities caps;
    caps.image_exts = kImages;
    if (preset == "theora_only" || preset == "macos" || preset == "web_legacy") {
        caps.video_exts = {"ogv"};
    } else if (preset == "web_camera") {
        caps.video_exts = {"ogv", "mp4", "m4v", "mov", "webm", "mkv"};
        caps.camera_exts = {"insv", "360"};
        caps.direct_camera = true;
    } else if (preset == "web_target") {
        caps.video_exts = {"mp4", "webm", "ogv"};
    } else if (preset == "desktop_camera" || preset == "direct_camera") {
        caps.video_exts = kFfmpegVideo;
        caps.camera_exts = {"insv", "360", "osv"};
        caps.direct_camera = preset == "direct_camera";
    } else if (preset == "android_ffmpeg" || preset == "desktop_ffmpeg") {
        caps.video_exts = kFfmpegVideo;
    } else {
        caps.video_exts = {"ogv"};
    }
    return caps;
}

std::string lower_extension(const std::string& name) {
    const std::size_t dot = name.find_last_of('.');
    if (dot == std::string::npos || dot + 1 >= name.size()) {
        return {};
    }
    return lower_copy(name.substr(dot + 1));
}

MediaType classify_extension(const std::string& extension, const MediaCapabilities& caps) {
    const std::string ext = lower_copy(extension);
    if (ext.empty()) {
        return MediaType::Other;
    }
    if (contains_case_insensitive(caps.video_exts, ext)) {
        return MediaType::Video;
    }
    if (contains_case_insensitive(caps.image_exts, ext)) {
        return MediaType::Image;
    }
    if (contains_case_insensitive(caps.camera_exts, ext)) return MediaType::Camera;
    return MediaType::Other;
}

MediaType classify_path(const std::string& path, const MediaCapabilities& caps) {
    return classify_extension(lower_extension(path), caps);
}

bool is_media_name(const std::string& name, const MediaCapabilities& caps) {
    return classify_extension(lower_extension(name), caps) != MediaType::Other;
}

std::vector<MediaEntry> filter_entries(const std::vector<MediaEntry>& entries,
                                       const MediaCapabilities& caps,
                                       bool include_hidden) {
    std::vector<MediaEntry> out;
    for (const MediaEntry& entry : entries) {
        if (!include_hidden && entry.hidden) {
            continue;
        }
        if (entry.name.empty() || entry.name == "." || entry.name == "..") {
            continue;
        }
        if (entry.is_dir || is_media_name(entry.name, caps)) {
            out.push_back(entry);
        }
    }
    std::stable_sort(out.begin(), out.end(), [](const MediaEntry& a, const MediaEntry& b) {
        if (a.is_dir != b.is_dir) {
            return a.is_dir;
        }
        const int cmp = natural_compare(a.name, b.name);
        if (cmp != 0) {
            return cmp < 0;
        }
        return a.path < b.path;
    });
    return out;
}

std::vector<std::string> build_playlist(const std::vector<MediaEntry>& entries,
                                        const MediaCapabilities& caps) {
    const std::vector<MediaEntry> filtered = filter_entries(entries, caps, false);
    std::vector<std::string> playlist;
    for (const MediaEntry& entry : filtered) {
        if (!entry.is_dir && (caps.direct_camera || classify_path(entry.name, caps) != MediaType::Camera)) {
            playlist.push_back(entry.path);
        }
    }
    return playlist;
}

int playlist_index_of(const std::vector<std::string>& playlist, const std::string& path) {
    for (std::size_t i = 0; i < playlist.size(); ++i) {
        if (playlist[i] == path) {
            return static_cast<int>(i);
        }
    }
    return -1;
}

std::vector<std::string> validate_recents(const std::vector<std::string>& recents,
                                          const std::vector<std::string>& existing_paths) {
    std::set<std::string> existing(existing_paths.begin(), existing_paths.end());
    std::set<std::string> seen;
    std::vector<std::string> out;
    for (const std::string& path : recents) {
        if (path.empty() || existing.find(path) == existing.end()) {
            continue;
        }
        if (seen.insert(path).second) {
            out.push_back(path);
        }
    }
    return out;
}

std::vector<std::string> add_recent(const std::vector<std::string>& recents,
                                    const std::string& path,
                                    std::size_t max_count) {
    if (path.empty() || max_count == 0) {
        return {};
    }
    std::vector<std::string> out;
    out.reserve(std::min(max_count, recents.size() + 1));
    out.push_back(path);
    for (const std::string& existing : recents) {
        if (existing == path || existing.empty()) {
            continue;
        }
        if (out.size() >= max_count) {
            break;
        }
        out.push_back(existing);
    }
    return out;
}

}  // namespace vrplayer
