class_name GridCalibrationPanel
extends PanelContainer

## "Calibrate grid…" on the 2D table: the DM drags a rectangle over N × M whole cells (the controller
## reports it through set_rect), picks N and M here, sees the resulting cell size / origin / grid live
## (candidate_changed drives the table's preview), and applies it through Session.calibrate_grid — saved
## for the map, so 3D and the player view follow at once. Auto-detect runs the printed-grid detector on a
## worker thread without touching the table until Apply.

## The lattice to preview ({} = none).
signal candidate_changed(cal: Dictionary)
## The DM changed how many cells the rectangle covers.
signal counts_changed(n: Vector2i)
## The candidate was applied (and saved).
signal applied(cal: Dictionary)
signal cancelled()

const WIDTH := 330.0
## Autowrap labels need a width of their own, or a container sizes them at 0 px (one letter per line).
const TEXT_WIDTH := WIDTH - 26.0

var cols_spin: SpinBox
var rows_spin: SpinBox
var apply_btn: Button
var cancel_btn: Button
var detect_btn: Button
var swap_btn: Button
var reset_btn: Button
## The dragged rectangle in map pixels (no area = none yet).
var rect: Rect2 = Rect2()
## What Apply would use (MapCalibration keys); {} while nothing was measured.
var candidate: Dictionary = {}
var map_px: Vector2 = Vector2.ZERO

var _hint: Label
var _values: Label
var _warning: Label
var _detect_task: int = -1


func _init() -> void:
	name = "GridCalibrationPanel"
	visible = false
	custom_minimum_size = Vector2(WIDTH, 0)
	var sb := ThemeBuilder.box(Color(ThemeBuilder.SURFACE, 0.96), ThemeBuilder.GOLD, 8, 12, 10)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 8
	add_theme_stylebox_override("panel", sb)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)
	var title := Label.new()
	title.text = "▦ Calibrate grid"
	title.theme_type_variation = &"HeaderLabel"
	box.add_child(title)
	_hint = Label.new()
	_hint.theme_type_variation = &"DimLabel"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.custom_minimum_size = Vector2(TEXT_WIDTH, 0)
	_hint.text = "Drag a rectangle over whole cells of the map (as many as you like, corner to corner), then say how many cells it covers."
	box.add_child(_hint)
	var counts_row := HBoxContainer.new()
	counts_row.add_theme_constant_override("separation", 6)
	box.add_child(counts_row)
	var l := Label.new()
	l.text = "Rectangle covers"
	counts_row.add_child(l)
	cols_spin = _spin(counts_row, 5, "Columns inside the dragged rectangle")
	var x := Label.new()
	x.text = "×"
	x.theme_type_variation = &"DimLabel"
	counts_row.add_child(x)
	rows_spin = _spin(counts_row, 3, "Rows inside the dragged rectangle")
	var c := Label.new()
	c.text = "cells"
	c.theme_type_variation = &"DimLabel"
	counts_row.add_child(c)
	_values = Label.new()
	_values.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_values.custom_minimum_size = Vector2(TEXT_WIDTH, 0)
	box.add_child(_values)
	_warning = Label.new()
	_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_warning.custom_minimum_size = Vector2(TEXT_WIDTH, 0)
	_warning.add_theme_color_override("font_color", ThemeBuilder.WARN)
	_warning.visible = false
	box.add_child(_warning)
	var tools := HBoxContainer.new()
	tools.add_theme_constant_override("separation", 6)
	box.add_child(tools)
	detect_btn = _button(tools, "Auto-detect", "Look for a printed grid on the map (worker thread; nothing changes until Apply)", _autodetect)
	swap_btn = _button(tools, "⇄ Swap", "Exchange columns and rows of the current grid (V1 grid)", _swap)
	reset_btn = _button(tools, "Reset", "Forget the saved calibration of this map: the printed grid or the file name decides again", _reset)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	box.add_child(actions)
	apply_btn = _button(actions, "Apply & save", "Use this grid on the table and save it for the map (3D and the player view follow)", _apply)
	apply_btn.theme_type_variation = &"AccentButton"
	apply_btn.disabled = true
	cancel_btn = _button(actions, "Cancel", "Leave the tool; the grid stays as it is (Esc)", func() -> void: close(true))
	cols_spin.value_changed.connect(func(_v: float) -> void: _on_counts_edited())
	rows_spin.value_changed.connect(func(_v: float) -> void: _on_counts_edited())


