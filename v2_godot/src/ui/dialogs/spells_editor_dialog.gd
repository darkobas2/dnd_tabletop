class_name SpellsEditorDialog
extends ConfirmationDialog

## The character's spells on the DM screen (SpellLists): per spellcasting class, and Magic Initiate, its cantrips, known or
## prepared spells, spellbook and Mystic Arcanum, picked from the right lists with the table's counts as soft limits
## (decision D6). Opened from the sheet, after a Long Rest (prepared spells first) and for a new character. Saved through
## CharacterSync.edit with one log line.

signal saved(text: String)
signal message(text: String, kind: StringName)

const MAX_SIZE := Vector2i(1240, 800)
const FEAT_ABILITIES: PackedStringArray = ["INT", "WIS", "CHA"]

var sync: CharacterSync = null
var character_id: String = ""
var record: Dictionary = {}
var model: CharacterModel = null
var db: RulesDB = null
## SpellLists.sections() of the character.
var sections: Array[Dictionary] = []
## SpellLists picks: section id -> {list key: [spell ids], "list", "ability"}.
var picks: Dictionary = {}
## Section id -> {list key: SpellPicker}.
var pickers: Dictionary = {}
var last_error: String = ""

var header: Label
var tabs: TabContainer
var warnings_label: Label

var _before: Dictionary = {}


func _init() -> void:
	name = "SpellsEditorDialog"
	theme = ThemeBuilder.create_theme()
	title = "📖 Spells"
	ok_button_text = "Save"
	exclusive = true
	dialog_hide_on_ok = false
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	header = SheetUI.dim("", 900)
	box.add_child(header)
	tabs = TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.custom_minimum_size = Vector2(760, 300)
	box.add_child(tabs)
	warnings_label = Label.new()
	warnings_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	warnings_label.custom_minimum_size = Vector2(760, 0)
	warnings_label.max_lines_visible = 4
	warnings_label.add_theme_color_override("font_color", ThemeBuilder.WARN)
	box.add_child(warnings_label)
	confirmed.connect(func() -> void: save())
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


func _ready() -> void:
	var view := get_tree().root.get_visible_rect().size
	min_size = Vector2i(mini(MAX_SIZE.x, int(view.x) - 40), mini(MAX_SIZE.y, int(view.y) - 72))


## The character [param id] through [param p_sync]; [param focus] "prepared" shows first the class whose prepared list
## changes after a Long Rest. False when it cannot be read or casts no spells ([member last_error]).
func open_for(id: String, p_sync: CharacterSync, focus: String = "") -> bool:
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
	sections = SpellLists.sections(model)
	if sections.is_empty():
		last_error = "%s casts no spells" % char_name()
		return false
	picks = SpellLists.current(record, sections)
	_before = picks.duplicate(true)
	title = ("📖 Change prepared spells — %s" if focus == "prepared" else "📖 Spells — %s") % char_name()
	header.text = "%s · %s. The counts are the table's at this level; more or fewer is allowed (a warning). Always-prepared " \
		% [char_name(), CharacterRecord.classes_label(model)] + "subclass spells are not listed: they do not count against these."
	for sec in sections:
		_build_section(sec)
	if focus == "prepared":
		for i in sections.size():
			var parts: Array = sections[i]["parts"]
			if parts.any(func(p: Dictionary) -> bool: return p["key"] == "prepared" and not bool(sections[i]["feat"])):
				tabs.current_tab = i
				break
	_refresh_warnings()
	return true


func char_name() -> String:
	var n := Coerce.to_str(record.get("name"), "").strip_edges()
	return n if n != "" else character_id


## Writes the lists (one log line at the table: what changed).
func save() -> Error:
	var text := SpellLists.changes_text(db, record, SpellLists.apply(record, picks))
	if text == "":
		hide()
		return OK
	var line := "%s's spells: %s" % [char_name(), text]
	var p := picks.duplicate(true)
	var err := sync.edit(character_id, func(r: Dictionary) -> Dictionary: return SpellLists.apply(r, p), line, "edit")
	if err != OK:
		last_error = sync.last_error
		message.emit("%s's spells not saved: %s" % [char_name(), last_error], &"error")
		return err
	saved.emit(line)
	hide()
	return OK


## Ticks exactly [param ids] in [param key] of section [param section_id] (tests, presets).
func set_picks(section_id: String, key: String, ids: PackedStringArray) -> void:
	var p: SpellPicker = (pickers.get(section_id, {}) as Dictionary).get(key)
	if p != null:
		p.set_chosen(ids)


