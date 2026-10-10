class_name LevelUpDialog
extends AcceptDialog

## The level-up wizard on the DM screen (decision D20): the class (multiclass prerequisites warn, never block — D6), hit
## points rolled (logged at the table) or fixed (D17), the level's features as text with their required choices, spells
## up to the table's counts (a Wizard's spellbook, the edition's swaps, the prepared list), then a before / after review.
## Taken through CharacterSync.edit with an undo entry (LevelUp).

signal leveled(text: String)
signal message(text: String, kind: StringName)

const STEPS: PackedStringArray = ["class", "hp", "features", "spells", "review"]
const STEP_TITLES := {"class": "Class", "hp": "Hit points", "features": "Features & choices", "spells": "Spells",
	"review": "Review"}
const MAX_SIZE := Vector2i(1180, 800)

var sync: CharacterSync = null
var character_id: String = ""
var record: Dictionary = {}
var model: CharacterModel = null
var db: RulesDB = null
var class_id: String = ""
var subclass: String = ""
var the_plan: Dictionary = {}
## {method: "fixed" | "roll" | "manual" | "max", die}
var hp: Dictionary = {"method": "fixed"}
## Choice key -> pick (LevelUpPlan.apply's format).
var picks: Dictionary = {}
var step: String = "class"
var last_error: String = ""

var title_label: Label
var step_bar: HBoxContainer
var back_button: Button
var avail_label: Label
var class_tree: Tree
var subclass_row: HBoxContainer
var subclass_option: OptionButton
var subclass_text: Label
var hp_fixed_button: Button
var hp_roll_button: Button
var hp_die_spin: SpinBox
var hp_info: Label
var features_text: RichTextLabel
var choices_box: VBoxContainer
var spells_box: VBoxContainer
var review_text: RichTextLabel
var warnings_label: Label
var choices_ui: LevelUpChoices = null
var spells_ui: LevelUpSpells = null
## A level-up the player sent from the phone (preset()): shown above the review.
var from_phone: String = ""
## Spell choice key -> SpellPicker, or {out: OptionButton, in: OptionButton} for a swap (spells_ui's).
var pickers: Dictionary = {}

var _pages: Dictionary = {}
var _hp_group := ButtonGroup.new()
var _building := false


func _init() -> void:
	name = "LevelUpDialog"
	theme = ThemeBuilder.create_theme()
	title = "▲ Level up"
	exclusive = true
	dialog_hide_on_ok = false
	_build()
	back_button = add_button("◀ Back", false, "back")
	add_cancel_button("Cancel")
	# Back sits next to Next, Cancel apart on the left.
	var at := get_ok_button().get_index()
	get_ok_button().get_parent().move_child(back_button, at - 1 if back_button.get_index() < at else at)
	custom_action.connect(func(action: StringName) -> void:
		if action == &"back":
			go(-1))
	confirmed.connect(func() -> void:
		if step == "review":
			take()
		else:
			go(1))
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


func _ready() -> void:
	var view := get_tree().root.get_visible_rect().size
	min_size = Vector2i(mini(MAX_SIZE.x, int(view.x) - 40), mini(MAX_SIZE.y, int(view.y) - 72))


## The character [param id] through [param p_sync] (its creature on the open table follows); false when it cannot be read
## or is at the highest level.
func open_for(id: String, p_sync: CharacterSync) -> bool:
	character_id = id
	sync = p_sync if p_sync != null else CharacterSync.new()
	record = sync.live_record(id)
	if record.is_empty():
		last_error = sync.last_error
		return false
	if sync.is_read_only(id) or CharacterRecord.version_of(record) > CharacterRecord.VERSION:
		last_error = "the character was saved by a newer version of the app"
		return false
	db = RulesDB.load_ruleset(Coerce.to_str(record.get("ruleset"), RulesDB.DEFAULT_RULESET))
	model = CharacterModel.new(record, db)
	if LevelUp.at_max_level(model):
		last_error = "%s is already at level %d, the highest level" % [char_name(), db.max_level()]
		return false
	_fill_classes()
	var first := model.primary_class()
	select_class(first if first != "" else (str(db.class_ids()[0]) if not db.class_ids().is_empty() else ""))
	_show_step("class")
	return true


