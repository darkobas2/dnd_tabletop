class_name NewCharacterDialog
extends ConfirmationDialog

## The new-character wizard: rules, name and level; species and lineage; class (its subclass when the level picks one)
## and hit points; background (2024: its ability increases); ability scores by standard array, point buy or manual entry;
## the first level's choices; the starting spells; the token (WizardToken: the character's own library sprite, a copy of
## one, or an AI token from the player's photo) and a review. Rule problems are warnings (decision D6).

## The record as written (with its token files); [param join_party]: also add the sprite to the party rows.
signal created(record: Dictionary, join_party: bool)

const STEPS: PackedStringArray = ["basics", "species", "class", "background", "abilities", "features", "spells", "token", "review"]
const STEP_TITLES := {"basics": "Basics", "species": "Species", "class": "Class", "background": "Background",
	"abilities": "Abilities", "features": "Choices", "spells": "Spells", "token": "Token", "review": "Review"}
const MAX_SIZE := Vector2i(1240, 820)
const TOKEN_LIBRARY := WizardToken.LIBRARY
const TOKEN_AI := WizardToken.AI

## Chosen when the wizard opens: an AI token's file name carries it.
var character_id := ""
var step := "basics"
## The first level's picks (LevelUpPlan keys).
var picks: Dictionary = {}

var name_edit: LineEdit
var player_edit: LineEdit
var ruleset_option: OptionButton
var species_option: OptionButton
var lineage_option: OptionButton
var background_option: OptionButton
var increase_row: HBoxContainer
var plus2_option: OptionButton
var plus1_option: OptionButton
var spread_check: CheckBox
var class_option: OptionButton
var subclass_option: OptionButton
var level_spin: SpinBox
var hp_option: OptionButton
var method_option: OptionButton
## ability -> {array: OptionButton, spin: SpinBox, final: Label}
var score_inputs: Dictionary = {}
var points_label: Label
var summary_label: Label
var warnings_label: Label
var party_check: CheckBox
var error_label: Label
var title_label: Label
var step_bar: HBoxContainer
var back_button: Button
var species_text: RichTextLabel
var class_text: RichTextLabel
var background_text: RichTextLabel
var choices_box: VBoxContainer
var choices_ui: LevelUpChoices = null
var spells_ui: WizardSpells
var token_ui: WizardToken
var review_text: RichTextLabel
var review_token: TextureRect
var review_warnings: Label

var _building := false
var _pages: Dictionary = {}
var _plan: Dictionary = {}
var _plan_sig := ""
var _shown_skills: Array = []
var _building_choices := false


func _init() -> void:
	title = "New character"
	ok_button_text = "Next ▶"
	exclusive = true
	dialog_hide_on_ok = false
	character_id = CharacterStore.new_id()
	_build()
	back_button = add_button("◀ Back", false, "back")
	var at := get_ok_button().get_index()
	get_ok_button().get_parent().move_child(back_button, at - 1 if back_button.get_index() < at else at)
	custom_action.connect(func(action: StringName) -> void:
		if action == &"back":
			go(-1))
	confirmed.connect(func() -> void:
		if step == "review":
			_on_ok()
		else:
			go(1))
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


func _ready() -> void:
	var view := get_tree().root.get_visible_rect().size
	min_size = Vector2i(mini(MAX_SIZE.x, int(view.x) - 30), mini(MAX_SIZE.y, int(view.y) - 50))
	max_size = Vector2i(int(view.x) - 20, int(view.y) - 40)


## [param taken]: sprite file -> name of the character using it; [param sprites_dir]: BASE/player_sprites.
func open(taken: Dictionary, sprites_dir: String, ruleset: String = RulesDB.DEFAULT_RULESET) -> void:
	token_ui.setup(taken, CharacterStore.list(), sprites_dir)
	_building = true
	ruleset_option.clear()
	for rid in RulesDB.available():
		ruleset_option.add_item(CharactersTab.ruleset_label(rid))
		ruleset_option.set_item_metadata(ruleset_option.item_count - 1, rid)
		if rid == ruleset:
			ruleset_option.select(ruleset_option.item_count - 1)
	_building = false
	_on_ruleset_changed()
	_update_sprite_label()
	_show_step("basics")
	reset_size()
	popup_centered()


