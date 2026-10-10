class_name ThumbnailLoader
extends Node

## Async thumbnails for still images, cached in memory and in user://thumb_cache.

signal thumb_ready(path: String, texture: Texture2D)

const CACHE_DIR := "user://thumb_cache"

var thumb_size: int = 96

# Workers write into a RefCounted inbox, not into the node, so a task that outlives the node stays safe.
class _Inbox extends RefCounted:
	var mutex := Mutex.new()
	var done: Array = []  # [path, Image]

var _inbox := _Inbox.new()
var _groups: Array[int] = []
var _in_flight: Dictionary = {}
var _memory: Dictionary = {}


func _init(size_px: int = 96) -> void:
	thumb_size = maxi(8, size_px)


func request(paths: PackedStringArray) -> void:
	var todo := PackedStringArray()
	for path in paths:
		if _memory.has(path):
			thumb_ready.emit(path, _memory[path])
		elif not _in_flight.has(path) and not todo.has(path):
			todo.append(path)
	if todo.is_empty():
		return
	for path in todo:
		_in_flight[path] = true
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var dir := ProjectSettings.globalize_path(CACHE_DIR)
	var size_px := thumb_size
	var task := ThumbnailLoader._work.bind(todo, dir, size_px, _inbox)
	_groups.append(WorkerThreadPool.add_group_task(task, todo.size(), -1, false, "thumbnails"))
	set_process(true)


func request_one(path: String) -> void:
	request(PackedStringArray([path]))


func get_cached(path: String) -> Texture2D:
	return _memory.get(path)


func is_loading() -> bool:
	return not _in_flight.is_empty()


func _process(_delta: float) -> void:
	_inbox.mutex.lock()
	var batch := _inbox.done
	_inbox.done = []
	_inbox.mutex.unlock()
	# Textures must be created on the main thread.
	for pair in batch:
		var path: String = pair[0]
		var img: Image = pair[1]
		var tex: Texture2D = ImageTexture.create_from_image(img) if img != null else null
		_memory[path] = tex
		_in_flight.erase(path)
		thumb_ready.emit(path, tex)
	for gid in _groups.duplicate():
		if WorkerThreadPool.is_group_task_completed(gid):
			WorkerThreadPool.wait_for_group_task_completion(gid)
			_groups.erase(gid)
	if _groups.is_empty() and batch.is_empty():
		set_process(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_wait_all()


func _exit_tree() -> void:
	_wait_all()


func _wait_all() -> void:
	for gid in _groups:
		WorkerThreadPool.wait_for_group_task_completion(gid)
	_groups.clear()


static func _work(i: int, todo: PackedStringArray, dir: String, size_px: int, inbox: _Inbox) -> void:
	var img := load_thumb(todo[i], dir, size_px)
	inbox.mutex.lock()
	inbox.done.append([todo[i], img])
	inbox.mutex.unlock()


## Worker-thread safe: touches only its own Image and cache file.
static func load_thumb(path: String, cache_dir: String, size_px: int) -> Image:
	if not FileAccess.file_exists(path):
		return null
	var key := "%s|%d|%d|%d" % [path, FileAccess.get_modified_time(path), FileAccess.get_size(path), size_px]
	var cached := cache_dir.path_join(key.md5_text() + ".png")
	if FileAccess.file_exists(cached):
		var hit := Image.load_from_file(cached)
		if hit != null and not hit.is_empty():
			return hit
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	# Halving first keeps outlines crisp and is much cheaper than Lanczos.
	while maxi(img.get_width(), img.get_height()) >= size_px * 2:
		img.shrink_x2()
	var k := float(size_px) / maxi(img.get_width(), img.get_height())
	if k < 1.0:
		img.resize(maxi(1, roundi(img.get_width() * k)), maxi(1, roundi(img.get_height() * k)), Image.INTERPOLATE_BILINEAR)
	img.save_png(cached)
	return img
