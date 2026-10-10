class_name ReadAloudDialog
extends ConfirmationDialog

## The DM's own read-aloud texts of an encounter (decision D36: nothing copied from the books).

signal saved(count: int)
signal message(text: String, kind: StringName)

const MAX_CARDS := 30

var enc_dir := ""
## One per text: {title: LineEdit, text: TextEdit, row: Control}.
var cards: Array[Dictionary] = []

var _list: VBoxContainer
var _scroll: ScrollContainer


func _init() -> void:
	name = "ReadAloudDialog"
	theme = ThemeBuilder.create_theme()
	title = "📖 Read-aloud texts"
	ok_button_text = "Save"
	exclusive = true
	min_size = Vector2i(720, 520)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	ProgressPage.faint(box, "Your own words for this encounter, to read out at the table or to show on the players' phones. "
		+ "Keep book text out: the book stays on your table.")
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.custom_minimum_size = Vector2(680, 380)
	box.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 10)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_list)
	ProgressPage.button(box, "＋ Add a text", "A new read-aloud text", func() -> void: add_card())
	# A failed save keeps the dialog and what was typed.
	dialog_hide_on_ok = false
	confirmed.connect(func() -> void:
		if save() == OK:
			hide())
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


func open_for(p_enc_dir: String, title_text: String, texts: Variant) -> void:
	enc_dir = p_enc_dir
	title = "📖 Read-aloud texts — %s" % title_text
	for c: Variant in (texts if typeof(texts) == TYPE_ARRAY else []):
		if typeof(c) == TYPE_DICTIONARY:
			add_card(Coerce.to_str((c as Dictionary).get("title"), ""), Coerce.to_str((c as Dictionary).get("text"), ""))
	if cards.is_empty():
		add_card()


func add_card(card_title: String = "", text: String = "") -> void:
	if cards.size() >= MAX_CARDS:
		return
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"CardPanel"
	_list.add_child(panel)
	var v := SheetUI.vbox(panel, 4)
	var head := SheetUI.hbox(v, 6)
	var t := ProgressPage.line_edit("Title, e.g. Arriving at the camp")
	t.text = card_title
	t.max_length = CampaignHandouts.MAX_TITLE
	head.add_child(t)
	var card := {"title": t, "row": panel}
	ProgressPage.button(head, "▲", "Move up", func() -> void: move_card(cards.find(card), -1))
	ProgressPage.button(head, "▼", "Move down", func() -> void: move_card(cards.find(card), 1))
	ProgressPage.button(head, "✕", "Remove this text", func() -> void: remove_card(cards.find(card)), &"DangerButton")
	var e := ProgressPage.text_edit("What you read out (your own words)", 110)
	e.text = text
	v.add_child(e)
	card["text"] = e
	cards.append(card)


func remove_card(i: int) -> void:
	if i < 0 or i >= cards.size():
		return
	(cards[i]["row"] as Control).queue_free()
	cards.remove_at(i)


func move_card(i: int, d: int) -> void:
	var j := i + d
	if i < 0 or j < 0 or j >= cards.size():
		return
	var c := cards[i]
	cards.remove_at(i)
	cards.insert(j, c)
	_list.move_child(c["row"], j)


## [{title, text}] of the texts that say something.
func values() -> Array:
	var out := []
	for c in cards:
		var text := (c["text"] as TextEdit).text.strip_edges()
		var t := (c["title"] as LineEdit).text.strip_edges()
		if text != "" or t != "":
			out.append({"title": t if t != "" else "Read-aloud %d" % (out.size() + 1), "text": text.left(CampaignHandouts.MAX_TEXT)})
	return out


func save() -> Error:
	var v := values()
	var err := CampaignStore.update_encounter(enc_dir, {"read_aloud": v})
	if err != OK:
		message.emit("Read-aloud texts not saved: " + CampaignStore.last_error, &"error")
		return err
	saved.emit(v.size())
	return OK
