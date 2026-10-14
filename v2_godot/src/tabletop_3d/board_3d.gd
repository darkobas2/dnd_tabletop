class_name Board3D
extends Node3D

## The board (cols x rows cells from the origin, 1 unit = 1 cell) with the grid, the map plane (a MapLayer in
## a SubViewport, so video and living maps animate) laid where the calibrated grid puts it, and the table.

signal board_ready(board_size: Vector2)
## The grid changed after board_ready (calibration): the board, map plane and table were laid out again.
signal layout_changed(board_size: Vector2)
signal texture_changed(texture: Texture2D)
signal map_failed(error: String)
signal video_status_changed(status: StringName, detail: String)
signal transcode_progress(frac: float)
## The living-map analysis of the map is available (MapLayer.living_analyzed).
signal living_analyzed()

const MAX_VIEWPORT_PX := 2048
const GRID_Y := 0.008
const TABLE_PAD := 4.0
const BOARD_COLOR := Color("#1b1f2a")
## Map relief (MapRelief): BASE/_depth/<map file stem>.png raises the map plane into a height field.
const DEPTH_DIR := "_depth"

var map_layer: MapLayer
var map_path := ""
## Board size in cells (the grid's cols x rows).
var board_size := Vector2(20, 20)
## Where the map image lies in cells (its top-left is -origin / cell; slivers may stick out of the board).
var map_rect_cells := Rect2(Vector2.ZERO, Vector2(20, 20))
var grid_visible := false
var map_loaded := false

var _viewport: SubViewport
var _scaler: Node2D
var _plane: MeshInstance3D
var _material: StandardMaterial3D
var _grid: MeshInstance3D
var _grid_material: StandardMaterial3D
var _table: Node3D
var _living := false
var _fallback_tex: Texture2D = null
## Relief heights per vertex ((nx + 1) x (nz + 1) over map_rect_cells); empty = a flat map.
var _heights := PackedFloat32Array()
var _hn := Vector2i.ZERO
var _depth: Image = null


func _init() -> void:
	name = "Board"
	_material = StandardMaterial3D.new()
	_material.albedo_color = BOARD_COLOR
	_material.roughness = 0.85
	_material.metallic = 0.0
	_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_plane = MeshInstance3D.new()
	_plane.name = "Map"
	var plane_mesh := PlaneMesh.new()
	plane_mesh.add_uv2 = true # the stone relief's tiling (set_relief)
	_plane.mesh = plane_mesh
	_plane.material_override = _material
	_plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_plane)
	_grid_material = StandardMaterial3D.new()
	_grid_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_grid_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_grid_material.albedo_color = Color(1.0, 1.0, 1.0, 0.28)
	_grid_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_grid_material.render_priority = 1
	_grid = MeshInstance3D.new()
	_grid.name = "Grid"
	_grid.material_override = _grid_material
	_grid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_grid)


## The torchlit look: a stone relief under the painting (its normals only, so torchlight rakes across the floor).
func set_relief(on: bool) -> void:
	_material.detail_enabled = on
	if on:
		_material.detail_uv_layer = BaseMaterial3D.DETAIL_UV_2
		_material.detail_blend_mode = BaseMaterial3D.BLEND_MODE_MUL
		_material.detail_albedo = _white()
		_material.detail_normal = TableLook3D.pbr_texture("stone_tiles_02", "nor_gl")
		_material.roughness = 0.75
		_update_relief_scale()
	else:
		_material.roughness = 0.85


func _update_relief_scale() -> void:
	var sz := map_rect_cells.size
	_material.uv2_scale = Vector3(sz.x * 0.5, sz.y * 0.5, 1.0) # one stone tile per 2 cells


static func _white() -> Texture2D:
	var img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	img.fill(Color.WHITE)
	return ImageTexture.create_from_image(img)


## Lays out the placeholder board from the encounter's geometry and starts loading the map.
func setup(p_map_path: String) -> void:
	map_path = p_map_path
	_layout(Session.encounter.geometry)
	Session.encounter.geometry_changed.connect(_on_geometry_changed)
	_viewport = SubViewport.new()
	_viewport.name = "MapViewport"
	_viewport.disable_3d = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_viewport)
	_scaler = Node2D.new()
	_viewport.add_child(_scaler)
	map_layer = MapLayer.new()
	map_layer.name = "MapLayer"
	_scaler.add_child(map_layer)
	map_layer.map_ready.connect(_on_map_ready, CONNECT_ONE_SHOT)
	map_layer.map_failed.connect(_on_map_failed, CONNECT_ONE_SHOT)
	map_layer.texture_changed.connect(_on_texture_changed)
	map_layer.video_status_changed.connect(func(s: StringName, d: String) -> void: video_status_changed.emit(s, d))
	map_layer.transcode_progress.connect(func(f: float) -> void: transcode_progress.emit(f))
	map_layer.living_analyzed.connect(func(_coverage: Dictionary, _auto: Dictionary) -> void: living_analyzed.emit())
	map_layer.load_map(map_path)


