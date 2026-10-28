class_name PortraitPipeline
extends Node
## One AI token job: the consent gate, the photo (kept in the job), the paid call after the DM confirmed its price (a
## stale confirmation is refused, ROADMAP §7), the session budget, then local keying (free, repeatable) and the token as
## TokenArt draws it. Never calls again by itself: every call is the DM's click (decision D12).

signal state_changed(state: StringName, message: String)
## {ok, error, billed, cost_usd, warning}; on success raw, keyed and previews are set.
signal generated(result: Dictionary)
## After a re-key: {ok, error, warning}.
signal keyed_changed(result: Dictionary)

const STATE_IDLE := &"idle"
const STATE_GENERATING := &"generating"
const STATE_KEYING := &"keying"
const STATE_READY := &"ready"
const STATE_FAILED := &"failed"
const PRICE_TOLERANCE := 0.005

## Created as a child when not set before entering the tree.
var client: GeminiImageClient
var jobs_dir := PortraitJobs.current_dir()
var job: Dictionary = {}
## The live model list (refresh_models()); [] until it came.
var models: Array = []
var models_error := ""
## The photo as stored (downscaled, re-encoded).
var photo: Image = null
## The model's last image, the same without its background, and the token in each outline mode.
var raw: Image = null
var keyed: Image = null
var previews: Dictionary = {}
## The job's entry of the image under review: {file, model, size, style, cost_usd, …}.
var result_info: Dictionary = {}
var key_params := PortraitKeyer.default_params()
## Callable() -> String: why a token made now could not be kept ("" = it could); checked before every paid call.
var save_check: Callable = Callable()
var last_error := ""
var last_result: Dictionary = {}

var _state: StringName = STATE_IDLE
var _busy := false


func _ready() -> void:
	_ensure_client()
	PortraitJobs.prune(jobs_dir)


func _exit_tree() -> void:
	if client != null:
		client.cancel()


func get_state() -> StringName:
	return _state


func is_busy() -> bool:
	return _busy


## A new job for an accepted consent screen; refused without the DM's 18+ attestation (decision D7). A job still open is
## discarded first.
func begin(consent: Dictionary, choices: Dictionary = {}) -> Error:
	var why := PortraitConsent.problem(consent)
	if why != "":
		return _refuse(ERR_UNAUTHORIZED, why)
	if not job.is_empty():
		discard()
	job = PortraitJobs.create(jobs_dir, consent, choices)
	if job.is_empty():
		return _refuse(ERR_CANT_CREATE, PortraitJobs.last_error)
	_set_state(STATE_IDLE, "")
	return OK


func has_consent() -> bool:
	return not job.is_empty() and PortraitConsent.is_valid(job.get("consent"))


## Stores [param img] as the job's photo (at most 1024 px, a fresh JPEG); [param square]: crop a webcam frame's middle.
func set_photo(img: Image, square: bool = false) -> Error:
	if not has_consent():
		return _refuse(ERR_UNAUTHORIZED, "The player's consent comes before the photo.")
	if img == null or img.is_empty():
		return _refuse(ERR_INVALID_DATA, "No photo.")
	if bool(job.get("photo", false)):
		PortraitJobs.delete_photo(jobs_dir, job, "replaced")
	var norm := PhotoCapture.normalize(img, square)
	var err := PortraitJobs.store_photo(jobs_dir, job, PhotoCapture.encode_jpeg(norm))
	if err != OK:
		return _refuse(err, PortraitJobs.last_error)
	photo = norm
	return OK


func has_photo() -> bool:
	return not job.is_empty() and bool(job.get("photo", false)) and FileAccess.file_exists(PortraitJobs.photo_path(jobs_dir, job))


## The free model list: {ok, error, models}.
func refresh_models() -> Dictionary:
	_ensure_client()
	var r := await client.list_models()
	models = r.get("models", []) if r.get("ok", false) else []
	models_error = "" if r.get("ok", false) else String(r.get("error", ""))
	return r


func available_models() -> Array[String]:
	return PortraitCatalog.available(models)


