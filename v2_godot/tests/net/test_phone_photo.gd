extends "res://tests/lib/assertions.gd"

## The AI token from a phone's photo (ROADMAP §7) over raw sockets and the local Gemini mock: off until the DM
## switches it on and while no API key is set; chunked uploads on the seat's socket with their limits (12 KB chunks in
## order, 2 MB, JPEG or PNG by content, nothing over 2048 px, one photo per player, a decode never waited for on the main
## thread); the photo turned upright and kept without EXIF; the consent gate; the DM's request card (18+ attestation,
## the approved paid call); the draft only to that phone, taken back when the DM's choice changes, and the player's yes
## saving exactly the draft shown; another try, accept (token, portrait, character, photo deleted), withdraw and reject;
## withdrawing the consent for an accepted token.
## Run: godot --headless --path . -s res://tests/net/test_phone_photo.gd

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const TcpProbe := preload("res://tests/net/tcp_probe.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const Fx := preload("res://tests/media/portrait_fixtures.gd")
const Mock := preload("res://tests/media/gemini_mock.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18960
const JOBS := "user://test_sandbox/phone_photo/jobs"

var S: Node
var PV: Node
var base := ""
var rows: Array[Dictionary] = []
var mock: RefCounted
var _did := 0


## Collects the engine's errors while a check runs.
class ErrorLog extends Logger:
	var lines := PackedStringArray()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool,
			_error_type: int, _script_backtrace: Array[ScriptBacktrace]) -> void:
		lines.append("%s %s" % [code, rationale])


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	S = root.get_node("Session")
	PV = root.get_node("PlayerView")
	_setup()
	await _test_off()
	await _test_upload_limits()
	mock = Mock.new()
	if await mock.call("start", self, sandbox_abs("phone_photo/mock")):
		await _test_full_flow()
		await _test_withdraw_and_reject()
	else:
		check(false, "the Gemini mock starts")
	mock.call("stop")
	PV.stop()
	S.end_encounter()
	ConfigManager.base_dir_override = ""
	PortraitJobs.dir_override = ""
	reset_sandbox()
	finish()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _setup() -> void:
	base = Fixture.build(self, "photo", false)
	var lib := base.path_join("map_library")
	ConfigManager.base_dir_override = base
	PortraitJobs.dir_override = JOBS
	PortraitBudget.reset()
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.set_map_pixel_size(Vector2(795, 555))
	check(PV.start(PORT) == OK, "the player view runs")
	for r: Dictionary in PV.get_seat_rows():
		if not r.get("missing", false):
			rows.append(r)
	check(PortraitFiles.problem() == "", "tokens can be kept in the sandbox")


func _seat(i: int) -> String:
	return str(rows[i]["id"])


func _player(i: int) -> RefCounted:
	_did += 1
	var c := V2.new(self)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": str(PV.seats.get_seat(_seat(i))["token"]), "inst": "%016x" % (0x7000 + _did),
		"did": "%016x" % (0x8000 + _did)})
	await c.wait_type("me")
	return c


## The photo's chunks as the phone sends them; the last ack.
func _upload(c: RefCounted, job: String, bytes: PackedByteArray) -> Dictionary:
	var b64 := Marshalls.raw_to_base64(bytes)
	var pieces := PackedStringArray()
	var i := 0
	while i < b64.length():
		pieces.append(b64.substr(i, 12 * 1024))
		i += 12 * 1024
	var ack := {}
	for k in pieces.size():
		var n: int = c.act({"t": "upload", "job": job, "seq": k, "last": k == pieces.size() - 1, "data": pieces[k]})
		ack = await c.wait_ack(n, 0, 5000)
		if not ack.get("ok", false):
			return ack
	return ack


func _portrait_msg(job: String, consent: Dictionary = {"lang": "en", "text_version": PortraitConsent.TEXT_VERSION, "adult": true}) -> Dictionary:
	return {"t": "portrait", "job": job, "consent": consent, "style": "painted", "extra": "a red scarf"}


func _state_event(c: RefCounted, state: String, from: int, timeout_ms: int = 8000) -> Dictionary:
	return await c.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == "portrait" and m.get("state") == state,
		from, timeout_ms)


