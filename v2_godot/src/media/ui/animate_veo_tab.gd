class_name AnimateVeoTab
extends VBoxContainer
## The "Veo AI video (paid)" tab: the form above an always-visible action bar with the live cost estimate and the
## mandatory cost confirmation (cleared whenever the price changes and after every generation).

signal map_imported(path: String)
signal open_requested(path: String)

const PREFS_SECTION := "veo"
const MODELS_TTL_MS := 10 * 60 * 1000
const VIDEO_FILTER := "*.mp4, *.webm, *.mov, *.mkv, *.m4v, *.avi, *.ogv ; Video files"
const STAGE_TITLES := {
	&"preparing": "Preparing", &"submitting": "Sending to Google", &"queued": "Queued", &"generating": "Generating",
	&"downloading": "Downloading", &"checking": "Post-processing", &"processing": "Post-processing",
	&"importing": "Importing", &"seeding": "Preparing for the tabletop", &"done": "Done",
}

var pipeline: VeoPipeline
var prefs_path := "user://veo_dialog.cfg"
var prompt: VeoPromptEditor
var result_panel: VeoResultPanel

static var _models_cache := {}   # {ms, base_url, models}: shared by every dialog, the list rarely changes

var _map_path := ""
var _cols := 20
var _rows := 20              # 0 until the map's pixel size is known (set_map_size)
var _category_dir := ""
var _is_video := false
var _import_dir := ""        # last folder a clip was imported from (remembered in the prefs)
var _models: Array = []
var _models_state := &"idle"
var _models_error := ""
var _tools_state := &"idle"
var _tools_error := ""
var _confirmed_for := -1.0
var _resume_job := {}
var _frame_token := 0
var _list_client: VeoClient   # own client: stopping a generation must not cancel a model-list refresh

var _form: VBoxContainer
var _blocked: Label
var _key_label: Label
var _models_label: Label
var _retry: Button
var _tools_label: Label
var _resume_panel: PanelContainer
var _resume_label: Label
var _resume_button: Button
var _frame_rect: TextureRect
var _frame_label: Label
var _model: OptionButton
var _res: OptionButton
var _dur: OptionButton
var _hybrid: CheckBox
var _loop: CheckBox
var _cost: Label
var _confirm: CheckBox
var _generate: Button
var _cancel: Button
var _reason: Label
var _bar: ProgressBar
var _stage: Label
var _import_button: Button
var _file_dialog: FileDialog


func _init() -> void:
	add_theme_constant_override("separation", 8)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 8)
	scroll.add_child(v)
	var callout := PanelContainer.new()
	callout.theme_type_variation = &"CalloutPanel"
	callout.tooltip_text = "Google Veo turns this map into a short looping video (1-6 minutes). The result is added to the\nlibrary next to the original map. Blocked or failed generations are not billed."
	v.add_child(callout)
	callout.add_child(_label("Paid service: Google bills the account of your Gemini API key, and the map image is uploaded to Google.", &"", 400.0))
	_blocked = _label("", &"", 400.0)
	_blocked.add_theme_color_override("font_color", MediaUiTheme.WARN)
	_blocked.visible = false
	v.add_child(_blocked)
	_form = VBoxContainer.new()
	_form.add_theme_constant_override("separation", 8)
	v.add_child(_form)
	_build_status(_form)
	_build_resume(_form)
	_build_options(_form)
	prompt = VeoPromptEditor.new()
	prompt.changed.connect(_update_all)
	_form.add_child(prompt)
	add_child(HSeparator.new())
	_build_actions()
	result_panel = VeoResultPanel.new()
	result_panel.open_pressed.connect(func(p: String) -> void:
		if p != "" and FileAccess.file_exists(p):
			open_requested.emit(p))
	result_panel.import_anyway_pressed.connect(_resume.bind(true))
	result_panel.resume_pressed.connect(_resume.bind(false))
	add_child(result_panel)
	_connect_pipeline.call_deferred()


