class_name DmVoice
extends GeminiHttp

## Speech for the AI DM on the DM's Gemini key: transcribe() writes down what the table said (a WAV clip), speak() turns
## a narration line into speech (a text-to-speech model, picked from the model list unless [member tts_model] is set).

const ENV_BASE_URL := "GEMINI_BASE_URL"
const TIMEOUT_S := 60.0
const DEFAULT_VOICE := "Charon"
const NOTHING := "(nothing)"
## The quietest recording worth sending (a peak of about 1 %): below it the microphone heard nothing.
const MIN_PEAK := 300

var model := DmBrainGemini.DEFAULT_MODEL
var tts_model := ""
var voice := DEFAULT_VOICE


func _init() -> void:
	base_url = base_url_from_env(ENV_BASE_URL)


## {ok, error, text}
func transcribe(wav: PackedByteArray, language: String) -> Dictionary:
	var key := _key()
	if key == "":
		return {"ok": false, "error": DmBrainGemini.available()}
	var body := transcribe_body(wav, language)
	var r := await _json_call(_endpoint() + "/models/%s:generateContent" % model, key, HTTPClient.METHOD_POST,
		JSON.stringify(body), TIMEOUT_S, _serial)
	if not r["ok"]:
		return {"ok": false, "error": str(r["error"])}
	var p := DmBrainGemini.parse(r["data"])
	var text := str(p.get("text", "")).strip_edges()
	return {"ok": p["ok"], "error": str(p.get("error", "")), "text": "" if text.to_lower().trim_suffix(".") == NOTHING else text}


static func transcribe_body(wav: PackedByteArray, language: String) -> Dictionary:
	var lang: String = DmPrompt.LANGUAGES.get(language, language)
	return {"contents": [{"role": "user", "parts": [
		{"text": "Write down exactly what is said in this recording from a tabletop game (the DM and the players, "
			+ "mostly in %s). Only the words, no comments. Never guess: if there is no clear speech, answer exactly %s" % [lang, NOTHING]},
		{"inlineData": {"mimeType": "audio/wav", "data": Marshalls.raw_to_base64(wav)}}]}],
		"generationConfig": {"temperature": 0.0}}


## {ok, error, pcm (16-bit mono), rate}
func speak(text: String) -> Dictionary:
	var key := _key()
	if key == "":
		return {"ok": false, "error": DmBrainGemini.available()}
	if tts_model == "":
		var found := await find_tts_model()
		if found == "":
			return {"ok": false, "error": "No text-to-speech model is available for this key."}
		tts_model = found
	var r := await _json_call(_endpoint() + "/models/%s:generateContent" % tts_model, key, HTTPClient.METHOD_POST,
		JSON.stringify(speak_body(text, voice)), TIMEOUT_S, _serial)
	if not r["ok"]:
		return {"ok": false, "error": str(r["error"])}
	return parse_audio(r["data"])


## The newest-looking model whose id has "tts" and that can generateContent; "" when none.
func find_tts_model() -> String:
	var r := await list_models()
	if not r["ok"]:
		return ""
	return pick_tts(r["models"])


static func pick_tts(models: Array) -> String:
	var ids := PackedStringArray()
	for m: Dictionary in models:
		if str(m["id"]).contains("tts") and "generateContent" in (m["methods"] as Array):
			ids.append(str(m["id"]))
	if ids.is_empty():
		return ""
	ids.sort()
	for id in ids:
		if id.contains("flash"):
			return id
	return ids[ids.size() - 1]


static func speak_body(text: String, voice_name: String) -> Dictionary:
	return {"contents": [{"role": "user", "parts": [{"text": text}]}],
		"generationConfig": {"responseModalities": ["AUDIO"],
			"speechConfig": {"voiceConfig": {"prebuiltVoiceConfig": {"voiceName": voice_name}}}}}


static func parse_audio(data: Dictionary) -> Dictionary:
	var cands: Array = data.get("candidates", []) if data.get("candidates") is Array else []
	if cands.is_empty() or not cands[0] is Dictionary or not cands[0].get("content") is Dictionary:
		return {"ok": false, "error": "No speech came back."}
	for p: Variant in (cands[0]["content"] as Dictionary).get("parts", []):
		if p is Dictionary and p.get("inlineData") is Dictionary:
			var inline: Dictionary = p["inlineData"]
			var mime := str(inline.get("mimeType", ""))
			var rate := 24000
			var m := RegEx.create_from_string("rate=(\\d+)").search(mime)
			if m != null:
				rate = int(m.get_string(1))
			return {"ok": true, "error": "", "pcm": Marshalls.base64_to_raw(str(inline.get("data", ""))), "rate": rate}
	return {"ok": false, "error": "No speech came back."}
