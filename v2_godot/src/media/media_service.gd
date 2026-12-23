class_name MediaService
extends Node
## The `Media` autoload: ffmpeg/ffprobe detection, cached Theora transcodes of video and GIF maps, posters, video
## sizes and run_async. Results always arrive as deferred signals with normalized absolute paths, never synchronously.

signal tools_detected(ffmpeg_ok: bool, error: String)
signal playable_ready(path: String, ogv: String)
signal playable_failed(path: String, error: String)   ## error == ERR_CANCELLED after cancel()/abandon()
signal transcode_started(path: String)
signal transcode_progress(path: String, frac: float)   ## 0..1; only when the duration is known
signal poster_ready(path: String, texture: Texture2D)
signal poster_failed(path: String, error: String)
signal video_info_ready(path: String, info: Dictionary)   ## info.ok false -> info.error

const ERR_CANCELLED := "cancelled"
const DEFAULT_VIDEO_CACHE := "user://video_cache"
const DEFAULT_POSTER_CACHE := "user://poster_cache"
const LIGHT_JOB_LIMIT := 2              ## probes/posters/detection running at once
const LIGHT_JOB_TIMEOUT_MS := 30000
const TRANSCODE_STALL_MS := 120000      ## ffmpeg silent this long -> killed
const STALE_PART_AGE_S := 3600

enum Detect { NOT_STARTED, RUNNING, DONE }

## Absolute paths or names on PATH; change before entering the tree or call detect_tools() again.
var ffmpeg_path := "ffmpeg"
var ffprobe_path := "ffprobe"
## -q:v 0..10 and -g of cached transcodes.
var theora_quality := 7
var keyframe_interval := 48
## 0 = native. E.g. 720 caps cached videos for weak machines ("<md5>_720p.ogv"); the map still shows at its native
## size, so the grid never moves.
var transcode_max_height := 0
var video_cache_dir := DEFAULT_VIDEO_CACHE
var poster_cache_dir := DEFAULT_POSTER_CACHE
var max_video_cache_bytes := 4 * 1024 * 1024 * 1024   ## the oldest .ogv files are pruned at startup beyond this

var _detect := Detect.NOT_STARTED
var _detect_pending := 0
var _ffmpeg_ok := false
var _ffprobe_ok := false
var _tools_error := ""
var _after_detect: Array[Callable] = []
var _transcodes: Array[MediaProcess] = []   # [0] runs once started, the rest wait
var _light: Array[MediaProcess] = []        # detection, probes, posters
var _tasks: Array[Dictionary] = []          # {id, holder, done}
var _posters := {}                          # cache key -> Texture2D
var _infos := {}                            # cache key -> Dictionary

static var _fallback: MediaService


## The autoload, or a lazily created instance when it is not registered (tests, tools).
static func get_instance() -> MediaService:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	var n := tree.root.get_node_or_null(^"Media")
	if n is MediaService:
		return n
	if _fallback == null or not is_instance_valid(_fallback):
		_fallback = MediaService.new()
		_fallback.name = "Media"
		tree.root.add_child.call_deferred(_fallback)
	return _fallback


func _ready() -> void:
	if _detect == Detect.NOT_STARTED:
		detect_tools()
	_cleanup_caches.call_deferred()
	SiteFigures.resume()
	set_process(_has_work())


func _exit_tree() -> void:
	shutdown()


## Kills the processes, removes their partial output and waits for the worker tasks.
func shutdown() -> void:
	for list in [_transcodes, _light]:
		for job: MediaProcess in list:
			job.kill()
			if job.part_path != "" and FileAccess.file_exists(job.part_path):
				DirAccess.remove_absolute(job.part_path)
	_transcodes.clear()
	_light.clear()
	for t in _tasks:
		WorkerThreadPool.wait_for_task_completion(t.id)
	_tasks.clear()
	set_process(false)


## `ffmpeg -h encoder=libtheora` and `ffprobe -version`, without blocking.
func detect_tools() -> void:
	if _detect == Detect.RUNNING:
		return
	_detect = Detect.RUNNING
	_detect_pending = 2
	_ffmpeg_ok = false
	_ffprobe_ok = false
	_tools_error = ""
	_light.push_front(MediaProcess.new(&"detect_ffprobe", "", ffprobe_path, PackedStringArray(["-version"])))
	_light.push_front(MediaProcess.new(&"detect_ffmpeg", "", ffmpeg_path,
		PackedStringArray(["-hide_banner", "-h", "encoder=libtheora"])))
	set_process(true)


