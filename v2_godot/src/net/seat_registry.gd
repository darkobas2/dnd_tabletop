class_name SeatRegistry
extends RefCounted

## Player seats (ROADMAP §6.2): one per character with its join token, kept in user://player_seats.json (0600).

signal changed()
## The file could not be read or written; [param message] says what it means for the links.
signal failed(message: String)

const FORMAT := "v2-seats/1"
const DEFAULT_PATH := "user://player_seats.json"
const TOKEN_BYTES := 16
const TOKEN_LENGTH := 22
const DEFAULT_MAX_DEVICES := 2
const MAX_LABEL := 40
## Owner read/write only.
const PRIVATE_MODE := FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER

var path := DEFAULT_PATH
var last_error := ""

var _seats: Array[Dictionary] = []
var _by_hash := {}   # sha256(token) -> seat id
## The shared table device's link ("" until first asked for): it plays whichever character's turn it is.
var _table_token := ""
var _loaded := false


## Reads the file (an unreadable one is kept as .corrupt-<unix> and the registry starts empty).
func load_file() -> Error:
	_seats.clear()
	_by_hash.clear()
	_table_token = ""
	_loaded = true
	var abs_path := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(abs_path):
		return OK
	FileAccess.set_unix_permissions(abs_path, PRIVATE_MODE)
	var json := JSON.new()
	var data: Variant = json.data if json.parse(FileAccess.get_file_as_string(abs_path)) == OK else null
	if typeof(data) != TYPE_DICTIONARY or typeof((data as Dictionary).get("seats")) != TYPE_ARRAY:
		var keep := "%s.corrupt-%d" % [abs_path, int(Time.get_unix_time_from_system())]
		DirAccess.rename_absolute(abs_path, keep)
		FileAccess.set_unix_permissions(keep, PRIVATE_MODE)
		last_error = "%s could not be read; it was kept as %s and every phone needs a new link" % [abs_path, keep.get_file()]
		push_warning("SeatRegistry: " + last_error)
		failed.emit("The player links could not be read, so every phone needs a new link (the old file was kept as %s)." % keep.get_file())
		return ERR_FILE_CORRUPT
	var tt := str((data as Dictionary).get("table_token", ""))
	_table_token = tt if is_token_shaped(tt) else ""
	for v: Variant in data["seats"]:
		if typeof(v) != TYPE_DICTIONARY:
			continue
		var s := _clean(v)
		if s.is_empty() or not seat_for_character(str(s["character_id"])).is_empty() or not get_seat(str(s["id"])).is_empty():
			continue
		_seats.append(s)
		_by_hash[str(s["token"]).sha256_text()] = s["id"]
	return OK


func ensure_loaded() -> void:
	if not _loaded:
		load_file()


func save() -> Error:
	var out: Array = []
	for s in _seats:
		out.append(s.duplicate(true))
	var data := {"format": FORMAT, "seats": out}
	if _table_token != "":
		data["table_token"] = _table_token
	var err := _write_private(ProjectSettings.globalize_path(path), JSON.stringify(data, "\t"))
	if err != OK:
		push_warning("SeatRegistry: " + last_error)
		failed.emit("The player links could not be saved (%s); links handed out now stop working when the app restarts." % last_error)
	return err


## Copies of every seat, in creation order.
func list() -> Array[Dictionary]:
	ensure_loaded()
	var out: Array[Dictionary] = []
	for s in _seats:
		out.append(s.duplicate(true))
	return out


func size() -> int:
	ensure_loaded()
	return _seats.size()


## A copy ({} when unknown).
func get_seat(id: String) -> Dictionary:
	var s := _find(id)
	return s.duplicate(true) if not s.is_empty() else {}


func seat_for_character(character_id: String) -> Dictionary:
	for s in _seats:
		if s["character_id"] == character_id:
			return s.duplicate(true)
	return {}


## The character's seat, created (and saved) when it has none; a new seat's player label is [param player] (the
## character's player).
func ensure(character_id: String, display_name: String = "", player: String = "") -> Dictionary:
	ensure_loaded()
	if character_id == "":
		return {}
	for s in _seats:
		if s["character_id"] == character_id:
			if display_name != "" and s["name"] != display_name:
				s["name"] = display_name
				save()
			return s.duplicate(true)
	var now := _now()
	var s := {"id": _new_id(), "character_id": character_id, "name": display_name,
		"player_label": clean_text(player, MAX_LABEL), "token": new_token(), "created": now, "rotated": now, "policy": {},
		"max_devices": DEFAULT_MAX_DEVICES, "locked": false, "paired": false, "last_seen": ""}
	_seats.append(s)
	_by_hash[str(s["token"]).sha256_text()] = s["id"]
	save()
	changed.emit()
	return s.duplicate(true)


## The seat whose token this is ({} when unknown or revoked).
func find_by_token(token: String) -> Dictionary:
	ensure_loaded()
	if not is_token_shaped(token):
		return {}
	var id: Variant = _by_hash.get(token.sha256_text())
	if id == null:
		return {}
	var s := _find(str(id))
	if s.is_empty() or not Crypto.new().constant_time_compare(str(s["token"]).to_utf8_buffer(), token.to_utf8_buffer()):
		return {}
	return s.duplicate(true)


## The shared table device's token, made (and saved) the first time.
func table_token() -> String:
	ensure_loaded()
	if _table_token == "":
		_table_token = new_token()
		save()
		changed.emit()
	return _table_token


func is_table_token(token: String) -> bool:
	ensure_loaded()
	return _table_token != "" and is_token_shaped(token) \
		and Crypto.new().constant_time_compare(_table_token.to_utf8_buffer(), token.to_utf8_buffer())


