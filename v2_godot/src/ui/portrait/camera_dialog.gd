class_name PhotoCameraDialog
extends ConfirmationDialog

## The DM's webcam (decision D11): pick a camera, see the live picture with the square that becomes the photo, take it,
## retake or use it. Godot's camera first, ffmpeg as the fallback (one frame without a preview when its stream fails);
## every camera is closed when the dialog closes.

## The photo (the full frame; the caller keeps its middle square).
signal photo_taken(image: Image)

const MAX_SIZE := Vector2i(900, 680)
const DRIVERS: PackedStringArray = ["godot", "ffmpeg"]
const DRIVER_LABELS := {"godot": "Godot camera", "ffmpeg": "ffmpeg (V4L2)"}

## Callable(driver: String) -> CameraSource (or null); tests and tools give synthetic cameras.
var source_factory: Callable = Callable()
var source: CameraSource = null
var driver := "godot"
var still: Image = null

var driver_option: OptionButton
var device_option: OptionButton
var preview: TextureRect
var guide: Control
var status_label: Label
var take_button: Button
var retake_button: Button
var _devices: Array[Dictionary] = []
var _opening := false


func _init() -> void:
	name = "PhotoCameraDialog"
	title = "📷 Take the player's photo"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	dialog_hide_on_ok = false
	ok_button_text = "Use this photo"
	get_ok_button().theme_type_variation = &"PrimaryButton"
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	var top := SheetUI.hbox(box, 8)
	top.add_child(SheetUI.dim("Camera"))
	device_option = OptionButton.new()
	device_option.custom_minimum_size = Vector2(240, 0)
	device_option.item_selected.connect(func(_i: int) -> void: _open_selected())
	top.add_child(device_option)
	top.add_child(SheetUI.dim("Driver"))
	driver_option = OptionButton.new()
	for d in DRIVERS:
		driver_option.add_item(DRIVER_LABELS[d])
	driver_option.item_selected.connect(func(i: int) -> void: set_driver(DRIVERS[i]))
	top.add_child(driver_option)
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"InsetPanel"
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(frame)
	preview = TextureRect.new()
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.custom_minimum_size = Vector2(640, 360)
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.add_child(preview)
	guide = Control.new()
	guide.mouse_filter = Control.MOUSE_FILTER_IGNORE
	guide.set_anchors_preset(Control.PRESET_FULL_RECT)
	guide.draw.connect(_draw_guide)
	preview.add_child(guide)
	var row := SheetUI.hbox(box, 8)
	take_button = Button.new()
	take_button.text = "📸 Take photo"
	take_button.theme_type_variation = &"AccentButton"
	take_button.focus_mode = Control.FOCUS_NONE
	take_button.pressed.connect(func() -> void: take())
	row.add_child(take_button)
	retake_button = Button.new()
	retake_button.text = "↺ Retake"
	retake_button.focus_mode = Control.FOCUS_NONE
	retake_button.pressed.connect(retake)
	row.add_child(retake_button)
	status_label = SheetUI.dim("", 560)
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(status_label)
	box.add_child(SheetUI.dim("Face the camera in good light. The gold square becomes the photo; it stays on this laptop until the token is accepted (24 h at most).", 820))
	confirmed.connect(_use)
	visibility_changed.connect(func() -> void:
		if not visible:
			close_camera()
			queue_free())


func _ready() -> void:
	var view := get_tree().root.get_visible_rect().size
	min_size = Vector2i(mini(MAX_SIZE.x, int(view.x) - 40), mini(MAX_SIZE.y, int(view.y) - 60))


func _exit_tree() -> void:
	close_camera()


