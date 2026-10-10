class_name CampaignPartyPanel
extends VBoxContainer

## The campaign's party (campaign.json character ids) as chips with 📜 Sheet… and Remove, and ＋ Add ▾ (a character,
## or a new one with the campaign's rules); a character on other rules may switch to the campaign's.

signal message(text: String, kind: StringName)
## campaign.json's party changed.
signal changed()
signal characters_changed()
signal sheet_requested(character_id: String)
signal spells_requested(character_id: String)

const SHEET := 0
const REMOVE := 1
const ADD_NEW := 1000

## CampaignScanner.scan() of the campaign; {} when none.
var campaign: Dictionary = {}
## CharacterStore.list() as last read.
var records: Array[Dictionary] = []
## Shows a dialog (the tab's one-at-a-time window).
var show_dialog: Callable

var head: HBoxContainer
var box: HFlowContainer
var add_menu: MenuButton


func _init() -> void:
	add_theme_constant_override("separation", 6)
	head = HBoxContainer.new()
	add_child(head)
	var title := Label.new()
	title.text = "Party"
	title.theme_type_variation = &"LauncherHeading"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	add_menu = MenuButton.new()
	add_menu.text = "＋ Add ▾"
	add_menu.flat = false
	add_menu.focus_mode = Control.FOCUS_NONE
	add_menu.tooltip_text = "Add a character to this campaign's party, or create one with the campaign's rules"
	add_menu.about_to_popup.connect(fill_menu)
	add_menu.get_popup().id_pressed.connect(_on_add)
	head.add_child(add_menu)
	box = HFlowContainer.new()
	box.add_theme_constant_override("h_separation", 4)
	box.add_theme_constant_override("v_separation", 4)
	add_child(box)


## One chip per character id of [param p_campaign]'s party.
func show_party(p_campaign: Dictionary, p_records: Array[Dictionary]) -> void:
	campaign = p_campaign
	records = p_records
	add_menu.disabled = campaign.is_empty()
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	var by_id := {}
	for r in records:
		by_id[str(r["id"])] = r
	var party: PackedStringArray = campaign.get("party", PackedStringArray())
	for id in party:
		var b := MenuButton.new()
		b.flat = false
		b.focus_mode = Control.FOCUS_NONE
		if by_id.has(id):
			var rec: Dictionary = by_id[id]
			var model := CharacterModel.new(rec)
			var cls := CharacterRecord.classes_label(model)
			b.text = "%s%s" % [Coerce.to_str(rec.get("name"), id), " · " + cls if cls != "" else ""]
			var other := Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET) != str(campaign.get("ruleset"))
			b.tooltip_text = "%s · %s%s" % [CharactersTab.ruleset_label(model.ruleset_id()), Coerce.to_str(rec.get("sprite"), "no sprite"),
				"\n⚠ not the campaign's rules" if other else ""]
			if other:
				b.add_theme_color_override("font_color", LauncherStyle.WARN)
		else:
			b.text = "⚠ %s" % id
			b.tooltip_text = "This character file is missing"
		var pm := b.get_popup()
		pm.add_item("📜 Sheet…", SHEET)
		pm.set_item_disabled(0, not by_id.has(id))
		pm.add_item("Remove from the party", REMOVE)
		pm.id_pressed.connect(func(which: int) -> void:
			if which == SHEET:
				sheet_requested.emit(id)
			else:
				remove_from_party(id))
		box.add_child(b)
	if party.is_empty() and not campaign.is_empty():
		var l := Label.new()
		l.text = "No characters yet"
		l.theme_type_variation = &"LauncherFaint"
		box.add_child(l)


## ＋ Add ▾: the characters not in the party, then a new character with the campaign's rules.
func fill_menu() -> void:
	records = CharacterStore.list()
	var pm := add_menu.get_popup()
	pm.clear()
	var party: PackedStringArray = campaign.get("party", PackedStringArray())
	for i in records.size():
		var r := records[i]
		var id := str(r["id"])
		if party.has(id):
			continue
		var model := CharacterModel.new(r)
		pm.add_item("%s (%s) · %s" % [Coerce.to_str(r.get("name"), id), CharacterRecord.classes_label(model),
			CharactersTab.ruleset_label(model.ruleset_id())], i)
	if pm.item_count > 0:
		pm.add_separator()
	pm.add_item("✨ New character (%s)…" % CharactersTab.ruleset_label(str(campaign.get("ruleset", RulesDB.DEFAULT_RULESET))), ADD_NEW)


func _on_add(which: int) -> void:
	if which == ADD_NEW:
		open_new_character()
	elif which >= 0 and which < records.size():
		add_to_party(str(records[which]["id"]))


