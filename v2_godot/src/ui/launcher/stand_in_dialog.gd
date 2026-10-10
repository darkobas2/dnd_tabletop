class_name StandInDialog
extends AcceptDialog

## An AI stand-in map for a campaign encounter (ROADMAP B4, decision D38): the DM's description and the size in squares,
## an optional photo of the DM's own sketch as the layout, the request with its price, the session budget and the DM's
## approval of each paid call, then the pictures with the grid drawn over them (StandInReview) and "Use this map", which
## saves one into the encounter folder with its grid. The pictures stay with the encounter's job.

signal message(text: String, kind: StringName)
## The map is in the encounter folder now.
signal map_saved(file: String, path: String)
## "🎬 Animate…" on a saved map.
signal animate_requested(map_path: String)

const MAX_SIZE := Vector2i(1320, 800)
const DEFAULT_SQUARES := Vector2i(30, 20)

var pipeline: StandInPipeline
var campaign: Dictionary = {}
var encounter: Dictionary = {}

var description_edit: TextEdit
var fill_btn: MenuButton
var style_option: OptionButton
var cols_spin: SpinBox
var rows_spin: SpinBox
var plan_label: Label
var sketch_btn: Button
var rotate_left_btn: Button
var rotate_right_btn: Button
var clear_layout_btn: Button
var layout_rect: TextureRect
var own_check: CheckBox
var layout_label: Label
var key_label: Label
var retry_btn: Button
var choice_option: OptionButton
var price_label: Label
var detail_label: Label
var budget_label: Label
var cap_spin: SpinBox
var approve_check: CheckBox
var generate_btn: Button
var status_label: Label
var prompt_label: Label
var review: StandInReview

## "", "loading", "ready" or "failed": the live model list.
var _models_state := &""
## The status shows a refusal of the inputs as they were (cleared when one changes).
var _refusal := false
var _tick: Timer
var _started_ms := 0
var _saved_path := ""
var _filling := false
var _place_scroll: ScrollContainer


func _init() -> void:
	title = "✨ AI map"
	ok_button_text = "Close"
	exclusive = true
	wrap_controls = false
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 12)
	add_child(body)
	var place := _column(body, 360)
	_place_scroll = place.get_parent() as ScrollContainer
	_build_place(place)
	_build_request(_column(body, 330))
	review = StandInReview.new()
	review.result_selected.connect(func(i: int) -> void:
		pipeline.review(i)
		_refresh())
	review.grid_use_chosen.connect(func(use: String) -> void:
		pipeline.set_grid_use(use)
		review.show_current(pipeline.current, true))
	review.layout_pressed.connect(func() -> void: use_as_layout())
	review.discard_pressed.connect(discard_current)
	review.use_pressed.connect(func() -> void: use_map())
	review.animate_pressed.connect(func() -> void:
		if _saved_path != "":
			animate_requested.emit(_saved_path))
	body.add_child(review)
	_tick = Timer.new()
	_tick.wait_time = 1.0
	_tick.timeout.connect(_on_tick)
	add_child(_tick)
	visibility_changed.connect(func() -> void:
		if not visible and pipeline != null:
			pipeline.remember(current_inputs()))


func _ready() -> void:
	var s := get_node_or_null(^"/root/Session")
	if s != null:
		PortraitBudget.set_cap(float(s.call("get_setting", PortraitBudget.SETTING, PortraitBudget.DEFAULT_CAP_USD)))
	cap_spin.set_value_no_signal(PortraitBudget.cap_usd)
	_refresh()


func _exit_tree() -> void:
	if pipeline == null:
		return
	for c: Array in [[pipeline.generated, _on_generated], [pipeline.reviewed, _on_reviewed], [pipeline.state_changed, _on_state]]:
		if (c[0] as Signal).is_connected(c[1]):
			(c[0] as Signal).disconnect(c[1])


