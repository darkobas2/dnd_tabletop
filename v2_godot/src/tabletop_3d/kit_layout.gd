class_name KitLayout
extends RefCounted

## Where the 3D kit's pieces go on a map (cells = world units, y = 0 the board): wall panels on every wall cell side
## that faces open floor, posts in the inner corners, doorways, pillars, furniture, rubble, fires, water and pits
## from the layout features (CampaignTemplate.features). Pure: KitDressing3D loads and draws what this plans.
##
## A placement: {piece (kit file stem), pos: Vector3 (centre of the footprint, on the floor), yaw (degrees, 0 = the
## piece's +Z toward the map's bottom), fit: Vector3 (the box it must fit), stretch (true: fill the box exactly,
## else keep its proportions)}. Plus {light: Vector3} for fires and {tint: "water"/"pit", cell: Vector2i} for floors.

const WALL_HEIGHT := 1.0
const WALL_THICK := 0.25
const MAX_LIGHTS := 14
## One wall torch on about every this many panels.
const TORCH_EVERY := 9
const _SIDES: Array[Vector2i] = [Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 0), Vector2i(-1, 0)]

## Note words -> the furniture piece for that feature cell (first match wins).
const FURNITURE_WORDS := [
	[["chest", "coffer", "strongbox"], "chest"],
	[["treasure", "hoard", "gold", "coin"], "chest_gold"],
	[["coffin", "sarcophag", "bier", "casket"], "trunk_large_A"],
	[["bed", "bunk", "cot", "pallet"], "bed_frame"],
	[["barrel", "cask"], "barrel_large"],
	[["keg", "ale", "beer"], "keg"],
	[["crate", "box", "sack", "cargo", "supplies"], "crates_stacked"],
	[["altar", "shrine", "offering"], "table_small_decorated_A"],
	[["table", "desk", "workbench", "counter", "bar"], "table_medium"],
	[["chair", "throne", "stool", "bench", "seat"], "chair"],
	[["candle"], "candle_triple"],
]
const FURNITURE_MIX: PackedStringArray = ["barrel_large", "crates_stacked", "table_medium", "keg", "barrel_small_stack",
	"table_medium_broken"]
const RUBBLE_MIX: PackedStringArray = ["rubble_half", "rubble_large"]


## [param walls]: Vector2i -> true; [param features]: [{kind, cells, note}]; [param dims]: the grid.
static func plan(walls: Dictionary, features: Array, dims: Vector2i) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var doors := {}
	for f: Dictionary in features:
		if str(f.get("kind", "")) == "door":
			for c: Vector2i in f.get("cells", []):
				doors[c] = true
	_walls(walls, dims, doors, out)
	for f: Dictionary in features:
		_feature(f, walls, out)
	return out


## Panels facing open floor, posts filling the inner corners, a torch now and then.
static func _walls(walls: Dictionary, dims: Vector2i, doors: Dictionary, out: Array[Dictionary]) -> void:
	var lights := 0
	var keys: Array = walls.keys()
	keys.sort()
	var panel := 0
	for c: Vector2i in keys:
		for d in _SIDES:
			var n := c + d
			if not _inside(n, dims) or walls.has(n):
				continue
			var inset := 0.5 - WALL_THICK * 0.5
			var pos := Vector3(c.x + 0.5 + d.x * inset, 0.0, c.y + 0.5 + d.y * inset)
			var yaw := _yaw_toward(d)
			out.append({"piece": "wall", "pos": pos, "yaw": yaw, "fit": Vector3(1.0, WALL_HEIGHT, WALL_THICK), "stretch": true})
			panel += 1
			if not doors.has(n) and _hash(c, d) % TORCH_EVERY == 0 and lights < MAX_LIGHTS:
				var face := pos + Vector3(d.x, 0, d.y) * (WALL_THICK * 0.5 + 0.06)
				out.append({"piece": "torch_mounted", "pos": face + Vector3(0, 0.45, 0), "yaw": yaw,
					"fit": Vector3(0.2, 0.38, 0.22), "stretch": false})
				out.append({"light": face + Vector3(d.x, 0, d.y) * 0.3 + Vector3(0, 0.85, 0)})
				lights += 1
		# inner corners: two panels of neighbouring cells meet around this cell's corner
		for dx: int in [-1, 1]:
			for dy: int in [-1, 1]:
				var o := c + Vector2i(dx, dy)
				if not _inside(o, dims) or walls.has(o):
					continue
				if walls.has(c + Vector2i(dx, 0)) and walls.has(c + Vector2i(0, dy)):
					var inset := 0.5 - WALL_THICK * 0.5
					out.append({"piece": "wall", "pos": Vector3(c.x + 0.5 + dx * inset, 0.0, c.y + 0.5 + dy * inset), "yaw": 0.0,
						"fit": Vector3(WALL_THICK, WALL_HEIGHT, WALL_THICK), "stretch": true})


