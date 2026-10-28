class_name VeoPipeline
extends Node
## Still map -> Veo clip -> animated map in the library: preparing, submitting (billed), generating, downloading,
## drift check, post-processing, importing, Theora seeding (see docs/MEDIA.md). Nothing is submitted without the
## confirmed cost; import_video() runs the free part on a clip made elsewhere. Signals are emitted only after
## start() / import_video() / resume() return.

signal stage_changed(stage: StringName, message: String)
signal progress_changed(overall: float, message: String)
signal finished(result: Dictionary)   ## {ok, stage, job_id, map_path, poster_path, error, advice, drift, warnings}

const STAGE_IDLE := &"idle"
const STAGE_PREPARING := &"preparing"
const STAGE_SUBMITTING := &"submitting"
const STAGE_QUEUED := &"queued"
const STAGE_GENERATING := &"generating"
const STAGE_DOWNLOADING := &"downloading"
const STAGE_CHECKING := &"checking"
const STAGE_PROCESSING := &"processing"
const STAGE_IMPORTING := &"importing"
const STAGE_SEEDING := &"seeding"
const STAGE_DONE := &"done"
const STAGE_FAILED := &"failed"
const STAGE_CANCELLED := &"cancelled"
const STAGE_REJECTED := &"rejected"

const DEFAULT_JOBS_DIR := VeoJobs.DEFAULT_DIR
const FFMPEG_STALL_MS := 120000
const PROGRESS := {                      ## stage -> [start, end] of the overall progress bar
	STAGE_PREPARING: [0.0, 0.05], STAGE_SUBMITTING: [0.05, 0.08], STAGE_QUEUED: [0.08, 0.1],
	STAGE_GENERATING: [0.1, 0.6], STAGE_DOWNLOADING: [0.6, 0.68], STAGE_CHECKING: [0.68, 0.72],
	STAGE_PROCESSING: [0.72, 0.88], STAGE_IMPORTING: [0.88, 0.9], STAGE_SEEDING: [0.9, 1.0],
}
const PROGRESS_LOCAL := {                ## the same for a clip imported from disk (no generation)
	STAGE_PREPARING: [0.0, 0.05], STAGE_CHECKING: [0.05, 0.2], STAGE_PROCESSING: [0.2, 0.8],
	STAGE_IMPORTING: [0.8, 0.85], STAGE_SEEDING: [0.85, 1.0],
}
const KIND_VEO := "veo"
const KIND_LOCAL := "local"
const LOCAL_EXTENSIONS: Array[String] = ["mp4", "m4v", "mov", "webm", "mkv", "avi", "ogv"]

var client: VeoClient                    ## created as a child when not set before start()
var media: MediaService                  ## default: the Media autoload
var jobs_dir := DEFAULT_JOBS_DIR
var living_cache_dir := LivingMapAnalyzer.DEFAULT_CACHE_DIR
var ffmpeg_path := "ffmpeg"
var drift_threshold_cells := VeoDrift.DEFAULT_THRESHOLD_CELLS
var fade_s := 1.0                        ## crossfade length of the loop
var crf := 18
var fps := 24
var project_root := ""                   ## "" = res://..; tests use a sandbox

var _job := {}
var _stage: StringName = STAGE_IDLE
var _busy := false
var _cancelled := false
var _proc: MediaProcess
var _tools := {}
var _gen_timer: Timer
var _gen_started := 0.0
var _last_error := ""
var _progress_map := PROGRESS
var _seed_wait: _Wait            # the seeding stage's wait on Media (cancel() releases it)
var _temp_conns: Array = []   # [Signal, Callable] connected to objects that outlive this node


class _Wait:
	extends RefCounted
	signal finished
	var done := false
	var result: Variant

	func finish(r: Variant) -> void:
		if done:
			return
		done = true
		result = r
		finished.emit()


func _ready() -> void:
	_ensure_client()
	_gen_timer = Timer.new()
	_gen_timer.wait_time = 1.0
	_gen_timer.timeout.connect(_on_gen_tick)
	add_child(_gen_timer)


func _exit_tree() -> void:
	if _proc:
		_proc.kill()
		_proc = null
	for pair in _temp_conns:   # lambdas connected to the Media autoload, which outlives this node
		var sig: Signal = pair[0]
		if sig.is_connected(pair[1]):
			sig.disconnect(pair[1])
	_temp_conns.clear()


func is_busy() -> bool:
	return _busy


func get_stage() -> StringName:
	return _stage


func get_job() -> Dictionary:
	return _job.duplicate(true)


func get_last_error() -> String:
	return _last_error


## Created on first use; the pipeline must be in the tree to use it.
func get_client() -> VeoClient:
	_ensure_client()
	return client


