class_name PortraitFiles
extends RefCounted
## Where an accepted AI token goes: BASE/player_sprites/pc_<slug>_<id4>.png (top level, so both apps list it; git-ignored)
## and the full-size figure as BASE/_characters/<id>/portrait.png; the record keeps {file, token, model, style, cost_usd,
## created, consent} under "portrait". Nothing is written while the files could reach the public repository.

const SPRITES := "player_sprites"
const PORTRAIT := "portrait.png"
const PREFIX := "pc_"
const SLUG_MAX := 24
const LETTERS := {"č": "c", "ć": "c", "š": "s", "ž": "z", "đ": "d", "ä": "a", "ö": "o", "ü": "u", "ß": "ss", "é": "e",
	"è": "e", "á": "a", "à": "a", "í": "i", "ó": "o", "ú": "u", "ñ": "n", "ç": "c"}
## .gitignore lines that keep the tokens out of the repository.
const IGNORE_PATTERNS: PackedStringArray = ["player_sprites/pc_*.png", "player_sprites/pc_*", "pc_*.png", "player_sprites",
	"player_sprites/*"]

const FIGURE_CMD_ENV := "DND_FIGURE_CMD"
static var last_error := ""


## "pc_mira_7f3a.png" for "Mira" (c_7f3a1c9e), else "pc_mira_7f3a1c9e.png", "pc_mira_7f3a1c9e_2.png"…: never a name in
## [param taken] (sprite files characters use or used) nor a file that exists in player_sprites.
static func token_file_name(character_id: String, character_name: String, taken: Array = []) -> String:
	var plain := character_name.to_lower()
	for ch: String in LETTERS:
		plain = plain.replace(ch, LETTERS[ch])
	var slug := CharacterRecord.slug(plain).replace("-", "_").left(SLUG_MAX).trim_suffix("_")
	if slug == "":
		slug = "character"
	var hex := character_id.trim_prefix(CharacterRecord.ID_PREFIX)
	var file := "%s%s_%s.png" % [PREFIX, slug, hex.left(4)]
	var n := 1
	while file in taken or FileAccess.file_exists(sprites_dir().path_join(file)):
		n += 1
		file = "%s%s_%s%s.png" % [PREFIX, slug, hex, "" if n == 2 else "_%d" % (n - 1)]
	return file


## Every sprite file the characters use or used (sprite and sprite_aliases): new pc_ files never take one of them.
static func used_names(records: Array[Dictionary]) -> Array:
	var out := []
	for r in records:
		out.append_array(CharacterRecord.sprite_files(r))
	return out


## The record's AI token file ("" = none): portrait.token, else (earlier records) a pc_ sprite next to a portrait entry.
static func ai_token_file(rec: Dictionary) -> String:
	if not rec.get("portrait") is Dictionary:
		return ""
	var token := Coerce.to_str((rec["portrait"] as Dictionary).get("token"), "")
	if token != "":
		return token
	var sprite := Coerce.to_str(rec.get("sprite"), "")
	return sprite if is_token_file(sprite) else ""


## AI token file -> name of the character it belongs to, for the characters other than [param except_id]: a player's
## likeness, never copied into another character's token.
static func ai_tokens(records: Array[Dictionary], except_id: String = "") -> Dictionary:
	var out := {}
	for r in records:
		var f := ai_token_file(r)
		if f != "" and str(r.get("id", "")) != except_id:
			out[f] = Coerce.to_str(r.get("name"), str(r.get("id", "")))
	return out


static func is_token_file(file: String) -> bool:
	return file.begins_with(PREFIX) and file.get_extension().to_lower() == "png"


static func sprites_dir() -> String:
	return ConfigManager.get_base_dir().path_join(SPRITES)


static func portrait_path(character_id: String) -> String:
	return CharacterStore.root_dir().path_join(character_id).path_join(PORTRAIT)


## Why AI tokens cannot be written here ("" = they can): test runs, a public checkout without the .gitignore rules, or a
## player_sprites folder that is a link to somewhere else.
static func problem() -> String:
	if not CharacterStore.is_enabled():
		return "The character files are off during test runs"
	var p := CharacterStore.privacy_error()
	if p != "":
		return p
	var g := gitignore_problem()
	if g != "":
		return g
	var base := DirAccess.open(ConfigManager.get_base_dir())
	if base != null and base.is_link(SPRITES):
		return "%s is a link to another folder: AI tokens are private and are only written into a real player_sprites folder" % sprites_dir()
	return ""


