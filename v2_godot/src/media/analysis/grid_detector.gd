class_name GridDetector
extends RefCounted
## Finds the printed square grid of a battle map image; falls back to the file-name dims.
## Thread-safe (Image in, plain data out): run detect() on the WorkerThreadPool for big maps.

const MAX_SIDE := 2048
const FIT_TOL := 0.08
const PRIOR_TOL := 0.035
const HARM_TOL := 0.035
const DETECT_CONF := 0.35
const DETECT_CONF_ALONE := 0.5
const WEAK_CONF := 0.2
const HARMONICS: Array[int] = [2, 3, 4]
const DEFAULT_COLS := 20
const NO_PRIOR := Vector2i.ZERO


## hint keys (all optional): "file_name" (dims parsed as V1 does) or "cols"/"rows" (file-name dims),
## "override_cols"/"override_rows" (the adventure config's w/h).
## Result: cell_px, offset_px (grid phase, 0 <= offset < cell), origin_px (corner of cell (0,0); at
## most half a cell outside the image so a mostly visible edge column counts), cols, rows,
## confidence 0..1, source ("detected" | "filename" | "filename_rotated" | "override" | "aspect"),
## notes, candidates [{cell_px, confidence}] (other lattices worth offering), image_px, ms.
static func detect(img: Image, hint: Dictionary = {}) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var prof := profiles(img)
	var results := GridLattice.analyze(prof.col, prof.row, prof.w, prof.h)
	var out := decide(results, prof.w, prof.h, hint, prof.scale)
	out.image_px = Vector2i(img.get_width(), img.get_height())
	out.ms = (Time.get_ticks_usec() - t0) / 1000.0
	return out


## Column and row luminance profiles (Lanczos-weighted means, computed by the engine in C++).
## Images above MAX_SIDE are box-shrunk first; "scale" maps profile pixels back to image pixels.
static func profiles(img: Image) -> Dictionary:
	var g := img.duplicate() as Image
	if g.is_compressed():
		g.decompress()
	if g.get_format() != Image.FORMAT_L8:
		g.convert(Image.FORMAT_L8)
	g.convert(Image.FORMAT_RF)
	var scale := 1
	while maxi(g.get_width(), g.get_height()) > MAX_SIDE:
		g.shrink_x2()
		scale *= 2
	var cx := g.duplicate() as Image
	cx.resize(g.get_width(), 1, Image.INTERPOLATE_LANCZOS)
	var cy := g.duplicate() as Image
	cy.resize(1, g.get_height(), Image.INTERPOLATE_LANCZOS)
	return {"col": _to_f64(cx.get_data().to_float32_array()), "row": _to_f64(cy.get_data().to_float32_array()),
		"w": g.get_width(), "h": g.get_height(), "scale": scale}


## V1's file-name pattern (\d+)\s*x\s*(\d+): Vector2i(cols, rows) or NO_PRIOR.
static func parse_dims(file_name: String) -> Vector2i:
	var re := RegEx.new()   # local: no shared state between worker threads
	re.compile("(\\d+)\\s*x\\s*(\\d+)")
	var m := re.search(file_name)
	if m == null or m.get_string(1).length() > 4 or m.get_string(2).length() > 4:
		return NO_PRIOR
	var d := Vector2i(m.get_string(1).to_int(), m.get_string(2).to_int())
	return d if d.x >= 1 and d.y >= 1 else NO_PRIOR


## A file name whose grid gives square cells within this share is taken as the grid.
const EXACT_TOL := 0.005


