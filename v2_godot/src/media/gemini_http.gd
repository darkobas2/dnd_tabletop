class_name GeminiHttp
extends Node
## Gemini API plumbing shared by the Veo and image clients (HTTPRequest only, must be inside the tree). Every public call
## is a coroutine returning at least {ok, error}; cancel() makes pending calls return {ok: false, cancelled: true}.
## The API key comes from GEMINI_API_KEY or, when that is unset, the key the user saved in the app (user://, encrypted
## with this machine's id); it is never printed, logged or put in a URL. Without one, image calls may go through the
## download site on the DM's key (SiteAccount, GeminiImageClient).

const DEFAULT_BASE_URL := "https://generativelanguage.googleapis.com/v1beta"
const ENV_KEY := "GEMINI_API_KEY"
const MAX_MODEL_PAGES := 20
const KEY_FILE := "user://gemini_key.cfg"
const NO_KEY_MESSAGE := "No API key: sign in to 5e.illegal.audio or enter your own Gemini API key under 🔑 API key in the launcher (a key with billing enabled, from aistudio.google.com)."

var base_url := DEFAULT_BASE_URL
var request_timeout_s := 60.0        ## model list and other small calls

var _serial := 0                     # bumped by cancel(): calls started before it stop at their next await
var _pending: Array[_Pending] = []


class _Pending:
	extends RefCounted
	signal finished
	var done := false
	var result := {}
	var http: HTTPRequest

	func finish(r: Dictionary) -> void:
		if done:
			return
		done = true
		result = r
		finished.emit()


func _exit_tree() -> void:
	cancel()


## The URL in the environment variable [param env_name] when set (https, or http for localhost only), else the real API.
static func base_url_from_env(env_name: String) -> String:
	var env := OS.get_environment(env_name).strip_edges().trim_suffix("/")
	if env != "" and (env.begins_with("https://") or _is_local_url(env)):
		return env
	return DEFAULT_BASE_URL


static func has_api_key() -> bool:
	return not api_key().is_empty()


## Own key, or signed in to the site (images only: animated maps need an own key).
static func can_make_images() -> bool:
	return has_api_key() or SiteAccount.signed_in()


## GEMINI_API_KEY when set, else the saved key; "" = none.
static func api_key() -> String:
	var env := OS.get_environment(ENV_KEY).strip_edges()
	return env if env != "" else saved_key()


## &"env", &"saved" or &"" (no key).
static func key_source() -> StringName:
	if OS.get_environment(ENV_KEY).strip_edges() != "":
		return &"env"
	return &"saved" if saved_key() != "" else &""


## Test runs (DND_ASSETS_READONLY) never read a saved key.
static func saved_key() -> String:
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV) or not FileAccess.file_exists(KEY_FILE):
		return ""
	var cfg := ConfigFile.new()
	if cfg.load_encrypted_pass(KEY_FILE, OS.get_unique_id()) != OK:
		return ""
	return String(cfg.get_value("gemini", "api_key", "")).strip_edges()


## Saves [param key] for later runs ("" removes the saved key).
static func save_key(key: String) -> Error:
	if key.strip_edges() == "":
		return DirAccess.remove_absolute(ProjectSettings.globalize_path(KEY_FILE)) if FileAccess.file_exists(KEY_FILE) else OK
	var cfg := ConfigFile.new()
	cfg.set_value("gemini", "api_key", key.strip_edges())
	return cfg.save_encrypted_pass(KEY_FILE, OS.get_unique_id())


## Why [param url] may not be called: while DND_ASSETS_READONLY is set (test runs) only a local address is; "" = allowed.
static func refusal(url: String) -> String:
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV) and not _is_local_url(url):
		return "Refused to call %s: while %s is set (test runs) only a local mock is called." % [_host_of(url),
			ConfigManager.ASSETS_READONLY_ENV]
	return ""


## Pending calls return {ok: false, cancelled: true, error: "Cancelled."}.
func cancel() -> void:
	_serial += 1
	var list := _pending.duplicate()
	_pending.clear()
	for p in list:
		if p.http and is_instance_valid(p.http):
			p.http.cancel_request()
			p.http.queue_free()
		p.finish({"cancelled": true})
	_on_cancelled()


## Free, paginated: {ok, error, models: [{id, display_name, methods, input_token_limit}]}.
func list_models() -> Dictionary:
	var key := _key()
	if key == "":
		return {"ok": false, "error": NO_KEY_MESSAGE, "no_key": true, "models": []}
	var serial := _serial
	var models: Array[Dictionary] = []
	var token := ""
	for page in MAX_MODEL_PAGES:
		var url := _endpoint() + "/models?pageSize=1000" + ("&pageToken=" + token.uri_encode() if token != "" else "")
		var r := await _json_call(url, key, HTTPClient.METHOD_GET, "", request_timeout_s, serial)
		if not r.ok:
			r["models"] = []
			return r
		for m in r.data.get("models", []):
			if m is Dictionary:
				models.append(_model_info(m))
		token = String(r.data.get("nextPageToken", ""))
		if token == "":
			break
	return {"ok": true, "error": "", "models": models}


