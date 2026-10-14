class_name CastSpellDialog
extends ConfirmationDialog

## Casting a spell: the character's ready spells (or every spell of its lists: a warning, never a block — D6), or any SRD
## spell for a monster (the DM gives its save DC and attack); the slot it spends (upcasting, pact slots, Mystic Arcanum, a
## ritual), what it does at that level and the Concentration it ends. Cast goes through SpellTracker; an area spell is
## placed on the map next; a spell aimed at creatures (SpellMath.targets_of) has them picked here, and its saves or spell
## attacks are rolled and applied on Cast (SpellTargets).

signal cast_done(result: Dictionary)
signal message(text: String, kind: StringName)

const MAX_SIZE := Vector2i(1100, 720)

var tracker: SpellTracker = null
var sync: CharacterSync = null
var character_id: String = ""
## The caster on the open table ("" away from it).
var creature_id: String = ""
var record: Dictionary = {}
var model: CharacterModel = null
var db: RulesDB = null
var caster_name: String = ""
## The spell picked and how it is cast ({kind, level} from SpellMath.cast_options, or kind "free").
var selected: String = ""
var option: Dictionary = {}
var last_error: String = ""

var header: Label
var search: LineEdit
var level_filter: OptionButton
var ready_only: CheckBox
var tree: Tree
var details: RichTextLabel
var options_box: HFlowContainer
var free_row: HBoxContainer
var free_level: SpinBox
var free_dc: SpinBox
var free_attack: SpinBox
var effect_label: Label
var warn_label: Label
var targets_caption: Label
var targets_scroll: ScrollContainer
var targets_box: VBoxContainer
## The creatures picked for a targeted spell (ids); more than it allows, or out of range, only warns.
var targets: PackedStringArray = []

var _group := ButtonGroup.new()
var _rows: Array[Dictionary] = []


func _init() -> void:
	name = "CastSpellDialog"
	theme = ThemeBuilder.create_theme()
	title = "✨ Cast a spell"
	ok_button_text = "✨ Cast"
	exclusive = true
	dialog_hide_on_ok = false
	_build()
	confirmed.connect(func() -> void: cast())
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


func _ready() -> void:
	var view := get_tree().root.get_visible_rect().size
	min_size = Vector2i(mini(MAX_SIZE.x, int(view.x) - 40), mini(MAX_SIZE.y, int(view.y) - 72))


## A character casts (its creature on the open table, if any, is the caster). False when it cannot be read.
func open_for_character(id: String, p_sync: CharacterSync, p_tracker: SpellTracker) -> bool:
	character_id = id
	sync = p_sync if p_sync != null else CharacterSync.new()
	tracker = p_tracker if p_tracker != null else SpellTracker.new()
	record = sync.live_record(id)
	if record.is_empty():
		last_error = sync.last_error
		return false
	db = RulesDB.load_ruleset(Coerce.to_str(record.get("ruleset"), RulesDB.DEFAULT_RULESET))
	model = CharacterModel.new(record, db)
	var c := sync.creature_for(id)
	creature_id = c.id if c != null else ""
	caster_name = c.name if c != null else Coerce.to_str(record.get("name"), id)
	var dcs := PackedStringArray()
	for sc in model.spellcasting():
		dcs.append("%s DC %d, %s" % [CharacterRecord.class_label(str(sc["class"]), db), int(sc["save_dc"]), SheetUI.signed(int(sc["attack"]))])
	header.text = "%s — %s%s" % [caster_name, CharacterRecord.classes_label(model), (" · " + " · ".join(dcs)) if not dcs.is_empty() else ""]
	ready_only.visible = true
	free_row.visible = false
	_fill()
	return true


## Any creature on the table casts any spell of [param ruleset] (a monster: the DM's DC and attack, nothing is spent).
func open_for_creature(c: CreatureState, p_tracker: SpellTracker, ruleset: String) -> bool:
	if c == null:
		return false
	tracker = p_tracker
	creature_id = c.id
	caster_name = c.name
	db = RulesDB.load_ruleset(ruleset)
	header.text = "%s — any spell of the %s rules; you give the save DC and attack" % [c.name, CharactersTab.ruleset_label(ruleset)]
	ready_only.visible = false
	free_row.visible = true
	_fill()
	return true


