class_name CombatLogPanel
extends VBoxContainer

## Log tab: colored, timestamped entries with a type filter, search, Clear and autoscroll.

const SHOW_MAX := 400
const TYPE_LABELS := {"hp": "HP", "temp_hp": "Temp HP"}

var encounter: EncounterState = null
var type_filter: OptionButton
var search_edit: LineEdit
var follow_button: Button
var clear_button: Button
var text_view: RichTextLabel
var count_label: Label


func _init() -> void:
	add_theme_constant_override("separation", 6)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 4)
	add_child(bar)
	type_filter = OptionButton.new()
	type_filter.focus_mode = Control.FOCUS_NONE
	type_filter.tooltip_text = "Show only one kind of event"
	type_filter.add_item("All events")
	type_filter.set_item_metadata(0, "")
	for t in CombatLog.TYPES:
		type_filter.add_item(type_label(t))
		type_filter.set_item_metadata(type_filter.item_count - 1, t)
	type_filter.item_selected.connect(func(_i: int) -> void: rebuild())
	bar.add_child(type_filter)
	search_edit = LineEdit.new()
	search_edit.placeholder_text = "Search…"
	search_edit.clear_button_enabled = true
	search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search_edit.text_changed.connect(func(_t: String) -> void: rebuild())
	bar.add_child(search_edit)
	follow_button = Button.new()
	follow_button.text = "⤓"
	follow_button.tooltip_text = "Follow new entries (autoscroll)"
	follow_button.toggle_mode = true
	follow_button.button_pressed = true
	follow_button.focus_mode = Control.FOCUS_NONE
	follow_button.toggled.connect(func(on: bool) -> void:
		text_view.scroll_following = on
		if on:
			text_view.scroll_to_line(maxi(0, text_view.get_line_count() - 1)))
	bar.add_child(follow_button)
	clear_button = Button.new()
	clear_button.text = "Clear"
	clear_button.tooltip_text = "Clear the combat log"
	clear_button.focus_mode = Control.FOCUS_NONE
	clear_button.pressed.connect(_on_clear_pressed)
	bar.add_child(clear_button)
	text_view = RichTextLabel.new()
	text_view.theme_type_variation = &"LogText"
	text_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	text_view.bbcode_enabled = false
	text_view.scroll_following = true
	text_view.selection_enabled = true
	text_view.focus_mode = Control.FOCUS_NONE
	add_child(text_view)
	count_label = Label.new()
	count_label.theme_type_variation = &"FaintLabel"
	count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	add_child(count_label)


static func type_label(t: String) -> String:
	return TYPE_LABELS.get(t, t.capitalize())


func _exit_tree() -> void:
	bind_encounter(null)


func bind_encounter(enc: EncounterState) -> void:
	if encounter != null:
		if encounter.log_added.is_connected(_on_entry):
			encounter.log_added.disconnect(_on_entry)
		if encounter.log.cleared.is_connected(rebuild):
			encounter.log.cleared.disconnect(rebuild)
	encounter = enc
	if encounter != null:
		encounter.log_added.connect(_on_entry)
		encounter.log.cleared.connect(rebuild)
	rebuild()


## Re-renders the entries that match the filter and the search text.
func rebuild() -> void:
	text_view.clear()
	if encounter == null:
		count_label.text = ""
		return
	var entries := encounter.log.filter(_current_type(), search_edit.text)
	for i in range(maxi(0, entries.size() - SHOW_MAX), entries.size()):
		_append(entries[i])
	_update_count(entries.size())


func _update_count(shown: int) -> void:
	var total := encounter.log.size() if encounter != null else 0
	count_label.text = "%d of %d entries" % [shown, total] if shown != total else "%d entries" % total


func _current_type() -> String:
	return str(type_filter.get_item_metadata(type_filter.selected)) if type_filter.selected >= 0 else ""


func _on_entry(entry: Dictionary) -> void:
	var t := _current_type()
	var needle := search_edit.text.strip_edges().to_lower()
	var matches := (t == "" or str(entry.get("type", "")) == t) and (needle == "" or str(entry.get("text", "")).to_lower().contains(needle))
	if matches:
		_append(entry)
	_update_count(encounter.log.filter(t, search_edit.text).size() if encounter != null else 0)


func _append(entry: Dictionary) -> void:
	var type := str(entry.get("type", "info"))
	text_view.push_color(ThemeBuilder.TEXT_FAINT)
	text_view.add_text(CombatLog.format_time(Coerce.to_float(entry.get("t"), 0.0)) + " ")
	text_view.pop()
	text_view.push_color(CombatLog.color_of(type).lightened(0.3))
	text_view.add_text("[%s] " % type.to_upper())
	text_view.pop()
	text_view.push_color(ThemeBuilder.TEXT)
	text_view.add_text(str(entry.get("text", "")))
	text_view.pop()
	var data: Variant = entry.get("data")
	if typeof(data) == TYPE_DICTIONARY and str((data as Dictionary).get("details", "")) != "":
		text_view.push_color(ThemeBuilder.TEXT_DIM)
		text_view.add_text("  (%s)" % str(data["details"]))
		text_view.pop()
	text_view.newline()


func _on_clear_pressed() -> void:
	if encounter == null or encounter.log.size() == 0:
		return
	ConfirmDialog.ask(self, "Clear the combat log", "Remove all %d log entries? They are also removed from the saved encounter." % encounter.log.size(),
		func() -> void:
			if encounter != null:
				encounter.log.clear(), "Clear log", true)