func char_name() -> String:
	var n := Coerce.to_str(record.get("name"), "").strip_edges()
	return n if n != "" else character_id


## The steps this level has (Spells only with spell choices).
func steps() -> PackedStringArray:
	var out := PackedStringArray()
	for s in STEPS:
		if s != "spells" or _spell_choices().size() > 0:
			out.append(s)
	return out


## One step forward (+1) or back (-1).
func go(delta: int) -> void:
	var list := steps()
	var i := clampi(list.find(step) + delta, 0, list.size() - 1)
	_show_step(list[i])


## Picks [param cid] (the plan, picks and pages follow).
func select_class(cid: String) -> void:
	if cid == "":
		return
	if cid != class_id:
		picks.clear()
		subclass = ""
	class_id = cid
	_select_tree_class(cid)
	_refresh_subclass()
	_replan()


func select_subclass(sid: String) -> void:
	subclass = sid
	picks.clear()
	_replan()


## [param method] "fixed" or "roll"; a roll with [param die] 0 rolls now (logged at the table).
func set_hp(method: String, die: int = 0) -> void:
	if the_plan.is_empty():
		return
	var die_size := int(the_plan["hp"]["die"])
	if bool(the_plan["hp"]["first_level"]):
		hp = {"method": "max"}
	elif method == "fixed":
		hp = {"method": "fixed"}
	else:
		var v := die
		var how := "manual"
		if v <= 0:
			how = "roll"
			v = _roll_die(die_size)
		hp = {"method": how, "die": clampi(v, 1, die_size)}
		hp_die_spin.set_value_no_signal(int(hp["die"]))
	_refresh_hp()


func _roll_die(die_size: int) -> int:
	var enc := sync.encounter if sync != null else null
	if enc != null and sync.creature_for(character_id) != null:
		var r := enc.roll_dice("1d%d" % die_size, char_name())
		return r.total if r.ok() else 1
	return DiceRoller.roll("1d%d" % die_size).total


## Takes the level: the record gets it (with an undo entry), its creature on the table follows, one log line.
func take() -> Error:
	if the_plan.is_empty():
		return ERR_UNCONFIGURED
	if LevelUp.at_max_level(model):
		last_error = "already at the highest level"
		message.emit("%s not leveled: %s" % [char_name(), last_error], &"error")
		return ERR_UNAVAILABLE
	var text := summary_line()
	var p := the_plan.duplicate(true)
	var h := hp.duplicate()
	var pk := picks.duplicate(true)
	var rules := db
	var err := sync.edit(character_id, func(r: Dictionary) -> Dictionary: return LevelUp.take(r, p, h, pk, rules), text, "info")
	if err != OK:
		last_error = sync.last_error
		message.emit("%s not leveled: %s" % [char_name(), last_error], &"error")
		return err
	leveled.emit(text)
	hide()
	return OK


## "Mira reaches level 6 (Wizard 6): +6 HP (fixed); Spellbook Counterspell, Haste".
func summary_line() -> String:
	return LevelUpSummary.summary_line(model, _preview_model(), the_plan, hp, picks, char_name())


## A level-up a player sent from the phone: its class, subclass, hit points and picks, shown on the Review step (the DM
## can still change everything); [param note] goes above the review.
func preset(cid: String, sub: String, p_hp: Dictionary, p_picks: Dictionary, note: String = "") -> void:
	select_class(cid)
	if sub != "" and sub != subclass:
		select_subclass(sub)
		for i in subclass_option.item_count:
			if str(subclass_option.get_item_metadata(i)) == sub:
				subclass_option.select(i)
	picks.clear()
	picks.merge(p_picks.duplicate(true), true)
	if sub != "" and model.subclass_of(class_id) == "":
		picks["subclass"] = sub
	_replan()
	if bool(the_plan.get("hp", {}).get("first_level", false)):
		hp = {"method": "max"}
	elif str(p_hp.get("method", "")) in ["roll", "manual"] and int(p_hp.get("die", 0)) > 0:
		hp = {"method": str(p_hp["method"]), "die": clampi(int(p_hp["die"]), 1, int(the_plan["hp"]["die"]))}
		hp_die_spin.set_value_no_signal(int(hp["die"]))
	else:
		hp = {"method": "fixed"}
	_refresh_hp()
	from_phone = note
	_show_step("review")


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
	_pages["class"] = _build_class_page(stack)
	_pages["hp"] = _build_hp_page(stack)
	_pages["features"] = _build_features_page(stack)
	_pages["spells"] = _build_spells_page(stack)
	_pages["review"] = _build_review_page(stack)