## Non-empty when BASE is a git checkout whose .gitignore does not ignore player_sprites/pc_*.png.
static func gitignore_problem() -> String:
	var base := ConfigManager.get_base_dir()
	var git := base.path_join(".git")
	if not DirAccess.dir_exists_absolute(git) and not FileAccess.file_exists(git):
		return ""
	for line in FileAccess.get_file_as_string(base.path_join(".gitignore")).split("\n"):
		var l := line.strip_edges().trim_prefix("**/").trim_prefix("/").trim_suffix("/")
		if l in IGNORE_PATTERNS:
			return ""
	return "player_sprites/pc_*.png is not in %s: AI tokens made from photos are not written into a public repository" % base.path_join(".gitignore")


## Writes the token (rim kept, so the outline modes work) as player_sprites/[param file]; the path or "" (last_error).
## A new token gets its 3D figure (see _request_figure); [param site_order] false skips ordering it from the site.
static func write_token(file: String, img: Image, site_order: bool = true, display_name: String = "") -> String:
	if not is_token_file(file) or file.contains("/") or file.contains(".."):
		last_error = "Not an AI token file name: %s" % file
		return ""
	var why := problem()
	if why != "":
		last_error = why
		return ""
	var dir := sprites_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join(file)
	if _write_png(path, img) != OK:
		return ""
	_request_figure(path, site_order, display_name)
	return path


## The DM's own figure maker (DND_FIGURE_CMD, e.g. tools/figures/pc_figure.sh) gets each new token in the background;
## without one, a player signed in to 5e.illegal.audio orders the figure there (SiteFigures).
static func _request_figure(token_path: String, site_order: bool, display_name: String) -> void:
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV):
		return
	var cmd := OS.get_environment(FIGURE_CMD_ENV).strip_edges()
	if cmd != "":
		OS.create_process(cmd, [token_path])
	elif site_order and SiteAccount.signed_in():
		SiteFigures.order(token_path, display_name)


## Makes [param token_path]'s 3D figure now, also again (an interrupted one, one the day's limit stopped): the DM's
## DND_FIGURE_CMD, else the site (SiteFigures). "" = on its way, else why not.
static func make_figure(token_path: String, display_name: String = "") -> String:
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV):
		return "No figures are made while the assets are read-only."
	if not FileAccess.file_exists(token_path):
		return "The token file is gone."
	var cmd := OS.get_environment(FIGURE_CMD_ENV).strip_edges()
	if cmd != "":
		return "" if OS.create_process(cmd, [token_path]) > 0 else "Could not start %s." % cmd
	if not SiteAccount.signed_in():
		return "Sign in to 5e.illegal.audio (🔑 API key in the launcher) to make 3D figures."
	SiteFigures.order(token_path, display_name)
	return ""


## The 3D figures of token [param src_file] (_figures_rigged and _figures) copied as [param dst_file]'s, so a copy of a
## token needs no new figure: the files written ("" in it = one failed; empty = the source has none).
static func copy_figures(src_file: String, dst_file: String) -> PackedStringArray:
	var out := PackedStringArray()
	var base := ConfigManager.get_base_dir()
	for dir in [TokenFigures.RIGGED_DIR, TokenFigures.FIGURES_DIR]:
		var from := base.path_join(dir).path_join("player_sprites").path_join(src_file.get_basename() + "." + TokenFigures.EXT)
		if not FileAccess.file_exists(from):
			continue
		var to := from.get_base_dir().path_join(dst_file.get_basename() + "." + TokenFigures.EXT)
		out.append(to if DirAccess.copy_absolute(from, to) == OK else "")
	return out


## Gives character [param character_id] its own copy of sprite [param src_file] (any token of player_sprites, another
## character's or an AI token): a new pc_ file, the 3D figures, and for an AI token its portrait and a "portrait" entry
## with the source's consent (cost 0, copied_from), so a withdrawal finds the copy too. {ok, error, file, files (written,
## for taking back), portrait ({} = not an AI token)}. Nothing is left behind when not ok.
static func copy_token(src_file: String, character_id: String, character_name: String, records: Array[Dictionary]) -> Dictionary:
	var out := {"ok": false, "error": "", "file": "", "files": PackedStringArray(), "portrait": {}}
	var r := MediaFiles.load_image_file(sprites_dir().path_join(src_file))
	if not r["ok"]:
		out["error"] = "%s cannot be read" % src_file
		return out
	var file := token_file_name(character_id, character_name, used_names(records))
	var owner := {}
	for rec in records:
		if ai_token_file(rec) == src_file:
			owner = rec
	var files := copy_figures(src_file, file)
	files.append(write_token(file, r["image"], files.is_empty(), character_name))
	if not owner.is_empty() and "" not in files:
		var pic := portrait_path(str(owner.get("id", "")))
		var img := MediaFiles.load_image_file(pic) if FileAccess.file_exists(pic) else {"ok": false}
		if img["ok"]:
			files.append(write_portrait(character_id, img["image"]))
		var meta: Dictionary = (owner["portrait"] as Dictionary).duplicate(true)
		meta.merge({"token": file, "cost_usd": 0.0, "created": CharacterStore.now_iso(),
			"copied_from": {"character": str(owner.get("id", "")), "token": src_file}}, true)
		out["portrait"] = meta
	if "" in files:
		remove_files(files)
		out["error"] = "The copy was not saved: %s" % last_error
		return out
	out.merge({"ok": true, "file": file, "files": files}, true)
	return out


