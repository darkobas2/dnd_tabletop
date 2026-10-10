class_name PortraitCatalog
extends RefCounted
## The image models the app can price (Gemini API list prices, October 2026, per 1M tokens) and the sizes each accepts;
## a model is offered only when it is priced here and in the free model list for the DM's key. The API does not check
## imageSize itself, so every request is validated here.

## The cheaper model (decision D8); Pro is selectable.
const DEFAULT_MODEL := "gemini-3.1-flash-image"
const DEFAULT_SIZE := "1K"
const SIZES: Array[String] = ["1K", "2K"]
## Tokens of the text prompt and of one input photo, for the estimate.
const PROMPT_TOKENS := 450
const PHOTO_TOKENS := 560

## id -> {label, note, input (USD per 1M tokens), text_out (text and thinking), image_out, image_tokens {size: tokens},
## thinking (tokens expected)}.
const MODELS := {
	"gemini-3.1-flash-image": {"label": "Nano Banana 2", "note": "good likeness, half the price of Pro",
		"input": 0.50, "text_out": 3.0, "image_out": 60.0, "image_tokens": {"1K": 1120, "2K": 1680}, "thinking": 1000},
	"gemini-3-pro-image": {"label": "Nano Banana Pro", "note": "best likeness and style",
		"input": 2.0, "text_out": 12.0, "image_out": 120.0, "image_tokens": {"1K": 1120, "2K": 1120}, "thinking": 1300},
	"gemini-3.1-flash-lite-image": {"label": "Nano Banana 2 Lite", "note": "budget: weaker likeness",
		"input": 0.25, "text_out": 1.5, "image_out": 30.0, "image_tokens": {"1K": 1120}, "thinking": 0},
}
const MODEL_ORDER: Array[String] = ["gemini-3.1-flash-image", "gemini-3-pro-image", "gemini-3.1-flash-lite-image"]


static func is_known(model: String) -> bool:
	return MODELS.has(model)


static func label(model: String) -> String:
	return String(MODELS[model].label) if MODELS.has(model) else model


static func sizes_for(model: String) -> Array[String]:
	var out: Array[String] = []
	if MODELS.has(model):
		for s in SIZES:
			if (MODELS[model].image_tokens as Dictionary).has(s):
				out.append(s)
	return out


## The usual cost of one image in USD (prompt, photo, expected thinking and the image), rounded to cents; -1.0 when
## the model or size is not priced.
static func estimate_cost_usd(model: String, size: String) -> float:
	if not MODELS.has(model) or not (MODELS[model].image_tokens as Dictionary).has(size):
		return -1.0
	var m: Dictionary = MODELS[model]
	var usd := (PROMPT_TOKENS + PHOTO_TOKENS) * float(m.input) + int(m.thinking) * float(m.text_out) \
		+ int(m.image_tokens[size]) * float(m.image_out)
	return snappedf(usd / 1e6, 0.01)


## The cost of an answer from its usageMetadata; -1.0 when the model is not priced or no usage came back.
static func actual_cost_usd(model: String, usage: Dictionary) -> float:
	if not MODELS.has(model) or usage.is_empty():
		return -1.0
	var m: Dictionary = MODELS[model]
	var prompt_tokens := int(usage.get("promptTokenCount", 0))
	var thoughts := int(usage.get("thoughtsTokenCount", 0))
	var candidates := int(usage.get("candidatesTokenCount", 0))
	var image_tokens := candidates
	var text_tokens := 0
	var details: Variant = usage.get("candidatesTokensDetails")
	if details is Array and not (details as Array).is_empty():
		image_tokens = 0
		for d: Variant in details:
			if d is Dictionary:
				if String(d.get("modality", "")) == "IMAGE":
					image_tokens += int(d.get("tokenCount", 0))
				else:
					text_tokens += int(d.get("tokenCount", 0))
	var usd := prompt_tokens * float(m.input) + (thoughts + text_tokens) * float(m.text_out) + image_tokens * float(m.image_out)
	return usd / 1e6


static func format_usd(v: float) -> String:
	return "$%.2f" % v if v >= 0.0 else "an unknown amount"


## "" when [param model] at [param size] can be requested, else why not.
static func validate_request(model: String, size: String) -> String:
	if not MODELS.has(model):
		return "'%s' is not an image model this app can price." % model
	if not size in sizes_for(model):
		return "%s does not offer %s images here (%s)." % [label(model), size, ", ".join(sizes_for(model))]
	return ""


## The priced models the key may use (in MODEL_ORDER): ids that list_models() returned with generateContent.
static func available(models: Array) -> Array[String]:
	var out: Array[String] = []
	for id in MODEL_ORDER:
		if GeminiImageClient.validate_model(id, models).ok:
			out.append(id)
	return out