## The photo a phone takes: a face-ish sticker, stored sideways with EXIF orientation 6 and a GPS-like marker.
func _phone_photo() -> PackedByteArray:
	var up: Image = Fx.sticker(600, Color(0.45, 0.55, 0.62), false)["image"]
	up.resize(480, 640)
	var jpg: PackedByteArray = Fx.jpeg_with_orientation(Fx.stored_for_orientation(up, 6), 6, false)
	var gps := "GPSLatitude 46.05N GPSLongitude 14.50E".to_ascii_buffer()
	var seg := PackedByteArray([0xFF, 0xE2, (gps.size() + 2) >> 8, (gps.size() + 2) & 0xFF])
	seg.append_array(gps)
	var first := 4 + (jpg[4] << 8 | jpg[5])   # after the EXIF segment the orientation is read from
	var out := jpg.slice(0, first)
	out.append_array(seg)
	out.append_array(jpg.slice(first))
	return out


func _test_off() -> void:
	section("off until the DM switches it on")
	var a := await _player(0)
	check(a.of_type("me")[-1]["policy"]["portraits"] == false, "me: photos off")
	var n: int = a.act({"t": "upload", "job": "0123456789abcdef", "seq": 0, "last": true, "data": "AAAA"})
	var ack: Dictionary = await a.wait_ack(n)
	check(ack.get("code") == "portraits_off" and str(ack.get("msg", "")).contains("not switched on"), "an upload is refused: %s" % ack.get("msg"))
	OS.set_environment(GeminiHttp.ENV_KEY, "TEST-KEY-not-a-real-key") # the test runner gives none
	PV.set_portraits_enabled(true)
	var me: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and m["policy"]["portraits"] == true)
	check(not me.is_empty() and PV.is_portraits_enabled() and bool(S.get_setting("player_view_portraits", false)), "switched on: the phone sees it, the setting is kept")
	OS.set_environment(GeminiHttp.ENV_KEY, "")
	PV.hub.flush_me()
	me = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and m["policy"]["portraits"] == false)
	n = a.act({"t": "upload", "job": "0123456789abcdef", "seq": 0, "last": true, "data": "AAAA"})
	ack = await a.wait_ack(n)
	check(not me.is_empty() and ack.get("code") == "portraits_off" and str(ack.get("msg", "")).contains("no Gemini API key"),
		"no API key on the DM's computer: the phone offers no photo (%s)" % ack.get("msg"))
	OS.set_environment(GeminiHttp.ENV_KEY, "TEST-KEY-not-a-real-key")
	PV.hub.flush_me()
	a.close()


