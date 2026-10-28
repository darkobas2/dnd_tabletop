class_name PhonePortraits
extends RefCounted

## AI tokens from a phone's photo (ROADMAP §7): chunked uploads checked and decoded off the main thread, the consent,
## the DM's request card (PhonePortraitDialog), the draft for the player, then accept, another try or withdraw; after
## accept the player may still withdraw the consent (the DM deletes the token).

signal event_out(kind: String, payload: Dictionary, audience: String, keep: bool)
signal dm_note(entry: Dictionary)
signal seat_dirty(seat_id: String)
signal changed()

## Players may send photos (decision D11; the DM approves every paid call anyway).
const SETTING := "player_view_portraits"
const MAX_BYTES := 2 * 1024 * 1024
const MAX_CHUNK := 12 * 1024
## The app sends at most 1024 px: a bigger picture is refused before it costs seconds of decoding.
const MAX_SIDE := 2048
const MAX_PIXELS := 2048 * 2048
const UPLOAD_IDLE_MS := 120 * 1000
const KEEP_MS := 24 * 3600 * 1000
const DRAFT_PREFIX := "/portrait/draft/"
const LANGS: PackedStringArray = ["en", "sl", "en+sl"]
## What the phone shows for each state.
const STATE_TEXT := {
	"uploading": "Sending the photo…", "checking": "Checking the photo…", "photo": "Photo received.",
	"waiting": "The DM has your photo. Every AI token costs a few cents, so the DM decides when to make it.",
	"generating": "The AI is drawing your token…", "ready": "The DM is looking at your token.",
	"review": "Your token is ready: use it, or ask for another try.", "failed": "That did not work this time; the DM may try again.",
	"removing": "You withdrew your consent: the DM deletes your AI token.",
}

var host: Node = null
var seats: SeatRegistry
var sync: CharacterSync = null
## func() -> String: the adventure folder of the open map (the party row follows a new token).
var adventure_dir_source: Callable
var enabled := false

var _jobs := {}   # seat id -> job
var _orphans: Array[int] = []   # decode tasks of ended jobs, collected once they finish
var _removals := {}   # seat id -> {cid, at}: the player withdrew the consent for the accepted AI token
static var _b64: RegEx = null


func _init(p_seats: SeatRegistry = null) -> void:
	seats = p_seats


## Why a phone cannot send a photo now ("" = it can).
func problem() -> String:
	if not enabled:
		return "The DM has not switched on AI tokens from phones."
	var keep := PortraitFiles.problem()
	if keep != "":
		return "AI tokens cannot be kept on the DM's computer now (%s)." % keep
	if not GeminiHttp.can_make_images():
		return "The DM's computer has no Gemini API key, so no AI token can be made."
	return ""


## A chunk of the photo: {"job", "seq" (0, 1, …), "last", "data" (base64)}.
func upload(seat: Dictionary, msg: Dictionary) -> Dictionary:
	var why := problem()
	if why != "":
		return {"ok": false, "code": "portraits_off", "msg": why}
	var sid := str(seat["id"])
	var id := _job_id(msg.get("job"))
	var seq: Variant = PlayerEdits.whole(msg.get("seq"), 0, 100000)
	var data := PlayerActions.text_of(msg.get("data"))
	if id == "" or seq == null or data.length() > MAX_CHUNK:
		return PlayerActions.refuse("bad_request")
	var j: Dictionary = _jobs.get(sid, {})
	if int(seq) == 0:
		if not j.is_empty() and str(j["state"]) in ["waiting", "generating", "ready", "review"]:
			return {"ok": false, "code": "too_many", "msg": "Your photo is already with the DM."}
		_end(j, "")
		j = {"id": id, "seat": sid, "cid": str(seat["character_id"]), "state": "uploading", "buf": PackedByteArray(),
			"seq": -1, "at_ms": Time.get_ticks_msec(), "image": null, "consent": {}, "choices": {}, "asked": false}
		_jobs[sid] = j
	elif j.is_empty() or j["id"] != id or j["state"] != "uploading" or int(seq) != int(j["seq"]) + 1:
		return {"ok": false, "code": "bad_request", "msg": "The upload went out of step; send the photo again."}
	# Checked first: the engine logs an error for every malformed chunk it is asked to decode.
	if not is_base64(data):
		return PlayerActions.refuse("bad_request")
	var bytes := Marshalls.base64_to_raw(data) if data != "" else PackedByteArray()
	var buf: PackedByteArray = j["buf"]
	if buf.size() + bytes.size() > MAX_BYTES:
		_fail(j, "The photo is larger than 2 MB.")
		return {"ok": false, "code": "too_big", "msg": "The photo is larger than 2 MB."}
	buf.append_array(bytes)
	j["buf"] = buf   # packed arrays are copied, not shared
	j["seq"] = int(seq)
	j["at_ms"] = Time.get_ticks_msec()
	if msg.get("last") == true:
		_check(j)
	return {"ok": true}


