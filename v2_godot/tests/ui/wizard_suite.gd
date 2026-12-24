extends RefCounted

## The new-character wizard (every step, both editions, a library sprite and a copy of a taken one) and the AI token through
## the UI against the local mock: nothing without a key, the model list or a place to keep the token; the 18+ attestation
## and the consent screen first, the webcam dialog on a synthetic camera, the request card's price, approval and session
## budget, a refusal, the review and Create writing the token files and then the record (a failed write takes them back);
## the launcher's New… and 🎨 AI token… (a stored consent offered, never applied by itself; Withdraw written into the
## character; Delete bringing the party row back, or asking for a token when there is none to go back to) and tokens saved
## and deleted at the table.

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const Fx := preload("res://tests/media/portrait_fixtures.gd")
const Mock := preload("res://tests/media/gemini_mock.gd")
const SynthCam := preload("res://tests/media/synthetic_camera.gd")
const FOREST_MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const JOBS := "user://test_sandbox/portrait_jobs"

var t # the test script (assertions.gd)
var S: Node
var base := ""
var lib := ""
var mock: RefCounted = null
var model_png := ""
var photo_jpg := ""
var mira := ""
var tamsin := ""


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	_setup()
	mock = Mock.new()
	var up: bool = await mock.call("start", t, t.sandbox_abs("mock"))
	t.check(up, "the Gemini mock runs (python3)")
	await _test_wizard_library()
	await _test_wizard_copy()
	await _test_wizard_martial()
	await _test_wizard_rogue()
	await _test_wizard_2014()
	await _test_ffmpeg_camera_dialog()
	if up:
		await _test_ai_blocked()
		await _test_ai_gates()
		await _test_ai_token_created()
		await _test_ai_token_copied()
		await _test_create_failure()
		await _test_ai_refusal_and_withdrawal()
		await _test_launcher()
		await _test_delete_without_earlier_token()
		await _test_at_the_table()
	mock.call("stop")
	_test_key_never_written()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	PortraitJobs.dir_override = ""
	PortraitBudget.reset()


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _wait(cond: Callable, timeout_s: float) -> bool:
	var until := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while not cond.call():
		if Time.get_ticks_msec() > until:
			return false
		await t.process_frame
	return true


func _setup() -> void:
	S.end_encounter()
	base = Fixture.build(t, "wizard_ui", false)
	lib = base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PortraitJobs.dir_override = JOBS
	PortraitBudget.reset()
	var cfg: Dictionary = JsonCodec.parse(t.read_text(lib.path_join("Forest/config.json")))["data"]
	cfg.erase("combat")
	cfg.erase("combat_log")
	ConfigManager.write_json_atomic(lib.path_join("Forest/config.json"), cfg)
	var rec := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "sprite": "Elf_Cleric2.png", "species": "elf",
		"background": "acolyte", "background_increases": {"WIS": 2, "CHA": 1}, "class": "cleric", "level": 2,
		"scores": {"STR": 10, "DEX": 12, "CON": 14, "INT": 10, "WIS": 15, "CHA": 13}}, RulesDB.load_ruleset("srd-5.2.1"))
	rec["state"]["updated"] = CharacterStore.now_iso()
	mira = str(CharacterStore.create(rec).get("id", ""))
	model_png = t.sandbox_abs("model_output.png")
	(Fx.sticker(512, PortraitPrompts.KEY_GREEN, false)["image"] as Image).save_png(model_png)
	photo_jpg = t.sandbox_abs("player.jpg")
	var f := FileAccess.open(photo_jpg, FileAccess.WRITE)
	f.store_buffer(Fx.jpeg_with_exif(SynthCam.draw_person(), "GPSFAKE"))
	f.close()


func _open_wizard() -> NewCharacterDialog:
	var d := NewCharacterDialog.new()
	t.root.add_child(d)
	var taken := {}
	for rec in CharacterStore.list():
		if Coerce.to_str(rec.get("sprite"), "") != "":
			taken[str(rec["sprite"])] = str(rec.get("name", rec["id"]))
	d.open(taken, base.path_join("player_sprites"))
	await _frames(2)
	return d


static func _pick(o: OptionButton, id: String) -> bool:
	for i in o.item_count:
		if str(o.get_item_metadata(i)) == id:
			o.select(i)
			return true
	return false


## Name, species, class and background as the pages would set them.
func _fill(d: NewCharacterDialog, n: String, species: String, klass: String, background: String = "") -> void:
	d.name_edit.text = n
	_pick(d.species_option, species)
	d._on_species_changed()
	_pick(d.class_option, klass)
	d._on_class_changed()
	if background != "":
		_pick(d.background_option, background)
		d._on_background_changed()


func _check_box(d: NewCharacterDialog, key: String, id: String) -> CheckBox:
	for cb: CheckBox in d.choices_ui.widgets[key]["checks"]:
		if str(cb.get_meta("id")) == id:
			return cb
	return null


