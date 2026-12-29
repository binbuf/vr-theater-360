#pragma once

#include <span>
#include <cstdint>
#include <string>
#include <vector>

namespace vrplayer {

enum class MediaType : int {
    Other = 0,
    Video = 1,
    Image = 2,
    Camera = 3,
};

// Numeric values match VideoNode.SURFACES and STEREO_LAYOUT.
struct DisplayFormat {
    int projection = 0;
    int layout = 0;
    int fov = 180;
    int cube_layout = 0;
    bool stereo = false;
    bool informative = false;
    bool swap = false;
    bool complete_hints = false;
    bool half_resolution = false;
};

// Empty pixels request filename hints only. Pixel inputs are bounded L8 samples.
DisplayFormat detect_format(const std::string& name, std::span<const std::uint8_t> pixels,
                            int width, int height, const std::string& metadata = {});
std::string photo_tags(std::span<const std::uint8_t> header);

struct MediaCapabilities {
    std::vector<std::string> video_exts;
    std::vector<std::string> image_exts;
    std::vector<std::string> camera_exts;
    bool direct_camera = false;
};

struct MediaEntry {
    std::string name;
    std::string path;
    bool is_dir = false;
    bool hidden = false;
};

MediaCapabilities capabilities_for_preset(const std::string& preset);
std::string lower_extension(const std::string& name);
MediaType classify_extension(const std::string& extension, const MediaCapabilities& caps);
MediaType classify_path(const std::string& path, const MediaCapabilities& caps);
bool is_media_name(const std::string& name, const MediaCapabilities& caps);

// Filters out hidden/system entries and non-media files, keeps directories,
// sorts directories first, then natural name order with a stable tie break.
std::vector<MediaEntry> filter_entries(const std::vector<MediaEntry>& entries,
                                       const MediaCapabilities& caps,
                                       bool include_hidden = false);

// Playlist of media files only, in the same deterministic order.
std::vector<std::string> build_playlist(const std::vector<MediaEntry>& entries,
                                        const MediaCapabilities& caps);

int playlist_index_of(const std::vector<std::string>& playlist, const std::string& path);

// Removes missing and duplicate recents while preserving order.
std::vector<std::string> validate_recents(const std::vector<std::string>& recents,
                                          const std::vector<std::string>& existing_paths);

std::vector<std::string> add_recent(const std::vector<std::string>& recents,
                                    const std::string& path,
                                    std::size_t max_count = 12);

}  // namespace vrplayer
