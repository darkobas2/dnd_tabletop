class_name FigureProgressPanel
extends CanvasLayer

## The 3D figures on their way from 5e.illegal.audio (SiteFigures), bottom right over every screen: one row per figure
## with its step and a progress bar; a finished one says so for a while, a failed one stays until closed.

const WIDTH := 330.0
const COLOR_TEXT := Color("#e2e8f0")
const COLOR_DIM := Color("#94a3b8")
const COLOR_DONE := Color("#4ade80")
const COLOR_FAIL := Color("#fca5a5")
const STAGES := {
	"starting": "starting", "waiting for the GPU": "waiting for the server", "views": "drawing the front view",
	"mesh": "building the 3D shape", "rig": "rigging: idle, walk, attack, hit", "upload": "almost done",
}

var figures: SiteFigures
var _panel: PanelContainer
var _rows: VBoxContainer


func _ready() -> void:
	layer = 90
	_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.08, 0.1, 0.94)
	sb.border_color = Color("#32384a")
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(10)
	_panel.add_theme_stylebox_override("panel", sb)
	_panel.custom_minimum_size = Vector2(WIDTH, 0)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_panel)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 8)
	_panel.add_child(_rows)
	figures.changed.connect(_refresh)
	_refresh()


## Bottom right, as tall as its rows (wrapped labels know their height only after a layout pass).
func _process(_delta: float) -> void:
	if not visible:
		return
	var want := _panel.get_combined_minimum_size()
	var at := get_viewport().get_visible_rect().size - want - Vector2(16, 16)
	if _panel.size != want or _panel.position != at:
		_panel.size = want
		_panel.position = at


## The step in words: "waiting: 2 ahead", "building the 3D shape", "✓ ready on the 3D table"...
static func status_text(j: Dictionary) -> String:
	match str(j["status"]):
		"uploading":
			return "sending the token"
		"queued":
			var ahead := int(j.get("position", 1)) - 1
			return "next in line" if ahead <= 0 else "waiting: %d ahead" % ahead
		"working":
			return str(STAGES.get(str(j["stage"]), str(j["stage"])))
		"downloading":
			return "downloading"
		"done":
			return "✓ ready on the 3D table"
		_:
			return str(j["message"])


func _refresh() -> void:
	for c in _rows.get_children():
		c.queue_free()
	visible = not figures.jobs.is_empty()
	if not visible:
		return
	var head := Label.new()
	head.text = "🗿 3D figures"
	head.add_theme_color_override("font_color", COLOR_DIM)
	_rows.add_child(head)
	for j in figures.jobs:
		_rows.add_child(_row(j))



func _row(j: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	var top := HBoxContainer.new()
	box.add_child(top)
	var title := Label.new()
	title.text = str(j["name"])
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	title.add_theme_color_override("font_color", COLOR_TEXT)
	top.add_child(title)
	if str(j["status"]) == "failed":
		var again := Button.new()
		again.text = "↻"
		again.flat = true
		again.focus_mode = Control.FOCUS_NONE
		again.tooltip_text = "Try again"
		var k := int(j["key"])
		again.pressed.connect(func() -> void: figures.retry(k))
		top.add_child(again)
	var close := Button.new()
	close.text = "✕"
	close.flat = true
	close.focus_mode = Control.FOCUS_NONE
	var open := str(j["status"]) in SiteFigures.OPEN
	close.tooltip_text = "Stop making this figure" if open else "Close"
	var key := int(j["key"])
	close.pressed.connect(func() -> void: figures.dismiss(key))
	top.add_child(close)
	var status := Label.new()
	status.text = status_text(j)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.custom_minimum_size = Vector2(WIDTH - 20, 0)
	var st := str(j["status"])
	status.add_theme_color_override("font_color", COLOR_DONE if st == "done" else COLOR_FAIL if st == "failed" else COLOR_DIM)
	box.add_child(status)
	if open:
		var bar := ProgressBar.new()
		bar.min_value = 0
		bar.max_value = 100
		bar.value = float(j["progress"]) * 100.0
		bar.custom_minimum_size = Vector2(0, 14)
		bar.show_percentage = false
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color("#14161f")
		bg.border_color = Color("#32384a")
		bg.set_border_width_all(1)
		bg.set_corner_radius_all(4)
		var fill := StyleBoxFlat.new()
		fill.bg_color = Color("#fbbf24")
		fill.set_corner_radius_all(4)
		bar.add_theme_stylebox_override("background", bg)
		bar.add_theme_stylebox_override("fill", fill)
		box.add_child(bar)
	return box
