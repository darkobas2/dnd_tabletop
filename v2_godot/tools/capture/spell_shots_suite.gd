extends RefCounted

## The work of tools/capture/spell_shots.gd: user://spell_fixture with four characters linked to the Forest map's player
## creatures (by their earlier sprites), then each shot on the 2D table.

const FIXTURE := "user://spell_fixture"
const CATEGORY := "Forest"
const MAP := "Witchs Herbgarden - 32x22.jpg"
const TOKEN_DIRS: PackedStringArray = ["monster_tokens", "player_sprites", "summon_tokens"]

var tree: SceneTree
var session: Node
var out_dir: String = ""
var tag: String = ""
var fixture: String = ""
## "ilse" (2024 wizard 5), "tor" (2024 fighter 3), "vex" (2024 warlock 5), "kael" (2014 barbarian 5) -> character id
var ids: Dictionary = {}


func run(p_tree: SceneTree, shots: PackedStringArray, p_out_dir: String, p_tag: String) -> bool:
	tree = p_tree
	session = tree.root.get_node("Session")
	out_dir = ConfigManager.absolute_path(p_out_dir)
	tag = p_tag
	DirAccess.make_dir_recursive_absolute(out_dir)
	var real_base := ConfigManager.get_base_dir()
	fixture = ConfigManager.absolute_path(FIXTURE)
	if not _build_fixture(real_base):
		return false
	var prev_override := ConfigManager.base_dir_override
	var prev_settings: String = session.settings_path
	ConfigManager.base_dir_override = fixture
	session.load_settings(fixture.path_join("settings.cfg"))
	session.set_setting("grid_autodetect", false)
	make_characters()
	var ok := true
	for shot in shots:
		ok = await _shot(shot) and ok
	session.end_encounter()
	ConfigManager.base_dir_override = prev_override
	session.load_settings(prev_settings)
	return ok


func _build_fixture(real_base: String) -> bool:
	var lib := fixture.path_join("map_library")
	_remove_tree(lib)
	_remove_tree(fixture.path_join(CharacterStore.FOLDER))
	DirAccess.make_dir_recursive_absolute(lib.path_join(CATEGORY))
	var adv := real_base.path_join("map_library/config.json")
	if FileAccess.file_exists(adv) and SafeFiles.copy_file(adv, lib.path_join("config.json")) != OK:
		push_error("spell_shots: cannot copy " + adv)
		return false
	var src := real_base.path_join("map_library").path_join(CATEGORY)
	for f in DirAccess.get_files_at(src):
		if f == MAP or f == "config.json":
			SafeFiles.copy_file(src.path_join(f), lib.path_join(CATEGORY).path_join(f))
	var da := DirAccess.open(fixture)
	for d in TOKEN_DIRS:
		var link := fixture.path_join(d)
		if DirAccess.dir_exists_absolute(link) or not DirAccess.dir_exists_absolute(real_base.path_join(d)):
			continue
		if da == null or da.create_link(real_base.path_join(d), link) != OK:
			push_warning("spell_shots: cannot link %s; token art will be missing" % d)
	return true


func _remove_tree(path: String) -> void:
	if not path.begins_with(fixture) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to


