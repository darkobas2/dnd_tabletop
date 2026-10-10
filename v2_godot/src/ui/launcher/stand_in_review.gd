class_name StandInReview
extends PanelContainer

## The pictures of an AI stand-in map job: the one under review with the grid the map keeps drawn over it, the grid check
## (no lines in the picture, lines at the planned size, or other lines and the choice between them), every picture of the
## job, and the actions: use as layout, discard, use this map; after saving, where it went and Animate.

signal result_selected(index: int)
signal grid_use_chosen(use: String)
signal layout_pressed()
signal discard_pressed()
signal use_pressed()
signal animate_pressed()

const THUMB_PX := 120

var preview: MapGridPreview
var results_list: ItemList
var check_label: Label
var grid_row: HBoxContainer
var plan_choice: CheckBox
var drawn_choice: CheckBox
var layout_btn: Button
var discard_btn: Button
var use_btn: Button
## "Instead of <map>": the AI map replaces the encounter's map (which stays as a variant); hidden without one.
var replace_check: CheckBox
var done_box: PanelContainer
var done_label: Label
var animate_btn: Button

var _thumbs: ThumbnailLoader
var _paths := PackedStringArray()
var _filling := false


func _init() -> void:
	theme_type_variation = &"InsetPanel"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var box := SheetUI.vbox(self, 6)
	var head := Label.new()
	head.text = "4  Review"
	head.theme_type_variation = &"HeaderLabel"
	box.add_child(head)
	preview = MapGridPreview.new()
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.custom_minimum_size = Vector2(420, 260)
	preview.empty_text = "The pictures appear here, with the grid over them"
	box.add_child(preview)
	results_list = ItemList.new()
	results_list.icon_mode = ItemList.ICON_MODE_TOP
	results_list.max_columns = 0
	results_list.same_column_width = true
	results_list.fixed_column_width = 112
	results_list.fixed_icon_size = Vector2i(96, 64)
	results_list.custom_minimum_size = Vector2(0, 112)
	results_list.tooltip_text = "This encounter's pictures (kept until 7 days after the last change)"
	results_list.item_selected.connect(func(i: int) -> void: result_selected.emit(i))
	box.add_child(results_list)
	check_label = Label.new()
	check_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	check_label.theme_type_variation = &"DimLabel"
	box.add_child(check_label)
	grid_row = SheetUI.hbox(box, 12)
	grid_row.visible = false
	var group := ButtonGroup.new()
	plan_choice = _choice(group, StandInGrid.USE_PLAN)
	drawn_choice = _choice(group, StandInGrid.USE_DRAWN)
	var actions := SheetUI.hbox(box, 6)
	layout_btn = _button(actions, "↻ Use as layout",
		"The next call keeps this picture's layout: finish a draft at 2K or 4K, or ask for changes", layout_pressed.emit)
	discard_btn = _button(actions, "✕ Discard", "Delete this picture", discard_pressed.emit)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_child(spacer)
	replace_check = CheckBox.new()
	replace_check.focus_mode = Control.FOCUS_NONE
	replace_check.visible = false
	actions.add_child(replace_check)
	use_btn = _button(actions, "✔ Use this map", "Save it into the encounter folder with this grid", use_pressed.emit)
	use_btn.theme_type_variation = &"AccentButton"
	done_box = PanelContainer.new()
	done_box.theme_type_variation = &"CalloutPanel"
	done_box.visible = false
	box.add_child(done_box)
	var drow := SheetUI.hbox(done_box, 10)
	done_label = Label.new()
	done_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	done_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	done_label.add_theme_color_override("font_color", ThemeBuilder.OK)
	drow.add_child(done_label)
	animate_btn = _button(drow, "🎬 Animate…", "Living map (free) or a Veo video (paid) of this map", animate_pressed.emit)
	animate_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_thumbs = ThumbnailLoader.new(THUMB_PX)
	add_child(_thumbs)
	_thumbs.thumb_ready.connect(_on_thumb)


