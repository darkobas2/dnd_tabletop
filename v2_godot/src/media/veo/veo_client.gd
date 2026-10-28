class_name VeoClient
extends GeminiHttp
## Gemini API client for Veo image-to-video (GeminiHttp: the key is never stored or logged); the key is sent only to the
## API host and, on download redirects, to Google hosts.

signal polled(elapsed_s: float, attempt: int)
signal download_progress(bytes: int, total: int)   ## total -1 when unknown

const NO_VEO_KEY_MESSAGE := "Animated maps need your own Gemini API key: enter it under 🔑 API key in the launcher (a key with billing enabled, from aistudio.google.com)."
const ENV_BASE_URL := "VEO_BASE_URL"
const MAX_REDIRECTS := 8

var poll_interval_s := 10.0
var timeout_s := 900.0               ## generation wait limit (Veo: 11 s to 6 min at peak)
var upload_timeout_s := 180.0        ## submit (a few MB of base64)
var download_timeout_s := 600.0
var max_poll_errors := 6             ## consecutive transient poll failures before giving up (resumable)
var max_backoff_s := 60.0            ## cap of the retry delay after failed polls

var _download: HTTPRequest


func _init() -> void:
	base_url = default_base_url()


func _ready() -> void:
	set_process(false)


## VEO_BASE_URL when set (https, or http for localhost only), else the real API.
static func default_base_url() -> String:
	return base_url_from_env(ENV_BASE_URL)


## Against a list_models() result: {ok, error, input_token_limit}.
static func validate_model(model_id: String, models: Array) -> Dictionary:
	return model_supports(model_id, models, "predictLongRunning", "generate videos")


## Billed: predictLongRunning with the frame as image and lastFrame. {ok, error, operation, code,
## maybe_sent} (maybe_sent = unknown whether Google received it). Callers must have shown and confirmed the cost.
func submit(model: String, prompt: String, image: PackedByteArray, mime: String, params: Dictionary) -> Dictionary:
	var key := _key()
	if key == "":
		return {"ok": false, "error": NO_VEO_KEY_MESSAGE, "no_key": true}
	if not _valid_model_id(model):
		return {"ok": false, "error": "'%s' is not a valid model id." % model}
	if prompt.strip_edges() == "":
		return {"ok": false, "error": "The prompt is empty."}
	if image.is_empty() or not mime in ["image/jpeg", "image/png"]:
		return {"ok": false, "error": "The first frame is missing or not a JPEG/PNG image."}
	# Veo's predictLongRunning rejects the documented inlineData shape with a 400.
	var frame := {"bytesBase64Encoded": Marshalls.raw_to_base64(image), "mimeType": mime}
	var body := JSON.stringify({"instances": [{"prompt": prompt, "image": frame, "lastFrame": frame}],
		"parameters": params})
	var r := await _json_call(base_url + "/models/%s:predictLongRunning" % model, key, HTTPClient.METHOD_POST, body,
		upload_timeout_s, _serial)
	if not r.ok:
		var res: int = int(r.get("result", HTTPRequest.RESULT_SUCCESS))
		r["maybe_sent"] = res in [HTTPRequest.RESULT_TIMEOUT, HTTPRequest.RESULT_NO_RESPONSE,
			HTTPRequest.RESULT_CONNECTION_ERROR, HTTPRequest.RESULT_BODY_DECOMPRESS_FAILED] or int(r.get("code", 0)) >= 500
		if not r.get("cancelled", false) and not r.maybe_sent and int(r.get("code", 0)) >= 400:
			r.error += " Nothing was generated, so nothing is billed."
		return r
	var op := String(r.data.get("name", ""))
	if not _valid_operation(op):
		return {"ok": false, "maybe_sent": true, "error": "Google accepted the request but returned no usable operation name (%s)." % _scrub(JSON.stringify(r.data).left(200), key)}
	return {"ok": true, "error": "", "operation": op}


## One poll: {ok, error, done, uri, video_b64 (inline, rare), filtered, retryable, code}.
func get_operation(operation: String) -> Dictionary:
	var key := _key()
	if key == "":
		return {"ok": false, "error": NO_VEO_KEY_MESSAGE, "no_key": true}
	if not _valid_operation(operation):
		return {"ok": false, "error": "Invalid operation name."}
	var r := await _json_call(base_url + "/" + operation, key, HTTPClient.METHOD_GET, "", request_timeout_s, _serial)
	if not r.ok:
		return r
	return parse_operation(r.data)


