class_name PhonePortraitDialog
extends AcceptDialog

## The DM's request card for a phone's photo (ROADMAP §7): the portrait panel with the phone's consent and wishes; closing
## only hides it (the request stays until it is saved, rejected or withdrawn).

const MAX_SIZE := Vector2i(1180, 800)

var portraits: PhonePortraits
var seat_id := ""
var panel: PortraitPanel
var photo_rect: TextureRect
var info_label: Label
var status_label: Label
var send_button: Button
var reject_button: Button
var _job: Dictionary = {}
var _info := ""
var _confirm: ConfirmationDialog


func _init() -> void:
	name = "PhonePortraitDialog"
	title = "📱 AI token from a phone photo"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	dialog_hide_on_ok = false
	ok_button_text = "✓ Save the token"
	get_ok_button().theme_type_variation = &"PrimaryButton"
	send_button = add_button("📱 Show the player", false, "send")
	reject_button = add_button("Reject…", false, "reject")
	reject_button.theme_type_variation = &"DangerButton"
	add_cancel_button("Close")
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	var top := SheetUI.hbox(box, 12)
	photo_rect = TextureRect.new()
	photo_rect.custom_minimum_size = Vector2(84, 84)
	photo_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	photo_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	top.add_child(photo_rect)
	var texts := SheetUI.vbox(top, 4)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_label = Label.new()
	info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_label.custom_minimum_size = Vector2(600, 0)
	texts.add_child(info_label)
	status_label = SheetUI.dim("", 600)
	texts.add_child(status_label)
	panel = PortraitPanel.new()
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(panel)
	_confirm = ConfirmationDialog.new()
	_confirm.ok_button_text = "Reject and delete"
	_confirm.dialog_text = "Reject this photo? It is deleted with every result, and the phone is told."
	_confirm.confirmed.connect(func() -> void: _say(portraits.reject(seat_id)))
	add_child(_confirm)
	confirmed.connect(func() -> void: _say(portraits.save(seat_id)))
	custom_action.connect(_on_action)
	canceled.connect(hide)
	close_requested.connect(hide)


func _ready() -> void:
	var view := get_tree().root.get_visible_rect().size
	min_size = Vector2i(mini(MAX_SIZE.x, int(view.x) - 40), mini(MAX_SIZE.y, int(view.y) - 60))
	max_size = Vector2i(int(view.x) - 20, int(view.y) - 40)


## The request of [param sid]: the photo, the consent and wishes from its phone.
func setup(p: PhonePortraits, sid: String, job: Dictionary) -> void:
	portraits = p
	seat_id = sid
	_job = job
	var rec := p.sync.live_record(str(job["cid"])) if p.sync != null else {}
	var db := RulesDB.load_ruleset(Coerce.to_str(rec.get("ruleset"), RulesDB.DEFAULT_RULESET))
	panel.setup(PortraitDialog.choices_of(rec, db), {})
	# The player agreed on the phone: no consent screen here, and the photo is theirs.
	panel.consent_button.visible = false
	panel.webcam_button.visible = false
	panel.file_button.visible = false
	var choices: Dictionary = job["choices"]
	panel.style_option.select(maxi(0, PortraitPrompts.STYLES.find(str(choices.get("style", "")))))
	panel.extra_edit.text = str(choices.get("extra", ""))
	panel.attest_check.toggled.connect(_on_attest)
	panel.token_chosen.connect(func(on: bool) -> void:
		portraits.on_choice_changed(seat_id, on)
		_refresh())
	panel.consent_withdrawn.connect(func() -> void: portraits.on_withdrawn(seat_id))
	panel.message.connect(func(t: String, _k: StringName) -> void: status_label.text = t)
	panel.pipeline.state_changed.connect(func(s: StringName, _m: String) -> void:
		portraits.on_pipeline_state(seat_id, s)
		_refresh())
	var img: Image = job["image"]
	photo_rect.texture = ImageTexture.create_from_image(img) if img != null else null
	var c: Dictionary = job["consent"]
	var who := p.name_of(sid)
	_info = "A photo from the phone of %s. The player accepted the consent screen (%s, text version %d, %s) and says they are 18 or older." % [
		who if who != "" else Coerce.to_str(rec.get("name"), "the character"),
		{"en": "English", "sl": "Slovenian", "en+sl": "English and Slovenian"}.get(str(c.get("lang", "")), "?"),
		int(c.get("text_version", 0)), str(c.get("at", "")).left(10)]
	_refresh()


func _on_attest(on: bool) -> void:
	# The panel's own handler ran first: it keeps the box clear while something blocks the AI token.
	if not on or not panel.attest_check.button_pressed or panel.pipeline.has_consent():
		return
	var consent: Dictionary = (_job["consent"] as Dictionary).duplicate(true)
	consent["adult"] = true
	if panel.give_consent(consent) == OK and _job["image"] != null:
		panel.set_photo(_job["image"], false)
	_refresh()


func _on_action(action: StringName) -> void:
	match action:
		&"send":
			_say(portraits.send_draft(seat_id))
		&"reject":
			_confirm.popup_centered(Vector2i(460, 0))
	_refresh()


func _say(r: Dictionary) -> void:
	if is_instance_valid(status_label):
		status_label.text = str(r.get("msg", ""))


func _refresh() -> void:
	if not is_instance_valid(panel):
		return
	info_label.text = _info + (" You confirmed it: choose the model and approve the call." if panel.pipeline.has_consent()
		else " Tick your own confirmation (1) to go on.")
	get_ok_button().disabled = not panel.chosen
	send_button.disabled = not panel.chosen
	var st := str(portraits.job_of(seat_id).get("state", "")) if portraits != null else ""
	if st == "review":
		send_button.text = "📱 Show the player again"
	else:
		send_button.text = "📱 Show the player"
