class_name GeminiImageClient
extends GeminiHttp
## Gemini image generation (generateContent, always "store": false): a prompt plus input images -> one image. Never
## retries: a refusal arrives as HTTP 200 and may be billed, so only the DM's click starts another call. Without an own
## key a signed-in SiteAccount's calls go through the site, on the DM's key and within the user's daily limit.

const ENV_BASE_URL := "GEMINI_BASE_URL"
const METHOD := "generateContent"
## finishReason -> what the DM reads when no image came back.
const FINISH_TEXT := {
	"IMAGE_SAFETY": "Google's safety filter blocked the image",
	"IMAGE_PROHIBITED_CONTENT": "Google refused the image as prohibited content",
	"IMAGE_RECITATION": "Google refused the image because it was too close to existing material",
	"IMAGE_OTHER": "Google stopped the image for an unspecified reason",
	"NO_IMAGE": "The model returned no image",
	"SAFETY": "Google's safety filter blocked the request",
	"PROHIBITED_CONTENT": "Google refused the request as prohibited content",
	"RECITATION": "Google refused the request because it was too close to existing material",
	"BLOCKLIST": "Google refused the request (a blocked term)",
	"SPII": "Google refused the request (sensitive personal information)",
	"MAX_TOKENS": "The model ran out of output tokens before drawing the image",
	"OTHER": "Google stopped for an unspecified reason",
}

var generate_timeout_s := 180.0
## False for prompts that may go without an input image (stand-in maps); a token needs its photo.
var images_required := true


func _init() -> void:
	base_url = base_url_from_env(ENV_BASE_URL)


static func via_site() -> bool:
	return not has_api_key() and SiteAccount.signed_in()


func _key() -> String:
	return SiteAccount.token() if via_site() else api_key()


func _endpoint() -> String:
	return SiteAccount.gemini_base() if via_site() else base_url


func _auth_header(key: String) -> String:
	return "Authorization: Bearer " + key if via_site() else super(key)


## Against a list_models() result: {ok, error, input_token_limit}.
static func validate_model(model_id: String, models: Array) -> Dictionary:
	return model_supports(model_id, models, METHOD, "generate images")


## The request body; [param images]: [{mime: "image/jpeg" | "image/png", data: PackedByteArray}].
static func request_body(prompt: String, images: Array, image_size: String, aspect_ratio: String = "1:1") -> Dictionary:
	var parts: Array = [{"text": prompt}]
	for im: Dictionary in images:
		parts.append({"inlineData": {"mimeType": String(im.get("mime", "image/jpeg")),
			"data": Marshalls.raw_to_base64(im.get("data", PackedByteArray()))}})
	return {"store": false, "contents": [{"role": "user", "parts": parts}],
		"generationConfig": {"responseModalities": ["IMAGE"], "imageConfig": {"aspectRatio": aspect_ratio, "imageSize": image_size}}}


## Billed. {ok, error, image: PackedByteArray, mime, text, finish_reason, block_reason, usage, code, billed: "no" | "maybe"
## | "yes"}. Callers must have shown and confirmed the cost.
func generate(model: String, prompt: String, images: Array, image_size: String, aspect_ratio: String = "1:1") -> Dictionary:
	var key := _key()
	if key == "":
		return {"ok": false, "error": NO_KEY_MESSAGE, "no_key": true, "billed": "no"}
	if not _valid_model_id(model):
		return {"ok": false, "error": "'%s' is not a valid model id." % model, "billed": "no"}
	if prompt.strip_edges() == "":
		return {"ok": false, "error": "The prompt is empty.", "billed": "no"}
	if images.is_empty() and images_required:
		return {"ok": false, "error": "No photo to send.", "billed": "no"}
	for im: Variant in images:
		if not im is Dictionary or (im.get("data", PackedByteArray()) as PackedByteArray).is_empty() \
				or not String(im.get("mime", "")) in ["image/jpeg", "image/png"]:
			return {"ok": false, "error": "An input image is missing or not a JPEG/PNG image.", "billed": "no"}
	var body := JSON.stringify(request_body(prompt, images, image_size, aspect_ratio))
	var r := await _json_call(_endpoint() + "/models/%s:%s" % [model, METHOD], key, HTTPClient.METHOD_POST, body,
		generate_timeout_s, _serial)
	if not r.ok:
		if r.get("cancelled", false):
			r["billed"] = "maybe"
			r.error = "Cancelled. Google may still make (and bill) the image."
			return r
		var res: int = int(r.get("result", HTTPRequest.RESULT_SUCCESS))
		var unknown := res in [HTTPRequest.RESULT_TIMEOUT, HTTPRequest.RESULT_NO_RESPONSE, HTTPRequest.RESULT_CONNECTION_ERROR,
			HTTPRequest.RESULT_BODY_DECOMPRESS_FAILED]
		r["billed"] = "maybe" if unknown else "no"
		r.error += " It is unknown whether Google made (and billed) the image." if unknown else " Nothing was generated, so nothing is billed."
		return r
	var out := parse_response(r.data)
	out["code"] = int(r.code)
	out["error"] = _scrub(String(out.get("error", "")), key)
	return out