## Interprets an operation resource; result keys as get_operation().
static func parse_operation(st: Dictionary) -> Dictionary:
	if not st.get("done", false):
		return {"ok": true, "error": "", "done": false}
	if st.get("error") is Dictionary:
		var e: Dictionary = st.error
		return {"ok": false, "done": true, "retryable": false, "error": "Veo could not generate the video (code %s): %s" % [
			str(e.get("code", "?")), String(e.get("message", "no details")).left(400)]}
	var resp: Variant = st.get("response", {})
	var gvr: Dictionary = resp.get("generateVideoResponse", {}) if resp is Dictionary and resp.get("generateVideoResponse") is Dictionary else {}
	var samples: Array = gvr.get("generatedSamples", []) if gvr.get("generatedSamples") is Array else []
	if samples.is_empty() or not samples[0] is Dictionary:
		var reasons: Array = gvr.get("raiMediaFilteredReasons", []) if gvr.get("raiMediaFilteredReasons") is Array else []
		if not reasons.is_empty() or int(gvr.get("raiMediaFilteredCount", 0)) > 0:
			var why := "; ".join(PackedStringArray(reasons.map(func(x: Variant) -> String: return str(x)))).left(500)
			return {"ok": false, "done": true, "filtered": true, "retryable": false,
				"error": "Google's safety filter blocked this video (blocked videos are not billed): %s. Try rewording the prompt." % (why if why != "" else "no reason given")}
		return {"ok": false, "done": true, "retryable": false, "error": "Veo finished without returning a video."}
	var video: Dictionary = samples[0].get("video", {}) if samples[0].get("video") is Dictionary else {}
	var uri := String(video.get("uri", ""))
	var b64 := String(video.get("bytesBase64Encoded", ""))
	if uri == "" and b64 == "":
		return {"ok": false, "done": true, "retryable": false, "error": "Veo finished but the response has no video link."}
	return {"ok": true, "error": "", "done": true, "uri": uri, "video_b64": b64}


## Polls until done or timeout_s; transient failures are retried with backoff up to max_poll_errors in a
## row. Returns get_operation()'s result, plus resumable: true on give-ups (Google keeps the operation 2 days).
func wait_for_operation(operation: String, started_unix: float = 0.0) -> Dictionary:
	var serial := _serial
	var t0 := Time.get_unix_time_from_system() if started_unix <= 0.0 else started_unix
	var attempt := 0
	var errors := 0
	var delay := poll_interval_s
	while true:
		if not await _sleep(delay, serial):
			return {"ok": false, "cancelled": true, "error": "Cancelled."}
		attempt += 1
		var r := await get_operation(operation)
		if serial != _serial or r.get("cancelled", false):
			return {"ok": false, "cancelled": true, "error": "Cancelled."}
		var elapsed := Time.get_unix_time_from_system() - t0
		polled.emit(elapsed, attempt)
		if r.ok and r.done:
			return r
		if not r.ok:
			if r.get("done", false) or not r.get("retryable", false):
				return r
			errors += 1
			if errors >= max_poll_errors:
				r["resumable"] = true
				r.error = "Lost contact with Google while waiting (%s). The video is still being made; resume it later from this dialog (Google keeps it for 2 days)." % r.error
				return r
			delay = minf(poll_interval_s * pow(2.0, errors), max_backoff_s)
		else:
			errors = 0
			delay = poll_interval_s
		if elapsed > timeout_s:
			return {"ok": false, "resumable": true,
				"error": "Veo has not finished after %d minutes. Resume it later from this dialog (Google keeps it for 2 days)." % roundi(elapsed / 60.0)}
	return {"ok": false, "error": "unreachable"}


