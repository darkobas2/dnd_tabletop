class_name CharacterSheetDialog
extends AcceptDialog

## The character sheet on the DM screen: every number of a character under its ruleset with its live table state; each
## edit is written at once through CharacterSync.edit (the creature on the open map follows). Level up (and undo the last
## level) and cast spells from here.

signal message(text: String, kind: StringName)
## A spell was cast from the Spells tab (SpellTracker.cast's result; an area is placed next at the table).
signal cast_done(result: Dictionary)

const DEBOUNCE := 0.6
const MAX_SIZE := Vector2i(1400, 860)
const ABILITY_NAMES := {"STR": "Strength", "DEX": "Dexterity", "CON": "Constitution", "INT": "Intelligence",
	"WIS": "Wisdom", "CHA": "Charisma"}
const RANK_GLYPHS: PackedStringArray = ["○", "●", "◆"]

var character_id: String = ""
## Writes go through it; a detached one (no table) writes the store only.
var sync: CharacterSync = null
## Casts and Concentration (the Session's at the table; a detached one away from it).
var tracker: SpellTracker = null
## The record as shown (with the live table state).
var record: Dictionary = {}
var model: CharacterModel = null
## The character's creature on the open table, else null.
var creature: CreatureState = null
var read_only: bool = false
var last_error: String = ""

var portrait: TextureRect
var name_edit: LineEdit
var player_edit: LineEdit
var classes_label: Label
var identity_label: Label
var banner: Label
var hp_spin: SpinBox
var hp_max_label: Label
var temp_spin: SpinBox
## "Hit dice 4/6 d10" under the HP.
var dice_label: Label
var mode_option: OptionButton
var xp_spin: SpinBox
var xp_bar: ProgressBar
var xp_label: Label
var level_up_label: Label
var level_up_button: Button
var undo_button: Button
## ability -> {mod: Label, score: SpinBox, save: Button}
var ability_tiles: Dictionary = {}
## "ac", "initiative", "speed", "proficiency", "passive", "spell" -> {value: Label, sub: Label, tile}
var stat_tiles: Dictionary = {}
## skill id -> {rank: Button, bonus: Label}
var skill_rows: Dictionary = {}
var tabs: TabContainer
var combat_tab: SheetCombatTab
var spells_tab: SheetSpellsTab
var features_tab: SheetFeaturesTab
var notes_tab: SheetNotesTab

var _content: VBoxContainer
var _pending: Dictionary = {} # key -> Callable, run by the debounce timer or on close
var _timer: Timer
var _bound: EncounterState = null
var _refresh_queued := false
var _portrait_key := ""


func _init() -> void:
	name = "CharacterSheetDialog"
	theme = ThemeBuilder.create_theme()
	title = "Character sheet"
	ok_button_text = "Close"
	exclusive = true
	_build()
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = DEBOUNCE
	_timer.timeout.connect(flush_pending)
	add_child(_timer, false, Node.INTERNAL_MODE_FRONT)
	visibility_changed.connect(func() -> void:
		if not visible:
			flush_pending()
			_unbind()
			queue_free())


## Sized to the window (never larger than it) once it is in the tree.
func _ready() -> void:
	min_size = fit_size(get_tree().root.get_visible_rect().size)


## Closed with its table (a scene change): what is still waiting is written.
func _exit_tree() -> void:
	flush_pending()
	_unbind()


static func fit_size(view: Vector2) -> Vector2i:
	return Vector2i(mini(MAX_SIZE.x, int(view.x) - 40), mini(MAX_SIZE.y, int(view.y) - 72))


## Loads the character; false when it cannot be read ([member last_error]).
func open_for(id: String, p_sync: CharacterSync, p_tracker: SpellTracker = null) -> bool:
	character_id = id
	sync = p_sync if p_sync != null else CharacterSync.new()
	tracker = p_tracker if p_tracker != null else SpellTracker.new()
	refresh()
	if record.is_empty():
		return false
	_bind(sync.encounter)
	return true