## req: {map_path, cols, rows (0 = resolve like the launcher), category_dir, model, resolution, duration_s, prompt,
## prompt_source := "auto", hybrid := true, loop := true, confirmed_cost_usd}. A refusal (get_last_error()) sent nothing.
func start(req: Dictionary) -> Error:
	var common := _common_request(req)
	if not common.ok:
		var code: Error = common.code
		return code
	var private_map := CampaignStore.upload_refusal(String(common.map_path))
	if private_map != "":
		return _refuse(ERR_UNAUTHORIZED, private_map)
	var model := String(req.get("model", ""))
	var res := String(req.get("resolution", VeoCatalog.DEFAULT_RESOLUTION))
	var secs := int(req.get("duration_s", VeoCatalog.DEFAULT_DURATION))
	var bad := VeoCatalog.validate_request(model, res, secs)
	if bad != "":
		return _refuse(ERR_INVALID_PARAMETER, bad)
	var prompt := String(req.get("prompt", "")).strip_edges()
	if prompt == "":
		return _refuse(ERR_INVALID_PARAMETER, "The prompt is empty.")
	var cost := VeoCatalog.estimate_cost_usd(model, res, secs)
	if absf(float(req.get("confirmed_cost_usd", -1.0)) - cost) > 0.005:
		return _refuse(ERR_UNAUTHORIZED, "The cost (%s) was not confirmed." % VeoCatalog.format_usd(cost))
	if not VeoClient.has_api_key():
		return _refuse(ERR_UNAUTHORIZED, VeoClient.NO_VEO_KEY_MESSAGE)
	_job = _new_job(KIND_VEO, common, req)
	_job.merge({"model": model, "resolution": res, "duration_s": secs, "prompt": prompt,
		"prompt_source": String(req.get("prompt_source", "auto")), "cost_usd": cost, "operation": ""}, true)
	var err := _create_job_dir()
	if err != OK:
		return err
	_progress_map = PROGRESS
	_begin()
	_run_new()
	return OK


## V1's "Import generated video…": a clip made elsewhere becomes the animated version of map_path, with the whole
## frame as the map. Free. req: {video_path, map_path, cols, rows, category_dir, hybrid := true, loop := true}.
func import_video(req: Dictionary) -> Error:
	var common := _common_request(req)
	if not common.ok:
		var code: Error = common.code
		return code
	var video := MediaFiles.normalize_path(String(req.get("video_path", "")))
	var sniff := MediaFiles.sniff(video)
	if sniff.kind == MediaFiles.KIND_MISSING:
		return _refuse(ERR_FILE_NOT_FOUND, "Video file not found: %s" % video)
	if not sniff.kind in [MediaFiles.KIND_VIDEO, MediaFiles.KIND_OGV]:
		return _refuse(ERR_INVALID_PARAMETER, "'%s' is not a video file (mp4, webm, mov, mkv, avi or ogv)." % video.get_file())
	_job = _new_job(KIND_LOCAL, common, req)
	_job.merge({"video_path": video, "video_file": video.get_file(), "cost_usd": 0.0, "prompt": "",
		"prompt_source": "external"}, true)
	var err := _create_job_dir()
	if err != OK:
		return err
	_progress_map = PROGRESS_LOCAL
	_begin()
	_run_import()
	return OK


## Shared by start() and import_video(): {ok, code, map_path, category, cols, rows}.
func _common_request(req: Dictionary) -> Dictionary:
	var bad := {"ok": false, "code": FAILED}
	if not is_inside_tree():
		bad.code = _refuse(ERR_UNCONFIGURED, "The pipeline must be inside the scene tree.")
		return bad
	if _busy:
		bad.code = _refuse(ERR_BUSY, "A generation is already running.")
		return bad
	var map_path := MediaFiles.normalize_path(String(req.get("map_path", "")))
	var sniff := MediaFiles.sniff(map_path)
	if sniff.kind == MediaFiles.KIND_MISSING:
		bad.code = _refuse(ERR_FILE_NOT_FOUND, "Map file not found: %s" % map_path)
		return bad
	if sniff.kind != MediaFiles.KIND_IMAGE:
		bad.code = _refuse(ERR_INVALID_PARAMETER, "Veo animates still images; '%s' is not one." % map_path.get_file())
		return bad
	var category := MediaFiles.normalize_path(String(req.get("category_dir", "")))
	if category == "":
		category = map_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(category):
		bad.code = _refuse(ERR_FILE_NOT_FOUND, "Category folder not found: %s" % category)
		return bad
	var cols := clampi(int(req.get("cols", 0)), 0, 200)
	var rows := clampi(int(req.get("rows", 0)), 0, 200)
	if cols <= 0:
		var g := AdventureConfigPatch.resolve_grid(AdventureConfigPatch.adventure_dir_for(map_path, project_root), map_path.get_file())
		cols = g.x
		rows = g.y if rows <= 0 else rows
	return {"ok": true, "code": OK, "map_path": map_path, "category": category, "cols": cols, "rows": rows}


