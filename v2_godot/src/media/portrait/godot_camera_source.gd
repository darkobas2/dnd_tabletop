class_name GodotCameraSource
extends CameraSource
## The webcam through Godot's CameraServer (Linux: V4L2, MJPEG decoded on the feed's thread). Turning the server's
## monitoring on makes it probe every /dev/video* device, so this source is only created when the DM opens the photo
## dialog in the running app. Rules: monitoring first, set_format before the feed is activated, and on close every
## signal is disconnected and monitoring turned off (left on with connections, Godot aborted at exit).

const FEED_WAIT_S := 2.0
const FRAME_WAIT_S := 4.0
const WANT := Vector2i(1280, 720)

## The CameraServer, or a fake with the same calls in tests (is_monitoring, set_monitoring, feeds, make_texture, still).
var api: Object
var _feed: Object = null
var _texture: Texture2D = null
var _frames := 0


class ServerApi:
	extends RefCounted

	func is_monitoring() -> bool:
		return CameraServer.monitoring_feeds

	func set_monitoring(on: bool) -> void:
		CameraServer.monitoring_feeds = on

	func feeds() -> Array:
		return CameraServer.feeds() if CameraServer.monitoring_feeds else []

	## A CameraTexture of the feed (creating one also turns monitoring on).
	func make_texture(feed: Object) -> Texture2D:
		var t := CameraTexture.new()
		t.camera_feed_id = (feed as CameraFeed).get_id()
		return t

	## The texture read back from the GPU.
	func still(_feed: Object, texture: Texture2D) -> Image:
		return texture.get_image()


func _init(p_api: Object = null) -> void:
	label = "Godot camera"
	api = p_api if p_api != null else ServerApi.new()


func list_devices() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not api.call("is_monitoring"):
		api.call("set_monitoring", true)
	# Feeds arrive asynchronously; polling keeps lambdas off the CameraServer's signals.
	var until := Time.get_ticks_msec() + int(FEED_WAIT_S * 1000.0)
	while (api.call("feeds") as Array).is_empty() and Time.get_ticks_msec() < until and _tree() != null:
		await _tree().process_frame
	for f: Object in api.call("feeds"):
		out.append({"id": str(f.call("get_id")), "name": str(f.call("get_name"))})
	return out


func open(device_id: String) -> Error:
	close_feed()
	for f: Object in api.call("feeds"):
		if str(f.call("get_id")) == device_id:
			_feed = f
	if _feed == null:
		last_error = "That camera is gone (unplugged?)."
		return ERR_DOES_NOT_EXIST
	var index := pick_format(_feed.get("formats"))
	if index >= 0 and not _feed.call("set_format", index, {}):
		last_error = "The camera refused the picture format."
	_feed.set("feed_is_active", true)
	if not _feed.get("feed_is_active"):
		last_error = "The camera could not be started (is another program using it?)."
		_feed = null
		return ERR_CANT_OPEN
	_feed.connect("frame_changed", _on_frame)
	_texture = api.call("make_texture", _feed)
	return OK


func is_open() -> bool:
	return _feed != null


func texture() -> Texture2D:
	return _texture if _frames > 0 else null


func grab() -> Dictionary:
	if _feed == null or _texture == null:
		return {"ok": false, "error": "No camera is open."}
	var seen := _frames
	var until := Time.get_ticks_msec() + int(FRAME_WAIT_S * 1000.0)
	while _frames == seen and Time.get_ticks_msec() < until and _tree() != null:
		await _tree().process_frame
	if _frames == seen:
		return {"ok": false, "error": "The camera sends no pictures."}
	var img: Image = api.call("still", _feed, _texture)
	if img == null or img.is_empty():
		return {"ok": false, "error": "This camera gives no still picture here; switch the dialog to ffmpeg."}
	return {"ok": true, "image": img, "error": ""}


func close() -> void:
	close_feed()
	if api != null and api.call("is_monitoring"):
		api.call("set_monitoring", false)


func close_feed() -> void:
	if _feed != null:
		if _feed.is_connected("frame_changed", _on_frame):
			_feed.disconnect("frame_changed", _on_frame)
		_feed.set("feed_is_active", false)
	_feed = null
	_texture = null
	_frames = 0


## The format index to ask for: MJPEG at 1280×720, else the widest MJPEG up to 1920, else the first; -1 when none.
static func pick_format(formats: Variant) -> int:
	if not formats is Array or (formats as Array).is_empty():
		return -1
	var best := -1
	var best_w := 0
	for i in (formats as Array).size():
		var f: Variant = formats[i]
		if not f is Dictionary or not String((f as Dictionary).get("format", "")).to_upper().contains("JPEG"):
			continue
		var w := int(f.get("width", 0))
		var h := int(f.get("height", 0))
		if w == WANT.x and h == WANT.y:
			return i
		if w <= 1920 and w > best_w:
			best = i
			best_w = w
	return best if best >= 0 else 0


## The feed defers its signal to the main thread; the CameraTexture follows the feed by itself.
func _on_frame() -> void:
	_frames += 1
	if _frames == 1:
		frame_changed.emit(_texture)