func is_tools_ready() -> bool:
	return _detect == Detect.DONE


## ffmpeg present and built with libtheora (valid once is_tools_ready()).
func has_ffmpeg() -> bool:
	return _ffmpeg_ok


func has_ffprobe() -> bool:
	return _ffprobe_ok


## Why video maps cannot be converted; "" when ffmpeg is fine.
func get_tools_error() -> String:
	return _tools_error


## Videos, GIFs (whatever their extension) and .ogv.
func is_video_file(path: String) -> bool:
	var k: StringName = MediaFiles.sniff(MediaFiles.normalize_path(path)).kind
	return k in [MediaFiles.KIND_VIDEO, MediaFiles.KIND_GIF, MediaFiles.KIND_OGV]


## The cached Theora file, "" when it still has to be transcoded; an .ogv source returns itself.
func get_playable(path: String) -> String:
	var src := MediaFiles.normalize_path(path)
	if MediaFiles.sniff(src).kind == MediaFiles.KIND_OGV:
		return src
	var p := _variant_path(src)
	return p if p != "" and FileAccess.file_exists(p) else ""


## playable_ready / playable_failed follow later, also when already cached. Requests for the same path share one
## transcode; one runs at a time and high_priority puts the request at the front of the queue without preempting.
func request_playable(path: String, high_priority: bool = false) -> void:
	var src := MediaFiles.normalize_path(path)
	var s := MediaFiles.sniff(src)
	match s.kind:
		MediaFiles.KIND_OGV:
			_emit_later(playable_ready, [src, src])
			return
		MediaFiles.KIND_MISSING:
			_emit_later(playable_failed, [src, "Map file not found: %s" % src])
			return
		MediaFiles.KIND_VIDEO, MediaFiles.KIND_GIF:
			pass
		_:
			_emit_later(playable_failed, [src, "'%s' is not a video or animated GIF." % src.get_file()])
			return
	var ogv := get_playable(src)
	if ogv != "":
		_emit_later(playable_ready, [src, ogv])
		return
	var job := _find_job(_transcodes, src)
	if job:
		job.waiters += 1
		if high_priority and job.state == MediaProcess.QUEUED:
			_transcodes.erase(job)
			_insert_transcode(job, true)
		return
	_after_tools(_queue_transcode.bind(src, String(s.format), high_priority))


## Kills or dequeues the transcode; playable_failed(path, ERR_CANCELLED) follows.
func cancel(path: String) -> void:
	var src := MediaFiles.normalize_path(path)
	var job := _find_job(_transcodes, src)
	if job == null:
		return
	job.cancelled = true
	if job.state == MediaProcess.RUNNING:
		job.kill()   # finished in the next _process -> playable_failed(ERR_CANCELLED)
		set_process(true)
	elif job.state == MediaProcess.QUEUED:
		_transcodes.erase(job)
		_emit_later(playable_failed, [src, ERR_CANCELLED])


## "I no longer wait": a queued transcode nobody waits for is dropped, a running one finishes and is cached.
func abandon(path: String) -> void:
	var src := MediaFiles.normalize_path(path)
	var job := _find_job(_transcodes, src)
	if job == null:
		return
	job.waiters -= 1
	if job.waiters <= 0 and job.state == MediaProcess.QUEUED:
		cancel(src)


func is_transcoding(path: String) -> bool:
	return _find_job(_transcodes, MediaFiles.normalize_path(path)) != null


## 0..1, or -1 when none is queued or running.
func get_transcode_progress(path: String) -> float:
	var job := _find_job(_transcodes, MediaFiles.normalize_path(path))
	return job.progress if job else -1.0


## [{path, state: &"running"|&"queued", progress}] in queue order.
func get_transcode_queue() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for job in _transcodes:
		out.append({"path": job.path, "state": job.state, "progress": job.progress})
	return out


