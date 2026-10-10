extends CameraSource
## A camera that never touches a device: frames drawn here (a head-and-shoulders figure in a room) for the photo dialog's
## tests and screenshots.

const SIZE := Vector2i(1280, 720)

var opened := false
var closed := 0
var frame: Image = null
var _texture: ImageTexture = null


func _init() -> void:
	label = "Synthetic camera"


func list_devices() -> Array[Dictionary]:
	var out: Array[Dictionary] = [{"id": "synthetic", "name": "Synthetic camera"}]
	return out


func open(device_id: String) -> Error:
	if device_id != "synthetic":
		last_error = "No such camera."
		return ERR_DOES_NOT_EXIST
	opened = true
	frame = draw_person()
	_texture = ImageTexture.create_from_image(frame)
	frame_changed.emit.call_deferred(_texture)
	return OK


func is_open() -> bool:
	return opened


func texture() -> Texture2D:
	return _texture


func grab() -> Dictionary:
	if not opened:
		return {"ok": false, "error": "No camera is open."}
	await (Engine.get_main_loop() as SceneTree).process_frame
	return {"ok": true, "image": frame.duplicate(), "error": ""}


func close() -> void:
	opened = false
	closed += 1


## A person drawn with a few shapes: wall, shoulders in a sweater, neck, face, hair, eyes and a smile.
static func draw_person() -> Image:
	var w := SIZE.x >> 1
	var h := SIZE.y >> 1
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	for y in h:
		img.fill_rect(Rect2i(0, y, w, 1), Color(0.55, 0.6, 0.66).lerp(Color(0.38, 0.42, 0.48), float(y) / h))
	_ellipse(img, Vector2(320, 380), Vector2(150, 120), Color(0.2, 0.36, 0.5))
	_ellipse(img, Vector2(320, 255), Vector2(30, 40), Color(0.86, 0.68, 0.56))
	_ellipse(img, Vector2(320, 170), Vector2(62, 82), Color(0.9, 0.73, 0.6))
	_ellipse(img, Vector2(320, 118), Vector2(70, 40), Color(0.35, 0.22, 0.14))
	_ellipse(img, Vector2(296, 165), Vector2(7, 5), Color(0.15, 0.2, 0.3))
	_ellipse(img, Vector2(344, 165), Vector2(7, 5), Color(0.15, 0.2, 0.3))
	_ellipse(img, Vector2(320, 212), Vector2(20, 6), Color(0.65, 0.35, 0.35))
	img.resize(SIZE.x, SIZE.y, Image.INTERPOLATE_BILINEAR)
	return img


static func _ellipse(img: Image, c: Vector2, r: Vector2, col: Color) -> void:
	for y in range(int(c.y - r.y), int(c.y + r.y) + 1):
		for x in range(int(c.x - r.x), int(c.x + r.x) + 1):
			if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height() \
					and pow((x - c.x) / r.x, 2.0) + pow((y - c.y) / r.y, 2.0) <= 1.0:
				img.set_pixel(x, y, col)