func _new_job(kind: String, common: Dictionary, req: Dictionary) -> Dictionary:
	var map_path: String = common.map_path
	return {"version": VeoJobs.VERSION, "id": VeoJobs.new_id(map_path), "kind": kind, "state": "new",
		"created_unix": Time.get_unix_time_from_system(), "map_path": map_path, "map_file": map_path.get_file(),
		"category_dir": common.category, "adventure_dir": AdventureConfigPatch.adventure_dir_for(map_path, project_root),
		"cols": int(common.cols), "rows": int(common.rows), "hybrid": bool(req.get("hybrid", true)),
		"loop": bool(req.get("loop", true)), "warnings": []}


func _create_job_dir() -> Error:
	var err := DirAccess.make_dir_recursive_absolute(_job_dir())
	if err != OK:
		return _refuse(err, "Could not create the job folder %s (%s)." % [_job_dir(), error_string(err)])
	VeoJobs.prune(jobs_dir)
	_save_job()
	return OK


## Continues an interrupted job (VeoJobs.is_resumable); [param accept_drift] imports a clip the drift gate rejected.
func resume(job_id: String, accept_drift: bool = false) -> Error:
	if not is_inside_tree():
		return _refuse(ERR_UNCONFIGURED, "The pipeline must be inside the scene tree.")
	if _busy:
		return _refuse(ERR_BUSY, "A generation is already running.")
	var rec := VeoJobs.load_job(jobs_dir, job_id)
	if rec.is_empty():
		return _refuse(ERR_FILE_NOT_FOUND, "That generation is no longer on disk.")
	if String(rec.get("state", "")) in ["new", "prepared", "submitting"]: # the frame was not sent yet
		var private_map := CampaignStore.upload_refusal(String(rec.get("map_path", "")))
		if private_map != "":
			return _refuse(ERR_UNAUTHORIZED, private_map)
	if not VeoJobs.is_resumable(rec):
		return _refuse(ERR_UNAVAILABLE, "That generation cannot be resumed (%s)." % rec.get("state", "?"))
	if String(rec.get("state", "")) in ["new", "prepared", "submitting", "submitted"] and not VeoClient.has_api_key():
		return _refuse(ERR_UNAUTHORIZED, VeoClient.NO_VEO_KEY_MESSAGE)
	_job = rec
	if accept_drift:
		_job["accept_drift"] = true
	_progress_map = PROGRESS_LOCAL if String(_job.get("kind", KIND_VEO)) == KIND_LOCAL else PROGRESS
	_begin()
	_run_resume()
	return OK


## A submitted generation keeps running (and is billed) at Google; the job stays resumable for 2 days. While
## seeding, the map is already in the library: the conversion is left to the tabletop and the job finishes as imported.
func cancel() -> void:
	if not _busy:
		return
	_cancelled = true
	if client:
		client.cancel()
	if _proc:
		_proc.kill()
	if _seed_wait and not _seed_wait.done:
		_get_media().abandon(MediaFiles.normalize_path(String(_job.get("result_map", ""))))
		_seed_wait.finish({"ok": false, "error": "stopped by the DM"})


## Cached: {ok, error, h264: "libx264"|"libopenh264"}.
func check_tools() -> Dictionary:
	if not _tools.is_empty():
		return _tools
	var enc := await _run_ffmpeg(PackedStringArray(["-hide_banner", "-encoders"]), 0.0, "list the encoders of", 0.0, 0.0)
	var fil := await _run_ffmpeg(PackedStringArray(["-hide_banner", "-filters"]), 0.0, "list the filters of", 0.0, 0.0)
	if not enc.ok or not fil.ok:
		return {"ok": false, "error": "ffmpeg was not found ('%s'). Install ffmpeg (with libx264 and libtheora): the video from Veo has to be converted before the tabletop can use it." % ffmpeg_path}
	var caps := VeoEncode.parse_capabilities(String(enc.out), String(fil.out))
	if caps.ok:
		_tools = caps
	return caps


