class_name TokenFigures
extends RefCounted

## 3D figures (glTF binary) for token art on the 3D table: "<token stem>.glb" next to the token file, else
## BASE/_figures_rigged/ (the same figure with a skeleton and idle / walk / attack / hit / death), else
## BASE/_figures/<token folder name>/<token stem>.glb (V1 skips folders starting with "_"). A figure stands on y = 0,
## centered on its footprint, facing +Z. Loaded on a worker, kept in memory per file stamp.

const FIGURES_DIR := "_figures"
const RIGGED_DIR := "_figures_rigged"
const EXT := "glb"
const MAX_CACHED := 48

## One loaded figure file.
class Figure extends RefCounted:
	var path := ""
	var stamp := ""
	## Template scene (never in the tree); instance() duplicates it.
	var scene: Node3D = null
	## Bounds of the normalized scene (feet at y = 0, centered on x / z).
	var size := Vector3.ONE

	func height() -> float:
		return maxf(size.y, 0.001)

	## Width over height, as TokenDisplay.mini_box wants it.
	func aspect() -> float:
		return maxf(size.x, size.z) / height()

	func instance() -> Node3D:
		return scene.duplicate() as Node3D


static var _cache: Dictionary = {}    # figure path -> Figure (null scene = unreadable)
static var _waiting: Dictionary = {}  # figure path -> Array[Callable]


## The figure file for [param token_path], "" when there is none.
static func figure_path(token_path: String) -> String:
	if token_path == "":
		return ""
	var stem := token_path.get_file().get_basename()
	var beside := token_path.get_base_dir().path_join(stem + "." + EXT)
	if FileAccess.file_exists(beside):
		return beside
	for dir in [RIGGED_DIR, FIGURES_DIR]:
		var shared := ConfigManager.get_base_dir().path_join(dir).path_join(
			token_path.get_base_dir().get_file()).path_join(stem + "." + EXT)
		if FileAccess.file_exists(shared):
			return shared
	return ""


## state(): the rigged figure (idle / walk / attack / hit / death) is there, only the still one, or none.
const ANIMATED := &"animated"
const STILL := &"still"
const NONE := &"none"


## How far [param token_path]'s figure got: ANIMATED with the rigged one in _figures_rigged, STILL with only a figure
## beside the token or in _figures (the rigging did not finish), NONE.
static func state(token_path: String) -> StringName:
	var shared := ConfigManager.get_base_dir().path_join(RIGGED_DIR).path_join(token_path.get_base_dir().get_file()) \
		.path_join(token_path.get_file().get_basename() + "." + EXT)
	if token_path != "" and FileAccess.file_exists(shared):
		return ANIMATED
	return STILL if has_figure(token_path) else NONE


static func has_figure(token_path: String) -> bool:
	return figure_path(token_path) != ""


## Calls on_ready(figure: Figure) on the main thread; figure is null when the token has no readable figure.
static func request(token_path: String, on_ready: Callable) -> void:
	var path := figure_path(token_path)
	if path == "":
		on_ready.call(null)
		return
	var stamp := TokenArt.file_stamp(path)
	var fig: Figure = _cache.get(path)
	if fig != null and fig.stamp == stamp:
		on_ready.call(fig if fig.scene != null else null)
		return
	if _waiting.has(path):
		(_waiting[path] as Array).append(on_ready)
		return
	_waiting[path] = [on_ready]
	var job := _load.bind(path)
	var media := MediaService.get_instance()
	if media == null:
		_on_loaded(job.call(), path, stamp)
	else:
		media.run_async(job, _on_loaded.bind(path, stamp))


static func clear() -> void:
	for fig: Figure in _cache.values():
		if fig.scene != null:
			fig.scene.free()
	_cache.clear()
	_waiting.clear()


## Worker: {scene, size} or {} when the file cannot be read.
static func _load(path: String) -> Dictionary:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return {}
	var root := doc.generate_scene(state) as Node3D
	if root == null:
		return {}
	var box := _bounds(root, Transform3D.IDENTITY)
	if not box.has_volume():
		root.free()
		return {}
	var holder := Node3D.new()
	holder.name = "Figure"
	holder.add_child(root)
	root.position = -Vector3(box.get_center().x, box.position.y, box.get_center().z)
	for mi in meshes_of(root):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_matte(mi)
	return {"scene": holder, "size": box.size}


## Painted minis are matte: the generated figures come out fully metallic, which leaves them black wherever the room is
## dark and puts a shiny spot on their heads under a light.
static func _matte(mi: MeshInstance3D) -> void:
	if mi.mesh == null:
		return
	for i in mi.mesh.get_surface_count():
		var m := mi.mesh.surface_get_material(i) as BaseMaterial3D
		if m != null:
			m.metallic = 0.0
			m.metallic_texture = null
			m.metallic_specular = 0.25
			m.roughness = maxf(m.roughness, 0.8)


static func _on_loaded(result: Dictionary, path: String, stamp: String) -> void:
	var fig := Figure.new()
	fig.path = path
	fig.stamp = stamp
	if not result.is_empty():
		fig.scene = result["scene"]
		fig.size = result["size"]
	var old: Figure = _cache.get(path)
	if old != null and old.scene != null:
		old.scene.free()
	_cache[path] = fig
	if _cache.size() > MAX_CACHED:
		var first: String = _cache.keys()[0]
		var gone: Figure = _cache[first]
		_cache.erase(first)
		if gone.scene != null and gone != fig:
			gone.scene.free()
	var calls: Array = _waiting.get(path, [])
	_waiting.erase(path)
	for cb: Callable in calls:
		if cb.is_valid():
			cb.call(fig if fig.scene != null else null)


static func _bounds(node: Node, xf: Transform3D) -> AABB:
	var box := AABB()
	var first := true
	var here := xf
	if node is Node3D:
		here = xf * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		box = here * (node as MeshInstance3D).mesh.get_aabb()
		first = false
	for child in node.get_children():
		var b := _bounds(child, here)
		if not b.has_volume():
			continue
		box = b if first else box.merge(b)
		first = false
	return box


## Every mesh under [param node] (for looks and picking).
static func meshes_of(node: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if node is MeshInstance3D:
		out.append(node)
	for child in node.get_children():
		out.append_array(meshes_of(child))
	return out
