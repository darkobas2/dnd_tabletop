class_name PlayerViewState
extends RefCounted

## The V1 player-view "state" snapshot (hidden creatures/effects left out, monster HP/AC stripped,
## square cells, [x, y] arrays, JSON null for None) and the validation of the players' "token_move".
## V2 adds keys V1 clients ignore: per-creature "footprint" (so a 2x2 token draws on its whole base), "ally" (true on
## a creature on the party's side, so phones never show it as a foe),
## "is_animated_map" (a GIF map the browser animates itself) and the calibrated grid, "grid_cell_px" +
## "grid_origin_px" in map pixels (V1's client assumes cell = width / cols from pixel 0). "token_scale" is the scale
## the client draws /token/<id> at, so the drawn part of the art gets the size the DM's table shows.
## "hidden_cells" ([x, y] each) are the DM's cover (EncounterState.hidden): drawn black; creatures wholly under it and
## effects centred in it are left out like hidden ones.

const PLAYER_KEYS: PackedStringArray = ["id", "name", "hp", "hp_max", "hp_temp", "ac", "is_player", "position",
	"token_scale", "size_category", "footprint", "conditions", "token_url", "summoned_by", "summon_color"]
const MONSTER_KEYS: PackedStringArray = ["id", "name", "is_player", "position", "token_scale", "size_category",
	"footprint", "conditions", "token_url", "summoned_by", "summon_color"]
const EFFECT_KEYS: PackedStringArray = ["name", "shape", "position", "radius", "color", "opacity", "animation", "rotation"]
const MAX_CELL_COORD := 1000000


## Full snapshot. [param map] is PlayerViewMedia.describe() of the served map ({} when none):
## map_width_px is the original pixel width, 0 for videos (the browser measures them).
## [param art_versions] (token_path -> {"v": version, "fill": drawn share of the served image}, or just the version)
## tags token URLs so browsers refetch art that changed; without it the URLs are V1's plain "/token/<id>".
static func snapshot(enc: EncounterState, map: Dictionary, map_changed: bool, art_versions: Dictionary = {}) -> Dictionary:
	if enc == null:
		return empty(map_changed)
	var geo := enc.geometry
	var grid := grid_entry(geo, map)
	var st := {
		"type": "state",
		"map_width_sq": geo.cols if geo != null else enc.dims.x,
		"map_height_sq": geo.rows if geo != null else enc.dims.y,
		"map_width_px": 0 if map.get("is_video", false) else int(map.get("width", 0)),
		"map_height_px": 0 if map.get("is_video", false) else int(map.get("height", 0)),
		"grid_cell_px": grid["cell"],
		"grid_origin_px": grid["origin"],
		"is_video_map": bool(map.get("is_video", false)),
		"is_animated_map": map.get("kind", &"") == MediaFiles.KIND_GIF,
		"creatures": [],
		"effects": [],
		"initiative_order": [],
		"combat_started": enc.initiative.in_combat,
		"round_number": enc.initiative.round_number if enc.initiative.in_combat else 0,
		"active_creature_id": null,
		"map_changed": map_changed,
		"hidden_cells": [],
	}
	for cell in enc.get_hidden():
		st["hidden_cells"].append([cell.x, cell.y])
	for c in enc.creatures:
		if _shown(enc, c):
			var art: Variant = art_versions.get(c.token_path, "")
			if art is Dictionary:
				st["creatures"].append(creature_entry(c, str(art.get("v", "")), float(art.get("fill", 0.0))))
			else:
				st["creatures"].append(creature_entry(c, str(art)))
	for e in enc.effects:
		if e.visible and not enc.is_hidden(Vector2i(e.position.floor())):
			st["effects"].append(effect_entry(e))
	if enc.initiative.in_combat:
		for c in enc.initiative.combatants:
			if _shown(enc, c):
				st["initiative_order"].append(initiative_entry(c))
		var active := enc.initiative.get_active()
		if active != null and _shown(enc, active):
			st["active_creature_id"] = active.id
	return st


## The shell V1 sends without an encounter.
static func empty(map_changed: bool) -> Dictionary:
	return {
		"type": "state", "map_width_sq": 0, "map_height_sq": 0, "map_width_px": 0, "map_height_px": 0,
		"grid_cell_px": 0, "grid_origin_px": [0, 0],
		"is_video_map": false, "is_animated_map": false, "creatures": [], "effects": [], "initiative_order": [],
		"combat_started": false, "round_number": 0, "active_creature_id": null, "map_changed": map_changed,
		"hidden_cells": [],
	}


## Neither hidden by the DM nor wholly under the cover.
static func _shown(enc: EncounterState, c: CreatureState) -> bool:
	return c.is_visible and not enc.is_covered(c)


## The grid in the pixels the browser draws the map at: the served image's size (a still map) or the
## video's native size (map_width_px is 0 and the browser measures it). Cell 0 when no geometry exists.
static func grid_entry(geo: GridGeometry, map: Dictionary) -> Dictionary:
	if geo == null or geo.cell_px <= 0.0:
		return {"cell": 0, "origin": [0, 0]}
	var k := 1.0
	var served := float(map.get("width", 0))
	if not map.get("is_video", false) and served > 0.0 and geo.map_px.x > 0.0 and not is_equal_approx(served, geo.map_px.x):
		k = served / geo.map_px.x
	return {"cell": _px(geo.cell_px * k), "origin": [_px(geo.origin.x * k), _px(geo.origin.y * k)]}


