# D&D Interactive Tabletop

A virtual tabletop for D&D 5e, built in Godot 4.7 (`v2_godot/`). The DM runs it on a laptop; players join from
their phones.

- **2D and 3D tables** for the same map: grid, walls, movement range by path, AoE templates, standee miniatures.
- **Combat:** dice, initiative, HP and conditions, the action economy per turn, a combat log.
- **Characters** on the SRD 5.1 / 5.2.1 rules: sheets, leveling, spells and slots, rests, AI portraits.
- **Phones** (`http://<laptop-ip>:8080`): each player sees their character, moves their token, attacks and casts.
- **Campaigns:** imported or ready-made adventures, progress, sessions and handouts.
- **Maps:** the map library, generated dungeons and caves, Blender-rendered levels, AI stand-in maps, Veo video maps.

## Run

```bash
godot --path v2_godot                 # the launcher
v2_godot/tests/run_tests.sh [filter]  # the tests (headless)
```

Blender battle maps of generated levels: `v2_godot/tools/render/render_level.sh <seed> [--cave]`.

## Folders

```
v2_godot/          the app (src/, tests/, web/ for the phone app, tools/, docs/)
map_library/       maps by category, each folder with its config.json
campaigns/         campaign folders (private, not in git)
_characters/       the character store (private)
player_sprites/    player tokens
monster_tokens/    monster tokens; summon_tokens/ for summons
_figures*/ _depth/ _render_assets/ _token_originals/   generated locally, not in git
```

See `v2_godot/docs/ARCHITECTURE.md` for the code and `v2_godot/docs/ROADMAP.md` for the plan.
