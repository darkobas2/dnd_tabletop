class_name PlayerAppFiles
extends RefCounted

## The player app's routes: /play and /tv with their CSP, the allowlisted /app/<name> files (the conditions, the photo
## consent texts and the SRD spell catalog made from the app's own data), /v2/info.

const PAGE := "res://web/play/index.html"
const DIR := "res://web/play"
const FILES := {"app.js": "application/javascript; charset=utf-8", "board.js": "application/javascript; charset=utf-8",
	"aim.js": "application/javascript; charset=utf-8",
	"sheet.js": "application/javascript; charset=utf-8", "actions.js": "application/javascript; charset=utf-8",
	"spells.js": "application/javascript; charset=utf-8", "levelup.js": "application/javascript; charset=utf-8",
	"photo.js": "application/javascript; charset=utf-8", "attack.js": "application/javascript; charset=utf-8", "app.css": "text/css; charset=utf-8"}
## The spell text the phones show: the shipped SRD rulesets only (the DM's own spells reach their owners in the sheet).
const CATALOG := "data/spells.json"
const RULESETS: PackedStringArray = ["srd-5.2.1", "srd-5.1"]
## What a player confirms on the phone's consent screen (the DM confirms it again on the request card).
const ADULT := {"en": "I am 18 or older.", "sl": "Imam vsaj 18 let."}
const CACHE := "public, max-age=31536000, immutable"

var page := PackedByteArray()
var files := {}
var version := ""


## Reads the files once; the page's "%%V%%" becomes their version.
func load_files() -> void:
	files.clear()
	for name: String in FILES:
		var bytes := FileAccess.get_file_as_bytes(DIR.path_join(name))
		if bytes.is_empty():
			push_warning("PlayerAppFiles: cannot read %s/%s; the player app will be missing" % [DIR, name])
		files[name] = bytes
	var conditions: Array = []
	for info in ConditionCatalog.all():
		conditions.append({"name": info["name"], "color": "#" + (info["color"] as Color).to_html(false),
			"glyph": info["glyph"], "description": info["description"]})
	files["conditions.json"] = JSON.stringify(conditions).to_utf8_buffer()
	files["consent.json"] = JSON.stringify({"version": PortraitConsent.TEXT_VERSION, "text": PortraitConsent.TEXT,
		"adult": ADULT}).to_utf8_buffer()
	files[CATALOG] = spell_catalog()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	for name: String in files:
		ctx.update(files[name])
	version = ctx.finish().hex_encode().left(10)
	var text := FileAccess.get_file_as_string(PAGE)
	page = text.replace("%%V%%", version).to_utf8_buffer() if text != "" else PackedByteArray()


## {"attribution": {ruleset: the CC-BY statement}, "notice": how the SRD text was changed, "spells": {ruleset: [records]}}:
## the rules data's own spells.json files, spliced in as they are (no parsing at start-up).
static func spell_catalog() -> PackedByteArray:
	var attribution := {}
	var parts := PackedStringArray()
	for rs in RULESETS:
		var dir := RulesDB.DATA_DIR.path_join(rs)
		var info: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("ruleset.json")))
		attribution[rs] = str((info as Dictionary).get("attribution", "")) if info is Dictionary else ""
		var spells := FileAccess.get_file_as_string(dir.path_join("spells.json")).strip_edges()
		parts.append("%s:%s" % [JSON.stringify(rs), spells if spells.begins_with("[") else "[]"])
	var notice := ""
	for para in FileAccess.get_file_as_string(RulesDB.DATA_DIR.path_join("ATTRIBUTION.md")).split("\n\n"):
		if para.contains("reformatted"):
			notice = para.strip_edges()
	return ("{\"attribution\":%s,\"notice\":%s,\"spells\":{%s}}" % [JSON.stringify(attribution), JSON.stringify(notice),
		",".join(parts)]).to_utf8_buffer()


## The answer for [param path], or {} when the path is none of the app's.
func route(path: String, headers: Dictionary, app_title: String) -> Dictionary:
	match path:
		"/play", "/tv":
			if page.is_empty():
				return {}
			return {"status": 200, "mime": "text/html; charset=utf-8", "body": page, "csp": csp(str(headers.get("host", "")))}
		"/v2/info":
			return {"status": 200, "mime": "application/json", "body": JSON.stringify({"app": app_title,
				"protocols": [1, PlayerHub.VERSION], "version": version, "features": Array(PlayerHub.FEATURES)}).to_utf8_buffer()}
	if path.begins_with("/app/") and files.has(path.substr(5)):
		var name := path.substr(5)
		return {"status": 200, "mime": FILES.get(name, "application/json"), "body": files[name], "cache": CACHE}
	return {}


## The app's Content-Security-Policy for a page opened through [param host_header] (its socket's address named:
## browsers differ on whether 'self' covers ws://).
static func csp(host_header: String) -> String:
	var a := PlayerViewGuard.split_authority(host_header)
	var host := "[%s]" % a[0] if a[0].contains(":") else a[0]
	var authority := host + (":" + a[1] if a[1] != "" else "")
	return ("default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data: blob:; media-src 'self'; "
		+ "connect-src 'self' ws://%s; base-uri 'none'; form-action 'none'") % authority
