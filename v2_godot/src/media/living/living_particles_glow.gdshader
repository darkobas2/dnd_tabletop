shader_type canvas_item;
render_mode blend_add, unshaded;
// Glowing particles (embers, fireflies): additive and unshaded so they glow under fog darkness, clipped to the map.

uniform vec4 clip_rect = vec4(0.0, 0.0, 1.0e9, 1.0e9);   // x, y, width, height in canvas coordinates
uniform float flicker : hint_range(0.0, 1.0) = 0.0;     // fast random brightness changes (embers)
uniform float blink : hint_range(0.0, 1.0) = 0.0;       // slow on/off flashes, each particle on its own beat

varying vec2 v_world;
varying vec4 v_color;

float hash(float n) {
	return fract(sin(n * 12.9898) * 43758.5453);
}

float vnoise(float x) {
	float i = floor(x);
	float f = fract(x);
	return mix(hash(i), hash(i + 1.0), f * f * (3.0 - 2.0 * f));
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
	float id = float(INSTANCE_ID);
	float k = 1.0 - flicker * (1.0 - vnoise(TIME * 11.0 + id * 7.31)) * (0.6 + 0.4 * vnoise(TIME * 2.3 + id * 3.1));
	if (blink > 0.0) {
		float x = fract(TIME / (2.4 + 2.2 * hash(id * 3.7)) + hash(id * 1.37));
		float on = smoothstep(0.0, 0.07, x) * (1.0 - smoothstep(0.18, 0.42, x));
		k *= mix(1.0, 0.03 + 0.97 * on, blink);
	}
	v_color = COLOR * vec4(1.0, 1.0, 1.0, k);
}

void fragment() {
	if (v_world.x < clip_rect.x || v_world.y < clip_rect.y
			|| v_world.x > clip_rect.x + clip_rect.z || v_world.y > clip_rect.y + clip_rect.w) {
		discard;
	}
	COLOR = texture(TEXTURE, UV) * v_color;
}