## Re-reads the character and shows it.
func refresh() -> void:
	_refresh_queued = false
	if sync == null:
		return
	creature = sync.creature_for(character_id)
	var rec := sync.live_record(character_id)
	if rec.is_empty():
		last_error = sync.last_error
		return
	record = rec
	model = CharacterModel.new(record)
	var was_read_only := read_only
	read_only = sync.is_read_only(character_id) or CharacterRecord.version_of(record) > CharacterRecord.VERSION
	title = "Character sheet — %s" % char_name()
	_refresh_header()
	_refresh_strip()
	_refresh_skills()
	combat_tab.refresh()
	spells_tab.refresh()
	features_tab.refresh()
	notes_tab.refresh()
	if read_only and not was_read_only:
		SheetUI.set_inputs_enabled(_content, false)


func is_at_table() -> bool:
	return creature != null


func encounter() -> EncounterState:
	return sync.encounter if sync != null else null


## Writes [param change] (record -> record) now; [param log_text] goes into the combat log at the table.
func commit(change: Callable, log_text: String = "", log_type: String = "edit") -> Error:
	if read_only or sync == null:
		return ERR_UNAVAILABLE
	var err := sync.edit(character_id, change, log_text, log_type)
	if err != OK:
		last_error = sync.last_error
		message.emit("%s not saved: %s" % [char_name(), last_error], &"error")
	refresh()
	return err


## Runs [param action] after a short pause (typing, spin box arrows); a newer action of the same key replaces it.
func queue_commit(key: String, action: Callable) -> void:
	_pending[key] = action
	_timer.start()


func has_pending(key: String) -> bool:
	return _pending.has(key)


## Runs the waiting actions now; each stays pending until it runs, so the refresh after one keeps the others' text.
func flush_pending() -> void:
	if _timer != null:
		_timer.stop()
	while not _pending.is_empty():
		var key: String = _pending.keys()[0]
		var action: Callable = _pending[key]
		_pending.erase(key)
		action.call()


## The level-up wizard over the sheet; the sheet shows the new level when it is taken.
func open_level_up() -> LevelUpDialog:
	flush_pending()
	var d := LevelUpDialog.new()
	if not d.open_for(character_id, sync):
		d.queue_free()
		message.emit("Cannot level up %s: %s" % [char_name(), d.last_error], &"error")
		return null
	d.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	d.leveled.connect(func(text: String) -> void:
		message.emit(text, &"success")
		refresh())
	add_child(d)
	d.popup_centered()
	return d


## Asks, then takes the last level back.
func confirm_undo_level() -> ConfirmDialog:
	var last := LevelUp.last(record)
	if last.is_empty():
		return null
	var lvl := int(last.get("level", 0))
	return ConfirmDialog.ask(self, "Undo level %d" % lvl, ("%s goes back to level %d: the %s level, its choices, ability scores, "
		+ "proficiencies, feats and spells are as they were before it, and the %d hit points it gave come off. Changes made to "
		+ "those since are lost.") % [char_name(), lvl - 1, CharacterRecord.class_label(str(last.get("class", "")), model.db),
		int(last.get("hp_gain", 0))], undo_level, "Undo level %d" % lvl, true)


func undo_level() -> Error:
	var last := LevelUp.last(record)
	if last.is_empty():
		return ERR_DOES_NOT_EXIST
	var text := "%s's level %d is undone (%s)" % [char_name(), int(last.get("level", 0)),
		CharacterRecord.class_label(str(last.get("class", "")), model.db)]
	return commit(func(r: Dictionary) -> Dictionary: return LevelUp.undo(r), text, "info")


## The cast dialog over the sheet.
func open_cast() -> CastSpellDialog:
	flush_pending()
	var d := CastSpellDialog.new()
	if not d.open_for_character(character_id, sync, tracker):
		d.queue_free()
		message.emit("Cannot cast: %s" % d.last_error, &"error")
		return null
	d.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	d.cast_done.connect(func(r: Dictionary) -> void:
		refresh()
		cast_done.emit(r))
	add_child(d)
	d.popup_centered()
	return d


## The Spells editor over the sheet ([param focus] "prepared": the prepared list first).
func open_spells_editor(focus: String = "") -> SpellsEditorDialog:
	flush_pending()
	var d := SpellsEditorDialog.new()
	if not d.open_for(character_id, sync, focus):
		d.queue_free()
		message.emit("Cannot edit the spells: %s" % d.last_error, &"error")
		return null
	d.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
	d.saved.connect(func(text: String) -> void:
		message.emit(text, &"success")
		refresh())
	add_child(d)
	d.popup_centered()
	return d


