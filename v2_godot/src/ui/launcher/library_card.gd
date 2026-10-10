class_name LibraryCard
extends Button

## A thumbnail card for the map, monster and party grids: picture, caption, optional corner
## badge and "in use" mark. The thumbnail arrives later (set_thumbnail); until then a dark box.

var key: String = ""
var _picture: TextureRect
var _caption: Label
var _sub: Label
var _badge: Label
var _mark: PanelContainer


func _init(p_key: String, caption: String, thumb_px: Vector2i, sub_text: String = "", min_width: int = 0) -> void:
	key = p_key
	theme_type_variation = &"LauncherCard"
	toggle_mode = true
	focus_mode = Control.FOCUS_NONE
	custom_minimum_size = Vector2(maxi(min_width, thumb_px.x + 12), thumb_px.y + (52 if sub_text != "" else 36))
	clip_contents = true
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 4
	box.offset_right = -4
	box.offset_top = 4
	box.offset_bottom = -4
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 3)
	add_child(box)
	_picture = TextureRect.new()
	_picture.custom_minimum_size = Vector2(thumb_px)
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_picture.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_picture)
	_caption = Label.new()
	_caption.theme_type_variation = &"LauncherCaption"
	_caption.text = caption
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_caption)
	if sub_text != "":
		_sub = Label.new()
		_sub.theme_type_variation = &"LauncherFaint"
		_sub.text = sub_text
		_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(_sub)


func set_thumbnail(tex: Texture2D) -> void:
	_picture.texture = tex
	_picture.tooltip_text = "" if tex != null else "Image could not be read"


func set_caption(caption: String) -> void:
	_caption.text = caption


func set_sub_text(sub_text: String) -> void:
	if _sub != null:
		_sub.text = sub_text


## Small corner tag, e.g. "ANIM" for animated maps ("" removes it). Plain text only: glyphs
## outside the base font cost milliseconds per control.
func set_badge(badge: String, tip: String = "") -> void:
	if badge == "":
		if _badge != null:
			_badge.queue_free()
			_badge = null
		return
	if _badge == null:
		_badge = Label.new()
		_badge.theme_type_variation = &"LauncherBadge"
		_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_badge)
	_badge.text = badge
	_badge.tooltip_text = tip
	_badge.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 6) # fit to the text


## Check mark at the top-left while the item is in the roster/party.
func set_marked(on: bool, tip: String = "") -> void:
	if not on:
		if _mark != null:
			_mark.queue_free()
			_mark = null
		return
	if _mark == null:
		_mark = PanelContainer.new()
		_mark.theme_type_variation = &"LauncherMark"
		_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var check := TextureRect.new()
		check.texture = LauncherStyle.icon(&"check", 12)
		check.modulate = Color("#0f1117")
		check.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_mark.add_child(check)
		add_child(_mark)
		_mark.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, 6)
	_mark.tooltip_text = tip
