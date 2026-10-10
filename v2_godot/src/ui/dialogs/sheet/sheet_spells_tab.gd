class_name SheetSpellsTab
extends ScrollContainer

## The sheet's spellcasting: per class the ability, save DC, attack bonus and spell counts; spell slots per level as
## clickable pips with Warlock pact slots and Mystic Arcanum apart; the character's spells with their text on hover.

const LIST_LABELS := {"cantrips": "Cantrips", "prepared": "Prepared", "known": "Known", "spellbook": "Spellbook",
	"extra": "Also", "arcanum": "Mystic Arcanum"}
const PACT_COLOR := Color("#c084fc")

var sheet: CharacterSheetDialog
var cast_button: Button
var edit_button: Button
var concentration_row: HBoxContainer
var concentration_label: Label
var classes_box: VBoxContainer
var slots_box: VBoxContainer
var spells_text: RichTextLabel
var none_label: Label

var _sig := ""


func _init(p_sheet: CharacterSheetDialog) -> void:
	sheet = p_sheet
	name = "Spells"
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(box)
	var top := SheetUI.hbox(box, 10)
	cast_button = Button.new()
	cast_button.text = "✨ Cast a spell…"
	cast_button.theme_type_variation = &"PrimaryButton"
	cast_button.focus_mode = Control.FOCUS_NONE
	cast_button.tooltip_text = "Pick a spell and the slot: the slot is spent, Concentration starts, an area is placed on the map"
	cast_button.pressed.connect(func() -> void: sheet.open_cast())
	top.add_child(cast_button)
	edit_button = Button.new()
	edit_button.text = "📖 Spells…"
	edit_button.focus_mode = Control.FOCUS_NONE
	edit_button.tooltip_text = "Cantrips, known or prepared spells, the spellbook: pick them from the class lists"
	edit_button.pressed.connect(func() -> void: sheet.open_spells_editor())
	top.add_child(edit_button)
	concentration_row = SheetUI.hbox(top, 6)
	concentration_label = Label.new()
	concentration_label.add_theme_color_override("font_color", Color("#7dd3fc"))
	concentration_row.add_child(concentration_label)
	var end := Button.new()
	end.text = "End"
	end.theme_type_variation = &"FlatButton"
	end.focus_mode = Control.FOCUS_NONE
	end.tooltip_text = "End the Concentration (its areas leave the map)"
	end.pressed.connect(func() -> void: sheet.end_concentration())
	concentration_row.add_child(end)
	none_label = SheetUI.dim("No spellcasting at this level.")
	box.add_child(none_label)
	var cols := SheetUI.hbox(box, 16)
	var left := SheetUI.vbox(cols, 6)
	left.custom_minimum_size = Vector2(300, 0)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	classes_box = SheetUI.vbox(left, 6)
	var right := SheetUI.vbox(cols, 4)
	right.custom_minimum_size = Vector2(280, 0)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := SheetUI.header(right, "Spell slots")
	head.tooltip_text = "Filled = left. Click a filled pip to spend it, an empty one to give it back. A Long Rest restores them."
	slots_box = SheetUI.vbox(right, 4)
	spells_text = RichTextLabel.new()
	spells_text.fit_content = true
	spells_text.scroll_active = false
	spells_text.selection_enabled = true
	spells_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spells_text.custom_minimum_size = Vector2(300, 0)
	box.add_child(spells_text)


func refresh() -> void:
	var m := sheet.model
	var casting := m.spellcasting()
	var pact := m.pact_slots()
	var slots := m.spell_slots()
	var arcana := CharacterEdits.arcanum_levels(m)
	var has_any := not casting.is_empty() or int(pact["count"]) > 0
	none_label.visible = not has_any
	cast_button.disabled = not has_any or sheet.read_only
	edit_button.disabled = sheet.read_only or SpellLists.sections(m).is_empty()
	_refresh_concentration()
	var sig := JSON.stringify([casting.map(func(c: Dictionary) -> String: return str(c["class"])), Array(slots), pact, arcana,
		m.class_levels()])
	if sig != _sig:
		_sig = sig
		_rebuild_slots(slots, pact, arcana)
	_refresh_slots(m)
	_refresh_classes(m, casting)
	_refresh_spells(m)


