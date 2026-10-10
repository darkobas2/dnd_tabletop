class_name VeoDrift
extends RefCounted
## Drift gate: how far the map moved during a clip, in grid cells (a pan, zoom or re-framing would break the
## grid alignment, so such clips are rejected). Per sampled grey frame: a coarse-to-fine global shift with
## sub-pixel refinement, plus a 3x3 grid of block shifts that catches zoom and rotation; flat blocks are ignored
## and the BLOCK_PERCENTILE keeps one block of rippling water from failing a clip. Pure CPU, thread-safe.

const ANALYSIS_WIDTH := 240
const SAMPLE_FPS := 3
const SEARCH_RADIUS := 6            ## at the coarsest level (quarter resolution): +-24 analysis px
const BLOCK_RADIUS := 2
const BLOCK_PERCENTILE := 0.67
const MIN_TEXTURE := 4.0            ## MSE rise around the best block match below which a block is "flat"
const DEFAULT_THRESHOLD_CELLS := 0.1


## ANALYSIS_WIDTH wide, even height, aspect kept.
static func analysis_size(rect_size: Vector2i) -> Vector2i:
	var h := 2 * maxi(8, roundi(ANALYSIS_WIDTH * float(rect_size.y) / maxf(1.0, float(rect_size.x)) / 2.0))
	return Vector2i(ANALYSIS_WIDTH, h)


static func frames_from_raw(bytes: PackedByteArray, size: Vector2i) -> Array[Image]:
	var out: Array[Image] = []
	var fs := size.x * size.y
	if fs <= 0:
		return out
	for k in floori(bytes.size() / float(fs)):
		out.append(Image.create_from_data(size.x, size.y, false, Image.FORMAT_L8, bytes.slice(k * fs, (k + 1) * fs)))
	return out


## Worker entry: the raw grey frames written by ffmpeg.
static func measure_file(raw_path: String, size: Vector2i, cols: int) -> Dictionary:
	var bytes := FileAccess.get_file_as_bytes(raw_path)
	if bytes.is_empty():
		return {"ok": false, "error": "no frames could be read from the video"}
	return measure(frames_from_raw(bytes, size), cols)


## {ok, error, frames, global_px, block_px, drift_px, drift_cells, seam}; px = analysis pixels, seam = mean
## grey difference between the last and the first frame (0..255).
static func measure(frames: Array[Image], cols: int) -> Dictionary:
	if frames.size() < 2:
		return {"ok": false, "error": "the video is too short to check (%d frames)" % frames.size()}
	var ref := frames[0]
	var w := ref.get_width()
	var ref_pyr := _pyramid(ref)
	var global_px := 0.0
	var block_px := 0.0
	for i in range(1, frames.size()):
		var img := frames[i]
		var g := _global_shift(ref_pyr, _pyramid(img))
		global_px = maxf(global_px, g.length())
		block_px = maxf(block_px, _block_drift(ref, img, Vector2i(roundi(g.x), roundi(g.y))))
	var drift_px := maxf(global_px, block_px)
	var seam := float(frames[frames.size() - 1].compute_image_metrics(ref, false).get("mean", 0.0))
	return {"ok": true, "error": "", "frames": frames.size(), "global_px": global_px, "block_px": block_px,
		"drift_px": drift_px, "drift_cells": drift_px * float(maxi(cols, 1)) / float(w), "seam": seam}


## {ok, message, advice} for a measure() result.
static func verdict(m: Dictionary, threshold_cells: float = DEFAULT_THRESHOLD_CELLS) -> Dictionary:
	if not m.get("ok", false):
		return {"ok": true, "message": "Drift check skipped: %s." % m.get("error", "?"), "advice": ""}
	var cells := float(m.drift_cells)
	if cells <= threshold_cells:
		return {"ok": true, "message": "Map stayed in place (drift %.2f cells, limit %.2f)." % [cells, threshold_cells],
			"advice": ""}
	return {"ok": false,
		"message": "The map moved by %.2f grid cells during the clip (limit %.2f): the camera panned, zoomed or re-framed, so the grid would not line up." % [cells, threshold_cells],
		"advice": "Regenerate it (Veo varies from run to run; keep the prompt's \"camera locked straight down\" wording), or import it anyway with \"Keep static areas from the map\" on, which pins everything outside water, fire, foliage and glow to the original map."}


## [quarter, half, full] resolution.
static func _pyramid(img: Image) -> Array[Image]:
	var half := img.duplicate() as Image
	half.resize(maxi(1, img.get_width() >> 1), maxi(1, img.get_height() >> 1), Image.INTERPOLATE_BILINEAR)
	var quarter := half.duplicate() as Image
	quarter.resize(maxi(1, half.get_width() >> 1), maxi(1, half.get_height() >> 1), Image.INTERPOLATE_BILINEAR)
	var out: Array[Image] = [quarter, half, img]
	return out