func db() -> RulesDB:
	var id := _meta(ruleset_option)
	return RulesDB.load_ruleset(id if id != "" else RulesDB.DEFAULT_RULESET)


## CharacterBuilder.build fields as entered (sprite: the file the character will show).
func fields() -> Dictionary:
	var scores := {}
	for ab: String in CharacterModel.ABILITIES:
		scores[ab] = _score(ab)
	var increases := {}
	if increase_row.visible:
		var bg_abilities: Array = db().background(_meta(background_option)).get("abilities", [])
		if spread_check.button_pressed:
			for ab: Variant in bg_abilities:
				increases[str(ab)] = 1
		else:
			if _meta(plus2_option) != "":
				increases[_meta(plus2_option)] = 2
			if _meta(plus1_option) != "":
				increases[_meta(plus1_option)] = int(increases.get(_meta(plus1_option), 0)) + 1
	return {"name": name_edit.text.strip_edges(), "player": player_edit.text.strip_edges(), "sprite": sprite_file(),
		"species": _meta(species_option), "lineage": _meta(lineage_option) if lineage_option.visible else "",
		"background": _meta(background_option), "background_increases": increases, "class": _meta(class_option),
		"subclass": _meta(subclass_option) if subclass_option.visible and not subclass_option.disabled else "",
		"level": int(level_spin.value), "scores": scores, "hp_method": "roll" if hp_option.selected == 1 else "fixed"}


## The token file: the AI token's or a copy's pc_ file, else the chosen library sprite.
func sprite_file() -> String:
	return token_ui.sprite_file(character_id, name_edit.text.strip_edges())


func method() -> String:
	return CharacterBuilder.METHODS[maxi(0, method_option.selected)]


## "" when the character can be created, else what is missing.
func validate() -> String:
	var f := fields()
	if f["name"] == "":
		return "A character needs a name."
	if f["class"] == "":
		return "Choose a class."
	return token_ui.problem()


## The new record (HP rolls with [param roll], Callable(die) -> int; default random).
func build_record(id: String, roll: Callable = Callable()) -> Dictionary:
	return CharacterCreation.build(id, fields(), db(), picks, spells_ui.chosen() if spells_ui.has_spells() else {}, roll)


## The steps this character has (Choices and Spells only when there are some).
func steps() -> PackedStringArray:
	var out := PackedStringArray()
	for s in STEPS:
		if s == "features" and CharacterCreation.feature_choices(_first_plan()).is_empty():
			continue
		if s == "spells" and not _has_spells():
			continue
		out.append(s)
	return out


## One step forward (+1) or back (-1).
func go(delta: int) -> void:
	var list := steps()
	var i := clampi(list.find(step) + delta, 0, list.size() - 1)
	_show_step(list[i])


func show_step(s: String) -> void:
	_show_step(s)


## TOKEN_AI only where an AI token can be kept (the reason shown when not).
func set_token_mode(kind: String) -> void:
	error_label.text = token_ui.set_mode(kind)


## Create: the token files, then the record; a failed write takes the files back and the wizard (and its AI job) stays.
## Only then are the photo and the model's images deleted and created emitted.
func _on_ok() -> void:
	var err := validate()
	error_label.text = err
	if err != "":
		_show_step(_step_of(err))
		error_label.text = err
		return
	var rolls := func(die: int) -> int: return DiceRoller.roll("1d%d" % die).total
	var rec := build_record(character_id, rolls)
	var ai := token_ui.ai_panel if token_ui.mode == TOKEN_AI else null
	if ai != null:
		rec["portrait"] = ai.portrait_meta(Coerce.to_str(rec.get("sprite"), ""))
	elif token_ui.ai_copy():
		rec["portrait"] = token_ui.ai_copy_meta(Coerce.to_str(rec.get("sprite"), ""))
	var files := token_ui.write(Coerce.to_str(rec.get("sprite"), ""), character_id)
	if not files["ok"]:
		error_label.text = files["error"]
		return
	var written := CharacterStore.create(rec)
	if written.is_empty():
		PortraitFiles.remove_files(files["files"])
		error_label.text = "%s was not created: %s" % [Coerce.to_str(rec.get("name"), "The character"), CharacterStore.last_error]
		return
	if ai != null:
		ai.finish_accept()
	created.emit(written, party_check.button_pressed)
	hide()


