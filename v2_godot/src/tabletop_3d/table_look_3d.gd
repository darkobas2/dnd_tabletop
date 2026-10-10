class_name TableLook3D
extends RefCounted

## How the 3D table is lit and dressed: the environment (a dim warm room around the table, tone mapping and, in the
## rich look, ambient occlusion and a little glow), a warm key light with soft shadows and a cool fill light, and the
## wood the table and its frame are made of. The ⋯ "✨ Rich 3D look" setting (look_3d_rich, default on) switches the
## costly parts off on a slow computer.

const SETTING_RICH := "look_3d_rich"
const WOOD_SIZE := 512

static var _wood: Array[Texture2D] = [] # [albedo, roughness]


static func rich_enabled() -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	var s := tree.root.get_node_or_null(^"Session") if tree != null else null
	return bool(s.call("get_setting", SETTING_RICH, true)) if s != null else true


static func make_environment(rich: bool) -> Environment:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var mat := ShaderMaterial.new()
	mat.shader = _room_shader()
	sky.sky_material = mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#9a96a8")
	env.ambient_light_energy = 0.62
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.05
	env.tonemap_white = 6.0
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 1.06
	apply_rich(env, rich)
	return env


## Ambient occlusion (the figures sit on the board, walls darken their feet) and a soft glow on bright effects.
static func apply_rich(env: Environment, rich: bool) -> void:
	env.ssao_enabled = rich
	env.ssao_radius = 0.9
	env.ssao_intensity = 1.6
	env.ssao_power = 1.4
	env.ssao_detail = 0.6
	env.glow_enabled = rich
	env.glow_intensity = 0.45
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.1
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT


## The key light (warm, soft shadows) and a cool fill from the other side that lifts the shadowed faces.
static func make_lights(rich: bool) -> Array[DirectionalLight3D]:
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-52, 34, 0)
	sun.light_color = Color("#ffe9c9")
	sun.light_energy = 1.15
	sun.shadow_enabled = true
	sun.shadow_blur = 1.2
	sun.shadow_bias = 0.03
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if rich \
		else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 120.0
	var fill := DirectionalLight3D.new()
	fill.name = "Fill"
	fill.rotation_degrees = Vector3(-35, -150, 0)
	fill.light_color = Color("#a9bcff")
	fill.light_energy = 0.32
	fill.shadow_enabled = false
	return [sun, fill]


## Oak for the table top, a darker walnut stain for the frame (world-space mapping, so the grain keeps its size).
static func wood_material(dark: bool) -> StandardMaterial3D:
	if _wood.is_empty():
		_wood = _make_wood()
	var m := StandardMaterial3D.new()
	m.albedo_texture = _wood[0]
	m.albedo_color = Color("#4a3426") if dark else Color("#8f6e55")
	m.roughness_texture = _wood[1]
	m.roughness = 0.9 if not dark else 0.7
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(0.07, 0.07, 0.07) if not dark else Vector3(0.25, 0.25, 0.25)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	return m


## Planks of grain: noise stretched along the planks, rings from a sine through it, a seam every plank.
static func _make_wood() -> Array[Texture2D]:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = 1717
	noise.frequency = 0.02
	noise.fractal_octaves = 4
	var fine := FastNoiseLite.new()
	fine.seed = 99
	fine.frequency = 0.35
	var n := WOOD_SIZE
	var albedo := Image.create(n, n, false, Image.FORMAT_RGB8)
	var rough := Image.create(n, n, false, Image.FORMAT_L8)
	var plank := n / 4.0
	var light := Color("#d9bc98")
	var dark := Color("#9a7552")
	for y in n:
		var row := floori(y / plank)
		var in_plank := fmod(y, plank) / plank
		for x in n:
			var xx := float(x) + row * 137.0
			var warp := noise.get_noise_2d(xx * 0.12, y * 1.4) * 26.0
			var ring := 0.5 + 0.5 * sin((y + warp + row * 31.0) * 0.21)
			var blotch := 0.5 + 0.5 * noise.get_noise_2d(xx * 0.6 + 400.0, y * 0.6)
			var t := clampf(ring * 0.35 + blotch * 0.45 + 0.2 * fine.get_noise_2d(xx * 0.4, y * 6.0) + 0.1, 0.0, 1.0)
			var c := dark.lerp(light, t)
			if in_plank < 0.015 or in_plank > 0.985:
				c = c.darkened(0.55)
			albedo.set_pixel(x, y, c)
			rough.set_pixel(x, y, Color(0.75 + 0.2 * (1.0 - t), 0, 0))
	albedo.generate_mipmaps()
	rough.generate_mipmaps()
	return [ImageTexture.create_from_image(albedo), ImageTexture.create_from_image(rough)]


## A dim warm room: light where the table is, falling off to near black at the edges of the view.
static func _room_shader() -> Shader:
	var sh := Shader.new()
	sh.code = """shader_type sky;

void sky() {
	float up = clamp(EYEDIR.y * 0.5 + 0.5, 0.0, 1.0);
	vec3 floor_col = vec3(0.075, 0.055, 0.045);
	vec3 wall_col = vec3(0.13, 0.10, 0.085);
	vec3 ceil_col = vec3(0.025, 0.025, 0.035);
	vec3 c = mix(floor_col, wall_col, smoothstep(0.25, 0.55, up));
	c = mix(c, ceil_col, smoothstep(0.6, 0.95, up));
	COLOR = c;
}
"""
	return sh
