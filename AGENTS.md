## Git

- Prefer to squash branches when merging to `main`
- Don't check anything into git that shouldn't be there (e.g. logs, telemetry, possibly configs, credentials, etc)
  - During Symphony goal/roadmap task sessions the harness owns git commits and checkpoints; do not run `git commit`, `git reset`, `git checkout`, `git rebase`, or `git stash` inside a task session
  - For manual work outside the harness, git add and commit when the session is completing
  - Temporary files can be checked into the non-main branches as long as they're removed before merging to `main` via squash


## Architecture & Documentation

- Keep `docs/design/*.md` aligned with the application's current and intended architecture.
- Don't add anything into git that isn't part of core design and ADRs. Proposals, tracks, diagnostics, logs should be gitignored.
  - Sometimes temporary docs are used like tasks, research, proposals but most of these are temporary workspace files.
- Permanent design files should only be in `docs/design`.
- Update design documents when requirements, implementation direction, or architecture change.
- Track incomplete design goals accurately; distinguish planned functionality from implemented functionality.
- Create or update `docs/design/adr/*.md` for significant architectural decisions and pivots.
- Preserve decision history; supersede outdated ADRs rather than deleting them.

## Quality

- Never silently substitute a partial implementation for the requested functionality. Document blockers and incomplete requirements explicitly.

## Godot Standards

Instruction levels: **MUST** = non-negotiable invariant; **SHOULD** = default practice; **MAY** = optional optimization justified by profiling or scale. Keep Godot and `godot-cpp` versions pinned to the repository toolchain configuration. Physical device QA and release sign-off live in `RELEASE_CHECKLIST.md`.

### 1. Language Split & Architecture
- **Authoritative State in C++20 (`src/core/` & `src/gdextension/`):** Gameplay simulation, rules, pathfinding, spatial queries, procedural generation, serialization, and scaling/compute-heavy loops **MUST** live in C++ as the single source of truth.
- **Frame-Rate-Independent Simulation:** Authoritative simulation ticks **MUST** advance independently of presentation frame rate. GDScript **MAY** interpolate visuals between ticks in `_process`, but **MUST NOT** advance gameplay state based on rendering frequency.
- **Command & Read-Only Snapshot Boundary:** GDScript **MUST** submit commands to C++ and consume read-only snapshots, getters, or signals to drive `Control` UI, cameras, tweens, audio, and VFX. Shared `Resource` or state objects **MUST** expose controlled or read-only access so GDScript cannot directly mutate authoritative state.
- **Engine-First Development:** Agents **MUST** use built-in Godot subsystems (`NavigationServer`, physics, `AnimationTree`, `AudioStreamPlayer`, `Resource`) unless a documented technical justification (scale, determinism, or profiling evidence) requires a custom C++ replacement.
- **Coarse FFI Boundary:** Agents **MUST NOT** call C++ methods inside large per-entity GDScript loops; batch updates via `Packed*Array`s, read-only snapshots, or bulk C++ ticks. Low-frequency calls for UI events **MAY** cross the boundary directly.

### 2. C++20, Ownership & Threading
- **Decoupled Core:** `src/core/` **MUST** avoid `godot-cpp` headers where practical so core logic compiles and passes native unit tests without launching Godot.
- **Thin Godot Bindings:** Place `Node`, `RefCounted`, and `Resource` wrappers in `src/gdextension/` and expose APIs via `ClassDB::bind_method`, `ADD_PROPERTY`, and `ADD_SIGNAL`.
- **No Hardcoded Scene Paths:** C++ **MUST NOT** call `get_node("Path/To/Node")`. Wire dependencies via `ADD_PROPERTY` in `.tscn` scenes or pass references explicitly from GDScript.
- **Ownership & Server RID Lifecycle:** Use value types or integer handles in `src/core/`, `godot::Ref<T>` for Godot ref-counted types, and non-owning raw pointers only when strictly parent-bound. Agents **MUST** free (`free_rid`) *only* RIDs explicitly allocated by the extension across `RenderingServer`, `PhysicsServer2D`, `PhysicsServer3D`, `NavigationServer2D`/`3D`, and `AudioServer`, and **MUST NOT** free RIDs managed by Godot `Node` or `Resource` instances.
- **Thread Lifecycle & Determinism:** `SceneTree`, `Node` mutations, and `emit_signal` **MUST** run on the main thread. Background workers **SHOULD** use `std::mutex` with double-buffered state swaps or `WorkerThreadPool` rather than lock-free structures unless profiling proves otherwise, and **MUST** signal cancellation, join/complete active tasks, and clean up buffers before destroying owning objects. Add explicit deterministic or fixed-point math only if cross-platform lockstep/replays require bit-identical floats across x86_64 and ARM64.
- **Incremental Builds:** Forward-declare types in headers, avoid umbrella includes, and keep `register_types.cpp` strictly limited to `ClassDB` registration.