func _test_wizard_library() -> void:
	t.section("wizard: a 2024 wizard through every step")
	var d := await _open_wizard()
	t.check(d.step == "basics" and d.steps() == PackedStringArray(["basics", "species", "class", "background", "abilities", "token", "review"])
		and d.get_ok_button().text == "Next ▶" and d.back_button.disabled, "it starts at Basics; no class yet: no Choices or Spells step")
	d.name_edit.text = "Ilse Varn"
	d.player_edit.text = "Ana"
	d.go(1)
	t.check(d.step == "species" and d._pages["species"].visible and not d._pages["basics"].visible and not d.back_button.disabled, "Next: Species")
	_pick(d.species_option, "elf")
	d._on_species_changed()
	_pick(d.lineage_option, "high-elf")
	d._refresh_info()
	t.check(d.species_text.get_parsed_text().contains("Elf") and d.species_text.get_parsed_text().contains("High Elf")
		and d.species_text.get_parsed_text().contains("darkvision"), "the species and its lineage's traits")
	d.go(1)
	_pick(d.class_option, "wizard")
	d._on_class_changed()
	t.check(d.step == "class" and d.class_text.get_parsed_text().contains("Hit die d6") and d.class_text.get_parsed_text().contains("Spellcasting"),
		"Class: hit die, skills, its first-level features")
	d.go(1)
	_pick(d.background_option, "sage")
	d._on_background_changed()
	_pick(d.plus2_option, "INT")
	_pick(d.plus1_option, "CON")
	t.check(d.step == "background" and d.increase_row.visible and d.background_text.get_parsed_text().contains("Magic Initiate"),
		"Background: the 2024 increases and the origin feat")
	d.go(1)
	d.method_option.select(1)
	d._on_method_changed()
	var scores := {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}
	for ab: String in scores:
		(d.score_inputs[ab]["spin"] as SpinBox).value = scores[ab]
	t.check(d.step == "abilities" and d.points_label.text.contains("27 of 27") and d.warnings_label.text == "", "Abilities: point buy, 27 of 27")
	t.check("features" in d.steps() and "spells" in d.steps(), "a wizard has first-level choices and spells")
	d.go(1)
	t.check(d.step == "features" and d.choices_ui != null and d.choices_ui.widgets.has("skills"), "Choices: the Wizard's skills")
	var arcana := _check_box(d, "skills", "arcana")
	t.check(arcana != null and arcana.text.ends_with("⚠") and arcana.tooltip_text.contains("proficient already"),
		"the background's skills are marked")
	_check_box(d, "skills", "insight").button_pressed = true
	_check_box(d, "skills", "investigation").button_pressed = true
	t.check(d.picks.get("skills") == ["insight", "investigation"], "two skills picked")
	d.go(1)
	t.check(d.step == "spells" and d.spells_ui.pickers.has("wizard") and d.spells_ui.pickers.has("magic-initiate"),
		"Spells: the Wizard's lists and the Sage's Magic Initiate")
	d.spells_ui.set_picks("wizard", "cantrips", PackedStringArray(["fire-bolt", "light", "mage-hand"]))
	d.spells_ui.set_picks("wizard", "spellbook", PackedStringArray(["magic-missile", "shield", "sleep", "detect-magic", "mage-armor", "burning-hands"]))
	d.spells_ui.set_picks("wizard", "prepared", PackedStringArray(["magic-missile", "shield", "sleep", "mage-armor"]))
	d.spells_ui.set_picks("magic-initiate", "cantrips", PackedStringArray(["prestidigitation", "ray-of-frost"]))
	d.spells_ui.set_picks("magic-initiate", "prepared", PackedStringArray(["find-familiar"]))
	t.check(d.spells_ui.warnings().is_empty(), "the table's counts are met: %s" % ", ".join(d.spells_ui.warnings()))
	d.go(1)
	t.check(d.step == "token" and d.token_ui.library_box.visible and d.token_ui.ai_panel == null, "Token: a library sprite unless the AI token is chosen")
	t.check(d.validate().contains("sprite"), "a sprite first")
	d.select_sprite(base.path_join("player_sprites/Human_Fighter.png"))
	d.go(1)
	var review := d.review_text.get_parsed_text()
	t.check(d.step == "review" and d.get_ok_button().text == "✓ Create" and review.contains("Ilse Varn") and review.contains("Wizard 1")
		and review.contains("Insight") and review.contains("Fire Bolt") and review.contains("Find Familiar") and review.contains("Human_Fighter.png"),
		"Review: numbers, skills, spells and the token")
	var made := []
	var cid := d.character_id
	d.created.connect(func(r: Dictionary, join: bool) -> void: made.append([r, join]))
	d.get_ok_button().pressed.emit()
	await _frames(2)
	t.check(made.size() == 1 and made[0][1] == true and CharacterStore.load_record(cid)["exists"], "Create: the record is written, joining the party")
	if made.is_empty():
		return
	var rec: Dictionary = made[0][0]
	var m := CharacterModel.new(rec)
	var skills: Array = rec["proficiencies"]["skills"]
	t.check(m.class_level("wizard") == 1 and rec["id"] == cid and rec["sprite"] == "Human_Fighter.png" and rec["player"] == "Ana"
		and m.ability_score("INT") == 17 and m.hp_max() == 6 + 2 and int(rec["state"]["hp"]) == m.hp_max(), "a level 1 wizard: INT 17, 8 HP, full")
	t.check("arcana" in skills and "history" in skills and "insight" in skills and "investigation" in skills, "background and class skills")
	t.check(rec["spells"]["wizard"]["cantrips"] == ["fire-bolt", "light", "mage-hand"] and (rec["spells"]["wizard"]["spellbook"] as Array).size() == 6
		and rec["spells"]["magic-initiate"]["prepared"] == ["find-familiar"] and rec["feats"] == ["magic-initiate"], "the starting spells, Magic Initiate's too")
	t.check(not rec.has(LevelUp.UNDO_KEY) and (rec["level_log"] as Array).size() == 1 and (rec["level_log"][0]["choices"] as Dictionary).get("skills") == ["insight", "investigation"],
		"the first level's picks are in the level log; nothing to undo")


func _test_wizard_copy() -> void:
	t.section("wizard: a copy of a sprite another character uses (ROADMAP §5.3)")
	var d := await _open_wizard()
	_fill(d, "Žan Kovač", "human", "fighter", "soldier")
	d.select_sprite(base.path_join("player_sprites/Elf_Cleric2.png"))
	t.check(d.validate().contains("Mira's sprite") and d.token_ui.copy_check.visible, "another character's sprite: refused, a copy offered")
	d.token_ui.copy_check.button_pressed = true
	var file := d.sprite_file()
	t.check(file == "pc_zan_kovac_%s.png" % d.character_id.trim_prefix("c_").left(4) and d.validate() == "", "a copy: the character's own pc_ file")
	var made := []
	d.created.connect(func(rec: Dictionary, _join: bool) -> void: made.append(rec))
	d._on_ok()
	await _frames(2)
	var path := base.path_join("player_sprites").path_join(file)
	var copy := Image.load_from_file(path) if FileAccess.file_exists(path) else null
	var orig := Image.load_from_file(base.path_join("player_sprites/Elf_Cleric2.png"))
	t.check(made.size() == 1 and made[0]["sprite"] == file and copy != null and copy.get_size() == orig.get_size()
		and copy.get_pixel(3, 3).is_equal_approx(orig.get_pixel(3, 3)) and not made[0].has("portrait"), "the copy is written next to the original")