static func _cost(ref: Image, img: Image, rect: Rect2i, d: Vector2i) -> float:
	var a := ref.get_region(rect)
	var b := img.get_region(Rect2i(rect.position + d, rect.size))
	return float(a.compute_image_metrics(b, false).get("mean_squared", 1e9))


## Displacement of img relative to ref in full-resolution analysis pixels, sub-pixel.
static func _global_shift(ref_pyr: Array[Image], img_pyr: Array[Image]) -> Vector2:
	var q: Image = ref_pyr[0]
	var r0 := mini(SEARCH_RADIUS, floori((mini(q.get_width(), q.get_height()) - 8) / 2.0))
	if r0 < 1:
		return Vector2.ZERO
	var best := Vector2i.ZERO
	var best_c := INF
	var rect0 := Rect2i(r0, r0, q.get_width() - 2 * r0, q.get_height() - 2 * r0)
	for dy in range(-r0, r0 + 1):
		for dx in range(-r0, r0 + 1):
			var c := _cost(q, img_pyr[0], rect0, Vector2i(dx, dy))
			if c < best_c:
				best_c = c
				best = Vector2i(dx, dy)
	var costs := {}
	for level in [1, 2]:
		var rimg: Image = ref_pyr[level]
		var margin := r0 * (2 if level == 1 else 4) + (2 if level == 1 else 4)
		var rect := Rect2i(margin, margin, rimg.get_width() - 2 * margin, rimg.get_height() - 2 * margin)
		if rect.size.x < 8 or rect.size.y < 8:
			return Vector2(best * (4 if level == 1 else 2))
		var center := best * 2
		best_c = INF
		costs.clear()
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var d := center + Vector2i(dx, dy)
				var c := _cost(rimg, img_pyr[level], rect, d)
				costs[Vector2i(dx, dy)] = c
				if c < best_c:
					best_c = c
					best = d
		if level == 2 and best == center:   # sub-pixel refinement around an interior minimum
			return Vector2(best) + Vector2(_parabola(costs[Vector2i(-1, 0)], costs[Vector2i.ZERO], costs[Vector2i(1, 0)]),
				_parabola(costs[Vector2i(0, -1)], costs[Vector2i.ZERO], costs[Vector2i(0, 1)]))
	return Vector2(best)


static func _parabola(cm: float, c0: float, cp: float) -> float:
	var den := cm - 2.0 * c0 + cp
	return clampf(0.5 * (cm - cp) / den, -0.5, 0.5) if den > 1e-9 else 0.0


## BLOCK_PERCENTILE of the 3x3 block displacements searched around the global shift.
static func _block_drift(ref: Image, img: Image, g: Vector2i) -> float:
	var w := ref.get_width()
	var h := ref.get_height()
	var bw := w / 3.0
	var bh := h / 3.0
	var m := BLOCK_RADIUS + maxi(absi(g.x), absi(g.y)) + 1
	var mags: Array[float] = []
	for by in 3:
		for bx in 3:
			var x0 := maxi(m, int(bx * bw))
			var y0 := maxi(m, int(by * bh))
			var x1 := mini(w - m, int((bx + 1) * bw))
			var y1 := mini(h - m, int((by + 1) * bh))
			if x1 - x0 < 8 or y1 - y0 < 8:
				continue
			var rect := Rect2i(x0, y0, x1 - x0, y1 - y0)
			var costs := {}
			var best := g
			var best_c := INF
			for dy in range(-BLOCK_RADIUS, BLOCK_RADIUS + 1):
				for dx in range(-BLOCK_RADIUS, BLOCK_RADIUS + 1):
					var d := g + Vector2i(dx, dy)
					var c := _cost(ref, img, rect, d)
					costs[d] = c
					if c < best_c:
						best_c = c
						best = d
			var ring := 0.0
			var ring_n := 0
			for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				if costs.has(best + o):
					ring += costs[best + o]
					ring_n += 1
			if ring_n == 0 or ring / ring_n - best_c < MIN_TEXTURE:
				continue   # flat block: no reliable estimate
			var sub := Vector2(best)
			if costs.has(best + Vector2i(1, 0)) and costs.has(best + Vector2i(-1, 0)):
				sub.x += _parabola(costs[best + Vector2i(-1, 0)], best_c, costs[best + Vector2i(1, 0)])
			if costs.has(best + Vector2i(0, 1)) and costs.has(best + Vector2i(0, -1)):
				sub.y += _parabola(costs[best + Vector2i(0, -1)], best_c, costs[best + Vector2i(0, 1)])
			mags.append(sub.length())
	if mags.is_empty():
		return 0.0
	mags.sort()
	return mags[mini(mags.size() - 1, int(floor(BLOCK_PERCENTILE * mags.size())))]
