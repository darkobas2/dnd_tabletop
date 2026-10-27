class_name PartyCatalog
extends RefCounted

## V1's race/class reading of player_sprites file names ("Half_Elf_Fighter2.png" -> Half-Elf,
## Fighter, variant 2): used to filter the party picker.

const KNOWN_CLASSES: PackedStringArray = ["Barbarian", "Bard", "Cleric", "Druid", "Fighter", "Monk",
	"Paladin", "Ranger", "Rogue", "Sorcerer", "Warlock", "Wizard", "Artificer"]
const RACE_DISPLAY := {"HalfElf": "Half-Elf", "HalfOrc": "Half-Orc"}


## {race: String ("" = any race), class: String ("" = unknown), variant: int (1 = base file)}.
static func parse(filename: String) -> Dictionary:
	var stem := filename.get_basename()
	var parts := stem.split("_", false)
	if parts.is_empty():
		return {"race": "", "class": "", "variant": 1}
	var rx := RegEx.create_from_string("^([A-Za-z]+)(\\d*)$")
	var words := PackedStringArray()
	var variant := 1
	for i in parts.size():
		var m := rx.search(parts[i])
		if m == null:
			return {"race": "", "class": "", "variant": 1}
		words.append(m.get_string(1))
		if i == parts.size() - 1 and m.get_string(2) != "":
			variant = maxi(1, m.get_string(2).to_int())
	if words.size() == 1:
		if words[0] in KNOWN_CLASSES:
			return {"race": "", "class": words[0], "variant": variant}
		return {"race": _display_race(words[0]), "class": "", "variant": variant}
	var race := "".join(words.slice(0, words.size() - 1))
	return {"race": _display_race(race), "class": words[words.size() - 1], "variant": variant}


## Sorted race names present in [param filenames] (standalone class files match every race).
static func races(filenames: PackedStringArray) -> PackedStringArray:
	var seen := {}
	for f in filenames:
		var p := parse(f)
		if p["race"] != "" and p["class"] != "":
			seen[p["race"]] = true
	var out := PackedStringArray(seen.keys())
	out.sort()
	return out


static func classes(filenames: PackedStringArray) -> PackedStringArray:
	var seen := {}
	for f in filenames:
		var p := parse(f)
		if p["class"] != "":
			seen[p["class"]] = true
	var out := PackedStringArray(seen.keys())
	out.sort()
	return out


## True when the sprite matches the filter ("" = any).
static func matches(filename: String, race: String, klass: String) -> bool:
	var p := parse(filename)
	if klass != "" and p["class"] != klass:
		return false
	if race != "" and p["race"] != "" and p["race"] != race:
		return false
	if race != "" and p["race"] == "" and p["class"] == "":
		return false
	return true


static func _display_race(raw: String) -> String:
	return str(RACE_DISPLAY.get(raw, raw))