## Writes _characters/<id>/portrait.png; the path or "" (last_error).
static func write_portrait(character_id: String, img: Image) -> String:
	if not CharacterRecord.is_valid_id(character_id):
		last_error = "Invalid character id %s" % character_id
		return ""
	var why := problem()
	if why != "":
		last_error = why
		return ""
	var path := portrait_path(character_id)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	return path if _write_png(path, img) == OK else ""


## The record's "portrait" entry; [param token]: the AI token's file.
static func meta(model: String, style: String, cost_usd: float, consent: Dictionary, token: String = "") -> Dictionary:
	return {"file": PORTRAIT, "token": token, "model": model, "style": style, "cost_usd": snappedf(maxf(0.0, cost_usd), 0.0001),
		"created": CharacterStore.now_iso(), "consent": consent.duplicate(true)}


## A copy of [param rec] showing [param sprite] (the old sprite becomes an earlier one, so maps still find the character)
## with [param portrait] as its "portrait" entry.
static func with_token(rec: Dictionary, sprite: String, portrait: Dictionary) -> Dictionary:
	var out := CharacterRecord.with_basics(rec, {"sprite": sprite})
	out["portrait"] = portrait.duplicate(true)
	out["portrait"]["token"] = sprite
	return out


## The sprite that comes back when the AI token goes: the newest earlier sprite whose file is still in player_sprites and
## that no other character in [param records] shows or made from a photo ("" = none).
static func fallback_sprite(rec: Dictionary, records: Array[Dictionary] = []) -> String:
	var ai := ai_token_file(rec)
	var others := ai_tokens(records, str(rec.get("id", "")))
	for r in records:
		if str(r.get("id", "")) != str(rec.get("id", "")):
			others[Coerce.to_str(r.get("sprite"), "")] = true
	var aliases: Array = rec["sprite_aliases"] if rec.get("sprite_aliases") is Array else []
	for i in range(aliases.size() - 1, -1, -1):
		var a := str(aliases[i])
		if a != "" and a != ai and not others.has(a) and FileAccess.file_exists(sprites_dir().path_join(a)):
			return a
	return ""


## Withdrawal after accept, without touching a file: {ok, error, record, remove}. The record shows [param replacement]
## (already in player_sprites), else fallback_sprite(), and loses "portrait"; the AI token's name stays an earlier sprite, so
## party rows and creatures still showing it find the character. [param remove]: the AI token and portrait files, to be
## deleted once the record is written.
static func without_token(rec: Dictionary, replacement: String = "", records: Array[Dictionary] = []) -> Dictionary:
	var out := rec.duplicate(true)
	var ai := ai_token_file(rec)
	var sprite := Coerce.to_str(out.get("sprite"), "")
	var aliases: Array = (out["sprite_aliases"] as Array).duplicate() if out.get("sprite_aliases") is Array else []
	if ai != "" and sprite == ai:
		var back := replacement if replacement != "" else fallback_sprite(rec, records)
		if back == "" or back == ai:
			return {"ok": false, "error": "%s has no earlier token to show again: choose one from player_sprites" % _name(rec),
				"record": rec, "remove": PackedStringArray()}
		aliases.erase(back)
		out["sprite"] = back
	if ai != "" and ai != out["sprite"] and not ai in aliases:
		aliases.append(ai)
	out["sprite_aliases"] = aliases
	out.erase("portrait")
	var remove := PackedStringArray()
	if ai != "":
		remove.append(sprites_dir().path_join(ai))
	remove.append(portrait_path(Coerce.to_str(out.get("id"), "")))
	return {"ok": true, "error": "", "record": out, "remove": remove}


