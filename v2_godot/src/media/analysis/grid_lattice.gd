class_name GridLattice
extends RefCounted
## Square-lattice search on a map's column and row luminance profiles (pure math, thread-safe).
## A lattice is {P (period), phx, phy (phase per axis), hits, z, conf, ...}; see analyze().

const PMIN := 8
const PMAX := 200
const MIN_LINES := 5
const MIN_HITS := 5
const MIN_HITS_TOTAL := 12
const TOP_CANDIDATES := 8
const NULL_PHASES := 16


## Thin dark / light line evidence of a profile: the centre lies below (above) both neighbours at
## distance k, k = 1..3 (lines up to ~5 px wide). Returns [dark, light].
static func line_evidence(p: PackedFloat64Array) -> Array[PackedFloat64Array]:
	var n := p.size()
	var dark := _zeros(n)
	var light := _zeros(n)
	for k: int in [1, 2, 3]:
		for i in range(k, n - k):
			var a := p[i - k]
			var c := p[i]
			var b := p[i + k]
			var d := minf(a - c, b - c)
			if d > dark[i]:
				dark[i] = d
			var l := minf(c - a, c - b)
			if l > light[i]:
				light[i] = l
	return [dark, light]


static func dilate(e: PackedFloat64Array) -> PackedFloat64Array:
	var n := e.size()
	var out := e.duplicate()
	for i in n:
		var m := e[i]
		if i > 0 and e[i - 1] > m:
			m = e[i - 1]
		if i + 1 < n and e[i + 1] > m:
			m = e[i + 1]
		out[i] = m
	return out


static func percentile(vals: PackedFloat64Array, q: float) -> float:
	if vals.is_empty():
		return 0.0
	var s := vals.duplicate()
	s.sort()
	return s[clampi(int(q * (s.size() - 1)), 0, s.size() - 1)]


static func median(vals: PackedFloat64Array) -> float:
	var n := vals.size()
	if n == 0:
		return 0.0
	var s := vals.duplicate()
	s.sort()
	var mid := n >> 1
	if n % 2 == 1:
		return s[mid]
	return 0.5 * (s[mid - 1] + s[mid])


## Soft saturation so a few very strong content lines do not dominate the search.
static func compress(e: PackedFloat64Array) -> PackedFloat64Array:
	var pos := PackedFloat64Array()
	for v in e:
		if v > 0.0:
			pos.append(v)
	var c := percentile(pos, 0.9) if not pos.is_empty() else 1.0
	var out := PackedFloat64Array()
	out.resize(e.size())
	for i in e.size():
		out[i] = e[i] / (e[i] + c + 1e-6)
	return out


## Integer period candidates: local maxima of the normalized autocorrelation of the evidence.
static func autocorr_candidates(e: PackedFloat64Array, n: int) -> PackedInt32Array:
	@warning_ignore("integer_division")
	var tmax := mini(PMAX + 2, n / 3)
	var z := dilate(compress(e))
	var mean := 0.0
	for v in z:
		mean += v
	mean /= n
	var variance := 1e-9
	for i in n:
		z[i] -= mean
		variance += z[i] * z[i] / n
	var r := _zeros(tmax + 1)
	for t in range(1, tmax + 1):
		var s := 0.0
		for i in n - t:
			s += z[i] * z[i + t]
		r[t] = s / ((n - t) * variance)
	var cands: Array[Vector2] = []
	@warning_ignore("integer_division")
	var pmax := mini(PMAX, n / 4)
	for period in range(PMIN, pmax + 1):
		if r[period] >= r[period - 1] and r[period] >= r[period + 1] and r[period] > 0.02:
			cands.append(Vector2(r[period], period))
	cands.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x > b.x)
	var out := PackedInt32Array()
	for i in mini(TOP_CANDIDATES, cands.size()):
		out.append(int(cands[i].y))
	return out


## Mean of the (dilated) evidence on the lattice phi + n*period inside [0, n).
static func comb_mean(ed: PackedFloat64Array, period: float, phi: float, n: int) -> float:
	var n0 := ceili(-phi / period)
	var n1 := floori((n - 1 - phi) / period)
	var s := 0.0
	for k in range(n0, n1 + 1):
		var x := phi + k * period
		var i := floori(x)
		if i >= 0 and i + 1 < n:
			var f := x - i
			s += ed[i] * (1.0 - f) + ed[i + 1] * f
	return s / maxi(1, n1 - n0 + 1)


