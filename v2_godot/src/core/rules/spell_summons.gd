class_name SpellSummons
extends RefCounted

## Spells that conjure something that moves on the map (Mage Hand, Spiritual Weapon): a summon token beside the caster,
## outside the initiative, that goes when the spell ends. Its [member CreatureState.extra] KEY holds the spell's
## round fields (ends_round / rounds_left), its concentration and cast_id.

const KEY := "spell_summon"
const FOLDER := "summon_tokens"
const SPELLS := {
	"mage-hand": {"token": "Mage_Hand.png", "size": "Tiny", "ac": 10, "hp": 1, "speed": 30},
	"spiritual-weapon": {"token": "Spiritual_Weapon.png", "size": "Medium", "ac": 10, "hp": 1, "speed": 20},
}


static func conjures(spell_id: String) -> bool:
	return SPELLS.has(spell_id)


## The conjured token for a cast ([param info]: SpellTracker.cast's info) on the free cell nearest the caster; an
## earlier one of the same spell and caster goes first. null when nothing is conjured or no cell is free.
static func summon(enc: EncounterState, caster: CreatureState, info: Dictionary) -> CreatureState:
	var spec: Dictionary = SPELLS.get(str(info.get("id", "")), {})
	if enc == null or caster == null or spec.is_empty():
		return null
	dismiss(enc, caster.id, str(info["id"]))
	var cell := free_cell_near(enc, caster)
	if cell.x < 0:
		return null
	var c := CreatureState.from_dict({"name": "%s (%s)" % [info.get("name", ""), caster.name], "hp": spec["hp"],
		"hp_max": spec["hp"], "ac": spec["ac"], "speed": spec["speed"], "size_category": spec["size"],
		"position": [cell.x, cell.y], "token_path": ConfigManager.get_base_dir().path_join(FOLDER).path_join(spec["token"]),
		"is_player": false, "summoned_by": caster.id, "summon_color": CreatureState.FAMILIAR_COLOR})
	var entry := {"spell": info["id"], "cast_id": info.get("cast_id", ""), "duration": info.get("duration", ""),
		"concentration": bool(info.get("concentration", false))}
	for k in ["ends_round", "rounds_left"]:
		if info.has(k):
			entry[k] = info[k]
	c.extra[KEY] = entry
	if CreatureState.ALLY_KEY in caster.extra or caster.is_player:
		c.extra[CreatureState.ALLY_KEY] = true
	enc.add_creature(c)
	enc.initiative.remove_combatant(c)
	return c


## Removes the conjured tokens of [param caster_id] ("" = any caster) for [param spell_id] ("" = every spell, or
## only concentration ones when [param concentration_only]); the number removed.
static func dismiss(enc: EncounterState, caster_id: String, spell_id: String = "", concentration_only := false) -> int:
	var n := 0
	for c: CreatureState in enc.creatures.duplicate():
		var s: Variant = c.extra.get(KEY)
		if not s is Dictionary or (caster_id != "" and c.summoned_by != caster_id):
			continue
		if (spell_id != "" and str(s.get("spell", "")) != spell_id) \
				or (concentration_only and not bool(s.get("concentration", false))):
			continue
		enc.remove_creature(c.id)
		n += 1
	return n


## Conjured tokens of [param enc] with their spell entry: [[creature, entry]].
static func active(enc: EncounterState) -> Array:
	var out := []
	for c: CreatureState in enc.creatures:
		if c.extra.get(KEY) is Dictionary:
			out.append([c, c.extra[KEY]])
	return out


## The free cell (no wall, no living creature) nearest the caster's footprint, ring by ring; (-1, -1) when none.
static func free_cell_near(enc: EncounterState, caster: CreatureState, max_ring: int = 6) -> Vector2i:
	var taken := enc.occupied_cells()
	var n := caster.get_footprint()
	for ring in range(1, max_ring + 1):
		for y in range(caster.position.y - ring, caster.position.y + n + ring):
			for x in range(caster.position.x - ring, caster.position.x + n + ring):
				var cell := Vector2i(x, y)
				if taken.has(cell) or enc.walls.has(cell) or not enc.geometry.in_bounds(cell):
					continue
				return cell
	return Vector2i(-1, -1)
