class_name StandInPipeline
extends Node
## One encounter's AI stand-in map: the layout picture (the DM's own sketch, or a draft), the paid call after the DM
## approved its price (a stale approval is refused), the session budget, then the grid check on a worker: GridDetector on
## the picture, then the exact crop to the planned squares, or the crop and pad to grid lines the model drew. Never calls
## again by itself. Kept by the Campaign tab, so a call goes on when its dialog closes.

signal state_changed(state: StringName, message: String)
## A call ended: {ok, error, billed, cost_usd, index (the new result; -1 when none)}.
signal generated(result: Dictionary)
## The result under review is ready ([member current]); -1 when it could not be read.
signal reviewed(index: int)

const STATE_IDLE := &"idle"
const STATE_GENERATING := &"generating"
const STATE_CHECKING := &"checking"
const STATE_READY := &"ready"
const STATE_FAILED := &"failed"
const STATE_SAVING := &"saving"
const PRICE_TOLERANCE := 0.005
## The layout picture sent along: at most this many pixels on its long side, a fresh JPEG without EXIF.
const LAYOUT_MAX := 1536
const LAYOUT_QUALITY := 0.85
## The review's picture: the map scaled down to this long side.
const PREVIEW_MAX := 1600
const MIN_DESCRIPTION := 10

## Created as a child when not set before entering the tree.
var client: GeminiImageClient
var jobs_dir := StandInJobs.current_dir()
## The encounter the job is for (CampaignScanner.scan_encounter()).
var encounter: Dictionary = {}
var job: Dictionary = {}
## The live model list (refresh_models()); [] until it came.
var models: Array = []
var models_error := ""
## The layout picture as stored; null = none.
var layout: Image = null
## The result under review: {index, job (its job's id), info (its job entry), raw, check, use, image (the map), preview,
## cal, cols, rows, padded}; {} = none.
var current: Dictionary = {}
var last_error := ""

var _state: StringName = STATE_IDLE
var _busy := false
var _saving := false
var _review_serial := 0


func _ready() -> void:
	_ensure_client()
	StandInJobs.prune(jobs_dir)


func _exit_tree() -> void:
	if client != null:
		client.cancel()


func get_state() -> StringName:
	return _state


func is_busy() -> bool:
	return _busy


## "Use this map" is writing the map (accept()).
func is_saving() -> bool:
	return _saving


## The job of [param enc] with its drafts and inputs; refused while a call runs or a map is saved for another encounter.
func open_for(enc: Dictionary) -> Error:
	var path := String(enc.get("path", ""))
	var same := path == String(encounter.get("path", ""))
	if (_busy or _saving) and not same:
		return _refuse(ERR_BUSY, "An AI map for %s is being %s: wait for it." % [encounter.get("title", "another encounter"),
			"saved" if _saving else "made"])
	encounter = enc
	if same and not job.is_empty():
		return OK
	_drop_review() # a grid check still running is for the other encounter's picture
	job = StandInJobs.for_encounter(jobs_dir, path)
	current = {}
	layout = null
	var bytes := StandInJobs.load_layout(jobs_dir, job) if not job.is_empty() else PackedByteArray()
	if not bytes.is_empty():
		var img := Image.new()
		if img.load_jpg_from_buffer(bytes) == OK:
			layout = img
	return OK


func results() -> Array:
	return job.get("results", []) if job.get("results") is Array else []


## The inputs of the last call or dialog ({description, style, cols, rows, model, size}).
func inputs() -> Dictionary:
	return job.get("inputs", {}) if job.get("inputs") is Dictionary else {}


## Keeps [param p_inputs] with an existing job (nothing is written for an encounter without one).
func remember(p_inputs: Dictionary) -> void:
	if job.is_empty() or p_inputs == inputs():
		return
	job["inputs"] = p_inputs.duplicate(true)
	StandInJobs.save(jobs_dir, job)


func has_layout() -> bool:
	return layout != null and not layout_info().is_empty()


## {kind: "sketch" | "draft", own, from, result}; {} = none.
func layout_info() -> Dictionary:
	return job.get("layout", {}) if job.get("layout") is Dictionary else {}


