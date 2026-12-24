class_name CampaignLanguage
extends RefCounted

## The language of a campaign made from a bundled template: the texts were written in one language at install
## (installed()), and the table may read them in another one the template has (current(), set_language()). The
## read-aloud texts then come from the template's translation, except the ones the DM rewrote (read_aloud()). A
## campaign without a template has only its own words: languages() is empty and read_aloud() gives them as they are.

## campaign.json: the language the table reads in ("" = the installed one).
const KEY := "language"

## "<id>|<language>" -> the loaded template ({} when it failed); templates do not change while the app runs.
static var _cache: Dictionary = {}


## The template id of campaign [param dir] ("" = none).
static func template_id(dir: String) -> String:
	var c := CampaignStore.load_campaign(dir)
	var block: Variant = (c["data"] as Dictionary).get(TemplateInstaller.KEY) if c["ok"] else null
	return Coerce.to_str((block as Dictionary).get("id"), "") if block is Dictionary else ""


## The languages the table can switch between: the template's (["en", "sl"]); empty without a template or with one.
static func languages(dir: String) -> PackedStringArray:
	var id := template_id(dir)
	if id == "" or CampaignTemplate.load_template(id)["ok"] == false:
		return PackedStringArray()
	var langs := CampaignTemplate.languages(id)
	return langs if langs.size() > 1 else PackedStringArray()


## The language the campaign's texts were written in: the template block's "language" (recorded since 2026-12),
## else found by the first encounter's title among the template's languages; "en" when nothing matches.
static func installed(dir: String) -> String:
	var c := CampaignStore.load_campaign(dir)
	var block: Variant = (c["data"] as Dictionary).get(TemplateInstaller.KEY) if c["ok"] else null
	if block is Dictionary and Coerce.to_str((block as Dictionary).get(KEY), "") != "":
		return str(block[KEY])
	var id := template_id(dir)
	if id == "":
		return "en"
	var titles := {}
	for ch: Dictionary in CampaignScanner.scan(dir).get("chapters", []):
		for enc: Dictionary in ch["encounters"]:
			titles[str(enc.get("title", ""))] = true
	for lang in CampaignTemplate.languages(id):
		var t := _template(id, lang)
		for p: Dictionary in TemplateInstaller.plan_of(t):
			if titles.has(str(p["enc"].get("title", ""))):
				return lang
	return "en"


## The language the table reads in.
static func current(dir: String) -> String:
	var c := CampaignStore.load_campaign(dir)
	var lang := Coerce.to_str((c["data"] as Dictionary).get(KEY), "") if c["ok"] else ""
	return lang if lang != "" and lang in languages(dir) else installed(dir)


static func set_language(dir: String, language: String) -> Error:
	return CampaignStore.update_campaign(dir, {KEY: language})


## The read-aloud texts of encounter [param data] (of campaign [param dir]) in the table's language: a text the DM left
## as the template wrote it comes from the translation, one they changed (or added) stays theirs.
static func read_aloud(dir: String, data: Dictionary) -> Array:
	var own: Array = data.get("read_aloud", []) if data.get("read_aloud") is Array else []
	if dir == "" or own.is_empty():
		return own
	var id := template_id(dir)
	var from := installed(dir)
	var to := current(dir)
	if id == "" or from == to:
		return own
	var a := _template_texts(_template(id, from), data)
	var b := _template_texts(_template(id, to), data)
	if a.is_empty() or b.size() != a.size():
		return own
	var out := []
	for i in own.size():
		var mine: Variant = own[i]
		if i < a.size() and mine is Dictionary and _same(mine, a[i]) and b[i] is Dictionary:
			out.append((b[i] as Dictionary).duplicate())
		else:
			out.append(mine)
	return out


static func _same(x: Dictionary, y: Variant) -> bool:
	return y is Dictionary and Coerce.to_str(x.get("text"), "").strip_edges() == Coerce.to_str((y as Dictionary).get("text"), "").strip_edges()


## The template's read-aloud texts for encounter [param data]: the prelude's for the prelude scene, else those of
## the template encounter with its title (in the installed language) — [] when none matches.
static func _template_texts(t: Dictionary, data: Dictionary) -> Array:
	if t.is_empty():
		return []
	var block: Variant = data.get(TemplateInstaller.KEY)
	if block is Dictionary and bool((block as Dictionary).get("prelude", false)):
		var pre: Variant = t.get("prelude")
		return (pre as Dictionary).get("read_aloud", []) if pre is Dictionary else []
	var i := _index_of(data)
	var plan := TemplateInstaller.plan_of(t)
	return (plan[i]["enc"] as Dictionary).get("read_aloud", []) if i >= 0 and i < plan.size() else []


## The encounter's place in the template's play order, by its title in any of the template's languages (-1 = none).
static func _index_of(data: Dictionary) -> int:
	var block: Variant = data.get(TemplateInstaller.KEY)
	var id := Coerce.to_str((block as Dictionary).get("id"), "") if block is Dictionary else ""
	if id == "":
		return -1
	var title := Coerce.to_str(data.get("title"), "")
	for lang in CampaignTemplate.languages(id):
		var plan := TemplateInstaller.plan_of(_template(id, lang))
		for i in plan.size():
			if str(plan[i]["enc"].get("title", "")) == title:
				return i
	return -1


static func _template(id: String, language: String) -> Dictionary:
	var k := "%s|%s" % [id, language]
	if not _cache.has(k):
		var r := CampaignTemplate.load_template(id, "" if language == "en" else language)
		_cache[k] = r["data"] if r["ok"] else {}
	return _cache[k]
