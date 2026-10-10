class_name CharacterEditsDialog
extends AcceptDialog

## Asks the DM about the classic app's (V1's) edits of characters on the map being launched
## (Session.pending_character_edits), line by line: a ticked line goes into the character, an unticked one gets the
## character's value on the map. Decide later (Esc / close) keeps the map's values and asks again at the next launch.

## [param take]: {character id: {key: true (the map's value goes into the character) | false (the character's value
## replaces it on the map)}}.
signal decided(take: Dictionary)
## Closed without deciding: the map keeps V1's values and the question comes back at the next launch.
signal deferred()

## One per line, with the metas character_id and key.
var checks: Array[CheckBox] = []
var intro: Label


func _init(pending: Array[Dictionary]) -> void:
	title = "Changed in the classic app"
	exclusive = true
	min_size = Vector2i(700, 0)
	ok_button_text = "Apply"
	add_button("Keep all characters", true, "keep")
	add_cancel_button("Decide later")
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)
	intro = Label.new()
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.custom_minimum_size = Vector2(660, 0)
	intro.text = text_for(pending)
	box.add_child(intro)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(660, mini(360, 30 * _line_count(pending)))
	box.add_child(scroll)
	var lines := VBoxContainer.new()
	lines.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(lines)
	for p in pending:
		var head := Label.new()
		head.text = "%s (%s)" % [p["name"], p["sprite"]]
		lines.add_child(head)
		for ch: Dictionary in p["changes"]:
			var cb := CheckBox.new()
			cb.text = "    " + CharacterLink.describe(ch)
			cb.button_pressed = true
			cb.set_meta("character_id", str(p["character_id"]))
			cb.set_meta("key", str(ch["key"]))
			lines.add_child(cb)
			checks.append(cb)
	confirmed.connect(func() -> void: decided.emit(answers()))
	custom_action.connect(func(action: StringName) -> void:
		if action == &"keep":
			hide()
			decided.emit(answers(false)))
	canceled.connect(func() -> void: deferred.emit())
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


## The ticks as resolve_character_choices wants them; [param every] true / false answers every line the same way.
func answers(every: Variant = null) -> Dictionary:
	var out := {}
	for cb in checks:
		var cid := str(cb.get_meta("character_id"))
		var d: Dictionary = out.get(cid, {})
		d[str(cb.get_meta("key"))] = cb.button_pressed if every == null else bool(every)
		out[cid] = d
	return out


static func text_for(pending: Array[Dictionary]) -> String:
	return ("The classic app (V1) changed %d character%s on this map since this app last wrote it, or this app could "
		+ "not save them (each line: the character → this map).\n"
		+ "Ticked: the character takes this map's value. Unticked: this map gets the character's value back "
		+ "(config.json is backed up first).\nDecide later: this map keeps its values and you are asked at the next launch.") % [
		pending.size(), "" if pending.size() == 1 else "s"]


static func _line_count(pending: Array[Dictionary]) -> int:
	var n := 0
	for p in pending:
		n += 1 + (p["changes"] as Array).size()
	return n