## Ends the character's Concentration (at the table through its creature; its areas go too).
func end_concentration() -> void:
	if tracker.end_character_concentration(character_id, sync) != OK:
		message.emit("%s: %s" % [char_name(), sync.last_error], &"error")
	refresh()


## HP at the table through the encounter (logged, HP rules applied); away from it into the record.
func set_hp(value: int) -> void:
	var c := _table_creature()
	if c != null:
		sync.encounter.set_hp(c.id, value)
		refresh()
	else:
		commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_hp(r, value, CharacterModel.new(r)))


func set_temp_hp(value: int) -> void:
	var c := _table_creature()
	if c != null:
		sync.encounter.set_temp_hp(c.id, value)
		refresh()
	else:
		commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_temp_hp(r, value))


func set_condition(cond: String, on: bool) -> void:
	var c := _table_creature()
	if c != null:
		sync.encounter.set_condition(c.id, cond, on)
		refresh()


func set_death_saves(successes: int, failures: int) -> void:
	var c := _table_creature()
	if c != null:
		sync.encounter.update_creature(c.id, {"death_saves": {"successes": successes, "failures": failures}})
		refresh()
	else:
		commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_death_saves(r, successes, failures))


## The character's creature while its table is open (null once the map closed).
func _table_creature() -> CreatureState:
	return sync.creature_for(character_id) if sync != null and sync.encounter != null else null


## The live HP, temp HP and death saves: the creature's at the table, else the record's.
func live_hp() -> Dictionary:
	if creature != null:
		return {"hp": creature.hp, "temp": creature.hp_temp, "successes": int(creature.death_saves.get("successes", 0)),
			"failures": int(creature.death_saves.get("failures", 0)), "conditions": creature.conditions.duplicate()}
	var st := SheetUI.dict(record.get("state"))
	var ds := SheetUI.dict(st.get("death_saves"))
	return {"hp": Coerce.to_int(st.get("hp"), model.effective_hp_max()), "temp": Coerce.to_int(st.get("hp_temp"), 0),
		"successes": Coerce.to_int(ds.get("successes"), 0), "failures": Coerce.to_int(ds.get("failures"), 0),
		"conditions": Array(st.get("conditions")) if typeof(st.get("conditions")) == TYPE_ARRAY else []}


## The character's name for messages and the log.
func char_name() -> String:
	var n := Coerce.to_str(record.get("name"), "").strip_edges()
	return n if n != "" else character_id


func _build() -> void:
	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 8)
	add_child(_content)
	_build_header(_content)
	banner = Label.new()
	banner.theme_type_variation = &"DimLabel"
	banner.add_theme_font_size_override("font_size", 12)
	banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	banner.custom_minimum_size = Vector2(600, 0)
	_content.add_child(banner)
	_build_strip(_content)
	var body := SheetUI.hbox(_content, 10)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_build_skills(body)
	tabs = TabContainer.new()
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.custom_minimum_size = Vector2(560, 220)
	body.add_child(tabs)
	combat_tab = SheetCombatTab.new(self)
	spells_tab = SheetSpellsTab.new(self)
	features_tab = SheetFeaturesTab.new(self)
	notes_tab = SheetNotesTab.new(self)
	for t: Control in [combat_tab, spells_tab, features_tab, notes_tab]:
		tabs.add_child(t)
	for i in 4:
		tabs.set_tab_title(i, ["⚔ Combat", "✨ Spells", "📜 Features", "📝 Notes"][i])


