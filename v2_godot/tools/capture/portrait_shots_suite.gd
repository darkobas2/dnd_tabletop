extends RefCounted

## The work of tools/capture/portrait_shots.gd: user://portrait_fixture (the adventure config and the Forest map, a real
## player_sprites folder with copies of library sprites, the other token folders linked read-only, Mira as a character),
## the local Gemini mock answering with a library sticker on flat green, then the wizard driven step by step in the
## launcher with a screenshot of each, and the AI token dialog: no key, a token for review, the stored consent offered,
## the deletion offered after a withdrawal and the pick for a character with no earlier token.

const Fx := preload("res://tests/media/portrait_fixtures.gd")
const Mock := preload("res://tests/media/gemini_mock.gd")
const SynthCam := preload("res://tests/media/synthetic_camera.gd")
const FIXTURE := "user://portrait_fixture"
const CATEGORY := "Forest"
const MAP := "Witchs Herbgarden - 32x22.jpg"
const LINKED: PackedStringArray = ["monster_tokens", "summon_tokens"]
const SPRITE_PREFIXES: PackedStringArray = ["Halfling_", "Human_", "Elf_Cleric", "Elf_Wizard", "Dwarf_Fighter", "Gnome_Rogue"]
## Library art the mock returns as "model output" on flat green.
const ART := "Halfling_Rogue2.png"

var tree: SceneTree
var session: Node
var out_dir := ""
var tag := ""
var fixture := ""
var mock: RefCounted = null
var mira := ""
var tamsin := ""
var ok := true


func run(p_tree: SceneTree, p_out_dir: String, p_tag: String) -> bool:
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
	PortraitJobs.dir_override = fixture.path_join("jobs")
	PortraitBudget.reset()
	var rec := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "player": "Eva", "sprite": "Elf_Cleric2.png",
		"species": "elf", "lineage": "high-elf", "background": "acolyte", "background_increases": {"WIS": 2, "CHA": 1}, "class": "cleric",
		"level": 3, "scores": {"STR": 10, "DEX": 12, "CON": 14, "INT": 10, "WIS": 15, "CHA": 13}}, RulesDB.load_ruleset("srd-5.2.1"))
	mira = str(CharacterStore.create(rec).get("id", ""))
	mock = Mock.new()
	if not await mock.call("start", tree, fixture.path_join("mock")):
		push_error("portrait_shots: the mock did not start (python3?)")
		return false
	var art := Image.load_from_file(fixture.path_join("player_sprites").path_join(ART))
	var output := fixture.path_join("model_output.png")
	(Fx.composite(art, 1024, PortraitPrompts.KEY_GREEN)["image"] as Image).save_png(output)
	await mock.call("scenario", "png", output)
	await _wizard()
	await _spells_step()
	await _portrait_dialog()
	mock.call("stop")
	session.end_encounter()
	ConfigManager.base_dir_override = prev_override
	PortraitJobs.dir_override = ""
	session.load_settings(prev_settings)
	return ok


func _build_fixture(real_base: String) -> bool:
	for sub in ["map_library", "player_sprites", CharacterStore.FOLDER, "jobs"]:
		_remove_tree(fixture.path_join(sub))
	var lib := fixture.path_join("map_library")
	DirAccess.make_dir_recursive_absolute(lib.path_join(CATEGORY))
	SafeFiles.copy_file(real_base.path_join("map_library/config.json"), lib.path_join("config.json"))
	var src := real_base.path_join("map_library").path_join(CATEGORY)
	for f in [MAP, "config.json"]:
		SafeFiles.copy_file(src.path_join(f), lib.path_join(CATEGORY).path_join(f))
	var sprites := fixture.path_join("player_sprites")
	DirAccess.make_dir_recursive_absolute(sprites)
	for f in DirAccess.get_files_at(real_base.path_join("player_sprites")):
		if Array(SPRITE_PREFIXES).any(func(p: String) -> bool: return f.begins_with(p)):
			SafeFiles.copy_file(real_base.path_join("player_sprites").path_join(f), sprites.path_join(f))
	var da := DirAccess.open(fixture)
	for d in LINKED:
		if not DirAccess.dir_exists_absolute(fixture.path_join(d)) and da != null:
			da.create_link(real_base.path_join(d), fixture.path_join(d))
	if not FileAccess.file_exists(sprites.path_join(ART)):
		push_error("portrait_shots: %s is missing from player_sprites" % ART)
		return false
	return true


