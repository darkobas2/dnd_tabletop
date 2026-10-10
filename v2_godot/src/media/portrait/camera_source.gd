class_name CameraSource
extends RefCounted
## A webcam for the photo dialog: its devices, a live preview texture and a still. Implementations: GodotCameraSource
## (CameraServer), FfmpegCameraSource (ffmpeg reading V4L2); tests use their own with synthetic frames.

@warning_ignore("unused_signal")
signal frame_changed(texture: Texture2D)
@warning_ignore("unused_signal")
signal failed(error: String)

## Shown in the dialog ("Godot camera", "ffmpeg").
var label := ""
var last_error := ""


## [{id, name}]; may await (cameras appear asynchronously).
func list_devices() -> Array[Dictionary]:
	return []


func open(_device_id: String) -> Error:
	return ERR_UNAVAILABLE


func is_open() -> bool:
	return false


## The live preview (null until the first frame).
func texture() -> Texture2D:
	return null


## A still at full size: {ok, image, error}; awaits the next frame.
func grab() -> Dictionary:
	return {"ok": false, "error": "No camera is open."}


## Stops the camera; safe to call twice.
func close() -> void:
	pass


static func _tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree
