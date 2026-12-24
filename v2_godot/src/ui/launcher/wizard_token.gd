class_name WizardToken
extends VBoxContainer

## The new-character wizard's Token step: a library sprite of player_sprites (another character's only as a copy, its own
## pc_ file), or an AI token from the player's photo (PortraitPanel), offered only where one can be kept. Another
## character's AI token is only taken as a full copy (ai_copy()): its own pc_ file, portrait, 3D figure and the
## portrait entry with the consent, so the new character is an AI-token character a withdrawal finds too.

## The choice changed: the wizard clears its error and redraws.
signal changed()

const LIBRARY := "library"
const AI := "ai"

var mode := LIBRARY
## Callable() -> Dictionary: the character for the AI token's prompt and consent (PortraitPanel.choices).
var choices: Callable = Callable()
var library_button: Button
var ai_button: Button
var ai_note: Label
var library_box: VBoxContainer
var sprite_label: Label
var copy_check: CheckBox
var picker: TokenPicker
var ai_panel: PortraitPanel = null
## The library sprite chosen (a file of player_sprites).
var sprite := ""

var _taken: Dictionary = {} # sprite file -> name of the character using it
var _used: Array = [] # every sprite file a character uses or used
var _ai_tokens: Dictionary = {} # AI token file -> name of its character
var _ai_records: Dictionary = {} # AI token file -> its character's record
var _sprites_dir := ""
var _group := ButtonGroup.new()


func _init() -> void:
	add_theme_constant_override("separation", 8)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var row := SheetUI.hbox(self, 10)
	library_button = _mode_button(row, "📚 A token from the library", LIBRARY)
	ai_button = _mode_button(row, "✨ An AI token from the player's photo", AI)
	library_button.set_pressed_no_signal(true)
	ai_note = Label.new()
	ai_note.add_theme_color_override("font_color", ThemeBuilder.WARN)
	ai_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ai_note.custom_minimum_size = Vector2(600, 0)
	ai_note.visible = false
	add_child(ai_note)
	library_box = SheetUI.vbox(self, 6)
	library_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sprite_label = SheetUI.dim("")
	library_box.add_child(sprite_label)
	copy_check = CheckBox.new()
	copy_check.text = "Use a copy (this character gets its own pc_ file of the same art)"
	copy_check.focus_mode = Control.FOCUS_NONE
	copy_check.toggled.connect(func(_on: bool) -> void: changed.emit())
	library_box.add_child(copy_check)
	picker = TokenPicker.new()
	picker.custom_minimum_size = Vector2(0, 170)
	picker.list.custom_minimum_size = Vector2(0, 130)
	picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
	picker.token_selected.connect(select_sprite)
	library_box.add_child(picker)


## [param taken]: sprite file -> name of the character using it; [param records]: every character.
func setup(taken: Dictionary, records: Array[Dictionary], sprites_dir: String) -> void:
	_taken = taken
	_used = PortraitFiles.used_names(records)
	_ai_tokens = PortraitFiles.ai_tokens(records)
	_ai_records.clear()
	for r in records:
		if PortraitFiles.ai_token_file(r) != "":
			_ai_records[PortraitFiles.ai_token_file(r)] = r
	_sprites_dir = sprites_dir
	var why := PortraitFiles.problem()
	ai_button.disabled = why != ""
	ai_note.text = "AI tokens cannot be made here: %s." % why if why != "" else ""
	ai_note.visible = why != ""
	picker.setup("", sprites_dir.get_base_dir(), "player_sprites")


## LIBRARY, or AI where an AI token can be kept (PortraitFiles.problem: no photo is taken for nothing); the reason when not.
func set_mode(kind: String) -> String:
	var why := PortraitFiles.problem() if kind == AI else ""
	mode = AI if kind == AI and why == "" else LIBRARY
	library_button.set_pressed_no_signal(mode == LIBRARY)
	ai_button.set_pressed_no_signal(mode == AI)
	library_box.visible = mode == LIBRARY
	if mode == AI and ai_panel == null:
		ai_panel = PortraitPanel.new()
		ai_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
		ai_panel.token_chosen.connect(func(_on: bool) -> void: changed.emit())
		add_child(ai_panel)
		ai_panel.setup(_choices())
	if ai_panel != null:
		ai_panel.visible = mode == AI
		if mode == AI:
			ai_panel.set_choices(_choices())
	changed.emit()
	return "AI tokens cannot be made here: %s." % why if why != "" else ""


## The character's sprite (a file of player_sprites; anything else clears it).
func select_sprite(path: String) -> void:
	if picker.get_selected_path() != path:
		picker.select_path(path)
	sprite = path.get_file() if path.get_base_dir() == _sprites_dir else ""
	if not _taken.has(sprite) or ai_copy():
		copy_check.set_pressed_no_signal(ai_copy())
	copy_check.disabled = ai_copy()
	changed.emit()


## True while the chosen library sprite is another character's AI token (always taken as a full copy).
func ai_copy() -> bool:
	return mode == LIBRARY and sprite != "" and _ai_tokens.has(sprite)


## The new character's "portrait" entry for a copy of an AI token: the source's (model, consent) with
## [param file] as its token and where it came from; {} when it is not one.
func ai_copy_meta(file: String) -> Dictionary:
	if not ai_copy():
		return {}
	var src: Dictionary = _ai_records[sprite]
	var out: Dictionary = (src.get("portrait") as Dictionary).duplicate(true) if src.get("portrait") is Dictionary else {}
	out["token"] = file
	out["copied_from"] = {"character": str(src.get("id", "")), "token": sprite}
	out["created"] = CharacterStore.now_iso()
	out["cost_usd"] = 0.0
	return out