func _run_new() -> void:
	await get_tree().process_frame
	_set_stage(STAGE_PREPARING, "Checking ffmpeg and the model…", 0.0)
	var tools := await check_tools()
	if _stop_if_cancelled():
		return
	if not tools.ok:
		_fail(tools.error)
		return
	var lm := await client.list_models()
	if _stop_if_cancelled():
		return
	if not lm.ok:
		_fail("Could not check the model list: " + lm.error)
		return
	var v := VeoClient.validate_model(_job.model, lm.models)
	if not v.ok:
		_fail(v.error)
		return
	var limit: int = v.input_token_limit if int(v.input_token_limit) > 0 else VeoCatalog.FALLBACK_TOKEN_LIMIT
	var tokens := VeoPrompts.estimate_tokens(_job.prompt)
	if tokens > limit:
		_fail("The prompt is too long for %s (about %d tokens, the limit is %d). Shorten it." % [_job.model, tokens, limit])
		return
	if not _dir_writable(_job.category_dir):
		_fail("Cannot write to %s, so the animated map could not be saved there." % _job.category_dir)
		return
	_set_stage(STAGE_PREPARING, "Preparing the first frame…", 0.5)
	var prep: Dictionary = await _worker(VeoFrame.prepare.bind(_job.map_path, _job.resolution, _job_dir()))
	if _stop_if_cancelled():
		return
	if not prep.ok:
		_fail(prep.error)
		return
	var meta_file := VeoFrame.meta_path(_job_dir(), _job.map_path)
	if VeoFrame.write_meta(meta_file, prep.meta) != OK:
		_fail("Could not write %s." % meta_file)
		return
	_job["first_frame"] = prep.jpg
	_job["meta"] = meta_file
	_job["aspect"] = prep.meta.aspectRatio
	if int(_job.rows) <= 0:   # rows from the map's aspect (V1 square cells)
		var src: Array = prep.meta.get("source_size", [0, 0])
		_job.rows = AdventureConfigPatch.rows_for(int(_job.cols), Vector2i(int(src[0]), int(src[1])))
	_job.state = "prepared"
	_save_job()
	# The billed call.
	_set_stage(STAGE_SUBMITTING, "Sending the map to Google…", 0.0)
	_job.state = "submitting"
	_save_job()
	var params := {"aspectRatio": _job.aspect, "resolution": _job.resolution, "durationSeconds": int(_job.duration_s),
		"personGeneration": "allow_adult"}
	var sub := await client.submit(_job.model, _job.prompt, FileAccess.get_file_as_bytes(prep.jpg), "image/jpeg", params)
	if not sub.ok:
		if sub.get("cancelled", false) or _cancelled:
			_job.state = "cancelled"
			_save_job()
			_finish({"ok": false, "stage": STAGE_CANCELLED, "error": "Cancelled while sending; it is unknown whether Google received the request."})
			return
		var msg: String = sub.error
		if sub.get("maybe_sent", false):
			msg += " It is unknown whether Google received the request; if it did, it may be billed."
		_fail(msg)
		return
	_job.operation = sub.operation
	_job["submitted_unix"] = Time.get_unix_time_from_system()
	_job.state = "submitted"
	_save_job()
	await _wait_and_download()


## A clip from disk: copied into the job folder (so it can be re-processed), the whole frame is the map.
func _run_import() -> void:
	await get_tree().process_frame
	_set_stage(STAGE_PREPARING, "Checking ffmpeg and the video…", 0.0)
	var tools := await check_tools()
	if _stop_if_cancelled():
		return
	if not tools.ok:
		_fail(tools.error)
		return
	if not _dir_writable(_job.category_dir):
		_fail("Cannot write to %s, so the animated map could not be saved there." % _job.category_dir)
		return
	var video := String(_job.video_path)
	var ext := video.get_extension().to_lower()
	var raw := _job_dir().path_join("raw." + (ext if ext in LOCAL_EXTENSIONS else "mp4"))
	var err := _copy_atomic(video, raw)
	if _stop_if_cancelled():
		return
	if err != OK:
		_fail("Could not copy '%s' into the work folder (%s)." % [video.get_file(), error_string(err)])
		return
	var info := await _probe_video(raw)
	if _stop_if_cancelled():
		return
	if not info.get("ok", false) or int(info.get("width", 0)) <= 0 or float(info.get("duration", 0.0)) <= 0.0:
		_job.state = "failed"
		_fail("'%s' is not a readable video (%s)." % [video.get_file(), String(info.get("error", "no video stream or unknown length"))])
		return
	var vsize := Vector2i(int(info.width), int(info.height))
	var src_size := Vector2i.ZERO
	var img := MediaFiles.probe_header(String(_job.map_path))   # {} for still images; the worker below knows the size
	if img.get("ok", false):
		src_size = Vector2i(int(img.width), int(img.height))
	var meta := {"version": VeoFrame.META_VERSION, "kind": KIND_LOCAL, "source": String(_job.map_file),
		"source_path": String(_job.map_path), "video_path": video, "canvas": [vsize.x, vsize.y],
		"rect": [0, 0, vsize.x, vsize.y], "aspectRatio": "", "resolution": ""}
	var meta_file := VeoFrame.meta_path(_job_dir(), String(_job.map_path))
	if VeoFrame.write_meta(meta_file, meta) != OK:
		_fail("Could not write %s." % meta_file)
		return
	if int(_job.rows) <= 0:
		if src_size == Vector2i.ZERO:
			var r: Dictionary = await _worker(MediaFiles.load_image_file.bind(String(_job.map_path)))
			if _stop_if_cancelled():
				return
			if r.get("ok", false):
				src_size = (r.image as Image).get_size()
		_job.rows = AdventureConfigPatch.rows_for(int(_job.cols), src_size if src_size != Vector2i.ZERO else vsize)
	_job["raw"] = raw
	_job["meta"] = meta_file
	_job["video_info"] = {"width": vsize.x, "height": vsize.y, "duration": float(info.duration)}
	_job.state = "downloaded"
	_save_job()
	await _postprocess()