func _test_upload_limits() -> void:
	section("upload limits")
	var a := await _player(0)
	var job := "00000000aaaa0001"
	var n: int = a.act({"t": "upload", "job": job, "seq": 0, "last": false, "data": "A".repeat(12 * 1024 + 4)})
	check((await a.wait_ack(n)).get("code") == "bad_request", "a chunk over 12 KB of base64: refused")
	n = a.act({"t": "upload", "job": "xyz", "seq": 0, "last": false, "data": "AAAA"})
	check((await a.wait_ack(n)).get("code") == "bad_request", "a job id that is not hex: refused")
	var errors := ErrorLog.new()
	OS.add_logger(errors)
	for junk in ["!!!!", "AAA", "A===", "QU JD"]:
		n = a.act({"t": "upload", "job": job, "seq": 0, "last": false, "data": junk})
		check((await a.wait_ack(n)).get("code") == "bad_request", "not base64 (%s): refused" % junk)
	OS.remove_logger(errors)
	check(errors.lines.is_empty(), "...without an engine error in the DM's log (%s)" % str(errors.lines.slice(0, 1)))
	n = a.act({"t": "upload", "job": job, "seq": 0, "last": false, "data": "AAAA"})
	check((await a.wait_ack(n)).get("ok") == true, "the first chunk")
	n = a.act({"t": "upload", "job": job, "seq": 2, "last": false, "data": "AAAA"})
	check((await a.wait_ack(n)).get("code") == "bad_request", "a chunk out of order: refused")
	var mark: int = a.got.size()
	var ack := await _upload(a, "00000000aaaa0002", "hello, I am not a photo".to_utf8_buffer())
	var ev: Dictionary = await _state_event(a, "rejected", mark)
	check(ack.get("ok") == true and str(ev.get("text", "")).contains("Only JPEG or PNG"), "not an image: \"%s\"" % ev.get("text"))
	var huge := PackedByteArray([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
		0, 0, 0x75, 0x30, 0, 0, 0x75, 0x30, 8, 2, 0, 0, 0])
	huge.resize(4000)
	mark = a.got.size()
	await _upload(a, "00000000aaaa0003", huge)
	ev = await _state_event(a, "rejected", mark)
	check(str(ev.get("text", "")).contains("too large (30000×30000)"), "a PNG claiming 30000×30000 is refused before decoding: \"%s\"" % ev.get("text"))
	check(PhonePortraits.image_size(Fx.jpeg_with_exif(Image.create(320, 200, false, Image.FORMAT_RGB8), "x")) == Vector2i(320, 200),
		"a JPEG's size is read from its frame header (past an EXIF segment)")
	var big := PackedByteArray()
	big.resize(PhonePortraits.MAX_BYTES + 9000)
	big[0] = 0xFF
	big[1] = 0xD8
	big[2] = 0xFF
	PV.hub.upload_rate = [1000.0, 1000.0]   # the test sends faster than a phone
	a.close()
	a = await _player(0)
	ack = await _upload(a, "00000000aaaa0004", big)
	PV.hub.upload_rate = PlayerHub.UPLOAD_RATE.duplicate()
	check(ack.get("code") == "too_big", "more than 2 MB: refused")
	a.close()
	section("big pictures and the DM's main thread")
	var bomb := Image.create(2100, 2100, false, Image.FORMAT_RGB8)
	bomb.fill(Color(0.5, 0.5, 0.5))
	var t0 := Time.get_ticks_msec()
	var res := PhonePortraits.decode_photo(bomb.save_png_to_buffer())
	check(not res["ok"] and str(res["error"]).contains("too large (2100×2100)") and Time.get_ticks_msec() - t0 < 1000,
		"a small file of a 2100 px picture is refused before decoding (the app sends at most 1024 px)")
	var seat: Dictionary = PV.seats.get_seat(_seat(1))
	var pic := Image.create(2000, 2000, false, Image.FORMAT_RGB8)
	pic.fill(Color(0.3, 0.6, 0.4))
	var b64 := Marshalls.raw_to_base64(pic.save_png_to_buffer())
	var k := 0
	var at := 0
	while at < b64.length():
		var piece := b64.substr(at, 12 * 1024)
		at += 12 * 1024
		PV.hub.portraits.upload(seat, {"job": "00000000bbbb0001", "seq": k, "last": at >= b64.length(), "data": piece})
		k += 1
	var decoding: bool = str(PV.hub.portraits.job_of(_seat(1)).get("state")) == "checking"
	t0 = Time.get_ticks_msec()
	var again: Dictionary = PV.hub.portraits.upload(seat, {"job": "00000000bbbb0002", "seq": 0, "last": false, "data": "AAAA"})
	var took := Time.get_ticks_msec() - t0
	check(decoding and again.get("ok") == true and took < 100, "a new photo while the last one decodes: the main thread does not wait (%d ms)" % took)
	t0 = Time.get_ticks_msec()
	while not PV.hub.portraits._orphans.is_empty() and Time.get_ticks_msec() - t0 < 10000:
		await process_frame
	check(PV.hub.portraits._orphans.is_empty(), "...the old decode is collected once it is done")
	PV.hub.portraits.answer(seat, {"job": "00000000bbbb0002", "answer": "withdraw"})


