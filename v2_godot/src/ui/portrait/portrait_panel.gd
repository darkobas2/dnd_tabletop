class_name PortraitPanel
extends HBoxContainer

## An AI token from the player's photo (ROADMAP §7). Nothing opens until a token could be kept here (PortraitFiles), the
## API key is set and the model list came; then the DM's 18+ attestation and the player's consent (decision D7: without
## them only library tokens), the photo from the webcam or a file, the request card with the model, its price and the
## session budget, the DM's approval of each paid call (D12), and the result for review. "Use this token" only marks it
## chosen: the caller writes the files (PortraitFiles) and calls finish_accept().

signal token_chosen(chosen: bool)
signal message(text: String, kind: StringName)
## The player withdrew (the job is gone): the caller marks a stored consent as withdrawn.
signal consent_withdrawn()

var pipeline: PortraitPipeline
## {species, species_name, lineage_name, class, class_name, player} for the prompt and the consent.
var choices: Dictionary = {}
## True once the DM pressed "Use this token" (false again after a discard or a new result).
var chosen := false
## Callable(driver) -> CameraSource for the webcam dialog (tests, tools).
var camera_factory: Callable = Callable()
var camera_dialog: PhotoCameraDialog = null

var key_label: Label
var retry_button: Button
var attest_check: CheckBox
var reuse_button: Button
var consent_button: Button
var consent_label: Label
var withdraw_button: Button
var photo_box: VBoxContainer
var webcam_button: Button
var file_button: Button
var photo_rect: TextureRect
var request_box: VBoxContainer
var style_option: OptionButton
var extra_edit: LineEdit
var likeness_label: Label
var model_option: OptionButton
var size_option: OptionButton
var price_label: Label
var budget_label: Label
var cap_spin: SpinBox
var approve_check: CheckBox
var generate_button: Button
var status_label: Label
var prompt_label: Label
var review: PortraitReview

var _committed := false
## "", "loading", "ready" or "failed": the live model list.
var _models_state := &""
## A consent stored with the character's earlier AI token, offered (never applied) while it stands.
var _stored: Dictionary = {}
## The status shows a refusal of the inputs as they were (cleared when one changes).
var _refusal := false
var _started_ms := 0
var _tick: Timer


func _init() -> void:
	add_theme_constant_override("separation", 14)
	pipeline = PortraitPipeline.new()
	pipeline.name = "PortraitPipeline"
	pipeline.save_check = PortraitFiles.problem
	add_child(pipeline)
	var left := _column(330)
	_build_consent(left)
	_build_photo(left)
	_build_request(_column(380))
	review = PortraitReview.new()
	review.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	review.rekey_requested.connect(func(p: Dictionary) -> void: pipeline.rekey(p))
	review.use_pressed.connect(use_token)
	review.discard_pressed.connect(discard_result)
	add_child(review)
	pipeline.generated.connect(_on_generated)
	pipeline.keyed_changed.connect(func(r: Dictionary) -> void:
		review.show_result(pipeline.raw, pipeline.previews, String(r.get("error", "")) + String(r.get("warning", "")))
		if r.get("ok", false):
			_status("Background removed again (free: nothing was sent).", ThemeBuilder.TEXT_DIM)
		_set_chosen(false))
	pipeline.state_changed.connect(func(s: StringName, m: String) -> void:
		if m != "":
			_status(m, ThemeBuilder.DANGER if s == PortraitPipeline.STATE_FAILED else ThemeBuilder.TEXT_DIM))
	_tick = Timer.new()
	_tick.wait_time = 1.0
	_tick.timeout.connect(_on_tick)
	add_child(_tick)
	_refresh()


func _ready() -> void:
	var s := get_node_or_null(^"/root/Session")
	if s != null:
		PortraitBudget.set_cap(float(s.call("get_setting", PortraitBudget.SETTING, PortraitBudget.DEFAULT_CAP_USD)))
	cap_spin.set_value_no_signal(PortraitBudget.cap_usd)
	if _models_state == &"" and PortraitFiles.problem() == "" and GeminiHttp.has_api_key():
		load_models()
	_refresh()


## An unaccepted job is discarded with the panel: the photo never outlives the dialog it was taken in.
func _exit_tree() -> void:
	if not _committed:
		pipeline.discard("discarded")


