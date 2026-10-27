class_name PortraitPrompts
extends RefCounted
## The token prompt (ROADMAP §7): the player's likeness from the photo, the character from phrase tables, the style as
## text only (no library image is sent, decision D10) and one full-body figure on a flat key colour that PortraitKeyer
## removes.

const STYLES: Array[String] = ["realistic", "sticker", "classic", "painted"]
## Realistic by default: the DM found the chibi house style too cartoonish for player characters.
const DEFAULT_STYLE := "realistic"
const STYLE_LABELS := {"realistic": "Realistic", "sticker": "Sticker (chibi)", "classic": "Classic hero",
	"painted": "Painted miniature"}
const STYLE_HINTS := {
	"realistic": "Realistic fantasy art: true adult proportions, a believable face, detailed gear, no cartoon look.",
	"sticker": "Chibi figure with bold ink and a white die-cut rim, like most of the token library.",
	"classic": "Heroic proportions, bold ink, flat shading and the same white rim.",
	"painted": "Painterly shading, natural proportions, no rim (like the Aasimar and Goliath sprites).",
}
const STYLE_TEXT := {
	"realistic": "Style: realistic fantasy character art, like a detailed illustration in a role-playing game book — "
		+ "true-to-life adult anatomy and proportions (the head about one seventh of the height, never oversized), a "
		+ "believable face with natural features and expression, realistic materials and textures on clothes, armour and "
		+ "weapons, soft natural lighting and subtle shading, muted natural colours. Not a cartoon, not chibi, not anime, "
		+ "no big eyes, no thick outlines, no border. Seen slightly from above and in front, the face fully visible.",
	"sticker": "Style: a die-cut sticker token — chibi proportions (the head about a third of the height), bold black ink "
		+ "outlines, flat cel shading with one shadow and one highlight tone, saturated colours, a thick white die-cut "
		+ "border around the whole silhouette, seen from above and in front like a miniature on a table, the face fully visible.",
	"classic": "Style: a heroic tabletop token — natural heroic adult proportions (not chibi, the head not oversized), bold black ink outlines, flat cel shading with one "
		+ "shadow and one highlight tone, saturated colours, a thick white die-cut border around the whole silhouette, seen "
		+ "slightly from above and in front, the face fully visible.",
	"painted": "Style: a painted fantasy miniature — natural proportions, soft painterly shading and rich colours, no outline "
		+ "border, seen slightly from above and in front, the face fully visible.",
}
## Never white: a white key ate an Aasimar's white wings.
const KEY_GREEN := Color(0.0, 1.0, 0.0)
const KEY_MAGENTA := Color(1.0, 0.0, 1.0)
const GREEN_SPECIES: PackedStringArray = ["orc", "half-orc", "goblin", "hobgoblin", "lizardfolk", "yuan-ti", "bugbear"]
const GREEN_CLASSES: PackedStringArray = ["druid", "ranger"]
## Heads the photo cannot carry over: the player is told the likeness will be limited.
const NON_HUMAN_HEADS: PackedStringArray = ["dragonborn", "kenku", "tabaxi", "tortle", "lizardfolk", "aarakocra", "minotaur",
	"leonin", "owlin", "harengon", "loxodon", "centaur", "satyr"]
## The species decides the skin (the photo's skin tone is not kept).
const OWN_SKIN: PackedStringArray = ["orc", "half-orc", "goliath", "firbolg", "genasi", "triton", "githyanki", "githzerai"]
const ANCESTRY := {
	"human": "a human",
	"elf": "an elf: long pointed ears, slender build",
	"half-elf": "a half-elf: slightly pointed ears",
	"dwarf": "a dwarf: short and stocky, braided hair, a beard only if the person in the photo has one",
	"halfling": "a halfling: small, curly hair, bare feet",
	"gnome": "a gnome: very small, big eyes",
	"orc": "an orc: grey-green skin, small lower tusks, a strong build",
	"half-orc": "a half-orc: grey-green skin, small lower tusks",
	"tiefling": "a tiefling: curved horns and a long tail",
	"aasimar": "an aasimar: a faint golden glow around the figure",
	"goliath": "a goliath: very tall and broad, grey stone-like skin with darker markings",
	"firbolg": "a firbolg: big and gentle, blue-grey skin and long drooping ears",
	"dragonborn": "a dragonborn: a dragon-like head with scales and a short snout, a strong build",
	"kenku": "a kenku: a raven-like bird head with black feathers",
	"tabaxi": "a tabaxi: a cat-like head with fur and whiskers, and a tail",
	"tortle": "a tortle: a turtle-like head and a shell on the back",
}
const GEAR := {
	"barbarian": "a fur mantle and a greataxe", "bard": "a colourful doublet and a lute", "cleric": "chain mail, a holy symbol and a mace",
	"druid": "leaf-trimmed robes and a wooden staff", "fighter": "plate armour, a sword and a shield", "monk": "simple wrapped robes",
	"paladin": "shining plate armour and a glowing sword", "ranger": "a hooded cloak and a longbow", "rogue": "a dark hood and daggers",
	"sorcerer": "magic swirling from the hands", "warlock": "dark robes and purple eldritch energy",
	"wizard": "robes, a spellbook and a staff", "artificer": "goggles, a leather apron and a clockwork gadget",
}
const MAX_EXTRA := 200


