extends "res://tests/lib/assertions.gd"

## Shared by the campaign tests: a sandbox base with tokens, map-like pictures, JSON reads, checklist items, the
## ready-made campaigns' library maps linked into a sandbox, and V1's own code run on it.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")


func _use_base(name: String) -> String:
	var base := sandbox_abs(name)
	DirAccess.make_dir_recursive_absolute(base)
	ConfigManager.base_dir_override = base
	for f in ["Goblin.png", "Bugbear.png"]:
		Fixture.write_png(base.path_join("monster_tokens").path_join(f), 24, Color.DARK_GREEN)
	for f in ["Elf_Cleric2.png", "Human_Fighter.png"]:
		Fixture.write_png(base.path_join("player_sprites").path_join(f), 24, Color.STEEL_BLUE)
	return base


func _json(path: String) -> Dictionary:
	var p := JsonCodec.parse(read_text(path))
	return p["data"] if p["ok"] and typeof(p["data"]) == TYPE_DICTIONARY else {}


## A map-like picture: 8 px blocks of earthy shades, a few dark "rooms", and when [param cell] > 0 thin grid lines.
func _map_png(path: String, w: int, h: int, cell: float, seed_: int = 3, tint := Color(1, 1, 1)) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	for by in range(0, h, 8):
		for bx in range(0, w, 8):
			var v := rng.randf_range(0.45, 0.7)
			img.fill_rect(Rect2i(bx, by, 8, 8), Color(v * 0.95 * tint.r, v * tint.g, v * 0.8 * tint.b))
	for i in 6:
		img.fill_rect(Rect2i(rng.randi_range(0, w - 90), rng.randi_range(0, h - 90), rng.randi_range(30, 90),
			rng.randi_range(30, 90)), Color(0.25, 0.2, 0.15))
	if cell > 0.0:
		var x := 0.0
		while x < w:
			img.fill_rect(Rect2i(roundi(x), 0, 1, h), Color(0.08, 0.08, 0.08))
			x += cell
		var y := 0.0
		while y < h:
			img.fill_rect(Rect2i(0, roundi(y), w, 1), Color(0.08, 0.08, 0.08))
			y += cell
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if path.get_extension() == "png":
		img.save_png(path)
	else:
		img.save_jpg(path, 0.92)


func _enc(dir: String, chapter_folder: String, folder: String) -> Dictionary:
	return CampaignScanner.find_encounter(CampaignScanner.scan(dir), CampaignStore.encounter_id(chapter_folder, folder))


func _state(r: Dictionary, key: String) -> String:
	for i: Dictionary in r["items"]:
		if i["key"] == key:
			return i["state"]
	return ""


func _text(r: Dictionary, key: String) -> String:
	for i: Dictionary in r["items"]:
		if i["key"] == key:
			return i["text"]
	return ""


## Stand-in token images named like the DM's (the real names when its folders are there).
func _token_fixtures(base: String) -> void:
	var fallback := {"monster_tokens": ["Bandit.png", "Cultist.png", "Ghost.png", "Guard.png", "Skeleton.png", "Wight.png",
		"Wraith.png", "Zombie.png", "Gargoyle.png", "Gnoll.png", "Death_Knight.png", "Dire_Wolf.png"],
		"summon_tokens": ["Wolf.png", "Snake.png", "Crab.png", "Frog.png", "Mastiff.png", "Water_Elemental.png", "Air_Elemental.png"],
		"player_sprites": ["Elf_Cleric2.png", "Human_Fighter.png"]}
	for folder: String in fallback:
		var names: Array = fallback[folder]
		if folder != "player_sprites" and DirAccess.dir_exists_absolute(asset_file(folder)):
			names = Array(DirAccess.get_files_at(asset_file(folder))).filter(func(f: String) -> bool: return f.get_extension() == "png")
		var i := 0
		for f: String in names:
			Fixture.write_png(base.path_join(folder).path_join(f), 16, Color.from_hsv(fmod(0.07 * i, 1.0), 0.6, 0.8))
			i += 1


## A link in BASE/map_library/<category> to each template map of the DM's [param library]; false when links cannot be
## made.
func _link_maps(base: String, library: String) -> bool:
	for id in CampaignTemplate.ids():
		for e in CampaignTemplate.encounters(CampaignTemplate.load_template(id)["data"]):
			var m: Dictionary = e["data"]["map"]
			var rel := str(m["category"]).path_join(str(m["file"]))
			var dst := base.path_join(CampaignTemplate.LIBRARY_FOLDER).path_join(rel)
			if FileAccess.file_exists(dst):
				continue
			DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
			if DirAccess.open(dst.get_base_dir()).create_link(library.path_join(rel), dst) != OK:
				return false
	return true


func _v1_root() -> String:
	var v1_dir := OS.get_environment("DND_V1_ROOT")
	if v1_dir == "":
		v1_dir = ProjectSettings.globalize_path("res://").rstrip("/").get_base_dir()
	for f in ["main.py", "scanner.py", "launcher.py", "core/game_state.py"]:
		if not FileAccess.file_exists(v1_dir.path_join(f)):
			return ""
	return v1_dir


func _python(script: String, args: Array) -> Dictionary:
	var argv := PackedStringArray(["-B", ProjectSettings.globalize_path(script)])
	for a: Variant in args:
		argv.append(str(a))
	var out := []
	var code := OS.execute("python3", argv, out, true)
	var lines := str(out[0] if out.size() > 0 else "").strip_edges().split("\n")
	var parsed := JsonCodec.parse(lines[-1])
	if code != 0 or not parsed["ok"] or typeof(parsed["data"]) != TYPE_DICTIONARY:
		print("  v1 probe (exit %d): %s" % [code, str(out).left(600)])
		return {}
	return parsed["data"]