## The character the token is for; [param consent]: the consent stored with its earlier AI token, offered again (never
## applied by itself) while it stands and the character's player is the one who gave it.
func setup(p_choices: Dictionary, consent: Dictionary = {}) -> void:
	choices = p_choices.duplicate()
	_stored = consent.duplicate(true) if PortraitConsent.reusable(consent, String(choices.get("player", ""))) else {}
	_refresh()


## Why no AI token can be made here now ("" = it can): nowhere to keep it, no API key, the model list not (yet) there.
func blocker() -> String:
	var keep := PortraitFiles.problem()
	if keep != "":
		return keep
	if not GeminiHttp.has_api_key():
		return GeminiHttp.NO_KEY_MESSAGE + " Library tokens work without it."
	match _models_state:
		&"ready":
			return "" if model_option.item_count > 0 else "None of the image models this app can price is available for your key."
		&"failed":
			return pipeline.models_error if pipeline.models_error != "" else "The model list could not be read."
	return "Checking which image models your key can use…"


## The DM uses the stored consent again (it carries the earlier 18+ attestation).
func use_stored_consent() -> Error:
	if _stored.is_empty() or blocker() != "":
		return ERR_UNAVAILABLE
	attest_check.set_pressed_no_signal(true)
	return give_consent(_stored)


func set_choices(p_choices: Dictionary) -> void:
	choices = p_choices.duplicate()
	_refresh()


## The DM's attestation (18+), only once nothing blocks; unticking it drops the job (photo and results).
func attest(on: bool) -> void:
	attest_check.set_pressed_no_signal(on and blocker() == "")
	if not on and not pipeline.job.is_empty():
		_drop_job()
		message.emit("The photo and its results are deleted.", &"info")
	_refresh()


func open_consent() -> PortraitConsentDialog:
	if not attest_check.button_pressed or blocker() != "":
		return null
	var d := PortraitConsentDialog.new()
	d.answered.connect(func(c: Dictionary) -> void:
		if c.is_empty():
			message.emit("The player declined: choose a library token.", &"info")
		else:
			give_consent(c))
	add_child(d)
	d.reset_size()
	d.popup_centered()
	return d


## A job for the consent (the DM's attestation must be ticked); refused while blocker() says why.
func give_consent(consent: Dictionary) -> Error:
	var why := blocker()
	if why != "":
		_status(why, ThemeBuilder.DANGER)
		return ERR_UNAVAILABLE
	consent = consent.duplicate(true)
	if not attest_check.button_pressed:
		consent["adult"] = false
	if String(consent.get("player", "")).strip_edges() == "":
		consent["player"] = String(choices.get("player", "")).strip_edges()
	var err := pipeline.begin(consent)
	if err != OK:
		_status(pipeline.last_error, ThemeBuilder.DANGER)
	_refresh()
	return err


## The player withdrew: the photo and every result are deleted and a stored consent is no longer offered.
func withdraw() -> void:
	_drop_job()
	_stored = {}
	message.emit("Consent withdrawn: the photo and its results are deleted.", &"info")
	consent_withdrawn.emit()
	_refresh()


func _drop_job() -> void:
	pipeline.discard("withdrawn")
	review.show_result(null, {}, "")
	photo_rect.texture = null
	_set_chosen(false)


func open_camera() -> PhotoCameraDialog:
	if not pipeline.has_consent():
		return null
	camera_dialog = PhotoCameraDialog.new()
	camera_dialog.source_factory = camera_factory
	camera_dialog.photo_taken.connect(func(img: Image) -> void: set_photo(img, true))
	add_child(camera_dialog)
	camera_dialog.open()
	return camera_dialog


func open_file_chooser() -> FileDialog:
	if not pipeline.has_consent():
		return null
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.filters = PackedStringArray(["*.jpg, *.jpeg, *.png, *.webp ; Photos"])
	fd.title = "Choose the player's photo"
	fd.file_selected.connect(func(path: String) -> void: choose_file(path))
	fd.visibility_changed.connect(func() -> void:
		if not fd.visible:
			fd.queue_free())
	add_child(fd)
	fd.popup_centered_ratio(0.7)
	return fd