func _test_wizard_martial() -> void:
	t.section("wizard: a 2024 fighter at level 5")
	var d := await _open_wizard()
	_fill(d, "Bram", "dwarf", "fighter", "soldier")
	d.level_spin.value = 5
	d._on_class_changed()
	t.check(not d.subclass_option.disabled and _pick(d.subclass_option, "champion"), "level 5 picks the subclass (from 3)")
	t.check("features" in d.steps() and not "spells" in d.steps(), "choices, no spells")
	d.show_step("features")
	var keys := {}
	for c in CharacterCreation.feature_choices(d._first_plan()):
		keys[str(c["type"])] = str(c["key"])
	t.check(keys.has("fighting_style") and keys.has("weapon_mastery") and keys.has("skills"), "Fighting Style, Weapon Mastery and skills at level 1")
	d.picks[keys["fighting_style"]] = "defense"
	d.picks[keys["weapon_mastery"]] = ["longsword", "shortbow", "warhammer"]
	d.select_sprite(base.path_join("player_sprites/Human_Fighter.png"))
	var rec := d.build_record("c_test0005", func(_die: int) -> int: return 6)
	var m := CharacterModel.new(rec)
	t.check(m.total_level() == 5 and m.subclass_of("fighter") == "champion" and "defense" in rec["feats"] and "savage-attacker" in rec["feats"]
		and Advancement.xp_of(rec) == 6500, "fighter 5 (Champion), Defense as a feat, the soldier's feat, level 5's XP")
	t.check((rec["level_log"][0]["choices"] as Dictionary).get(keys["weapon_mastery"]) == ["longsword", "shortbow", "warhammer"], "the masteries in the log")
	d.hide()
	await _frames(1)


func _test_wizard_rogue() -> void:
	t.section("wizard: a rogue's Expertise counts the skills picked on the same page")
	var d := await _open_wizard()
	_fill(d, "Nim", "halfling", "rogue", "criminal")
	d.show_step("features")
	var key := ""
	for c in CharacterCreation.feature_choices(d._first_plan()):
		if str(c["type"]) == "expertise":
			key = str(c["key"])
	t.check(key != "" and _check_box(d, key, "acrobatics").tooltip_text.contains("not proficient yet")
		and not _check_box(d, key, "stealth").tooltip_text.contains("not proficient"), "before: Acrobatics is not a proficiency yet, Stealth (criminal) is")
	_check_box(d, "skills", "acrobatics").button_pressed = true
	await _frames(2)
	t.check(not _check_box(d, key, "acrobatics").tooltip_text.contains("not proficient") and (d.picks.get("skills", []) as Array) == ["acrobatics"],
		"after picking Acrobatics above, Expertise in it is fine")
	d.hide()
	await _frames(1)


func _test_wizard_2014() -> void:
	t.section("wizard: a 2014 cleric picks its domain at level 1")
	var d := await _open_wizard()
	_pick(d.ruleset_option, "srd-5.1")
	d._on_ruleset_changed()
	_fill(d, "Sera", "dwarf", "cleric", "acolyte")
	_pick(d.lineage_option, "hill-dwarf")
	t.check(not d.subclass_option.disabled and _pick(d.subclass_option, "life-domain") and not d.increase_row.visible,
		"2014: the domain at level 1; no background increases")
	t.check("spells" in d.steps(), "a cleric's spells")
	d.show_step("spells")
	t.check(d.spells_ui.pickers.has("cleric") and (d.spells_ui.pickers["cleric"] as Dictionary).has("cantrips"), "cantrips and prepared spells")
	var rec := d.build_record("c_test2014")
	var m := CharacterModel.new(rec)
	t.check(rec["ruleset"] == "srd-5.1" and m.subclass_of("cleric") == "life-domain" and m.ability_score("CON") >= 12, "srd-5.1, Life Domain, the race's bonuses")
	d.hide()
	await _frames(1)


func _test_ai_blocked() -> void:
	t.section("AI token: nothing opens without a key, or where the token could not be kept")
	var key: String = OS.get_environment(GeminiHttp.ENV_KEY)
	OS.set_environment(GeminiHttp.ENV_KEY, "")
	var p := PortraitPanel.new()
	t.root.add_child(p)
	p.setup({"species": "elf", "class": "wizard", "class_name": "Wizard"})
	await _frames(2)
	p.attest(true)
	t.check(p.key_label.text.contains("API key") and p.attest_check.disabled and not p.attest_check.button_pressed
		and p.give_consent(PortraitConsent.record(PortraitConsent.BOTH, true)) != OK and not p.pipeline.has_consent()
		and p.open_consent() == null and p.webcam_button.disabled and p.file_button.disabled,
		"no API key: the key message first; no consent screen and no photo, nobody is photographed for nothing")
	p.queue_free()
	OS.set_environment(GeminiHttp.ENV_KEY, key)
	await _frames(1)
	var linked: String = t.sandbox_abs("linked_base")
	DirAccess.make_dir_recursive_absolute(linked)
	Fixture.write_png(t.sandbox_abs("elsewhere_sprites/Human_Fighter.png"), 24, Color.RED)
	if DirAccess.open(linked).create_link(t.sandbox_abs("elsewhere_sprites"), linked.path_join("player_sprites")) != OK:
		t.skip("symlinks cannot be made here")
		return
	ConfigManager.base_dir_override = linked
	var before: int = (await mock.call("requests")).size()
	var d := NewCharacterDialog.new()
	t.root.add_child(d)
	d.open({}, linked.path_join("player_sprites"))
	await _frames(2)
	_fill(d, "Vex", "human", "rogue")
	d.show_step("token")
	d.set_token_mode(NewCharacterDialog.TOKEN_AI)
	t.check(d.token_ui.ai_button.disabled and d.token_ui.ai_note.visible and d.token_ui.ai_note.text.contains("link") and d.token_ui.mode == NewCharacterDialog.TOKEN_LIBRARY
		and d.token_ui.ai_panel == null and d.error_label.text.contains("link"), "player_sprites is a link: the wizard offers no AI token and says why")
	var q := PortraitPanel.new()
	t.root.add_child(q)
	await _frames(2)
	q.attest(true)
	t.check(q.blocker().contains("link") and not q.attest_check.button_pressed and q.pipeline.check({}).contains("link")
		and (await mock.call("requests")).size() == before, "the panel and the pipeline refuse too; nothing is sent")
	q.queue_free()
	d.hide()
	await _frames(2)
	ConfigManager.base_dir_override = base