func _spin(parent: Control, value: int, tip: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = 1
	s.max_value = 200
	s.value = value
	s.custom_minimum_size = Vector2(70, 0)
	s.tooltip_text = tip
	s.select_all_on_focus = true
	parent.add_child(s)
	return s


func _button(parent: Control, text: String, tip: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b


## The number of cells the rectangle covers (both spin boxes).
func counts() -> Vector2i:
	return Vector2i(int(cols_spin.value), int(rows_spin.value))


## Shows the panel for the open map (its current calibration is described until a rectangle is dragged).
func open() -> void:
	rect = Rect2()
	candidate = {}
	# no measuring on the placeholder board: the size is known once Session.calibration exists
	map_px = Session.encounter.geometry.map_px if Session.encounter != null and not Session.calibration.is_empty() else Vector2.ZERO
	_stop_detection()
	_refresh()
	visible = true


## Hides the panel; [param cancel] also tells the controller to drop the preview.
func close(cancel: bool = false) -> void:
	_stop_detection()
	visible = false
	rect = Rect2()
	candidate = {}
	if cancel:
		cancelled.emit()


func is_open() -> bool:
	return visible


## The rectangle the DM dragged (map pixels); one without area clears the measurement.
func set_rect(r: Rect2) -> void:
	rect = r
	if rect.size.x >= 2.0 and rect.size.y >= 2.0:
		_recompute()
	elif not candidate.is_empty():
		_set_candidate({})
	else:
		_refresh()


func set_counts(n: Vector2i) -> void:
	cols_spin.set_value_no_signal(maxi(1, n.x))
	rows_spin.set_value_no_signal(maxi(1, n.y))
	counts_changed.emit(counts())
	_recompute()


## The current table grid described (what Apply would replace).
func _current() -> Dictionary:
	return Session.get_grid_calibration() if Session.encounter != null else {}


## The candidate from the rectangle and the counts (nothing changes without a rectangle).
func _recompute() -> void:
	if rect.size.x >= 2.0 and rect.size.y >= 2.0 and map_px.x > 0.0:
		_set_candidate(MapCalibration.from_rect(rect, counts(), map_px), MapCalibration.rect_warning(rect, counts()))


func _set_candidate(cal: Dictionary, warning: String = "") -> void:
	candidate = cal
	_warning.text = warning
	_warning.visible = warning != ""
	_refresh()
	candidate_changed.emit(candidate)


func _refresh() -> void:
	var cur := _current()
	if not candidate.is_empty():
		_values.text = "New grid: %.2f px cells · origin (%.1f, %.1f) · %d × %d" % [float(candidate["cell_px"]),
			(candidate["origin"] as Vector2).x, (candidate["origin"] as Vector2).y, int(candidate["cols"]), int(candidate["rows"])]
		_values.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	elif _detect_task >= 0:
		_values.text = "Looking for a printed grid…"
		_values.add_theme_color_override("font_color", ThemeBuilder.TEXT_DIM)
	elif cur.is_empty():
		_values.text = "The map is still loading."
		_values.add_theme_color_override("font_color", ThemeBuilder.TEXT_DIM)
	else:
		_values.text = "Now: %s · %.2f px cells · %d × %d" % [MapCalibration.kind_label(cur), float(cur["cell_px"]), int(cur["cols"]), int(cur["rows"])]
		_values.add_theme_color_override("font_color", ThemeBuilder.TEXT_DIM)
	apply_btn.disabled = candidate.is_empty()
	detect_btn.disabled = _detect_task >= 0 or map_px.x <= 0.0
	detect_btn.text = "Analysing…" if _detect_task >= 0 else "Auto-detect"
	swap_btn.disabled = cur.is_empty()
	reset_btn.disabled = cur.is_empty() or not bool(cur.get("saved", false))


func _on_counts_edited() -> void:
	counts_changed.emit(counts())
	_recompute()


func _swap() -> void:
	var cur := _current()
	if cur.is_empty():
		return
	_set_candidate(MapCalibration.swapped(cur))


func _reset() -> void:
	var err: Error = Session.reset_grid_calibration()
	if err != OK:
		_warning.text = "Could not remove the saved grid: " + Session.last_error
		_warning.visible = true
		return
	rect = Rect2()
	_set_candidate({})


func _apply() -> void:
	if candidate.is_empty():
		return
	var cal := candidate.duplicate()
	var err: Error = Session.calibrate_grid(cal, true)
	if err != OK:
		_warning.text = "Not applied: " + Session.last_error
		_warning.visible = true
		return
	close()
	applied.emit(cal)


## GridDetector on the worker pool (Media.run_async): the result becomes the candidate, previewed but not applied.
func _autodetect() -> void:
	if _detect_task >= 0 or Session.encounter == null or map_px.x <= 0.0:
		return
	var image := MapCalibration.analysis_image(Session.map_path)
	if image == "":
		_warning.text = "No image to analyse (an animated map needs a poster)."
		_warning.visible = true
		return
	var hint := MapCalibration.hint_for(Session.map_path.get_file(), Session.get_map_settings())
	var media := MediaService.get_instance()
	if media == null:
		return
	rect = Rect2()
	_detect_task = media.run_async(MapCalibration.detect_job.bind(image, map_px, hint, MapCalibration.cache_dir()), _on_detected)
	_refresh()


func _on_detected(result: Variant) -> void:
	if _detect_task < 0:
		return # closed meanwhile
	_detect_task = -1
	if typeof(result) != TYPE_DICTIONARY or (result as Dictionary).has("error") or (result as Dictionary).is_empty():
		_warning.text = str((result as Dictionary).get("error", "no result")) if typeof(result) == TYPE_DICTIONARY else "no result"
		_warning.visible = true
		_refresh()
		return
	var cal: Dictionary = result
	var warning := "" if str(cal.get("source", "")) == "detected" else "No printed grid found: this is %s." % MapCalibration.kind_label(cal)
	_set_candidate(cal, warning)


func _stop_detection() -> void:
	_detect_task = -1 # a late result is ignored


func _exit_tree() -> void:
	_stop_detection()