## A new table link; the old one stops working.
func rotate_table() -> String:
	ensure_loaded()
	_table_token = new_token()
	save()
	changed.emit()
	return _table_token


## Re-pair: a new token; the old link stops working. Returns the new token ("" for an unknown seat).
func rotate(id: String) -> String:
	var s := _find(id)
	if s.is_empty():
		return ""
	_by_hash.erase(str(s["token"]).sha256_text())
	s["token"] = new_token()
	s["rotated"] = _now()
	s["paired"] = false
	_by_hash[str(s["token"]).sha256_text()] = id
	save()
	changed.emit()
	return s["token"]


func remove(id: String) -> bool:
	var s := _find(id)
	if s.is_empty():
		return false
	_by_hash.erase(str(s["token"]).sha256_text())
	_seats.erase(s)
	save()
	changed.emit()
	return true


func set_label(id: String, label: String) -> void:
	_update(id, "player_label", clean_text(label, MAX_LABEL))


func set_max_devices(id: String, n: int) -> void:
	_update(id, "max_devices", clampi(n, 1, 2))


func set_locked(id: String, on: bool) -> void:
	_update(id, "locked", on)


## What the seat's phone may change by itself (PlayerPolicy); [param mode] "" = back to the default.
func set_policy(id: String, key: String, mode: String) -> void:
	var s := _find(id)
	if s.is_empty() or not PlayerPolicy.DEFAULTS.has(key) or (mode != "" and not PlayerPolicy.is_valid(key, mode)):
		return
	var p := PlayerPolicy.of(s)
	p[key] = mode if mode != "" else PlayerPolicy.DEFAULTS[key]
	_update(id, "policy", PlayerPolicy.stored(p))


## A device joined: the link is in use ("paired" until the next re-pair) and last seen now.
func note_joined(id: String) -> void:
	var s := _find(id)
	if s.is_empty():
		return
	s["paired"] = true
	s["last_seen"] = _now()
	save()
	changed.emit()


func note_left(id: String) -> void:
	_update(id, "last_seen", _now())


## 22 characters of base64url (128 bits).
static func new_token() -> String:
	return Marshalls.raw_to_base64(Crypto.new().generate_random_bytes(TOKEN_BYTES)).replace("+", "-").replace("/", "_").replace("=", "")


static func is_token_shaped(token: String) -> bool:
	if token.length() != TOKEN_LENGTH:
		return false
	for i in token.length():
		var u := token.unicode_at(i)
		var ok := (u >= 48 and u <= 57) or (u >= 65 and u <= 90) or (u >= 97 and u <= 122) or u == 45 or u == 95
		if not ok:
			return false
	return true


## Printable text without control characters, at most [param limit] characters.
static func clean_text(text: String, limit: int) -> String:
	var out := ""
	for ch in text.strip_edges():
		if ch.unicode_at(0) >= 32 and ch.unicode_at(0) != 127:
			out += ch
	return out.left(limit).strip_edges()


func _find(id: String) -> Dictionary:
	ensure_loaded()
	for s in _seats:
		if s["id"] == id:
			return s
	return {}


func _update(id: String, key: String, value: Variant) -> void:
	var s := _find(id)
	if s.is_empty() or (typeof(s.get(key)) == typeof(value) and s.get(key) == value):
		return
	s[key] = value
	save()
	changed.emit()


func _new_id() -> String:
	var crypto := Crypto.new()
	while true:
		var id := "s_" + crypto.generate_random_bytes(3).hex_encode()
		if _find(id).is_empty():
			return id
	return ""


## A seat as read from the file, or {} when it is unusable.
static func _clean(v: Dictionary) -> Dictionary:
	var id := str(v.get("id", ""))
	var cid := str(v.get("character_id", ""))
	var token := str(v.get("token", ""))
	if not id.begins_with("s_") or cid == "" or not is_token_shaped(token):
		return {}
	return {"id": id, "character_id": cid, "name": clean_text(str(v.get("name", "")), 80),
		"player_label": clean_text(str(v.get("player_label", "")), MAX_LABEL), "token": token,
		"created": str(v.get("created", "")), "rotated": str(v.get("rotated", "")),
		"policy": v.get("policy") if typeof(v.get("policy")) == TYPE_DICTIONARY else {},
		"max_devices": clampi(Coerce.to_int(v.get("max_devices"), DEFAULT_MAX_DEVICES), 1, 2),
		"locked": Coerce.to_bool(v.get("locked"), false), "paired": Coerce.to_bool(v.get("paired"), false),
		"last_seen": str(v.get("last_seen", ""))}


## Atomic write of a file only its owner may read: the temporary file is made private before any byte is written.
func _write_private(abs_path: String, text: String) -> Error:
	var dir := abs_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var tmp := "%s.%d.tmp" % [abs_path, OS.get_process_id()]
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		last_error = "Cannot write %s: %s" % [tmp, error_string(FileAccess.get_open_error())]
		return ERR_FILE_CANT_WRITE
	FileAccess.set_unix_permissions(tmp, PRIVATE_MODE)
	var ok := f.store_string(text)
	f.close()
	if not ok:
		DirAccess.remove_absolute(tmp)
		last_error = "Writing %s failed" % tmp
		return ERR_FILE_CANT_WRITE
	var err := DirAccess.rename_absolute(tmp, abs_path)
	if err != OK:
		DirAccess.remove_absolute(tmp)
		last_error = "Cannot replace %s: %s" % [abs_path, error_string(err)]
		return err
	return OK


static func _now() -> String:
	return Time.get_datetime_string_from_system(true) + "Z"