func _build_class_page(parent: Control) -> Control:
	var page := SheetUI.vbox(parent, 8)
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	avail_label = Label.new()
	avail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	avail_label.custom_minimum_size = Vector2(600, 0)
	page.add_child(avail_label)
	class_tree = Tree.new()
	class_tree.columns = 3
	class_tree.hide_root = true
	class_tree.select_mode = Tree.SELECT_ROW
	class_tree.column_titles_visible = true
	class_tree.set_column_title(0, "Class")
	class_tree.set_column_title(1, "Level")
	class_tree.set_column_title(2, "")
	class_tree.set_column_expand(0, false)
	class_tree.set_column_custom_minimum_width(0, 200)
	class_tree.set_column_expand(1, false)
	class_tree.set_column_custom_minimum_width(1, 110)
	class_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	class_tree.custom_minimum_size = Vector2(640, 220)
	class_tree.item_selected.connect(func() -> void:
		var it := class_tree.get_selected()
		if it != null:
			select_class(str(it.get_metadata(0))))
	page.add_child(class_tree)
	subclass_row = SheetUI.hbox(page, 8)
	subclass_row.add_child(SheetUI.dim("Subclass at this level"))
	subclass_option = OptionButton.new()
	subclass_option.custom_minimum_size = Vector2(240, 0)
	subclass_option.item_selected.connect(func(i: int) -> void: select_subclass(str(subclass_option.get_item_metadata(i))))
	subclass_row.add_child(subclass_option)
	subclass_text = SheetUI.dim("", 640)
	page.add_child(subclass_text)
	return page


func _build_hp_page(parent: Control) -> Control:
	var page := SheetUI.vbox(parent, 10)
	page.add_child(SheetUI.dim("Hit points for the new level: the fixed value, or the class's hit die rolled (the roll goes into "
		+ "the combat log at the table). The Constitution modifier is added either way.", 640))
	var row := SheetUI.hbox(page, 12)
	hp_fixed_button = _hp_button(row, "fixed")
	hp_roll_button = _hp_button(row, "roll")
	var typed := SheetUI.hbox(page, 8)
	typed.add_child(SheetUI.dim("Rolled with real dice? The die shows"))
	hp_die_spin = SheetUI.spin(1, 12, 70, "The number on the hit die")
	typed.add_child(hp_die_spin)
	var use := Button.new()
	use.text = "Use it"
	use.focus_mode = Control.FOCUS_NONE
	use.pressed.connect(func() -> void: set_hp("roll", int(hp_die_spin.value)))
	typed.add_child(use)
	hp_info = Label.new()
	hp_info.add_theme_font_size_override("font_size", 16)
	page.add_child(hp_info)
	return page


func _hp_button(parent: Control, method: String) -> Button:
	var b := Button.new()
	b.toggle_mode = true
	b.button_group = _hp_group
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(260, 64)
	b.add_theme_font_size_override("font_size", 16)
	b.pressed.connect(func() -> void: set_hp(method))
	parent.add_child(b)
	return b


func _build_features_page(parent: Control) -> Control:
	var page := HBoxContainer.new()
	page.add_theme_constant_override("separation", 12)
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(page)
	features_text = RichTextLabel.new()
	features_text.custom_minimum_size = Vector2(360, 260)
	features_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	features_text.size_flags_stretch_ratio = 0.9
	features_text.selection_enabled = true
	page.add_child(features_text)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_child(scroll)
	choices_box = VBoxContainer.new()
	choices_box.add_theme_constant_override("separation", 8)
	choices_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(choices_box)
	return page


