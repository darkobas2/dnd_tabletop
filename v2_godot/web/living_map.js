// Living map in the browser: a WebGL2 port of the table's living_map.gdshader (water ripples, caustics
// and glints, lava and fire flicker with heat haze, foliage sway, glow pulse, cloud shadows, fog wisps).
// Served after the player page only when the DM enabled "living map in browsers"; the page itself is
// unchanged: this script wraps its loadMap() and, once the still map image is decoded, hands render() a
// WebGL canvas in place of the <img>. The mask and noise come from /living/*.png, the settings (wind,
// optional water_flow, both in cells/s) from state.living.
(function () {
  "use strict";
  var VS = "#version 300 es\nin vec2 p; out vec2 v_uv;\nvoid main(){ v_uv = vec2(p.x + 1.0, 1.0 - p.y) * 0.5; gl_Position = vec4(p, 0.0, 1.0); }";
  var FS = [
    "#version 300 es", "precision highp float;",
    "uniform sampler2D u_map, u_mask, u_noise; uniform vec2 grid_cells; uniform float t, master_strength;",
    "uniform float water_strength, water_distort_cells, caustic_strength; uniform vec2 water_flow;",
    "uniform float fire_strength, fire_haze_cells; uniform vec3 fire_tint;",
    "uniform float foliage_strength, foliage_sway_cells, glow_strength;",
    "uniform vec2 wind; uniform float cloud_strength, cloud_size_cells, fog_strength; uniform vec3 fog_tint;",
    "in vec2 v_uv; out vec4 o;",
    "vec4 nz(vec2 p){ return texture(u_noise, p); }",
    "float tt(float t, float k){ return fract(t * k); }",
    "void main(){",
    "  vec2 UV = v_uv;",
    "  vec2 cell = UV * grid_cells;",
    "  vec2 cell2uv = 1.0 / grid_cells;",
    "  vec4 m = texture(u_mask, UV);",
    "  float wm = min(m.r * water_strength, 1.5) * master_strength;",
    "  float fm = min(m.g * fire_strength, 1.5) * master_strength;",
    "  float lm = min(m.b * foliage_strength, 1.5) * master_strength;",
    "  float gm = m.a * glow_strength * master_strength;",
    "  vec4 mb = vec4(0.0);",
    "  if (fire_strength + glow_strength > 0.0) {",
    "    mb = textureLod(u_mask, UV, 2.0);",
    "  }",
    "  float hm = max(fm, mb.g * fire_strength * master_strength * 0.9);",
    "  float wspeed = length(wind);",
    "  vec2 wdir = wspeed > 0.001 ? wind / wspeed : vec2(1.0, 0.0);",
    "  vec2 wperp = vec2(-wdir.y, wdir.x);",
    "  vec2 uv = UV;",
    "  vec2 ripple = vec2(0.0);",
    "  if (wm > 0.003) {",
    "    vec2 q = (cell - water_flow * t) / 4.0;",
    "    ripple = vec2(nz(q + vec2(0.0, t * 0.04)).g, nz(q * 1.37 + vec2(t * 0.035, 0.5)).b) - 0.5;",
    "    vec2 off = ripple * 2.0 * water_distort_cells * cell2uv * wm;",
    "    uv += off * smoothstep(0.2, 0.6, texture(u_mask, UV + off).r);",
    "  }",
    "  float gust = 0.0;",
    "  if (lm > 0.003) {",
    "    vec4 g = nz((cell - wind * 2.5 * t) / 13.0);",
    "    gust = smoothstep(0.32, 0.72, g.r);",
    "    float sway = sin(t * 2.1 + g.g * 12.0) * (0.35 + 0.65 * gust) + gust * 0.55;",
    "    vec2 dir = wdir + wperp * (g.b - 0.5) * 1.2;",
    "    float strength = clamp(0.3 + 0.7 * wspeed / 0.47, 0.3, 2.0);",
    "    uv += dir * sway * foliage_sway_cells * strength * cell2uv * lm;",
    "  }",
    "  if (hm > 0.003) {",
    "    vec2 hq = cell / 2.2 + vec2(0.0, tt(t, 0.9));",
    "    vec2 hz = vec2(nz(hq).b, nz(hq * 1.31 + 0.5).g) - 0.5;",
    "    uv += hz * vec2(1.0, 0.7) * 2.0 * fire_haze_cells * cell2uv * min(hm, 1.0);",
    "  }",
    "  vec4 col = texture(u_map, uv);",
    "  if (wm > 0.003) {",
    "    vec2 q = cell / 7.0 + ripple * 0.3;",
    "    vec4 n1 = nz(q - water_flow * t / 7.0 + vec2(t * 0.012, 0.0));",
    "    float c2 = nz(q * 1.23 + vec2(0.37, t * 0.01) - water_flow * t / 5.0).a;",
    "    float c = pow(clamp(1.0 - min(n1.a, c2) * 2.6, 0.0, 1.0), 2.5) * (0.35 + 0.65 * smoothstep(0.35, 0.65, n1.r));",
    "    float fspeed = length(water_flow);",
    "    float st = 0.0;",
    "    if (fspeed > 0.1) {",
    "      vec2 fdir = water_flow / fspeed;",
    "      vec2 fs = vec2(dot(cell, fdir), dot(cell, vec2(-fdir.y, fdir.x)));",
    "      float streak = nz(vec2((fs.x - fspeed * 1.6 * t) / 7.0, fs.y / 1.3)).r;",
    "      st = smoothstep(0.6, 0.78, streak) * smoothstep(0.1, 0.35, fspeed);",
    "    }",
    "    vec4 gn = nz(cell * 0.45 - water_flow * t * 0.3 + vec2(t * 0.021, -t * 0.017));",
    "    float glint = smoothstep(0.5, 0.64, gn.g * gn.b) * (0.2 + c * 2.0);",
    "    col.rgb += vec3(0.8, 0.95, 1.0) * (c * caustic_strength + st * 0.14 + glint * 0.45) * wm;",
    "  }",
    "  if (lm > 0.003) {",
    "    float rustle = nz(cell * 0.8 + vec2(tt(t, 0.9), -tt(t, 0.7))).b - 0.5;",
    "    col.rgb *= 1.0 + lm * (rustle * 0.16 * (0.3 + gust) + gust * 0.05);",
    "  }",
    "  if (fm > 0.003) {",
    "    float big = smoothstep(0.25, 0.7, mb.g);",
    "    vec2 lq = cell / 5.0;",
    "    vec2 lw = (nz(lq * 0.45 + vec2(t * 0.02, -t * 0.017)).gb - 0.5) * 0.7;",
    "    float lava = nz(lq + lw - vec2(0.0, t * 0.03)).r;",
    "    float f1 = nz(vec2(tt(t, 1.3), 0.37) + cell / 6.0).g;",
    "    float f2 = nz(cell / 1.6 + vec2(0.0, tt(t, 1.5))).b;",
    "    float flick = clamp(2.1 * f1 * f2, 0.0, 1.4);",
    "    float wave = 0.5 + 0.5 * sin(t * 1.9 + lava * 14.0);",
    "    float k = mix(flick, 0.42 + 0.8 * (lava - 0.5) + 0.4 * (wave - 0.5) + 0.25 * (f2 - 0.5), big);",
    "    float hot = smoothstep(0.26, 0.45, col.g / max(col.r, 0.05));",
    "    col.rgb *= 1.0 + fm * (k - 0.5) * 0.6 * (0.2 + 0.8 * hot);",
    "    col.rgb += fire_tint * fm * hot * (max(k - 0.6, 0.0) * 0.7 + smoothstep(0.6, 0.8, lava) * (0.55 + 0.45 * f1) * big * 0.25);",
    "  }",
    "  float ga = max(gm, mb.a * glow_strength * master_strength * 0.8);",
    "  if (ga > 0.003) {",
    "    vec4 gn = nz(cell / 20.0 + vec2(t * 0.01, 0.0));",
    "    float p = 0.5 + 0.5 * sin(t * 1.5 + gn.r * 12.0);",
    "    p = p * p * (3.0 - 2.0 * p);",
    "    float tw = smoothstep(0.72, 0.85, nz(cell * 0.7 + vec2(t * 0.05, -t * 0.04)).g * (0.6 + 0.6 * sin(t * 3.1 + cell.x)));",
    "    col.rgb += col.rgb * gm * (0.12 + 0.55 * p) + vec3(0.9, 0.95, 1.0) * gm * tw * 0.35;",
    "    col.rgb += mix(col.rgb, vec3(0.75, 0.85, 1.0), 0.5) * max(ga - gm, 0.0) * 0.35 * p;",
    "  }",
    "  if (cloud_strength > 0.0) {",
    "    vec2 q = (cell - (wind * 2.6 + vec2(0.06, 0.02)) * t) / (cloud_size_cells * 2.0);",
    "    float cl = textureLod(u_noise, q, 1.0).r * 0.75 + textureLod(u_noise, q * 2.1 + 0.37 + t * 0.006, 1.0).g * 0.25;",
    "    float sh = smoothstep(0.47, 0.7, cl) * cloud_strength * master_strength;",
    "    col.rgb *= 1.0 - sh * vec3(1.0, 0.94, 0.82);",
    "  }",
    "  if (fog_strength > 0.0) {",
    "    vec2 p = vec2(dot(cell, wdir), dot(cell, wperp));",
    "    float drift = 0.3 + wspeed * 1.2;",
    "    float bank = textureLod(u_noise, vec2(p.x - t * drift * 0.6, p.y) / vec2(48.0, 26.0), 1.0).r;",
    "    float puff = textureLod(u_noise, vec2(p.x - t * drift * 1.3, p.y) / vec2(20.0, 11.0) + 0.43, 0.0).r;",
    "    float a = smoothstep(0.4, 0.8, bank * 0.55 + puff * 0.55) * fog_strength * master_strength;",
    "    col.rgb = mix(col.rgb, fog_tint * (0.9 + 0.2 * puff), min(a, 0.85));",
    "  }",
    "  o = vec4(col.rgb, 1.0);",
    "}"].join("\n");
  var CONST = { water_distort_cells: 0.05, caustic_strength: 0.26, fire_haze_cells: 0.045, foliage_sway_cells: 0.11, cloud_size_cells: 14 };

  var gl = null, glCanvas = null, uniform = {}, raf = 0, active = false, sourceImg = null, loadedKey = "";
  window.__living = { ready: false, frames: 0, error: "" };

  function livingState() {
    return (state && state.living && state.living.enabled && !state.is_video_map) ? state.living : null;
  }

  function bitmap(url) {   // premultiplyAlpha "none": the mask's alpha channel is the glow layer, not transparency
    return fetch(url).then(function (r) { return r.blob(); }).then(function (b) {
      return createImageBitmap(b, { premultiplyAlpha: "none", colorSpaceConversion: "none" });
    });
  }

  function texture(unit, bmp, repeat, mip) {
    var tex = gl.createTexture();
    gl.activeTexture(gl.TEXTURE0 + unit);
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, bmp);
    var wrap = repeat ? gl.REPEAT : gl.CLAMP_TO_EDGE;
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, wrap);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, wrap);
    if (mip) gl.generateMipmap(gl.TEXTURE_2D);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, mip ? gl.LINEAR_MIPMAP_LINEAR : gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    return tex;
  }

  function setup(img, living) {
    glCanvas = document.createElement("canvas");
    glCanvas.width = img.naturalWidth;
    glCanvas.height = img.naturalHeight;
    glCanvas.naturalWidth = img.naturalWidth;    // so the page's mapNaturalW()/fitMap() keep working
    glCanvas.naturalHeight = img.naturalHeight;
    gl = glCanvas.getContext("webgl2", { premultipliedAlpha: false, preserveDrawingBuffer: true });
    if (!gl) throw new Error("WebGL2 unavailable");
    function shader(type, src) {
      var s = gl.createShader(type);
      gl.shaderSource(s, src);
      gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
      return s;
    }
    var prog = gl.createProgram();
    gl.attachShader(prog, shader(gl.VERTEX_SHADER, VS));
    gl.attachShader(prog, shader(gl.FRAGMENT_SHADER, FS));
    gl.linkProgram(prog);
    if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(prog));
    gl.useProgram(prog);
    var buf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
    var loc = gl.getAttribLocation(prog, "p");
    gl.enableVertexAttribArray(loc);
    gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
    gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE);
    uniform = {};
    ["grid_cells", "t", "master_strength", "water_strength", "water_distort_cells", "caustic_strength", "water_flow",
     "fire_strength", "fire_haze_cells", "fire_tint", "foliage_strength", "foliage_sway_cells", "glow_strength",
     "wind", "cloud_strength", "cloud_size_cells", "fog_strength", "fog_tint", "u_map", "u_mask", "u_noise"
    ].forEach(function (n) { uniform[n] = gl.getUniformLocation(prog, n); });
    gl.uniform1i(uniform.u_map, 0);
    gl.uniform1i(uniform.u_mask, 1);
    gl.uniform1i(uniform.u_noise, 2);
    gl.uniform3f(uniform.fire_tint, 1.0, 0.55, 0.2);
    gl.uniform3f(uniform.fog_tint, 0.80, 0.85, 0.90);
    for (var k in CONST) gl.uniform1f(uniform[k], CONST[k]);
    return Promise.all([bitmap(living.mask_url), bitmap(living.noise_url)]).then(function (bmps) {
      texture(0, img, false, false);
      texture(1, bmps[0], false, true);   // mipmapped: the shader's blurred halo lookups
      texture(2, bmps[1], true, true);
    });
  }

  function applySettings(living) {
    var s = living.settings || {};
    gl.uniform2f(uniform.grid_cells, state.map_width_sq || 20, state.map_height_sq || 20);
    gl.uniform1f(uniform.master_strength, s.intensity == null ? 1 : s.intensity);
    gl.uniform1f(uniform.water_strength, s.water || 0);
    gl.uniform1f(uniform.fire_strength, s.fire || 0);
    gl.uniform1f(uniform.foliage_strength, s.foliage || 0);
    gl.uniform1f(uniform.glow_strength, s.glow || 0);
    gl.uniform1f(uniform.cloud_strength, s.clouds || 0);
    gl.uniform1f(uniform.fog_strength, s.fog || 0);
    var w = s.wind || [0.45, 0.15];
    gl.uniform2f(uniform.wind, w[0], w[1]);
    var f = s.water_flow || [0.10, 0.04];
    gl.uniform2f(uniform.water_flow, f[0], f[1]);
    gl.uniform1f(uniform.t, Date.now() / 1000 - (s.epoch || 0));
  }

  function frame() {
    raf = 0;
    var living = livingState();
    if (!active || !living || mapImg !== glCanvas) { stop(); return; }
    applySettings(living);
    gl.viewport(0, 0, glCanvas.width, glCanvas.height);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    window.__living.frames++;
    render();
    raf = requestAnimationFrame(frame);
  }

  function stop() {
    if (raf) cancelAnimationFrame(raf);
    raf = 0;
    if (active && mapImg === glCanvas && sourceImg) mapImg = sourceImg;   // back to the plain image
    active = false;
    window.__living.ready = false;
    if (mapLoaded) render();
  }

  function start(img) {
    var living = livingState();
    if (!living || img !== mapImg) return;
    var key = living.mask_url + "|" + img.src;
    if (active && key === loadedKey) return;
    stop();
    sourceImg = img;
    setup(img, living).then(function () {
      if (mapImg !== img) return;   // another map arrived meanwhile
      loadedKey = key;
      active = true;
      mapImg = glCanvas;
      mapLoaded = true;
      window.__living.ready = true;
      frame();
    }).catch(function (e) {
      window.__living.error = String(e);
      console.warn("living map overlay off:", e);
    });
  }

  function hook() {   // after the page's loadMap(): wait for its <img> to decode, then take over
    var img = mapImg;
    if (!img || img.tagName !== "IMG" || !livingState()) { stop(); return; }
    var prev = img.onload;
    img.onload = function () { if (prev) prev(); start(img); };
    if (img.complete && img.naturalWidth) start(img);
  }

  var pageLoadMap = loadMap;
  loadMap = function () { pageLoadMap(); hook(); };
  // settings toggled by the DM without a map change: watch every state message
  var pageOnMessage = null;
  setInterval(function () {
    if (ws && ws.onmessage !== pageOnMessage) {
      var orig = ws.onmessage;
      pageOnMessage = function (evt) {
        orig.call(ws, evt);
        var living = livingState();
        if (living && !active && mapImg && mapImg.tagName === "IMG") hook();
        else if (!living && active) stop();
      };
      ws.onmessage = pageOnMessage;
    }
  }, 500);
  if (mapImg) hook();
})();
