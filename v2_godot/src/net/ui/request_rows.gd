class_name RequestRows
extends RefCounted

## Rows of what the phones ask of the DM (PlayerView.requests) for the Requests tab and the HUD's corner panel; [param
## done] gets (text, ok) after every answer.

const TIME_WIDTH := 44.0


## A waiting item: a sheet request (✓ / ✗), a cast (✓ Accept / ✎ Adjust / ✗ Reject), a level-up (Review… / ✓ / ✗), a
## phone that wants a character (Allow / Deny), a photo (Open… / Reject), a withdrawn consent (Delete… / Later);
## [param before_open] runs before a card opens (a modal window must close first). [param actions]: {"adjust":
## func(id), "review": func(id)} where the caller can place an area or open the level-up wizard.
static func waiting_row(item: Dictionary, done: Callable, compact: bool = false, before_open: Callable = Callable(),
		actions: Dictionary = {}) -> HBoxContainer:
	var text := str(item["text"])
	var warnings: Array = item.get("warnings", []) if typeof(item.get("warnings")) == TYPE_ARRAY else []
	var row := _row(item.get("at", 0.0), text, compact)
	if not warnings.is_empty():
		(row.get_child(1) as Label).tooltip_text = "%s\n⚠ %s" % [text, "\n⚠ ".join(PackedStringArray(warnings))]
	var id := str(item["id"])
	if str(item.get("kind", "")) == "proposal" and str(item.get("action", "")) == "cast":
		var accept := _button("✓ Accept", "Cast it where the phone put it: the slot is spent", func() -> void:
			_answer(PlayerView.requests.approve(id), done))
		accept.theme_type_variation = &"LiveButton"
		row.add_child(accept)
		var adjust: Callable = actions.get("adjust", Callable())
		if adjust.is_valid() and bool(item.get("aimed", false)):
			row.add_child(_button("✎ Adjust", "Place the area yourself; the spell is cast where it lands", func() -> void: adjust.call(id)))
		row.add_child(_button("✗ Reject", "Decline: the phone is told, nothing is spent", func() -> void:
			_answer(PlayerView.requests.deny(id), done)))
		return row
	if str(item.get("kind", "")) == "proposal" and str(item.get("action", "")) == "attack":
		var check: Callable = actions.get("attack", Callable())
		if check.is_valid():
			row.add_child(_button("Review…", "Target, roll and damage: change anything, then confirm", func() -> void: check.call(id)))
		var ok := _button("✓", "Confirm it as rolled: the result is told and the damage dealt", func() -> void:
			_answer(PlayerView.requests.approve(id), done))
		ok.theme_type_variation = &"LiveButton"
		row.add_child(ok)
		row.add_child(_button("✗", "Decline: the attack did not happen; the phone is told", func() -> void:
			_answer(PlayerView.requests.deny(id), done)))
		return row
	if str(item.get("kind", "")) == "proposal" and str(item.get("action", "")) == "levelup":
		var review: Callable = actions.get("review", Callable())
		if review.is_valid():
			row.add_child(_button("Review…", "The level-up wizard on its review: change anything, then take the level",
				func() -> void: review.call(id)))
		var yes := _button("✓", "Take the level as the phone sent it", func() -> void: _answer(PlayerView.requests.approve(id), done))
		yes.theme_type_variation = &"LiveButton"
		row.add_child(yes)
		row.add_child(_button("✗", "Decline: the phone is told", func() -> void: _answer(PlayerView.requests.deny(id), done)))
		return row
	match str(item.get("kind", "")):
		"claim":
			var allow := _button("✓ Allow", "This phone plays the character from now on", func() -> void: _answer(PlayerView.requests.approve(id), done))
			allow.theme_type_variation = &"LiveButton"
			row.add_child(allow)
			row.add_child(_button("✗ Deny", "", func() -> void: _answer(PlayerView.requests.deny(id), done)))
		"portrait":
			row.add_child(_button("Open…", "The photo, your 18+ confirmation and the paid call's approval", func() -> void:
				if before_open.is_valid():
					before_open.call()
				var r: Dictionary = PlayerView.requests.approve(id)
				if not r["ok"]:
					_answer(r, done)))
			row.add_child(_button("✗ Reject", "Delete the photo; the phone is told", func() -> void: _answer(PlayerView.requests.deny(id), done)))
		"portrait_removal":
			row.add_child(_button("Delete…", "The AI token and portrait go; you pick what the character shows instead", func() -> void:
				if before_open.is_valid():
					before_open.call()
				var r: Dictionary = PlayerView.requests.approve(id)
				if not r["ok"]:
					_answer(r, done)))
			row.add_child(_button("Later", "Off this list; the consent stays withdrawn (the character's AI token dialog deletes it)",
				func() -> void: _answer(PlayerView.requests.deny(id), done)))
		_:
			var yes := _button("✓", "Approve: apply it now", func() -> void: _answer(PlayerView.requests.approve(id), done))
			yes.theme_type_variation = &"LiveButton"
			row.add_child(yes)
			row.add_child(_button("✗", "Decline: the phone is told", func() -> void: _answer(PlayerView.requests.deny(id), done)))
	return row


