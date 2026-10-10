class_name AdventureRoster
extends RefCounted

## The launcher's "add at launch" rows in V1's adventure-config form ("tokens" keyed by token file,
## "player_sprites" keyed by sprite file); hidden rows and unknown sub-keys are kept verbatim. A party row whose sprite
## is a character's shows the character (character_id, name, level, HP, AC): V1's launcher reads the same values.

const TOKEN_DEFAULTS := {"count": 1, "size": 100, "name": "", "hp": 10, "ac": 10, "is_player": false}
const PARTY_DEFAULTS := {"enabled": true, "name": "", "level": 1, "hp": 20, "ac": 12, "size": 100, "familiar": ""}

var rows: Array[Dictionary] = []
## Saved creatures of the selected map folder (read-only view; the launch re-reads the file).
var saved: Array[CreatureState] = []
## Changed since the last to_tokens()/to_player_sprites() (the launcher autosaves).
var dirty: bool = false

var _hidden_tokens: Dictionary = {}  # file -> raw V1 entry (count 0 / unreadable)
var _hidden_sprites: Dictionary = {} # file -> raw V1 entry (enabled false / unreadable)
var _token_order: PackedStringArray = PackedStringArray()
var _sprite_order: PackedStringArray = PackedStringArray()


## Rebuilds the rows from an adventure config; [param scanner] resolves file names to paths.
func load(cfg: Dictionary, scanner: AssetScanner, p_saved: Array[CreatureState]) -> void:
	rows.clear()
	_hidden_tokens.clear()
	_hidden_sprites.clear()
	_token_order.clear()
	_sprite_order.clear()
	saved = p_saved
	dirty = false
	var tokens: Variant = cfg.get("tokens")
	if typeof(tokens) == TYPE_DICTIONARY:
		for key: Variant in tokens:
			var file := str(key)
			_token_order.append(file)
			var entry: Variant = tokens[key]
			if typeof(entry) != TYPE_DICTIONARY or Coerce.to_int((entry as Dictionary).get("count"), 1) <= 0:
				_hidden_tokens[file] = entry
				continue
			rows.append(_token_row(file, entry, scanner))
	var sprites: Variant = cfg.get("player_sprites")
	if typeof(sprites) == TYPE_DICTIONARY:
		for key: Variant in sprites:
			var file := str(key)
			_sprite_order.append(file)
			var entry: Variant = sprites[key]
			if typeof(entry) != TYPE_DICTIONARY or not Coerce.to_bool((entry as Dictionary).get("enabled"), true):
				_hidden_sprites[file] = entry
				continue
			rows.append(_party_row(file, entry, scanner))
	_resolve_saved()


## New saved creatures (another map folder was selected): re-resolves paths and counts.
func set_saved(p_saved: Array[CreatureState], scanner: AssetScanner) -> void:
	saved = p_saved
	for row in rows:
		row["token_path"] = _resolve_path(row["file"], row["kind"], scanner)
		row["art_path"] = art_path_for(row, scanner)
	_resolve_saved()


## Image to show for a row: its token_path when that file exists, else the scanned image of the
## same name (saved creatures may point at a folder that moved).
static func art_path_for(row: Dictionary, scanner: AssetScanner) -> String:
	var p: String = row["token_path"]
	if p != "" and FileAccess.file_exists(p):
		return p
	if scanner != null:
		var t := scanner.find_token(row["file"], "player" if row["kind"] == "party" else "monster")
		if t != null:
			return t.path
	return p


## Adds a monster/token row or raises the Qty of the existing one. Returns the row.
func add_token(t: AssetScanner.TokenInfo, is_player: bool = false) -> Dictionary:
	var existing := find_row(t.filename, "token")
	if not existing.is_empty():
		existing["count"] = maxi(int(existing["count"]), int(existing["saved"])) + 1
		dirty = true
		return existing
	var entry: Dictionary = TOKEN_DEFAULTS.duplicate()
	if _hidden_tokens.has(t.filename) and typeof(_hidden_tokens[t.filename]) == TYPE_DICTIONARY:
		entry = (_hidden_tokens[t.filename] as Dictionary).duplicate(true) # V1 kept its settings at Qty 0
	_hidden_tokens.erase(t.filename)
	entry["count"] = 1
	entry["is_player"] = is_player
	var row := _token_row(t.filename, entry, null)
	row["token_path"] = t.path
	row["art_path"] = t.path
	if row["name"] == "":
		row["name"] = t.name
	_insert_row(row)
	_resolve_saved()
	dirty = true
	return row


