class_name LevelUpSpells
extends RefCounted

## The level-up's Spells step: a SpellPicker per spell choice (new cantrips and spells from the right lists and levels, a
## Wizard's spellbook, the prepared list widened by this level's spellbook picks) and the edition's swaps. Picks go into
## the shared [member picks] under each choice's key, as LevelUpPlan.apply reads them.

signal changed()

var db: RulesDB
var class_id := ""
var picks: Dictionary = {}
## Spell choice key -> SpellPicker, or {out: OptionButton, in: OptionButton} for a swap.
var pickers: Dictionary = {}
## The class's spell lists in the record (cantrips, known, spellbook, prepared, …).
var mine: Dictionary = {}

var _choices: Array[Dictionary] = []


func _init(p_db: RulesDB, p_class: String, p_picks: Dictionary, p_mine: Dictionary) -> void:
	db = p_db
	class_id = p_class
	picks = p_picks
	mine = p_mine


## A block per spell choice of the level in [param parent].
func build(parent: VBoxContainer, spell_choices: Array[Dictionary]) -> void:
	_choices = spell_choices
	pickers.clear()
	for c in spell_choices:
		var t := str(c["type"])
		var key := str(c["key"])
		var panel := PanelContainer.new()
		panel.theme_type_variation = &"InsetPanel"
		parent.add_child(panel)
		var box := SheetUI.vbox(panel, 4)
		SheetUI.header(box, title_of(c))
		if t in ["spell_swap", "cantrip_swap"]:
			_swap_row(box, key, c)
			continue
		var picker := SpellPicker.new()
		picker.custom_minimum_size = Vector2(0, 200 if t != "cantrips" else 150)
		# The lists share the page's height (a tall window shows more of each).
		panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
		panel.size_flags_stretch_ratio = 0.7 if t == "cantrips" else 1.0
		picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
		box.add_child(picker)
		var chosen := PackedStringArray(picks.get(key, [])) if typeof(picks.get(key)) == TYPE_ARRAY else PackedStringArray()
		if t == "prepared" and not picks.has(key):
			chosen = PackedStringArray(mine.get("prepared", [])) if typeof(mine.get("prepared")) == TYPE_ARRAY else PackedStringArray()
		picker.setup(db, ids_for(c), Coerce.to_int(c.get("count"), 1), chosen)
		picker.changed.connect(func(ids: PackedStringArray) -> void:
			picks[key] = Array(ids)
			if t != "prepared":
				_refresh_prepared_list()
			changed.emit())
		pickers[key] = picker


## A Wizard prepares from the spellbook: the spells picked into it at this level join the list.
func _refresh_prepared_list() -> void:
	for c in _choices:
		if str(c["type"]) == "prepared" and pickers.has(str(c["key"])):
			var p: SpellPicker = pickers[str(c["key"])]
			p.set_ids(ids_for(c))


func title_of(c: Dictionary) -> String:
	var t := str(c["type"])
	var n := Coerce.to_int(c.get("count"), 1)
	var top := Coerce.to_int(c.get("max_level"), 9)
	var feature := str(db.feature(str(c.get("feature", ""))).get("name", ""))
	var lists := _list_text(c)
	if Coerce.to_bool(c.get("fill"), false):
		var what: String = {"cantrips": "cantrip", "spellbook": "spellbook spell"}.get(t, "known spell")
		return "Not recorded yet: %d %s%s the character had before this level (%s; optional)" % [n, what, "" if n == 1 else "s",
			lists if t != "spellbook" else "up to %s level" % SpellMath.ordinal(top)]
	match t:
		"cantrips": return "%s: %d new cantrip%s (%s)" % [feature if feature != "" else "Cantrips", n, "" if n == 1 else "s", lists]
		"spellbook": return "%s: %d spell%s into the spellbook, up to %s level%s" % [feature if feature != "" else "Spellbook",
			n, "" if n == 1 else "s", SpellMath.ordinal(top), " (%s)" % str(c["school"]).capitalize() if c.has("school") else ""]
		"prepared": return "Prepared spells: up to %d at this level (optional; also after any Long Rest)" % n
		"spell_swap": return "Replace one known spell (optional)"
		"cantrip_swap": return "Replace one cantrip (optional)"
	return "%s: %d new spell%s up to %s level (%s)" % [feature if feature != "" else "Spells", n, "" if n == 1 else "s",
		SpellMath.ordinal(top), lists]