func _run_resume() -> void:
	await get_tree().process_frame
	var tools := await check_tools()
	if _stop_if_cancelled():
		return
	if not tools.ok:
		_fail(tools.error)
		return
	match String(_job.state):
		"submitted":
			await _wait_and_download()
		"downloaded", "rejected":
			await _postprocess()
		"imported":
			await _seed_and_finish()
		_:
			_fail("That generation cannot be resumed.")


func _wait_and_download() -> void:
	_set_stage(STAGE_QUEUED, "Submitted. Waiting for Veo to start…", 0.0)
	_gen_started = float(_job.get("submitted_unix", Time.get_unix_time_from_system()))
	_gen_timer.start()
	var polled := func(_elapsed: float, attempt: int) -> void:
		if attempt >= 1 and _stage == STAGE_QUEUED:
			_set_stage(STAGE_GENERATING, _generating_text(), 0.0)
	client.polled.connect(polled)
	var op := await client.wait_for_operation(_job.operation, _gen_started)
	client.polled.disconnect(polled)
	_gen_timer.stop()
	if _stop_if_cancelled():
		return
	if not op.ok:
		if op.get("resumable", false):
			_save_job()
			_finish({"ok": false, "stage": STAGE_FAILED, "resumable": true, "error": op.error})
			return
		_job.state = "failed"
		_job["error"] = op.error
		_save_job()
		_finish({"ok": false, "stage": STAGE_FAILED, "filtered": op.get("filtered", false), "error": op.error})
		return
	_set_stage(STAGE_DOWNLOADING, "Downloading the video…", 0.0)
	var raw := _job_dir().path_join("raw.mp4")
	var dl: Dictionary
	if String(op.get("uri", "")) != "":
		var on_progress := func(bytes: int, total: int) -> void:
			if total > 0:
				_progress(float(bytes) / total, "Downloading the video… %d%%" % roundi(100.0 * bytes / total))
		client.download_progress.connect(on_progress)
		dl = await client.download(op.uri, raw)
		client.download_progress.disconnect(on_progress)
	else:
		dl = VeoClient.save_inline_video(op.video_b64, raw)
	if _stop_if_cancelled():
		return
	if not dl.ok:
		_save_job()   # still "submitted": the video stays downloadable for 2 days
		_finish({"ok": false, "stage": STAGE_FAILED, "resumable": true,
			"error": dl.error + " The video is kept by Google for 2 days: try again with Resume."})
		return
	_job["raw"] = raw
	_job.state = "downloaded"
	_save_job()
	await _postprocess()