## The photo's consent and the player's wishes: {"job", "consent": {lang, text_version, adult}, "style", "extra"}.
func request(seat: Dictionary, msg: Dictionary) -> Dictionary:
	var sid := str(seat["id"])
	var j: Dictionary = _jobs.get(sid, {})
	if j.is_empty() or j["id"] != _job_id(msg.get("job")) or not str(j["state"]) in ["checking", "photo"]:
		return {"ok": false, "code": "bad_request", "msg": "Send the photo first."}
	var c: Variant = msg.get("consent")
	if typeof(c) != TYPE_DICTIONARY or not PlayerActions.text_of(c.get("lang")) in LANGS \
			or PlayerEdits.whole(c.get("text_version"), 0, 1000) != PortraitConsent.TEXT_VERSION or c.get("adult") != true:
		return {"ok": false, "code": "consent", "msg": "Read and accept the consent screen first (you must be 18 or older)."}
	var style := PlayerActions.text_of(msg.get("style"))
	var rec := sync.live_record(str(j["cid"])) if sync != null else {}
	# The DM's attestation comes on the request card: until then "adult" is the player's own word only.
	var consent := PortraitConsent.record(str(c["lang"]), false, Coerce.to_str(rec.get("player"), ""))
	consent["via"] = "phone"
	consent["player_says_adult"] = true
	j["consent"] = consent
	j["choices"] = {"style": style if style in PortraitPrompts.STYLES else PortraitPrompts.DEFAULT_STYLE,
		"extra": PortraitPrompts.clean_extra(PlayerActions.text_of(msg.get("extra")))}
	j["asked"] = true
	if j["state"] == "photo":
		_to_dm(j)
	return {"ok": true}


## The player's answer to the draft: {"job", "answer": accept | retry | withdraw}; {"answer": "remove"} withdraws the
## consent for the accepted AI token.
func answer(seat: Dictionary, msg: Dictionary) -> Dictionary:
	var sid := str(seat["id"])
	var j: Dictionary = _jobs.get(sid, {})
	var what := PlayerActions.text_of(msg.get("answer"))
	if what == "remove":
		return withdraw_consent(seat)
	if j.is_empty() or j["id"] != _job_id(msg.get("job")):
		return {"ok": false, "code": "not_waiting", "msg": "That photo is no longer with the DM."}
	match what:
		"withdraw":
			dm_note.emit({"text": "📱 %s withdrew the photo: it is deleted." % _name(j), "kind": &"info", "type": "portrait"})
			_end(j, "withdrawn")
			return {"ok": true}
		"accept":
			if j["state"] != "review" or (j.get("draft", {}) as Dictionary).is_empty():
				return {"ok": false, "code": "not_waiting", "msg": "There is no token to accept yet."}
			# The token the phone showed, whatever the DM's card shows by now.
			var dr: Dictionary = j["draft"]
			var r := _save(j, dr["token"], dr["portrait"], dr["meta"])
			return {"ok": r["ok"], "code": "" if r["ok"] else "not_saved", "msg": str(r.get("msg", ""))}
		"retry":
			if j["state"] != "review":
				return {"ok": false, "code": "not_waiting", "msg": "There is no token to try again yet."}
			j["draft"] = {}
			_set_state(j, "waiting")
			dm_note.emit({"text": "📱 %s asks for another try at the AI token." % _name(j), "kind": &"info", "type": "portrait",
				"list": false})
			return {"ok": true}
	return PlayerActions.refuse("bad_request")


