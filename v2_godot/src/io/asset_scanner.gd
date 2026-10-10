class_name AssetScanner
extends RefCounted

## Lists the maps of map_library (category folders + library root) and the token folders, sorted; map kinds
## come from the file content, grid dims from the adventure config, then the file name, then the aspect.

const IMAGE_EXTENSIONS: PackedStringArray = ["jpg", "jpeg", "png", "webp"]
const VIDEO_EXTENSIONS: PackedStringArray = ["mp4", "m4v", "mov", "webm", "mkv", "avi", "ogv"]
## Category label of maps lying directly in map_library/ (V1 lists them too).
const ROOT_CATEGORY := "Library root"

class MapInfo:
	var path: String
	var filename: String
	var category: String
	var width_squares: int = 20
	var height_squares: int = 20
	## MediaFiles.KIND_IMAGE / KIND_GIF / KIND_VIDEO / KIND_OGV.
	var kind: StringName = MediaFiles.KIND_IMAGE
	## Animated (video, animated GIF or Theora): stills come from a poster.
	var is_video: bool = false
	## Sidecar poster next to an animated map ("" when there is none).
	var poster_path: String = ""
	## Pixel size from the file header (image, GIF, MP4); ZERO when the header does not say.
	var native_px: Vector2 = Vector2.ZERO

	func stem() -> String:
		return filename.get_basename()

class TokenInfo:
	var path: String
	var filename: String
	## Readable name (NameUtils), e.g. "Half-Orc Fighter".
	var name: String
	var category: String # "monster", "player", "summon"

var base_dir: String = ""
var maps: Array[MapInfo] = []
var tokens: Array[TokenInfo] = []
var categories: Array[String] = []
## maps{} of the adventure config (map_library/config.json) read by the last scan.
var adventure_maps: Dictionary = {}
## Non-empty when map_library/config.json exists but could not be read (grid sizes then come
## from the file names only).
var adventure_error: String = ""
## Files that looked like maps but could not be classified (unreadable or unknown content).
var skipped_files: PackedStringArray = PackedStringArray()

var _by_file: Dictionary = {} # "category/filename" -> TokenInfo


## [param p_base_dir] "" = ConfigManager.get_base_dir() (res://.., or the tests' override).
func _init(p_base_dir: String = "") -> void:
	base_dir = (p_base_dir if p_base_dir != "" else ConfigManager.get_base_dir()).simplify_path()


func scan_all() -> void:
	maps.clear()
	tokens.clear()
	categories.clear()
	skipped_files.clear()
	_by_file.clear()
	_scan_map_library()
	_scan_token_folders()


## Grid cols x rows of [param map_file] for an image of [param img_px] (ZERO = unknown size).
func resolve_dims(map_file: String, img_px: Vector2 = Vector2.ZERO) -> Vector2i:
	return GridGeometry.resolve_dims(map_file, adventure_maps, img_px)


func library_dir() -> String:
	return base_dir.path_join("map_library")


func maps_in(category: String) -> Array[MapInfo]:
	var out: Array[MapInfo] = []
	for m in maps:
		if m.category == category:
			out.append(m)
	return out


func find_map(path: String) -> MapInfo:
	var p := path.simplify_path()
	for m in maps:
		if m.path == p:
			return m
	return null


func tokens_in(category: String) -> Array[TokenInfo]:
	var out: Array[TokenInfo] = []
	for t in tokens:
		if t.category == category:
			out.append(t)
	return out


## Token image by file name; [param preferred] category first, then any category.
func find_token(filename: String, preferred: String = "monster") -> TokenInfo:
	var key := preferred + "/" + filename
	if _by_file.has(key):
		return _by_file[key]
	for cat in ["monster", "player", "summon"]:
		if _by_file.has(cat + "/" + filename):
			return _by_file[cat + "/" + filename]
	return null


func _scan_map_library() -> void:
	var lib_path := library_dir()
	if not DirAccess.dir_exists_absolute(lib_path):
		return
	var adv := ConfigManager.read_json(lib_path.path_join(ConfigManager.CONFIG_FILE))
	adventure_error = "" if adv["ok"] else str(adv["error"])
	var adv_maps: Variant = (adv["data"] as Dictionary).get("maps")
	adventure_maps = adv_maps if typeof(adv_maps) == TYPE_DICTIONARY else {}
	var dirs := Array(DirAccess.get_directories_at(lib_path)).filter(
		func(d: String) -> bool: return not d.begins_with(".") and not d.begins_with("_"))
	dirs.sort_custom(_natural_less)
	for cat_name: String in dirs:
		categories.append(cat_name)
		_scan_map_folder(lib_path.path_join(cat_name), cat_name)
	var root_start := maps.size()
	_scan_map_folder(lib_path, ROOT_CATEGORY)
	if maps.size() > root_start:
		categories.append(ROOT_CATEGORY)