func _test_create_failure() -> void:
	t.section("Create: a record that cannot be written takes the token files back; the job and the wizard stay")
	var d := await _open_wizard()
	_fill(d, "Rook", "human", "rogue", "criminal")
	d.player_edit.text = "Luka"
	d.show_step("token")
	d.set_token_mode(NewCharacterDialog.TOKEN_AI)
	var p := d.token_ui.ai_panel
	await _frames(1)
	await _ready_panel(p)
	await mock.call("scenario", "png", model_png)
	t.check(await _generate(p) and p.pipeline.keyed != null, "a token from the mock")
	p.use_token()
	var file := d.sprite_file()
	var cid := d.character_id
	var token_path := base.path_join("player_sprites").path_join(file)
	DirAccess.make_dir_recursive_absolute(CharacterStore.path_for(cid)) # a folder where character.json goes
	var made := []
	d.created.connect(func(written: Dictionary, _join: bool) -> void: made.append(written))
	d._on_ok()
	await _frames(2)
	t.check(made.is_empty() and d.visible and d.error_label.text.contains("not created") and not FileAccess.file_exists(token_path)
		and not FileAccess.file_exists(PortraitFiles.portrait_path(cid)) and p.pipeline.has_photo() and p.pipeline.keyed != null and p.chosen,
		"not written: no token or portrait left behind; the photo, the paid result and the wizard stay for another try")
	DirAccess.remove_absolute(CharacterStore.path_for(cid))
	var job_id := str(p.pipeline.job["id"])
	d._on_ok()
	await _frames(2)
	var rec: Dictionary = CharacterStore.load_record(cid)["data"]
	t.check(made.size() == 1 and rec.get("sprite") == file and FileAccess.file_exists(token_path) and FileAccess.file_exists(PortraitFiles.portrait_path(cid))
		and rec.get("portrait", {}).get("consent", {}).get("player") == "Luka" and PortraitJobs.load_job(JOBS, job_id).get("state") == "accepted"
		and (not is_instance_valid(d) or not d.visible), "the second try: token, portrait and record (the consent names the player); then the photo and the results go")


func _test_ai_gates() -> void:
	t.section("AI token: the 18+ attestation and the consent screen first (D7, D15)")
	var d := await _open_wizard()
	_fill(d, "Tamsin", "halfling", "rogue", "criminal")
	d.show_step("token")
	d.set_token_mode(NewCharacterDialog.TOKEN_AI)
	var p := d.token_ui.ai_panel
	await _frames(2)
	t.check(p != null and p.visible and not d.token_ui.library_box.visible, "the AI token panel")
	t.check(await _wait(func() -> bool: return p.blocker() == "", 10.0) and p.key_label.text.contains("3 image models"),
		"the free model list comes first (no photo or choice is sent with it)")
	t.check(p.consent_button.disabled and p.webcam_button.disabled and p.file_button.disabled and p.generate_button.disabled
		and p.consent_label.text.contains("under 18") and p.open_consent() == null, "nothing before the DM confirms the player is 18 or older")
	p.attest(true)
	t.check(not p.consent_button.disabled and p.webcam_button.disabled, "attested: the consent screen, still no photo")
	var cd := p.open_consent()
	await _frames(2)
	var text := _texts(cd)
	t.check(cd != null and cd.columns.get_child_count() == 2 and text.contains("55 days") and text.contains("55 dni")
		and text.contains("18 or older") and cd.get_ok_button().text == "I agree · Strinjam se", "the consent screen: English and Slovenian side by side")
	cd.get_cancel_button().pressed.emit()
	await _frames(3)
	t.check(not p.pipeline.has_consent() and p.webcam_button.disabled, "declined: no photo can be taken")
	cd = p.open_consent()
	await _frames(1)
	cd.get_ok_button().pressed.emit()
	await _frames(3)
	t.check(p.pipeline.has_consent() and str(p.pipeline.job["consent"]["lang"]) == PortraitConsent.BOTH and p.pipeline.job["consent"]["adult"] == true
		and not p.webcam_button.disabled and p.withdraw_button.visible, "agreed: the job holds the consent; the photo buttons open")
	t.check(await _wait(func() -> bool: return p.model_option.item_count > 0, 10.0) and p.model_option.item_count == 3
		and p.selected_model() == PortraitCatalog.DEFAULT_MODEL, "the model list: three priced models, the cheaper Nano Banana 2 first (D8)")
	t.check(p.generate_button.disabled and p.approve_check.disabled, "no photo yet: nothing to approve")
	p.camera_factory = func(_driver: String) -> CameraSource: return SynthCam.new()
	var cam := p.open_camera()
	t.check(await _wait(func() -> bool: return cam.source != null and cam.source.is_open() and cam.preview.texture != null, 5.0)
		and cam.device_option.get_item_text(0) == "Synthetic camera" and not cam.take_button.disabled, "the webcam dialog: the camera and its live picture")
	await cam.take()
	t.check(cam.still != null and not cam.get_ok_button().disabled and cam.take_button.disabled, "a still is taken")
	var src: Variant = cam.source
	cam.get_ok_button().pressed.emit()
	await _frames(3)
	t.check(p.pipeline.has_photo() and p.pipeline.photo.get_size() == Vector2i(720, 720) and src.closed >= 1 and p.photo_rect.texture != null,
		"used: its middle square is the photo; the camera is closed")
	t.check(p.price_label.text.contains("$0.07") and p.budget_label.text == "Spent this session: $0.00 of $2.00"
		and p.approve_check.text == "I approve this paid call: about $0.07" and p.generate_button.disabled, "the price and the budget; Generate waits for the approval (D12)")
	p.approve(true)
	t.check(not p.generate_button.disabled and p.generate_button.text == "✨ Generate ($0.07)", "approved")
	p.select_model("gemini-3-pro-image")
	t.check(not p.approve_check.button_pressed and p.generate_button.disabled and p.price_label.text.contains("$0.15"), "another price: the approval is cleared")
	var before: int = (await mock.call("requests")).size()
	t.check(p.generate() != OK and (await mock.call("requests")).size() == before and p.status_label.text.contains("not confirmed"), "unapproved: nothing is sent")
	p.cap_spin.value = 0.10
	p.approve(true)
	t.check(p.generate_button.disabled and p.status_label.text.contains("budget") and not p.status_label.text.contains("not confirmed")
		and p.generate_button.tooltip_text.contains("budget"), "over the session cap ($0.10): refused, and the status names the budget (not the old refusal)")
	t.check(float(S.get_setting(PortraitBudget.SETTING)) == 0.10, "the cap is a setting")
	p.cap_spin.value = 2.0
	t.check(not p.generate_button.disabled and p.status_label.text == "", "under the cap again: the reason is gone")
	var photo := PortraitJobs.photo_path(JOBS, p.pipeline.job)
	t.check(FileAccess.file_exists(photo), "the photo is in the job folder")
	d.hide()
	await _frames(3)
	t.check(not FileAccess.file_exists(photo), "the wizard cancelled: the photo is deleted at once")