func _remove_tree(path: String) -> void:
	if not path.begins_with(fixture) or not DirAccess.dir_exists_absolute(path):
		return
	SafeFiles.remove_tree(path) # links go, never what they point to


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _wait(cond: Callable, timeout_s: float) -> bool:
	var until := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while not cond.call():
		if Time.get_ticks_msec() > until:
			return false
		await tree.process_frame
	return true


func _shot(shot: String) -> void:
	await _frames(10)
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("portrait_shots: no image (is there a display?)")
		ok = false
		return
	var path := out_dir.path_join("%s%s.png" % [shot, "_" + tag if tag != "" else ""])
	var err := img.save_png(path)
	print("portrait_shots: %s -> %s (%s)" % [shot, path, error_string(err)])
	ok = ok and err == OK


func _launcher() -> LauncherUI:
	if not tree.current_scene is LauncherUI:
		tree.change_scene_to_file("res://scenes/launcher.tscn")
		await _frames(12)
	var launcher := tree.current_scene as LauncherUI
	if launcher != null:
		launcher.tab_container.current_tab = 4
	return launcher


static func _pick(o: OptionButton, id: String) -> void:
	for i in o.item_count:
		if str(o.get_item_metadata(i)) == id:
			o.select(i)


func _tick(d: NewCharacterDialog, key: String, ids: Array) -> void:
	if d.choices_ui == null or not d.choices_ui.widgets.has(key):
		return
	for cb: CheckBox in d.choices_ui.widgets[key].get("checks", []):
		if str(cb.get_meta("id")) in ids:
			cb.button_pressed = true


func _wizard() -> void:
	var launcher := await _launcher()
	if launcher == null:
		ok = false
		return
	launcher.open_new_character()
	await _frames(3)
	var d := launcher.party_dialog as NewCharacterDialog
	if d == null:
		ok = false
		return
	d.name_edit.text = "Tamsin Quickfoot"
	d.player_edit.text = "Nika"
	d._update_preview()
	await _shot("wizard_1_basics")
	d.go(1)
	_pick(d.species_option, "halfling")
	d._on_species_changed()
	await _shot("wizard_2_species")
	d.go(1)
	_pick(d.class_option, "rogue")
	d._on_class_changed()
	await _shot("wizard_3_class")
	d.go(1)
	_pick(d.background_option, "criminal")
	d._on_background_changed()
	_pick(d.plus2_option, "DEX")
	_pick(d.plus1_option, "CON")
	d._update_preview()
	await _shot("wizard_4_background")
	d.go(1)
	d.method_option.select(0)
	d._on_method_changed()
	await _shot("wizard_5_abilities")
	d.go(1)
	_tick(d, "skills", ["acrobatics", "deception", "investigation", "perception"])
	for c in CharacterCreation.feature_choices(d._first_plan()):
		if str(c["type"]) == "weapon_mastery":
			_tick(d, str(c["key"]), ["dagger", "shortbow"])
		elif str(c["type"]) == "expertise":
			_tick(d, str(c["key"]), ["stealth", "sleight-of-hand"])
	await _shot("wizard_6_choices")
	d.go(1)
	d.select_sprite(fixture.path_join("player_sprites/Halfling_Rogue.png"))
	await _shot("wizard_7_token_library")
	d.set_token_mode(NewCharacterDialog.TOKEN_AI)
	var p := d.token_ui.ai_panel
	await _wait(func() -> bool: return p.blocker() == "", 10.0)
	await _shot("wizard_8_token_ai_consent_first")
	p.attest(true)
	var cd := p.open_consent()
	await _shot("consent_screen")
	cd.get_ok_button().pressed.emit()
	await _wait(func() -> bool: return p.model_option.item_count > 0, 10.0)
	p.camera_factory = func(_driver: String) -> CameraSource: return SynthCam.new()
	var cam := p.open_camera()
	await _wait(func() -> bool: return cam.source != null and cam.source.is_open() and cam.preview.texture != null, 5.0)
	await _shot("webcam_dialog")
	await cam.take()
	cam.get_ok_button().pressed.emit()
	await _frames(3)
	p.extra_edit.text = "freckles, a red scarf"
	p.extra_edit.text_changed.emit(p.extra_edit.text)
	p.approve(true)
	await _shot("wizard_9_request_card")
	p.generate()
	await _wait(func() -> bool: return not p.pipeline.is_busy() and p.pipeline.keyed != null, 20.0)
	await _shot("wizard_10_ai_review")
	p.use_token()
	tamsin = d.character_id
	d.go(1)
	await _shot("wizard_11_review")
	d.get_ok_button().pressed.emit()
	await _frames(6)
	await _shot("characters_tab")


