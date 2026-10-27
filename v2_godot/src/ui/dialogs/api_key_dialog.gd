class_name ApiKeyDialog
extends ConfirmationDialog

## The user's own Gemini API key (portraits, stand-ins, animated maps), saved on this machine only. GEMINI_API_KEY, when
## set, wins over the saved key.

signal message(text: String, kind: StringName)

var edit: LineEdit
var info: Label


func _init() -> void:
	name = "ApiKeyDialog"
	title = "Gemini API key"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	min_size = Vector2i(560, 0)
	ok_button_text = "Save"
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	info = Label.new()
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.custom_minimum_size = Vector2(520, 0)
	box.add_child(info)
	edit = LineEdit.new()
	edit.secret = true
	edit.placeholder_text = "AIza…"
	box.add_child(edit)
	var reveal := CheckBox.new()
	reveal.text = "Show key"
	reveal.toggled.connect(func(on: bool) -> void: edit.secret = not on)
	box.add_child(reveal)
	var link := LinkButton.new()
	link.text = "Get a key at aistudio.google.com/apikey"
	link.uri = "https://aistudio.google.com/apikey"
	box.add_child(link)
	add_button("Remove saved key", true, "remove")
	custom_action.connect(func(action: StringName) -> void:
		if action == &"remove":
			_save(""))
	confirmed.connect(func() -> void: _save(edit.text))
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())
	_refresh()


func _refresh() -> void:
	var lines := PackedStringArray([
		"AI portraits, stand-in tokens and animated maps use Google's Gemini API, billed to your own key."])
	match GeminiHttp.key_source():
		&"env":
			lines.append("Using GEMINI_API_KEY from the environment (it wins over a saved key).")
		&"saved":
			lines.append("A key is saved on this computer.")
		_:
			lines.append("No key yet: everything else works without one.")
	lines.append("The key is stored encrypted for this computer only and sent only to Google.")
	info.text = "\n".join(lines)


func _save(key: String) -> void:
	var err := GeminiHttp.save_key(key)
	if err != OK:
		message.emit("Could not save the API key (%s)" % error_string(err), &"error")
	else:
		message.emit("Gemini API key saved" if key.strip_edges() != "" else "Saved API key removed", &"info")
	hide()
