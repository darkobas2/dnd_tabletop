# D&D Interactive Tabletop

A D&D 5e virtual tabletop in **Godot 4.7 GDScript**, in `v2_godot/` (the old Python V1 was removed). The DM's laptop
runs the 2D/3D table; players join on phones through the web app in `v2_godot/web/play/`.

## Where things are
- `v2_godot/src/core/`: game state and rules (Session autoload, EncounterState, rules/ for SRD characters).
- `v2_godot/src/io/`: ConfigManager is the only writer of `config.json`.
- `v2_godot/src/tabletop/` (2D), `src/tabletop_3d/` (3D), `src/net/` (phones), `src/ui/` (launcher, HUD, dialogs).
- `v2_godot/docs/ARCHITECTURE.md`: the public API and data rules; keep it in step with code changes.
- Data at the repo root: `map_library/`, `campaigns/`, `_characters/`, `player_sprites/`, `monster_tokens/`.

## Conventions
- Warnings are errors. A new `class_name` needs `godot --headless --path v2_godot --import`.
- Tests: `v2_godot/tests/run_tests.sh [filter]`, or one script with
  `godot --headless --path v2_godot -s res://tests/<file>.gd`. Tests write only their sandbox.
- The `Session` autoload does not exist in headless `-s` scripts: core code reaches it through static accessors.
- `config.json` files keep the shared legacy format (walls lists, creatures, maps entries); saves are merges.
- Never commit `map_library/` config changes or `map_library/Generated/`: that is the DM's play data.

## Subagents
- **graphic-designer**: UI/UX, art direction, styling.