## [param p_pipeline] already opened for [param p_encounter] (StandInPipeline.open_for); the inputs of its last call come
## back, else the encounter's title and notes.
func setup(p_pipeline: StandInPipeline, p_campaign: Dictionary, p_encounter: Dictionary) -> void:
	pipeline = p_pipeline
	campaign = p_campaign
	encounter = p_encounter
	title = "✨ AI map for %s" % encounter.get("title", "the encounter")
	pipeline.generated.connect(_on_generated)
	pipeline.reviewed.connect(_on_reviewed)
	pipeline.state_changed.connect(_on_state)
	var data := _data()
	var last := pipeline.inputs()
	_filling = true
	description_edit.text = String(last.get("description", StandInPrompts.description_from(str(encounter.get("title", "")), data)))
	style_option.select(maxi(0, StandInPrompts.STYLES.find(String(last.get("style", StandInPrompts.DEFAULT_STYLE)))))
	cols_spin.set_value_no_signal(int(last.get("cols", DEFAULT_SQUARES.x)))
	rows_spin.set_value_no_signal(int(last.get("rows", DEFAULT_SQUARES.y)))
	_filling = false
	_fill_menu(data)
	review.set_main_map(_main_map())
	_show_results()
	_show_layout()
	if not pipeline.current.is_empty():
		review.show_current(pipeline.current, true)
	elif not pipeline.results().is_empty():
		pipeline.review(pipeline.results().size() - 1)
	if pipeline.is_busy():
		_started_ms = Time.get_ticks_msec()
		_tick.start()
	if not pipeline.models.is_empty():
		_models_state = &"ready"
		_fill_choices()
	elif GeminiHttp.has_api_key():
		load_models()
	_refresh()


## Opens the dialog sized to the window.
func popup_fit() -> void:
	var view := get_tree().root.get_visible_rect().size
	popup_centered(Vector2i(mini(MAX_SIZE.x, int(view.x) - 40), mini(MAX_SIZE.y, int(view.y) - 30)))


func current_inputs() -> Dictionary:
	return {"description": description_edit.text, "style": StandInPrompts.STYLES[maxi(0, style_option.selected)],
		"cols": int(cols_spin.value), "rows": int(rows_spin.value), "model": selected_model(), "size": selected_size()}


func current_plan() -> Dictionary:
	return StandInGrid.plan(int(cols_spin.value), int(rows_spin.value))


## The free model list (nothing of the encounter goes with it); the priced choices the key may use fill the picker.
func load_models() -> void:
	_models_state = &"loading"
	_refresh()
	var r: Dictionary = await pipeline.refresh_models()
	if not is_inside_tree():
		return
	_models_state = &"ready" if r.get("ok", false) else &"failed"
	_fill_choices()
	_refresh()


func selected_model() -> String:
	return String(_choice().get("model", ""))


func selected_size() -> String:
	return String(_choice().get("size", ""))


func estimate() -> float:
	return pipeline.estimate(selected_model(), selected_size()) if pipeline != null else -1.0


func select_choice(model: String, pic_size: String) -> void:
	for i in choice_option.item_count:
		var c: Dictionary = choice_option.get_item_metadata(i)
		if c["model"] == model and c["size"] == pic_size:
			choice_option.select(i)
	_price_changed()


## The DM's approval of the next paid call at the shown price.
func approve(on: bool) -> void:
	approve_check.set_pressed_no_signal(on)
	_inputs_changed()


## Why no AI map can be made now ("" = it can): nowhere to keep it, no API key, the model list not (yet) there.
func blocker() -> String:
	var keep := CampaignStore.writable_error()
	if keep != "":
		return "The map could not be kept: " + keep
	if not GeminiHttp.has_api_key():
		return GeminiHttp.NO_KEY_MESSAGE
	match _models_state:
		&"ready":
			return "" if choice_option.item_count > 0 else "None of the image models this app can price is available for your key."
		&"failed":
			return pipeline.models_error if pipeline.models_error != "" else "The model list could not be read."
	return "Checking which image models your key can use…"


## The paid call; refused (with the reason shown) unless every gate is open.
func generate() -> Error:
	var req := current_inputs()
	req["confirmed_cost_usd"] = estimate() if approve_check.button_pressed else -1.0
	var err := pipeline.start(req)
	if err != OK:
		_status(pipeline.last_error, ThemeBuilder.DANGER, true)
		_refresh()
		return err
	_started_ms = Time.get_ticks_msec()
	_tick.start()
	_refresh()
	return OK


