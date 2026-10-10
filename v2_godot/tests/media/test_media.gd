extends SceneTree
## Media tests: MediaFiles, the Media autoload (detection, a short transcode, queue and cancel, posters, missing
## ffmpeg), the living-map analyzer and settings on real maps, MapLayer for still, video and GIF maps, the living
## layer. Reads ../map_library, writes only user://test_media.

const SANDBOX := "user://test_media"

var failures := 0
var passes := 0
var lib := ""
var sandbox := ""
var media: MediaService


func _init() -> void:
	await process_frame
	lib = ProjectSettings.globalize_path("res://../map_library").simplify_path()
	sandbox = ProjectSettings.globalize_path(SANDBOX)
	_rm_tree(sandbox)
	DirAccess.make_dir_recursive_absolute(sandbox)
	media = root.get_node_or_null(^"Media") as MediaService
	check(media != null, "Media autoload is registered and is a MediaService")
	if media == null:
		quit(1)
		return
	media.video_cache_dir = SANDBOX + "/video_cache"
	media.poster_cache_dir = SANDBOX + "/poster_cache"
	var t0 := Time.get_ticks_msec()
	test_media_files()
	await test_tools()
	await test_transcode()
	await test_queue_and_cancel()
	await test_posters_and_info()
	await test_missing_ffmpeg()
	await test_analyzer()
	await test_map_layer_static()
	await test_map_layer_video()
	await test_map_layer_gif()
	await test_map_layer_webm_and_720p()
	await test_map_layer_living()
	await test_map_layer_corrupt()
	print("\n%d passed, %d failed (%.1f s)" % [passes, failures, (Time.get_ticks_msec() - t0) / 1000.0])
	quit(1 if failures > 0 else 0)