func _spells_step() -> void:
	var launcher := await _launcher()
	if launcher == null:
		return
	launcher.open_new_character()
	await _frames(3)
	var d := launcher.party_dialog as NewCharacterDialog
	if d == null:
		ok = false
		return
	d.name_edit.text = "Ilse Varn"
	_pick(d.species_option, "elf")
	d._on_species_changed()
	_pick(d.lineage_option, "high-elf")
	_pick(d.class_option, "wizard")
	d._on_class_changed()
	_pick(d.background_option, "sage")
	d._on_background_changed()
	_pick(d.plus2_option, "INT")
	_pick(d.plus1_option, "CON")
	d._update_preview()
	d.show_step("spells")
	d.spells_ui.set_picks("wizard", "cantrips", PackedStringArray(["fire-bolt", "light", "mage-hand"]))
	d.spells_ui.set_picks("wizard", "spellbook", PackedStringArray(["magic-missile", "shield", "sleep", "detect-magic", "mage-armor", "burning-hands"]))
	d.spells_ui.set_picks("wizard", "prepared", PackedStringArray(["magic-missile", "shield", "sleep", "mage-armor"]))
	await _shot("wizard_spells")
	d.hide()
	await _frames(2)


func _portrait_dialog() -> void:
	var launcher := await _launcher()
	if launcher == null:
		return
	launcher.characters_tab.select_id(mira)
	var key := OS.get_environment(GeminiHttp.ENV_KEY)
	OS.set_environment(GeminiHttp.ENV_KEY, "")
	launcher.open_portrait(mira)
	await _frames(3)
	await _shot("portrait_dialog_no_key")
	OS.set_environment(GeminiHttp.ENV_KEY, key)
	launcher.party_dialog.hide()
	await _frames(2)
	launcher.open_portrait(mira)
	await _frames(3)
	var pd := launcher.party_dialog as PortraitDialog
	if pd == null:
		ok = false
		return
	await _wait(func() -> bool: return pd.panel.blocker() == "", 10.0)
	pd.panel.attest(true)
	pd.panel.give_consent(PortraitConsent.record(PortraitConsent.BOTH, true))
	pd.panel.set_photo(SynthCam.draw_person(), true)
	pd.panel.select_model("gemini-3-pro-image")
	pd.panel.approve(true)
	pd.panel.generate()
	await _wait(func() -> bool: return not pd.panel.pipeline.is_busy() and pd.panel.pipeline.keyed != null, 20.0)
	pd.panel.use_token()
	await _shot("portrait_dialog")
	pd.save()
	await _frames(3)
	launcher.open_portrait(mira)
	await _frames(3)
	var again := launcher.party_dialog as PortraitDialog
	await _wait(func() -> bool: return again.panel.blocker() == "", 10.0)
	await _shot("portrait_dialog_stored_consent")
	again.panel.use_stored_consent()
	again.panel.withdraw()
	await _shot("portrait_withdrawn_delete")
	if again.delete_dialog != null:
		again.delete_dialog.get_ok_button().pressed.emit()
	await _frames(3)
	launcher.open_portrait(tamsin)
	await _frames(3)
	var pt := launcher.party_dialog as PortraitDialog
	if pt == null:
		ok = false
		return
	var dd := pt.confirm_delete()
	await _frames(2)
	dd.select_sprite(fixture.path_join("player_sprites/Halfling_Rogue.png"))
	await _shot("delete_token_pick")
	dd.hide()
	pt.hide()
	await _frames(2)
