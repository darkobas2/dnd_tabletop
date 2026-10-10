shader_type canvas_item;
// Living map on the map sprite (web/living_map.js mirrors it). Only the texture lookup UV moves, inside masked regions
// (foliage up to ~0.17 cell in gusts, the rest under 0.1), so grid, tokens, walls and fog stay pixel-aligned; not
// unshaded, so fog darkness and 2D lights still apply.

uniform sampler2D mask_tex : filter_linear_mipmap, repeat_disable;  // R water, G fire, B foliage, A arcane glow
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;  // R fbm, G+B gradient noise, A cellular F2-F1
uniform vec2 grid_cells = vec2(32.0, 22.0);        // all effect sizes are in grid cells
uniform float anim_time = -1.0;                    // < 0 = TIME; >= 0 = external clock (keeps views in phase)
uniform float master_strength : hint_range(0.0, 1.0) = 1.0;

uniform float water_strength : hint_range(0.0, 2.0) = 1.0;
uniform float water_distort_cells : hint_range(0.0, 0.3) = 0.05;
uniform float caustic_strength : hint_range(0.0, 1.0) = 0.26;
uniform vec2 water_flow = vec2(0.10, 0.04);        // cells per second (rivers flow along their length)

uniform float fire_strength : hint_range(0.0, 2.0) = 1.0;
uniform vec3 fire_tint : source_color = vec3(1.0, 0.55, 0.2);
uniform float fire_haze_cells : hint_range(0.0, 0.2) = 0.045;

uniform float foliage_strength : hint_range(0.0, 2.0) = 1.0;
uniform float foliage_sway_cells : hint_range(0.0, 0.2) = 0.11;

uniform float glow_strength : hint_range(0.0, 2.0) = 1.0;

uniform vec2 wind = vec2(0.45, 0.15);              // cells per second (clouds, gusts, fog drift)
uniform float cloud_strength : hint_range(0.0, 0.6) = 0.2;
uniform float cloud_size_cells = 14.0;
uniform float fog_strength : hint_range(0.0, 1.0) = 0.0;
uniform vec3 fog_tint : source_color = vec3(0.80, 0.85, 0.90);

varying vec4 v_modulate;

void vertex() {
	v_modulate = COLOR;
}

vec4 nz(vec2 p) {                                   // p in noise tiles
	return texture(noise_tex, p);
}

// Time offset in noise tiles: the noise repeats every tile, so fract() keeps fast offsets precise in long sessions.
float tt(float t, float k) {
	return fract(t * k);
}