func _exit_tree() -> void:
	if StandeeMiniature.ground == height_at:
		StandeeMiniature.ground = Callable()
	var enc := Session.encounter
	if enc != null and enc.geometry_changed.is_connected(_on_geometry_changed):
		enc.geometry_changed.disconnect(_on_geometry_changed)


func set_grid_visible(on: bool) -> void:
	grid_visible = on
	_grid.visible = on


func set_living_enabled(on: bool) -> void:
	_living = on
	if map_layer != null and map_layer.is_ready():
		map_layer.set_living_enabled(on)
	_apply_texture()


func is_living_enabled() -> bool:
	return _living


## The texture on the board (also used for wall caps); null on the placeholder board.
func get_map_texture() -> Texture2D:
	return _material.albedo_texture


## Board cell under a ground point (floor, unclamped).
static func cell_of(ground: Vector3) -> Vector2i:
	return Vector2i(floori(ground.x), floori(ground.z))


func _on_map_ready(px: Vector2) -> void:
	if Session.encounter == null:
		return # the table was left before the map decoded
	Session.set_map_pixel_size(px)
	var geo: GridGeometry = Session.encounter.geometry
	map_layer.set_grid_info(geo.cols, geo.rows, geo.cell_px)
	var scale_f := minf(1.0, MAX_VIEWPORT_PX / maxf(px.x, px.y))
	_viewport.size = Vector2i(maxi(1, roundi(px.x * scale_f)), maxi(1, roundi(px.y * scale_f)))
	_scaler.scale = Vector2(_viewport.size) / px
	_layout(geo)
	var living: Dictionary = Session.get_map_settings().get("living", {})
	map_layer.set_living_settings(living)
	_living = bool(living.get("enabled", Session.get_setting("living_map_default")))
	map_layer.set_living_enabled(_living)
	if not _living:
		map_layer.request_living_analysis() # the HUD's settings popover shows this map's values
	map_loaded = true
	_apply_texture()
	board_ready.emit(board_size)


## Nothing playable: a video's sidecar poster if there is one, else the dark board — the grid
## and the miniatures stay usable either way.
func _on_map_failed(error: String) -> void:
	if Session.encounter == null:
		return
	_fallback_tex = AssetScanner.load_map_preview(map_path)
	if _fallback_tex != null:
		Session.set_map_pixel_size(_fallback_tex.get_size())
	_layout(Session.encounter.geometry)
	map_loaded = true
	_apply_texture()
	board_ready.emit(board_size)
	map_failed.emit(error)


func _on_texture_changed(_tex: Texture2D) -> void:
	_apply_texture()


## Direct map texture normally; the SubViewport's texture while the living map animates.
func _apply_texture() -> void:
	var tex: Texture2D = null
	if _living and _viewport != null and map_layer != null and map_layer.is_ready():
		_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		tex = _viewport.get_texture()
	else:
		if _viewport != null:
			_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		if map_layer != null and map_layer.is_ready():
			tex = map_layer.get_map_texture()
		if tex == null:
			tex = _fallback_tex
	_material.albedo_texture = tex
	_material.albedo_color = Color.WHITE if tex != null else BOARD_COLOR
	texture_changed.emit(tex)


## A later calibration (the detector, the DM) moves the grid: lay everything out again.
func _on_geometry_changed(geo: GridGeometry) -> void:
	if not map_loaded:
		return
	if map_layer != null and map_layer.is_ready():
		map_layer.set_grid_info(geo.cols, geo.rows, geo.cell_px)
	_layout(geo)
	layout_changed.emit(board_size)


## Board = the grid; the map plane covers the image where the grid puts it (a placeholder geometry gives
## both the same rectangle).
func _layout(geo: GridGeometry) -> void:
	board_size = Vector2(geo.cols, geo.rows)
	map_rect_cells = Rect2(-geo.origin / geo.cell_px, geo.map_px / geo.cell_px)
	var c := map_rect_cells.get_center()
	_plane.position = Vector3(c.x, 0.0, c.y)
	_build_plane()
	if _material.detail_enabled:
		_update_relief_scale()
	_build_table(Rect2(Vector2.ZERO, board_size).merge(map_rect_cells))
	_build_grid(board_size)


func _build_grid(size: Vector2) -> void:
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for x in range(int(size.x) + 1):
		_grid_line(im, Vector2(x, 0.0), Vector2(x, size.y))
	var j := 0
	while j <= size.y + 0.001: # V1: horizontal lines while they fit on the map
		_grid_line(im, Vector2(0.0, j), Vector2(size.x, j))
		j += 1
	im.surface_end()
	_grid.mesh = im
	_grid.visible = grid_visible