func _build_header(parent: Control) -> void:
	var row := SheetUI.hbox(parent, 12)
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"InsetPanel"
	row.add_child(frame)
	portrait = TextureRect.new()
	portrait.custom_minimum_size = Vector2(72, 72)
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	frame.add_child(portrait)
	var who := SheetUI.vbox(row, 2)
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var names := SheetUI.hbox(who, 8)
	name_edit = LineEdit.new()
	name_edit.flat = true
	name_edit.placeholder_text = "Character name"
	name_edit.add_theme_font_size_override("font_size", 22)
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.custom_minimum_size = Vector2(220, 0)
	name_edit.tooltip_text = "The character's name (its creature on every map follows)"
	name_edit.text_submitted.connect(func(_t: String) -> void: _commit_text("name", name_edit))
	name_edit.focus_exited.connect(func() -> void: _commit_text("name", name_edit))
	names.add_child(name_edit)
	names.add_child(SheetUI.dim("Player"))
	player_edit = LineEdit.new()
	player_edit.placeholder_text = "who plays it"
	player_edit.custom_minimum_size = Vector2(140, 0)
	player_edit.text_submitted.connect(func(_t: String) -> void: _commit_text("player", player_edit))
	player_edit.focus_exited.connect(func() -> void: _commit_text("player", player_edit))
	names.add_child(player_edit)
	classes_label = Label.new()
	classes_label.add_theme_font_size_override("font_size", 15)
	classes_label.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	who.add_child(classes_label)
	identity_label = SheetUI.dim("")
	identity_label.clip_text = true
	identity_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	who.add_child(identity_label)
	row.add_child(_build_hp_tile())
	row.add_child(_build_advancement())


func _build_hp_tile() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var line := SheetUI.hbox(box, 4)
	hp_spin = SheetUI.spin(0, 999, 74, "Current hit points (at the table: Set HP, logged)")
	hp_spin.add_theme_font_size_override("font_size", 18)
	hp_spin.value_changed.connect(func(v: float) -> void: queue_commit("hp", set_hp.bind(int(v))))
	line.add_child(hp_spin)
	hp_max_label = SheetUI.value_label("/ 0", 18, ThemeBuilder.TEXT_DIM)
	line.add_child(hp_max_label)
	var t := SheetUI.hbox(box, 4)
	t.alignment = BoxContainer.ALIGNMENT_CENTER
	t.add_child(SheetUI.dim("Temp"))
	temp_spin = SheetUI.spin(0, 999, 64, "Temporary hit points (lost first, gone after a Long Rest)")
	temp_spin.value_changed.connect(func(v: float) -> void: queue_commit("temp", set_temp_hp.bind(int(v))))
	t.add_child(temp_spin)
	dice_label = Label.new()
	dice_label.theme_type_variation = &"FaintLabel"
	dice_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dice_label.tooltip_text = "Hit Point Dice left (⚔ Combat tab to mark them; a Short Rest spends them)"
	dice_label.mouse_filter = Control.MOUSE_FILTER_PASS
	box.add_child(dice_label)
	return SheetUI.tile("Hit points", box, 176)


func _build_advancement() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	var line := SheetUI.hbox(box, 6)
	mode_option = OptionButton.new()
	mode_option.add_item("Milestone")
	mode_option.add_item("XP")
	mode_option.tooltip_text = "How this character levels: milestones you grant, or experience points"
	mode_option.item_selected.connect(func(_i: int) -> void: _commit_advancement())
	line.add_child(mode_option)
	line.add_child(SheetUI.dim("XP"))
	xp_spin = SheetUI.spin(0, 999999, 96, "Experience points")
	xp_spin.value_changed.connect(func(_v: float) -> void: queue_commit("xp", _commit_advancement))
	line.add_child(xp_spin)
	xp_bar = ProgressBar.new()
	xp_bar.show_percentage = false
	xp_bar.custom_minimum_size = Vector2(240, 6)
	xp_bar.max_value = 1.0
	box.add_child(xp_bar)
	xp_label = Label.new()
	xp_label.theme_type_variation = &"FaintLabel"
	box.add_child(xp_label)
	var actions := SheetUI.hbox(box, 6)
	level_up_label = Label.new()
	level_up_label.add_theme_color_override("font_color", ThemeBuilder.OK)
	level_up_label.add_theme_font_size_override("font_size", 13)
	actions.add_child(level_up_label)
	level_up_button = Button.new()
	level_up_button.text = "▲ Level up…"
	level_up_button.focus_mode = Control.FOCUS_NONE
	level_up_button.pressed.connect(open_level_up)
	actions.add_child(level_up_button)
	undo_button = Button.new()
	undo_button.theme_type_variation = &"FlatButton"
	undo_button.focus_mode = Control.FOCUS_NONE
	undo_button.pressed.connect(confirm_undo_level)
	actions.add_child(undo_button)
	return SheetUI.tile("Advancement", box, 270)