func _test_ffmpeg_camera_dialog() -> void:
	t.section("webcam dialog: the ffmpeg driver on a test source, and one frame when its preview fails")
	if OS.execute("ffmpeg", PackedStringArray(["-hide_banner", "-version"]), [], true) != 0:
		t.skip("ffmpeg is not installed")
		return
	var cam := PhotoCameraDialog.new()
	cam.source_factory = func(_driver: String) -> CameraSource:
		var ff := FfmpegCameraSource.new()
		ff.input_override = PackedStringArray(["-re", "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=10"])
		var devs: Array[Dictionary] = [{"id": "test", "path": "", "name": "Test source"}]
		ff.fake_devices = devs
		return ff
	cam.driver = "ffmpeg"
	t.root.add_child(cam)
	cam.open()
	t.check(await _wait(func() -> bool: return cam.source != null and cam.source.texture() != null and cam.preview.texture != null, 8.0)
		and cam.device_option.get_item_text(0) == "Test source", "ffmpeg: the stream's frames are the live picture")
	cam.source.close()
	cam._refresh("")
	t.check(not cam.take_button.disabled, "the preview stopped: Take photo still works")
	await cam.take()
	t.check(cam.still != null and cam.still.get_size() == Vector2i(1280, 720) and not cam.get_ok_button().disabled, "one frame grabbed on its own")
	var src: CameraSource = cam.source
	cam.hide()
	await _frames(2)
	t.check(not src.is_open(), "closing the dialog stops ffmpeg")


func _texts(n: Node) -> String:
	var out := ""
	for c in n.get_children():
		if c is RichTextLabel:
			out += (c as RichTextLabel).get_parsed_text() + "\n"
		elif c is Label:
			out += (c as Label).text + "\n"
		out += _texts(c)
	return out


## The panel with its model list, consent and the photo.
func _ready_panel(p: PortraitPanel) -> void:
	await _wait(func() -> bool: return p.blocker() == "", 10.0)
	p.attest(true)
	p.give_consent(PortraitConsent.record(PortraitConsent.BOTH, true))
	p.choose_file(photo_jpg)


func _generate(p: PortraitPanel) -> bool:
	p.approve(true)
	if p.generate() != OK:
		return false
	return await _wait(func() -> bool: return not p.pipeline.is_busy() and p.pipeline.get_state() != PortraitPipeline.STATE_KEYING, 20.0)


func _test_ai_token_created() -> void:
	t.section("AI token: generated, reviewed and written on Create")
	var d := await _open_wizard()
	_fill(d, "Tamsin Quickfoot", "halfling", "rogue", "criminal")
	d.show_step("token")
	d.set_token_mode(NewCharacterDialog.TOKEN_AI)
	var p := d.token_ui.ai_panel
	await _frames(1)
	await _ready_panel(p)
	t.check(p.pipeline.has_photo() and p.pipeline.photo.get_width() <= PhotoCapture.MAX_SIDE, "a photo file (EXIF dropped, at most 1024 px)")
	await mock.call("scenario", "png", model_png)
	var before: int = (await mock.call("requests")).size()
	t.check(await _generate(p) and p.pipeline.keyed != null and p.review.preview_rects[&"thin_black"].texture != null
		and p.review.preview_rects[&"original"].texture != null and p.review.raw_rect.texture != null, "the result: the model's image and the token in three outline modes")
	var sent: Array = await mock.call("requests")
	var last: Dictionary = sent[-1] if not sent.is_empty() else {}
	t.check(sent.size() == before + 1 and last.get("store") == false and str(last.get("prompt", "")).contains("halfling")
		and str(last.get("prompt", "")).contains("rogue") and str(last.get("prompt", "")).contains("realistic fantasy character art")
		and last["images"][0]["exif"] == false, "one request: store false, the character, the house style, the photo without EXIF")
	t.check(not p.approve_check.button_pressed and p.generate_button.disabled and PortraitBudget.spent_usd > 0.0
		and p.budget_label.text != "Spent this session: $0.00 of $2.00", "the approval is used up; the spending shows")
	var keyed_before: Image = p.pipeline.keyed
	p.review.tolerance_slider.value = 0.25
	t.check(await _wait(func() -> bool: return p.pipeline.keyed != keyed_before and not p.pipeline.is_busy(), 10.0)
		and (await mock.call("requests")).size() == before + 1, "re-keyed locally (free)")
	t.check(d.validate().contains("Use this token"), "Create needs the token chosen")
	p.use_token()
	p.select_model("gemini-3-pro-image")
	p.style_option.select(2)
	var file := d.sprite_file()
	t.check(p.chosen and file == "pc_tamsin_quickfoot_%s.png" % d.character_id.trim_prefix("c_").left(4) and d.validate() == "", "chosen: the character's own pc_ file")
	d.show_step("review")
	t.check(d.review_text.get_parsed_text().contains("AI token " + file), "the review names the AI token")
	var job: Dictionary = p.pipeline.job.duplicate()
	var cid := d.character_id
	tamsin = cid
	var made := []
	d.created.connect(func(rec: Dictionary, _join: bool) -> void: made.append(rec))
	d.get_ok_button().pressed.emit()
	await _frames(2)
	var token_path := base.path_join("player_sprites").path_join(file)
	var portrait_path := PortraitFiles.portrait_path(cid)
	var token := Image.load_from_file(token_path) if FileAccess.file_exists(token_path) else null
	t.check(made.size() == 1 and made[0]["sprite"] == file and token != null and token.get_width() == token.get_height()
		and token.get_width() <= TokenArt.MAX_SIDE + 2 * TokenArt.MARGIN and token.get_pixel(0, 0).a == 0.0 and FileAccess.file_exists(portrait_path)
		and CharacterStore.load_record(cid)["exists"], "Create: the token (transparent, square, at most 512 px), the portrait and the record are written")
	if not made.is_empty():
		var meta: Dictionary = made[0].get("portrait", {})
		t.check(meta.get("model") == PortraitCatalog.DEFAULT_MODEL and meta.get("style") == PortraitPrompts.DEFAULT_STYLE and meta.get("token") == file
			and float(meta.get("cost_usd", 0)) > 0.0 and meta.get("consent", {}).get("adult") == true and meta.get("consent", {}).get("lang") == PortraitConsent.BOTH,
			"the record keeps the model and style that made the token (not the pickers changed afterwards), its file, the cost and the consent")
	var jdir := PortraitJobs.dir_of(JOBS, str(job.get("id", "")))
	t.check(not FileAccess.file_exists(jdir.path_join(PortraitJobs.PHOTO)) and not FileAccess.file_exists(jdir.path_join("result_1.png"))
		and PortraitJobs.load_job(JOBS, str(job.get("id", ""))).get("state") == "accepted", "accepted: the photo and the results are deleted (D14)")


