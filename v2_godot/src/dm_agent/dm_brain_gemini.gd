class_name DmBrainGemini
extends GeminiHttp

## The AI DM's brain on Gemini (generateContent with function calling) on the DM's own key. The model's content is
## kept as sent back (thought signatures included), as Gemini wants it in the next request.

const ENV_BASE_URL := "GEMINI_BASE_URL"
const DEFAULT_MODEL := "gemini-flash-latest"
const TIMEOUT_S := 90.0

var model := DEFAULT_MODEL


func _init() -> void:
	base_url = base_url_from_env(ENV_BASE_URL)


static func available() -> String:
	return "" if has_api_key() else "The AI DM needs your own Gemini API key (🔑 API key in the launcher)."


## [param contents]: Gemini contents (role user / model with parts). {ok, error, content (the model's, to keep in the
## history), text, calls [{name, args}]}
func chat(system: String, contents: Array, tools: Array) -> Dictionary:
	var key := _key()
	if key == "":
		return {"ok": false, "error": available()}
	if not _valid_model_id(model):
		return {"ok": false, "error": "Not a model name: %s" % model}
	var body := {"systemInstruction": {"parts": [{"text": system}]}, "contents": contents,
		"generationConfig": {"temperature": 0.8}}
	if not tools.is_empty():
		body["tools"] = [{"functionDeclarations": tools}]
	var r := await _json_call(_endpoint() + "/models/%s:generateContent" % model, key, HTTPClient.METHOD_POST,
		JSON.stringify(body), TIMEOUT_S, _serial)
	if not r["ok"]:
		return {"ok": false, "error": str(r["error"])}
	return parse(r["data"])


static func parse(data: Dictionary) -> Dictionary:
	var cands: Array = data.get("candidates", []) if data.get("candidates") is Array else []
	if cands.is_empty() or not cands[0] is Dictionary:
		var why := str((data.get("promptFeedback", {}) as Dictionary).get("blockReason", "")) if data.get("promptFeedback") is Dictionary else ""
		return {"ok": false, "error": "Gemini gave no answer%s." % (" (blocked: %s)" % why if why != "" else "")}
	var content: Dictionary = cands[0].get("content", {}) if cands[0].get("content") is Dictionary else {}
	var texts := PackedStringArray()
	var calls := []
	var parts: Array = content.get("parts", []) if content.get("parts") is Array else []
	for p: Variant in parts:
		if not p is Dictionary or Coerce.to_bool(p.get("thought"), false):
			continue
		if p.has("text"):
			texts.append(str(p["text"]))
		if p.get("functionCall") is Dictionary:
			var fc: Dictionary = p["functionCall"]
			var call := {"name": str(fc.get("name", "")), "args": fc.get("args", {}) if fc.get("args") is Dictionary else {}}
			if str(fc.get("id", "")) != "":
				call["id"] = str(fc["id"])
			calls.append(call)
	if parts.is_empty():
		return {"ok": false, "error": "Gemini stopped without an answer (%s)." % cands[0].get("finishReason", "?")}
	content["role"] = "model"
	return {"ok": true, "error": "", "content": content, "text": "".join(texts).strip_edges(), "calls": calls}
