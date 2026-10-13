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
## A cell of flat fill: its luminance varies less than this.
const FLAT_STD := 0.02
## Only a dull fill counts as empty (rock): saturation below this, or darker than VOID_DARK. Water and painted
## flat items are coloured.
const VOID_SAT := 0.22
const VOID_DARK := 0.1
const _SIDES: Array[Vector2i] = [Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 0), Vector2i(-1, 0)]

## Note words -> the furniture piece for that feature cell (first match wins).
const FURNITURE_WORDS := [
	[["bedroll"], "bed_floor"],
	[["broken table"], "table_medium_broken"],
	[["broken weapon", "pick"], "sword_shield_broken"],
	[["coin hoard", "coins"], "coin_stack_large"],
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
	[["shel", "book", "librar", "cabinet", "cupboard"], "shelves"],
	[["statue", "idol", "totem"], "pillar_decorated"],
	[["weapon", "armou", "armor", "rack"], "sword_shield"],
	[["trunk", "luggage"], "trunk_medium_A"],
	[["stool"], "stool"],
]
const FURNITURE_MIX: PackedStringArray = ["barrel_large", "crates_stacked", "table_medium", "keg", "barrel_small_stack",
	"table_medium_broken"]
const RUBBLE_MIX: PackedStringArray = ["rubble_half", "rubble_large"]
## Kenney Nature Kit pieces (data/kits/kenney_nature, CC0) for caves and open ground: "nature/<stem>".
const NATURE := "nature/"
const ROCK_MIX: PackedStringArray = ["stone_largeA", "stone_largeB", "stone_largeC", "stone_largeD", "stone_smallA",
	"stone_smallC", "stone_smallE"]
const SPIRE_MIX: PackedStringArray = ["stone_tallA", "stone_tallC", "stone_tallF", "stone_tallH"]
## Note words -> the nature piece outdoors (before FURNITURE_WORDS); rubble words "" keep the dungeon's rubble.
const OUTDOOR_WORDS := [
	[["tent", "camp"], "tent_detailedClosed"],
	[["bedroll"], "bed_floor"],
	[["stump"], "stump_round"],
	[["log", "timber", "driftwood", "oar", "ladder", "wood"], "log_large"],
	[["fence", "hitching"], "fence_simple"],
	[["bush", "shrub", "thicket", "hedge"], "plant_bushLarge"],
	[["sign"], "sign"],
	[["pot", "urn", "planter"], "pot_large"],
	[["plinth", "block"], "statue_block"],
	[["obelisk", "standing stone", "monolith"], "statue_obelisk"],
	[["mushroom", "fung"], "mushroom_redGroup"],
	[["flower"], "flower_redA"],
	[["ice", "spike", "crystal", "stalag"], "SPIRE"],
	[["bone", "corpse", "shield", "wreck", "hull", "mast"], ""],
]


## [param walls]: Vector2i -> true; [param features]: [{kind, cells, note}]; [param dims]: the grid;
## [param setting] (CampaignTemplate.SETTINGS): only a dungeon gets stone panels, torches and doorways, a cave's and
## an open map's walls stay rock or the painting (Walls3D).
static func plan(walls: Dictionary, features: Array, dims: Vector2i, setting: String = "dungeon") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var built := setting == "dungeon"
	var doors := {}
	for f: Dictionary in features:
		if str(f.get("kind", "")) == "door":
			for c: Vector2i in f.get("cells", []):
				doors[c] = true
	if built:
		_walls(walls, dims, doors, out)
	for f: Dictionary in features:
		if built or str(f.get("kind", "")) != "door":
			_feature(f, walls, out, setting)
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


static func _feature(f: Dictionary, walls: Dictionary, out: Array[Dictionary], setting: String = "dungeon") -> void:
	var kind := str(f.get("kind", ""))
	var note := str(f.get("note", "")).to_lower()
	for c: Vector2i in f.get("cells", []):
		if walls.has(c):
			continue
		var centre := Vector3(c.x + 0.5, 0.0, c.y + 0.5)
		var h := _hash(c, Vector2i(kind.length(), 7))
		if setting != "dungeon" and _wild(kind, note, setting, centre, h, out):
			continue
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
			"stairs":
				out.append({"piece": "stairs", "pos": centre, "yaw": _stairs_yaw(c, walls), "fit": Vector3(1.0, 0.5, 1.0),
					"stretch": true})
			"bridge":
				out.append({"piece": "floor_wood_small", "pos": centre + Vector3(0, 0.02, 0), "yaw": 0.0,
					"fit": Vector3(1.0, 0.06, 1.0), "stretch": true})
			"water", "pit":
				out.append({"tint": kind, "cell": c})


