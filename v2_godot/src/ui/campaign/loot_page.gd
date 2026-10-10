class_name LootPage
extends ProgressPage

## Loot: what the party found (items and coins), where, and who has it; coins split evenly among the characters. The
## loot an encounter holds (a ready-made campaign's) is added in one go.

var item_edit: LineEdit
var qty_spin: SpinBox
var found_option: OptionButton
## "💰 Its loot": the chosen encounter's loot (encounter.json) while it is not recorded yet.
var waiting_btn: Button
var tree: Tree
var give_btn: MenuButton
var split_btn: Button
var remove_btn: Button
var totals_label: Label
## The selected loot entry's id ("" = none).
var selected := ""

## character id -> name (holders)
var _names: Dictionary = {}
var _give_targets: Array = []


func _init() -> void:
	super()
	name = "Loot"
	var add_row := SheetUI.hbox(self, 6)
	item_edit = line_edit("An item, or coins: \"Potion of Healing\", \"25 gp 10 sp\"")
	item_edit.text_submitted.connect(func(_t: String) -> void: add_from_fields())
	add_row.add_child(item_edit)
	add_row.add_child(SheetUI.dim("×"))
	qty_spin = SheetUI.spin(1, CampaignLoot.MAX_QTY, 70, "How many (items)")
	qty_spin.value = 1
	add_row.add_child(qty_spin)
	add_row.add_child(SheetUI.dim("found in"))
	found_option = OptionButton.new()
	found_option.custom_minimum_size = Vector2(190, 0)
	found_option.clip_text = true
	found_option.fit_to_longest_item = false
	found_option.item_selected.connect(func(_i: int) -> void: _update_waiting())
	add_row.add_child(found_option)
	button(add_row, "＋ Add", "Add it to the loot (unassigned until you give it to someone)", add_from_fields, &"AccentButton")
	waiting_btn = button(add_row, "💰 Its loot", "", add_waiting)
	waiting_btn.visible = false
	tree = make_tree(PackedStringArray(["Loot", "Has it", "Found in", "Session"]))
	tree.set_column_custom_minimum_width(1, 170)
	tree.set_column_custom_minimum_width(2, 260)
	tree.set_column_custom_minimum_width(3, 80)
	tree.item_selected.connect(func() -> void:
		var it := tree.get_selected()
		selected = str(it.get_metadata(0)) if it != null else ""
		_update_buttons())
	add_child(tree)
	var actions := SheetUI.hbox(self, 6)
	give_btn = MenuButton.new()
	give_btn.text = "🎁 Give to ▾"
	give_btn.flat = false
	give_btn.focus_mode = Control.FOCUS_NONE
	give_btn.tooltip_text = "Who has it now"
	give_btn.about_to_popup.connect(_fill_give)
	give_btn.get_popup().id_pressed.connect(func(i: int) -> void:
		if i >= 0 and i < _give_targets.size():
			give(selected, str(_give_targets[i])))
	actions.add_child(give_btn)
	split_btn = button(actions, "⚖ Split evenly", "Share these coins among the characters playing (the running session's, else the party); "
		+ "what does not divide goes to the party stash", func() -> void: split(selected))
	remove_btn = button(actions, "✕ Remove", "Remove this entry", func() -> void: remove(selected), &"DangerButton")
	totals_label = faint(self, "")


func refresh() -> void:
	_names = CampaignTracker.character_names(dir)
	var keep_found: String = str(found_option.get_item_metadata(found_option.selected)) if found_option.selected >= 0 else here
	found_option.clear()
	found_option.add_item("—")
	found_option.set_item_metadata(0, "")
	for e in encounters:
		found_option.add_item(str(e["title"]))
		found_option.set_item_metadata(found_option.item_count - 1, e["id"])
	for i in found_option.item_count:
		if str(found_option.get_item_metadata(i)) == keep_found:
			found_option.select(i)
	tree.clear()
	var root := tree.create_item()
	var list := CampaignLoot.entries(progress.get("loot"))
	for e: Dictionary in list:
		var it := tree.create_item(root)
		it.set_text(0, ("🪙 " if CampaignLoot.is_coins(e) else "") + CampaignLoot.describe(e))
		it.set_tooltip_text(0, Coerce.to_str(e.get("notes"), ""))
		var holder := Coerce.to_str(e.get("holder"), "")
		it.set_text(1, CampaignLoot.holder_name(holder, _names))
		if holder == CampaignLoot.UNASSIGNED:
			it.set_custom_color(1, ThemeBuilder.WARN)
		var found: Dictionary = e["found"] if typeof(e.get("found")) == TYPE_DICTIONARY else {}
		it.set_text(2, Coerce.to_str(found.get("title"), encounter_title(Coerce.to_str(found.get("encounter"), ""))))
		it.set_text(3, str(found["session"]) if found.has("session") else "")
		it.set_metadata(0, e["id"])
		if e["id"] == selected:
			it.select(0)
	if CampaignLoot.index_of(list, selected) < 0:
		selected = ""
	totals_label.text = _totals(list)
	_update_buttons()
	_update_waiting()


## The chosen encounter's loot as found loot (CampaignRun.record_loot); the entries added.
func add_waiting() -> Array:
	var enc := _chosen_encounter()
	if enc.is_empty():
		return []
	var added := CampaignRun.record_loot(dir, enc)
	if added.is_empty():
		message.emit("Not saved: " + CampaignTracker.last_error, &"error")
		return added
	reload()
	changed.emit()
	return added


## {id, title, data} of the encounter chosen under "found in"; {} for none.
func _chosen_encounter() -> Dictionary:
	var id := str(found_option.get_item_metadata(found_option.selected)) if found_option.selected >= 0 else ""
	if id == "" or id.contains(".."):
		return {}
	var r := CampaignStore.load_encounter(dir.path_join(id))
	return {"id": id, "title": encounter_title(id), "data": r["data"]} if r["ok"] else {}