## Picks the grid from the lattices (priors decide between harmonics) or falls back to the priors.
static func decide(results: Array[Dictionary], w: int, h: int, hint: Dictionary, scale: int) -> Dictionary:
	var fn := _hint_dims(hint, "cols", "rows")
	if fn == NO_PRIOR and hint.has("file_name"):
		fn = parse_dims(str(hint.file_name))
	var ov := _hint_dims(hint, "override_cols", "override_rows")
	# V1 writes 20 columns for maps without dims: a default, not a calibration
	var ov_default := ov != NO_PRIOR and ov.x == DEFAULT_COLS and fn == NO_PRIOR
	var priors: Array[Dictionary] = []   # {source, cell, count, axis}
	if fn != NO_PRIOR:
		priors.append({"source": "filename", "cell": float(w) / fn.x, "count": fn.x, "axis": "cols"})
		priors.append({"source": "filename", "cell": float(h) / fn.y, "count": fn.y, "axis": "rows"})
		priors.append({"source": "filename_rotated", "cell": float(w) / fn.y, "count": fn.y, "axis": "cols"})
		priors.append({"source": "filename_rotated", "cell": float(h) / fn.x, "count": fn.x, "axis": "rows"})
	if ov != NO_PRIOR and not ov_default:
		priors.append({"source": "override", "cell": float(w) / ov.x, "count": ov.x, "axis": "cols"})
		priors.append({"source": "override", "cell": float(h) / ov.y, "count": ov.y, "axis": "rows"})
	var notes := PackedStringArray()
	# the file name's grid divides the image into square cells (made maps, exports): its cell size is exact
	var exact := fn != NO_PRIOR and absf(float(w) / fn.x - float(h) / fn.y) <= EXACT_TOL * float(w) / fn.x
	var valid: Array[Dictionary] = []
	for c in results:
		if c.z >= 4.0 and c.conf > 0.0:
			valid.append(c)
	var cand_list: Array[Dictionary] = []
	for i in mini(5, valid.size()):
		cand_list.append({"cell_px": snappedf(valid[i].P * scale, 0.01), "confidence": snappedf(valid[i].conf, 0.01)})
	if not valid.is_empty():
		var best := valid[0]
		var rel := _related(best, valid)   # [{lattice, k, finer}]
		var chosen := best
		var finer := rel.filter(func(r: Dictionary) -> bool: return r.finer)
		finer.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.lattice.P < b.lattice.P)
		for r in finer:
			if not _sublattices(best, r.k, w, h).subgrid:
				chosen = r.lattice
				notes.append("finer lattice preferred: its extra lines are as strong")
				break
		if chosen == best:
			var coarser := rel.filter(func(r: Dictionary) -> bool: return not r.finer)
			coarser.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.k < b.k)
			for r in coarser:
				var sub := _sublattices(r.lattice, r.k, w, h)
				if sub.subgrid:
					chosen = _rephased(r.lattice, r.k, sub)
					notes.append("coarser lattice preferred: the lines in between are faint")
					break
		if _matches(priors, chosen.P).is_empty():
			var others: Array[Dictionary] = [best]
			for r in rel:
				others.append(r.lattice)
			for c in others:
				if c != chosen and not _matches(priors, c.P).is_empty():
					chosen = c
					notes.append("prior prefers this harmonic")
					break
		var conf: float = chosen.conf
		var m := _matches(priors, chosen.P)
		if not m.is_empty():
			conf = minf(1.0, conf + 0.15)
			notes.append("matches %s %d %s" % [m[0].source, m[0].count, m[0].axis])
		else:
			for k: float in [0.5, 2.0, 1.0 / 3.0, 3.0]:
				var mm := _matches(priors, chosen.P * k)
				if not mm.is_empty():
					notes.append("prior %s %d %s is %.2fx the detected lattice" % [mm[0].source, mm[0].count, mm[0].axis, k])
					break
		if exact and not m.any(func(p: Dictionary) -> bool: return p.source == "filename"):
			notes.append("file name %dx%d divides the image exactly; the detected %.2f px lattice does not match it" % [
				fn.x, fn.y, chosen.P * scale])
			return _fallback(w, h, scale, "filename", fn.x, 0.9, notes, cand_list)
		var needed := WEAK_CONF if not m.is_empty() else (DETECT_CONF if not priors.is_empty() else DETECT_CONF_ALONE)
		if conf < needed:
			notes.append("weak lattice %.2f px ignored (confidence %.2f)" % [chosen.P * scale, conf])
		else:
			var period: float = chosen.P * scale
			var offset := Vector2(fposmod(chosen.phx * scale, period), fposmod(chosen.phy * scale, period))
			if exact and m.any(func(p: Dictionary) -> bool: return p.source == "filename"):
				var cell := float(w) * scale / fn.x
				# a lattice measured off the exact size has no reliable phase either: the grid starts at the corner
				offset = offset if absf(period - cell) <= EXACT_TOL * cell else Vector2.ZERO
				period = cell
				offset = Vector2(fposmod(offset.x, period), fposmod(offset.y, period))
				notes.append("cell size from the file name, which divides the image exactly")
			var origin := Vector2(offset.x - period if offset.x >= 0.5 * period else offset.x,
				offset.y - period if offset.y >= 0.5 * period else offset.y)
			for r in rel:
				if r.lattice != chosen:
					notes.append("alternative %.2f px (confidence %.2f)" % [r.lattice.P * scale, r.lattice.conf])
			return _result(period, offset, origin, _cells_along(w * scale, origin.x, period), _cells_along(h * scale, origin.y, period),
				conf, "detected", notes, cand_list)
	notes.append("no printed grid found")
	if ov != NO_PRIOR and not ov_default and _fits(w, h, ov.x, ov.y) and ov != fn:
		notes.append("saved override fits the image")
		return _fallback(w, h, scale, "override", ov.x, 0.3, notes, cand_list)
	if fn != NO_PRIOR:
		var landscape := w >= h
		var dims := Vector2i(maxi(fn.x, fn.y), mini(fn.x, fn.y)) if landscape else Vector2i(mini(fn.x, fn.y), maxi(fn.x, fn.y))
		var source := "filename" if dims == fn else "filename_rotated"
		if _fits(w, h, dims.x, dims.y):
			notes.append("file name fits the image" + (" rotated" if dims != fn else ""))
			return _fallback(w, h, scale, source, dims.x, 0.3, notes, cand_list)
		# the preview crops the long side: the short side still shows the whole map
		var cell := (float(h) / dims.y if landscape else float(w) / dims.x) * scale
		notes.append("file name %dx%d does not fit the image: preview crop, cell from the short side" % [fn.x, fn.y])
		return _result(cell, Vector2.ZERO, Vector2.ZERO, _cells_along(w * scale, 0.0, cell), _cells_along(h * scale, 0.0, cell),
			0.15, source, notes, cand_list)
	if ov != NO_PRIOR and _fits(w, h, ov.x, ov.y):
		notes.append("saved V1 default kept")
		return _fallback(w, h, scale, "aspect", ov.x, 0.1, notes, cand_list)
	return _fallback(w, h, scale, "aspect", DEFAULT_COLS, 0.1, notes, cand_list)