## A photo of the DM's sketch (already upright) as the layout; a campaign map that must not go to Google is refused.
func set_sketch(img: Image, from_file: String = "") -> Error:
	if img == null or img.is_empty():
		return _refuse(ERR_INVALID_DATA, "No picture.")
	if from_file != "":
		var refusal := CampaignStore.upload_refusal(from_file)
		if refusal != "":
			return _refuse(ERR_UNAUTHORIZED, refusal)
	return _store_layout(img, {"kind": StandInPrompts.LAYOUT_SKETCH, "own": false, "from": from_file.get_file()})


## The DM's word that the sketch is theirs to send (a draft made here always is).
func confirm_own(on: bool) -> void:
	var info := layout_info()
	if info.is_empty() or bool(info.get("own", false)) == on:
		return
	info["own"] = on
	job["layout"] = info
	StandInJobs.save(jobs_dir, job)


## Result [param index] as the layout of the next call (to finish a draft at a higher size).
func use_result_as_layout(index: int) -> Error:
	var r := MediaFiles.load_image_file(StandInJobs.result_path(jobs_dir, job, index))
	if not r["ok"]:
		return _refuse(ERR_FILE_CANT_READ, "The picture could not be read: %s" % r["error"])
	return _store_layout(r["image"], {"kind": StandInPrompts.LAYOUT_DRAFT, "own": true, "result": index + 1})


func rotate_layout(clockwise: bool) -> Error:
	if not has_layout():
		return ERR_DOES_NOT_EXIST
	var img: Image = layout.duplicate()
	img.rotate_90(CLOCKWISE if clockwise else COUNTERCLOCKWISE)
	return _store_layout(img, layout_info())


func clear_layout() -> void:
	if not job.is_empty():
		StandInJobs.remove_layout(jobs_dir, job)
	layout = null


## The free model list: {ok, error, models}.
func refresh_models() -> Dictionary:
	_ensure_client()
	var r := await client.list_models()
	models = r.get("models", []) if r.get("ok", false) else []
	models_error = "" if r.get("ok", false) else String(r.get("error", ""))
	return r


func available_choices() -> Array[Dictionary]:
	return StandInCatalog.available(models)


## The price of the next call with the layout picture as it is now.
func estimate(model: String, size: String) -> float:
	return StandInCatalog.estimate_cost_usd(model, size, 1 if has_layout() else 0)


## The prompt [param req] ({description, style, cols, rows}) sends.
func prompt_for(req: Dictionary) -> String:
	var p := StandInGrid.plan(int(req.get("cols", 20)), int(req.get("rows", 20)))
	return StandInPrompts.build({"description": req.get("description", ""), "cols": p.cols, "rows": p.rows,
		"feet": feet_per_square(), "style": req.get("style", StandInPrompts.DEFAULT_STYLE),
		"layout": String(layout_info().get("kind", "")) if has_layout() else ""})


func feet_per_square() -> int:
	var data: Dictionary = encounter.get("data", {}) if encounter.get("data") is Dictionary else {}
	return maxi(1, Coerce.to_int(data.get("feet_per_square"), GridGeometry.FEET_PER_CELL))


## "" when [param req] ({description, style, cols, rows, model, size, confirmed_cost_usd}) may be sent now, else why not.
func check(req: Dictionary) -> String:
	if _busy:
		return "A map is being made."
	if _saving:
		return "The map is being saved."
	if encounter.is_empty():
		return "No encounter."
	var keep := CampaignStore.writable_error()
	if keep != "":
		return "The map could not be kept: " + keep
	if StandInPrompts.clean_description(String(req.get("description", ""))).length() < MIN_DESCRIPTION:
		return "Describe the place first (a sentence or two)."
	var model := String(req.get("model", ""))
	var size := String(req.get("size", ""))
	var bad := StandInCatalog.validate(model, size)
	if bad != "":
		return bad
	if has_layout() and not bool(layout_info().get("own", false)):
		return "Confirm that the sketch is yours to send: it goes to Google with the request."
	if models.is_empty():
		return "The model list has not arrived yet." if models_error == "" else models_error
	var v := GeminiImageClient.validate_model(model, models)
	if not v.ok:
		return String(v.error)
	var cost := estimate(model, size)
	if absf(float(req.get("confirmed_cost_usd", -1.0)) - cost) > PRICE_TOLERANCE:
		return "The cost (%s) was not confirmed." % PortraitCatalog.format_usd(cost)
	var b := PortraitBudget.problem(cost)
	if b != "":
		return b
	if not GeminiHttp.can_make_images():
		return GeminiHttp.NO_KEY_MESSAGE
	return ""