func choose_file(path: String) -> Error:
	var r := PhotoCapture.load_photo_file(path)
	if not r["ok"]:
		_status(String(r["error"]), ThemeBuilder.DANGER)
		return ERR_INVALID_DATA
	return set_photo(r["image"], false)


func set_photo(img: Image, square: bool) -> Error:
	var err := pipeline.set_photo(img, square)
	if err != OK:
		_status(pipeline.last_error, ThemeBuilder.DANGER)
	else:
		photo_rect.texture = ImageTexture.create_from_image(pipeline.photo)
		_status("", ThemeBuilder.TEXT_DIM)
	_inputs_changed()
	return err


## The free model list (no photo or choice goes with it); the priced ones the key may use fill the model picker.
func load_models() -> void:
	_models_state = &"loading"
	_refresh()
	var r: Dictionary = await pipeline.refresh_models()
	model_option.clear()
	for id in pipeline.available_models():
		model_option.add_item("%s — about %s  (%s)" % [PortraitCatalog.label(id),
			PortraitCatalog.format_usd(PortraitCatalog.estimate_cost_usd(id, PortraitCatalog.DEFAULT_SIZE)), PortraitCatalog.MODELS[id]["note"]])
		model_option.set_item_metadata(model_option.item_count - 1, id)
	_models_state = &"ready" if r.get("ok", false) else &"failed"
	_fill_sizes()
	_refresh()


func selected_model() -> String:
	return str(model_option.get_item_metadata(model_option.selected)) if model_option.selected >= 0 else ""


func selected_size() -> String:
	return size_option.get_item_text(size_option.selected) if size_option.selected >= 0 else PortraitCatalog.DEFAULT_SIZE


func estimate() -> float:
	return PortraitCatalog.estimate_cost_usd(selected_model(), selected_size())


func select_model(id: String) -> void:
	for i in model_option.item_count:
		if str(model_option.get_item_metadata(i)) == id:
			model_option.select(i)
	_fill_sizes()
	_price_changed()


## The DM's approval of the next paid call at the shown price.
func approve(on: bool) -> void:
	approve_check.set_pressed_no_signal(on)
	_inputs_changed()


## The paid call; refused (with the reason shown) unless every gate is open.
func generate() -> Error:
	var req := {"model": selected_model(), "size": selected_size(),
		"confirmed_cost_usd": estimate() if approve_check.button_pressed else -1.0, "choices": prompt_choices()}
	var err := pipeline.start(req)
	if err != OK:
		_status(pipeline.last_error, ThemeBuilder.DANGER, true)
		_refresh()
		return err
	_started_ms = Time.get_ticks_msec()
	_tick.start()
	_set_chosen(false)
	_refresh()
	return OK


func prompt_choices() -> Dictionary:
	var c := choices.duplicate()
	c["style"] = PortraitPrompts.STYLES[maxi(0, style_option.selected)]
	c["extra"] = PortraitPrompts.clean_extra(extra_edit.text)
	return c


func use_token() -> void:
	if pipeline.keyed == null:
		return
	_set_chosen(true)
	message.emit("AI token chosen.", &"success")


func discard_result() -> void:
	pipeline.clear_result()
	review.show_result(null, {}, "")
	_set_chosen(false)
	_refresh()


func token_image() -> Image:
	return pipeline.token_image() if chosen else null


func portrait_image() -> Image:
	return pipeline.portrait_image() if chosen else null


## The record's "portrait" entry for the chosen token ([param token]: its file): the model and style that made it, the
## job's spending and the consent.
func portrait_meta(token: String = "") -> Dictionary:
	var made := pipeline.result_info
	var spent := float(pipeline.job.get("spent_usd", 0.0))
	return PortraitFiles.meta(String(made.get("model", selected_model())), String(made.get("style", prompt_choices()["style"])), spent,
		pipeline.job.get("consent", {}), token)


## The files are written: the photo and the results go, the job stays as a record.
func finish_accept() -> void:
	_committed = true
	pipeline.finish_accept()


