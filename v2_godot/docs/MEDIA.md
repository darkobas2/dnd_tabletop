# Media: video maps, posters, living map, Veo animated maps, AI tokens

Everything lives in `src/media/**` and depends on nothing outside that folder (no Session, EncounterState or
tabletop code), so the 2D, 3D, launcher and player-view code use it independently.

Sections 1-4: the `Media` autoload, `MapLayer`, the living map, token art (3a). Sections 7-11: the Veo pipeline
(`VeoClient`, `VeoPipeline` and helpers) and `AnimateMapDialog`. Section 12: AI tokens from a player's photo
(`GeminiImageClient`, the portrait pipeline, the webcam). Section 13: AI stand-in maps for campaign encounters, and the
own maps and tokens of the ready-made campaigns (13.1).

| File | Class | Role |
|---|---|---|
| `src/media/media_service.gd` | `MediaService`, autoload **`Media`** | ffmpeg/ffprobe detection, Theora transcode cache and queue, posters, video size, `run_async` |
| `src/media/media_process.gd` | `MediaProcess` | runs one ffmpeg/ffprobe process without blocking: non-blocking pipes, progress, timeout, kill |
| `src/media/media_files.gd` | `MediaFiles` | static and thread-safe: magic-byte sniffing, MP4/GIF header probes, image decoding, cache keys |
| `src/media/map_layer.gd` | `MapLayer` | the map node: static image, video or animated GIF, plus the living map |
| `src/media/token_art.gd` | `TokenArt` | token art per outline mode: white sticker rim removed, thin dark outline, trimmed square PNGs cached in `user://token_art` (worker), what the player view serves (§3a) |
| `src/media/living/living_map_analyzer.gd` | `LivingMapAnalyzer` | colour mask and coverage (cached), fire hotspots, particle points, water flow, tileable noise texture |
| `src/media/living/living_fire_gate.gd` | `LivingFireGate` | whether fire-coloured pixels look emissive (incandescent cores, lava fields) |
| `src/media/living/living_map_settings.gd` | `LivingMapSettings` | settings schema, defaults, validation, defaults derived from the analysis |
| `src/media/living/living_map_layer.gd` | `LivingMapLayer` | map shader material, clipped particles, flickering fire lights |
| `src/media/living/living_particles.gd` | `LivingParticles` | the particle emitters: rain, snow, ash, embers, fireflies (sizes and speeds in cells) |
| `src/media/living/living_map.gdshader` | | map shader: water, fire and lava, foliage, glow, clouds, fog (`web/living_map.js` mirrors it) |
| `src/media/living/living_particles.gdshader`, `living_particles_glow.gdshader` | | particle drawing clipped to the map (lit / additive and unshaded, with ember flicker and firefly blink) |
| `src/media/analysis/grid_detector.gd`, `grid_lattice.gd` | `GridDetector`, `GridLattice` | printed-grid detection from the image's luminance profiles (thread-safe statics; `MapCalibration` runs it, docs/ARCHITECTURE.md §8a) |
| `src/media/analysis/wall_suggester.gd` | `WallSuggester` | proposes wall cells from the map image: void boundaries (score 1.0) and thick dark strokes (score < 1); on outdoor maps (`map_type` "outdoor", or "auto" when no void is found and the map is mostly grass/foliage) also straight dark wall lines and, on mostly natural maps, outlined rocks / houses; result `map_type` says which was used; `select()` re-thresholds cheaply |
| `src/media/analysis/wall_line_detector.gd` | `WallLineDetector` | outdoor: thick dark straight lines (building walls, fences) via ridge pixels of dark bands + Hough segments; segments on the rim of a dark area are dropped, weak ones must touch a strong one |
| `src/media/analysis/obstacle_blob_detector.gd` | `ObstacleBlobDetector` | outdoor: compact, ink-outlined, smoothly shaded regions that are not terrain coloured (boulders, rock outcrops, mushroom houses), filled to their convex hull |
| `src/media/analysis/wall_suggest_job.gd` | `WallSuggestJob` | `run(image_path, cell_px, origin, cols, rows, map_px, params, image := null)` for a worker thread: decodes the file (a video map's poster), scales the calibrated grid to it, keeps the Image for re-runs; `threshold_for(sensitivity)` maps the HUD's slider (0 = void boundaries only … 1 = every stroke) to the threshold 1.0 … 0.2 |
| `src/media/gemini_http.gd` | `GeminiHttp` | the Gemini API plumbing both clients extend: key from the environment per request (never stored or logged), base URL, model list, cancel, error texts for the DM |
| `src/media/gemini_image_client.gd` | `GeminiImageClient` | image generation (`generateContent`, always `"store": false`): request body, answer parsing (the last non-thought image, PNG/JPEG sniffed; refusals and blocks explained), no retries |
| `src/media/portrait/*.gd` | `PortraitCatalog`, `PortraitPrompts`, `PortraitKeyer`, `PortraitConsent`, `PortraitBudget`, `PortraitJobs`, `PortraitPipeline`, `PhotoCapture`, `CameraSource`, `GodotCameraSource`, `FfmpegCameraSource` | AI tokens from a photo (§12) |
| `src/media/standin/*.gd` | `StandInCatalog`, `StandInGrid`, `StandInPrompts`, `StandInJobs`, `StandInPipeline` | AI stand-in maps with an exact grid (§13) |
| `src/media/veo/veo_client.gd` | `VeoClient` | Veo on `GeminiHttp`: submit, poll, download (redirects followed by hand, the key only to Google hosts) |
| `src/media/veo/veo_pipeline.gd` | `VeoPipeline` | still map → Veo clip → animated map in the library (or a clip from disk), resumable job records |
| `src/media/veo/veo_catalog.gd` | `VeoCatalog` | priced models, allowed resolutions/lengths, cost estimate |
| `src/media/veo/veo_prompts.gd` | `VeoPrompts` | automatic prompt from the map analysis; V1's classic template (byte for byte) and its compact form |
| `src/media/veo/veo_frame.gd` | `VeoFrame` | 16:9 / 9:16 first frame with blurred bars, map rect meta, output size, hybrid mask/base images |
| `src/media/veo/veo_drift.gd` | `VeoDrift` | drift gate: how far the map moved during the clip, in grid cells |
| `src/media/veo/veo_encode.gd` | `VeoEncode` | ffmpeg command builders: capabilities, drift frames, crop/fit/hybrid/loop/FHD mp4, poster |
| `src/media/veo/veo_jobs.gd` | `VeoJobs` | job records under `user://veo_jobs/<id>/job.json`: list, resumability, pruning |
| `src/media/veo/adventure_config_patch.gd` | `AdventureConfigPatch` | byte-exact V1 `config.json` read-modify-write (maps entries), grid resolution |
| `src/media/ui/animate_map_dialog.gd` | `AnimateMapDialog` | the "Animate map" dialog: Living tab + Veo tab |
| `src/media/ui/animate_living_tab.gd`, `living_preview.gd` | `AnimateLivingTab`, `LivingPreview` | living-map settings with a live preview, saved per map |
| `src/media/ui/animate_veo_tab.gd`, `veo_prompt_editor.gd`, `veo_result_panel.gd` | `AnimateVeoTab`, `VeoPromptEditor`, `VeoResultPanel` | Veo form, prompt editor, result/resume panel |
| `src/media/ui/media_ui_theme.gd` | `MediaUiTheme` | dark-fantasy theme for the dialog (used only when no app theme is set on it) |
| `tests/media/test_media.gd` | | 127 headless checks |
| `tests/media/test_token_art.gd`, `token_art_suite.gd` | | 83 checks: rim removal on synthetic tokens, guards, cache, size rules, settings, served bytes, the ⋯ menu on both tables |
| `tests/media/test_living.gd` | | 56 headless checks: particle motion, emission, density and scaling; water flow; fire gate; noise; layer |
| `tests/media/test_veo.gd`, `test_veo_dialog.gd`, `veo_test_base.gd`, `mock_veo_server.py` | | pipeline and dialog checks against a local mock of the Gemini API |
| `tests/media/test_portrait.gd` (+ `portrait_fixtures.gd`, `gemini_mock.gd`, `synthetic_camera.gd`) | | 126 checks: AI tokens against the mock (§12) |
| `tests/media/test_stand_in.gd` | | 138 checks: AI stand-in maps against the mock (§13) |
| `tools/campaign_templates/generate_map.gd`, `generate_token.gd`, `template_art_run.gd` (+ `src/campaign/template_art.gd`) | `TemplateArt` | the ready-made campaigns' own maps and tokens, paid, run by hand (§13.1); `tests/test_template_packs.gd` runs them against the mock with `tests/media/spend_ledger.py` |

The autoload is registered in `project.godot` as `Media` (the class is `MediaService`, so the names do not
collide); `MediaService.get_instance()` also creates one under `/root/Media` on demand (tests, tools).

---------------------------------------------------------------------------------------------------------------

## 1. `MapLayer` (`class_name MapLayer extends Node2D`)

The map is anchored top-left at (0,0) and covers `Rect2(Vector2.ZERO, map_px)` in the layer's local space.
**`map_px` never changes after `map_ready`**, so the grid, tokens, walls and fog stay aligned. Posters and videos
are scaled to `map_px`.

### Signals
| Signal | When |
|---|---|
| `map_ready(map_px: Vector2)` | **Once per `load_map`, always deferred** (never from inside `load_map`). Carries the native size in pixels. For videos the size comes from the MP4/MOV track header, the GIF header or ffprobe. The signal is sent as soon as something can be shown (the poster or the video). |
| `map_failed(error: String)` | Sent instead of `map_ready` when nothing can be shown (missing file, unreadable image, or a video with no poster that also cannot be converted). The text is written for the DM. |
| `texture_changed(texture: Texture2D)` | After `map_ready`, whenever the shown texture changes (poster to live video). Useful for 3D and extra views. |
| `video_status_changed(status: StringName, detail: String)` | Video maps only. `STATUS_PREPARING` = poster or placeholder shown while the .ogv is built. `STATUS_PLAYING`. `STATUS_UNAVAILABLE` = the video cannot play; `detail` gives the reason (e.g. ffmpeg missing). |
| `transcode_progress(frac: float)` | 0..1 while this map's Theora cache is built (only when the duration is known). |
| `living_analyzed(coverage: Dictionary, auto_settings: Dictionary)` | The living-map analysis is available (cached after the first time). |

### Methods
| Method | Notes |
|---|---|
| `load_map(path: String)` | Accepts absolute, `res://` or `user://` paths. Resets the previous map, including all living-map state. |
| `unload()` | |
| `get_map_size() -> Vector2` | Native pixel size; `Vector2.ZERO` until `map_ready`. |
| `is_video() -> bool` | True for mp4/m4v/mov/webm/mkv/avi, animated GIFs (whatever the extension) and .ogv. |
| `is_ready() -> bool` | True from the moment `map_ready` is emitted. |
| `get_map_texture() -> Texture2D` | The texture currently shown: image, poster, or the live `VideoStreamPlayer` texture. |
| `get_video_status() -> StringName`, `get_video_status_detail() -> String` | |
| `get_map_path() -> String` | The normalized absolute path. |
| `set_grid_info(cols: int, rows: int)`, `get_grid_info() -> Vector2i` | Call after `map_ready` and whenever the grid changes. The living map scales its effects in cells, using V1 square cells (`cell = width / cols`). |
| `set_living_enabled(on: bool)`, `is_living_enabled() -> bool` | |
| `set_living_settings(d: Dictionary)` | **Merges** `d` into this map's overrides. Invalid values are dropped and unknown keys kept. An `"enabled"` key also switches the living map. |
| `get_living_settings() -> Dictionary` | Effective settings: schema defaults, then auto defaults, then overrides, plus `enabled`. |
| `get_living_overrides() -> Dictionary` | Only what was set explicitly. **Persist this.** |
| `get_living_auto_settings()`, `get_living_coverage()` | `{}` until `living_analyzed`. |
| `reset_living_settings()` | Drops all overrides except on/off. |
| `request_living_analysis()` | Runs the (cached) analysis without enabling, e.g. to fill a settings panel. |
| `set_light_energy_scale(f: float)` | Runtime only. Use 2.5 while fog-of-war darkness is on. |
| `get_living_layer() -> LivingMapLayer` | Available while enabled: `get_anim_time()`, `get_epoch_unix()`, `get_stats()`. |
| `set_media_service(svc: MediaService)` | For tests and tools. Default is the `Media` autoload. |

Properties: `use_mipmaps` (true), `use_gpu_particles` (true), `ground_particles_z` (5), `weather_particles_z` (7),
`living_cache_dir` (`user://living_maps`). Constants: `STATUS_NONE/PREPARING/PLAYING/UNAVAILABLE`,
`PLACEHOLDER_COLOR` (#0a0a14, as in V1).

Child nodes: `MapSprite` (Sprite2D, `centered = false`, `scale = map_px / texture size`, carries the living
shader material), `MapVideo` (hidden looping VideoStreamPlayer; only for video maps), `LivingMap` (while enabled).
The layer must be inside the tree for video playback.

### How maps load
* **Still images** are decoded on a WorkerThreadPool thread. The decoder is chosen by content, so a PNG named .jpg
  still loads. The image is converted to RGBA8 and mipmapped off the main thread, and images over 16384 px are
  halved (`map_px` stays native). Only the `ImageTexture` is created on the main thread.
* **Videos and animated GIFs**:
  1. The poster shows immediately if one exists: a sidecar `<stem>.poster.jpg` or an ffmpeg frame from the cache.
  2. The native size is read synchronously from the header (MP4/MOV `tkhd`, rotation aware; GIF logical screen),
     otherwise from ffprobe (webm, etc.).
  3. `map_ready(native)` is sent.
  4. `Media.request_playable()` builds the Theora cache while the poster stays.
  5. When the .ogv is ready, a hidden looping VideoStreamPlayer starts. Its texture replaces the poster after the
     first decoded frame; until then the texture is fully transparent, so there is no black flash.

  If the video cannot play, the poster stays as a still map and `STATUS_UNAVAILABLE` gives the reason. If there is
  no poster either, `map_failed` is sent. A corrupt cached .ogv is deleted and converted again once.
* **Still (single-frame) GIF**: the ffmpeg-extracted poster is the map.
* **.ogv** maps play directly, without a transcode.

---------------------------------------------------------------------------------------------------------------

## 2. `Media` autoload (`MediaService`)

All results arrive as signals on the main thread, **never synchronously from inside a request**. Every `path`
argument in a signal is the normalized absolute path (`MediaFiles.normalize_path`).

| Signal | |
|---|---|
| `tools_detected(ffmpeg_ok: bool, error: String)` | Detection runs once, starting in `_ready`, and takes about 100 ms without blocking. |
| `playable_ready(path, ogv)`, `playable_failed(path, error)` | `error == Media.ERR_CANCELLED` ("cancelled") after `cancel()`/`abandon()`. |
| `transcode_started(path)`, `transcode_progress(path, frac)` | |
| `poster_ready(path, texture)`, `poster_failed(path, error)` | |
| `video_info_ready(path, info)` | `info = {ok, width, height, duration, source: "header"\|"ffprobe"}` or `{ok: false, error}` |

| Method | |
|---|---|
| `request_playable(path, high_priority := false)` | mp4/mov/webm/mkv/avi or GIF (content-sniffed) → Theora cache. Requests for the same path share one transcode. **One transcode runs at a time**; `high_priority` puts the request at the front of the queue without preempting the running one. |
| `get_playable(path) -> String` | Cached .ogv, or `""`. An .ogv source returns itself. |
| `cancel(path)`, `abandon(path)` | `abandon` = "I no longer wait". A queued job nobody waits for is dropped; a running one finishes and is cached. |
| `is_transcoding(path)`, `get_transcode_progress(path)`, `get_transcode_queue()` | |
| `request_poster(path)`, `get_poster(path) -> Texture2D`, `get_poster_path(path) -> String` | Sidecar `<stem>.poster.jpg` (what V1 writes, 560 px wide) if present, else an ffmpeg frame at native resolution in `poster_cache_dir`. |
| `request_video_info(path)`, `get_video_info(path) -> Dictionary` | `get_video_info` is synchronous (memory or header); `request_video_info` falls back to ffprobe. |
| `is_tools_ready()`, `has_ffmpeg()` (ffmpeg with libtheora), `has_ffprobe()`, `get_tools_error()`, `detect_tools()` | |
| `is_video_file(path)` | |
| `run_async(work: Callable, done: Callable, high_priority := false) -> int` | Runs `work()` on WorkerThreadPool and `done(result)` on the main thread (skipped if `done`'s object was freed). |
| `clear_caches()`, `shutdown()` | `shutdown` runs in `_exit_tree`: it kills ffmpeg, removes `.part` files and waits for tasks. |

Properties: `ffmpeg_path`/`ffprobe_path` ("ffmpeg"/"ffprobe" on PATH), `theora_quality` (7), `keyframe_interval`
(48), `transcode_max_height` (0 = native; e.g. 720 for weak laptops, cached separately as `<md5>_720p.ogv`; the map
still shows at native size), `video_cache_dir` (`user://video_cache`), `poster_cache_dir` (`user://poster_cache`),
`max_video_cache_bytes` (4 GiB; the oldest entries are pruned at startup, and stale `.part` files older than 1 h
are removed; a cache folder that is a symbolic link is left alone: docs/ARCHITECTURE.md §13.4).

**Cache keys**: `md5("<abs path>|<mtime>|<size>")`, so a changed source file gets a new entry.
Transcode command:
`ffmpeg -hide_banner -nostdin -loglevel error -nostats -y [-f gif] -i file:SRC -map 0:v:0 -an -sn -dn
-vf [fps=24,][scale=-2:H,]format=yuv420p -c:v libtheora -q:v 7 -g 48 -progress pipe:1 -f ogg file:DST.part`,
followed by a rename to `DST` when ffmpeg exits with 0. Processes are polled from `_process`, and only while there
is work to do.

**Error texts** (shown to the DM through `video_status_changed` or `map_failed`):
* ffmpeg missing: *"ffmpeg was not found ('ffmpeg'). Install ffmpeg (with libtheora) to play video and animated
  GIF maps; until then their poster is shown as a still map."*
* ffmpeg without libtheora: *"ffmpeg was found but it was built without the libtheora encoder, ..."*
* Conversion failure: *"Could not convert 'x.mp4' for playback (ffmpeg exit 183): Error opening input files:
  Invalid data found when processing input"*
* Timeouts: *"... ffmpeg stopped responding."* A transcode is killed after 120 s without progress; probes and
  posters after 30 s.

---------------------------------------------------------------------------------------------------------------

## 3. Living map

* **Analyzer** (WorkerThreadPool): the map is area-downsampled to 256 px on the long side and classified with soft
  HSV memberships into an RGBA8 mask (R water, G fire/lava/torch, B foliage, A arcane glow) plus coverage
  fractions. Fire colour alone is not enough (`LivingFireGate`): it must look emissive — within 2 mask texels of an
  incandescent core (a 3x3 patch near full brightness with an intense warm colour, found on the map at 512 px where a
  torch's core is still a few pixels, and not redder than the saturated flame around it), or in a bright, saturated
  and textured lava field. Flat painted objects (red mushroom caps, a picnic blanket, carpets, sand) are mid-tone and
  get no fire. This step takes 150-350 ms once per map and is cached in
  `user://living_maps/<md5(path|mtime|size|v2|256)>.png` and `.json`, never beside the map. Grid-dependent data
  comes from the mask in a few ms (`derive`): fire hotspots, stratified emission points with the grid cells each
  point stands for (`point_cells`, so particle counts follow the fire and foliage area), and the **water flow**
  (cells/s): the long axis of the water, 0.08 cells/s for round ponds up to 0.4 cells/s along clearly elongated
  rivers (pointing right or down). Video maps analyze their poster.
* **Noise**: one shared 256 px RGBA texture, `user://living_maps/noise_v2.png`, built on periodic lattices so it
  tiles without seams (R 4-octave gradient fbm, G/B 2-octave gradient noise, A cellular F2-F1); ~0.4 s once.
* **Shader** on the map sprite. All sizes are in grid cells. Only the texture lookup UV moves, inside the mask
  (foliage up to ~0.17 cell in gusts, everything else under 0.1 cell), so the grid stays exact. Not unshaded, so
  fog darkness and lights still apply; the material is removed entirely when every shader effect is at 0.
  * Water: two ripple layers carried by the flow (rejected at the shore), a caustic web of two cellular layers
    drifting apart, foam streaks along the current on rivers, sparse twinkling glints.
  * Fire and lava: large fields (found with a blurred mask lookup) churn with bright veins and patches flaring in
    travelling waves; small sources flicker fast; heat haze rises over and around the fire. Highlights follow the
    pixel's warmth, so deep-red objects that the colour analysis mistakes for fire only shimmer.
  * Foliage: gust fronts roll across at 2.5x the wind, each crown sways on its own phase and leans downwind in
    gusts, leaves brighten as gusts pass (p95 displacement ~0.1 cell at wind 1.0).
  * Glow: a breathing pulse with a soft aura (blurred mask) and a few twinkles.
  * Clouds: soft shadows moving at 2.6x the wind (~1.2 cells/s at wind 1.0), changing shape, bluish shade.
  * Fog: soft banks and puffs stretched along the wind, two layers drifting at different speeds
    (0.3 + 1.2 x wind cells/s, times 0.6 and 1.3).
  Fast noise offsets use `fract(t * k)` (the noise repeats every tile), so long sessions stay smooth.
* **Particles** (`LivingParticles`, GPUParticles2D with ParticleProcessMaterial; CPU fallback via
  `use_gpu_particles = false`): sizes and speeds are in cells, counts per visible cell (`DENSITY` x
  `weather_density`). Long-lived weather spawns over the map plus the distance it travels upwind, so it is as dense
  at the edges as in the middle; everything is **clipped to the map rectangle** in the canvas shader.
  * Rain: 1.2 per cell; streaks ~0.9 cell long at 18 cells/s, aligned with their motion, tilted by the wind.
  * Snow: 1.6 per cell in three depth layers (far: 0.07-0.1 cell flakes at 0.7 cells/s; near: 0.22-0.32 cell at
    1.45 cells/s), drifting at 1.5x the wind and swaying sideways; soft gaussian flakes.
  * Ash: 0.7 per cell in two layers at 0.3-0.45 cells/s, drifting at 1.2x the wind, tumbling (spin and flipping
    width) in grey-brown shades.
  * Embers: 0.15 per cell, rising at ~1.1 cells/s with buoyancy and a slight spiral, flickering, cooling from yellow
    to red.
  * Fireflies: 0.05 per cell, wandering along a slowly changing flow field (turbulence) at up to 0.45 cells/s,
    blinking, with a soft glow.
  Fire embers (4 per cell of detected fire, 16-400) and foliage fireflies (0.15 per foliage cell, 10-120) use the
  same looks, emitted from the analysis points. Sway uses the directional velocity (whole periods per lifetime, so
  it never adds drift) and the base motion the initial velocity, so the CPU fallback (no sway, no turbulence) still
  falls and rises at the same speeds. `LivingParticles.turbulence_scale_for(px)` converts a feature size in pixels
  into `turbulence_noise_scale` (the material maps its 0-10 slider to a per-pixel frequency, so values below ~9.9
  are pixel-sized jitter in 2D).
* **Fire lights**: one flickering PointLight2D at each of the strongest hotspots, capped by `max_lights`. Hotspots
  weaker than max(4, 10% of the strongest) get no light.
* The clock (`anim_time`) is external and wraps every 10 h. `get_living_layer().get_epoch_unix()` lets another view,
  such as the browser player view, animate in phase.

### Settings schema (persist `MapLayer.get_living_overrides()` as `maps[<file>].living`)
| Key | Type | Default | Range | Meaning |
|---|---|---|---|---|
| `enabled` | bool | false | | Master switch (hotkey L) |
| `intensity` | float | 1.0 | 0..1 | Scales every shader effect |
| `water` | float | 1.0* | 0..2 | Ripples and caustics on detected water |
| `fire` | float | 1.0* | 0..2 | Flicker and heat haze on fire, lava, torches |
| `foliage` | float | 1.0* | 0..2 | Wind sway of foliage |
| `glow` | float | 1.0* | 0..2 | Pulse of bright saturated crystals and runes |
| `clouds` | float | 0.0* | 0..0.6 | Cloud-shadow darkness |
| `fog` | float | 0.0 | 0..1 | Drifting mist |
| `wind` | float | 1.0 | 0..3 | Speed of clouds, fog, gusts and weather drift (1.0 = 0.47 cells/s) |
| `wind_dir` | float | 20 | 0..360 | Degrees; 0 = to the right, 90 = down |
| `weather` | string | "none" | none, rain, snow, ash, embers, fireflies | Map-wide particles |
| `weather_density` | float | 1.0 | 0.1..3 | Weather particle multiplier (per cell: rain 1.2, snow 1.6, ash 0.7, embers 0.15, fireflies 0.05) |
| `embers` | bool | true* | | Sparks rising from detected fire |
| `fireflies` | bool | false | | Fireflies over detected foliage |
| `lights` | bool | true* | | Flickering fire lights |
| `max_lights` | int | 8 | 0..32 | Light cap (lights are the costly part) |
| `light_energy` | float | 1.0 | 0..4 | Light strength multiplier |

\* **Auto-derived per map** (`LivingMapSettings.auto_from_analysis`). The rules are calibrated on the whole library
(see `LivingMapSettings` constants):
* water on if coverage ≥ 0.4%; foliage if ≥ 1%; glow if ≥ 0.05%.
* fire on if coverage ≥ 0.3% or a real fire source exists. A real fire source is a hotspot of weight ≥ 10:
  braziers and lava score above it (Fighting Pit 54, Shattered Bridge 819, Round Table's small braziers 12), flat red
  objects ~0 (Mushroom Village, Meadow Picnic).
* clouds 0.2 on outdoor maps (water + foliage ≥ 12%).
* embers and lights only with a real fire source.
* Video maps (already animated): shader layers off; weather, fog, clouds and lights stay available.
* The auto `enabled` flag only says "something animatable was found". Whether the living map starts on is the
  controller's decision (`Session.settings` living_map_default).

`LivingMapSettings.sanitize()` coerces JSON floats (`8.0` becomes `8`), accepts strings such as "true" and "RAIN",
clamps ranges, drops invalid values and keeps unknown keys. `LivingMapSettings.describe()` returns rows for
building a settings UI.

### Cost (1600x900, GPU ms per frame; Witchs Herbgarden 32x22, Shattered Bridge 22x16)
| Scene | AMD Renoir iGPU, Forward+ (median of 3) | llvmpipe, Compatibility |
|---|---|---|
| static map | 0.66 | 4.3 |
| forest, automatic layers (foliage, clouds, water) | 1.10 | 17-21 |
| + snow (1530 flakes) | 1.08 | 18-20 |
| + fog 0.4 | 1.10 | 20 |
| lava, automatic (fire, 130 embers, 8 lights) | 1.55 | 21-23 |
| lava + ash (332 flakes) | 1.74 | 24-29 |

Particles are cheap; in software rendering the map shader and the fire lights (about 1 ms each) dominate. Script
work is a few µs per frame (one uniform and the light flickers). With nothing animating, nothing runs: `Media`,
`MapLayer` and `LivingMapLayer` all stop processing. Theora decoding of 1080p video runs on the main thread at
about 10 ms per decoded frame; set `Media.transcode_max_height = 720` on weak machines.

---------------------------------------------------------------------------------------------------------------

## 3a. Token art (`TokenArt`)

Most token PNGs are stickers: the character, its own dark line art, then a thick white rim. `TokenArt.request(path,
on_ready, mode)` answers on the main thread with an `Art` (`texture`, `image` for alpha picking, `content` = the drawn
part inside the image, `aspect()`, `fill()`, `file`) or null for an unreadable file; modes:

| Mode | Result |
|---|---|
| `OUTLINE_THIN` `&"thin_black"` (default) | rim removed, a dark outline of 2.5 % of the drawn part's longest side (min 1.5 px; ~1.5-2.5 px at a usual table zoom) drawn under the art |
| `OUTLINE_NONE` `&"none"` | rim removed |
| `OUTLINE_ORIGINAL` `&"original"` | the art as drawn (still trimmed for sizing; never written to the cache) |

* Processing (`process_image`, any thread): trim to the alpha ≥ 24 box, scale to at most 512 px, then the rim: the
  outermost solid pixels must be ≥ 60 % near-white (every channel ≥ 200, spread ≤ 40), else nothing is removed (white
  wings or robes at the edge of rim-less art stay). Near-white pixels connected through near-white to the outside go
  (that includes the white filling gaps between legs); whites the art's own line encloses (eyes, highlights, bones)
  are not connected and stay; never more than half of the art. Art pixels next to the removed rim get the white
  un-mixed (colour-to-alpha), so no light fringe remains. The result is a square canvas with the drawn part centered
  and 2 px of margin, transparent pixels colour-bled (`fix_alpha_edges`).
* Cache: `user://token_art/<md5(path|mtime-size|mode|PROCESS_VERSION)>.png` (written as `.part`, then renamed), read
  back on later runs; up to `MAX_CACHED` arts in memory. Bump `PROCESS_VERSION` when the processing changes.
* `web_art(path, mode, on_ready)`: what `/token/<id>` serves — the processed PNG once ready (version tag
  `<mtime>-<size>-t1` / `-n1`), the original file meanwhile and in the original mode (`<mtime>-<size>`), with `fill`,
  the drawn share of the served image.
* The setting and the size rules live in `TokenDisplay` (`src/tabletop/token_display.gd`, docs/ARCHITECTURE.md §14.3).

---------------------------------------------------------------------------------------------------------------

## 4. Integration steps

### 4.1 2D tabletop (TabletopController), exact steps
1. **Build**: replace the map `Sprite2D` with the layer, as the bottom node:
   ```gdscript
   map_layer = MapLayer.new()
   map_layer.name = "MapLayer"
   add_child(map_layer)                     # z 0, first child
   ```
2. **Load**: never gate anything on a texture.
   ```gdscript
   map_layer.map_ready.connect(_on_map_ready, CONNECT_ONE_SHOT)
   map_layer.map_failed.connect(_on_map_failed, CONNECT_ONE_SHOT)
   map_layer.video_status_changed.connect(_on_video_status)
   map_layer.transcode_progress.connect(func(f): hud.show_toast("Preparing video map… %d%%" % int(f * 100)))
   map_layer.load_map(Session.map_path)
   ```
3. **`_on_map_ready(px: Vector2)`**:
   ```gdscript
   Session.set_map_pixel_size(px)                          # builds encounter.geometry
   var g: GridGeometry = Session.encounter.geometry
   map_layer.set_grid_info(g.cols, g.rows)
   # grid overlay, walls, effects, tokens, fog: all from Session.encounter, sized by g (cell_px = px.x / cols)
   camera.fit_to_screen(px)                                # minus hud.get_blocking_rects()
   var living: Dictionary = Session.get_map_settings().get("living", {})
   map_layer.set_living_settings(living)
   var default_on: bool = Session.get_setting("living_map_default")   # the global default
   map_layer.set_living_enabled(bool(living.get("enabled", default_on)))
   ```
4. **`_on_map_failed(error)`**: `hud.show_toast(error, &"error")` and return to the launcher. Loading never marks the
   encounter dirty, so nothing is lost.
5. **`_on_video_status(status, detail)`**: for `MapLayer.STATUS_UNAVAILABLE`, call `hud.show_toast(detail,
   &"warning")`. The poster stays as a still map and play continues.
6. **Living toggle and settings** (HUD `toggle_requested(&"living")`, hotkey L, `living_settings_changed(d)`):
   ```gdscript
   map_layer.set_living_enabled(not map_layer.is_living_enabled())    # or map_layer.set_living_settings(d)
   Session.set_map_setting("living", map_layer.get_living_overrides())
   hud.set_toggle_state(&"living", map_layer.is_living_enabled())
   ```
   To fill a settings panel before enabling, call `map_layer.request_living_analysis()` and then use
   `get_living_settings()`/`get_living_coverage()` after `living_analyzed`.
7. **Fog of war**: on toggle, call `map_layer.set_light_energy_scale(2.5 if fog_on else 1.0)`. Fire lights then
   light the dark map. Embers and fireflies are unshaded, so they glow through CanvasModulate darkness.
8. **Z-order**: particles use absolute z. Ground (embers/fireflies) is 5, under tokens at 6; weather is 7, over
   tokens. If your layout differs, set `map_layer.ground_particles_z`/`weather_particles_z` before enabling.
9. **Fit and Home**: use `map_layer.get_map_size()`, not a texture size.
10. **Player window** (a second OS window sharing World2D): the map sprite and particles are on the shared layer, so
    nothing needs to change. PointLight2D ignores visibility layers, so fire lights show in both windows.

### 4.2 3D tabletop
* Use a hidden MapLayer as the board texture source:
  `var ml := MapLayer.new(); ml.visible = false; add_child(ml); ml.map_ready.connect(_on_board_map); ml.load_map(path)`.
  In `_on_board_map(px)`, set `material.albedo_texture = ml.get_map_texture()` and size the board from `px`'s
  aspect. Reassign on `texture_changed(tex)`, because the texture changes from poster to live video. The hidden
  VideoStreamPlayer keeps decoding.
* A still image is enough for a video map: use `Media.get_poster(path)`.
* On `map_failed`, show the error instead of an empty scene.

### 4.3 Launcher and AssetScanner
* Classify with `MediaFiles.sniff(path).kind`: `KIND_GIF` is an animated map even when named `.jpg` (`Coast/Ship
  Graveyard.jpg`). List `.ogv`. Hide `*.poster.jpg/png/webp` sidecars.
* Video thumbnails: `Media.get_poster(path)` (synchronous; sidecar or cache), otherwise `Media.request_poster(path)`
  and wait for `poster_ready`. Still images: `ThumbnailLoader`.
* Optional pre-warm when a video map is selected: `Media.request_playable(path)`, so the tabletop opens with the .ogv
  ready. It is cheap to `abandon(path)` if the DM picks another map.
* When `not Media.has_ffmpeg()`, show `Media.get_tools_error()` next to video/GIF maps. They still open with their
  poster when a sidecar exists.

### 4.4 Player view (web)
* `/token/<id>` serves `TokenArt.web_art(...)` (the processed PNG for the current "Token outline" mode, the original
  until it is ready), `/token/<id>/original` the file itself; the state's `token_url` carries the art's version tag and
  `token_scale` = `TokenDisplay.web_scale(c, fill)`, the scale V1's client draws the art at so its drawn part gets the
  2D size. A changed mode re-tags the URLs, so open browsers refetch.
* `/map` must serve the **original** bytes (mp4 for video maps; browsers cannot play .ogv). A GIF named .jpg should
  get `Content-Type: image/gif` (use `MediaFiles.sniff`). The state flags it as `is_animated_map` and the client
  shows it as a DOM `<img>` behind its canvas, because a canvas only ever draws the first frame of a GIF.
* Living map in browsers: send `get_living_layer().get_epoch_unix()`, `get_living_settings()`, the mask
  `user://living_maps/<LivingMapAnalyzer.cache_key(path)>.png` and `user://living_maps/noise_v2.png`.
  `PlayerViewLiving` puts the effective strengths, `wind` and `water_flow` (both cells/s; the flow is the analysis'
  `derived.water_flow`, as on the table) in the state's `living.settings`; `web/living_map.js` falls back to a gentle
  default drift when a server leaves `water_flow` out.

---------------------------------------------------------------------------------------------------------------

## 5. Tests
All suites run headless, exit 1 on any failure, only read `../map_library` and only write their own
`user://test_*` sandbox; `tests/run_tests.sh` runs them with the other suites.

| Suite | Checks | Time | Needs |
|---|---|---|---|
| `tests/media/test_media.gd` | 127 | ~16 s | ffmpeg |
| `tests/media/test_living.gd` | 56 | ~4 s | |
| `tests/media/test_veo.gd` | 131 | ~160 s | ffmpeg, python3 (the mock) |
| `tests/media/test_veo_dialog.gd` | 51 | ~70 s | ffmpeg, python3 (the mock) |

`test_living.gd` covers: every weather's motion in cells/s (snow in three parallax layers falling at 1-2 cells/s
with the wind and no turbulence or gravity, a zero-mean sway, ash slower and tumbling, rain streaks aligned, embers
rising with buoyancy, no wind = straight down), emission boxes covering the map plus the upwind travel, density
and map-scale invariance (same grid on a bigger image = same count, sizes and speeds follow the cell), caps on a
61x36 blizzard, fire embers and fireflies scaled by area, firefly turbulence scale and speed cap,
`turbulence_scale_for`, water flow for rivers and ponds, `point_cells`, the seamless noise, the settings schema
kept for earlier saves, the fire gate on a synthetic map (a flat red cap gets no fire, a glowing brazier and a mottled
lava field do), and the layer (stats, z, clipping, blink and flicker, water flow uniform, CPU fallback).

`test_media.gd` covers: sniffing (GIF named .jpg, PNG named .jpg, text named .jpg, missing file); MP4 and GIF
header probes; cache keys; ffmpeg/ffprobe detection; a real 2 s transcode (md5 name, no `.part` left, monotonic
progress, ffprobe of the output, Godot opens it, cache hit); queue, cancel and abandon; GIF poster via ffmpeg and
sidecar poster; ffprobe info; missing ffmpeg (clear message, poster-only map, `map_failed` for a GIF); analyzer on
Witchs Herbgarden and Shattered Bridge (threaded, cached), Hidden Pool false-positive guard, no fire on Mushroom Village's
caps and Meadow Picnic's blanket, Fighting Pit's braziers keep embers and lights; settings sanitize and
auto defaults; MapLayer static loads (`map_ready` once, deferred, native size; failures; stale loads dropped);
MapLayer video (cached and uncached; poster first, then video; size unchanged; WebM size via ffprobe; 360p variant
at native size); GIF-as-jpg and corrupt files; living map on/off, settings applied live, no work while idle.

`test_veo.gd` (see §11 for the mock) covers: cost estimates and request validation; the automatic prompt for every
layer combination (token budget), V1's template byte for byte against `fixtures/v1_prompt_example.txt`, the
compact classic prompt; ffmpeg command builders; the V1 config helper (byte-exact round trip, atomic write,
corrupt file backed up and refused, grid resolution, V1 MapEntry shape); first-frame geometry (16:9, 9:16, even
rects, bars darker than the map, rect scaling to the returned size, FHD output sizes); the drift gate on a static
and a panning clip; `VeoClient` against the mock (paginated model list, validation, no key → nothing sent, bad key,
connection refused, submit/poll/download byte-identical through a redirect, the exact request body, safety filter,
operation error, 400/429/500, dropped and hanging polls, expired download, cancel, key-forwarding hosts, redirect
resolution); the pipeline end to end (stages, monotonic progress, `(animated).mp4` + poster in the category folder,
nothing else written there, FHD H.264 without audio, loop length, faststart, V1 MapEntry with the source grid, the
rest of config.json byte-identical, Theora seeded, job record and `.veo.json` in `user://`, the imported map plays
in a MapLayer, unique second name, no-loop/no-hybrid options); failures (safety filter final, standard model at its
price, over-long prompt refused before sending, drift rejection then "import anyway"); interruptions (network lost
→ resumable, resumed; cancel while generating → resumable, resumed; cancel before submitting → nothing sent);
cols/rows 0 resolved from the adventure entry; importing a clip from disk (still image and missing file refused,
16:9 clip imported without hybrid and with the explaining warning, local stages/progress, FHD loop, entry/poster/
Theora as for a generated map, nothing sent, map-shaped clip with hybrid, webm via ffprobe, 20 × aspect grid).
Finally it scans every file the run wrote (sandbox, job folders, caches, the mock's log, Godot's log) for the
random dummy API key: the key never reaches the disk.

`test_veo_dialog.gd` covers: both tabs, the living preview and analysis, living settings saved as
`maps[<file>].living` with the rest of config.json unchanged, `living_settings_saved`, reset; the Veo tab's gating
(default Lite 720p $0.40 stated in the confirmation, price change clears the confirmation, Fast 1080p $0.96,
classic template fits, full V1 text refused as too long, no key, unreachable model list, recovery); a generation
driven through the dialog (nothing without the confirmation, `map_imported`, "Open in tabletop" → `map_generated`
and the dialog closes, the confirmation is used up); drift rejection with "Import anyway"; the safety filter;
hidden while running; interrupted then resumed, also from a fresh opening; importing a clip from disk through the
dialog; `open_for_map` with cols/rows 0; a video map (Veo refused, tab kept).

## 6. Known limitations
* Classification uses colour, so false positives are predictable: cyan tech floors read as water (Power Core
  29%), green floors as foliage (Steampunk Laboratory, Mecha Ruins). Fire also needs an emissive look, which removes
  flat red and orange objects (Mushroom Village, Meadow Picnic, Royal Bank's carpets, Desert Racetrack's sand), but
  bright, intense painted objects can still pass: glowing orange eggs (Ant Colony), bright red tablecloths and rugs
  (Victorian Ballroom, Frozen Lake), golden inlays on a sunlit floor (Owls Library), yellow pipes (Cosmic Lab). A small
  torch can fall below the fire-source threshold (Royal Bathhouse, Tournament Ring: no embers by default).
  The DM has per-layer strengths; a paintable mask is future work.
* GIF maps need ffmpeg: Godot has no GIF decoder, so without ffmpeg an animated GIF map fails with a clear message.
* Theora decoding is CPU work on the main thread. Use `transcode_max_height` on weak machines.
* The Veo code has not been run against the real generation endpoint (it is billed): the request body, the
  operation resource and the download follow the Gemini API docs and the mock validates that shape, so the first
  paid run should be the cheapest one (Lite 720p 8 s, $0.40). A response Veo returns that the mock does
  not model (inline `bytesBase64Encoded` video, other error shapes) is handled defensively but untested live.
* Veo returns 16:9 or 9:16 only, so the map is sent inside a frame with blurred bars and cut back out afterwards;
  the loop is 1 s shorter than the clip (crossfade), and hallucinations inside animated regions pass through.
* "Bake procedural loop to video" (rendering the living map with Movie Maker into an mp4) is not implemented.

---------------------------------------------------------------------------------------------------------------

## 7. Veo animated maps: the flow

`AnimateMapDialog` (Veo tab) → `VeoPipeline.start(req)` runs these stages, each announced by
`stage_changed(stage, message)` and `progress_changed(overall 0..1, message)`, and ends with `finished(result)`:

| Stage | What happens | Notes |
|---|---|---|
| `preparing` | ffmpeg capability check (libx264/libopenh264, libtheora, xfade, maskedmerge, …); free `GET /v1beta/models` and validation of the chosen model id; prompt length against the model's `inputTokenLimit` (480 today); write test in the category folder; the first frame (worker thread) | Nothing has been sent yet: every failure here is free. |
| `submitting` | `POST models/<model>:predictLongRunning` with the frame as `image` **and** `lastFrame` (JPEG q92 inline), `parameters {aspectRatio, resolution, durationSeconds (int), personGeneration: "allow_adult"}` | **Billed** from here on. The job record stores the operation name before the reply is awaited. |
| `queued` / `generating` | `GET /v1beta/<operation>` every 10 s (`polled(elapsed, attempt)`), transient errors retried with backoff, 15 min limit | Cancel here only stops waiting; the job stays resumable for 2 days (Google keeps the video that long). |
| `downloading` | the `generatedSamples[0].video.uri`, redirects followed by hand (`.part`, then rename); the key header only goes to the API host and Google hosts | `raiMediaFilteredReasons` / `error` end the job as failed (blocked videos are not billed). |
| `checking` | drift gate (`VeoDrift`): grey frames of the map rect at 3 fps, global and 3×3-block displacement vs frame 0; more than 0.1 cell → `rejected` with advice ("Regenerate" or "Import anyway") | Rejected clips stay on disk and can be imported anyway (`resume(job_id, true)`). |
| `processing` | one ffmpeg run: crop back to the map rect → Lanczos fit inside 1920×1080 (even) → optional hybrid `maskedmerge` (static map outside the analyzer's water/fire/foliage/glow mask) → optional crossfade loop (body V[F..D] over head V[0..F] at D−2F; the D−F s output ends on its own first frame) → H.264 yuv420p, keyframe every 2 s, `+faststart`, no audio; then the full-size first frame as the poster | `hybrid`/`loop` come from the request; fade 1 s (`fade_s`), crf 18, 24 fps. |
| `importing` | `<map stem> (animated).mp4` (+ `(animated 2)`, … never overwriting) and `<same>.poster.jpg` copied atomically into the category folder, poster first; adventure `config.json` gets `maps["<name>.mp4"] = {w, h, scale: 1.0, scan_data: {}}` with the source map's grid | Byte-exact read-modify-write of everything else in the file; an unparsable config is backed up and left alone. |
| `seeding` | `Media.request_playable()` builds the Theora `.ogv` in the cache so the tabletop plays the new map at once | Cancel here abandons the conversion (the tabletop redoes it) and still finishes as imported. |
| `done` / `failed` / `cancelled` / `rejected` | `finished(result)` | see the result keys under `VeoPipeline` |

The frame sent to Veo: the map is fitted into exactly the requested output size (1280×720 or 1920×1080; the
transposed 9:16 frame for portrait maps) with an **even** size and offset (so yuv420p crops stay exact) over a
blurred, darkened copy of itself (so Veo does not invent scenery in the bars). The rect is kept in
`user://veo_jobs/<id>/<map stem>.veo.json`, never beside the map (the scanner would list extra files). If Veo returns
another size, the rect is scaled to it. After cropping, `texture_size / (cols, rows)` is the grid again.

`VeoPipeline.import_video(req)` is V1's "Import generated video…": a clip made elsewhere (Veo web app, Flow,
anything ffmpeg reads) goes through `checking` → `processing` → `importing` → `seeding` as this map's animated
version, with the whole frame treated as the map. It is free and sends nothing. The hybrid composite only applies
when the clip has the map's shape (within 2%); otherwise the result carries a warning and the clip is used as is.

Interrupted jobs: `job.json` is rewritten before and after every billed or slow step. `VeoJobs.list(jobs_dir,
map_path)` + `VeoJobs.is_resumable(rec)` find them; `VeoPipeline.resume(job_id)` continues from `submitted`
(wait/download), `downloaded`/`rejected` (post-process; `accept_drift` imports a rejected clip) or `imported`
(seed). The dialog offers this automatically ("Resume" / "Import anyway"). Job folders are pruned after 30 days; a linked
folder is no job and is never entered (`SafeFiles`).

### Costs (Gemini API list prices, September 2026; audio is generated and billed but stripped afterwards)
| Model (`VeoCatalog` id) | 720p | 1080p | 8 s clip |
|---|---|---|---|
| Veo 3.1 Lite `veo-3.1-lite-generate-preview` (**default**) | $0.05/s | $0.08/s | **$0.40** (720p), $0.64 |
| Veo 3.1 Fast `veo-3.1-fast-generate-preview` | $0.10/s | $0.12/s | $0.80, **$0.96** |
| Veo 3.1 `veo-3.1-generate-preview` | $0.40/s | $0.40/s | $3.20 |

720p clips may be 4, 6 or 8 s; 1080p requires 8 s. 4k is deliberately not offered (every clip is post-processed to
at most 1920×1080). Videos blocked by Google's safety filter are not billed. A model is offered only when it is
both priced in `VeoCatalog.MODELS` (so the DM can be told the price) and returned by the free model list for the
DM's key; unavailable ones are shown greyed out. `VeoPipeline.start()` refuses any request whose
`confirmed_cost_usd` is not (within half a cent) the current `VeoCatalog.estimate_cost_usd(model, resolution,
seconds)`, and the dialog's checkbox "I understand this generation costs about $X" is cleared whenever the price
changes and after every generation, so every paid call has been confirmed at its price.

### The API key and the base URL
* `GEMINI_API_KEY` is read from the environment at the moment of each request (`OS.get_environment`). It is never
  stored in a member, printed, written to disk (job records, prefs, logs) or put in a URL; error texts are scrubbed
  of it; the download redirect only carries it to the API host and `*.googleapis.com` / `*.googleusercontent.com`
  / `*.google.com`. The test suites run with a random dummy key and scan every written file for it.
* `VEO_BASE_URL` overrides the API base (https, or plain http for localhost only): this is how the tests and the
  screenshot scripts point everything at `tests/media/mock_veo_server.py`. `AnimateMapDialog.veo_base_url` does the
  same per dialog. No test or screenshot ever contacts Google: `tests/run_tests.sh` and `tools/lint/lint.sh` unset
  `GEMINI_API_KEY` and point `GEMINI_BASE_URL` and `VEO_BASE_URL` at a closed local port; `tests/media/gemini_mock.gd`
  points both at the mock and back at that port when it stops, and its `offline()` starts every capture and
  walkthrough tool; while `DND_ASSETS_READONLY` is set `GeminiHttp.refusal()` stops a call to any address but a local
  one before anything is sent.

---------------------------------------------------------------------------------------------------------------

## 8. Public API: Veo

### `VeoClient` (`class_name VeoClient extends Node`) — must be inside the tree; every call is a coroutine
| Member | |
|---|---|
| `signal polled(elapsed_s: float, attempt: int)` | one per poll while waiting |
| `signal download_progress(bytes: int, total: int)` | total −1 when unknown |
| `base_url` (default `default_base_url()`), `poll_interval_s` 10, `timeout_s` 900, `request_timeout_s` 60, `upload_timeout_s` 180, `download_timeout_s` 600, `max_poll_errors` 6, `max_backoff_s` 60 | |
| `static default_base_url() -> String` | `VEO_BASE_URL` if set and acceptable, else `https://generativelanguage.googleapis.com/v1beta` |
| `static has_api_key() -> bool` | |
| `list_models() -> {ok, error, models: [{id, display_name, methods, input_token_limit}]}` | free, paginated; `no_key: true` without a key |
| `static validate_model(model_id, models) -> {ok, error, input_token_limit}` | id well-formed, listed, supports `predictLongRunning` |
| `submit(model, prompt, image: PackedByteArray, mime, params) -> {ok, error, operation, maybe_sent}` | **billed**; `maybe_sent` when it is unknown whether Google received it (timeouts, 5xx) |
| `get_operation(operation) -> {ok, error, done, uri, video_b64, filtered, retryable, code}` | one poll; `static parse_operation(resource)` does the interpretation |
| `wait_for_operation(operation, started_unix := 0.0)` | polls until done; `resumable: true` on give-ups; `cancelled: true` after `cancel()` |
| `download(uri, dest) -> {ok, error, path, bytes, code, retryable}` | straight to disk (`.part` → rename), redirects by hand, content sniffed as video |
| `static save_inline_video(b64, dest) -> {ok, error, path}` | |
| `cancel()` | pending calls return `{ok: false, cancelled: true}` on the next frame |

Error texts are written for the DM and name the cause (no key, key rejected, access denied/billing, quota, no
internet/DNS, interrupted, TLS, timeout, Google server error, safety filter with reasons, "nothing is billed").

### `VeoPipeline` (`class_name VeoPipeline extends Node`) — inside the tree; one job at a time
| Member | |
|---|---|
| `signal stage_changed(stage: StringName, message: String)` | `STAGE_IDLE, PREPARING, SUBMITTING, QUEUED, GENERATING, DOWNLOADING, CHECKING, PROCESSING, IMPORTING, SEEDING, DONE, FAILED, CANCELLED, REJECTED` |
| `signal progress_changed(overall: float, message: String)` | monotonic 0..1 over the whole job |
| `signal finished(result: Dictionary)` | `{ok, stage, job_id, map_path, poster_path, error, advice, drift {cells, global_px, block_px, seam, message}, warnings: Array[String]}` plus `resumable: true` (interrupted / rejected), `filtered: true` (safety filter) |
| `client: VeoClient` (child, created on demand), `media: MediaService` (default the autoload), `jobs_dir` (`user://veo_jobs`), `living_cache_dir`, `ffmpeg_path`, `drift_threshold_cells` 0.1, `fade_s` 1.0, `crf` 18, `fps` 24, `project_root` ("" = `res://..`) | |
| `start(req) -> Error` | `req = {map_path, cols, rows, category_dir, model, resolution, duration_s, prompt, prompt_source := "auto", hybrid := true, loop := true, confirmed_cost_usd}`; `cols/rows` 0 = resolve (adventure entry → `<c>x<r>` in the name → 20 columns, rows from the aspect); `category_dir` "" = the map's folder. Refuses (with `get_last_error()`, nothing sent): not in the tree, busy, missing/non-image map, missing folder, unknown model/resolution/length, empty prompt, unconfirmed or stale cost, no API key, a campaign map whose encounter is `third-party-private` (`CampaignStore.upload_refusal`, ARCHITECTURE §19). |
| `import_video(req) -> Error` | `req = {video_path, map_path, cols, rows, category_dir, hybrid := true, loop := true}`; free (§7) |
| `resume(job_id, accept_drift := false) -> Error` | continues an interrupted job; `accept_drift` imports a drift-rejected clip; a `third-party-private` campaign map is refused while its frame was not sent yet |
| `cancel()` | see §7; never blocks |
| `check_tools() -> {ok, error, h264}` (coroutine, cached) | ffmpeg capabilities the pipeline needs |
| `is_busy()`, `get_stage()`, `get_job()` (copy of the record), `get_last_error()`, `get_client()` | |
| `static unique_target(dir, stem) -> String` | `<dir>/<stem> (animated).mp4`, `(animated 2)`, … |
| `KIND_VEO`, `KIND_LOCAL` | the job record's `kind` |

### Helpers (all static, `RefCounted`)
* **`VeoCatalog`**: `DEFAULT_MODEL`, `DEFAULT_RESOLUTION` ("720p"), `DEFAULT_DURATION` (8), `FALLBACK_TOKEN_LIMIT`
  (480), `MODELS`, `MODEL_ORDER`, `RESOLUTIONS`, `DURATIONS`, `FRAME_SIZES`; `is_known(model)`, `label(model)`,
  `resolutions_for(model)`, `durations_for(resolution)`, `price_per_second(model, resolution)` (−1 unknown),
  `estimate_cost_usd(model, resolution, seconds)` (−1 unknown), `format_usd(v)`, `validate_request(model, resolution,
  seconds) -> ""|reason`, `frame_size(resolution, portrait)`.
* **`VeoPrompts`**: `estimate_tokens(text)`, `word_count(text)`, `auto_layers(coverage, real_fire)`,
  `build_auto_prompt(coverage, real_fire := null)` (≤ 150 tokens: layout locked, only the detected layers move, no
  characters/text/UI/grid, last frame = first), `default_classic_options(coverage, real_fire, cols, rows, aspect)`,
  `build_classic_prompt(opts)` (V1's `build_prompt`, byte for byte; ~1,500 tokens, over the API limit),
  `build_classic_compact(opts)` (V1's sections and presets condensed to fit); V1's `SCENE_PRESETS`, `TIME_OF_DAY`,
  `WEATHER`, `ANIMATED_ELEMENTS`, `ART_STYLES`, `ASPECT_RATIOS` verbatim, plus the `FROM_IMAGE` choice ("As in the
  map image") because Veo animates the uploaded map.
* **`VeoFrame`**: `layout(src_size, resolution) -> {canvas, rect, portrait, aspect, resolution}`, `compose(src,
  layout) -> Image`, `prepare(map_path, resolution, out_dir) -> {ok, error, jpg, meta}` (worker), `meta_path`,
  `write_meta`, `read_meta`, `scale_rect(meta, video_size) -> Rect2i`, `output_size(rect_size) -> Vector2i` (inside
  1920×1080 / 1080×1920, even), `motion_mask(analyzer_mask, size) -> Image` (L8), `mask_coverage(mask)`,
  `static_base(src, size) -> Image`.
* **`VeoDrift`**: `analysis_size(rect_size)`, `frames_from_raw(bytes, size)`, `measure_file(raw_path, size, cols)`,
  `measure(frames, cols) -> {ok, error, frames, global_px, block_px, drift_px, drift_cells, seam}`, `verdict(m,
  threshold_cells := 0.1) -> {ok, message, advice}`.
* **`VeoEncode`**: `parse_capabilities(encoders_text, filters_text) -> {ok, error, h264}`, `crop_filter(rect)`,
  `frames_args(raw, rect, analysis_size, out_gray)`, `loop_args(raw, rect, out_size, duration, opts, out_file) ->
  {args, out_seconds, loop}` (`opts = {fps, loop, fade_s, base_png, mask_png, h264, crf}`), `poster_args(src_mp4,
  out_jpg)`, `hybrid_inputs(map_path, dir, size, cache_dir, grid) -> {ok, error, base, mask, motion_share}` (worker;
  refuses a clip that does not have the map's shape).
* **`VeoJobs`**: `DEFAULT_DIR` (`user://veo_jobs`), `RESULT_TTL_S` (2 days), `KEEP_S` (30 days); `new_id(map_path)`,
  `dir_of(jobs_dir, id)`, `save(jobs_dir, rec)`, `load_job(jobs_dir, id)`, `list(jobs_dir := DEFAULT_DIR, map_path :=
  "") -> Array[Dictionary]` (newest first), `is_resumable(rec)`, `prune(jobs_dir)`.
* **`AdventureConfigPatch`**: `adventure_dir_for(map_path, project_root := "")` (V1: the first folder below the
  project root, e.g. `map_library` for `map_library/<Category>/x.jpg`; a classic encounter folder for its maps;
  outside the project the nearest `map_library` ancestor, else the map's folder), `read(path) -> {ok, exists, data,
  error, text, lexemes}`, `get_map_entry(dir, file) -> Dictionary`, `set_map_entry(dir, file, fields) -> {ok, error,
  path}` (merge into `maps[file]`, atomic, byte-exact for everything else, corrupt file → `config.json.corrupt-<unix>`
  copy and refusal), `write_atomic(path, data, trailing_newline := false, lexemes := {})`, `parse(text)` (ints stay
  ints, float spellings kept), `stringify(v, indent := 4, lexemes := {})` (Python `json.dump(indent=4)` byte for
  byte), `quote(s)`, `resolve_grid(dir, file) -> Vector2i` (entry → name → `(20, 0)`), `grid_from_name(file)`,
  `rows_for(cols, px)`, `new_map_entry(cols, rows) -> {w, h, scale: 1.0, scan_data: {}}`.

### `AnimateMapDialog` (`class_name AnimateMapDialog extends AcceptDialog`)
Create it once, add it to the tree and keep it: closing it while a generation runs only hides it (the work goes on;
the result shows when it is opened again). If it is freed mid-generation the job can still be resumed for 2 days.

| Member | |
|---|---|
| `signal map_generated(new_map_path: String)` | the DM pressed "Open in tabletop" on a finished result (the dialog hides itself) |
| `signal map_imported(new_map_path: String)` | a new `(animated).mp4` (+ `.poster.jpg`, + `maps` entry) is in the library: rescan |
| `signal living_settings_saved(map_path: String, overrides: Dictionary)` | "Save for this map" wrote `maps[<file>].living` |
| `open_for_map(map_path, cols := 0, rows := 0, category_dir := "")` | shows the dialog for a map (absolute, `res://` or `user://`); 0 = resolve the grid like the launcher; `category_dir` "" = the map's folder. Call it while the dialog is in the tree. |
| `show_tab(&"living" \| &"veo")`, `get_current_tab() -> StringName` | the tab selection is kept between openings |
| `get_map_path()`, `get_grid() -> Vector2i` (rows 0 until the map is decoded when 0 was passed), `is_busy()` | |
| `use_own_theme` (true: `MediaUiTheme.build()` unless a theme is already set), `veo_base_url`, `project_root` | set before it enters the tree / before `open_for_map` |
| `pipeline: VeoPipeline`, `living_tab: AnimateLivingTab`, `veo_tab: AnimateVeoTab` | children, for tests and tools |

Behaviour of the tabs:
* **Living map (free)**: `LivingPreview` (a downscaled copy of the map with the real `LivingMapLayer` in a
  `SubViewport`; the analysis is the cached one the tabletop uses), the detected coverage, one control per
  `LivingMapSettings` key (custom values shown in gold, automatic ones in white, tooltips from the schema),
  "Living map on for this map", "Reset to automatic", "Save for this map" (→ `maps[<file>].living` through
  `AdventureConfigPatch.set_map_entry`, then `living_settings_saved`). Video maps preview their poster with the
  shader layers off. API: `setup(map_path, cols, is_video, poster_path)`, `get_settings()` (effective),
  `get_overrides()`, `set_value(key, value)`, `reset_to_auto()`, `save_settings() -> {ok, error, path}`,
  `signal settings_saved(overrides)`; `LivingPreview`: `set_source`, `apply_settings`, `get_coverage`,
  `get_auto_settings`, `get_native_size`, `is_loaded`, `get_layer`, `release`, signals `analyzed(coverage, auto)`,
  `preview_failed(error)`.
* **Veo AI video (paid)**: a one-line callout that it is paid and uploads the map; status line (key found / models available
  for this key / ffmpeg ready, each with the reason on failure and a Retry for the model list); a "Resume" or
  "Import anyway" offer when an interrupted job exists for this map; the first frame as it will be sent (with its
  size and the map rect); Model (unavailable ones greyed), Resolution, Length, "Keep static areas from the original
  map" (hybrid), "Seamless loop (1 s crossfade)", a line saying exactly what frame is sent; the prompt editor;
  then the always-visible action bar: the live estimate ("Estimated cost: $0.40 (8 s × $0.05/s, Veo 3.1 Lite at
  720p). Videos blocked by Google's safety filter are not billed."), the mandatory checkbox, "Generate ($0.40)",
  "Cancel"/"Stop waiting", a row with "Import a video file…" (§7, free, no confirmation needed) and the reason
  Generate is disabled, the progress bar and stage text, and the result panel (the new map playing, drift,
  warnings; "Open in tabletop", "Import anyway", "Resume"). Model, resolution,
  length, options, prompt source and the last import folder are remembered in `user://veo_dialog.cfg` (never the
  key). API (`AnimateVeoTab`): `setup(map_path, cols, rows, category_dir, is_video)`, `set_analysis(coverage,
  auto)`, `set_map_size(px)`, `get_grid()`, `refresh_models(force)`, `static clear_models_cache()`,
  `get_selected_model()`, `get_cost()`, `get_confirm_text()`, `is_generate_enabled()`, `get_block_reason()`,
  `get_result()`, `set_confirmed(on)`, `select_model(id)`, `select_resolution(res)`, `press_generate()`,
  `press_cancel()`, `press_import()`, `import_video_file(path)`, `is_resume_offered()`, `press_resume_offer()`;
  `prompt: VeoPromptEditor`, `result_panel: VeoResultPanel`, `prefs_path`; signals `map_imported(path)`,
  `open_requested(path)`.
* **`VeoPromptEditor`**: source "Automatic (from the map analysis)" or "Classic V1 template" (V1's scene, time,
  weather, style presets plus "As in the map image", the 22 animated elements pre-ticked from the analysis, extra
  direction, "Full V1 text"), the editable text, "≈ N of L tokens" (red over the model's limit), "Reset prompt",
  "Copy" (clipboard, V1's copy button). API: `setup(cols, rows, classic)`, `set_grid`, `set_analysis(coverage,
  real_fire)`, `set_aspect`, `set_token_limit`, `set_editable`, `set_classic`, `is_classic`, `set_full_v1`,
  `get_prompt`, `get_source` ("auto"|"classic"|"custom"), `get_grid`, `get_tokens`, `get_token_limit`,
  `show_text`, `rebuild`, `reset_classic_presets`, `copy_prompt`; `signal changed`.
* **`VeoResultPanel`**: `show_result(result)`, `get_result()`, `get_actions() -> {open, import_anyway, resume}`,
  `press(&"open"|&"import_anyway"|&"resume")`, `set_active(on)` (pauses the preview video while hidden), `clear()`;
  signals `open_pressed(path)`, `import_anyway_pressed(job_id)`, `resume_pressed(job_id)`.
* **`MediaUiTheme.build() -> Theme`**: the dark-fantasy theme used when the dialog has none (V2 palette; covers
  Window/AcceptDialog, tabs, buttons incl. the `AccentButton`, `CalloutPanel`, `InsetPanel`, `DimLabel` and
  `HeaderLabel` variations, check boxes with drawn icons, LineEdit/TextEdit, PopupMenu, tooltips, sliders, progress
  bars, scroll bars).

---------------------------------------------------------------------------------------------------------------

## 9. Files, settings and records: Veo

| Where | What |
|---|---|
| environment `GEMINI_API_KEY` | the Gemini API key (billing enabled). Never stored anywhere by the app. |
| environment `VEO_BASE_URL` | optional API base override (tests: the local mock) |
| `<adventure>/config.json` → `maps["<stem> (animated).mp4"]` | `{"w": cols, "h": rows, "scale": 1.0, "scan_data": {}}` — V1's MapEntry shape with the source map's grid, written by the import (byte-exact merge) |
| `<adventure>/config.json` → `maps[<file>].living` | the living-map overrides saved by the Living tab (schema in §3) |
| `<category>/<stem> (animated).mp4`, `<stem> (animated).poster.jpg` | the animated map and its poster sidecar (what V1 and the launcher expect next to a video); the tabletop shows the walls of `<stem>.<ext>` on it until it gets its own (ARCHITECTURE §2 "Per-map walls") |
| `user://veo_dialog.cfg` `[veo]` | `model`, `resolution`, `duration_s`, `hybrid`, `loop`, `classic`, `import_dir` (the dialog's last choices) |
| `user://veo_jobs/<id>/job.json` | `{version: 1, id, kind: "veo"\|"local", state, created_unix, updated_unix, map_path, map_file, category_dir, adventure_dir, cols, rows, model, resolution, duration_s, prompt, prompt_source, hybrid, loop, cost_usd, operation, submitted_unix, first_frame, meta, aspect, raw, drift {…}, motion_share, hybrid_used, loop_seconds, output_size, result_map, result_poster, finished_unix, error, warnings [...], accept_drift, video_path, video_file, video_info {width, height, duration} (local imports)}`; states `new → prepared → submitting → submitted → downloaded → (rejected) → imported → done`, or `failed` / `cancelled` |
| `user://veo_jobs/<id>/` | `<map stem>.veo_first.jpg` (the frame sent), `<map stem>.veo.json` (canvas, rect, aspect, resolution, source size and mtime), `raw.mp4` (the paid clip, kept for re-processing), intermediates removed |
| `user://video_cache/<md5>.ogv` | the seeded Theora version of the new map (the Media cache) |

---------------------------------------------------------------------------------------------------------------

## 10. Integration steps: Veo

### 10.1 Launcher ("✨ Animate…" button)
```gdscript
var animate_dialog := AnimateMapDialog.new()          # once, kept for the life of the launcher scene
add_child(animate_dialog)
animate_dialog.map_imported.connect(func(path: String) -> void:
	rescan_library()                                 # a new mp4 + poster sidecar + maps entry exist now
	select_map(path))
animate_dialog.map_generated.connect(func(path: String) -> void:
	select_map(path))                                # the DM pressed "Open in tabletop": select (or launch) it
# button handler, for the selected map:
animate_dialog.open_for_map(map.path, map.cols, map.rows, map.path.get_base_dir())
```
* Pass the grid the launcher shows (its Cols/Rows spin boxes). Passing 0 makes the dialog resolve it the same way
  (adventure entry → `<c>x<r>` in the name → 20 columns, rows from the aspect).
* The button is useful for still maps and video maps alike: video maps get the Living tab (weather, fog, lights)
  and the Veo tab explains it needs a still image.
* Before leaving the scene (launching the tabletop), check `animate_dialog.is_busy()`: a running generation is
  lost with the scene, but stays resumable from the dialog for 2 days (Google keeps the video). Either warn, or
  reparent the dialog to a node that survives the scene change.
* Show `Media.get_tools_error()` when `not Media.has_ffmpeg()`: the Veo tab itself explains what ffmpeg lacks.
* `living_settings_saved` needs no handling in the launcher: the tabletop reads `maps[<file>].living` at load.

### 10.2 2D tabletop
* The shared `TabletopHUD` owns the dialog (⋯ menu "Animate map…", the map menu, the living popover's "Full
  settings…") and relays `living_settings_saved` for the open map as `living_overrides_saved(overrides)`; both
  table controllers then apply it live:
  ```gdscript
  map_layer.reset_living_settings()
  map_layer.set_living_settings(overrides)          # includes "enabled"
  hud.set_toggle_state(&"living", map_layer.is_living_enabled())
  hud.set_living_settings(map_layer.get_living_settings())
  ```
  (the file is already written by the dialog; `Session.set_map_setting("living", …)` is only needed for changes
  made through the HUD's own controls.)
* On `map_generated(path)` / `map_imported(path)` the HUD toasts that the new map is in the library; the DM picks it
  in the launcher (which rescans and selects it when the dialog is used from there).
* Nothing else changes: an animated map is an ordinary video map for `MapLayer` (§1, §4.1).

### 10.3 3D tabletop
* Nothing Veo-specific: the animated map loads through the hidden `MapLayer` / `Media.get_poster()` path of §4.2.
  The dialog can be opened from 3D exactly as from 2D.

### 10.4 Player view (web)
* Nothing Veo-specific: `/map` serves the original bytes of `<stem> (animated).mp4` (H.264, `+faststart`, no
  audio: browsers stream it directly) with Range/206 as in §4.4. The poster sidecar is not needed by the client.

### 10.5 ConfigManager
* `AdventureConfigPatch.set_map_entry()` and `ConfigManager.set_map_entry()` write the same V1 format (the field
  shapes are identical); the media code keeps its own copy so it depends on nothing outside `src/media`.
* The Veo suites need python3 for the mock.

---------------------------------------------------------------------------------------------------------------

## 11. The mock server (tests only)
The same mock answers image requests: `POST …/models/<model>:generateContent` validates the body (known top-level
fields only, inline images whose mimeType matches their bytes, one of Gemini's 14 aspectRatio values, imageSize 1K, 2K
or 4K with an uppercase K), records a summary without the
payload (`store`, modalities, size, the prompt, each image's type, size and whether it carries EXIF) and answers by
the image scenario (`POST /__mock/image_scenario {"mode", "image", "delay"}`, `GET /__mock/image_requests`): png,
jpeg, thought (a thought image before the real one), image_safety, block (`promptFeedback.blockReason`), text_stop
(a refusal as text with STOP), not_image, bad_request (400), quota (429), server_error (500), hang.

`tests/media/mock_veo_server.py` (python3, standard library) imitates the Gemini API on `127.0.0.1` with a free
port: the paginated model list from `fixtures/veo_models.json`, `predictLongRunning` with the documented body
validation (prompt, `image`/`lastFrame` inline data whose mimeType matches the bytes, known parameters), operation
polling that finishes after N polls, a 302 download redirect, and a control API (`POST /__mock/scenario`, `GET
/__mock/requests`) with the scenarios ok, block (safety filter), op_error, submit_500, quota (429), bad_request
(400), download_404, drop_poll, drop_poll_once and hang_poll. It requires the key header on every API call but
records only the first 12 hex digits of its SHA-256, so the tests can prove the key was sent without it ever
reaching the disk. The suites start it themselves (`--parent-pid` makes it exit with the test process).

---------------------------------------------------------------------------------------------------------------

## 12. AI tokens from a photo

A player's photo becomes a token in the house style (ROADMAP §7), from the new-character wizard's Token step, the
launcher's Characters tab (🎨 AI token…) or a character's token menu at the table:

```
DM confirms 18+ ─> the player's consent screen (English and Slovenian) ─> photo (webcam or file) ─> request card:
model, size, price, session budget, the DM's approval ─> generateContent ("store": false) ─> background keyed out
locally ─> review: the model's image and the token in the three outline modes, free re-key ─> Use this token ─>
player_sprites/pc_<slug>_<id4>.png + _characters/<id>/portrait.png + character.json ─> photo and results deleted
```

**Nothing opens for nothing:** the panel's consent and photo steps stay closed, with the reason shown first, until the
token could be kept here (`PortraitFiles.problem()`; the wizard's AI button is off then), the key is set and the free model
list came (no photo or choice goes with it). Nobody is photographed when no token can come of it.

**Gates before every paid call** (`PortraitPipeline.check`, each one refuses with its reason and sends nothing): the
token could be kept (`save_check`), a consent record of the current text with the DM's attestation (`PortraitConsent`:
`{at, text_version: 2, adult: true, lang, player}`, not withdrawn; without it only library tokens), the photo, a model
priced in `PortraitCatalog` and present in the live model list (with `generateContent`), a size the catalog offers (the
API does not check `imageSize`), the DM's approval of the shown price (`confirmed_cost_usd` must match the estimate: a
stale approval after a model or size change is refused; the approval box clears after every call), the session budget
(`PortraitBudget`: setting `portrait_budget_usd`, $2 by default, "Spent this session" shown) and the key. Nothing is
ever retried by itself: a refusal arrives as HTTP 200 and may be billed, so another try is another approved click.

**Models** (list prices October 2026; the estimate is the prompt, the photo, expected thinking and the image):

| Model | Label | 1K estimate | Notes |
|---|---|---|---|
| `gemini-3.1-flash-image` | Nano Banana 2 | $0.07 (2K $0.10) | the default (decision D8) |
| `gemini-3-pro-image` | Nano Banana Pro | $0.15 | best likeness and style |
| `gemini-3.1-flash-lite-image` | Nano Banana 2 Lite | $0.03 (1K only) | weaker likeness |

The actual cost comes from `usageMetadata` (image tokens at the image price, thinking and text at the text price).
4xx/5xx answers are not billed; a timeout or a cancelled request may be (the budget counts the estimate).

**Prompt** (`PortraitPrompts`): the likeness (face, eyes, brows, nose, mouth, skin tone unless the species decides it,
hair, facial hair, glasses; photo background, lighting and clothes ignored), the character ("a halfling: small, curly
hair, bare feet rogue — a dark hood and daggers"), the player's wishes (one line, at most 200 characters), the style as
text only — no library image is sent (decision D10): `sticker` (the house style, D9), `classic`, `painted` —, one
full-body figure at about 80% height, and a flat key colour: pure green, or magenta for green-heavy characters (orcs,
druids, rangers, a player asking for green); never white. Non-human heads (Dragonborn, Kenku, Tabaxi, Tortle, …) carry
over only eye and hair colour, expression, glasses and build, and the request card says so.

**Keyer** (`PortraitKeyer.key_out(image, {tolerance, shadows, holes})`, any thread): the key colour is the median of
a 4 px border ring (refused, "generate again", when less than 85% of the ring matches), a flood fill takes the
background and its cast shadows, enclosed key-colour gaps of 16 px or more go too, the 2 px edge band — and up to 6
px along pixels still tinted by the key — is un-mixed, and the opaque pixels up to 8 px in are despilled. On library
stickers composited onto green with noise and JPEG artefacts it keeps 0.999 of the coverage and no green fringe.
The token file is `TokenArt.process_image(keyed, "original")` (trimmed, square, at most 512 px, rim kept so the
outline modes work); `portrait.png` is the keyed figure at full size.

**Webcam** (decision D11; `PhotoCameraDialog`): Godot's camera first (`GodotCameraSource`: CameraServer monitoring
on first — it probes every `/dev/video*` —, `set_format` with MJPEG 1280×720 before the feed is activated, the still
read back from the `CameraTexture`; on close every connection goes and monitoring is turned off: left on, Godot
aborted at exit). The ffmpeg driver (`FfmpegCameraSource`) streams JPEG frames from V4L2 on a non-blocking pipe for
the preview; when that stream fails "Take photo" grabs one frame on its own (`grab_still`, the first 15 frames
skipped while the exposure settles). Cameras are listed from sysfs names. "Choose a photo…" reads JPEG, PNG, WebP or
BMP (HEIC is refused with advice) and turns a JPEG upright by its EXIF orientation (phones store portrait shots
sideways, orientation 6 or 8). Every photo is cropped (a webcam frame to its middle square), kept at most 1024
px and re-encoded as JPEG 0.85 — no EXIF or GPS survives. Test runs (`DND_ASSETS_READONLY`), tools (`DND_NO_CAMERA`)
and headless runs never open a real camera: they use a synthetic camera, an ffmpeg `lavfi` test source and fake
device lists. Creating a `CameraTexture` also turns monitoring on, so only the dialog's Godot driver ever makes one.

**From a phone** (decision D11; docs/ARCHITECTURE.md §18.1): with "Players may send a photo for an AI token" on (and a
Gemini API key set: without one the phones do not offer it and the Seats tab says why), the player's own phone shows the
consent screen (both languages, the player's 18+ box), takes the photo with the native
camera (`<input type=file accept=image/* capture=user>`: plain HTTP allows no camera in the page), crops a square and
re-encodes it in the browser (at most 1024 px, JPEG 0.85: no EXIF or location, HEIC becomes JPEG) and sends it in chunks
on its socket. The server decodes it again off the main thread (JPEG or PNG by content, the size checked before decoding:
at most 2048 px a side; upright, at most 1024 px; a decode is never waited for on the main thread) and keeps only the pixels in memory until the DM opens the request card
(`PhonePortraitDialog`, the same `PortraitPanel`): the DM's own 18+ confirmation starts the job (the photo is then stored
as above), every paid call is approved at its price, the chosen token goes to the phone as a draft for Use it / Try
again (another approval) / Withdraw — kept as shown, and taken back when the DM generates again, discards it or removes
the background again —, and the accepted draft is written as below (`PortraitFiles.save_token`). Later the phone's
"Remove my AI token" withdraws the consent at once (the portrait is no longer served) and asks the DM to delete the
token with the same confirmation as "Delete the AI token…".

### Files and records

| Where | What |
|---|---|
| environment `GEMINI_API_KEY` | the key (billing enabled), read per request, never stored or logged |
| environment `GEMINI_BASE_URL` | optional base URL of the image client (tests: the local mock) |
| `user://settings.cfg` `portrait_budget_usd` | the session's spending cap |
| `user://portrait_jobs/<job>/job.json` | `{version: 1, id, created_unix, state ("new", "accepted"), consent, choices, photo, photo_unix, photo_deleted {at, why}, results [{file, model, size, style, estimate_usd, cost_usd, billed, finish_reason, usage, at}], failed_calls […], spent_usd}` — never the key |
| `user://portrait_jobs/<job>/photo.jpg` | the player's photo, owner-only (0600); deleted on accept, discard or withdrawal, after 24 h at the latest (pruned at launcher start and whenever a token panel opens); jobs go after 7 days |
| `user://portrait_jobs/<job>/result_<n>.png\|jpg` | the model's images; deleted on accept |
| `BASE/player_sprites/pc_<slug>_<id4>.png` | the token (git-ignored by `player_sprites/pc_*.png`); written only when `PortraitFiles.problem()` is empty: never in test runs, never into a public checkout without that `.gitignore` rule, never through a `player_sprites` link to another folder |
| `BASE/_characters/<id>/portrait.png` | the keyed figure at full size (the sheet's header shows it) |
| `character.json` | `sprite` = the token (the earlier sprite moves to `sprite_aliases`, so maps showing it still find the character), `portrait` = `{file, token, model, style, cost_usd, created, consent}` (`token`: the AI token's file; model and style of the image chosen; the consent is offered for the next token of the same `player`, never applied by itself, and gets `withdrawn_at` when the player withdraws). Delete: the earlier sprite comes back (or one the DM picks), the AI token's name stays in `sprite_aliases`, `portrait` goes, then the files |

### Public API

| Class | Semantics |
|---|---|
| `GeminiHttp` (Node) | `base_url_from_env(name)`, `has_api_key()`, `refusal(url)` (test runs: only a local address), `list_models()`, `model_supports(id, models, method, what)`, `cancel()`; `_call` / `_json_call` / `_describe_failure` for subclasses |
| `GeminiImageClient` | `generate(model, prompt, images [{mime, data}], size, aspect := "1:1") -> {ok, error, image, mime, text, finish_reason, block_reason, usage, code, billed: no\|maybe\|yes}`; `request_body(…)`, `parse_response(data)`, `validate_model(id, models)`, `generate_timeout_s` (180), `images_required` (true: a call without an input picture is refused; the stand-in maps turn it off) |
| `PortraitCatalog` | `MODELS`, `MODEL_ORDER`, `DEFAULT_MODEL`, `sizes_for`, `estimate_cost_usd(model, size)`, `actual_cost_usd(model, usage)`, `validate_request`, `available(models)`, `label`, `format_usd` |
| `PortraitPrompts` | `build({species, species_name, lineage_name, class, class_name, style, extra})`, `STYLES`, `key_color`, `likeness_limited`, `clean_extra` |
| `PortraitKeyer` | `key_out(image, params) -> {ok, error, image, key, uniform, removed_share, warning}`, `default_params()` |
| `PortraitConsent` | `TEXT` (en, sl), `TEXT_VERSION` (2), `BOTH`, `ATTESTATION`, `record(lang, adult, player := "")`, `is_valid` (not withdrawn), `problem`, `reusable(consent, player)`, `withdrawn(consent)` |
| `PortraitBudget` | static `spent_usd`, `cap_usd`, `calls`, `set_cap`, `allows`, `add`, `text`, `problem`, `reset` |
| `PortraitJobs` | `create`, `save`, `load_job`, `list`, `store_photo`, `delete_photo(why)`, `add_result`, `delete_results`, `discard`, `prune(dir := "", now := -1)`, `dir_override` (tests), `current_dir()` |
| `PortraitPipeline` (Node) | `begin(consent, choices)`, `set_photo(image, square)`, `refresh_models()`, `available_models()`, `save_check` (Callable → reason), `check(req)`, `start(req)` → `generated(result)`, `rekey(params)` → `keyed_changed`, `raw`, `keyed`, `previews` (outline mode → Image), `result_info` (the job's entry of the image under review), `clear_result()`, `token_image()`, `portrait_image()`, `finish_accept()`, `discard(why)` |
| `PhotoCapture` | `normalize(image, square)`, `encode_jpeg`, `load_photo_file` (upright by its EXIF orientation), `exif_orientation(jpeg)`, `apply_orientation(image, o)`, `list_v4l2_devices(sys_root)`, `ffmpeg_still_args`, `ffmpeg_stream_args`, `take_jpegs(buffer)`, `real_devices_allowed()` |
| `CameraSource` and its drivers | `list_devices()` (may await), `open(id)`, `texture()`, `grab()` (awaits the next frame), `close()`; `GodotCameraSource.new(api := CameraServer)`, `FfmpegCameraSource.grab_still(id)`, `input_override`, `fake_devices` |
| `PortraitFiles` (`src/io`) | `token_file_name(id, name, taken)` (never a name in `taken` — `used_names(records)` — or a file on disk), `problem()`, `write_token(file, image)`, `write_portrait(id, image)`, `meta(model, style, cost, consent, token)`, `with_token(rec, file, meta)`, `ai_token_file(rec)`, `ai_tokens(records)`, `fallback_sprite(rec, records)` (the newest earlier sprite still in player_sprites that no other character shows), `without_token(rec, replacement, records) -> {ok, error, record, remove}` (touches no file), `remove_files(paths)`, `rekey_party_row(dir, old, new)` |

UI (`src/ui/portrait`): `PortraitPanel` (the three columns: consent and photo, request, review; `setup(choices,
stored_consent)`, `blocker()`, `attest`, `use_stored_consent`, `open_consent`, `give_consent` (stamps the player),
`withdraw` → `consent_withdrawn`, `open_camera`, `choose_file`, `approve`, `generate` (the status always names the
current reason Generate is off; an older refusal goes when an input changes), `use_token`, `token_image`,
`portrait_meta(token)`, `finish_accept`; an unaccepted job is discarded with the panel), `PortraitReview`,
`PortraitConsentDialog`, `PhotoCameraDialog` (`source_factory` for tests), `PortraitDialog` (an existing character: Save
the token / Delete the AI token…, through `CharacterSync.edit`, docs/ARCHITECTURE.md §17.1), `PortraitDeleteDialog` (the
sprite that comes back, or a pick from player_sprites).

### Tests and tools
`tests/media/test_portrait.gd`: the catalog and prices, the prompt, consent (per player, withdrawn, an earlier text) and
budget, the keyer on simulated stickers (green and magenta keys, shadows, gaps, a busy background refused) and on a library
sticker (coverage, no fringe, TokenArt's rim removal), photo clean-up (1024 px, EXIF and GPS gone, the 8 EXIF orientations
in both byte orders upright, HEIC refused), the fake camera list, ffmpeg on a `lavfi` source (one frame and the stream),
the CameraServer protocol on a stand-in, the client against every mock answer, every pipeline gate (nothing sent while one
is closed), a refusal without a retry, accept / withdraw / prune, the files' names (never a used name), withdrawal after
accept (the sprite that comes back, a copy, the party row moved in config.json) and privacy guards, the A/B tool and a scan
of every written file for the key.
`tests/ui/test_wizard.gd` (+ `wizard_suite.gd`): the wizard and the AI token through the UI (docs/ARCHITECTURE.md §17.1).
`tools/capture/portrait_shots.gd`: screenshots of each wizard step, the consent screen, the webcam (synthetic camera),
the request card and review (mock), the Characters tab and the AI token dialog (no key, a stored consent offered, Delete
after a withdrawal, the pick when there is no earlier token) — `shot …/portrait_shots.gd 1280x720 -- --out=<dir>`.
`tools/portrait_ab/portrait_ab.gd`: the one paid A/B test on your own photo (Pro, Nano Banana 2 and Lite at 1K, about
$0.25): `godot --headless --path . -s res://tools/portrait_ab/portrait_ab.gd -- --photo=<file> --adult
--confirm-usd=0.25 [--species=… --class=… --style=…] [--out=<dir>]`; nothing is sent without both flags; it writes
each model's image and token, `contact_sheet.png` and `summary.json` (time, real cost, flat background, rim) — never
the photo.

---------------------------------------------------------------------------------------------------------------

## 13. AI stand-in maps

A battle map for a campaign encounter from the DM's own description (docs/ARCHITECTURE.md §21 has the flow, the grid and the
files): the encounter's map when it has none, else a variant, or — "Instead of <map>" — its map with the earlier one kept as a
variant (a ready-made campaign's library link stays a link; nothing is written through it). The call is A2's: `GeminiImageClient.generate(model, prompt, images, size, aspect)` with `"store": false`, the key from
the environment per request, `GEMINI_BASE_URL` for the mock, no retry after an answer; `images` is empty, or one JPEG — a photo
of the DM's own sketch (upright by its EXIF orientation, on white when its background is transparent, at most 1536 px,
re-encoded without EXIF or location) or an earlier
picture of the same job to finish. `imageConfig.aspectRatio` is the plan's (`StandInGrid.ASPECTS`, the 10 every image model
accepts), `imageSize` the choice's.

| Choice | Model | Size | Estimate | Notes |
|---|---|---|---|---|
| Draft | `gemini-3.1-flash-lite-image` (Nano Banana 2 Lite) | 1K | $0.03 | the default first call (decision D38) |
| Draft | `gemini-3.1-flash-image` (Nano Banana 2) | 1K | $0.07 | |
| Final | `gemini-3.1-flash-image` | 2K / 4K | $0.10 / $0.15 | 2528 × 1696 / 5056 × 3392 px for 3:2 |
| Final | `gemini-3-pro-image` (Nano Banana Pro) | 2K / 4K | $0.15 / $0.26 | |

The estimate is the prompt (700 tokens), each input picture (1120), the expected thinking and the picture's tokens (Google's
table: Nano Banana 2 1120 / 1680 / 2520 for 1K / 2K / 4K, Pro 1120 / 1120 / 2000), at PortraitCatalog's per-token prices; the
actual cost comes from `usageMetadata`. Gates before every call (`StandInPipeline.check`): the map can be kept (campaigns/
writable), a description, a priced choice in the live model list, a sketch confirmed as the DM's own (a campaign map whose
rights are private is never a layout), the DM's approval of the shown price (stale = refused; cleared after every call and on
every price change), the session budget (`PortraitBudget`, shared with AI tokens) and the key. A refusal arrives as HTTP 200
and may be billed: it is counted and shown, never retried. Unlike the rest of `src/media`, `StandInPipeline` uses the campaign
code (`CampaignStore`, `CampaignScanner`, `StandInMaps` in src/io), as `VeoPipeline`'s rights gate does.

### 13.1 The ready-made campaigns' own maps and tokens

Every encounter of a ready-made campaign gets its own battle map and every creature a token of its own (docs/ARCHITECTURE.md
§22), made once by hand with two tools (`tools/campaign_templates/`; `template_art_run.gd` does the work, `TemplateArt` in
src/campaign builds the inputs). They are the only code that sends the key on its own, and only when run by hand: tests run
them against the mock, and while `DND_ASSETS_READONLY` is set they never write into the shipped templates.

```
encounter: title, its first read-aloud text, terrain, the places its tactics and secrets rely on, its layout features
  + the house style ("top-down orthographic painted battle map, no grid lines, no text or labels, no creatures")
  + the campaign's map_style ─> prompt;   the template grid ─> StandInGrid.plan ─> aspect and cols × rows
  [--sketch: walls black and feature patterns on white, at the 1K size of that aspect, cells where StandInGrid.fit puts them]
 ─> checks (file, at most twice, key, ledger, live model list) ─> ledger: reserve <estimate> ─> generateContent ("store": false)
 ─> ledger: commit <real cost>, print the total ─> GridDetector (a warning for lines of its own) ─> fit to whole squares
 ─> maps/<c.e Title> - <cols>x<rows>.jpg (JPEG 0.88) + its sidecar; the "own_map" entry to paste into template.json
```

| | Map (`generate_map.gd`) | Token (`generate_token.gd`) |
|---|---|---|
| Default | Nano Banana 2 (`gemini-3.1-flash-image`) at 2K: about $0.10 ($0.10 with the sketch) | Nano Banana 2 at 1K: about $0.07 (Lite: $0.03) |
| Picture | the plan's aspect (3:2 for 22 × 15 squares → 23 × 15), cropped to cols × rows square cells from its corner | 1:1, its centred square at 512 px, transparent outside the inscribed circle (anti-aliased rim) |
| Prompt | the brief above; with `--sketch` the diagram's legend ("solid black squares are walls…; diagonal hatching is water") and "do not copy the diagram" | the creature (its label, the stat block's name, size and type), up to three sentences of the adventure naming it (not as the owner of something, "the jaguar's head", nor inside another creature's name), a simple, muted ground behind it, a circle touching the edges with a thin dark rim, flat white outside, no text |
| Output | `data/campaign_templates/<id>/maps/` (+ `.gdignore`) | `…/tokens/<slug>.png` (+ `.gdignore`) |

**The spend ledger** (`--ledger=<program>`; a `.py` runs through python3): `reserve <usd> <label>` must answer `RESERVED
<id>` (exit 0) before anything is sent — anything else (`REFUSED …`, exit 3 past its cap) stops the tool; after the answer
`commit <id> <usd>` records the real cost (`usageMetadata` at PortraitCatalog's prices; $0 when nothing was billed, the
estimate when unknown) and `total` is printed ("Spend ledger: $0.21 spent, $0.00 reserved, cap $10.00"). No ledger, no call.
Labels: `<template>/<c.e Title> map`, `<template>/<c.e Title> <creature> token`.

**At most twice:** an existing picture is made again only with `--again`, and the sidecar counts every call that may have
been billed (a 4xx is not): after two the tool refuses. The sidecar (`<name>.json`) holds the prompt, model, size, cost, the
grid (cols, rows, cell_px, image_px, aspect), whether a sketch went along, whether the picture had grid lines of its own, the
`own_map` entry and every call — never the key; a picture touched up by hand afterwards lists what changed under `retouched`
[{cells?, what}], and keeps the calls of the attempts it was chosen from. TemplateCheck compares its grid with the template's.

**Own walls:** when an encounter's walls are suggested from the library map, the suggester would find other walls on a
painting; the tool's `own_map` entry then carries the cells its sketch drew as `walls.add_rects`, and TemplateCheck requires
them. `--dry-run` sends nothing and needs no key or ledger: it writes `<name>.prompt.txt` (and `<name>.layout.png`) into
`--out` and prints the entry.
