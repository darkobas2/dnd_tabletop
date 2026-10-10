class_name EncounterMarkers
extends Control

## Creatures drawn over a MapGridPreview: monsters red, PCs blue, allies green, summons in their colour, hidden ones hollow.

var preview: MapGridPreview = null
## [{position: Vector2i, size: int, is_player, is_visible, name, color?}].
var creatures: Array[Dictionary] = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	resized.connect(queue_redraw)


func set_creatures(list: Array[CreatureState]) -> void:
	creatures.clear()
	for c in list:
		var d := {"position": c.position, "size": c.get_footprint(), "is_player": c.is_player, "is_visible": c.is_visible,
			"name": c.name}
		if c.summoned_by != "":
			d["color"] = Color.from_string(c.summon_color, LauncherStyle.GOLD)
		elif c.is_ally():
			d["color"] = LauncherStyle.ALLY_GREEN
		creatures.append(d)
	queue_redraw()


func _draw() -> void:
	if preview == null or preview.texture == null or creatures.is_empty():
		return
	var r := preview.map_rect()
	var k := preview.scale_factor()
	if k <= 0.0:
		return
	# scale_factor() maps the calibration's image pixels (else the preview texture's) to the screen.
	var cal := preview.calibration
	var cell := (r.size.x / k) / float(maxi(1, preview.cols))
	var origin := Vector2.ZERO
	if not cal.is_empty():
		cell = float(cal["cell_px"])
		origin = cal["origin"]
	var font := get_theme_default_font()
	for c: Dictionary in creatures:
		var n := maxi(1, int(c["size"]))
		var p: Vector2i = c["position"]
		var center := r.position + (origin + (Vector2(p) + Vector2(n, n) * 0.5) * cell) * k
		var radius := maxf(3.0, cell * k * n * 0.38)
		var color: Color = c.get("color", LauncherStyle.PC_BLUE if c["is_player"] else LauncherStyle.NPC_RED)
		if c["is_visible"]:
			draw_circle(center, radius, Color(color, 0.85))
			draw_arc(center, radius, 0.0, TAU, 24, Color(0, 0, 0, 0.7), 1.0, true)
		else:
			draw_circle(center, radius, Color(0, 0, 0, 0.35))
			draw_arc(center, radius, 0.0, TAU, 24, color, 2.0, true)
		var initial := str(c["name"]).left(1).to_upper()
		var fs := clampi(int(radius * 1.2), 8, 14)
		if radius >= 6.0 and font != null:
			var w := font.get_string_size(initial, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			draw_string(font, center + Vector2(-w * 0.5, fs * 0.35), initial, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
