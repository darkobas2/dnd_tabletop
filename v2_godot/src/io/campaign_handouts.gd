class_name CampaignHandouts
extends RefCounted

## A campaign's handouts (campaign.json); pictures re-encoded into .handouts/ (V1's scanner skips dot-folders only).

const FOLDER := ".handouts"
const MAX_PX := 2048
const MAX_TEXT := 4000
const MAX_TITLE := 120
const JPEG_QUALITY := 0.88

static var last_error := ""


static func list(dir: String) -> Array:
	var m := CampaignStore.load_campaign(dir)
	return _entries((m["data"] as Dictionary).get("handouts")) if m["ok"] else []


static func find(dir: String, id: String) -> Dictionary:
	for h: Dictionary in list(dir):
		if h["id"] == id:
			return h
	return {}


## A text handout (its text may follow later); the entry, {} on failure (last_error).
static func add_text(dir: String, title: String, text: String, encounter: String = "") -> Dictionary:
	return _add(dir, _entry(title, "text", text, "", encounter))


## Whether [param h] has something to show (a text, or its picture's file).
static func is_showable(dir: String, h: Dictionary) -> bool:
	return Coerce.to_str(h.get("text"), "").strip_edges() != "" or image_path(dir, h) != ""


## A picture handout from [param src] (any image the app can read), upright and re-encoded into the campaign's .handouts
## folder.
static func add_image(dir: String, src: String, title: String, encounter: String = "", text: String = "") -> Dictionary:
	last_error = ""
	var why := CampaignStore.writable_error()
	if why != "":
		last_error = why
		return {}
	var r := load_upright(src)
	if not r["ok"]:
		last_error = str(r["error"])
		return {}
	var enc := encode(r["image"])
	var h := _entry(title if title.strip_edges() != "" else src.get_file().get_basename(), "image", text, "", encounter)
	h["file"] = FOLDER.path_join("%s.%s" % [h["id"], enc["ext"]])
	var path := dir.path_join(h["file"])
	if SessionFile.write_bytes(path, enc["bytes"]) != OK:
		last_error = ConfigManager.last_error
		return {}
	var out := _add(dir, h)
	if out.is_empty():
		DirAccess.remove_absolute(path)
	return out


## Title, text or encounter of handout [param id].
static func update(dir: String, id: String, fields: Dictionary) -> Error:
	last_error = ""
	var found := [false]
	var err := CampaignStore.modify_campaign(dir, func(m: Dictionary) -> Dictionary:
		var all: Array = m["handouts"] if typeof(m.get("handouts")) == TYPE_ARRAY else []
		for h: Variant in all:
			if typeof(h) == TYPE_DICTIONARY and (h as Dictionary).get("id") == id:
				found[0] = true
				for k: String in ["title", "text", "encounter"]:
					if fields.has(k):
						h[k] = _clip(k, Coerce.to_str(fields[k], ""))
		m["handouts"] = all
		return m)
	if err != OK:
		last_error = CampaignStore.last_error
	elif not found[0]:
		last_error = "No handout %s" % id
		return ERR_DOES_NOT_EXIST
	return err


## Removes the handout and its picture.
static func remove(dir: String, id: String) -> Error:
	last_error = ""
	var h := find(dir, id)
	if h.is_empty():
		last_error = "No handout %s" % id
		return ERR_DOES_NOT_EXIST
	var err := CampaignStore.modify_campaign(dir, func(m: Dictionary) -> Dictionary:
		var all: Array = m["handouts"] if typeof(m.get("handouts")) == TYPE_ARRAY else []
		m["handouts"] = all.filter(func(x: Variant) -> bool:
			return not (typeof(x) == TYPE_DICTIONARY and (x as Dictionary).get("id") == id))
		return m)
	if err != OK:
		last_error = CampaignStore.last_error
		return err
	var path := image_path(dir, h)
	if path != "":
		SafeFiles.remove_file(path, CampaignStore.root_dir()) # never inside a linked .handouts/
	return OK


## The picture of [param h] (absolute), "" for a text handout or a missing file.
static func image_path(dir: String, h: Dictionary) -> String:
	var rel := Coerce.to_str(h.get("file"), "")
	if not rel.begins_with(FOLDER + "/") or rel.contains(".."):
		return ""
	var p := dir.path_join(rel)
	return p if FileAccess.file_exists(p) else ""


## {ok, image, error}: a picture file decoded and turned upright as its EXIF orientation says (phones store portrait
## shots sideways).
static func load_upright(src: String) -> Dictionary:
	var r := MediaFiles.load_image_file(src)
	if not r["ok"] or r["format"] != "jpeg":
		return r
	var f := FileAccess.open(src, FileAccess.READ)
	if f != null:
		var head := f.get_buffer(mini(PhotoCapture.EXIF_SCAN_BYTES, int(f.get_length())))
		r["image"] = PhotoCapture.apply_orientation(r["image"], PhotoCapture.exif_orientation(head))
	return r


## {bytes, ext}: at most [param max_px] on the long side (0: the source's size), PNG when the picture has transparency,
## else JPEG; nothing else of the source file (EXIF, GPS) is kept.
static func encode(src: Image, max_px: int = MAX_PX, quality: float = JPEG_QUALITY) -> Dictionary:
	var img := src.duplicate() as Image
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	var long_side := maxi(img.get_width(), img.get_height())
	if max_px > 0 and long_side > max_px:
		var k := float(max_px) / long_side
		img.resize(maxi(1, roundi(img.get_width() * k)), maxi(1, roundi(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	if img.detect_alpha() != Image.ALPHA_NONE:
		return {"bytes": img.save_png_to_buffer(), "ext": "png"}
	img.convert(Image.FORMAT_RGB8)
	return {"bytes": img.save_jpg_to_buffer(quality), "ext": "jpg"}


static func _entry(title: String, kind: String, text: String, file: String, encounter: String) -> Dictionary:
	return {"id": CampaignLoot.new_id("h_"), "title": _clip("title", title if title.strip_edges() != "" else "Handout"),
		"kind": kind, "text": _clip("text", text), "file": file, "encounter": encounter, "created": CampaignStore.now_iso()}


static func _add(dir: String, h: Dictionary) -> Dictionary:
	last_error = ""
	var err := CampaignStore.modify_campaign(dir, func(m: Dictionary) -> Dictionary:
		var all: Array = m["handouts"] if typeof(m.get("handouts")) == TYPE_ARRAY else []
		all.append(h)
		m["handouts"] = all
		return m)
	if err != OK:
		last_error = CampaignStore.last_error
		return {}
	return h


static func _clip(key: String, text: String) -> String:
	return text.strip_edges().left(MAX_TITLE) if key == "title" else text.left(MAX_TEXT)


static func _entries(v: Variant) -> Array:
	var out := []
	if typeof(v) != TYPE_ARRAY:
		return out
	for h: Variant in v:
		if typeof(h) == TYPE_DICTIONARY and Coerce.to_str((h as Dictionary).get("id"), "") != "":
			var d: Dictionary = (h as Dictionary).duplicate(true)
			d["kind"] = "image" if Coerce.to_str(d.get("kind"), "") == "image" else "text"
			d["title"] = Coerce.to_str(d.get("title"), "Handout")
			d["text"] = Coerce.to_str(d.get("text"), "")
			d["encounter"] = Coerce.to_str(d.get("encounter"), "")
			out.append(d)
	return out
