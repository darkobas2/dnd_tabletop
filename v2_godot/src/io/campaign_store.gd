class_name CampaignStore
extends RefCounted

## BASE/campaigns (ROADMAP §8, git-ignored): campaign.json, progress.json and encounter.json, written atomically with
## backups, never while campaigns/ is not git-ignored; campaigns/config.json holds V1 keys only.

const FOLDER := "campaigns"
const CAMPAIGN_FILE := "campaign.json"
const PROGRESS_FILE := "progress.json"
const ENCOUNTER_FILE := "encounter.json"
const CAMPAIGN_PREFIX := "v2-campaign/"
const ENCOUNTER_PREFIX := "v2-encounter/"
const PROGRESS_PREFIX := "v2-progress/"
const VERSION := 1
const RULESETS: PackedStringArray = ["srd-5.2.1", "srd-5.1"]
const ADVANCEMENTS: PackedStringArray = ["milestone", "xp"]
const SOURCE_KINDS: PackedStringArray = ["map-pack", "owned-book", "owned-pdf", "homebrew"]
const RIGHTS: PackedStringArray = ["third-party-private", "own", "cc-by", "ai"]
## Maps from books and packs the DM owns: never uploaded to Google (Veo, AI edits).
const PRIVATE_RIGHTS := "third-party-private"
const STATUSES: PackedStringArray = ["unvisited", "ready", "in_progress", "cleared", "skipped"]
## encounter.json "kind": a map encounter (the default) or a scene without a battle map (travel, talk, roleplay) that
## runs on the 2D table over its picture.
const KIND_ENCOUNTER := "encounter"
const KIND_SCENE := "scene"
## A new scene's backdrop: a plain picture of this size, on a placeholder grid of SCENE_GRID cells.
const SCENE_SIZE := Vector2i(1600, 900)
const SCENE_GRID := Vector2i(16, 9)
## Reserved for session notes; never a chapter.
const SESSIONS_FOLDER := "sessions"
## Seconds between two routine backups of one file (destructive actions always back up first).
const BACKUP_INTERVAL := 600
const NAME_MAX := 60

static var last_error: String = ""
static var _backed_up: Dictionary = {} # abs path -> unix time of the last routine backup
static var _git_cache: Dictionary = {}


static func root_dir() -> String:
	return ConfigManager.get_base_dir().path_join(FOLDER)


## Off while a test run protects the real asset tree (DND_ASSETS_READONLY, no redirected base).
static func is_enabled() -> bool:
	return ConfigManager.base_dir_override != "" or not OS.has_environment(ConfigManager.ASSETS_READONLY_ENV)


static func is_campaign_path(path: String) -> bool:
	return ConfigManager.absolute_path(path).begins_with(root_dir() + "/")


## Non-empty when BASE is a git checkout that does not ignore campaigns/ (the repository is public).
static func privacy_error() -> String:
	var base := ConfigManager.get_base_dir()
	var git := base.path_join(".git")
	if not DirAccess.dir_exists_absolute(git) and not FileAccess.file_exists(git):
		return ""
	if git_ignores(base, FOLDER):
		return ""
	return "%s/ is not in %s: campaign maps and notes are not written to a public repository" % [FOLDER, base.path_join(".gitignore")]


## Whether git keeps the files the store writes under [param folder] out of the checkout at [param base]: git
## check-ignore on one path of each kind when git can read the checkout, else gitignore_covers(). Cached until the
## ignore files change.
static func git_ignores(base: String, folder: String) -> bool:
	var key := "%s|%s|%s|%s" % [base, folder, FileAccess.get_file_as_string(base.path_join(".gitignore")),
		FileAccess.get_file_as_string(base.path_join(".git/info/exclude"))]
	if _git_cache.get("key") == key:
		return _git_cache["covered"]
	var covered := gitignore_covers(base, folder)
	var asked := _git_check_ignore(base, folder)
	if asked >= 0:
		covered = asked == 1
	_git_cache = {"key": key, "covered": covered}
	return covered


## 1 when git ignores every sample path, 0 when one is not ignored, -1 when git cannot tell (not installed, no checkout).
static func _git_check_ignore(base: String, folder: String) -> int:
	for rel in ["config.json", "c/campaign.json", "c/ch/e/encounter.json", "c/ch/e/config.json", "c/ch/e/map.jpg"]:
		var output := []
		var code := OS.execute("git", ["--git-dir=" + base.path_join(".git"), "--work-tree=" + base, "-C", base,
			"check-ignore", "-q", folder.path_join(rel)], output, true)
		if code == 1:
			return 0
		if code != 0:
			return -1
	return 1