## The two best integer comb phases at least period/4 apart (the second is a fallback start).
static func best_phases(ed: PackedFloat64Array, period: int, n: int) -> PackedFloat64Array:
	var vals: Array[Vector2] = []
	for phi in period:
		vals.append(Vector2(comb_mean(ed, period, phi, n), phi))
	vals.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x > b.x)
	var out := PackedFloat64Array([vals[0].y])
	for i in range(1, vals.size()):
		var d := absf(vals[i].y - out[0])
		if minf(d, period - d) >= period / 4.0:
			out.append(vals[i].y)
			break
	return out


## Local maximum of e within +-w of xp with parabolic sub-pixel refinement: (pos, amp), or (-1, -1).
static func snap(e: PackedFloat64Array, xp: float, w: int, n: int) -> Vector2:
	var xi := roundi(xp)
	var lo := maxi(1, xi - w)
	var hi := mini(n - 2, xi + w)
	if lo > hi:
		return Vector2(-1, -1)
	var x := lo
	var amp := e[lo]
	for i in range(lo + 1, hi + 1):
		if e[i] > amp:
			amp = e[i]
			x = i
	var den := e[x - 1] - 2.0 * e[x] + e[x + 1]
	var pos := float(x)
	if den < 0.0:
		pos += 0.5 * (e[x - 1] - e[x + 1]) / den
	return Vector2(pos, amp)


## Snapped line positions of the lattice: Vector3(index n, position, amplitude) per line.
static func lines_for(e: PackedFloat64Array, period: float, phi: float, n: int, w: int) -> PackedVector3Array:
	var pts := PackedVector3Array()
	var n0 := ceili((w - phi) / period)
	var n1 := floori((n - 1 - w - phi) / period)
	for k in range(n0, n1 + 1):
		var s := snap(e, phi + k * period, w, n)
		if s.x >= 0.0:
			pts.append(Vector3(k, s.x, s.y))
	return pts


## Least squares of x = P*n + phx and y = P*n + phy with one shared P: [P, phx, phy] or [].
static func solve_shared(px: PackedVector3Array, py: PackedVector3Array, gx: PackedByteArray, gy: PackedByteArray) -> PackedFloat64Array:
	var a00 := 0.0
	var a01 := 0.0
	var a02 := 0.0
	var a11 := 0.0
	var a22 := 0.0
	var b0 := 0.0
	var b1 := 0.0
	var b2 := 0.0
	for i in px.size():
		if gx[i] == 0:
			continue
		var k := px[i].x
		a00 += k * k
		a01 += k
		a11 += 1.0
		b0 += k * px[i].y
		b1 += px[i].y
	for i in py.size():
		if gy[i] == 0:
			continue
		var k := py[i].x
		a00 += k * k
		a02 += k
		a22 += 1.0
		b0 += k * py[i].y
		b2 += py[i].y
	if a11 < 1.0 or a22 < 1.0:
		return PackedFloat64Array()
	var denom := a00 - a01 * a01 / a11 - a02 * a02 / a22
	if absf(denom) < 1e-9:
		return PackedFloat64Array()
	var period := (b0 - a01 * b1 / a11 - a02 * b2 / a22) / denom
	return PackedFloat64Array([period, (b1 - a01 * period) / a11, (b2 - a02 * period) / a22])