## Synchronous: memory, the sidecar or the poster cache; null otherwise (request_poster() creates one).
func get_poster(path: String) -> Texture2D:
	var src := MediaFiles.normalize_path(path)
	var key := MediaFiles.cache_key(src)
	if key == "":
		return null
	if _posters.has(key):
		return _posters[key]
	var file := get_poster_path(src)
	if file == "":
		return null
	var r := MediaFiles.load_image_file(file)
	if not r.ok:
		return null
	var tex := ImageTexture.create_from_image(r.image)
	_posters[key] = tex
	return tex


## The sidecar "<stem>.poster.jpg" (as V1 writes them) first, then the poster cache; "" when none exists yet.
func get_poster_path(path: String) -> String:
	var src := MediaFiles.normalize_path(path)
	var sidecar := MediaFiles.find_poster_sidecar(src)
	if sidecar != "":
		return sidecar
	var cached := _poster_file(src)
	return cached if cached != "" and FileAccess.file_exists(cached) else ""


## poster_ready / poster_failed follow later.
func request_poster(path: String) -> void:
	var src := MediaFiles.normalize_path(path)
	var tex := get_poster(src)
	if tex:
		_emit_later(poster_ready, [src, tex])
		return
	var s := MediaFiles.sniff(src)
	if s.kind == MediaFiles.KIND_MISSING:
		_emit_later(poster_failed, [src, "File not found: %s" % src])
		return
	if not s.kind in [MediaFiles.KIND_VIDEO, MediaFiles.KIND_GIF, MediaFiles.KIND_OGV]:
		_emit_later(poster_failed, [src, "'%s' is not a video or GIF." % src.get_file()])
		return
	if _find_job(_light, src, &"poster"):
		return
	_after_tools(_queue_poster.bind(src, String(s.format)))


## Synchronous (memory or container header): {ok, width, height, duration, source}, else {}.
func get_video_info(path: String) -> Dictionary:
	var src := MediaFiles.normalize_path(path)
	var key := MediaFiles.cache_key(src)
	if key == "":
		return {}
	if _infos.has(key):
		return _infos[key]
	var info := MediaFiles.probe_header(src)
	if not info.is_empty():
		_infos[key] = info
	return info


## video_info_ready follows later (header, else ffprobe).
func request_video_info(path: String) -> void:
	var src := MediaFiles.normalize_path(path)
	var info := get_video_info(src)
	if not info.is_empty():
		_emit_later(video_info_ready, [src, info])
		return
	if not FileAccess.file_exists(src):
		_emit_later(video_info_ready, [src, {"ok": false, "error": "File not found: %s" % src}])
		return
	if _find_job(_light, src, &"probe"):
		return
	_after_tools(_queue_probe.bind(src))


## work() runs on the WorkerThreadPool (must be thread-safe), done(result) on the main thread (skipped when its
## object was freed). Returns the task id.
func run_async(work: Callable, done: Callable, high_priority: bool = false) -> int:
	var holder := {}
	var id := WorkerThreadPool.add_task(_task_body(work, holder), high_priority, "Media.run_async")
	_tasks.append({"id": id, "holder": holder, "done": done})
	set_process(true)
	return id


static func _task_body(work: Callable, holder: Dictionary) -> Callable:
	return func() -> void:
		holder["result"] = work.call()


## Not the files being written right now.
func clear_caches() -> void:
	for dir_path in [_abs(video_cache_dir), _abs(poster_cache_dir)]:
		var d := DirAccess.open(dir_path) if not SafeFiles.is_link(dir_path) else null
		if d == null:
			continue
		for f in d.get_files():
			var p: String = dir_path.path_join(f)
			if not _is_active_output(p):
				DirAccess.remove_absolute(p)
	_posters.clear()


func _process(_delta: float) -> void:
	_poll_tasks()
	if not _transcodes.is_empty():
		var tj: MediaProcess = _transcodes[0]
		var out_s := tj.poll()
		if out_s >= 0.0:
			_report_progress(tj, out_s)
		if tj.state == MediaProcess.DONE:
			_transcodes.pop_front()
			_finish_transcode(tj)
	var i := 0
	while i < _light.size():
		var lj: MediaProcess = _light[i]
		lj.poll()
		if lj.state == MediaProcess.DONE:
			_light.remove_at(i)
			_finish_light(lj)
		else:
			i += 1
	_pump()
	set_process(_has_work())