func open_sketch_chooser() -> FileDialog:
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.use_native_dialog = false
	fd.filters = PackedStringArray(["*.jpg, *.jpeg, *.png, *.webp ; Photos and pictures"])
	fd.title = "A photo of your own sketch of the map"
	fd.file_selected.connect(func(path: String) -> void: choose_sketch(path))
	fd.visibility_changed.connect(func() -> void:
		if not fd.visible:
			fd.queue_free())
	add_child(fd)
	fd.popup_centered_ratio(0.7)
	return fd


## Reads a photo of the DM's sketch (turned upright by its EXIF orientation) as the layout.
func choose_sketch(path: String) -> Error:
	var r := PhotoCapture.load_photo_file(path)
	if not r["ok"]:
		_status(String(r["error"]), ThemeBuilder.DANGER, true)
		return ERR_INVALID_DATA
	var err := pipeline.set_sketch(r["image"], path)
	if err != OK:
		_status(pipeline.last_error, ThemeBuilder.DANGER, true)
		return err
	_show_layout()
	_price_changed()
	_reveal(own_check)
	return OK


func use_as_layout() -> Error:
	if pipeline.current.is_empty():
		return ERR_DOES_NOT_EXIST
	var n := int(pipeline.current["index"]) + 1
	var err := pipeline.use_result_as_layout(n - 1)
	if err != OK:
		_status(pipeline.last_error, ThemeBuilder.DANGER, true)
		return err
	_show_layout()
	_price_changed()
	message.emit("Picture %d is the layout of the next call: pick a final size to finish it, or change the description." % n, &"info")
	return OK


func clear_layout() -> void:
	pipeline.clear_layout()
	_show_layout()
	_price_changed()


## Saves the picture under review into the encounter with its grid (the review is locked until it is written).
func use_map() -> Dictionary:
	review.use_btn.disabled = true
	var res: Dictionary = await pipeline.accept(str(campaign.get("code", "")), review.replace_check.visible and review.replace_check.button_pressed)
	if not is_inside_tree():
		return res
	if not res.get("ok", false):
		_status("Not saved: " + str(res.get("error", "")), ThemeBuilder.DANGER)
		message.emit("AI map not saved: " + str(res.get("error", "")), &"error")
		_refresh()
		return res
	encounter = pipeline.encounter
	_saved_path = str(res["path"])
	review.set_main_map(_main_map())
	var cal: Dictionary = res["cal"]
	review.show_saved("✔ Saved as %s: %d × %d squares, %s. %s\nWalls: open it on the table, then ⋯ → Suggest walls…" % [res["file"],
		int(cal["cols"]), int(cal["rows"]), "aligned to the lines in the picture" if res.get("use") == StandInGrid.USE_DRAWN
		else "exact grid", ("It is this encounter's map; %s is a variant now." % res["replaced"] if str(res.get("replaced", "")) != ""
		else "It is this encounter's map.") if res.get("main", false) else "It is a variant of this encounter's map."])
	_status("", ThemeBuilder.TEXT_DIM)
	map_saved.emit(str(res["file"]), _saved_path)
	message.emit("%s saved to %s" % [res["file"], encounter.get("title", "the encounter")], &"success")
	_refresh()
	return res


func discard_current() -> void:
	if pipeline.current.is_empty() or pipeline.is_saving():
		return
	var i := int(pipeline.current["index"])
	pipeline.discard_result(i)
	_show_results()
	if not pipeline.results().is_empty():
		pipeline.review(mini(i, pipeline.results().size() - 1))
	else:
		review.show_current({}, false)
	_refresh()