## [param base]/.gitignore ignores the top-level [param folder] ("campaigns", "campaigns/", "/campaigns/**", …) and no
## rule can re-include a file inside it: one naming a path in it, or (when only its contents are ignored) one matching
## names at any depth ("!*.json").
static func gitignore_covers(base: String, folder: String) -> bool:
	var dir_rule := false
	var contents_rule := false
	var inside := false
	var anywhere := false
	for line in FileAccess.get_file_as_string(base.path_join(".gitignore")).split("\n"):
		var l := line.strip_edges()
		if l == "" or l.begins_with("#"):
			continue
		var negated := l.begins_with("!")
		l = l.trim_prefix("!")
		var any_depth := l.begins_with("**/") or not l.trim_suffix("/").contains("/") # no slash before the end
		var bare := l.trim_prefix("**/").trim_prefix("/").trim_suffix("/")
		if not negated:
			if bare == folder:
				dir_rule = true
			elif bare in [folder + "/*", folder + "/**", folder + "/**/*"]:
				contents_rule = true
		elif bare == folder or (any_depth and folder.match(bare)):
			dir_rule = false # git re-includes the folder itself
		elif bare.get_slice("/", 0) == folder:
			inside = true
		elif any_depth or "*?[".contains(bare.left(1)):
			anywhere = true
	# Files in an ignored folder cannot be re-included; in a folder whose contents only are ignored they can.
	return (dir_rule or contents_rule) and not inside and (dir_rule or not anywhere)


## "" when campaigns may be written, else why not.
static func writable_error() -> String:
	if not is_enabled():
		return "The campaign store is off during test runs"
	return privacy_error()


## A folder or file name from [param text]: no path separators or characters other systems refuse, no leading dot or
## underscore (both apps' scanners skip those), at most NAME_MAX characters.
static func safe_name(text: String) -> String:
	var out := ""
	for ch in text.strip_edges():
		out += " " if "/\\:*?\"<>|".contains(ch) or ch.unicode_at(0) < 32 else ch
	out = " ".join(out.split(" ", false)).strip_edges()
	while out.begins_with(".") or out.begins_with("_"):
		out = out.substr(1).strip_edges()
	if out.length() > NAME_MAX:
		out = out.left(NAME_MAX).strip_edges()
	return out


## "NN Title".
static func numbered_folder(n: int, title: String) -> String:
	var t := safe_name(title)
	return "%02d %s" % [n, t] if t != "" else "%02d" % n


## The leading number of a "NN Title" folder; -1 without one.
static func folder_number(folder: String) -> int:
	var head := folder.get_slice(" ", 0)
	return head.to_int() if head.is_valid_int() else -1


## The title part of a "NN Title" folder.
static func folder_title(folder: String) -> String:
	return folder.substr(folder.find(" ") + 1).strip_edges() if folder_number(folder) >= 0 and folder.contains(" ") else folder


## [param wanted] or "<wanted> (2)", … : a name no entry of [param dir] uses.
static func unique_child(dir: String, wanted: String) -> String:
	var name := wanted if wanted != "" else "Untitled"
	var n := 2
	while DirAccess.dir_exists_absolute(dir.path_join(name)) or FileAccess.file_exists(dir.path_join(name)):
		name = "%s (%d)" % [wanted, n]
		n += 1
	return name


## Chapter / encounter key in progress.json.
static func encounter_id(chapter_folder: String, encounter_folder: String) -> String:
	return chapter_folder + "/" + encounter_folder


static func now_iso() -> String:
	return Time.get_datetime_string_from_system(true) + "Z"


## 1 without "format", N for "<prefix>N", -1 for another kind of file.
static func version_of(data: Dictionary, prefix: String) -> int:
	if not data.has("format"):
		return VERSION
	var f := Coerce.to_str(data.get("format"), "")
	if not f.begins_with(prefix):
		return -1
	var n := f.substr(prefix.length())
	return n.to_int() if n.is_valid_int() and n.to_int() > 0 else -1


