# D&D Interactive Tabletop

A real-time virtual tabletop for D&D 5e: 2D map viewer with combat panels, an
interactive web player view, automated map/token scanning, and a Veo 3 prompt
builder for generating animated battlemaps.

## Setup

Python 3.8+ recommended.

```bash
pip install PySide6 watchdog pillow websockets
# Optional: ffmpeg on PATH enables video poster extraction and FHD upscaling
python main.py
```

## Folder layout

```
DND/
├── main.py                      # Entry point
├── launcher.py                  # Adventure/map/token/party picker
├── scanner.py                   # Filesystem scanner + watchdog
├── core/                        # Pure game logic (dice, initiative, conditions)
├── ui/widgets/                  # Combat panels, character sheet, Veo dialog
├── viewer/                      # 2D map viewer + token, effect, video items
├── net/server.py                # HTTP + WebSocket player view
├── player_sprites/              # Shared player character PNGs
├── map_library/                 # Categorized map library (subfolder = category)
│   ├── Tavern/foo.jpg           # Static maps
│   ├── Forest/bar.mp4           # Animated maps (Veo, AI, etc.)
│   └── _prompts/                # Saved Veo prompt text files
└── <Encounter_Name>/            # Per-encounter folder
    ├── config.json              # Maps, tokens, creatures, effects, walls
    ├── *map*.jpg                # Map images
    └── *token*.png              # Token images
```

## What it does

### Map handling
- Automated scanning of encounter folders and `map_library/`. Files containing
  `WxH` in the name (e.g. `Tavern - 22x16.jpg`) are detected as maps; PNG
  files without map keywords are treated as tokens.
- Static images (jpg/png) and animated videos (mp4/webm) are both supported
  as battlemaps. Video maps loop muted on the DM screen and in player browsers.
- Process-wide pixmap cache and async ffmpeg poster extraction so the Map
  Library grid loads instantly and upgrades thumbnails as they're generated.

### Combat
- Dice engine parses `2d6+3`, `1d20adv`, `4d6kh3`, plus modifiers.
- Initiative tracker rolls, sorts, advances/rewinds turns, skips dead.
- Active creature is highlighted in green on the initiative panel, on the DM
  map (green ring + name), and on the player view (pulsing green ring).
- Conditions (5e standard) with colored icons, HP bars, temp HP, death saves.
- Combat log: timestamped, filterable by event type.
- Creature editor dialog for full stat-block editing.

### Tokens
- Drag tokens freely — the grid cell containing the token center is recorded
  as `creature.position`, but the visual position is wherever you drop. Useful
  for showing tokens behind cover, mid-stride, packed into one cell, etc.
- Hold a token (left-press): a green overlay shows every cell it can reach
  this turn, using D&D 5e variant diagonal cost (every other diagonal = 2).
- While dragging, the token cannot leave its reachable range — drops outside
  snap to the nearest valid cell.
- Walls (paint mode `View → Paint Walls` or `W`): click cells to mark them
  impassable. Reachability is computed via Dijkstra around them.
- Right-click for damage/heal/conditions/visibility menu.

### Player view (web)
- Players open `http://<your-lan-ip>:8080` on a phone/tablet/laptop.
- Renders the current map (static image or live-decoded video) via HTML5
  canvas, with tokens, conditions, HP bars for player characters.
- Players can drag their own tokens; the server relays to the DM.
- Initiative panel side-overlay with active-creature highlight.
- Settings popup (gear icon): toggle name labels, toggle initiative display.

### Animated maps (Veo 3)
- **Map Library → Veo Prompt Builder** opens a form: pick scene type, time
  of day, weather, art style, animated elements (flickering torches, drifting
  fog, rippling water, etc.) and grid dimensions.
- Generates a bracketed-section prompt tuned for Veo 3 — locked nadir camera,
  no characters, no AI-drawn grid, seamless loop, ambient motion only.
- **Import generated video** copies the resulting mp4 into `map_library/`
  with the prompt saved next to it as `.prompt.txt`, optionally re-encoding
  to FHD (1920×1080, lanczos) via ffmpeg.
- **Upscale existing video** runs the same FHD re-encode on any file.

## Controls

| Action                      | Input                              |
|-----------------------------|------------------------------------|
| Toggle grid                 | `G`                                |
| Toggle wall paint mode      | `W` (or View menu)                 |
| Zoom in/out                 | Mouse wheel, `+` / `-`             |
| Reset zoom                  | `0` or `Home`                      |
| Fullscreen                  | `F`                                |
| Exit to launcher            | `Esc`                              |
| Move token                  | Left-click drag (shows movement range) |
| Token context menu          | Right-click token                  |
| Add creature / place effect | Right-click empty map space        |

## Tech stack

- **GUI:** PySide6 (Qt 6), Qt Multimedia for video maps
- **Player view:** stdlib HTTPServer + `websockets`, HTML5 canvas client
- **Images:** Pillow, process-wide QPixmap cache
- **File monitoring:** watchdog
- **Video:** Qt Multimedia (bundles ffmpeg); optional system ffmpeg for
  poster extraction and FHD upscaling

## Config schema

Each encounter's `config.json` holds: `maps` (grid dimensions & scale),
`tokens` (counts/sizes/stats), `creatures` (serialized `CreatureState`),
`effects` (placed AoEs), `walls` (list of `[gx, gy]` blocked cells).
`map_library/config.json` mirrors the `maps` section across categories.

`core/` modules are pure Python with JSON serialization — they have no Qt
imports, so they're testable and reusable.

## Status

Single-DM-multiple-players workflow is solid. Known gaps:
- No fog of war painting
- No measurement ruler or visible distance indicator
- Wall painting is manual (no automatic obstacle detection from the map image)
- AoE templates exist but no rotation handle while placing