func is_free() -> bool:
	return character_id == ""


## Shows and picks [param spell_id] (tests, a double-click).
func select_spell(spell_id: String) -> void:
	selected = spell_id
	var root := tree.get_root()
	if root != null:
		for it in root.get_children():
			if str(it.get_metadata(0)) == spell_id and not it.is_selected(0):
				it.select(0)
	_refresh_details()


## Picks the way to cast with [param kind] at [param level] (the first matching radio button).
func select_option(kind: String, level: int) -> void:
	for b in options_box.get_children():
		var o: Dictionary = b.get_meta("option", {})
		if str(o.get("kind", "")) == kind and int(o.get("level", -1)) == level:
			(b as Button).button_pressed = true
			option = o
	_refresh_effect()


func cast() -> Dictionary:
	if selected == "":
		message.emit("Pick a spell first.", &"warning")
		return {}
	var spec := {"spell": selected, "option": option.duplicate()}
	if is_free():
		spec["creature_id"] = creature_id
		spec["ruleset"] = db.id
		spec["dc"] = int(free_dc.value)
		spec["attack"] = int(free_attack.value)
		spec["option"] = {"kind": "free", "level": int(free_level.value)}
		spec["char_level"] = maxi(1, int(free_level.value) * 2 - 1)
	else:
		spec["character_id"] = character_id
		var row := _row_of(selected)
		if row.has("class"):
			spec["class"] = row["class"]
	var r := tracker.cast(spec)
	if not bool(r.get("ok", false)):
		last_error = str(r.get("error", ""))
		message.emit("Not cast: %s" % last_error, &"error")
		return r
	_roll_targets(r)
	cast_done.emit(r)
	hide()
	return r


## The picked targets' saves or spell attacks, rolled and applied (r.targets: SpellTargets.roll's result).
func _roll_targets(r: Dictionary) -> void:
	var enc: EncounterState = tracker.encounter if tracker != null else null
	var caster: CreatureState = enc.get_creature(creature_id) if enc != null and creature_id != "" else null
	var sp := db.spell(selected)
	var info: Dictionary = r.get("info", {})
	var lvl := int(info.get("level", sp.get("level", 0)))
	if caster == null or targets.is_empty() or SpellMath.targets_of(sp, lvl).is_empty():
		return
	var picked := SpellTargets.pick(enc, caster, sp, lvl, Array(targets), true)
	var exh := model.exhaustion_effects() if model != null else {}
	var res := SpellTargets.roll(enc, caster, sp, lvl, Array(picked["ids"]), {"dc": int(info.get("dc", 13)),
		"attack": int(info.get("attack", 5)), "penalty": int(exh.get("d20_penalty", 0)), "exhaustion": exh, "ruleset": db.id})
	if (res["hits"] as Array).is_empty():
		return
	SpellTargets.apply(enc, res["hits"])
	enc.log_event("spell", "%s: %s" % [caster_name, res["text"]], {"id": caster.id, "spell": selected, "targets": Array(picked["ids"])})
	r["targets"] = res
	message.emit(str(res["text"]), &"info")


