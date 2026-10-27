class_name Vision
extends RefCounted

## 5e vision on the fog of war: the map's lighting (bright, dim or dark: maps[file].lighting), the light a creature
## carries (CreatureState.extra LIGHT_KEY) and its darkvision (a character's species or lineage, else extra
## DARKVISION_KEY). In the dark a creature sees its light's bright and dim radius and, in grey, as far as its
## darkvision reaches; in dim light darkvision sees normally.

const LIGHT_KEY := "light_source"
const DARKVISION_KEY := "darkvision"
const LIGHTING_SETTING := "lighting"
const LIGHTINGS: PackedStringArray = ["bright", "dim", "dark"]
const LIGHTING_LABELS := {"bright": "☀ Bright", "dim": "◐ Dim", "dark": "☾ Dark"}
## id -> {name, bright, dim} in feet (SRD).
const LIGHTS := {
	"torch": {"name": "Torch", "bright": 20, "dim": 20},
	"lantern": {"name": "Lantern", "bright": 30, "dim": 30},
	"light": {"name": "Light cantrip", "bright": 20, "dim": 20},
	"candle": {"name": "Candle", "bright": 5, "dim": 5},
}
const LIGHT_ORDER: PackedStringArray = ["torch", "lantern", "light", "candle"]
## Random levels are dungeons and caves: dark until the DM says otherwise.
const DARK_FOLDERS: PackedStringArray = ["Generated"]


## The carried light's {name, bright, dim}; {} = none.
static func light_of(c: CreatureState) -> Dictionary:
	return LIGHTS.get(str(c.extra.get(LIGHT_KEY, "")), {}) if c != null else {}


## Darkvision in feet from a character record (lineage over species), else 0.
static func record_darkvision(rec: Dictionary, db: RulesDB) -> int:
	var sp: Variant = rec.get("species")
	if not sp is Dictionary or db == null:
		return 0
	var sid := str((sp as Dictionary).get("id", ""))
	var lin := db.lineage(sid, str((sp as Dictionary).get("lineage", "")))
	return maxi(Coerce.to_int(lin.get("darkvision"), 0), Coerce.to_int(db.species_record(sid).get("darkvision"), 0))


## A creature's own darkvision (extra DARKVISION_KEY) when no character says otherwise.
static func creature_darkvision(c: CreatureState) -> int:
	return maxi(0, Coerce.to_int(c.extra.get(DARKVISION_KEY), 0)) if c != null else 0


## [param settings] (maps[file]) lighting, or the default for [param map_path]'s folder.
static func lighting_of(settings: Dictionary, map_path: String) -> String:
	var v := str(settings.get(LIGHTING_SETTING, ""))
	if v in LIGHTINGS:
		return v
	return "dark" if map_path.get_base_dir().get_file() in DARK_FOLDERS else "bright"


static func next_lighting(current: String) -> String:
	return LIGHTINGS[(LIGHTINGS.find(current) + 1) % LIGHTINGS.size()]


## What [param c] sees by under [param lighting] with [param darkvision_ft] and [param sight_ft] (the table's vision
## radius in good light): {sight_ft, sight_energy, bright_ft (0 = no carried light), dim_ft, darkvision_ft}.
static func sight(c: CreatureState, lighting: String, darkvision_ft: int, sight_ft: int) -> Dictionary:
	var lit := light_of(c)
	var bright := int(lit.get("bright", 0))
	var dim := int(lit.get("dim", 0))
	match lighting:
		"dark":
			return {"sight_ft": bright + dim if bright > 0 else 5, "sight_energy": 0.75 if bright > 0 else 0.22,
				"bright_ft": bright, "dim_ft": dim, "darkvision_ft": darkvision_ft}
		"dim":
			return {"sight_ft": maxi(sight_ft, bright + dim), "sight_energy": 0.62 if bright > 0 else 0.34,
				"bright_ft": bright, "dim_ft": dim, "darkvision_ft": darkvision_ft}
	return {"sight_ft": sight_ft, "sight_energy": 0.62, "bright_ft": 0, "dim_ft": 0, "darkvision_ft": 0}