func _list_text(c: Dictionary) -> String:
	var lists: Variant = c.get("lists", [c.get("list", class_id)])
	if typeof(lists) == TYPE_STRING:
		return "any class's list" if str(lists) == "any" else CharacterRecord.class_label(str(lists), db) + " list"
	return ", ".join(PackedStringArray((lists as Array).map(func(l: Variant) -> String:
		return CharacterRecord.class_label(str(l), db)))) + " list%s" % ("s" if (lists as Array).size() > 1 else "")


## The spells a choice may take, by level then name (spells the character already has are left out of new picks).
func ids_for(c: Dictionary) -> PackedStringArray:
	var t := str(c["type"])
	var top := 0 if t in ["cantrips", "cantrip_swap"] else Coerce.to_int(c.get("max_level"), 9)
	var have := {}
	for k: String in ["cantrips", "known", "spellbook", "extra"]:
		for s: Variant in (mine.get(k) if typeof(mine.get(k)) == TYPE_ARRAY else []):
			have[str(s)] = true
	var out: Array[Dictionary] = []
	if t == "prepared" and str(c.get("from", "")) == "spellbook":
		var book := Array(mine.get("spellbook", [])) if typeof(mine.get("spellbook")) == TYPE_ARRAY else []
		for k: Variant in picks:
			if str(k) == "spellbook" or str(k).ends_with("evocation-savant"):
				book.append_array(picks[k] if typeof(picks[k]) == TYPE_ARRAY else [])
		for s: Variant in book:
			var sp := db.spell(str(s))
			if not sp.is_empty() and int(sp.get("level", 0)) >= 1 and int(sp.get("level", 0)) <= top:
				out.append(sp)
	else:
		var lists: Variant = c.get("lists", [c.get("list", class_id)])
		var any_list := typeof(lists) == TYPE_STRING and str(lists) == "any"
		for sid in db.spell_ids():
			var sp := db.spell(sid)
			var lvl := int(sp.get("level", 0))
			if (t in ["cantrips", "cantrip_swap"]) != (lvl == 0) or lvl > top:
				continue
			if t != "prepared" and have.has(sid):
				continue
			if c.has("school") and str(sp.get("school", "")) != str(c["school"]):
				continue
			var on := any_list
			for l: Variant in (lists if typeof(lists) == TYPE_ARRAY else []):
				on = on or str(l) in sp.get("classes", [])
			if on:
				out.append(sp)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["level"]) < int(b["level"]) or (int(a["level"]) == int(b["level"]) and str(a["name"]) < str(b["name"])))
	return PackedStringArray(out.map(func(sp: Dictionary) -> String: return str(sp["id"])))


func _swap_row(box: VBoxContainer, key: String, c: Dictionary) -> void:
	var row := SheetUI.hbox(box, 8)
	row.add_child(SheetUI.dim("Replace"))
	var out_opt := OptionButton.new()
	out_opt.custom_minimum_size = Vector2(220, 0)
	out_opt.add_item("— keep all —")
	out_opt.set_item_metadata(0, "")
	var from: Array = mine.get("cantrips" if str(c["type"]) == "cantrip_swap" else "known", []) \
		if typeof(mine.get("cantrips" if str(c["type"]) == "cantrip_swap" else "known")) == TYPE_ARRAY else []
	for s: Variant in from:
		out_opt.add_item(str(db.spell(str(s)).get("name", s)))
		out_opt.set_item_metadata(out_opt.item_count - 1, str(s))
	row.add_child(out_opt)
	row.add_child(SheetUI.dim("with"))
	var in_opt := OptionButton.new()
	in_opt.custom_minimum_size = Vector2(240, 0)
	in_opt.add_item("—")
	in_opt.set_item_metadata(0, "")
	for sid in ids_for(c):
		var sp := db.spell(sid)
		in_opt.add_item("%s (%s)" % [sp.get("name", sid), "cantrip" if int(sp.get("level", 0)) == 0 else SpellMath.ordinal(int(sp["level"]))])
		in_opt.set_item_metadata(in_opt.item_count - 1, sid)
	row.add_child(in_opt)
	if from.is_empty():
		out_opt.disabled = true
		in_opt.disabled = true
	var on_change := func(_i: int) -> void:
		var o := str(out_opt.get_item_metadata(out_opt.selected))
		var n := str(in_opt.get_item_metadata(in_opt.selected))
		if o == "" or n == "":
			picks.erase(key)
		else:
			picks[key] = {"out": o, "in": n}
		changed.emit()
	out_opt.item_selected.connect(on_change)
	in_opt.item_selected.connect(on_change)
	pickers[key] = {"out": out_opt, "in": in_opt}
