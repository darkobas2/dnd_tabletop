class_name LevelMap
extends RefCounted

## A generated level (DungeonGen) saved as an ordinary map: a top-down picture painted from the same stone, wood
## and dirt the 3D table uses ("<name> - CxR.png", so the 2D table and V1 read its grid), its walls in the folder's
## config.json, and the layout in the adventure's maps[file].layout_3d, which the 3D table builds real floors and
## props from.

const KEY := "layout_3d"
const VERSION := 1
const FLOOR_TEXTURES := {"stone": "stone_tiles_02", "wood": "old_planks_02", "dirt": "dirt_floor"}
const WALL_TEXTURE := "castle_brick_07"


## Writes the level into [param dir]: {ok, path, error}.
static func create(dir: String, level_name: String, level: Dictionary, cell_px: int = 64) -> Dictionary:
	var cols: int = level["cols"]
	var rows: int = level["rows"]
	var file := "%s - %dx%d.png" % [level_name, cols, rows]
	var path := ConfigManager.absolute_path(dir).path_join(file)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var img := render(level, cell_px)
	if img.save_png(path) != OK:
		return {"ok": false, "path": path, "error": "cannot write " + path}
	var enc := ConfigManager.load_encounter(path.get_base_dir(), file)
	for c: Vector2i in level["walls"]:
		enc.set_wall(c, true)
	if ConfigManager.save_encounter(enc) != OK:
		return {"ok": false, "path": path, "error": ConfigManager.last_error}
	var adv := ConfigManager.adventure_dir_for(path)
	var err := ConfigManager.set_map_entry(adv, file, {KEY: to_json(level)},
		{"w": cols, "h": rows, "scale": 1.0, "scan_data": {}})
	# the grid is known: never left to the detector (the floor textures repeat every 2 cells)
	var cal := MapCalibration.from_fields({"cell_px": float(cell_px), "origin": Vector2.ZERO, "cols": cols, "rows": rows,
		"notes": "generated level"}, Vector2(img.get_size()))
	if err == OK:
		err = MapCalibration.save(adv, file, cal)
	if err != OK:
		return {"ok": false, "path": path, "error": ConfigManager.last_error}
	return {"ok": true, "path": path, "error": ""}


## The stored form: cells as [x, y] lists.
static func to_json(level: Dictionary) -> Dictionary:
	var floors := {}
	for c: Vector2i in level["floors"]:
		var kind := str(level["floors"][c])
		if not floors.has(kind):
			floors[kind] = []
		(floors[kind] as Array).append([c.x, c.y])
	var feats := []
	for f: Dictionary in level["features"]:
		feats.append({"kind": f["kind"], "note": f.get("note", ""), "cells": _cells_json(f["cells"])})
	var out := {"version": VERSION, "setting": str(level.get("setting", "dungeon")), "floors": floors, "features": feats, "party_cells": _cells_json(level.get("party_cells", [])),
		"monster_cells": _cells_json(level.get("monster_cells", []))}
	if bool(level.get("rendered", false)):
		out["rendered"] = true
	return out


## A map entry's layout: {floors: {Vector2i: kind}, features: [{kind, cells: Array[Vector2i], note}], setting,
## party_cells, monster_cells, rendered (the picture is a Blender render: floors and props are in it)}; {} without one.
static func layout_of(entry: Dictionary) -> Dictionary:
	var raw: Variant = entry.get(KEY)
	if typeof(raw) != TYPE_DICTIONARY:
		return {}
	var floors := {}
	var fl: Variant = (raw as Dictionary).get("floors")
	if typeof(fl) == TYPE_DICTIONARY:
		for kind: String in fl:
			for c: Variant in (fl[kind] if typeof(fl[kind]) == TYPE_ARRAY else []):
				floors[Coerce.to_cell(c, Vector2i(-1, -1))] = kind
	floors.erase(Vector2i(-1, -1))
	var feats: Array[Dictionary] = []
	for f: Variant in ((raw as Dictionary)["features"] if typeof((raw as Dictionary).get("features")) == TYPE_ARRAY else []):
		if typeof(f) != TYPE_DICTIONARY:
			continue
		var cells: Array[Vector2i] = []
		for c: Variant in ((f as Dictionary)["cells"] if typeof((f as Dictionary).get("cells")) == TYPE_ARRAY else []):
			cells.append(Coerce.to_cell(c, Vector2i(-1, -1)))
		feats.append({"kind": Coerce.to_str((f as Dictionary).get("kind"), ""), "cells": cells,
			"note": Coerce.to_str((f as Dictionary).get("note"), "")})
	var setting := Coerce.to_str((raw as Dictionary).get("setting"), "dungeon")
	return {"floors": floors, "features": feats, "setting": setting if setting in CampaignTemplate.SETTINGS else "dungeon",
		"party_cells": _cells_of((raw as Dictionary).get("party_cells")),
		"monster_cells": _cells_of((raw as Dictionary).get("monster_cells")),
		"rendered": typeof((raw as Dictionary).get("rendered")) == TYPE_BOOL and bool((raw as Dictionary)["rendered"])}