func _build() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	var head := SheetUI.hbox(box, 12)
	title_label = Label.new()
	title_label.add_theme_font_size_override("font_size", 20)
	title_label.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	head.add_child(title_label)
	step_bar = SheetUI.hbox(head, 4)
	step_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	step_bar.alignment = BoxContainer.ALIGNMENT_END
	var body := PanelContainer.new()
	body.theme_type_variation = &"InsetPanel"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(body)
	var stack := VBoxContainer.new()
	stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(stack)
	_pages["basics"] = _build_basics(stack)
	_pages["species"] = _build_species(stack)
	_pages["class"] = _build_class(stack)
	_pages["background"] = _build_background(stack)
	_pages["abilities"] = _build_abilities(stack)
	_pages["features"] = _build_features(stack)
	_pages["spells"] = _build_spells(stack)
	_pages["token"] = _build_token(stack)
	_pages["review"] = _build_review(stack)
	for k: String in _pages:
		(_pages[k] as Control).visible = k == "basics" # the window keeps the height it first measures
	error_label = Label.new()
	error_label.add_theme_color_override("font_color", ThemeBuilder.DANGER)
	error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_label.custom_minimum_size = Vector2(600, 0)
	box.add_child(error_label)
	_on_method_changed()


func _page(parent: Control, separation: int = 10) -> VBoxContainer:
	var page := SheetUI.vbox(parent, separation)
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return page


func _info(parent: Control) -> RichTextLabel:
	var rt := RichTextLabel.new()
	rt.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rt.custom_minimum_size = Vector2(420, 200)
	rt.selection_enabled = true
	parent.add_child(rt)
	return rt


func _build_basics(parent: Control) -> Control:
	var page := _page(parent)
	page.add_child(SheetUI.dim("A player character, shared by every map: HP, slots and lasting conditions carry over from table to table. "
		+ "Nothing is written until Create.", 700))
	var grid := _grid(page)
	name_edit = LineEdit.new()
	name_edit.placeholder_text = "Character name"
	name_edit.text_changed.connect(func(_t: String) -> void:
		error_label.text = ""
		_update_sprite_label())
	_row(grid, "Name", name_edit)
	player_edit = LineEdit.new()
	player_edit.placeholder_text = "Who plays this character"
	_row(grid, "Player", player_edit)
	ruleset_option = _option(grid, "Rules", func() -> void: _on_ruleset_changed())
	level_spin = SheetUI.spin(1, 20, 80, "The character starts at this level (the class's levels in its level log)")
	level_spin.value_changed.connect(func(_v: float) -> void: _on_class_changed())
	_row(grid, "Level", level_spin)
	page.add_child(SheetUI.dim("Above level 1 the hit points and the subclass of each level are added; ability increases and "
		+ "feats of later levels are taken with ▲ Level up on the sheet. The spells are picked here for the whole level.", 700))
	return page


func _build_species(parent: Control) -> Control:
	var page := _page(parent)
	var grid := _grid(page)
	species_option = _option(grid, "Species", func() -> void: _on_species_changed())
	lineage_option = OptionButton.new()
	lineage_option.item_selected.connect(func(_i: int) -> void:
		_update_preview()
		_refresh_info())
	_row(grid, "Lineage", lineage_option)
	species_text = _info(page)
	return page


func _build_class(parent: Control) -> Control:
	var page := _page(parent)
	var grid := _grid(page)
	class_option = _option(grid, "Class", func() -> void: _on_class_changed())
	subclass_option = _option(grid, "Subclass", func() -> void:
		picks.clear()
		_update_preview())
	hp_option = OptionButton.new()
	hp_option.add_item("Fixed (the average per level)")
	hp_option.add_item("Rolled per level (kept in the level log)")
	hp_option.item_selected.connect(func(_i: int) -> void: _update_preview())
	_row(grid, "Hit points", hp_option)
	class_text = _info(page)
	return page


