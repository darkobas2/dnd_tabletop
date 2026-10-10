class_name TemplateArt
extends RefCounted

## The art of a ready-made campaign (tools/campaign_templates/generate_map.gd, generate_token.gd): an encounter's own map
## from a brief of its texts (title, read-aloud, terrain, the features its notes rely on), the campaign's style line and
## a black-on-white layout sketch of its walls and feature cells on the exact grid StandInGrid plans; a creature's
## round token. Pure functions: Image and Dictionary in, data out.

## Every map of every campaign; the template's own "map_style" follows it.
const MAP_STYLE := "top-down orthographic painted battle map, no grid lines, no text or labels, no creatures"
const TOKEN_STYLE := ("a round token for a virtual tabletop: a hand-painted fantasy figure with bold, readable shapes, "
	+ "seen from above at a slight angle")
const MAP_MODEL := "gemini-3.1-flash-image"
const MAP_SIZE := "2K"
const TOKEN_MODEL := "gemini-3.1-flash-image"
const TOKEN_SIZE := "1K"
const MAP_JPEG_QUALITY := 0.88
const TOKEN_PX := 512
## The sketch is drawn at the 1K size of the map's aspect ratio.
const SKETCH_SIZE := "1K"
const MAX_FEATURE_SENTENCES := 6
## Words of the notes that name something the map has to show.
const FEATURE_WORDS: PackedStringArray = ["pit", "pool", "pond", "water", "river", "stream", "creek", "lake", "sea", "shore",
	"beach", "surf", "tide", "bridge", "door", "gate", "portcullis", "pillar", "column", "statue", "altar", "stair", "steps",
	"ladder", "well", "tree", "oak", "stump", "bush", "hedge", "boulder", "rock", "rubble", "ruin", "tent", "campfire", "fire",
	"brazier", "lava", "chasm", "cliff", "ledge", "platform", "balcony", "cage", "cell", "table", "bar", "counter", "barrel",
	"crate", "wagon", "cart", "boat", "ship", "hull", "mast", "dock", "pier", "tower", "throne", "sarcophag", "tomb", "grave",
	"coffin", "web", "mushroom", "garden", "hut", "cabin", "forge", "anvil", "furnace", "fountain", "tunnel", "cave",
	"crevice", "hole", "mud", "bog", "marsh", "reed", "ice", "sand", "fence", "palisade", "trench", "moat", "idol",
	"obelisk", "stones", "crater", "rift", "crystal", "nest", "egg", "bones", "skull", "hearth", "stable", "track", "road",
	"path", "trail", "ford", "vault", "shrine", "rope", "chain", "lever", "trap"]
## How the sketch draws each feature kind, as the prompt explains it.
const LEGEND := {"wall": "solid black squares are walls and solid rock", "water": "diagonal hatching is water",
	"pit": "cross-hatching is a pit or a drop", "door": "a thick black bar across a square is a door",
	"pillar": "a filled black dot is a pillar or column", "tree": "a ring is a tree", "rubble": "scattered specks are rubble",
	"stairs": "parallel lines are stairs", "fire": "a filled triangle is a fire or brazier",
	"furniture": "an outlined box is furniture (tables, beds, crates)", "bridge": "a ladder of lines is a bridge or walkway"}


## "1.2": the chapter and the encounter's number in it.
static func encounter_key(e: Dictionary) -> String:
	return "%d.%d" % [int(e["chapter"]) + 1, int(e["number"])]


## The encounter of [param t] named by "chapter.number" or its title; {} when none.
static func find_encounter(t: Dictionary, which: String) -> Dictionary:
	for e in CampaignTemplate.encounters(t):
		if encounter_key(e) == which.strip_edges() or str(e["data"].get("title", "")).to_lower() == which.strip_edges().to_lower():
			return e
	return {}