## A generateContent response: the last image part not marked as a thought (PNG or JPEG by its bytes), else why not.
static func parse_response(data: Dictionary) -> Dictionary:
	var usage: Dictionary = data.get("usageMetadata", {}) if data.get("usageMetadata") is Dictionary else {}
	var out := {"ok": false, "error": "", "image": PackedByteArray(), "mime": "", "text": "", "finish_reason": "",
		"block_reason": "", "usage": usage, "billed": "yes" if not usage.is_empty() else "maybe"}
	var feedback: Dictionary = data.get("promptFeedback", {}) if data.get("promptFeedback") is Dictionary else {}
	var block := String(feedback.get("blockReason", ""))
	if block != "":
		out["block_reason"] = block
		var msg := String(feedback.get("blockReasonMessage", ""))
		out["error"] = "Google blocked the request (%s)%s" % [block, (": " + msg.left(300)) if msg != "" else "."]
		return out
	var candidates: Array = data.get("candidates", []) if data.get("candidates") is Array else []
	if candidates.is_empty() or not candidates[0] is Dictionary:
		out["error"] = "Google returned no image (an empty answer)."
		return out
	var cand: Dictionary = candidates[0]
	var finish := String(cand.get("finishReason", ""))
	out["finish_reason"] = finish
	var content: Dictionary = cand.get("content", {}) if cand.get("content") is Dictionary else {}
	var parts: Array = content.get("parts", []) if content.get("parts") is Array else []
	var image_part := {}
	var texts := PackedStringArray()
	for p: Variant in parts:
		if not p is Dictionary or bool((p as Dictionary).get("thought", false)):
			continue
		var inline: Variant = p.get("inlineData", p.get("inline_data"))
		if inline is Dictionary and String((inline as Dictionary).get("data", "")) != "":
			image_part = inline
		elif p.get("text") is String and String(p.text).strip_edges() != "":
			texts.append(String(p.text).strip_edges())
	out["text"] = "\n".join(texts).left(600)
	if image_part.is_empty():
		var why := String(FINISH_TEXT.get(finish, ""))
		if why == "" and texts.size() > 0:
			out["error"] = "The model answered with text instead of an image: \"%s\"" % String(out["text"]).left(300)
		elif why == "":
			out["error"] = "Google returned no image%s." % (" (%s)" % finish if finish != "" else "")
		else:
			out["error"] = "%s (%s)%s" % [why, finish, (": \"%s\"" % String(out["text"]).left(300)) if texts.size() > 0 else "."]
		return out
	var bytes := Marshalls.base64_to_raw(String(image_part.get("data", "")))
	var head := bytes.slice(0, 64)
	var sniffed := MediaFiles.sniff_bytes(head)
	if sniffed.kind != MediaFiles.KIND_IMAGE or not String(sniffed.format) in ["png", "jpeg"]:
		out["error"] = "Google's answer holds no PNG or JPEG image (%d bytes)." % bytes.size()
		return out
	out["ok"] = true
	out["image"] = bytes
	out["mime"] = "image/png" if sniffed.format == "png" else "image/jpeg"
	return out