## "🔮 Concentrating on Bless (to round 11)" while the character concentrates; at the table the token's condition decides.
func _refresh_concentration() -> void:
	var conc := SpellTracker.concentration_of(sheet.record)
	var c := sheet.creature
	var on := c.has_condition(SpellTracker.CONDITION) if c != null else not conc.is_empty()
	concentration_row.visible = on
	if not on:
		return
	var spell := str(conc.get("name", "")) if not conc.is_empty() else ""
	if c != null and sheet.tracker != null and sheet.tracker.encounter != null:
		spell = sheet.tracker.concentration_spell(c.id)
	var until := ""
	if Coerce.to_num(conc.get("ends_round")) != null:
		until = " (to round %d)" % Coerce.to_int(conc["ends_round"], 0)
	elif Coerce.to_num(conc.get("rounds_left")) != null:
		until = " (%d rounds left)" % Coerce.to_int(conc["rounds_left"], 0)
	concentration_label.text = "🔮 Concentrating%s%s" % [" on " + spell if spell != "" else "", until]


func _rebuild_slots(slots: PackedInt32Array, pact: Dictionary, arcana: Array[int]) -> void:
	SheetUI.clear(slots_box)
	var any := false
	for i in 9:
		if slots[i] <= 0:
			continue
		any = true
		var lvl := i + 1
		var total := slots[i]
		var pips := _slot_row(SheetUI.ordinal(lvl), total, ThemeBuilder.GOLD, "slot_%d" % lvl, "Long Rest")
		pips.value_changed.connect(func(n: int) -> void:
			sheet.commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(r, lvl, total - n, CharacterModel.new(r)),
				"%s: %s-level spell slots %d/%d left" % [sheet.char_name(), SheetUI.ordinal(lvl), n, total]))
	if int(pact["count"]) > 0:
		any = true
		var count := int(pact["count"])
		var pips := _slot_row("Pact (%s)" % SheetUI.ordinal(int(pact["level"])), count, PACT_COLOR, "pact", "Short Rest")
		pips.tooltip_text = "Pact Magic slots, all of level %d; they come back on a Short or Long Rest" % int(pact["level"])
		pips.value_changed.connect(func(n: int) -> void:
			sheet.commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_pact_used(r, count - n, CharacterModel.new(r)),
				"%s: pact slots %d/%d left" % [sheet.char_name(), n, count]))
	for lvl in arcana:
		any = true
		var pips := _slot_row("Arcanum %s" % SheetUI.ordinal(lvl), 1, PACT_COLOR, "arcanum_%d" % lvl, "Long Rest")
		pips.tooltip_text = "Mystic Arcanum: one %s-level spell without a slot, once per Long Rest" % SheetUI.ordinal(lvl)
		pips.value_changed.connect(func(n: int) -> void:
			sheet.commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_arcanum_used(r, lvl, n == 0),
				"%s: Mystic Arcanum (%s) %s" % [sheet.char_name(), SheetUI.ordinal(lvl), "used" if n == 0 else "back"]))
	if not any:
		slots_box.add_child(SheetUI.dim("None"))


## A labelled pip row in the slots list; the row is found again by its [param key].
func _slot_row(label: String, total: int, color: Color, key: String, recharge: String) -> PipRow:
	var row := SheetUI.hbox(slots_box, 8)
	row.set_meta("key", key)
	var l := Label.new()
	l.text = label
	l.custom_minimum_size = Vector2(92, 0)
	row.add_child(l)
	var pips := PipRow.new(total, total, color)
	pips.name = "Pips"
	row.add_child(pips)
	var count := SheetUI.dim("")
	count.name = "Count"
	count.custom_minimum_size = Vector2(40, 0)
	row.add_child(count)
	row.add_child(SheetUI.chip(recharge, ThemeBuilder.INFO if recharge == "Short Rest" else ThemeBuilder.GOLD))
	return pips


func _refresh_slots(m: CharacterModel) -> void:
	var st := SheetUI.dict(sheet.record.get("state"))
	var used := CharacterEdits.nine(st.get("slots_used"))
	var slots := m.spell_slots()
	var pact := m.pact_slots()
	var arcanum_used: Array = st.get("arcanum_used") if typeof(st.get("arcanum_used")) == TYPE_ARRAY else []
	for row in slots_box.get_children():
		if row.is_queued_for_deletion() or not row.has_meta("key"):
			continue
		var key := str(row.get_meta("key"))
		var total := 0
		var left := 0
		if key.begins_with("slot_"):
			var i := key.trim_prefix("slot_").to_int() - 1
			total = slots[i]
			left = maxi(0, total - int(used[i]))
		elif key == "pact":
			total = int(pact["count"])
			left = maxi(0, total - Coerce.to_int(st.get("pact_used"), 0))
		else:
			total = 1
			left = 0 if arcanum_used.any(func(v: Variant) -> bool: return Coerce.to_int(v, 0) == key.trim_prefix("arcanum_").to_int()) else 1
		(row.get_node("Pips") as PipRow).set_counts(total, left)
		(row.get_node("Count") as Label).text = "%d/%d" % [left, total]


