class_name NameUtils
extends RefCounted

## Creature names from token file names ("goblin_warrior.png" -> "Goblin Warrior"), an exact port of V1's
## name_utils.py; its quirks are kept on purpose so a token gets the same name in both apps ("Fire_Giant" -> "Fire").

const KNOWN_WORDS: PackedStringArray = [
	# Races
	"human", "elf", "dwarf", "halfling", "gnome", "orc", "halforc", "halfelf",
	"tiefling", "dragonborn", "aasimar", "goliath", "tabaxi", "kenku", "goblin",
	"hobgoblin", "bugbear", "kobold", "lizardfolk", "firbolg", "genasi",
	"changeling", "shifter", "warforged", "tortle", "yuan", "githyanki",
	"githzerai", "triton", "minotaur", "centaur", "satyr", "fairy", "harengon",
	"drow", "eladrin",
	# Classes
	"fighter", "wizard", "rogue", "cleric", "ranger", "paladin", "barbarian",
	"bard", "druid", "monk", "sorcerer", "warlock", "artificer",
	# Creature types
	"bandit", "guard", "knight", "soldier", "archer", "sniper", "assassin",
	"captain", "chief", "warrior", "mage", "priest", "acolyte", "cultist",
	"skeleton", "zombie", "ghoul", "vampire", "werewolf", "ogre", "troll",
	"giant", "dragon", "wyrmling", "wyvern", "demon", "devil", "elemental",
	"golem", "beast", "wolf", "bear", "spider", "rat", "snake", "bat",
	"scout", "spy", "thug", "noble", "commoner", "veteran", "berserker",
	"gladiator", "necromancer", "lich", "wraith", "specter", "ghost",
	# Descriptors
	"young", "adult", "ancient", "red", "blue", "green", "black", "white",
	"gold", "silver", "bronze", "copper", "brass", "fire", "ice", "storm",
	"shadow", "dark", "light", "wild", "feral",
]
const DISPLAY_NAMES := {"halforc": "Half-Orc", "halfelf": "Half-Elf", "yuan": "Yuan-Ti"}
const NOISE: PackedStringArray = [
	"token", "editor", "uploads", "humanoid", "beast", "monstrosity", "undead", "fiend",
	"celestial", "fey", "aberration", "construct", "ooze", "plant", "dragon", "giant", "elemental",
]

static var _sorted_words := PackedStringArray()
static var _re := {}


static func extract_creature_name(filename: String) -> String:
	var name := filename
	var dot := filename.rfind(".")
	if dot != -1:
		name = filename.substr(0, dot)
	var m := _rx("token-uploads_\\w+?_([a-zA-Z]+\\d*?)_\\d{4}").search(name)
	if m != null:
		name = m.get_string(1)
	else:
		var meaningful := PackedStringArray()
		for p in _split(name, "[_\\-/\\\\]"):
			var p_lower := p.to_lower().strip_edges()
			if p_lower == "":
				continue
			if _rx("^\\d{4}-\\d{2}").search(p_lower) != null or _rx("^\\d{2}_\\d{2}").search(p_lower) != null:
				continue
			if _rx("^T?\\d+[_:.]").search(p_lower) != null:
				continue
			if _rx("^\\d+$").search(p_lower) != null:
				continue
			if NOISE.has(p_lower) and meaningful.size() > 0:
				continue
			if p_lower.length() > 2:
				meaningful.append(p)
		if not meaningful.is_empty():
			name = " ".join(meaningful)
	var name_clean := _rx("\\d+$").sub(name.strip_edges(), "")
	if name_clean == "":
		name_clean = name.strip_edges()
	var result_parts := PackedStringArray()
	for part in _split(name_clean, "[\\s_\\-]+"):
		if part == "":
			continue
		result_parts.append(split_compound(part.to_lower()))
	if result_parts.is_empty():
		return py_capitalize(name_clean)
	return " ".join(result_parts)


## "halforcfighter" -> "Half-Orc Fighter".
static func split_compound(text: String) -> String:
	var has_upper_tail := false
	for i in range(1, text.length()):
		var ch := text[i]
		if ch != ch.to_lower():
			has_upper_tail = true
			break
	if has_upper_tail:
		var parts := PackedStringArray()
		for m: RegExMatch in _rx("[A-Z][a-z]*|[a-z]+").search_all(text):
			parts.append(m.get_string())
		if parts.size() > 1:
			var caps := PackedStringArray()
			for p in parts:
				caps.append(py_capitalize(p))
			return " ".join(caps)
	var remaining := text.to_lower()
	var words := PackedStringArray()
	var sorted := _words_by_length()
	while remaining != "":
		var matched := false
		for word in sorted:
			if remaining.begins_with(word):
				words.append(DISPLAY_NAMES.get(word, py_capitalize(word)))
				remaining = remaining.substr(word.length())
				matched = true
				break
		if not matched:
			var next_match := remaining.length()
			for word in sorted:
				var idx := remaining.find(word, 1)
				if idx > 0 and idx < next_match:
					next_match = idx
			var chunk := remaining.substr(0, next_match)
			if chunk != "":
				words.append(py_capitalize(chunk))
			remaining = remaining.substr(next_match)
	if not words.is_empty():
		return " ".join(words)
	return py_capitalize(text)


## "Goblin" for count 1, "Goblin 3" for the third of several (V1).
static func numbered(base: String, index: int, count: int) -> String:
	return base if count <= 1 else "%s %d" % [base, index + 1]


## Python str.capitalize().
static func py_capitalize(s: String) -> String:
	if s == "":
		return s
	return s.substr(0, 1).to_upper() + s.substr(1).to_lower()


static func _words_by_length() -> PackedStringArray:
	if _sorted_words.is_empty():
		var arr := Array(KNOWN_WORDS)
		arr.sort_custom(func(a: String, b: String) -> bool:
			return a.length() > b.length() or (a.length() == b.length() and a < b))
		_sorted_words = PackedStringArray(arr)
	return _sorted_words


static func _rx(pattern: String) -> RegEx:
	if not _re.has(pattern):
		var r := RegEx.new()
		r.compile(pattern)
		_re[pattern] = r
	return _re[pattern]


## Python re.split (keeps empty strings).
static func _split(text: String, pattern: String) -> PackedStringArray:
	var out := PackedStringArray()
	var pos := 0
	for m: RegExMatch in _rx(pattern).search_all(text):
		out.append(text.substr(pos, m.get_start() - pos))
		pos = m.get_end()
	out.append(text.substr(pos))
	return out