static func _feature(f: Dictionary, walls: Dictionary, out: Array[Dictionary]) -> void:
	var kind := str(f.get("kind", ""))
	var note := str(f.get("note", "")).to_lower()
	for c: Vector2i in f.get("cells", []):
		if walls.has(c):
			continue
		var centre := Vector3(c.x + 0.5, 0.0, c.y + 0.5)
		var h := _hash(c, Vector2i(kind.length(), 7))
		match kind:
			"door":
				var along_x := walls.has(c + Vector2i(1, 0)) or walls.has(c + Vector2i(-1, 0))
				out.append({"piece": "wall_doorway", "pos": centre, "yaw": 0.0 if along_x else 90.0,
					"fit": Vector3(1.0, WALL_HEIGHT, WALL_THICK), "stretch": true})
			"pillar":
				out.append({"piece": "pillar", "pos": centre, "yaw": 0.0, "fit": Vector3(0.7, WALL_HEIGHT * 1.1, 0.7), "stretch": true})
			"rubble":
				out.append({"piece": RUBBLE_MIX[h % RUBBLE_MIX.size()], "pos": centre, "yaw": float(h % 4) * 90.0 + 15.0,
					"fit": Vector3(0.9, 0.4, 0.9), "stretch": false})
			"furniture":
				out.append({"piece": furniture_piece(note, h), "pos": centre, "yaw": float(h % 4) * 90.0,
					"fit": Vector3(0.85, 0.75, 0.85), "stretch": false})
			"fire":
				out.append({"piece": "torch_lit", "pos": centre, "yaw": 0.0, "fit": Vector3(0.3, 0.55, 0.3), "stretch": false})
				out.append({"light": centre + Vector3(0, 0.8, 0)})
			"bridge":
				out.append({"piece": "floor_wood_small", "pos": centre + Vector3(0, 0.02, 0), "yaw": 0.0,
					"fit": Vector3(1.0, 0.06, 1.0), "stretch": true})
			"water", "pit":
				out.append({"tint": kind, "cell": c})


## The furniture piece a feature's note names, else one of the mix.
static func furniture_piece(note: String, h: int) -> String:
	for row: Array in FURNITURE_WORDS:
		for w: String in row[0]:
			if note.contains(w):
				return row[1]
	return FURNITURE_MIX[h % FURNITURE_MIX.size()]


## Degrees about Y that turn a piece's +Z toward [param d] (cells: x east, y south).
static func _yaw_toward(d: Vector2i) -> float:
	return rad_to_deg(atan2(float(d.x), float(d.y)))


static func _inside(c: Vector2i, dims: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < dims.x and c.y < dims.y


## Stable per cell (no RNG state): the same map always gets the same pieces.
static func _hash(c: Vector2i, salt: Vector2i) -> int:
	return absi((c.x * 73856093) ^ (c.y * 19349663) ^ (salt.x * 83492791) ^ (salt.y * 2654435))