## Four characters, each with its own art and a Forest creature's sprite as an earlier one.
func make_characters() -> void:
	var db24 := RulesDB.load_ruleset("srd-5.2.1")
	var db14 := RulesDB.load_ruleset("srd-5.1")
	var ilse := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Ilse Varn", "player": "Ana", "sprite": "Elf_Wizard.png",
		"species": "elf", "lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1},
		"class": "wizard", "subclass": "evoker", "level": 5,
		"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, db24)
	ilse["sprite_aliases"] = ["Elf_Cleric2.png"]
	ilse["spells"] = {"wizard": {"cantrips": ["fire-bolt", "light", "mage-hand", "prestidigitation"],
		"spellbook": ["magic-missile", "shield", "mage-armor", "detect-magic", "sleep", "misty-step", "scorching-ray", "web",
			"fireball", "counterspell", "thunderwave", "burning-hands"],
		"prepared": ["magic-missile", "shield", "mage-armor", "misty-step", "scorching-ray", "fireball", "counterspell", "web", "sleep"]}}
	ilse["advancement"] = {"mode": "xp", "xp": 14500}
	ilse["state"]["slots_used"] = [1, 0, 0, 0, 0, 0, 0, 0, 0]
	ids["ilse"] = _save(ilse)
	var tor := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Torvald", "player": "Marko", "sprite": "Dwarf_Fighter.png",
		"species": "dwarf", "background": "soldier", "background_increases": {"STR": 2, "CON": 1}, "class": "fighter",
		"subclass": "champion", "level": 3, "scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, db24)
	tor["sprite_aliases"] = ["Artificer.png"]
	tor["overrides"]["ac"] = 18
	tor["advancement"] = {"mode": "milestone", "xp": 2700, "milestone_level": 4}
	ids["tor"] = _save(tor)
	var vex := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Vex", "player": "Eva", "sprite": "Tiefling_Warlock.png",
		"species": "tiefling", "background": "criminal", "background_increases": {"CHA": 2, "DEX": 1}, "class": "warlock",
		"subclass": "fiend-patron", "level": 5, "scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 12, "WIS": 10, "CHA": 15}}, db24)
	vex["sprite_aliases"] = ["Elf_Cleric3.png"]
	vex["spells"] = {"warlock": {"cantrips": ["eldritch-blast", "minor-illusion"], "known": ["hex", "charm-person",
		"misty-step", "hold-person", "darkness", "counterspell"]}}
	vex["advancement"] = {"mode": "milestone", "xp": 6500, "milestone_level": 6}
	ids["vex"] = _save(vex)
	var kael := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Kael Thornhide", "player": "Luka", "sprite": "HalfOrc_Barbarian.png",
		"species": "half-orc", "background": "acolyte", "class": "barbarian", "subclass": "path-of-the-berserker", "level": 5,
		"scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, db14)
	kael["sprite_aliases"] = ["Aasimar_Cleric.png"]
	ids["kael"] = _save(kael)


