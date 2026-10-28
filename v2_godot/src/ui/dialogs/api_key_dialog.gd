class_name ApiKeyDialog
extends ConfirmationDialog

## AI access: signing in to the download site (portraits and stand-ins on the DM's key, within daily limits) or the
## user's own Gemini API key (also animated maps), saved on this machine only. GEMINI_API_KEY, when set, wins over the
## saved key, and an own key wins over the site.

signal message(text: String, kind: StringName)

var edit: LineEdit
var info: Label
var site_info: Label
var site_user: LineEdit
var site_pass: LineEdit
var sign_in_btn: Button
var sign_out_btn: Button


func _init() -> void:
	name = "ApiKeyDialog"
	title = "AI portraits: sign in or API key"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	min_size = Vector2i(560, 0)
	ok_button_text = "Save"
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	_build_site(box)
	box.add_child(HSeparator.new())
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


func _build_site(box: VBoxContainer) -> void:
	site_info = Label.new()
	site_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	site_info.custom_minimum_size = Vector2(520, 0)
	box.add_child(site_info)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)
	site_user = LineEdit.new()
	site_user.placeholder_text = "User"
	site_user.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(site_user)
	site_pass = LineEdit.new()
	site_pass.placeholder_text = "Password"
	site_pass.secret = true
	site_pass.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	site_pass.text_submitted.connect(func(_t: String) -> void: _sign_in())
	row.add_child(site_pass)
	sign_in_btn = Button.new()
	sign_in_btn.text = "Sign in"
	sign_in_btn.pressed.connect(_sign_in)
	row.add_child(sign_in_btn)
	sign_out_btn = Button.new()
	sign_out_btn.text = "Sign out"
	sign_out_btn.pressed.connect(_sign_out)
	box.add_child(sign_out_btn)
	_refresh_site()


func _refresh_site(note: String = "") -> void:
	var signed := SiteAccount.signed_in()
	site_user.visible = not signed
	site_pass.visible = not signed
	sign_in_btn.visible = not signed
	sign_out_btn.visible = signed
	var text := "Signed in to %s as %s: AI portraits run on the DM's key, a few per day." % [
		SiteAccount.url().trim_prefix("https://"), SiteAccount.user_name()] if signed \
		else "Have an account on %s? Sign in to make AI portraits without your own key." % SiteAccount.url().trim_prefix("https://")
	site_info.text = text + ("\n" + note if note != "" else "")
	if signed and note == "" and is_inside_tree():
		_show_usage.call_deferred()


func _show_usage() -> void:
	var r := await SiteAccount.me(self)
	if not is_instance_valid(site_info) or not SiteAccount.signed_in():
		return
	if not r.ok:
		site_info.text += "\n" + str(r.error)
		return
	var used: Dictionary = r.get("used", {})
	var limits: Dictionary = r.get("limits", {})
	site_info.text += "\nToday: %d of %d portraits." % [int(used.get("portrait", 0)), int(limits.get("portrait", 0))]


func _sign_in() -> void:
	if site_user.text.strip_edges() == "" or site_pass.text == "":
		_refresh_site("Enter your user and password.")
		return
	sign_in_btn.disabled = true
	var r := await SiteAccount.sign_in(self, site_user.text.strip_edges(), site_pass.text)
	if not is_instance_valid(sign_in_btn):
		return
	sign_in_btn.disabled = false
	site_pass.text = ""
	if r.ok:
		message.emit("Signed in as %s" % r.user, &"info")
		_refresh_site()
	else:
		_refresh_site(str(r.error))
	_refresh()


func _sign_out() -> void:
	sign_out_btn.disabled = true
	await SiteAccount.sign_out(self)
	if not is_instance_valid(sign_out_btn):
		return
	sign_out_btn.disabled = false
	message.emit("Signed out", &"info")
	_refresh_site()
	_refresh()


func _refresh() -> void:
	var lines := PackedStringArray([
		"Or use your own Gemini API key: portraits, stand-in tokens and animated maps, billed to you."])
	match GeminiHttp.key_source():
		&"env":
			lines.append("Using GEMINI_API_KEY from the environment (it wins over a saved key).")
		&"saved":
			lines.append("A key is saved on this computer.")
		_:
			lines.append("No key saved." if SiteAccount.signed_in() else "No key yet: everything else works without one.")
	lines.append("The key is stored encrypted for this computer only and sent only to Google.")
	info.text = "\n".join(lines)


func _save(key: String) -> void:
	var err := GeminiHttp.save_key(key)
	if err != OK:
		message.emit("Could not save the API key (%s)" % error_string(err), &"error")
	else:
		message.emit("Gemini API key saved" if key.strip_edges() != "" else "Saved API key removed", &"info")
	hide()