func _build() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	header = Label.new()
	header.add_theme_font_size_override("font_size", 15)
	header.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	header.clip_text = true
	box.add_child(header)
	var filters := SheetUI.hbox(box, 8)
	search = LineEdit.new()
	search.placeholder_text = "Search spells"
	search.clear_button_enabled = true
	search.custom_minimum_size = Vector2(220, 0)
	search.text_changed.connect(func(_t: String) -> void: _fill())
	filters.add_child(search)
	level_filter = OptionButton.new()
	level_filter.add_item("All levels")
	level_filter.add_item("Cantrips")
	for i in range(1, 10):
		level_filter.add_item(SpellMath.ordinal(i) + " level")
	level_filter.item_selected.connect(func(_i: int) -> void: _fill())
	filters.add_child(level_filter)
	ready_only = CheckBox.new()
	ready_only.text = "Ready spells only"
	ready_only.tooltip_text = "Cantrips, prepared or known spells and the subclass's spells; off: every spell of the character's lists"
	ready_only.button_pressed = true
	ready_only.focus_mode = Control.FOCUS_NONE
	ready_only.toggled.connect(func(_on: bool) -> void: _fill())
	filters.add_child(ready_only)
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(split)
	tree = Tree.new()
	tree.columns = 3
	tree.hide_root = true
	tree.select_mode = Tree.SELECT_ROW
	tree.set_column_expand(0, true)
	tree.set_column_expand(1, false)
	tree.set_column_custom_minimum_width(1, 64)
	tree.set_column_expand(2, false)
	tree.set_column_custom_minimum_width(2, 150)
	tree.custom_minimum_size = Vector2(380, 300)
	tree.item_selected.connect(func() -> void:
		var it := tree.get_selected()
		if it != null:
			selected = str(it.get_metadata(0))
			_refresh_details())
	tree.item_activated.connect(func() -> void: cast())
	split.add_child(tree)
	var right := SheetUI.vbox(split, 6)
	right.custom_minimum_size = Vector2(420, 0)
	details = RichTextLabel.new()
	details.size_flags_vertical = Control.SIZE_EXPAND_FILL
	details.selection_enabled = true
	right.add_child(details)
	var with := SheetUI.caption("Cast with")
	with.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	right.add_child(with)
	options_box = HFlowContainer.new()
	options_box.add_theme_constant_override("h_separation", 10)
	right.add_child(options_box)
	free_row = SheetUI.hbox(right, 6)
	free_row.add_child(SheetUI.dim("At level"))
	free_level = SheetUI.spin(0, 9, 64, "The level the spell is cast at")
	free_level.value_changed.connect(func(_v: float) -> void: _refresh_effect())
	free_row.add_child(free_level)
	free_row.add_child(SheetUI.dim("Save DC"))
	free_dc = SheetUI.spin(1, 30, 64, "The caster's spell save DC")
	free_dc.value = 13
	free_dc.value_changed.connect(func(_v: float) -> void: _refresh_effect())
	free_row.add_child(free_dc)
	free_row.add_child(SheetUI.dim("Attack"))
	free_attack = SheetUI.spin(-5, 20, 64, "The caster's spell attack bonus")
	free_attack.value = 5
	free_row.add_child(free_attack)
	effect_label = Label.new()
	effect_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	effect_label.custom_minimum_size = Vector2(400, 0)
	effect_label.add_theme_color_override("font_color", ThemeBuilder.OK)
	right.add_child(effect_label)
	targets_caption = SheetUI.caption("Targets")
	targets_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	right.add_child(targets_caption)
	targets_scroll = ScrollContainer.new()
	targets_scroll.custom_minimum_size = Vector2(400, 96)
	targets_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(targets_scroll)
	targets_box = VBoxContainer.new()
	targets_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	targets_scroll.add_child(targets_box)
	warn_label = Label.new()
	warn_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	warn_label.custom_minimum_size = Vector2(400, 0)
	warn_label.add_theme_color_override("font_color", ThemeBuilder.WARN)
	right.add_child(warn_label)


func _fill() -> void:
	_rows = _spell_rows()
	tree.clear()
	var root := tree.create_item()
	var needle := search.text.strip_edges().to_lower()
	var lvl_pick := level_filter.selected - 1
	var keep := ""
	for r in _rows:
		var sp := db.spell(str(r["id"]))
		if sp.is_empty():
			continue
		var lvl := int(sp.get("level", 0))
		if needle != "" and not str(sp.get("name", "")).to_lower().contains(needle):
			continue
		if lvl_pick >= 0 and lvl != lvl_pick:
			continue
		var it := tree.create_item(root)
		it.set_text(0, str(sp.get("name", r["id"])))
		it.set_metadata(0, str(r["id"]))
		it.set_text(1, "cantrip" if lvl == 0 else SpellMath.ordinal(lvl))
		var tags := PackedStringArray()
		if not SpellMath.area_of(sp).is_empty():
			tags.append("area")
		if Coerce.to_bool(sp.get("concentration"), false):
			tags.append("C")
		if Coerce.to_bool(sp.get("ritual"), false):
			tags.append("R")
		var kind := str(r.get("kind", ""))
		if kind in ["spellbook", "list"]:
			tags.append("not ready")
		elif kind == "always":
			tags.append("always")
		elif kind == "ritual":
			tags.append("ritual only")
		it.set_text(2, " · ".join(tags))
		it.set_custom_color(0, ThemeBuilder.TEXT_DIM if kind in ["spellbook", "list"] else ThemeBuilder.TEXT)
		it.set_custom_color(1, ThemeBuilder.TEXT_DIM)
		it.set_custom_color(2, ThemeBuilder.TEXT_FAINT)
		it.set_tooltip_text(0, SheetSpellsTab.spell_hint(sp, str(r["id"])))
		if str(r["id"]) == selected:
			keep = selected
	if keep != "":
		select_spell(keep)
	elif root.get_child_count() > 0:
		root.get_child(0).select(0)
	else:
		selected = ""
		_refresh_details()


