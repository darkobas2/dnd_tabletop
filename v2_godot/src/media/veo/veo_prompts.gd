class_name VeoPrompts
extends RefCounted
## Veo prompts for a battle map: a short automatic one from the analysis (the map itself is the first and last frame,
## so it only says what may move), and V1's classic template, byte for byte or condensed to fit the API's token limit.

const MAX_AUTO_TOKENS := 150
const MAX_AUTO_ELEMENTS := 3
## Coverage above which the auto prompt animates a layer; stricter than the living map's thresholds, so a few blue
## or green pixels do not make Veo animate the whole floor.
const PROMPT_WATER := 0.03
const PROMPT_FIRE := 0.003
const PROMPT_FOLIAGE := 0.08
const PROMPT_GLOW := 0.002
## Without a real fire source, fire-coloured areas are usually flowers, carpets or banners.
const FIRE_WITHOUT_SOURCE := 0.01

const AUTO_ELEMENTS := {
	"water": "gentle ripples and soft light caustics on the water",
	"fire": "flickering flames and glowing embers",
	"foliage": "leaves and grass swaying in a light breeze",
	"glow": "magic crystals and runes pulsing softly",
}
const AUTO_FALLBACK := "faint drifting dust and a very subtle light flicker"
const AUTO_OPEN := "Animate this top-down tabletop battle map as a subtle, seamless ambient loop. Keep the exact layout, framing, scale, colours and lighting of the input image; the camera stays locked straight down, with no pan, zoom, rotation, tilt or parallax. Only these move: "
const AUTO_CLOSE := ". Everything else stays perfectly still. No characters, creatures, text, icons, UI, grid lines or new objects appear. The last frame matches the first frame."