## The squares the encounter's positions refer to: its own map's grid, else the template's grid ({cols, rows}, or the
## lattice of its cell size on image_px), else the library map's; ZERO when unknown.
static func grid_size(t: Dictionary, enc: Dictionary, library: String = "") -> Vector2i:
	var own := CampaignTemplate.own_map(t, enc)
	if not own.is_empty() and int(own["cols"]) > 0 and int(own["rows"]) > 0:
		return Vector2i(int(own["cols"]), int(own["rows"]))
	var g: Variant = enc.get("grid")
	if typeof(g) == TYPE_DICTIONARY:
		var gd: Dictionary = g
		if gd.has("cols") and gd.has("rows"):
			return Vector2i(Coerce.to_int(gd["cols"], 0), Coerce.to_int(gd["rows"], 0))
		var img: Variant = gd.get("image_px")
		if typeof(img) == TYPE_ARRAY and (img as Array).size() == 2:
			var px := Vector2(Coerce.to_float(img[0], 0.0), Coerce.to_float(img[1], 0.0))
			var cal := CampaignTemplate.calibration(enc, "", px)
			if not cal.is_empty():
				return Vector2i(int(cal["cols"]), int(cal["rows"]))
	var path := CampaignTemplate.map_path(enc, library)
	if path != "" and FileAccess.file_exists(path):
		var cal := CampaignTemplate.calibration(enc, path, Vector2(ImageHeader.read_size(path)))
		if not cal.is_empty():
			return Vector2i(int(cal["cols"]), int(cal["rows"]))
	return Vector2i.ZERO


## The template.json "own_map" entry of a map made on [param plan]; [param walls] (cells) go in as its own walls when the
## encounter's walls are suggested from the library map (a painting gets other suggestions).
static func own_map_entry(enc: Dictionary, file: String, plan: Dictionary, walls: Array) -> Dictionary:
	var out := {"file": "%s/%s" % [CampaignTemplate.MAPS_FOLDER, file], "cols": int(plan["cols"]), "rows": int(plan["rows"])}
	if bool(CampaignTemplate.walls_spec(enc).get("suggest", false)):
		out["walls"] = {"add_rects": wall_rects(walls)}
	return out


## Wall cells as rows of [x0, y, x1, y] runs (the walls spec's add_rects).
static func wall_rects(cells: Array) -> Array:
	var sorted := cells.duplicate()
	sorted.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
	var out := []
	for c: Vector2i in sorted:
		var last: Array = out[-1] if not out.is_empty() else []
		if not last.is_empty() and int(last[1]) == c.y and int(last[2]) == c.x - 1:
			last[2] = c.x
		else:
			out.append([c.x, c.y, c.x, c.y])
	return out


## "1.2 The Fallen Oak - 23x15.jpg".
static func map_file(e: Dictionary, cols: int, rows: int) -> String:
	return "%s %s - %dx%d.jpg" % [encounter_key(e), CampaignStore.safe_name(str(e["data"].get("title", "Encounter"))), cols, rows]


## "the-keeper-of-skulls.png".
static func token_file(label: String) -> String:
	var slug := CharacterRecord.slug(label)
	return (slug if slug != "" else "creature") + ".png"


## What the scene is: {title, read_aloud (the first read-aloud text: the place as the party finds it; later ones bring
## its creatures), terrain, features (sentences of the tactics and secrets naming a place the map shows), layout (the
## template's feature kinds with their notes)}. Rules in brackets ("(AC 10, 10 hit points)") are left out.
static func brief(enc: Dictionary) -> Dictionary:
	var texts := PackedStringArray()
	for ra: Variant in (enc["read_aloud"] if typeof(enc.get("read_aloud")) == TYPE_ARRAY else []):
		if typeof(ra) == TYPE_DICTIONARY and Coerce.to_str((ra as Dictionary).get("text"), "").strip_edges() != "":
			texts.append(Coerce.to_str((ra as Dictionary).get("text"), "").strip_edges())
			break
	var notes: Dictionary = enc["notes"] if typeof(enc.get("notes")) == TYPE_DICTIONARY else {}
	var terrain := without_brackets(Coerce.to_str(notes.get("terrain"), ""))
	var found := PackedStringArray()
	for key in ["tactics", "secrets"]:
		for sentence in sentences(without_brackets(Coerce.to_str(notes.get(key), ""))):
			if found.size() < MAX_FEATURE_SENTENCES and not found.has(sentence) and names_feature(sentence):
				found.append(sentence)
	var layout := PackedStringArray()
	for f in CampaignTemplate.features(enc):
		var note := str(f["note"])
		layout.append(str(f["kind"]) + (" (%s)" % note if note != "" else ""))
	return {"title": Coerce.to_str(enc.get("title"), "").strip_edges(), "read_aloud": texts, "terrain": terrain,
		"features": found, "layout": layout}


