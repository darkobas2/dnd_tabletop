extends RefCounted

## The work of tools/capture/sheet_shots.gd: user://sheet_fixture with four characters of both editions linked to the
## Forest map's player creatures (by their earlier sprites), then each shot on the 2D table or in the launcher.

const FIXTURE := "user://sheet_fixture"
const CATEGORY := "Forest"
const MAP := "Witchs Herbgarden - 32x22.jpg"
const TOKEN_DIRS: PackedStringArray = ["monster_tokens", "player_sprites", "summon_tokens"]

var tree: SceneTree
var session: Node
var out_dir: String = ""
var tag: String = ""
var fixture: String = ""
## "ilse" (2024 wizard), "bram" (2024 fighter), "sera" (2014 cleric / warlock), "kael" (2014 barbarian) -> character id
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
		push_error("sheet_shots: cannot copy " + adv)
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
			push_warning("sheet_shots: cannot link %s; token art will be missing" % d)
	return true


func _remove_tree(path: String) -> void:
	if not path.begins_with(fixture) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to


## The four characters, each with its own art and the Forest creature's sprite as an earlier one.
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
	ilse["proficiencies"]["skills"].append_array(["investigation", "insight"])
	ilse["advancement"] = {"mode": "xp", "xp": 12400}
	ilse["equipment"] = "Quarterstaff, spellbook, crystal focus, scholar's pack, 14 gp"
	ilse["notes"] = "Owes the Arcane Brotherhood a favour; afraid of deep water."
	ilse["state"]["slots_used"] = [2, 1, 0, 0, 0, 0, 0, 0, 0]
	ilse["state"]["hp"] = 21
	ids["ilse"] = _save(ilse)
	var bram := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Bram Ironfist", "player": "Marko", "sprite": "Dwarf_Fighter.png",
		"species": "dwarf", "background": "soldier", "background_increases": {"STR": 2, "CON": 1}, "class": "fighter",
		"subclass": "champion", "level": 6, "scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, db24)
	bram["sprite_aliases"] = ["Artificer.png"]
	bram["overrides"]["ac"] = 18
	bram["proficiencies"]["skills"].append_array(["perception", "survival"])
	bram["advancement"] = {"mode": "milestone", "xp": 14000, "milestone_level": 7}
	bram["equipment"] = "Chain mail, shield, warhammer, 2 handaxes, explorer's pack"
	bram["features_text"] = "Fighting Style: Defense\nWeapon Mastery: Warhammer (Push), Handaxe (Vex), Longbow (Slow)"
	var bs: Dictionary = bram["state"]
	bs["hp"] = 33
	bs["hp_temp"] = 5
	bs["hit_dice_used"] = {"d10": 2}
	bs["resources_used"] = {"second-wind": 1, "action-surge": 1}
	bs["exhaustion"] = 1
	ids["bram"] = _save(bram)
	var sera := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Seraphine", "player": "Eva", "sprite": "Aasimar_Cleric.png",
		"species": "aasimar", "background": "acolyte", "class": "cleric", "subclass": "life-domain", "level": 3,
		"scores": {"STR": 10, "DEX": 12, "CON": 13, "INT": 8, "WIS": 15, "CHA": 14}}, db14)
	sera = LevelUpPlan.apply(sera, "warlock", {"method": "fixed"}, {"subclass": "the-fiend"})
	sera = LevelUpPlan.apply(sera, "warlock", {"method": "fixed"})
	sera["spells"] = {"cleric": {"cantrips": ["sacred-flame", "guidance", "spare-the-dying"],
		"prepared": ["guiding-bolt", "healing-word", "shield-of-faith", "command", "aid", "prayer-of-healing"]},
		"warlock": {"cantrips": ["eldritch-blast", "minor-illusion"], "known": ["hellish-rebuke", "charm-person", "burning-hands"]}}
	sera["proficiencies"]["skills"].append_array(["medicine", "persuasion"])
	sera["advancement"] = {"mode": "xp", "xp": 9800}
	sera["equipment"] = "Mace, scale mail, holy symbol (sun disc), priest's pack"
	sera["overrides"]["ac"] = 16
	sera["state"] = CharacterRecord.empty_state(CharacterModel.new(sera, db14).hp_max())
	sera["state"]["slots_used"] = [2, 0, 0, 0, 0, 0, 0, 0, 0]
	sera["state"]["pact_used"] = 1
	sera["state"]["resources_used"] = {"channel-divinity": 1}
	ids["sera"] = _save(sera)
	var kael := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Kael Thornhide", "player": "Luka", "sprite": "HalfOrc_Barbarian.png",
		"species": "half-orc", "background": "acolyte", "class": "barbarian", "subclass": "path-of-the-berserker", "level": 5,
		"scores": {"STR": 15, "DEX": 13, "CON": 14, "INT": 8, "WIS": 12, "CHA": 10}}, db14)
	kael["sprite_aliases"] = ["Elf_Cleric3.png"]
	kael["proficiencies"]["skills"] = ["athletics", "intimidation", "survival"]
	kael["equipment"] = "Greataxe, 2 handaxes, 4 javelins, explorer's pack"
	kael["state"]["hp"] = 19
	kael["state"]["hit_dice_used"] = {"d12": 2}
	kael["state"]["resources_used"] = {"rage": 2}
	kael["state"]["exhaustion"] = 2
	ids["kael"] = _save(kael)


