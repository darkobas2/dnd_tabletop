class_name PortraitReview
extends VBoxContainer

## The generated token under review: the model's image and the token with its background removed in the three outline
## modes (on a checkerboard), the free re-key controls, "Use this token" and "Discard".

signal rekey_requested(params: Dictionary)
signal use_pressed()
signal discard_pressed()

const PREVIEW_PX := 150
const MODE_LABELS := {&"thin_black": "Thin black", &"none": "No outline", &"original": "Original rim"}

var raw_rect: TextureRect
var preview_rects: Dictionary = {}
var tolerance_slider: HSlider
var shadows_check: CheckBox
var holes_check: CheckBox
var warning_label: Label
var use_button: Button
var discard_button: Button
var placeholder: Label
var _content: Control
var _timer: Timer


func _init() -> void:
	add_theme_constant_override("separation", 8)
	var head := Label.new()
	head.text = "4  The token"
	head.theme_type_variation = &"HeaderLabel"
	add_child(head)
	placeholder = SheetUI.dim("The generated token appears here: the model's image and the token as the table draws it.", 300)
	add_child(placeholder)
	_content = SheetUI.vbox(self, 8)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	_content.add_child(grid)
	raw_rect = _tile(grid, "From the model")
	for mode: StringName in [&"thin_black", &"none", &"original"]:
		preview_rects[mode] = _tile(grid, MODE_LABELS[mode])
	var controls := SheetUI.hbox(_content, 8)
	controls.add_child(SheetUI.dim("Background"))
	tolerance_slider = HSlider.new()
	tolerance_slider.min_value = PortraitKeyer.MIN_TOLERANCE
	tolerance_slider.max_value = PortraitKeyer.MAX_TOLERANCE
	tolerance_slider.step = 0.01
	tolerance_slider.value = PortraitKeyer.DEFAULT_TOLERANCE
	tolerance_slider.custom_minimum_size = Vector2(150, 0)
	tolerance_slider.focus_mode = Control.FOCUS_NONE
	tolerance_slider.tooltip_text = "How close to the background colour a pixel must be to go (free: nothing is sent)"
	tolerance_slider.value_changed.connect(func(_v: float) -> void: _timer.start())
	controls.add_child(tolerance_slider)
	var checks := SheetUI.hbox(_content, 8)
	shadows_check = _check(checks, "Shadows", "Remove the cast shadow on the background too")
	holes_check = _check(checks, "Gaps", "Remove background seen through gaps (between an arm and the body)")
	warning_label = Label.new()
	warning_label.add_theme_color_override("font_color", ThemeBuilder.WARN)
	warning_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	warning_label.custom_minimum_size = Vector2(300, 0)
	_content.add_child(warning_label)
	var buttons := SheetUI.hbox(_content, 8)
	use_button = Button.new()
	use_button.text = "✓ Use this token"
	use_button.theme_type_variation = &"PrimaryButton"
	use_button.focus_mode = Control.FOCUS_NONE
	use_button.pressed.connect(func() -> void: use_pressed.emit())
	buttons.add_child(use_button)
	discard_button = Button.new()
	discard_button.text = "✕ Discard"
	discard_button.focus_mode = Control.FOCUS_NONE
	discard_button.tooltip_text = "Throw this result away (the photo stays for another try)"
	discard_button.pressed.connect(func() -> void: discard_pressed.emit())
	buttons.add_child(discard_button)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = 0.3
	_timer.timeout.connect(func() -> void: rekey_requested.emit(params()))
	add_child(_timer)
	show_result(null, {}, "")


## The re-key controls' values (PortraitKeyer params).
func params() -> Dictionary:
	return {"tolerance": tolerance_slider.value, "shadows": shadows_check.button_pressed, "holes": holes_check.button_pressed}


## [param raw]: the model's image (null = nothing yet); [param previews]: outline mode -> Image; [param warning]: the
## keyer's refusal or advice.
func show_result(raw: Image, previews: Dictionary, warning: String) -> void:
	placeholder.visible = raw == null
	_content.visible = raw != null
	raw_rect.texture = ImageTexture.create_from_image(raw) if raw != null else null
	for mode: StringName in preview_rects:
		var img: Image = previews.get(mode)
		(preview_rects[mode] as TextureRect).texture = ImageTexture.create_from_image(img) if img != null else null
	warning_label.text = warning
	use_button.disabled = previews.is_empty()


func set_used(on: bool) -> void:
	use_button.text = "✓ This token is chosen" if on else "✓ Use this token"
	use_button.theme_type_variation = &"FlatButton" if on else &"PrimaryButton"


func _tile(grid: GridContainer, caption: String) -> TextureRect:
	var box := SheetUI.vbox(grid, 2)
	box.add_child(SheetUI.caption(caption))
	var back := TextureRect.new()
	back.texture = checker()
	back.stretch_mode = TextureRect.STRETCH_TILE
	back.custom_minimum_size = Vector2(PREVIEW_PX, PREVIEW_PX)
	box.add_child(back)
	var img := TextureRect.new()
	img.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	img.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	img.set_anchors_preset(Control.PRESET_FULL_RECT)
	back.add_child(img)
	return img


func _check(parent: Control, text: String, tip: String) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.button_pressed = true
	c.focus_mode = Control.FOCUS_NONE
	c.tooltip_text = tip
	c.toggled.connect(func(_on: bool) -> void: _timer.start())
	parent.add_child(c)
	return c


## A grey checkerboard tile for transparent previews.
static func checker() -> ImageTexture:
	var img := Image.create(16, 16, false, Image.FORMAT_RGB8)
	for y in 16:
		for x in 16:
			img.set_pixel(x, y, Color(0.32, 0.33, 0.36) if (x < 8) == (y < 8) else Color(0.24, 0.25, 0.28))
	return ImageTexture.create_from_image(img)
