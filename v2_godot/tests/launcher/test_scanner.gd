extends "res://tests/lib/assertions.gd"

## AssetScanner on a sandbox asset tree: sorted categories/maps/tokens, content-sniffed kinds
## (GIF named .jpg, .ogv), hidden poster sidecars, root maps, adventure grid overrides, token
## names; ImageHeader sizes; PartyCatalog parsing.
## Run: godot --headless --path . -s res://tests/launcher/test_scanner.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	_test_scanner()
	_test_image_header()
	_test_party_catalog()
	reset_sandbox()
	finish()


func _test_scanner() -> void:
	section("AssetScanner")
	var base := Fixture.build(self, "scanner")
	var s := AssetScanner.new(base)
	var t0 := Time.get_ticks_msec()
	s.scan_all()
	var ms := Time.get_ticks_msec() - t0
	check(ms < 200, "scan is quick (%d ms)" % ms)
	check_eq(s.categories, ["Cave", "Coast", "Forest", AssetScanner.ROOT_CATEGORY], "categories sorted, library root last")
	var names := PackedStringArray()
	for m in s.maps:
		names.append(m.category + "/" + m.filename)
	check_eq(names, ["Cave/Clip.mp4", "Cave/Deep Lake - 10x8.jpg", "Coast/Loop.ogv", "Coast/Ship Graveyard.jpg",
		"Forest/Mana Tree.jpg", "Forest/Witchs Herbgarden - 32x22.jpg", AssetScanner.ROOT_CATEGORY + "/Root Copy - 5x5.jpg"],
		"maps sorted per category; Clip.poster.jpg, Loop.jpg (sibling poster) and notes.txt hidden")
	var clip := s.find_map(base.path_join("map_library/Cave/Clip.mp4"))
	check(clip != null and clip.is_video and clip.kind == MediaFiles.KIND_VIDEO and clip.poster_path.ends_with("Clip.poster.jpg"),
		"Clip.mp4 is an animated map with its sidecar poster")
	var gif := s.find_map(base.path_join("map_library/Coast/Ship Graveyard.jpg"))
	check(gif != null and gif.is_video and gif.kind == MediaFiles.KIND_GIF, "a GIF named .jpg is an animated map (content sniffed)")
	var ogv := s.find_map(base.path_join("map_library/Coast/Loop.ogv"))
	check(ogv != null and ogv.kind == MediaFiles.KIND_OGV and ogv.poster_path.ends_with("Loop.jpg"), ".ogv listed; its sibling Loop.jpg is its poster")
	var herb := s.find_map(base.path_join("map_library/Forest/Witchs Herbgarden - 32x22.jpg"))
	check(herb != null and not herb.is_video and herb.width_squares == 20 and herb.height_squares == 20,
		"adventure config calibration wins over the file name (20x20, not 32x22)")
	var lake := s.find_map(base.path_join("map_library/Cave/Deep Lake - 10x8.jpg"))
	check(lake != null and lake.width_squares == 10 and lake.height_squares == 8, "WxH from the file name")
	var mana := s.find_map(base.path_join("map_library/Forest/Mana Tree.jpg"))
	check(mana != null and mana.width_squares == 20 and mana.height_squares == 14 and mana.native_px == Vector2(795, 555),
		"no override, no WxH: 20 columns, rows from the header size read at scan time")
	check(gif.native_px == Vector2(795, 555) and clip.native_px == Vector2.ZERO and herb.native_px == Vector2(795, 555),
		"native sizes: GIF logical screen, JPEG SOF; a header-less MP4 stays ZERO")
	check_eq(s.resolve_dims("Mana Tree.jpg", Vector2(795, 555)), Vector2i(20, 14), "rows from the image aspect once the size is known")
	check(s.skipped_files.is_empty(), "nothing skipped (%s)" % ", ".join(s.skipped_files))
	var monsters := s.tokens_in("monster")
	var mnames := PackedStringArray()
	for t in monsters:
		mnames.append(t.name)
	check_eq(mnames, ["Ancient Red", "Beholder", "Cultist", "Giant Rat", "Goblin", "Mind Flayer"],
		"monsters sorted, V1 names (V1 drops a trailing 'dragon': same name as V1 on purpose)")
	check(s.tokens_in("player").size() == 7 and s.tokens_in("summon").size() == 2, "player and summon folders scanned")
	var half := s.find_token("Half_Elf_Bard.png", "player")
	check(half != null and half.name == "Half Elf Bard", "NameUtils names: Half_Elf_Bard.png -> Half Elf Bard (V1)")
	check(s.find_token("Goblin.png").category == "monster" and s.find_token("Owl_Familiar.png", "monster").category == "summon",
		"find_token: preferred category first, then any")
	check(s.find_token("Nope.png") == null, "unknown token -> null")
	check(AssetScanner.is_map_file("x.poster.jpg") == false and AssetScanner.is_map_file("x.PNG") and AssetScanner.is_map_file("x.webm"),
		"is_map_file: posters excluded, images and videos included")
	var empty := AssetScanner.new(sandbox_abs("nothing_here"))
	empty.scan_all()
	check(empty.maps.is_empty() and empty.categories.is_empty() and empty.tokens.is_empty(), "a missing base scans to nothing")
	# a corrupt adventure config is reported, grid falls back to the names
	var broken := Fixture.build(self, "broken", false)
	write_text(broken.path_join("map_library/config.json"), "{ not json")
	var s2 := AssetScanner.new(broken)
	s2.scan_all()
	var herb2 := s2.find_map(broken.path_join("map_library/Forest/Witchs Herbgarden - 32x22.jpg"))
	check(s2.adventure_error != "" and herb2 != null and herb2.width_squares == 32, "unreadable map_library/config.json: adventure_error set, file name dims used")


