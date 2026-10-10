class_name HandoutShowButton
extends MenuButton

## "📨 Show ▾": everyone, or one player's phone (HandoutShow.targets()), listed fresh each time it opens.

signal picked(seats: PackedStringArray)

const OFF_ID := 999

var _targets: Array[Dictionary] = []


func _init(label: String = "📨 Show ▾") -> void:
	text = label
	flat = false
	focus_mode = Control.FOCUS_NONE
	tooltip_text = "Show it on the players' phones and the TV: to everyone, or to one player only"
	about_to_popup.connect(_fill)
	get_popup().id_pressed.connect(func(i: int) -> void:
		if i >= 0 and i < _targets.size():
			picked.emit(_targets[i]["seats"]))


func _fill() -> void:
	_targets = HandoutShow.targets()
	var p := get_popup()
	p.clear()
	for i in _targets.size():
		p.add_item(str(_targets[i]["label"]), i)
	if not HandoutShow.server_running():
		p.add_separator()
		p.add_item("The player view is off: 📡 Players starts it", OFF_ID)
		p.set_item_disabled(p.item_count - 1, true)
