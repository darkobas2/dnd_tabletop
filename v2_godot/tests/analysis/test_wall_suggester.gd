extends "res://tests/lib/assertions.gd"

## WallSuggester: synthetic dungeon rooms (void boundary, ink walls, furniture that must not count), outdoor
## scenes (a cottage's dark walls, outlined boulders vs. dirt, water and bushes), the map type switch, grid
## offsets, select() thresholds, a worker-thread run, real maps and the time budgets.
## Run: godot --headless --path . -s res://tests/analysis/test_wall_suggester.gd

const CELL := 40
const COLS := 20
const ROWS := 14
const VOID := Color8(41, 49, 60)
const INK := Color8(25, 22, 20)
const TIME_BUDGET_MS := 400.0
const OUTDOOR_BUDGET_MS := 1500.0
const SLATE := Color8(28, 32, 36)
const HERB := "map_library/Forest/Witchs Herbgarden - 32x22.jpg"

var _seed: int = 12345


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_void_room(Vector2.ZERO)
	_test_void_room(Vector2(13, 7))
	_test_fill_void()
	_test_ink_walls()
	_test_outdoor_texture()
	_test_outdoor_cottage()
	_test_outdoor_boulders()
	_test_map_type()
	_test_select()
	_test_edge_cases()
	await _test_worker_thread()
	_test_real_maps()
	_test_real_outdoor_maps()
	finish()


# =========================================================================== scenes

func _noise() -> int:
	_seed = (_seed * 1103515245 + 12345) & 0x7fffffff
	return (_seed >> 16) % 41 - 20


## Textured floor everywhere (or a flat void fill with a floor room at cells 4..15 x 3..10 when [param room]);
## the whole scene is drawn shifted by [param off] so the grid origin can be tested.
func _scene(room: bool, off: Vector2 = Vector2.ZERO) -> Image:
	var w := COLS * CELL
	var h := ROWS * CELL
	var data := PackedByteArray()
	data.resize(w * h * 3)
	_seed = 12345
	for y in h:
		for x in w:
			var o := (y * w + x) * 3
			var gx := float(x) - off.x
			var gy := float(y) - off.y
			var floor_here := not room or (gx >= 4 * CELL and gx < 16 * CELL and gy >= 3 * CELL and gy < 11 * CELL)
			if floor_here:
				var n := _noise()
				data[o] = clampi(150 + n, 0, 255)
				data[o + 1] = clampi(130 + n, 0, 255)
				data[o + 2] = clampi(100 + n, 0, 255)
			else:
				data[o] = VOID.r8
				data[o + 1] = VOID.g8
				data[o + 2] = VOID.b8
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, data)
	if room:
		# 10 px ink outline just outside the floor: the ring cells hold 10 px ink + 30 px void
		var x0 := 4 * CELL + off.x
		var y0 := 3 * CELL + off.y
		var x1 := 16 * CELL + off.x
		var y1 := 11 * CELL + off.y
		img.fill_rect(Rect2i(int(x0) - 10, int(y0) - 10, int(x1 - x0) + 20, 10), INK)
		img.fill_rect(Rect2i(int(x0) - 10, int(y1), int(x1 - x0) + 20, 10), INK)
		img.fill_rect(Rect2i(int(x0) - 10, int(y0), 10, int(y1 - y0)), INK)
		img.fill_rect(Rect2i(int(x1), int(y0), 10, int(y1 - y0)), INK)
	return img


