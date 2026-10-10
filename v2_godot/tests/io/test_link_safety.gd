extends "res://tests/lib/assertions.gd"

## Symbolic links never lead a write or a delete out of the app's own files: a folder outside the sandbox, linked into
## an installed campaign's encounter and chapter, the job and cache folders and a map-pack folder, keeps every byte
## through a player version, an AI map replacing the encounter's map, a map-pack import, Start fresh, a generated token,
## job and cache pruning, the installer's clean-up, session files and handouts of a campaign whose sessions/ and
## .handouts/ are links, SafeFiles below a linked folder, copying and deleting the encounter and the campaign; the library
## image behind the linked map keeps its MD5.
## Run: godot --headless --path . -s res://tests/io/test_link_safety.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const MAP := "Witchs Herbgarden - 32x22.jpg"
const PRECIOUS := "user://link_safety_precious"

var S: Node
var base := ""
var lib_map := ""
var precious := ""
## Relative path -> MD5 of every file of the precious folder before anything ran.
var before := {}
var lib_before := {}
var camp := ""
var enc: Dictionary = {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	S.end_encounter()
	if not _setup():
		skip("symbolic links cannot be made here: the link checks did not run")
		_cleanup()
		finish()
		return
	_test_install_and_scan()
	_test_player_version()
	_test_stand_in_replaces()
	_test_import()
	_test_start_fresh()
	_test_token_and_copies()
	_test_jobs_and_caches()
	_test_campaign_folder_links()
	_test_below_links()
	_test_delete()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	reset_sandbox()
	section("the sandbox deleted with links in it")
	check(_md5s(precious) == before and not DirAccess.dir_exists_absolute(sandbox_abs("links")),
		"the whole sandbox is deleted; the linked folder outside it keeps every file and byte")
	_cleanup()
	finish()


func _setup() -> bool:
	precious = ProjectSettings.globalize_path(PRECIOUS)
	SafeFiles.remove_tree(precious)
	write_text(precious.path_join("a.txt"), "PRECIOUS_A")
	write_text(precious.path_join("sub/b.txt"), "PRECIOUS_B")
	write_text(precious.path_join("job.json"), JSON.stringify({"version": 1, "id": "m_deadbeef", "created_unix": 1}))
	write_text(precious.path_join("config.json.bak-1"), "{}")
	write_text(precious.path_join("Old Map - 10x10.jpg.part"), "part")
	write_text(precious.path_join("001 2026-10-04.md"), "PRECIOUS NOTES OF THE DM")
	copy_file(fixture_file("map_library/Forest/" + MAP), precious.path_join("Linked Map - 32x22.jpg"))
	copy_file(fixture_file("map_library/Forest/" + MAP), precious.path_join("x.player.jpg"))
	copy_file(fixture_file("map_library/Forest/config.json"), precious.path_join("config.json"))
	before = _md5s(precious)
	base = Fixture.build(self, "links", false)
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	lib_map = base.path_join("map_library/Forest").path_join(MAP)
	lib_before = {"map": FileAccess.get_md5(lib_map), "config": FileAccess.get_md5(lib_map.get_base_dir().path_join("config.json"))}
	DirAccess.make_dir_recursive_absolute(sandbox_abs("probe"))
	return _link(precious, sandbox_abs("probe/link"))


func _cleanup() -> void:
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	if precious != "":
		SafeFiles.remove_tree(precious)


## A link at [param at] to [param target]; false when the file system has none.
func _link(target: String, at: String) -> bool:
	DirAccess.make_dir_recursive_absolute(at.get_base_dir())
	var da := DirAccess.open(at.get_base_dir())
	return da != null and da.create_link(target, at) == OK and SafeFiles.is_link(at)


## path (relative) -> MD5 of every file under [param dir], hidden ones too, never through a link.
func _md5s(dir: String) -> Dictionary:
	var out := {}
	_collect(dir, "", out)
	return out


func _collect(dir: String, rel: String, out: Dictionary) -> void:
	var da := DirAccess.open(dir)
	if da == null:
		return
	da.include_hidden = true
	for f in da.get_files():
		out[rel.path_join(f)] = FileAccess.get_md5(dir.path_join(f))
	for d in SafeFiles.subfolders(dir, true):
		_collect(dir.path_join(d), rel.path_join(d), out)


## The precious folder holds exactly what it held, and the library map and its config.json their bytes.
func _intact(what: String) -> void:
	check(_md5s(precious) == before, "%s: the linked folder outside the sandbox keeps every file and byte" % what)
	check(FileAccess.get_md5(lib_map) == lib_before["map"]
		and FileAccess.get_md5(lib_map.get_base_dir().path_join("config.json")) == lib_before["config"],
		"%s: the library map behind the link keeps its MD5 (and its folder's config.json)" % what)


func _template() -> Dictionary:
	return {"format": "v2-campaign-template/1", "id": "link-check", "kind": "one-shot", "title": "Link Check", "code": "LC",
		"pitch": "A garden.", "levels": [1, 1], "party_size": [4, 4], "balance_party": 4, "rulesets": ["srd-5.2.1"],
		"advancement": "milestone", "hooks": ["A hook."],
		"quests": [{"id": "q-one", "title": "The Garden", "text": "Tend it.", "reward": "5 gp"}],
		"handouts": [{"id": "h-one", "title": "A Note", "text": "Meet at dawn."}],
		"chapters": [{"title": "The Garden", "summary": "One fight.", "milestone": "Level 2.", "encounters": [{
			"title": "Herb Garden", "level": 1, "difficulty": "low", "map": {"category": "Forest", "file": MAP},
			"grid": {"cols": 32, "rows": 22, "cell_px": 795.0 / 32.0, "origin": [0, 0], "image_px": [795, 555]},
			"monsters": [{"srd": "wolf", "count": 2, "positions": [[5, 5], [7, 5]]},
				{"srd": "commoner", "count": 1, "name": "Teo", "ally": true, "positions": [[9, 9]]}],
			"party_cells": [[12, 12], [13, 12], [14, 12], [15, 12]],
			"read_aloud": [{"title": "Dawn", "text": "Dew on the leaves."}], "notes": {"tactics": "The wolves circle."},
			"loot": {"coins": {"gp": 10}, "items": ["Potion of Healing"]}, "quests": ["q-one"], "handouts": ["h-one"]}]}]}


func _test_install_and_scan() -> void:
	section("an installed campaign: the map is a link into the library")
	var r := TemplateInstaller.install(_template(), {"library": base.path_join("map_library")})
	check(r["ok"], "the campaign is installed (%s)" % r["error"])
	camp = str(r["dir"])
	enc = CampaignScanner.encounters(CampaignScanner.scan(camp))[0] if r["ok"] else {}
	if enc.is_empty():
		return
	check(SafeFiles.is_link(str(enc["map_path"])) and FileAccess.get_md5(str(enc["map_path"])) == lib_before["map"],
		"the encounter's map is a link to the library file")
	_link(precious, str(enc["path"]).path_join("Linked Folder"))
	_link(precious, camp.path_join("02 Linked Chapter"))
	_link(precious, CampaignStore.root_dir().path_join("Linked Campaign"))
	var scan := CampaignScanner.scan(camp)
	check((scan["chapters"] as Array).size() == 1 and not CampaignScanner.campaigns().any(func(c: Dictionary) -> bool:
		return c["folder"] == "Linked Campaign"), "a linked folder is no campaign or chapter: nothing writes through it")
	check(not CampaignStore.map_names_in_use().has("linked map - 32x22.jpg"), "map names are not gathered through a linked folder")
	TemplateInstaller._drop_backups(camp, 0)
	_intact("the installer's clean-up of its backups")


func _test_player_version() -> void:
	section("a player version beside a linked map")
	if enc.is_empty():
		return
	var enc_dir := str(enc["path"])
	var file := str(enc["map_file"])
	var player := enc_dir.path_join("%s.player.jpg" % file.get_basename())
	_link(precious.path_join("x.player.jpg"), player)
	var pic := sandbox_abs("players.png")
	var img := Image.create(795, 555, false, Image.FORMAT_RGB8)
	img.fill(Color(0.3, 0.5, 0.3))
	img.save_png(pic)
	var res := PlayerMaps.add(enc_dir, file, pic)
	check(res["ok"] and not SafeFiles.is_link(player) and FileAccess.file_exists(player) and SafeFiles.is_link(enc_dir.path_join(file)),
		"the player version replaces the link at its name; the map stays a link (%s)" % res["error"])
	check(PlayerMaps.remove(enc_dir, file) == OK and not FileAccess.file_exists(player), "…and is removed again")
	_intact("a player version added and removed")


func _test_stand_in_replaces() -> void:
	section("an AI map replaces the encounter's linked map")
	if enc.is_empty():
		return
	var img := Image.create(960, 640, false, Image.FORMAT_RGB8)
	img.fill(Color(0.4, 0.45, 0.3))
	var cal := MapCalibration.from_fields({"cell_px": 32.0, "origin": Vector2.ZERO, "cols": 30, "rows": 20}, Vector2(960, 640))
	var old := str(enc["map_file"])
	var res := StandInMaps.save(enc, StandInMaps.encode(img), cal, {"model": "mock", "size": "1K"}, "LC", true)
	var data: Dictionary = CampaignStore.load_encounter(str(enc["path"]))["data"]
	var variants: Array = data.get("variants", [])
	check(res["ok"] and res["main"] and res["replaced"] == old and data["map"] == res["file"] and data["map_source"]["kind"] == "ai"
		and not variants.is_empty() and variants[0]["file"] == old and variants[0]["source"]["kind"] == "library",
		"\"Use this map\" instead of the library map: the AI map is the encounter's map, the library map a variant (%s)" % res["error"])
	check(SafeFiles.is_link(str(enc["path"]).path_join(old)) and not SafeFiles.is_link(str(res["path"])),
		"the library map stays a link; the AI map is a file of its own")
	_intact("an AI map replacing the linked map")
	enc = CampaignScanner.encounters(CampaignScanner.scan(camp))[0]


func _test_import() -> void:
	section("a map-pack import next to linked folders")
	var src := sandbox_abs("pack")
	copy_file(fixture_file("map_library/Forest/" + MAP), src.path_join("Chapter 1 - Roads/Goblin Ambush - 32x22.jpg"))
	_link(precious, src.path_join("Chapter 1 - Roads/Linked"))
	_link(precious, src.path_join("Linked Too"))
	var found := CampaignImport.scan_folder(src)
	var files := PackedStringArray()
	for g: Dictionary in found["groups"]:
		files.append(str(g["main"]).get_file())
	check(files == PackedStringArray(["Goblin Ambush - 32x22.jpg"]), "the scan never enters a linked folder (%s)" % ", ".join(files))
	var r := CampaignImport.run(camp, found["groups"], {"kind": "map-pack", "code": "LC"})
	check(r["ok"] and int(r["maps"]) == 1, "the pack is imported (%s)" % r["error"])
	var dst := sandbox_abs("dangling.jpg")
	_link(precious.path_join("not-there.jpg"), dst)
	check(SafeFiles.copy_file(lib_map, dst) == OK and not SafeFiles.is_link(dst) and not FileAccess.file_exists(precious.path_join("not-there.jpg")),
		"a copy onto a dangling link replaces the link instead of making its target")
	_intact("a map-pack import")


func _test_start_fresh() -> void:
	section("Start fresh on the encounter's map")
	if enc.is_empty():
		return
	var enc_dir := str(enc["path"])
	var map_path := enc_dir.path_join(str(enc["data"]["variants"][0]["file"]))
	var cfg_path := enc_dir.path_join("config.json")
	DirAccess.remove_absolute(cfg_path)
	_link(precious.path_join("config.json"), cfg_path)
	var err: Error = S.start_fresh_encounter(map_path, Vector2i.ZERO, [], [])
	var folder := ConfigManager.absolute_path(S.encounter.map_path).get_base_dir() if S.encounter != null else ""
	S.end_encounter()
	var cfg := ConfigManager.read_json(cfg_path)
	check(err == OK and folder == enc_dir and cfg["ok"] and ((cfg["data"] as Dictionary).get("creatures", []) as Array).is_empty()
		and not SafeFiles.is_link(cfg_path) and (cfg["data"] as Dictionary).has("walls"),
		"Start fresh on the linked map clears the encounter folder's creatures in a config.json of its own, never through a link (%s)"
		% S.last_error)
	_intact("Start fresh")


func _test_token_and_copies() -> void:
	section("a generated token and a folder copy")
	if enc.is_empty():
		return
	var token := str(enc["path"]).path_join(".token Linked.png")
	_link(precious.path_join("a.txt"), token)
	check(GenericToken.write(token, "Linked", "beast") == OK and not SafeFiles.is_link(token) and Image.load_from_file(token) != null,
		"a token written where a link was replaces the link")
	var copy := sandbox_abs("copied")
	check(SafeFiles.copy_tree(str(enc["path"]), copy) == OK and SafeFiles.links_in(copy).is_empty()
		and not DirAccess.dir_exists_absolute(copy.path_join("Linked Folder")), "a folder copy holds no link and leaves linked folders out")
	_intact("a token and a copy")


func _test_jobs_and_caches() -> void:
	section("job and cache pruning")
	var now := Time.get_unix_time_from_system() + 60 * 24 * 3600.0
	var si := sandbox_abs("si_jobs")
	write_text(si.path_join("m_cafe/job.json"), JSON.stringify({"version": StandInJobs.VERSION, "id": "m_cafe", "created_unix": 1}))
	_link(precious, si.path_join("m_deadbeef"))
	check(StandInJobs.prune(si, now) == 1 and not DirAccess.dir_exists_absolute(si.path_join("m_cafe"))
		and StandInJobs.list(si).is_empty(), "AI map jobs: the old one goes, a linked folder is no job")
	var pj := sandbox_abs("portrait_jobs")
	write_text(pj.path_join("j_cafe/job.json"), JSON.stringify({"version": PortraitJobs.VERSION, "id": "j_cafe", "created_unix": 1}))
	_link(precious, pj.path_join("j_deadbeef"))
	check(int(PortraitJobs.prune(pj, now)["jobs"]) == 1, "portrait jobs: the old one goes")
	var vj := sandbox_abs("veo_jobs")
	_link(precious, vj.path_join("old"))
	VeoJobs.prune(vj)
	check(VeoJobs.list(vj).is_empty(), "Veo jobs: a linked folder is no job")
	var media := root.get_node("Media")
	var keep_video: String = media.video_cache_dir
	var keep_poster: String = media.poster_cache_dir
	_link(precious, sandbox_abs("caches/video"))
	media.video_cache_dir = sandbox_abs("caches/video")
	media.poster_cache_dir = sandbox_abs("caches/video")
	media.clear_caches()
	media.video_cache_dir = keep_video
	media.poster_cache_dir = keep_poster
	var keep_art := TokenArt.cache_dir
	TokenArt.cache_dir = sandbox_abs("caches/video")
	TokenArt.clear_disk_cache()
	TokenArt.cache_dir = keep_art
	_intact("job and cache pruning")


func _test_campaign_folder_links() -> void:
	section("a campaign whose sessions/ and .handouts/ are links")
	var dir := CampaignStore.create_campaign({"title": "Linked Folders"})
	if not check(dir != "" and _link(precious, dir.path_join("sessions")) and _link(precious, dir.path_join(".handouts")),
			"sessions/ and .handouts/ link to the folder outside the sandbox"):
		return
	var started := CampaignTracker.start_session(dir, PackedStringArray(), "2026-10-04")
	var ended := CampaignTracker.end_session(dir, "The recap", "The notes")
	check(started != OK and ended != OK and CampaignTracker.last_error.contains("link"),
		"the session's file is refused, not written through the link (%s)" % CampaignTracker.last_error)
	var pic := sandbox_abs("handout.png")
	var img := Image.create(64, 48, false, Image.FORMAT_RGB8)
	img.fill(Color(0.3, 0.3, 0.6))
	img.save_png(pic)
	check(CampaignHandouts.add_image(dir, pic, "A map scrap").is_empty() and CampaignHandouts.last_error.contains("link"),
		"a picture handout is refused (%s)" % CampaignHandouts.last_error)
	CampaignStore.modify_campaign(dir, func(m: Dictionary) -> Dictionary:
		m["handouts"] = [{"id": "h_old", "title": "Old", "kind": "image", "file": ".handouts/a.txt"}]
		return m)
	check(CampaignHandouts.remove(dir, "h_old") == OK and CampaignHandouts.list(dir).is_empty(),
		"removing a handout whose picture lies behind the link drops the entry only")
	_intact("session files and handouts with linked folders")

	section("a session file of the same name the app did not write")
	var plain := CampaignStore.create_campaign({"title": "Plain Folders"})
	var notes := plain.path_join("sessions/001 2026-10-04.md")
	write_text(notes, "MY OWN NOTES")
	check(CampaignTracker.start_session(plain, PackedStringArray(), "2026-10-04") == OK, "a session starts")
	var backups := ConfigManager.list_backups(notes)
	check(read_text(notes).begins_with("# Session 1") and backups.size() == 1 and read_text(backups[0]) == "MY OWN NOTES",
		"the app's file replaces it; the DM's file is kept as %s" % (backups[0].get_file() if not backups.is_empty() else "nothing"))


func _test_below_links() -> void:
	section("SafeFiles below a linked folder")
	var sf := sandbox_abs("sf")
	if not check(_link(precious, sf.path_join("t2link")) and _link(precious, sf.path_join("t3/parent_link")),
			"links to the folder outside the sandbox"):
		return
	check(SafeFiles.remove_tree(sf.path_join("t2link/sub")) != OK, "remove_tree below a linked folder is refused")
	check(SafeFiles.write_text(sf.path_join("t3/parent_link/a.txt"), "NEW") != OK
		and SafeFiles.copy_file(lib_map, sf.path_join("t3/parent_link/sub/b.txt")) != OK
		and SafeFiles.save_png(Image.create(4, 4, false, Image.FORMAT_RGB8), sf.path_join("t3/parent_link/x.png")) != OK
		and SafeFiles.remove_file(sf.path_join("t3/parent_link/a.txt")) != OK, "writes, copies and deletes below it are refused")
	write_text(sf.path_join("src/sub/b.txt"), "FROM_SRC")
	_link(precious, sf.path_join("dst/sub"))
	check(SafeFiles.copy_tree(sf.path_join("src"), sf.path_join("dst")) == OK and not SafeFiles.is_link(sf.path_join("dst/sub"))
		and read_text(sf.path_join("dst/sub/b.txt")) == "FROM_SRC", "copy_tree replaces a linked folder of the destination by a real one")
	check(SafeFiles.remove_tree(sf.path_join("t3/parent_link")) == OK and not SafeFiles.is_link(sf.path_join("t3/parent_link")),
		"the link itself may go")
	_intact("SafeFiles below a linked folder")
	var res := ProjectSettings.globalize_path("res://").rstrip("/")
	check(SafeFiles.remove_tree("/home/nobody-here") != OK and SafeFiles.is_protected("/home/someone")
		and SafeFiles.is_protected(OS.get_environment("HOME")) and SafeFiles.is_protected(OS.get_user_data_dir())
		and SafeFiles.is_protected(res) and SafeFiles.is_protected(res.get_base_dir()) and SafeFiles.is_protected(res.get_base_dir().get_base_dir())
		and not SafeFiles.is_protected(sf), "remove_tree refuses /home/<user>, the home folder, user://, the project, BASE and its parent")


func _test_delete() -> void:
	section("deleting the encounter and the campaign")
	if enc.is_empty():
		return
	var enc_dir := str(enc["path"])
	check(SafeFiles.remove_tree(enc_dir) == OK and not DirAccess.dir_exists_absolute(enc_dir), "the encounter folder is gone")
	_intact("the encounter deleted")
	check(SafeFiles.remove_tree(camp) == OK and not DirAccess.dir_exists_absolute(camp), "the campaign folder is gone")
	check(SafeFiles.remove_tree(CampaignStore.root_dir().path_join("Linked Campaign")) == OK
		and not SafeFiles.is_link(CampaignStore.root_dir().path_join("Linked Campaign")), "a linked campaign folder: only the link goes")
	_intact("the campaign deleted")
	check(SafeFiles.remove_tree(sandbox_abs("probe/link")) == OK and DirAccess.dir_exists_absolute(precious),
		"a link given to remove_tree is removed itself")
	check(SafeFiles.remove_tree("/") != OK and SafeFiles.remove_tree("/tmp") != OK, "remove_tree refuses a root folder")