## [param text] without its "( … )" parts.
static func without_brackets(text: String) -> String:
	var out := RegEx.create_from_string("\\s*\\([^()]*\\)").sub(text, "", true)
	return " ".join(out.split(" ", false)).strip_edges()


static func names_feature(sentence: String) -> bool:
	var low := " " + sentence.to_lower()
	for w in FEATURE_WORDS:
		if low.contains(" " + w):
			return true
	return false


## The sentences of [param text] (ends at ".", "!" or "?" before a space or the end).
static func sentences(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	var rx := RegEx.create_from_string("[^.!?]+[.!?]+[\"”’']*(?=\\s|$)")
	for m in rx.search_all(text.strip_edges()):
		var s := m.get_string().strip_edges()
		if s != "":
			out.append(s)
	return out


## The campaign's style line: MAP_STYLE, then the template's own "map_style".
static func style_line(t: Dictionary) -> String:
	var own := Coerce.to_str(t.get("map_style"), "").strip_edges()
	return MAP_STYLE + ("; " + own if own != "" else "")


## The map prompt for the planned grid ([param plan]: StandInGrid.plan()); [param sketch]: a layout sketch goes along.
static func map_prompt(t: Dictionary, enc: Dictionary, plan: Dictionary, sketch: bool,
		legend: PackedStringArray = PackedStringArray()) -> String:
	var b := brief(enc)
	var cols := int(plan["cols"])
	var rows := int(plan["rows"])
	var feet := GridGeometry.FEET_PER_CELL
	var scene := " ".join(b["read_aloud"])
	var lines := PackedStringArray([
		"Create a battle map for a tabletop role-playing game.",
		"Style: %s." % style_line(t),
		"Scene: %s.%s" % [str(b["title"]).trim_suffix("."), (" " + scene) if scene != "" else ""],
	])
	if str(b["terrain"]) != "":
		lines.append("Terrain: %s" % b["terrain"])
	if not (b["features"] as PackedStringArray).is_empty():
		lines.append("Places the encounter uses (paint the places, never the creatures): %s" % " ".join(b["features"]))
	if not (b["layout"] as PackedStringArray).is_empty():
		lines.append("Features: %s." % ", ".join(b["layout"]))
	lines.append(("Scale: the picture shows an area %d feet wide and %d feet tall, %d by %d squares of %d feet. Keep this scale "
		+ "everywhere: a door is about 5 feet wide, a corridor 5 to 10 feet, a person takes up about 5 by 5 feet.") % [
		cols * feet, rows * feet, cols, rows, feet])
	lines.append("View: orthographic, looking straight down from directly above; no perspective, no horizon, no tilted walls.")
	lines.append("The map fills the whole picture edge to edge: no border, frame, margin, title, legend, compass or scale bar.")
	lines.append("Do not draw grid lines or squares, and no text, letters, numbers, labels, signatures or watermarks. No people, "
		+ "creatures or tokens: an empty scene ready for miniatures.")
	if sketch:
		lines.append(("Layout: the attached black-and-white diagram is the exact plan of this map, drawn to the same frame. Put every "
			+ "wall, opening and feature where the diagram has it, at its size: %s; white is open ground or floor. Paint it as a "
			+ "finished map: do not copy the diagram's black shapes, lines, hatching or white paper.") % "; ".join(legend))
	return "\n".join(lines)


## The layout sketch on the planned grid at the 1K size of its aspect ratio (cells placed like StandInGrid.fit() places
## them on the picture): walls black, each feature kind its pattern. {image, legend (LEGEND lines of what it shows)};
## image null when there is nothing to draw. [param walls]: the encounter's wall cells.
static func layout_sketch(enc: Dictionary, plan: Dictionary, walls: Array) -> Dictionary:
	var feats := CampaignTemplate.features(enc)
	if walls.is_empty() and feats.is_empty():
		return {"image": null, "legend": PackedStringArray()}
	var px := StandInGrid.expected_px(str(plan["aspect"]), SKETCH_SIZE)
	var f := StandInGrid.fit(px, int(plan["cols"]), int(plan["rows"]))
	var rect: Rect2i = f["rect"]
	var cell := float(f["cell"])
	var img := Image.create(px.x, px.y, false, Image.FORMAT_RGB8)
	img.fill(Color.WHITE)
	var legend := PackedStringArray()
	var cell_rect := func(c: Vector2i) -> Rect2i:
		var a := Vector2(rect.position) + Vector2(c) * cell
		return Rect2i(Vector2i(a.round()), Vector2i((a + Vector2(cell, cell)).round() - a.round()))
	if not walls.is_empty():
		legend.append(LEGEND["wall"])
	for c: Variant in walls:
		img.fill_rect(cell_rect.call(c), Color.BLACK)
	var kinds := {}
	for feat in feats:
		var kind := str(feat["kind"])
		if not LEGEND.has(kind):
			continue
		if not kinds.has(kind):
			kinds[kind] = true
			legend.append(LEGEND[kind])
		for c: Vector2i in feat["cells"]:
			_draw_feature(img, kind, cell_rect.call(c))
	return {"image": img, "legend": legend}


static func _draw_feature(img: Image, kind: String, r: Rect2i) -> void:
	var s := float(r.size.x)
	var at := func(fx: float, fy: float) -> Vector2i: return r.position + Vector2i(roundi(s * fx), roundi(s * fy))
	var line := maxi(1, roundi(s / 14.0))
	match kind:
		"water", "pit":
			var step := maxf(3.0, s / 5.0)
			var k := -s
			while k < s:
				_line(img, r.position + Vector2i(roundi(k), r.size.y), r.position + Vector2i(roundi(k + s), 0), line, r)
				if kind == "pit":
					_line(img, r.position + Vector2i(roundi(k), 0), r.position + Vector2i(roundi(k + s), r.size.y), line, r)
				k += step
		"door":
			img.fill_rect(Rect2i(at.call(0.0, 0.4), Vector2i(r.size.x, maxi(2, roundi(s * 0.2)))), Color.BLACK)
		"pillar", "tree":
			_disc(img, r.get_center(), s * 0.32, Color.BLACK)
			if kind == "tree":
				_disc(img, r.get_center(), s * 0.32 - line * 2, Color.WHITE)
		"rubble":
			var speck := Vector2i(maxi(2, roundi(s / 9.0)), maxi(2, roundi(s / 9.0)))
			for pos: Vector2 in [Vector2(0.15, 0.2), Vector2(0.6, 0.1), Vector2(0.4, 0.45), Vector2(0.8, 0.5), Vector2(0.2, 0.7),
					Vector2(0.55, 0.8), Vector2(0.85, 0.85)]:
				img.fill_rect(Rect2i(at.call(pos.x, pos.y), speck).intersection(r), Color.BLACK)
		"stairs":
			for k in range(1, 5):
				img.fill_rect(Rect2i(at.call(0.0, k * 0.2), Vector2i(r.size.x, line)), Color.BLACK)
		"fire":
			var top := roundi(s * 0.25)
			var bottom := roundi(s * 0.75)
			for y in range(top, bottom):
				var half := roundi((y - top) * 0.6)
				img.fill_rect(Rect2i(r.position + Vector2i(roundi(s * 0.5) - half, y), Vector2i(half * 2 + 1, 1)), Color.BLACK)
		"furniture":
			var box := r.grow(-maxi(2, roundi(s / 8.0)))
			var right := box.position + Vector2i(box.size.x - line, 0)
			for edge: Rect2i in [Rect2i(box.position, Vector2i(box.size.x, line)),
					Rect2i(box.position + Vector2i(0, box.size.y - line), Vector2i(box.size.x, line)),
					Rect2i(box.position, Vector2i(line, box.size.y)), Rect2i(right, Vector2i(line, box.size.y))]:
				img.fill_rect(edge, Color.BLACK)
		"bridge":
			img.fill_rect(Rect2i(r.position, Vector2i(line, r.size.y)), Color.BLACK)
			img.fill_rect(Rect2i(r.position + Vector2i(r.size.x - line, 0), Vector2i(line, r.size.y)), Color.BLACK)
			for k in range(1, 4):
				img.fill_rect(Rect2i(at.call(0.0, k * 0.25), Vector2i(r.size.x, line)), Color.BLACK)


## A [param width] px line from [param a] to [param b], clipped to [param clip].
static func _line(img: Image, a: Vector2i, b: Vector2i, width: int, clip: Rect2i) -> void:
	var n := maxi(absi(b.x - a.x), absi(b.y - a.y))
	for i in n + 1:
		var p := Vector2(a).lerp(Vector2(b), float(i) / maxf(1.0, float(n)))
		var dot := Rect2i(Vector2i(p.round()), Vector2i(width, width)).intersection(clip)
		if dot.size.x > 0 and dot.size.y > 0:
			img.fill_rect(dot, Color.BLACK)


static func _disc(img: Image, center: Vector2i, radius: float, color: Color) -> void:
	var r := ceili(radius)
	for y in range(-r, r + 1):
		var half := floori(sqrt(maxf(0.0, radius * radius - y * y)))
		img.fill_rect(Rect2i(center.x - half, center.y + y, half * 2 + 1, 1), color)


## The prompt of a creature's round token: its name, its stat block's size and type, what the template's texts say of it
## (up to three sentences naming it; not as the owner of something, as in "the jaguar's head", nor inside the name of
## another creature of the encounter, as "axe beak" in "Tahra's axe beak").
static func token_prompt(enc: Dictionary, group: Dictionary, monster: Dictionary) -> String:
	var label := str(group.get("label", monster.get("name", "creature")))
	var what := "%s %s" % [str(monster.get("size", "")).to_lower(), str(monster.get("type", "")).to_lower()]
	var said := PackedStringArray()
	var names := [label.to_lower(), str(monster.get("name", "")).to_lower()]
	for n: Variant in group.get("names", PackedStringArray()):
		names.append(str(n).to_lower())
	var others := _other_names(enc, names)
	for text in CampaignTemplate.encounter_texts({}, enc):
		for sentence in sentences(text):
			var low := sentence.to_lower()
			for o: String in others:
				low = low.replace(o, " ")
			if said.size() < 3 and not said.has(sentence) and names.any(func(n: String) -> bool: return names_creature(low, n)):
				said.append(sentence)
	var lines := PackedStringArray([
		"Create %s." % TOKEN_STYLE,
		"Subject: %s, a %s (%s). One creature only, centred, filling the circle." % [label, what.strip_edges(), monster.get("name", label)],
	])
	if not said.is_empty():
		lines.append("From the adventure: %s" % " ".join(said))
	lines.append("Behind the creature only a simple, uncluttered ground in a few muted tones that set it off, so it reads clearly at a small size.")
	lines.append("The token is a circle touching the picture's edges, with a thin dark rim; outside the circle a plain flat white background.")
	lines.append("No text, letters, numbers, labels, signatures or watermarks.")
	return "\n".join(lines)


## Whether lower-case [param low] names [param name] other than as the owner of something ("the jaguar's head").
static func names_creature(low: String, name: String) -> bool:
	if name == "":
		return false
	var at := low.find(name)
	while at >= 0:
		var after := low.substr(at + name.length(), 2)
		if after != "'s" and after != "’s":
			return true
		at = low.find(name, at + 1)
	return false


## The names of the encounter's other creature groups ("name", "names") that none of [param own] contains.
static func _other_names(enc: Dictionary, own: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for g: Variant in (enc["monsters"] if typeof(enc.get("monsters")) == TYPE_ARRAY else []):
		if typeof(g) != TYPE_DICTIONARY:
			continue
		var list: Array = [Coerce.to_str((g as Dictionary).get("name"), "")]
		list.append_array((g as Dictionary)["names"] if typeof((g as Dictionary).get("names")) == TYPE_ARRAY else [])
		for n: Variant in list:
			var low := str(n).to_lower()
			if low != "" and not low in own and not out.has(low) and not own.any(func(o: String) -> bool: return o.contains(low)):
				out.append(low)
	return out


## The round token: the picture's centred square at TOKEN_PX, transparent outside the inscribed circle (its edge
## anti-aliased over one pixel).
static func round_token(img: Image, size: int = TOKEN_PX) -> Image:
	var src := img.duplicate() as Image
	if src.is_compressed():
		src.decompress()
	var side := mini(src.get_width(), src.get_height())
	src = src.get_region(Rect2i((src.get_width() - side) >> 1, (src.get_height() - side) >> 1, side, side))
	src.convert(Image.FORMAT_RGBA8)
	src.resize(size, size, Image.INTERPOLATE_LANCZOS)
	var c := (size - 1) * 0.5
	var radius := size * 0.5 - 1.0
	for y in size:
		for x in size:
			var d := Vector2(x - c, y - c).length()
			if d > radius - 1.0:
				var px := src.get_pixel(x, y)
				px.a *= clampf(radius - d, 0.0, 1.0)
				src.set_pixel(x, y, px)
	return src