## The file the character shows: the AI token's or a copy's own pc_ file, else the library sprite ("" = none yet).
func sprite_file(character_id: String, character_name: String) -> String:
	if (mode == AI and ai_panel != null and ai_panel.chosen) or (mode == LIBRARY and copy_check.button_pressed and sprite != ""):
		return PortraitFiles.token_file_name(character_id, character_name, _taken.keys() + _used)
	return sprite if mode == LIBRARY else ""


## "" when the token is ready for Create, else what is missing.
func problem() -> String:
	if mode == AI:
		if ai_panel == null or not ai_panel.chosen:
			return "Generate the AI token and press \"Use this token\", or choose a library token."
		return PortraitFiles.problem()
	if sprite == "":
		return "Choose a sprite from player_sprites: the maps find the character by it."
	if _taken.has(sprite) and not copy_check.button_pressed:
		return "%s is %s's sprite: every character has its own (tick \"Use a copy\" to give this one its own copy)." % [sprite, _taken[sprite]]
	return PortraitFiles.problem() if copy_check.button_pressed else ""


## Writes the AI token (and its portrait) or the library copy as player_sprites/[param file] (a library sprite itself is
## never touched): {ok, files, error}; nothing is left behind when not ok.
func write(file: String, character_id: String) -> Dictionary:
	var files := PackedStringArray()
	if not (mode == AI or copy_check.button_pressed) or not PortraitFiles.is_token_file(file):
		return {"ok": true, "files": files, "error": ""}
	var img := image()
	var figures := _copy_figures(file) if ai_copy() else PackedStringArray()
	files.append_array(figures)
	files.append(PortraitFiles.write_token(file, img, figures.is_empty()) if img != null else "")
	if "" not in files and mode == AI:
		files.append(PortraitFiles.write_portrait(character_id, ai_panel.portrait_image()))
	elif "" not in files and ai_copy():
		var src := PortraitFiles.portrait_path(str((_ai_records[sprite] as Dictionary).get("id", "")))
		var pic := MediaFiles.load_image_file(src) if FileAccess.file_exists(src) else {"ok": false}
		if pic["ok"]:
			files.append(PortraitFiles.write_portrait(character_id, pic["image"]))
	if "" not in files:
		return {"ok": true, "files": files, "error": ""}
	PortraitFiles.remove_files(files)
	return {"ok": false, "files": PackedStringArray(),
		"error": "The token was not saved: %s" % (PortraitFiles.last_error if img != null else "the image cannot be read")}


## A copy of an AI token takes its 3D figures along (_figures_rigged and _figures, as [param file]'s), so no new one
## is ordered; the files written ("" in it = one failed). Empty when the source has none (then one is ordered).
func _copy_figures(file: String) -> PackedStringArray:
	var out := PackedStringArray()
	var base := ConfigManager.get_base_dir()
	for dir in [TokenFigures.RIGGED_DIR, TokenFigures.FIGURES_DIR]:
		var from := base.path_join(dir).path_join("player_sprites").path_join(sprite.get_basename() + "." + TokenFigures.EXT)
		if not FileAccess.file_exists(from):
			continue
		var to := from.get_base_dir().path_join(file.get_basename() + "." + TokenFigures.EXT)
		out.append(to if DirAccess.copy_absolute(from, to) == OK else "")
	return out


## The token's image: the chosen AI token, else the library sprite.
func image() -> Image:
	if mode == AI:
		return ai_panel.token_image() if ai_panel != null else null
	if sprite == "":
		return null
	var r := MediaFiles.load_image_file(_sprites_dir.path_join(sprite))
	return r["image"] if r["ok"] else null


## The review's token line; [param file]: sprite_file().
func summary(file: String) -> String:
	if mode == AI:
		if ai_panel == null or not ai_panel.chosen:
			return "AI token not chosen yet"
		return "AI token %s (%s)" % [file, PortraitCatalog.label(String(ai_panel.pipeline.result_info.get("model", "")))]
	if sprite == "":
		return "—"
	return file + (" (a copy of %s)" % sprite if copy_check.button_pressed else "")


## The sprite line; [param file]: sprite_file().
func update_label(file: String) -> void:
	copy_check.visible = _taken.has(sprite)
	if ai_copy():
		sprite_label.text = "Sprite: a copy of %s's AI token as %s, with its portrait, 3D figure and the player's consent. It is that player's photo: use it only for their characters." % [_ai_tokens[sprite], file]
	elif sprite == "":
		sprite_label.text = "Sprite: choose the character's own sprite from player_sprites"
	elif _taken.has(sprite) and copy_check.button_pressed:
		sprite_label.text = "Sprite: a copy of %s as %s" % [sprite, file]
	elif _taken.has(sprite):
		sprite_label.text = "Sprite: %s (already %s's)" % [sprite, _taken[sprite]]
	else:
		sprite_label.text = "Sprite: %s" % sprite


func _choices() -> Dictionary:
	return choices.call() if choices.is_valid() else {}


func _mode_button(parent: Control, text: String, kind: String) -> Button:
	var b := Button.new()
	b.text = text
	b.toggle_mode = true
	b.button_group = _group
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(300, 40)
	b.pressed.connect(func() -> void: set_mode(kind))
	parent.add_child(b)
	return b