## Refines (period, phases) by snapping to line maxima, regressing with outlier rejection, 3 rounds.
## Returns {P, phx, phy, rms} or {}.
static func joint_fit(ex: PackedFloat64Array, ey: PackedFloat64Array, period: float, phx: float, phy: float, w_px: int, h_px: int) -> Dictionary:
	var px := PackedVector3Array()
	var py := PackedVector3Array()
	var gx := PackedByteArray()
	var gy := PackedByteArray()
	var rx := PackedFloat64Array()
	var ry := PackedFloat64Array()
	for _round in 3:
		var w := clampi(roundi(period / 8.0), 2, 6)
		px = lines_for(ex, period, phx, w_px, w)
		py = lines_for(ey, period, phy, h_px, w)
		if px.size() < 3 or py.size() < 3:
			return {}
		var mx := median(_amps(px))
		var my := median(_amps(py))
		gx = _flags(px, 0.3 * mx)
		gy = _flags(py, 0.3 * my)
		for _pass in 2:
			if gx.count(1) < 3 or gy.count(1) < 3:
				return {}
			var sol := solve_shared(px, py, gx, gy)
			if sol.is_empty():
				return {}
			period = sol[0]
			phx = sol[1]
			phy = sol[2]
			var tol := maxf(1.5, 0.06 * period)
			rx = _residuals(px, period, phx)
			ry = _residuals(py, period, phy)
			for i in px.size():
				if absf(rx[i]) > tol:
					gx[i] = 0
			for i in py.size():
				if absf(ry[i]) > tol:
					gy[i] = 0
	if period < PMIN * 0.75 or period > PMAX * 1.25:
		return {}
	var ss := 0.0
	var cnt := 0
	for i in px.size():
		if gx[i] == 1:
			ss += rx[i] * rx[i]
			cnt += 1
	for i in py.size():
		if gy[i] == 1:
			ss += ry[i] * ry[i]
			cnt += 1
	return {"P": period, "phx": phx, "phy": phy, "rms": sqrt(ss / maxi(1, cnt))}


## Lines of the lattice whose dilated evidence is in the top decile: Vector2i(hits, expected lines).
static func hits_at(ed: PackedFloat64Array, thr: float, period: float, phi: float, n: int) -> Vector2i:
	var n0 := ceili(-phi / period)
	var n1 := floori((n - 1 - phi) / period)
	var h := 0
	for k in range(n0, n1 + 1):
		var xi := roundi(phi + k * period)
		if xi >= 0 and xi < n and ed[xi] > thr:
			h += 1
	return Vector2i(h, n1 - n0 + 1)


## Hit count at other phases of the same period: Vector2(robust mean, robust std) = the null.
static func phase_null(ed: PackedFloat64Array, thr: float, period: float, phi: float, n: int, lines: int) -> Vector2:
	var vals := PackedFloat64Array()
	var p0 := fposmod(phi, period)
	for k in NULL_PHASES:
		var f := fposmod(phi + (k + 0.5) * period / NULL_PHASES, period)
		var d := absf(f - p0)
		if minf(d, period - d) < 1.5:
			continue
		vals.append(hits_at(ed, thr, period, f, n).x)
	if vals.size() < 4:
		return Vector2(0.0, 1.0)
	var m := median(vals)
	var dev := PackedFloat64Array()
	for v in vals:
		dev.append(absf(v - m))
	var mad := median(dev) * 1.4826
	var q := clampf(m / maxi(1, lines), 0.05, 0.5)
	return Vector2(m, maxf(maxf(mad, sqrt(lines * q * (1.0 - q))), 0.5))


static func confidence(z: float, fmin: float) -> float:
	var cz := 1.0 - exp(-(z - 3.0) / 5.0) if z > 3.0 else 0.0
	return clampf(cz * minf(1.0, fmin / 0.5), 0.0, 1.0)


## Scores a fitted lattice: adds hits per axis (hx/Lx, hy/Ly), fractions, z and conf (0 = rejected).
static func evaluate(exd: PackedFloat64Array, eyd: PackedFloat64Array, thx: float, thy: float, fit: Dictionary, w_px: int, h_px: int) -> Dictionary:
	var c := fit.duplicate()
	var hx := hits_at(exd, thx, fit.P, fit.phx, w_px)
	var hy := hits_at(eyd, thy, fit.P, fit.phy, h_px)
	c.hx = hx.x
	c.Lx = hx.y
	c.hy = hy.x
	c.Ly = hy.y
	c.fx = float(hx.x) / maxi(1, hx.y)
	c.fy = float(hy.x) / maxi(1, hy.y)
	c.z = 0.0
	c.conf = 0.0
	if hx.y < MIN_LINES or hy.y < MIN_LINES or hx.x < MIN_HITS or hy.x < MIN_HITS \
			or hx.x + hy.x < MIN_HITS_TOTAL or minf(c.fx, c.fy) < 0.3 or fit.P < 10.0:
		return c
	var nx := phase_null(exd, thx, fit.P, fit.phx, w_px, hx.y)
	var ny := phase_null(eyd, thy, fit.P, fit.phy, h_px, hy.y)
	c.z = (hx.x + hy.x - nx.x - ny.x) / sqrt(nx.y * nx.y + ny.y * ny.y)
	c.conf = confidence(c.z, minf(c.fx, c.fy))
	return c


