class_name SiteAccount
extends RefCounted

## The player's account on the download site (5e.illegal.audio): signing in gets a token (saved encrypted for this
## machine like the Gemini key) that lets AI portraits run on the DM's key through the site, within the user's daily
## limits. DND_SITE_TOKEN wins over the saved token; DND_SITE_URL points elsewhere (https, or a local mock).

const DEFAULT_URL := "https://5e.illegal.audio"
const ENV_URL := "DND_SITE_URL"
const ENV_TOKEN := "DND_SITE_TOKEN"
const FILE := "user://site_account.cfg"
const TIMEOUT_S := 30.0


static func url() -> String:
	var env := OS.get_environment(ENV_URL).strip_edges().trim_suffix("/")
	return env if env.begins_with("https://") or GeminiHttp._is_local_url(env) else DEFAULT_URL


## Gemini's API through the site (image models only).
static func gemini_base() -> String:
	return url() + "/api/gemini/v1beta"


## "" = signed out. Test runs (DND_ASSETS_READONLY) never read a saved token.
static func token() -> String:
	var env := OS.get_environment(ENV_TOKEN).strip_edges()
	if env != "":
		return env
	return str(_load().get("token", ""))


static func user_name() -> String:
	return "" if token() == "" else str(_load().get("user", ""))


static func signed_in() -> bool:
	return token() != ""


static func save(user: String, tok: String) -> Error:
	if tok == "":
		return DirAccess.remove_absolute(ProjectSettings.globalize_path(FILE)) if FileAccess.file_exists(FILE) else OK
	var cfg := ConfigFile.new()
	cfg.set_value("site", "user", user)
	cfg.set_value("site", "token", tok)
	return cfg.save_encrypted_pass(FILE, OS.get_unique_id())


## Signs in and saves the token: {ok, error, user}. [param parent] hosts the request.
static func sign_in(parent: Node, user: String, password: String) -> Dictionary:
	var r := await _request(parent, "/api/login", HTTPClient.METHOD_POST,
		JSON.stringify({"user": user, "pass": password, "label": OS.get_name() + " · " + OS.get_unique_id().left(8)}), "")
	if not r.ok:
		return r
	var tok := str(r.data.get("token", ""))
	var name := str(r.data.get("user", user))
	var err := save(name, tok)
	if err != OK:
		return {"ok": false, "error": "Signed in, but the sign-in could not be saved (%s)." % error_string(err)}
	return {"ok": true, "error": "", "user": name}


## {ok, error, user, limits: {portrait, figure}, used: {portrait, figure}}.
static func me(parent: Node) -> Dictionary:
	var r := await _request(parent, "/api/me", HTTPClient.METHOD_GET, "", token())
	if r.ok:
		var out: Dictionary = r.data
		out.merge({"ok": true, "error": ""})
		return out
	return r


## Signs this machine out on the site and forgets the token.
static func sign_out(parent: Node) -> void:
	var tok := token()
	if tok != "" and OS.get_environment(ENV_TOKEN) == "":
		await _request(parent, "/api/logout", HTTPClient.METHOD_POST, "{}", tok)
	save("", "")


static func _load() -> Dictionary:
	if OS.has_environment(ConfigManager.ASSETS_READONLY_ENV) or not FileAccess.file_exists(FILE):
		return {}
	var cfg := ConfigFile.new()
	if cfg.load_encrypted_pass(FILE, OS.get_unique_id()) != OK:
		return {}
	return {"user": str(cfg.get_value("site", "user", "")), "token": str(cfg.get_value("site", "token", ""))}


## {ok, error, data}
static func _request(parent: Node, path: String, method: int, body: String, tok: String) -> Dictionary:
	var full := url() + path
	var refused := GeminiHttp.refusal(full)
	if refused != "":
		return {"ok": false, "error": refused}
	var h := HTTPRequest.new()
	h.timeout = TIMEOUT_S
	h.max_redirects = 0
	parent.add_child(h)
	var headers := PackedStringArray(["Content-Type: application/json"])
	if tok != "":
		headers.append("Authorization: Bearer " + tok)
	if h.request(full, headers, method, body) != OK:
		h.queue_free()
		return {"ok": false, "error": "Could not reach %s." % url()}
	var res: Array = await h.request_completed
	h.queue_free()
	var parsed: Variant = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8())
	var data: Dictionary = parsed if parsed is Dictionary else {}
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "error": "Could not reach %s (check the internet connection)." % url()}
	if int(res[1]) != 200:
		var msg := str(data.get("message", ""))
		return {"ok": false, "error": msg if msg != "" else "The site answered HTTP %d." % int(res[1]), "code": int(res[1])}
	return {"ok": true, "error": "", "data": data}
