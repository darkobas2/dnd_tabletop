class_name PortraitDeleteDialog
extends ConfirmationDialog

## "Delete the AI token…": names the sprite the character shows again, or, when it has none to go back to, asks for one
## from player_sprites (another character's sprite only as a copy; nobody's AI token, which is a player's likeness).

## [param sprite]: "" = the earlier sprite comes back; [param copy]: the character gets its own pc_ copy of [param sprite].
signal chosen(sprite: String, copy: bool)

var text_label: Label
var picker: TokenPicker = null
var copy_check: CheckBox = null
var error_label: Label
## The sprite that comes back by itself ("" = the DM picks one when needs_pick).
var fallback := ""
var needs_pick := false
var sprite := ""

var _who := ""
var _sprites_dir := ""
var _taken: Dictionary = {} # file -> name of the other character showing it
var _ai: Dictionary = {}    # AI token file -> name of its character (this one's too)


func _init() -> void:
	name = "PortraitDeleteDialog"
	title = "Delete the AI token"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	ok_button_text = "Delete"
	get_ok_button().theme_type_variation = &"DangerButton"
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	text_label = Label.new()
	text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text_label.custom_minimum_size = Vector2(560, 0)
	box.add_child(text_label)
	error_label = Label.new()
	error_label.add_theme_color_override("font_color", ThemeBuilder.WARN)
	error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_label.custom_minimum_size = Vector2(560, 0)
	box.add_child(error_label)
	confirmed.connect(func() -> void: chosen.emit(sprite if needs_pick else "", needs_pick and _taken.has(sprite)))
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free.call_deferred())


## [param rec]: the character as the table has it; [param records]: every character; [param after_withdrawal]: the player
## just withdrew the consent.
func setup(rec: Dictionary, records: Array[Dictionary], after_withdrawal: bool = false) -> void:
	_who = Coerce.to_str(rec.get("name"), "").strip_edges()
	if _who == "":
		_who = str(rec.get("id", "The character"))
	_sprites_dir = PortraitFiles.sprites_dir()
	var id := str(rec.get("id", ""))
	_ai = PortraitFiles.ai_tokens(records)
	var ai := PortraitFiles.ai_token_file(rec)
	if ai != "":
		_ai[ai] = _who
	for r in records:
		var s := Coerce.to_str(r.get("sprite"), "")
		if s != "" and str(r.get("id", "")) != id:
			_taken[s] = Coerce.to_str(r.get("name"), str(r.get("id", "")))
	var shows_ai := ai != "" and Coerce.to_str(rec.get("sprite"), "") == ai
	fallback = PortraitFiles.fallback_sprite(rec, records) if shows_ai else ""
	needs_pick = shows_ai and fallback == ""
	if after_withdrawal:
		title = "The player withdrew: delete the AI token?"
	var lead := "Delete %s's AI token and portrait? Google's own copy expires after 55 days." % _who
	if not shows_ai:
		text_label.text = lead + " %s keeps showing %s." % [_who, Coerce.to_str(rec.get("sprite"), "its sprite")]
	elif not needs_pick:
		text_label.text = lead + " %s shows %s again." % [_who, fallback]
	else:
		text_label.text = lead + " %s has no earlier token to go back to: choose the one it shows instead." % _who
		_build_picker()
	_refresh()


## Chooses [param path] (a file of player_sprites) as the token the character shows instead.
func select_sprite(path: String) -> void:
	if picker != null and picker.get_selected_path() != path:
		picker.select_path(path)
	sprite = path.get_file() if path.get_base_dir() == _sprites_dir else ""
	if copy_check != null and not _taken.has(sprite):
		copy_check.set_pressed_no_signal(false)
	_refresh()


## "" when Delete may go ahead, else what is missing.
func problem() -> String:
	if not needs_pick:
		return ""
	if sprite == "":
		return "Choose the token %s shows instead." % _who
	if _ai.has(sprite):
		return "%s is %s's AI token, made from a player's photo: choose another." % [sprite, _ai[sprite]]
	if _taken.has(sprite) and not copy_check.button_pressed:
		return "%s is %s's token: tick \"Use a copy\" to give %s its own copy." % [sprite, _taken[sprite], _who]
	return ""


func _build_picker() -> void:
	var box := text_label.get_parent()
	picker = TokenPicker.new()
	picker.custom_minimum_size = Vector2(560, 250)
	picker.list.custom_minimum_size = Vector2(0, 200)
	picker.token_selected.connect(select_sprite)
	box.add_child(picker)
	box.move_child(picker, text_label.get_index() + 1)
	picker.setup("", _sprites_dir.get_base_dir(), PortraitFiles.SPRITES)
	copy_check = CheckBox.new()
	copy_check.text = "Use a copy (the character gets its own pc_ file of the same art)"
	copy_check.focus_mode = Control.FOCUS_NONE
	copy_check.toggled.connect(func(_on: bool) -> void: _refresh())
	box.add_child(copy_check)
	box.move_child(copy_check, picker.get_index() + 1)


func _refresh() -> void:
	if copy_check != null:
		copy_check.visible = _taken.has(sprite)
	var why := problem()
	error_label.text = why
	error_label.visible = why != ""
	get_ok_button().disabled = why != ""