func _build_background(parent: Control) -> Control:
	var page := _page(parent)
	var grid := _grid(page)
	background_option = _option(grid, "Background", func() -> void: _on_background_changed())
	increase_row = HBoxContainer.new()
	increase_row.add_theme_constant_override("separation", 6)
	increase_row.add_child(SheetUI.dim("+2"))
	plus2_option = OptionButton.new()
	plus2_option.item_selected.connect(func(_i: int) -> void: _update_preview())
	increase_row.add_child(plus2_option)
	increase_row.add_child(SheetUI.dim("+1"))
	plus1_option = OptionButton.new()
	plus1_option.item_selected.connect(func(_i: int) -> void: _update_preview())
	increase_row.add_child(plus1_option)
	spread_check = CheckBox.new()
	spread_check.text = "+1 to all three"
	spread_check.focus_mode = Control.FOCUS_NONE
	spread_check.toggled.connect(func(on: bool) -> void:
		plus2_option.disabled = on
		plus1_option.disabled = on
		_update_preview())
	increase_row.add_child(spread_check)
	_row(grid, "Increases", increase_row)
	background_text = _info(page)
	return page


func _build_abilities(parent: Control) -> Control:
	var page := _page(parent, 8)
	var mh := SheetUI.hbox(page, 8)
	var head := Label.new()
	head.text = "Ability scores"
	head.theme_type_variation = &"HeaderLabel"
	mh.add_child(head)
	method_option = OptionButton.new()
	for m in CharacterBuilder.METHODS:
		method_option.add_item(CharacterBuilder.METHOD_LABELS[m])
	method_option.item_selected.connect(func(_i: int) -> void: _on_method_changed())
	mh.add_child(method_option)
	var sg := GridContainer.new()
	sg.columns = 3
	sg.add_theme_constant_override("h_separation", 12)
	sg.add_theme_constant_override("v_separation", 4)
	page.add_child(sg)
	for ab: String in CharacterModel.ABILITIES:
		var l := Label.new()
		l.text = CharacterSheetDialog.ABILITY_NAMES[ab]
		l.custom_minimum_size = Vector2(110, 0)
		sg.add_child(l)
		var cell := HBoxContainer.new()
		var arr := OptionButton.new()
		arr.add_item("—")
		arr.set_item_metadata(0, 0)
		for v in CharacterBuilder.STANDARD_ARRAY:
			arr.add_item(str(v))
			arr.set_item_metadata(arr.item_count - 1, v)
		arr.item_selected.connect(func(_i: int) -> void: _update_preview())
		cell.add_child(arr)
		var spin := SheetUI.spin(3, 18, 70)
		spin.value = 10
		spin.value_changed.connect(func(_v: float) -> void: _update_preview())
		cell.add_child(spin)
		sg.add_child(cell)
		var fin := Label.new()
		fin.custom_minimum_size = Vector2(110, 0)
		sg.add_child(fin)
		score_inputs[ab] = {"array": arr, "spin": spin, "final": fin}
	points_label = SheetUI.dim("")
	page.add_child(points_label)
	summary_label = Label.new()
	summary_label.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary_label.custom_minimum_size = Vector2(600, 0)
	page.add_child(summary_label)
	warnings_label = Label.new()
	warnings_label.add_theme_color_override("font_color", ThemeBuilder.WARN)
	warnings_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	warnings_label.custom_minimum_size = Vector2(600, 0)
	page.add_child(warnings_label)
	return page


func _build_features(parent: Control) -> Control:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(scroll)
	choices_box = VBoxContainer.new()
	choices_box.add_theme_constant_override("separation", 8)
	choices_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(choices_box)
	return scroll


func _build_spells(parent: Control) -> Control:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(scroll)
	spells_ui = WizardSpells.new()
	spells_ui.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spells_ui.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(spells_ui)
	return scroll


func _build_token(parent: Control) -> Control:
	token_ui = WizardToken.new()
	token_ui.choices = _portrait_choices
	token_ui.changed.connect(func() -> void:
		error_label.text = ""
		_update_sprite_label()
		_refresh_steps())
	parent.add_child(token_ui)
	return token_ui


