class_name FfmpegCameraSource
extends CameraSource
## The webcam through ffmpeg (V4L2, MJPEG): a preview stream of JPEG frames on a non-blocking pipe, the still being the
## newest full frame; grab_still() takes one frame without a preview. Tests give a lavfi test source and fake devices
## instead: the real /dev/video* devices are opened only in the running app.

const MAX_BUFFER := 16 * 1024 * 1024
const START_WAIT_S := 6.0
const STILL_TIMEOUT_S := 12.0

var ffmpeg := "ffmpeg"
var sys_root := PhotoCapture.SYS_VIDEO
## Replaces the camera input (tests: ["-re", "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=10"]).
var input_override := PackedStringArray()
## Replaces the device list (tests).
var fake_devices: Array[Dictionary] = []
var fps := 8

var _devices: Array[Dictionary] = []
var _pid := -1
var _stdio: FileAccess = null
var _stderr: FileAccess = null
var _buf := PackedByteArray()
var _latest: Image = null
var _texture: ImageTexture = null
var _frames := 0
var _err_text := ""


func _init() -> void:
	label = "ffmpeg"


func list_devices() -> Array[Dictionary]:
	_devices = fake_devices.duplicate() if not fake_devices.is_empty() else PhotoCapture.list_v4l2_devices(sys_root)
	return _devices


func open(device_id: String) -> Error:
	close()
	var path := _path_of(device_id)
	if input_override.is_empty() and (path == "" or not PhotoCapture.real_devices_allowed()):
		last_error = "The camera is not available here." if path == "" else "Cameras are not opened in test runs."
		return ERR_UNAUTHORIZED
	var h: Dictionary = OS.execute_with_pipe(ffmpeg, PhotoCapture.ffmpeg_stream_args(path, input_override, fps), false)
	if h.is_empty() or int(h.get("pid", -1)) <= 0:
		last_error = "ffmpeg could not be started (is it installed?)."
		return ERR_CANT_CREATE
	_pid = int(h["pid"])
	_stdio = h.get("stdio")
	_stderr = h.get("stderr")
	var tree := _tree()
	if tree != null and not tree.process_frame.is_connected(_poll):
		tree.process_frame.connect(_poll)
	return OK


func is_open() -> bool:
	return _pid > 0


func texture() -> Texture2D:
	return _texture


func grab() -> Dictionary:
	if _pid <= 0 and _latest == null:
		return {"ok": false, "error": "No camera is open."}
	var seen := _frames
	var until := Time.get_ticks_msec() + int(START_WAIT_S * 1000.0)
	while _frames == seen and _pid > 0 and Time.get_ticks_msec() < until and _tree() != null:
		await _tree().process_frame
	if _latest == null:
		return {"ok": false, "error": last_error if last_error != "" else "The camera sends no pictures."}
	return {"ok": true, "image": _latest.duplicate(), "error": ""}


func close() -> void:
	var tree := _tree()
	if tree != null and tree.process_frame.is_connected(_poll):
		tree.process_frame.disconnect(_poll)
	if _pid > 0 and OS.is_process_running(_pid):
		OS.kill(_pid)
	_pid = -1
	_stdio = null
	_stderr = null
	_buf = PackedByteArray()


## One still without a preview (the device opened once, the first frames skipped while the exposure settles):
## {ok, image, error}.
func grab_still(device_id: String) -> Dictionary:
	close()
	var path := _path_of(device_id)
	if input_override.is_empty() and (path == "" or not PhotoCapture.real_devices_allowed()):
		return {"ok": false, "error": "The camera is not available here."}
	var h: Dictionary = OS.execute_with_pipe(ffmpeg, PhotoCapture.ffmpeg_still_args(path, input_override), false)
	if h.is_empty() or int(h.get("pid", -1)) <= 0:
		return {"ok": false, "error": "ffmpeg could not be started (is it installed?)."}
	var pid := int(h["pid"])
	var io: FileAccess = h["stdio"]
	var err_io: FileAccess = h["stderr"]
	var out := PackedByteArray()
	var errors := ""
	var until := Time.get_ticks_msec() + int(STILL_TIMEOUT_S * 1000.0)
	while Time.get_ticks_msec() < until:
		out.append_array(io.get_buffer(1 << 20))
		errors = (errors + err_io.get_as_text()).right(2000)
		if not OS.is_process_running(pid):
			out.append_array(io.get_buffer(1 << 20))
			break
		if _tree() == null:
			break
		await _tree().process_frame
	if OS.is_process_running(pid):
		OS.kill(pid)
		return {"ok": false, "error": "The camera did not answer in time."}
	var frames: Array = PhotoCapture.take_jpegs(out)["frames"]
	if frames.is_empty():
		var why := errors.strip_edges().get_slice("\n", 0)
		return {"ok": false, "error": "No picture came from the camera%s" % ((": " + why) if why != "" else ".")}
	var img := Image.new()
	if img.load_jpg_from_buffer(frames[-1]) != OK:
		return {"ok": false, "error": "The camera's picture could not be read."}
	return {"ok": true, "image": img, "error": ""}


func _path_of(device_id: String) -> String:
	if not input_override.is_empty():
		return "test"
	if _devices.is_empty():
		list_devices()
	for d in _devices:
		if String(d.get("id", "")) == device_id:
			return String(d.get("path", ""))
	return ""


func _poll() -> void:
	if _pid <= 0 or _stdio == null:
		return
	_buf.append_array(_stdio.get_buffer(1 << 21))
	if _stderr != null:
		_err_text = (_err_text + _stderr.get_as_text()).right(2000)
	if _buf.size() > MAX_BUFFER:
		_buf = PackedByteArray()
	var got := PhotoCapture.take_jpegs(_buf)
	_buf = got["rest"]
	var frames: Array = got["frames"]
	if not frames.is_empty():
		var img := Image.new()
		if img.load_jpg_from_buffer(frames[-1]) == OK:
			_latest = img
			_frames += 1
			if _texture == null or _texture.get_size() != Vector2(img.get_size()):
				_texture = ImageTexture.create_from_image(img)
				frame_changed.emit(_texture)
			else:
				_texture.update(img)
	if not OS.is_process_running(_pid):
		var why := _err_text.strip_edges().get_slice("\n", 0)
		last_error = "The camera stopped%s" % ((": " + why) if why != "" else ".")
		close()
		failed.emit(last_error)
