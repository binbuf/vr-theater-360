#ifdef __APPLE__

#include "desktop_locations.h"

#include <TargetConditionals.h>
#if TARGET_OS_OSX
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <limits.h>
#include <sys/mount.h>

#include <filesystem>
#include <vector>

namespace vrplayer {
namespace {
void finder_favorites(DesktopLocations& out) {
    // SharedFileList is optional on modern macOS. Look up the public legacy
    // API at runtime and leave Finder's private databases alone.
    void* services = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY);
    if (!services) {
        return;
    }
    using Create = CFTypeRef (*)(CFAllocatorRef, CFStringRef, CFTypeRef);
    using Snapshot = CFArrayRef (*)(CFTypeRef, UInt32*);
    using Resolve = CFURLRef (*)(CFTypeRef, UInt32, CFErrorRef*);
    const auto favorites = static_cast<CFStringRef*>(dlsym(services, "kLSSharedFileListFavoriteItems"));
    const auto create = reinterpret_cast<Create>(dlsym(services, "LSSharedFileListCreate"));
    const auto snapshot = reinterpret_cast<Snapshot>(dlsym(services, "LSSharedFileListCopySnapshot"));
    const auto resolve = reinterpret_cast<Resolve>(dlsym(services, "LSSharedFileListItemCopyResolvedURL"));
    if (favorites && *favorites && create && snapshot && resolve) {
        if (CFTypeRef list = create(nullptr, *favorites, nullptr)) {
            if (CFArrayRef items = snapshot(list, nullptr)) {
                constexpr UInt32 no_interaction = 1, no_mount = 2;
                for (CFIndex i = 0; i < CFArrayGetCount(items); ++i) {
                    CFURLRef url = resolve(CFArrayGetValueAtIndex(items, i), no_interaction | no_mount, nullptr);
                    if (!url) {
                        continue;
                    }
                    UInt8 path[PATH_MAX];
                    std::error_code ec;
                    if (CFStringRef scheme = CFURLCopyScheme(url)) {
                        if (CFEqual(scheme, CFSTR("file")) &&
                            CFURLGetFileSystemRepresentation(url, true, path, sizeof(path)) &&
                            std::filesystem::is_directory(reinterpret_cast<const char*>(path), ec)) {
                            out.add("Shortcuts", {}, godot::String::utf8(reinterpret_cast<const char*>(path)));
                        }
                        CFRelease(scheme);
                    }
                    CFRelease(url);
                }
                CFRelease(items);
            }
            CFRelease(list);
        }
    }
    dlclose(services);
}
}  // namespace

void DesktopLocations::collect() {
    finder_favorites(*this);
    const int count = getfsstat(nullptr, 0, MNT_NOWAIT);
    if (count <= 0) {
        return;
    }
    std::vector<struct statfs> volumes(count);
    const int size = getfsstat(volumes.data(), static_cast<int>(count * sizeof(struct statfs)), MNT_NOWAIT);
    for (int i = 0; i < size; ++i) {
        const auto& volume = volumes[i];
        const godot::String path = godot::String::utf8(volume.f_mntonname);
        const bool local = (volume.f_flags & MNT_LOCAL) != 0;
        if (!(volume.f_flags & MNT_DONTBROWSE) && (!local || path.begins_with("/Volumes/"))) {
            add(local ? "Drives" : "Network", {}, path);
        }
    }
}
}  // namespace vrplayer
#else
void vrplayer::DesktopLocations::collect() {}
#endif
#endif