## Adds a party row; an empty Dictionary when that sprite is already in the party.
func add_party_member(t: AssetScanner.TokenInfo) -> Dictionary:
	if not find_row(t.filename, "party").is_empty():
		return {}
	var entry: Dictionary = PARTY_DEFAULTS.duplicate()
	if _hidden_sprites.has(t.filename) and typeof(_hidden_sprites[t.filename]) == TYPE_DICTIONARY:
		entry = (_hidden_sprites[t.filename] as Dictionary).duplicate(true)
	_hidden_sprites.erase(t.filename)
	entry["enabled"] = true
	var row := _party_row(t.filename, entry, null)
	row["token_path"] = t.path
	row["art_path"] = t.path
	if row["name"] == "":
		row["name"] = t.name
	rows.append(row)
	_resolve_saved()
	dirty = true
	return row


func remove_row(row: Dictionary) -> void:
	if rows.has(row):
		rows.erase(row)
		dirty = true


func clear() -> void:
	if rows.is_empty():
		return
	rows.clear()
	dirty = true


func find_row(file: String, kind: String) -> Dictionary:
	for row in rows:
		if row["file"] == file and row["kind"] == kind:
			return row
	return {}


func has_party_member(file: String) -> bool:
	return not find_row(file, "party").is_empty()


## Party rows take name, level, HP and AC from the character using their sprite (CharacterStore.find_by_sprite); a
## row still on a character's earlier sprite moves to the current one ([param scanner] finds it). True (and dirty)
## when a row changed.
func apply_characters(records: Array[Dictionary], scanner: AssetScanner = null) -> bool:
	var changed := false
	for row in party_rows():
		var rec := CharacterStore.find_by_sprite(str(row["file"]), records)
		if rec.is_empty():
			row.erase("character_id")
			row.erase("character_sprites")
			continue
		var sprite := Coerce.to_str(rec.get("sprite"), "")
		if scanner != null and sprite != "" and sprite != row["file"]:
			var t := scanner.find_token(sprite, "player")
			if t != null and rekey_party_row(str(row["file"]), t):
				changed = true
		var model := CharacterModel.new(rec)
		var name := Coerce.to_str(rec.get("name"), "").strip_edges()
		var values := {"character_id": str(rec["id"]), "name": name if name != "" else str(row["name"]),
			"level": clampi(model.total_level(), 1, 20), "hp": maxi(1, model.hp_max()), "ac": clampi(model.armor_class(), 0, 30)}
		for k: String in values:
			if row.get(k) != values[k]:
				row[k] = values[k]
				if k != "character_id":
					changed = true
		row["character_sprites"] = Array(CharacterRecord.sprite_files(rec))
	_resolve_saved()
	if changed:
		dirty = true
	return changed


## The party row of [param old_file] moves to a character's new sprite (its settings stay; V1 keys rows by sprite).
func rekey_party_row(old_file: String, t: AssetScanner.TokenInfo) -> bool:
	var row := find_row(old_file, "party")
	if row.is_empty() or not find_row(t.filename, "party").is_empty():
		return false
	row["file"] = t.filename
	row["token_path"] = t.path
	row["art_path"] = t.path
	var i := _sprite_order.find(old_file)
	if i >= 0:
		_sprite_order[i] = t.filename
	_resolve_saved()
	dirty = true
	return true


func token_rows() -> Array[Dictionary]:
	return rows.filter(func(r: Dictionary) -> bool: return r["kind"] == "token")


func party_rows() -> Array[Dictionary]:
	return rows.filter(func(r: Dictionary) -> bool: return r["kind"] == "party")