func _build_spells_page(parent: Control) -> Control:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(scroll)
	spells_box = VBoxContainer.new()
	spells_box.add_theme_constant_override("separation", 10)
	spells_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(spells_box)
	return scroll


func _build_review_page(parent: Control) -> Control:
	var page := SheetUI.vbox(parent, 8)
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	review_text = RichTextLabel.new()
	review_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	review_text.custom_minimum_size = Vector2(600, 260)
	review_text.selection_enabled = true
	page.add_child(review_text)
	warnings_label = Label.new()
	warnings_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	warnings_label.custom_minimum_size = Vector2(600, 0)
	warnings_label.add_theme_color_override("font_color", ThemeBuilder.WARN)
	page.add_child(warnings_label)
	return page


func _fill_classes() -> void:
	class_tree.clear()
	var root := class_tree.create_item()
	var opts := LevelUpPlan.options(model)
	var own := model.class_ids()
	opts.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ia := own.find(str(a["class"]))
		var ib := own.find(str(b["class"]))
		if (ia >= 0) != (ib >= 0):
			return ia >= 0
		return ia < ib if ia >= 0 else str(a["name"]) < str(b["name"]))
	for o in opts:
		var it := class_tree.create_item(root)
		it.set_text(0, str(o["name"]))
		it.set_metadata(0, str(o["class"]))
		var lv := int(o["level"])
		it.set_text(1, "%d → %d" % [lv - 1, lv] if lv > 1 else ("level 1" if model.total_level() == 0 else "new class"))
		var note := "; ".join(o["warnings"]) if not (o["warnings"] as PackedStringArray).is_empty() else ""
		it.set_text(2, note)
		it.set_custom_color(0, ThemeBuilder.TEXT if str(o["class"]) in own else ThemeBuilder.TEXT_DIM)
		if note != "":
			it.set_custom_color(2, ThemeBuilder.WARN)
			it.set_tooltip_text(2, note)
	var n := Advancement.levels_available(record, model)
	var st := Advancement.status(record, model)
	if n > 0:
		avail_label.text = "▲ %s — %s." % [Advancement.available_text(record, model),
			"by XP (%s)" % Advancement.format_xp(int(st["xp"])) if str(st["mode"]) == "xp" else "a milestone"]
		avail_label.add_theme_color_override("font_color", ThemeBuilder.OK)
	else:
		avail_label.text = "No level is available yet (%s). You can take it anyway." % (
			"XP %s of %s" % [Advancement.format_xp(int(st["xp"])), Advancement.format_xp(int(st["next"]))]
			if str(st["mode"]) == "xp" else "milestone leveling: award a milestone first, or take the level now")
		avail_label.add_theme_color_override("font_color", ThemeBuilder.WARN)


func _select_tree_class(cid: String) -> void:
	var root := class_tree.get_root()
	if root == null:
		return
	for it in root.get_children():
		if str(it.get_metadata(0)) == cid and not it.is_selected(0):
			it.select(0)


func _refresh_subclass() -> void:
	var lv := model.class_level(class_id) + 1
	var row := db.level_row(class_id, lv)
	var picks_sub := (row.get("choices", []) as Array).any(func(c: Variant) -> bool:
		return typeof(c) == TYPE_DICTIONARY and str((c as Dictionary).get("type", "")) == "subclass")
	var wanted := picks_sub and model.subclass_of(class_id) == ""
	subclass_row.visible = wanted
	subclass_text.visible = wanted
	subclass_option.clear()
	if not wanted:
		return
	var ids := db.subclass_ids_for(class_id)
	for sid in ids:
		subclass_option.add_item(str(db.subclass_record(sid).get("name", sid)))
		subclass_option.set_item_metadata(subclass_option.item_count - 1, sid)
	if subclass == "" and not ids.is_empty():
		subclass = ids[0]
	for i in subclass_option.item_count:
		if str(subclass_option.get_item_metadata(i)) == subclass:
			subclass_option.select(i)
	subclass_text.text = "No subclass in the rules data: write it in the features text." if ids.is_empty() else ""
	for o in LevelUp.options(model, {"type": "subclass"}, class_id):
		if o["id"] == subclass:
			subclass_text.text = "Features: " + str(o["text"])


