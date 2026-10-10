class_name SafeFiles
extends RefCounted

## File operations that never go through a symbolic link: a link is removed or replaced, never written through, a
## linked folder is never entered (DirAccess lists linked folders as folders, and a ready-made campaign's maps are links
## into the library), and nothing is written or deleted below a linked folder under the trusted root (refusal()).

static var last_error := ""


## Whether [param path] itself is a symbolic link (to a file, a folder or nothing).
static func is_link(path: String) -> bool:
	var p := _abs(path).rstrip("/")
	if p == "" or p == "/":
		return false
	var da := DirAccess.open(p.get_base_dir())
	return da != null and da.is_link(p.get_file())


## A real folder (not a link to one).
static func is_folder(path: String) -> bool:
	return DirAccess.dir_exists_absolute(_abs(path)) and not is_link(path)


## Why nothing may be written or deleted at [param path]: a folder between [param root] and it is a link, or it lies
## outside that root. [param root] "" = the deepest of the app's own folders holding it (BASE/campaigns, BASE, user://);
## a path outside all of them has only itself guarded. "" = it may.
static func refusal(path: String, root: String = "") -> String:
	var p := _abs(path).simplify_path()
	var r := _abs(root).simplify_path().rstrip("/") if root != "" else _root_of(p)
	if r == "":
		return ""
	if not p.begins_with(r + "/"):
		return "%s is not inside %s" % [p, r]
	var cur := r
	for part in p.substr(r.length() + 1).get_base_dir().split("/", false):
		cur = cur.path_join(part)
		if is_link(cur):
			return "%s is a link to another folder: nothing is written or deleted through it" % cur
	return ""


## The subfolders of [param dir] that are no links (hidden ones too with [param hidden]).
static func subfolders(dir: String, hidden: bool = false) -> PackedStringArray:
	var out := PackedStringArray()
	var p := _abs(dir)
	var da := DirAccess.open(p)
	if da == null:
		return out
	da.include_hidden = hidden
	for d in da.get_directories():
		if not da.is_link(p.path_join(d)):
			out.append(d)
	return out


