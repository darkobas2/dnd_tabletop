class_name VeoCatalog
extends RefCounted
## The Veo models the app can price (Gemini API list prices, Sep 2026) and the options each accepts; a model is offered
## only when it is both priced here and in the free model list for the DM's key. No 4k: every clip ends up at most
## 1920x1080 anyway.

const DEFAULT_MODEL := "veo-3.1-lite-generate-preview"
const DEFAULT_RESOLUTION := "720p"
const DEFAULT_DURATION := 8
## When the model list does not report inputTokenLimit (the live list says 480 for all Veo 3.1 models).
const FALLBACK_TOKEN_LIMIT := 480

## id -> {label, price: {resolution: USD per second}}; audio is generated and billed but stripped afterwards.
const MODELS := {
	"veo-3.1-lite-generate-preview": {"label": "Veo 3.1 Lite", "price": {"720p": 0.05, "1080p": 0.08}},
	"veo-3.1-fast-generate-preview": {"label": "Veo 3.1 Fast", "price": {"720p": 0.10, "1080p": 0.12}},
	"veo-3.1-generate-preview": {"label": "Veo 3.1", "price": {"720p": 0.40, "1080p": 0.40}},
}
const MODEL_ORDER: Array[String] = ["veo-3.1-lite-generate-preview", "veo-3.1-fast-generate-preview",
	"veo-3.1-generate-preview"]
const RESOLUTIONS: Array[String] = ["720p", "1080p"]
const DURATIONS: Array[int] = [4, 6, 8]
## 16:9; portrait maps use the transposed 9:16 frame.
const FRAME_SIZES := {"720p": Vector2i(1280, 720), "1080p": Vector2i(1920, 1080)}


static func is_known(model: String) -> bool:
	return MODELS.has(model)


static func label(model: String) -> String:
	return String(MODELS[model].label) if MODELS.has(model) else model


static func resolutions_for(model: String) -> Array[String]:
	var out: Array[String] = []
	if not MODELS.has(model):
		return out
	for r in RESOLUTIONS:
		if MODELS[model].price.has(r):
			out.append(r)
	return out


## The API requires 8 s at 1080p.
static func durations_for(resolution: String) -> Array[int]:
	if resolution == "720p":
		return DURATIONS.duplicate()
	var eight: Array[int] = [8]
	return eight


## -1.0 when not priced.
static func price_per_second(model: String, resolution: String) -> float:
	if not MODELS.has(model):
		return -1.0
	return float(MODELS[model].price.get(resolution, -1.0))


## -1.0 when unknown. Safety-filtered generations are not billed.
static func estimate_cost_usd(model: String, resolution: String, seconds: int) -> float:
	var p := price_per_second(model, resolution)
	return p * seconds if p >= 0.0 and seconds > 0 else -1.0


static func format_usd(v: float) -> String:
	return "$%.2f" % v if v >= 0.0 else "an unknown amount"


## "" when valid, else why not.
static func validate_request(model: String, resolution: String, seconds: int) -> String:
	if not MODELS.has(model):
		return "'%s' is not a Veo model this app can price." % model
	if price_per_second(model, resolution) < 0.0:
		return "%s does not offer %s." % [label(model), resolution]
	var allowed := durations_for(resolution)
	if not seconds in allowed:
		var names := PackedStringArray()
		for d in allowed:
			names.append(str(d))
		return "%s clips can only be %s seconds long." % [resolution, " or ".join(names)]
	return ""


static func frame_size(resolution: String, portrait: bool) -> Vector2i:
	var s: Vector2i = FRAME_SIZES.get(resolution, FRAME_SIZES["720p"])
	return Vector2i(s.y, s.x) if portrait else s