## The player withdraws the consent for the accepted AI token: it stops counting at once (the portrait is no longer
## served), and the DM is asked to delete the token (A2's dialog, which picks the sprite the character shows instead).
func withdraw_consent(seat: Dictionary) -> Dictionary:
	var sid := str(seat["id"])
	var cid := str(seat["character_id"])
	var live := sync.live_record(cid) if sync != null else {}
	var p: Dictionary = live.get("portrait") if live.get("portrait") is Dictionary else {}
	var valid := PortraitConsent.is_valid(p.get("consent"))
	if live.is_empty() or (not valid and PortraitFiles.ai_token_file(live) == ""):
		return {"ok": false, "code": "not_waiting", "msg": "There is no AI token of yours to remove."}
	if valid:
		var err := sync.edit(cid, func(r: Dictionary) -> Dictionary:
			if r.get("portrait") is Dictionary and r["portrait"].get("consent") is Dictionary:
				r["portrait"]["consent"] = PortraitConsent.withdrawn(r["portrait"]["consent"])
			return r, "", "edit", true)
		if err != OK:
			return {"ok": false, "code": "not_saved", "msg": "The DM's computer could not note it; tell the DM."}
	if PortraitFiles.ai_token_file(live) != "":
		_removals[sid] = {"cid": cid, "at": Time.get_unix_time_from_system()}
	dm_note.emit({"text": "📱 %s withdrew the consent for the AI token" % _seat_name(sid), "kind": &"warning", "type": "portrait"})
	seat_dirty.emit(sid)
	changed.emit()
	return {"ok": true}


## A2's AI token dialog for the character with its delete confirmation open; null when it cannot open.
func open_removal(seat_id: String) -> PortraitDialog:
	var r: Dictionary = _removals.get(seat_id, {})
	if r.is_empty() or host == null:
		return null
	var d := PortraitDialog.new()
	if not d.open_for(str(r["cid"]), sync):
		d.queue_free()
		return null
	d.message.connect(func(t: String, k: StringName) -> void: dm_note.emit({"text": t, "kind": k, "type": "portrait", "list": false}))
	d.saved.connect(func(_t: String) -> void: dismiss_removal(seat_id))
	host.add_child(d)
	d.popup_centered()
	d.confirm_delete(true)
	return d


## The DM deleted the token, or keeps it for now (the consent stays withdrawn).
func dismiss_removal(seat_id: String) -> Dictionary:
	if not _removals.has(seat_id):
		return {"ok": false, "msg": "That request is no longer waiting."}
	_removals.erase(seat_id)
	seat_dirty.emit(seat_id)
	changed.emit()
	return {"ok": true, "msg": ""}


## Worker results, idle uploads and old requests.
func poll() -> void:
	var now := Time.get_ticks_msec()
	for t in _orphans.duplicate():
		if WorkerThreadPool.is_task_completed(t):
			WorkerThreadPool.wait_for_task_completion(t)
			_orphans.erase(t)
	for sid: String in _jobs.keys():
		var j: Dictionary = _jobs[sid]
		if j.has("task") and WorkerThreadPool.is_task_completed(int(j["task"])):
			WorkerThreadPool.wait_for_task_completion(int(j["task"]))
			j.erase("task")
			_decoded(j, j["holder"].get("result", {}))
		elif j["state"] == "uploading" and now - int(j["at_ms"]) > UPLOAD_IDLE_MS:
			_end(j, "")
		elif now - int(j["at_ms"]) > KEEP_MS:
			_end(j, "expired")


## Waits for decodes still running (the app is closing).
func shutdown() -> void:
	for j: Dictionary in _jobs.values():
		if j.has("task"):
			WorkerThreadPool.wait_for_task_completion(int(j["task"]))
			j.erase("task")
	for t in _orphans:
		WorkerThreadPool.wait_for_task_completion(t)
	_orphans.clear()


## The seat's photo for its "me" (null when none): {job, state, text, url}.
func status_for(seat_id: String) -> Variant:
	var j: Dictionary = _jobs.get(seat_id, {})
	if j.is_empty():
		if _removals.has(seat_id):
			return {"job": "", "state": "removing", "text": str(STATE_TEXT["removing"])}
		return null
	var out := {"job": j["id"], "state": j["state"], "text": str(STATE_TEXT.get(j["state"], ""))}
	if j["state"] == "review" and not (j.get("draft", {}) as Dictionary).is_empty():
		out["url"] = "%s%s/%s.png" % [DRAFT_PREFIX, j["id"], j["draft"]["key"]]
	return out


