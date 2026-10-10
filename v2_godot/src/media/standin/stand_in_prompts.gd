class_name StandInPrompts
extends RefCounted
## The prompt of an AI stand-in map: the DM's own description, the size in squares and feet so the scale fits the grid,
## a straight-down view, no grid, text or creatures, the style, and what to take from a layout picture when one goes
## along (the DM's sketch, or a draft to finish).

const STYLES: Array[String] = ["painted", "realistic", "ink"]
const DEFAULT_STYLE := "painted"
const STYLE_LABELS := {"painted": "Painted battle map", "realistic": "Realistic", "ink": "Ink and watercolour"}
const STYLE_TEXT := {
	"painted": "a hand-painted digital fantasy battle map like a published map pack: rich natural colours, soft light with gentle shadows, crisp detail",
	"realistic": "photo-realistic textures and natural light, as if photographed by a drone hovering directly overhead",
	"ink": "a classic adventure-module map: clean ink linework with soft watercolour washes in muted tones",
}
const LAYOUT_SKETCH := "sketch"
const LAYOUT_DRAFT := "draft"
const MAX_DESCRIPTION := 2000


## [param opts]: description, cols, rows, feet (per square), style, layout ("" | "sketch" | "draft").
static func build(opts: Dictionary) -> String:
	var cols := int(opts.get("cols", 20))
	var rows := int(opts.get("rows", 20))
	var feet := maxi(1, int(opts.get("feet", GridGeometry.FEET_PER_CELL)))
	var style := String(opts.get("style", DEFAULT_STYLE))
	var lines := PackedStringArray([
		"Create a top-down battle map for a tabletop role-playing game.",
		"Scene: %s" % clean_description(String(opts.get("description", ""))),
		"View: orthographic, looking straight down from directly above; no perspective, no horizon, no tilted walls.",
		("Scale: the picture shows an area %d feet wide and %d feet tall, %d by %d squares of %d feet. Keep this scale "
			+ "everywhere: a door is about 5 feet wide, a corridor 5 to 10 feet, a person takes up about 5 by 5 feet, "
			+ "a table is 5 to 10 feet long.") % [cols * feet, rows * feet, cols, rows, feet],
		"The map fills the whole picture edge to edge: no border, frame, margin, title, legend, compass or scale bar.",
		"Do not draw grid lines or squares, and no text, letters, numbers, labels, signatures or watermarks. No people, creatures or tokens: an empty scene ready for miniatures.",
		"Style: %s." % STYLE_TEXT.get(style, STYLE_TEXT[DEFAULT_STYLE]),
	])
	match String(opts.get("layout", "")):
		LAYOUT_SKETCH:
			lines.append("Layout: the attached picture is my own rough sketch of this map, a photo of paper. Follow its "
				+ "layout: where the rooms, walls, doors, paths, water and other features are and how large they are, "
				+ "stretched to fill the frame. Do not copy the pen strokes, the paper, shadows or handwriting: draw it "
				+ "as a finished map.")
		LAYOUT_DRAFT:
			lines.append("Layout: the attached picture is a draft of this map. Make the same map at full quality: keep "
				+ "its layout and composition exactly, and its colours and light unless the scene above asks for a change; "
				+ "crisp detail and textures.")
	return "\n".join(lines)


## The description as sent: trimmed, blank lines collapsed, at most MAX_DESCRIPTION characters.
static func clean_description(text: String) -> String:
	var parts := PackedStringArray()
	for line in text.strip_edges().split("\n"):
		var l := " ".join(line.strip_edges().split(" ", false))
		if l != "" or (not parts.is_empty() and parts[-1] != ""):
			parts.append(l)
	return "\n".join(parts).strip_edges().left(MAX_DESCRIPTION)


## The description offered first: the title, then the encounter's notes, else its first read-aloud text. A ready-made
## encounter's notes hold its story, secrets and party sizes: there the first read-aloud text and the notes' terrain go.
static func description_from(title: String, data: Dictionary) -> String:
	var read_aloud := ""
	for t: Variant in (data["read_aloud"] if typeof(data.get("read_aloud")) == TYPE_ARRAY else []):
		if typeof(t) == TYPE_DICTIONARY and Coerce.to_str((t as Dictionary).get("text"), "").strip_edges() != "":
			read_aloud = Coerce.to_str((t as Dictionary).get("text"), "").strip_edges()
			break
	var notes := Coerce.to_str(data.get("notes"), "").strip_edges()
	var body := notes if notes != "" else read_aloud
	if data.has(TemplateInstaller.KEY):
		body = "\n".join(PackedStringArray([read_aloud, terrain_note(notes)])).strip_edges()
	var head := title.strip_edges()
	if head != "" and not head.ends_with("."):
		head += "."
	return clean_description(head + ("\n" + body if body != "" else ""))


## The "Terrain: …" part of a ready-made encounter's notes (TemplateInstaller.notes_text()); "" without one.
static func terrain_note(notes: String) -> String:
	var label := "%s: " % CampaignTemplate.NOTE_LABELS["terrain"]
	for part in notes.split("\n\n"):
		if part.strip_edges().begins_with(label):
			return part.strip_edges()
	return ""