func _has_work() -> bool:
	return not (_transcodes.is_empty() and _light.is_empty() and _tasks.is_empty())


func _pump() -> void:
	if not _transcodes.is_empty() and _transcodes[0].state == MediaProcess.QUEUED:
		var job: MediaProcess = _transcodes[0]
		job.start()
		if job.state == MediaProcess.RUNNING:
			transcode_started.emit(job.path)
	var running := 0
	for job in _light:
		if job.state == MediaProcess.RUNNING:
			running += 1
	for job in _light:
		if running >= LIGHT_JOB_LIMIT:
			break
		if job.state == MediaProcess.QUEUED:
			job.start()
			running += 1


func _report_progress(job: MediaProcess, out_s: float) -> void:
	if job.duration <= 0.0:
		job.duration = float(_infos.get(MediaFiles.cache_key(job.path), {}).get("duration", 0.0))
	if job.duration <= 0.0:
		return   # unknown length: indeterminate progress
	var frac := clampf(out_s / job.duration, 0.0, 0.999)
	if frac >= job.progress + 0.01:
		job.progress = frac
		transcode_progress.emit(job.path, frac)


func _finish_light(job: MediaProcess) -> void:
	match job.kind:
		&"detect_ffmpeg", &"detect_ffprobe":
			_on_detect_done(job)
		&"probe":
			_finish_probe(job)
		&"poster":
			_finish_poster(job)


func _on_detect_done(job: MediaProcess) -> void:
	var text := job.out_text + job.err_text
	if job.kind == &"detect_ffmpeg":
		if job.exit_code == 0 and text.contains("Encoder libtheora"):
			_ffmpeg_ok = true
		elif job.exit_code == 0:   # ffmpeg ran, but "Codec 'libtheora' is not recognized"
			_tools_error = "ffmpeg was found but it was built without the libtheora encoder, so video and GIF maps cannot be converted for playback. Install a full ffmpeg build."
		else:
			_tools_error = "ffmpeg was not found ('%s'). Install ffmpeg (with libtheora) to play video and animated GIF maps; until then their poster is shown as a still map." % ffmpeg_path
	else:
		_ffprobe_ok = job.exit_code == 0 and text.contains("ffprobe")
	_detect_pending -= 1
	if _detect_pending > 0:
		return
	_detect = Detect.DONE
	tools_detected.emit(_ffmpeg_ok, _tools_error)
	var ops := _after_detect.duplicate()
	_after_detect.clear()
	for op in ops:
		op.call()


## Now, or when the tool detection finishes.
func _after_tools(op: Callable) -> void:
	if _detect == Detect.DONE:
		op.call()
		return
	_after_detect.append(op)
	if _detect == Detect.NOT_STARTED:
		detect_tools()


func _queue_transcode(src: String, format: String, high_priority: bool) -> void:
	var existing := _find_job(_transcodes, src)
	if existing:
		existing.waiters += 1
		return
	var ogv := get_playable(src)
	if ogv != "":
		_emit_later(playable_ready, [src, ogv])
		return
	if not _ffmpeg_ok:
		_emit_later(playable_failed, [src, _tools_error])
		return
	var out := _variant_path(src)
	if out == "":
		_emit_later(playable_failed, [src, "Map file not found: %s" % src])
		return
	var job := MediaProcess.new(&"transcode", src, ffmpeg_path, _transcode_args(src, out + ".part", format))
	job.format = format
	job.out_path = out
	job.part_path = out + ".part"
	job.parse_progress = true
	job.idle_timeout = true
	job.timeout_ms = TRANSCODE_STALL_MS
	job.duration = float(get_video_info(src).get("duration", 0.0))
	_insert_transcode(job, high_priority)
	set_process(true)


func _insert_transcode(job: MediaProcess, high_priority: bool) -> void:
	if not high_priority:
		_transcodes.append(job)
		return
	var at := 0
	if not _transcodes.is_empty() and _transcodes[0].state == MediaProcess.RUNNING:
		at = 1
	_transcodes.insert(at, job)


