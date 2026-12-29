extends RefCounted

## Each scan owns its results until the menu joins its worker task.
## No scene nodes or UI callbacks are touched by the worker.
enum Kind { LOCATIONS, FOLDER, HISTORY, FAVORITES }

var task_id: int = -1
var kind: Kind
var path: String
var entries: Array = []
var readable: bool = false
var _cancel: Semaphore = Semaphore.new()


func cancel() -> void:
	_cancel.post()


func _cancelled() -> bool:
	# Single-threaded Web exports scan synchronously. Their semaphore stub
	# always succeeds, which would cancel even an empty session listing.
	return not OS.has_feature("web") and _cancel.try_wait()


func discover(media: MediaCoreAdapter) -> void:
	var candidates: Dictionary[String, int] = {
		"Desktop": OS.SYSTEM_DIR_DESKTOP,
		"Documents": OS.SYSTEM_DIR_DOCUMENTS,
		"Downloads": OS.SYSTEM_DIR_DOWNLOADS,
		"Videos": OS.SYSTEM_DIR_MOVIES,
		"Pictures": OS.SYSTEM_DIR_PICTURES,
		"DCIM": OS.SYSTEM_DIR_DCIM,
	}
	for label: String in candidates:
		if _cancelled():
			return
		var folder := OS.get_system_dir(candidates[label])
		if folder != "" and DirAccess.dir_exists_absolute(folder):
			entries.append({"label": label, "path": folder})
	var home := OS.get_environment("USERPROFILE")
	if home == "":
		home = OS.get_environment("HOME")
	if home == "":
		home = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).get_base_dir()
	if home != "" and DirAccess.dir_exists_absolute(home):
		entries.append({"label": "Home", "path": home})
	if OS.get_name() in ["Windows", "macOS", "Linux"] and not _cancelled():
		entries.append_array(media.desktop_locations())


func list_folder(media: MediaCoreAdapter, preset: String, include_hidden: bool) -> void:
	var raw := read_folder(include_hidden)
	if readable and not _cancelled():
		entries = media.filter_entries(raw, preset, include_hidden)


func read_folder(include_hidden: bool) -> Array[Dictionary]:
	if _cancelled():
		return []
	var dir := DirAccess.open(path)
	if dir == null:
		return []
	dir.include_hidden = include_hidden
	dir.include_navigational = false
	if dir.list_dir_begin() != OK:
		return []
	readable = true
	var raw: Array[Dictionary] = []
	var name := dir.get_next()
	while name != "":
		if _cancelled():
			dir.list_dir_end()
			return []
		# Windows uses the hidden attribute, so also honor dot names on every OS.
		if include_hidden or not name.begins_with("."):
			raw.append({
				"name": name, "path": path.path_join(name),
				"is_dir": dir.current_is_dir(),
			})
		name = dir.get_next()
	dir.list_dir_end()
	return raw


func list_recents(media: MediaCoreAdapter, recents: PackedStringArray) -> void:
	var existing := PackedStringArray()
	for item: String in recents:
		if _cancelled():
			return
		if FileAccess.file_exists(item):
			existing.append(item)
	for item: String in media.validate_recents(recents, existing):
		entries.append({"name": item.get_file(), "path": item, "is_dir": false, "hidden": false})
