/*
 * JSON-string bridge around the Emscripten module compiled from src/core.
 * The same core is used by native GDExtension builds. Keep this file small:
 * all authoritative rules live in C++.
 */
(function (root, factory) {
  if (typeof module === "object" && module.exports) {
    module.exports = factory(require("./vrplayer_core.js"));
  } else {
    root.VRPlayerBridge = null;
    factory(root.createVRPlayerCore).then(function (api) {
      root.VRPlayerBridge = api;
    }).catch(function (error) {
      root.__vrplayerCoreError = String(error);
      if (root.console) {
        root.console.error("VRPlayerBridge failed to initialize", error);
      }
    });
  }
})(typeof self !== "undefined" ? self : this, function (moduleFactory) {
  return Promise.resolve(moduleFactory()).then(function (Module) {
    var cores = new Map();
    var homes = new Map();
    var nextHandle = 1;

    function parseArgs(argsJson) {
      if (!argsJson) {
        return [];
      }
      var parsed = JSON.parse(argsJson);
      return Array.isArray(parsed) ? parsed : [parsed];
    }

    function serialize(value) {
      return JSON.stringify(value === undefined ? null : value);
    }

    function makeHandle(map, object) {
      var handle = nextHandle++;
      map.set(handle, object);
      return handle;
    }

    function invoke(map, handle, method, argsJson) {
      var object = map.get(handle);
      if (!object) {
        throw new Error("Unknown bridge handle: " + handle);
      }
      var fn = object[method];
      if (typeof fn !== "function") {
        throw new Error("Unknown bridge method: " + method);
      }
      var args = parseArgs(argsJson);
      return serialize(fn.apply(object, args));
    }

    var media = {
      photo_tags: encoded => Module.mediaPhotoTags(Uint8Array.from(atob(encoded), c => c.charCodeAt(0))),
      detect_format: (name, encoded, width, height, tags = "") => {
        const bytes = Uint8Array.from(atob(encoded), c => c.charCodeAt(0));
        return Module.mediaDetectFormat(name, bytes, width, height, tags);
      },
      get_capabilities: Module.mediaCapabilities,
      filter_entries: Module.mediaFilterEntries,
      build_playlist: Module.mediaBuildPlaylist,
      playlist_index_of: Module.mediaPlaylistIndexOf,
      validate_recents: Module.mediaValidateRecents,
      add_recent: Module.mediaAddRecent,
      classify_path: Module.mediaClassifyPath,
      choose_input_profile: Module.mediaChooseInputProfile,
      default_settings: Module.mediaDefaultSettings,
      serialize_settings: Module.mediaSerializeSettings,
      parse_settings: Module.mediaParseSettings
    };

    return {
      ready: true,
      ...(typeof window === "undefined" ? {} : window.createCameraAdapter(Module)),
      // Flat Godot decoders read a temporary file in the page's virtual FS.
      // Transfer bounded chunks without retaining another whole-file buffer.
      pickFile: function (accept, receive, immersive) {
        const picker = document.createElement("input");
        picker.type = "file";
        picker.accept = accept;
        picker.oncancel = () => receive("cancel");
        picker.onchange = async () => {
          const file = picker.files[0];
          if (!file) return receive("cancel");
          try {
            const kind = Module.mediaClassifyPath(file.name, "web_camera");
            if (!kind || !file.size) return receive("unsupported");
            if (kind === 3 || (kind === 1 && !/\.ogv$/i.test(file.name))) {
              receive("local",file.name,file);
              return;
            }
            receive("open", file.name, file.size);
            const reader = file.stream().getReader();
            for (;;) {
              const chunk = await reader.read();
              if (chunk.done) break;
              receive("data", chunk.value);
            }
            receive("complete");
          } catch (error) {
            receive("error", String(error));
          }
        };
        const open = () => {
          // click() can silently ignore a controller gesture. showPicker
          // reports a missing activation so the desktop can supply one.
          if (picker.showPicker) picker.showPicker();
          else if (navigator.userActivation?.isActive === false)
            throw new DOMException("Click required", "NotAllowedError");
          else picker.click();
        };
        try {
          open();
        } catch (error) {
          if (!immersive || error.name !== "NotAllowedError") return receive("blocked");
          window.VRPanel.requestPicker(() => {
            try { open(); } catch { receive("blocked"); }
          }, picker.oncancel);
        }
      },
      createCore: function () {
        return makeHandle(cores, new Module.PlayerBridge());
      },
      destroyCore: function (handle) {
        if (cores.has(handle)) cores.get(handle).delete();
        cores.delete(handle);
      },
      coreCall: function (handle, method, argsJson) {
        return invoke(cores, handle, method, argsJson);
      },
      coreSnapshot: function (handle) {
        return serialize(cores.get(handle).snapshot());
      },
      coreDrain: function (handle) {
        return serialize(cores.get(handle).drain_commands());
      },
      createHome: function () {
        return makeHandle(homes, new Module.HomeBridge());
      },
      destroyHome: function (handle) {
        if (homes.has(handle)) homes.get(handle).delete();
        homes.delete(handle);
      },
      homeCall: function (handle, method, argsJson) {
        return invoke(homes, handle, method, argsJson);
      },
      homeSnapshot: function (handle) {
        return serialize(homes.get(handle).snapshot());
      },
      homeDrain: function (handle) {
        return serialize(homes.get(handle).drain_commands());
      },
      mediaCall: function (method, argsJson) {
        var fn = media[method];
        if (typeof fn !== "function") {
          throw new Error("Unknown media bridge method: " + method);
        }
        return serialize(fn.apply(null, parseArgs(argsJson)));
      }
    };
  });
});