static func new_manifest(fields: Dictionary = {}) -> Dictionary:
	var m := {"format": CAMPAIGN_PREFIX + str(VERSION), "code": "", "title": "", "private": true,
		"ruleset": RulesDB.DEFAULT_RULESET, "source": {"kind": "map-pack", "product": ""}, "advancement": "milestone",
		"party": [], "chapters": [], "created": now_iso()}
	for k: Variant in fields:
		m[str(k)] = Coerce.deep_copy(fields[k])
	if not Coerce.to_str(m.get("ruleset"), "") in RULESETS:
		m["ruleset"] = RulesDB.DEFAULT_RULESET
	if not Coerce.to_str(m.get("advancement"), "") in ADVANCEMENTS:
		m["advancement"] = "milestone"
	return m


static func new_progress() -> Dictionary:
	return {"format": PROGRESS_PREFIX + str(VERSION), "current": "", "encounters": {}, "sessions": [], "quests": [],
		"npcs": [], "flags": {}, "calendar": {}, "loot": []}


static func new_encounter(fields: Dictionary = {}) -> Dictionary:
	var e := {"format": ENCOUNTER_PREFIX + str(VERSION), "title": "", "map": "", "player_map": "", "variants": [],
		"feet_per_square": GridGeometry.FEET_PER_CELL, "rights": PRIVATE_RIGHTS, "map_source": {}, "creatures": [],
		"read_aloud": [], "notes": "", "xp": 0, "next": []}
	for k: Variant in fields:
		e[str(k)] = Coerce.deep_copy(fields[k])
	return e


## {ok, exists, data, error, read_only (a newer format), transient (mid-write), foreign}; a missing campaign.json gives
## the defaults with the folder's name as the title (a folder made by hand is a campaign too).
static func load_campaign(dir: String) -> Dictionary:
	return _read(dir.path_join(CAMPAIGN_FILE), CAMPAIGN_PREFIX, new_manifest({"title": dir.get_file(), "created": ""}))


static func load_progress(dir: String) -> Dictionary:
	return _read(dir.path_join(PROGRESS_FILE), PROGRESS_PREFIX, new_progress())


static func load_encounter(enc_dir: String) -> Dictionary:
	return _read(enc_dir.path_join(ENCOUNTER_FILE), ENCOUNTER_PREFIX,
		new_encounter({"title": folder_title(enc_dir.get_file())}))


## Read-modify-write of campaign.json; [param change] gets a copy and returns the new manifest (unchanged: no write).
## ERR_UNAUTHORIZED (not git-ignored), ERR_UNAVAILABLE (store off, newer format), ERR_BUSY (mid-write),
## ERR_FILE_CORRUPT (unreadable: never overwritten), ERR_FILE_UNRECOGNIZED (another kind of file).
static func modify_campaign(dir: String, change: Callable) -> Error:
	return _modify(dir.path_join(CAMPAIGN_FILE), CAMPAIGN_PREFIX,
		new_manifest({"title": dir.get_file()}), change)


static func modify_progress(dir: String, change: Callable) -> Error:
	return _modify(dir.path_join(PROGRESS_FILE), PROGRESS_PREFIX, new_progress(), change)


static func modify_encounter(enc_dir: String, change: Callable) -> Error:
	return _modify(enc_dir.path_join(ENCOUNTER_FILE), ENCOUNTER_PREFIX,
		new_encounter({"title": folder_title(enc_dir.get_file())}), change)


## Top-level keys of encounter.json replaced (null removes).
static func update_encounter(enc_dir: String, patch: Dictionary) -> Error:
	return modify_encounter(enc_dir, func(e: Dictionary) -> Dictionary: return _patched(e, patch))


static func update_campaign(dir: String, patch: Dictionary) -> Error:
	return modify_campaign(dir, func(m: Dictionary) -> Dictionary: return _patched(m, patch))


## Merges [param patch] into progress.encounters[id] (null removes a key).
static func update_encounter_progress(dir: String, id: String, patch: Dictionary) -> Error:
	return modify_progress(dir, func(p: Dictionary) -> Dictionary:
		var all: Dictionary = p["encounters"] if typeof(p.get("encounters")) == TYPE_DICTIONARY else {}
		var e: Dictionary = all[id] if typeof(all.get(id)) == TYPE_DICTIONARY else {}
		all[id] = _patched(e, patch)
		p["encounters"] = all
		return p)


static func status_of(progress: Dictionary, id: String) -> String:
	var e := progress_entry_of(progress, id)
	var s := Coerce.to_str(e.get("status"), "unvisited")
	return s if s in STATUSES else "unvisited"