### 3. Runtime Performance Discipline
- **Hot-Path Allocation Discipline:** Performance-critical simulation and render loops **MUST NOT** allocate heap memory (`new`, `std::vector` growth, `String` concatenation, `Variant` boxing) per tick. Cache `StringName` instances at initialization.
- **Batching at Scale:** High-count entities **MAY** be stored as plain C++ structs and rendered via `MultiMeshInstance3D` or `RenderingServer` RIDs. Because `MultiMesh` lacks per-instance frustum culling, partition large worlds into spatial chunks when view culling is required.
- **Internal Callbacks Over Signals:** C++ subsystems **SHOULD** communicate via direct C++ calls or listener lists, reserving `emit_signal` for notifying GDScript presentation layers.

### 4. GDScript, Scene & Cross-Platform Conventions
- **Mandatory Static Typing:** Every variable, parameter, and return type **MUST** be statically typed (`var speed: float = 10.0`, `func step(dt: float) -> void:`). Agents **MAY** use `:=` for literals and typed constructors, **MUST** use explicit `: Type` annotations on `Variant`-returning expressions to avoid `INFERENCE_ON_VARIANT` errors, **MAY** use explicit `: Variant` where required by engine APIs or heterogeneous payloads, **SHOULD** prefer typed collections (`Array[T]`, typed `Dictionary[K, V]`, `Packed*Array`), and **MUST** use explicit types with validated `as` casts when narrowing `Node` references.
- **Gameplay vs. Presentation State:** GDScript **MUST NOT** duplicate gameplay rules or simulation state machines, but **MAY** use local state machines for UI flows, menus, and animations.
- **Cross-Platform Input, UI & Tooling:** Gameplay actions **MUST** route through semantic `InputMap` actions, while native GUI events, pointer input, scrolling, and multitouch gestures **SHOULD** use Godot's native `Control._gui_input` and `InputEvent` handling. Build UIs with `Control` anchors, containers, safe-area margins, and touch-friendly hit targets; isolate OS-specific C++ behind portable headers; and guard `@tool` scripts with `Engine.is_editor_hint()`.

### 5. Build & Verification Loop
Before completing any task, agents **MUST** execute the canonical verification runner provided in the repository scaffolding (`python tools/verify.py`, or `python tools/verify.py --full` for comprehensive verification):
1. **Change & Artifact Detection:** `tools/verify.py` inspects tracked, untracked, staged, and unstaged changes plus missing or stale build artifacts, falling back to full verification whenever change detection is inconclusive.
2. **Native C++ Tests:** Build and run `src/core/` unit tests first.
3. **GDExtension Build:** Compile `godot-cpp` targets with compiler-appropriate warnings enabled (`-Wall -Wextra` on GCC/Clang, `/W4` on MSVC), verifying output paths match `.gdextension` entries under `addons/<project>/bin/`. Every supported target platform **MUST** be covered in CI.
4. **Headless Import Sync:** Run `godot --headless --path . --import` whenever assets, `.tscn`/`.tres` resources, `.gdextension`/binaries, `project.godot`, or `class_name` scripts change. Always use a clean process restart—never editor hot-reload—after `ClassDB` changes.
5. **Headless Smoke & Test Suite:** Run automated tests (GUT/GdUnit4/smoke scene) with timeouts, failing on non-zero exit codes **OR** any compiler warning/error, `SCRIPT ERROR`, `Parse Error`, `ERROR:`, or dynamic library load failure in stdout/stderr, and reporting `passed`, `failed`, `skipped`, and `blocked` checks explicitly.
6. **Conditional Visual Check:** When graphical rendering and screenshot capture are available in the harness, capture and inspect rendered UI/scene output for layout or visual regressions.

### 6. Agent Guardrails & Scope Discipline
- **Root-Cause Fixes Only:** Agents **MUST** resolve compiler errors, linker issues, and GDScript type warnings at their source. Never silence warnings with `@warning_ignore`, weaken type annotations, or delete failing assertions.
- **Scoped Diffs & Truthful Reporting:** Keep edits confined to the requested module. Agents **MUST NOT** leave placeholder stubs in production paths or claim checks passed unless `tools/verify.py` executed them cleanly.

### 7. Asset Portability & Git LFS
- **Editable Sources & Godot Metadata:** Agents **MUST** commit original editable artwork, source assets, Godot `.import` and `.uid` sidecars, and the minimum dependencies, scripts, and settings required to reproduce project assets.
- **Git LFS Hygiene:** Binary assets and large source files **MUST** have their patterns registered in `.gitattributes` for Git LFS *before* being committed. Plain-text Godot files (`.tscn`, `.tres`, `.gd`, `.gdshader`, `.import`, `.uid`) **MUST NOT** be tracked in LFS.
- **Relative Paths & Authoring Isolation:** Projects **MUST** use repository-relative paths (including external links inside authoring files, or packed dependencies) and keep authoring sources under `art_source/` with a `.gdignore` file to prevent unnecessary Godot imports.
- **No Junk or Build Outputs:** Agents **MUST NOT** commit caches (`.godot/`), backups (`.blend1`), compiled GDExtension binaries (`addons/<project>/bin/`), unused source collections, temporary files, or reproducible intermediates unless explicitly required as checked-in runtime assets.
- **Licensing & Attribution:** External assets **MUST** preserve source, author, and license terms in `THIRD_PARTY_LICENSES.md`.
- **Portability Test:** A fresh clone with Git LFS and the documented toolchain **MUST** be sufficient to open, build, edit, and regenerate all project assets without relying on workstation-local files.
