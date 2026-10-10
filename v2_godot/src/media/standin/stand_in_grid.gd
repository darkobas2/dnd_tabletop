class_name StandInGrid
extends RefCounted
## The exact grid of an AI stand-in map: the aspect ratio Gemini makes that is nearest to the squares asked for, the
## crop that leaves whole square cells from the picture's corner, and the check against grid lines the model drew
## anyway (GridDetector), whose lattice the picture is then cropped or padded to. Thread-safe: Image in, data out.

## Aspect ratios every image model accepts -> width / height.
const ASPECTS := {"1:1": 1.0, "5:4": 1.25, "4:3": 4.0 / 3.0, "3:2": 1.5, "16:9": 16.0 / 9.0, "21:9": 21.0 / 9.0,
	"4:5": 0.8, "3:4": 0.75, "2:3": 2.0 / 3.0, "9:16": 9.0 / 16.0}
## Pixels at 1K from Google's table; 2K and 4K are twice and four times as many per side.
const PX_1K := {"1:1": Vector2i(1024, 1024), "5:4": Vector2i(1152, 928), "4:3": Vector2i(1200, 896),
	"3:2": Vector2i(1264, 848), "16:9": Vector2i(1376, 768), "21:9": Vector2i(1584, 672), "4:5": Vector2i(928, 1152),
	"3:4": Vector2i(896, 1200), "2:3": Vector2i(848, 1264), "9:16": Vector2i(768, 1376)}
const SIZE_SCALE := {"1K": 1, "2K": 2, "4K": 4}
const MIN_SQUARES := 4
const MAX_SQUARES := 100
## Fewer pixels per square than this look soft on a TV.
const SOFT_PX := 60.0
## Printed lines this close to the planned cell size are the planned grid, drawn by the model.
const MATCH_TOL := 0.04
## A lattice of other cells is taken over by default only when the detector is this sure of it.
const DRAWN_DEFAULT_CONF := 0.6
## Lattices finer or coarser than this against the planned cell are textures (tiles, planks), not a grid.
const MAX_CELL_RATIO := 2.5
const MIN_CELL_PX := 8.0
const KIND_NONE := "none"
const KIND_MATCHES := "matches"
const KIND_DIFFERS := "differs"
const USE_PLAN := "plan"
const USE_DRAWN := "drawn"


static func nearest_aspect(cols: int, rows: int) -> String:
	var want := log(float(maxi(1, cols)) / maxi(1, rows))
	var best := "1:1"
	var best_d := INF
	for a: String in ASPECTS:
		var d := absf(log(float(ASPECTS[a])) - want)
		if d < best_d - 1e-9:
			best_d = d
			best = a
	return best


## The grid the map is made for: {cols, rows, aspect, asked: Vector2i, changed}. One side stays as asked and the other
## grows to the aspect ratio, so the area asked for is always covered.
static func plan(cols: int, rows: int) -> Dictionary:
	var asked := Vector2i(clampi(cols, MIN_SQUARES, MAX_SQUARES), clampi(rows, MIN_SQUARES, MAX_SQUARES))
	var aspect := nearest_aspect(asked.x, asked.y)
	var ratio: float = ASPECTS[aspect]
	var out := asked
	if ratio >= float(asked.x) / asked.y:
		out.x = roundi(asked.y * ratio)
	else:
		out.y = roundi(asked.x / ratio)
	return {"cols": out.x, "rows": out.y, "aspect": aspect, "asked": asked, "changed": out != Vector2i(cols, rows)}


## The picture's size in pixels for an aspect ratio and image size (Google's table).
static func expected_px(aspect: String, size: String) -> Vector2i:
	return (PX_1K.get(aspect, Vector2i(1024, 1024)) as Vector2i) * int(SIZE_SCALE.get(size, 1))


static func px_per_square(p: Dictionary, size: String) -> float:
	var px := expected_px(String(p.aspect), size)
	return minf(float(px.x) / int(p.cols), float(px.y) / int(p.rows))


## The centered crop of a picture of [param img_px] that holds exactly cols × rows square cells: {rect: Rect2i, cell}.
static func fit(img_px: Vector2i, cols: int, rows: int) -> Dictionary:
	var cell := minf(float(img_px.x) / maxi(1, cols), float(img_px.y) / maxi(1, rows))
	var size := Vector2i(mini(img_px.x, floori(cols * cell + 0.001)), mini(img_px.y, floori(rows * cell + 0.001)))
	var pos := Vector2i(floori((img_px.x - size.x) * 0.5), floori((img_px.y - size.y) * 0.5))
	return {"rect": Rect2i(pos, size), "cell": float(size.x) / maxi(1, cols)}