## Furniture: a 1-cell dark table at (8, 6), a 2x2 dark chest across cells (11..12, 7..8), thin 1 px outlines.
func _add_furniture(img: Image, off: Vector2 = Vector2.ZERO) -> void:
	var dark := Color8(30, 28, 26)
	img.fill_rect(Rect2i(int(8 * CELL + 8 + off.x), int(6 * CELL + 8 + off.y), 24, 24), dark)
	img.fill_rect(Rect2i(int(12 * CELL - 30 + off.x), int(8 * CELL - 30 + off.y), 60, 60), dark)
	var r := Rect2i(int(5 * CELL + 5 + off.x), int(4 * CELL + 5 + off.y), 100, 60)
	img.fill_rect(Rect2i(r.position, Vector2i(r.size.x, 1)), dark)
	img.fill_rect(Rect2i(r.position + Vector2i(0, r.size.y), Vector2i(r.size.x, 1)), dark)
	img.fill_rect(Rect2i(r.position, Vector2i(1, r.size.y)), dark)
	img.fill_rect(Rect2i(r.position + Vector2i(r.size.x, 0), Vector2i(1, r.size.y)), dark)


## The void-side cells holding the ink outline; the four corners hold only a 10x10 ink corner (94% void).
func _ring() -> Dictionary:
	var out := {}
	for y in range(2, 12):
		for x in range(3, 17):
			var edge_x := x == 3 or x == 16
			var edge_y := y == 2 or y == 11
			if edge_x != edge_y:
				out[Vector2i(x, y)] = true
	return out


func _cellset(cells: Array) -> Dictionary:
	var out := {}
	for c: Variant in cells:
		out[c] = true
	return out


func _precision_recall(got: Dictionary, expected: Dictionary) -> Vector2:
	var hit := 0
	for c: Variant in got:
		if expected.has(c):
			hit += 1
	return Vector2(float(hit) / maxf(1.0, got.size()), float(hit) / maxf(1.0, expected.size()))


# =========================================================================== tests

func _test_void_room(off: Vector2) -> void:
	section("void room, grid offset %s" % off)
	var img := _scene(true, off)
	_add_furniture(img, off)
	var res := WallSuggester.suggest(img, CELL, off, COLS, ROWS)
	var got := _cellset(res.cells)
	var pr := _precision_recall(got, _ring())
	check(res.scores.size() == COLS * ROWS, "scores are per cell, row-major (%d)" % res.scores.size())
	check(pr.x >= 0.95, "precision %.2f on the void boundary ring" % pr.x)
	check(pr.y >= 0.95, "recall %.2f on the void boundary ring (%d cells)" % [pr.y, got.size()])
	check(not got.has(Vector2i(8, 6)), "a single dark table is not a wall")
	var chest := 0
	for c in [Vector2i(11, 7), Vector2i(12, 7), Vector2i(11, 8), Vector2i(12, 8)]:
		if got.has(c):
			chest += 1
	check(chest == 0, "a 2x2 dark chest is not a wall (%d cells marked)" % chest)
	var interior := 0
	for c: Variant in got:
		var v: Vector2i = c
		if v.x >= 4 and v.x <= 15 and v.y >= 3 and v.y <= 10:
			interior += 1
	check(interior == 0, "no floor cell inside the room is a wall (%d)" % interior)
	var vc := 0
	for c: Variant in got:
		var v: Vector2i = c
		if v.x <= 2 or v.x >= 17 or v.y <= 1 or v.y >= 12:
			vc += 1
	check(vc == 0, "interior void cells stay unmarked without fill_void (%d)" % vc)
	check(res.notes.contains("void colour"), "notes name the void colour: " + res.notes)


func _test_fill_void() -> void:
	section("fill_void")
	var img := _scene(true)
	var res := WallSuggester.suggest(img, CELL, Vector2.ZERO, COLS, ROWS, {"fill_void": true})
	var got := _cellset(res.cells)
	var expected := COLS * ROWS - 12 * 8
	check(got.size() == expected, "every non-floor cell is marked: %d of %d" % [got.size(), expected])
	check(got.has(Vector2i(0, 0)) and not got.has(Vector2i(9, 6)), "corner void marked, room centre not")


