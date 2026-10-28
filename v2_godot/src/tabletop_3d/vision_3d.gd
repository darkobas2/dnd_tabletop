class_name Vision3D
extends RefCounted

## The map's lighting on the 3D table (Vision): dim or dark turns the room's ambient, key and fill light down, and each
## PC or summon gets a sight light (what it sees by, as the 2D fog's vision light), the light it carries (warm, its
## range the bright plus dim radius) and a cool darkvision light, all children of its mini so they walk with it.
## 1 world unit = 1 cell (5 ft).

const SIGHT_NAME := "SightLight"
const LIGHT_NAME := "CarriedLight"
const DARKVISION_NAME := "DarkvisionLight"
const HEIGHT := 1.4
const SCALE := {"bright": 1.0, "dim": 0.25, "dark": 0.03}
const WARM := Color(1.0, 0.78, 0.48)
const DARKVISION := Color(0.62, 0.70, 0.95)
const SIGHT := Color(0.95, 0.92, 0.85)
## Render layer of the minis (figures and standees, only this layer): the mini fill light reaches only them, a mini's
## own lights (just above its head) skip them.
const MINI_LAYER := 1 << 10
const NOT_MINIS := 0xFFFFF & ~MINI_LAYER
const MINI_FILL_NAME := "MiniFill"
## The mini fill light's energy: in dim or dark the minis stay readable while the room goes dark.
const MINI_FILL := {"bright": 0.0, "dim": 0.9, "dark": 1.6}

var lighting: String = "bright"
## (CreatureState) -> int darkvision in feet.
var darkvision_of: Callable = Callable()
var shadows: bool = true
## The table's vision radius in good light (the vision_radius_ft setting).
var sight_ft: int = 60


## Scales the room's light for the lighting; call after anything that resets it (the mood, the rich look).
func apply_room(env: Environment, lights: Array) -> void:
	var k: float = SCALE.get(lighting, 1.0)
	env.ambient_light_energy *= k
	env.background_energy_multiplier = k if lighting != "bright" else 1.0
	for l: Variant in lights:
		if l is Light3D:
			(l as Light3D).light_energy *= k


## The light that keeps the minis readable in dim and dark rooms (made under [param parent] on first use).
func apply_minis(parent: Node3D) -> void:
	var fill := parent.get_node_or_null(NodePath(MINI_FILL_NAME)) as DirectionalLight3D
	if fill == null:
		fill = DirectionalLight3D.new()
		fill.name = MINI_FILL_NAME
		fill.light_color = Color(0.95, 0.9, 0.82)
		fill.light_cull_mask = MINI_LAYER
		fill.light_specular = 0.0
		fill.shadow_enabled = false
		parent.add_child(fill)
	fill.light_energy = float(MINI_FILL.get(lighting, 0.0))
	fill.visible = fill.light_energy > 0.0


## The carried and darkvision lights of [param st] for the lighting now.
func update(st: StandeeMiniature) -> void:
	var c := st.creature
	var gives := FogOfWarManager.has_vision(c) and lighting != "bright"
	var dv := int(darkvision_of.call(c)) if darkvision_of.is_valid() else Vision.creature_darkvision(c)
	var s := Vision.sight(c, lighting, dv, sight_ft)
	var bright := int(s["bright_ft"])
	var seen := _light(st, SIGHT_NAME, gives and bright == 0)
	if seen != null:
		seen.light_color = SIGHT
		seen.omni_range = maxf(1.5, float(s["sight_ft"]) / GridGeometry.FEET_PER_CELL)
		seen.omni_attenuation = 0.4
		seen.light_energy = 3.0 * float(s["sight_energy"])
		seen.light_specular = 0.2
		seen.shadow_enabled = shadows
	var carried := _light(st, LIGHT_NAME, gives and bright > 0)
	if carried != null:
		carried.light_color = WARM
		carried.omni_range = float(bright + int(s["dim_ft"])) / GridGeometry.FEET_PER_CELL
		carried.omni_attenuation = 0.9
		carried.light_energy = 5.0
		carried.shadow_enabled = shadows
	var sees := _light(st, DARKVISION_NAME, gives and int(s["darkvision_ft"]) > 0)
	if sees != null:
		sees.light_color = DARKVISION
		sees.omni_range = float(s["darkvision_ft"]) / GridGeometry.FEET_PER_CELL
		sees.omni_attenuation = 0.3
		sees.light_energy = 3.0
		sees.light_specular = 0.0
		sees.shadow_enabled = false


## The named light under [param st] (made when [param on]); null and freed when off.
func _light(st: StandeeMiniature, light_name: String, on: bool) -> OmniLight3D:
	var l := st.get_node_or_null(NodePath(light_name)) as OmniLight3D
	if not on:
		if l != null:
			l.queue_free()
		return null
	if l == null:
		l = OmniLight3D.new()
		l.name = light_name
		l.position = Vector3(0, HEIGHT, 0)
		l.light_cull_mask = NOT_MINIS
		st.add_child(l)
	return l