func _spell_rows() -> Array[Dictionary]:
	if is_free():
		var out: Array[Dictionary] = []
		for sid in db.spell_ids():
			out.append({"id": sid, "kind": "list"})
		out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var la := int(db.spell(a["id"]).get("level", 0))
			var lb := int(db.spell(b["id"]).get("level", 0))
			return la < lb or (la == lb and str(db.spell(a["id"]).get("name", "")) < str(db.spell(b["id"]).get("name", ""))))
		for r in out:
			r["kind"] = "free"
		return out
	var rows := SpellMath.ready_spells(model)
	if not ready_only.button_pressed:
		var seen := {}
		for r in rows:
			seen[r["id"]] = true
		for r in SpellMath.list_spells(model):
			if not seen.has(r["id"]):
				rows.append(r)
	elif rows.filter(func(r: Dictionary) -> bool: return str(r["kind"]) != "spellbook").is_empty():
		# Nothing recorded yet: the lists, so the DM can still cast.
		return SpellMath.list_spells(model)
	return rows


func _row_of(spell_id: String) -> Dictionary:
	for r in _rows:
		if r["id"] == spell_id:
			return r
	return {}


func _refresh_details() -> void:
	details.clear()
	SheetUI.clear(options_box)
	option = {}
	if selected == "":
		effect_label.text = ""
		warn_label.text = "No spell matches." if tree.get_root() == null or tree.get_root().get_child_count() == 0 else ""
		get_ok_button().disabled = true
		return
	get_ok_button().disabled = false
	var sp := db.spell(selected)
	details.push_font_size(18)
	details.push_bold()
	details.add_text(str(sp.get("name", selected)))
	details.pop()
	details.pop()
	details.newline()
	details.push_color(ThemeBuilder.TEXT_DIM)
	var comps := ", ".join(PackedStringArray(sp.get("components", [])))
	if str(sp.get("material", "")) != "":
		comps += " (%s)" % sp["material"]
	var dur: Dictionary = sp.get("duration", {}) if typeof(sp.get("duration")) == TYPE_DICTIONARY else {}
	details.add_text("%s · %s · %s · %s · %s" % [SpellMath.level_text(sp), str(sp.get("cast", "")).replace("_", " ").capitalize(),
		sp.get("range", ""), dur.get("text", ""), comps])
	details.pop()
	details.newline()
	var bits := PackedStringArray()
	var save: Dictionary = sp.get("save", {}) if typeof(sp.get("save")) == TYPE_DICTIONARY else {}
	if not save.is_empty():
		bits.append("%s save%s" % [save.get("ability", ""), ", half on a success" if str(save.get("success", "")) == "half" else ""])
	if str(sp.get("attack", "")) != "":
		bits.append("%s spell attack" % str(sp["attack"]).capitalize())
	var area := SpellMath.area_of(sp)
	if not area.is_empty():
		bits.append("%d-ft %s%s" % [int(area["size_ft"]), str(area["kind"]), " (moves with the caster)" if bool(area["anchored"])
			else (" (stays where it is cast)" if str(area["shape"]) == MapEffect.EMANATION else "")])
	if not bits.is_empty():
		details.push_color(ThemeBuilder.INFO)
		details.add_text(" · ".join(bits))
		details.pop()
		details.newline()
	details.newline()
	details.add_text(str(sp.get("text", "")).replace("**", ""))
	if str(sp.get("higher", "")) != "":
		details.newline()
		details.newline()
		details.push_italics()
		details.add_text(str(sp["higher"]).replace("**", ""))
		details.pop()
	if is_free():
		free_level.min_value = int(sp.get("level", 0))
		free_level.value = maxf(free_level.value, float(int(sp.get("level", 0))))
		_refresh_effect()
		return
	var opts := SpellMath.cast_options(model, sp)
	if opts.is_empty():
		opts.append({"kind": "free", "level": int(sp.get("level", 0)), "left": -1, "total": -1})
	var pick := -1
	var ritual_only := str(_row_of(selected).get("kind", "")) == "ritual"
	for i in opts.size():
		if pick < 0 and int(opts[i]["left"]) != 0 and (not ritual_only or str(opts[i]["kind"]) == "ritual"):
			pick = i
	pick = maxi(pick, 0)
	for i in opts.size():
		var b := CheckBox.new()
		b.button_group = _group
		b.focus_mode = Control.FOCUS_NONE
		b.text = SpellMath.option_label(opts[i])
		b.set_meta("option", opts[i])
		if int(opts[i]["left"]) == 0:
			b.add_theme_color_override("font_color", ThemeBuilder.TEXT_FAINT)
		var o: Dictionary = opts[i]
		b.pressed.connect(func() -> void:
			option = o
			_refresh_effect())
		options_box.add_child(b)
		if i == pick:
			b.button_pressed = true
			option = o
	_refresh_effect()