func _test_full_flow() -> void:
	section("a photo from the phone becomes the character's token")
	var a := await _player(0)
	var b := await _player(1)
	var cid := str(rows[0]["character_id"])
	var creature: CreatureState = S.characters.creature_for(cid)
	var job := "0f0f0f0f0f0f0f01"
	var photo := _phone_photo()
	check(PhotoCapture.exif_orientation(photo) == 6 and Fx.find_bytes(photo, "GPSLatitude".to_ascii_buffer()) >= 0, "the phone's file: sideways (6) with a GPS marker")
	var mark: int = a.got.size()
	var ack := await _upload(a, job, photo)
	check(ack.get("ok") == true, "uploaded in %d chunks" % ceili(Marshalls.raw_to_base64(photo).length() / float(12 * 1024)))
	var n: int = a.act(_portrait_msg(job, {"lang": "en", "text_version": PortraitConsent.TEXT_VERSION, "adult": false}))
	check((await a.wait_ack(n)).get("code") == "consent", "without the player's 18+ confirmation: refused")
	n = a.act(_portrait_msg(job, {"lang": "en", "text_version": 1, "adult": true}))
	check((await a.wait_ack(n)).get("code") == "consent", "an earlier consent text: refused")
	n = a.act(_portrait_msg(job))
	check((await a.wait_ack(n)).get("ok") == true, "consent and wishes sent")
	var ev: Dictionary = await _state_event(a, "waiting", mark)
	check(not ev.is_empty() and str(ev.get("text", "")).contains("DM decides"), "the phone: waiting for the DM")
	var w: Array = PV.requests.waiting()
	check(w.size() == 1 and w[0]["kind"] == "portrait" and str(w[0]["text"]).contains("a photo for an AI token — waiting for you"), "the DM's list: %s" % str(w))
	var j: Dictionary = PV.hub.portraits.job_of(_seat(0))
	var img: Image = j["image"]
	check(img != null and img.get_size() == Vector2i(480, 640), "the photo is upright in memory (EXIF 6 applied): %s" % (str(img.get_size()) if img != null else "none"))
	var stored := PortraitJobs.list(JOBS)
	check(stored.is_empty(), "nothing is written before the DM confirms the player is 18 or older")
	var job2 := "0f0f0f0f0f0f0f02"
	n = a.act({"t": "upload", "job": job2, "seq": 0, "last": false, "data": "AAAA"})
	check((await a.wait_ack(n)).get("code") == "too_many", "one photo per player at a time")
	section("the DM's request card")
	var d: Variant = PV.requests.approve("portrait:" + _seat(0))
	var dlg: Variant = PV.hub.portraits.job_of(_seat(0)).get("dialog")
	check(d["ok"] and dlg != null and dlg.visible, "the request card opens")
	check(str(dlg.info_label.text).begins_with("A photo from the phone of %s." % PV.hub.portraits.name_of(_seat(0)))
		and PV.hub.portraits.name_of(_seat(0)).begins_with(str(rows[0]["name"])), "...naming the character: " + str(dlg.info_label.text).left(60))
	var t0 := Time.get_ticks_msec()
	while dlg.panel.blocker() != "" and Time.get_ticks_msec() - t0 < 8000:
		await process_frame
	check(dlg.panel.blocker() == "", "the free model list came from the mock")
	check(not dlg.panel.consent_button.visible and not dlg.panel.webcam_button.visible and not dlg.panel.pipeline.has_consent(),
		"no consent screen or webcam here: the player agreed on the phone; no job before the attestation")
	dlg.panel.attest_check.button_pressed = true
	await _frames(2)
	var pj: Dictionary = dlg.panel.pipeline.job
	var photo_file := PortraitJobs.photo_path(JOBS, pj)
	var kept := FileAccess.get_file_as_bytes(photo_file)
	check(pj.get("consent", {}).get("adult") == true and pj["consent"].get("via") == "phone" and pj["consent"].get("player_says_adult") == true,
		"the DM's attestation opens the job: consent from the phone, adult confirmed")
	check(kept.size() > 1000 and kept[0] == 0xFF and kept[1] == 0xD8 and Fx.find_bytes(kept, "Exif".to_ascii_buffer()) < 0
		and Fx.find_bytes(kept, "GPSLatitude".to_ascii_buffer()) < 0, "the stored photo is a fresh JPEG without EXIF or GPS")
	var back := Image.new()
	back.load_jpg_from_buffer(kept)
	check(back.get_size() == Vector2i(480, 640) and (FileAccess.get_unix_permissions(photo_file) & 63) == 0, "...upright, at most 1024 px, owner-only")
	check(dlg.panel.prompt_choices().get("style") == "painted" and dlg.panel.prompt_choices().get("extra") == "a red scarf", "the player's style and wishes are on the card")
	await mock.call("scenario", "png", _png_file())
	var before: int = (await mock.call("requests")).size()
	check(dlg.panel.generate() != OK and (await mock.call("requests")).size() == before, "no approval ticked: nothing is sent")
	mark = a.got.size()
	dlg.panel.approve(true)
	check(dlg.panel.generate() == OK, "the DM approves the price and generates")
	ev = await _state_event(a, "generating", mark)
	check(not ev.is_empty(), "the phone: the AI is drawing")
	ev = await _state_event(a, "ready", mark, 20000)
	check(not ev.is_empty() and dlg.panel.pipeline.keyed != null, "generated and keyed; the phone: the DM looks at it")
	var sent: Array = await mock.call("requests")
	check(sent.size() == before + 1 and sent[-1]["images"][0]["mime"] == "image/jpeg" and sent[-1]["images"][0]["exif"] == false
		and int(sent[-1]["images"][0]["bytes"]) == kept.size(), "what reached the (mock) API: the stored JPEG, no EXIF")
	check(PV.hub.portraits.send_draft(_seat(0))["ok"] == false, "nothing to show the player before a token is chosen")
	dlg.panel.use_token()
	var r: Dictionary = PV.hub.portraits.send_draft(_seat(0))
	ev = await _state_event(a, "review", mark)
	var url := str(ev.get("url", ""))
	check(r["ok"] and url.begins_with(PhonePortraits.DRAFT_PREFIX + job + "/") and url.ends_with(".png"), "the draft goes to the phone: %s" % url)
	var got := await _fetch(url)
	check(got.get("status") == 200 and str(got["headers"]["content-type"]) == "image/png" and str(got["headers"]["cache-control"]) == "no-store",
		"the phone fetches it (no-store)")
	check((await _fetch(url.replace(".png", "0.png"))).get("status") == 404 and (await _fetch(PhonePortraits.DRAFT_PREFIX + job + "/x.png")).get("status") == 404,
		"a wrong key: 404")
	await b.pump(300)
	check(not "\n".join(b.texts).contains(url.get_file()), "another phone never hears the draft's address")
	mark = a.got.size()
	n = a.act({"t": "portrait_answer", "job": job, "answer": "retry"})
	check((await a.wait_ack(n)).get("ok") == true, "the player asks for another try")
	ev = await _state_event(a, "waiting", mark)
	check(not ev.is_empty() and (await _fetch(url)).get("status") == 404, "...back with the DM; the old draft is gone")
	check(not dlg.panel.approve_check.button_pressed and dlg.panel.generate() != OK, "another paid call needs another approval (D12)")
	dlg.panel.approve(true)
	dlg.panel.generate()
	ev = await _state_event(a, "ready", mark, 20000)
	dlg.panel.use_token()
	PV.hub.portraits.send_draft(_seat(0))
	ev = await _state_event(a, "review", mark)
	section("the player answers the draft it was shown")
	var url_a := str(ev.get("url", ""))
	var mean_a := _mean_rgb(_png((await _fetch(url_a))["body"]))
	await mock.call("scenario", "png", _red_png_file())
	mark = a.got.size()
	dlg.panel.approve(true)
	check(dlg.panel.generate() == OK, "the DM makes another result before the player answers")
	ev = await _state_event(a, "generating", mark)
	check(not ev.is_empty() and (await _fetch(url_a)).get("status") == 404, "the phone's draft is taken back (its address answers 404)")
	n = a.act({"t": "portrait_answer", "job": job, "answer": "accept"})
	check((await a.wait_ack(n)).get("code") == "not_waiting" and PV.hub.portraits.job_of(_seat(0)).get("state") != "accepted",
		"a yes to the draft taken back saves nothing")
	ev = await _state_event(a, "ready", mark, 20000)
	dlg.panel.use_token()
	PV.hub.portraits.send_draft(_seat(0))
	ev = await _state_event(a, "review", mark)
	var url_b := str(ev.get("url", ""))
	var seen_b := _png((await _fetch(url_b))["body"])
	var mean_b := _mean_rgb(seen_b)
	check(url_b != url_a and mean_b.r > 0.6 and mean_b.g < 0.3 and _distance(mean_a, mean_b) > 0.5, "the phone now shows the new result (red, %s)" % str(mean_b))
	dlg.panel.discard_result()
	ev = await _state_event(a, "waiting", mark)
	check(not ev.is_empty() and (await _fetch(url_b)).get("status") == 404, "the DM discards it: taken back again")
	mark = a.got.size()
	dlg.panel.approve(true)
	dlg.panel.generate()
	ev = await _state_event(a, "ready", mark, 20000)
	dlg.panel.use_token()
	PV.hub.portraits.send_draft(_seat(0))
	ev = await _state_event(a, "review", mark)
	url_b = str(ev.get("url", ""))
	seen_b = _png((await _fetch(url_b))["body"])
	section("accept")
	mark = a.got.size()
	n = a.act({"t": "portrait_answer", "job": job, "answer": "accept"})
	check((await a.wait_ack(n)).get("ok") == true, "the player accepts")
	ev = await _state_event(a, "accepted", mark)
	var rec := CharacterStore.load_record(cid)["data"] as Dictionary
	var sprite := Coerce.to_str(rec.get("sprite"), "")
	check(not ev.is_empty() and sprite.begins_with("pc_") and FileAccess.file_exists(base.path_join("player_sprites").path_join(sprite)),
		"the token file is written: %s" % sprite)
	var saved := Image.load_from_file(base.path_join("player_sprites").path_join(sprite))
	check(saved != null and _distance(_mean_rgb(saved), _mean_rgb(seen_b)) < 0.05 and saved.get_size() == seen_b.get_size(),
		"...and it is the draft the player saw")
	check(FileAccess.file_exists(PortraitFiles.portrait_path(cid)) and rec["portrait"]["consent"]["via"] == "phone" and rec["portrait"]["consent"]["adult"] == true,
		"the portrait and the consent are in the character")
	check(creature.token_path.get_file() == sprite, "the creature on the table shows the new token")
	check(not FileAccess.file_exists(photo_file) and PV.hub.portraits.job_of(_seat(0)).is_empty() and PV.requests.waiting().is_empty(),
		"the photo is deleted and the request is done")
	await _frames(2)
	check(not is_instance_valid(dlg) or dlg.is_queued_for_deletion(), "the request card is gone")
	var me: Dictionary = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and str(m["character"]["sheet"].get("portrait", "")) != "", mark)
	check(not me.is_empty() and me["portrait"] == null, "the phone's sheet shows the accepted portrait")
	section("the player withdraws the consent for the accepted token")
	mark = a.got.size()
	n = a.act({"t": "portrait_answer", "answer": "remove"})
	check((await a.wait_ack(n)).get("ok") == true, "the phone withdraws the consent (Remove my AI token)")
	rec = CharacterStore.load_record(cid)["data"]
	check(str(rec["portrait"]["consent"].get("withdrawn_at", "")) != "" and PlayerProjection.portrait_file(rec) == "",
		"it counts at once: the consent is marked withdrawn, the portrait is no longer served")
	var removing := func(m: Dictionary) -> bool:
		return m.get("t") == "me" and m["portrait"] != null and m["portrait"]["state"] == "removing" and str(m["character"]["sheet"]["portrait"]) == ""
	me = await a.wait_for(removing, mark)
	check(not me.is_empty(), "the phone: \"%s\"" % (me["portrait"]["text"] if not me.is_empty() else ""))
	w = PV.requests.waiting()
	check(w.size() == 1 and w[0]["kind"] == "portrait_removal" and str(w[0]["text"]).ends_with("withdrew the consent: delete the AI token"),
		"the DM's list: %s" % str(w))
	var opened: Dictionary = PV.requests.approve(str(w[0]["id"]))
	await _frames(2)
	var pd: PortraitDialog = null
	for x in PV.get_children():
		if x is PortraitDialog:
			pd = x
	check(opened["ok"] and pd != null and pd.delete_dialog != null and pd.delete_dialog.visible and pd.delete_dialog.title.begins_with("The player withdrew"),
		"Delete… opens the character's AI token dialog with its delete confirmation")
	pd.delete_dialog.confirmed.emit()
	await _frames(3)
	rec = CharacterStore.load_record(cid)["data"]
	check(Coerce.to_str(rec.get("sprite"), "") != sprite and not FileAccess.file_exists(base.path_join("player_sprites").path_join(sprite))
		and creature.token_path.get_file() == Coerce.to_str(rec.get("sprite"), "") and PV.requests.waiting().is_empty(),
		"deleted: the character and its token show %s again; nothing waits" % Coerce.to_str(rec.get("sprite"), ""))
	me = await a.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "me" and m["portrait"] == null, mark)
	check(not me.is_empty(), "the phone hears it is done")
	n = a.act({"t": "portrait_answer", "answer": "remove"})
	check((await a.wait_ack(n)).get("code") == "not_waiting", "nothing left to remove")
	a.close()
	b.close()