func _test_ink_walls() -> void:
	section("interior ink walls without a void")
	var img := _scene(false)
	# a 10 px wall centred in row 7, cols 2..17; a 2 px line in row 3; a lone dark blob at (10, 10)
	img.fill_rect(Rect2i(2 * CELL, 7 * CELL + 15, 16 * CELL, 10), Color8(12, 10, 10))
	img.fill_rect(Rect2i(2 * CELL, 3 * CELL + 19, 16 * CELL, 2), Color8(12, 10, 10))
	img.fill_rect(Rect2i(10 * CELL + 8, 10 * CELL + 8, 24, 24), Color8(12, 10, 10))
	var res := WallSuggester.suggest(img, CELL, Vector2.ZERO, COLS, ROWS)
	var got := _cellset(res.cells)
	var expected := {}
	for x in range(2, 18):
		expected[Vector2i(x, 7)] = true
	var pr := _precision_recall(got, expected)
	check(pr.x >= 0.95, "precision %.2f on the ink wall run" % pr.x)
	check(pr.y >= 0.95, "recall %.2f on the ink wall run (%d cells)" % [pr.y, got.size()])
	var thin := 0
	for x in range(2, 18):
		if got.has(Vector2i(x, 3)):
			thin += 1
	check(thin == 0, "a 2 px line (furniture outline) is not a wall (%d)" % thin)
	check(not got.has(Vector2i(10, 10)), "a lone dark blob is not a wall")
	check(res.notes.begins_with("no flat void"), "notes say no void was found: " + res.notes)
	var s: float = res.scores[7 * COLS + 9]
	check(s >= 0.5 and s < 1.0, "an ink wall cell scores between threshold and 1 (%.2f)" % s)


func _test_outdoor_texture() -> void:
	section("outdoor texture")
	var w := COLS * CELL
	var h := ROWS * CELL
	var data := PackedByteArray()
	data.resize(w * h * 3)
	_seed = 777
	for i in w * h:
		var n := _noise()
		var n2 := _noise()
		var o := i * 3
		data[o] = clampi(70 + n, 0, 255)
		data[o + 1] = clampi(110 + n + n2, 0, 255)
		data[o + 2] = clampi(60 + n, 0, 255)
		if (n2 > 17):   # scattered dark speckles (leaves)
			data[o] = 20
			data[o + 1] = 40
			data[o + 2] = 20
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, data)
	var res := WallSuggester.suggest(img, CELL, Vector2.ZERO, COLS, ROWS)
	check(res.cells.is_empty(), "grass/foliage texture yields no walls (%d)" % res.cells.size())


## Grass noise (green, textured) everywhere: what natural maps are made of.
func _grass() -> Image:
	var w := COLS * CELL
	var h := ROWS * CELL
	var data := PackedByteArray()
	data.resize(w * h * 3)
	_seed = 4242
	for i in w * h:
		var n := _noise()
		var o := i * 3
		data[o] = clampi(80 + n, 0, 255)
		data[o + 1] = clampi(125 + n, 0, 255)
		data[o + 2] = clampi(60 + n, 0, 255)
	return Image.create_from_data(w, h, false, Image.FORMAT_RGB8, data)


## A cottage on grass: a wooden floor inside 12 px slate walls centred in cell rows 3 and 10 and columns 4
## and 15, a door in the bottom wall at cells 9..10, a dark table inside and a dark green bush outside.
func _cottage() -> Image:
	var img := _grass()
	_seed = 99
	for y in range(3 * CELL + 20, 10 * CELL + 20):
		for x in range(4 * CELL + 20, 15 * CELL + 20):
			var n := _noise() >> 1
			img.set_pixel(x, y, Color8(125 + n, 92 + n, 62 + n))
	var half := 6
	var x0 := 4 * CELL + 20
	var x1 := 15 * CELL + 20
	var y0 := 3 * CELL + 20
	var y1 := 10 * CELL + 20
	img.fill_rect(Rect2i(x0 - half, y0 - half, x1 - x0 + 2 * half, 2 * half), SLATE)
	img.fill_rect(Rect2i(x0 - half, y1 - half, 9 * CELL - x0 + half, 2 * half), SLATE)
	img.fill_rect(Rect2i(11 * CELL, y1 - half, x1 + half - 11 * CELL, 2 * half), SLATE)
	img.fill_rect(Rect2i(x0 - half, y0 - half, 2 * half, y1 - y0 + 2 * half), SLATE)
	img.fill_rect(Rect2i(x1 - half, y0 - half, 2 * half, y1 - y0 + 2 * half), SLATE)
	img.fill_rect(Rect2i(8 * CELL + 8, 6 * CELL + 8, 24, 24), Color8(30, 26, 24))
	img.fill_rect(Rect2i(17 * CELL, 5 * CELL, 2 * CELL, 2 * CELL), Color8(20, 45, 25))
	return img