static func _cells_of(raw: Variant) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c: Variant in (raw if typeof(raw) == TYPE_ARRAY else []):
		var cell := Coerce.to_cell(c, Vector2i(-1, -1))
		if cell.x >= 0 and cell.y >= 0:
			out.append(cell)
	return out


## The top-down picture: textured floors (one texture tile per 2 cells, as in 3D), dark masonry walls with a
## shadow line, water, doors, pillars, furniture and fires as simple shapes.
static func render(level: Dictionary, cell_px: int) -> Image:
	var cols: int = level["cols"]
	var rows: int = level["rows"]
	var img := Image.create(cols * cell_px, rows * cell_px, false, Image.FORMAT_RGB8)
	var cave := str(level.get("setting", "")) == "cave"
	var wall_tex := _tile(WALL_TEXTURE, cell_px * 2)
	var floor_tex := {}
	for kind: String in FLOOR_TEXTURES:
		floor_tex[kind] = _tile(FLOOR_TEXTURES[kind], cell_px * 2)
	var walls := {}
	for c: Vector2i in level["walls"]:
		walls[c] = true
	for y in rows:
		for x in cols:
			var c := Vector2i(x, y)
			var src: Image = wall_tex if walls.has(c) else floor_tex.get(str(level["floors"].get(c, "stone")), floor_tex["stone"])
			var r := Rect2i((x % 2) * cell_px, (y % 2) * cell_px, cell_px, cell_px)
			img.blit_rect(src, r, Vector2i(x * cell_px, y * cell_px))
			if walls.has(c):
				_shade(img, Rect2i(x * cell_px, y * cell_px, cell_px, cell_px), 0.62 if cave else 0.45)
	# wall edges: a dark line and a soft shadow on the floor
	for c: Vector2i in walls:
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n := c + d
			if n.x < 0 or n.y < 0 or n.x >= cols or n.y >= rows or walls.has(n):
				continue
			var e := cell_px / 10
			var edge := Rect2i(n.x * cell_px, n.y * cell_px, cell_px, cell_px)
			match d:
				Vector2i(1, 0): edge = Rect2i(n.x * cell_px, n.y * cell_px, e, cell_px)
				Vector2i(-1, 0): edge = Rect2i((n.x + 1) * cell_px - e, n.y * cell_px, e, cell_px)
				Vector2i(0, 1): edge = Rect2i(n.x * cell_px, n.y * cell_px, cell_px, e)
				_: edge = Rect2i(n.x * cell_px, (n.y + 1) * cell_px - e, cell_px, e)
			_shade(img, edge, 0.55)
	for f: Dictionary in level["features"]:
		for c: Vector2i in f["cells"]:
			var r := Rect2i(c.x * cell_px, c.y * cell_px, cell_px, cell_px)
			match str(f["kind"]):
				"water":
					_tint(img, r, Color(0.1, 0.25, 0.35), 0.65)
				"pit":
					_tint(img, r.grow(-cell_px / 8), Color(0.02, 0.02, 0.02), 0.85)
				"door":
					_tint(img, r.grow(-cell_px / 6), Color(0.38, 0.24, 0.12), 0.9)
				"pillar":
					_disc(img, r, Color(0.5, 0.48, 0.45))
				"fire":
					_disc(img, r.grow(-cell_px / 6), Color(0.95, 0.55, 0.15))
				"furniture", "rubble", "bridge":
					_tint(img, r.grow(-cell_px / 7), Color(0.33, 0.24, 0.16) if str(f["kind"]) != "rubble" else Color(0.4, 0.4, 0.38), 0.75)
	return img


static func _tile(tex_name: String, size: int) -> Image:
	var img := Image.load_from_file(ProjectSettings.globalize_path(TableLook3D.PBR_DIR.path_join(tex_name + "_diff.jpg")))
	if img == null or img.is_empty():
		img = Image.create(size, size, false, Image.FORMAT_RGB8)
		img.fill(Color(0.4, 0.38, 0.35))
	img.convert(Image.FORMAT_RGB8)
	img.resize(size, size, Image.INTERPOLATE_LANCZOS)
	return img


static func _shade(img: Image, r: Rect2i, k: float) -> void:
	_tint(img, r, Color.BLACK, k)


static func _tint(img: Image, r: Rect2i, color: Color, k: float) -> void:
	r = r.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			img.set_pixel(x, y, img.get_pixel(x, y).lerp(color, k))


static func _disc(img: Image, r: Rect2i, color: Color) -> void:
	var c := Vector2(r.get_center())
	var rad := r.size.x * 0.38
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var d := Vector2(x, y).distance_to(c)
			if d < rad:
				img.set_pixel(x, y, color.darkened(0.25 * d / rad))


static func _cells_json(cells: Array) -> Array:
	var out := []
	for c: Vector2i in cells:
		out.append([c.x, c.y])
	return out