## Keeps an accepted AI token: a new pc_ file (never a name a character uses or used) and the portrait, then the record
## through [param sync] (one log line at a table); a failed write takes the new files back, an earlier AI token goes once
## the new one is in place, and at a table the adventure's party row follows the sprite. [param meta_of]: func(file) ->
## the record's "portrait" entry. {ok, error, code, file, line, warning}.
static func save_token(sync: CharacterSync, character_id: String, token: Image, portrait: Image, meta_of: Callable,
		adventure_dir: String = "") -> Dictionary:
	var live := sync.live_record(character_id)
	var name := Coerce.to_str(live.get("name"), "").strip_edges()
	var file := token_file_name(character_id, name, used_names(CharacterStore.list()))
	var old_ai := ai_token_file(live)
	var old_sprite := Coerce.to_str(live.get("sprite"), "")
	var portrait_file := portrait_path(character_id)
	var old_portrait := FileAccess.get_file_as_bytes(portrait_file) if FileAccess.file_exists(portrait_file) else PackedByteArray()
	var token_path := write_token(file, token, true, name)
	if token_path == "" or write_portrait(character_id, portrait) == "":
		take_back(character_id, token_path, old_portrait)
		return {"ok": false, "error": "The token was not saved: %s" % last_error, "code": ERR_FILE_CANT_WRITE}
	var entry: Dictionary = meta_of.call(file)
	var line := "%s has a new AI token (%s)" % [name if name != "" else character_id, file]
	var err := sync.edit(character_id, func(r: Dictionary) -> Dictionary: return with_token(r, file, entry), line, "edit")
	if err != OK:
		take_back(character_id, token_path, old_portrait)
		return {"ok": false, "error": "The token was not saved: %s" % sync.last_error, "code": err}
	if old_ai != "" and old_ai != file:
		remove_files(PackedStringArray([sprites_dir().path_join(old_ai)]))
	var warning := ""
	# At a table the launcher is not running: V1 drops a party row whose file is gone.
	if sync.encounter != null and rekey_party_row(adventure_dir, old_sprite, file) != OK:
		warning = "The party row stays on %s: %s" % [old_sprite, ConfigManager.last_error]
	return {"ok": true, "error": "", "code": OK, "file": file, "line": line, "warning": warning}


## A save that failed: the new token goes again and an earlier portrait comes back.
static func take_back(character_id: String, token_path: String, old_portrait: PackedByteArray) -> void:
	remove_files(PackedStringArray([token_path]))
	var p := portrait_path(character_id)
	if old_portrait.is_empty():
		remove_files(PackedStringArray([p]))
	elif FileAccess.get_file_as_bytes(p) != old_portrait:
		write_bytes(p, old_portrait)


## Deletes the files of [param paths] that exist; the ones removed.
static func remove_files(paths: PackedStringArray) -> PackedStringArray:
	var removed := PackedStringArray()
	for p in paths:
		if p != "" and FileAccess.file_exists(p) and DirAccess.remove_absolute(p) == OK:
			removed.append(p)
	return removed


## Moves the party row of [param old_file] to [param new_file] in the adventure config of [param dir] (V1 keys the rows by
## sprite file and drops a row whose file is gone); nothing when there is no such row or [param new_file] has one.
static func rekey_party_row(dir: String, old_file: String, new_file: String) -> Error:
	if dir == "" or old_file == "" or new_file == "" or old_file == new_file:
		return OK
	var rows: Variant = ConfigManager.load_adventure(dir).get("player_sprites")
	if typeof(rows) != TYPE_DICTIONARY or not (rows as Dictionary).has(old_file) or (rows as Dictionary).has(new_file):
		return OK
	var out := {}
	for k: Variant in rows:
		out[new_file if str(k) == old_file else str(k)] = rows[k]
	return ConfigManager.update_adventure(dir, {"player_sprites": out})


## Writes [param bytes] to [param path] through a temporary file (a portrait put back after a failed save).
static func write_bytes(path: String, bytes: PackedByteArray) -> Error:
	var tmp := "%s.%08x.tmp" % [path, randi() & 0xffffffff]
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		last_error = "Cannot write %s: %s" % [path, error_string(FileAccess.get_open_error())]
		return ERR_FILE_CANT_WRITE
	f.store_buffer(bytes)
	f.close()
	var err := DirAccess.rename_absolute(tmp, path)
	if err != OK:
		DirAccess.remove_absolute(tmp)
		last_error = "Cannot write %s: %s" % [path, error_string(err)]
	return err


static func _name(rec: Dictionary) -> String:
	var n := Coerce.to_str(rec.get("name"), "").strip_edges()
	return n if n != "" else Coerce.to_str(rec.get("id"), "The character")


static func _write_png(path: String, img: Image) -> Error:
	if img == null or img.is_empty():
		last_error = "No image to write"
		return ERR_INVALID_DATA
	return write_bytes(path, img.save_png_to_buffer())