## rows may be 0 (unknown until the map is decoded): set_map_size() fills it in from the aspect.
func setup(map_path: String, cols: int, rows: int, category_dir: String, is_video: bool) -> void:
	_connect_pipeline()
	_map_path = map_path
	_cols = clampi(cols, 1, 200)
	_rows = clampi(rows, 0, 200)
	_category_dir = category_dir if category_dir != "" else map_path.get_base_dir()
	_is_video = is_video
	_confirm.set_pressed_no_signal(false)
	_confirmed_for = -1.0
	var classic := _load_prefs()
	prompt.setup(_cols, _rows, classic)
	var running := pipeline.is_busy()
	if running and String(pipeline.get_job().get("map_path", "")) == map_path:
		prompt.show_text(String(pipeline.get_job().get("prompt", "")))   # what is being generated right now
	var busy_elsewhere := running and String(pipeline.get_job().get("map_path", "")) != map_path
	_blocked.visible = is_video or busy_elsewhere
	_form.visible = not is_video
	if is_video:
		_blocked.text = "This map is already a video. Veo animates still images; use the Living map tab for weather, fog and lights."
	elif busy_elsewhere:
		_blocked.text = "Another map (%s) is being animated. Wait until it has finished." % String(pipeline.get_job().get("map_file", ""))
	if not running:
		result_panel.clear()
		_bar.value = 0.0
		_bar.visible = false
		_stage.text = ""
	var has_key := VeoClient.has_api_key()
	_key_label.text = "✓ Gemini API key set" if has_key else "✗ No API key: add yours under 🔑 API key in the launcher"
	_key_label.add_theme_color_override("font_color", MediaUiTheme.OK if has_key else MediaUiTheme.DANGER)
	_refresh_resume()
	_check_tools()
	refresh_models(false)
	_refresh_frame()
	_update_all()


## Drives the automatic prompt and the classic element defaults.
func set_analysis(coverage: Dictionary, auto_settings: Dictionary) -> void:
	var real_fire: Variant = null
	if auto_settings.has("embers"):
		real_fire = bool(auto_settings.embers)
	prompt.set_analysis(coverage, real_fire)
	_update_all()


## Resolves the rows when setup() got 0.
func set_map_size(px: Vector2i) -> void:
	if _rows <= 0 and px.x > 0 and px.y > 0:
		_rows = AdventureConfigPatch.rows_for(_cols, px)
		prompt.set_grid(_cols, _rows)


func get_grid() -> Vector2i:
	return Vector2i(_cols, _rows)


## V1's "Import generated video…": a clip from disk becomes this map's animated version, free.
func import_video_file(path: String) -> void:
	if _map_path == "" or _is_video:
		return
	_import_dir = path.get_base_dir()
	var req := {"video_path": path, "map_path": _map_path, "cols": _cols, "rows": _rows, "category_dir": _category_dir,
		"hybrid": _hybrid.button_pressed, "loop": _loop.button_pressed}
	var err := pipeline.import_video(req)
	if err != OK:
		result_panel.show_result({"ok": false, "stage": &"failed", "error": pipeline.get_last_error()})
	else:
		_save_prefs()
		result_panel.clear()
		_bar.visible = true
		_bar.value = 0.0
	_update_all()


func press_import() -> void:
	if not _import_button.disabled:
		_open_file_dialog()


## Cached for MODELS_TTL_MS unless forced.
func refresh_models(force: bool) -> void:
	if not VeoClient.has_api_key():
		_models_state = &"error"
		_models_error = "no API key"
		_update_models_ui()
		return
	var base := pipeline.get_client().base_url
	if not force and not _models_cache.is_empty() and _models_cache.base_url == base \
			and Time.get_ticks_msec() - int(_models_cache.ms) < MODELS_TTL_MS:
		_models = _models_cache.models
		_models_state = &"ok"
		_update_models_ui()
		return
	if _list_client == null:
		_list_client = VeoClient.new()
		_list_client.name = "ModelListClient"
		add_child(_list_client)
	_list_client.cancel()   # a newer refresh replaces an older one
	_list_client.base_url = base
	_models_state = &"loading"
	_update_models_ui()
	var r := await _list_client.list_models()
	if r.get("cancelled", false):
		return   # superseded by a newer refresh
	if r.ok:
		_models = r.models
		_models_cache = {"ms": Time.get_ticks_msec(), "base_url": base, "models": r.models}
		_models_state = &"ok"
	else:
		_models_state = &"error"
		_models_error = r.error
	_update_models_ui()