func _cottage_walls() -> Dictionary:
	var out := {}
	for x in range(4, 16):
		out[Vector2i(x, 3)] = true
		if x != 9 and x != 10:
			out[Vector2i(x, 10)] = true
	for y in range(4, 10):
		out[Vector2i(4, y)] = true
		out[Vector2i(15, y)] = true
	return out


## Grass with two outlined, softly shaded boulders (3 cells across), a tan dirt patch, a blue pond with a bank
## line and a green bush with an outline: only the boulders are obstacles.
func _boulders() -> Image:
	var img := _grass()
	_disc(img, Vector2(5.5, 4.5) * CELL, 1.5 * CELL, Color8(132, 86, 70), true, 3)
	_disc(img, Vector2(14.5, 9.5) * CELL, 1.6 * CELL, Color8(120, 120, 128), true, 3)
	_disc(img, Vector2(14.5, 3.5) * CELL, 1.6 * CELL, Color8(196, 160, 108), false, 0)
	_disc(img, Vector2(5.5, 10.5) * CELL, 1.6 * CELL, Color8(64, 112, 176), true, 2)
	_disc(img, Vector2(10.0, 7.0) * CELL, 1.2 * CELL, Color8(60, 140, 50), true, 3)
	return img


func _disc(img: Image, c: Vector2, r: float, col: Color, outline: bool, ink_px: int) -> void:
	var x0 := int(c.x - r - ink_px - 1)
	var y0 := int(c.y - r - ink_px - 1)
	for y in range(y0, int(c.y + r + ink_px + 2)):
		for x in range(x0, int(c.x + r + ink_px + 2)):
			var d := Vector2(x + 0.5, y + 0.5).distance_to(c)
			if d <= r:
				# lit from the top left
				var shade := 1.0 + 0.12 * ((c.x - x) + (c.y - y)) / r
				img.set_pixel(x, y, Color(col.r * shade, col.g * shade, col.b * shade))
			elif outline and d <= r + ink_px:
				img.set_pixel(x, y, Color8(28, 22, 20))


func _test_outdoor_cottage() -> void:
	section("outdoor: a cottage's walls on grass")
	var res := WallSuggester.suggest(_cottage(), CELL, Vector2.ZERO, COLS, ROWS)
	var got := _cellset(res.cells)
	var pr := _precision_recall(got, _cottage_walls())
	check(res.map_type == "outdoor" and res.notes.contains("outdoor map"), "no void on a green map: outdoor (%s)" % res.notes)
	check(pr.x >= 0.9, "precision %.2f on the cottage walls (%d cells)" % [pr.x, got.size()])
	check(pr.y >= 0.85, "recall %.2f on the 34 cottage wall cells" % pr.y)
	check(not got.has(Vector2i(9, 10)) and not got.has(Vector2i(10, 10)), "the door stays open")
	check(not got.has(Vector2i(8, 6)), "a dark table inside is not a wall")
	var bush := 0
	for c in [Vector2i(17, 5), Vector2i(18, 5), Vector2i(17, 6), Vector2i(18, 6)]:
		if got.has(c):
			bush += 1
	check(bush == 0, "a dark green bush is not a wall (%d)" % bush)
	var floor_n := 0
	for c: Variant in got:
		var v: Vector2i = c
		if v.x >= 6 and v.x <= 13 and v.y >= 5 and v.y <= 8:
			floor_n += 1
	check(floor_n == 0, "no cell of the floor is a wall (%d)" % floor_n)
	var s: float = res.scores[3 * COLS + 9]
	check(s >= 0.5 and s < 1.0, "a wall-line cell scores between the threshold and 1 (%.2f)" % s)