func _postprocess() -> void:
	var raw := String(_job.get("raw", ""))
	var meta := VeoFrame.read_meta(String(_job.get("meta", "")))
	if not FileAccess.file_exists(raw) or meta.is_empty():
		_fail("The downloaded clip or its frame data is missing.")
		return
	var info := await _probe_video(raw)
	if _stop_if_cancelled():
		return
	if not info.get("ok", false) or int(info.get("width", 0)) <= 0 or float(info.get("duration", 0.0)) <= 0.0:
		_fail("The downloaded clip is not a readable video (%s)." % String(info.get("error", "no video stream or unknown length")))
		return
	var vsize := Vector2i(int(info.width), int(info.height))
	var dur := float(info.duration)
	var canvas: Array = meta.get("canvas", [vsize.x, vsize.y])
	var want := float(canvas[0]) / maxf(1.0, float(canvas[1]))
	if absf(float(vsize.x) / maxf(1.0, vsize.y) / want - 1.0) > 0.02:
		_fail("Veo returned a %dx%d video instead of the requested %s frame, so the map cannot be cut out of it exactly." % [
			vsize.x, vsize.y, String(meta.get("aspectRatio", "16:9"))])
		return
	var rect := VeoFrame.scale_rect(meta, vsize)
	# Drift gate.
	_set_stage(STAGE_CHECKING, "Checking that the map did not move…", 0.0)
	var asize := VeoDrift.analysis_size(rect.size)
	var gray := _job_dir().path_join("frames.gray")
	var ex := await _run_ffmpeg(VeoEncode.frames_args(raw, rect, asize, gray), 0.0, "read the frames of", 0.0, 0.3)
	if _stop_if_cancelled():
		return
	if not ex.ok:
		_fail(ex.error)
		return
	var drift: Dictionary = await _worker(VeoDrift.measure_file.bind(gray, asize, int(_job.cols)))
	_remove(gray)
	if _stop_if_cancelled():
		return
	var verdict := VeoDrift.verdict(drift, drift_threshold_cells)
	_job["drift"] = {"cells": float(drift.get("drift_cells", 0.0)), "global_px": float(drift.get("global_px", 0.0)),
		"block_px": float(drift.get("block_px", 0.0)), "seam": float(drift.get("seam", 0.0)), "message": verdict.message}
	if not verdict.ok and not _job.get("accept_drift", false):
		_job.state = "rejected"
		_save_job()
		_finish({"ok": false, "stage": STAGE_REJECTED, "error": verdict.message, "advice": verdict.advice,
			"drift": _job.drift, "resumable": true})
		return
	# Loop, composite, encode.
	_set_stage(STAGE_PROCESSING, "Building the seamless loop…", 0.0)
	var out_size := VeoFrame.output_size(rect.size)
	var opts := {"fps": fps, "loop": bool(_job.get("loop", true)), "fade_s": fade_s, "h264": String(_tools.h264), "crf": crf}
	var hybrid := bool(_job.get("hybrid", true))
	if hybrid:
		var h: Dictionary = await _worker(VeoEncode.hybrid_inputs.bind(String(_job.map_path), _job_dir(), out_size,
			MediaFiles.normalize_path(living_cache_dir), Vector2(int(_job.cols), int(_job.rows))))
		if _stop_if_cancelled():
			return
		if h.ok:
			_job["motion_share"] = h.motion_share
			opts["base_png"] = h.base
			opts["mask_png"] = h.mask
		else:
			hybrid = false
			_job.warnings.append("Static areas could not be pinned to the original map (%s); the clip is used as is." % h.error)
	var loop_mp4 := _job_dir().path_join("loop.mp4")
	var plan := VeoEncode.loop_args(raw, rect, out_size, dur, opts, loop_mp4 + ".part")
	var out_dur := float(plan.out_seconds)
	_remove(loop_mp4 + ".part")
	var enc := await _run_ffmpeg(plan.args, out_dur, "build the animated loop for", 0.0, 0.9)
	if _stop_if_cancelled():
		return
	if not enc.ok or not FileAccess.file_exists(loop_mp4 + ".part"):
		for f in [loop_mp4 + ".part", _job_dir().path_join("base.png"), _job_dir().path_join("mask.png")]:
			_remove(f)
		_fail(enc.error if not enc.ok else "ffmpeg produced no video.")
		return
	for f in ["base.png", "mask.png"]:
		_remove(_job_dir().path_join(f))
	_remove(loop_mp4)
	DirAccess.rename_absolute(loop_mp4 + ".part", loop_mp4)
	var poster := _job_dir().path_join("poster.jpg")
	var pst := await _run_ffmpeg(VeoEncode.poster_args(loop_mp4, poster), 0.0, "extract the poster of", 0.9, 1.0)
	if _stop_if_cancelled():
		return
	if not pst.ok or not FileAccess.file_exists(poster):
		_fail(pst.error if not pst.ok else "ffmpeg produced no poster.")
		return
	_job["hybrid_used"] = hybrid
	_job["loop_seconds"] = out_dur
	_job["output_size"] = [out_size.x, out_size.y]
	await _import(loop_mp4, poster)


func _import(loop_mp4: String, poster: String) -> void:
	_set_stage(STAGE_IMPORTING, "Adding the animated map to the library…", 0.0)
	var target := unique_target(String(_job.category_dir), String(_job.map_path).get_file().get_basename())
	var poster_target := target.get_basename() + ".poster.jpg"
	# Poster first: a scanner that sees the mp4 finds its poster already there (V1 would otherwise make its own).
	var err := _copy_atomic(poster, poster_target)
	if err == OK:
		err = _copy_atomic(loop_mp4, target)
	if err != OK:
		_remove(poster_target)
		_fail("Could not save the animated map into %s (%s)." % [String(_job.category_dir), error_string(err)])
		return
	_job["result_map"] = target
	_job["result_poster"] = poster_target
	var cfg := AdventureConfigPatch.set_map_entry(String(_job.adventure_dir), target.get_file(),
		AdventureConfigPatch.new_map_entry(int(_job.cols), int(_job.rows)))
	if not cfg.ok:
		_job.warnings.append("The grid size (%dx%d) could not be saved: %s Set Cols/Rows in the launcher." % [
			int(_job.cols), int(_job.rows), cfg.error])
	_job.state = "imported"
	_save_job()
	for f in [loop_mp4, poster]:
		_remove(String(f))
	await _seed_and_finish()