## Another character's AI token for a new character: only as a full copy (its own pc_ file, portrait, 3D figure, the
## consent in its portrait entry), so it is an AI-token character a withdrawal finds; no new figure is ordered.
func _test_ai_token_copied() -> void:
	t.section("AI token: another character's, taken as a full copy")
	var src := CharacterStore.load_record(tamsin)["data"] as Dictionary
	var src_file := str(src.get("sprite", ""))
	var rigged := base.path_join("_figures_rigged/player_sprites")
	DirAccess.make_dir_recursive_absolute(rigged)
	FileAccess.open(rigged.path_join(src_file.get_basename() + ".glb"), FileAccess.WRITE).store_string("figure")
	var d := await _open_wizard()
	_fill(d, "Tamsin Second", "halfling", "bard", "criminal")
	d.select_sprite(base.path_join("player_sprites").path_join(src_file))
	var file := d.sprite_file()
	t.check(d.token_ui.ai_copy() and d.token_ui.copy_check.button_pressed and d.token_ui.copy_check.disabled
		and file != src_file and PortraitFiles.is_token_file(file) and d.validate() == "", "offered as a copy only, its own pc_ file (%s)" % d.validate())
	d.token_ui.update_label(file)
	t.check(d.token_ui.sprite_label.text.contains("Tamsin Quickfoot's AI token") and d.token_ui.sprite_label.text.contains("only for their characters"),
		"says whose photo it is")
	var made := []
	d.created.connect(func(rec: Dictionary, _join: bool) -> void: made.append(rec))
	d._on_ok()
	await _frames(2)
	t.check(made.size() == 1 and made[0]["sprite"] == file and FileAccess.file_exists(base.path_join("player_sprites").path_join(file)),
		"created with its own token file")
	if made.is_empty():
		return
	var meta: Dictionary = made[0].get("portrait", {})
	t.check(meta.get("token") == file and meta.get("consent") == (src["portrait"] as Dictionary).get("consent")
		and meta.get("copied_from", {}).get("character") == tamsin and PortraitFiles.ai_token_file(made[0]) == file,
		"the portrait entry: the source's consent, its own token, where it came from")
	t.check(FileAccess.file_exists(PortraitFiles.portrait_path(str(made[0]["id"]))), "the portrait is copied")
	t.check(FileAccess.get_file_as_string(rigged.path_join(file.get_basename() + ".glb")) == "figure", "and the 3D figure")
	var plan := PortraitFiles.without_token(made[0], "Elf_Cleric.png", CharacterStore.list())
	t.check(plan["ok"] and Array(plan["remove"]).any(func(f: String) -> bool: return f.get_file() == file), "a withdrawal for the copy takes its token too (%s)" % [plan])
	var c2 := PortraitFiles.copy_token(src_file, "c_0badcafe", "Third Tamsin", CharacterStore.list())
	t.check(c2["ok"] and PortraitFiles.is_token_file(str(c2["file"])) and (c2["portrait"] as Dictionary).get("consent") == (src["portrait"] as Dictionary).get("consent")
		and FileAccess.file_exists(PortraitFiles.portrait_path("c_0badcafe")) and FileAccess.file_exists(rigged.path_join(str(c2["file"]).get_basename() + ".glb")),
		"copy_token (the character editor's copy): own file, portrait, figure, the consent")
	PortraitFiles.remove_files(c2["files"])


func _test_ai_refusal_and_withdrawal() -> void:
	t.section("AI token: a refusal, then the player withdraws")
	var p := PortraitPanel.new()
	t.root.add_child(p)
	p.setup({"species": "tiefling", "class": "warlock", "class_name": "Warlock"})
	await _ready_panel(p)
	await mock.call("scenario", "image_safety")
	var before: int = (await mock.call("requests")).size()
	await _generate(p)
	await _frames(20)
	t.check(p.status_label.text.contains("IMAGE_SAFETY") and p.status_label.text.contains("approval") and not p.approve_check.button_pressed
		and (await mock.call("requests")).size() == before + 1 and p.review.placeholder.visible, "shown with its billing; no retry until the DM approves again")
	var photo := PortraitJobs.photo_path(JOBS, p.pipeline.job)
	var jdir := PortraitJobs.dir_of(JOBS, str(p.pipeline.job["id"]))
	p.withdraw()
	t.check(not FileAccess.file_exists(photo) and not DirAccess.dir_exists_absolute(jdir) and not p.pipeline.has_consent() and p.webcam_button.disabled,
		"withdrawn: photo and job deleted, back to the consent")
	p.queue_free()
	await _frames(2)