func _build_review(parent: Control) -> Control:
	var page := _page(parent, 8)
	var row := SheetUI.hbox(page, 12)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	review_text = _info(row)
	var back := TextureRect.new()
	back.texture = PortraitReview.checker()
	back.stretch_mode = TextureRect.STRETCH_TILE
	back.custom_minimum_size = Vector2(180, 180)
	back.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(back)
	review_token = TextureRect.new()
	review_token.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	review_token.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	review_token.set_anchors_preset(Control.PRESET_FULL_RECT)
	back.add_child(review_token)
	review_warnings = Label.new()
	review_warnings.add_theme_color_override("font_color", ThemeBuilder.WARN)
	review_warnings.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	review_warnings.custom_minimum_size = Vector2(600, 0)
	page.add_child(review_warnings)
	party_check = CheckBox.new()
	party_check.text = "Join the party (a row in the Encounter tab)"
	party_check.button_pressed = true
	party_check.focus_mode = Control.FOCUS_NONE
	page.add_child(party_check)
	return page


func _on_ruleset_changed() -> void:
	if _building:
		return
	var d := db()
	_fill(species_option, d.species_ids(), func(id: String) -> String: return str(d.species_record(id).get("name", id)), "—")
	_fill(background_option, d.ids_of("backgrounds"), func(id: String) -> String: return str(d.background(id).get("name", id)), "—")
	_fill(class_option, d.class_ids(), func(id: String) -> String: return CharacterRecord.class_label(id, d), "—")
	_on_species_changed()
	_on_background_changed()
	_on_class_changed()


func _on_species_changed() -> void:
	var d := db()
	var lineages: Array = d.species_record(_meta(species_option)).get("lineages", [])
	lineage_option.clear()
	lineage_option.visible = not lineages.is_empty()
	if not lineages.is_empty():
		lineage_option.add_item("—")
		lineage_option.set_item_metadata(0, "")
		for l: Dictionary in lineages:
			lineage_option.add_item(str(l.get("name", l.get("id", ""))))
			lineage_option.set_item_metadata(lineage_option.item_count - 1, str(l.get("id", "")))
	_update_preview()
	_refresh_info()


func _on_background_changed() -> void:
	var d := db()
	var abilities: Array = d.background(_meta(background_option)).get("abilities", [])
	increase_row.visible = str(d.rule("origin_bonuses", "background")) == "background" and not abilities.is_empty()
	for o: OptionButton in [plus2_option, plus1_option]:
		o.clear()
		for ab: Variant in abilities:
			o.add_item(str(ab))
			o.set_item_metadata(o.item_count - 1, str(ab))
	if plus1_option.item_count > 1:
		plus1_option.select(1)
	_update_preview()
	_refresh_info()


func _on_class_changed() -> void:
	var d := db()
	var cid := _meta(class_option)
	var at := CharacterBuilder.subclass_level(d, cid)
	var subs := d.subclass_ids_for(cid)
	_fill(subclass_option, subs, func(id: String) -> String: return str(d.subclass_record(id).get("name", id)), "— (later)")
	subclass_option.disabled = subs.is_empty() or int(level_spin.value) < at
	subclass_option.tooltip_text = "Picked at %s level %d" % [CharacterRecord.class_label(cid, d), at] if cid != "" else ""
	_update_preview()
	_refresh_info()


func _on_method_changed() -> void:
	var m := method()
	for ab: String in score_inputs:
		var s: Dictionary = score_inputs[ab]
		(s["array"] as OptionButton).visible = m == "standard"
		var spin: SpinBox = s["spin"]
		spin.visible = m != "standard"
		spin.min_value = 8 if m == "point_buy" else 1
		spin.max_value = 15 if m == "point_buy" else 30
		if m == "point_buy":
			spin.set_value_no_signal(clampi(int(spin.value), 8, 15))
	if m == "standard":
		var i := 1
		for ab: String in CharacterModel.ABILITIES:
			var arr: OptionButton = score_inputs[ab]["array"]
			if arr.selected <= 0:
				arr.select(i)
			i += 1
	_update_preview()


func _score(ab: String) -> int:
	var s: Dictionary = score_inputs[ab]
	if method() == "standard":
		var arr: OptionButton = s["array"]
		return int(arr.get_item_metadata(arr.selected)) if arr.selected > 0 else 8
	return int((s["spin"] as SpinBox).value)