## "" when [param req] ({model, size, confirmed_cost_usd, choices}) may be sent now, else why not.
func check(req: Dictionary) -> String:
	if _busy:
		return "A token is being made."
	if save_check.is_valid():
		var keep := String(save_check.call())
		if keep != "":
			return keep
	if job.is_empty():
		return "The player's consent comes first."
	var c := PortraitConsent.problem(job.get("consent"))
	if c != "":
		return c
	if not has_photo():
		return "Take or choose a photo first."
	var model := String(req.get("model", ""))
	var size := String(req.get("size", PortraitCatalog.DEFAULT_SIZE))
	var bad := PortraitCatalog.validate_request(model, size)
	if bad != "":
		return bad
	if models.is_empty():
		return "The model list has not arrived yet." if models_error == "" else models_error
	var v := GeminiImageClient.validate_model(model, models)
	if not v.ok:
		return String(v.error)
	var cost := PortraitCatalog.estimate_cost_usd(model, size)
	if absf(float(req.get("confirmed_cost_usd", -1.0)) - cost) > PRICE_TOLERANCE:
		return "The cost (%s) was not confirmed." % PortraitCatalog.format_usd(cost)
	var b := PortraitBudget.problem(cost)
	if b != "":
		return b
	if not GeminiHttp.can_make_images():
		return GeminiHttp.NO_KEY_MESSAGE
	return ""


## Sends the paid request (generated follows); a refusal (last_error) sent nothing.
func start(req: Dictionary) -> Error:
	var why := check(req)
	if why != "":
		return _refuse(ERR_UNAUTHORIZED, why)
	_busy = true
	_run(req.duplicate(true))
	return OK


func cancel() -> void:
	if client != null:
		client.cancel()


## Keys the last image again with [param params] (free); keyed_changed follows.
func rekey(params: Dictionary) -> void:
	if raw == null:
		return
	key_params = params.duplicate()
	_set_state(STATE_KEYING, "Removing the background…")
	var r := await _key_async(raw, key_params)
	_apply_key(r)
	_set_state(STATE_READY if keyed != null else STATE_FAILED, String(r.get("error", "")))
	keyed_changed.emit({"ok": keyed != null, "error": String(r.get("error", "")), "warning": String(r.get("warning", ""))})


## The token file's image: the keyed figure trimmed and squared by TokenArt with its rim kept (at most 512 px).
func token_image() -> Image:
	return TokenArt.process_image(keyed, TokenArt.OUTLINE_ORIGINAL)["image"] if keyed != null else null


## The figure at full size for _characters/<id>/portrait.png.
func portrait_image() -> Image:
	if keyed == null:
		return null
	var used := keyed.get_used_rect()
	return keyed.get_region(used) if used.size.x > 0 else keyed.duplicate()


## The token is in the character's files now: the photo and every result go (decision D14).
func finish_accept() -> void:
	if job.is_empty():
		return
	PortraitJobs.delete_photo(jobs_dir, job, "accepted")
	PortraitJobs.delete_results(jobs_dir, job)
	job["state"] = "accepted"
	PortraitJobs.save(jobs_dir, job)


## Rejected or withdrawn: the whole job (photo and results) is deleted.
func discard(why: String = "discarded") -> void:
	if job.is_empty():
		return
	cancel()
	PortraitJobs.delete_photo(jobs_dir, job, why)
	PortraitJobs.discard(jobs_dir, job)
	job = {}
	photo = null
	clear_result()
	_busy = false
	_set_state(STATE_IDLE, "")


## The image under review is set aside (its file stays in the job until accept or discard).
func clear_result() -> void:
	raw = null
	keyed = null
	previews = {}
	result_info = {}


