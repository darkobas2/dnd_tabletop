class_name CampaignEditDialog
extends ConfirmationDialog

## A new campaign or its settings: title, code (it starts the map file names), rules, advancement, where the maps come from.

signal saved(fields: Dictionary)

const SOURCE_LABELS := {"map-pack": "A map pack I bought", "owned-book": "My own book (photos or scans)",
	"owned-pdf": "A PDF I bought", "homebrew": "My own adventure"}
const ADVANCEMENT_LABELS := {"milestone": "Milestones (level when the story says so)", "xp": "Experience points"}

var title_edit: LineEdit
var code_edit: LineEdit
var ruleset_option: OptionButton
var advancement_option: OptionButton
var source_option: OptionButton
var note_label: Label
var error_label: Label
var is_new := true


func _init() -> void:
	title = "New campaign"
	ok_button_text = "Create"
	exclusive = true
	dialog_hide_on_ok = false
	min_size = Vector2i(620, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	add_child(box)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 8)
	box.add_child(grid)
	title_edit = LineEdit.new()
	title_edit.placeholder_text = "The Witchwood Road"
	title_edit.text_submitted.connect(func(_t: String) -> void: _on_ok())
	_row(grid, "Title", title_edit)
	code_edit = LineEdit.new()
	code_edit.placeholder_text = "WWR"
	code_edit.max_length = 6
	code_edit.tooltip_text = "Up to 6 letters; imported maps are named \"WWR 1.2 The Fallen Oak.jpg\""
	_row(grid, "Code", code_edit)
	ruleset_option = OptionButton.new()
	for rid in CampaignStore.RULESETS:
		ruleset_option.add_item(CharactersTab.ruleset_label(rid))
		ruleset_option.set_item_metadata(ruleset_option.item_count - 1, rid)
	ruleset_option.tooltip_text = "New characters and the party's level-ups follow these rules"
	_row(grid, "Rules", ruleset_option)
	advancement_option = OptionButton.new()
	for k: String in ADVANCEMENT_LABELS:
		advancement_option.add_item(ADVANCEMENT_LABELS[k])
		advancement_option.set_item_metadata(advancement_option.item_count - 1, k)
	_row(grid, "Advancement", advancement_option)
	source_option = OptionButton.new()
	for k: String in SOURCE_LABELS:
		source_option.add_item(SOURCE_LABELS[k])
		source_option.set_item_metadata(source_option.item_count - 1, k)
	source_option.tooltip_text = "Maps from books and packs you own stay private: never shared, never sent to Google"
	_row(grid, "Maps from", source_option)
	note_label = Label.new()
	note_label.theme_type_variation = &"LauncherFaint"
	note_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note_label.custom_minimum_size = Vector2(580, 0)
	note_label.text = "Private: kept in campaigns/ next to map_library (git-ignored), never shared. The app ships no official adventure text or maps: bring your own, or start from 📚 a ready-made one."
	note_label.tooltip_text = CampaignStore.root_dir()
	box.add_child(note_label)
	error_label = Label.new()
	error_label.add_theme_color_override("font_color", LauncherStyle.DANGER)
	error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_label.custom_minimum_size = Vector2(580, 0)
	box.add_child(error_label)
	confirmed.connect(_on_ok)
	visibility_changed.connect(func() -> void:
		if visible:
			title_edit.grab_focus.call_deferred()
		else:
			queue_free())


func open_new() -> void:
	is_new = true
	title = "🏰 New campaign"
	ok_button_text = "Create"
	_select(ruleset_option, RulesDB.DEFAULT_RULESET)
	_select(advancement_option, "milestone")
	_select(source_option, "map-pack")


func open_for(manifest: Dictionary) -> void:
	is_new = false
	title = "⚙ Campaign settings — %s" % Coerce.to_str(manifest.get("title"), "")
	ok_button_text = "Save"
	title_edit.text = Coerce.to_str(manifest.get("title"), "")
	code_edit.text = Coerce.to_str(manifest.get("code"), "")
	_select(ruleset_option, Coerce.to_str(manifest.get("ruleset"), RulesDB.DEFAULT_RULESET))
	_select(advancement_option, Coerce.to_str(manifest.get("advancement"), "milestone"))
	var src: Variant = manifest.get("source")
	_select(source_option, Coerce.to_str((src as Dictionary).get("kind"), "map-pack") if typeof(src) == TYPE_DICTIONARY else "map-pack")


func fields() -> Dictionary:
	return {"title": title_edit.text.strip_edges(), "code": CampaignStore.safe_name(code_edit.text).replace(" ", "").to_upper(),
		"ruleset": str(ruleset_option.get_selected_metadata()), "advancement": str(advancement_option.get_selected_metadata()),
		"source_kind": str(source_option.get_selected_metadata())}


func _on_ok() -> void:
	if title_edit.text.strip_edges() == "":
		error_label.text = "Give the campaign a title."
		return
	error_label.text = ""
	var f := fields()
	hide()
	saved.emit(f)


static func _select(o: OptionButton, value: String) -> void:
	for i in o.item_count:
		if str(o.get_item_metadata(i)) == value:
			o.select(i)
			return


static func _row(grid: GridContainer, label: String, field: Control) -> void:
	var l := Label.new()
	l.text = label
	l.theme_type_variation = &"LauncherDim"
	grid.add_child(l)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(field)
