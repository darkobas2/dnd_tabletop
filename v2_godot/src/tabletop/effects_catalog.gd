class_name AreaEffectsCatalog
extends RefCounted

## The 30 V1 spell / area templates (core/effects.py, same names, shapes, sizes, colors, opacities and
## categories). radius = squares: circle radius, cube side, cone / line length. animation "" = none.

const CATALOG: Dictionary = {
	# Damage
	"Fireball": {"shape": "circle", "radius": 4, "color": "#ff4500", "opacity": 0.35, "animation": "flicker", "category": "Damage"},
	"Lightning Bolt": {"shape": "line", "radius": 20, "color": "#00bfff", "opacity": 0.4, "animation": "flicker", "category": "Damage"},
	"Burning Hands": {"shape": "cone", "radius": 3, "color": "#ff6600", "opacity": 0.35, "animation": "flicker", "category": "Damage"},
	"Cloud of Daggers": {"shape": "cube", "radius": 1, "color": "#c0c0c0", "opacity": 0.4, "animation": "flicker", "category": "Damage"},
	"Moonbeam": {"shape": "circle", "radius": 1, "color": "#e6e6fa", "opacity": 0.35, "animation": "pulse", "category": "Damage"},
	"Spirit Guardians": {"shape": "circle", "radius": 3, "color": "#ffd700", "opacity": 0.35, "animation": "swirl", "category": "Damage"},
	"Spike Growth": {"shape": "circle", "radius": 4, "color": "#8b4513", "opacity": 0.3, "animation": "", "category": "Damage"},
	# Control / terrain
	"Fog Cloud": {"shape": "circle", "radius": 4, "color": "#c8c8c8", "opacity": 0.5, "animation": "swirl", "category": "Control"},
	"Darkness": {"shape": "circle", "radius": 3, "color": "#1a0033", "opacity": 0.6, "animation": "pulse", "category": "Control"},
	"Silence": {"shape": "circle", "radius": 4, "color": "#6a6acc", "opacity": 0.4, "animation": "pulse", "category": "Control"},
	"Entangle": {"shape": "cube", "radius": 4, "color": "#228b22", "opacity": 0.35, "animation": "", "category": "Control"},
	"Web": {"shape": "cube", "radius": 4, "color": "#f5f5f5", "opacity": 0.3, "animation": "", "category": "Control"},
	"Grease": {"shape": "cube", "radius": 2, "color": "#9e8c6c", "opacity": 0.3, "animation": "", "category": "Control"},
	"Stinking Cloud": {"shape": "circle", "radius": 4, "color": "#9acd32", "opacity": 0.4, "animation": "swirl", "category": "Control"},
	"Sleet Storm": {"shape": "circle", "radius": 8, "color": "#b0e0e6", "opacity": 0.4, "animation": "swirl", "category": "Control"},
	"Plant Growth": {"shape": "circle", "radius": 20, "color": "#006400", "opacity": 0.35, "animation": "", "category": "Control"},
	"Hunger of Hadar": {"shape": "circle", "radius": 4, "color": "#0d001a", "opacity": 0.65, "animation": "pulse", "category": "Control"},
	"Antimagic Field": {"shape": "circle", "radius": 2, "color": "#a0a0d0", "opacity": 0.45, "animation": "pulse", "category": "Control"},
	# Walls / barriers
	"Wall of Fire": {"shape": "line", "radius": 12, "color": "#ff4500", "opacity": 0.45, "animation": "flicker", "category": "Wall"},
	"Wall of Force": {"shape": "line", "radius": 10, "color": "#87ceeb", "opacity": 0.45, "animation": "pulse", "category": "Wall"},
	"Wall of Thorns": {"shape": "line", "radius": 12, "color": "#2e8b57", "opacity": 0.35, "animation": "", "category": "Wall"},
	"Blade Barrier": {"shape": "line", "radius": 20, "color": "#c0c0c0", "opacity": 0.35, "animation": "flicker", "category": "Wall"},
	# Buffs / auras
	"Bless": {"shape": "circle", "radius": 1, "color": "#ffd700", "opacity": 0.35, "animation": "pulse", "category": "Buff"},
	"Aura of Vitality": {"shape": "circle", "radius": 6, "color": "#00ff7f", "opacity": 0.35, "animation": "pulse", "category": "Buff"},
	# Hazards / environmental
	"Bonfire": {"shape": "circle", "radius": 1, "color": "#ff6600", "opacity": 0.4, "animation": "flicker", "category": "Hazard"},
	"Lava": {"shape": "cube", "radius": 2, "color": "#ff2200", "opacity": 0.5, "animation": "flicker", "category": "Hazard"},
	"Poison Gas": {"shape": "circle", "radius": 3, "color": "#7cfc00", "opacity": 0.35, "animation": "swirl", "category": "Hazard"},
	"Ice": {"shape": "cube", "radius": 2, "color": "#add8e6", "opacity": 0.3, "animation": "", "category": "Hazard"},
	"Water (Deep)": {"shape": "cube", "radius": 3, "color": "#1e90ff", "opacity": 0.3, "animation": "swirl", "category": "Hazard"},
	"Rubble": {"shape": "cube", "radius": 2, "color": "#696969", "opacity": 0.35, "animation": "", "category": "Hazard"},
}


## Catalog row of [param effect_name] (a copy), or {} when unknown.
static func entry(effect_name: String) -> Dictionary:
	return (CATALOG[effect_name] as Dictionary).duplicate() if CATALOG.has(effect_name) else {}


## A new MapEffect from the catalog centered on [param center] (continuous cells, caller snaps).
static func make(effect_name: String, center: Vector2) -> MapEffect:
	var d := entry(effect_name)
	if d.is_empty():
		return null
	return MapEffect.create(effect_name, str(d["shape"]), center, int(d["radius"]), str(d["color"]),
		float(d["opacity"]), str(d["animation"]))


static func get_categories() -> Array[String]:
	var cats: Array[String] = []
	for effect_name: String in CATALOG:
		var cat: String = CATALOG[effect_name]["category"]
		if not cats.has(cat):
			cats.append(cat)
	cats.sort()
	return cats


## {category: [effect names sorted]}.
static func get_effects_by_category() -> Dictionary:
	var result: Dictionary = {}
	for cat in get_categories():
		result[cat] = []
	for effect_name: String in CATALOG:
		(result[CATALOG[effect_name]["category"]] as Array).append(effect_name)
	for cat: String in result:
		(result[cat] as Array).sort()
	return result
