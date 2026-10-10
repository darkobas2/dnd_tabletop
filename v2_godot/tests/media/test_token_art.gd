extends "res://tests/lib/assertions.gd"

## TokenArt and TokenDisplay: the white sticker rim removed on synthetic tokens (inner whites kept, the thin dark
## outline drawn), the guards (no rim, all white, gaps), the worker + disk cache, the size rules (a padded PC and a
## monster draw the same size, 3D heights per size class, "Mini size"), the remembered settings and the processed bytes
## the player view serves. token_art_suite.gd checks the ⋯ menu and the open 2D / 3D tables.
## Run: godot --headless --path . -s res://tests/media/test_token_art.gd

const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"
const RIM := 6
const BODY_R := 36.0

var S: Node
var PV: Node
var base := ""
var events: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	base = sandbox_abs("token_art")
	DirAccess.make_dir_recursive_absolute(base)
	S.load_settings(base.path_join("settings.cfg"))
	TokenArt.cache_dir = base.path_join("cache")
	TokenArt.clear()
	TokenDisplay.events.changed.connect(func(what: StringName) -> void: events.append(what))
	_test_rim_removal()
	_test_guards()
	await _test_cache()
	_test_size_rules()
	await _test_padded_pc_vs_monster()
	await _test_3d_heights()
	_test_settings()
	await _test_player_view()
	await run_suite("res://tests/media/token_art_suite.gd")
	TokenArt.cache_dir = TokenArt.DEFAULT_CACHE_DIR
	reset_sandbox()
	finish()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _wait_art() -> void:
	var t0 := Time.get_ticks_msec()
	while TokenArt.is_busy() and Time.get_ticks_msec() - t0 < 15000:
		await process_frame


## A sticker token: a dark-red body with its own black outline, a white eye and highlight inside it, a white rim
## of RIM px around it, transparent outside.
static func _sticker(size: int = 120) -> Image:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var c := Vector2(size, size) * 0.5
	var eye := c + Vector2(-10, -8)
	for y in size:
		for x in size:
			var p := Vector2(x + 0.5, y + 0.5)
			var d := p.distance_to(c)
			var col := Color(0, 0, 0, 0)
			if d <= BODY_R - 2.0:
				col = Color8(150, 40, 40)
				if p.distance_to(eye) <= 4.0:
					col = Color.WHITE
				elif p.distance_to(eye) <= 6.0:
					col = Color8(10, 10, 10)
				elif x >= c.x + 6 and x < c.x + 14 and y >= c.y and y < c.y + 12:
					col = Color(0.97, 0.97, 0.97) # an armour highlight
			elif d <= BODY_R:
				col = Color8(10, 10, 10)
			elif d <= BODY_R + RIM:
				col = Color.WHITE
			img.set_pixel(x, y, col)
	return img


## The pixel at [param center_offset] from the image center (transparent outside the canvas).
static func _at(img: Image, center_offset: Vector2) -> Color:
	var p := Vector2i((Vector2(img.get_size()) * 0.5 + center_offset).floor())
	if p.x < 0 or p.y < 0 or p.x >= img.get_width() or p.y >= img.get_height():
		return Color(0, 0, 0, 0)
	return img.get_pixel(p.x, p.y)