func _test_outdoor_boulders() -> void:
	section("outdoor: outlined boulders, not dirt, water or bushes")
	var res := WallSuggester.suggest(_boulders(), CELL, Vector2.ZERO, COLS, ROWS)
	var got := _cellset(res.cells)
	var in_rock := func(c: Vector2i, center: Vector2, r: float) -> bool: return (Vector2(c) + Vector2(0.5, 0.5)).distance_to(center) <= r
	var brown := 0
	var grey := 0
	var stray := 0
	for c: Variant in got:
		var v: Vector2i = c
		if in_rock.call(v, Vector2(5.5, 4.5), 1.6):
			brown += 1
		elif in_rock.call(v, Vector2(14.5, 9.5), 1.7):
			grey += 1
		else:
			stray += 1
	check(res.map_type == "outdoor", "a green map without void is outdoor: " + res.notes)
	check(brown >= 5, "the brown boulder is an obstacle (%d cells)" % brown)
	check(grey >= 5, "the grey boulder is an obstacle (%d cells)" % grey)
	check(stray == 0, "dirt, the pond and the bush are not (%d stray cells)" % stray)
	check(res.notes.contains("rock/house cells"), "notes count rock cells: " + res.notes)


func _test_map_type() -> void:
	section("map type")
	var cottage := _cottage()
	var dungeon := WallSuggester.suggest(cottage, CELL, Vector2.ZERO, COLS, ROWS, {"map_type": "dungeon"})
	check(dungeon.map_type == "dungeon" and not dungeon.notes.contains("outdoor"), "dungeon: no outdoor analysis (%s)" % dungeon.notes)
	var strokes := 0
	for c: Variant in dungeon.cells:
		var sc: float = dungeon.scores[(c as Vector2i).y * COLS + (c as Vector2i).x]
		if sc > 0.0 and sc < 1.0:
			strokes += 1
	check(strokes == dungeon.cells.size(), "dungeon: only ink-stroke evidence (%d of %d cells)" % [strokes, dungeon.cells.size()])
	var room := _scene(true)
	var auto := WallSuggester.suggest(room, CELL, Vector2.ZERO, COLS, ROWS)
	var forced := WallSuggester.suggest(room, CELL, Vector2.ZERO, COLS, ROWS, {"map_type": "outdoor"})
	check(auto.map_type == "dungeon", "auto with a void: dungeon")
	check(forced.map_type == "outdoor" and _precision_recall(_cellset(forced.cells), _ring()).y >= 0.95,
		"outdoor forced on a void room: still the void ring (%s)" % forced.notes)
	var ink := _scene(false)
	check(WallSuggester.suggest(ink, CELL, Vector2.ZERO, COLS, ROWS).map_type == "dungeon", "auto without void on a brown floor: dungeon")
	_add_furniture(ink)
	var forced_ink := WallSuggester.suggest(ink, CELL, Vector2.ZERO, COLS, ROWS, {"map_type": "outdoor"})
	check(forced_ink.notes.contains(", 0 rock/house cells"), "outdoor forced on a floor that is not natural: no rocks / houses (%s)" % forced_ink.notes)