## A change a phone made (temp HP, a condition, a slot, notes, End turn, a cast): Undo while nobody changed it since; a
## cast's area offers ⚡ Resolve while it is on the map ([param resolve]: func(effect id)).
static func change_row(item: Dictionary, done: Callable, compact: bool = false, resolve: Callable = Callable()) -> HBoxContainer:
	var undone := str(item.get("status", "")) != "applied"
	var row := _row(item.get("at", 0.0), str(item["text"]) + ("  (approved)" if bool(item.get("approved", false)) else ""), compact)
	var effect := str(item.get("effect", ""))
	var enc: EncounterState = PlayerView.hub.enc if PlayerView.hub != null else null
	if resolve.is_valid() and not undone and effect != "" and enc != null and enc.get_effect(effect) != null:
		row.add_child(_button("⚡ Resolve", "Roll the damage and the saves of the creatures inside", func() -> void: resolve.call(effect)))
	var b := _button("↶ Undo" if not undone else "undone", "Take this change back", func() -> void:
		_answer(PlayerView.requests.undo(str(item["uid"])), done))
	b.disabled = undone
	row.add_child(b)
	if undone:
		row.modulate = Color(1, 1, 1, 0.55)
	return row


## An open roll request: Cancel.
static func roll_row(item: Dictionary, done: Callable) -> HBoxContainer:
	var bits := PackedStringArray()
	if int(item.get("dc", 0)) > 0:
		bits.append("DC %d%s" % [int(item["dc"]), " shown" if bool(item.get("show_dc", false)) else ""])
	bits.append({"public": "everyone sees it", "dm": "only you see it", "blind": "blind"}.get(str(item.get("vis", "")), ""))
	var row := _row(item.get("at", 0.0), "🎲 %s → %s (%s): waiting" % [item["label"], item["name"], ", ".join(bits)], false)
	row.add_child(_button("Cancel", "The phone stops asking", func() -> void:
		PlayerView.requests.cancel_roll(str(item["rid"]))
		done.call("", true)))
	return row


## A message (a roll for the DM, an answer, a whisper, a note, a device notice); a whisper gets Reply.
static func message_row(entry: Dictionary, on_reply: Callable) -> HBoxContainer:
	var row := _row(entry.get("time", 0.0), str(entry["text"]), false)
	if str(entry.get("type", "")) == "whisper" and str(entry.get("seat", "")) != "":
		row.add_child(_button("Reply…", "A message only this phone sees", func() -> void: on_reply.call(str(entry["seat"]), str(entry.get("name", "")))))
	return row


## A result with warnings (a cast with no slot left) is told as a warning.
static func _answer(r: Dictionary, done: Callable) -> void:
	var warned: bool = typeof(r.get("warnings")) == TYPE_ARRAY and not (r["warnings"] as Array).is_empty()
	done.call(str(r.get("msg", "")), bool(r.get("ok", false)) and not warned)


static func _row(at: Variant, text: String, compact: bool) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var t := Label.new()
	t.text = CombatLog.format_time(float(at)) if float(at) > 0.0 else ""
	t.custom_minimum_size = Vector2(TIME_WIDTH, 0)
	t.add_theme_color_override("font_color", PlayerViewPopup.COLOR_DIM)
	t.add_theme_font_size_override("font_size", 11)
	row.add_child(t)
	var l := Label.new()
	l.text = text
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_color_override("font_color", PlayerViewPopup.COLOR_TEXT)
	l.tooltip_text = text
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	if compact:
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	else:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(300, 0)
	row.add_child(l)
	return row


static func _button(text: String, tip: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.pressed.connect(cb)
	return b