## Lists the cameras of [param p_driver] and opens the first.
func set_driver(p_driver: String) -> void:
	driver = p_driver if p_driver in DRIVERS else "godot"
	driver_option.select(DRIVERS.find(driver))
	close_camera()
	still = null
	source = _make_source(driver)
	device_option.clear()
	_devices.clear()
	if source == null:
		_refresh("No camera can be opened here. Choose a photo file instead.")
		return
	source.frame_changed.connect(_on_frame)
	source.failed.connect(func(e: String) -> void: _refresh(e + (" Take photo still grabs one frame." if source is FfmpegCameraSource else "")))
	_refresh("Looking for cameras…")
	var mine := source
	@warning_ignore("redundant_await")
	var found: Array[Dictionary] = await mine.list_devices()
	if source != mine:
		return # closed, or another driver chosen meanwhile
	_devices = found
	for d in _devices:
		device_option.add_item(String(d.get("name", d.get("id", ""))))
	if _devices.is_empty():
		_refresh("No camera found with %s.%s" % [DRIVER_LABELS[driver], " Try ffmpeg." if driver == "godot" else ""])
		return
	device_option.select(0)
	_open_selected()


func open() -> void:
	popup_centered()
	set_driver(driver)


## The still: the camera's next frame, or with ffmpeg and no preview one frame grabbed on its own.
func take() -> void:
	if source == null:
		return
	var single := not source.is_open() and source is FfmpegCameraSource and _selected_id() != ""
	if not source.is_open() and not single:
		return
	_refresh("Taking the photo…")
	var r: Dictionary = {}
	if single:
		r = await (source as FfmpegCameraSource).grab_still(_selected_id())
	else:
		@warning_ignore("redundant_await")
		r = await source.grab()
	if not r.get("ok", false):
		_refresh(String(r.get("error", "No photo.")))
		return
	still = r["image"]
	preview.texture = ImageTexture.create_from_image(still)
	_refresh("Photo taken. Use it, or retake.")


func retake() -> void:
	still = null
	if source != null and source.texture() != null:
		preview.texture = source.texture()
	_refresh("")


func close_camera() -> void:
	if source != null:
		if source.frame_changed.is_connected(_on_frame):
			source.frame_changed.disconnect(_on_frame)
		source.close()
	source = null


func _selected_id() -> String:
	var i := device_option.selected
	return String(_devices[i]["id"]) if i >= 0 and i < _devices.size() else ""


func _make_source(d: String) -> CameraSource:
	if source_factory.is_valid():
		return source_factory.call(d)
	if not PhotoCapture.real_devices_allowed():
		return null
	if d == "godot":
		return GodotCameraSource.new()
	return FfmpegCameraSource.new()


func _open_selected() -> void:
	if source == null or _opening or device_option.selected < 0 or device_option.selected >= _devices.size():
		return
	_opening = true
	still = null
	var err := source.open(String(_devices[device_option.selected]["id"]))
	_opening = false
	_refresh("" if err == OK else (source.last_error if source.last_error != "" else "The camera could not be opened."))


func _on_frame(tex: Texture2D) -> void:
	if still == null:
		preview.texture = tex
	_refresh("")


func _use() -> void:
	if still == null:
		_refresh("Take the photo first.")
		return
	var img := still
	photo_taken.emit(img)
	hide()


func _refresh(text: String) -> void:
	var live := source != null and source.is_open()
	if text != "" or not live:
		status_label.text = text
	elif still == null:
		status_label.text = "Live · %s" % DRIVER_LABELS[driver]
	take_button.disabled = (not live and not (source is FfmpegCameraSource and _selected_id() != "")) or still != null
	retake_button.disabled = still == null
	get_ok_button().disabled = still == null
	guide.queue_redraw()


## The middle square of the shown picture.
func _draw_guide() -> void:
	var tex := preview.texture
	if tex == null:
		return
	var area := preview.size
	var k := minf(area.x / tex.get_width(), area.y / tex.get_height())
	var shown := Vector2(tex.get_width(), tex.get_height()) * k
	var side := minf(shown.x, shown.y)
	var rect := Rect2((area - Vector2(side, side)) / 2.0, Vector2(side, side))
	guide.draw_rect(rect, ThemeBuilder.GOLD, false, 2.0)
