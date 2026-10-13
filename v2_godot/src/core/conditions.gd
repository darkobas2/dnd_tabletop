class_name ConditionCatalog
extends RefCounted

## The 18 V1 conditions with exact colors, glyphs and descriptions; only drives the UI (conditions are strings).

## Conditions that include Incapacitated: adding one ends Concentration (5e).
const INCAPACITATING: PackedStringArray = ["Incapacitated", "Paralyzed", "Petrified", "Stunned", "Unconscious", "Dead"]
const UNKNOWN_COLOR := "#aaaaaa"
const UNKNOWN_GLYPH := "?"
const UNKNOWN_DESCRIPTION := "Unknown condition"

## name -> [hex color, glyph code point, description], in V1 order.
const _DATA := {
	"Blinded": ["#4a4a4a", 0x1F441, "A blinded creature can't see and automatically fails any ability check that requires sight."],
	"Charmed": ["#ff69b4", 0x2764, "A charmed creature can't attack the charmer or target the charmer with harmful abilities or magical effects."],
	"Deafened": ["#808080", 0x1F507, "A deafened creature can't hear and automatically fails any ability check that requires hearing."],
	"Exhaustion": ["#8b4513", 0x2B07, "Exhaustion effects are cumulative. Levels stack."],
	"Frightened": ["#9b59b6", 0x2620, "A frightened creature has disadvantage on ability checks and attack rolls while the source of its fear is within line of sight."],
	"Grappled": ["#e67e22", 0x1F91D, "A grappled creature's speed becomes 0, and it can't benefit from any bonus to its speed."],
	"Incapacitated": ["#7f8c8d", 0x1F4AB, "An incapacitated creature can't take actions or reactions."],
	"Invisible": ["#3498db", 0x1F47B, "An invisible creature is impossible to see without the aid of magic or a special sense."],
	"Paralyzed": ["#f1c40f", 0x26A1, "A paralyzed creature is incapacitated and can't move or speak. Auto-fails Str/Dex saves. Attacks have advantage, melee crits."],
	"Petrified": ["#95a5a6", 0x1F5FF, "A petrified creature is transformed into a solid inanimate substance. Weight increases x10."],
	"Poisoned": ["#27ae60", 0x2622, "A poisoned creature has disadvantage on attack rolls and ability checks."],
	"Prone": ["#d35400", 0x2B07, "A prone creature's only movement option is to crawl. Disadvantage on attacks. Melee attacks have advantage against it."],
	"Restrained": ["#c0392b", 0x26D3, "A restrained creature's speed becomes 0. Attack rolls against it have advantage. Its attacks have disadvantage."],
	"Stunned": ["#f39c12", 0x1F4A5, "A stunned creature is incapacitated, can't move, and can speak only falteringly."],
	"Unconscious": ["#2c3e50", 0x1F4A4, "An unconscious creature is incapacitated, can't move or speak, drops what it's holding, and falls prone."],
	"Concentrating": ["#2980b9", 0x1F52E, "Maintaining concentration on a spell. Taking damage requires a Constitution saving throw."],
	"Dead": ["#000000", 0x1F480, "The creature has died."],
	"Stable": ["#1abc9c", 0x1F49A, "The creature is stable at 0 HP and no longer makes death saving throws."],
}

static var _all_cache: Array[Dictionary] = []


## [{name, color: Color, color_hex, glyph, description}] in V1 order; fresh copies.
static func all() -> Array[Dictionary]:
	if _all_cache.is_empty():
		for n: String in _DATA:
			_all_cache.append(_make(n))
	var out: Array[Dictionary] = []
	for d in _all_cache:
		out.append(d.duplicate())
	return out


## V1 order.
static func names() -> PackedStringArray:
	return PackedStringArray(_DATA.keys())


## Alphabetical (V1's token-menu order).
static func sorted_names() -> PackedStringArray:
	var n := names()
	n.sort()
	return n


static func is_known(cond_name: String) -> bool:
	return _DATA.has(cond_name)


## Unknown names get V1's fallbacks.
static func info(cond_name: String) -> Dictionary:
	return _make(cond_name)


static func color_of(cond_name: String) -> Color:
	return Color.html(color_hex_of(cond_name))


static func color_hex_of(cond_name: String) -> String:
	return _DATA[cond_name][0] if _DATA.has(cond_name) else UNKNOWN_COLOR


static func glyph_of(cond_name: String) -> String:
	return String.chr(_DATA[cond_name][1]) if _DATA.has(cond_name) else UNKNOWN_GLYPH


## A dying PC's death saves as badges, [[text, color]] (successes, failures); empty for anyone else.
static func death_save_badges(c: CreatureState) -> Array:
	if not c.is_dying():
		return []
	return [["✓%d" % int(c.death_saves.get("successes", 0)), Color("#16a34a")],
		["✗%d" % int(c.death_saves.get("failures", 0)), Color("#b91c1c")]]


static func description_of(cond_name: String) -> String:
	return _DATA[cond_name][2] if _DATA.has(cond_name) else UNKNOWN_DESCRIPTION


static func _make(cond_name: String) -> Dictionary:
	return {
		"name": cond_name,
		"color": color_of(cond_name),
		"color_hex": color_hex_of(cond_name),
		"glyph": glyph_of(cond_name),
		"description": description_of(cond_name),
	}