## Sends the paid request (generated follows, then reviewed); a refusal (last_error) sent nothing.
func start(req: Dictionary) -> Error:
	var why := check(req)
	if why != "":
		return _refuse(ERR_UNAUTHORIZED, why)
	if not _ensure_job():
		return _refuse(ERR_CANT_CREATE, StandInJobs.last_error)
	_busy = true
	_run(req.duplicate(true))
	return OK


func cancel() -> void:
	if client != null:
		client.cancel()


## Prepares result [param index] for review on a worker: the picture, GridDetector with the plan as its hint, the map for
## the default grid and a small copy to show. reviewed(index) follows (not while a map is saved).
func review(index: int) -> void:
	if _saving:
		return
	var path := StandInJobs.result_path(jobs_dir, job, index)
	_review_serial += 1
	var serial := _review_serial
	if path == "":
		current = {}
		if _state == STATE_CHECKING:
			_set_state(STATE_IDLE, "")
		reviewed.emit(-1)
		return
	var job_id := String(job.get("id", ""))
	var info: Dictionary = (results()[index] as Dictionary).duplicate(true)
	var cols := int(info.get("cols", 20))
	var rows := int(info.get("rows", 20))
	if not _busy:
		_set_state(STATE_CHECKING, "Checking the grid…")
	var work := func() -> Dictionary:
		var r := MediaFiles.load_image_file(path)
		if not r["ok"]:
			return {"error": str(r["error"])}
		var img: Image = r["image"]
		var det := GridDetector.detect(img, {"cols": cols, "rows": rows})
		var chk := StandInGrid.check(det, cols, rows, img.get_size())
		var m := StandInGrid.make_map(img, chk, cols, rows, String(chk["default"]))
		m["raw"] = img
		m["check"] = chk
		m["use"] = chk["default"]
		m["preview"] = _preview_of(m["image"])
		return m
	var res := await _async(work)
	if serial != _review_serial:
		return
	if res.is_empty() or res.has("error"):
		current = {}
		if not _busy:
			_set_state(STATE_FAILED, "The picture could not be read: %s" % res.get("error", "unknown error"))
		reviewed.emit(-1)
		return
	res["index"] = index
	res["job"] = job_id
	res["info"] = info
	current = res
	if not _busy:
		_set_state(STATE_READY, "")
	reviewed.emit(index)


## The grid the map keeps: StandInGrid.USE_PLAN (the squares asked for) or USE_DRAWN (lines in the picture).
func set_grid_use(use: String) -> void:
	if _saving or current.is_empty() or use == String(current.get("use", "")):
		return
	var info: Dictionary = current["info"]
	var m := StandInGrid.make_map(current["raw"], current["check"], int(info.get("cols", 20)), int(info.get("rows", 20)), use)
	for k: String in m:
		current[k] = m[k]
	current["use"] = use
	current["preview"] = _preview_of(m["image"])