func _scan_map_folder(dir_path: String, category: String) -> void:
	# "<stem>.player.<ext>" is the player version of a map (served to the players' views), not a map of its own
	var files := Array(DirAccess.get_files_at(dir_path)).filter(
		func(f: String) -> bool: return not f.begins_with(".") and is_map_file(f) and not CampaignScanner.is_player_version(f))
	files.sort_custom(_natural_less)
	var video_stems := {}
	for f: String in files:
		if is_video_path(f):
			video_stems[f.get_basename()] = f
	for f: String in files:
		# V1 rule: an image whose stem matches a sibling video is that video's poster.
		if not is_video_path(f) and video_stems.has(f.get_basename()):
			continue
		var path := dir_path.path_join(f)
		var sniffed := MediaFiles.sniff(path)
		var kind: StringName = sniffed["kind"]
		if kind == MediaFiles.KIND_MISSING or kind == MediaFiles.KIND_UNKNOWN:
			skipped_files.append(path)
			continue
		var info := MapInfo.new()
		info.path = path
		info.filename = f
		info.category = category
		info.kind = kind
		info.is_video = kind != MediaFiles.KIND_IMAGE
		if info.is_video:
			info.poster_path = MediaFiles.find_poster_sidecar(path)
			if info.poster_path == "" and video_stems.has(f.get_basename()):
				for ext in IMAGE_EXTENSIONS:
					var sibling := dir_path.path_join(f.get_basename() + "." + ext)
					if FileAccess.file_exists(sibling):
						info.poster_path = sibling
						break
		info.native_px = read_native_size(path, sniffed)
		var dims := resolve_dims(f, info.native_px)
		info.width_squares = dims.x
		info.height_squares = dims.y
		maps.append(info)


func _scan_token_folders() -> void:
	_scan_single_token_dir("monster_tokens", "monster")
	_scan_single_token_dir("player_sprites", "player")
	_scan_single_token_dir("summon_tokens", "summon")


func _scan_single_token_dir(folder_name: String, category: String) -> void:
	var path := base_dir.path_join(folder_name)
	if not DirAccess.dir_exists_absolute(path):
		return
	var files := Array(DirAccess.get_files_at(path)).filter(
		func(f: String) -> bool: return not f.begins_with(".") and f.get_extension().to_lower() in IMAGE_EXTENSIONS)
	files.sort_custom(_natural_less)
	for f: String in files:
		var t := TokenInfo.new()
		t.path = path.path_join(f)
		t.filename = f
		t.name = NameUtils.extract_creature_name(f)
		t.category = category
		tokens.append(t)
		_by_file[category + "/" + f] = t


static func _natural_less(a: String, b: String) -> bool:
	return a.naturalnocasecmp_to(b) < 0


## Pixel size without decoding: image/GIF headers, the MP4 track header; ZERO otherwise.
static func read_native_size(path: String, sniffed: Dictionary) -> Vector2:
	var kind: StringName = sniffed.get("kind", MediaFiles.KIND_UNKNOWN)
	if kind == MediaFiles.KIND_IMAGE or kind == MediaFiles.KIND_GIF:
		return Vector2(ImageHeader.read_size(path))
	if kind == MediaFiles.KIND_VIDEO and String(sniffed.get("format", "")) == "mp4":
		var info := MediaFiles.probe_mp4(path)
		if info.get("ok", false):
			return Vector2(float(info["width"]), float(info["height"]))
	return Vector2.ZERO


## Map files: images and videos, not poster sidecars (<name>.poster.jpg).
static func is_map_file(file_name: String) -> bool:
	var lower := file_name.to_lower()
	for suffix: String in MediaFiles.POSTER_SUFFIXES:
		if lower.ends_with(suffix):
			return false
	var ext := lower.get_extension()
	return ext in IMAGE_EXTENSIONS or ext in VIDEO_EXTENSIONS


static func is_video_path(path: String) -> bool:
	return path.get_extension().to_lower() in VIDEO_EXTENSIONS


## V1 sidecar poster of a video map: "<video without extension>.poster.jpg".
static func poster_path_for(video_path: String) -> String:
	return video_path.get_basename() + ".poster.jpg"


## A still texture for a map: the image itself, or an animated map's sidecar poster. null when
## there is none (video playback itself is the media service's job). Decodes synchronously:
## the tabletop uses it once per map; the launcher goes through ThumbnailLoader instead.
static func load_map_preview(map_path: String) -> Texture2D:
	var sniffed := MediaFiles.sniff(map_path)
	if sniffed["kind"] != MediaFiles.KIND_IMAGE:
		var poster := MediaFiles.find_poster_sidecar(map_path)
		return load_external_texture(poster) if poster != "" else null
	return load_external_texture(map_path)


static func load_external_texture(file_path: String) -> Texture2D:
	if file_path == "" or not FileAccess.file_exists(file_path):
		return null
	var r := MediaFiles.load_image_file(file_path)
	if not r["ok"]:
		return null
	return ImageTexture.create_from_image(r["image"])
