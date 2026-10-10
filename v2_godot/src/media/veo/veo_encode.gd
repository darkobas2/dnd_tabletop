class_name VeoEncode
extends RefCounted
## ffmpeg command builders for the Veo pipeline (pure functions). Post-processing is one run: crop back to the map
## rect -> Lanczos fit inside FHD -> optional hybrid maskedmerge (the static map outside the analyzer mask) -> optional
## crossfade loop (body V[F..D] over head V[0..F], so the D-F s output ends on its own first frame) -> H.264 yuv420p
## +faststart, no audio.

const REQUIRED_FILTERS: Array[String] = ["xfade", "maskedmerge", "gblur", "crop", "scale", "trim", "setpts", "split", "fps"]
const MASK_BLUR_SIGMA := 6
const COMMON := ["-hide_banner", "-nostdin", "-loglevel", "error", "-nostats", "-y"]


## From the `-encoders` / `-filters` output: {ok, error, h264: "libx264"|"libopenh264"}.
static func parse_capabilities(encoders: String, filters: String) -> Dictionary:
	var h264 := ""
	for e in ["libx264", "libopenh264"]:
		if encoders.contains(" %s " % e):
			h264 = e
			break
	var missing := PackedStringArray()
	if h264 == "":
		missing.append("an H.264 encoder (libx264)")
	if not encoders.contains(" libtheora "):
		missing.append("libtheora")
	for f in REQUIRED_FILTERS:
		if not filters.contains(" %s " % f):
			missing.append("the %s filter" % f)
	if not missing.is_empty():
		return {"ok": false, "h264": h264,
			"error": "This ffmpeg lacks %s, which the Veo pipeline needs. Install a full ffmpeg build." % ", ".join(missing)}
	return {"ok": true, "error": "", "h264": h264}


static func crop_filter(rect: Rect2i) -> String:
	return "crop=%d:%d:%d:%d" % [rect.size.x, rect.size.y, rect.position.x, rect.position.y]


## Raw L8 frames of the map rect for VeoDrift.
static func frames_args(raw: String, rect: Rect2i, asize: Vector2i, out_gray: String) -> PackedStringArray:
	var a := PackedStringArray(COMMON)
	a.append_array(["-i", "file:" + raw, "-an", "-vf", "fps=%d,%s,scale=%d:%d:flags=area,format=gray" % [
		VeoDrift.SAMPLE_FPS, crop_filter(rect), asize.x, asize.y], "-f", "rawvideo", "-pix_fmt", "gray", "file:" + out_gray])
	return a


## [param o]: {fps, loop, fade_s, base_png, mask_png ("" = no hybrid), h264, crf}. Returns {args, out_seconds, loop}.
static func loop_args(raw: String, rect: Rect2i, out_size: Vector2i, duration: float, o: Dictionary,
		out_file: String) -> Dictionary:
	var fps := int(o.get("fps", 24))
	var inputs := PackedStringArray(["-i", "file:" + raw])
	var graph := "[0:v]fps=%d,%s,scale=%d:%d:flags=lanczos,setsar=1" % [fps, crop_filter(rect), out_size.x, out_size.y]
	var base := String(o.get("base_png", ""))
	var mask := String(o.get("mask_png", ""))
	if base != "" and mask != "":
		for f in [base, mask]:   # still images bounded to the clip length, so the merge ends with the clip
			inputs.append_array(["-loop", "1", "-framerate", str(fps), "-t", "%.3f" % duration, "-i", "file:" + String(f)])
		graph += ",format=gbrp[veo];[1:v]format=gbrp[base];[2:v]format=gray,gblur=sigma=%d,format=gbrp[m];[base][veo][m]maskedmerge" % MASK_BLUR_SIGMA
	var loop := bool(o.get("loop", true)) and duration >= 1.5
	var fade := clampf(float(o.get("fade_s", 1.0)), 0.25, maxf(0.25, (duration - 0.5) / 2.0))
	var out_s := duration - fade if loop else duration
	if loop:
		# Both branches need fps= after setpts, or xfade fails.
		graph += (",format=yuv420p,split[a][b];[a]trim=start=%.3f,setpts=PTS-STARTPTS,fps=%d[body];"
			+ "[b]trim=end=%.3f,setpts=PTS-STARTPTS,fps=%d[head];"
			+ "[body][head]xfade=transition=fade:duration=%.3f:offset=%.3f,format=yuv420p[v]") % [
			fade, fps, fade, fps, fade, duration - 2.0 * fade]
	else:
		graph += ",format=yuv420p[v]"
	var a := PackedStringArray(COMMON)
	a.append_array(inputs)
	a.append_array(["-filter_complex", graph, "-map", "[v]", "-an", "-sn", "-dn"])
	if String(o.get("h264", "libx264")) == "libx264":
		a.append_array(["-c:v", "libx264", "-preset", "medium", "-crf", str(int(o.get("crf", 18)))])
	else:
		a.append_array(["-c:v", "libopenh264", "-b:v", "12M"])
	a.append_array(["-pix_fmt", "yuv420p", "-g", str(fps * 2), "-movflags", "+faststart", "-progress", "pipe:1",
		"-f", "mp4", "file:" + out_file])
	return {"args": a, "out_seconds": out_s, "loop": loop}


## The full-size first frame as the poster sidecar.
static func poster_args(src_mp4: String, out_jpg: String) -> PackedStringArray:
	var a := PackedStringArray(COMMON)
	a.append_array(["-i", "file:" + src_mp4, "-frames:v", "1", "-q:v", "2", "-update", "1", "-f", "image2", "file:" + out_jpg])
	return a


## Worker: the composite's static base (the map) and motion mask (from the cached analysis) at the loop size;
## refused when the clip does not have the map's shape, since the two would not line up. {ok, error, base, mask, motion_share}
static func hybrid_inputs(map_path: String, dir: String, size: Vector2i, cache_dir: String, grid: Vector2) -> Dictionary:
	var src := MediaFiles.load_image_file(map_path)
	if not src.ok:
		return {"ok": false, "error": src.error}
	var map_size: Vector2i = src.image.get_size()
	var map_aspect := float(map_size.x) / maxf(1.0, float(map_size.y))
	var clip_aspect := float(size.x) / maxf(1.0, float(size.y))
	if absf(clip_aspect / map_aspect - 1.0) > 0.02:
		return {"ok": false, "error": "the clip (%dx%d) does not have the map's shape (%dx%d)" % [size.x, size.y, map_size.x, map_size.y]}
	var an := LivingMapAnalyzer.prepare(map_path, cache_dir, Vector2(src.image.get_size()), grid, false)
	if not an.ok or an.mask == null:
		return {"ok": false, "error": "the map analysis failed: %s" % an.get("error", "")}
	var mask := VeoFrame.motion_mask(an.mask, size)
	var base := VeoFrame.static_base(src.image, size)
	var base_png := dir.path_join("base.png")
	var mask_png := dir.path_join("mask.png")
	if base.save_png(base_png) != OK or mask.save_png(mask_png) != OK:
		return {"ok": false, "error": "could not write the composite inputs"}
	return {"ok": true, "error": "", "base": base_png, "mask": mask_png, "motion_share": VeoFrame.mask_coverage(mask)}