## progress.json's entry of encounter [param id] ({} when none).
static func progress_entry_of(progress: Dictionary, id: String) -> Dictionary:
	var all: Variant = progress.get("encounters")
	if typeof(all) != TYPE_DICTIONARY or typeof((all as Dictionary).get(id)) != TYPE_DICTIONARY:
		return {}
	return (all as Dictionary)[id]


## A new campaign folder with campaign.json and progress.json; the folder's path, "" on failure (last_error).
static func create_campaign(fields: Dictionary) -> String:
	if not _writable():
		return ""
	var title := Coerce.to_str(fields.get("title"), "").strip_edges()
	var m := new_manifest(fields)
	m["title"] = title if title != "" else "New campaign"
	var name := safe_name(str(m["title"]))
	var dir := root_dir().path_join(unique_child(root_dir(), name if name != "" else "Campaign"))
	var err := DirAccess.make_dir_recursive_absolute(dir)
	if err == OK:
		err = ConfigManager.write_json_atomic(dir.path_join(CAMPAIGN_FILE), m)
	if err == OK:
		err = ConfigManager.write_json_atomic(dir.path_join(PROGRESS_FILE), new_progress())
	if err != OK:
		last_error = ConfigManager.last_error if ConfigManager.last_error != "" else error_string(err)
		return ""
	return dir


## A new "NN Title" chapter folder listed in campaign.json (NN = [param number] when no chapter has it yet, else the next
## one); its folder name, "" on failure.
static func add_chapter(dir: String, title: String, number: int = -1) -> String:
	if not _writable():
		return ""
	var n := _number_for(dir, true, number)
	var t := title.strip_edges() if title.strip_edges() != "" else "Chapter %d" % n
	var folder := unique_child(dir, numbered_folder(n, t))
	var err := DirAccess.make_dir_recursive_absolute(dir.path_join(folder))
	if err == OK:
		err = modify_campaign(dir, func(m: Dictionary) -> Dictionary:
			var chapters: Array = m["chapters"] if typeof(m.get("chapters")) == TYPE_ARRAY else []
			chapters.append({"id": _chapter_id(chapters), "title": t, "folder": folder, "encounters": []})
			m["chapters"] = chapters
			return m)
	if err != OK:
		if last_error == "":
			last_error = error_string(err)
		return ""
	return folder


## A new "NN Title" encounter folder in [param chapter_folder] with its encounter.json ([param fields] added), listed
## in campaign.json; the folder's path, "" on failure.
static func add_encounter(dir: String, chapter_folder: String, title: String, fields: Dictionary = {},
		number: int = -1, before: String = "") -> String:
	if not _writable():
		return ""
	var chapter_dir := dir.path_join(chapter_folder)
	var n := _number_for(chapter_dir, false, number)
	var t := title.strip_edges() if title.strip_edges() != "" else "Encounter %d" % n
	var folder := unique_child(chapter_dir, numbered_folder(n, t))
	var enc_dir := chapter_dir.path_join(folder)
	var err := DirAccess.make_dir_recursive_absolute(enc_dir)
	if err == OK:
		var data := new_encounter(fields)
		data["title"] = t
		err = ConfigManager.write_json_atomic(enc_dir.path_join(ENCOUNTER_FILE), data)
		if err != OK:
			last_error = ConfigManager.last_error
	if err == OK:
		err = list_encounter(dir, chapter_folder, folder, before)
	if err != OK:
		if last_error == "":
			last_error = error_string(err)
		return ""
	return enc_dir


## Whether encounter.json [param data] is a scene (kind "scene"): no battle map, the 2D table only.
static func is_scene(data: Dictionary) -> bool:
	return Coerce.to_str(data.get("kind"), KIND_ENCOUNTER) == KIND_SCENE


