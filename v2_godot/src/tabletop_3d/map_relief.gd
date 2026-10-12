class_name MapRelief
extends RefCounted

## Map relief: a depth estimate of the painting (BASE/_depth/<map file stem>.png, near = bright) raises the map
## plane into a height field; the floor (the median depth) stays at 0.
const PER_CELL := 4
const HEIGHT := 1.6
## The table top is just under the board: nothing goes below the floor, and a band above it stays flat to walk on.
const FLAT := 0.08
const LIFT := 0.012
const MAX := 1.5


## Heights for the vertex grid from a depth image: the median is the floor.
static func heights(img: Image, n: Vector2i) -> PackedFloat32Array:
	var small := img.duplicate() as Image
	if small.is_compressed():
		small.decompress()
	small.convert(Image.FORMAT_L8)
	small.resize(n.x + 1, n.y + 1, Image.INTERPOLATE_LANCZOS)
	var raw := PackedFloat32Array()
	raw.resize((n.x + 1) * (n.y + 1))
	var hist := PackedInt32Array()
	hist.resize(256)
	for z in n.y + 1:
		for x in n.x + 1:
			var v := small.get_pixel(x, z).r
			raw[z * (n.x + 1) + x] = v
			hist[clampi(int(v * 255.0), 0, 255)] += 1
	var half := raw.size() / 2
	var floor_v := 0.0
	var acc := 0
	for i in 256:
		acc += hist[i]
		if acc >= half:
			floor_v = i / 255.0
			break
	for i in raw.size():
		var h := (raw[i] - floor_v) * HEIGHT
		h = maxf(h - FLAT, 0.0)
		raw[i] = minf(h, MAX) + LIFT
	return raw