func _seed_and_finish() -> void:
	var target := String(_job.get("result_map", ""))
	if not FileAccess.file_exists(target):
		_fail("The imported map is missing: %s" % target)
		return
	_set_stage(STAGE_SEEDING, "Preparing the video for the tabletop…", 0.0)
	var m := _get_media()
	var src := MediaFiles.normalize_path(target)
	var w := _Wait.new()
	var on_ready := func(path: String, _ogv: String) -> void:
		if path == src:
			w.finish({"ok": true})
	var on_failed := func(path: String, error: String) -> void:
		if path == src:
			w.finish({"ok": false, "error": error})
	var on_progress := func(path: String, frac: float) -> void:
		if path == src:
			_progress(frac, "Preparing the video for the tabletop… %d%%" % roundi(frac * 100.0))
	var conns := [[m.playable_ready, on_ready], [m.playable_failed, on_failed], [m.transcode_progress, on_progress]]
	for pair in conns:
		(pair[0] as Signal).connect(pair[1])
		_temp_conns.append(pair)
	_seed_wait = w
	m.request_playable(src, true)
	if not w.done:
		await w.finished
	_seed_wait = null
	for pair in conns:
		if (pair[0] as Signal).is_connected(pair[1]):
			(pair[0] as Signal).disconnect(pair[1])
		_temp_conns.erase(pair)
	if not w.result.ok:
		_job.warnings.append("The tabletop could not pre-convert the video (%s); it will try again when the map is opened." % w.result.error)
	_job.state = "done"
	_job["finished_unix"] = Time.get_unix_time_from_system()
	_save_job()
	_set_stage(STAGE_DONE, "Done: '%s' is in %s." % [target.get_file(), String(_job.category_dir).get_file()], 1.0)
	_finish({"ok": true, "stage": STAGE_DONE, "map_path": target, "poster_path": _job.get("result_poster", ""),
		"drift": _job.get("drift", {})})


## "<stem> (animated).mp4", "(animated 2)", ...: nothing is ever overwritten.
static func unique_target(dir: String, stem: String) -> String:
	var base_name := "%s (animated)" % stem
	var n := 2
	while FileAccess.file_exists(dir.path_join(base_name + ".mp4")) or FileAccess.file_exists(dir.path_join(base_name + ".poster.jpg")):
		base_name = "%s (animated %d)" % [stem, n]
		n += 1
	return dir.path_join(base_name + ".mp4")


func _begin() -> void:
	_ensure_client()
	_busy = true
	_cancelled = false
	_last_error = ""


func _ensure_client() -> void:
	if client == null:
		client = VeoClient.new()
		client.name = "VeoClient"
	if client.get_parent() == null:
		add_child(client)


func _get_media() -> MediaService:
	if media == null or not is_instance_valid(media):
		media = MediaService.get_instance()
	return media


func _refuse(code: Error, msg: String) -> Error:
	_last_error = msg
	return code


func _job_dir() -> String:
	return VeoJobs.dir_of(jobs_dir, String(_job.get("id", "_")))


func _save_job() -> void:
	VeoJobs.save(jobs_dir, _job)


func _set_stage(stage: StringName, message: String, frac: float) -> void:
	_stage = stage
	stage_changed.emit(stage, message)
	_progress(frac, message)


func _progress(frac: float, message: String) -> void:
	var r: Array = _progress_map.get(_stage, [1.0, 1.0])
	progress_changed.emit(lerpf(float(r[0]), float(r[1]), clampf(frac, 0.0, 1.0)), message)


## Container header, else ffprobe through Media: {ok, width, height, duration}.
func _probe_video(path: String) -> Dictionary:
	var info := MediaFiles.probe_header(path)
	if info.get("ok", false) and int(info.get("width", 0)) > 0 and float(info.get("duration", 0.0)) > 0.0:
		return info
	var m := _get_media()
	var src := MediaFiles.normalize_path(path)
	var w := _Wait.new()
	var on_info := func(p: String, i: Dictionary) -> void:
		if p == src:
			w.finish(i)
	var pair := [m.video_info_ready, on_info]
	m.video_info_ready.connect(on_info)
	_temp_conns.append(pair)
	m.request_video_info(src)
	if not w.done:
		await w.finished
	if m.video_info_ready.is_connected(on_info):
		m.video_info_ready.disconnect(on_info)
	_temp_conns.erase(pair)
	return w.result if w.result is Dictionary else {"ok": false, "error": "no answer from ffprobe"}