## Saves the map under review into the encounter; [param code]: the campaign's code for the file name; [param replace]:
## instead of the encounter's map (StandInMaps.save). {ok, error, file, path, main, replaced, cal, use}. The grid choice,
## Discard and other encounters wait until it is written.
func accept(code: String, replace: bool = false) -> Dictionary:
	var why := _accept_refusal()
	if why != "":
		return {"ok": false, "error": why}
	var enc := encounter
	var rec := job
	var info: Dictionary = (current["info"] as Dictionary).duplicate(true)
	var img: Image = current["image"]
	var cal: Dictionary = (current["cal"] as Dictionary).duplicate(true)
	var use := String(current.get("use", ""))
	_saving = true
	_set_state(STATE_SAVING, "Saving the map…")
	var jpeg: PackedByteArray = (await _async(func() -> Dictionary: return {"jpeg": StandInMaps.encode(img)})).get("jpeg", PackedByteArray())
	var res := StandInMaps.save(enc, jpeg, cal, {"prompt": info.get("prompt", ""), "model": info.get("model", ""),
		"size": info.get("size", ""), "aspect": info.get("aspect", ""), "layout": info.get("layout", ""),
		"cost_usd": info.get("cost_usd", 0.0)}, code, replace)
	if res.get("ok", false):
		var done: Array = rec.get("accepted", []) if rec.get("accepted") is Array else []
		done.append({"result": String(info.get("file", "")), "file": res["file"], "at": StandInJobs.now_iso()})
		rec["accepted"] = done
		StandInJobs.save(jobs_dir, rec)
		var dir := CampaignScanner.campaign_dir_of(String(enc.get("path", "")))
		if dir != "": # the next map of this dialog is a variant
			encounter = CampaignScanner.scan_encounter(dir, String(enc.get("chapter", "")), String(enc.get("folder", "")), {})
	res["cal"] = cal
	res["use"] = use
	_saving = false
	_set_state(STATE_READY, "")
	return res


## The map file result [param index] was saved as ("" = not saved).
func saved_as(index: int) -> String:
	if index < 0 or index >= results().size():
		return ""
	var file := String((results()[index] as Dictionary).get("file", ""))
	for a: Variant in (job.get("accepted", []) if job.get("accepted") is Array else []):
		if a is Dictionary and String((a as Dictionary).get("result", "")) == file:
			return String((a as Dictionary).get("file", ""))
	return ""


## Removes result [param index] (its picture and entry); not while a map is saved.
func discard_result(index: int) -> void:
	if job.is_empty() or _saving:
		return
	_drop_review() # it may be checking a picture whose index moves now
	StandInJobs.remove_result(jobs_dir, job, index)
	if not current.is_empty():
		var i := int(current["index"])
		if i == index:
			current = {}
		elif i > index:
			current["index"] = i - 1


func _run(req: Dictionary) -> void:
	var model := String(req["model"])
	var size := String(req["size"])
	var p := StandInGrid.plan(int(req.get("cols", 20)), int(req.get("rows", 20)))
	var kind := String(layout_info().get("kind", "")) if has_layout() else ""
	var prompt := prompt_for(req)
	var images: Array = []
	if kind != "":
		images.append({"mime": "image/jpeg", "data": StandInJobs.load_layout(jobs_dir, job)})
	var estimate_usd := estimate(model, size)
	job["inputs"] = {"description": req.get("description", ""), "style": req.get("style", StandInPrompts.DEFAULT_STYLE),
		"cols": int(req.get("cols", p.cols)), "rows": int(req.get("rows", p.rows)), "model": model, "size": size}
	_set_state(STATE_GENERATING, "Asking %s for the map (about %s)…" % [PortraitCatalog.label(model), PortraitCatalog.format_usd(estimate_usd)])
	var r := await client.generate(model, prompt, images, size, String(p.aspect))
	var actual := StandInCatalog.actual_cost_usd(model, r.get("usage", {}))
	var billed := String(r.get("billed", "no"))
	var cost := actual if actual >= 0.0 else (estimate_usd if billed != "no" else 0.0)
	PortraitBudget.add(cost)
	job["spent_usd"] = float(job.get("spent_usd", 0.0)) + cost
	var entry := {"model": model, "size": size, "aspect": p.aspect, "cols": p.cols, "rows": p.rows, "layout": kind,
		"prompt": prompt, "estimate_usd": estimate_usd, "cost_usd": cost, "billed": billed,
		"finish_reason": r.get("finish_reason", ""), "usage": r.get("usage", {})}
	var out := {"ok": false, "error": String(r.get("error", "")), "billed": billed, "cost_usd": cost, "index": -1}
	if not r.get("ok", false):
		var calls: Array = job.get("failed_calls", []) if job.get("failed_calls") is Array else []
		entry["error"] = out["error"]
		entry["at"] = StandInJobs.now_iso()
		calls.append(entry)
		job["failed_calls"] = calls
		StandInJobs.save(jobs_dir, job)
		_finish(out, STATE_FAILED)
		return
	if StandInJobs.add_result(jobs_dir, job, r["image"], String(r["mime"]), entry) == "":
		out["error"] = "The picture Google sent could not be saved: %s" % StandInJobs.last_error
		_finish(out, STATE_FAILED)
		return
	out["ok"] = true
	out["index"] = results().size() - 1
	var run_job := String(job.get("id", ""))
	_finish(out, STATE_CHECKING)
	if String(job.get("id", "")) == run_job: # not when a listener opened another encounter
		review(int(out["index"]))


