class_name HiddenAreas
extends RefCounted

## The DM's cover over the map (EncounterState.hidden): parts of the map the players have not discovered, black on
## their phones, the TV and the shared page. Kept in the map's entry (maps[file].v2_hidden, through [member store]) and,
## with auto-reveal, uncovered around the party as it moves: what a character can see within [member reveal_ft]
## (walls stop the view).

const MAP_KEY := "v2_hidden"
const SETTING_AUTO := "hidden_auto_reveal"
const SETTING_FT := "hidden_reveal_ft"
const DEFAULT_FT := 15

var encounter: EncounterState = null
var auto_reveal: bool = true
var reveal_ft: int = DEFAULT_FT
## (key: String, value: Variant) -> Error: writes the open map's entry (Session.set_map_setting).
var store: Callable = Callable()
## A change waits for flush().
var dirty: bool = false


## Takes over [param enc] with the cover saved in its map [param entry].
func attach(enc: EncounterState, entry: Dictionary) -> void:
	detach()
	encounter = enc
	enc.set_hidden(decode(entry.get(MAP_KEY)))
	dirty = false
	enc.hidden_changed.connect(_on_hidden_changed)
	enc.creature_changed.connect(_on_creature_changed)


func detach() -> void:
	if encounter != null:
		if encounter.hidden_changed.is_connected(_on_hidden_changed):
			encounter.hidden_changed.disconnect(_on_hidden_changed)
		if encounter.creature_changed.is_connected(_on_creature_changed):
			encounter.creature_changed.disconnect(_on_creature_changed)
	encounter = null
	dirty = false


## Covers the whole map (the party's surroundings stay uncovered with auto-reveal).
func cover_all() -> void:
	if encounter == null:
		return
	encounter.set_hidden(encounter.all_cells())
	if auto_reveal:
		reveal_party()


func reveal_all() -> void:
	if encounter != null:
		encounter.set_hidden([])


## Uncovers around every character on the party's side. Returns the number of cells.
func reveal_party() -> int:
	var n := 0
	if encounter == null:
		return n
	for c in encounter.creatures:
		n += reveal_from(c)
	return n


## Uncovers what [param c] sees, when it is on the party's side. Returns the number of cells.
func reveal_from(c: CreatureState) -> int:
	if encounter == null or encounter.hidden.is_empty() or not is_party(c) or c.is_dead():
		return 0
	var n := 0
	for cell in c.footprint_cells():
		n += encounter.reveal_around(cell, float(reveal_ft) / GridGeometry.FEET_PER_CELL)
	return n


static func is_party(c: CreatureState) -> bool:
	return c != null and c.is_visible and (c.is_player or c.is_ally() or c.is_summon())


## Writes the cover when it changed since the last write.
func flush() -> Error:
	if not dirty or encounter == null or not store.is_valid():
		return OK
	var err: Error = store.call(MAP_KEY, encode(encounter.get_hidden()))
	if err == OK:
		dirty = false
	return err


## [[x, y], ...], or null (the key removed) when nothing is covered.
static func encode(cells: Array[Vector2i]) -> Variant:
	if cells.is_empty():
		return null
	var out := []
	for c in cells:
		out.append([c.x, c.y])
	return out


static func decode(v: Variant) -> Array:
	var out := []
	if typeof(v) != TYPE_ARRAY:
		return out
	for item: Variant in v:
		var cell: Variant = EncounterState.wall_cell(item)
		if cell != null:
			out.append(cell)
	return out


func _on_hidden_changed() -> void:
	dirty = true


func _on_creature_changed(c: CreatureState, what: StringName) -> void:
	if auto_reveal and not encounter.restoring and what in [&"position", &"visibility"]:
		reveal_from(c)
