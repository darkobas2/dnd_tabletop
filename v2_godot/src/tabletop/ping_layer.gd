class_name PingLayer
extends Node2D

## Where players point from their phones (PlayerView.ping): rings and the player's name on the cell for a few seconds.

const SECONDS := 3.0
const COLOR := Color("#fbbf24")

var _pings: Array[Dictionary] = []
var _pv: Node = null


func _ready() -> void:
	set_process(false)
	_pv = get_node_or_null(^"/root/PlayerView")
	if _pv != null:
		_pv.connect("ping", add_ping)


func _exit_tree() -> void:
	if _pv != null and _pv.is_connected("ping", add_ping):
		_pv.disconnect("ping", add_ping)


## Shows a ping on [param cell] by [param who].
func add_ping(cell: Vector2i, who: String) -> void:
	var s := get_node_or_null(^"/root/Session")
	var enc: EncounterState = s.get("encounter") if s != null else null
	if enc == null or enc.geometry == null:
		return
	_pings.append({"pos": enc.geometry.cell_center(cell), "cell": enc.geometry.cell_px, "name": who, "t0": Time.get_ticks_msec()})
	set_process(true)


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	_pings.assign(_pings.filter(func(p: Dictionary) -> bool: return now - int(p["t0"]) < SECONDS * 1000.0))
	queue_redraw()
	if _pings.is_empty():
		set_process(false)


func _draw() -> void:
	var now := Time.get_ticks_msec()
	var font := ThemeDB.fallback_font
	for p in _pings:
		var age := (now - int(p["t0"])) / (SECONDS * 1000.0)
		var cell := float(p["cell"])
		var fade := 1.0 - age
		for k in 3:
			var f := fposmod(age * 2.0 + k / 3.0, 1.0)
			draw_arc(p["pos"], cell * (0.25 + 1.1 * f), 0.0, TAU, 48, Color(COLOR, (1.0 - f) * fade), maxf(2.0, cell * 0.07))
		draw_circle(p["pos"], cell * 0.12, Color(COLOR, fade))
		var size := maxi(10, int(cell * 0.32))
		draw_string_outline(font, p["pos"] + Vector2(-cell * 2.0, -cell * 0.75), str(p["name"]), HORIZONTAL_ALIGNMENT_CENTER,
			cell * 4.0, size, maxi(2, roundi(size / 5.0)), Color(0, 0, 0, fade))
		draw_string(font, p["pos"] + Vector2(-cell * 2.0, -cell * 0.75), str(p["name"]), HORIZONTAL_ALIGNMENT_CENTER, cell * 4.0,
			size, Color(1, 1, 1, fade))