func _test_image_header() -> void:
	section("ImageHeader")
	var jpg := fixture_file("map_library/Forest/Witchs Herbgarden - 32x22.jpg")
	check_eq(ImageHeader.read_size(jpg), Vector2i(795, 555), "JPEG size from the SOF marker")
	var png := sandbox_abs("hdr/a.png")
	Fixture.write_png(png, 37, Color.RED)
	check_eq(ImageHeader.read_size(png), Vector2i(37, 37), "PNG size from IHDR")
	var gif := sandbox_abs("hdr/g.gif")
	Fixture.write_bytes(gif, Fixture.GIF_BYTES)
	check_eq(ImageHeader.read_size(gif), Vector2i(795, 555), "GIF logical screen size")
	var webp := sandbox_abs("hdr/w.webp")
	var img := Image.create(50, 30, false, Image.FORMAT_RGB8)
	img.fill(Color.BLUE)
	img.save_webp(webp)
	check_eq(ImageHeader.read_size(webp), Vector2i(50, 30), "WebP size")
	check_eq(ImageHeader.read_size(sandbox_abs("hdr/missing.png")), Vector2i.ZERO, "missing file -> ZERO")
	var txt := sandbox_abs("hdr/t.jpg")
	write_text(txt, "this is not an image at all, just text long enough")
	check_eq(ImageHeader.read_size(txt), Vector2i.ZERO, "text named .jpg -> ZERO")


func _test_party_catalog() -> void:
	section("PartyCatalog")
	check_eq(PartyCatalog.parse("Human_Fighter3.png"), {"race": "Human", "class": "Fighter", "variant": 3}, "Race_ClassN")
	check_eq(PartyCatalog.parse("Half_Elf_Bard.png"), {"race": "Half-Elf", "class": "Bard", "variant": 1}, "3 parts: race joins the leading parts (display name)")
	check_eq(PartyCatalog.parse("HalfOrc_Barbarian.png")["race"], "Half-Orc", "HalfOrc displays as Half-Orc")
	check_eq(PartyCatalog.parse("Artificer.png"), {"race": "", "class": "Artificer", "variant": 1}, "a standalone class applies to every race")
	check_eq(PartyCatalog.parse("Tortle.png"), {"race": "Tortle", "class": "", "variant": 1}, "a lone race has no class")
	var files := PackedStringArray(["Human_Fighter.png", "Human_Fighter2.png", "Elf_Cleric.png", "Artificer.png", "Tortle.png"])
	check_eq(PartyCatalog.races(files), ["Elf", "Human"], "races listed from race/class files only")
	check_eq(PartyCatalog.classes(files), ["Artificer", "Cleric", "Fighter"], "classes sorted")
	check(PartyCatalog.matches("Artificer.png", "Elf", "") and PartyCatalog.matches("Elf_Cleric.png", "Elf", "Cleric")
		and not PartyCatalog.matches("Human_Fighter.png", "Elf", "") and not PartyCatalog.matches("Tortle.png", "Elf", ""),
		"filter: standalone classes match any race, lone races only their own")
