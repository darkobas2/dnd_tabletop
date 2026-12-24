class_name DmVoice
extends GeminiHttp

## Speech for the AI DM on the DM's Gemini key: transcribe() writes down what the table said (a WAV clip), speak() turns
## a narration line into speech (a text-to-speech model, picked from the model list unless [member tts_model] is set).

const ENV_BASE_URL := "GEMINI_BASE_URL"
const TIMEOUT_S := 60.0
const DEFAULT_VOICE := "Charon"
const NOTHING := "(nothing)"
const NO_MODEL := "No text-to-speech model is available for this key."
## Streamed speech: raw 16-bit little-endian mono PCM at this rate.
const STREAM_RATE := 24000
## The quietest recording worth sending (a peak of about 1 %): below it the microphone heard nothing.
const MIN_PEAK := 300

var model := DmBrainGemini.DEFAULT_MODEL
var tts_model := ""
var voice := DEFAULT_VOICE
## The table's language (DmPrompt.LANGUAGES key): every line is read in it (script()), so a short line with names in it
## is not taken for another language; "" = let the model guess.
var language := ""
## A stream answered 400/404 (the model or the site cannot stream speech): speak_live() asks for whole lines.
var _no_stream := false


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


## {ok, error, pcm (16-bit mono), rate}: the whole line in one answer.
func speak(text: String) -> Dictionary:
	var key := _key()
	if key == "":
		return {"ok": false, "error": DmBrainGemini.available()}
	if not await _ensure_model():
		return {"ok": false, "error": NO_MODEL}
	var r := await _json_call(_endpoint() + "/models/%s:generateContent" % tts_model, key, HTTPClient.METHOD_POST,
		JSON.stringify(speak_body(script(text, language), voice)), TIMEOUT_S, _serial)
	if not r["ok"]:
		return {"ok": false, "error": str(r["error"]), "cancelled": r.get("cancelled", false)}
	return parse_audio(r["data"])


## Speaks [param text] as it is made: on_pcm(pcm: PackedByteArray (16-bit mono), rate: int) -> bool gets each piece
## (false stops). It streams through the Interactions API; when the model or key cannot stream, the line comes in one
## piece from speak() (and later lines go there straight away). {ok, error, streamed, stopped, cancelled}
func speak_live(text: String, on_pcm: Callable) -> Dictionary:
	var key := _key()
	if key == "":
		return {"ok": false, "error": DmBrainGemini.available()}
	if not await _ensure_model():
		return {"ok": false, "error": NO_MODEL}
	if not _no_stream:
		var got := {"pieces": 0, "error": ""}
		var r := await _sse_post(_endpoint() + "/interactions", key, JSON.stringify(stream_body(script(text, language), voice, tts_model)),
			TIMEOUT_S, _serial, func(ev: Dictionary) -> bool:
				var a := parse_stream_event(ev)
				if a.has("error"):
					got["error"] = a["error"]
					return false
				if a.has("pcm"):
					got["pieces"] = int(got["pieces"]) + 1
					return bool(on_pcm.call(a["pcm"], a["rate"]))
				return not a.get("done", false))
		if r.get("cancelled", false):
			return {"ok": false, "cancelled": true, "error": "Cancelled."}
		if int(got["pieces"]) > 0:
			if str(got["error"]) != "":
				return {"ok": false, "error": str(got["error"]), "streamed": true}
			if not r["ok"]:
				return {"ok": false, "error": str(r["error"]), "streamed": true}
			return {"ok": true, "error": "", "streamed": true, "stopped": r.get("stopped", false)}
		if int(r.get("code", 0)) in [400, 404] or str(got["error"]) != "":
			_no_stream = true   # this model (or the site in between) has no streamed speech: an HTTP error, or an error
			                    # event before any audio ("Audio MIME type AUDIO_L16 is not supported" from 2.5 models)
	var one := await speak(text)
	if not one["ok"]:
		return one
	var keep := bool(on_pcm.call(one["pcm"], one["rate"]))
	return {"ok": true, "error": "", "streamed": false, "stopped": not keep}


## false when no text-to-speech model is available.
func _ensure_model() -> bool:
	if tts_model == "":
		tts_model = await find_tts_model()
	return tts_model != ""


## The best text-to-speech model that can generateContent; "" when none.
func find_tts_model() -> String:
	var r := await list_models()
	if not r["ok"]:
		return ""
	return pick_tts(r["models"])


## The newest version first, and within it flash before flash-lite before the rest (pro is slower); a released model
## before a preview. The ids sort badly by name ("gemini-2.5-flash-preview-tts" < "gemini-3.8-flash-tts").
static func pick_tts(models: Array) -> String:
	var best := ""
	var best_score := -1
	for m: Dictionary in models:
		var id := str(m["id"])
		if not id.contains("tts") or not "generateContent" in (m["methods"] as Array):
			continue
		var score := tts_score(id)
		if score > best_score:
			best = id
			best_score = score
	return best