# V1's presets, verbatim.
const SCENE_PRESETS := {
	"Tavern interior": "a bustling fantasy tavern interior, long wooden tables, mugs and plates, a stone hearth on one side, wooden barrels stacked against a wall, a bar counter, rugs on a plank floor",
	"Dungeon corridor": "a stone dungeon corridor, weathered flagstones, mossy walls, iron sconces, scattered bones and rubble, a heavy wooden door, narrow side passages",
	"Forest clearing": "a wild forest clearing, mossy ground with patches of grass and wildflowers, fallen logs, a ring of ancient trees with twisting roots, dappled light reaching the floor",
	"Cave interior": "a damp cave interior, jagged rock walls, stalactites, scattered crystals catching faint light, small pools of dark water, sandy and rocky floor",
	"Swamp": "a murky swamp, twisted mangrove roots, mossy stumps, stagnant pools of green-tinged water, lily pads, a rotting wooden walkway",
	"Town square": "a stone-paved town square, market stalls with cloth awnings, a central fountain, cobblestones, wooden carts, half-timbered buildings around the edges",
	"Ship deck": "the wooden deck of a sailing ship, planks worn smooth, coiled ropes, barrels and crates, the base of a mast, a wheel, railings on the sides",
	"Throne room": "a grand stone throne room, a raised dais with an ornate stone throne, banners hanging from the walls, polished marble floor with inlay patterns, columns, braziers",
	"Ruined castle": "a crumbling castle courtyard, broken stone walls, toppled columns, weeds growing between flagstones, scattered debris, an old well, remnants of a fountain",
	"Wizard tower": "the circular interior of a wizard's tower, wooden floor with arcane inlays, bookshelves lining curved walls, alchemy table with bottles and scrolls, a writing desk, a celestial globe",
	"Snowy clearing": "a snow-covered forest clearing, fresh untrampled powder, frosted pine trees on the edges, a frozen stream cutting through, jagged dark rocks poking up through the snow",
	"Desert ruins": "ancient sandstone ruins in a desert, broken columns half-buried in sand, weathered carvings, fallen capstones, scattered sun-bleached bones, dunes encroaching",
	"Underground river": "an underground river cavern, dark water cutting through rock, narrow stone banks on either side, glowing mushrooms on the walls, mineral deposits, a small dock",
	"Goblin camp": "a crude goblin camp on a dirt floor, tattered tents made of hide and bone, a central campfire with a spit, scattered bones and crude weapons, wooden palisade fragments",
	"Cathedral interior": "the nave of a ruined cathedral, broken pews scattered on a tiled floor, fragments of stained glass, a stone altar, fallen rubble, columns reaching toward a broken ceiling",
}
const TIME_OF_DAY := {
	"Bright day": "bright midday lighting, soft top-down sunlight, warm tones, sharp gentle shadows",
	"Overcast day": "overcast diffuse daylight, soft flat shadows, cool grey tones",
	"Dusk": "dusk lighting, long warm orange-red highlights, deepening blue shadows, lanterns just starting to glow",
	"Night": "deep night lighting, cool blue ambient with localized warm lantern and torch pools, strong contrast between lit and shadowed areas",
	"Dawn": "dawn lighting, soft pink and golden highlights, long cool shadows, gentle mist near the ground",
	"Magical twilight": "magical twilight, purple and teal ambient gradient, glowing accents on key objects, no obvious sun direction",
}
const WEATHER := {
	"Clear": "",
	"Light rain": "light rain falling steadily, small puddles forming on flat surfaces with subtle ripples",
	"Heavy rain": "heavy rain pouring down, puddles with active ripples, wet glistening surfaces, faint drifting mist",
	"Light fog": "thin low-lying fog drifting slowly across the ground",
	"Heavy fog": "thick atmospheric fog rolling slowly across the scene, partially obscuring the edges",
	"Snowfall": "gentle snow drifting down steadily, fresh flakes accumulating on surfaces",
	"Blizzard": "heavy windblown snow streaking across the scene, drifts building against obstacles",
	"Ash fall": "fine grey ash drifting down slowly from above, settling on every surface",
}
const ANIMATED_ELEMENTS := [
	["Flickering torches", "torches and braziers flickering with warm orange flame, casting subtle dancing light onto nearby surfaces"],
	["Crackling fireplace", "a fireplace or hearth crackling with active flames, glowing embers underneath, faint heat shimmer rising"],
	["Rising smoke", "thin wisps of smoke rising slowly and curling away from fire sources"],
	["Floating embers", "tiny orange embers drifting upward and fading"],
	["Rippling water surface", "the surface of standing water rippling gently, light glints catching the motion"],
	["Flowing stream", "a stream of water flowing steadily in one direction, small eddies around rocks, foam streaks"],
	["Lapping waves", "gentle waves lapping against the edges, foam advancing and retreating"],
	["Waterfall", "a small waterfall pouring continuously down rock, white spray at the base, light mist drifting"],
	["Drifting fog", "low fog drifting slowly across the ground in soft tendrils"],
	["Falling leaves", "autumn leaves drifting down slowly and rotating as they fall, settling on surfaces"],
	["Swaying foliage", "leaves and small branches swaying gently as if from a soft breeze"],
	["Swaying grass", "tall grass blades swaying in slow waves"],
	["Fireflies", "soft glowing fireflies drifting in lazy paths through the air, blinking gently"],
	["Dust motes", "fine dust motes drifting slowly through shafts of light"],
	["Magical particles", "small glowing magical particles drifting upward and fading, faint sparkles catching the air"],
	["Glowing runes", "softly pulsing arcane runes carved into stone, brightness fading in and out gently"],
	["Pulsing crystals", "embedded crystals glowing with a slow steady pulse"],
	["Hanging banners", "cloth banners swaying gently as if from a faint draft"],
	["Steam vents", "small jets of steam rising intermittently from cracks or pipes"],
	["Drifting petals", "small flower petals drifting down through the air"],
	["Lightning flashes", "occasional distant lightning briefly illuminating the scene from above"],
	["Rain puddles rippling", "puddles on the ground rippling continuously from falling drops"],
]
const ART_STYLES := {
	"Painterly fantasy": "richly detailed painterly fantasy art style, hand-painted look reminiscent of high-end D&D campaign maps, brush-textured surfaces, warm saturated palette",
	"Storybook illustration": "soft storybook illustration style, gentle lines, slightly stylized shapes, warm inviting palette",
	"Dark gritty realism": "dark gritty semi-realistic style, muted desaturated palette, heavy shadows, weathered textures",
	"Watercolor": "loose watercolor style, soft washes of color, organic edges, paper-grain texture",
	"Photorealistic": "photorealistic rendering, accurate materials and lighting, fine surface detail",
	"Ink and color": "ink-line illustration with color washes, visible inked outlines on shapes, flat color fills with subtle gradients",
}
const ASPECT_RATIOS: Array[String] = ["16:9", "4:3", "1:1", "9:16"]
## Not in V1: Veo animates the uploaded map, so by default the prompt must not describe another scene, light or
## style (the compact prompt leaves the section out, the full V1 text refers to the input image).
const FROM_IMAGE := "As in the map image"
const FROM_IMAGE_TEXT := {"scene": "the scene shown in the input image",
	"time": "the lighting of the input image, unchanged", "style": "the art style of the input image, unchanged"}