## [param model_id] in a list_models() result with [param method] among its generation methods: {ok, error,
## input_token_limit}.
static func model_supports(model_id: String, models: Array, method: String, what: String) -> Dictionary:
	if not _valid_model_id(model_id):
		return {"ok": false, "error": "'%s' is not a valid model id." % model_id, "input_token_limit": 0}
	for m in models:
		if m is Dictionary and m.get("id", "") == model_id:
			if not method in m.get("methods", []):
				return {"ok": false, "input_token_limit": 0,
					"error": "%s cannot %s (it does not support %s)." % [model_id, what, method]}
			return {"ok": true, "error": "", "input_token_limit": int(m.get("input_token_limit", 0))}
	return {"ok": false, "input_token_limit": 0,
		"error": "%s is not available for this API key (it is not in Google's model list)." % model_id}


func _key() -> String:
	return api_key()


## Where the API is (the site for a site account).
func _endpoint() -> String:
	return base_url


func _auth_header(key: String) -> String:
	return "x-goog-api-key: " + key


## Hooks for a subclass that shows download progress.
func _on_download_started(_http: HTTPRequest) -> void:
	pass


func _on_download_finished(_http: HTTPRequest) -> void:
	pass


func _on_cancelled() -> void:
	pass


## {ok, error, data, code, result, retryable}
func _json_call(url: String, key: String, method: int, body: String, timeout: float, serial: int) -> Dictionary:
	var headers := PackedStringArray([_auth_header(key)])
	if method == HTTPClient.METHOD_POST:
		headers.append("Content-Type: application/json")
	var r := await _call(url, headers, method, body, timeout, "", serial)
	if r.get("cancelled", false):
		return {"ok": false, "cancelled": true, "error": "Cancelled."}
	if r.has("refused"):
		return {"ok": false, "refused": true, "error": str(r["refused"]), "retryable": false, "code": 0, "result": int(r.result)}
	var code := int(r.code)
	if int(r.result) != HTTPRequest.RESULT_SUCCESS or code != 200:
		var e := _describe_failure(r, url, key)
		return {"ok": false, "error": e.error, "retryable": e.retryable, "code": code, "result": int(r.result)}
	var parsed: Variant = JSON.parse_string((r.body as PackedByteArray).get_string_from_utf8())
	if not parsed is Dictionary:
		return {"ok": false, "error": "Google sent an unreadable answer (not JSON).", "retryable": true, "code": code,
			"result": int(r.result)}
	return {"ok": true, "error": "", "data": parsed, "code": code, "result": int(r.result)}


## One exchange, no redirects: {result, code, headers, body, bytes} or {cancelled: true}.
func _call(url: String, headers: PackedStringArray, method: int, body: String, timeout: float, download_to: String,
		serial: int) -> Dictionary:
	if serial != _serial:
		return {"cancelled": true}
	var refused := refusal(url)
	if refused != "":
		push_error(refused)
		return {"refused": refused, "result": HTTPRequest.RESULT_REQUEST_FAILED, "code": 0, "headers": PackedStringArray(),
			"body": PackedByteArray(), "bytes": 0}
	var p := _Pending.new()
	var h := HTTPRequest.new()
	h.max_redirects = 0   # followed by hand, so the key is never forwarded to other hosts
	h.timeout = timeout
	h.use_threads = true
	if download_to != "":
		h.download_file = download_to
	p.http = h
	add_child(h)
	h.request_completed.connect(func(result: int, code: int, hdrs: PackedStringArray, bytes: PackedByteArray) -> void:
		p.finish({"result": result, "code": code, "headers": hdrs, "body": bytes,
			"bytes": h.get_downloaded_bytes() if download_to != "" else bytes.size()}))
	_pending.append(p)
	if download_to != "":
		_on_download_started(h)
	var err := h.request(url, headers, method, body)
	if err != OK:
		p.finish({"result": HTTPRequest.RESULT_REQUEST_FAILED, "code": 0, "headers": PackedStringArray(),
			"body": PackedByteArray(), "request_error": err})
	if not p.done:
		await p.finished
	_pending.erase(p)
	if download_to != "":
		_on_download_finished(h)
	if is_instance_valid(h):
		h.queue_free()
	return p.result


## false = cancelled meanwhile.
func _sleep(seconds: float, serial: int) -> bool:
	if serial != _serial or not is_inside_tree():
		return false
	var p := _Pending.new()
	_pending.append(p)
	get_tree().create_timer(maxf(0.0, seconds)).timeout.connect(func() -> void: p.finish({}))
	if not p.done:
		await p.finished
	_pending.erase(p)
	return not p.result.get("cancelled", false) and serial == _serial