## Photos waiting for the DM: [{id, kind "portrait", seat, name, text, at}].
func waiting() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for j: Dictionary in _jobs.values():
		if j["state"] in ["waiting", "generating", "ready", "review", "failed"] and not (j["consent"] as Dictionary).is_empty():
			out.append({"id": "portrait:" + str(j["seat"]), "kind": "portrait", "seat": j["seat"], "name": _name(j),
				"text": "%s: a photo for an AI token — %s" % [_name(j), {"waiting": "waiting for you", "generating": "generating",
					"ready": "for your review", "review": "with the player", "failed": "failed, try again?"}[j["state"]]],
				"at": float(j.get("asked_at", 0.0))})
	for sid: String in _removals:
		out.append({"id": "unportrait:" + sid, "kind": "portrait_removal", "seat": sid, "name": _seat_name(sid),
			"text": "%s withdrew the consent: delete the AI token" % _seat_name(sid), "at": float(_removals[sid]["at"])})
	return out


## The job of a seat (tests, the dialog).
func job_of(seat_id: String) -> Dictionary:
	return _jobs.get(seat_id, {})


## The character of the seat's photo with its player, as the DM's lists name it ("" without a photo).
func name_of(seat_id: String) -> String:
	var j: Dictionary = _jobs.get(seat_id, {})
	return "" if j.is_empty() else _name(j)


## The DM's request card for the seat's photo (made once, then shown again); null when there is none.
func open(seat_id: String) -> PhonePortraitDialog:
	var j: Dictionary = _jobs.get(seat_id, {})
	if j.is_empty() or (j["consent"] as Dictionary).is_empty() or j["image"] == null or host == null:
		return null
	var d: PhonePortraitDialog = j.get("dialog")
	if d == null or not is_instance_valid(d):
		d = PhonePortraitDialog.new()
		j["dialog"] = d
		host.add_child(d)
		d.setup(self, seat_id, j)
	d.popup_centered()
	return d


## The DM sends the chosen token to the player's phone for a yes or another try; what the phone shows is kept as it is
## (token, portrait, the model and style that made it), so the player's yes saves exactly that.
func send_draft(seat_id: String) -> Dictionary:
	var j: Dictionary = _jobs.get(seat_id, {})
	var d: PhonePortraitDialog = j.get("dialog") if not j.is_empty() else null
	var token := d.panel.token_image() if d != null and is_instance_valid(d) else null
	if token == null:
		return {"ok": false, "msg": "Choose a token first (\"Use this token\")."}
	j["draft"] = {"key": Crypto.new().generate_random_bytes(16).hex_encode(), "png": token.save_png_to_buffer(), "token": token,
		"portrait": d.panel.portrait_image(), "meta": d.panel.portrait_meta()}
	_set_state(j, "review")
	return {"ok": true, "msg": "Sent to %s's phone." % _name(j)}


## Writes the token chosen on the DM's card for the character: {ok, msg}.
func save(seat_id: String) -> Dictionary:
	var j: Dictionary = _jobs.get(seat_id, {})
	var d: PhonePortraitDialog = j.get("dialog") if not j.is_empty() else null
	if d == null or not is_instance_valid(d) or d.panel.token_image() == null:
		return {"ok": false, "msg": "There is no chosen token to save."}
	return _save(j, d.panel.token_image(), d.panel.portrait_image(), d.panel.portrait_meta())


func _save(j: Dictionary, token: Image, portrait: Image, meta: Dictionary) -> Dictionary:
	if sync == null:
		return {"ok": false, "msg": "There is no chosen token to save."}
	var r := PortraitFiles.save_token(sync, str(j["cid"]), token, portrait, func(file: String) -> Dictionary:
		var m := meta.duplicate(true)
		m["token"] = file
		return m, str(adventure_dir_source.call()) if adventure_dir_source.is_valid() else "")
	if not r["ok"]:
		dm_note.emit({"text": str(r["error"]), "kind": &"error", "type": "portrait"})
		return {"ok": false, "msg": str(r["error"])}
	var d: PhonePortraitDialog = j.get("dialog")
	if d != null and is_instance_valid(d):
		d.panel.finish_accept()
	dm_note.emit({"text": "📱 %s" % r["line"], "kind": &"success", "type": "portrait"})
	if str(r["warning"]) != "":
		dm_note.emit({"text": str(r["warning"]), "kind": &"warning", "type": "portrait"})
	_end(j, "accepted")
	return {"ok": true, "msg": str(r["line"])}


## The DM says no: the photo and every result are deleted, the phone is told.
func reject(seat_id: String) -> Dictionary:
	var j: Dictionary = _jobs.get(seat_id, {})
	if j.is_empty():
		return {"ok": false, "msg": "That photo is gone."}
	_end(j, "rejected")
	return {"ok": true, "msg": "%s's photo is deleted." % _name(j)}