static func _button(parent: Control, text: String, tip: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _build_place(col: VBoxContainer) -> void:
	var box := _section(col, "1  The place")
	var head := SheetUI.hbox(box, 6)
	var hint := SheetUI.dim("Your own words: what is there, its size, light and mood. They go to Google with the request.", 240)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(hint)
	fill_btn = MenuButton.new()
	fill_btn.text = "Fill from ▾"
	fill_btn.flat = false
	fill_btn.focus_mode = Control.FOCUS_NONE
	fill_btn.tooltip_text = "Start from the encounter's notes or a read-aloud text"
	fill_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	fill_btn.get_popup().id_pressed.connect(_on_fill)
	head.add_child(fill_btn)
	description_edit = TextEdit.new()
	description_edit.custom_minimum_size = Vector2(0, 150)
	description_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	description_edit.placeholder_text = "e.g. A goblin cave: a stream runs out of the entrance past thick bushes; inside, a tunnel opens into a cavern with a rope bridge."
	description_edit.text_changed.connect(func() -> void:
		if not _filling:
			_inputs_changed())
	box.add_child(description_edit)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 6)
	box.add_child(grid)
	grid.add_child(SheetUI.dim("Style"))
	style_option = OptionButton.new()
	for s in StandInPrompts.STYLES:
		style_option.add_item(StandInPrompts.STYLE_LABELS[s])
	style_option.item_selected.connect(func(_i: int) -> void: _inputs_changed())
	grid.add_child(style_option)
	grid.add_child(SheetUI.dim("Size"))
	var size_row := SheetUI.hbox(grid, 4)
	cols_spin = _squares_spin("Squares across")
	size_row.add_child(cols_spin)
	size_row.add_child(SheetUI.dim("×"))
	rows_spin = _squares_spin("Squares down")
	size_row.add_child(rows_spin)
	size_row.add_child(SheetUI.dim("squares"))
	plan_label = SheetUI.dim("", 330)
	box.add_child(plan_label)
	var sk := _section(col, "2  Layout sketch (optional)")
	sk.add_child(SheetUI.dim("A photo of your own sketch on paper: rooms, paths, water. The map follows its layout.", 330))
	var row := SheetUI.hbox(sk, 6)
	sketch_btn = _button(row, "🖼 Choose a photo…", "A photo or scan of your own sketch (JPEG, PNG or WebP)", func() -> void: open_sketch_chooser())
	rotate_left_btn = _button(row, "⟲", "Turn the sketch a quarter to the left", func() -> void: _rotate(false))
	rotate_right_btn = _button(row, "⟳", "Turn the sketch a quarter to the right", func() -> void: _rotate(true))
	clear_layout_btn = _button(row, "✕", "Send no layout picture", clear_layout)
	own_check = CheckBox.new()
	own_check.text = "This is my own sketch (or a map I may share)"
	own_check.focus_mode = Control.FOCUS_NONE
	own_check.tooltip_text = "Pages and maps from books or map packs you bought are never sent to Google"
	own_check.toggled.connect(func(on: bool) -> void:
		pipeline.confirm_own(on)
		_inputs_changed())
	sk.add_child(own_check)
	layout_rect = TextureRect.new()
	layout_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	layout_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	layout_rect.custom_minimum_size = Vector2(0, 120)
	sk.add_child(layout_rect)
	layout_label = SheetUI.dim("", 330)
	sk.add_child(layout_label)


func _build_request(col: VBoxContainer) -> void:
	var box := _section(col, "3  Request")
	key_label = SheetUI.dim("", 300)
	box.add_child(key_label)
	retry_btn = _button(box, "↻ Check the models again", "Ask Google's free model list again", func() -> void: load_models())
	retry_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	choice_option = OptionButton.new()
	choice_option.fit_to_longest_item = false
	choice_option.clip_text = true
	choice_option.custom_minimum_size = Vector2(290, 0)
	choice_option.tooltip_text = "Drafts (1K) show the layout cheaply; a final at 2K or 4K is the map for the table"
	choice_option.item_selected.connect(func(_i: int) -> void: _price_changed())
	box.add_child(choice_option)
	price_label = Label.new()
	price_label.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	price_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	price_label.custom_minimum_size = Vector2(300, 0)
	box.add_child(price_label)
	detail_label = SheetUI.dim("", 300)
	box.add_child(detail_label)
	var brow := SheetUI.hbox(box, 6)
	budget_label = SheetUI.dim("")
	brow.add_child(budget_label)
	brow.add_child(SheetUI.dim("· cap $"))
	cap_spin = SpinBox.new()
	cap_spin.min_value = 0.0
	cap_spin.max_value = PortraitBudget.MAX_CAP_USD
	cap_spin.step = 0.01
	cap_spin.custom_arrow_step = 0.5
	cap_spin.custom_minimum_size = Vector2(84, 0)
	cap_spin.tooltip_text = "This session's spending limit on AI pictures, tokens and maps alike (also set a spend cap in AI Studio)"
	cap_spin.value_changed.connect(_on_cap_changed)
	brow.add_child(cap_spin)
	approve_check = CheckBox.new()
	approve_check.focus_mode = Control.FOCUS_NONE
	approve_check.toggled.connect(func(_on: bool) -> void: _inputs_changed())
	box.add_child(approve_check)
	generate_btn = _button(box, "✨ Generate", "", func() -> void: generate())
	generate_btn.theme_type_variation = &"AccentButton"
	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size = Vector2(300, 0)
	box.add_child(status_label)
	var toggle := Button.new()
	toggle.text = "Show what is sent"
	toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	toggle.flat = true
	toggle.toggle_mode = true
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.toggled.connect(func(on: bool) -> void:
		prompt_label.visible = on
		_refresh())
	box.add_child(toggle)
	prompt_label = SheetUI.dim("", 300)
	prompt_label.visible = false
	box.add_child(prompt_label)