## A scene in [param chapter_folder]: an encounter of kind "scene" whose map is a plain backdrop picture (replace it
## with ＋ Map ▾ like any map), registered on a placeholder grid; the party starts in a row low in the middle
## (party_start "*"). Its rights are "own" (the app drew it).
## [param before]: an encounter folder of that chapter the scene comes just before (listed before it in campaign.json
## — its folder takes the next free number, the list gives the order —; an encounter whose next was that one now leads
## to the scene, and the scene leads on to it); "" = at the end.
## "" = failed (last_error).
static func add_scene(dir: String, chapter_folder: String, title: String, before: String = "") -> String:
	var spare := []
	var mid := floori(SCENE_GRID.x / 2.0)
	for c in range(mid - 4, mid + 4): # the party stands in a row low in the middle
		spare.append([c, SCENE_GRID.y - 2])
	var fields := {"kind": KIND_SCENE, "rights": "own", "party_start": {"*": spare}}
	var before_id := encounter_id(chapter_folder, before) if before != "" else ""
	if before_id != "":
		fields["next"] = [before_id]
	var enc_dir := add_encounter(dir, chapter_folder, title, fields, -1, before)
	if enc_dir == "":
		return ""
	if before_id != "":
		_repoint_next(dir, before_id, encounter_id(chapter_folder, enc_dir.get_file()))
	var t := Coerce.to_str(load_encounter(enc_dir)["data"].get("title"), title)
	var file := unique_map_name(safe_name(t) + " scene.png")
	var err := scene_backdrop().save_png(enc_dir.path_join(file))
	if err == OK:
		err = register_map(file, SCENE_GRID)
	if err == OK:
		err = update_encounter(enc_dir, {"map": file})
	if err != OK:
		if last_error == "":
			last_error = "the scene's picture: " + error_string(err)
		return ""
	return enc_dir


## Every encounter of the campaign whose next names [param from] names [param to] instead (the new scene itself is
## left alone). A failed write is reported in last_error but does not undo the scene.
static func _repoint_next(dir: String, from: String, to: String) -> void:
	var m := load_campaign(dir)
	if not m["ok"]:
		return
	for ch: Variant in ((m["data"] as Dictionary).get("chapters", []) as Array):
		if typeof(ch) != TYPE_DICTIONARY:
			continue
		var chapter := Coerce.to_str((ch as Dictionary).get("folder"), "")
		for f: Variant in ((ch as Dictionary).get("encounters", []) as Array):
			var id := encounter_id(chapter, str(f))
			if id == to:
				continue
			var path := dir.path_join(chapter).path_join(str(f))
			var e := load_encounter(path)
			var nx: Variant = (e["data"] as Dictionary).get("next") if e["ok"] else null
			if typeof(nx) == TYPE_ARRAY and (nx as Array).has(from):
				var list: Array = (nx as Array).duplicate()
				list[list.find(from)] = to
				update_encounter(path, {"next": list})


## The plain picture a new scene starts with: a dark vertical gradient.
static func scene_backdrop() -> Image:
	var img := Image.create(SCENE_SIZE.x, SCENE_SIZE.y, false, Image.FORMAT_RGB8)
	var top := Color(0.16, 0.13, 0.11)
	var bottom := Color(0.06, 0.05, 0.05)
	for y in SCENE_SIZE.y:
		img.fill_rect(Rect2i(0, y, SCENE_SIZE.x, 1), top.lerp(bottom, float(y) / float(SCENE_SIZE.y - 1)))
	return img


## Adds the encounter folder to its chapter's list in campaign.json (the chapter is listed too when it was not).
static func list_encounter(dir: String, chapter_folder: String, encounter_folder: String, before: String = "") -> Error:
	return modify_campaign(dir, func(m: Dictionary) -> Dictionary:
		var chapters: Array = m["chapters"] if typeof(m.get("chapters")) == TYPE_ARRAY else []
		var ch: Dictionary = {}
		for c: Variant in chapters:
			if typeof(c) == TYPE_DICTIONARY and Coerce.to_str((c as Dictionary).get("folder"), "") == chapter_folder:
				ch = c
		if ch.is_empty():
			ch = {"id": _chapter_id(chapters), "title": folder_title(chapter_folder), "folder": chapter_folder, "encounters": []}
			chapters.append(ch)
		var list: Array = ch["encounters"] if typeof(ch.get("encounters")) == TYPE_ARRAY else []
		if not list.has(encounter_folder):
			var at := list.find(before) if before != "" else -1
			if at >= 0:
				list.insert(at, encounter_folder)
			else:
				list.append(encounter_folder)
		ch["encounters"] = list
		m["chapters"] = chapters
		return m)


## Every map file name in use under campaigns/ (lower case): campaigns/config.json maps{} and the files on disk.
static func map_names_in_use() -> Dictionary:
	var out := {}
	var maps: Variant = ConfigManager.load_adventure(root_dir()).get("maps")
	if typeof(maps) == TYPE_DICTIONARY:
		for k: Variant in maps:
			out[str(k).to_lower()] = true
	_collect_files(root_dir(), out, 0)
	return out