## [param c]: {species, species_name, lineage_name, class, class_name, style, extra}.
static func build(c: Dictionary) -> String:
	var species := String(c.get("species", ""))
	var style := String(c.get("style", DEFAULT_STYLE))
	if not style in STYLES:
		style = DEFAULT_STYLE
	var key := key_color(species, String(c.get("class", "")), String(c.get("extra", "")))
	var lines := PackedStringArray()
	lines.append("Create one character token for a fantasy tabletop game from the photo of the player.")
	lines.append(identity_text(species))
	lines.append("Character: %s %s — %s." % [ancestry_text(c), class_text(c), gear_text(c)])
	var extra := clean_extra(String(c.get("extra", "")))
	if extra != "":
		lines.append("The player's wishes: %s" % extra)
	lines.append(STYLE_TEXT[style])
	lines.append("Composition: exactly one full-body character, standing, centred, about 80% of the image height.")
	lines.append("Background: perfectly flat uniform pure %s (%s) everywhere outside the %s — no gradient, texture, floor, cast shadow, glow, frame, text or watermark." % [
		key_name(key), "#" + key.to_html(false).to_upper(), "white border" if style != "painted" else "figure"])
	return "\n".join(lines)


static func identity_text(species: String) -> String:
	if likeness_limited(species):
		return "From the photo carry over only the eye colour, the hair colour (as the colour of the frill, feathers or fur), " \
			+ "the expression, glasses or jewellery and the build; ignore the photo's background, lighting and clothes."
	var skin := "" if species in OWN_SKIN else " skin tone,"
	return "The character must be instantly recognisable as this person: keep their face shape, eyes (shape and colour), " \
		+ "eyebrows, nose, mouth,%s hairstyle and hair colour, facial hair and glasses exactly as in the photo, with a " % skin \
		+ "confident friendly expression; ignore the photo's background, lighting and clothes."


static func ancestry_text(c: Dictionary) -> String:
	var species := String(c.get("species", ""))
	var text := String(ANCESTRY.get(species, ""))
	var display := String(c.get("species_name", "")).strip_edges()
	if text == "":
		text = _article(display if display != "" else (_pretty(species) if species != "" else "human"))
	var lineage := String(c.get("lineage_name", "")).strip_edges()
	if species == "dragonborn" and lineage != "":
		text += ", %s scales" % lineage.to_lower()
	elif lineage != "":
		text += " (%s)" % lineage
	return text


static func class_text(c: Dictionary) -> String:
	var name := String(c.get("class_name", "")).strip_edges()
	if name == "":
		name = _pretty(String(c.get("class", ""))) if String(c.get("class", "")) != "" else "adventurer"
	return name.to_lower()


static func gear_text(c: Dictionary) -> String:
	var cid := String(c.get("class", ""))
	return String(GEAR.get(cid, "an adventurer's gear"))


## Magenta for characters that are mostly green (orcs, druids, rangers, a player asking for green).
static func key_color(species: String, class_id: String, extra: String = "") -> Color:
	if species in GREEN_SPECIES or class_id in GREEN_CLASSES or extra.to_lower().contains("green"):
		return KEY_MAGENTA
	return KEY_GREEN


static func key_name(key: Color) -> String:
	return "magenta" if key.is_equal_approx(KEY_MAGENTA) else "green"


static func likeness_limited(species: String) -> bool:
	return species in NON_HUMAN_HEADS


## One line, at most MAX_EXTRA characters.
static func clean_extra(text: String) -> String:
	var one := " ".join(text.replace("\r", " ").replace("\t", " ").split("\n", false)).strip_edges()
	while one.contains("  "):
		one = one.replace("  ", " ")
	return one.left(MAX_EXTRA)


static func _article(word: String) -> String:
	var w := word.strip_edges().to_lower()
	return ("an " if w.left(1) in ["a", "e", "i", "o", "u"] else "a ") + w


## "half-elf" -> "half elf".
static func _pretty(id: String) -> String:
	return id.replace("-", " ").replace("_", " ")