## Adds the character to campaign.json's party; a character on other rules may switch to the campaign's first.
func add_to_party(id: String) -> void:
	var rec := _record(id)
	if rec.is_empty() or campaign.is_empty():
		return
	var rules := str(campaign["ruleset"])
	var mine := Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET)
	if mine == rules:
		_set_member(id, true)
		return
	var d := ConfirmationDialog.new()
	d.title = "Rules"
	d.dialog_text = ("%s plays by the %s rules; this campaign uses %s.\n\nSwitch %s to %s? Level-ups and new spells then follow "
		+ "the campaign's rules (character.json is backed up first).") % [rec.get("name", id), CharactersTab.ruleset_label(mine),
		CharactersTab.ruleset_label(rules), rec.get("name", id), CharactersTab.ruleset_label(rules)]
	d.dialog_autowrap = true
	d.get_label().custom_minimum_size = Vector2(520, 0)
	d.ok_button_text = "Switch and add"
	d.add_button("Add, keep %s" % CharactersTab.ruleset_label(mine), true, "keep")
	d.confirmed.connect(func() -> void:
		if switch_rules(id, rules):
			_set_member(id, true))
	d.custom_action.connect(func(_a: StringName) -> void:
		d.hide()
		_set_member(id, true))
	show_dialog.call(d)


func remove_from_party(id: String) -> void:
	_set_member(id, false)


## The character plays by [param ruleset] from now on (a rolling backup of its file first).
func switch_rules(id: String, ruleset: String) -> bool:
	var err := CharacterStore.backup(id)
	if err == OK:
		err = CharacterStore.update(id, {"ruleset": ruleset})
	if err != OK:
		message.emit("Rules not changed: " + CharacterStore.last_error, &"error")
		return false
	characters_changed.emit()
	records = CharacterStore.list()
	return true


## After the campaign's rules changed: the party members on other rules may switch too.
func offer_rules_switch(rules: String) -> void:
	var others := PackedStringArray()
	var names := PackedStringArray()
	for id in campaign.get("party", PackedStringArray()):
		var rec := _record(id)
		if not rec.is_empty() and Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET) != rules:
			others.append(id)
			names.append(Coerce.to_str(rec.get("name"), id))
	if others.is_empty():
		return
	var d := ConfirmationDialog.new()
	d.title = "Rules"
	d.dialog_text = "The campaign now uses the %s rules. Switch %s to them too? (each character.json is backed up first)" % [
		CharactersTab.ruleset_label(rules), ", ".join(names)]
	d.dialog_autowrap = true
	d.get_label().custom_minimum_size = Vector2(500, 0)
	d.ok_button_text = "Switch %d" % others.size()
	d.confirmed.connect(func() -> void:
		for id in others:
			switch_rules(id, rules)
		changed.emit())
	show_dialog.call(d)


## A new character with the campaign's rules; it joins the party.
func open_new_character() -> void:
	var taken := {}
	for rec in records:
		if Coerce.to_str(rec.get("sprite"), "") != "":
			taken[str(rec["sprite"])] = str(rec.get("name", rec["id"]))
	var d := NewCharacterDialog.new()
	d.party_check.visible = false
	d.created.connect(_on_created)
	show_dialog.call(d, false)
	d.open(taken, ConfigManager.get_base_dir().path_join("player_sprites"), str(campaign.get("ruleset", RulesDB.DEFAULT_RULESET)))


## [param written]: the record the wizard wrote (with its token files).
func _on_created(written: Dictionary, _join: bool) -> void:
	var id := str(written.get("id", ""))
	records = CharacterStore.list()
	characters_changed.emit()
	_set_member(id, true)
	# The wizard picks a caster's spells; one made without them picks them next.
	if not CharacterModel.new(written).spellcasting().is_empty() and SheetUI.dict(written.get("spells")).is_empty():
		spells_requested.emit(id)


func _set_member(id: String, on: bool) -> void:
	var err := CampaignStore.modify_campaign(str(campaign["dir"]), func(m: Dictionary) -> Dictionary:
		var party: Array = m["party"] if typeof(m.get("party")) == TYPE_ARRAY else []
		if on and not party.has(id):
			party.append(id)
		elif not on:
			party.erase(id)
		m["party"] = party
		return m)
	if err != OK:
		message.emit("Party not saved: " + CampaignStore.last_error, &"error")
		return
	var who := Coerce.to_str(_record(id).get("name"), id)
	message.emit("%s %s the party of %s" % [who, "joined" if on else "left", campaign["title"]], &"success")
	changed.emit()


func _record(id: String) -> Dictionary:
	for r in records:
		if str(r["id"]) == id:
			return r
	return {}