## The draft for the owning phone: /portrait/draft/<job>/<key>.png, unguessable and gone with the job.
func draft_route(path: String) -> Dictionary:
	var parts := path.substr(DRAFT_PREFIX.length()).split("/")
	if parts.size() != 2:
		return {}
	for j: Dictionary in _jobs.values():
		var draft: Dictionary = j.get("draft", {})
		if j["state"] == "review" and not draft.is_empty() and parts[0] == j["id"] and parts[1] == draft["key"] + ".png":
			return {"status": 200, "mime": "image/png", "body": draft["png"], "cache": "no-store"}
	return {}


## The dialog's pipeline moved on (generating, ready, failed): the phone hears of it. A new paid call takes back the
## draft the phone shows.
func on_pipeline_state(seat_id: String, state: StringName) -> void:
	var j: Dictionary = _jobs.get(seat_id, {})
	if j.is_empty():
		return
	if j["state"] == "review":
		if state == PortraitPipeline.STATE_GENERATING:
			_take_back_draft(j)
		return
	match state:
		PortraitPipeline.STATE_GENERATING:
			_set_state(j, "generating")
		PortraitPipeline.STATE_READY:
			_set_state(j, "ready")
		PortraitPipeline.STATE_FAILED:
			if j["state"] == "generating":
				_set_state(j, "failed")


## The DM's card no longer has the token the phone shows (another result, a discard, the background removed again):
## the draft goes (its address answers 404) and the phone waits for the DM again.
func on_choice_changed(seat_id: String, chosen: bool) -> void:
	var j: Dictionary = _jobs.get(seat_id, {})
	if not chosen and not j.is_empty() and j["state"] == "review":
		_take_back_draft(j)


func _take_back_draft(j: Dictionary) -> void:
	j["draft"] = {}
	var d: PhonePortraitDialog = j.get("dialog")
	var p: PortraitPipeline = d.panel.pipeline if d != null and is_instance_valid(d) else null
	var state := "waiting"
	if p != null and p.is_busy():
		state = "generating"
	elif p != null and p.keyed != null:
		state = "ready"
	_set_state(j, state)


## The DM closed the card while the player withdrew in person (the panel's Withdraw).
func on_withdrawn(seat_id: String) -> void:
	var j: Dictionary = _jobs.get(seat_id, {})
	if not j.is_empty():
		_end(j, "withdrawn")