## The links among the entries of [param dir] (hidden ones included).
static func links_in(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	var p := _abs(dir)
	var da := DirAccess.open(p)
	if da == null:
		return out
	da.include_hidden = true
	for n in Array(da.get_files()) + Array(da.get_directories()):
		if da.is_link(p.path_join(n)):
			out.append(n)
	return out


## Removes a file or a link (the link only, never what it points to).
static func remove_file(path: String, root: String = "") -> Error:
	var p := _abs(path)
	if not is_link(p) and not FileAccess.file_exists(p):
		return OK
	if DirAccess.dir_exists_absolute(p) and not is_link(p):
		last_error = "%s is a folder" % p
		return ERR_INVALID_PARAMETER
	var why := refusal(p, root)
	if why != "":
		last_error = why
		return ERR_FILE_NO_PERMISSION
	var err := DirAccess.remove_absolute(p)
	if err != OK:
		last_error = "Cannot remove %s: %s" % [p, error_string(err)]
	return err


## Removes [param path] and everything under it ([param keep_root]: only what is in it). A link, at the top or inside,
## is removed itself and never followed; what is_protected() names is refused.
static func remove_tree(path: String, keep_root: bool = false, root: String = "") -> Error:
	last_error = ""
	var p := _abs(path).simplify_path().rstrip("/")
	if is_protected(p):
		last_error = "Refusing to remove %s" % path
		return ERR_INVALID_PARAMETER
	var why := refusal(p, root)
	if why != "":
		last_error = why
		return ERR_FILE_NO_PERMISSION
	return _remove_tree(p, keep_root)


static func _remove_tree(p: String, keep_root: bool) -> Error:
	if is_link(p):
		return OK if keep_root else _remove_entry(p)
	if not DirAccess.dir_exists_absolute(p):
		return _remove_entry(p) if FileAccess.file_exists(p) else OK
	var err := _empty(p)
	if err == OK and not keep_root:
		err = DirAccess.remove_absolute(p)
		if err != OK:
			last_error = "Cannot remove %s: %s" % [p, error_string(err)]
	return err


static func _remove_entry(p: String) -> Error:
	var err := DirAccess.remove_absolute(p)
	if err != OK:
		last_error = "Cannot remove %s: %s" % [p, error_string(err)]
	return err


static func _empty(dir: String) -> Error:
	var da := DirAccess.open(dir)
	if da == null:
		last_error = "Cannot open %s" % dir
		return ERR_CANT_OPEN
	da.include_hidden = true
	var result := OK
	for f in da.get_files():
		if DirAccess.remove_absolute(dir.path_join(f)) != OK:
			last_error = "Cannot remove %s" % dir.path_join(f)
			result = FAILED
	for d in da.get_directories():
		var sub := dir.path_join(d)
		var err := DirAccess.remove_absolute(sub) if da.is_link(sub) else _remove_tree(sub, false)
		if err != OK:
			result = err
	return result


## Copies [param src] to [param dst] through a temporary file: a link at [param dst] is replaced, never written through.
static func copy_file(src: String, dst: String, root: String = "") -> Error:
	last_error = ""
	var d := _abs(dst)
	var why := refusal(d, root)
	if why != "":
		last_error = why
		return ERR_FILE_NO_PERMISSION
	return _copy_file(_abs(src), d)


static func _copy_file(s: String, d: String) -> Error:
	DirAccess.make_dir_recursive_absolute(d.get_base_dir())
	var tmp := _tmp_for(d)
	var err := DirAccess.copy_absolute(s, tmp)
	if err != OK:
		DirAccess.remove_absolute(tmp)
		last_error = "Cannot copy %s: %s" % [s.get_file(), error_string(err)]
		return err
	return _put(tmp, d)


## Copies the folder [param src] into [param dst] (made when missing). Linked folders inside are left out, a link to a
## file is copied as that file's bytes and a link in the destination is replaced by a real folder or file, so the copy
## holds no link and nothing lands outside it.
static func copy_tree(src: String, dst: String, root: String = "") -> Error:
	last_error = ""
	var d := _abs(dst).simplify_path().rstrip("/")
	var why := refusal(d, root)
	if why != "":
		last_error = why
		return ERR_FILE_NO_PERMISSION
	return _copy_tree(_abs(src), d)


static func _copy_tree(s: String, d: String) -> Error:
	var da := DirAccess.open(s)
	if da == null:
		last_error = "Cannot open %s" % s
		return ERR_CANT_OPEN
	if is_link(d):
		DirAccess.remove_absolute(d)
	DirAccess.make_dir_recursive_absolute(d)
	da.include_hidden = true
	var result := OK
	for f in da.get_files():
		if FileAccess.file_exists(s.path_join(f)):
			var err := _copy_file(s.path_join(f), d.path_join(f))
			if err != OK:
				result = err
	for sub in da.get_directories():
		if not da.is_link(s.path_join(sub)):
			var err := _copy_tree(s.path_join(sub), d.path_join(sub))
			if err != OK:
				result = err
	return result


## Writes [param bytes] to [param path] through a temporary file; a link there is replaced by the new file.
static func write_bytes(path: String, bytes: PackedByteArray, root: String = "") -> Error:
	last_error = ""
	var p := _abs(path)
	var why := refusal(p, root)
	if why != "":
		last_error = why
		return ERR_FILE_NO_PERMISSION
	DirAccess.make_dir_recursive_absolute(p.get_base_dir())
	var tmp := _tmp_for(p)
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		last_error = "Cannot write into %s: %s" % [p.get_base_dir(), error_string(FileAccess.get_open_error())]
		return ERR_FILE_CANT_WRITE
	f.store_buffer(bytes)
	f.close()
	return _put(tmp, p)


static func write_text(path: String, text: String, root: String = "") -> Error:
	return write_bytes(path, text.to_utf8_buffer(), root)


## A PNG of [param image] at [param path] (a link there is replaced).
static func save_png(image: Image, path: String, root: String = "") -> Error:
	if image == null or image.is_empty():
		last_error = "No picture to save"
		return ERR_INVALID_DATA
	return write_bytes(path, image.save_png_to_buffer(), root)


## [param tmp] renamed over [param path]: a rename replaces a link instead of writing into its target.
static func _put(tmp: String, path: String) -> Error:
	var err := DirAccess.rename_absolute(tmp, path)
	if err != OK:
		DirAccess.remove_absolute(tmp)
		last_error = "Cannot write %s: %s" % [path.get_file(), error_string(err)]
	return err


## A dot name beside [param path]: neither app lists a temporary file left behind.
static func _tmp_for(path: String) -> String:
	return path.get_base_dir().path_join(".%s.%08x.tmp" % [path.get_file(), randi() & 0xffffffff])


## The deepest of the app's own folders holding [param p]: BASE/campaigns, BASE (a redirected one too) or user://; "".
static func _root_of(p: String) -> String:
	var best := ""
	for r: String in [CampaignStore.root_dir(), ConfigManager.get_base_dir(), OS.get_user_data_dir()]:
		var a := _abs(r).simplify_path().rstrip("/")
		if a != "" and p.begins_with(a + "/") and a.length() > best.length():
			best = a
	return best


## Whether remove_tree() refuses [param path]: a top-level folder or one directly in it (/home/<user>, /mnt/<disk>), the
## home folder, user://, the project, the project's BASE (not a redirected one) or a folder holding one of them.
static func is_protected(path: String) -> bool:
	var p := _abs(path).simplify_path().rstrip("/")
	if p == "" or p.count("/") < 3:
		return true
	var res := ProjectSettings.globalize_path("res://").simplify_path().rstrip("/")
	var home := OS.get_environment("HOME") if OS.has_environment("HOME") else OS.get_environment("USERPROFILE")
	for k: String in [res, res.get_base_dir(), OS.get_user_data_dir(), home]:
		var a := k.replace("\\", "/").simplify_path().rstrip("/")
		if a != "" and (a == p or a.begins_with(p + "/")):
			return true
	return false


static func _abs(path: String) -> String:
	if path.begins_with("res://") or path.begins_with("user://"):
		return ProjectSettings.globalize_path(path)
	return path