## The V1 element the classic form pre-selects per detected layer.
const CLASSIC_FOR_LAYER := {
	"water": "Rippling water surface",
	"fire": "Flickering torches",
	"foliage": "Swaying foliage",
	"glow": "Pulsing crystals",
}


## Conservative: Gemini averages about 4 characters or 0.75 words per token.
static func estimate_tokens(text: String) -> int:
	var t := text.strip_edges()
	if t.is_empty():
		return 0
	return maxi(ceili(t.length() / 4.0), ceili(word_count(t) * 4.0 / 3.0))


## Like Python's str.split().
static func word_count(text: String) -> int:
	return text.replace("\n", " ").replace("\t", " ").replace("\r", " ").split(" ", false).size()


## Layers worth animating, strongest first; [param real_fire] from the hotspot analysis, null when unknown.
static func auto_layers(coverage: Dictionary, real_fire: Variant = null) -> Array[String]:
	var cand: Array = []
	var w := float(coverage.get("water", 0.0))
	var f := float(coverage.get("fire", 0.0))
	var l := float(coverage.get("foliage", 0.0))
	var g := float(coverage.get("glow", 0.0))
	if w >= PROMPT_WATER:
		cand.append(["water", w])
	var fire_ok := f >= PROMPT_FIRE
	if real_fire is bool:
		fire_ok = real_fire or f >= FIRE_WITHOUT_SOURCE
	if fire_ok:
		cand.append(["fire", maxf(f, PROMPT_FIRE) * 4.0])   # small but important: flames are the focus
	if l >= PROMPT_FOLIAGE:
		cand.append(["foliage", l])
	if g >= PROMPT_GLOW:
		cand.append(["glow", g * 4.0])
	cand.sort_custom(func(a: Array, b: Array) -> bool: return float(a[1]) > float(b[1]))
	var out: Array[String] = []
	for c in cand:
		if out.size() < MAX_AUTO_ELEMENTS:
			out.append(String(c[0]))
	return out


## <= MAX_AUTO_TOKENS.
static func build_auto_prompt(coverage: Dictionary, real_fire: Variant = null) -> String:
	var parts := PackedStringArray()
	for layer in auto_layers(coverage, real_fire):
		parts.append(AUTO_ELEMENTS[layer])
	if parts.is_empty():
		parts.append(AUTO_FALLBACK)
	return AUTO_OPEN + "; ".join(parts) + AUTO_CLOSE


## {scene, time, weather, style, elements (V1 labels, pre-selected from the analysis), aspect, grid_w, grid_h, extra}.
static func default_classic_options(coverage: Dictionary, real_fire: Variant, cols: int, rows: int, aspect: String) -> Dictionary:
	var elements: Array[String] = []
	for layer in auto_layers(coverage, real_fire):
		elements.append(String(CLASSIC_FOR_LAYER[layer]))
	if elements.is_empty():
		elements.append("Dust motes")
	return {"scene": FROM_IMAGE, "time": FROM_IMAGE, "weather": "Clear", "style": FROM_IMAGE, "elements": elements,
		"aspect": aspect if aspect in ASPECT_RATIOS else "16:9", "grid_w": cols, "grid_h": rows, "extra": ""}