func _build_strip(parent: Control) -> void:
	var strip := SheetUI.hbox(parent, 6)
	for ab: String in CharacterModel.ABILITIES:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 1)
		var mod := SheetUI.value_label("+0", 22, ThemeBuilder.GOLD_HOVER)
		box.add_child(mod)
		var score := SheetUI.spin(1, 30, 62,
			"%s score (the base score moves; origin bonuses and increases stay)" % ABILITY_NAMES[ab])
		score.value_changed.connect(func(v: float) -> void:
			queue_commit("score_" + ab, func() -> void:
				commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_score(r, ab, int(v), CharacterModel.new(r).db))))
		box.add_child(score)
		var save := Button.new()
		save.theme_type_variation = &"FlatButton"
		save.focus_mode = Control.FOCUS_NONE
		save.add_theme_font_size_override("font_size", 11)
		save.tooltip_text = "Saving throw; click to add or remove the proficiency"
		save.pressed.connect(func() -> void:
			var on := not (ab in model.save_proficiencies())
			commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_save(r, ab, on, CharacterModel.new(r))))
		box.add_child(save)
		var tile := SheetUI.tile(ABILITY_NAMES[ab], box, 90)
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		strip.add_child(tile)
		ability_tiles[ab] = {"mod": mod, "score": score, "save": save}
	var sep := VSeparator.new()
	strip.add_child(sep)
	for spec: Array in [["ac", "Armor class"], ["initiative", "Initiative"], ["speed", "Speed"], ["proficiency", "Proficiency"],
			["passive", "Passive Perc."], ["spell", "Spell save DC"]]:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 0)
		var value := SheetUI.value_label("—", 22)
		box.add_child(value)
		var sub := Label.new()
		sub.theme_type_variation = &"FaintLabel"
		sub.add_theme_font_size_override("font_size", 10)
		sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(sub)
		var tile := SheetUI.tile(spec[1], box, 78)
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		strip.add_child(tile)
		stat_tiles[spec[0]] = {"value": value, "sub": sub, "tile": tile}


func _build_skills(parent: Control) -> void:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(250, 0)
	parent.add_child(scroll)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"InsetPanel"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	panel.add_child(box)
	var head := SheetUI.header(box, "Skills")
	head.tooltip_text = "○ none · ● proficient · ◆ expertise — click the mark to change it"
	var db := RulesDB.load_ruleset(RulesDB.DEFAULT_RULESET)
	for sid in db.skill_ids():
		var row := SheetUI.hbox(box, 4)
		var rank := Button.new()
		rank.theme_type_variation = &"FlatButton"
		rank.focus_mode = Control.FOCUS_NONE
		rank.custom_minimum_size = Vector2(24, 0)
		rank.tooltip_text = "Click: none → proficient → expertise"
		rank.pressed.connect(func() -> void:
			var next := (model.skill_rank(sid) + 1) % 3
			commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_skill_rank(r, sid, next)))
		row.add_child(rank)
		var label := Label.new()
		label.text = "%s (%s)" % [db.skill_name(sid), db.skill_ability(sid)]
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.add_theme_font_size_override("font_size", 12)
		row.add_child(label)
		var bonus := Label.new()
		bonus.custom_minimum_size = Vector2(30, 0)
		bonus.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(bonus)
		skill_rows[sid] = {"rank": rank, "bonus": bonus}