func _refresh_effect() -> void:
	if selected == "":
		return
	var sp := db.spell(selected)
	var lvl := int(free_level.value) if is_free() else maxi(int(sp.get("level", 0)), int(option.get("level", 0)))
	var char_level := maxi(1, lvl * 2 - 1) if is_free() else model.total_level()
	var sc := {} if is_free() else SpellMath.casting_for(model, selected, str(_row_of(selected).get("class", "")))
	var mod := 0 if sc.is_empty() else model.ability_mod(str(sc["ability"]))
	var dc := int(free_dc.value) if is_free() else int(sc.get("save_dc", 0))
	var parts := PackedStringArray()
	var rolls: Array = sp.get("rolls", []) if typeof(sp.get("rolls")) == TYPE_ARRAY else []
	var shown := SpellMath.default_rolls(sp)
	for i in rolls.size():
		var roll: Dictionary = rolls[i]
		if i in shown or Coerce.to_bool(roll.get("on_hit"), false):
			parts.append(SpellMath.roll_label(roll, SpellMath.dice_at(roll, int(sp.get("level", 0)), lvl, char_level,
				db.rule("cantrip_scaling_levels", [5, 11, 17]), mod)))
	var save: Dictionary = sp.get("save", {}) if typeof(sp.get("save")) == TYPE_DICTIONARY else {}
	if not save.is_empty():
		parts.append("%s save DC %d%s" % [save.get("ability", ""), dc, ", half on a success" if str(save.get("success", "")) == "half" else ""])
	var area := SpellMath.area_of(sp)
	var at_table := creature_id != "" and tracker != null and tracker.encounter != null
	if not area.is_empty() and at_table:
		parts.append("its area goes around %s" % caster_name if str(area["shape"]) == MapEffect.EMANATION else ("aim it from %s next"
			% caster_name if bool(area["self"]) and str(area["shape"]) in ["cone", "line"] else "place it on the map next"))
	effect_label.text = ("%s: " % ("Cantrip" if lvl == 0 else SpellMath.ordinal(lvl) + " level")) + " · ".join(parts) if not parts.is_empty() else ""
	var warn := PackedStringArray()
	var kind := str(_row_of(selected).get("kind", ""))
	if kind in ["spellbook", "list"]:
		warn.append("%s is not marked as ready for %s; casting it anyway is allowed" % [sp.get("name", selected), caster_name])
	if int(option.get("left", -1)) == 0:
		warn.append("no %s left: casting anyway spends nothing more" % SpellMath.option_label(option).get_slice(" (", 0).to_lower())
	if str(option.get("kind", "")) == "free" and not is_free():
		warn.append("%s has no slot for a %s-level spell" % [caster_name, SpellMath.ordinal(int(sp.get("level", 0)))])
	if str(option.get("warning", "")) != "":
		warn.append(str(option["warning"]))
	if kind == "ritual" and str(option.get("kind", "")) != "ritual":
		warn.append("%s is in the spellbook but not prepared: only as a ritual" % sp.get("name", selected))
	if tracker != null:
		var how := {"kind": "free", "level": lvl} if is_free() else option
		warn.append_array(tracker.turn_warnings(creature_id, sp, how, db))
		var turns := TurnEconomy.for_encounter(tracker.encounter)
		if turns != null:
			warn.append_array(turns.cast_warnings(creature_id, str(sp.get("cast", "action"))))
	if Coerce.to_bool(sp.get("concentration"), false):
		var current := _current_concentration()
		if current != "":
			warn.append("ends %s's concentration on %s" % [caster_name, current])
	if not area.is_empty() and not at_table:
		warn.append("not on an open map: the area is not placed")
	warn.append_array(_refresh_targets(sp, lvl))
	warn_label.text = "⚠ " + "\n⚠ ".join(warn) if not warn.is_empty() else ""


