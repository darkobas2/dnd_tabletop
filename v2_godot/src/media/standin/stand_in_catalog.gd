class_name StandInCatalog
extends RefCounted
## The pictures an AI stand-in map can be made as (model and size) with their prices: PortraitCatalog's per-token list
## prices (October 2026) and the image tokens of each size from Google's resolution table. Offered only when the model is
## in the free model list for the DM's key.

## The map prompt with the description, in tokens, for the estimate.
const PROMPT_TOKENS := 700
## One input image (the layout sketch or a draft) at Gemini 3's default image resolution.
const REFERENCE_TOKENS := 1120
## Output image tokens per size (Lite makes 1K only; Pro bills 1K and 2K alike).
const IMAGE_TOKENS := {
	"gemini-3.1-flash-lite-image": {"1K": 1120},
	"gemini-3.1-flash-image": {"1K": 1120, "2K": 1680, "4K": 2520},
	"gemini-3-pro-image": {"1K": 1120, "2K": 1120, "4K": 2000},
}
## The choices in the order offered: 1K pictures are drafts (a quick look at the layout), 2K and 4K finals.
const CHOICES: Array[Dictionary] = [
	{"model": "gemini-3.1-flash-lite-image", "size": "1K"},
	{"model": "gemini-3.1-flash-image", "size": "1K"},
	{"model": "gemini-3.1-flash-image", "size": "2K"},
	{"model": "gemini-3.1-flash-image", "size": "4K"},
	{"model": "gemini-3-pro-image", "size": "2K"},
	{"model": "gemini-3-pro-image", "size": "4K"},
]
const DEFAULT_DRAFT := 0
const DEFAULT_FINAL := 2


static func is_draft(size: String) -> bool:
	return size == "1K"


## "" when [param model] at [param size] can be requested, else why not.
static func validate(model: String, size: String) -> String:
	if not IMAGE_TOKENS.has(model) or not PortraitCatalog.MODELS.has(model):
		return "'%s' is not an image model this app can price." % model
	if not (IMAGE_TOKENS[model] as Dictionary).has(size):
		return "%s does not make %s pictures (%s)." % [PortraitCatalog.label(model), size,
			", ".join(PackedStringArray((IMAGE_TOKENS[model] as Dictionary).keys()))]
	return ""


## The usual cost in USD (the prompt, [param references] input images, expected thinking and the picture), rounded to
## cents; -1.0 when not priced.
static func estimate_cost_usd(model: String, size: String, references: int = 0) -> float:
	if validate(model, size) != "":
		return -1.0
	var m: Dictionary = PortraitCatalog.MODELS[model]
	var usd := (PROMPT_TOKENS + maxi(0, references) * REFERENCE_TOKENS) * float(m.input) \
		+ int(m.thinking) * float(m.text_out) + int(IMAGE_TOKENS[model][size]) * float(m.image_out)
	return snappedf(usd / 1e6, 0.01)


## The cost of an answer from its usageMetadata (-1.0 when unknown).
static func actual_cost_usd(model: String, usage: Dictionary) -> float:
	return PortraitCatalog.actual_cost_usd(model, usage)


## The choices whose model the key may use (list_models() ids with generateContent), in CHOICES order.
static func available(models: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in CHOICES:
		if GeminiImageClient.validate_model(String(c.model), models).ok:
			out.append(c)
	return out


## "Draft · Nano Banana 2 Lite · 1K — about $0.03".
static func label(model: String, size: String, references: int = 0) -> String:
	return "%s · %s · %s — about %s" % ["Draft" if is_draft(size) else "Final", PortraitCatalog.label(model), size,
		PortraitCatalog.format_usd(estimate_cost_usd(model, size, references))]