func _test_select() -> void:
	section("select")
	var img := _scene(true)
	img.fill_rect(Rect2i(6 * CELL, 6 * CELL + 15, 6 * CELL, 10), Color8(12, 10, 10))
	var res := WallSuggester.suggest(img, CELL, Vector2.ZERO, COLS, ROWS)
	var scores: PackedFloat32Array = res.scores
	var loose := WallSuggester.select(scores, COLS, ROWS, 0.3)
	var normal := WallSuggester.select(scores, COLS, ROWS, 0.5)
	var strict := WallSuggester.select(scores, COLS, ROWS, 0.9)
	var void_only := WallSuggester.select(scores, COLS, ROWS, 1.5)
	check(normal.size() == res.cells.size() and _cellset(normal) == _cellset(res.cells), "select at the default threshold reproduces suggest()")
	check(loose.size() >= normal.size() and normal.size() >= strict.size() and strict.size() >= void_only.size(),
		"higher thresholds select fewer cells (%d >= %d >= %d >= %d)" % [loose.size(), normal.size(), strict.size(), void_only.size()])
	check(_cellset(void_only) == _ring(), "a threshold above 1 keeps only the void boundary (%d cells)" % void_only.size())
	var ink_found := 0
	for x in range(6, 12):
		if _cellset(normal).has(Vector2i(x, 6)):
			ink_found += 1
	check(ink_found == 6, "the interior ink wall is selected at 0.5 (%d of 6)" % ink_found)
	# a lone high score is dropped as furniture unless min_run allows it
	var lone := PackedFloat32Array()
	lone.resize(COLS * ROWS)
	lone[5 * COLS + 5] = 0.9
	check(WallSuggester.select(lone, COLS, ROWS, 0.5).is_empty(), "a lone stroke cell is dropped")
	check(WallSuggester.select(lone, COLS, ROWS, 0.5, {"min_run": 1, "drop_blobs": false}).size() == 1, "min_run 1 keeps it")
	lone[5 * COLS + 6] = 0.9
	lone[6 * COLS + 5] = 0.9
	lone[6 * COLS + 6] = 0.9
	check(WallSuggester.select(lone, COLS, ROWS, 0.5).is_empty(), "a 2x2 blob is dropped")
	check(WallSuggester.select(lone, COLS, ROWS, 0.5, {"drop_blobs": false}).size() == 4, "drop_blobs false keeps it")
	lone[5 * COLS + 7] = 0.35
	check(WallSuggester.select(lone, COLS, ROWS, 0.5).size() == 5, "a run of 3+ grows into cells above threshold * low_ratio")
	check(WallSuggester.select(PackedFloat32Array(), COLS, ROWS, 0.5).is_empty(), "wrong-sized scores select nothing")


func _test_edge_cases() -> void:
	section("edge cases")
	var empty := WallSuggester.suggest(Image.new(), CELL, Vector2.ZERO, COLS, ROWS)
	check(empty.cells.is_empty() and empty.scores.size() == COLS * ROWS, "empty image: no cells, scores sized")
	var tiny := Image.create(10, 6, false, Image.FORMAT_RGBA8)
	tiny.fill(Color.BLACK)
	var t := WallSuggester.suggest(tiny, 4.0, Vector2.ZERO, 3, 2)
	check(t.scores.size() == 6, "a 10x6 RGBA image runs (%d cells)" % t.cells.size())
	var bad := WallSuggester.suggest(_scene(false), 0.0, Vector2.ZERO, 0, 0)
	check(bad.cells.is_empty() and bad.scores.is_empty(), "zero grid: nothing")
	var img := _scene(true)
	var far := WallSuggester.suggest(img, CELL, Vector2(-2000, -2000), COLS, ROWS)
	check(far.cells.is_empty(), "a grid entirely off the image marks nothing")


func _test_worker_thread() -> void:
	section("worker thread")
	var img := _scene(true)
	var box := {"res": null}
	var id := WorkerThreadPool.add_task(func() -> void: box.res = WallSuggester.suggest(img, CELL, Vector2.ZERO, COLS, ROWS))
	while not WorkerThreadPool.is_task_completed(id):
		await process_frame
	WorkerThreadPool.wait_for_task_completion(id)
	var main := WallSuggester.suggest(img, CELL, Vector2.ZERO, COLS, ROWS)
	check(box.res is Dictionary and _cellset(box.res.cells) == _cellset(main.cells), "the worker result equals the main-thread result")