func _transcode_args(src: String, part: String, format: String) -> PackedStringArray:
	var a := PackedStringArray(["-hide_banner", "-nostdin", "-loglevel", "error", "-nostats", "-y"])
	if format == "gif":
		a.append_array(["-f", "gif"])
	a.append_array(["-i", "file:" + src, "-map", "0:v:0", "-an", "-sn", "-dn"])
	var filters := PackedStringArray()
	if format == "gif":
		filters.append("fps=24")   # GIF frame delays vary; Theora needs a constant rate
	var h := int(get_video_info(src).get("height", 0))
	if transcode_max_height > 0 and h > transcode_max_height:
		filters.append("scale=-2:%d:flags=lanczos" % transcode_max_height)
	filters.append("format=yuv420p")
	a.append_array(["-vf", ",".join(filters)])
	a.append_array(["-c:v", "libtheora", "-q:v", str(theora_quality), "-g", str(keyframe_interval)])
	a.append_array(["-progress", "pipe:1", "-f", "ogg", "file:" + part])
	return a


func _finish_transcode(job: MediaProcess) -> void:
	var ok := job.exit_code == 0 and not job.cancelled and not job.timed_out \
		and FileAccess.file_exists(job.part_path) and FileAccess.get_size(job.part_path) > 0
	var error := ""
	if ok:
		if FileAccess.file_exists(job.out_path):
			DirAccess.remove_absolute(job.out_path)
		var err := DirAccess.rename_absolute(job.part_path, job.out_path)
		if err != OK:
			ok = false
			error = "could not store the converted video in the cache (%s)" % error_string(err)
	if ok:
		if job.progress < 1.0:
			job.progress = 1.0
			transcode_progress.emit(job.path, 1.0)
		playable_ready.emit(job.path, job.out_path)
		return
	if FileAccess.file_exists(job.part_path):
		DirAccess.remove_absolute(job.part_path)
	if job.cancelled:
		error = ERR_CANCELLED
	elif error == "":
		error = job.describe_failure("convert", "for playback")
	playable_failed.emit(job.path, error)


func _queue_poster(src: String, format: String) -> void:
	if _find_job(_light, src, &"poster"):
		return
	var existing := get_poster_path(src)
	if existing != "":
		run_async(MediaFiles.load_image_file.bind(existing), _on_poster_loaded.bind(src, MediaFiles.cache_key(src)))
		return
	if not _ffmpeg_ok:
		_emit_later(poster_failed, [src, _tools_error])
		return
	var out := _poster_file(src)
	if out == "":
		_emit_later(poster_failed, [src, "File not found: %s" % src])
		return
	var args := PackedStringArray(["-hide_banner", "-nostdin", "-loglevel", "error", "-y"])
	if format == "gif":
		args.append_array(["-f", "gif"])
	args.append_array(["-i", "file:" + src, "-map", "0:v:0", "-frames:v", "1", "-an", "-q:v", "3",
		"-f", "image2", "-c:v", "mjpeg", "-update", "1", "file:" + out + ".part"])
	var job := MediaProcess.new(&"poster", src, ffmpeg_path, args)
	job.out_path = out
	job.part_path = out + ".part"
	job.timeout_ms = LIGHT_JOB_TIMEOUT_MS
	_light.append(job)
	set_process(true)


func _finish_poster(job: MediaProcess) -> void:
	var ok := job.exit_code == 0 and not job.timed_out and FileAccess.file_exists(job.part_path) \
		and FileAccess.get_size(job.part_path) > 0
	if ok:
		if FileAccess.file_exists(job.out_path):
			DirAccess.remove_absolute(job.out_path)
		ok = DirAccess.rename_absolute(job.part_path, job.out_path) == OK
	if not ok:
		if FileAccess.file_exists(job.part_path):
			DirAccess.remove_absolute(job.part_path)
		poster_failed.emit(job.path, job.describe_failure("extract a poster frame from", "with ffmpeg"))
		return
	run_async(MediaFiles.load_image_file.bind(job.out_path), _on_poster_loaded.bind(job.path, MediaFiles.cache_key(job.path)))


func _on_poster_loaded(result: Variant, src: String, key: String) -> void:
	var r: Dictionary = result if result is Dictionary else {}
	if not r.get("ok", false):
		poster_failed.emit(src, String(r.get("error", "poster could not be decoded")))
		return
	var tex := ImageTexture.create_from_image(r.image)
	if key != "":
		_posters[key] = tex
	poster_ready.emit(src, tex)


