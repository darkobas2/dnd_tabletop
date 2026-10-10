extends RefCounted

## The ⋯ menu's "Token outline" and "Mini size" on the open tables (sandbox copy of the Forest fixture): the party
## and the monsters draw at the same size, and the 2D tokens and 3D standees follow a changed setting at once.
## Run by tests/media/test_token_art.gd through run_suite().

const MAP_FILE := "Witchs Herbgarden - 32x22.jpg"

var t # the test script (assertions.gd)
var S: Node


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	var base: String = t.sandbox_abs("token_art_suite")
	var lib := base.path_join("map_library")
	var map_path := lib.path_join("Forest/" + MAP_FILE)
	t.copy_file(t.fixture_file("map_library/Forest/" + MAP_FILE), map_path)
	t.copy_file(t.fixture_file("map_library/Forest/config.json"), lib.path_join("Forest/config.json"))
	t.copy_file(t.fixture_file("map_library/config.json"), lib.path_join("config.json"))
	ConfigManager.base_dir_override = base
	RecoveryStore.base_dir = base.path_join("recovery")
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	S.start_encounter(map_path, Vector2i.ZERO)
	await _test_2d()
	await _test_3d()
	S.end_encounter()
	TokenDisplay.set_outline_mode(TokenArt.OUTLINE_THIN)
	TokenDisplay.set_mini_size_percent(100)
	ConfigManager.base_dir_override = ""


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _settle() -> void:
	var t0 := Time.get_ticks_msec()
	while TokenArt.is_busy() and Time.get_ticks_msec() - t0 < 20000:
		await t.process_frame
	await _frames(2)


## The ⋯ submenu titled [param title] (filled the way opening the menu fills it), or null.
func _submenu(hud: TabletopHUD, title: String) -> PopupMenu:
	hud.top_bar._fill_more_menu()
	var m := hud.top_bar.more_button.get_popup()
	for i in m.item_count:
		if m.get_item_text(i) == title:
			return m.get_item_submenu_node(i)
	return null


func _test_2d() -> void:
	t.section("2D: party and monsters, the ⋯ Token outline menu")
	S.goto_tabletop_2d()
	await _frames(4)
	var t2 := t.current_scene as TabletopController
	if not t.check(t2 != null, "2D table opened"):
		return
	for i in 600:
		if t2.map_decided:
			break
		await t.process_frame
	await _settle()
	var cell := t2.geometry().cell_px
	var heights := {}
	var all_art := true
	for id: String in t2.tokens:
		var tok: TokenItem = t2.tokens[id]
		if tok._art == null:
			all_art = false
			continue
		heights[id] = tok.sprite.scale.x * maxi(tok._art.content.size.x, tok._art.content.size.y)
	t.check(all_art and heights.size() == t2.tokens.size(), "every token shows processed art (%d)" % heights.size())
	var same := true
	for k: String in heights:
		same = same and absf(float(heights[k]) - 0.85 * cell) < 0.6
	t.check(same, "PCs and monsters (all Medium, 100 %%) draw 0.85 of a %.0f px cell: %s" % [cell, str(heights.values().map(func(v: float) -> int: return roundi(v)))])
	var sub := _submenu(t2.hud, "🖼 Token outline")
	t.check(sub != null and sub.item_count == 3 and sub.is_item_checked(0), "⋯ → 🖼 Token outline ▸ Thin black (checked) / None / Original")
	t.check(_submenu(t2.hud, "🧍 Mini size") == null, "Mini size is a 3D-only item")
	var tok0: TokenItem = t2.tokens.values()[0]
	var before := tok0.sprite.texture
	sub.id_pressed.emit(1)
	await _settle()
	t.check(TokenDisplay.outline_mode() == TokenArt.OUTLINE_NONE and bool(S.get_setting(TokenDisplay.SETTING_OUTLINE) == "none"), "choosing None stores it")
	var none_art := TokenArt.get_cached(tok0.creature.token_path, TokenArt.OUTLINE_NONE)
	t.check(none_art != null and tok0.sprite.texture == none_art.texture and before != tok0.sprite.texture, "the open 2D tokens switch to the new art")
	sub = _submenu(t2.hud, "🖼 Token outline")
	t.check(sub != null and sub.is_item_checked(1) and not sub.is_item_checked(0), "the menu shows the current choice")
	sub.id_pressed.emit(0)
	await _settle()


func _test_3d() -> void:
	t.section("3D: party and monsters, the ⋯ Mini size menu")
	S.goto_tabletop_3d()
	await _frames(4)
	var t3 := t.current_scene as Tabletop3DController
	if not t.check(t3 != null, "3D table opened"):
		return
	for i in 600:
		if t3.board.map_loaded:
			break
		await t.process_frame
	await _settle()
	var ok := true
	var party_h := []
	var monster_h := []
	for id: String in t3.standees:
		var st: StandeeMiniature = t3.standees[id]
		if st._art == null:
			ok = false
			continue
		ok = ok and Vector2(st.art_w, st.art_h).is_equal_approx(TokenDisplay.mini_box(st.creature, st._art.aspect())) and st.art_h <= 1.301 and st.art_w <= 1.001
		(party_h if st.creature.is_player else monster_h).append(snappedf(st.art_h, 0.01))
	t.check(ok, "every standee: a Medium figure at most 1.3 cells tall and one cell wide (party %s, monsters %s)" % [party_h, monster_h])
	var st0: StandeeMiniature = t3.standees.values()[0]
	var h0 := st0.art_h
	var sub := _submenu(t3.hud, "🧍 Mini size")
	t.check(sub != null and sub.item_count == 7 and sub.is_item_checked(3), "⋯ → 🧍 Mini size ▸ 70 … 130 %, 100 % checked")
	sub.id_pressed.emit(5) # 120 %
	await _frames(1)
	t.check(TokenDisplay.mini_size_percent() == 120 and is_equal_approx(st0.art_h, h0 * 1.2), "120 %%: the standees grow at once (%.2f -> %.2f)" % [h0, st0.art_h])
	var outline := _submenu(t3.hud, "🖼 Token outline")
	t.check(outline != null, "Token outline is in the 3D ⋯ menu too")
	if outline != null:
		outline.id_pressed.emit(2)
		await _settle()
		var orig := TokenArt.get_cached(st0.creature.token_path, TokenArt.OUTLINE_ORIGINAL)
		t.check(orig != null and st0._sprite.texture == orig.texture and is_equal_approx(st0.art_h, TokenDisplay.mini_box(st0.creature, orig.aspect()).y),
			"Original: the standees show the untouched art, sized by its drawn part")