func _replan() -> void:
	the_plan = LevelUpPlan.plan(model, class_id, subclass)
	if the_plan.has("subclass") and str(the_plan["subclass"]) != "" and model.subclass_of(class_id) == "":
		picks["subclass"] = str(the_plan["subclass"])
	title_label.text = "%s — level %d → %d (%s %d)" % [char_name(), model.total_level(), int(the_plan.get("total_level", 1)),
		the_plan.get("class_name", class_id), int(the_plan.get("level", 1))]
	hp = {"method": "max"} if bool(the_plan.get("hp", {}).get("first_level", false)) else {"method": "fixed"}
	_refresh_hp()
	# The choice widgets report their presets while they are built; the steps are drawn once afterwards.
	_building = true
	_build_features()
	_build_spells()
	_building = false
	_refresh_steps()


func _refresh_hp() -> void:
	if the_plan.is_empty() or not the_plan.has("hp"):
		return
	var h: Dictionary = the_plan["hp"]
	var con := int(h["con_mod"])
	var first := bool(h["first_level"])
	# Per-level bonuses (Dwarven Toughness, Draconic Resilience) come on top of the die and CON.
	var extra := int(h["hp_max_after_fixed"]) - int(h["hp_max_before"]) - int(h["gain_fixed"])
	var more := " + %d" % extra if extra > 0 else ""
	hp_fixed_button.text = "Fixed: %+d\n(%d %s CON %d%s)" % [int(h["gain_fixed"]) + maxi(0, extra),
		int(h["die"]) if first else int(h["fixed"]), "+" if con >= 0 else "−", absi(con), more]
	hp_roll_button.text = "Roll %s %s CON %d%s" % [h["roll"], "+" if con >= 0 else "−", absi(con), more]
	hp_roll_button.disabled = first
	hp_die_spin.max_value = int(h["die"])
	var method := str(hp.get("method", "fixed"))
	hp_fixed_button.set_pressed_no_signal(method in ["fixed", "max"])
	hp_roll_button.set_pressed_no_signal(method in ["roll", "manual"])
	var after := _preview_model()
	var before_max := model.hp_max() if model.total_level() > 0 else 0
	var line := "Max HP %d → %d (%+d)" % [before_max, after.hp_max(), after.hp_max() - before_max]
	if first:
		line += " — the first level takes the hit die's maximum"
	elif method in ["roll", "manual"]:
		line += " — the die shows %d" % int(hp.get("die", 0))
	line += "\n%s rise by the same amount · Hit Point Dice %s → %s" % ["The entered maximum and the current HP"
		if bool(h.get("entered", false)) else "Current HP", LevelUpSummary.dice_text(model.hit_dice()),
		LevelUpSummary.dice_text(after.hit_dice())]
	hp_info.text = line


func _build_features() -> void:
	features_text.clear()
	var ids: Array = the_plan.get("features", [])
	if ids.is_empty():
		features_text.push_color(ThemeBuilder.TEXT_DIM)
		features_text.add_text("No new features at this level.")
		features_text.pop()
	for fid: Variant in ids:
		var f := db.feature(str(fid))
		features_text.push_bold()
		features_text.push_color(ThemeBuilder.GOLD_HOVER)
		features_text.add_text(str(f.get("name", LevelUp.pretty(str(fid)))))
		features_text.pop()
		features_text.pop()
		features_text.newline()
		var text := str(f.get("text", "")).replace("**", "").strip_edges()
		if text.length() > 900:
			text = text.left(900) + "…"
		features_text.push_color(ThemeBuilder.TEXT_DIM)
		features_text.add_text(text)
		features_text.pop()
		features_text.newline()
		features_text.newline()
	SheetUI.clear(choices_box)
	choices_ui = LevelUpChoices.new(model, class_id, picks)
	choices_ui.changed.connect(_on_picks_changed)
	var any := false
	for c: Dictionary in the_plan.get("choices", []):
		if str(c.get("type", "")) == "subclass" or LevelUpChoices.is_spell_choice(c):
			continue
		any = true
		choices_ui.build(choices_box, c)
	if not any:
		choices_box.add_child(SheetUI.dim("No choices to make at this level."))