## Straight to disk ("<dest>.part", then renamed), redirects followed by hand: {ok, error, path, bytes, code,
## retryable}.
func download(uri: String, dest: String) -> Dictionary:
	var key := _key()
	if key == "":
		return {"ok": false, "error": NO_VEO_KEY_MESSAGE, "no_key": true}
	var serial := _serial
	var part := dest + ".part"
	DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
	var url := uri
	for hop in MAX_REDIRECTS + 1:
		if not (url.begins_with("https://") or _is_local_url(url)):
			return {"ok": false, "error": "Refusing to download from an insecure address (%s)." % _host_of(url)}
		var headers := PackedStringArray()
		if _key_allowed_for(url):
			headers.append("x-goog-api-key: " + key)
		if FileAccess.file_exists(part):
			DirAccess.remove_absolute(part)
		var r := await _call(url, headers, HTTPClient.METHOD_GET, "", download_timeout_s, part, serial)
		if r.get("cancelled", false):
			_remove(part)
			return {"ok": false, "cancelled": true, "error": "Cancelled."}
		var code := int(r.code)
		if code >= 300 and code < 400:
			var loc := _header(r.headers, "location")
			if loc == "":
				_remove(part)
				return {"ok": false, "error": "The download redirected without a target (HTTP %d)." % code}
			url = _resolve(url, loc)
			continue
		if int(r.result) != HTTPRequest.RESULT_SUCCESS or code != 200:
			var e := _describe_failure(r, url, key)
			_remove(part)
			return {"ok": false, "error": "Download failed: " + e.error, "retryable": e.retryable, "code": code}
		var kind: StringName = MediaFiles.sniff(part).kind
		if kind != MediaFiles.KIND_VIDEO:
			_remove(part)
			return {"ok": false, "error": "The downloaded file is not a video (%d bytes)." % int(r.get("bytes", 0))}
		_remove(dest)
		var err := DirAccess.rename_absolute(part, dest)
		if err != OK:
			_remove(part)
			return {"ok": false, "error": "Could not save the video (%s)." % error_string(err)}
		return {"ok": true, "error": "", "path": dest, "bytes": FileAccess.get_size(dest), "code": 200}
	_remove(part)
	return {"ok": false, "error": "Too many redirects while downloading the video."}


## An inline base64 video from parse_operation(): {ok, error, path}.
static func save_inline_video(b64: String, dest: String) -> Dictionary:
	var bytes := Marshalls.base64_to_raw(b64)
	if bytes.is_empty() or MediaFiles.sniff_bytes(bytes.slice(0, 64)).kind != MediaFiles.KIND_VIDEO:
		return {"ok": false, "error": "The video returned by Google could not be decoded."}
	DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
	var f := FileAccess.open(dest + ".part", FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "Could not write the video (%s)." % error_string(FileAccess.get_open_error())}
	f.store_buffer(bytes)
	f.close()
	if FileAccess.file_exists(dest):
		DirAccess.remove_absolute(dest)
	var err := DirAccess.rename_absolute(dest + ".part", dest)
	return {"ok": err == OK, "path": dest, "error": "" if err == OK else "Could not save the video (%s)." % error_string(err)}


func _on_download_started(http: HTTPRequest) -> void:
	_download = http
	set_process(true)


func _on_download_finished(http: HTTPRequest) -> void:
	if _download == http:
		_download = null


func _on_cancelled() -> void:
	_download = null
	set_process(false)


func _process(_delta: float) -> void:
	if _download and is_instance_valid(_download):
		download_progress.emit(_download.get_downloaded_bytes(), _download.get_body_size())
	else:
		set_process(false)


static func _valid_operation(op: String) -> bool:
	var re := RegEx.create_from_string("^[A-Za-z0-9][A-Za-z0-9._\\-/]{0,300}$")
	return re.search(op) != null and not op.contains("..") and not op.contains("//")


func _key_allowed_for(url: String) -> bool:
	var host := _host_of(url)
	if host == "":
		return false
	if host == _host_of(base_url):
		return true
	for suffix in [".googleapis.com", ".googleusercontent.com", ".google.com"]:
		if host.ends_with(suffix):
			return true
	return false


## Location header -> absolute URL.
static func _resolve(current: String, loc: String) -> String:
	if loc.begins_with("http://") or loc.begins_with("https://"):
		return loc
	var i := current.find("://")
	var scheme := current.substr(0, i)
	var rest := current.substr(i + 3)
	var slash := rest.find("/")
	var origin := scheme + "://" + (rest.substr(0, slash) if slash >= 0 else rest)
	if loc.begins_with("//"):
		return scheme + ":" + loc
	if loc.begins_with("/"):
		return origin + loc
	var path := rest.substr(slash) if slash >= 0 else "/"
	var q := path.find("?")
	if q >= 0:
		path = path.substr(0, q)
	return origin + path.get_base_dir().path_join(loc)
