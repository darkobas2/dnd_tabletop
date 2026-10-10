class_name GenericToken
extends RefCounted

## A round token with a creature's initials, tinted by creature type, for monsters without art.

const SIZE := 256
const RIM := Color(0.08, 0.07, 0.06)
const TYPE_COLORS := {
	"aberration": Color("#7e3fa8"), "beast": Color("#5f7f2a"), "celestial": Color("#b8922a"),
	"construct": Color("#6d7680"), "dragon": Color("#b5651d"), "elemental": Color("#c96b25"), "fey": Color("#2f9e7a"),
	"fiend": Color("#a8322d"), "giant": Color("#8a5a3c"), "humanoid": Color("#3f6fa8"), "monstrosity": Color("#8c4f2b"),
	"ooze": Color("#6f9a35"), "plant": Color("#3f8f3f"), "undead": Color("#5b5ea6"),
}
const DEFAULT_COLOR := Color("#8a2e2e")
const SMALL_WORDS: PackedStringArray = ["the", "of", "a", "an", "and", "at", "in", "on", "to"]
## 5×7 glyphs, one 5-bit row each (top first).
const GLYPHS := {
	"A": [14, 17, 17, 31, 17, 17, 17], "B": [30, 17, 17, 30, 17, 17, 30], "C": [14, 17, 16, 16, 16, 17, 14],
	"D": [30, 17, 17, 17, 17, 17, 30], "E": [31, 16, 16, 30, 16, 16, 31], "F": [31, 16, 16, 30, 16, 16, 16],
	"G": [14, 17, 16, 23, 17, 17, 15], "H": [17, 17, 17, 31, 17, 17, 17], "I": [14, 4, 4, 4, 4, 4, 14],
	"J": [7, 2, 2, 2, 2, 18, 12], "K": [17, 18, 20, 24, 20, 18, 17], "L": [16, 16, 16, 16, 16, 16, 31],
	"M": [17, 27, 21, 21, 17, 17, 17], "N": [17, 17, 25, 21, 19, 17, 17], "O": [14, 17, 17, 17, 17, 17, 14],
	"P": [30, 17, 17, 30, 16, 16, 16], "Q": [14, 17, 17, 17, 21, 18, 13], "R": [30, 17, 17, 30, 20, 18, 17],
	"S": [15, 16, 16, 14, 1, 1, 30], "T": [31, 4, 4, 4, 4, 4, 4], "U": [17, 17, 17, 17, 17, 17, 14],
	"V": [17, 17, 17, 17, 17, 10, 4], "W": [17, 17, 17, 21, 21, 21, 10], "X": [17, 17, 10, 4, 10, 17, 17],
	"Y": [17, 17, 17, 10, 4, 4, 4], "Z": [31, 1, 2, 4, 8, 16, 31], "?": [14, 17, 1, 2, 4, 0, 4],
	"0": [14, 17, 19, 21, 25, 17, 14], "1": [4, 12, 4, 4, 4, 4, 14], "2": [14, 17, 1, 2, 4, 8, 31],
	"3": [31, 2, 4, 2, 1, 17, 14], "4": [2, 6, 10, 18, 31, 2, 2], "5": [31, 16, 30, 1, 1, 17, 14],
	"6": [6, 8, 16, 30, 17, 17, 14], "7": [31, 1, 2, 4, 8, 8, 8], "8": [14, 17, 17, 14, 17, 17, 14],
	"9": [14, 17, 17, 15, 1, 2, 12], "-": [0, 0, 0, 31, 0, 0, 0], ",": [0, 0, 0, 0, 0, 4, 8],
}


## Up to two letters of [param name] ("Giant Rat" -> "GR", "Goblin 2" -> "G", "The Quiet Man" -> "QM"): words that
## are no letters, and small words such as "the" and "of" while the name has others, are skipped.
static func initials(name: String) -> String:
	var words := Array(name.split(" ", false)).filter(func(w: String) -> bool: return w[0].to_upper() != w[0].to_lower())
	var main := words.filter(func(w: String) -> bool: return not w.to_lower() in SMALL_WORDS)
	var out := ""
	for word: String in (main if not main.is_empty() else words):
		out += word[0].to_upper()
		if out.length() == 2:
			break
	return out if out != "" else "?"


static func color_for(creature_type: String) -> Color:
	return TYPE_COLORS.get(creature_type.to_lower(), DEFAULT_COLOR)


## A [param size] px RGBA token: a dark rim, a disc in the creature type's colour and the initials in white.
static func image(name: String, creature_type: String, size: int = SIZE) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := Vector2(size, size) * 0.5
	var r_out := size * 0.48
	var rim := size * 0.045
	var fill := color_for(creature_type)
	for y in size:
		for x in size:
			var d := Vector2(x + 0.5, y + 0.5).distance_to(c)
			var a := clampf(r_out - d + 0.5, 0.0, 1.0)
			if a <= 0.0:
				continue
			var inner := clampf(r_out - rim - d + 0.5, 0.0, 1.0)
			var shade := fill.darkened(0.35 * clampf(d / r_out, 0.0, 1.0))
			var col := RIM.lerp(shade, inner)
			col.a = a
			img.set_pixel(x, y, col)
	var text := initials(name)
	var px := maxi(1, int(size / 24.0))
	var w := text_width(text, px)
	var origin := Vector2i(roundi(c.x - w * 0.5), roundi(c.y - 3.5 * px))
	var drop := maxi(1, int(px / 4.0))
	draw_text(img, text, origin + Vector2i(drop, drop), px, Color(0, 0, 0, 0.55))
	draw_text(img, text, origin, px, Color.WHITE)
	return img


## Writes image() as a PNG (a link at [param path] is replaced, never written through).
static func write(path: String, name: String, creature_type: String, size: int = SIZE) -> Error:
	return SafeFiles.save_png(image(name, creature_type, size), path)


## Width in pixels of [param text] at [param px] pixels per font dot (one dot between letters).
static func text_width(text: String, px: int) -> int:
	return maxi(0, text.length() * 6 - 1) * px


## Draws upper-case letters, digits and "-" / "," / "?" at [param at] (top-left), [param px] pixels per dot.
static func draw_text(img: Image, text: String, at: Vector2i, px: int, color: Color) -> void:
	var x := at.x
	for ch in text.to_upper():
		var rows: Array = GLYPHS.get(ch, [])
		for row in rows.size():
			for bit in 5:
				if int(rows[row]) & (16 >> bit):
					blend_rect(img, Rect2i(x + bit * px, at.y + row * px, px, px), color)
		x += 6 * px


## [param color] over the pixels of [param rect] (clipped to the image).
static func blend_rect(img: Image, rect: Rect2i, color: Color) -> void:
	var r := rect.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if not r.has_area():
		return
	if color.a >= 1.0:
		img.fill_rect(r, color)
		return
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			img.set_pixel(x, y, img.get_pixel(x, y).blend(color))