func check(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		passes += 1
		print("PASS  ", name)
	else:
		failures += 1
		print("FAIL  ", name, ("  -- " + detail) if detail != "" else "")


## The args of the first emission (whose first argument == [param key] when given), or null on timeout.
func wait_signal(sig: Signal, timeout_s: float, key: Variant = null) -> Variant:
	var box := {"args": null}
	var cb := func(a: Variant = null, b: Variant = null) -> void:
		if box.args == null and (key == null or a == key):
			box.args = [a, b]
	sig.connect(cb)
	var until := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while box.args == null and Time.get_ticks_msec() < until:
		await process_frame
	sig.disconnect(cb)
	return box.args


func wait_until(cond: Callable, timeout_s: float) -> bool:
	var until := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while not cond.call():
		if Time.get_ticks_msec() > until:
			return false
		await process_frame
	return true


func frames(n: int) -> void:
	for i in n:
		await process_frame


func ffmpeg(args: PackedStringArray) -> int:
	return OS.execute("ffmpeg", PackedStringArray(["-hide_banner", "-nostdin", "-loglevel", "error", "-y"]) + args, [], true)


func ffprobe_stream(path: String) -> String:
	var out := []
	OS.execute("ffprobe", PackedStringArray(["-v", "error", "-select_streams", "v:0", "-show_entries",
		"stream=codec_name,width,height:format=duration", "-of", "compact=p=0:nk=1", "file:" + path]), out, true)
	return str(out[0]).strip_edges() if out.size() > 0 else ""


func copy_file(from: String, to: String) -> void:
	SafeFiles.copy_file(from, to)


func _rm_tree(path: String) -> void:
	SafeFiles.remove_tree(path)


func count_signal(sig: Signal) -> Dictionary:
	var box := {"n": 0, "args": []}
	sig.connect(func(a: Variant = null, _b: Variant = null) -> void:
		box.n += 1
		box.args.append(a))
	return box


func test_media_files() -> void:
	print("\n== MediaFiles")
	var jpg := lib.path_join("Forest/Witchs Herbgarden - 32x22.jpg")
	var gif := lib.path_join("Coast/Ship Graveyard.jpg")
	var mp4 := lib.path_join("Swamp/veo3_test1_fhd.mp4")
	check(MediaFiles.sniff(jpg).kind == MediaFiles.KIND_IMAGE and MediaFiles.sniff(jpg).format == "jpeg", "sniff: jpeg map")
	check(MediaFiles.sniff(gif).kind == MediaFiles.KIND_GIF, "sniff: 'Ship Graveyard.jpg' is really a GIF",
		str(MediaFiles.sniff(gif)))
	check(MediaFiles.sniff(mp4).kind == MediaFiles.KIND_VIDEO and MediaFiles.sniff(mp4).format == "mp4", "sniff: mp4 video")
	check(MediaFiles.sniff(lib.path_join("nope/missing.jpg")).kind == MediaFiles.KIND_MISSING, "sniff: missing file")
	# PNG named .jpg, and garbage named .jpg
	var png_jpg := sandbox.path_join("png_named.jpg")
	var small := Image.create(64, 40, false, Image.FORMAT_RGB8)
	small.fill(Color(0.2, 0.5, 0.3))
	small.save_png(png_jpg)
	check(MediaFiles.sniff(png_jpg).format == "png", "sniff: PNG named .jpg detected as png")
	var r := MediaFiles.load_image_file(png_jpg)
	check(r.ok and r.image.get_width() == 64, "load_image_file decodes a PNG named .jpg", str(r.get("error", "")))
	var garbage := sandbox.path_join("garbage.jpg")
	var f := FileAccess.open(garbage, FileAccess.WRITE)
	f.store_string("this is not an image at all, just text pretending to be one")
	f.close()
	check(MediaFiles.sniff(garbage).kind == MediaFiles.KIND_UNKNOWN, "sniff: text named .jpg is unknown")
	# headers
	var mi := MediaFiles.probe_mp4(mp4)
	check(mi.get("width") == 1920 and mi.get("height") == 1080 and absf(float(mi.get("duration", 0)) - 8.0) < 0.05,
		"probe_mp4: 1920x1080, 8 s from the track/movie headers", str(mi))
	var gi := MediaFiles.probe_gif(gif)
	check(gi.get("width") == 795 and gi.get("height") == 555 and gi.get("frames") == 20
		and float(gi.get("duration", 0)) > 3.5 and float(gi.get("duration", 0)) < 4.5, "probe_gif: 795x555, 20 frames, ~4 s", str(gi))
	check(MediaFiles.probe_gif(gif, 2).get("frames") == 2, "probe_gif(max_frames=2) stops early")
	# cache keys: md5(path|mtime|size), stable, change with the file
	var copy := sandbox.path_join("key_test.jpg")
	copy_file(jpg, copy)
	var k1 := MediaFiles.cache_key(copy)
	var expect := ("%s|%d|%d" % [copy, FileAccess.get_modified_time(copy), FileAccess.get_size(copy)]).md5_text()
	check(k1 == expect and k1.length() == 32, "cache_key == md5(path|mtime|size)")
	check(MediaFiles.cache_key(copy) == k1, "cache_key is stable")
	var fa := FileAccess.open(copy, FileAccess.READ_WRITE)
	fa.seek_end()
	fa.store_8(0)
	fa.close()
	check(MediaFiles.cache_key(copy) != k1, "cache_key changes when the file changes")
	check(MediaFiles.cache_key(sandbox.path_join("none.mp4")) == "", "cache_key of a missing file is empty")
	check(MediaFiles.normalize_path("user://a/../b.mp4") == ProjectSettings.globalize_path("user://b.mp4"),
		"normalize_path globalizes and simplifies")
	check(MediaFiles.find_poster_sidecar(mp4) == lib.path_join("Swamp/veo3_test1_fhd.poster.jpg"), "sidecar poster found")


func test_tools() -> void:
	print("\n== ffmpeg detection")
	var t0 := Time.get_ticks_msec()
	if not media.is_tools_ready():
		await wait_signal(media.tools_detected, 15.0)
	check(media.is_tools_ready(), "detection finished (non-blocking, %d ms after the first frame)" % (Time.get_ticks_msec() - t0))
	check(media.has_ffmpeg(), "ffmpeg with libtheora detected", media.get_tools_error())
	check(media.has_ffprobe(), "ffprobe detected")
	check(media.get_tools_error() == "", "no tools error")


func test_transcode() -> void:
	print("\n== transcode (2 s cut of the Swamp sample)")
	var clip := sandbox.path_join("clips/clip2s.mp4")
	DirAccess.make_dir_recursive_absolute(clip.get_base_dir())
	var code := ffmpeg(PackedStringArray(["-t", "2", "-i", lib.path_join("Swamp/veo3_test1_fhd.mp4"), "-c", "copy", "-an", clip]))
	check(code == 0 and FileAccess.file_exists(clip), "made the 2 s clip")
	check(media.is_video_file(clip) and media.get_playable(clip) == "", "clip is a video without a cached .ogv yet")
	var progress: Array[float] = []
	var on_progress := func(p: String, frac: float) -> void:
		if p == clip:
			progress.append(frac)
	media.transcode_progress.connect(on_progress)
	var started := count_signal(media.transcode_started)
	var t0 := Time.get_ticks_msec()
	media.request_playable(clip)
	check(media.is_transcoding(clip), "request queued a transcode")
	var res: Variant = await wait_signal(media.playable_ready, 90.0, clip)
	media.transcode_progress.disconnect(on_progress)
	var secs := (Time.get_ticks_msec() - t0) / 1000.0
	check(res != null, "playable_ready for the clip (%.1f s)" % secs)
	if res == null:
		return
	var ogv: String = res[1]
	var expect := ProjectSettings.globalize_path(SANDBOX + "/video_cache").path_join(MediaFiles.cache_key(clip) + ".ogv")
	check(ogv == expect, "cached as video_cache/<md5(path|mtime|size)>.ogv", ogv)
	check(FileAccess.file_exists(ogv) and FileAccess.get_size(ogv) > 10000, "the .ogv exists")
	check(not FileAccess.file_exists(ogv + ".part"), "no .part left behind")
	check(started.n == 1, "transcode_started emitted once")
	var mid := progress.filter(func(v: float) -> bool: return v > 0.0 and v < 1.0)
	check(progress.size() >= 2 and mid.size() >= 1 and progress[-1] == 1.0, "progress reported (%d updates, last %.2f)" % [progress.size(), progress[-1] if progress.size() > 0 else -1.0])
	var sorted := progress.duplicate()
	sorted.sort()
	check(sorted == progress, "progress is monotonic")
	var probe := ffprobe_stream(ogv)
	check(probe.begins_with("theora|1920|1080"), "ffprobe: theora 1920x1080", probe)
	var st := VideoStreamTheora.new()
	st.file = ogv
	var vp := VideoStreamPlayer.new()
	vp.stream = st
	check(absf(vp.get_stream_length() - 2.0) < 0.2, "Godot opens the .ogv (length %.2f s)" % vp.get_stream_length())
	vp.free()
	# second request: served from the cache, no new process
	var t1 := Time.get_ticks_msec()
	media.request_playable(clip)
	check(not media.is_transcoding(clip), "cached: no new transcode")
	var res2: Variant = await wait_signal(media.playable_ready, 2.0, clip)
	check(res2 != null and res2[1] == ogv and Time.get_ticks_msec() - t1 < 500, "cached playable_ready arrives at once")


func test_queue_and_cancel() -> void:
	print("\n== queue (one at a time) and cancel")
	var clip := sandbox.path_join("clips/clip2s.mp4")
	var b := sandbox.path_join("clips/clip_b.mp4")
	var c := sandbox.path_join("clips/clip_c.mp4")
	copy_file(clip, b)
	copy_file(clip, c)
	var fails := {}
	var on_fail := func(p: String, e: String) -> void:
		fails[p] = e
	var started: Array[String] = []
	var on_start := func(p: String) -> void:
		started.append(p)
	media.playable_failed.connect(on_fail)
	media.transcode_started.connect(on_start)
	media.request_playable(b)
	media.request_playable(c)
	check(media.get_transcode_queue().size() == 2, "both requests are queued at once")
	await wait_until(func() -> bool: return started.size() >= 1, 10.0)
	check(started.size() == 1 and started[0] == b, "first request starts first", str(started))
	var q := media.get_transcode_queue()
	check(q.size() == 2 and q[0].state == &"running" and q[1].state == &"queued" and q[1].path == c,
		"second transcode waits in the queue (one at a time)", str(q))
	await frames(10)
	media.cancel(b)
	var ok_b := await wait_until(func() -> bool: return fails.has(b), 5.0)
	check(ok_b and fails.get(b) == MediaService.ERR_CANCELLED, "cancel(running) -> playable_failed(cancelled)", str(fails))
	var part_b := ProjectSettings.globalize_path(SANDBOX + "/video_cache").path_join(MediaFiles.cache_key(b) + ".ogv.part")
	check(not FileAccess.file_exists(part_b) and media.get_playable(b) == "", "cancelled transcode leaves no files")
	await wait_until(func() -> bool: return started.size() >= 2, 10.0)
	check(started.size() == 2 and started[1] == c, "next queued transcode starts after the cancel", str(started))
	media.cancel(c)
	var ok_c := await wait_until(func() -> bool: return fails.has(c), 5.0)
	check(ok_c and fails.get(c) == MediaService.ERR_CANCELLED, "cancel of the second transcode")
	# a queued job nobody waits for is dropped by abandon(); cancel() of a queued job
	media.request_playable(b)
	media.request_playable(c)
	fails.clear()
	media.abandon(c)
	var dropped := await wait_until(func() -> bool: return fails.has(c), 3.0)
	check(dropped and media.get_transcode_queue().size() == 1, "abandon() drops a queued transcode nobody waits for")
	media.cancel(b)
	await wait_until(func() -> bool: return fails.has(b), 5.0)
	check(await wait_until(func() -> bool: return media.get_transcode_queue().is_empty(), 5.0), "queue empty after the cancels")
	media.playable_failed.disconnect(on_fail)
	media.transcode_started.disconnect(on_start)


func test_posters_and_info() -> void:
	print("\n== posters and video info")
	var gif := lib.path_join("Coast/Ship Graveyard.jpg")
	var mp4 := lib.path_join("Swamp/veo3_test1_fhd.mp4")
	check(media.get_poster(gif) == null, "GIF map has no poster before extraction")
	media.request_poster(gif)
	var res: Variant = await wait_signal(media.poster_ready, 20.0, gif)
	check(res != null and res[1] is Texture2D and res[1].get_size() == Vector2(795, 555), "ffmpeg poster of the GIF map (795x555)",
		str(res))
	var pp := media.get_poster_path(gif)
	check(pp.begins_with(ProjectSettings.globalize_path(SANDBOX + "/poster_cache")) and FileAccess.file_exists(pp)
		and not FileAccess.file_exists(pp + ".part"), "poster cached in poster_cache/<md5>.jpg", pp)
	var side := media.get_poster(mp4)
	check(side != null and side.get_size() == Vector2(560, 315), "sidecar .poster.jpg used for the Swamp video")
	check(media.get_poster_path(mp4).ends_with("veo3_test1_fhd.poster.jpg"), "get_poster_path -> sidecar")
	var info := media.get_video_info(mp4)
	check(info.get("ok", false) and info.width == 1920 and info.height == 1080 and info.source == "header",
		"get_video_info from the mp4 header", str(info))
	# ffprobe path (formats without a header parser): the cached .ogv
	var ogv := media.get_playable(sandbox.path_join("clips/clip2s.mp4"))
	media.request_video_info(ogv)
	var vi: Variant = await wait_signal(media.video_info_ready, 10.0, ogv)
	check(vi != null and vi[1].get("ok", false) and vi[1].width == 1920 and vi[1].height == 1080 and vi[1].source == "ffprobe",
		"request_video_info via ffprobe", str(vi))


func test_missing_ffmpeg() -> void:
	print("\n== ffmpeg missing")
	var svc := MediaService.new()
	svc.ffmpeg_path = "/nonexistent/bin/ffmpeg"
	svc.ffprobe_path = "/nonexistent/bin/ffprobe"
	svc.video_cache_dir = SANDBOX + "/cache_missing"
	svc.poster_cache_dir = SANDBOX + "/cache_missing_posters"
	svc.name = "MediaNoFfmpeg"
	root.add_child(svc)
	var det: Variant = await wait_signal(svc.tools_detected, 10.0)
	check(det != null and det[0] == false and String(det[1]).contains("not found"), "missing ffmpeg is detected with a clear message",
		str(det))
	var clip := sandbox.path_join("clips/clip_b.mp4")
	svc.request_playable(clip)
	var pf: Variant = await wait_signal(svc.playable_failed, 5.0, clip)
	check(pf != null and String(pf[1]).contains("ffmpeg was not found"), "request_playable fails with the ffmpeg message", str(pf))
	var gif := lib.path_join("Coast/Ship Graveyard.jpg")
	svc.request_poster(gif)
	var pof: Variant = await wait_signal(svc.poster_failed, 5.0, gif)
	check(pof != null, "request_poster (no sidecar) fails without ffmpeg")
	check(svc.get_video_info(clip).get("width") == 1920, "header-based video info works without ffmpeg")
	# MapLayer with this service: poster + native size, status unavailable, never map_failed
	var poster_clip := sandbox.path_join("clips/nof/clip_nf.mp4")
	copy_file(clip, poster_clip)
	copy_file(lib.path_join("Swamp/veo3_test1_fhd.poster.jpg"), sandbox.path_join("clips/nof/clip_nf.poster.jpg"))
	var ml := MapLayer.new()
	root.add_child(ml)
	ml.set_media_service(svc)
	var ready_box := count_signal(ml.map_ready)
	var fail_box := count_signal(ml.map_failed)
	var statuses: Array = []
	ml.video_status_changed.connect(func(s: StringName, d: String) -> void: statuses.append([s, d]))
	ml.load_map(poster_clip)
	await wait_until(func() -> bool: return statuses.any(func(x: Array) -> bool: return x[0] == MapLayer.STATUS_UNAVAILABLE), 5.0)
	await frames(3)
	check(ready_box.n == 1 and ready_box.args[0] == Vector2(1920, 1080) and fail_box.n == 0,
		"no ffmpeg: video map still becomes ready at its native size", "ready=%s failed=%s" % [ready_box, fail_box])
	check(ml.get_map_texture() != null and ml.get_map_texture().get_size() == Vector2(560, 315), "poster shown as a still map")
	var unavailable := statuses.filter(func(x: Array) -> bool: return x[0] == MapLayer.STATUS_UNAVAILABLE)
	check(unavailable.size() == 1 and String(unavailable[0][1]).contains("ffmpeg"), "status 'unavailable' explains why", str(statuses))
	# a GIF map without ffmpeg has nothing to show -> map_failed
	var ml2 := MapLayer.new()
	root.add_child(ml2)
	ml2.set_media_service(svc)
	var fail2 := count_signal(ml2.map_failed)
	ml2.load_map(gif)
	await wait_until(func() -> bool: return fail2.n > 0, 5.0)
	check(fail2.n == 1 and String(fail2.args[0]).contains("ffmpeg"), "animated GIF without ffmpeg -> map_failed with the reason",
		str(fail2.args))
	ml.queue_free()
	ml2.queue_free()
	svc.queue_free()
	await frames(2)


func test_analyzer() -> void:
	print("\n== living map analyzer")
	var cache := ProjectSettings.globalize_path(SANDBOX + "/living_maps")
	var cases := [["Forest/Witchs Herbgarden - 32x22.jpg", Vector2(32, 22)], ["Road/Shattered Bridge - 22x16.jpg", Vector2(22, 16)]]
	var results := {}
	for c in cases:
		var p := lib.path_join(c[0])
		var img := Image.load_from_file(p)
		var map_size := Vector2(img.get_width(), img.get_height())
		var box := {"r": null}
		var t0 := Time.get_ticks_msec()
		media.run_async(LivingMapAnalyzer.prepare.bind(p, cache, map_size, c[1], true), func(res: Variant) -> void: box.r = res)
		await wait_until(func() -> bool: return box.r != null, 20.0)
		var r: Dictionary = box.r if box.r is Dictionary else {}
		var ms := Time.get_ticks_msec() - t0
		check(r.get("ok", false) and r.get("cached") == false and r.mask is Image and r.noise is Image,
			"%s analyzed on a worker thread in %d ms" % [String(c[0]).get_file(), ms], str(r.get("error", "")))
		if not r.get("ok", false):
			continue
		check(maxi(r.mask.get_width(), r.mask.get_height()) == 256, "mask is 256 px on the long side")
		var key := LivingMapAnalyzer.cache_key(p)
		check(FileAccess.file_exists(cache.path_join(key + ".png")) and FileAccess.file_exists(cache.path_join(key + ".json")),
			"mask cached in user://.../living_maps/<md5>.png + .json")
		var inside := true
		for h in r.derived.hotspots:
			inside = inside and Rect2(Vector2.ZERO, map_size).has_point(h.pos)
		for pt in r.derived.fire_points:
			inside = inside and Rect2(Vector2.ZERO, map_size).has_point(pt)
		check(inside, "hotspots and emission points lie inside the map")
		results[c[0]] = r
		# second run: cache hit
		var box2 := {"r": null}
		media.run_async(LivingMapAnalyzer.prepare.bind(p, cache, map_size, c[1], false), func(r2: Variant) -> void: box2.r = r2)
		await wait_until(func() -> bool: return box2.r != null, 10.0)
		var same := true
		for k in r.coverage:
			same = same and absf(float(box2.r.coverage.get(k, -1.0)) - float(r.coverage[k])) < 1e-9
		check(box2.r.get("cached") == true and same, "second analysis is a cache hit with the same coverage", str(box2.r.get("coverage")))
	var witch: Dictionary = results.get(cases[0][0], {})
	var lava: Dictionary = results.get(cases[1][0], {})
	if not witch.is_empty():
		check(witch.coverage.foliage > 0.15 and witch.coverage.fire < 0.01, "Witchs Herbgarden: foliage map", str(witch.coverage))
		var a := LivingMapSettings.auto_from_analysis(witch.coverage, witch.derived.hotspots, false)
		check(a.foliage == 1.0 and a.fire == 0.0 and a.clouds > 0.0 and a.enabled, "auto settings: foliage on, fire off, clouds (outdoor)", str(a))
	if not lava.is_empty():
		check(lava.coverage.fire > 0.05 and lava.derived.hotspots.size() >= 5, "Shattered Bridge: lava + hotspots",
			"%s hotspots=%d" % [lava.coverage, lava.derived.hotspots.size()])
		var a2 := LivingMapSettings.auto_from_analysis(lava.coverage, lava.derived.hotspots, false)
		check(a2.fire == 1.0 and a2.embers and a2.lights, "auto settings: fire, embers and lights on", str(a2))
		var av := LivingMapSettings.auto_from_analysis(lava.coverage, lava.derived.hotspots, true)
		check(av.fire == 0.0 and not av.embers and not av.enabled, "video maps keep shader layers off by default")
	var pool := lib.path_join("Swamp/Hidden Pool - 16x22.jpg")
	var pimg := Image.load_from_file(pool)
	var pr := LivingMapAnalyzer.prepare(pool, cache, Vector2(pimg.get_width(), pimg.get_height()), Vector2(16, 11), false)
	var pa := LivingMapSettings.auto_from_analysis(pr.coverage, pr.derived.hotspots, false)
	check(pa.water == 1.0 and pa.fire == 0.0 and not pa.lights and not pa.embers,
		"Hidden Pool: water on; orange flowers do not count as fire", "%s %s" % [pr.coverage, pa])
	# Fire needs an emissive look: flat red objects stay still, braziers keep their embers and lights.
	for fc: Array in [["Forest/Mushroom Village - 43x29.jpg", false, "red mushroom caps"],
			["Forest/Meadow Picnic - 16x22.jpg", false, "a red picnic blanket"], ["Castle/Fighting Pit.jpg", true, "braziers"]]:
		var fp := lib.path_join(fc[0])
		if not FileAccess.file_exists(fp):
			check(true, "%s not in this library (skipped)" % fc[0])
			continue
		var fimg := Image.load_from_file(fp)
		var fsize := Vector2(fimg.get_width(), fimg.get_height())
		var dims := GridGeometry.filename_dims(fp.get_file())
		var fgrid := Vector2(dims) if dims.x > 0 else Vector2(20, GridGeometry.rows_for(20, fsize))
		var fr := LivingMapAnalyzer.prepare(fp, cache, fsize, fgrid, false)
		var fa := LivingMapSettings.auto_from_analysis(fr.coverage, fr.derived.hotspots, false)
		if fc[1]:
			check(fa.fire == 1.0 and fa.embers and fa.lights, "%s: %s keep fire, embers and lights" % [String(fc[0]).get_file(), fc[2]],
				"%s %s" % [fr.coverage, fa])
		else:
			check(fa.fire == 0.0 and not fa.embers and not fa.lights and fr.coverage.fire < LivingMapSettings.MIN_FIRE,
				"%s: no fire flicker, embers or lights from %s" % [String(fc[0]).get_file(), fc[2]], "%s %s" % [fr.coverage, fa])
	var s := LivingMapSettings.sanitize({"max_lights": 12.0, "weather": "RAIN", "water": 5, "enabled": "true",
		"custom_key": {"x": 1}, "fog": "thick", "clouds": -1})
	check(s.max_lights == 12 and typeof(s.max_lights) == TYPE_INT and s.weather == "rain" and s.water == 2.0 and s.enabled == true
		and s.custom_key == {"x": 1} and not s.has("fog") and s.clouds == 0.0, "settings sanitize: types, ranges, enums, unknown keys", str(s))
	check(LivingMapSettings.sanitize({"weather": "tornado"}).is_empty(), "invalid weather is dropped")
	check(LivingMapSettings.describe().size() == LivingMapSettings.SCHEMA.size(), "describe() lists every setting")


func test_map_layer_static() -> void:
	print("\n== MapLayer: static maps")
	var ml := MapLayer.new()
	root.add_child(ml)
	var ready := count_signal(ml.map_ready)
	var failed := count_signal(ml.map_failed)
	var p := lib.path_join("Forest/Witchs Herbgarden - 32x22.jpg")
	var img := Image.load_from_file(p)
	ml.load_map(p)
	check(ready.n == 0 and failed.n == 0, "map_ready is never emitted synchronously")
	await wait_until(func() -> bool: return ready.n > 0 or failed.n > 0, 10.0)
	await frames(5)
	check(ready.n == 1 and failed.n == 0 and ready.args[0] == Vector2(img.get_width(), img.get_height()),
		"map_ready once with the native size %s" % [ready.args], "failed=%s" % [failed.args])
	check(ml.get_map_size() == Vector2(img.get_width(), img.get_height()) and not ml.is_video() and ml.is_ready(), "get_map_size / is_video")
	var tex := ml.get_map_texture()
	check(tex != null and tex.get_size() == ml.get_map_size() and ml.position == Vector2.ZERO, "texture at native size, anchored at (0,0)")
	# PNG content named .jpg
	ml.load_map(sandbox.path_join("png_named.jpg"))
	await wait_until(func() -> bool: return ready.n > 1 or failed.n > 0, 10.0)
	check(ready.n == 2 and ready.args[1] == Vector2(64, 40), "a PNG named .jpg loads (content sniffing)")
	ml.load_map(sandbox.path_join("does_not_exist.jpg"))
	await wait_until(func() -> bool: return failed.n > 0, 5.0)
	check(failed.n == 1 and String(failed.args[0]).contains("not found"), "missing file -> map_failed", str(failed.args))
	ml.load_map(sandbox.path_join("garbage.jpg"))
	await wait_until(func() -> bool: return failed.n > 1, 5.0)
	check(failed.n == 2 and String(failed.args[1]).contains("Unsupported"), "garbage file -> map_failed", str(failed.args))
	check(ml.get_map_size() == Vector2.ZERO and not ml.is_ready(), "no size after a failure")
	# a stale result of a replaced load is dropped
	ml.load_map(p)
	ml.load_map(sandbox.path_join("png_named.jpg"))
	await wait_until(func() -> bool: return ready.n > 2, 10.0)
	await frames(10)
	check(ready.n == 3 and ready.args[2] == Vector2(64, 40), "only the last load_map reports")
	ml.queue_free()
	await frames(1)


func test_map_layer_video() -> void:
	print("\n== MapLayer: video maps")
	# cached clip: map_ready(native) once, then playing with the live texture
	var ml := MapLayer.new()
	root.add_child(ml)
	var ready := count_signal(ml.map_ready)
	var textures := count_signal(ml.texture_changed)
	var statuses: Array = []
	ml.video_status_changed.connect(func(s: StringName, _d: String) -> void: statuses.append(s))
	ml.load_map(sandbox.path_join("clips/clip2s.mp4"))
	var playing := await wait_until(func() -> bool: return ml.get_video_status() == MapLayer.STATUS_PLAYING, 10.0)
	await frames(5)
	check(playing and ready.n == 1 and ready.args[0] == Vector2(1920, 1080), "cached video: map_ready(1920x1080) once, then playing",
		"ready=%s status=%s" % [ready.args, statuses])
	check(ml.is_video() and ml.get_map_size() == Vector2(1920, 1080), "is_video / native size")
	var vt := ml.get_map_texture()
	check(vt != null and vt.get_size() == Vector2(1920, 1080), "live video texture shown")
	check(textures.n >= 1 and textures.args[-1] == vt, "texture_changed announced the video texture")
	check(statuses.has(MapLayer.STATUS_PREPARING) and statuses[-1] == MapLayer.STATUS_PLAYING, "status: preparing -> playing", str(statuses))
	var vsp: VideoStreamPlayer = ml.get_node_or_null(^"MapVideo")
	check(vsp != null and not vsp.visible and vsp.loop and vsp.is_playing(), "hidden looping VideoStreamPlayer")
	# uncached copy with a sidecar poster: poster first (scaled to native size), then the video; size never changes
	var fresh := sandbox.path_join("clips/fresh/clip_fresh.mp4")
	copy_file(sandbox.path_join("clips/clip2s.mp4"), fresh)
	copy_file(lib.path_join("Swamp/veo3_test1_fhd.poster.jpg"), sandbox.path_join("clips/fresh/clip_fresh.poster.jpg"))
	statuses.clear()
	var progress := count_signal(ml.transcode_progress)
	ml.load_map(fresh)
	await wait_until(func() -> bool: return ready.n > 1, 5.0)
	var pt := ml.get_map_texture()
	var sprite: Sprite2D = ml.get_node(^"MapSprite")
	check(ready.n == 2 and ready.args[1] == Vector2(1920, 1080), "uncached video: map_ready(native) before the transcode")
	check(pt != null and pt.get_size() == Vector2(560, 315) and sprite.scale.is_equal_approx(Vector2(1920.0 / 560.0, 1080.0 / 315.0)),
		"poster shown immediately, scaled to the native size", "tex=%s scale=%s" % [pt.get_size() if pt else Vector2.ZERO, sprite.scale])
	check(ml.get_video_status() == MapLayer.STATUS_PREPARING, "status preparing while converting")
	var ok := await wait_until(func() -> bool: return ml.get_video_status() == MapLayer.STATUS_PLAYING, 90.0)
	await frames(5)
	check(ok and ml.get_map_texture().get_size() == Vector2(1920, 1080) and sprite.scale == Vector2.ONE, "swapped to the video when the .ogv was ready")
	check(ready.n == 2 and ml.get_map_size() == Vector2(1920, 1080), "map size unchanged (no second map_ready)")
	check(progress.n >= 1, "transcode_progress forwarded (%d updates)" % progress.n)
	# load a static map while a video plays: the player is freed
	ml.load_map(lib.path_join("Forest/Witchs Herbgarden - 32x22.jpg"))
	await wait_until(func() -> bool: return ready.n > 2, 10.0)
	await frames(2)
	check(ml.get_node_or_null(^"MapVideo") == null and not ml.is_video(), "switching maps frees the video player")
	ml.queue_free()
	await frames(1)


func test_map_layer_gif() -> void:
	print("\n== MapLayer: GIF disguised as .jpg")
	var ml := MapLayer.new()
	root.add_child(ml)
	var ready := count_signal(ml.map_ready)
	ml.load_map(lib.path_join("Coast/Ship Graveyard.jpg"))
	await wait_until(func() -> bool: return ready.n > 0, 10.0)
	check(ready.n == 1 and ready.args[0] == Vector2(795, 555) and ml.is_video(), "animated GIF map: map_ready(795x555), treated as video")
	var ok := await wait_until(func() -> bool: return ml.get_video_status() == MapLayer.STATUS_PLAYING, 60.0)
	check(ok and ml.get_map_texture().get_size() == Vector2(795, 555), "GIF converted to Theora and playing")
	ml.queue_free()
	await frames(1)


func test_map_layer_webm_and_720p() -> void:
	print("\n== MapLayer: WebM (size via ffprobe) and a downscaled transcode")
	var webm := sandbox.path_join("clips/webm/test.webm")
	DirAccess.make_dir_recursive_absolute(webm.get_base_dir())
	var code := ffmpeg(PackedStringArray(["-f", "lavfi", "-i", "testsrc=size=320x180:rate=24", "-t", "1",
		"-c:v", "libvpx", "-b:v", "300k", webm]))
	check(code == 0 and MediaFiles.sniff(webm).format == "webm" and media.get_video_info(webm).is_empty(),
		"test WebM made; its size is not in any header we parse")
	var ml := MapLayer.new()
	root.add_child(ml)
	var ready := count_signal(ml.map_ready)
	ml.load_map(webm)
	await wait_until(func() -> bool: return ready.n > 0, 15.0)
	check(ready.n == 1 and ready.args[0] == Vector2(320, 180), "WebM: native size from ffprobe", str(ready.args))
	var ok := await wait_until(func() -> bool: return ml.get_video_status() == MapLayer.STATUS_PLAYING, 30.0)
	check(ok and ml.get_map_texture().get_size() == Vector2(320, 180), "WebM converted and playing")
	# transcode_max_height: a smaller cache variant, but the map keeps its native size (sprite scaled up)
	var small := sandbox.path_join("clips/small/clip_small.mp4")
	copy_file(sandbox.path_join("clips/clip2s.mp4"), small)
	media.transcode_max_height = 360
	ml.load_map(small)
	var ok2 := await wait_until(func() -> bool: return ml.get_video_status() == MapLayer.STATUS_PLAYING, 60.0)
	await frames(3)
	var sprite: Sprite2D = ml.get_node(^"MapSprite")
	check(ok2 and ready.n == 2 and ready.args[1] == Vector2(1920, 1080) and ml.get_map_texture().get_size() == Vector2(640, 360)
		and sprite.scale.is_equal_approx(Vector2(3, 3)), "360p cache variant shown at the native 1920x1080 map size",
		"ready=%s tex=%s scale=%s" % [ready.args, ml.get_map_texture().get_size() if ml.get_map_texture() else Vector2.ZERO, sprite.scale])
	check(media.get_playable(small).ends_with("_360p.ogv"), "variant cached as <md5>_360p.ogv", media.get_playable(small))
	media.transcode_max_height = 0
	check(media.get_playable(small) == "", "the native variant is a separate cache entry")
	ml.queue_free()
	await frames(1)


func test_map_layer_living() -> void:
	print("\n== MapLayer: living map")
	var ml := MapLayer.new()
	ml.living_cache_dir = SANDBOX + "/living_maps"
	root.add_child(ml)
	var ready := count_signal(ml.map_ready)
	ml.load_map(lib.path_join("Road/Shattered Bridge - 22x16.jpg"))
	await wait_until(func() -> bool: return ready.n > 0, 10.0)
	ml.set_grid_info(22, 16)
	var analyzed := count_signal(ml.living_analyzed)
	ml.set_living_enabled(true)
	await wait_until(func() -> bool: return analyzed.n > 0 and ml.get_living_layer() != null, 20.0)
	await frames(2)
	var layer := ml.get_living_layer()
	check(layer != null and analyzed.n == 1, "enabling runs the (cached) analysis and builds the layer")
	if layer == null:
		ml.queue_free()
		return
	var st := layer.get_stats()
	var sprite: Sprite2D = ml.get_node(^"MapSprite")
	check(st.material and sprite.material is ShaderMaterial, "living shader on the map sprite")
	check(st.lights > 0 and st.lights <= 8, "fire lights capped at max_lights 8 (%d)" % st.lights)
	check(st.particles.has("embers"), "embers from the lava", str(st))
	check(st.processing, "layer processes while animating")
	var s := ml.get_living_settings()
	check(s.enabled and s.fire == 1.0 and s.embers, "effective settings = defaults + auto + overrides", str(s))
	ml.set_living_settings({"weather": "rain", "max_lights": 3.0, "clouds": 0.3})
	await frames(2)
	st = layer.get_stats()
	check(st.lights == 3 and st.particles.has("weather"), "settings applied live (rain, 3 lights)", str(st))
	var ov := ml.get_living_overrides()
	check(ov == {"enabled": true, "weather": "rain", "max_lights": 3, "clouds": 0.3}, "overrides = only what was set", str(ov))
	var mat: ShaderMaterial = sprite.material
	var t0: float = mat.get_shader_parameter("anim_time")
	await frames(10)
	check(float(mat.get_shader_parameter("anim_time")) > t0, "animation clock advances")
	ml.set_living_settings({"water": 0, "fire": 0, "foliage": 0, "glow": 0, "clouds": 0, "fog": 0, "weather": "none",
		"embers": false, "lights": false})
	await frames(2)
	check(sprite.material == null and layer.get_stats().lights == 0 and layer.get_stats().particles.is_empty(),
		"nothing active -> no material, particles or lights")
	check(not layer.is_processing(), "no per-frame work when nothing animates")
	ml.set_living_enabled(false)
	await frames(2)
	check(ml.get_living_layer() == null and sprite.material == null, "disabling removes the layer and the material")
	ml.queue_free()
	await frames(1)


func test_map_layer_corrupt() -> void:
	print("\n== MapLayer: broken files")
	# an "mp4" with a valid ftyp box but garbage after it: no size, no poster, no transcode -> map_failed with reasons
	var bad := sandbox.path_join("clips/broken/broken.mp4")
	DirAccess.make_dir_recursive_absolute(bad.get_base_dir())
	var f := FileAccess.open(bad, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([0, 0, 0, 24]) + "ftypisom".to_ascii_buffer() + PackedByteArray([0, 0, 2, 0]) + "isomiso2".to_ascii_buffer())
	for i in 2000:
		f.store_32(0xDEADBEEF ^ (i * 2654435761))
	f.close()
	var ml := MapLayer.new()
	root.add_child(ml)
	var ready := count_signal(ml.map_ready)
	var failed := count_signal(ml.map_failed)
	ml.load_map(bad)
	await wait_until(func() -> bool: return failed.n > 0 or ready.n > 0, 30.0)
	check(failed.n == 1 and ready.n == 0 and String(failed.args[0]).contains("broken.mp4"),
		"corrupt video without poster -> map_failed naming the file", str(failed.args))
	var msg: String = String(failed.args[0]) if failed.n > 0 else ""
	print("      map_failed text: ", msg)
	check(msg.contains("ffmpeg") or msg.contains("ffprobe"), "the failure explains what went wrong")
	# a corrupt cached .ogv is deleted and converted again once
	var gif := lib.path_join("Coast/Ship Graveyard.jpg")
	var cached := media.get_playable(gif)
	check(cached != "", "GIF map has a cached .ogv from the earlier test")
	var cf := FileAccess.open(cached, FileAccess.WRITE)
	cf.store_string("not an ogg file")
	cf.close()
	var statuses: Array = []
	ml.video_status_changed.connect(func(st: StringName, _d: String) -> void: statuses.append(st))
	print("      (an engine ERROR \"... has no video stream\" for the deliberately corrupted .ogv is expected next)")
	ml.load_map(gif)
	var ok := await wait_until(func() -> bool: return ml.get_video_status() == MapLayer.STATUS_PLAYING, 60.0)
	check(ok and FileAccess.get_size(media.get_playable(gif)) > 1000, "corrupt cache entry replaced by a new transcode", str(statuses))
	ml.queue_free()
	await frames(1)