func _test_launcher() -> void:
	t.section("launcher: New… opens the wizard; 🎨 AI token… for a character")
	var launcher: LauncherUI = load("res://scenes/launcher.tscn").instantiate()
	t.root.add_child(launcher)
	await _frames(3)
	launcher.open_new_character()
	t.check(launcher.party_dialog is NewCharacterDialog, "New… opens the wizard")
	launcher.party_dialog.hide()
	await _frames(2)
	var id := CharacterStore.new_id()
	var file := PortraitFiles.token_file_name(id, "Odile", [])
	PortraitFiles.write_token(file, Fx.sticker(64, Color.TRANSPARENT, false)["image"])
	var rec := CharacterCreation.build(id, {"name": "Odile", "sprite": file, "class": "bard", "species": "human"}, RulesDB.load_ruleset("srd-5.2.1"))
	launcher._create_character(rec, true)
	await _frames(2)
	t.check(not launcher.roster_model.find_row(file, "party").is_empty(), "a new pc_ token file joins the party rows (the library is rescanned)")
	if launcher.party_dialog != null:
		launcher.party_dialog.hide()
		await _frames(2)
	launcher.characters_tab.select_id(mira)
	t.check(not launcher.characters_tab.portrait_btn.disabled, "🎨 AI token… for the selected character")
	launcher.characters_tab.portrait_btn.pressed.emit()
	await _frames(2)
	var pd := launcher.party_dialog as PortraitDialog
	t.check(pd != null and pd.character_id == mira and pd.panel.choices.get("class") == "cleric" and pd.get_ok_button().disabled,
		"the dialog knows the character; nothing to save yet")
	if pd == null:
		launcher.queue_free()
		return
	await _ready_panel(pd.panel)
	await mock.call("scenario", "png", model_png)
	await _generate(pd.panel)
	pd.panel.use_token()
	t.check(not pd.get_ok_button().disabled, "a chosen token can be saved")
	var tokens_before := _pc_files()
	pd.sync._read_only[mira] = true # the record cannot be written now
	t.check(pd.save() != OK and _pc_files() == tokens_before and not FileAccess.file_exists(PortraitFiles.portrait_path(mira))
		and pd.panel.pipeline.has_photo() and pd.panel.chosen, "the record cannot be written: the new files go again, the job stays")
	pd.sync._read_only.erase(mira)
	pd.get_ok_button().pressed.emit()
	await _frames(3)
	var saved: Dictionary = CharacterStore.load_record(mira)["data"]
	var sprite := Coerce.to_str(saved.get("sprite"), "")
	t.check(PortraitFiles.is_token_file(sprite) and "Elf_Cleric2.png" in saved.get("sprite_aliases", []) and saved.get("portrait", {}).get("consent", {}).get("adult") == true
		and FileAccess.file_exists(base.path_join("player_sprites").path_join(sprite)) and FileAccess.file_exists(PortraitFiles.portrait_path(mira)),
		"saved: the new sprite, the old one an earlier sprite, the portrait and the consent")
	t.check(not launcher.roster_model.find_row(sprite, "party").is_empty() and launcher.roster_model.find_row("Elf_Cleric2.png", "party").is_empty(),
		"Mira's party row follows the new sprite")
	launcher.open_new_character()
	var wiz := launcher.party_dialog as NewCharacterDialog
	wiz.name_edit.text = "Copycat"
	_pick(wiz.class_option, "fighter")
	wiz._on_class_changed()
	wiz.select_sprite(base.path_join("player_sprites").path_join(sprite))
	wiz.token_ui.copy_check.button_pressed = true
	t.check(wiz.token_ui.ai_copy() and wiz.token_ui.copy_check.disabled and wiz.token_ui.copy_check.button_pressed
		and not wiz.validate().contains("AI token"), "another character's AI token: only as a full copy (a player's likeness, consent kept)")
	wiz.hide()
	await _frames(2)
	launcher.open_portrait(mira)
	await _frames(2)
	var again := launcher.party_dialog as PortraitDialog
	t.check(again != null and await _wait(func() -> bool: return again.panel.blocker() == "", 10.0) and not again.panel.pipeline.has_consent()
		and not again.panel.attest_check.button_pressed and again.panel.reuse_button.visible
		and again.panel.reuse_button.text.begins_with("Use the player's consent of") and again.delete_button.visible,
		"the next time: the stored consent is offered, never applied by itself; Delete is offered")
	if again == null:
		launcher.queue_free()
		return
	t.check(again.panel.use_stored_consent() == OK and again.panel.pipeline.has_consent() and again.panel.attest_check.button_pressed
		and not again.panel.webcam_button.disabled, "the DM uses it again: the consent and its 18+ attestation")
	again.panel.withdraw()
	await _frames(2)
	var flagged: Dictionary = CharacterStore.load_record(mira)["data"].get("portrait", {}).get("consent", {})
	var asked := again.delete_dialog
	t.check(str(flagged.get("withdrawn_at", "")) != "" and not PortraitConsent.is_valid(flagged) and asked != null and asked.visible
		and asked.title.contains("withdrew") and not asked.needs_pick and asked.fallback == "Elf_Cleric2.png",
		"Withdraw: written into the character; deleting the AI token is offered (Elf_Cleric2.png comes back)")
	if asked != null:
		asked.get_cancel_button().pressed.emit()
	again.hide()
	await _frames(3)
	t.check(CharacterStore.load_record(mira)["data"].get("sprite") == sprite, "the DM may keep the token: nothing is deleted")
	launcher.open_portrait(mira)
	await _frames(2)
	var third := launcher.party_dialog as PortraitDialog
	t.check(third != null and await _wait(func() -> bool: return third.panel.blocker() == "", 10.0) and not third.panel.reuse_button.visible
		and not third.panel.pipeline.has_consent() and not third.panel.attest_check.button_pressed and third.delete_button.visible,
		"opened again: the withdrawn consent is not offered (the consent screen again); Delete is offered")
	if third == null:
		launcher.queue_free()
		return
	third.delete_button.pressed.emit()
	await _frames(2)
	var confirm := third.delete_dialog
	t.check(confirm != null and not confirm.needs_pick and confirm.fallback == "Elf_Cleric2.png" and confirm.text_label.text.contains("Elf_Cleric2.png"),
		"Delete names the sprite that comes back")
	if confirm != null:
		confirm.get_ok_button().pressed.emit()
	await _frames(3)
	var back: Dictionary = CharacterStore.load_record(mira)["data"]
	t.check(back.get("sprite") == "Elf_Cleric2.png" and sprite in back.get("sprite_aliases", []) and not back.has("portrait")
		and not FileAccess.file_exists(base.path_join("player_sprites").path_join(sprite)) and not FileAccess.file_exists(PortraitFiles.portrait_path(mira)),
		"Delete: the AI token and portrait go, the library sprite is back (the AI token's name stays an earlier sprite)")
	launcher._flush_pending_saves()
	var row := launcher.roster_model.find_row("Elf_Cleric2.png", "party")
	var party: Dictionary = JsonCodec.parse(t.read_text(lib.path_join("config.json")))["data"].get("player_sprites", {})
	t.check(not row.is_empty() and str(row.get("character_id", "")) == mira and launcher.roster_model.find_row(sprite, "party").is_empty()
		and party.has("Elf_Cleric2.png") and not party.has(sprite), "Mira's party row is back on Elf_Cleric2.png, in config.json too (V1 keeps her)")
	launcher.queue_free()
	await _frames(2)