## The creature list of a targeted spell at [param lvl] (hidden for any other spell or away from the map): the
## warnings about the picks.
func _refresh_targets(sp: Dictionary, lvl: int) -> PackedStringArray:
	var aim := SpellMath.targets_of(sp, lvl)
	var enc: EncounterState = tracker.encounter if tracker != null else null
	var caster: CreatureState = enc.get_creature(creature_id) if enc != null and creature_id != "" else null
	targets_caption.visible = not aim.is_empty() and caster != null
	targets_scroll.visible = targets_caption.visible
	SheetUI.clear(targets_box)
	var warn := PackedStringArray()
	if not targets_caption.visible:
		return warn
	var count := int(aim["count"])
	var reach := int(aim["range_ft"])
	targets_caption.text = "%s — up to %d creature%s within %d ft (%s)" % ["Who must save" if aim["kind"] == "save" else "Target",
		count, "" if count == 1 else "s", reach, "save, rolled on Cast" if aim["kind"] == "save" else "spell attack, rolled on Cast"]
	var others := enc.creatures.filter(func(c: CreatureState) -> bool: return c != caster and not c.is_dead())
	others.sort_custom(func(a: CreatureState, b: CreatureState) -> bool:
		return AttackMath.distance_ft(caster, a) < AttackMath.distance_ft(caster, b))
	var keep := PackedStringArray()
	for c: CreatureState in others:
		var ft := AttackMath.distance_ft(caster, c)
		var b := CheckBox.new()
		b.focus_mode = Control.FOCUS_NONE
		b.text = "%s — %d ft%s%s" % [c.name, ft, " (out of range)" if ft > reach else "", "" if c.is_visible else " (hidden)"]
		b.set_meta("id", c.id)
		if ft > reach:
			b.add_theme_color_override("font_color", ThemeBuilder.TEXT_FAINT)
		b.button_pressed = c.id in targets
		var cid := c.id
		b.toggled.connect(func(on: bool) -> void:
			if on and not cid in targets:
				targets.append(cid)
			elif not on and cid in targets:
				targets.remove_at(targets.find(cid))
			_refresh_effect())
		targets_box.add_child(b)
		if c.id in targets:
			keep.append(c.id)
			if ft > reach:
				warn.append("%s is %d ft away; %s reaches %d ft" % [c.name, ft, sp.get("name", ""), reach])
	targets = keep
	if others.is_empty():
		targets_box.add_child(SheetUI.dim("Nobody else is on the map."))
	if targets.is_empty():
		warn.append("no target picked: cast without rolling a save or attack")
	elif targets.size() > count:
		warn.append("%s targets %d creature%s at this level; %d picked" % [sp.get("name", ""), count, "" if count == 1 else "s", targets.size()])
	return warn


## Picks [param ids] as the spell's targets (tests).
func select_targets(ids: PackedStringArray) -> void:
	targets = ids.duplicate()
	_refresh_effect()


func _current_concentration() -> String:
	if creature_id != "" and tracker != null and tracker.encounter != null:
		var c := tracker.encounter.get_creature(creature_id)
		if c != null and c.has_condition(SpellTracker.CONDITION):
			var n := tracker.concentration_spell(creature_id)
			return n if n != "" else "another spell"
	return str(SpellTracker.concentration_of(record).get("name", "")) if not record.is_empty() else ""