static func clear_models_cache() -> void:
	_models_cache = {}


func get_selected_model() -> String:
	return String(_model.get_item_metadata(_model.selected)) if _model.selected >= 0 else ""


func get_cost() -> float:
	return VeoCatalog.estimate_cost_usd(get_selected_model(), _selected_resolution(), _selected_duration())


func get_confirm_text() -> String:
	return _confirm.text


func is_generate_enabled() -> bool:
	return not _generate.disabled


## Why Generate is disabled; "" when enabled.
func get_block_reason() -> String:
	return _reason.text if _generate.disabled else ""


func get_result() -> Dictionary:
	return result_panel.get_result()


# Acting like the DM (tests, automation): a disabled control ignores these as it ignores clicks.
func set_confirmed(on: bool) -> void:
	if not _confirm.disabled:
		_confirm.button_pressed = on


func select_model(model: String) -> bool:
	for i in _model.item_count:
		if _model.get_item_metadata(i) == model and not _model.is_item_disabled(i):
			_model.select(i)
			_on_model_selected(i)
			return true
	return false


func select_resolution(res: String) -> bool:
	for i in _res.item_count:
		if _res.get_item_metadata(i) == res:
			_res.select(i)
			_on_resolution_selected(i)
			return true
	return false


func press_generate() -> void:
	if not _generate.disabled:
		_on_generate()


func press_cancel() -> void:
	if not _cancel.disabled:
		pipeline.cancel()


func is_resume_offered() -> bool:
	return _resume_panel.visible


func press_resume_offer() -> void:
	if _resume_panel.visible:
		_resume(String(_resume_job.get("id", "")), String(_resume_job.get("state", "")) == "rejected")