func _test_real_maps() -> void:
	section("real maps")
	var dungeon := world_file("map_library/Cave/Underground Outpost - 22x16.jpg")
	var forest := world_file("map_library/Other/Bandit Ambush - 22x16.jpg")
	if not FileAccess.file_exists(dungeon) or not FileAccess.file_exists(forest):
		check(true, "map library not present, real-map checks skipped")
		return
	var d := MediaFiles.load_image_file(dungeon)
	var f := MediaFiles.load_image_file(forest)
	check(d.ok and f.ok, "library maps decode")
	if not d.ok or not f.ok:
		return
	var dimg: Image = d.image
	var cell := float(dimg.get_width()) / 22.0
	var rows := roundi(dimg.get_height() / cell)
	var best_ms := INF
	var res := {}
	for _k in 3:
		res = WallSuggester.suggest(dimg, cell, Vector2.ZERO, 22, rows)
		best_ms = minf(best_ms, float(res.ms))
	check(res.cells.size() >= 40, "the dungeon map yields walls along its void (%d cells)" % res.cells.size())
	check(best_ms < TIME_BUDGET_MS, "795x555 map analysed in %.0f ms (budget %.0f)" % [best_ms, TIME_BUDGET_MS])
	var fimg: Image = f.image
	var fres := WallSuggester.suggest(fimg, float(fimg.get_width()) / 22.0, Vector2.ZERO, 22, rows)
	check(fres.cells.is_empty(), "the forest map yields no walls (%d)" % fres.cells.size())


func _test_real_outdoor_maps() -> void:
	section("real outdoor maps")
	var herb := MediaFiles.load_image_file(fixture_file(HERB))
	check(herb.ok, "the Witchs Herbgarden fixture decodes")
	if herb.ok:
		var img: Image = herb.image
		var cell := float(img.get_width()) / 32.0
		var best := INF
		var res := {}
		for _k in 2:
			res = WallSuggester.suggest(img, cell, Vector2.ZERO, 32, 22)
			best = minf(best, float(res.ms))
		var got := _cellset(res.cells)
		var outside := 0
		var bottom := 0
		for c: Variant in got:
			var v: Vector2i = c
			if v.x < 12 or v.y < 9:
				outside += 1
			if v.y == 21 and v.x >= 17 and v.x <= 27:
				bottom += 1
		check(res.map_type == "outdoor", "Witchs Herbgarden is an outdoor map: " + res.notes)
		check(got.size() >= 40, "the cottage's walls are proposed (%d cells)" % got.size())
		check(outside == 0, "nothing outside the cottage (%d cells)" % outside)
		check(bottom >= 6, "its bottom wall runs along row 21 (%d of 11)" % bottom)
		check(best < OUTDOOR_BUDGET_MS, "795x555 outdoor map analysed in %.0f ms (budget %.0f)" % [best, OUTDOOR_BUDGET_MS])
	var maps := {
		"map_library/Forest/Mushroom Village - 43x29.jpg": [43, 40],
		"map_library/Forest/Prehistoric Creek - 44x32.jpg": [44, 40],
		"map_library/Forest/Meadow Picnic - 16x22.jpg": [22, 0],
	}
	for rel: String in maps:
		var path := world_file(rel)
		if not FileAccess.file_exists(path):
			check(true, "%s not present, skipped" % rel.get_file())
			continue
		var r := MediaFiles.load_image_file(path)
		if not check(r.ok, "%s decodes" % rel.get_file()):
			continue
		var im: Image = r.image
		var cols: int = maps[rel][0]
		var want: int = maps[rel][1]
		var cell := float(im.get_width()) / cols
		var res := WallSuggester.suggest(im, cell, Vector2.ZERO, cols, roundi(im.get_height() / cell))
		if want == 0:
			check(res.cells.is_empty(), "%s: an open meadow yields nothing (%d)" % [rel.get_file(), res.cells.size()])
		else:
			check(res.cells.size() >= want and res.notes.contains("rock/house"), "%s: obstacles proposed (%d cells; %s)" % [rel.get_file(), res.cells.size(), res.notes])