void fragment() {
	float t = anim_time >= 0.0 ? anim_time : TIME;
	vec2 cell = UV * grid_cells;
	vec2 cell2uv = 1.0 / grid_cells;
	vec4 m = texture(mask_tex, UV);
	float wm = min(m.r * water_strength, 1.5) * master_strength;
	float fm = min(m.g * fire_strength, 1.5) * master_strength;
	float lm = min(m.b * foliage_strength, 1.5) * master_strength;
	float gm = m.a * glow_strength * master_strength;
	vec4 mb = vec4(0.0);
	if (fire_strength + glow_strength > 0.0) {
		mb = textureLod(mask_tex, UV, 2.0);          // blurred mask: halos around fire and glow
	}
	float hm = max(fm, mb.g * fire_strength * master_strength * 0.9);
	float wspeed = length(wind);
	vec2 wdir = wspeed > 0.001 ? wind / wspeed : vec2(1.0, 0.0);
	vec2 wperp = vec2(-wdir.y, wdir.x);

	vec2 uv = UV;
	vec2 ripple = vec2(0.0);
	if (wm > 0.003) {
		// Two ripple layers carried by the flow, rejected where the source texel is not water (crisp shores).
		vec2 q = (cell - water_flow * t) / 4.0;
		ripple = vec2(nz(q + vec2(0.0, t * 0.04)).g, nz(q * 1.37 + vec2(t * 0.035, 0.5)).b) - 0.5;
		vec2 off = ripple * 2.0 * water_distort_cells * cell2uv * wm;
		uv += off * smoothstep(0.2, 0.6, texture(mask_tex, UV + off).r);
	}
	float gust = 0.0;
	if (lm > 0.003) {
		// Gust fronts roll across with the wind; crowns sway on their own phase and lean downwind in gusts.
		vec4 g = nz((cell - wind * 2.5 * t) / 13.0);
		gust = smoothstep(0.32, 0.72, g.r);
		float sway = sin(t * 2.1 + g.g * 12.0) * (0.35 + 0.65 * gust) + gust * 0.55;
		vec2 dir = wdir + wperp * (g.b - 0.5) * 1.2;
		float strength = clamp(0.3 + 0.7 * wspeed / 0.47, 0.3, 2.0);   // 0.47 cells/s = wind 1.0
		uv += dir * sway * foliage_sway_cells * strength * cell2uv * lm;
	}
	if (hm > 0.003) {
		// Heat haze rising over and around fire.
		vec2 hq = cell / 2.2 + vec2(0.0, tt(t, 0.9));
		vec2 hz = vec2(nz(hq).b, nz(hq * 1.31 + 0.5).g) - 0.5;
		uv += hz * vec2(1.0, 0.7) * 2.0 * fire_haze_cells * cell2uv * min(hm, 1.0);
	}
	vec4 col = texture(TEXTURE, uv);

	if (wm > 0.003) {
		// Caustics: two cellular layers drifting apart make a slowly morphing web, stronger in patches.
		vec2 q = cell / 7.0 + ripple * 0.3;
		vec4 n1 = nz(q - water_flow * t / 7.0 + vec2(t * 0.012, 0.0));
		float c2 = nz(q * 1.23 + vec2(0.37, t * 0.01) - water_flow * t / 5.0).a;
		float c = pow(clamp(1.0 - min(n1.a, c2) * 2.6, 0.0, 1.0), 2.5) * (0.35 + 0.65 * smoothstep(0.35, 0.65, n1.r));
		float fspeed = length(water_flow);
		float st = 0.0;
		if (fspeed > 0.1) {
			// Foam streaks stretched along the current, moving with it (rivers).
			vec2 fdir = water_flow / fspeed;
			vec2 fs = vec2(dot(cell, fdir), dot(cell, vec2(-fdir.y, fdir.x)));
			float streak = nz(vec2((fs.x - fspeed * 1.6 * t) / 7.0, fs.y / 1.3)).r;
			st = smoothstep(0.6, 0.78, streak) * smoothstep(0.1, 0.35, fspeed);
		}
		// Sparse glints, twinkling where the caustic web passes.
		vec4 gn = nz(cell * 0.45 - water_flow * t * 0.3 + vec2(t * 0.021, -t * 0.017));
		float glint = smoothstep(0.5, 0.64, gn.g * gn.b) * (0.2 + c * 2.0);
		col.rgb += vec3(0.8, 0.95, 1.0) * (c * caustic_strength + st * 0.14 + glint * 0.45) * wm;
	}
	if (lm > 0.003) {
		// Leaves catch the light as gusts pass.
		float rustle = nz(cell * 0.8 + vec2(tt(t, 0.9), -tt(t, 0.7))).b - 0.5;
		col.rgb *= 1.0 + lm * (rustle * 0.16 * (0.3 + gust) + gust * 0.05);
	}
	if (fm > 0.003) {
		// Large fields (lava) churn with bright veins and patches flaring in travelling waves; small sources
		// (torches) flicker fast.
		float big = smoothstep(0.25, 0.7, mb.g);
		vec2 lq = cell / 5.0;
		vec2 lw = (nz(lq * 0.45 + vec2(t * 0.02, -t * 0.017)).gb - 0.5) * 0.7;
		float lava = nz(lq + lw - vec2(0.0, t * 0.03)).r;
		float f1 = nz(vec2(tt(t, 1.3), 0.37) + cell / 6.0).g;
		float f2 = nz(cell / 1.6 + vec2(0.0, tt(t, 1.5))).b;
		float flick = clamp(2.1 * f1 * f2, 0.0, 1.4);
		float wave = 0.5 + 0.5 * sin(t * 1.9 + lava * 14.0);
		float k = mix(flick, 0.42 + 0.8 * (lava - 0.5) + 0.4 * (wave - 0.5) + 0.25 * (f2 - 0.5), big);
		// Glowing lava and flames are orange to yellow; deep red objects (caps, cloth) only shimmer.
		float hot = smoothstep(0.26, 0.45, col.g / max(col.r, 0.05));
		col.rgb *= 1.0 + fm * (k - 0.5) * 0.6 * (0.2 + 0.8 * hot);
		col.rgb += fire_tint * fm * hot * (max(k - 0.6, 0.0) * 0.7 + smoothstep(0.6, 0.8, lava) * (0.55 + 0.45 * f1) * big * 0.25);
	}
	float ga = max(gm, mb.a * glow_strength * master_strength * 0.8);
	if (ga > 0.003) {
		// Breathing glow with a soft aura and a few twinkles.
		vec4 gn = nz(cell / 20.0 + vec2(t * 0.01, 0.0));
		float p = 0.5 + 0.5 * sin(t * 1.5 + gn.r * 12.0);
		p = p * p * (3.0 - 2.0 * p);
		float tw = smoothstep(0.72, 0.85, nz(cell * 0.7 + vec2(t * 0.05, -t * 0.04)).g * (0.6 + 0.6 * sin(t * 3.1 + cell.x)));
		col.rgb += col.rgb * gm * (0.12 + 0.55 * p) + vec3(0.9, 0.95, 1.0) * gm * tw * 0.35;
		col.rgb += mix(col.rgb, vec3(0.75, 0.85, 1.0), 0.5) * max(ga - gm, 0.0) * 0.35 * p;
	}
	if (cloud_strength > 0.0) {
		// Soft shadows of high clouds: faster than the ground wind; the detail layer slides, so shapes change.
		vec2 q = (cell - (wind * 2.6 + vec2(0.06, 0.02)) * t) / (cloud_size_cells * 2.0);
		float cl = textureLod(noise_tex, q, 1.0).r * 0.75 + textureLod(noise_tex, q * 2.1 + 0.37 + t * 0.006, 1.0).g * 0.25;
		float sh = smoothstep(0.47, 0.7, cl) * cloud_strength * master_strength;
		col.rgb *= 1.0 - sh * vec3(1.0, 0.94, 0.82);
	}
	if (fog_strength > 0.0) {
		// Soft banks and puffs stretched along the wind; the two layers drift at different speeds.
		vec2 p = vec2(dot(cell, wdir), dot(cell, wperp));
		float drift = 0.3 + wspeed * 1.2;
		float bank = textureLod(noise_tex, vec2(p.x - t * drift * 0.6, p.y) / vec2(48.0, 26.0), 1.0).r;
		float puff = textureLod(noise_tex, vec2(p.x - t * drift * 1.3, p.y) / vec2(20.0, 11.0) + 0.43, 0.0).r;
		float a = smoothstep(0.4, 0.8, bank * 0.55 + puff * 0.55) * fog_strength * master_strength;
		col.rgb = mix(col.rgb, fog_tint * (0.9 + 0.2 * puff), min(a, 0.85));
	}
	COLOR = col * v_modulate;
}
