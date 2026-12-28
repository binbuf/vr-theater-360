#ifdef _WIN32

#include "desktop_locations.h"

#include <windows.h>
#include <shlobj.h>
#include <winnetwk.h>
#include <wrl/client.h>

#include <filesystem>
#include <string>

namespace vrplayer {
namespace {
using Microsoft::WRL::ComPtr;
using godot::String;
namespace fs = std::filesystem;

String display_name(IShellItem* item, SIGDN format) {
    PWSTR value = nullptr;
    if (FAILED(item->GetDisplayName(format, &value))) {
        return {};
    }
    String result(value);
    CoTaskMemFree(value);
    return result;
}

void quick_access(DesktopLocations& out) {
    // The Quick Access namespace also backs the folders in Windows 11 Home.
    ComPtr<IShellItem> home;
    ComPtr<IEnumShellItems> items;
    if (FAILED(SHCreateItemFromParsingName(L"shell:::{679F85CB-0220-4080-B29B-5540CC05AAB6}",
                                          nullptr, IID_PPV_ARGS(&home))) ||
        FAILED(home->BindToHandler(nullptr, BHID_EnumItems, IID_PPV_ARGS(&items)))) {
        return;
    }
    ComPtr<IShellItem> item;
    while (items->Next(1, item.ReleaseAndGetAddressOf(), nullptr) == S_OK) {
        SFGAOF attrs = 0;
        constexpr SFGAOF required = SFGAO_FOLDER | SFGAO_FILESYSTEM;
        if (FAILED(item->GetAttributes(required | SFGAO_STREAM, &attrs)) || attrs != required) {
            continue;
        }
        const String path = display_name(item.Get(), SIGDN_FILESYSPATH);
        if (!path.is_empty()) {
            out.add("Shortcuts", display_name(item.Get(), SIGDN_NORMALDISPLAY), path);
        }
    }
}

void folder_links(DesktopLocations& out, REFKNOWNFOLDERID id) {
    PWSTR raw = nullptr;
    if (FAILED(SHGetKnownFolderPath(id, KF_FLAG_DONT_VERIFY, nullptr, &raw))) {
        return;
    }
    const fs::path root(raw);
    CoTaskMemFree(raw);
    std::error_code ec;
    for (fs::directory_iterator it(root, ec), end; !ec && it != end; it.increment(ec)) {
        const fs::path& entry = it->path();
        const bool link = _wcsicmp(entry.extension().c_str(), L".lnk") == 0;
        // Explorer's "Add a network location" creates a named folder with target.lnk.
        if (!link && id != FOLDERID_NetHood) {
            continue;
        }
        const fs::path file = link ? entry : entry / L"target.lnk";
        ComPtr<IShellLinkW> shortcut;
        ComPtr<IPersistFile> persist;
        if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&shortcut))) ||
            FAILED(shortcut.As(&persist)) || FAILED(persist->Load(file.c_str(), STGM_READ))) {
            continue;
        }
        // Read saved metadata only. Never invoke a shortcut or ask Explorer to resolve it.
        wchar_t target[MAX_PATH] = {};
        WIN32_FIND_DATAW info{};
        if (shortcut->GetPath(target, MAX_PATH, &info, SLGP_RAWPATH) == S_OK &&
            (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
            out.add("Shortcuts", String((link ? entry.stem() : entry.filename()).c_str()), String(target));
        }
    }
}
}  // namespace

void DesktopLocations::collect() {
    const DWORD drives = GetLogicalDrives();
    for (int i = 0; i < 26; ++i) {
        if (!(drives & (1UL << i))) {
            continue;
        }
        std::wstring drive = L"A:";
        drive[0] = static_cast<wchar_t>(L'A' + i);
        const String root = String(drive.c_str()) + "/";
        wchar_t remote[2048] = {};
        DWORD length = ARRAYSIZE(remote);
        const DWORD status = WNetGetConnectionW(drive.c_str(), remote, &length);
        if (status == NO_ERROR) {
            add("Network", String(drive.c_str()) + "  " + String(remote).replace("\\", "/").get_file(), root);
        } else if (status == ERROR_CONNECTION_UNAVAIL || status == ERROR_MORE_DATA) {
            add("Network", root, root);
        } else {
            add("Drives", root, root);
        }
    }
    const HRESULT initialized = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (SUCCEEDED(initialized) || initialized == RPC_E_CHANGED_MODE) {
        quick_access(*this);
        folder_links(*this, FOLDERID_NetHood);
        folder_links(*this, FOLDERID_Links);
        folder_links(*this, FOLDERID_Desktop);
    }
    if (SUCCEEDED(initialized)) {
        CoUninitialize();
    }
}

}  // namespace vrplayer
#endif
