class_name LivingMapSettings
extends RefCounted
## The per-map living-map settings block (persisted as maps[<file>].living): schema, validation, auto defaults.

const WEATHER_TYPES: Array[String] = ["none", "rain", "snow", "ash", "embers", "fireflies"]

## key -> [type, default, min, max, label, help]; strengths multiply the tuned look (1.0 = as designed).
const SCHEMA := {
	"enabled": [TYPE_BOOL, false, 0, 0, "Living map", "Master switch (hotkey L)."],
	"intensity": [TYPE_FLOAT, 1.0, 0.0, 1.0, "Intensity", "Scales every shader effect at once."],
	"water": [TYPE_FLOAT, 1.0, 0.0, 2.0, "Water", "Ripples and caustics on detected water."],
	"fire": [TYPE_FLOAT, 1.0, 0.0, 2.0, "Fire / lava", "Flicker and heat haze on detected fire, lava and torches."],
	"foliage": [TYPE_FLOAT, 1.0, 0.0, 2.0, "Foliage", "Wind sway and rustle of detected foliage."],
	"glow": [TYPE_FLOAT, 1.0, 0.0, 2.0, "Arcane glow", "Slow pulse of bright, saturated crystals and runes."],
	"clouds": [TYPE_FLOAT, 0.0, 0.0, 0.6, "Cloud shadows", "Darkness of drifting cloud shadows (0 = off)."],
	"fog": [TYPE_FLOAT, 0.0, 0.0, 1.0, "Fog", "Drifting mist over the whole map (0 = off)."],
	"wind": [TYPE_FLOAT, 1.0, 0.0, 3.0, "Wind", "Speed of clouds, fog, foliage gusts and weather drift."],
	"wind_dir": [TYPE_FLOAT, 20.0, 0.0, 360.0, "Wind direction", "Degrees: 0 = towards the right, 90 = down."],
	"weather": [TYPE_STRING, "none", 0, 0, "Weather", "Map-wide particles: none, rain, snow, ash, embers, fireflies."],
	"weather_density": [TYPE_FLOAT, 1.0, 0.1, 3.0, "Weather density", "Multiplier for the number of weather particles."],
	"embers": [TYPE_BOOL, true, 0, 0, "Embers", "Sparks rising from detected fire and lava."],
	"fireflies": [TYPE_BOOL, false, 0, 0, "Fireflies", "Fireflies drifting over detected foliage."],
	"lights": [TYPE_BOOL, true, 0, 0, "Fire lights", "Flickering light around the strongest fire hotspots."],
	"max_lights": [TYPE_INT, 8, 0, 32, "Max fire lights", "Cap on fire lights; each 2D light costs GPU time."],
	"light_energy": [TYPE_FLOAT, 1.0, 0.0, 4.0, "Light strength", "Multiplier for the fire lights."],
}

## Coverage fractions above which a layer is on by default.
const MIN_WATER := 0.004
const MIN_FIRE := 0.003
const MIN_FOLIAGE := 0.01
const MIN_GLOW := 0.0005
const OUTDOOR_COVERAGE := 0.12   ## water + foliage above this = outdoor map = soft cloud shadows
const OUTDOOR_CLOUDS := 0.2
## Hotspot weight of a real fire source, calibrated on the map library: torches/braziers/lava >= ~15, orange flowers <= ~7.
const STRONG_FIRE_WEIGHT := 10.0


static func defaults() -> Dictionary:
	var d := {}
	for k in SCHEMA:
		d[k] = SCHEMA[k][1]
	return d


## Coerces known keys to their type and range (JSON floats, strings like "true"); invalid values are dropped.
static func sanitize(d: Dictionary, keep_unknown: bool = true) -> Dictionary:
	var out := {}
	for k in d:
		var key := String(k)
		var v: Variant = d[k]
		if not SCHEMA.has(key):
			if keep_unknown:
				out[key] = v
			continue
		var spec: Array = SCHEMA[key]
		match int(spec[0]):
			TYPE_BOOL:
				if v is bool:
					out[key] = v
				elif v is int or v is float:
					out[key] = v != 0
				elif v is String and v.to_lower() in ["true", "false", "1", "0", "on", "off", "yes", "no"]:
					out[key] = v.to_lower() in ["true", "1", "on", "yes"]
			TYPE_FLOAT:
				if v is int or v is float or (v is String and v.is_valid_float()):
					out[key] = clampf(float(v), float(spec[2]), float(spec[3]))
			TYPE_INT:
				if v is int or v is float or (v is String and v.is_valid_float()):
					out[key] = clampi(roundi(float(v)), int(spec[2]), int(spec[3]))
			TYPE_STRING:
				if v is String or v is StringName:
					var sv := String(v).strip_edges().to_lower()
					if sv in WEATHER_TYPES:
						out[key] = sv
	return out


## Per-map defaults from the analysis: layers without coverage off, outdoor maps get soft clouds, a real fire source
## gets embers and lights; video maps already move, so their shader layers stay off. "enabled" only says whether
## anything animatable was found.
static func auto_from_analysis(coverage: Dictionary, hotspots: Array, is_video: bool) -> Dictionary:
	var w := float(coverage.get("water", 0.0))
	var f := float(coverage.get("fire", 0.0))
	var l := float(coverage.get("foliage", 0.0))
	var g := float(coverage.get("glow", 0.0))
	var strongest := float(hotspots[0].get("weight", 0.0)) if not hotspots.is_empty() and hotspots[0] is Dictionary else 0.0
	var real_fire := strongest >= STRONG_FIRE_WEIGHT
	var a := {
		"water": 1.0 if w >= MIN_WATER else 0.0,
		"fire": 1.0 if f >= MIN_FIRE or real_fire else 0.0,
		"foliage": 1.0 if l >= MIN_FOLIAGE else 0.0,
		"glow": 1.0 if g >= MIN_GLOW else 0.0,
		"clouds": OUTDOOR_CLOUDS if w + l >= OUTDOOR_COVERAGE else 0.0,
		"embers": real_fire,
		"lights": real_fire,
	}
	if is_video:
		for k in ["water", "fire", "foliage", "glow", "clouds"]:
			a[k] = 0.0
		a["embers"] = false
	a["enabled"] = a.water > 0.0 or a.fire > 0.0 or a.foliage > 0.0 or a.glow > 0.0
	return a


## Rows for a settings UI: [{key, type, default, min, max, label, help, options}].
static func describe() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for k in SCHEMA:
		var s: Array = SCHEMA[k]
		rows.append({"key": k, "type": s[0], "default": s[1], "min": s[2], "max": s[3], "label": s[4], "help": s[5],
			"options": WEATHER_TYPES.duplicate() if k == "weather" else []})
	return rows