## Creatures the launch will create on top of the saved ones (familiars included).
func new_count() -> int:
	var n := 0
	var familiars := {} # summon token path -> party rows asking for it
	for row in rows:
		if row["token_path"] == "":
			continue
		n += maxi(0, int(row["count"]) - int(row["saved"]))
		var fam := str(row["familiar"]) if row["kind"] == "party" else ""
		if fam != "":
			familiars[fam] = int(familiars.get(fam, 0)) + 1
	for path: Variant in familiars:
		n += maxi(0, int(familiars[path]) - _saved_using(str(path)))
	return n


## Saved creatures with [param token_path].
func saved_with(token_path: String) -> Array[CreatureState]:
	var out: Array[CreatureState] = []
	for c in saved:
		if c.token_path == token_path:
			out.append(c)
	return out


## One fewer new copy of the monster row [param row] (the row goes at 0); false when every copy is saved.
func remove_one(row: Dictionary) -> bool:
	var n := int(row["count"])
	if n <= int(row["saved"]):
		return false
	if n <= 1:
		remove_row(row)
	else:
		row["count"] = n - 1
		dirty = true
	return true


func _saved_using(token_path: String) -> int:
	var n := 0
	for c in saved:
		if c.token_path == token_path:
			n += 1
	return n


## Rows without a token image (shown, but not launched).
func missing_art_rows() -> Array[Dictionary]:
	return rows.filter(func(r: Dictionary) -> bool: return r["token_path"] == "")


## Rows for Session.start_encounter (RosterMerge): a size is passed only when the DM picked it
## now or no saved creature uses the token, so saved creatures keep their own scale otherwise.
func launch_rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row in token_rows():
		if row["token_path"] == "":
			continue
		var r := {"token_path": row["token_path"], "count": maxi(int(row["count"]), int(row["saved"])),
			"name": str(row["name"]), "hp": int(row["hp"]), "ac": int(row["ac"]), "is_player": bool(row["is_player"])}
		if bool(row["size_set"]) or int(row["saved"]) == 0:
			r["size"] = int(row["size"])
		out.append(r)
	return out


func launch_party() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row in party_rows():
		if row["token_path"] == "":
			continue
		var r := {"token_path": row["token_path"], "enabled": true, "name": str(row["name"]), "hp": int(row["hp"]),
			"ac": int(row["ac"]), "level": int(row["level"]), "familiar": str(row["familiar"])}
		if bool(row["size_set"]) or int(row["saved"]) == 0:
			r["size"] = int(row["size"])
		out.append(r)
	return out


## V1 "tokens": {file: {count, size, name, hp, ac, is_player}} (+ hidden entries verbatim).
func to_tokens() -> Dictionary:
	var out := {}
	for file in _token_order: # keep the file's order for rows that were already there
		var row := find_row(file, "token")
		if not row.is_empty():
			out[file] = _token_entry(row)
		elif _hidden_tokens.has(file):
			out[file] = _hidden_tokens[file]
	for row in token_rows():
		if not out.has(row["file"]):
			out[row["file"]] = _token_entry(row)
	for file: Variant in _hidden_tokens:
		if not out.has(file):
			out[file] = _hidden_tokens[file]
	return out


## V1 "player_sprites": {file: {enabled, name, level, hp, ac, size, familiar}}.
func to_player_sprites() -> Dictionary:
	var out := {}
	for file in _sprite_order:
		var row := find_row(file, "party")
		if not row.is_empty():
			out[file] = _party_entry(row)
		elif _hidden_sprites.has(file):
			out[file] = _hidden_sprites[file]
	for row in party_rows():
		if not out.has(row["file"]):
			out[row["file"]] = _party_entry(row)
	for file: Variant in _hidden_sprites:
		if not out.has(file):
			out[file] = _hidden_sprites[file]
	return out


func saved_names() -> PackedStringArray:
	var out := PackedStringArray()
	for c in saved:
		out.append(c.name)
	return out