func _test_withdraw_and_reject() -> void:
	section("withdraw and reject")
	var c := await _player(2)
	var job := "0e0e0e0e0e0e0e01"
	var mark: int = c.got.size()
	await _upload(c, job, _phone_photo())
	var n: int = c.act(_portrait_msg(job))
	await c.wait_ack(n)
	check(PV.hub.portraits.open(_seat(2)) == null or not (await _state_event(c, "waiting", mark)).is_empty(), "the card opens once the photo is checked")
	await _state_event(c, "waiting", mark)
	mark = c.got.size()
	PV.requests.approve("portrait:" + _seat(2))
	var dlg: Variant = PV.hub.portraits.job_of(_seat(2)).get("dialog")
	var t0 := Time.get_ticks_msec()
	while dlg.panel.blocker() != "" and Time.get_ticks_msec() - t0 < 8000:
		await process_frame
	dlg.panel.attest_check.button_pressed = true
	await _frames(2)
	var photo_file := PortraitJobs.photo_path(JOBS, dlg.panel.pipeline.job)
	check(FileAccess.file_exists(photo_file), "the DM confirmed: the photo is stored")
	PV.set_paused(true)
	n = c.act({"t": "upload", "job": "0e0e0e0e0e0e0eff", "seq": 0, "last": false, "data": "AAAA"})
	check((await c.wait_ack(n)).get("code") == "paused", "every phone paused: no uploads")
	n = c.act({"t": "portrait_answer", "job": job, "answer": "withdraw"})
	check((await c.wait_ack(n)).get("ok") == true, "the player withdraws, even while the phones are paused")
	PV.set_paused(false)
	var ev: Dictionary = await _state_event(c, "withdrawn", mark)
	await _frames(3)
	check(not ev.is_empty() and not FileAccess.file_exists(photo_file) and PV.requests.waiting().is_empty(), "the photo is deleted at once and the request is gone")
	check(str(PV.requests.messages()[-1]["text"]).contains("withdrew"), "the DM is told")
	PV.lock_seat(_seat(2), true)
	n = c.act({"t": "upload", "job": "0e0e0e0e0e0e0eff", "seq": 0, "last": false, "data": "AAAA"})
	check((await c.wait_ack(n)).get("code") == "locked", "a paused phone sends no photo")
	PV.lock_seat(_seat(2), false)
	job = "0e0e0e0e0e0e0e02"
	mark = c.got.size()
	await _upload(c, job, _phone_photo())
	n = c.act(_portrait_msg(job))
	await c.wait_ack(n)
	await _state_event(c, "waiting", mark)
	mark = c.got.size()
	var r: Dictionary = PV.requests.deny("portrait:" + _seat(2))
	ev = await _state_event(c, "rejected", mark)
	check(r["ok"] and str(ev.get("text", "")).contains("decided against") and PV.hub.portraits.job_of(_seat(2)).is_empty(), "the DM rejects: the phone hears it")
	check(PortraitJobs.list(JOBS).filter(func(x: Dictionary) -> bool: return bool(x.get("photo", false))).is_empty(), "no photo is left on disk")
	c.close()


