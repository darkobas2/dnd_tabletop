class_name SaveFailureDialog
extends AcceptDialog

## Blocking dialog when a table cannot be saved: Retry, "Save a copy…" or discard the changes
## (an emergency copy was already written). Usage: SaveFailureDialog.show_in(...).

signal resolved(action: StringName)

const ACTION_COPY := "copy"
const ACTION_DISCARD := "discard"

var _on_retry: Callable
var _on_discard: Callable
var _save_copy: Callable
var _error: String = ""
var _recovery_path: String = ""
var _file_dialog: FileDialog = null


## Builds, adds to [param parent] and shows the dialog. Returns it (tests drive it directly).
static func show_in(parent: Node, error: String, recovery_path: String, on_retry: Callable,
		on_discard: Callable, save_copy: Callable) -> SaveFailureDialog:
	var d := SaveFailureDialog.new()
	d._error = error
	d._recovery_path = recovery_path
	d._on_retry = on_retry
	d._on_discard = on_discard
	d._save_copy = save_copy
	parent.add_child(d)
	d.popup_centered()
	return d


func _init() -> void:
	name = "SaveFailureDialog"
	title = "Saving failed"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	dialog_autowrap = true
	min_size = Vector2i(520, 0)
	get_label().custom_minimum_size = Vector2(480, 0)
	ok_button_text = "Retry"
	dialog_hide_on_ok = false
	get_ok_button().theme_type_variation = &"AccentButton"
	add_button("Save a copy…", true, ACTION_COPY)
	var discard := add_button("Discard unsaved changes", true, ACTION_DISCARD)
	discard.theme_type_variation = &"DangerButton"
	confirmed.connect(_on_retry_pressed)
	custom_action.connect(_on_custom_action)


func _ready() -> void:
	_update_text("")


func _update_text(status: String) -> void:
	var lines := PackedStringArray()
	lines.append("Not everything could be saved:")
	lines.append(_error)
	lines.append("")
	if _recovery_path != "":
		lines.append("An emergency copy of your unsaved changes was written to:")
		lines.append(_recovery_path)
		lines.append("(the launcher offers \"Restore unsaved changes…\" for this map)")
		lines.append("")
	lines.append("Retry after fixing the problem (permissions, disk space, the other program's write),")
	lines.append("save a copy somewhere else, or discard the unsaved changes.")
	if status != "":
		lines.append("")
		lines.append(status)
	dialog_text = "\n".join(lines)
	reset_size()


func _on_retry_pressed() -> void:
	resolved.emit(&"retry")
	hide()
	queue_free()
	if _on_retry.is_valid():
		_on_retry.call()


func _on_custom_action(action: StringName) -> void:
	match action:
		ACTION_DISCARD:
			resolved.emit(&"discard")
			hide()
			queue_free()
			if _on_discard.is_valid():
				_on_discard.call()
		ACTION_COPY:
			_open_file_dialog()


func _open_file_dialog() -> void:
	if _file_dialog != null and is_instance_valid(_file_dialog):
		_file_dialog.popup_centered_ratio(0.7)
		return
	var fd := FileDialog.new()
	fd.name = "SaveCopyDialog"
	fd.title = "Save a copy of the encounter"
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	fd.use_native_dialog = false
	fd.filters = PackedStringArray(["*.json ; JSON config"])
	fd.current_file = "config-copy-%d.json" % int(Time.get_unix_time_from_system())
	var start_dir := OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	if start_dir != "" and DirAccess.dir_exists_absolute(start_dir):
		fd.current_dir = start_dir
	fd.file_selected.connect(save_copy_to)
	add_child(fd)
	_file_dialog = fd
	fd.popup_centered_ratio(0.7)


## Saves the copy to [param path] through the save_copy callable and reports the result.
func save_copy_to(path: String) -> Error:
	var err: Error = OK
	if _save_copy.is_valid():
		var res: Variant = _save_copy.call(path)
		err = res if typeof(res) == TYPE_INT else OK
	if err == OK:
		_update_text("Copy saved to %s — you can discard the unsaved changes safely now." % path)
	else:
		_update_text("Saving the copy to %s failed: %s" % [path, error_string(err)])
	resolved.emit(&"copy")
	return err