func _save(rec: Dictionary) -> String:
	rec["state"]["updated"] = CharacterStore.now_iso()
	var written := CharacterStore.create(rec)
	if written.is_empty():
		push_error("spell_shots: " + CharacterStore.last_error)
	return str(written.get("id", ""))


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _save_png(shot: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("spell_shots: no image (is there a display?)")
		return false
	var path := out_dir.path_join("%s%s.png" % [shot, "_" + tag if tag != "" else ""])
	var err := img.save_png(path)
	print("spell_shots: %s -> %s (%s)" % [shot, path, error_string(err)])
	return err == OK


func _shot(shot: String) -> bool:
	var ctl := await _table()
	if ctl == null:
		return false
	var hud := ctl.hud
	var enc: EncounterState = session.encounter
	match shot:
		"levelup_class":
			var d := hud.spells_ui.open_level_up(ids["vex"])
			if d == null:
				return false
			d.select_class("wizard")
			return await _dialog_shot(shot)
		"levelup_hp":
			var d := hud.spells_ui.open_level_up(ids["tor"])
			if d == null:
				return false
			d.go(1)
			d.set_hp("roll")
			return await _dialog_shot(shot)
		"levelup_choices":
			var d := hud.spells_ui.open_level_up(ids["tor"])
			if d == null:
				return false
			d.go(1)
			d.go(1)
			var mastery: Dictionary = d.choices_ui.widgets.get("weapon_mastery", {})
			for cb: CheckBox in mastery.get("checks", []):
				if str(cb.get_meta("id")) == "warhammer":
					cb.button_pressed = true
			return await _dialog_shot(shot)
		"levelup_spells", "levelup_review":
			var d := hud.spells_ui.open_level_up(ids["ilse"])
			if d == null:
				return false
			d.go(1)
			d.go(1)
			d.go(1)
			var book: SpellPicker = d.pickers.get("spellbook")
			if book != null:
				book.set_chosen(PackedStringArray(["haste", "fly"]))
			if shot == "levelup_review":
				d.go(1)
			return await _dialog_shot(shot)
		"cast_spell":
			var c := _creature(ids["ilse"])
			var d := hud.spells_ui.open_cast(c.id)
			if d == null:
				return false
			d.select_spell("fireball")
			d.select_option("slot", 4)
			return await _dialog_shot(shot)
		"fireball_place", "resolve":
			var c := _creature(ids["ilse"])
			var r: Dictionary = session.spells.cast({"character_id": ids["ilse"], "spell": "fireball", "option": {"kind": "slot", "level": 3}})
			var e: MapEffect = r.get("effect")
			if e == null:
				return false
			var spot := _best_spot(enc, e, c.id)
			if shot == "fireball_place":
				hud.place_map_effect(e, false)
				await _frames(2)
				ctl.tools._place_hover(ctl.geometry().cells_to_world(spot), false)
				ctl.select_creature(c.id)
				await _frames(6)
				return await _save_png(shot)
			e.set_center(spot)
			enc.add_effect(e)
			var d := hud.spells_ui.open_resolve(e.id)
			if d == null:
				return false
			d.roll_damage()
			d.roll_all_saves()
			if not d.rows.is_empty():
				(d.rows[0]["bonus"] as LineEdit).text = "+2"
				d.roll_save(0)
			return await _dialog_shot(shot)
		"concentration":
			for old: MapEffect in enc.effects.duplicate():
				enc.remove_effect(old.id)
			var c := _creature(ids["ilse"])
			var r: Dictionary = session.spells.cast({"character_id": ids["ilse"], "spell": "web", "option": {"kind": "slot", "level": 2}})
			var e: MapEffect = r.get("effect")
			if e != null:
				e.set_center(_best_spot(enc, e, c.id))
				enc.add_effect(e)
			var vex := _creature(ids["vex"])
			session.spells.cast({"character_id": ids["vex"], "spell": "hold-person", "option": {"kind": "pact", "level": 3}})
			enc.damage(c.id, 9)
			enc.damage(vex.id, 24)
			await _frames(4)
			var panel := hud.spells_ui.concentration
			if not panel.rows.is_empty():
				panel.roll(panel.rows[0])
			return await _dialog_shot(shot)
	push_error("spell_shots: unknown shot " + shot)
	return false


## The intersection where [param e] covers the most monsters (a friend at most, never the caster).
func _best_spot(enc: EncounterState, e: MapEffect, caster_id: String) -> Vector2:
	var best := e.get_center()
	var best_n := -1
	var probe := e.duplicate_effect()
	for y in range(1, enc.geometry.rows):
		for x in range(1, enc.geometry.cols):
			probe.set_center(Vector2(x, y))
			var n := 0
			for cr in EffectShapes.creatures_in(probe, enc.creatures):
				n += -20 if cr.id == caster_id else (-1 if cr.is_player else 2)
			if n > best_n:
				best_n = n
				best = Vector2(x, y)
	return best


## The 2D table on the Forest map (the characters linked).
func _table() -> TabletopController:
	var map := fixture.path_join("map_library").path_join(CATEGORY).path_join(MAP)
	var t2 := tree.current_scene as TabletopController
	if t2 == null or session.encounter == null or session.map_path != map:
		session.start_encounter(map, Vector2i.ZERO)
		session.resolve_character_edits(false)
		session.goto_tabletop_2d()
		await _frames(25)
		t2 = tree.current_scene as TabletopController
	if t2 == null:
		push_error("spell_shots: no 2D table")
		return null
	if t2.hud.has_open_dialog():
		t2.hud.current_dialog().hide()
		await _frames(2)
	t2.set_tool(&"select")
	if t2.hud.spells_ui.concentration.is_open():
		t2.hud.spells_ui.concentration.dismiss()
	return t2


func _creature(character_id: String) -> CreatureState:
	var cid: String = session.characters.creature_of(character_id)
	return session.encounter.get_creature(cid) if cid != "" else null


func _dialog_shot(shot: String) -> bool:
	await _frames(12)
	return await _save_png(shot)