## Spell choices: cantrips, new spells, the spellbook, the prepared list, swaps.
func _spell_choices() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Dictionary in the_plan.get("choices", []):
		if LevelUpChoices.is_spell_choice(c):
			out.append(c)
	return out


func _build_spells() -> void:
	SheetUI.clear(spells_box)
	spells_ui = LevelUpSpells.new(db, class_id, picks, SheetUI.dict(SheetUI.dict(record.get("spells")).get(class_id)))
	spells_ui.changed.connect(_on_picks_changed)
	spells_ui.build(spells_box, _spell_choices())
	pickers = spells_ui.pickers


func _on_picks_changed() -> void:
	if _building:
		return
	if step == "review":
		_refresh_review()
	_refresh_steps()


func _show_step(s: String) -> void:
	step = s if s in steps() else "class"
	for k: String in _pages:
		(_pages[k] as Control).visible = k == step
	if step == "hp":
		_refresh_hp()
	if step == "review":
		_refresh_review()
	var list := steps()
	back_button.disabled = list.find(step) <= 0
	get_ok_button().text = "▲ Take level %d" % int(the_plan.get("total_level", 1)) if step == "review" else "Next ▶"
	_refresh_steps()


func _refresh_steps() -> void:
	SheetUI.clear(step_bar)
	var list := steps()
	for i in list.size():
		var s: String = list[i]
		var chip := SheetUI.chip("%d %s" % [i + 1, STEP_TITLES[s]], ThemeBuilder.GOLD if s == step else ThemeBuilder.TEXT_FAINT)
		step_bar.add_child(chip)


## The character after this level (nothing written).
func _preview_model() -> CharacterModel:
	if the_plan.is_empty():
		return model
	return CharacterModel.new(LevelUp.take(record, the_plan, hp, picks, db), db)


func _refresh_review() -> void:
	var after := _preview_model()
	review_text.clear()
	if from_phone != "":
		review_text.push_color(ThemeBuilder.INFO)
		review_text.add_text("📱 %s" % from_phone)
		review_text.pop()
		review_text.newline()
		review_text.newline()
	var rows := LevelUpSummary.rows(model, after, record, the_plan, hp)
	review_text.push_table(3)
	for i in rows.size():
		var row: Array = rows[i]
		for j in 3:
			review_text.push_cell()
			var faint := i == 0 or j == 0
			review_text.push_color(ThemeBuilder.TEXT_FAINT if i == 0 else (ThemeBuilder.TEXT_DIM if faint else
				(ThemeBuilder.OK if j == 2 and str(row[1]) != str(row[2]) else ThemeBuilder.TEXT)))
			review_text.add_text(("%s   " % row[j]) if j < 2 else str(row[j]))
			review_text.pop()
			review_text.pop()
	review_text.pop()
	review_text.newline()
	var lines := LevelUpSummary.pick_lines(db, picks)
	if not lines.is_empty():
		review_text.newline()
		review_text.push_bold()
		review_text.add_text("Choices: ")
		review_text.pop()
		review_text.add_text("; ".join(lines))
		review_text.newline()
	var feats: Array = the_plan.get("features", [])
	for f: Variant in feats:
		var feature := db.feature(str(f))
		review_text.newline()
		review_text.push_bold()
		review_text.push_color(ThemeBuilder.GOLD_HOVER)
		review_text.add_text(str(feature.get("name", LevelUp.pretty(str(f)))))
		review_text.pop()
		review_text.pop()
		var text := str(feature.get("text", "")).replace("**", "").strip_edges()
		if text != "":
			review_text.push_color(ThemeBuilder.TEXT_DIM)
			review_text.add_text("  " + (text if text.length() <= 360 else text.left(360) + "…"))
			review_text.pop()
		review_text.newline()
	var warn := LevelUpSummary.warnings(model, the_plan, picks, record)
	warnings_label.text = ("⚠ " + "\n⚠ ".join(warn) + "\nThe level can be taken anyway.") if not warn.is_empty() else ""