func _refresh_header() -> void:
	var key := "%s|%s" % [record.get("id"), record.get("sprite")]
	if key != _portrait_key:
		_portrait_key = key
		portrait.texture = SheetUI.portrait_of(record)
	if not name_edit.has_focus():
		name_edit.text = Coerce.to_str(record.get("name"), "")
	if not player_edit.has_focus():
		player_edit.text = Coerce.to_str(record.get("player"), "")
	var classes := CharacterRecord.classes_label(model)
	var subs := PackedStringArray()
	for cid in model.class_ids():
		var sub := model.subclass_of(cid)
		if sub != "":
			subs.append(str(model.db.subclass_record(sub).get("name", CharacterRecord.display_name(sub))))
	classes_label.text = "%s%s · level %d" % [classes if classes != "" else "No class",
		" (%s)" % ", ".join(subs) if not subs.is_empty() else "", model.total_level()]
	var bits := PackedStringArray()
	var species := CharacterRecord.species_label(record, model.db)
	if species != "":
		bits.append(species)
	var bg := Coerce.to_str(SheetUI.dict(record.get("background")).get("id"), "")
	if bg != "":
		bits.append(str(model.db.background(bg).get("name", CharacterRecord.display_name(bg))))
	bits.append(CharactersTab.ruleset_label(model.ruleset_id()) + " rules")
	if Coerce.to_str(record.get("sprite"), "") != "":
		bits.append(str(record["sprite"]))
	identity_label.text = " · ".join(bits)
	var hp := live_hp()
	var hp_max := creature.hp_max if creature != null else model.effective_hp_max()
	if not has_pending("hp"):
		hp_spin.max_value = hp_max
		hp_spin.set_value_no_signal(int(hp["hp"]))
	hp_max_label.text = "/ %d" % hp_max
	hp_spin.add_theme_color_override("font_color", ThemeBuilder.hp_color(int(hp["hp"]), hp_max))
	if not has_pending("temp"):
		temp_spin.set_value_no_signal(int(hp["temp"]))
	var pool := model.hit_dice()
	var left := model.hit_dice_remaining()
	var dice := PackedStringArray()
	for die: String in pool:
		dice.append("%d/%d %s" % [int(left.get(die, 0)), int(pool[die]), die])
	dice_label.text = "Hit dice " + " · ".join(dice) if not dice.is_empty() else ""
	var st := Advancement.status(record, model)
	mode_option.select(1 if st["mode"] == "xp" else 0)
	if not has_pending("xp"):
		xp_spin.set_value_no_signal(int(st["xp"]))
	xp_bar.value = float(st["progress"])
	xp_label.text = "%s / %s XP for level %d" % [Advancement.format_xp(int(st["xp"])), Advancement.format_xp(int(st["next"])),
		int(st["level"]) + 1] if int(st["next"]) > 0 else "Highest level"
	var avail := Advancement.available_text(record, model)
	level_up_label.text = "▲ " + avail if avail != "" else ""
	level_up_label.visible = avail != ""
	level_up_button.theme_type_variation = &"PrimaryButton" if avail != "" else &"FlatButton"
	level_up_button.disabled = read_only or LevelUp.at_max_level(model)
	level_up_button.tooltip_text = "Level %d is the highest level" % model.db.max_level() if LevelUp.at_max_level(model) \
		else "The level-up wizard: class, hit points, features and choices, spells, review"
	var last := LevelUp.last(record)
	undo_button.visible = not last.is_empty() and not read_only
	undo_button.text = "↶ Undo level %d" % int(last.get("level", 0))
	undo_button.tooltip_text = "Takes the last level back: its class level, choices, scores, proficiencies, feats and spells, " \
		+ "and the hit points it gave"
	level_up_label.tooltip_text = "Taken with a level-up (XP %s, milestones up to level %d)" % [
		Advancement.format_xp(int(st["xp"])), int(st["allowed"])]
	_refresh_banner()


func _refresh_banner() -> void:
	var lines := PackedStringArray()
	if read_only:
		lines.append("Saved by a newer version of the app: this sheet is read only.")
	elif creature != null:
		lines.append("On this map as %s: HP, conditions and slots change the creature too; every change is saved at once."
			% creature.name)
	else:
		lines.append("Not on an open map: changes go into the character file and every map picks them up.")
	var fx := model.exhaustion_effects()
	if int(fx["level"]) > 0:
		lines.append("Exhaustion %d: %s." % [int(fx["level"]), SheetCombatTab.exhaustion_text(model)])
	banner.text = "  ".join(lines)
	var warn := read_only or int(fx["level"]) > 0
	banner.add_theme_color_override("font_color", ThemeBuilder.WARN if warn else ThemeBuilder.TEXT_DIM)