## Every plausible square lattice of the two profiles, best first. Each has P, phx, phy, rms, hx, Lx,
## hy, Ly, fx, fy, z, conf, kind ("dark"/"light") and the raw evidence arrays ex, ey.
static func analyze(col: PackedFloat64Array, row: PackedFloat64Array, w_px: int, h_px: int) -> Array[Dictionary]:
	var evx := line_evidence(col)
	var evy := line_evidence(row)
	var results: Array[Dictionary] = []
	for kind_i in 2:
		var ex := evx[kind_i]
		var ey := evy[kind_i]
		var cands := {}
		for p in autocorr_candidates(ex, w_px):
			cands[p] = true
		for p in autocorr_candidates(ey, h_px):
			cands[p] = true
		for p in cands.keys().duplicate():
			if p * 2 <= PMAX:
				cands[p * 2] = true
			if p / 2 >= PMIN:
				cands[p / 2] = true
		var exc := compress(ex)
		var eyc := compress(ey)
		var exdc := dilate(exc)
		var eydc := dilate(eyc)
		var exd := dilate(ex)
		var eyd := dilate(ey)
		var thx := percentile(exd, 0.9)
		var thy := percentile(eyd, 0.9)
		var found: Array[Dictionary] = []
		var periods := cands.keys()
		periods.sort()
		for p0 in periods:
			var pxs := best_phases(exdc, p0, w_px)
			var pys := best_phases(eydc, p0, h_px)
			for i in maxi(pxs.size(), pys.size()):
				var fit := joint_fit(ex, ey, float(p0), pxs[mini(i, pxs.size() - 1)], pys[mini(i, pys.size() - 1)], w_px, h_px)
				if fit.is_empty():
					continue
				var c := evaluate(exd, eyd, thx, thy, fit, w_px, h_px)
				if c.conf <= 0.0:
					continue
				c.kind = "dark" if kind_i == 0 else "light"
				c.ex = ex
				c.ey = ey
				found.append(c)
		found.sort_custom(_by_conf)
		var kept: Array[Dictionary] = []
		for c in found:
			var dup := false
			for k in kept:
				if absf(c.P - k.P) < 0.02 * k.P:
					dup = true
					break
			if not dup:
				kept.append(c)
		results.append_array(kept)
	results.sort_custom(_by_conf)
	return results


## Median raw evidence on each of the k sub-lattices phi + (n + j/k) * period, j = 0..k-1.
static func sublattice_strengths(e: PackedFloat64Array, period: float, phi: float, n: int, k: int) -> PackedFloat64Array:
	var n0 := ceili(-phi / period)
	var n1 := floori((n - 1 - phi) / period)
	var out := PackedFloat64Array()
	for j in k:
		var vals := PackedFloat64Array()
		for m in range(n0, n1 + 1):
			var xi := roundi(phi + (m + float(j) / k) * period)
			if xi >= 1 and xi < n - 1:
				vals.append(maxf(e[xi - 1], maxf(e[xi], e[xi + 1])))
		out.append(median(vals))
	return out


static func _by_conf(a: Dictionary, b: Dictionary) -> bool:
	return a.conf > b.conf


static func _zeros(n: int) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(n)
	out.fill(0.0)
	return out


static func _amps(pts: PackedVector3Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for p in pts:
		out.append(p.z)
	return out


static func _flags(pts: PackedVector3Array, min_amp: float) -> PackedByteArray:
	var out := PackedByteArray()
	for p in pts:
		out.append(1 if p.z >= min_amp else 0)
	return out


static func _residuals(pts: PackedVector3Array, period: float, phi: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for p in pts:
		out.append(p.y - (period * p.x + phi))
	return out