func _build_consent(parent: Control) -> void:
	var box := _section(parent, "1  Consent")
	key_label = SheetUI.dim("", 300)
	box.add_child(key_label)
	retry_button = Button.new()
	retry_button.text = "↻ Check the models again"
	retry_button.focus_mode = Control.FOCUS_NONE
	retry_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	retry_button.pressed.connect(func() -> void: load_models())
	box.add_child(retry_button)
	attest_check = CheckBox.new()
	attest_check.text = PortraitConsent.ATTESTATION
	attest_check.focus_mode = Control.FOCUS_NONE
	attest_check.toggled.connect(func(on: bool) -> void: attest(on))
	box.add_child(attest_check)
	reuse_button = Button.new()
	reuse_button.focus_mode = Control.FOCUS_NONE
	reuse_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	reuse_button.tooltip_text = "The player agreed to this text before, for this character's earlier AI token"
	reuse_button.pressed.connect(func() -> void: use_stored_consent())
	box.add_child(reuse_button)
	var row := SheetUI.hbox(box, 8)
	consent_button = Button.new()
	consent_button.text = "Show the player the consent screen…"
	consent_button.focus_mode = Control.FOCUS_NONE
	consent_button.pressed.connect(func() -> void: open_consent())
	row.add_child(consent_button)
	withdraw_button = Button.new()
	withdraw_button.text = "Withdraw"
	withdraw_button.focus_mode = Control.FOCUS_NONE
	withdraw_button.tooltip_text = "The player withdraws: the photo and every result are deleted now"
	withdraw_button.pressed.connect(withdraw)
	row.add_child(withdraw_button)
	consent_label = SheetUI.dim("", 300)
	box.add_child(consent_label)


func _build_photo(parent: Control) -> void:
	photo_box = _section(parent, "2  Photo")
	var row := SheetUI.hbox(photo_box, 10)
	var buttons := SheetUI.vbox(row, 6)
	webcam_button = Button.new()
	webcam_button.text = "📷 Webcam…"
	webcam_button.focus_mode = Control.FOCUS_NONE
	webcam_button.pressed.connect(func() -> void: open_camera())
	buttons.add_child(webcam_button)
	file_button = Button.new()
	file_button.text = "🖼 Choose a photo…"
	file_button.focus_mode = Control.FOCUS_NONE
	file_button.pressed.connect(func() -> void: open_file_chooser())
	buttons.add_child(file_button)
	photo_rect = TextureRect.new()
	photo_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	photo_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	photo_rect.custom_minimum_size = Vector2(110, 110)
	row.add_child(photo_rect)
	photo_box.add_child(SheetUI.dim("Head and shoulders, good light. Kept at most 1024 px; no EXIF or location goes anywhere.", 300))


