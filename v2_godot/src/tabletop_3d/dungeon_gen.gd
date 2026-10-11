class_name DungeonGen
extends RefCounted

## Random dungeon levels on a grid: rooms joined by corridors (a spanning tree plus a few loops), doors where a
## corridor enters a room, and each room dressed for what it is (guard room, storage, shrine, crypt, hall, barracks,
## flooded room). Pure and seeded: the same (size, seed) always makes the same level.
##
## generate() -> {cols, rows, walls: Array[Vector2i], features: [{kind, cells, note}], floors: {Vector2i: "stone" |
## "wood" | "dirt"}, rooms: [{rect: Rect2i, role}], party_cells: Array[Vector2i], monster_cells: Array[Vector2i]}.

const MIN_ROOM := 4
const MAX_ROOM := 9
const ROLES: PackedStringArray = ["guard", "storage", "shrine", "crypt", "hall", "barracks", "flooded"]


static func generate(cols: int, rows: int, seed_value: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var rooms := _place_rooms(cols, rows, rng)
	var open := {}
	for r: Rect2i in rooms:
		_carve(open, r)
	var corridors := {}
	for pair in _links(rooms, rng):
		for c: Vector2i in _corridor(_center(rooms[pair[0]]), _center(rooms[pair[1]]), rng):
			if not open.has(c):
				corridors[c] = true
			open[c] = true
	var walls: Array[Vector2i] = []
	for y in rows:
		for x in cols:
			if not open.has(Vector2i(x, y)):
				walls.append(Vector2i(x, y))
	var out := {"cols": cols, "rows": rows, "walls": walls, "features": [], "floors": {}, "rooms": [],
		"party_cells": [], "monster_cells": []}
	for c: Vector2i in open:
		out["floors"][c] = "dirt" if corridors.has(c) else "stone"
	var doors := _doors(rooms, corridors, open)
	if not doors.is_empty():
		out["features"].append({"kind": "door", "cells": doors, "note": "a heavy wooden door"})
	var first := 0
	var last := rooms.size() - 1
	for i in rooms.size():
		var role := "entry" if i == first else ("lair" if i == last else ROLES[rng.randi() % ROLES.size()])
		out["rooms"].append({"rect": rooms[i], "role": role})
		_dress(out, rooms[i], role, rng, doors)
	out["party_cells"] = _spots(rooms[first], 5, out, rng)
	out["monster_cells"] = _spots(rooms[last], 4, out, rng)
	for i in range(1, rooms.size() - 1):
		if rng.randf() < 0.45:
			out["monster_cells"].append_array(_spots(rooms[i], 2, out, rng))
	return out


## Non-overlapping rooms with a cell of wall between them and around the edge.
static func _place_rooms(cols: int, rows: int, rng: RandomNumberGenerator) -> Array[Rect2i]:
	var rooms: Array[Rect2i] = []
	var want := clampi(int(cols * rows / 70.0), 3, 14)
	for attempt in 400:
		if rooms.size() >= want:
			break
		var w := rng.randi_range(MIN_ROOM, mini(MAX_ROOM, cols - 2))
		var h := rng.randi_range(MIN_ROOM, mini(MAX_ROOM, rows - 2))
		if cols - w - 1 < 1 or rows - h - 1 < 1:
			continue
		var r := Rect2i(rng.randi_range(1, cols - w - 1), rng.randi_range(1, rows - h - 1), w, h)
		var ok := true
		for o in rooms:
			if r.grow(1).intersects(o):
				ok = false
				break
		if ok:
			rooms.append(r)
	rooms.sort_custom(func(a: Rect2i, b: Rect2i) -> bool: return a.position.x + a.position.y < b.position.x + b.position.y)
	return rooms


## A spanning tree by nearest neighbours (Prim) plus a loop or two.
static func _links(rooms: Array[Rect2i], rng: RandomNumberGenerator) -> Array:
	var out := []
	if rooms.size() < 2:
		return out
	var inside := [0]
	while inside.size() < rooms.size():
		var best := [-1, -1, INF]
		for a: int in inside:
			for b in rooms.size():
				if inside.has(b):
					continue
				var d := Vector2(_center(rooms[a])).distance_to(Vector2(_center(rooms[b])))
				if d < best[2]:
					best = [a, b, d]
		out.append([best[0], best[1]])
		inside.append(best[1])
	for i in maxi(1, rooms.size() / 4):
		var a := rng.randi() % rooms.size()
		var b := rng.randi() % rooms.size()
		if a != b:
			out.append([a, b])
	return out


## An L-shaped corridor, one cell wide.
static func _corridor(a: Vector2i, b: Vector2i, rng: RandomNumberGenerator) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var corner := Vector2i(b.x, a.y) if rng.randf() < 0.5 else Vector2i(a.x, b.y)
	for seg in [[a, corner], [corner, b]]:
		var p: Vector2i = seg[0]
		var q: Vector2i = seg[1]
		var step := Vector2i(signi(q.x - p.x), signi(q.y - p.y))
		out.append(p)
		while p != q:
			p += step
			out.append(p)
	return out


## Corridor cells touching a room's edge from outside: one door per entrance.
static func _doors(rooms: Array[Rect2i], corridors: Dictionary, open: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c: Vector2i in corridors:
		var into_room := 0
		var walls_beside := 0
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n := c + d
			for r in rooms:
				if r.has_point(n):
					into_room += 1
			if not open.has(n):
				walls_beside += 1
		if into_room == 1 and walls_beside == 2:
			out.append(c)
	return out


static func _dress(out: Dictionary, r: Rect2i, role: String, rng: RandomNumberGenerator, doors: Array[Vector2i]) -> void:
	var feats: Array = out["features"]
	var used := {}
	for d in doors:
		for dd: Vector2i in [Vector2i.ZERO, Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			used[d + dd] = true # keep doorways clear
	var corners := [r.position, Vector2i(r.end.x - 1, r.position.y), Vector2i(r.position.x, r.end.y - 1), r.end - Vector2i.ONE]
	var add := func(kind: String, cells: Array, note: String) -> void:
		var free: Array[Vector2i] = []
		for c: Vector2i in cells:
			if r.has_point(c) and not used.has(c):
				free.append(c)
				used[c] = true
		if not free.is_empty():
			feats.append({"kind": kind, "cells": free, "note": note})
	add.call("fire", [corners[rng.randi() % 4]], "an iron brazier")
	match role:
		"guard":
			add.call("furniture", [_center(r), _center(r) + Vector2i(1, 0)], "a table with dice")
			add.call("furniture", [_center(r) + Vector2i(0, 1), _center(r) + Vector2i(1, 1)], "a chair")
			add.call("furniture", [corners[1], corners[2]], "a weapon rack and barrels")
		"storage":
			var cells := []
			for x in range(r.position.x, r.end.x):
				if rng.randf() < 0.6:
					cells.append(Vector2i(x, r.position.y))
				if rng.randf() < 0.4:
					cells.append(Vector2i(x, r.end.y - 1))
			add.call("furniture", cells, "crates, barrels and sacks of supplies")
		"shrine":
			add.call("furniture", [Vector2i(_center(r).x, r.position.y)], "a stone altar with candles")
			add.call("pillar", [r.position + Vector2i(1, 1), Vector2i(r.end.x - 2, r.position.y + 1)], "")
			add.call("furniture", [Vector2i(_center(r).x - 1, r.position.y), Vector2i(_center(r).x + 1, r.position.y)], "candle stands")
		"crypt":
			var coffins := []
			for x in range(r.position.x + 1, r.end.x - 1, 2):
				coffins.append(Vector2i(x, r.position.y))
				coffins.append(Vector2i(x, r.end.y - 1))
			add.call("furniture", coffins, "stone coffins")
			add.call("rubble", [_center(r) + Vector2i(rng.randi_range(-1, 1), rng.randi_range(-1, 1))], "fallen masonry")
		"hall", "lair":
			if r.size.x >= 6 and r.size.y >= 5:
				var pillars := []
				for x in range(r.position.x + 1, r.end.x - 1, 3):
					pillars.append(Vector2i(x, r.position.y + 1))
					pillars.append(Vector2i(x, r.end.y - 2))
				add.call("pillar", pillars, "")
			if role == "lair":
				add.call("furniture", [Vector2i(_center(r).x, r.position.y)], "a throne")
				add.call("furniture", [Vector2i(_center(r).x - 1, r.position.y), Vector2i(_center(r).x + 1, r.position.y)], "a treasure chest")
				add.call("fire", [Vector2i(r.position.x, _center(r).y), Vector2i(r.end.x - 1, _center(r).y)], "braziers")
		"barracks":
			var beds := []
			for x in range(r.position.x, r.end.x, 2):
				beds.append(Vector2i(x, r.position.y))
			add.call("furniture", beds, "bunk beds")
			add.call("furniture", [corners[3]], "a chest")
			for x in range(r.position.x, r.end.x):
				for y in range(r.position.y, r.end.y):
					out["floors"][Vector2i(x, y)] = "wood"
		"flooded":
			var water := []
			for x in range(r.position.x + 1, r.end.x - 1):
				for y in range(r.position.y + 1, r.end.y - 1):
					if Vector2(x - _center(r).x, (y - _center(r).y) * 1.3).length() < minf(r.size.x, r.size.y) * 0.35:
						water.append(Vector2i(x, y))
			add.call("water", water, "dark standing water")
	if role != "flooded" and rng.randf() < 0.35:
		add.call("rubble", [r.position + Vector2i(rng.randi_range(0, r.size.x - 1), rng.randi_range(0, r.size.y - 1))], "rubble")


## Up to [param n] free floor cells near the room's middle (not on a feature).
static func _spots(r: Rect2i, n: int, out: Dictionary, rng: RandomNumberGenerator) -> Array[Vector2i]:
	var taken := {}
	for f: Dictionary in out["features"]:
		if str(f["kind"]) != "water":
			for c: Vector2i in f["cells"]:
				taken[c] = true
	for c: Vector2i in out["party_cells"] + out["monster_cells"]:
		taken[c] = true
	var cells: Array[Vector2i] = []
	for x in range(r.position.x, r.end.x):
		for y in range(r.position.y, r.end.y):
			if not taken.has(Vector2i(x, y)):
				cells.append(Vector2i(x, y))
	var mid := Vector2(_center(r))
	cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return Vector2(a).distance_to(mid) < Vector2(b).distance_to(mid))
	return cells.slice(0, n)


static func _carve(open: Dictionary, r: Rect2i) -> void:
	for x in range(r.position.x, r.end.x):
		for y in range(r.position.y, r.end.y):
			open[Vector2i(x, y)] = true


static func _center(r: Rect2i) -> Vector2i:
	return r.position + r.size / 2
