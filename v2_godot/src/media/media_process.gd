class_name MediaProcess
extends RefCounted
## One ffmpeg/ffprobe run that never blocks the main loop: non-blocking pipes drained on every poll (so ffmpeg
## cannot stall on a full pipe), optional `-progress pipe:1` parsing, timeout and kill.

const QUEUED := &"queued"
const RUNNING := &"running"
const DONE := &"done"

var kind: StringName           ## &"transcode", &"poster", &"probe", ...
var state: StringName = QUEUED
var path := ""                 ## source media file (the key of MediaService's signals)
var format := ""
var exe := ""
var args := PackedStringArray()
var out_path := ""             ## final output file, if any
var part_path := ""            ## temporary output, removed before start
var timeout_ms := 30000        ## kill after this long (0 = never)...
var idle_timeout := false      ## ...counted from the last output instead of the start (long transcodes)
var parse_progress := false    ## stdout is `-progress pipe:1` key=value blocks instead of plain text
var duration := 0.0            ## input duration in s for progress, 0 = unknown
var progress := 0.0            ## last reported progress 0..1 (maintained by MediaService)
var out_text := ""
var err_text := ""             ## last 8 KB of stderr
var exit_code := -1
var cancelled := false
var timed_out := false
var waiters := 1               ## requesters interested in the result (MediaService.abandon)

var _pid := -1
var _stdio: FileAccess
var _stderr: FileAccess
var _started_ms := 0
var _activity_ms := 0
var _progress_buf := ""


func _init(p_kind: StringName, p_path: String, p_exe: String, p_args: PackedStringArray) -> void:
	kind = p_kind
	path = p_path
	exe = p_exe
	args = p_args


func start() -> void:
	if part_path != "":
		DirAccess.make_dir_recursive_absolute(part_path.get_base_dir())
		if FileAccess.file_exists(part_path):
			DirAccess.remove_absolute(part_path)
	var h: Dictionary = OS.execute_with_pipe(exe, args, false)   # false = non-blocking pipes
	if h.is_empty() or int(h.get("pid", -1)) <= 0:
		exit_code = -1
		err_text = "could not start '%s'" % exe
		state = DONE
		return
	_pid = int(h["pid"])
	_stdio = h.get("stdio")
	_stderr = h.get("stderr")
	_started_ms = Time.get_ticks_msec()
	_activity_ms = _started_ms
	state = RUNNING


## Drains the pipes and checks exit/timeout; returns the newest `out_time` (s) reported by -progress, or -1.0.
func poll() -> float:
	if state != RUNNING:
		return -1.0
	var out_s := _drain()
	if OS.is_process_running(_pid):
		var since := _activity_ms if idle_timeout else _started_ms
		if timeout_ms > 0 and Time.get_ticks_msec() - since > timeout_ms:
			timed_out = true
			kill()
		return out_s
	var tail := _drain()
	exit_code = OS.get_process_exit_code(_pid)
	_close()
	return tail if tail >= 0.0 else out_s


## OS.kill() also reaps the child, so the process is finished right here (exit_code -1), never polled again.
func kill() -> void:
	if state == RUNNING and _pid > 0:
		OS.kill(_pid)
	exit_code = -1
	_close()


## "Could not <verb> '<file>' <purpose> (ffmpeg exit 1): <last stderr line>".
func describe_failure(verb: String, purpose: String) -> String:
	var lines := err_text.strip_edges().split("\n", false)
	var last := lines[lines.size() - 1].strip_edges() if lines.size() > 0 else ""
	if timed_out:
		return "Could not %s '%s' %s: %s stopped responding." % [verb, path.get_file(), purpose, exe.get_file()]
	if exit_code == -1 and err_text.begins_with("could not start"):
		return "Could not %s '%s' %s: %s." % [verb, path.get_file(), purpose, err_text]
	return "Could not %s '%s' %s (%s exit %d)%s" % [verb, path.get_file(), purpose, exe.get_file(), exit_code,
		(": " + last) if last != "" else "."]


func _close() -> void:
	_stdio = null
	_stderr = null
	state = DONE


func _drain() -> float:
	var out_s := -1.0
	if _stdio:
		var s := _stdio.get_as_text()   # only what is available right now
		if not s.is_empty():
			_activity_ms = Time.get_ticks_msec()
			if parse_progress:
				out_s = _parse_progress(s)
			elif out_text.length() < 1_000_000:
				out_text += s
	if _stderr:
		var e := _stderr.get_as_text()
		if not e.is_empty():
			err_text = (err_text + e).right(8192)
	return out_s


func _parse_progress(chunk: String) -> float:
	_progress_buf += chunk
	var nl := _progress_buf.rfind("\n")
	if nl < 0:
		return -1.0
	var complete := _progress_buf.substr(0, nl)
	_progress_buf = _progress_buf.substr(nl + 1)
	var out_us := -1.0
	for line in complete.split("\n", false):
		if line.begins_with("out_time_us="):
			var v := line.substr(12).strip_edges()
			if v.is_valid_int() or v.is_valid_float():
				out_us = v.to_float()
	return out_us / 1e6 if out_us >= 0.0 else -1.0