## What the picture's own lines say about the planned grid: {kind, cell, origin, cols, rows, confidence, default}.
## [param det] is GridDetector.detect() with the plan as its hint.
static func check(det: Dictionary, cols: int, rows: int, img_px: Vector2i) -> Dictionary:
	if det.is_empty() or String(det.get("source", "")) != "detected":
		return {"kind": KIND_NONE, "default": USE_PLAN}
	var planned := minf(float(img_px.x) / maxi(1, cols), float(img_px.y) / maxi(1, rows))
	var cell := float(det.get("cell_px", 0.0))
	var conf := float(det.get("confidence", 0.0))
	var out := {"cell": cell, "origin": det.get("origin_px", Vector2.ZERO), "cols": int(det.get("cols", 1)),
		"rows": int(det.get("rows", 1)), "confidence": conf}
	if cell < MIN_CELL_PX or cell > planned * MAX_CELL_RATIO or cell < planned / MAX_CELL_RATIO:
		return {"kind": KIND_NONE, "default": USE_PLAN}
	if absf(cell - planned) <= MATCH_TOL * planned:
		out["kind"] = KIND_MATCHES
		out["default"] = USE_DRAWN
	else:
		out["kind"] = KIND_DIFFERS
		out["default"] = USE_DRAWN if conf >= DRAWN_DEFAULT_CONF else USE_PLAN
	return out


## The region of the picture that starts and ends on the drawn lattice: the partial cell at an edge is padded to a whole
## one when at least half of it shows, else cropped off. {rect: Rect2i (may reach outside the picture), cell, cols, rows}.
static func align(chk: Dictionary, img_px: Vector2i) -> Dictionary:
	var cell := float(chk.cell)
	var o := MapCalibration.wrap_origin(chk.origin, cell)
	var n := MapCalibration.fit_counts(cell, o, Vector2(img_px))
	var pos := Vector2i(roundi(o.x), roundi(o.y))
	var size := Vector2i(roundi(n.x * cell), roundi(n.y * cell))
	return {"rect": Rect2i(pos, size), "cell": float(size.x) / n.x, "cols": n.x, "rows": n.y}


## The map for the chosen grid: {image, cal (MapCalibration keys, origin at the corner), cols, rows, padded}.
static func make_map(img: Image, chk: Dictionary, cols: int, rows: int, use: String) -> Dictionary:
	var px := Vector2i(img.get_width(), img.get_height())
	var drawn := use == USE_DRAWN and String(chk.get("kind", KIND_NONE)) != KIND_NONE
	var f := align(chk, px) if drawn else fit(px, cols, rows)
	var n := Vector2i(int(f.cols), int(f.rows)) if drawn else Vector2i(cols, rows)
	var rect: Rect2i = f.rect
	var out := crop_pad(img, rect)
	var cal := MapCalibration.from_fields({"cell_px": float(f.cell), "origin": Vector2.ZERO, "cols": n.x, "rows": n.y,
		"source": "detected" if drawn else "dm", "confidence": float(chk.get("confidence", 1.0)) if drawn else 1.0,
		"notes": "aligned to the lines in the picture" if drawn else "exact grid of the AI picture"}, Vector2(rect.size))
	var inside := Rect2i(Vector2i.ZERO, px)
	return {"image": out, "cal": cal, "cols": n.x, "rows": n.y, "padded": not inside.encloses(rect)}


## [param rect] of [param img]; where it reaches outside, the picture's edge is mirrored in.
static func crop_pad(img: Image, rect: Rect2i) -> Image:
	var src := img
	if src.get_format() != Image.FORMAT_RGB8:
		src = img.duplicate() as Image
		if src.is_compressed():
			src.decompress()
		src.convert(Image.FORMAT_RGB8)
	var inside := rect.intersection(Rect2i(0, 0, src.get_width(), src.get_height()))
	if inside == rect:
		return src.get_region(rect)
	var out := Image.create(rect.size.x, rect.size.y, false, Image.FORMAT_RGB8)
	var at := inside.position - rect.position
	out.blit_rect(src, inside, at)
	var left := at.x
	var right := rect.size.x - (at.x + inside.size.x)
	var top := at.y
	var bottom := rect.size.y - (at.y + inside.size.y)
	if left > 0:
		_mirror(out, Rect2i(at.x, 0, mini(left, inside.size.x), rect.size.y), Vector2i(at.x - mini(left, inside.size.x), 0), true)
	if right > 0:
		var w := mini(right, inside.size.x)
		_mirror(out, Rect2i(at.x + inside.size.x - w, 0, w, rect.size.y), Vector2i(at.x + inside.size.x, 0), true)
	if top > 0:
		_mirror(out, Rect2i(0, at.y, rect.size.x, mini(top, inside.size.y)), Vector2i(0, at.y - mini(top, inside.size.y)), false)
	if bottom > 0:
		var h := mini(bottom, inside.size.y)
		_mirror(out, Rect2i(0, at.y + inside.size.y - h, rect.size.x, h), Vector2i(0, at.y + inside.size.y), false)
	return out


static func _mirror(img: Image, from: Rect2i, to: Vector2i, horizontal: bool) -> void:
	var strip := img.get_region(from)
	if horizontal:
		strip.flip_x()
	else:
		strip.flip_y()
	img.blit_rect(strip, Rect2i(Vector2i.ZERO, strip.get_size()), to)