func _build_request(parent: Control) -> void:
	request_box = _section(parent, "3  Request")
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 6)
	request_box.add_child(grid)
	grid.add_child(SheetUI.dim("Style"))
	style_option = OptionButton.new()
	for s in PortraitPrompts.STYLES:
		style_option.add_item(PortraitPrompts.STYLE_LABELS[s])
	style_option.item_selected.connect(func(i: int) -> void:
		style_option.tooltip_text = PortraitPrompts.STYLE_HINTS[PortraitPrompts.STYLES[i]]
		_inputs_changed())
	style_option.tooltip_text = PortraitPrompts.STYLE_HINTS[PortraitPrompts.DEFAULT_STYLE]
	grid.add_child(style_option)
	grid.add_child(SheetUI.dim("Wishes"))
	extra_edit = LineEdit.new()
	extra_edit.max_length = PortraitPrompts.MAX_EXTRA
	extra_edit.placeholder_text = "e.g. freckles, a red scarf (≤200 characters)"
	extra_edit.text_changed.connect(func(_t: String) -> void: _inputs_changed())
	grid.add_child(extra_edit)
	grid.add_child(SheetUI.dim("Model"))
	model_option = OptionButton.new()
	model_option.custom_minimum_size = Vector2(290, 0)
	model_option.fit_to_longest_item = false
	model_option.clip_text = true
	model_option.item_selected.connect(func(_i: int) -> void:
		_fill_sizes()
		_price_changed())
	grid.add_child(model_option)
	grid.add_child(SheetUI.dim("Size"))
	size_option = OptionButton.new()
	size_option.item_selected.connect(func(_i: int) -> void: _price_changed())
	grid.add_child(size_option)
	likeness_label = Label.new()
	likeness_label.add_theme_color_override("font_color", ThemeBuilder.WARN)
	likeness_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	likeness_label.custom_minimum_size = Vector2(350, 0)
	request_box.add_child(likeness_label)
	price_label = Label.new()
	price_label.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	request_box.add_child(price_label)
	var brow := SheetUI.hbox(request_box, 8)
	budget_label = SheetUI.dim("")
	brow.add_child(budget_label)
	brow.add_child(SheetUI.dim("· cap $"))
	cap_spin = SpinBox.new()
	cap_spin.min_value = 0.0
	cap_spin.max_value = PortraitBudget.MAX_CAP_USD
	cap_spin.step = 0.01
	cap_spin.custom_arrow_step = 0.5
	cap_spin.custom_minimum_size = Vector2(90, 0)
	cap_spin.tooltip_text = "This session's spending limit on AI tokens (also set a spend cap in AI Studio)"
	cap_spin.value_changed.connect(_on_cap_changed)
	brow.add_child(cap_spin)
	approve_check = CheckBox.new()
	approve_check.focus_mode = Control.FOCUS_NONE
	approve_check.toggled.connect(func(_on: bool) -> void: _inputs_changed())
	request_box.add_child(approve_check)
	generate_button = Button.new()
	generate_button.theme_type_variation = &"AccentButton"
	generate_button.focus_mode = Control.FOCUS_NONE
	generate_button.pressed.connect(func() -> void: generate())
	request_box.add_child(generate_button)
	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size = Vector2(350, 0)
	request_box.add_child(status_label)
	var toggle := Button.new()
	toggle.text = "Show what is sent"
	toggle.flat = true
	toggle.toggle_mode = true
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.toggled.connect(func(on: bool) -> void:
		prompt_label.visible = on
		_refresh())
	request_box.add_child(toggle)
	prompt_label = SheetUI.dim("", 350)
	prompt_label.visible = false
	request_box.add_child(prompt_label)


## A scrolling column of sections [param width] px wide.
func _column(width: float) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(width, 0)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)
	var col := SheetUI.vbox(scroll, 10)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return col