## A cave's or open map's rocks, spires, camp fires, tents, logs...: true when [param kind] / [param note] took a nature
## piece.
static func _wild(kind: String, note: String, setting: String, centre: Vector3, h: int, out: Array[Dictionary]) -> bool:
	var yaw := float(h % 360)
	var word := outdoor_piece(note)
	if word == "" and _matches_keep(note):
		return false
	match kind:
		"rubble":
			if word == "SPIRE" or (word == "" and setting == "cave" and h % 3 == 0):
				out.append({"piece": NATURE + SPIRE_MIX[h % SPIRE_MIX.size()], "pos": centre, "yaw": yaw,
					"fit": Vector3(0.7, 0.9, 0.7), "stretch": false})
			elif word != "" and word != "SPIRE":
				out.append({"piece": NATURE + word, "pos": centre, "yaw": yaw, "fit": Vector3(0.9, 0.5, 0.9), "stretch": false})
			else:
				out.append({"piece": NATURE + ROCK_MIX[h % ROCK_MIX.size()], "pos": centre, "yaw": yaw,
					"fit": Vector3(0.9, 0.55, 0.9), "stretch": false})
			return true
		"pillar":
			if setting == "cave" or word == "SPIRE":
				out.append({"piece": NATURE + SPIRE_MIX[h % SPIRE_MIX.size()], "pos": centre, "yaw": yaw,
					"fit": Vector3(0.75, 1.2, 0.75), "stretch": false})
			elif word in ["fence_simple", "statue_block", "statue_obelisk"]:
				out.append({"piece": NATURE + word, "pos": centre, "yaw": float(h % 4) * 90.0, "fit": Vector3(0.8, 0.9, 0.8),
					"stretch": false})
			else:
				out.append({"piece": NATURE + ("statue_columnDamaged" if h % 3 == 0 else "statue_column"), "pos": centre,
					"yaw": float(h % 4) * 90.0, "fit": Vector3(0.6, 1.2, 0.6), "stretch": false})
			return true
		"fire":
			if setting != "outdoor":
				return false
			out.append({"piece": NATURE + ("campfire_logs" if h % 2 == 0 else "campfire_stones"), "pos": centre, "yaw": yaw,
				"fit": Vector3(0.75, 0.35, 0.75), "stretch": false})
			out.append({"light": centre + Vector3(0, 0.7, 0)})
			return true
		"furniture":
			if word == "" or word == "SPIRE" or setting != "outdoor":
				return false
			out.append({"piece": NATURE + word, "pos": centre, "yaw": float(h % 4) * 90.0, "fit": Vector3(0.9, 0.8, 0.9),
				"stretch": false})
			return true
		"bridge":
			if setting != "outdoor":
				return false
			out.append({"piece": NATURE + "bridge_wood", "pos": centre, "yaw": 0.0, "fit": Vector3(1.0, 0.3, 1.0), "stretch": true})
			return true
	return false


## The nature piece a note names outdoors ("SPIRE": a rock spire), "" when none.
static func outdoor_piece(note: String) -> String:
	for row: Array in OUTDOOR_WORDS:
		for w: String in row[0]:
			if note.contains(w) and str(row[1]) != "":
				return str(row[1])
	return ""


## Bones, wrecks and corpses keep the dungeon's rubble.
static func _matches_keep(note: String) -> bool:
	for row: Array in OUTDOOR_WORDS:
		if str(row[1]) == "":
			for w: String in row[0]:
				if note.contains(w):
					return true
	return false


## Stairs climb toward the wall beside them (any side when free).
static func _stairs_yaw(c: Vector2i, walls: Dictionary) -> float:
	for d in _SIDES:
		if walls.has(c + d):
			return _yaw_toward(-d)
	return 0.0


## Open cells the painting leaves as a flat fill around and between the rooms: regions walled off from each other
## (4-connected, walls block) that are almost all [param flat] cells and hold none of [param keep] (layout
## features). The 3D table raises them as solid rock, so the rooms read as carved out of it.
static func void_cells(walls: Dictionary, dims: Vector2i, flat: Dictionary, keep: Dictionary) -> Dictionary:
	var out := {}
	var seen := {}
	var open_total := dims.x * dims.y - walls.size()
	for y in dims.y:
		for x in dims.x:
			var start := Vector2i(x, y)
			if walls.has(start) or seen.has(start):
				continue
			var region: Array[Vector2i] = [start]
			seen[start] = true
			var i := 0
			var flat_n := 0
			var kept := false
			while i < region.size():
				var c := region[i]
				i += 1
				flat_n += 1 if flat.has(c) else 0
				kept = kept or keep.has(c)
				for d in _SIDES:
					var n := c + d
					if _inside(n, dims) and not walls.has(n) and not seen.has(n):
						seen[n] = true
						region.append(n)
			if not kept and region.size() < open_total and flat_n >= region.size() * 0.85:
				for c in region:
					out[c] = true
	return out


## Cells whose painting is one flat, dull colour (worker-safe): Vector2i -> true. [param cell_rect] maps a cell to its
## rectangle in map pixels.
static func flat_cells(img: Image, map_px: Vector2, dims: Vector2i, cell_rect: Callable) -> Dictionary:
	var out := {}
	if img == null or img.is_empty() or map_px.x <= 0.0:
		return out
	var small := img.duplicate() as Image
	if small.is_compressed():
		small.decompress()
	small.convert(Image.FORMAT_RGB8)
	small.resize(dims.x * 6, dims.y * 6, Image.INTERPOLATE_BILINEAR)
	var k := Vector2(small.get_size()) / map_px
	for y in dims.y:
		for x in dims.x:
			var r: Rect2 = cell_rect.call(Vector2i(x, y))
			var a := Vector2i((r.position * k).floor())
			var b := Vector2i((r.end * k).ceil())
			var sum := 0.0
			var sq := 0.0
			var mean := Color(0, 0, 0)
			var n := 0
			for py in range(maxi(a.y, 0), mini(b.y, small.get_height())):
				for px in range(maxi(a.x, 0), mini(b.x, small.get_width())):
					var p := small.get_pixel(px, py)
					var l := p.get_luminance()
					sum += l
					sq += l * l
					mean += p
					n += 1
			if n == 0 or sqrt(maxf(sq / n - (sum / n) * (sum / n), 0.0)) >= FLAT_STD:
				continue
			mean /= n
			if mean.s < VOID_SAT or mean.v < VOID_DARK:
				out[Vector2i(x, y)] = true
	return out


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