## V1's build_prompt(), byte for byte; unknown preset labels are used as text.
static func build_classic_prompt(o: Dictionary) -> String:
	var scene_text := _preset_text(SCENE_PRESETS, o, "scene", true)
	var time_text := _preset_text(TIME_OF_DAY, o, "time", true)
	var weather_text := String(WEATHER.get(o.get("weather", ""), o.get("weather", "")))
	var style_text := _preset_text(ART_STYLES, o, "style", true)
	var aspect := String(o.get("aspect", "16:9"))
	var parts := PackedStringArray()
	parts.append("[FORMAT] Pure top-down orthographic battlemap for a tabletop role-playing game. This is a FLAT 2D map illustration, NOT a 3D scene with perspective. Render it the way a printed Dungeons & Dragons battlemap, a Roll20 map tile, a Dyson Logos dungeon map, or a video game minimap looks: perfectly flat, viewed from directly overhead.")
	parts.append("[PERSPECTIVE — STRICT] The camera angle is a 90-degree nadir shot — pointing straight down at the ground, perpendicular to the floor of the scene. There is ZERO tilt, ZERO oblique angle, ZERO perspective foreshortening, ZERO isometric projection. Vertical objects such as walls, columns, trees, and furniture are seen as their FOOTPRINTS — only their tops and bases are visible, with NO visible side walls, NO visible front faces, NO visible vertical surfaces extending toward or away from the viewer. The roof or top surface of every object faces the camera squarely. If you would normally see the side of an object from a high angle, you must NOT — only the top. Think of an architectural floor plan that has been beautifully painted: structures are represented purely by their plan view.")
	parts.append("[SCENE] " + scene_text + ". " + "Composition fills a %s frame. " % aspect
		+ "The image will later have a %d by %d square grid overlaid programmatically by the virtual tabletop software — " % [int(o.get("grid_w", 30)), int(o.get("grid_h", 20))]
		+ "DO NOT draw, paint, etch, scratch, or otherwise include any grid in the video itself. Keep important features inset from the very edges so the external grid overlay does not crop anything important.")
	parts.append("[LIGHTING] " + time_text + ". Lighting is flat, even, and consistent across the entire frame so every part of the map is clearly readable. Light sources do not move or change intensity over the duration of the clip. Shadows do not shift, rotate, or lengthen.")
	if weather_text != "":
		parts.append("[WEATHER] " + weather_text + ".")
	parts.append("[STYLE] " + style_text + ".")
	var elements_text := "; ".join(_element_texts(o.get("elements", [])))
	if elements_text == "":
		elements_text = "very subtle ambient environmental motion only (e.g. faint light flicker)"
	parts.append("[ANIMATION] The only motion in the entire clip is small, localized, ambient environmental motion: " + elements_text + ". Everything else in the frame is perfectly still. The map terrain, walls, floors, furniture, props, rocks, trees, and structures do not move, drift, deform, or change shape at any point. No object enters or leaves the frame.")
	parts.append("[CAMERA — CRITICAL] The camera is absolutely fixed and locked in a perfectly perpendicular top-down orthographic position for the entire clip. Camera pitch = -90 degrees (pointing straight down). Camera tilt = 0. Camera roll = 0. Camera yaw is irrelevant because the view is straight down. NO camera movement of any kind: no pan, no tilt, no roll, no yaw, no zoom-in, no zoom-out, no dolly, no truck, no crane, no orbit, no parallax, no handheld shake, no drift, no breathing, no rack focus, no depth-of-field change. The viewing angle stays exactly perpendicular to the ground (90 degrees nadir, straight down) from the first frame to the last frame. The framing, scale, position, and rotation of the map relative to the frame are pixel-identical in every frame. Treat the camera as if it were a fixed flatbed scanner pressed directly against the top of the scene. The map itself does not scroll, shift, slide, rotate, or reposition within the frame at any moment.")
	parts.append("[LOOP] The clip must loop seamlessly. The final frame must be visually identical to the first frame in every pixel of the static (non-animated) areas. Animated elements should be at the same phase of their cycle at the start and end so the video can be played on repeat with no visible cut, jump, fade, or reset.")
	parts.append("[EXCLUSIONS — STRICT] The clip must not contain any of the following under any circumstances: ANY tilted, oblique, isometric, axonometric, three-quarter, 3/4, high-angle, low-angle, or angled view — the camera is NEVER tilted off the strict vertical axis even by one degree, NO 3D perspective, NO vanishing points, NO foreshortening, NO depth cues from perspective, NO visible vertical walls or sides of objects, NO walls seen from the side, NO buildings shown with their facades, NO drone footage look, NO aerial cinematography look, NO Google Earth oblique view, people, humans, humanoids, characters, NPCs, player characters, adventurers, monsters, creatures, animals, insects, birds, fish moving through water, tokens, miniatures, figurines, dice, ANY visible grid, square grid, hex grid, hexagonal grid, grid lines, grid overlay, grid pattern, grid cells, checkerboard tiling, lattice, mesh, ruler markings, measurement overlays, scale bars, tick marks along edges, tile seams, repeating square or hex tile patterns visible across the floor, any text, letters, numbers, captions, subtitles, labels, place names, signage with readable text, any UI, HUD, watermarks, logos, brand marks, signatures, any camera movement or cinematic motion, any zoom, pan, tilt, dolly, push-in, pull-out, or close-up shot, any cut to a different shot or angle, any change in time of day, weather, or lighting mood mid-clip, any fade-in or fade-out at the start or end, any letterboxing, vignettes that change over time, or post-processing flicker.")
	parts.append("[REMINDER] This is a static, perfectly flat, top-down battlemap with only minor ambient animation, with NO grid drawn on it. Imagine a printed paper map lying flat on a table, photographed from directly above with a fixed camera at exactly 90 degrees, where only natural ambient details such as flames, water surfaces, or drifting fog gently animate while every other pixel stays absolutely still. The surface of the map is a clean illustrated environment — no square or hex grid is painted, drawn, etched, or overlaid on it; the grid will be added later by external software. If you can see the side of a wall, or a building's facade, or any vertical surface, the angle is WRONG. You should only see floors, roofs, ground, and the tops of objects. The camera does not move. The map does not move. The angle does not change. Only the listed ambient elements move.")
	var extra := String(o.get("extra", "")).strip_edges()
	if extra != "":
		parts.append("[EXTRA DIRECTION] " + extra)
	return "\n\n".join(parts)