static func tts_score(id: String) -> int:
	var version := 0
	var v := RegEx.create_from_string("(\\d+)(?:\\.(\\d+))?").search(id)
	if v != null:
		version = int(v.get_string(1)) * 100 + (int(v.get_string(2)) if v.get_string(2) != "" else 0)
	var tier := 0
	if id.contains("flash"):
		tier = 1 if id.contains("lite") else 2
	return version * 10 + tier * 2 + (0 if id.contains("preview") else 1)


## The text-to-speech model's input for narration [param text]: a spoken direction (the table's language, a game
## master's storytelling voice) before the words, which the model follows without reading it out; the words cleaned for
## the ear (clean_for_speech).
static func script(text: String, lang: String = "") -> String:
	var words := clean_for_speech(text)
	var name: String = DmPrompt.LANGUAGES.get(lang, lang)
	var in_lang := " in %s, with native %s pronunciation" % [name, name.get_slice(" (", 0)] if lang != "" else ""
	return "Read aloud%s, as a game master telling a story at the table: warm, expressive and unhurried, with natural pauses; voice the characters' words with feeling: %s" % [in_lang, words]


## [param text] for the ear: no markdown, emoji or bracketed stage notes; whitespace collapsed.
static func clean_for_speech(text: String) -> String:
	var t := text
	for mark in ["**", "__", "*", "`", "#", "~~", "> "]:
		t = t.replace(mark, "")
	var out := ""
	for i in t.length():
		var cp := t.unicode_at(i)
		# emoji and pictographs, dingbats, variation selectors, zero-width joiner
		if (cp >= 0x1F000 and cp <= 0x1FAFF) or (cp >= 0x2600 and cp <= 0x27BF) or (cp >= 0xFE00 and cp <= 0xFE0F) or cp == 0x200D or (cp >= 0x2B00 and cp <= 0x2BFF):
			continue
		out += t[i]
	var rx := RegEx.create_from_string("\\s+")
	return rx.sub(out, " ", true).strip_edges()


static func speak_body(text: String, voice_name: String) -> Dictionary:
	return {"contents": [{"role": "user", "parts": [{"text": text}]}],
		"generationConfig": {"responseModalities": ["AUDIO"],
			"speechConfig": {"voiceConfig": {"prebuiltVoiceConfig": {"voiceName": voice_name}}}}}


## The Interactions API request for [param text] in [param voice_name], streamed as raw PCM.
static func stream_body(text: String, voice_name: String, model_id: String) -> Dictionary:
	return {"model": model_id, "input": [{"type": "user_input", "content": [{"type": "text", "text": text}]}],
		"response_format": {"type": "audio", "mime_type": "audio/l16", "sample_rate": STREAM_RATE},
		"generation_config": {"speech_config": [{"voice": voice_name}]}, "stream": true}


## One streamed event: {pcm, rate} for audio, {error} for an error, {done: true} at the end, {} for anything else.
static func parse_stream_event(ev: Dictionary) -> Dictionary:
	match str(ev.get("event_type", "")):
		"step.delta":
			var d: Variant = ev.get("delta")
			if d is Dictionary and str((d as Dictionary).get("type", "")) == "audio" and str((d as Dictionary).get("data", "")) != "":
				var rate := int((d as Dictionary).get("sample_rate", (d as Dictionary).get("rate", STREAM_RATE)))
				return {"pcm": Marshalls.base64_to_raw(str((d as Dictionary)["data"])), "rate": rate if rate > 0 else STREAM_RATE}
		"error":
			var e: Variant = ev.get("error")
			var msg := str((e as Dictionary).get("message", "")) if e is Dictionary else ""
			return {"error": "Google stopped the speech: " + (msg if msg != "" else "unknown error") + "."}
		"interaction.completed":
			return {"done": true}
	return {}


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
			var bytes := Marshalls.base64_to_raw(str(inline.get("data", "")))
			var wav := wav_pcm(bytes)   # newer models answer a whole WAV file ("audio/wav")
			if not wav.is_empty():
				return {"ok": true, "error": "", "pcm": wav["pcm"], "rate": wav["rate"]}
			return {"ok": true, "error": "", "pcm": bytes, "rate": rate}
	return {"ok": false, "error": "No speech came back."}


## The 16-bit mono PCM and rate inside a WAV file ({} when [param bytes] is not one): the chunks are walked, so an extra
## chunk before "data" is skipped.
static func wav_pcm(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < 44 or bytes.slice(0, 4).get_string_from_ascii() != "RIFF" or bytes.slice(8, 12).get_string_from_ascii() != "WAVE":
		return {}
	var rate := STREAM_RATE
	var at := 12
	while at + 8 <= bytes.size():
		var id := bytes.slice(at, at + 4).get_string_from_ascii()
		var size := bytes.decode_u32(at + 4)
		if id == "fmt " and at + 16 <= bytes.size():
			rate = bytes.decode_u32(at + 12)
		elif id == "data":
			return {"pcm": bytes.slice(at + 8, mini(bytes.size(), at + 8 + size)), "rate": rate}
		at += 8 + size + (size & 1)
	return {}