## A grid line; over relief it follows the ground in short steps.
func _grid_line(im: ImmediateMesh, a: Vector2, b: Vector2) -> void:
	var steps := 1 if _heights.is_empty() else maxi(1, ceili(a.distance_to(b) * MapRelief.PER_CELL))
	for i in steps:
		for t in [float(i) / steps, float(i + 1) / steps]:
			var p := a.lerp(b, t)
			im.surface_add_vertex(Vector3(p.x, height_at(p.x, p.y) + GRID_Y * (1.0 if _heights.is_empty() else 3.0), p.y))


## The map's depth estimate ([param img], null = flat): the map plane, grid and minis follow it.
func set_depth(img: Image) -> void:
	_depth = img
	_build_plane()
	_build_grid(board_size)
	StandeeMiniature.ground = height_at if not _heights.is_empty() else Callable()


func has_relief() -> bool:
	return not _heights.is_empty()


## The ground's height at (x, z) in cells: 0 on a flat map.
func height_at(x: float, z: float) -> float:
	if _heights.is_empty():
		return 0.0
	var r := map_rect_cells
	var fx := clampf((x - r.position.x) / r.size.x, 0.0, 1.0) * _hn.x
	var fz := clampf((z - r.position.y) / r.size.y, 0.0, 1.0) * _hn.y
	var ix := mini(int(fx), _hn.x - 1)
	var iz := mini(int(fz), _hn.y - 1)
	var tx := fx - ix
	var tz := fz - iz
	var w := _hn.x + 1
	var top := lerpf(_heights[iz * w + ix], _heights[iz * w + ix + 1], tx)
	var bottom := lerpf(_heights[(iz + 1) * w + ix], _heights[(iz + 1) * w + ix + 1], tx)
	return lerpf(top, bottom, tz)


## The map plane: flat, or a height field over map_rect_cells while there is a depth image.
func _build_plane() -> void:
	var size := map_rect_cells.size
	_heights = PackedFloat32Array()
	if _depth == null or size.x <= 0.0 or size.y <= 0.0:
		var pm := _plane.mesh as PlaneMesh
		if pm == null:
			pm = PlaneMesh.new()
			pm.add_uv2 = true
			_plane.mesh = pm
		pm.size = size
		return
	_hn = Vector2i(maxi(2, ceili(size.x * MapRelief.PER_CELL)), maxi(2, ceili(size.y * MapRelief.PER_CELL)))
	_heights = MapRelief.heights(_depth, _hn)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := _hn.x + 1
	for z in _hn.y + 1:
		for x in w:
			var uv := Vector2(float(x) / _hn.x, float(z) / _hn.y)
			st.set_uv(uv)
			st.set_uv2(uv)
			st.add_vertex(Vector3((uv.x - 0.5) * size.x, _heights[z * w + x], (uv.y - 0.5) * size.y))
	for z in _hn.y:
		for x in _hn.x:
			var i := z * w + x
			st.add_index(i)
			st.add_index(i + 1)
			st.add_index(i + w)
			st.add_index(i + 1)
			st.add_index(i + w + 1)
			st.add_index(i + w)
	st.generate_normals()
	_plane.mesh = st.commit()
	_plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


## BASE/_depth/<stem>.png for the map (its image, or a video's poster; symlinks followed), "" without one.
static func depth_path(p_map_path: String) -> String:
	var img := MapCalibration.analysis_image(p_map_path)
	if img == "":
		return ""
	var abs_img := ConfigManager.absolute_path(img)
	for f in [abs_img, ConfigManager.resolve_link(abs_img)]:
		var p := ConfigManager.get_base_dir().path_join(DEPTH_DIR).path_join((f as String).get_file().get_basename() + ".png")
		if FileAccess.file_exists(p):
			return p
	return ""


## The table under [param area] (board and map together, in cells).
func _build_table(area: Rect2) -> void:
	if _table != null:
		_table.queue_free()
	_table = Node3D.new()
	_table.name = "Table"
	add_child(_table)
	var size := area.size
	var mid := area.get_center()
	var top := MeshInstance3D.new()
	var slab := BoxMesh.new()
	slab.size = Vector3(size.x + TABLE_PAD * 2.0, 0.4, size.y + TABLE_PAD * 2.0)
	top.mesh = slab
	top.position = Vector3(mid.x, -0.22, mid.y)
	top.material_override = TableLook3D.wood_material(false)
	_table.add_child(top)
	var trim_mat := TableLook3D.wood_material(true)
	var t := 0.24
	var h := 0.18
	var rims := [
		[Vector3(mid.x, h * 0.5, area.position.y - t * 0.5), Vector3(size.x + t * 2.0, h, t)],
		[Vector3(mid.x, h * 0.5, area.end.y + t * 0.5), Vector3(size.x + t * 2.0, h, t)],
		[Vector3(area.position.x - t * 0.5, h * 0.5, mid.y), Vector3(t, h, size.y)],
		[Vector3(area.end.x + t * 0.5, h * 0.5, mid.y), Vector3(t, h, size.y)],
	]
	for rim: Array in rims:
		var m := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = rim[1]
		m.mesh = box
		m.position = rim[0]
		m.material_override = trim_mat
		_table.add_child(m)