func _build_section(sec: Dictionary) -> void:
	var sid := str(sec["id"])
	var page := VBoxContainer.new()
	page.name = str(sec["label"])
	page.add_theme_constant_override("separation", 6)
	tabs.add_child(page)
	var top := SheetUI.hbox(page, 8)
	var chip := SheetUI.chip(_dc_text(str(sec["ability"])), ThemeBuilder.GOLD)
	top.add_child(chip)
	if bool(sec["feat"]):
		_feat_options(top, sid, chip.get_child(0) as Label)
	elif int(sec["max_level"]) > 0:
		top.add_child(SheetUI.dim("spells up to %s level" % SpellMath.ordinal(int(sec["max_level"]))))
	var row := SheetUI.hbox(page, 10)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pickers[sid] = {}
	for part: Dictionary in sec["parts"]:
		var panel := PanelContainer.new()
		panel.theme_type_variation = &"InsetPanel"
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.size_flags_stretch_ratio = 0.85 if part["key"] in ["cantrips", "arcanum"] else 1.0
		row.add_child(panel)
		var box := SheetUI.vbox(panel, 4)
		SheetUI.header(box, _part_title(part))
		var picker := SpellPicker.new()
		picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
		picker.tree.custom_minimum_size = Vector2(220, 140)
		picker.search.custom_minimum_size = Vector2(120, 0)
		picker.chosen_label.custom_minimum_size = Vector2(200, 0)
		picker.chosen_label.max_lines_visible = 3
		picker.at_least = bool(part["at_least"])
		box.add_child(picker)
		var key := str(part["key"])
		picker.setup(db, _ids_for(sid, part), int(part["count"]), PackedStringArray((picks[sid] as Dictionary).get(key, [])))
		picker.changed.connect(func(ids: PackedStringArray) -> void:
			(picks[sid] as Dictionary)[key] = Array(ids)
			if key == "spellbook":
				_refresh_options(sid)
			_refresh_warnings())
		pickers[sid][key] = picker


## The spells a list may show: its options plus what the character has now (a Magical Secrets pick stays visible).
func _ids_for(section_id: String, part: Dictionary) -> PackedStringArray:
	var mine: Dictionary = picks[section_id]
	var ids := SpellLists.options(db, part, mine)
	for s: Variant in (mine.get(part["key"]) if typeof(mine.get(part["key"])) == TYPE_ARRAY else []):
		if not str(s) in ids and not db.spell(str(s)).is_empty():
			ids.append(str(s))
	return ids


func _refresh_options(section_id: String) -> void:
	for sec in sections:
		if str(sec["id"]) != section_id:
			continue
		for part: Dictionary in sec["parts"]:
			var p: SpellPicker = (pickers[section_id] as Dictionary).get(part["key"])
			if p != null:
				p.set_ids(_ids_for(section_id, part))


## "INT · DC 14 · attack +6" for spells cast with [param ability].
func _dc_text(ability: String) -> String:
	var b := model.proficiency_bonus() + model.ability_mod(ability)
	return "%s · DC %d · attack %s" % [ability, 8 + b, SheetUI.signed(b)]


## Magic Initiate: the spell list and the ability chosen with the feat.
func _feat_options(parent: Control, section_id: String, dc_label: Label) -> void:
	var mine: Dictionary = picks[section_id]
	parent.add_child(SheetUI.dim("Spell list"))
	var list_opt := OptionButton.new()
	for l: String in CharacterModel.FEAT_SPELLS[section_id]["lists"]:
		list_opt.add_item(CharacterRecord.class_label(l, db))
		list_opt.set_item_metadata(list_opt.item_count - 1, l)
		if l == str(mine.get("list", "")):
			list_opt.select(list_opt.item_count - 1)
	list_opt.item_selected.connect(func(i: int) -> void:
		mine["list"] = str(list_opt.get_item_metadata(i))
		_refresh_options(section_id)
		_refresh_warnings())
	parent.add_child(list_opt)
	parent.add_child(SheetUI.dim("Ability"))
	var ab_opt := OptionButton.new()
	for ab in FEAT_ABILITIES:
		ab_opt.add_item(ab)
		if ab == str(mine.get("ability", "")):
			ab_opt.select(ab_opt.item_count - 1)
	ab_opt.item_selected.connect(func(i: int) -> void:
		mine["ability"] = ab_opt.get_item_text(i)
		dc_label.text = _dc_text(str(mine["ability"])))
	parent.add_child(ab_opt)


func _part_title(part: Dictionary) -> String:
	var n := int(part["count"])
	match str(part["key"]):
		"cantrips": return "Cantrips · %d" % n
		"spellbook": return "Spellbook · at least %d" % n
		"arcanum": return "Mystic Arcanum · one each of %s" % ", ".join(PackedStringArray((part["exact"] as Array).map(
			func(l: Variant) -> String: return SpellMath.ordinal(int(l)))))
		"prepared":
			if str(part["from"]) == "spellbook":
				return "Prepared · %d, from the spellbook" % n
	return "%s · %d" % [part["title"], n]


func _refresh_warnings() -> void:
	var w := SpellLists.warnings(db, sections, picks, _before)
	warnings_label.text = ("⚠ " + " · ".join(w)) if not w.is_empty() else ""
	warnings_label.tooltip_text = "\n".join(w)