func _run(req: Dictionary) -> void:
	var model := String(req["model"])
	var size := String(req.get("size", PortraitCatalog.DEFAULT_SIZE))
	var estimate := PortraitCatalog.estimate_cost_usd(model, size)
	var choices: Dictionary = req.get("choices", job.get("choices", {}))
	job["choices"] = choices.duplicate(true)
	var prompt := PortraitPrompts.build(choices)
	var jpeg := PortraitJobs.load_photo(jobs_dir, job)
	_set_state(STATE_GENERATING, "Asking %s for the token (about %s)…" % [PortraitCatalog.label(model), PortraitCatalog.format_usd(estimate)])
	var r := await client.generate(model, prompt, [{"mime": "image/jpeg", "data": jpeg}], size)
	var actual := PortraitCatalog.actual_cost_usd(model, r.get("usage", {}))
	var billed := String(r.get("billed", "no"))
	var cost := actual if actual >= 0.0 else (estimate if billed != "no" else 0.0)
	PortraitBudget.add(cost)
	job["spent_usd"] = float(job.get("spent_usd", 0.0)) + cost
	var entry := {"model": model, "size": size, "style": String(choices.get("style", PortraitPrompts.DEFAULT_STYLE)),
		"estimate_usd": estimate, "cost_usd": cost, "billed": billed, "finish_reason": r.get("finish_reason", ""),
		"usage": r.get("usage", {}), "error": String(r.get("error", ""))}
	var out := {"ok": false, "error": String(r.get("error", "")), "billed": billed, "cost_usd": cost, "warning": ""}
	if not r.get("ok", false):
		var calls: Array = job.get("failed_calls", []) if job.get("failed_calls") is Array else []
		entry["at"] = PortraitJobs.now_iso()
		calls.append(entry)
		job["failed_calls"] = calls
		PortraitJobs.save(jobs_dir, job)
		_finish(out, STATE_FAILED)
		return
	var bytes: PackedByteArray = r["image"]
	var path := PortraitJobs.add_result(jobs_dir, job, bytes, String(r["mime"]), entry)
	var img := Image.new()
	var err := img.load_png_from_buffer(bytes) if r["mime"] == "image/png" else img.load_jpg_from_buffer(bytes)
	if err != OK or path == "":
		out["error"] = "The image Google sent could not be read or saved."
		_finish(out, STATE_FAILED)
		return
	raw = img
	var results: Array = job["results"] if job.get("results") is Array and not (job["results"] as Array).is_empty() else [entry]
	result_info = (results[-1] as Dictionary).duplicate(true)
	_set_state(STATE_KEYING, "Removing the background…")
	var k := await _key_async(raw, key_params)
	_apply_key(k)
	out["ok"] = keyed != null
	out["error"] = String(k.get("error", ""))
	out["warning"] = String(k.get("warning", ""))
	_finish(out, STATE_READY if keyed != null else STATE_FAILED)


func _finish(out: Dictionary, state: StringName) -> void:
	_busy = false
	last_result = out
	last_error = String(out.get("error", ""))
	_set_state(state, last_error)
	generated.emit(out)


func _apply_key(r: Dictionary) -> void:
	if r.get("ok", false):
		keyed = r["image"]
		previews = r.get("previews", {})
	else:
		keyed = null
		previews = {}


## The keyer and TokenArt's three outline modes on a worker thread.
func _key_async(img: Image, params: Dictionary) -> Dictionary:
	var work := func() -> Dictionary:
		var k := PortraitKeyer.key_out(img, params)
		if k.get("ok", false):
			var pv := {}
			for mode in TokenArt.OUTLINE_MODES:
				pv[mode] = TokenArt.process_image(k["image"], mode)["image"]
			k["previews"] = pv
		return k
	var media := MediaService.get_instance()
	if media == null or not is_inside_tree():
		return work.call()
	var box := {"done": false, "result": {}}
	media.run_async(work, func(res: Variant) -> void:
		box["result"] = res if res is Dictionary else {"ok": false, "error": "The background could not be removed."}
		box["done"] = true)
	while not box["done"] and is_inside_tree():
		await get_tree().process_frame
	return box["result"]


func _ensure_client() -> void:
	if client == null:
		client = GeminiImageClient.new()
		client.name = "GeminiImageClient"
	if client.get_parent() == null and is_inside_tree():
		add_child(client)


func _set_state(s: StringName, message: String) -> void:
	_state = s
	state_changed.emit(s, message)


func _refuse(code: Error, why: String) -> Error:
	last_error = why
	return code