## [param wanted] or "<stem> (2).<ext>", …: a file name no other campaign map uses (maps{} is keyed by file name only).
## [param taken] (lower case) adds names already chosen in this run.
static func unique_map_name(wanted: String, taken: Dictionary = {}) -> String:
	var used := map_names_in_use()
	used.merge(taken)
	var stem := wanted.get_basename()
	var ext := wanted.get_extension()
	var name := wanted
	var n := 2
	while used.has(name.to_lower()):
		name = "%s (%d).%s" % [stem, n, ext]
		n += 1
	return name


## maps[file] in campaigns/config.json: V1's {w, h, scale, scan_data}, the calibration as scan_data.v2_grid.
static func register_map(file: String, dims: Vector2i, cal: Dictionary = {}) -> Error:
	if not _writable():
		return ERR_UNAUTHORIZED if is_enabled() else ERR_UNAVAILABLE
	var err: Error
	if not cal.is_empty():
		err = MapCalibration.save(root_dir(), file, cal)
	else:
		err = ConfigManager.set_map_entry(root_dir(), file, {"w": maxi(1, dims.x), "h": maxi(1, dims.y)},
			{"scale": 1.0, "scan_data": {}})
	if err != OK:
		last_error = ConfigManager.last_error
	return err


## The rights of a campaign map (its folder's encounter.json); a campaign map of unknown origin counts as private.
## A map the encounter names as AI-made is "ai"; in an encounter whose rights are "ai" every other file is private.
## "" outside campaigns/.
static func rights_of(map_path: String) -> String:
	if not is_campaign_path(map_path):
		return ""
	var f := ConfigManager.absolute_path(map_path).get_base_dir().path_join(ENCOUNTER_FILE)
	if not FileAccess.file_exists(f):
		return PRIVATE_RIGHTS
	var parsed := JsonCodec.parse(FileAccess.get_file_as_string(f))
	if not parsed["ok"] or typeof(parsed["data"]) != TYPE_DICTIONARY:
		return PRIVATE_RIGHTS
	if ai_made(parsed["data"], map_path.get_file()):
		return "ai"
	var r := Coerce.to_str((parsed["data"] as Dictionary).get("rights"), PRIVATE_RIGHTS)
	return r if r in RIGHTS and r != "ai" else PRIVATE_RIGHTS


## Whether encounter.json [param data] names [param file] as AI-made: its map with map_source.kind "ai", or a variant
## whose source.kind is "ai".
static func ai_made(data: Dictionary, file: String) -> bool:
	if file == "":
		return false
	var src: Variant = data.get("map_source")
	if Coerce.to_str(data.get("map"), "") == file and typeof(src) == TYPE_DICTIONARY \
			and Coerce.to_str((src as Dictionary).get("kind"), "") == "ai":
		return true
	for v: Variant in (data["variants"] if typeof(data.get("variants")) == TYPE_ARRAY else []):
		if typeof(v) == TYPE_DICTIONARY and Coerce.to_str((v as Dictionary).get("file"), "") == file:
			var s: Variant = (v as Dictionary).get("source")
			return typeof(s) == TYPE_DICTIONARY and Coerce.to_str((s as Dictionary).get("kind"), "") == "ai"
	return false


## "" when [param map_path] may be sent to Google (Veo, AI edits), else why not.
static func upload_refusal(map_path: String) -> String:
	if rights_of(map_path) != PRIVATE_RIGHTS:
		return ""
	return "'%s' comes from a book or map pack you own (rights: %s): it is never sent to Google." % [
		map_path.get_file(), PRIVATE_RIGHTS]


## Rolling <file>.bak-<unix> now (destructive actions).
static func backup(path: String) -> Error:
	var err := ConfigManager.write_backup(path)
	if err != OK:
		last_error = ConfigManager.last_error
	else:
		_backed_up[ConfigManager.absolute_path(path)] = int(Time.get_unix_time_from_system())
	return err