func _update_waiting() -> void:
	var enc := _chosen_encounter()
	var waiting := CampaignRun.loot_waiting(dir, enc) if not enc.is_empty() else []
	waiting_btn.visible = not waiting.is_empty()
	var what := PackedStringArray()
	for x: Variant in waiting:
		var coins := CampaignLoot.clean_coins((x as Dictionary).get("coins"))
		what.append(CampaignLoot.coins_text(coins) if not coins.is_empty() else CampaignLoot.describe(x))
	waiting_btn.tooltip_text = "What %s holds, not found yet: %s" % [enc.get("title", ""), " · ".join(what)]


## Adds what the item field says (coins or an item).
func add_from_fields() -> bool:
	var text := item_edit.text.strip_edges()
	if text == "":
		return false
	var enc_id := str(found_option.get_item_metadata(found_option.selected)) if found_option.selected >= 0 else ""
	var entry := CampaignLoot.from_text(text, int(qty_spin.value),
		CampaignTracker.stamp(dir, enc_id, encounter_title(enc_id) if enc_id != "" else ""))
	if entry.is_empty():
		return false
	var where := " in %s" % encounter_title(enc_id) if enc_id != "" else ""
	if not write(func(p: Dictionary) -> Dictionary:
		var all := CampaignLoot.entries(p.get("loot"))
		all.append(entry)
		p["loot"] = _merged(p.get("loot"), all)
		return p, "Found%s: %s" % [where, CampaignLoot.describe(entry)], "loot"):
		return false
	item_edit.text = ""
	qty_spin.value = 1
	selected = str(entry["id"])
	refresh()
	return true


## [param holder]: "" unassigned, "party" or a character id.
func give(id: String, holder: String) -> bool:
	var list := CampaignLoot.entries(progress.get("loot"))
	var i := CampaignLoot.index_of(list, id)
	if i < 0:
		return false
	var line := "%s → %s" % [CampaignLoot.describe(list[i]), CampaignLoot.holder_name(holder, _names)]
	return write(func(p: Dictionary) -> Dictionary:
		p["loot"] = _merged(p.get("loot"), CampaignLoot.with_entry(CampaignLoot.entries(p.get("loot")), id, {"holder": holder}))
		return p, line if holder != CampaignLoot.UNASSIGNED else "", "loot")


## Splits the coin entry [param id] among the characters playing.
func split(id: String) -> bool:
	var list := CampaignLoot.entries(progress.get("loot"))
	var i := CampaignLoot.index_of(list, id)
	if i < 0 or not CampaignLoot.is_coins(list[i]):
		return false
	var who := CampaignSessions.present_of(CampaignSessions.running(progress))
	if who.is_empty():
		who = PackedStringArray(_names.keys())
	if who.is_empty():
		message.emit("No characters to share the coins with: the campaign has no party", &"warning")
		return false
	var s := CampaignLoot.share(list[i]["coins"], who.size())
	var line := "%s shared: %s each (%d)%s" % [CampaignLoot.describe(list[i]), CampaignLoot.coins_text(s["each"]), who.size(),
		"; %s to the party stash" % CampaignLoot.coins_text(s["remainder"]) if not (s["remainder"] as Dictionary).is_empty() else ""]
	selected = ""
	return write(func(p: Dictionary) -> Dictionary:
		p["loot"] = _merged(p.get("loot"), CampaignLoot.split(CampaignLoot.entries(p.get("loot")), id, who))
		return p, line, "loot")


func remove(id: String) -> bool:
	if id == "":
		return false
	selected = ""
	return write(func(p: Dictionary) -> Dictionary:
		p["loot"] = _merged(p.get("loot"), CampaignLoot.without(CampaignLoot.entries(p.get("loot")), id))
		return p)


func _fill_give() -> void:
	var p := give_btn.get_popup()
	p.clear()
	_give_targets = [CampaignLoot.PARTY]
	p.add_item("👥 Party stash", 0)
	for id: String in _names:
		_give_targets.append(id)
		p.add_item("🧝 " + str(_names[id]), _give_targets.size() - 1)
	_give_targets.append(CampaignLoot.UNASSIGNED)
	p.add_item("Nobody yet", _give_targets.size() - 1)


func _update_buttons() -> void:
	var list := CampaignLoot.entries(progress.get("loot"))
	var i := CampaignLoot.index_of(list, selected)
	give_btn.disabled = i < 0
	remove_btn.disabled = i < 0
	split_btn.disabled = i < 0 or not CampaignLoot.is_coins(list[i])


func _totals(list: Array) -> String:
	if list.is_empty():
		return "No loot yet. Type what the party found, pick where, and Add."
	var by := CampaignLoot.by_holder(list)
	var bits := PackedStringArray()
	for h: String in by:
		var slot: Dictionary = by[h]
		var parts := PackedStringArray()
		if not (slot["coins"] as Dictionary).is_empty():
			parts.append(CampaignLoot.coins_text(slot["coins"]))
		parts.append_array(PackedStringArray(slot["items"]))
		bits.append("%s: %s" % [CampaignLoot.holder_name(h, _names), ", ".join(parts)])
	return "  ·  ".join(bits)


## The file's loot list with the entries the app shows replaced (non-entries kept at the end).
static func _merged(file_list: Variant, entries: Array) -> Array:
	var out := entries.duplicate(true)
	for e: Variant in (file_list if typeof(file_list) == TYPE_ARRAY else []):
		if not (typeof(e) == TYPE_DICTIONARY and Coerce.to_str((e as Dictionary).get("id"), "") != ""):
			out.append(e)
	return out