func _update_preview() -> void:
	if _building or score_inputs.is_empty() or class_option == null:
		return
	var d := db()
	var f := fields()
	var rec := CharacterBuilder.build("preview", f, d, func(die: int) -> int: return d.hit_die_fixed(die))
	var m := CharacterModel.new(rec, d)
	for ab: String in CharacterModel.ABILITIES:
		var fin: Label = score_inputs[ab]["final"]
		var score := m.ability_score(ab)
		fin.text = "→ %d (%s)" % [score, SheetUI.signed(CharacterModel.modifier(score))]
		fin.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER if score != int(f["scores"][ab]) else ThemeBuilder.TEXT_DIM)
	var problems := CharacterBuilder.score_problems(method(), f["scores"])
	if method() == "point_buy":
		var cost := CharacterBuilder.point_cost(f["scores"])
		points_label.text = "%d of %d points spent" % [cost, CharacterBuilder.POINT_BUY_BUDGET] if cost >= 0 else ""
	else:
		points_label.text = "Origin bonuses (background or species) are added on the right."
	if not increase_row.visible and str(d.rule("origin_bonuses", "")) == "species":
		points_label.text = "2014: the species' ability bonuses are added on the right."
	if increase_row.visible and not spread_check.button_pressed and _meta(plus2_option) == _meta(plus1_option):
		problems.append("the +2 and the +1 go to two different abilities")
	warnings_label.text = "⚠ " + "; ".join(problems) if not problems.is_empty() else ""
	title_label.text = "New character%s" % (": " + f["name"] if f["name"] != "" else "")
	if f["class"] == "":
		summary_label.text = "Choose a class."
		return
	var dc := m.spell_save_dc()
	summary_label.text = "%s · %d HP%s · AC %d · speed %d ft%s" % [CharacterRecord.classes_label(m), m.hp_max(),
		" (rolled when created)" if f["hp_method"] == "roll" else "", m.armor_class(), m.speed(),
		" · spell save DC %d" % dc if dc > 0 else ""]


func _refresh_info() -> void:
	if species_text == null or _building:
		return
	var d := db()
	WizardInfo.species(species_text, d, _meta(species_option), _meta(lineage_option) if lineage_option.visible else "")
	WizardInfo.klass(class_text, d, _meta(class_option))
	WizardInfo.background(background_text, d, _meta(background_option))


## The character's sprite (a file of player_sprites; anything else clears it).
func select_sprite(path: String) -> void:
	token_ui.select_sprite(path)


func _update_sprite_label() -> void:
	if token_ui != null and name_edit != null:
		token_ui.update_label(sprite_file())


func _first_plan() -> Dictionary:
	var f := fields()
	var sig := JSON.stringify([db().id, f["class"], f["subclass"], f["species"], f["lineage"], f["background"], f["background_increases"],
		f["scores"]])
	if sig != _plan_sig:
		_plan_sig = sig
		_plan = CharacterCreation.first_level_plan(f, db())
	return _plan


func _has_spells() -> bool:
	if _meta(class_option) == "" and _meta(background_option) == "":
		return false
	spells_ui.setup(CharacterCreation.build("preview", fields(), db(), picks, {}, func(die: int) -> int: return db().hit_die_fixed(die)), db())
	return spells_ui.has_spells()


## The first level's choice widgets; Expertise and the like count the skills picked on the same page.
func _build_choices() -> void:
	var the_plan := _first_plan()
	var choices := CharacterCreation.feature_choices(the_plan)
	var keys := {}
	for c in choices:
		keys[str(c.get("key", c.get("type", "")))] = true
	for k: String in picks.keys():
		if not keys.has(k):
			picks.erase(k)
	_building_choices = true
	SheetUI.clear(choices_box)
	var d := db()
	var rec := CharacterCreation.base_record("preview", fields(), d)
	_shown_skills = (picks.get("skills", []) as Array).duplicate() if picks.get("skills") is Array else []
	choices_ui = LevelUpChoices.new(CharacterModel.new(rec, d), _meta(class_option), picks)
	var skilled := rec.duplicate(true)
	(skilled["proficiencies"]["skills"] as Array).append_array(_shown_skills)
	var others := LevelUpChoices.new(CharacterModel.new(skilled, d), _meta(class_option), picks)
	choices_box.add_child(SheetUI.dim("The first level's choices for %s. Skills the background gives are marked." % CharacterRecord.class_label(_meta(class_option), d), 700))
	for c in choices:
		(choices_ui if str(c.get("type", "")) == "skills" else others).build(choices_box, c)
	choices_ui.widgets.merge(others.widgets)
	choices_ui.changed.connect(_on_choices_changed)
	others.changed.connect(_on_choices_changed)
	_building_choices = false


