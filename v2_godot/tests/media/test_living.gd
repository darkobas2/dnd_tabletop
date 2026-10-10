extends SceneTree
## Living-map particles, analysis extras and the layer, headless and deterministic: every weather moves at its tuned
## speed in grid cells per second, spawns over the whole map, scales with the grid, and the CPU fallback keeps falling;
## fire needs an emissive look on a synthetic map (a flat red cap, a glowing brazier, a lava field).

const MAP := Vector2(795.0, 555.0)
const GRID := Vector2(32.0, 22.34)
const WIND := Vector2(0.44, 0.16)   # cells/s: wind 1.0 at 20 degrees

var failures := 0
var passes := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	test_weather_motion()
	test_emission_and_density()
	test_glow_particles()
	test_turbulence_scale()
	test_analysis_extras()
	test_fire_gate()
	test_noise()
	test_settings()
	await test_layer()
	await test_cpu_fallback()
	print("\n%d passed, %d failed" % [passes, failures])
	quit(1 if failures > 0 else 0)


func check(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		passes += 1
		print("PASS  ", name)
	else:
		failures += 1
		print("FAIL  ", name, ("  -- " + detail) if detail != "" else "")


func cell() -> float:
	return MAP.x / GRID.x


func weather(kind: String, map := MAP, grid := GRID, density := 1.0, wind := WIND) -> Array[GPUParticles2D]:
	return LivingParticles.weather(kind, map, map.x / grid.x, grid.x * grid.y, wind, density)


func pm(p: GPUParticles2D) -> ParticleProcessMaterial:
	return p.process_material


## Base velocity of an emitter in cells/s: [min, max] speed and the mean direction.
func motion(p: GPUParticles2D, c: float) -> Dictionary:
	var m := pm(p)
	return {"min": m.initial_velocity_min / c, "max": m.initial_velocity_max / c, "dir": Vector2(m.direction.x, m.direction.y)}


func emission_rect(p: GPUParticles2D) -> Rect2:
	var e := pm(p).emission_box_extents
	return Rect2(p.position - Vector2(e.x, e.y), Vector2(e.x, e.y) * 2.0)


func curve_mean(c: Curve) -> float:
	var s := 0.0
	for i in 101:
		s += c.sample(i / 100.0)
	return s / 101.0


func test_weather_motion() -> void:
	print("\n== weather motion")
	var c := cell()
	var snow := weather("snow")
	check(snow.size() == 3, "snow: three depth layers")
	var ok_order := true
	for i in range(1, snow.size()):
		ok_order = ok_order and pm(snow[i]).scale_min > pm(snow[i - 1]).scale_max * 0.99 \
			and pm(snow[i]).initial_velocity_max > pm(snow[i - 1]).initial_velocity_max
	check(ok_order, "snow: nearer layers are bigger and faster (parallax)")
	var mid := motion(snow[1], c)
	check(mid.min >= 0.8 and mid.max <= 2.2 and mid.dir.y > 0.8 and mid.dir.x > 0.1,
		"snow falls down the screen at ~1-2 cells/s, drifting with the wind", str(mid))
	var no_turb := true
	for p in snow:
		no_turb = no_turb and not pm(p).turbulence_enabled and pm(p).gravity == Vector3.ZERO
	check(no_turb, "snow keeps its velocity (no turbulence randomizing it, no gravity)")
	var sway: CurveXYZTexture = pm(snow[1]).directional_velocity_curve
	check(sway != null and pm(snow[1]).directional_velocity_max > 0.0 and absf(curve_mean(sway.curve_x)) < 0.12
		and absf(curve_mean(sway.curve_y)) < 0.12, "snow sways sideways without drifting off (zero-mean directional velocity)")
	var near_px := pm(snow[2]).scale_max * 64.0 * 0.6 / c
	check(near_px > 0.2 and near_px < 0.45, "near flakes are about a quarter cell (%.2f)" % near_px)
	var ash := weather("ash")
	var am := motion(ash[1], c)
	check(ash.size() == 2 and am.max < mid.max and am.dir.y > 0.5, "ash: two layers, falling slower than snow", str(am))
	var tumble := pm(ash[1]).scale_curve
	check(tumble is CurveXYZTexture and pm(ash[1]).angular_velocity_max > 60.0 and pm(ash[1]).color_initial_ramp != null,
		"ash tumbles (spin + flipping width) in grey-brown shades")
	var rain := weather("rain")
	var rm := motion(rain[0], c)
	check(rain.size() == 1 and rm.max > 15.0 and pm(rain[0]).particle_flag_align_y and rm.dir.y > 0.9,
		"rain: fast streaks aligned with their motion", str(rm))
	var embers := weather("embers")
	var em := motion(embers[0], c)
	check(embers.size() == 1 and em.dir.y < -0.7 and pm(embers[0]).gravity.y < 0.0 and em.max < 2.5,
		"embers rise with buoyancy", str(em))
	check(pm(embers[0]).directional_velocity_curve != null, "embers spiral (sideways sway)")
	var calm := weather("snow", MAP, GRID, 1.0, Vector2.ZERO)
	var cm := motion(calm[1], c)
	check(absf(cm.dir.x) < 0.01 and cm.dir.y > 0.99, "no wind: snow falls straight down")
	check(weather("none").is_empty() and weather("tornado").is_empty(), "no emitters for none or unknown weather")


func test_emission_and_density() -> void:
	print("\n== emission and density")
	var c := cell()
	var map_rect := Rect2(Vector2.ZERO, MAP)
	var covers := true
	for p in weather("snow") + weather("ash"):
		var r := emission_rect(p)
		var vel := Vector2(pm(p).direction.x, pm(p).direction.y) * (pm(p).initial_velocity_min + pm(p).initial_velocity_max) * 0.5
		covers = covers and r.grow(0.5).encloses(map_rect) and r.position.y <= -vel.y * p.lifetime * 0.9
	check(covers, "snow and ash spawn over the map plus their travel upwind (even density up to the edges)")
	var rain := weather("rain")[0]
	check(map_rect.grow(0.5).encloses(emission_rect(rain)), "rain spawns inside the map, so streaks end on it")
	var n1 := 0
	var n2 := 0
	for p in weather("snow"):
		n1 += p.amount
	for p in weather("snow", MAP, GRID, 2.0):
		n2 += p.amount
	check(absf(n2 / float(n1) - 2.0) < 0.1, "density 2 doubles the flakes (%d -> %d)" % [n1, n2])
	var big := 0
	for p in weather("snow", MAP * 2.0, GRID):
		big += p.amount
	check(absf(big / float(n1) - 1.0) < 0.05, "the same grid on a bigger image keeps the count (%d vs %d)" % [big, n1])
	var s1 := pm(weather("snow")[1])
	var s2 := pm(weather("snow", MAP * 2.0, GRID)[1])
	check(is_equal_approx(s2.scale_max, s1.scale_max * 2.0)
		and is_equal_approx(s2.initial_velocity_max, s1.initial_velocity_max * 2.0), "sizes and speeds follow the cell size")
	var per_cell := n1 / (GRID.x * GRID.y)
	check(per_cell > 1.2 and per_cell < 3.0, "about %.1f flakes per visible cell" % per_cell)
	var huge := 0
	var capped := true
	for p in weather("snow", Vector2(4096, 2418), Vector2(61, 36), 3.0):
		huge += p.amount
		capped = capped and p.amount <= LivingParticles.MAX_PER_EMITTER
	check(capped and huge <= 3 * LivingParticles.MAX_PER_EMITTER, "a 61x36 blizzard stays capped (%d)" % huge)
	var pts := PackedVector2Array([Vector2(100, 100), Vector2(120, 110)])
	var few := LivingParticles.fire_embers(pts, 0.5, c, WIND)
	var lava := LivingParticles.fire_embers(pts, 40.0, c, WIND)
	check(few.amount >= 16 and lava.amount == int(40.0 * LivingParticles.EMBERS_PER_FIRE_CELL) and lava.amount <= 400,
		"fire embers scale with the fire area (%d, %d)" % [few.amount, lava.amount])
	check(pm(lava).emission_shape == ParticleProcessMaterial.EMISSION_SHAPE_POINTS and pm(lava).emission_point_count == 2,
		"fire embers start on the detected fire")
	var flies := LivingParticles.foliage_fireflies(pts, 200.0, c)
	check(flies.amount == int(200.0 * LivingParticles.FIREFLIES_PER_FOLIAGE_CELL),
		"fireflies are sparse: %d over 200 foliage cells" % flies.amount)


func test_glow_particles() -> void:
	print("\n== fireflies")
	var c := cell()
	var flies := weather("fireflies")[0]
	var m := pm(flies)
	check(m.turbulence_enabled and m.turbulence_noise_scale > 9.5 and m.velocity_limit_curve != null,
		"fireflies wander along a smooth flow field, capped to a lazy speed")
	var limit: CurveTexture = m.velocity_limit_curve
	var v := limit.curve.sample(0.5) / c
	check(v > 0.2 and v < 0.8, "firefly speed cap %.2f cells/s" % v)
	check(flies.lifetime >= 6.0, "fireflies live long enough to wander")


func test_turbulence_scale() -> void:
	print("\n== turbulence scale")
	var ok := true
	for px in [10.0, 60.0, 250.0]:
		var s := LivingParticles.turbulence_scale_for(px)
		var f := 4.0 * pow(s / 10.0, 0.25) - 4.0   # what ParticleProcessMaterial hands its shader
		ok = ok and absf(absf(f) - 1.0 / px) < 1e-4 and s < 10.0
	check(ok, "turbulence_scale_for() gives noise features of the requested size in pixels")


func test_analysis_extras() -> void:
	print("\n== water flow and point area")
	var river := PackedVector2Array()
	for i in 400:
		river.append(Vector2(10.0 + i * 2.0, 300.0 + sin(i * 0.3) * 20.0))
	var f := LivingMapAnalyzer.water_flow(river, 20.0)
	check(f.x > 0.0 and absf(f.y) < 0.05 and f.length() > LivingMapAnalyzer.RIVER_FLOW * 0.9,
		"a long river flows along its length (%s)" % f)
	var tall := PackedVector2Array()
	for p in river:
		tall.append(Vector2(p.y, p.x))
	var ft := LivingMapAnalyzer.water_flow(tall, 20.0)
	check(absf(ft.x) < 0.05 and ft.y > 0.3, "a vertical river flows down (%s)" % ft)
	var pond := PackedVector2Array()
	for i in 400:
		pond.append(Vector2(200, 200) + Vector2.from_angle(i * 2.4) * sqrt(i) * 3.0)
	check(is_equal_approx(LivingMapAnalyzer.water_flow(pond, 20.0).length(), LivingMapAnalyzer.POND_FLOW), "a round pond only drifts")
	check(LivingMapAnalyzer.water_flow(PackedVector2Array([Vector2.ONE]), 20.0).length() < 0.2, "a few water texels: gentle default")
	var mask := Image.create_empty(256, 179, false, Image.FORMAT_RGBA8)
	mask.fill(Color(0.0, 0.0, 1.0, 0.0))
	var d := LivingMapAnalyzer.derive(mask, MAP, GRID)
	var cells: float = d.foliage_points.size() * float(d.point_cells)
	check(absf(cells / (GRID.x * GRID.y) - 1.0) < 0.08, "emission points x point_cells = foliage area in cells (%.0f)" % cells)
	check(LivingMapAnalyzer.empty_derived().has("water_flow") and LivingMapAnalyzer.empty_derived().has("point_cells"),
		"empty analysis carries defaults for the new keys")


## A disc of [param color] on [param img].
func _disc(img: Image, c: Vector2, r: float, color: Color) -> void:
	for y in range(maxi(0, int(c.y - r)), mini(img.get_height(), int(c.y + r) + 1)):
		for x in range(maxi(0, int(c.x - r)), mini(img.get_width(), int(c.x + r) + 1)):
			if Vector2(x, y).distance_to(c) <= r:
				img.set_pixel(x, y, color)


## Mean of the fire channel of [param mask] (256 x 192) over a texel rectangle.
func _fire_in(mask: Image, rect: Rect2i) -> float:
	var sum := 0.0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			sum += mask.get_pixel(x, y).g
	return sum / rect.get_area()


func test_fire_gate() -> void:
	print("\n== fire needs an emissive look")
	var img := Image.create_empty(512, 384, false, Image.FORMAT_RGB8)
	img.fill(Color8(70, 110, 50))
	# a flat red mushroom cap: outlined, white spots, mid-tone red (the colour test alone calls it fire)
	_disc(img, Vector2(120, 110), 46, Color8(25, 20, 20))
	_disc(img, Vector2(120, 110), 42, Color8(212, 82, 70))
	for spot: Vector2 in [Vector2(105, 95), Vector2(137, 115), Vector2(118, 132)]:
		_disc(img, spot, 6, Color8(240, 235, 225))
	# a brazier: a white-yellow core fading through orange to red, with a warm glow on dark stone
	_disc(img, Vector2(380, 110), 60, Color8(55, 55, 60))
	for y in range(50, 171):
		for x in range(320, 441):
			var t := Vector2(x, y).distance_to(Vector2(380, 110)) / 40.0
			if t > 1.0:
				continue
			var core := Color8(255, 245, 190).lerp(Color8(255, 170, 50), clampf(t * 2.0, 0.0, 1.0))
			img.set_pixel(x, y, core.lerp(Color8(190, 60, 20), clampf(t * 2.0 - 1.0, 0.0, 1.0)))
	# a lava field: bright pink-red to orange, mottled
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for y in range(260, 384):
		for x in range(256, 512):
			var col := Color8(255, 80, 90).lerp(Color8(255, 190, 60), rng.randf())
			img.set_pixel(x, y, col * rng.randf_range(0.8, 1.0))
	var c := LivingMapAnalyzer.classify(img)
	var mask: Image = c.mask
	check(mask.get_width() == 256 and mask.get_height() == 192, "mask at 256 x 192")
	var cap := _fire_in(mask, Rect2i(48, 44, 24, 24))
	var brazier := _fire_in(mask, Rect2i(178, 43, 24, 24))
	var lava := _fire_in(mask, Rect2i(140, 136, 100, 50))
	check(cap < 0.02, "the flat red cap is not fire (%.3f)" % cap)
	check(brazier > 0.3, "the glowing brazier is fire (%.3f)" % brazier)
	check(lava > 0.3, "the bright mottled lava field is fire (%.3f)" % lava)
	var small: Image = img.duplicate()
	small.resize(256, 192, Image.INTERPOLATE_BILINEAR)
	var gate := LivingFireGate.gate(small, img)
	var peak := [0.0, 0.0, 0.0]
	for y in 192:
		for x in 256:
			var k := 0 if Vector2(x, y).distance_to(Vector2(60, 55)) < 22.0 else (1 if Vector2(x, y).distance_to(Vector2(190, 55)) < 20.0 \
				else (2 if x >= 140 and y >= 136 else -1))
			if k >= 0:
				peak[k] = maxf(peak[k], gate[y * 256 + x])
	check(peak[0] < 0.05 and peak[1] > 0.8 and peak[2] > 0.8, "LivingFireGate: ~0 on the cap, high at the brazier and in the lava %s" % str(peak))
	var d := LivingMapAnalyzer.derive(mask, Vector2(512, 384), Vector2(16, 12))
	var near_cap := false
	for h: Dictionary in d.hotspots:
		near_cap = near_cap or Vector2(h.pos).distance_to(Vector2(120, 110)) < 50.0
	check(not d.hotspots.is_empty() and not near_cap, "hotspots at the brazier and the lava, none on the cap")
	var only_cap: Image = img.duplicate()
	only_cap.fill_rect(Rect2i(256, 0, 256, 384), Color8(70, 110, 50))
	var oc := LivingMapAnalyzer.classify(only_cap)
	var od := LivingMapAnalyzer.derive(oc.mask, Vector2(512, 384), Vector2(16, 12))
	var auto := LivingMapSettings.auto_from_analysis(oc.coverage, od.hotspots, false)
	check(auto.fire == 0.0 and not auto.embers and not auto.lights,
		"a map whose only red is the cap gets no fire, embers or lights by default (%s)" % str(oc.coverage))


func test_noise() -> void:
	print("\n== noise texture")
	var t0 := Time.get_ticks_msec()
	var img := LivingMapAnalyzer.make_noise_image(256)
	var ms := Time.get_ticks_msec() - t0
	check(img.get_width() == 256 and img.get_format() == Image.FORMAT_RGBA8 and img.has_mipmaps(),
		"256 px RGBA8 with mipmaps in %d ms" % ms)
	var data := img.get_data()
	var seam_ok := true
	var detail := ""
	for ch in 4:
		var inner := 0.0
		var seam := 0.0
		for y in 256:
			inner += absf(float(data[(y * 256 + 127) * 4 + ch]) - float(data[(y * 256 + 128) * 4 + ch]))
			seam += absf(float(data[(y * 256 + 255) * 4 + ch]) - float(data[(y * 256) * 4 + ch]))
			inner += absf(float(data[(127 * 256 + y) * 4 + ch]) - float(data[(128 * 256 + y) * 4 + ch]))
			seam += absf(float(data[(255 * 256 + y) * 4 + ch]) - float(data[y * 4 + ch]))
		seam_ok = seam_ok and seam < inner * 1.6 + 256.0
		detail += "%d: seam %.0f inner %.0f  " % [ch, seam, inner]
	check(seam_ok, "every channel tiles without a seam", detail)
	check(LivingMapAnalyzer.NOISE_FILE != "noise_v1.png", "a new cache name, so the old seamed texture is not reused")


func test_settings() -> void:
	print("\n== settings")
	var d := LivingMapSettings.defaults()
	var keys := ["enabled", "intensity", "water", "fire", "foliage", "glow", "clouds", "fog", "wind", "wind_dir", "weather",
		"weather_density", "embers", "fireflies", "lights", "max_lights", "light_energy"]
	var same := d.size() == keys.size()
	for k in keys:
		same = same and d.has(k)
	check(same, "the settings schema keeps every key of earlier saves")
	var saved := {"enabled": true, "weather": "ash", "fireflies": true, "embers": true, "lights": true, "weather_density": 0.78}
	check(LivingMapSettings.sanitize(saved) == saved, "a block saved by earlier versions loads unchanged")
	var a := LivingMapSettings.auto_from_analysis({"water": 0.02, "foliage": 0.3}, [], false)
	check(a.clouds == LivingMapSettings.OUTDOOR_CLOUDS and a.foliage == 1.0, "outdoor maps get cloud shadows by default")
	check(d.weather == "none" and d.fog == 0.0 and is_equal_approx(d.weather_density, 1.0), "weather and fog stay opt-in")


func test_layer() -> void:
	print("\n== LivingMapLayer")
	var host := Node2D.new()
	root.add_child(host)
	var sprite := Sprite2D.new()
	sprite.centered = false
	host.add_child(sprite)
	LivingMapLayer.set_noise_image(LivingMapAnalyzer.make_noise_image(64))
	var layer := LivingMapLayer.new()
	layer.setup(sprite, MAP, GRID)
	host.add_child(layer)
	var mask := Image.create_empty(64, 45, false, Image.FORMAT_RGBA8)
	mask.fill(Color(0.0, 0.0, 1.0, 0.0))
	var derived := LivingMapAnalyzer.derive(mask, MAP, GRID)
	derived.water_flow = Vector2(0.3, 0.0)
	layer.set_analysis(derived, mask)
	layer.apply_settings({"weather": "snow", "fireflies": true, "water": 1.0})
	await process_frame
	var st := layer.get_stats()
	var snow := layer.get_emitters("weather")
	var total := 0
	for e in snow:
		total += int(e.get("amount"))
	check(snow.size() == 3 and st.particles.weather == total, "stats count every snow layer (%d)" % total)
	check(snow[0].get_parent().z_index == layer.weather_z and not snow[0].get_parent().z_as_relative, "weather draws at weather_z")
	var clip: Vector4 = (snow[0].material as ShaderMaterial).get_shader_parameter("clip_rect")
	check(clip.z > 700.0 and clip.w > 500.0, "particles are clipped to the map rectangle (%s)" % clip)
	var flies := layer.get_emitters("fireflies")
	var fm: ShaderMaterial = flies[0].material if not flies.is_empty() else null
	check(fm != null and float(fm.get_shader_parameter("blink")) > 0.0, "fireflies blink")
	layer.apply_settings({"weather": "embers"})
	await process_frame
	var em: ShaderMaterial = layer.get_emitters("weather")[0].material
	check(float(em.get_shader_parameter("flicker")) > 0.0, "embers flicker")
	var mat := sprite.material as ShaderMaterial
	check(mat != null and mat.get_shader_parameter("water_flow") == Vector2(0.3, 0.0), "the map shader gets the analysed water flow")
	layer.apply_settings({"weather": "none", "water": 0.0, "fire": 0.0, "foliage": 0.0, "glow": 0.0, "clouds": 0.0,
		"embers": false, "fireflies": false, "lights": false})
	await process_frame
	check(layer.get_stats().particles.is_empty() and sprite.material == null, "everything off: no emitters, no material")
	host.queue_free()
	await process_frame


func test_cpu_fallback() -> void:
	print("\n== CPU particle fallback")
	var host := Node2D.new()
	root.add_child(host)
	var sprite := Sprite2D.new()
	host.add_child(sprite)
	var layer := LivingMapLayer.new()
	layer.use_gpu_particles = false
	layer.setup(sprite, MAP, GRID)
	host.add_child(layer)
	layer.apply_settings({"weather": "snow"})
	await process_frame
	var em := layer.get_emitters("weather")
	var all_cpu := not em.is_empty()
	var falling := true
	for e in em:
		all_cpu = all_cpu and e is CPUParticles2D
		if e is CPUParticles2D:
			var c := e as CPUParticles2D
			falling = falling and c.direction.y > 0.8 and c.initial_velocity_min / cell() > 0.4
	check(all_cpu and em.size() == 3, "CPUParticles2D for every snow layer")
	check(falling, "the CPU fallback still falls at the tuned speed")
	host.queue_free()
	await process_frame