## Written with a state stamp: the maps take the character's HP and lasting conditions, not their old creatures'.
func _save(rec: Dictionary) -> String:
	rec["state"]["updated"] = CharacterStore.now_iso()
	var written := CharacterStore.create(rec)
	if written.is_empty():
		push_error("sheet_shots: " + CharacterStore.last_error)
	return str(written.get("id", ""))


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _save_png(shot: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("sheet_shots: no image (is there a display?)")
		return false
	var path := out_dir.path_join("%s%s.png" % [shot, "_" + tag if tag != "" else ""])
	var err := img.save_png(path)
	print("sheet_shots: %s -> %s (%s)" % [shot, path, error_string(err)])
	return err == OK


func _shot(shot: String) -> bool:
	match shot:
		"sheet_caster_2014":
			return await _launcher_sheet(ids["sera"], 1, shot)
		"new_character":
			return await _new_character(shot)
	var hud := await _table()
	if hud == null:
		return false
	var enc: EncounterState = session.encounter
	match shot:
		"sheet_caster_2024":
			hud.open_character_sheet(ids["ilse"])
			return await _sheet_shot(hud, 1, shot)
		"sheet_features":
			hud.open_character_sheet(ids["bram"])
			return await _sheet_shot(hud, 2, shot)
		"spells_editor", "spells_editor_feat":
			hud.open_character_sheet(ids["ilse"])
			await _frames(3)
			var sheet := hud._dialog as CharacterSheetDialog
			var editor := sheet.open_spells_editor() if sheet != null else null
			if editor == null:
				push_error("sheet_shots: the Spells editor did not open")
				return false
			editor.tabs.current_tab = 1 if shot == "spells_editor_feat" else 0
			return await _dialog_shot(shot)
		"sheet_martial_2024":
			var c := _creature(ids["bram"])
			if c != null and not c.has_condition("Prone"):
				enc.set_condition(c.id, "Prone", true)
			hud.open_character_sheet(ids["bram"])
			return await _sheet_shot(hud, 0, shot)
		"sheet_martial_2014":
			var k := _creature(ids["kael"])
			if k != null and not k.has_condition("Frightened"):
				enc.set_condition(k.id, "Frightened", true)
			hud.open_character_sheet(ids["kael"])
			return await _sheet_shot(hud, 0, shot)
		"short_rest":
			hud.open_rest_dialog(RestDialog.SHORT)
			await _frames(4)
			var d := hud._dialog as RestDialog
			if d != null:
				for row in d.rows:
					for die: String in row["dice"]:
						var entry: Dictionary = row["dice"][die]
						if row["character_id"] == ids["bram"]:
							(entry["spin"] as SpinBox).value = 2
							d.roll_dice(row, die)
						elif row["character_id"] == ids["ilse"]:
							(entry["edit"] as LineEdit).text = "4"
							(entry["edit"] as LineEdit).text_changed.emit("4") # as when typed
					var arcane: Dictionary = row["recover"].get("arcane-recovery", {})
					for lvl: int in arcane.get("spins", {}):
						(arcane["spins"][lvl] as SpinBox).value = 1
					d._update_row(row)
			return await _dialog_shot(shot)
		"long_rest":
			var k := _creature(ids["kael"])
			if k != null and k.hp > 0:
				enc.damage(k.id, k.hp)
			hud.open_rest_dialog(RestDialog.LONG)
			return await _dialog_shot(shot)
		"xp_award":
			if not enc.initiative.in_combat:
				enc.start_combat()
			var dock := hud.dock
			dock.initiative_panel._on_combat_pressed()
			await _frames(4)
			var x := hud._dialog as XpAwardDialog
			if x != null:
				x.amount_spin.value = 1800
			return await _dialog_shot(shot)
	push_error("sheet_shots: unknown shot " + shot)
	return false


## The 2D table on the Forest map (the four characters linked); the HUD.
func _table() -> TabletopHUD:
	var map := fixture.path_join("map_library").path_join(CATEGORY).path_join(MAP)
	var t2 := tree.current_scene as TabletopController
	if t2 == null or session.encounter == null or session.map_path != map:
		session.start_encounter(map, Vector2i.ZERO)
		session.resolve_character_edits(false) # the map's old party creatures take the characters' values
		session.goto_tabletop_2d()
		await _frames(25)
		t2 = tree.current_scene as TabletopController
	if t2 == null:
		push_error("sheet_shots: no 2D table")
		return null
	if t2.hud.has_open_dialog():
		t2.hud._dialog.hide()
		await _frames(2)
	return t2.hud


func _creature(character_id: String) -> CreatureState:
	var cid: String = session.characters.creature_of(character_id)
	return session.encounter.get_creature(cid) if cid != "" else null


func _sheet_shot(hud: TabletopHUD, tab: int, shot: String) -> bool:
	await _frames(3)
	var d := hud._dialog as CharacterSheetDialog
	if d == null:
		push_error("sheet_shots: the sheet did not open")
		return false
	d.tabs.current_tab = tab
	return await _dialog_shot(shot)


func _dialog_shot(shot: String) -> bool:
	await _frames(12)
	return await _save_png(shot)


func _launcher_sheet(character_id: String, tab: int, shot: String) -> bool:
	session.end_encounter()
	tree.change_scene_to_file("res://scenes/launcher.tscn")
	await _frames(12)
	var launcher := tree.current_scene as LauncherUI
	if launcher == null:
		return false
	launcher.tab_container.current_tab = 4
	launcher.characters_tab.select_id(character_id)
	launcher.open_character_sheet(character_id)
	await _frames(3)
	var d := launcher.party_dialog as CharacterSheetDialog
	if d == null:
		return false
	d.tabs.current_tab = tab
	return await _dialog_shot(shot)


func _new_character(shot: String) -> bool:
	session.end_encounter()
	tree.change_scene_to_file("res://scenes/launcher.tscn")
	await _frames(12)
	var launcher := tree.current_scene as LauncherUI
	if launcher == null:
		return false
	launcher.tab_container.current_tab = 4
	launcher.open_new_character()
	await _frames(3)
	var d := launcher.party_dialog as NewCharacterDialog
	if d == null:
		return false
	d.name_edit.text = "Tamsin Quickfoot"
	d.player_edit.text = "Nika"
	_pick(d.species_option, "halfling")
	d._on_species_changed()
	_pick(d.background_option, "criminal")
	d._on_background_changed()
	_pick(d.plus2_option, "DEX")
	_pick(d.plus1_option, "CON")
	_pick(d.class_option, "rogue")
	d.level_spin.value = 3
	_pick(d.subclass_option, "thief")
	d.method_option.select(1)
	d._on_method_changed()
	var scores := {"STR": 8, "DEX": 15, "CON": 14, "INT": 12, "WIS": 10, "CHA": 13}
	for ab: String in scores:
		(d.score_inputs[ab]["spin"] as SpinBox).value = scores[ab]
	d.select_sprite(fixture.path_join("player_sprites/Halfling_Rogue.png"))
	d._update_preview()
	d.show_step("abilities")
	return await _dialog_shot(shot)


static func _pick(o: OptionButton, id: String) -> void:
	for i in o.item_count:
		if str(o.get_item_metadata(i)) == id:
			o.select(i)
			return