func _test_rim_removal() -> void:
	section("rim removal on a synthetic sticker")
	var src := _sticker()
	var orig: Dictionary = TokenArt.process_image(src, TokenArt.OUTLINE_ORIGINAL)
	var none: Dictionary = TokenArt.process_image(src, TokenArt.OUTLINE_NONE)
	var thin: Dictionary = TokenArt.process_image(src, TokenArt.OUTLINE_THIN)
	var o: Image = orig["image"]
	var n: Image = none["image"]
	var t: Image = thin["image"]
	check(orig["rim"] == 0 and _at(o, Vector2(BODY_R + RIM * 0.5, 0)).is_equal_approx(Color.WHITE), "Original keeps the white rim")
	check(absi(o.get_used_rect().size.x - int(2 * (BODY_R + RIM))) <= 1, "Original is trimmed to the drawn part, rim included (%s)" % o.get_used_rect())
	check(int(none["rim"]) > 1000 and _at(n, Vector2(BODY_R + RIM * 0.5, 0)).a == 0.0 and _at(n, Vector2(0, BODY_R + 2.5)).a == 0.0,
		"None: the rim is gone (%d px removed)" % none["rim"])
	var used := n.get_used_rect()
	check(absi(used.size.x - int(2 * BODY_R)) <= 2 and absi(used.size.y - int(2 * BODY_R)) <= 2, "None: the drawn part is the body only (%s)" % used)
	check(_at(n, Vector2(-10, -8)).is_equal_approx(Color.WHITE) and _at(t, Vector2(-10, -8)).is_equal_approx(Color.WHITE),
		"the white eye inside the art stays (enclosed by the art's outline)")
	check(_at(n, Vector2(9, 5)).r > 0.95 and _at(n, Vector2(9, 5)).a == 1.0, "the white highlight inside stays")
	check(_at(n, Vector2(0, 20)).is_equal_approx(Color8(150, 40, 40)), "the body color is untouched")
	var just_out := _at(t, Vector2(BODY_R + 0.5, 0))
	check(just_out.a > 0.95 and just_out.get_luminance() < 0.12 and _at(t, Vector2(0, -BODY_R - 1.5)).a > 0.5,
		"Thin black: a dark outline right outside the art (%s)" % just_out)
	check(_at(t, Vector2(BODY_R + 4.5, 0)).a == 0.0, "Thin black: the outline is thin (nothing 4.5 px out)")
	var w := t.get_used_rect().size.x - n.get_used_rect().size.x
	check(w >= 2 and w <= 6, "outline ~1.5-2.5 px each side at this size (%d px wider)" % w)
	check(t.get_width() == t.get_height() and n.get_width() == n.get_height() and o.get_width() == o.get_height(),
		"every result is a square canvas with the drawn part centered")
	check(t.has_mipmaps() == false and t.get_format() == Image.FORMAT_RGBA8, "RGBA8 without mipmaps (they are made on the worker afterwards)")


