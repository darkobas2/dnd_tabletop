extends SceneTree

## Headless test for ThumbnailLoader: async decode, disk + memory cache, bad paths.

var _passed := 0
var _failed := 0


func _check(ok: bool, label: String) -> void:
	if ok:
		_passed += 1
		print("PASS  ", label)
	else:
		_failed += 1
		print("FAIL  ", label)


func _init() -> void:
	await process_frame
	var base := ProjectSettings.globalize_path("res://../").simplify_path()
	var paths := PackedStringArray()
	for folder in ["monster_tokens", "player_sprites"]:
		var dir := DirAccess.open(base.path_join(folder))
		if dir == null:
			continue
		for f in dir.get_files():
			if f.get_extension().to_lower() in ["png", "jpg", "jpeg", "webp"]:
				paths.append(base.path_join(folder).path_join(f))
			if paths.size() >= 40:
				break
	_check(paths.size() >= 10, "found token images to thumbnail (%d)" % paths.size())
	var missing := base.path_join("monster_tokens/__does_not_exist__.png")
	paths.append(missing)

	var loader := ThumbnailLoader.new(64)
	root.add_child(loader)
	var got := {}
	loader.thumb_ready.connect(func(p: String, tex: Texture2D) -> void: got[p] = tex)

	var t0 := Time.get_ticks_msec()
	var worst_frame := 0
	loader.request(paths)
	_check(Time.get_ticks_msec() - t0 < 50, "request() returns immediately")
	var frame_start := Time.get_ticks_msec()
	while got.size() < paths.size() and Time.get_ticks_msec() - t0 < 20000:
		await process_frame
		var now := Time.get_ticks_msec()
		worst_frame = maxi(worst_frame, now - frame_start)
		frame_start = now
	_check(got.size() == paths.size(), "every request answered (%d/%d)" % [got.size(), paths.size()])
	_check(got.get(missing, "x") == null, "missing file yields a null texture")
	var ok_sizes := true
	for p in paths:
		if p == missing:
			continue
		var tex: Texture2D = got.get(p)
		if tex == null or maxi(tex.get_width(), tex.get_height()) > 64:
			ok_sizes = false
	_check(ok_sizes, "thumbnails exist and are at most 64 px")
	print("  cold load: %d ms, worst frame %d ms" % [Time.get_ticks_msec() - t0, worst_frame])

	# Memory cache: answered synchronously.
	var sync_hits := [0]
	var counter := func(_p: String, _t: Texture2D) -> void: sync_hits[0] += 1
	loader.thumb_ready.connect(counter)
	loader.request(PackedStringArray([paths[0], paths[1]]))
	_check(sync_hits[0] == 2, "memory cache answers synchronously")
	loader.thumb_ready.disconnect(counter)

	# Disk cache: a fresh loader finds the cached PNGs.
	var cache_files := DirAccess.get_files_at(ThumbnailLoader.CACHE_DIR)
	_check(cache_files.size() >= paths.size() - 1, "disk cache written (%d files)" % cache_files.size())
	var loader2 := ThumbnailLoader.new(64)
	root.add_child(loader2)
	var got2 := {}
	loader2.thumb_ready.connect(func(p: String, tex: Texture2D) -> void: got2[p] = tex)
	var t1 := Time.get_ticks_msec()
	loader2.request(paths)
	while got2.size() < paths.size() and Time.get_ticks_msec() - t1 < 20000:
		await process_frame
	_check(got2.size() == paths.size(), "second loader answered from the disk cache")
	print("  warm load: %d ms" % (Time.get_ticks_msec() - t1))

	loader.queue_free()
	loader2.queue_free()
	await process_frame
	print("%d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