## An image check of the received bytes (any thread): JPEG or PNG by content, sane dimensions, turned upright.
static func decode_photo(bytes: PackedByteArray) -> Dictionary:
	var jpeg := bytes.size() > 3 and bytes[0] == 0xFF and bytes[1] == 0xD8 and bytes[2] == 0xFF
	var png := bytes.size() > 24 and bytes.slice(0, 8) == PackedByteArray([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
	if not jpeg and not png:
		return {"ok": false, "error": "Only JPEG or PNG photos can be used."}
	var size := image_size(bytes)
	if size.x <= 0 or size.y <= 0:
		return {"ok": false, "error": "The photo could not be read."}
	# A small file can still claim a huge picture: refused before any pixel is decoded.
	if size.x > MAX_SIDE or size.y > MAX_SIDE or size.x * size.y > MAX_PIXELS:
		return {"ok": false, "error": "The photo is too large (%d×%d)." % [size.x, size.y]}
	var img := Image.new()
	var err := img.load_jpg_from_buffer(bytes) if jpeg else img.load_png_from_buffer(bytes)
	if err != OK or img.is_empty():
		return {"ok": false, "error": "The photo could not be read."}
	if jpeg:
		img = PhotoCapture.apply_orientation(img, PhotoCapture.exif_orientation(bytes.slice(0, PhotoCapture.EXIF_SCAN_BYTES)))
	if img.get_width() < 64 or img.get_height() < 64:
		return {"ok": false, "error": "The photo is too small (%d×%d) for a likeness." % [img.get_width(), img.get_height()]}
	return {"ok": true, "image": PhotoCapture.normalize(img, false)}


## Width and height from a JPEG's frame header or a PNG's IHDR; (0, 0) when not found.
static func image_size(b: PackedByteArray) -> Vector2i:
	if b.size() > 24 and b[0] == 0x89 and b[1] == 0x50:
		return Vector2i(b[16] << 24 | b[17] << 16 | b[18] << 8 | b[19], b[20] << 24 | b[21] << 16 | b[22] << 8 | b[23])
	var i := 2
	while i + 9 < b.size():
		if b[i] != 0xFF:
			return Vector2i.ZERO
		var marker := b[i + 1]
		if marker == 0xFF:
			i += 1
			continue
		if marker == 0xD8 or (marker >= 0xD0 and marker <= 0xD7) or marker == 0x01:
			i += 2
			continue
		var length := b[i + 2] << 8 | b[i + 3]
		# Start-of-frame markers (not DHT C4, JPG C8, DAC CC) carry the height then the width.
		if marker >= 0xC0 and marker <= 0xCF and not marker in [0xC4, 0xC8, 0xCC]:
			return Vector2i(b[i + 7] << 8 | b[i + 8], b[i + 5] << 8 | b[i + 6])
		if marker == 0xDA or length < 2:
			return Vector2i.ZERO
		i += 2 + length
	return Vector2i.ZERO


func _check(j: Dictionary) -> void:
	_set_state(j, "checking")
	var holder := {}
	var bytes: PackedByteArray = j["buf"]
	j["buf"] = PackedByteArray()
	j["holder"] = holder
	j["task"] = WorkerThreadPool.add_task(func() -> void: holder["result"] = decode_photo(bytes), false, "Phone photo")


func _decoded(j: Dictionary, r: Dictionary) -> void:
	if not r.get("ok", false):
		_fail(j, str(r.get("error", "The photo could not be read.")))
		return
	j["image"] = r["image"]
	if j["asked"]:
		_to_dm(j)
	else:
		_set_state(j, "photo")


func _to_dm(j: Dictionary) -> void:
	j["asked_at"] = Time.get_unix_time_from_system()
	j["at_ms"] = Time.get_ticks_msec()
	_set_state(j, "waiting")
	dm_note.emit({"text": "📱 %s sent a photo for an AI token" % _name(j), "kind": &"info", "type": "portrait", "list": false})


## The photo cannot be used: the phone hears why and may send another.
func _fail(j: Dictionary, why: String) -> void:
	_jobs.erase(str(j["seat"]))
	j["buf"] = PackedByteArray()
	j["image"] = null
	event_out.emit("portrait", {"job": j["id"], "state": "rejected", "text": why}, str(j["seat"]), false)
	seat_dirty.emit(str(j["seat"]))
	changed.emit()


## The job ends: [param how] "" (quietly), accepted, withdrawn, rejected or expired; its photo and results go with it.
func _end(j: Dictionary, how: String) -> void:
	if j.is_empty():
		return
	if j.has("task"):
		_orphans.append(int(j["task"]))   # never waited for here: a decode can take seconds
		j.erase("task")
	_jobs.erase(str(j["seat"]))
	j["image"] = null
	j["buf"] = PackedByteArray()
	j["draft"] = {}
	var d: Variant = j.get("dialog")
	if d != null and is_instance_valid(d):
		(d as Node).queue_free()   # an unaccepted job is discarded with the dialog's panel: the photo goes
	if how != "":
		var text: String = {"accepted": "Your new token is on the table.", "withdrawn": "Your photo is deleted.",
			"rejected": "The DM decided against an AI token; your photo is deleted.",
			"expired": "Your photo waited too long and is deleted."}.get(how, "")
		event_out.emit("portrait", {"job": j["id"], "state": how, "text": text}, str(j["seat"]), false)
	seat_dirty.emit(str(j["seat"]))
	changed.emit()


func _set_state(j: Dictionary, state: String) -> void:
	j["state"] = state
	event_out.emit("portrait", status_for(str(j["seat"])), str(j["seat"]), false)
	seat_dirty.emit(str(j["seat"]))
	changed.emit()


## The character's name for the DM (with the seat's player).
func _name(j: Dictionary) -> String:
	return _seat_name(str(j["seat"]))


func _seat_name(seat_id: String) -> String:
	var s := seats.get_seat(seat_id)
	var c := sync.creature_for(str(s.get("character_id", ""))) if sync != null and sync.encounter != null else null
	var n := c.name if c != null else str(s.get("name", ""))
	return PlayerDesk.dm_name(s, n if n != "" else "A player")


## Standard base64 with its padding ("" too).
static func is_base64(s: String) -> bool:
	if _b64 == null:
		_b64 = RegEx.create_from_string("^[A-Za-z0-9+/]*={0,2}$")
	return s.length() % 4 == 0 and _b64.search(s) != null


## The phone's upload id: 8-32 hex digits.
static func _job_id(v: Variant) -> String:
	var s := PlayerActions.text_of(v).to_lower()
	return s if s.length() >= 8 and s.length() <= 32 and s.is_valid_hex_number() else ""