static func _read(path: String, prefix: String, defaults: Dictionary) -> Dictionary:
	var out := {"ok": false, "exists": false, "data": {}, "error": "", "read_only": false, "transient": false, "foreign": false}
	if not is_enabled():
		out["error"] = "The campaign store is off during test runs"
		return out
	var r := ConfigManager.read_json(path)
	if not r["ok"]:
		out["exists"] = true
		out["error"] = str(r["error"])
		out["transient"] = r["transient"]
		return out
	if not r["exists"]:
		out["ok"] = true
		out["data"] = defaults.duplicate(true)
		return out
	out["exists"] = true
	var data: Dictionary = r["data"]
	var v := version_of(data, prefix)
	if v < 0:
		out["error"] = "%s is not a %s file (format %s)" % [path, prefix.trim_suffix("/"), str(data.get("format"))]
		out["foreign"] = true
		return out
	for k: Variant in defaults: # keys an older or hand-written file lacks
		if not data.has(k):
			data[k] = Coerce.deep_copy(defaults[k])
	out["ok"] = true
	out["data"] = data
	out["read_only"] = v > VERSION
	return out


static func _modify(path: String, prefix: String, defaults: Dictionary, change: Callable) -> Error:
	last_error = ""
	if not _writable():
		return ERR_UNAUTHORIZED if is_enabled() else ERR_UNAVAILABLE
	var r := ConfigManager.read_json(path)
	if not r["ok"]:
		last_error = str(r["error"])
		return ERR_BUSY if r["transient"] else ERR_FILE_CORRUPT
	var before: Dictionary = r["data"] if r["exists"] else defaults.duplicate(true)
	var v := version_of(before, prefix)
	if v < 0:
		last_error = "%s is not a %s file" % [path, prefix.trim_suffix("/")]
		return ERR_FILE_UNRECOGNIZED
	if v > VERSION:
		last_error = "%s was written by a newer version of the app; it is only read" % path
		return ERR_UNAVAILABLE
	var result: Variant = change.call(before.duplicate(true))
	if typeof(result) != TYPE_DICTIONARY:
		last_error = "%s: the change returned no data" % path
		return ERR_INVALID_PARAMETER
	var after: Dictionary = result
	if r["exists"] and JSON.stringify(after) == JSON.stringify(before):
		return OK
	if r["exists"]:
		_backup_if_due(path)
	var err := ConfigManager.write_json_atomic(path, after)
	if err != OK:
		last_error = ConfigManager.last_error
	return err


static func _backup_if_due(path: String) -> void:
	var abs_path := ConfigManager.absolute_path(path)
	var now := int(Time.get_unix_time_from_system())
	if now - int(_backed_up.get(abs_path, 0)) < BACKUP_INTERVAL:
		return
	if ConfigManager.write_backup(abs_path) == OK:
		_backed_up[abs_path] = now


static func _writable() -> bool:
	var e := writable_error()
	if e != "":
		last_error = e
		if is_enabled():
			push_warning("CampaignStore: " + e)
		return false
	return true


static func _patched(d: Dictionary, patch: Dictionary) -> Dictionary:
	for k: Variant in patch:
		if patch[k] == null:
			d.erase(str(k))
		else:
			d[str(k)] = Coerce.deep_copy(patch[k])
	return d


## [param wanted] when no folder in [param dir] has that number, else the next one.
static func _number_for(dir: String, chapters: bool, wanted: int) -> int:
	if wanted >= 1 and wanted <= 99 and DirAccess.dir_exists_absolute(dir):
		for d in DirAccess.get_directories_at(dir):
			if folder_number(d) == wanted:
				return _next_number(dir, chapters)
		return wanted
	return _next_number(dir, chapters)


## 1 + the highest "NN" of the folders in [param dir] (chapters: not the sessions folder).
static func _next_number(dir: String, chapters: bool) -> int:
	var top := 0
	if DirAccess.dir_exists_absolute(dir):
		for d in DirAccess.get_directories_at(dir):
			if chapters and d == SESSIONS_FOLDER:
				continue
			top = maxi(top, folder_number(d))
	return top + 1


static func _chapter_id(chapters: Array) -> String:
	var ids := {}
	for c: Variant in chapters:
		if typeof(c) == TYPE_DICTIONARY:
			ids[Coerce.to_str((c as Dictionary).get("id"), "")] = true
	var n := chapters.size() + 1
	while ids.has("c%d" % n):
		n += 1
	return "c%d" % n


static func _collect_files(dir: String, out: Dictionary, depth: int) -> void:
	if depth > 4 or not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		out[f.to_lower()] = true
	for d in SafeFiles.subfolders(dir):
		_collect_files(dir.path_join(d), out, depth + 1)