func _generating_text() -> String:
	var t := int(Time.get_unix_time_from_system() - _gen_started)
	return "Veo is generating the video… %d:%02d (usually 1-3 min, up to 6 at busy times)" % [floori(t / 60.0), t % 60]


func _on_gen_tick() -> void:
	if _stage in [STAGE_QUEUED, STAGE_GENERATING]:
		var t := Time.get_unix_time_from_system() - _gen_started
		_progress(1.0 - exp(-t / 90.0) if _stage == STAGE_GENERATING else minf(1.0, t / 10.0),
			_generating_text() if _stage == STAGE_GENERATING else "Submitted. Waiting for Veo to start…")


func _stop_if_cancelled() -> bool:
	if not _cancelled:
		return false
	var sent := String(_job.get("operation", "")) != "" and String(_job.get("state", "")) == "submitted"
	if not sent and not String(_job.get("state", "")) in ["downloaded", "rejected", "imported"]:
		_job.state = "cancelled"
	_save_job()
	_finish({"ok": false, "stage": STAGE_CANCELLED, "resumable": VeoJobs.is_resumable(_job),
		"error": "Stopped. The generation already sent to Google keeps running there and is billed; resume it later from this dialog (for up to 2 days)." if sent else "Cancelled."})
	return true


func _fail(msg: String) -> void:
	_job["error"] = msg
	if String(_job.get("state", "")) in ["new", "prepared", "submitting"]:
		_job.state = "failed"
	_save_job()
	_finish({"ok": false, "stage": STAGE_FAILED, "error": msg})


func _finish(result: Dictionary) -> void:
	_gen_timer.stop()
	_busy = false
	_proc = null
	result["job_id"] = _job.get("id", "")
	result["warnings"] = _job.get("warnings", []).duplicate()
	for k in ["map_path", "poster_path", "error", "advice"]:
		if not result.has(k):
			result[k] = ""
	if not result.has("drift"):
		result["drift"] = _job.get("drift", {})
	if not result.ok:
		_last_error = result.error
	_stage = result.stage
	stage_changed.emit(result.stage, result.error if not result.ok else "'%s' is in %s." % [
		String(result.map_path).get_file(), String(result.map_path).get_base_dir().get_file()])
	finished.emit(result)


## Media.run_async as a coroutine.
func _worker(work: Callable) -> Variant:
	var w := _Wait.new()
	_get_media().run_async(work, func(result: Variant) -> void: w.finish(result))
	if not w.done:
		await w.finished
	return w.result


## Non-blocking; [param expect_s] > 0 maps the -progress output onto this stage's progress p0..p1. {ok, error, out}
func _run_ffmpeg(args: PackedStringArray, expect_s: float, verb: String, p0: float, p1: float) -> Dictionary:
	var job := MediaProcess.new(&"veo", String(_job.get("map_path", "")), ffmpeg_path, args)
	job.parse_progress = expect_s > 0.0
	job.idle_timeout = true
	job.timeout_ms = FFMPEG_STALL_MS
	job.start()
	if job.state != MediaProcess.RUNNING:
		return {"ok": false, "out": "", "error": job.describe_failure(verb, "with ffmpeg")}
	_proc = job
	while job.state == MediaProcess.RUNNING:
		await get_tree().process_frame
		if _cancelled:
			job.kill()
			break
		var out_s := job.poll()
		if out_s >= 0.0 and expect_s > 0.0:
			var f := clampf(out_s / expect_s, 0.0, 1.0)
			_progress(lerpf(p0, p1, f), "%s %d%%" % [_stage_label(), roundi(f * 100.0)])
	if _proc == job:
		_proc = null
	var ok := job.exit_code == 0 and not job.timed_out and not _cancelled
	return {"ok": ok, "out": job.out_text, "error": "" if ok else job.describe_failure(verb, "with ffmpeg")}


func _stage_label() -> String:
	match _stage:
		STAGE_PROCESSING: return "Building the seamless loop…"
		STAGE_CHECKING: return "Checking that the map did not move…"
	return "Working…"


func _dir_writable(dir: String) -> bool:
	var probe := dir.path_join(".veo_write_test.tmp")
	var f := FileAccess.open(probe, FileAccess.WRITE)
	if f == null:
		return false
	f.close()
	DirAccess.remove_absolute(probe)
	return true


static func _copy_atomic(from: String, to: String) -> Error:
	var tmp := to + ".tmp"
	var err := DirAccess.copy_absolute(from, tmp)
	if err != OK:
		_remove(tmp)
		return err
	err = DirAccess.rename_absolute(tmp, to)
	if err != OK:
		_remove(tmp)
	return err


static func _remove(path: String) -> void:
	if path != "" and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