## {error (written for the DM), retryable}
func _describe_failure(r: Dictionary, url: String, key: String) -> Dictionary:
	if r.has("refused"):
		return {"error": str(r["refused"]), "retryable": false}
	var host := _host_of(url)
	var result := int(r.get("result", HTTPRequest.RESULT_REQUEST_FAILED))
	match result:
		HTTPRequest.RESULT_CANT_CONNECT:
			return {"error": "Could not connect to %s. Check the internet connection." % host, "retryable": true}
		HTTPRequest.RESULT_CANT_RESOLVE:
			return {"error": "Could not find %s (no internet connection or a DNS problem)." % host, "retryable": true}
		HTTPRequest.RESULT_CONNECTION_ERROR, HTTPRequest.RESULT_NO_RESPONSE, HTTPRequest.RESULT_CHUNKED_BODY_SIZE_MISMATCH:
			return {"error": "The connection to %s was interrupted." % host, "retryable": true}
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return {"error": "The secure connection to %s failed (TLS handshake)." % host, "retryable": false}
		HTTPRequest.RESULT_TIMEOUT:
			return {"error": "%s did not answer in time." % host, "retryable": true}
		HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN, HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR:
			return {"error": "Could not write the downloaded file to disk.", "retryable": false}
		HTTPRequest.RESULT_REQUEST_FAILED:
			return {"error": "The request to %s could not be sent (error %d)." % [host, int(r.get("request_error", -1))], "retryable": false}
		HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED, HTTPRequest.RESULT_SUCCESS:
			pass
		_:
			return {"error": "The request to %s failed (result %d)." % [host, result], "retryable": true}
	var code := int(r.get("code", 0))
	var body: PackedByteArray = r.get("body", PackedByteArray())
	var status := ""
	var message := ""
	var reason := ""
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8()) if not body.is_empty() else null
	if parsed is Dictionary and parsed.get("error") is Dictionary:
		var e: Dictionary = parsed.error
		status = String(e.get("status", ""))
		message = String(e.get("message", ""))
		for d in e.get("details", []):
			if d is Dictionary and d.has("reason"):
				reason = String(d.reason)
	message = _scrub(message, key).strip_edges().left(400)
	if status.begins_with("SITE_"):
		return {"error": message, "retryable": false}
	var tag := ("HTTP %d %s" % [code, status]).strip_edges()
	var tail := (": " + message) if message != "" else "."
	if reason == "API_KEY_INVALID" or (code == 400 and message.contains("API key")):
		return {"error": "Google rejected the Gemini API key (%s)%s" % [tag, tail], "retryable": false}
	if code == 401 or code == 403:
		return {"error": "Access denied by Google (%s)%s Check that the key is valid and that billing is enabled." % [tag, tail], "retryable": false}
	if code == 429:
		return {"error": "Quota or rate limit reached (%s)%s Try again later." % [tag, tail], "retryable": true}
	if code >= 500:
		return {"error": "Google's server reported an error (%s)%s" % [tag, tail], "retryable": true}
	if code == 404:
		return {"error": "Not found (%s)%s" % [tag, tail], "retryable": false}
	return {"error": "The request failed (%s)%s" % [tag, tail], "retryable": false}


static func _model_info(m: Dictionary) -> Dictionary:
	var full := String(m.get("name", ""))
	return {"id": full.trim_prefix("models/"), "display_name": String(m.get("displayName", full)),
		"methods": m.get("supportedGenerationMethods", []) if m.get("supportedGenerationMethods") is Array else [],
		"input_token_limit": int(m.get("inputTokenLimit", 0))}


static func _valid_model_id(model: String) -> bool:
	var re := RegEx.create_from_string("^[a-z0-9][a-z0-9.\\-]{0,95}$")
	return re.search(model) != null


static func _is_local_url(url: String) -> bool:
	var host := _host_of(url)
	return url.begins_with("http://") and host in ["127.0.0.1", "localhost", "[::1]"]


static func _host_of(url: String) -> String:
	var i := url.find("://")
	if i < 0:
		return ""
	var rest := url.substr(i + 3)
	var end := rest.length()
	for sep in ["/", "?", "#"]:
		var j := rest.find(sep)
		if j >= 0 and j < end:
			end = j
	var authority := rest.substr(0, end)
	var at := authority.rfind("@")
	if at >= 0:
		authority = authority.substr(at + 1)
	if authority.begins_with("["):
		var close := authority.find("]")
		return authority.substr(0, close + 1).to_lower() if close > 0 else authority.to_lower()
	var colon := authority.rfind(":")
	return (authority.substr(0, colon) if colon >= 0 else authority).to_lower()


static func _header(headers: PackedStringArray, header_name: String) -> String:
	for h in headers:
		var c := h.find(":")
		if c > 0 and h.substr(0, c).strip_edges().to_lower() == header_name:
			return h.substr(c + 1).strip_edges()
	return ""


static func _scrub(text: String, key: String) -> String:
	return text.replace(key, "[API key]") if key.length() >= 8 else text


static func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