func _token_row(file: String, entry: Dictionary, scanner: AssetScanner) -> Dictionary:
	var row := {"kind": "token", "file": file, "token_path": "", "art_path": "", "saved": 0, "size_set": false, "level": 1, "familiar": ""}
	row["count"] = maxi(1, Coerce.to_int(entry.get("count"), 1))
	row["size"] = clampi(Coerce.to_int(entry.get("size"), 100), 20, 400)
	row["name"] = Coerce.to_str(entry.get("name"), "")
	row["hp"] = maxi(1, Coerce.to_int(entry.get("hp"), 10))
	row["ac"] = clampi(Coerce.to_int(entry.get("ac"), 10), 0, 30)
	row["is_player"] = Coerce.to_bool(entry.get("is_player"), false)
	row["extra"] = _extras(entry, TOKEN_DEFAULTS)
	if row["name"] == "":
		row["name"] = NameUtils.extract_creature_name(file)
	if scanner != null:
		row["token_path"] = _resolve_path(file, "token", scanner)
		row["art_path"] = art_path_for(row, scanner)
	return row


func _party_row(file: String, entry: Dictionary, scanner: AssetScanner) -> Dictionary:
	var row := {"kind": "party", "file": file, "token_path": "", "art_path": "", "saved": 0, "size_set": false, "count": 1, "is_player": true}
	row["name"] = Coerce.to_str(entry.get("name"), "")
	row["level"] = clampi(Coerce.to_int(entry.get("level"), 1), 1, 20)
	row["hp"] = maxi(1, Coerce.to_int(entry.get("hp"), 20))
	row["ac"] = clampi(Coerce.to_int(entry.get("ac"), 12), 0, 30)
	row["size"] = clampi(Coerce.to_int(entry.get("size"), 100), 20, 400)
	row["familiar"] = Coerce.to_str(entry.get("familiar"), "")
	row["extra"] = _extras(entry, PARTY_DEFAULTS)
	if row["name"] == "":
		row["name"] = NameUtils.extract_creature_name(file)
	if scanner != null:
		row["token_path"] = _resolve_path(file, "party", scanner)
		row["art_path"] = art_path_for(row, scanner)
	return row


func _token_entry(row: Dictionary) -> Dictionary:
	var e := {"count": int(row["count"]), "size": int(row["size"]), "name": str(row["name"]), "hp": int(row["hp"]),
		"ac": int(row["ac"]), "is_player": bool(row["is_player"])}
	for k: Variant in row["extra"]:
		e[k] = row["extra"][k]
	return e


func _party_entry(row: Dictionary) -> Dictionary:
	var e := {"enabled": true, "name": str(row["name"]), "level": int(row["level"]), "hp": int(row["hp"]),
		"ac": int(row["ac"]), "size": int(row["size"]), "familiar": str(row["familiar"])}
	for k: Variant in row["extra"]:
		e[k] = row["extra"][k]
	return e


static func _extras(entry: Dictionary, known: Dictionary) -> Dictionary:
	var out := {}
	for k: Variant in entry:
		if not known.has(k):
			out[k] = Coerce.deep_copy(entry[k])
	return out


func _insert_row(row: Dictionary) -> void:
	var i := rows.size()
	for j in rows.size(): # monster rows stay before the party
		if rows[j]["kind"] == "party":
			i = j
			break
	rows.insert(i, row)


## The saved creatures' own path wins (they are what the launch reuses), then the scanned image.
func _resolve_path(file: String, kind: String, scanner: AssetScanner) -> String:
	for c in saved:
		if c.token_path.get_file() == file:
			return c.token_path
	if scanner == null:
		return ""
	var t := scanner.find_token(file, "player" if kind == "party" else "monster")
	return t.path if t != null else ""


## A character's row counts the creature the launch will reuse (CharacterLink.match), whatever its token.
func _resolve_saved() -> void:
	for row in rows:
		if row.has("character_id") and row.has("character_sprites"):
			var rec := {"id": row["character_id"], "sprite": row["file"], "sprite_aliases": row["character_sprites"]}
			row["saved"] = CharacterLink.match(saved, [rec] as Array[Dictionary]).size()
		else:
			row["saved"] = _saved_using(row["token_path"]) if row["token_path"] != "" else 0