func _finish(out: Dictionary, state: StringName) -> void:
	_busy = false
	last_error = String(out.get("error", ""))
	_set_state(state, last_error if state == STATE_FAILED else ("Checking the grid…" if state == STATE_CHECKING else ""))
	generated.emit(out)


func _store_layout(img: Image, info: Dictionary) -> Error:
	if not _ensure_job():
		return _refuse(ERR_CANT_CREATE, StandInJobs.last_error)
	var norm: Image = img.duplicate()
	if norm.is_compressed():
		norm.decompress()
	if norm.detect_alpha() != Image.ALPHA_NONE:
		norm = _on_paper(norm)
	var k := minf(1.0, float(LAYOUT_MAX) / maxi(norm.get_width(), norm.get_height()))
	if k < 1.0:
		norm.resize(maxi(1, roundi(norm.get_width() * k)), maxi(1, roundi(norm.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	if norm.get_format() != Image.FORMAT_RGB8:
		norm.convert(Image.FORMAT_RGB8)
	var err := StandInJobs.store_layout(jobs_dir, job, norm.save_jpg_to_buffer(LAYOUT_QUALITY), info)
	if err != OK:
		return _refuse(err, StandInJobs.last_error)
	layout = norm
	return OK


func _accept_refusal() -> String:
	if current.is_empty():
		return "No map to save."
	if _busy:
		return "A map is being made."
	if _saving:
		return "The map is being saved."
	if _state == STATE_CHECKING:
		return "The grid check is still running."
	if String(current.get("job", "")) != String(job.get("id", "")):
		return "That picture belongs to another encounter."
	return ""


## A grid check still running is dropped: its picture or index is out of date.
func _drop_review() -> void:
	_review_serial += 1
	if _state == STATE_CHECKING:
		_set_state(STATE_IDLE, "")


func _ensure_job() -> bool:
	if job.is_empty():
		job = StandInJobs.create(jobs_dir, String(encounter.get("path", "")), String(encounter.get("title", "")))
	return not job.is_empty()


## A drawing app's transparent background is white paper (converted as it is, it turns black).
static func _on_paper(img: Image) -> Image:
	var src: Image = img.duplicate()
	src.convert(Image.FORMAT_RGBA8)
	var paper := Image.create(src.get_width(), src.get_height(), false, Image.FORMAT_RGBA8)
	paper.fill(Color.WHITE)
	paper.blend_rect(src, Rect2i(Vector2i.ZERO, src.get_size()), Vector2i.ZERO)
	return paper


static func _preview_of(img: Image) -> Image:
	var small: Image = img.duplicate()
	var k := minf(1.0, float(PREVIEW_MAX) / maxi(small.get_width(), small.get_height()))
	if k < 1.0:
		small.resize(maxi(1, roundi(small.get_width() * k)), maxi(1, roundi(small.get_height() * k)), Image.INTERPOLATE_BILINEAR)
	return small


func _async(work: Callable) -> Dictionary:
	var media := MediaService.get_instance()
	if media == null or not is_inside_tree():
		return work.call()
	var box := {"done": false, "result": {}}
	media.run_async(work, func(res: Variant) -> void:
		box["result"] = res if res is Dictionary else {"error": "The picture could not be read."}
		box["done"] = true)
	while not box["done"] and is_inside_tree():
		await get_tree().process_frame
	return box["result"]


func _ensure_client() -> void:
	if client == null:
		client = GeminiImageClient.new()
		client.name = "GeminiImageClient"
	client.images_required = false
	if client.get_parent() == null and is_inside_tree():
		add_child(client)


func _set_state(s: StringName, message: String) -> void:
	_state = s
	state_changed.emit(s, message)


func _refuse(code: Error, why: String) -> Error:
	last_error = why
	return code
