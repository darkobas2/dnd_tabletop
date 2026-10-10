class_name VeoResultPanel
extends PanelContainer
## Outcome of a Veo generation: the new map playing, what happened, and "Open in tabletop" / "Import anyway" / "Resume".

signal open_pressed(path: String)
signal import_anyway_pressed(job_id: String)
signal resume_pressed(job_id: String)

var _media: AspectRatioContainer
var _message: Label
var _open: Button
var _import_anyway: Button
var _resume: Button
var _result := {}


func _init() -> void:
	theme_type_variation = &"InsetPanel"
	visible = false
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	add_child(row)
	_media = AspectRatioContainer.new()
	_media.custom_minimum_size = Vector2(240, 135)
	row.add_child(_media)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(col)
	_message = Label.new()
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.custom_minimum_size.x = 300
	_message.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(_message)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	col.add_child(buttons)
	_open = Button.new()
	_open.name = "OpenButton"
	_open.text = "Open in tabletop"
	_open.theme_type_variation = &"AccentButton"
	_open.pressed.connect(func() -> void: open_pressed.emit(String(_result.get("map_path", ""))))
	buttons.add_child(_open)
	_import_anyway = Button.new()
	_import_anyway.text = "Import anyway"
	_import_anyway.tooltip_text = "Use this clip although the map moved. \"Keep static areas from the map\" pins everything outside\nwater, fire, foliage and glow to your original map."
	_import_anyway.pressed.connect(func() -> void: import_anyway_pressed.emit(String(_result.get("job_id", ""))))
	buttons.add_child(_import_anyway)
	_resume = Button.new()
	_resume.text = "Resume"
	_resume.tooltip_text = "Continue this generation (no new charge): Google keeps it for 2 days."
	_resume.pressed.connect(func() -> void: resume_pressed.emit(String(_result.get("job_id", ""))))
	buttons.add_child(_resume)


## [param r]: a VeoPipeline.finished result, or {ok: false, stage, error} for a refused start.
func show_result(r: Dictionary) -> void:
	_result = r.duplicate(true)
	visible = true
	for c in _media.get_children():
		c.queue_free()
	var ok := bool(r.get("ok", false))
	var stage := StringName(r.get("stage", &"failed"))
	var lines := PackedStringArray()
	if ok:
		var path := String(r.map_path)
		lines.append("✓ Added \"%s\" to %s. It is in the map library now." % [path.get_file(), path.get_base_dir().get_file()])
		var drift: Dictionary = r.get("drift", {})
		if drift.has("cells"):
			lines.append("The map stayed in place (drift %.2f grid cells)." % float(drift.cells))
		_show_media(path, String(r.get("poster_path", "")))
	elif stage == &"rejected":
		lines.append("✗ " + String(r.get("error", "")))
		lines.append(String(r.get("advice", "")))
	else:
		lines.append(("■ " if stage == &"cancelled" else "✗ ") + String(r.get("error", "")))
	for w in r.get("warnings", []):
		lines.append("⚠ " + String(w))
	_message.text = "\n".join(lines)
	var col := MediaUiTheme.TEXT if ok else (MediaUiTheme.WARN if stage in [&"rejected", &"cancelled"] else MediaUiTheme.DANGER)
	_message.add_theme_color_override("font_color", col)
	_open.visible = ok
	_import_anyway.visible = stage == &"rejected"
	_resume.visible = not ok and stage != &"rejected" and bool(r.get("resumable", false))
	_media.visible = ok


func get_result() -> Dictionary:
	return _result.duplicate(true)


## Which buttons are shown: {open, import_anyway, resume}.
func get_actions() -> Dictionary:
	return {"open": visible and _open.visible, "import_anyway": visible and _import_anyway.visible,
		"resume": visible and _resume.visible}


## &"open", &"import_anyway" or &"resume", like a click.
func press(action: StringName) -> void:
	var b: Button = {&"open": _open, &"import_anyway": _import_anyway, &"resume": _resume}.get(action)
	if b and visible and b.visible and not b.disabled:
		b.pressed.emit()


## A hidden video would keep decoding.
func set_active(on: bool) -> void:
	for c in _media.get_children():
		if c is VideoStreamPlayer:
			(c as VideoStreamPlayer).paused = not on


func clear() -> void:
	_result = {}
	visible = false
	for c in _media.get_children():
		c.queue_free()


func _show_media(path: String, poster: String) -> void:
	var info := MediaFiles.probe_header(path)
	if info.get("ok", false) and int(info.height) > 0:
		_media.ratio = float(info.width) / float(info.height)
	var media := MediaService.get_instance()
	var ogv := media.get_playable(path) if media else ""
	if ogv != "":
		var st := VideoStreamTheora.new()
		st.file = ogv
		var vp := VideoStreamPlayer.new()
		vp.stream = st
		vp.loop = true
		vp.expand = true
		vp.volume = 0.0
		vp.autoplay = true
		_media.add_child(vp)
	elif poster != "" and FileAccess.file_exists(poster):
		var r := MediaFiles.load_image_file(poster)
		if r.ok:
			var tex_rect := TextureRect.new()
			tex_rect.texture = ImageTexture.create_from_image(r.image)
			tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			_media.add_child(tex_rect)