func _refresh_classes(m: CharacterModel, casting: Array[Dictionary]) -> void:
	SheetUI.clear(classes_box)
	for sc in casting:
		var cid := str(sc["class"])
		var head := SheetUI.header(classes_box, "%s · %s" % [CharacterRecord.class_label(cid, m.db), CharacterSheetDialog.ABILITY_NAMES.get(sc["ability"], sc["ability"])])
		if not bool(sc["active"]):
			head.text += " (from a higher level)"
		var chips := HFlowContainer.new()
		chips.add_theme_constant_override("h_separation", 6)
		chips.add_theme_constant_override("v_separation", 4)
		classes_box.add_child(chips)
		chips.add_child(SheetUI.chip("Save DC %d" % int(sc["save_dc"]), ThemeBuilder.GOLD, "8 + proficiency bonus + %s modifier" % sc["ability"]))
		chips.add_child(SheetUI.chip("Spell attack %s" % SheetUI.signed(int(sc["attack"])), ThemeBuilder.GOLD))
		if int(sc["cantrips"]) > 0:
			chips.add_child(SheetUI.chip("Cantrips %d" % int(sc["cantrips"]), ThemeBuilder.INFO))
		if int(sc["prepared"]) > 0:
			var kind := "Known" if str(sc["prepared_kind"]) == "known" else "Prepared"
			chips.add_child(SheetUI.chip("%s %d" % [kind, int(sc["prepared"])], ThemeBuilder.INFO,
				"Spells up to level %d" % int(sc["max_spell_level"])))
		if int(sc["spellbook"]) > 0:
			chips.add_child(SheetUI.chip("Spellbook %d+" % int(sc["spellbook"]), ThemeBuilder.INFO,
				"At least this many spells in the spellbook from level-ups (6 at level 1, 2 per level)"))
		if Array(sc["lists"]).size() > 1:
			chips.add_child(SheetUI.chip("Lists: " + ", ".join(PackedStringArray(Array(sc["lists"]).map(
				func(l: Variant) -> String: return CharacterRecord.class_label(str(l), m.db)))), ThemeBuilder.OK))


func _refresh_spells(m: CharacterModel) -> void:
	spells_text.clear()
	var spells := SheetUI.dict(sheet.record.get("spells"))
	var classes := PackedStringArray(spells.keys())
	for sc in m.spellcasting():
		if not str(sc["class"]) in classes:
			classes.append(str(sc["class"]))
	var any := false
	for cid in classes:
		var lists := SheetUI.dict(spells.get(cid))
		var always := m.always_prepared(cid)
		if lists.is_empty() and always.is_empty():
			continue
		any = true
		spells_text.push_bold()
		spells_text.push_color(ThemeBuilder.GOLD_HOVER)
		spells_text.add_text(CharacterRecord.class_label(cid, m.db) + " spells")
		spells_text.pop()
		spells_text.pop()
		spells_text.newline()
		var keys := Array(LIST_LABELS.keys())
		for k: Variant in lists:
			if not k in keys:
				keys.append(k)
		for k: String in keys:
			if typeof(lists.get(k)) == TYPE_ARRAY and not (lists[k] as Array).is_empty():
				_spell_line(str(LIST_LABELS.get(k, k.capitalize())), lists[k], m)
		if not always.is_empty():
			_spell_line("Always prepared", always, m)
		spells_text.newline()
	if not any and not m.spellcasting().is_empty():
		spells_text.push_color(ThemeBuilder.TEXT_DIM)
		spells_text.add_text("No spells recorded for this character.")
		spells_text.pop()


func _spell_line(label: String, ids: Variant, m: CharacterModel) -> void:
	spells_text.push_color(ThemeBuilder.TEXT_DIM)
	spells_text.add_text(label + ": ")
	spells_text.pop()
	var first := true
	for sid: Variant in ids:
		if not first:
			spells_text.add_text(", ")
		first = false
		var sp := m.db.spell(str(sid))
		spells_text.push_hint(spell_hint(sp, str(sid)))
		spells_text.add_text(str(sp.get("name", CharacterRecord.display_name(str(sid)))))
		spells_text.pop()
	spells_text.newline()


static func spell_hint(sp: Dictionary, sid: String) -> String:
	if sp.is_empty():
		return "%s (not in this ruleset)" % sid
	var lvl := int(sp.get("level", 0))
	var what := "%s cantrip" % str(sp.get("school", "")).capitalize() if lvl == 0 else \
		"%s-level %s" % [SheetUI.ordinal(lvl), str(sp.get("school", ""))]
	var text := str(sp.get("text", ""))
	if text.length() > 420:
		text = text.left(420) + "…"
	return "%s — %s, %s, %s%s\n%s" % [sp.get("name", sid), what, str(sp.get("cast", "")).replace("_", " "), sp.get("range", ""),
		", concentration" if bool(sp.get("concentration", false)) else "", text]