func _refresh_strip() -> void:
	var saves := model.save_proficiencies()
	for ab: String in CharacterModel.ABILITIES:
		var t: Dictionary = ability_tiles[ab]
		(t["mod"] as Label).text = SheetUI.signed(model.ability_mod(ab))
		if not has_pending("score_" + ab):
			(t["score"] as SpinBox).set_value_no_signal(model.ability_score(ab))
		var prof := ab in saves
		(t["save"] as Button).text = "%s Save %s" % ["●" if prof else "○", SheetUI.signed(model.save_bonus(ab))]
		(t["save"] as Button).add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER if prof else ThemeBuilder.TEXT_DIM)
	var over := SheetUI.dict(record.get("overrides"))
	_stat("ac", str(model.armor_class()), "entered" if Coerce.to_num(over.get("ac")) != null else SheetUI.ac_source(model))
	var init := model.effective_initiative()
	var tired := init != model.initiative_bonus()
	_stat("initiative", SheetUI.signed(init), "Exhaustion" if tired else "DEX %s" % SheetUI.signed(model.ability_mod("DEX")))
	(stat_tiles["initiative"]["value"] as Label).add_theme_color_override("font_color", ThemeBuilder.WARN if tired else ThemeBuilder.TEXT)
	var speed := model.effective_speed()
	var slowed := speed != model.speed()
	_stat("speed", "%d ft" % speed, "Exhaustion" if slowed else ("entered" if Coerce.to_num(over.get("speed")) != null else ""))
	(stat_tiles["speed"]["value"] as Label).add_theme_color_override("font_color", ThemeBuilder.WARN if slowed else ThemeBuilder.TEXT)
	_stat("proficiency", SheetUI.signed(model.proficiency_bonus()), "level %d" % model.total_level())
	_stat("passive", str(model.passive_perception()), "Perception %s" % SheetUI.signed(model.skill_bonus("perception")))
	var dc := model.spell_save_dc()
	(stat_tiles["spell"]["tile"] as Control).visible = dc > 0
	if dc > 0:
		_stat("spell", str(dc), "attack %s" % SheetUI.signed(model.spell_attack_bonus()))


func _stat(key: String, value: String, sub: String) -> void:
	(stat_tiles[key]["value"] as Label).text = value
	(stat_tiles[key]["sub"] as Label).text = sub


func _refresh_skills() -> void:
	for sid: String in skill_rows:
		var row: Dictionary = skill_rows[sid]
		var rank := model.skill_rank(sid)
		(row["rank"] as Button).text = RANK_GLYPHS[rank]
		var rank_color: Color = [ThemeBuilder.TEXT_FAINT, ThemeBuilder.GOLD, ThemeBuilder.GOLD_HOVER][rank]
		(row["rank"] as Button).add_theme_color_override("font_color", rank_color)
		(row["bonus"] as Label).text = SheetUI.signed(model.skill_bonus(sid))
		(row["bonus"] as Label).add_theme_color_override("font_color", ThemeBuilder.TEXT if rank > 0 else ThemeBuilder.TEXT_DIM)


func _commit_text(key: String, edit: LineEdit) -> void:
	var text := edit.text.strip_edges()
	if text == Coerce.to_str(record.get(key), "").strip_edges():
		return
	if key == "name" and text == "":
		edit.text = Coerce.to_str(record.get("name"), "")
		return
	commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_text(r, key, text))


func _commit_advancement() -> void:
	var how := "xp" if mode_option.selected == 1 else "milestone"
	var xp := int(xp_spin.value)
	commit(func(r: Dictionary) -> Dictionary: return Advancement.with_values(r, how, xp))


func _bind(enc: EncounterState) -> void:
	_unbind()
	if enc == null:
		return
	_bound = enc
	enc.creature_changed.connect(_on_creature_changed)
	enc.creature_removed.connect(_on_creature_removed)


func _unbind() -> void:
	if _bound != null:
		if _bound.creature_changed.is_connected(_on_creature_changed):
			_bound.creature_changed.disconnect(_on_creature_changed)
		if _bound.creature_removed.is_connected(_on_creature_removed):
			_bound.creature_removed.disconnect(_on_creature_removed)
	_bound = null


func _on_creature_changed(c: CreatureState, _what: StringName) -> void:
	if creature != null and c == creature:
		_queue_refresh()


func _on_creature_removed(c: CreatureState) -> void:
	if creature != null and c == creature:
		_queue_refresh()


func _queue_refresh() -> void:
	if not _refresh_queued:
		_refresh_queued = true
		refresh.call_deferred()