## V1's sections and presets condensed to fit the prompt limit (about 150-300 tokens).
static func build_classic_compact(o: Dictionary) -> String:
	var parts := PackedStringArray()
	parts.append("[FORMAT] Flat top-down orthographic tabletop battlemap, seen straight down like a printed map.")
	var scene_text := _preset_text(SCENE_PRESETS, o, "scene", false)
	if scene_text != "":
		parts.append("[SCENE] " + scene_text + ".")
	var time_text := _preset_text(TIME_OF_DAY, o, "time", false)
	parts.append(("[LIGHTING] " + time_text + "; lighting and shadows stay constant.") if time_text != ""
		else "[LIGHTING] Keep the lighting of the input image; it stays constant.")
	var weather_text := String(WEATHER.get(o.get("weather", ""), o.get("weather", "")))
	if weather_text != "":
		parts.append("[WEATHER] " + weather_text + ".")
	var style_text := _preset_text(ART_STYLES, o, "style", false)
	if style_text != "":
		parts.append("[STYLE] " + style_text + ".")
	var elements_text := "; ".join(_element_texts(o.get("elements", [])))
	if elements_text == "":
		elements_text = "very subtle ambient motion only, such as a faint light flicker"
	parts.append("[ANIMATION] Only small ambient motion: " + elements_text + ". Everything else stays perfectly still.")
	parts.append("[CAMERA] Locked straight down: no pan, tilt, zoom, rotation or parallax.")
	parts.append("[LOOP] The last frame matches the first frame, so the clip loops seamlessly.")
	parts.append("[EXCLUSIONS] No people, creatures, animals, tokens, dice, grid lines, text, UI, watermarks, perspective views or cuts; a %d by %d grid is added later by software." % [int(o.get("grid_w", 30)), int(o.get("grid_h", 20))])
	var extra := String(o.get("extra", "")).strip_edges()
	if extra != "":
		parts.append("[EXTRA DIRECTION] " + extra)
	return "\n\n".join(parts)


## FROM_IMAGE -> "" (compact) or a reference to the input image (full text).
static func _preset_text(presets: Dictionary, o: Dictionary, key: String, full: bool) -> String:
	var label := String(o.get(key, FROM_IMAGE))
	if label == FROM_IMAGE:
		return String(FROM_IMAGE_TEXT[key]) if full else ""
	return String(presets.get(label, label))


static func _element_texts(labels: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	if not labels is Array:
		return out
	for pair in ANIMATED_ELEMENTS:   # V1 order, whatever order the labels were ticked in
		if pair[0] in labels:
			out.append(pair[1])
	return out