static func _px(v: float) -> float:
	return roundf(v * 1000.0) / 1000.0


## V1's 14 keys for PCs, 10 for everyone else (no hp, hp_max, hp_temp, ac), plus "footprint". A non-empty
## [param art_version] becomes "?v=..." on the token URL (the client reloads art when its URL changes); [param fill]
## is the drawn share of the served art (0 = unknown).
static func creature_entry(c: CreatureState, art_version: String = "", fill: float = 0.0) -> Dictionary:
	var d := {"id": c.id, "name": c.name}
	if c.is_player:
		d["hp"] = c.hp
		d["hp_max"] = c.hp_max
		d["hp_temp"] = c.hp_temp
		d["ac"] = c.ac
	d["is_player"] = c.is_player
	d["position"] = [c.position.x, c.position.y]
	d["token_scale"] = TokenDisplay.web_scale(c, fill if fill > 0.0 else TokenArt.DEFAULT_FILL)
	d["size_category"] = c.size_category
	d["footprint"] = c.get_footprint()
	d["conditions"] = Array(c.conditions)
	if c.is_player and not Buffs.list(c).is_empty():  # a monster's are the DM's to tell
		d["buffs"] = Buffs.list(c).map(func(b: Dictionary) -> String: return str(b.get("name", "")))
	var url := ""
	if c.token_path != "":
		url = "/token/" + c.id + ("?v=" + art_version if art_version != "" else "")
	d["token_url"] = url
	d["summoned_by"] = c.summoned_by
	d["summon_color"] = c.summon_color
	if c.is_ally():
		d[CreatureState.ALLY_KEY] = true
	return d


## V1 dict minus id/visible; "none" animations are null. An emanation is a circle reaching past its creature's space
## (radius + half the footprint); a line wider than one square adds "width" (squares; V1 clients ignore it).
static func effect_entry(e: MapEffect) -> Dictionary:
	var d := e.to_dict()
	var out := {}
	for k in EFFECT_KEYS:
		out[k] = d.get(k)
	if str(out["animation"]) == "" or str(out["animation"]).to_lower() == "none":
		out["animation"] = null
	if e.shape == MapEffect.EMANATION:
		var reach := e.radius + maxi(1, e.anchor_size) * 0.5
		if is_equal_approx(reach, roundf(reach)):
			out["radius"] = roundi(reach)
		else:
			out["radius"] = reach
	elif e.shape == "line" and e.width > 1:
		out["width"] = e.width
	return out


static func initiative_entry(c: CreatureState) -> Dictionary:
	var hp: Variant = null
	var hp_max: Variant = null
	if c.is_player:
		hp = c.hp
		hp_max = c.hp_max
	var d := {
		"id": c.id, "name": c.name, "is_player": c.is_player,
		"initiative": c.get_initiative(),
		"hp": hp,
		"hp_max": hp_max,
		"conditions": Array(c.conditions),
	}
	if c.is_ally():
		d[CreatureState.ALLY_KEY] = true
	return d


## Checks a player's {type: "token_move", id, gx, gy}: V1 accepted PCs and summons; V2 also
## requires a visible, living creature and a wall-free target inside the grid.
## Returns {ok, id, cell, error}.
static func validate_move(enc: EncounterState, msg: Variant) -> Dictionary:
	var res := {"ok": false, "id": "", "cell": Vector2i.ZERO, "error": ""}
	if typeof(msg) != TYPE_DICTIONARY or str(msg.get("type", "")) != "token_move":
		res["error"] = "not a token_move"
		return res
	if enc == null:
		res["error"] = "no encounter"
		return res
	var id := str(msg.get("id", ""))
	var gx: Variant = msg.get("gx")
	var gy: Variant = msg.get("gy")
	res["id"] = id
	if id == "" or not _is_cell_number(gx) or not _is_cell_number(gy):
		res["error"] = "id, gx and gy are required"
		return res
	var c := enc.get_creature(id)
	if c == null:
		res["error"] = "unknown creature"
		return res
	if not (c.is_player or c.is_summon()):
		res["error"] = "only player characters and summons can be moved by players"
		return res
	if not c.is_visible:
		res["error"] = "creature is hidden"
		return res
	if c.is_dead():
		res["error"] = "creature is dead"
		return res
	var cell := Vector2i(roundi(float(gx)), roundi(float(gy)))
	res["cell"] = cell
	var n := c.get_footprint()
	if enc.geometry == null or not enc.geometry.in_bounds(cell, n):
		res["error"] = "outside the map"
		return res
	for fc in c.footprint_cells_at(cell):
		if enc.has_wall(fc):
			res["error"] = "blocked by a wall"
			return res
		if enc.is_hidden(fc):
			res["error"] = "not revealed yet"
			return res
	res["ok"] = true
	return res


## A number that can be a grid coordinate (no NaN/inf, and small enough to round to an int safely).
static func _is_cell_number(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return absi(int(v)) <= MAX_CELL_COORD
	if typeof(v) == TYPE_FLOAT:
		return is_finite(float(v)) and absf(float(v)) <= float(MAX_CELL_COORD)
	return false