static func _hint_dims(hint: Dictionary, kc: String, kr: String) -> Vector2i:
	var c := int(hint.get(kc, 0))
	var r := int(hint.get(kr, 0))
	return Vector2i(c, r) if c >= 1 and r >= 1 else NO_PRIOR


static func _fits(w: int, h: int, cols: int, rows: int) -> bool:
	var cw := float(w) / cols
	var ch := float(h) / rows
	return absf(cw - ch) <= FIT_TOL * maxf(cw, ch)


static func _matches(priors: Array[Dictionary], period: float) -> Array[Dictionary]:
	return priors.filter(func(p: Dictionary) -> bool: return absf(p.cell - period) <= PRIOR_TOL * period)


## Valid lattices at best.P / k (finer) or best.P * k (coarser), k = 2..4.
static func _related(best: Dictionary, cands: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in cands:
		if c == best:
			continue
		for k in HARMONICS:
			if absf(c.P - best.P / k) <= HARM_TOL * best.P / k:
				out.append({"lattice": c, "k": k, "finer": true})
				break
			if absf(c.P - best.P * k) <= HARM_TOL * best.P * k:
				out.append({"lattice": c, "k": k, "finer": false})
				break
	return out


## Compares the k sub-lattices of a coarse lattice per axis: {subgrid: true when the lines in
## between are much fainter than the strongest sub-lattice, jx, jy: index of that sub-lattice}.
static func _sublattices(coarse: Dictionary, k: int, w: int, h: int) -> Dictionary:
	var sx := GridLattice.sublattice_strengths(coarse.ex, coarse.P, coarse.phx, w, k)
	var sy := GridLattice.sublattice_strengths(coarse.ey, coarse.P, coarse.phy, h, k)
	var jx := 0
	var jy := 0
	for j in k:
		if sx[j] > sx[jx]:
			jx = j
		if sy[j] > sy[jy]:
			jy = j
	var rest_x := 0.0
	var rest_y := 0.0
	for j in k:
		if j != jx:
			rest_x = maxf(rest_x, sx[j])
		if j != jy:
			rest_y = maxf(rest_y, sy[j])
	return {"subgrid": rest_x + rest_y < 0.5 * (sx[jx] + sy[jy]), "jx": jx, "jy": jy}


## The coarse lattice moved onto its strongest sub-lattice (its own lines when jx = jy = 0).
static func _rephased(coarse: Dictionary, k: int, sub: Dictionary) -> Dictionary:
	if sub.jx == 0 and sub.jy == 0:
		return coarse
	var c := coarse.duplicate()
	c.phx = coarse.phx + float(sub.jx) / k * coarse.P
	c.phy = coarse.phy + float(sub.jy) / k * coarse.P
	return c


## Cells from the origin to the far edge; a trailing sliver narrower than half a cell is dropped.
static func _cells_along(n: float, origin: float, period: float) -> int:
	return maxi(1, ceili((n - origin) / period - 0.5))


## V1-style fallback: cell = width / cols from the image corner, rows = the rows that fit.
static func _fallback(w: int, h: int, scale: int, source: String, cols: int, conf: float, notes: PackedStringArray, cands: Array[Dictionary]) -> Dictionary:
	var cell := float(w) * scale / cols
	return _result(cell, Vector2.ZERO, Vector2.ZERO, cols, maxi(1, roundi(h * scale / cell)), conf, source, notes, cands)


static func _result(cell: float, offset: Vector2, origin: Vector2, cols: int, rows: int, conf: float, source: String, notes: PackedStringArray, cands: Array[Dictionary]) -> Dictionary:
	return {"cell_px": cell, "offset_px": offset, "origin_px": origin, "cols": cols, "rows": rows,
		"confidence": snappedf(conf, 0.001), "source": source, "notes": "; ".join(notes), "candidates": cands}


static func _to_f64(a: PackedFloat32Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(a.size())
	for i in a.size():
		out[i] = a[i]
	return out