func _queue_probe(src: String) -> void:
	if _find_job(_light, src, &"probe"):
		return
	var info := get_video_info(src)
	if not info.is_empty():
		_emit_later(video_info_ready, [src, info])
		return
	if not _ffprobe_ok:
		_emit_later(video_info_ready, [src, {"ok": false,
			"error": "ffprobe was not found ('%s'), so the size of '%s' is unknown." % [ffprobe_path, src.get_file()]}])
		return
	var job := MediaProcess.new(&"probe", src, ffprobe_path, PackedStringArray(["-v", "error", "-select_streams", "v:0",
		"-show_entries", "stream=width,height,sample_aspect_ratio:stream_side_data=rotation:format=duration",
		"-of", "json", "file:" + src]))
	job.timeout_ms = LIGHT_JOB_TIMEOUT_MS
	_light.append(job)
	set_process(true)


func _finish_probe(job: MediaProcess) -> void:
	var info := {"ok": false, "error": ""}
	var ran := job.exit_code == 0 and not job.timed_out
	if ran:
		var parsed: Variant = JSON.parse_string(job.out_text)
		if parsed is Dictionary:
			info = MediaFiles.info_from_ffprobe(parsed)
	if info.ok:
		var key := MediaFiles.cache_key(job.path)
		if key != "":
			_infos[key] = info
	elif ran:
		info.error = "'%s' has no readable video stream." % job.path.get_file()
	else:
		info.error = job.describe_failure("read the video size of", "with ffprobe")
	video_info_ready.emit(job.path, info)


func _poll_tasks() -> void:
	var i := 0
	while i < _tasks.size():
		var t: Dictionary = _tasks[i]
		if not WorkerThreadPool.is_task_completed(t.id):
			i += 1
			continue
		WorkerThreadPool.wait_for_task_completion(t.id)
		_tasks.remove_at(i)
		var done: Callable = t.done
		if done.is_valid():
			done.call(t.holder.get("result"))


func _find_job(list: Array[MediaProcess], src: String, kind: StringName = &"") -> MediaProcess:
	for job in list:
		if job.path == src and (kind == &"" or job.kind == kind):
			return job
	return null


## Requests never emit synchronously.
func _emit_later(sig: Signal, args: Array) -> void:
	_emit_now.call_deferred(sig, args)


func _emit_now(sig: Signal, args: Array) -> void:
	match args.size():
		1: sig.emit(args[0])
		_: sig.emit(args[0], args[1])


func _abs(dir: String) -> String:
	return MediaFiles.normalize_path(dir)


func _variant_path(src: String) -> String:
	var key := MediaFiles.cache_key(src)
	if key == "":
		return ""
	var suffix := "_%dp" % transcode_max_height if transcode_max_height > 0 else ""
	return _abs(video_cache_dir).path_join(key + suffix + ".ogv")


func _poster_file(src: String) -> String:
	var key := MediaFiles.cache_key(src)
	return _abs(poster_cache_dir).path_join(key + ".jpg") if key != "" else ""


func _is_active_output(p: String) -> bool:
	for list in [_transcodes, _light]:
		for job: MediaProcess in list:
			if job.state == MediaProcess.RUNNING and (job.part_path == p or job.out_path == p):
				return true
	return false


## Stale .part files of crashed sessions and the video cache size cap.
func _cleanup_caches() -> void:
	var now := int(Time.get_unix_time_from_system())
	for dir_path in [_abs(video_cache_dir), _abs(poster_cache_dir)]:
		var d := DirAccess.open(dir_path) if not SafeFiles.is_link(dir_path) else null
		if d == null:
			continue
		var videos: Array = []
		var total := 0
		for f in d.get_files():
			var p: String = dir_path.path_join(f)
			if f.ends_with(".part"):
				if now - FileAccess.get_modified_time(p) > STALE_PART_AGE_S and not _is_active_output(p):
					DirAccess.remove_absolute(p)
			elif f.ends_with(".ogv"):
				var sz := FileAccess.get_size(p)
				total += sz
				videos.append([FileAccess.get_modified_time(p), p, sz])
		if total <= max_video_cache_bytes:
			continue
		videos.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
		for v in videos:
			if total <= max_video_cache_bytes:
				break
			if not _is_active_output(v[1]):
				DirAccess.remove_absolute(v[1])
				total -= int(v[2])