func _on_choices_changed() -> void:
	if _building_choices or step != "features":
		return
	var now: Array = picks.get("skills", []) if picks.get("skills") is Array else []
	if now != _shown_skills:
		_build_choices.call_deferred()


func _show_step(s: String) -> void:
	var list := steps()
	step = s if s in list else list[0]
	for k: String in _pages:
		(_pages[k] as Control).visible = k == step
	match step:
		"features":
			_build_choices()
		"spells":
			_has_spells()
		"token":
			if token_ui.ai_panel != null:
				token_ui.ai_panel.set_choices(_portrait_choices())
		"review":
			_refresh_review()
	back_button.disabled = list.find(step) <= 0
	get_ok_button().text = "✓ Create" if step == "review" else "Next ▶"
	_refresh_steps()


func _refresh_steps() -> void:
	SheetUI.clear(step_bar)
	var list := steps()
	for i in list.size():
		var s: String = list[i]
		step_bar.add_child(SheetUI.chip("%d %s" % [i + 1, STEP_TITLES[s]], ThemeBuilder.GOLD if s == step else ThemeBuilder.TEXT_FAINT))


func _refresh_review() -> void:
	var d := db()
	var rec := build_record("preview", func(die: int) -> int: return d.hit_die_fixed(die))
	WizardInfo.review(review_text, rec, d, token_ui.summary(sprite_file()))
	var img := token_ui.image()
	review_token.texture = ImageTexture.create_from_image(img) if img != null else null
	var warn := CharacterBuilder.score_problems(method(), fields()["scores"])
	var the_plan := _first_plan()
	if not the_plan.is_empty():
		warn.append_array(LevelUpPlan.validate(CharacterModel.new(CharacterCreation.base_record("preview", fields(), d), d), the_plan, picks))
	if spells_ui.has_spells():
		warn.append_array(spells_ui.warnings())
	var problem := validate()
	if problem != "":
		warn.append(problem)
	review_warnings.text = ("⚠ " + "\n⚠ ".join(warn)) if not warn.is_empty() else ""


## Which step fixes [param problem].
func _step_of(problem: String) -> String:
	if problem.contains("name"):
		return "basics"
	if problem.contains("class"):
		return "class"
	return "token"


func _portrait_choices() -> Dictionary:
	var d := db()
	var sid := _meta(species_option)
	var cid := _meta(class_option)
	return {"species": sid, "species_name": str(d.species_record(sid).get("name", "")),
		"lineage_name": str(d.lineage(sid, _meta(lineage_option)).get("name", "")) if lineage_option.visible else "",
		"class": cid, "class_name": CharacterRecord.class_label(cid, d) if cid != "" else "", "player": player_edit.text.strip_edges()}


func _grid(parent: Control) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	grid.custom_minimum_size = Vector2(520, 0)
	parent.add_child(grid)
	return grid


func _option(grid: GridContainer, label: String, on_change: Callable) -> OptionButton:
	var o := OptionButton.new()
	o.item_selected.connect(func(_i: int) -> void: on_change.call())
	_row(grid, label, o)
	return o


func _row(grid: GridContainer, label: String, field: Control) -> void:
	var l := Label.new()
	l.text = label
	l.theme_type_variation = &"DimLabel"
	grid.add_child(l)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(field)


## Ids with their labels; the first entry is [param none] (id "").
static func _fill(o: OptionButton, ids: PackedStringArray, label: Callable, none: String) -> void:
	var keep := _meta(o)
	o.clear()
	o.add_item(none)
	o.set_item_metadata(0, "")
	for id in ids:
		o.add_item(str(label.call(id)))
		o.set_item_metadata(o.item_count - 1, id)
		if id == keep:
			o.select(o.item_count - 1)


static func _meta(o: OptionButton) -> String:
	if o == null or o.selected < 0 or o.item_count == 0:
		return ""
	var v: Variant = o.get_item_metadata(o.selected)
	return str(v) if v != null else ""