func _test_delete_without_earlier_token() -> void:
	t.section("Delete the AI token of a character created with it: the DM picks the token it shows instead")
	var ai := Coerce.to_str(CharacterStore.load_record(tamsin)["data"].get("sprite"), "")
	var sprites := base.path_join("player_sprites")
	var pd := PortraitDialog.new()
	t.root.add_child(pd)
	t.check(pd.open_for(tamsin, S.characters) and pd.delete_button.visible and PortraitFiles.is_token_file(ai), "Tamsin's AI token can be deleted")
	pd.popup_centered()
	t.check(pd.delete_token() != OK and CharacterStore.load_record(tamsin)["data"].get("sprite") == ai and FileAccess.file_exists(sprites.path_join(ai)),
		"never a bare delete: without a token to show instead nothing changes")
	var tokens_before := _pc_files()
	pd.sync._read_only[tamsin] = true # the record cannot be written now
	t.check(pd.delete_token("Human_Fighter.png", true) != OK and _pc_files() == tokens_before and FileAccess.file_exists(PortraitFiles.portrait_path(tamsin))
		and CharacterStore.load_record(tamsin)["data"].get("sprite") == ai, "the record cannot be written: nothing is deleted, the copy goes again")
	pd.sync._read_only.erase(tamsin)
	var dd := pd.confirm_delete()
	await _frames(2)
	t.check(dd.needs_pick and dd.picker != null and dd.get_ok_button().disabled and dd.problem().contains("Choose"),
		"no earlier token: Delete waits for a pick from player_sprites")
	dd.select_sprite(sprites.path_join(ai))
	t.check(dd.get_ok_button().disabled and dd.problem().contains("AI token"), "never an AI token, its own included")
	dd.select_sprite(sprites.path_join("Human_Fighter.png"))
	t.check(dd.get_ok_button().disabled and dd.copy_check.visible and dd.problem().contains("Ilse Varn"), "another character's sprite: only as a copy")
	dd.copy_check.button_pressed = true
	t.check(not dd.get_ok_button().disabled, "a copy: Delete is possible")
	dd.get_ok_button().pressed.emit()
	await _frames(3)
	var back: Dictionary = CharacterStore.load_record(tamsin)["data"]
	var now := Coerce.to_str(back.get("sprite"), "")
	var copy := Image.load_from_file(sprites.path_join(now)) if FileAccess.file_exists(sprites.path_join(now)) else null
	t.check(PortraitFiles.is_token_file(now) and now != ai and copy != null and copy.get_size() == Image.load_from_file(sprites.path_join("Human_Fighter.png")).get_size()
		and ai in back.get("sprite_aliases", []) and not back.has("portrait") and not FileAccess.file_exists(sprites.path_join(ai))
		and not FileAccess.file_exists(PortraitFiles.portrait_path(tamsin)), "Tamsin shows her own copy of Human_Fighter.png; the AI token and portrait are gone")
	await _frames(2)


func _test_at_the_table() -> void:
	t.section("at the table: the creature shows the new token at once")
	S.start_encounter(lib.path_join(FOREST_MAP), Vector2i.ZERO, [], [], true)
	S.resolve_character_edits(false)
	var c: CreatureState = S.characters.creature_for(mira)
	t.check(c != null and c.token_path.get_file() == "Elf_Cleric2.png", "Mira's creature is linked")
	if c == null:
		return
	var hud := TabletopHUD.new()
	t.root.add_child(hud)
	await _frames(3)
	hud.open_token_menu(c.id, Vector2(300, 300))
	await _frames(1)
	var m: PopupMenu = hud._menu
	var i := -1
	for k in m.item_count:
		if m.get_item_text(k).contains("AI token…"):
			i = k
	t.check(i >= 0 and not m.is_item_disabled(i), "the token menu offers 🎨 AI token… for a character")
	m.id_pressed.emit(TabletopHUD.TM_PORTRAIT)
	m.hide()
	await _frames(2)
	var pd := hud.current_dialog() as PortraitDialog
	t.check(pd != null and pd.character_id == mira, "…which opens the dialog at the table")
	if pd == null:
		hud.queue_free()
		return
	await _ready_panel(pd.panel)
	await mock.call("scenario", "jpeg", model_png)
	await _generate(pd.panel)
	pd.panel.use_token()
	t.check(pd.save() == OK, "saved")
	var file := Coerce.to_str(CharacterStore.load_record(mira)["data"].get("sprite"), "")
	var logged: Array = S.encounter.log.get_entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains("new AI token"))
	t.check(PortraitFiles.is_token_file(file) and c.token_path.get_file() == file and logged.size() == 1, "token_path follows; one log line")
	var party: Dictionary = JsonCodec.parse(t.read_text(lib.path_join("config.json")))["data"].get("player_sprites", {})
	t.check(party.has(file) and not party.has("Elf_Cleric2.png"), "the party row in config.json follows at the table (no launcher runs there)")
	HudMenus.open_portrait(hud, mira)
	await _frames(2)
	var pd2 := hud.current_dialog() as PortraitDialog
	t.check(pd2 != null and await _wait(func() -> bool: return pd2.panel.blocker() == "", 10.0) and pd2.panel.use_stored_consent() == OK,
		"another token: the DM uses the stored consent")
	if pd2 == null:
		hud.queue_free()
		return
	pd2.panel.choose_file(photo_jpg)
	await _generate(pd2.panel)
	pd2.panel.use_token()
	t.check(pd2.save() == OK, "the second token is saved")
	var sprites := base.path_join("player_sprites")
	var rec: Dictionary = CharacterStore.load_record(mira)["data"]
	var second := Coerce.to_str(rec.get("sprite"), "")
	t.check(second != file and c.token_path.get_file() == second and FileAccess.file_exists(sprites.path_join(second))
		and not FileAccess.file_exists(sprites.path_join(file)) and file in rec.get("sprite_aliases", []),
		"it replaces the first: one likeness on disk; the first name stays an earlier sprite")
	HudMenus.open_portrait(hud, mira)
	await _frames(2)
	var pd3 := hud.current_dialog() as PortraitDialog
	t.check(pd3 != null and pd3.delete_token() == OK and c.token_path.get_file() == "Elf_Cleric2.png" and not FileAccess.file_exists(sprites.path_join(second)),
		"deleted at the table: the creature shows Elf_Cleric2.png again")
	party = JsonCodec.parse(t.read_text(lib.path_join("config.json")))["data"].get("player_sprites", {})
	t.check(party.has("Elf_Cleric2.png") and not party.has(second) and not party.has(file), "the party row is back on Elf_Cleric2.png in config.json")
	hud.queue_free()
	S.end_encounter()
	await _frames(2)


func _pc_files() -> PackedStringArray:
	return PackedStringArray(Array(DirAccess.get_files_at(base.path_join("player_sprites"))).filter(func(f: String) -> bool:
		return PortraitFiles.is_token_file(f)))


func _test_key_never_written() -> void:
	t.section("the API key never reaches the disk")
	var key: String = mock.get("key")
	var hits := []
	var scanned := [0]
	_scan(t.sandbox_abs(), key.to_utf8_buffer(), hits, scanned)
	_scan(ProjectSettings.globalize_path("user://logs"), key.to_utf8_buffer(), hits, scanned)
	t.check(key != "" and scanned[0] > 10 and hits.is_empty(), "no file holds the key (%d scanned)" % scanned[0])


func _scan(dir: String, needle: PackedByteArray, hits: Array, scanned: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		var p := dir.path_join(f)
		if FileAccess.get_size(p) > 64 * 1024 * 1024:
			continue
		scanned[0] += 1
		if Fx.find_bytes(FileAccess.get_file_as_bytes(p), needle) >= 0:
			hits.append(p)
	for sub in SafeFiles.subfolders(dir):
		_scan(dir.path_join(sub), needle, hits, scanned)