static func _button(parent: Control, text: String, tip: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _choice(group: ButtonGroup, use: String) -> CheckBox:
	var c := CheckBox.new()
	c.button_group = group
	c.focus_mode = Control.FOCUS_NONE
	c.toggled.connect(func(on: bool) -> void:
		if on and not _filling:
			grid_use_chosen.emit(use))
	grid_row.add_child(c)
	return c


## Every picture of the job: [param results] (job entries) with their files [param paths].
func show_results(results: Array, paths: PackedStringArray) -> void:
	results_list.clear()
	_paths = paths
	var missing := PackedStringArray()
	for i in results.size():
		var r: Dictionary = results[i]
		results_list.add_item("%d · %s %s" % [i + 1, "Draft" if StandInCatalog.is_draft(String(r.get("size", ""))) else "Final",
			r.get("size", "")])
		var tip := "%s · %s · %d × %d squares · %s" % [PortraitCatalog.label(String(r.get("model", ""))), r.get("size", ""),
			int(r.get("cols", 0)), int(r.get("rows", 0)), PortraitCatalog.format_usd(float(r.get("cost_usd", 0.0)))]
		if String(r.get("layout", "")) != "":
			tip += " · from your " + ("sketch" if r["layout"] == StandInPrompts.LAYOUT_SKETCH else "draft")
		results_list.set_item_tooltip(i, tip)
		var tex := _thumbs.get_cached(paths[i]) if i < paths.size() else null
		if tex != null:
			results_list.set_item_icon(i, tex)
		elif i < paths.size():
			missing.append(paths[i])
	results_list.visible = not results.is_empty()
	if not missing.is_empty():
		_thumbs.request(missing)


## The picture under review (StandInPipeline.current; {} = none) and whether pictures exist at all.
func show_current(cur: Dictionary, any: bool) -> void:
	_filling = true
	done_box.visible = false
	if cur.is_empty():
		preview.texture = null
		preview.calibration = {}
		check_label.text = "Pick a picture below." if any else ""
		grid_row.visible = false
		_filling = false
		return
	preview.texture = ImageTexture.create_from_image(cur["preview"])
	preview.calibration = cur["cal"]
	preview.cols = int(cur["cols"])
	preview.rows = int(cur["rows"])
	var chk: Dictionary = cur["check"]
	var info: Dictionary = cur["info"]
	var asked := "%d × %d" % [int(info.get("cols", 0)), int(info.get("rows", 0))]
	match String(chk.get("kind", "")):
		StandInGrid.KIND_MATCHES:
			check_label.text = "Grid check: the picture has grid lines at the planned size; the map is aligned to them (%d × %d squares)." % [
				int(cur["cols"]), int(cur["rows"])]
		StandInGrid.KIND_DIFFERS:
			check_label.text = "Grid check: the picture has its own grid lines, %.0f px apart (%d × %d squares, %d%% sure). Which grid should the map keep?" % [
				float(chk["cell"]), int(chk["cols"]), int(chk["rows"]), roundi(float(chk.get("confidence", 0.0)) * 100.0)]
		_:
			var cut := (cur["raw"] as Image).get_size() - (cur["image"] as Image).get_size()
			var trim := ""
			if cut != Vector2i.ZERO:
				trim = " (%s trimmed to whole squares)" % ("%d px of the height" % cut.y if cut.x == 0 else (
					"%d px of the width" % cut.x if cut.y == 0 else "%d × %d px" % [cut.x, cut.y]))
			check_label.text = "Grid check: no grid lines in the picture. The map gets your exact %s grid%s." % [asked, trim]
	check_label.add_theme_color_override("font_color", ThemeBuilder.WARN if chk.get("kind") == StandInGrid.KIND_DIFFERS else ThemeBuilder.TEXT_DIM)
	grid_row.visible = chk.get("kind") == StandInGrid.KIND_DIFFERS
	plan_choice.text = "Your %s grid" % asked
	drawn_choice.text = "The lines in the picture (%d × %d)" % [int(chk.get("cols", 0)), int(chk.get("rows", 0))]
	plan_choice.set_pressed_no_signal(cur.get("use") == StandInGrid.USE_PLAN)
	drawn_choice.set_pressed_no_signal(cur.get("use") == StandInGrid.USE_DRAWN)
	var index := int(cur["index"])
	if index < results_list.item_count:
		results_list.select(index)
	_filling = false


## The encounter's map [param file] ("" = none): the AI map may replace it.
func set_main_map(file: String) -> void:
	replace_check.visible = file != ""
	replace_check.button_pressed = false
	replace_check.text = "Instead of %s" % (file.get_basename().left(28) + ("…" if file.get_basename().length() > 28 else ""))
	replace_check.tooltip_text = "The AI map becomes the encounter's map; %s stays as a variant (a library map's link is left as it is)" % file


func show_saved(text: String) -> void:
	done_label.text = text
	done_box.visible = true


## [param saved_as]: the file the picture under review was saved as ("" = not yet); [param saving]: "Use this map" is
## writing it, so nothing here may change the picture or its grid.
func set_actions(has_current: bool, busy: bool, can_save: bool, saved_as: String = "", saving: bool = false) -> void:
	layout_btn.disabled = not has_current or busy or saving
	discard_btn.disabled = not has_current or busy or saving
	use_btn.disabled = not has_current or busy or saving or not can_save or saved_as != ""
	use_btn.tooltip_text = "Saved as %s" % saved_as if saved_as != "" else "Save it into the encounter folder with this grid"
	plan_choice.disabled = saving
	drawn_choice.disabled = saving
	replace_check.disabled = saving or saved_as != ""
	for i in results_list.item_count:
		results_list.set_item_disabled(i, saving)


func _on_thumb(path: String, tex: Texture2D) -> void:
	var i := _paths.find(path)
	if tex != null and i >= 0 and i < results_list.item_count:
		results_list.set_item_icon(i, tex)
