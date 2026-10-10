shader_type canvas_item;
render_mode blend_mix;
// Weather particles (rain, snow, ash): lit, clipped to the map rectangle so nothing drifts past the map edge.

uniform vec4 clip_rect = vec4(0.0, 0.0, 1.0e9, 1.0e9);   // x, y, width, height in canvas coordinates

varying vec2 v_world;
varying vec4 v_color;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
	v_color = COLOR;
}

void fragment() {
	if (v_world.x < clip_rect.x || v_world.y < clip_rect.y
			|| v_world.x > clip_rect.x + clip_rect.z || v_world.y > clip_rect.y + clip_rect.w) {
		discard;
	}
	COLOR = texture(TEXTURE, UV) * v_color;
}