## A model output with a red figure (the other result).
func _red_png_file() -> String:
	var p := sandbox_abs("phone_photo/model_output_red.png")
	if not FileAccess.file_exists(p):
		DirAccess.make_dir_recursive_absolute(p.get_base_dir())
		var red := Image.create(200, 300, false, Image.FORMAT_RGBA8)
		red.fill(Color(0.85, 0.1, 0.1))
		(Fx.composite(red, 512, PortraitPrompts.KEY_GREEN)["image"] as Image).save_png(p)
	return p


func _png(bytes: PackedByteArray) -> Image:
	var img := Image.new()
	img.load_png_from_buffer(bytes)
	return img


## The mean colour of the opaque pixels.
func _mean_rgb(img: Image) -> Color:
	var im := img.duplicate() as Image
	im.convert(Image.FORMAT_RGBA8)
	var sum := Vector3.ZERO
	var n := 0.0
	for y in range(0, im.get_height(), 4):
		for x in range(0, im.get_width(), 4):
			var px := im.get_pixel(x, y)
			if px.a > 0.5:
				sum += Vector3(px.r, px.g, px.b)
				n += 1.0
	return Color(sum.x / n, sum.y / n, sum.z / n) if n > 0.0 else Color.BLACK


func _distance(a: Color, b: Color) -> float:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)


func _png_file() -> String:
	var p := sandbox_abs("phone_photo/model_output.png")
	if not FileAccess.file_exists(p):
		DirAccess.make_dir_recursive_absolute(p.get_base_dir())
		(Fx.sticker(256, PortraitPrompts.KEY_GREEN, false)["image"] as Image).save_png(p)
	return p


func _fetch(path: String) -> Dictionary:
	var p := TcpProbe.new(self)
	await p.connect_to(PV.get_port())
	var r: Dictionary = await p.request("GET", path, {"Host": "127.0.0.1:%d" % PV.get_port()})
	p.close()
	return r