func _build_status(parent: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	parent.add_child(row)
	_key_label = _label("", &"")
	row.add_child(_key_label)
	_models_label = _label("", &"")
	row.add_child(_models_label)
	_retry = Button.new()
	_retry.text = "Retry"
	_retry.visible = false
	_retry.pressed.connect(refresh_models.bind(true))
	row.add_child(_retry)
	_tools_label = _label("", &"")
	row.add_child(_tools_label)


func _build_resume(parent: Control) -> void:
	_resume_panel = PanelContainer.new()
	_resume_panel.theme_type_variation = &"CalloutPanel"
	_resume_panel.visible = false
	parent.add_child(_resume_panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_resume_panel.add_child(row)
	_resume_label = _label("", &"", 300.0)
	row.add_child(_resume_label)
	_resume_button = Button.new()
	_resume_button.text = "Resume"
	_resume_button.pressed.connect(press_resume_offer)
	row.add_child(_resume_button)


func _build_options(parent: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	parent.add_child(row)
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"InsetPanel"
	frame.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(frame)
	_frame_rect = TextureRect.new()
	_frame_rect.custom_minimum_size = Vector2(256, 144)
	_frame_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_frame_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	frame.add_child(_frame_rect)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 8)
	row.add_child(grid)
	_model = OptionButton.new()
	_model.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_model.item_selected.connect(_on_model_selected)
	for m in VeoCatalog.MODEL_ORDER:
		_model.add_item(VeoCatalog.label(m))
		_model.set_item_metadata(_model.item_count - 1, m)
	_res = OptionButton.new()
	_res.item_selected.connect(_on_resolution_selected)
	_dur = OptionButton.new()
	_dur.item_selected.connect(func(_i: int) -> void: _update_all())
	_hybrid = CheckBox.new()
	_hybrid.text = "Keep static areas from the map"
	_hybrid.tooltip_text = "Everything outside the detected water, fire, foliage and glow stays pixel-identical to your map,\nso Veo cannot move walls or add icons, grid lines or text there."
	_hybrid.button_pressed = true
	_loop = CheckBox.new()
	_loop.text = "Seamless loop (1 s crossfade)"
	_loop.tooltip_text = "Blends the end into the start so the video repeats without a jump (the loop is 1 s shorter)."
	_loop.button_pressed = true
	var after := HBoxContainer.new()
	after.add_theme_constant_override("separation", 18)
	after.add_child(_hybrid)
	after.add_child(_loop)
	for pair in [["Model", _model], ["Resolution", _res], ["Length", _dur], ["After download", after]]:
		grid.add_child(_label(String(pair[0]), &"DimLabel"))
		grid.add_child(pair[1])
	_frame_label = _label("", &"DimLabel", 400.0)   # one line under the preview and the options
	parent.add_child(_frame_label)


## Always visible on the action bar.
func _build_import(parent: Control) -> void:
	_import_button = Button.new()
	_import_button.name = "ImportVideoButton"
	_import_button.text = "Import a video file…"
	_import_button.tooltip_text = "Made the clip elsewhere (Veo web app, Flow, any video)? Pick it from disk and it becomes this map's\nanimated version with the same loop, poster and grid. Nothing is uploaded and nothing is charged."
	_import_button.pressed.connect(_open_file_dialog)
	parent.add_child(_import_button)


func _open_file_dialog() -> void:
	if _file_dialog == null:
		_file_dialog = FileDialog.new()
		_file_dialog.name = "ImportVideoDialog"
		_file_dialog.title = "Pick the video generated for this map"
		_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_file_dialog.filters = PackedStringArray([VIDEO_FILTER])
		_file_dialog.use_native_dialog = true   # the OS picker where available, Godot's own otherwise
		_file_dialog.size = Vector2i(880, 600)
		_file_dialog.file_selected.connect(import_video_file)
		add_child(_file_dialog)
	if _import_dir != "" and DirAccess.dir_exists_absolute(_import_dir):
		_file_dialog.current_dir = _import_dir
	_file_dialog.popup_centered()


func _build_actions() -> void:
	_cost = _label("", &"", 400.0)
	add_child(_cost)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	add_child(row)
	_confirm = CheckBox.new()
	_confirm.name = "ConfirmCost"
	_confirm.toggled.connect(func(on: bool) -> void:
		_confirmed_for = get_cost() if on else -1.0
		_update_all())
	row.add_child(_confirm)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	_generate = Button.new()
	_generate.name = "GenerateButton"
	_generate.theme_type_variation = &"AccentButton"
	_generate.custom_minimum_size.x = 170
	_generate.pressed.connect(_on_generate)
	row.add_child(_generate)
	_cancel = Button.new()
	_cancel.text = "Cancel"
	_cancel.disabled = true
	_cancel.pressed.connect(press_cancel)
	row.add_child(_cancel)
	var reason_row := HBoxContainer.new()
	reason_row.add_theme_constant_override("separation", 10)
	add_child(reason_row)
	_build_import(reason_row)
	_reason = _label("", &"DimLabel", 300.0)
	_reason.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_reason.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	reason_row.add_child(_reason)
	_bar = ProgressBar.new()
	_bar.min_value = 0.0
	_bar.max_value = 1.0
	_bar.step = 0.001
	_bar.custom_minimum_size.y = 22
	_bar.visible = false
	add_child(_bar)
	_stage = _label("", &"DimLabel", 400.0)
	add_child(_stage)


func _connect_pipeline() -> void:
	if pipeline == null or pipeline.stage_changed.is_connected(_on_stage):
		return
	pipeline.stage_changed.connect(_on_stage)
	pipeline.progress_changed.connect(_on_progress)
	pipeline.finished.connect(_on_finished)


func _on_model_selected(_i: int) -> void:
	var current := _selected_resolution()
	_res.clear()
	for r in VeoCatalog.resolutions_for(get_selected_model()):
		_res.add_item(r)
		_res.set_item_metadata(_res.item_count - 1, r)
		if r == current:
			_res.select(_res.item_count - 1)
	var v := VeoClient.validate_model(get_selected_model(), _models)
	prompt.set_token_limit(int(v.input_token_limit) if v.ok and int(v.input_token_limit) > 0 else VeoCatalog.FALLBACK_TOKEN_LIMIT)
	_on_resolution_selected(_res.selected)


func _on_resolution_selected(_i: int) -> void:
	var current := _selected_duration()
	_dur.clear()
	for d in VeoCatalog.durations_for(_selected_resolution()):
		_dur.add_item("%d s" % d)
		_dur.set_item_metadata(_dur.item_count - 1, d)
		if d == current:
			_dur.select(_dur.item_count - 1)
	if _dur.selected < 0 and _dur.item_count > 0:
		_dur.select(_dur.item_count - 1)
	_refresh_frame()
	_update_all()


func _on_generate() -> void:
	var req := {"map_path": _map_path, "cols": _cols, "rows": _rows, "category_dir": _category_dir,
		"model": get_selected_model(), "resolution": _selected_resolution(), "duration_s": _selected_duration(),
		"prompt": prompt.get_prompt(), "prompt_source": prompt.get_source(), "hybrid": _hybrid.button_pressed,
		"loop": _loop.button_pressed, "confirmed_cost_usd": _confirmed_for}
	_confirm.set_pressed_no_signal(false)   # a confirmation is good for exactly one generation
	_confirmed_for = -1.0
	var err := pipeline.start(req)
	if err != OK:
		result_panel.show_result({"ok": false, "stage": &"failed", "error": pipeline.get_last_error()})
	else:
		_save_prefs()
		result_panel.clear()
		_bar.visible = true
		_bar.value = 0.0
	_update_all()


func _resume(job_id: String, accept_drift: bool) -> void:
	if job_id == "":
		return
	var err := pipeline.resume(job_id, accept_drift)
	if err != OK:
		result_panel.show_result({"ok": false, "stage": &"failed", "error": pipeline.get_last_error()})
	else:
		result_panel.clear()
		_resume_panel.visible = false
		_bar.visible = true
	_update_all()


func _on_stage(stage: StringName, message: String) -> void:
	var title := String(STAGE_TITLES.get(stage, ""))
	_stage.text = ("%s: %s" % [title, message]) if title != "" and message != "" else message
	_cancel.text = "Stop waiting" if stage in [&"queued", &"generating", &"downloading"] else "Cancel"
	_cancel.tooltip_text = "The video is already being made and billed; this only stops waiting.\nResume it from this dialog within 2 days." if stage in [&"queued", &"generating"] else ""
	_update_all()


func _on_progress(overall: float, message: String) -> void:
	_bar.visible = true
	_bar.value = overall
	var title := String(STAGE_TITLES.get(pipeline.get_stage(), ""))
	if message != "":
		_stage.text = ("%s: %s" % [title, message]) if title != "" else message


func _on_finished(result: Dictionary) -> void:
	_confirm.set_pressed_no_signal(false)   # whatever happened, the next generation is confirmed anew
	_confirmed_for = -1.0
	result_panel.show_result(result)
	if result.get("ok", false):
		map_imported.emit(String(result.map_path))
	else:
		_stage.text = ""
		_bar.visible = false
	_refresh_resume()
	_update_all()


func _refresh_resume() -> void:
	_resume_job = {}
	if not pipeline.is_busy():
		for rec in VeoJobs.list(pipeline.jobs_dir, _map_path):
			if VeoJobs.is_resumable(rec):
				_resume_job = rec
				break
	var shown := String(result_panel.get_result().get("job_id", ""))
	_resume_panel.visible = not _resume_job.is_empty() and shown != String(_resume_job.get("id", ""))
	if _resume_panel.visible:
		var when := Time.get_datetime_string_from_unix_time(int(float(_resume_job.get("created_unix", 0))) + _tz_offset_s(), true)
		var state := String(_resume_job.state)
		if state == "rejected":
			_resume_label.text = "The clip generated for this map at %s was not imported because the map moved (%.2f grid cells). You can still import it; it costs nothing extra." % [
				when, float(_resume_job.get("drift", {}).get("cells", 0.0))]
			_resume_button.text = "Import anyway"
		else:
			var what := "waiting for Veo" if state == "submitted" else "downloaded, not imported yet"
			_resume_label.text = "A generation for this map from %s was interrupted (%s). Resuming costs nothing extra." % [when, what]
			_resume_button.text = "Resume"


func _check_tools() -> void:
	if _tools_state == &"ok":
		_update_tools_ui()
		return
	_tools_state = &"loading"
	_update_tools_ui()
	var r := await pipeline.check_tools()
	_tools_state = &"ok" if r.ok else &"error"
	_tools_error = String(r.get("error", ""))
	_update_tools_ui()
	_update_all()


func _refresh_frame() -> void:
	_frame_token += 1
	if _map_path == "" or _is_video:
		_frame_rect.texture = null
		_frame_label.text = ""
		return
	MediaService.get_instance().run_async(_frame_preview.bind(_map_path, _selected_resolution()),
		_on_frame_preview.bind(_frame_token))


static func _frame_preview(path: String, res: String) -> Dictionary:
	var r := MediaFiles.load_image_file(path)
	if not r.ok:
		return r
	var lay := VeoFrame.layout(r.image.get_size(), res)
	var img := VeoFrame.compose(r.image, lay)
	img.resize(384, roundi(384.0 * img.get_height() / img.get_width()), Image.INTERPOLATE_BILINEAR)
	return {"ok": true, "image": img, "layout": lay}


func _on_frame_preview(result: Variant, token: int) -> void:
	if token != _frame_token or not result is Dictionary or not result.get("ok", false):
		return
	_frame_rect.texture = ImageTexture.create_from_image(result.image)
	var lay: Dictionary = result.layout
	var rect: Rect2i = lay.rect
	prompt.set_aspect(String(lay.aspect))
	_frame_label.text = "Sent to Veo as first and last frame: a %dx%d (%s) frame with the map at %dx%d over blurred bars; the bars are cut away afterwards." % [
		lay.canvas.x, lay.canvas.y, lay.aspect, rect.size.x, rect.size.y]


func _update_all() -> void:
	var cost := get_cost()
	var usd := VeoCatalog.format_usd(cost)
	if _confirm.button_pressed and absf(_confirmed_for - cost) > 0.005:
		_confirm.set_pressed_no_signal(false)   # the price changed: confirm again
		_confirmed_for = -1.0
	_confirm.text = "I understand this generation costs about %s" % usd
	var pps := VeoCatalog.price_per_second(get_selected_model(), _selected_resolution())
	_cost.text = ("Estimated cost: %s (%d s × $%.2f/s, %s at %s). Videos blocked by Google's safety filter are not billed." % [
		usd, _selected_duration(), maxf(pps, 0.0), VeoCatalog.label(get_selected_model()), _selected_resolution()]) \
		if cost >= 0.0 else "Pick a model to see the cost."
	_generate.text = ("Generate (%s)" % usd) if cost >= 0.0 else "Generate"
	var busy := pipeline.is_busy()
	var reason := ""
	if _is_video:
		reason = "Veo animates still images only."
	elif busy:
		reason = "Working. You can close this window; the generation continues."
	elif not VeoClient.has_api_key():
		reason = "Add your Gemini API key first (🔑 API key in the launcher)."
	elif _tools_state != &"ok":
		reason = _tools_error if _tools_state == &"error" else "Checking ffmpeg…"
	elif _models_state != &"ok":
		reason = "Checking which models your key can use…" if _models_state == &"loading" else "The model list could not be loaded."
	elif get_selected_model() == "" or _model.is_item_disabled(_model.selected):
		reason = "This model is not available for your key."
	elif prompt.get_prompt() == "":
		reason = "Write a prompt."
	elif prompt.get_tokens() > prompt.get_token_limit():
		reason = "The prompt is too long for this model (≈%d tokens, limit %d)." % [prompt.get_tokens(), prompt.get_token_limit()]
	elif not _confirm.button_pressed:
		reason = "Tick the cost confirmation to enable Generate."
	_generate.disabled = reason != ""
	_reason.text = reason
	_cancel.disabled = not busy
	for c: BaseButton in [_model, _res, _dur, _hybrid, _loop]:
		c.disabled = busy
	_confirm.disabled = busy or _is_video
	_import_button.disabled = busy or _is_video or _tools_state != &"ok"
	prompt.set_editable(not busy)


func _update_models_ui() -> void:
	match _models_state:
		&"loading":
			_models_label.text = "… checking models"
			_models_label.add_theme_color_override("font_color", MediaUiTheme.TEXT_DIM)
		&"ok":
			var n := 0
			for i in _model.item_count:
				var id := String(_model.get_item_metadata(i))
				var ok := bool(VeoClient.validate_model(id, _models).ok)
				_model.set_item_disabled(i, not ok)
				_model.set_item_text(i, VeoCatalog.label(id) + ("" if ok else " (not available)"))
				n += 1 if ok else 0
			_models_label.text = ("✓ %d Veo models available" % n) if n > 0 else "✗ No Veo model is available for this key"
			_models_label.add_theme_color_override("font_color", MediaUiTheme.OK if n > 0 else MediaUiTheme.DANGER)
		_:
			_models_label.text = "✗ Models: " + _models_error.left(90)
			_models_label.tooltip_text = _models_error
			_models_label.add_theme_color_override("font_color", MediaUiTheme.DANGER)
	_retry.visible = _models_state == &"error" and VeoClient.has_api_key()
	var want := get_selected_model()
	if _models_state == &"ok" and (want == "" or not VeoClient.validate_model(want, _models).ok):
		for i in _model.item_count:
			if not _model.is_item_disabled(i):
				_model.select(i)
				break
	_on_model_selected(_model.selected)


func _update_tools_ui() -> void:
	match _tools_state:
		&"ok":
			_tools_label.text = "✓ ffmpeg ready"
			_tools_label.add_theme_color_override("font_color", MediaUiTheme.OK)
		&"error":
			_tools_label.text = "✗ ffmpeg problem (see the reason below)"
			_tools_label.tooltip_text = _tools_error
			_tools_label.add_theme_color_override("font_color", MediaUiTheme.DANGER)
		_:
			_tools_label.text = "… checking ffmpeg"
			_tools_label.add_theme_color_override("font_color", MediaUiTheme.TEXT_DIM)


func _selected_resolution() -> String:
	return String(_res.get_item_metadata(_res.selected)) if _res.selected >= 0 else VeoCatalog.DEFAULT_RESOLUTION


func _selected_duration() -> int:
	return int(_dur.get_item_metadata(_dur.selected)) if _dur.selected >= 0 else VeoCatalog.DEFAULT_DURATION


## The last choices (never the key); returns whether the classic prompt was last used.
func _load_prefs() -> bool:
	var cf := ConfigFile.new()
	cf.load(prefs_path)
	var model := String(cf.get_value(PREFS_SECTION, "model", VeoCatalog.DEFAULT_MODEL))
	for i in _model.item_count:
		if _model.get_item_metadata(i) == model:
			_model.select(i)
	_on_model_selected(_model.selected)
	var res := String(cf.get_value(PREFS_SECTION, "resolution", VeoCatalog.DEFAULT_RESOLUTION))
	for i in _res.item_count:
		if _res.get_item_metadata(i) == res:
			_res.select(i)
	_on_resolution_selected(_res.selected)
	var dur := int(cf.get_value(PREFS_SECTION, "duration_s", VeoCatalog.DEFAULT_DURATION))
	for i in _dur.item_count:
		if int(_dur.get_item_metadata(i)) == dur:
			_dur.select(i)
	_hybrid.button_pressed = bool(cf.get_value(PREFS_SECTION, "hybrid", true))
	_loop.button_pressed = bool(cf.get_value(PREFS_SECTION, "loop", true))
	_import_dir = String(cf.get_value(PREFS_SECTION, "import_dir", ""))
	return bool(cf.get_value(PREFS_SECTION, "classic", false))


func _save_prefs() -> void:
	var cf := ConfigFile.new()
	cf.set_value(PREFS_SECTION, "model", get_selected_model())
	cf.set_value(PREFS_SECTION, "resolution", _selected_resolution())
	cf.set_value(PREFS_SECTION, "duration_s", _selected_duration())
	cf.set_value(PREFS_SECTION, "hybrid", _hybrid.button_pressed)
	cf.set_value(PREFS_SECTION, "loop", _loop.button_pressed)
	cf.set_value(PREFS_SECTION, "classic", prompt.is_classic())
	cf.set_value(PREFS_SECTION, "import_dir", _import_dir)
	cf.save(prefs_path)


static func _tz_offset_s() -> int:
	return int(Time.get_time_zone_from_system().get("bias", 0)) * 60


## A wrapped label needs a minimum width, or it collapses into a column of single characters.
static func _label(text: String, variation: StringName, wrap_width: float = 0.0) -> Label:
	var l := Label.new()
	l.text = text
	if wrap_width > 0.0:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = wrap_width
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if variation != &"":
		l.theme_type_variation = variation
	return l
