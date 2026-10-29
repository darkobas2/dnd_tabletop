class_name Cover3D
extends Node3D

## The DM's cover on the 3D table (EncounterState.hidden): dark violet tiles over the covered cells (the players see
## them black) and the cover tool's stroke. 1 world unit = 1 cell.

const Y := 0.06
const COVER_COLOR := Color(0.05, 0.03, 0.12, 0.62)
const PAINT_COLOR := Color(0.35, 0.22, 0.75, 0.6)
const REVEAL_COLOR := Color(1.0, 0.85, 0.3, 0.45)

var _tiles: MultiMeshInstance3D
var _stroke: MultiMeshInstance3D
var _stroke_material: StandardMaterial3D


func _init() -> void:
	name = "Cover"
	_tiles = _layer("Tiles", COVER_COLOR, 0)
	_stroke = _layer("Stroke", PAINT_COLOR, 1)
	_stroke_material = _stroke.material_override


func refresh(cells: Dictionary) -> void:
	_fill(_tiles, cells.keys(), Y)


func show_stroke(cells: Array, erasing: bool) -> void:
	_stroke_material.albedo_color = REVEAL_COLOR if erasing else PAINT_COLOR
	_fill(_stroke, cells, Y + 0.01)


func clear_stroke() -> void:
	_stroke.multimesh.instance_count = 0


func covered_count() -> int:
	return _tiles.multimesh.instance_count


func _fill(mmi: MultiMeshInstance3D, cells: Array, y: float) -> void:
	var mm := mmi.multimesh
	mm.instance_count = cells.size()
	for i in cells.size():
		var c: Vector2i = cells[i]
		mm.set_instance_transform(i, Transform3D(Basis(), Vector3(c.x + 0.5, y, c.y + 0.5)))


func _layer(layer_name: String, color: Color, priority: int) -> MultiMeshInstance3D:
	var quad := PlaneMesh.new()
	quad.size = Vector2.ONE
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.render_priority = priority
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = quad
	var mmi := MultiMeshInstance3D.new()
	mmi.name = layer_name
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)
	return mmi