func _section(parent: Control, title: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"InsetPanel"
	parent.add_child(panel)
	var box := SheetUI.vbox(panel, 6)
	var head := Label.new()
	head.text = title
	head.theme_type_variation = &"HeaderLabel"
	box.add_child(head)
	return box


func _fill_sizes() -> void:
	var keep := selected_size()
	size_option.clear()
	for s in PortraitCatalog.sizes_for(selected_model()):
		size_option.add_item(s)
		if s == keep:
			size_option.select(size_option.item_count - 1)


## Another price: the approval is cleared.
func _price_changed() -> void:
	approve_check.set_pressed_no_signal(false)
	_inputs_changed()


func _on_cap_changed(v: float) -> void:
	PortraitBudget.set_cap(v)
	var s := get_node_or_null(^"/root/Session")
	if s != null:
		s.call("set_setting", PortraitBudget.SETTING, PortraitBudget.cap_usd)
	_inputs_changed()


## A refusal of the earlier inputs no longer applies.
func _inputs_changed() -> void:
	if _refusal:
		_status("", ThemeBuilder.TEXT_DIM)
	_refresh()


func _on_generated(r: Dictionary) -> void:
	_tick.stop()
	approve_check.set_pressed_no_signal(false) # every call is approved on its own (D12)
	var spent := PortraitCatalog.format_usd(float(r.get("cost_usd", 0.0)))
	if r.get("ok", false):
		review.show_result(pipeline.raw, pipeline.previews, String(r.get("warning", "")))
		_status("Done (%s). Review the token on the right; another try needs your approval again." % spent, ThemeBuilder.OK)
	else:
		if pipeline.raw != null:
			review.show_result(pipeline.raw, {}, String(r.get("error", "")))
		var billed := {"no": "Not billed.", "maybe": "It may have been billed (%s counted)." % spent, "yes": "Billed: %s." % spent}
		_status("%s %s Another try needs your approval." % [String(r.get("error", "")), billed.get(String(r.get("billed", "no")), "")],
			ThemeBuilder.DANGER)
	_refresh()


func _on_tick() -> void:
	if pipeline.is_busy():
		_status("Generating… %d s (usually 10-60 s)" % roundi((Time.get_ticks_msec() - _started_ms) / 1000.0), ThemeBuilder.TEXT_DIM)


func _set_chosen(on: bool) -> void:
	if chosen == on:
		review.set_used(on)
		return
	chosen = on
	review.set_used(on)
	token_chosen.emit(on)


func _status(text: String, color: Color, refusal: bool = false) -> void:
	status_label.text = text
	status_label.add_theme_color_override("font_color", color)
	_refusal = refusal and text != ""


func _refresh() -> void:
	if key_label == null:
		return
	var block := blocker()
	key_label.text = block if block != "" else "Gemini API key: set (GEMINI_API_KEY) · %d image model%s for your key" % [
		model_option.item_count, "" if model_option.item_count == 1 else "s"]
	key_label.add_theme_color_override("font_color", ThemeBuilder.WARN if block != "" else ThemeBuilder.TEXT_DIM)
	retry_button.visible = _models_state == &"failed"
	var consented := pipeline.has_consent()
	attest_check.disabled = block != "" and not consented
	reuse_button.visible = not _stored.is_empty() and not consented
	reuse_button.disabled = block != ""
	var who := String(_stored.get("player", "")).strip_edges()
	reuse_button.text = "Use %s's consent of %s" % [who if who != "" else "the player", str(_stored.get("at", "")).left(10)]
	consent_button.disabled = block != "" or not attest_check.button_pressed or consented
	withdraw_button.visible = consented or not _stored.is_empty()
	if consented:
		var c: Dictionary = pipeline.job.get("consent", {})
		consent_label.text = "✓ The player agreed (%s, text version %d, %s)." % ["English and Slovenian" if c.get("lang") == PortraitConsent.BOTH
			else str(c.get("lang", "")), int(c.get("text_version", 0)), str(c.get("at", "")).left(10)]
		consent_label.add_theme_color_override("font_color", ThemeBuilder.OK)
	else:
		if not _stored.is_empty():
			consent_label.text = "%s agreed to this text before: use that consent, or show the consent screen again." % (
				who if who != "" else "The player")
		elif not attest_check.button_pressed:
			consent_label.text = PortraitConsent.MINOR_NOTE
		else:
			consent_label.text = "Next: the player reads and accepts the consent screen."
		consent_label.add_theme_color_override("font_color", ThemeBuilder.TEXT_DIM)
	SheetUI.set_inputs_enabled(photo_box, consented)
	webcam_button.disabled = not consented
	file_button.disabled = not consented
	var can_send := consented and pipeline.has_photo()
	SheetUI.set_inputs_enabled(request_box, can_send)
	var species := String(choices.get("species", ""))
	likeness_label.text = "This species has a non-human head: only eye and hair colour, expression, glasses and build carry over." \
		if PortraitPrompts.likeness_limited(species) else ""
	var cost := estimate()
	price_label.text = "%s · %s · about %s per image" % [PortraitCatalog.label(selected_model()), selected_size(),
		PortraitCatalog.format_usd(cost)] if selected_model() != "" else "No model yet."
	budget_label.text = PortraitBudget.text()
	approve_check.text = "I approve this paid call: about %s" % PortraitCatalog.format_usd(cost)
	var why := pipeline.check({"model": selected_model(), "size": selected_size(), "confirmed_cost_usd": cost, "choices": prompt_choices()})
	approve_check.disabled = not can_send or pipeline.is_busy() or cost < 0.0
	generate_button.text = "✨ Generate (%s)" % PortraitCatalog.format_usd(cost) if cost >= 0.0 else "✨ Generate"
	generate_button.disabled = why != "" or not approve_check.button_pressed
	generate_button.tooltip_text = why if why != "" else ("" if approve_check.button_pressed else "Tick the approval first")
	if can_send and why != "" and not pipeline.is_busy():
		_status(why, ThemeBuilder.WARN, true) # the current reason, never an older one
	prompt_label.text = PortraitPrompts.build(prompt_choices()) + "\n+ the photo (JPEG, %s)" % (
		"%d×%d" % [pipeline.photo.get_width(), pipeline.photo.get_height()] if pipeline.photo != null else "none yet")
