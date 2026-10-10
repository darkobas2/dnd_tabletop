class_name WizardSpells
extends VBoxContainer

## The new character's spells: for each spellcasting class (and casting feat, e.g. a 2024 background's Magic Initiate) of
## the character at its level, a SpellPicker per list — cantrips, known or prepared spells, a Wizard's spellbook — with
## the table's counts. Picks are SpellLists' {section: {key: [ids], list?, ability?}}.

signal changed()

const FEAT_ABILITIES: PackedStringArray = ["INT", "WIS", "CHA"]

var db: RulesDB = null
var model: CharacterModel = null
var sections: Array[Dictionary] = []
var picks: Dictionary = {}
## section id -> list key -> SpellPicker
var pickers: Dictionary = {}
var warnings_label: Label
var _signature := ""
var _body: VBoxContainer


func _init() -> void:
	add_theme_constant_override("separation", 8)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 10)
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_body)
	warnings_label = Label.new()
	warnings_label.add_theme_color_override("font_color", ThemeBuilder.WARN)
	warnings_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	warnings_label.custom_minimum_size = Vector2(600, 0)
	add_child(warnings_label)


## The lists of [param rec] (the new character without spells); rebuilt only when they changed, picks kept where the
## same list still exists.
func setup(rec: Dictionary, p_db: RulesDB) -> void:
	db = p_db
	model = CharacterModel.new(rec, db)
	var secs := SpellLists.sections(model)
	var sig := JSON.stringify(secs)
	if sig == _signature:
		return
	_signature = sig
	sections = secs
	var kept := picks
	picks = {}
	for sec in sections:
		var sid := str(sec["id"])
		var mine: Dictionary = (kept.get(sid, {}) as Dictionary).duplicate(true) if kept.get(sid) is Dictionary else {}
		if bool(sec["feat"]):
			if not mine.has("list"):
				var lists := PackedStringArray(sec["lists"])
				mine["list"] = lists[0] if not lists.is_empty() else ""
			if not mine.has("ability"):
				mine["ability"] = str(sec.get("ability", "WIS"))
		picks[sid] = mine
	_rebuild()


func has_spells() -> bool:
	for sec in sections:
		if not (sec["parts"] as Array).is_empty():
			return true
	return false


## The picks of a list (tests).
func set_picks(section_id: String, key: String, ids: PackedStringArray) -> void:
	if not picks.has(section_id):
		return
	(picks[section_id] as Dictionary)[key] = Array(ids)
	var p: SpellPicker = (pickers.get(section_id, {}) as Dictionary).get(key)
	if p != null:
		p.setup(db, _ids_for(section_id, _part(section_id, key)), p.count, ids)
	_refresh_options(section_id)
	_refresh_warnings()
	changed.emit()


func warnings() -> PackedStringArray:
	return SpellLists.warnings(db, sections, picks) if db != null else PackedStringArray()


## The picks for CharacterCreation.build (lists without picks left out).
func chosen() -> Dictionary:
	var out := {}
	for sid: String in picks:
		var mine: Dictionary = picks[sid]
		var any := false
		for k: String in mine:
			if mine[k] is Array and not (mine[k] as Array).is_empty():
				any = true
		if any:
			out[sid] = mine.duplicate(true)
	return out


func _rebuild() -> void:
	SheetUI.clear(_body)
	pickers.clear()
	for sec in sections:
		if (sec["parts"] as Array).is_empty():
			continue
		var sid := str(sec["id"])
		var top := SheetUI.hbox(_body, 8)
		var head := Label.new()
		head.text = str(sec["label"])
		head.theme_type_variation = &"HeaderLabel"
		top.add_child(head)
		var chip := SheetUI.chip(_dc_text(str((picks[sid] as Dictionary).get("ability", sec["ability"]))), ThemeBuilder.GOLD)
		top.add_child(chip)
		if bool(sec["feat"]):
			_feat_options(top, sid, chip.get_child(0) as Label)
		elif int(sec["max_level"]) > 0:
			top.add_child(SheetUI.dim("spells up to %s level" % SpellMath.ordinal(int(sec["max_level"]))))
		var row := SheetUI.hbox(_body, 10)
		row.size_flags_vertical = Control.SIZE_EXPAND_FILL
		pickers[sid] = {}
		for part: Dictionary in sec["parts"]:
			var panel := PanelContainer.new()
			panel.theme_type_variation = &"InsetPanel"
			panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(panel)
			var box := SheetUI.vbox(panel, 4)
			SheetUI.header(box, _part_title(part))
			var picker := SpellPicker.new()
			picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
			picker.tree.custom_minimum_size = Vector2(220, 150)
			picker.search.custom_minimum_size = Vector2(110, 0)
			picker.chosen_label.custom_minimum_size = Vector2(200, 0)
			picker.chosen_label.max_lines_visible = 2
			picker.at_least = bool(part["at_least"])
			box.add_child(picker)
			var key := str(part["key"])
			var mine: Dictionary = picks[sid]
			picker.setup(db, _ids_for(sid, part), int(part["count"]), PackedStringArray(mine.get(key, [])))
			picker.changed.connect(func(ids: PackedStringArray) -> void:
				(picks[sid] as Dictionary)[key] = Array(ids)
				if key == "spellbook":
					_refresh_options(sid)
				_refresh_warnings()
				changed.emit())
			pickers[sid][key] = picker
	_refresh_warnings()


func _part(section_id: String, key: String) -> Dictionary:
	for sec in sections:
		if str(sec["id"]) == section_id:
			for part: Dictionary in sec["parts"]:
				if str(part["key"]) == key:
					return part
	return {}


func _ids_for(section_id: String, part: Dictionary) -> PackedStringArray:
	return SpellLists.options(db, part, picks.get(section_id, {})) if not part.is_empty() else PackedStringArray()


func _refresh_options(section_id: String) -> void:
	for sec in sections:
		if str(sec["id"]) != section_id:
			continue
		for part: Dictionary in sec["parts"]:
			var p: SpellPicker = (pickers.get(section_id, {}) as Dictionary).get(part["key"])
			if p != null:
				p.set_ids(_ids_for(section_id, part))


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
		_refresh_warnings()
		changed.emit())
	parent.add_child(list_opt)
	parent.add_child(SheetUI.dim("Ability"))
	var ab_opt := OptionButton.new()
	for ab in FEAT_ABILITIES:
		ab_opt.add_item(ab)
		if ab == str(mine.get("ability", "")):
			ab_opt.select(ab_opt.item_count - 1)
	ab_opt.item_selected.connect(func(i: int) -> void:
		mine["ability"] = ab_opt.get_item_text(i)
		dc_label.text = _dc_text(str(mine["ability"]))
		changed.emit())
	parent.add_child(ab_opt)


func _part_title(part: Dictionary) -> String:
	var n := int(part["count"])
	match str(part["key"]):
		"cantrips": return "Cantrips · %d" % n
		"spellbook": return "Spellbook · at least %d" % n
		"prepared":
			if str(part["from"]) == "spellbook":
				return "Prepared · %d, from the spellbook" % n
	return "%s · %d" % [part["title"], n]


func _refresh_warnings() -> void:
	var w := warnings()
	warnings_label.text = ("⚠ " + " · ".join(w)) if not w.is_empty() else ""