func _test_guards() -> void:
	section("guards: no rim, all white, gaps, big art")
	# white wings reaching the edge but no sticker: the outer edge is half dark, so nothing is removed
	var wings := Image.create_empty(100, 60, false, Image.FORMAT_RGBA8)
	wings.fill_rect(Rect2i(30, 0, 40, 60), Color8(60, 60, 140))
	wings.fill_rect(Rect2i(5, 15, 25, 20), Color.WHITE)
	wings.fill_rect(Rect2i(70, 15, 25, 20), Color.WHITE)
	var w: Dictionary = TokenArt.process_image(wings, TokenArt.OUTLINE_NONE)
	check(w["rim"] == 0 and (w["image"] as Image).get_used_rect().size == Vector2i(90, 60), "white wings without a sticker rim are kept")
	var blank := Image.create_empty(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			if Vector2(x + 0.5, y + 0.5).distance_to(Vector2(32, 32)) <= 28.0:
				blank.set_pixel(x, y, Color.WHITE)
	var b: Dictionary = TokenArt.process_image(blank, TokenArt.OUTLINE_NONE)
	check(b["rim"] == 0 and (b["image"] as Image).get_used_rect().size.x >= 55, "an all-white token is left alone")
	# two legs: the rim fills the gap between them deeper than its own thickness
	var legs := Image.create_empty(80, 90, false, Image.FORMAT_RGBA8)
	legs.fill_rect(Rect2i(4, 4, 72, 82), Color.WHITE)
	legs.fill_rect(Rect2i(12, 10, 20, 70), Color8(30, 90, 30))
	legs.fill_rect(Rect2i(48, 10, 20, 70), Color8(30, 90, 30))
	legs.fill_rect(Rect2i(12, 10, 56, 14), Color8(30, 90, 30))
	var g: Dictionary = TokenArt.process_image(legs, TokenArt.OUTLINE_NONE)
	var gi: Image = g["image"]
	var gu := gi.get_used_rect()
	check(gi.get_pixel(gu.position.x + 28, gu.position.y + 50).a == 0.0, "the white filling the gap between the legs goes with the rim")
	var big := Image.create_empty(1400, 1000, false, Image.FORMAT_RGBA8)
	big.fill_rect(Rect2i(100, 50, 1200, 900), Color8(90, 60, 30))
	var bg: Dictionary = TokenArt.process_image(big, TokenArt.OUTLINE_ORIGINAL)
	var bu := (bg["image"] as Image).get_used_rect()
	check(maxi(bu.size.x, bu.size.y) == TokenArt.MAX_SIDE and is_equal_approx(float(bg["source_fill"]), 1200.0 / 1400.0),
		"big art is scaled to MAX_SIDE; source_fill measures the original (%s, %.3f)" % [bu, bg["source_fill"]])


func _test_cache() -> void:
	section("worker + disk cache keyed by path, mtime and mode")
	var path := base.path_join("tokens/Sticker.png")
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	_sticker().save_png(path)
	var got: Array = []
	TokenArt.request(path, func(a: TokenArt.Art) -> void: got.append(a), TokenArt.OUTLINE_THIN)
	check(got.is_empty() and TokenArt.is_busy(), "processed off the main thread (nothing yet)")
	await _wait_art()
	var art: TokenArt.Art = got[0] if got.size() == 1 else null
	check(art != null and art.texture != null and not art.image.has_mipmaps() and art.file.begins_with(ProjectSettings.globalize_path(TokenArt.cache_dir))
		and FileAccess.file_exists(art.file), "ready: texture, the image for picking (no CPU mipmaps kept) and a PNG in the cache")
	check(art != null and art.content == art.image.get_used_rect() and art.fill() > 0.9, "content = the drawn part (fill %.2f)" % (art.fill() if art else 0.0))
	var again: Array = []
	TokenArt.request(path, func(a: TokenArt.Art) -> void: again.append(a), TokenArt.OUTLINE_THIN)
	check(again.size() == 1 and again[0] == art, "a second request is answered from memory at once")
	TokenArt.clear()
	var t0 := Time.get_ticks_usec()
	var from_disk: Array = []
	TokenArt.request(path, func(a: TokenArt.Art) -> void: from_disk.append(a), TokenArt.OUTLINE_THIN)
	await _wait_art()
	var reread: TokenArt.Art = from_disk[0] if from_disk.size() == 1 else null
	check(reread != null and reread.file == art.file and reread.content == art.content, "after a restart the cached PNG is read back (%.0f ms)" % ((Time.get_ticks_usec() - t0) / 1000.0))
	var files_before := DirAccess.get_files_at(ProjectSettings.globalize_path(TokenArt.cache_dir)).size()
	OS.delay_msec(1100) # the next save gets another mtime
	var changed := _sticker(140)
	changed.save_png(path)
	var redo: Array = []
	TokenArt.request(path, func(a: TokenArt.Art) -> void: redo.append(a), TokenArt.OUTLINE_THIN)
	await _wait_art()
	check(redo.size() == 1 and redo[0].file != art.file and DirAccess.get_files_at(ProjectSettings.globalize_path(TokenArt.cache_dir)).size() == files_before + 1,
		"a changed file (mtime) is processed again into a new cache entry")
	var none_art: Array = []
	TokenArt.request(path, func(a: TokenArt.Art) -> void: none_art.append(a), TokenArt.OUTLINE_NONE)
	var orig_art: Array = []
	TokenArt.request(path, func(a: TokenArt.Art) -> void: orig_art.append(a), TokenArt.OUTLINE_ORIGINAL)
	await _wait_art()
	check(none_art.size() == 1 and none_art[0].file != redo[0].file and orig_art.size() == 1 and orig_art[0].file == "",
		"each mode has its own entry; Original is not cached on disk")
	var missing: Array = []
	TokenArt.request(base.path_join("tokens/nope.png"), func(a: TokenArt.Art) -> void: missing.append(a), TokenArt.OUTLINE_THIN)
	TokenArt.request("", func(a: TokenArt.Art) -> void: missing.append(a), TokenArt.OUTLINE_THIN)
	await _wait_art()
	check(missing.size() == 2 and missing[0] == null and missing[1] == null, "a missing file or no path answers null (initials on the base)")


static func _creature(size: String, scale: float, pc: bool) -> CreatureState:
	var c := CreatureState.create("C", 10)
	c.size_category = size
	c.token_scale = scale
	c.is_player = pc
	return c


func _test_size_rules() -> void:
	section("size classes and the token_scale nudge")
	var expect := {"Tiny": 0.5, "Small": 0.85, "Medium": 0.85, "Large": 1.7, "Huge": 2.55, "Gargantuan": 3.4}
	for size: String in expect:
		check(is_equal_approx(TokenDisplay.content_cells_2d(_creature(size, 1.0, false)), expect[size]), "2D: %s art spans %.2f cells" % [size, expect[size]])
	var pc := _creature("Medium", 1.0, true)
	var npc := _creature("Medium", 1.0, false)
	check(is_equal_approx(TokenDisplay.content_cells_2d(pc), TokenDisplay.content_cells_2d(npc)), "a Medium PC and a Medium monster: the same size")
	for legacy: float in [1.37, 1.53, 1.71, 2.0]:
		var big_pc := _creature("Medium", legacy, true)
		var k := TokenDisplay.content_cells_2d(big_pc) / TokenDisplay.content_cells_2d(npc)
		var k3 := TokenDisplay.mini_box(big_pc, 0.6, 1.0).y / TokenDisplay.mini_box(npc, 0.6, 1.0).y
		check(big_pc.get_footprint() == 1 and is_equal_approx(k, 1.0) and is_equal_approx(k3, 1.0),
			"a PC at V1's %d %% party size stays 1x1, as big as a Medium monster in 2D and 3D (%.3f, %.3f)" % [roundi(legacy * 100), k, k3])
	var small_pc := _creature("Medium", 0.9, true)
	check(is_equal_approx(TokenDisplay.content_cells_2d(small_pc), 0.85 * 0.9), "a PC below 100 % still draws smaller")
	var big_npc := _creature("Medium", 1.25, false)
	check(TokenDisplay.content_cells_2d(big_npc) > TokenDisplay.content_cells_2d(npc), "a monster above 100 % is nudged bigger")
	var v1_large := _creature("Medium", 2.0, false)
	check(TokenDisplay.size_class(v1_large) == TokenDisplay.LARGE and is_equal_approx(TokenDisplay.relative_scale(v1_large), 1.0)
		and is_equal_approx(TokenDisplay.content_cells_2d(v1_large), 1.7), "a V1 NPC at 200 % is Large (2x2), not a Large nudged bigger")
	var familiar := _creature("Medium", 0.5, false)
	check(TokenDisplay.size_class(familiar) == TokenDisplay.TINY and is_equal_approx(TokenDisplay.content_cells_2d(familiar), 0.5), "a V1 familiar at 50 % is Tiny")
	check(is_equal_approx(TokenDisplay.size_nudge(0.5), TokenDisplay.NUDGE_MIN) and is_equal_approx(TokenDisplay.size_nudge(0.9), 0.9)
		and is_equal_approx(TokenDisplay.size_nudge(9.0), TokenDisplay.NUDGE_MAX) and is_equal_approx(TokenDisplay.size_nudge(2.0), 1.1),
		"token_scale only nudges: 80 % fully, up gently, clamped to 0.8..1.25")
	var art_fill := 0.95
	var web := TokenDisplay.web_scale(npc, art_fill)
	check(absf(web * TokenDisplay.WEB_TOKEN_CELLS * art_fill - 0.85) < 0.002, "the browser draws the drawn part 0.85 cells wide too (token_scale %.3f)" % web)


## Art with the same drawn figure: [param pad] transparent px around it.
func _figure_png(file: String, pad: int) -> String:
	var fig := Image.create_empty(80 + pad * 2, 92 + pad * 2, false, Image.FORMAT_RGBA8)
	fig.fill_rect(Rect2i(pad, pad, 80, 92), Color8(60, 80, 160))
	fig.fill_rect(Rect2i(pad + 20, pad + 10, 40, 30), Color8(230, 190, 150))
	var path := base.path_join("tokens").path_join(file)
	fig.save_png(path)
	return path


func _test_padded_pc_vs_monster() -> void:
	section("2D: a padded PC and a monster draw their content at the same size")
	var geo := GridGeometry.new(20, Vector2(1000, 700)) # 50 px cells
	var pc := _creature("Medium", 1.0, true)
	pc.token_path = _figure_png("pc_padded.png", 85) # 250 x 262, the figure ~1/3 of it
	var mon := _creature("Medium", 1.0, false)
	mon.token_path = _figure_png("monster_tight.png", 2)
	var tp := TokenItem.new(pc)
	var tm := TokenItem.new(mon)
	root.add_child(tp)
	root.add_child(tm)
	tp.setup(pc, geo)
	tm.setup(mon, geo)
	await _wait_art()
	await _frames(2)
	var hp := tp.sprite.scale.y * tp._art.content.size.y if tp._art != null else 0.0
	var hm := tm.sprite.scale.y * tm._art.content.size.y if tm._art != null else 0.0
	check(hp > 0.0 and absf(hp - hm) < 0.5, "same drawn height on the table: PC %.1f px, monster %.1f px" % [hp, hm])
	check(absf(hm - 0.85 * 50.0) < 0.6, "a Medium figure spans 0.85 of a 50 px cell (%.1f px)" % hm)
	check(tp.sprite.offset.length() < 1.0, "the drawn part is centered on the token")
	pc.token_scale = 1.71
	tp.refresh(&"stats")
	var hp_legacy := tp.sprite.scale.y * tp._art.content.size.y
	check(absf(hp_legacy - hm) < 0.5, "the PC's old 171 %% party size does not enlarge it (%.1f px vs %.1f px)" % [hp_legacy, hm])
	tp.queue_free()
	tm.queue_free()
	await _frames(1)


func _test_3d_heights() -> void:
	section("3D: figure heights by size class, Mini size")
	var tall := base.path_join("tokens/tall.png")
	var img := Image.create_empty(60, 120, false, Image.FORMAT_RGBA8)
	img.fill(Color8(120, 70, 50))
	img.save_png(tall)
	var stands: Array[StandeeMiniature] = []
	var sizes: PackedStringArray = ["Tiny", "Small", "Medium", "Large", "Huge", "Gargantuan"]
	for s in sizes:
		var c := _creature(s, 1.0, false)
		c.token_path = tall
		var st := StandeeMiniature.new()
		root.add_child(st)
		st.setup(c)
		stands.append(st)
	await _wait_art()
	await _frames(1)
	for i in sizes.size():
		var st := stands[i]
		check(is_equal_approx(st.art_h, TokenDisplay.MINI_HEIGHT[i]) and is_equal_approx(st.base_radius, TokenDisplay.BASE_RADIUS[i]) and st._sprite.visible,
			"%s: %.2f cells tall on a base %.2f wide" % [sizes[i], st.art_h, st.base_radius * 2.0])
	var med := stands[2]
	check(is_equal_approx(med.art_h, 1.3) and is_equal_approx(med.base_radius * 2.0, 0.8), "a Medium mini is 1.3 cells tall on a 0.8-cell base")
	var wide := Image.create_empty(200, 100, false, Image.FORMAT_RGBA8)
	wide.fill(Color8(70, 90, 50))
	wide.save_png(base.path_join("tokens/wide.png"))
	var wc := _creature("Medium", 1.0, false)
	wc.token_path = base.path_join("tokens/wide.png")
	var ws := StandeeMiniature.new()
	root.add_child(ws)
	ws.setup(wc)
	await _wait_art()
	check(is_equal_approx(ws.art_w, 1.0) and ws._art != null and is_equal_approx(ws.art_h, 1.0 / ws._art.aspect()),
		"a wide Medium creature stays one cell wide (%.2f x %.2f)" % [ws.art_w, ws.art_h])
	TokenDisplay.set_mini_size_percent(130)
	check(is_equal_approx(med.art_h, 1.3 * 1.3) and is_equal_approx(med.base_radius, 0.4), "Mini size 130 %: open standees grow at once, bases stay")
	TokenDisplay.set_mini_size_percent(70)
	check(is_equal_approx(med.art_h, 1.3 * 0.7), "Mini size 70 %")
	TokenDisplay.set_mini_size_percent(100)
	for st in stands:
		st.queue_free()
	ws.queue_free()
	await _frames(1)


func _test_settings() -> void:
	section("settings are remembered")
	var cfg := base.path_join("settings.cfg")
	events.clear()
	check(TokenDisplay.outline_mode() == TokenArt.OUTLINE_THIN, "Thin black by default")
	TokenDisplay.set_outline_mode(TokenArt.OUTLINE_NONE)
	TokenDisplay.set_outline_mode(TokenArt.OUTLINE_NONE)
	TokenDisplay.set_mini_size_percent(250)
	check(events == [&"outline", &"mini_size"], "one event per real change (%s)" % str(events))
	S.load_settings(cfg)
	check(TokenDisplay.outline_mode() == TokenArt.OUTLINE_NONE and TokenDisplay.mini_size_percent() == TokenDisplay.MINI_SIZE_MAX,
		"read back from settings.cfg: none, Mini size clamped to %d %%" % TokenDisplay.MINI_SIZE_MAX)
	S.set_setting(TokenDisplay.SETTING_OUTLINE, "purple")
	check(TokenDisplay.outline_mode() == TokenArt.OUTLINE_THIN, "an unknown value falls back to Thin black")
	var rows := TokenDisplay.outline_menu()
	check(rows.size() == 3 and rows[0][1] == true and rows[1][1] == false, "⋯ menu rows: three modes, the current one checked")
	(rows[2][2] as Callable).call()
	check(TokenDisplay.outline_mode() == TokenArt.OUTLINE_ORIGINAL, "a menu row's action sets the mode")
	var sizes := TokenDisplay.mini_size_menu()
	check(sizes.size() == 7 and str(sizes[0][0]).begins_with("70") and str(sizes[6][0]).begins_with("130") and sizes[6][1] == true, "Mini size rows 70-130 %")
	TokenDisplay.set_mini_size_percent(100)
	TokenDisplay.set_outline_mode(TokenArt.OUTLINE_THIN)


func _test_player_view() -> void:
	section("player view: /token/<id> serves the processed art")
	var lib := base.path_join("map_library")
	var map_path := lib.path_join("Forest/" + MAP_FILE)
	copy_file(fixture_file("map_library/Forest/" + MAP_FILE), map_path)
	copy_file(fixture_file("map_library/Forest/config.json"), lib.path_join("Forest/config.json"))
	copy_file(fixture_file("map_library/config.json"), lib.path_join("config.json"))
	ConfigManager.base_dir_override = base
	S.set_setting("grid_autodetect", false)
	S.start_encounter(map_path, Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	var enc: EncounterState = S.encounter
	var pc: CreatureState = null
	for c in enc.creatures:
		if c.is_player:
			pc = c
			break
	var sticker := base.path_join("tokens/pv_sticker.png")
	_sticker().save_png(sticker)
	var original := FileAccess.get_file_as_bytes(sticker)
	enc.update_creature(pc.id, {"token_path": sticker})
	var port := 18960
	while PV.start(port) != OK and port < 19100:
		port += 7
	var p := TcpProbe.new(self)
	check(await p.connect_to(PV.get_port()), "connected")
	var r: Dictionary = {}
	for i in 100:
		r = await p.request("GET", "/token/" + pc.id)
		if r.get("status") == 200 and r["body"] != original:
			break
		await _frames(3)
	var art := TokenArt.get_cached(sticker, TokenArt.OUTLINE_THIN)
	check(art != null and r.get("status") == 200 and r["headers"]["content-type"] == "image/png" and r["body"] == FileAccess.get_file_as_bytes(art.file),
		"/token/<id> -> the processed PNG (once ready; the original until then)")
	var served := Image.new()
	check(served.load_png_from_buffer(r.get("body", PackedByteArray())) == OK and served.get_width() == served.get_height()
		and _at(served, Vector2(BODY_R + RIM * 0.5 + 1.0, 0)).a == 0.0 and _at(served, Vector2(BODY_R + 0.5, 0)).get_luminance() < 0.12
		and _at(served, Vector2(-10, -8)).is_equal_approx(Color.WHITE), "the served bytes: square, rim gone, thin dark outline, white eye kept")
	r = await p.request("GET", "/token/%s/original" % pc.id)
	check(r.get("status") == 200 and r["body"] == original, "/token/<id>/original -> the file itself")
	r = await p.request("GET", "/token/%s/other" % pc.id)
	check(r.get("status") == 404, "no other sub-path")
	p.close()
	var st: Dictionary = PV.get_state_snapshot(false)
	var entry: Dictionary = {}
	for c: Dictionary in st["creatures"]:
		if c["id"] == pc.id:
			entry = c
	var stamp := TokenArt.file_stamp(sticker)
	check(str(entry.get("token_url", "")) == "/token/%s?v=%s-t%d" % [pc.id, stamp, TokenArt.PROCESS_VERSION], "token_url tagged with the processed art (%s)" % entry.get("token_url", ""))
	check(is_equal_approx(float(entry.get("token_scale", 0.0)), TokenDisplay.web_scale(pc, art.fill())), "token_scale draws the drawn part at its 2D size (%s)" % str(entry.get("token_scale")))
	TokenDisplay.set_outline_mode(TokenArt.OUTLINE_NONE)
	var url := ""
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 10000:
		st = PV.get_state_snapshot(false)
		for c: Dictionary in st["creatures"]:
			if c["id"] == pc.id:
				url = str(c["token_url"])
		if url.ends_with("-n%d" % TokenArt.PROCESS_VERSION):
			break
		await process_frame
	check(url.ends_with("-n%d" % TokenArt.PROCESS_VERSION), "switching to None re-tags the URL, so browsers refetch (%s)" % url)
	TokenDisplay.set_outline_mode(TokenArt.OUTLINE_ORIGINAL)
	await _wait_art()
	st = PV.get_state_snapshot(false)
	for c: Dictionary in st["creatures"]:
		if c["id"] == pc.id:
			url = str(c["token_url"])
	check(url == "/token/%s?v=%s" % [pc.id, stamp], "Original: the plain file version again")
	TokenDisplay.set_outline_mode(TokenArt.OUTLINE_THIN)
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