func _column(parent: Control, width: float) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(width, 0)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(scroll)
	var col := SheetUI.vbox(scroll, 10)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return col


func _section(parent: Control, text: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"InsetPanel"
	parent.add_child(panel)
	var box := SheetUI.vbox(panel, 6)
	SheetUI.header(box, text)
	return box


func _squares_spin(tip: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = StandInGrid.MIN_SQUARES
	s.max_value = StandInGrid.MAX_SQUARES
	s.step = 1
	s.custom_minimum_size = Vector2(76, 0)
	s.tooltip_text = tip
	s.value_changed.connect(func(_v: float) -> void:
		if not _filling:
			_inputs_changed())
	return s


func _data() -> Dictionary:
	return encounter.get("data", {}) if encounter.get("data") is Dictionary else {}


## The encounter's map file ("" = none on disk).
func _main_map() -> String:
	var file := Coerce.to_str(_data().get("map"), "")
	return file if file != "" and FileAccess.file_exists(str(encounter.get("path", "")).path_join(file)) else ""


func _choice() -> Dictionary:
	var c: Variant = choice_option.get_item_metadata(choice_option.selected) if choice_option.selected >= 0 else null
	return c if c is Dictionary else {}


func _fill_menu(data: Dictionary) -> void:
	var pm := fill_btn.get_popup()
	pm.clear()
	pm.add_item("The title and notes", 0)
	var notes := Coerce.to_str(data.get("notes"), "").strip_edges()
	pm.set_item_disabled(pm.get_item_index(0), notes == "")
	var texts: Array = data["read_aloud"] if typeof(data.get("read_aloud")) == TYPE_ARRAY else []
	for i in texts.size():
		if typeof(texts[i]) == TYPE_DICTIONARY:
			pm.add_item("📖 " + Coerce.to_str((texts[i] as Dictionary).get("title"), "Read-aloud %d" % (i + 1)).left(40), 100 + i)
	fill_btn.disabled = notes == "" and texts.is_empty()


func _on_fill(id: int) -> void:
	var data := _data()
	if id == 0:
		description_edit.text = StandInPrompts.description_from(str(encounter.get("title", "")), {"notes": data.get("notes")})
	else:
		var texts: Array = data["read_aloud"] if typeof(data.get("read_aloud")) == TYPE_ARRAY else []
		var i := id - 100
		if i >= 0 and i < texts.size() and typeof(texts[i]) == TYPE_DICTIONARY:
			description_edit.text = StandInPrompts.clean_description(Coerce.to_str((texts[i] as Dictionary).get("text"), ""))
	_inputs_changed()


func _fill_choices() -> void:
	var keep := _choice()
	var last := pipeline.inputs()
	if keep.is_empty() and last.has("model"):
		keep = {"model": String(last["model"]), "size": String(last.get("size", ""))}
	choice_option.clear()
	for c in pipeline.available_choices():
		choice_option.add_item(StandInCatalog.label(String(c.model), String(c.size)))
		choice_option.set_item_metadata(choice_option.item_count - 1, c)
	var pick := 0 if choice_option.item_count > 0 else -1 # the cheapest first: a draft
	for i in choice_option.item_count:
		var c: Dictionary = choice_option.get_item_metadata(i)
		if c["model"] == keep.get("model") and c["size"] == keep.get("size"):
			pick = i
	if pick >= 0:
		choice_option.select(pick)
	_price_changed()


func _show_results() -> void:
	var paths := PackedStringArray()
	for i in pipeline.results().size():
		paths.append(StandInJobs.result_path(pipeline.jobs_dir, pipeline.job, i))
	review.show_results(pipeline.results(), paths)


func _show_layout() -> void:
	var info := pipeline.layout_info() if pipeline != null else {}
	var has := pipeline != null and pipeline.has_layout()
	layout_rect.texture = ImageTexture.create_from_image(pipeline.layout) if has else null
	layout_rect.visible = has
	own_check.visible = has and info.get("kind") == StandInPrompts.LAYOUT_SKETCH
	own_check.set_pressed_no_signal(bool(info.get("own", false)))
	for b: Button in [rotate_left_btn, rotate_right_btn, clear_layout_btn]:
		b.disabled = not has
	if not has:
		layout_label.text = "No layout picture: the map is composed from your words."
	elif info.get("kind") == StandInPrompts.LAYOUT_DRAFT:
		layout_label.text = "Layout: picture %d (made here). The next call keeps its layout." % int(info.get("result", 0))
	else:
		layout_label.text = "Layout: %s, %d × %d px, re-encoded without EXIF or location." % [String(info.get("from", "your sketch")),
			pipeline.layout.get_width(), pipeline.layout.get_height()]


## Scrolls the place column to [param c] once the layout has settled.
func _reveal(c: Control) -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if is_instance_valid(c) and c.is_visible_in_tree():
		_place_scroll.ensure_control_visible(c)


func _rotate(clockwise: bool) -> void:
	if pipeline.rotate_layout(clockwise) == OK:
		_show_layout()


func _on_generated(r: Dictionary) -> void:
	_tick.stop()
	approve_check.set_pressed_no_signal(false) # every call is approved on its own
	var spent := PortraitCatalog.format_usd(float(r.get("cost_usd", 0.0)))
	if r.get("ok", false):
		_show_results()
		_status("Done (%s). Checking the grid… Another picture needs your approval again." % spent, ThemeBuilder.OK)
	else:
		var billed := {"no": "Not billed.", "maybe": "It may have been billed (%s counted)." % spent, "yes": "Billed: %s." % spent}
		_status("%s %s Another try needs your approval." % [String(r.get("error", "")), billed.get(String(r.get("billed", "no")), "")],
			ThemeBuilder.DANGER)
	_refresh()


func _on_reviewed(_index: int) -> void:
	review.show_current(pipeline.current, not pipeline.results().is_empty())
	if pipeline.current.is_empty() and pipeline.get_state() == StandInPipeline.STATE_FAILED:
		_status(pipeline.last_error, ThemeBuilder.DANGER)
	elif status_label.text.begins_with("Done"):
		_status("Done. Check the map and its grid; another picture needs your approval again.", ThemeBuilder.OK)
	_refresh()


func _on_state(s: StringName, text: String) -> void:
	if s == StandInPipeline.STATE_SAVING:
		_status(text, ThemeBuilder.TEXT_DIM)
		_refresh()
	elif s == StandInPipeline.STATE_GENERATING or (s == StandInPipeline.STATE_CHECKING and not status_label.text.begins_with("Done")):
		_status(text, ThemeBuilder.TEXT_DIM)


func _on_tick() -> void:
	if not pipeline.is_busy():
		_tick.stop()
		return
	_status("Generating… %d s (usually 10-60 s). You may close this window: the picture stays with this encounter." % roundi(
		(Time.get_ticks_msec() - _started_ms) / 1000.0), ThemeBuilder.TEXT_DIM)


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


func _inputs_changed() -> void:
	if _refusal:
		_status("", ThemeBuilder.TEXT_DIM)
	_refresh()


func _status(text: String, color: Color, refusal: bool = false) -> void:
	status_label.text = text
	status_label.add_theme_color_override("font_color", color)
	_refusal = refusal and text != ""


func _refresh() -> void:
	if pipeline == null or key_label == null:
		return
	var p := current_plan()
	var asked: Vector2i = p.asked
	var feet := pipeline.feet_per_square()
	var extra := ""
	if int(p.cols) > asked.x:
		extra = "%d more across" % (int(p.cols) - asked.x)
	elif int(p.rows) > asked.y:
		extra = "%d more down" % (int(p.rows) - asked.y)
	plan_label.text = "Gemini makes %s pictures: the map will be %d × %d squares of %d ft (%d × %d ft) with an exact grid.%s" % [
		p.aspect, p.cols, p.rows, feet, int(p.cols) * feet, int(p.rows) * feet,
		"" if extra == "" else "\nYou asked for %d × %d: %s, so the picture holds whole squares." % [asked.x, asked.y, extra]]
	var block := blocker()
	key_label.text = block if block != "" else "Gemini API key: set (GEMINI_API_KEY) · %d choice%s for your key" % [
		choice_option.item_count, "" if choice_option.item_count == 1 else "s"]
	key_label.add_theme_color_override("font_color", ThemeBuilder.WARN if block != "" else ThemeBuilder.TEXT_DIM)
	retry_btn.visible = _models_state == &"failed"
	var model := selected_model()
	var pic_size := selected_size()
	var cost := estimate()
	if model != "":
		var px := StandInGrid.expected_px(String(p.aspect), pic_size)
		var per := StandInGrid.px_per_square(p, pic_size)
		var soft := per < StandInGrid.SOFT_PX
		price_label.text = "%s · %s · about %s per picture" % [PortraitCatalog.label(model), pic_size, PortraitCatalog.format_usd(cost)]
		detail_label.text = "%d × %d px · about %d px per square%s" % [px.x, px.y, floori(per),
			"" if not soft else (" (soft on a TV: fine for a draft)" if StandInCatalog.is_draft(pic_size) else " (soft on a TV: try 4K)")]
		detail_label.add_theme_color_override("font_color", ThemeBuilder.WARN if soft and not StandInCatalog.is_draft(pic_size) else ThemeBuilder.TEXT_DIM)
	else:
		price_label.text = "No model yet."
		detail_label.text = ""
	budget_label.text = PortraitBudget.text()
	approve_check.text = "I approve this paid call: about %s" % PortraitCatalog.format_usd(cost)
	var req := current_inputs()
	req["confirmed_cost_usd"] = cost
	var why := pipeline.check(req) if block == "" else block
	approve_check.disabled = block != "" or pipeline.is_busy() or cost < 0.0
	generate_btn.text = "✨ Generate (%s)" % PortraitCatalog.format_usd(cost) if cost >= 0.0 else "✨ Generate"
	generate_btn.disabled = why != "" or not approve_check.button_pressed
	generate_btn.tooltip_text = why if why != "" else ("" if approve_check.button_pressed else "Tick the approval first")
	if why != "" and block == "" and not pipeline.is_busy() and not pipeline.is_saving():
		_status(why, ThemeBuilder.WARN, true) # the current reason, never an older one
	elif why == "" and _refusal:
		_status("", ThemeBuilder.TEXT_DIM)
	review.set_actions(not pipeline.current.is_empty(), pipeline.is_busy() or pipeline.get_state() == StandInPipeline.STATE_CHECKING,
		CampaignStore.writable_error() == "", pipeline.saved_as(int(pipeline.current.get("index", -1))), pipeline.is_saving())
	sketch_btn.disabled = pipeline.is_busy()
	prompt_label.text = pipeline.prompt_for(req) + ("\n+ the layout picture (JPEG, %d × %d, no EXIF)" % [pipeline.layout.get_width(),
		pipeline.layout.get_height()] if pipeline.has_layout() else "\n(no picture is sent)") \
		+ "\nAspect ratio %s, %s picture, \"store\": false." % [p.aspect, pic_size if pic_size != "" else "?"]
