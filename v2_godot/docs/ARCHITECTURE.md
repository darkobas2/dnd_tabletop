# V2 core architecture — public API

The exact API of `src/core/` and `src/io/`, plus how the scenes use it (§14). Everything here is
pure logic (RefCounted) except the `Session` autoload.

```
Session (autoload Node)            src/core/session.gd
 └─ encounter: EncounterState      src/core/encounter_state.gd   <- the ONLY live game state
     ├─ creatures: Array[CreatureState]   creature_state.gd
     ├─ effects:   Array[MapEffect]       map_effect.gd
     ├─ walls:     Dictionary{Vector2i: true}   (the open map's)
     ├─ initiative: InitiativeTracker     initiative_tracker.gd
     ├─ log:        CombatLog             combat_log.gd
     └─ geometry:   GridGeometry          grid_geometry.gd
TabletopPathfinder (pathfinder.gd)  DiceRoller (dice.gd)  ConditionCatalog (conditions.gd)
NameUtils (name_utils.gd)  RosterMerge (roster_merge.gd)  Coerce (coerce.gd)
ConfigManager (src/io/config_manager.gd)  JsonCodec (src/io/json_codec.gd)  SafeFiles (src/io/safe_files.gd, §13.4)
RecoveryStore (src/io/recovery_store.gd)  SaveFailureDialog (src/ui/dialogs/save_failure_dialog.gd)
RulesDB  Spellcasting  CharacterModel  LevelUpPlan  LevelUp  RestRules  Advancement  CharacterBuilder  CharacterCreation  SpellMath   src/core/rules/ (§16)
MonsterIndex  MonsterFields  MonsterTokens   src/core/rules/ (§16 monsters)
CharacterStore  PortraitFiles (src/io/)  CharacterRecord  CharacterLink  CharacterSync  CharacterEdits  PartyRest (src/core/)   characters (§17)
SpellTracker  SaveRolls (src/core/)   spells at the table (§17.2)
SeatRegistry  PlayerHub  PlayerProjection  PlayerActions  TokenBucket  JoinCards  PlayerAppFiles (src/net/)   phones (§18)
PlayerDesk  PlayerEdits  PlayerPolicy  PlayerLobby  PhonePortraits  PlayerRequests (src/net/)   phone actions (§18.1)
PlayerSpells  PlayerLevelUp  PlayerProposals (src/net/)  LevelUpSummary  ProposalLayer  ProposalGhosts3D   phone spells (§18.2)
CampaignStore  CampaignScanner  CampaignImport (src/io/)  CampaignRun  CampaignSummary  CampaignReadiness (src/core/)   campaigns (§19)
CampaignCalendar  CampaignLoot  CampaignJournal  CampaignSessions (src/core/)  CampaignTracker  SessionFile  CampaignHandouts
PlayerMaps (src/io/)  PlayerHandouts (src/net/)  SessionAttendance (src/ui/campaign/)   progress, sessions, handouts, player versions (§20)
StandInCatalog  StandInGrid  StandInPrompts  StandInJobs  StandInPipeline (src/media/standin/)  StandInMaps (src/io/)   AI stand-in maps (§21)
CampaignTemplate  TemplateCheck  TemplateBalance  TemplateInstaller  TemplatePregens  TemplateArt  GenericToken  EncounterBalance (src/campaign/)   ready-made campaigns (§22)
```

## 0. Rules every caller must follow

1. **One source of truth.** Read state from `Session.encounter`; never keep private copies of
   creature lists. React to its signals.
2. **Mutate through `EncounterState` methods** (`damage`, `move_creature`, `update_creature`,
   `update_effect`, `paint_walls`, ...). They validate, log with V1 texts, emit signals and
   trigger the autosave. `CreatureState` mutators (`apply_damage`, `add_condition`, `move_to`, ...)
   also emit `changed` (autosave) but do not log. **Never assign fields directly** on live objects
   (`c.hp = 3`, `c.conditions.append(...)`, `e.radius = 5`): nothing is emitted or saved.
3. **Coordinates.** Grid cells are `Vector2i(col, row)`. A creature's `position` is the
   **top-left cell of its N×N footprint** (`get_footprint()`). World space = map pixels with the
   map's top-left at (0,0); convert with `Session.encounter.geometry`. Distances are integer
   **feet** (5 ft per cell). Effects use continuous cell coordinates (see §7).
4. **Loading never marks dirty**: opening a map can never rewrite its config. Only mutations
   (including the launcher roster merge) schedule a save.
5. **config.json is shared with V1** (both apps may run at once). Only ConfigManager writes it:
   atomic through a unique temp file, Python-`json.dump(indent=4)` byte format, every unknown key
   preserved, corrupt files never overwritten, and every save is a MERGE keyed by id (§13.1): V1's
   concurrent additions/edits survive a V2 save and appear live in V2 (§1 external poll).
   Launching never deletes saved creatures (§14.5 "Launch semantics").
6. `@warning_ignore("shadowed_global_identifier")` is used for `EncounterState.log`.
7. **`-s` scripts are compiled BEFORE autoload globals exist.** A test/tool script run with `-s`
   can neither use the identifier `Session` (use `root.get_node("Session")`) nor reference, even
   in a type hint, any class whose script uses it — TabletopController, TabletopHUD, CombatDock
   and its panels, Tabletop3DController, LauncherUI: compiling them that early fails and breaks
   them for the whole run. Put such code in a script loaded at runtime (tests:
   `await run_suite("res://tests/suites/x_suite.gd")`; tools: see `tools/capture/capture.gd`).

## 1. `Session` (autoload, `res://src/core/session.gd`)

| Member | Type | Meaning |
|---|---|---|
| `encounter` | `EncounterState` | open encounter; `null` in the launcher |
| `map_path` | `String` | absolute path of the open map (`""` in the launcher) |
| `adventure_dir` | `String` | absolute adventure folder (holds maps/tokens/player_sprites) |
| `adventure_load_error` | `String` | non-empty when the adventure config could not be read at launch (grid fell back to the file name, per-map settings unavailable; the 2D scene toasts it) |
| `settings` | `ConfigFile` | `user://settings.cfg`, section `"settings"` |
| `settings_path` | `String` | file behind `settings` (tests redirect it) |
| `last_error` | `String` | last load/save error text |
| `last_backup` | `String` | rolling backup (`config.json.bak-<unix>`) written by the last destructive launch (`""` if none was needed) |
| `last_recovery_path` | `String` | emergency copy written by the last failed exit (`""` if none) |
| `characters` | `CharacterSync` | the open encounter's player creatures linked to their characters (§17) |
| `spells` | `SpellTracker` | spells at the open table: casts, Concentration, durations, emanations (§17.2); attached after `characters`, detached before it |
| `history` | `TableHistory` | undo and redo of everything on the open table (§2a); attached last, detached first |
| `APP_TITLE` | `const String` | the window and launcher title ("Interactive Tabletop"); `config/name` stays, it names the `user://` folder |

Settings keys (`DEFAULT_SETTINGS`): `diagonal_rule` ("5-10-5" \| "5"), `corner_rule`
("both" \| "any"), `player_view_port` (8080), `names_visible` (true), `living_map_default` (false),
`vision_radius_ft` (60), `grid_autodetect` (true: run `GridDetector` on maps without a saved calibration),
`names_3d_smart` (true: on the 3D table a crowded standee shows its name only when selected, hovered or on its
turn), `last_map_path`, `last_category`. Unknown keys are allowed. `TokenDisplay` adds `token_outline`
("thin_black" \| "none" \| "original") and `mini_size_3d` (percent, 70-130, default 100). `PlayerView` adds
`player_view_autostart`, `player_view_living` and `player_view_extra_hosts` (comma-separated host names browsers
may use besides this computer's addresses, `localhost` and `<hostname>[.local]`; any other Host gets 403).

| Method | Semantics |
|---|---|
| `start_encounter(map_path: String, dims: Vector2i, roster_rows: Array = [], party_rows: Array = [], keep_unlisted := true) -> Error` | Closes any open encounter (flushing it; a failed flush writes a recovery copy). RE-READS `dirname(map)/config.json` now (silent; not the launcher's earlier snapshot) with this map's walls (§2 "Per-map walls"). Party rows whose sprite is a character's are completed from the character (`CharacterSync.party_rows`: it reuses the character's creature whatever its token), and after the merge every player creature that is a character is linked and gets the character's fields, V1 sheet mirror and carried-over state (`CharacterSync.attach`, §17; a mutation: logged, saved). `dims` = grid cols×rows (`Vector2i.ZERO` → resolved from the adventure config / filename, `GridGeometry.resolve_dims`: the adventure `maps[file]` override wins over the file name, V1 semantics). Applies `EncounterState.merge_roster(saved, rows, party, keep_unlisted)` (§9) when rows are given **or** `keep_unlisted == false`, and schedules a save when the result differs. `keep_unlisted = true` (default, LAUNCH SEMANTICS §14.5): rows only ADD or REUSE, every saved creature is kept, no rows = open as-is. `false` ("complete roster"): saved creatures no row lists are dropped — a rolling backup `config.json.bak-<unix>` (last 5) is written first and the launch is refused (error returned, nothing opened) when that backup fails; the removal is logged (`creature`: `Launch: removed N saved creatures (names)`). Restores combat state + log. Stores `dims` in adventure `maps[file]` (`{w,h}` + `scale 1.0`, `scan_data {}` for new entries) when different. Remembers `last_map_path`/`last_category`. Sets `encounter.geometry = GridGeometry.placeholder(dims)`. Emits `encounter_started(enc)`. Returns `ERR_FILE_CORRUPT` (and emits `load_failed`) when config.json is unreadable or has a wrong-shaped V1 key: the encounter still opens (empty / partial) but is never saved. |
| `start_fresh_encounter(map_path, dims, roster_rows := [], party_rows := []) -> Error` | DESTRUCTIVE launch for the launcher's confirmed "Start fresh": removes every saved creature of the folder and creates the rows as brand-new creatures (full HP, no conditions, default positions); effects, walls and all other keys stay. Rolling backup first (refused without it), logged as `Start fresh: removed N saved creatures (names)`, pending for the autosave. `last_backup` holds the backup path. Refused (`ERR_FILE_CORRUPT`, opened read-only, no removal) when the config cannot be read. |
| `set_map_pixel_size(px: Vector2)` | Call once the image/video native size is known: resolves the grid **calibration** (§8a) — the saved `maps[file].scan_data.v2_grid` > the cached detection > V1's grid now plus `GridDetector` on the worker pool (a second `geometry_changed` when it finds a printed grid; skipped when the `grid_autodetect` setting is off) — and sets `encounter.geometry` → `geometry_changed`, `calibration_changed`. No-op when the calibration already refers to that size (2D and 3D both call it). |
| `calibration: Dictionary`, `get_grid_calibration()`, `is_calibrating()` | The open map's calibration (MapCalibration keys + `pending` while the detector runs, `flagged` when the saved WxH is ignored); `{}` until the size is known. Signal `calibration_changed(cal)`. |
| `calibrate_grid(fields: Dictionary, persist := false) -> Error` | An explicit grid (`{cell_px, origin, cols, rows, source?, confidence?}`, source "dm" by default) applied now; `persist` also saves it. `ERR_INVALID_PARAMETER` for nonsense. |
| `save_grid_calibration() -> Error` | Writes the current calibration as `maps[file].scan_data.v2_grid` and `w/h = cols/rows` (V1 keeps reading its grid); `encounter.dims` follows. Nothing is written before the DM confirms (launcher "Save calibration", the 2D tool's "Apply & save"). |
| `reset_grid_calibration() -> Error` | Forgets the saved calibration of the open map (`MapCalibration.clear_saved`: `v2_grid` removed, `w/h` back to the file name or V1's 20 columns), then resolves the grid again as `set_map_pixel_size` does (cached detection, else V1's grid now and the detector on the worker pool). |
| `resume_last_encounter() -> Error` | Re-opens `last_map_path` as saved (no roster), e.g. when a tabletop scene is started directly from the editor; `ERR_DOES_NOT_EXIST` when there is none (the scenes then go back to the launcher). |
| `end_encounter(discard := false) -> Error` | Flushes, disconnects, `encounter = null`, emits `encounter_ended`, returns OK. When the flush FAILS the encounter STAYS OPEN, an emergency copy is written (`write_recovery_copy`) and the error is returned — the scene shows `SaveFailureDialog` (Retry / Save a copy… / Discard). A character file that could not be written also keeps it open (`ERR_FILE_CANT_WRITE`, `last_error` names the file; no emergency copy: the map was saved, and its next launch gives the character the map's values, §17). `discard = true` closes without saving (the user's explicit decision). |
| `flush_save() -> Error` | Writes the linked characters' live state first (`CharacterSync.flush`, §17; failures: `character_sync_failed`), then pending changes (OK when nothing pending): `ConfigManager.save_encounter` (a merge, §13.1). On success `saved` (+ `external_change_merged` when V1 changes were pulled in). On success the recovery copies this session wrote for the folder are removed (their content is in the file now). On failure the encounter stays dirty, `save_failed(error)` is emitted once per failure streak (or when the text changes), and a retry is scheduled with backoff (2 s, 4 s … 30 s; any new change retries after 1 s). `ERR_BUSY` = the file looked mid-write (transient), `ERR_FILE_CANT_WRITE` = read-only file/folder, `ERR_INVALID_DATA` = wrong-shaped V1 key in the file, `ERR_FILE_CORRUPT` = opened read-only / protected file. |
| `is_dirty() -> bool`, `get_fail_streak() -> int` | Changes waiting for the autosave; consecutive failed saves (0 after a success). |
| `check_external_now() -> Dictionary` | Runs the external-change check immediately (what the 2 s poll does): pulls another program's changes into the live encounter and returns the counts (`{}` when unchanged). |
| `write_recovery_copy() -> String` | Emergency copy of the open encounter (full state on top of the last known file content) to `user://recovery/<md5(folder)>-<unix>.json` (last 10 per folder, `RecoveryStore`); path or `""`. Emits `recovery_written(path)`. Called automatically by every failed exit. |
| `save_copy(path) -> Error` | Writes the open encounter's full config to any path ("Save a copy…"). |
| `restore_recovery(recovery_path, folder) -> Error` | Writes a recovery file back to `folder/config.json` (current file backed up first as `config.json.bak-<unix>`, a corrupt-file protection is lifted for this explicit action) and removes the recovery file. |
| `make_pathfinder(creature_id) -> TabletopPathfinder` | `encounter.make_pathfinder()` with the settings' diagonal and corner rules. |
| `pending_character_edits() -> Array[Dictionary]` | the classic app's (V1's) edits of characters on the open map waiting for the DM: `[{character_id, creature_id, name, sprite, changes}]` (`CharacterLink.changes` entries; `CharacterLink.describe` makes a line of each). The launcher asks before the table opens (`CharacterEditsDialog`). |
| `resolve_character_edits(apply: bool, character_id := "") -> Error` | `apply`: the map's values go into the characters; otherwise the characters' values replace them on the map ("" = every pending character). Undecided edits stay on the map and are asked again at the next launch. |
| `resolve_character_choices(take: Dictionary) -> Error` | The answers line by line (`CharacterEditsDialog`): `{character id: {key: true (the map's value goes into the character) \| false (the character's value replaces it on the map)}}`; unanswered lines stay pending. config.json is backed up before any `false`, the character file before any `true`. |
| `goto_launcher() -> Error` | `end_encounter()` then change scene to `res://scenes/launcher.tscn`. When the save fails NOTHING changes: the error is returned (a recovery copy exists) and the scene shows the dialog. |
| `goto_tabletop_2d() / goto_tabletop_3d() -> Error` | `flush_save()` then change scene (`tabletop.tscn` / `tabletop_3d.tscn`); the encounter stays open (a failed flush just stays dirty). |
| `request_quit()` | Window close (`NOTIFICATION_WM_CLOSE_REQUEST`; `auto_accept_quit` is false): flushes and quits. On failure a recovery copy is written and `quit_blocked(error)` is emitted for the scene's dialog (Retry = `request_quit()` again, Discard = `discard_and_quit()`); a character file that could not be written blocks the same way (no recovery copy); with no listener the app quits anyway. |
| `discard_and_quit()` | Drops the unsaved changes (after confirmation) and quits. |
| `get_setting(key, default = null) -> Variant` / `set_setting(key, value)` | `default == null` → `DEFAULT_SETTINGS[key]`. `set_setting` saves immediately. |
| `load_settings(path := "user://settings.cfg")` | (Re)load settings from a file (tests). |
| `get_diagonal_rule() -> TabletopPathfinder.DiagonalRule`, `get_corner_rule() -> TabletopPathfinder.CornerRule` | From settings. |
| `get_map_settings() -> Dictionary` | Copy of adventure `maps[file]` of the open map (w, h, scale, scan_data, living, ...). |
| `set_map_setting(key, value) -> Error` | Sets `maps[file][key]` (null removes). New entries get the current w/h (+scale 1.0, scan_data {}). Use for per-map V2 data, e.g. `Session.set_map_setting("living", {...})`. |

Signals: `encounter_started(enc: EncounterState)`, `encounter_ended()`, `save_failed(error: String)`
(once per failure streak), `saved()`, `load_failed(error: String)`, `character_sync_failed(error: String)` (a
character file could not be written; once per failure streak, the HUD toasts it),
`external_change_merged(summary: Dictionary)` (counts `creatures_added/changed/removed`,
`effects_*`, `walls_changed` pulled from a file another program wrote), `recovery_written(path)`,
`quit_blocked(error)` (window close refused because the save failed; see `request_quit`).

Autosave: `encounter.changed` → 1.0 s one-shot debounce (restarted on every change) AND a 3.0 s
maximum-latency timer started by the first unsaved change (never restarted) → whichever fires first
calls `flush_save()`, so a steady stream of changes is still saved at least every 3 s.
Flushes also happen on every `goto_*`, on `SceneTree.scene_changed`, on
`NOTIFICATION_WM_CLOSE_REQUEST` (synchronous, before the app quits) and in `_exit_tree` (a failed
final flush writes a recovery copy). A terminal SIGTERM/SIGINT/SIGKILL cannot be caught from
GDScript: it loses at most the last ≤ 1 s (≤ 3 s under continuous edits).

UI scale: the layout is designed for 1600×900 (`canvas_items` stretch). Larger windows scale it up as
Godot does; smaller ones get `content_scale_factor = 1 / stretch` so text never renders below 1:1 (the
top bar folds into its ⋯ menu instead). Headless runs keep the plain 1600×900 canvas.

External-change poll: every 2 s, only while not dirty, `ConfigManager.check_external(encounter)`
compares the file's MD5 with the last load/save; when another program (V1) wrote it, untouched
creatures/effects/walls (the open map's, §2 "Per-map walls") are pulled into the live encounter (view signals fire, nothing is marked
dirty, an `info` log line "config.json changed by another program — merged …" is added) and
`external_change_merged` is emitted. A file that looks mid-write is skipped until the next tick. A file that lost
data the encounter holds (V1's launcher rewrites `map_library/config.json` whenever it launches any map_library map,
§2 "Per-map walls") marks the Session dirty instead: the autosave writes it back.

Launch flow (current launcher, `src/ui/launcher.gd`; semantics in §14.5):
```gdscript
var dims := scanner.resolve_dims(file_name, preview_texture_size)   # AssetScanner -> GridGeometry.resolve_dims
Session.start_encounter(map_path, dims, roster_rows, [], true)       # rows only add/reuse (§9)
Session.goto_tabletop_2d()                                           # or goto_tabletop_3d()
# the tabletop, once the map/video size is known:
Session.set_map_pixel_size(map_px)
# the confirmed "Start fresh (remove N saved creatures)…" button:
Session.start_fresh_encounter(map_path, dims, roster_rows, [])       # backup first, rows as new creatures
```

## 2. `EncounterState` (`class_name EncounterState extends RefCounted`)

Members: `folder` (abs dir of config.json), `map_path`, `map_file` (picks the walls; set before loading —
`ConfigManager.load_encounter(folder, map_file)` does, also `mirror_walls`, see "Per-map walls"), `dims: Vector2i`,
`geometry: GridGeometry`, `creatures: Array[CreatureState]` (file order), `effects: Array[MapEffect]`,
`walls: Dictionary{Vector2i: true}` (the open map's walls, see "Per-map walls" below; mutated in place, safe to
hold), `initiative: InitiativeTracker`,
`log: CombatLog`, `raw_config: Dictionary` (last file contents / last pull), `load_error: String`
(unreadable file OR a wrong-shaped V1 key such as `"creatures"` not being a list: read-only),
`file_state: {size, mtime, md5}` of config.json at the last load/save (ConfigManager maintains it).

Signals: `creature_added(c)`, `creature_removed(c)`, `creature_changed(c, what: StringName)`
(what ∈ &"hp", &"conditions", &"position", &"visibility", &"initiative", &"stats"),
`effect_added(e)`, `effect_removed(e)`, `effect_changed(e)`, `walls_changed()`,
`combat_changed()` (order, turn, round, in-combat, membership, initiative values — NOT plain
condition changes: listen to `creature_changed(&"conditions")` for those), `log_added(entry)`,
`changed()` (autosave trigger), `geometry_changed(geo)`, `concentration_check(c, dc, damage)` (a concentrating
creature took damage and kept the condition; the Session's SpellTracker answers it, §17.2).
`concentration_dc_rule: Callable` — optional `(creature, damage) -> int`, the save DC under the creature's rules (the
SpellTracker sets it: 2024 caps it at 30); unset: `max(10, damage / 2)`.
**Exactly once:** every public mutation emits `changed` exactly once and `combat_changed` at most
once, after all of its `creature_changed`/`log_added` signals (a batch counter coalesces them);
`CreatureState` mutators called directly on a live creature emit once per changed group.

### Change journal (since the last load/save)
Every mutation is journaled: creature and effect ids `added` / `removed` / `modified`, wall cells
added / removed, `combat` (order, turn, membership) and `log` touched; `restore` = the file lost data the
encounter holds (see `apply_external`). `journal() -> Dictionary`
(copy: `{creatures: {added, removed, modified}, effects: {...}, walls: {added, removed}, combat,
log, restore}`), `has_pending_changes()`, `clear_journal()` (ConfigManager calls it after a successful
load/save). Adding then removing a creature leaves no trace; loading clears the journal, except
that a creature whose file id was missing or duplicated gets a fresh uuid, an `info` log line and
an `added` entry so it is written back.
- `merge_into_config(base: Dictionary) -> Dictionary` — `base` (the file's CURRENT content, shallow
  copy) with only the journaled changes applied: modified entities replace the file's version in
  place, added ones are appended, removed ones are dropped; every other creature/effect keeps the
  file's version and position, walls are merged cell by cell into the map's `walls_by_map` entry
  (below), `combat` / `combat_log` are replaced only when V2 touched them. A key the file does not
  hold as a list is written in full from memory (so a V1 launcher rewrite that dropped `creatures`
  never loses V2's creatures). Id-less or duplicate-id file entries are represented by their adopted
  live copies; non-dict junk is kept verbatim. Used by `ConfigManager.save_encounter` (§13.1).
- `apply_external(base) -> Dictionary` — pulls another program's changes for every entity V2 did
  NOT touch: new creatures/effects appear (`creature_added`/`effect_added`), edited ones are updated
  in place (`creature_changed`/`effect_changed`), ones missing from the file disappear
  (`creature_removed`/`effect_removed`), wall cells follow the map's walls in the file (its entry,
  else what it inherits; `walls_changed`), combat state is restored when V2 left it alone.
  Nothing is journaled, `changed` is not emitted — except when the file lost data the encounter holds (a
  rewrite by V1's launcher, "Per-map walls"): a `restore` is journaled and `changed` schedules the save that
  writes it back. Returns the counts. `note_external_merge(counts)` adds the info log line (not journaled either).
- `static shape_error(cfg, file := "") -> String` — `""` or the first V1 key that is not a list (also
  `walls_by_map` not an object, or `file`'s entry in it not a list);
  `static wall_cell(entry) -> Variant` — V1 wall rule (`[x, y]`, coordinates truncated toward
  zero like Python's `int()`, anything else → null).

### Per-map walls (`WALLS_BY_MAP` = `"walls_by_map"`)
V1 keeps one folder-wide `walls` list per map directory, so every map of a folder shared it. V2 keeps each map's
walls in a top-level object of the map-dir config, `"walls_by_map": {"<map file name>": [[gx, gy], ...]}` (sorted
like V1's list). V1 (removed 2026-10-14) kept unknown keys on its saves and its own `walls`; V2 only reads that list:
- **Load:** the map's entry when present — an explicit `[]` means "no walls on this map" — else its copy (below),
  else, for an animated version of a map (`<stem> (animated).mp4` / `(animated N)`, the Animate dialog's names,
  `EncounterState.animated_stem`), the entry or copy of its image `<stem>.<ext>` in the same folder, else V1's
  `walls`. The last two are inherited: the map shows their later edits (also through the poll).
- **First stroke:** a map still showing an inherited list gets its own entry, seeded from that list (as the
  file holds it now) plus the stroke; from then on later edits of that list no longer show on it. A stroke
  erased again before the save nets out: the map keeps inheriting.
- **Saves** write only `walls_by_map[map_file]` (other maps' entries verbatim, V1's `walls` byte-identical); a
  save without wall strokes writes no entry.
- **V1's launcher** rewrites the config.json of every folder it lists — `map_library/config.json`, which is the
  map-dir config of the maps lying directly in map_library (e.g. "Living Depths Pt.1 - 61x36.jpg"), and each
  classic encounter folder's — on every launch from that folder and every edit of its grid or rows, keeping only
  `maps` (`{w, h, scale, scan_data}` each), `tokens`, `player_sprites` and `creatures`: `walls_by_map`, `walls`,
  `effects`, `combat` and `combat_log` are dropped every time (the folders inside map_library have their own
  config.json, which it never writes). So for such maps (`mirror_walls`, set by `ConfigManager.load_encounter` from
  `ConfigManager.launcher_rewrites`) the map's own walls are also kept in `maps[file].scan_data.v2_walls`
  (`WALLS_COPY`, written with the entry when `maps[file]` exists; the rewrite passes `scan_data` through): maps that
  are not open keep their walls. Their effects, combat state and log survive it only while V2 has one of them open.
- **Restore:** when the poll or a save finds the file lost data the open encounter holds — the map's own walls, V1's
  `walls` it shows, or `creatures` / `effects` / `combat` / `combat_log` the last read had — the encounter journals a
  `restore` and emits `changed`: the autosave writes it back within ~1 s with no other edit (the map's entry and
  copy, or V1's list for a map that inherits it, which keeps inheriting).
- Recovery copies / "Save a copy…" (`to_config`) carry the map's entry (and copy) when it has one or its walls
  differ from the inherited list. An encounter read without a map file (the launcher's roster read) uses `walls`.

### Mutations (all log + emit + `changed`)
| Method | Returns | Log (type: text) |
|---|---|---|
| `add_creature(c, log_it := true)` | bool | creature: `{name} added` — or summon: `{summoner} summoned {name}` when `c.summoned_by` is a known id. Duplicate ids get a fresh uuid. Joins the initiative (bottom if un-rolled). |
| `remove_creature(id)` | bool | creature: `{name} removed`; if it was the active combatant the turn passes to the next (turn log). An ally's removal and `{name} has died!` lines carry `ally: true` in their data. |
| `get_creature(id) -> CreatureState` | | — |
| `move_creature(id, cell: Vector2i, source := &"dm")` | bool | movement: `{name} moves to ({x}, {y})` (+ ` (player view)` when source == &"player"). Refused (false) if the footprint leaves the grid or the cell is unchanged. No wall/range check (callers use the pathfinder). |
| `damage(id, amount: int, is_crit := false)` | CreatureState.apply_damage() result, `{}` if invalid | damage: `{name} takes {n} damage ({hp}/{max} HP)` (V1: n = full amount); then as applicable death: `{name} fails a death save ({f}/3)`, death: `{name} has died!`, condition: `{name} gained Unconscious` / `lost Stable` / `lost Concentrating`, info: `{name} must make a DC {dc} Constitution save to keep concentrating` (the DC from `concentration_dc_rule` when set; then `concentration_check` is emitted) |
| `heal(id, amount)` | apply_healing() result | healing: `{name} healed for {n} ({hp}/{max} HP)`; condition lost logs; info `{name} is dead and cannot be healed` when blocked |
| `set_hp(id, value)` | set_hp() result | hp: `{name} HP set to {hp}/{max}` (+ condition/death logs) |
| `set_temp_hp(id, value)` | bool | temp_hp: `{name} temp HP set to {n}` |
| `set_condition(id, cond, on)` / `toggle_condition(id, cond) -> bool (new state)` | bool | condition: `{name} gained {cond}` / `{name} lost {cond}` (V1); adding an incapacitating condition (`ConditionCatalog.INCAPACITATING`) also removes Concentrating (`{name} lost Concentrating`) |
| `set_visible(id, on)` | bool | visibility: `{name} hidden from players` / `{name} shown to players` |
| `update_creature(id, fields: Dictionary, source := &"dm", log_it := true)` | PackedStringArray changed keys | edit: `{name} edited: k1, k2` (`{new} (was {old}) edited: ...` on rename; `source` &"character": `{name} updated from the character: …`, `data.source`; `log_it` false: no line, the caller logs its own). Fields use V1 keys (§3); "id" ignored; unknown keys → `extra` (null removes). Re-sorts the initiative when initiative/modifier/is_player/name changed. No HP rules are applied (raw edit, like V1). |
| `death_save_success(id) -> String` | "success"/"stable"/"invalid" | death: `{name} succeeds on a death save ({s}/3)`; info: `{name} has stabilized.` |
| `death_save_failure(id, n := 1) -> String` | "failure"/"dead"/"invalid" | death: `{name} fails a death save ({f}/3)` / `{name} has died!` |
| `stabilize(id) -> bool` | | info: `{name} has stabilized.` |
| `roll_death_save(id, rng = null, d20 := 0) -> Dictionary` | `{roll, result}` | as above; nat 20 → healing: `{name} rolls a natural 20 on a death save and regains 1 HP`; `d20` 1-20 = a die rolled at the table |
| `add_effect(e, log_it := true)` | bool | effect: `{name} ({radius} sq) placed at ({gx}, {gy})` (V1; x.5 positions printed as 2.5) |
| `remove_effect(id)` | bool | effect: `{name} removed` |
| `update_effect(id, fields, log_it := true)` | PackedStringArray | effect: `{name} moved to (x, y), resized to N sq, rotated to N°, hidden from players, ...` (no line with `log_it` false: an emanation following its creature, a spell's round bookkeeping). `position` may be `[gx, gy]` or `Vector2`. A cube whose `radius` changes keeps its snapping (odd sides on cell centers, even sides on intersections: the center is re-snapped) unless `position` is passed too. |
| `get_effect(id) -> MapEffect` | | — |
| `set_wall(cell, on) -> bool` | | no log (single cell) |
| `paint_walls(cells: Array, on: bool) -> int` | cells changed | walls: `Painted N wall cells` / `Erased N wall cells` — one entry + one `walls_changed` per stroke |
| `set_walls(cells: Array)` | | walls: `Walls replaced (N cells)` |
| `clear_walls() -> int` | | walls: `Cleared N wall cells` |
| `has_wall(cell) -> bool`, `get_walls() -> Array[Vector2i]` (sorted x then y) | | — |
| `start_combat() -> Array[CreatureState]` | PCs still without initiative (prompt for them) | combat: `Combat started!`; initiative: `{name} rolled {v} initiative` per auto-rolled NPC; turn: `{name}'s turn (Round 1)` |
| `end_combat()` | | combat: `Combat ended.` |
| `next_turn() / prev_turn() -> CreatureState` | new active or null | turn: `{name}'s turn (Round {r})` (both directions, V1) |
| `set_initiative(id, value)` (number or null) | | initiative: `{name} initiative set to {v}` / `{name} initiative cleared` |
| `roll_initiative(id) -> DiceRoller.RollResult`, `roll_npc_initiative(only_missing := false)` | | initiative: `{name} rolled {v:.0f} initiative` (V1) |
| `is_in_initiative(id) -> bool`, `set_in_initiative(id, on) -> bool` | | initiative: `{name} joins/leaves the initiative`; membership is persisted (`combat.excluded_ids`) |
| `log_event(type, text, data := {}) -> Dictionary` | the entry | any; while `log_source` is set (a player's change, §18.1) every entry without a `source` gets it |
| `roll_dice(expr, roller := "DM", rng = null) -> DiceRoller.RollResult` | | dice: `{roller}: {expression} = {total}` with `data.details` = V1 `[a, b] [c]` (also breakdown, is_crit, is_fumble). Invalid expressions are NOT logged (check `.error`). |

### Queries
`occupied_cells(except_id := "") -> Dictionary{Vector2i: creature_id}` (living creatures' footprints;
use as `no_stop`), `creatures_in_effect(effect_id) -> Array[CreatureState]` (footprint cell inside
the template; an emanation leaves out its own creature), `out_of_bounds_creatures() -> Array[CreatureState]`,
`make_pathfinder(id, rule := FIVE_TEN_FIVE) -> TabletopPathfinder` (cols/rows/walls/footprint/no_stop set).

### Persistence
- `load_from_config(cfg: Dictionary)` — silent full replace. Non-dict creature/effect entries are
  kept verbatim and written back; an effect whose file `radius` is a float (earlier V2 saves) gets
  that one value written back as an int at the next save (V1's effect editor needs one), nothing
  else about the entry changes; walls (the map's entry, else `walls`) accept only `[x, y]` pairs (V1 rule,
  coordinates truncated like `int()`); duplicate or missing creature ids get a fresh uuid (both kept, logged,
  journaled); a key of the wrong shape (`creatures`/`effects`/`walls` not a list, `walls_by_map` not an object,
  the map's entry not a list) sets `load_error` (the encounter opens read-only; the value is never normalized).
- `to_config(existing: Dictionary) -> Dictionary` — FULL serialization: shallow copy of `existing`
  with `creatures`, `effects`, the map's walls (its `walls_by_map` entry, sorted `[[gx,gy],...]`),
  `combat`, `combat_log` (last 200) replaced; every other key keeps its value and position. Keys absent
  from `existing` are only added when they have content (so an untouched V1 file round-trips
  byte-identically). `combat` is written while in combat, when excluded ids exist, or when the key
  already exists. Used for recovery copies / "Save a copy…"; saves use `merge_into_config` (above).
- `can_save() -> bool` — false when `load_error != ""`.
- `static merge_roster(saved: Array[CreatureState], rows: Array[Dictionary], party: Array[Dictionary], keep_unlisted := true) -> Array[CreatureState]` — §9.
- `replace_creatures(list: Array[CreatureState]) -> bool` — silent replace (after a merge); keeps
  initiative membership/turn; journals added/removed ids and changed token_scales and returns true
  when there were any (= needs saving). A pure re-ordering changes nothing (saves keep file order).
- `set_geometry(geo)` — emits `geometry_changed`.

### 2a. `TableHistory` (`res://src/core/table_history.gd`)

Undo and redo of the open table. Nothing registers its changes: after `EncounterState.changed` / `hidden_changed` / `log_added`,
`CharacterSync.edited` or `TurnEconomy.changed` the whole table is compared with its last image at the end of the frame, and
what differs is one step (max 100), named by its first log line. The image holds creatures, areas, walls, cover, the fight, what
turns spent, this turn's casts, the character links and the character files (`live_record()` without `rev`, `links` and time stamps).

- `undo()` / `redo()` → `{ok, label, missed}`; `undo_to(id)`, `steps(n)`, `undo_label()`, `can_undo()`, signal `changed`. Only values
  the step changed and the table still shows go back; the others stay and are named in `missed`.
- `settle()` closes the step now and returns its id (phones and the AI DM do so around each action, and follow `step_undone` /
  `step_redone`). `tag(name, closes)`: steps with the same tag right after each other are one (a cast, its area, its resolve).
- `rebase()`: the table as it is now is the new start (another program's changes). `absorb()`: a character write's follow-ups belong to
  the last step.
- It writes through `EncounterState.begin_restore()` … `end_restore()`; while `restoring` is true SpellTracker, TurnEconomy and
  HiddenAreas do not react. **New state on the table must be added to `_capture()` and `_apply()`**, and a new listener that
  changes the table must check `restoring`. A creature that comes back is a new `CreatureState` with the same id.
- Undone log lines carry `data.undone`; CampaignSummary and the AI DM skip them.
- HUD: ↶ / ↷, Ctrl+Z, Ctrl+Shift+Z (Ctrl+Y), ⋯ "Undo back to…". Tests: `tests/test_history.gd`.

## 3. `CreatureState` (`class_name CreatureState extends RefCounted`)

Fields (V1 keys, V1 key order in `to_dict()`): `id` (uuid4 str), `name`, `hp`, `hp_max` (≥1),
`hp_temp`, `ac`, `speed` (ft), `conditions: Array[String]` (order matters: first = token tint),
`initiative: float` + **`initiative_rolled: bool`** (JSON `null` when false), `initiative_modifier`,
`is_visible`, `is_player`, `size_category` ("Tiny".."Gargantuan"), `position: Vector2i` (footprint
top-left), `token_path`, `token_scale`, `notes`, `summoned_by` (summoner id or ""), `summon_color`,
`character_sheet: Variant` (null or Dictionary, passthrough), `death_saves: {successes, failures}`,
`extra: Dictionary` (unknown keys, re-emitted after the V1 keys).
Constants: `V1_KEYS`, `SIZES`, `FAMILIAR_COLOR = "#d2b48c"`, `ALLY_KEY = "ally"` (the `extra` key of a creature on the
party's side, from a campaign encounter's starting creatures; V1 drops it when it saves the map).

Signals: `changed(what: StringName)` (&"hp" covers hp/hp_max/hp_temp/death_saves; &"conditions",
&"position", &"visibility", &"initiative", &"stats"), `hp_changed(new_hp, max_hp)`,
`conditions_changed()`, `position_changed(new_pos)`.

| Method | Semantics |
|---|---|
| `static create(name, hp := 10, hp_max := -1) -> CreatureState` | hp_max < 1 → = hp |
| `static from_dict(d) -> CreatureState` | never fails/never null; null-safe typed reads with V1 defaults; numeric strings/floats accepted; `hp_max = max(1, hp_max)`; missing id → uuid4; unknown keys → `extra` |
| `to_dict() -> Dictionary` | V1 dict, deep copies |
| `duplicate_state()` (same id) / `clone_as_new()` (fresh id) | |
| `get_footprint() -> int` | Tiny/Small/Medium 1, Large 2, Huge 3, Gargantuan 4 (an explicit size always wins); a Medium/unknown NPC with `token_scale >= 2.0` → `clampi(roundi(token_scale), 1, 4)` (V1 used 2/3 for Large/Huge art); player characters stay 1×1 at any party size |
| `footprint_cells() / footprint_cells_at(anchor) -> Array[Vector2i]` | |
| `is_dead()` (has "Dead"), `is_down()` (hp ≤ 0 or dead), `is_dying()` (PC, hp 0, not Dead/Stable), `is_summon()`, `is_ally()` (no PC, `extra.ally`: never a foe, never XP), `has_condition(c)`, `get_initiative() -> Variant` (null/float) | |
| `apply_damage(amount, is_crit := false) -> Dictionary` | 5e: temp HP first; to 0 HP: PC → Unconscious, or Dead if leftover ≥ hp_max; NPC/summon → Dead. At 0 HP: PC → 1 death-save failure (2 on crit; ≥ hp_max damage → Dead); NPC → Dead. HP damage removes Stable. Reaching 0 HP ends Concentrating; a conscious concentrating creature gets `concentration_dc = max(10, floor(amount/2))`. Result keys: `amount, is_crit, absorbed, hp_damage, hp_before, hp, temp_before, hp_temp, overflow, dropped_to_zero, died, massive, death_save_failures, concentration_dc, conditions_added, conditions_removed` |
| `apply_healing(amount) -> Dictionary` | capped at hp_max (never lowers hp > hp_max); Dead → `{blocked: "dead"}`, no change; from 0: removes Unconscious & Stable, resets death saves. Keys: `amount, healed, hp_before, hp, revived, blocked, conditions_removed` |
| `set_hp(v) -> Dictionary` | clamp 0..hp_max; crossing to 0: PC Unconscious (ends Concentrating) / NPC Dead; rising from 0 (not Dead): wakes, resets saves. Keys: `hp_before, hp, conditions_added, conditions_removed` |
| `set_temp_hp(v) -> bool`, `gain_temp_hp(v) -> bool` (5e: keep higher), `set_hp_max(v) -> bool` | |
| `death_save_success() -> String` | "success" / "stable" (3rd: Stable, stays Unconscious, saves reset to 0/0 per 5e) / "invalid" (not dying) |
| `death_save_failure(n := 1) -> String` | "failure" / "dead" (3rd: Dead, Unconscious removed) / "invalid" |
| `stabilize() -> bool`, `roll_death_save(roll := 0, rng = null) -> {roll, result}` | nat 1 = 2 failures, 10+ success, nat 20 = 1 HP |
| `add_condition / remove_condition / set_condition(c, on) -> bool (changed)`, `toggle_condition(c) -> bool (new state)` | any string |
| `move_to(cell) -> bool`, `set_visible(on) -> bool`, `set_initiative(v: null\|number) -> bool` | |
| `apply_fields(fields) -> PackedStringArray` | editor write of V1 keys (null-safe parse; id ignored; unknown keys → extra) |
| `static generate_uuid() -> String` | uuid4 (Crypto RNG) |

## 4. `ConditionCatalog` (`conditions.gd`)
18 V1 conditions in V1 order: Blinded, Charmed, Deafened, Exhaustion, Frightened, Grappled,
Incapacitated, Invisible, Paralyzed, Petrified, Poisoned, Prone, Restrained, Stunned, Unconscious,
Concentrating, Dead, Stable — exact V1 hex colors, glyphs (code points, e.g. Dead U+1F480) and
descriptions (test-verified against V1 `core/conditions.py`).
`INCAPACITATING` (Incapacitated, Paralyzed, Petrified, Stunned, Unconscious, Dead: adding one ends Concentration).
`static all() -> Array[Dictionary]` (`{name, color: Color, color_hex, glyph, description}`, copies),
`names() -> PackedStringArray` (V1 order), `sorted_names()` (alphabetical = V1 token menu),
`is_known(name)`, `info(name)`, `color_of(name) -> Color`, `color_hex_of(name)`, `glyph_of(name)`,
`description_of(name)`. Unknown names: `#aaaaaa`, `?`, `Unknown condition` (V1 fallbacks).
Exhaustion is a plain toggle (no levels yet).

## 5. `DiceRoller` (`dice.gd`)
Grammar (case-insensitive, whitespace ignored): `[±] term (± term)*`, term = `INT` or
`[COUNT]d(SIDES|%)[kh|kl|dh|dl N][adv|dis]`. `adv`/`dis` glued to a dice term is always
TERM-LOCAL, wherever the term stands (V1 parity): that term becomes 2 dice of its size keeping
highest/lowest (`1d20adv+5`, `1d8adv` = `2d8kh1`, `1d20+1d8adv` = `1d20+2d8kh1`, `1d8adv+1d20` =
`2d8kh1+1d20`). A **trailing** adv/dis after a CONSTANT (`1d20+5adv`) or after a plain `1d20` at the
end (`1d4+1d20adv`) turns every plain `1d20` term into `2d20kh1/kl1`; with no plain 1d20 that is an
error. Limits: count 1..100, sides 1..1000, ≤ 20 terms, constants ≤ 1,000,000; kh/kl N ≥ 1 (clamped
to count); dh/dl must leave a die; keep + adv on one term is an error. **Invalid input never rolls**
(`error` set, total 0, no dice).

`static roll(expr, rng: RandomNumberGenerator = null, roller := "") -> DiceRoller.RollResult`,
`static parse(expr) -> {ok, error, expression, canonical, terms}`, `static is_valid(expr)`,
`static bounds(expr) -> Vector2i(min, max)`, `static roll_d20(modifier := 0, rng = null, roller := "")`,
`static with_advantage(expr, mode: "adv"|"dis") -> String` (the HUD's adv/dis toggle: rewrites every
plain 1d20 term — or, without one, the last plain dice term — and returns the canonical expression;
invalid input / unknown mode → `expr` unchanged).

`RollResult`: `input` (as typed), `expression` (lower-case, no spaces), `canonical` (e.g.
`2d20kh1+5`), `total`, `terms: Array[Dictionary]` (dice: `{kind:"dice", sign, count, sides, keep,
keep_n, notation, rolls (roll order), kept (desc), dropped (desc), subtotal}`; const: `{kind:"const",
sign, value, subtotal}`), `details` (V1 `"[5, 1] [4]"`), `breakdown` (`"2d20kh1 [17] (dropped 4) + 5"`),
`is_crit` / `is_fumble` (natural 20/1 when exactly one d20 is kept overall), `error`, `rolls`
(all dice), `kept`, `modifier` (sum of constants), `individual_rolls` (V1), `roller`, `timestamp`;
`ok() -> bool`; `to_dict()` (V1 DiceResult fields + V2 extras).

## 6. `InitiativeTracker` (`initiative_tracker.gd`)
Members: `combatants: Array[CreatureState]` (current order), `in_combat`, `round_number` (0 outside
combat), `active_id` ("" outside combat), `rng` (optional).
Signals: `order_changed()`, `turn_changed(current_creature: CreatureState, round_num: int)` (null, 0
when combat ends), `combat_state_changed(in_combat: bool)`,
`initiative_changed(creature, how: StringName (&"roll"|&"manual"|&"clear"), details: String)`.

Sort: rolled first → initiative desc → modifier desc → PCs first → name (natural, case-insensitive)
→ previous order. Re-sorting never moves the turn (active tracked by id) once someone has acted; until
the first `next_turn`/`prev_turn` of round 1 the turn follows the top of the order, so the players'
rolls entered after Start begin the round on the highest initiative (`turn_changed` is emitted again).
`EncounterState.start_combat()` also shows the hidden creatures that are in the initiative (so does joining a running fight).
`start_combat() -> Array[CreatureState]` (rolls NPCs without initiative, round 1, first living
creature active, returns PCs without initiative; no-op if empty/already in combat),
`end_combat()` (values kept), `next_turn()/prev_turn() -> CreatureState` (null outside combat; skip
"Dead"; Unconscious PCs keep turns; wrap forward +1 round, backward −1 min 1),
`get_active()` (null outside combat), `get_active_index()`, `get_pending_players()`,
`add_combatant(c) -> bool` (never changes the turn), `remove_combatant(c) -> bool` (active → next
living, wrap = +1 round; empty → end_combat), `has_combatant(c)`, `set_initiative(c, value)`,
**Nobody living:** when the only living combatant is removed (or `start_combat()`/`from_dict()` find
only Dead ones) combat stays running with NO active creature: `active_id == ""`, `get_active() ==
null`, `turn_changed(null, round)`; the turn never lands on a Dead creature, and `next_turn()` finds
someone again once a creature is healed or added.
`roll_for(c) -> RollResult` (1d20+mod), `roll_npcs(only_missing := false)`, `clear_initiatives()`,
`sort_order()`, `clear()`, `to_dict() -> {in_combat, round, active_id|null}`,
`from_dict(d)` (silent; unknown active → first living), `set_combatants(list)` (silent).
Use it through `Session.encounter.initiative` (EncounterState logs its signals).

## 7. `MapEffect` (`map_effect.gd`)
Fields: `id`, `name`, `shape` ("circle"|"cone"|"line"|"cube"; other strings preserved, treated as
circle), `position: Vector2` (cell-index floats, V1 `[gx, gy]`; **center/origin = position +
(0.5, 0.5) cells**, so x.5 = grid intersection), `radius: int` (squares: circle radius, cube SIDE,
cone/line length), `color` ("#rrggbb" string), `opacity`, `animation` ("" = none → JSON null;
"pulse"/"flicker"/"swirl"), `rotation` (deg, 0 = east, clockwise on screen; cones/lines only),
`visible`, `extra`.
`static create(name, shape, center: Vector2, radius, color := "#ff4500", opacity := 0.35, animation := "", rotation := 0.0)`,
`static from_dict(d)` (null-safe; "none"/null → ""; float noise from early V2 saves within 0.001 of a
half cell is snapped), `to_dict()` (integral positions as ints), `duplicate_effect()`, `apply_fields(f) -> PackedStringArray`,
`get_center()/set_center(c)`, `direction() -> Vector2`,
`contains_cell(cell) -> bool` / `contains_point(p_cells)` — 5e rule "square affected if its center
is inside": circle `|d| ≤ r`; cube: half-open per axis, `−side/2 ≤ dx < side/2` (so a cube of side N
covers exactly N×N cells whatever its center parity — V1 files hold even cubes at integer
positions, and Grow/Shrink re-snaps the center); cone: `0 < along ≤ r` and `|across| ≤ along/2`
(53.13°, origin excluded); line: `0 < along ≤ r`, `−0.5 < across ≤ 0.5`.
`affected_cells(cols, rows) -> Array[Vector2i]` (row-major, clamped; the bounding box is
shape-aware, cones reach `r·1.12 + 1`, so it equals `contains_cell` over the grid for any size),
`static snapped_center(shape, radius, center) -> Vector2` (odd cubes → cell centers; circles, even
cubes, cones, lines → intersections; emanations stay on their creature). Examples (tested): 20-ft sphere on an
intersection = 52 cells, 20-ft cube = 4×4, 15-ft cone east from an intersection = 4 cells.
**V2 additions** (`V1_KEYS` stay first, in V1's order; V1 drops the rest on its next save, so the effect becomes a plain
V1 effect again):
- `width: int` (lines, squares across; written as `"width"` only when not 1): `contains` uses the half-open
  `(−w/2, w/2]` across the line; a 10-ft-wide Gust of Wind covers 2 rows.
- shape `"emanation"` (`EMANATION`), an area around a creature that moves with it: `anchor_id`, `anchor_size` (its
  footprint), `anchor_to(creature)` (centered on its space). A square is inside when its center is within `radius`
  squares of any point of the creature's space (Euclidean: a 15-ft emanation around a Medium creature is 7×7 squares
  without the corners). Written as V1's `"shape": "circle"` plus `"emanation": {"creature": id, "footprint": n}`, so V1
  draws a circle of `radius` around the creature; `apply_fields({"emanation": null})` makes it a circle.
- `spell() -> Dictionary`: the `"spell"` key of a cast or placed spell (`{id, ruleset, name, level, base_level, caster,
  character, cast_id, concentration, duration, char_level, dc, attack, mod, caster_name, class?, ends_round |
  rounds_left}`, SpellTracker §17.2), `{}` for other effects. `is_directional()` (cones and lines).
- `EffectShapes.outline_of(e, cell_px)` draws every shape for 2D, the placement preview and 3D (line width, the
  emanation's square with round corners). The players' view (`PlayerViewState.effect_entry`) keeps V1's 8 keys: an
  emanation is a circle of `radius + footprint / 2` around the creature, a line wider than one square adds `"width"`
  (the client draws it).

## 8. `GridGeometry` (`grid_geometry.gd`)
Square cells over the map image with an **origin**: `origin` is the pixel corner of cell (0, 0) (ZERO for
V1's grid; a calibrated grid may start up to half a cell outside the image). Every conversion goes through
it: `cell_origin(cell) = origin + cell * cell_px`, `world_to_cell(p) = floor((p - origin) / cell_px)`, …
Members `cols, rows, cell_px, origin, map_px`; `FEET_PER_CELL = 5`, `DEFAULT_COLS = 20`, `PLACEHOLDER_CELL_PX = 64`.
`_init(cols := 20, map_px := Vector2.ZERO)` (zero → placeholder) and `setup(cols, map_px)` build V1's grid
(`cell_px = map_px.x / cols`, `rows = max(1, round(map_px.y / cell_px))`, origin ZERO);
`setup_calibrated(cell_px, origin, cols, rows, map_px)` / `static calibrated(...)` take every value from the
caller (rows are never recomputed from the image); `is_calibrated()`, `equals(other)`.
`static placeholder(dims)`, `size_cells()`, `map_rect()` (the image), `grid_rect()` (the cols × rows lattice
from the origin), `cell_origin(cell)`, `cell_center(cell)`, `cell_rect(cell, n := 1)`,
`footprint_center(cell, n := 1)`, `world_to_cell(p)` (floor, unclamped: a point before the origin is column
−1), `world_to_cells(p) -> Vector2` / `cells_to_world(c)` (continuous), `world_to_anchor(p, n)` (footprint
anchor whose center follows `p`), `clamp_cell(cell, n := 1)`, `in_bounds(cell, n := 1)` (cells, not pixels),
`cells_to_px(cells)`, `px_to_cells(px)`, `feet_to_px(ft)`, `duplicate_geometry()`,
`static resolve_dims(file_name, adventure_maps: Dictionary, img_px: Vector2) -> Vector2i`
(1. adventure `maps[file]` with valid `w` (h missing → from aspect; an empty entry is ignored like
V1); 2. filename `(\d+)\s*x\s*(\d+)` (lower-case x, first match); 3. 20 cols, rows from the image
aspect, 20 when unknown), `static filename_dims(file_name)`, `static rows_for(cols, img_px)`.
Consumers never assume cells start at pixel 0: the 2D layers draw with `cell_rect`/`cell_center`, fog
occluders take the geometry, the 3D board is the cols × rows grid (1 unit = 1 cell) with the map plane laid
at `-origin / cell_px` and the wall caps' UVs from `cell_rect / map_px`, the player view sends the grid (§8a).

## 8a. `MapCalibration` (`map_calibration.gd`) — one grid per map
A calibration is a Dictionary `{cell_px, origin: Vector2, cols, rows, source, confidence, notes, image_px,
saved, flagged}`; `source` ∈ `dm` (entered), `detected` (printed grid), `filename`, `filename_rotated`,
`override`, `aspect` (V1's rules), `provisional` (V1's grid while the detector runs).
**Precedence** (`Session.set_map_pixel_size`, launcher `_resolve_calibration`): the DM's saved calibration
`from_saved(entry, map_px)` (`maps[file].scan_data.v2_grid`; ignored when stale, i.e. its cols/rows differ
from the entry's `w/h` because another program edited them; scaled when the image was swapped for another
resolution) > the cached detection `cached(image, px, hint)` (`user://grid_cache/<md5>_<WxH>_<hint>.json`,
a few ms) > V1's grid `provisional(file, entry, dims, px)` at once while `detect_job(image, px, hint, dir)`
(worker thread: decode, `GridDetector.detect`, cache write) runs; its result — `from_detection(det,
native_px)`, scaled from a video's poster to the native size — replaces the grid when it arrives. A saved
`w/h` that is not V1's 20-column default and does not fit the image within 8 % is never used and is reported
in `flagged` (`override_warning`), e.g. Witchs Herbgarden's 20×20 on a 795×555 image → the file name's 32×22.
A file name whose grid divides the image into square cells within 0.5 % (`GridDetector.EXACT_TOL`; the random
dungeons and caves, exports) fixes the cell size: a matching lattice is snapped to it (its phase kept only when it
was measured within that share), any other lattice (3-cell floor tiles) gives way to the file name's grid.
`MapCalibration.CACHE_VERSION` is part of the cache key: raising it drops older detections.
`hint_for(file, entry)` gives the detector the file-name dims and the DM's `w/h`; `analysis_image(map_path)`
is the map or an animated map's poster; `to_geometry(cal, map_px)`, `to_saved(cal)`, `from_fields(fields,
map_px)`, `fits(map_px, cols, rows)`, `describe(cal)`, `source_label(cal)`, `short_label(cal)`, `kind_label(cal)`
("detected", "from file name", "from file name (rotated)", "crop", "default", "saved size", "your calibration").
**Adjustments** (the calibration UIs; every result is a `dm` grid, unsaved, cols/rows recomputed to the far edge
with `fit_counts(cell, origin, map_px)` — the detector's rule — and the origin wrapped into [-cell/2, cell/2) by
`wrap_origin`): `lattice(cell, origin, map_px, source := "dm", confidence := 1.0, notes := "")`,
`nudged(cal, d_cell, d_origin)` (the lines through the origin stay), `with_cell(cal, cell)` (a detector
candidate, half / double cells: the origin keeps its phase), `swapped(cal)` (cols and rows exchanged as V1's
grid), `from_rect(rect, n, map_px)` (a rectangle dragged over `n.x × n.y` cells: the cell size is the mean over
both axes, the origin the rectangle's corner) with `rect_warning(rect, n)` when the axes disagree by more than 8 %.
`clear_saved(adventure_dir, file, map_px)` removes `v2_grid` and puts `w/h` back to the file name (or 20 × the
aspect); `MIN_CELL_PX` 4, `MAX_CELL_PX` 4096.
**Persistence** `save(adventure_dir, file, cal)`: `maps[file].scan_data.v2_grid = {cell_px, origin: [x, y],
cols, rows, source, confidence, image_px: [w, h]}` **inside `scan_data`** (V1's launcher passes `scan_data`
through verbatim and drops any other unknown sub-key — verified in `launcher.py:1418` / `scanner.py:110`),
and `w/h = cols/rows` so V1's `width / w` grid is the closest it can be; other `scan_data` values, `scale`
and every other key are untouched; a new entry is written in V1 key order. Nothing is written until the DM
confirms (launcher "Keep this grid", `Session.save_grid_calibration`); a Cols/Rows edit in the launcher is a
DM calibration (`source "dm"`, V1 grid) and is saved the same way.

## 9. Roster merge (`EncounterState.merge_roster` → `RosterMerge.merge`)
Rows are walked in order: `rows` (count ≥ 0 each), then `party` (count 1, is_player; rows with
`enabled == false` are skipped), then one familiar row per party row with a `familiar` path. The
i-th instance of a row reuses the i-th unused saved creature with the same `token_path`
**unchanged** except `token_scale` (from the row when it has `token_scale` or `size`; that size
applies to the surplus saved copies of the token too, never to the ones a later row of the same token
reuses: a Large creature's row leaves the Medium group sharing its token alone). Missing instances are
created: name = row name or `NameUtils.extract_creature_name(file)`, `" {i+1}"` when count > 1;
hp = hp_max = row hp (10), ac (10), is_player, token_path, token_scale (the row's, else the size of
the saved creatures it joins, else 1.0), position `(col_offset + i, 0)`; familiars: name
`"{file stem, _→space} ({owner})"`, hp 1, ac 11, scale 0.5, `summoned_by` = first PC named owner,
`summon_color #d2b48c`.
**Output order = every kept saved creature in SAVED order, then the new creatures** (row order), so
an unchanged roster — even with interleaved token paths — reproduces the file exactly and writes
nothing.
**`keep_unlisted = true` (default, launch semantics): rows only add or reuse.** Every saved
creature is kept: the ones matching no row (summons, creatures added at the table or by V1) AND the
ones beyond a row's count. No rows at all → nothing changes.
**`keep_unlisted = false`** ("complete roster"): only saved creatures a row lists (token_path +
ordinal) survive, unlisted and surplus ones are dropped, no rows at all → no creatures. Callers must
back the file up first (`Session.start_encounter(…, false)` does; `start_fresh_encounter` removes
everything that way).
Row keys: `token_path` (req.), `count`, `token_scale` | `size` (percent), `name`, `hp`, `hp_max`,
`ac`, `is_player`, `speed`, `initiative_modifier`, `size_category`, `character_sheet` and `monster` (new creatures), `familiar_of`,
`enabled`, `familiar` (party only, absolute png path), `character_id` + `creature_id` (party only,
`CharacterSync.party_rows`): a character's row reuses the saved creature it names whatever its token (a new sprite never
duplicates the creature), else the one whose sheet names the character, else an unlinked player creature of its token —
never another creature of that token, and no other row takes the named one; without a match it gets a new creature.
`positions` ([[gx, gy], …], the i-th new creature's cell) and `hidden` (new creatures start hidden from the players) place
an encounter's starting creatures (campaign `encounter.json`, §19); reused creatures keep their own.

## 10. `CombatLog` (`combat_log.gd`)
Entry `{t: float unix (ms precision, `floor(t·1000 + 0.5) / 1000`, so the value round-trips
through the JSON parser without 1-ULP drift), type: String, text: String, data: Dictionary
(JSON-safe; optional "details")}`. Ring buffer `MAX_ENTRIES = 1000`; persisted last `PERSIST_LIMIT = 200` under
`combat_log`. `TYPES` (19): dice, damage, healing, hp, temp_hp, condition, death, turn, combat,
initiative, movement, effect, summon, visibility, edit, creature, walls, info, spell (casts, Concentration, a spell's
end, a resolved area). `TYPE_COLORS` (V1
EVENT_COLORS + new). `add(type, text, data := {}) -> Dictionary` (emits `entry_added(entry)`),
`clear()` (emits `cleared()`), `size()`, `get_entries() -> Array[Dictionary]` (oldest first),
`filter(type := "", search := "")`, `to_array(limit := 200)`, `from_array(arr)` (silent),
`static format_time(t) -> "HH:MM:SS"` (local), `static format_entry(e)` → V1 line
`[HH:MM:SS] [TYPE] text (details)`, `static color_of(type)`, `color_hex_of(type)`.
Listen to `Session.encounter.log_added` (it relays `entry_added`).

## 11. `TabletopPathfinder` (`pathfinder.gd`)
Enums: `DiagonalRule { FIVE_TEN_FIVE (default, DMG), FIVE_FEET (PHB) }`,
`CornerRule { BLOCK_IF_BOTH (default: no squeezing between two orthogonally adjacent obstacles), BLOCK_IF_ANY }`.
Members: `cols, rows, walls (Dictionary Vector2i→any), blocked (extra impassable cells, e.g. hostile
creatures), no_stop (passable, cannot end), footprint (N), diagonal_rule, corner_rule`.
`_init(cols := 0, rows := 0, walls := {}, rule := FIVE_TEN_FIVE)`.
`compute(start: Vector2i, max_ft: int) -> Dictionary{Vector2i: int ft}` — anchors where the move may
END (start included with 0; no-stop overlaps excluded). Binary-heap Dijkstra over (cell, diagonal
parity). The start may be off-grid or on a wall and can always walk back: one cell outside it
steps to its in-grid neighbours (5 ft), farther out it reaches the nearest fitting anchor for the
straight-line `distance_ft` (min 5 ft) and continues from there. 61×36 @ 120 ft ≈ 13 ms.
`get_reachable()`, `cost_to(cell) -> int` (−1 unreachable; includes no-stop cells),
`can_end_at(cell)`, `path_to(cell) -> Array[Vector2i]` ([start … cell], [] if unreachable),
`nearest_reachable(target) -> Vector2i` (clamp a drop),
`static distance_ft(a, b, rule := FIVE_TEN_FIVE) -> int` (ruler, no walls),
`static path_length_ft(points: Array[Vector2i], rule) -> int` (parity across legs).

## 12. `NameUtils`, `Coerce`, `JsonCodec`
- `NameUtils.extract_creature_name(filename)` — exact V1 port (418/418 V1 cases), incl. quirks
  (`Fire_Giant.png` → "Fire"); `split_compound(text)`; `numbered(base, i, count)`; `py_capitalize(s)`.
- `Coerce.to_num / to_int / to_float / to_bool / to_str / to_cell / deep_copy` — null-safe JSON reads.
- `JsonCodec.parse(text) -> {ok, data, error, line, literals}` (integer literals → int, > 2^53
  exact; `literals` = `{float: source text}` for every number that would not print back as its
  source — 16–17-digit floats Godot's parser rounds differently, integers beyond 18 digits);
  `stringify(data, indent := "    ", literals := {})` = Python `json.dumps(indent=4)` byte-for-byte
  (ensure_ascii, Python float repr incl. `-0.0`, no trailing newline; with `literals` the remembered
  values are re-emitted verbatim, so untouched V1 `scan_data` floats round-trip byte-identically —
  ConfigManager keeps them per path between a read and the next write); `to_json_safe(v)`,
  `format_float(f)`, `is_negative_zero(f)`, `quote(s)`.
  Known limits (Godot String/parser, documented, not fixable in GDScript): two different literals
  that Godot parses to the same double are both formatted fresh (never swapped); denormals parse to
  0.0; `\u0000` and lone surrogate escapes become U+FFFD before parsing (a file with a lone
  surrogate, e.g. Python's surrogateescape of an undecodable file name, is rejected as corrupt and
  opens read-only); `NaN`/`Infinity` (Python's `json.dump` writes them for float nan/inf) make the
  file read-only; trailing commas are accepted on read.

## 13. `ConfigManager` (`src/io/config_manager.gd`)
| Method | Semantics |
|---|---|
| `read_json(path, retries := 10) -> {ok, exists, data: Dictionary, error, backup, transient, state: {size, mtime, md5}}` | missing file → ok, `{}`; empty/whitespace file that never had content → ok, `{}` (a fresh folder). TRANSIENT: a path read successfully with content earlier this session that now reads as empty / unparseable / non-object is treated as mid-write by another program: re-read `retries` × 50 ms, then `ok = false, transient = true`, NO backup, NO protection (writers get `ERR_BUSY`). CORRUPT: a path never read successfully this session that stays unreadable across the retries → ok=false, copied once per content to `<path>.corrupt-<unix>`, path protected. Remembers `{size, mtime, md5, literals}` per path (`known_state(path)`, `forget(path)`). |
| `write_json_atomic(path, data, literals := {}) -> Error` | Dictionary/Array only; Python-format JSON written to a UNIQUE temp file `<file>.<pid>.<random>.tmp` next to the real target (symlinks are followed with `resolve_link`, the link survives — under campaigns/ the link itself is
replaced, §13.4), flushed, then renamed over it; only our own temp file is ever renamed/removed (orphans of other processes older than 10 min are cleaned up); the target's permission bits are copied; a read-only target (no owner write bit) → `ERR_FILE_CANT_WRITE`, never replaced; `ERR_FILE_CORRUPT` without touching a protected path; `ERR_FILE_CANT_WRITE` for any path inside the real asset tree (next to the project, no `base_dir_override`, outside `user://`) while the environment variable `DND_ASSETS_READONLY` is set — `tests/run_tests.sh` exports it, so a test can never write the DM's library. Re-emits the source literals remembered by the last read of that path (or the ones passed). Godot has no fsync: a power loss right after the rename can still lose the new content on non-journaling file systems. |
| `write_backup(path, keep := 5) -> Error`, `list_backups(path) -> PackedStringArray` (newest first), `next_stamp(dir, prefix, suffix)`, `last_backup` | rolling copy `<path>.bak-<unix>` before a destructive action (stamps stay unique and monotonic within a second); OK with `last_backup == ""` when the file does not exist |
| `is_corrupt(path)`, `corrupt_info(path)`, `clear_corrupt(path)` (explicit user override) | |
| `load_encounter(folder, map_file := "") -> EncounterState` | never null/dirty; `map_file` picks the walls (§2 "Per-map walls"; `""` = V1's folder-wide list) and sets `mirror_walls` (`launcher_rewrites(folder)`); unreadable file → empty encounter with `load_error`; sets `enc.file_state` |
| `save_encounter(enc) -> Error` | MERGE-ON-SAVE, see §13.1. `ERR_BUSY` (file mid-write), `ERR_FILE_CORRUPT` (opened read-only / protected), `ERR_INVALID_DATA` (a V1 key in the file is not a list), write errors. `last_merge` = counts pulled from an external change (`{}` if none) |
| `check_external(enc, retries := 3) -> Dictionary` | the Session's 2 s poll: MD5 of the file vs `enc.file_state`; when changed by another program, `enc.apply_external(base)` + info log line; counts returned (`{}` when unchanged / mid-write / wrong-shaped) |
| `adventure_dir_for(map_path) -> String` | nearest `map_library` ancestor; else `BASE/<first folder>` for maps inside BASE (classic encounter folders); else the map's folder. BASE = parent of the project (`base_dir_override` for tests) |
| `launcher_rewrites(folder) -> bool` | `folder` is a direct subfolder of BASE (map_library itself, a classic encounter folder): V1 lists it, so its launcher rewrites `folder/config.json` keeping only maps / tokens / player_sprites / creatures (§2 "Per-map walls") |
| `load_adventure(dir) -> Dictionary`, `update_adventure(dir, patch) -> Error` | top-level keys replaced (null removes), others kept; no write when unchanged; `ERR_BUSY` when the file looks mid-write |
| `get_map_entry(dir, file) -> Dictionary`, `set_map_entry(dir, file, fields, defaults := {}) -> Error` | merges into `maps[file]` keeping scan_data/scale/...; new entries in V1 order (w, h, scale, scan_data); entries without w/h are refused (`ERR_INVALID_DATA`: V1 would read 1×1); `ERR_BUSY` when mid-write |
| `absolute_path(p)`, `resolve_link(abs_path)`, `get_base_dir()` (honours `base_dir_override`: tests/tools redirect the whole asset tree, the AssetScanner included), `last_error` | |

### 13.1 Merge-on-save semantics
`save_encounter` never replaces the file wholesale:
1. re-read `folder/config.json` (transient protection above; a mid-write file → `ERR_BUSY`, the
   encounter stays dirty and the Session retries with backoff — it never merges into `{}`);
2. refuse a wrong-shaped file (`EncounterState.shape_error(base, map_file)`, `ERR_INVALID_DATA`), never
   normalize it;
3. when the file's MD5 differs from the encounter's last load/save (another program wrote it),
   `apply_external(base)` first pulls the untouched entities into the live encounter (creature /
   effect / wall signals fire so the views update, nothing is marked dirty) and logs
   `config.json changed by another program — merged N creatures (+a ~b -c), …` (walls: the open map's
   entry, else what it inherits; another map's entry never changes the open map; data the file lost is
   journaled as a `restore` and written back by step 4);
4. `merge_into_config(base)`: start from the file's current creatures/effects, replace the
   ids V2 modified, append the ids V2 added, drop the ids V2 removed, keep everything else exactly
   as the file has it (V1's additions/edits to creatures V2 did not touch survive); the wall strokes
   are applied cell by cell to the file's current walls of the open map — its `walls_by_map` entry, or,
   for its first stroke, the list it inherits as the file holds it now (so V1's concurrent wall edits seed
   it) — and written to `walls_by_map[map_file]` only (with `mirror_walls` also to its copy in
   `maps[map_file].scan_data`); other maps' entries (another V2 on another map) and V1's `walls` stay exactly
   as the file has them (V1's list is written only when the file lost it while the map inherits it);
   `combat` and `combat_log` are replaced only when V2 touched them; keys the file lacks as lists are
   written in full from memory; every other top-level key (maps, tokens, player_sprites, unknown keys) is
   untouched;
5. atomic write, then `raw_config`/`file_state` are refreshed and the journal is cleared.
Same-entity conflicts are last-writer-wins per entity: V2's edit of a creature V1 removed is
written back, V2's removal of a creature V1 edited stands. Two V2 instances on one folder are not a
supported setup (the unique temp files only keep the file valid for other readers).

### 13.2 `RecoveryStore` (`src/io/recovery_store.gd`)
Emergency copies of unsaved encounters: `base_dir` (`user://recovery`, tests redirect it),
`write(folder, cfg, meta := {}) -> path`, `list_for(folder) -> Array[{path, time, creatures,
map_path, error, ok}]` (newest first, last 10 kept per folder: `<md5(folder)>-<unix>.json`),
`list_unsaved(folder)` (the same without the copies a later save superseded; the launcher offers only these),
`note_saved(folder)` (called by `ConfigManager.save_encounter` and `Session.restore_recovery` on success: the
save time to the millisecond, per folder, for this process), `now_ms()`,
`read(path) -> {ok, data, meta, error}` (the `_v2_recovery` block `{folder, map_path, time, time_ms, error}` is
stripped into `meta`), `remove(path)`, `prune(folder, keep := 10)`, `key_for(folder)`, `dir_abs()`.
Superseded means: written at or before a save this process made (`time_ms <= note_saved`), or, when another
program wrote config.json after that save (its mtime is a full second later, or no save is recorded), written in
an earlier whole second than the file's mtime — a copy from the same second as an external write is still offered.

### 13.3 `SaveFailureDialog` (`src/ui/dialogs/save_failure_dialog.gd`, `class_name SaveFailureDialog extends AcceptDialog`)
`static show_in(parent, error, recovery_path, on_retry: Callable, on_discard: Callable, save_copy: Callable) -> SaveFailureDialog`
— the blocking Retry (OK button) / "Save a copy…" (FileDialog → `save_copy(path) -> Error`, result
shown in the text) / "Discard unsaved changes" dialog; signal `resolved(action: StringName)`;
`save_copy_to(path) -> Error` (tests). Both tabletop controllers show it when `Session.goto_launcher()`
fails and on `Session.quit_blocked`.

### 13.4 `SafeFiles` (`src/io/safe_files.gd`)
File operations that never go through a symbolic link (a ready-made campaign's maps are relative links into the library,
§22, and `DirAccess` lists a linked folder as a folder): `is_link(path)`, `is_folder(path)` (a real one),
`subfolders(dir, hidden := false)` (links left out), `links_in(dir)`, `refusal(path, root := "")`, `remove_file(path)` (a
link: the link itself), `remove_tree(path, keep_root := false)` (a link at the top or inside is removed itself, never
followed), `is_protected(path)`, `copy_file(src, dst)`, `write_bytes` / `write_text` / `save_png(path)` (through a dot-named
temp file renamed over the target: a link there is replaced, never written through), `copy_tree(src, dst)` (linked folders
of the source left out, a link to a file copied as its bytes, a link in the destination replaced by a real folder or file),
`last_error`; each writing or deleting call takes an optional trusted `root` as its last argument.
What is guarded: the target itself (a link there is replaced or removed, never followed), every folder below the trusted
root down to the target (`refusal()`: one that is a link refuses the call with `ERR_FILE_NO_PERMISSION`; a path outside an
explicit root is refused too) and, for `remove_tree`, a top-level folder or one directly in it (`/home/<user>`), the home
folder, user://, the project, the project's own BASE and every folder holding one of them. The default root is the
deepest of BASE/campaigns, BASE (a redirected one too) and user:// that holds the path. Not guarded: the root and the
folders above it (a linked `campaigns/` or a BASE on another disk is the DM's choice), a path outside all three (only the
target itself), and reads, which follow links. `SessionFile` and `CampaignHandouts` (§20) refuse the same way below
`campaigns/`. Every recursive delete, copy and prune of src/, tools/ and tests/ uses it: job
pruning (`StandInJobs`, `PortraitJobs`, `VeoJobs`: a linked job folder is no job), the installer's clean-up, the campaign
scanner (a linked folder is no campaign, chapter or encounter, so nothing writes through one), the map-pack import (a linked
folder of the pack is not entered; a copy never lands through a link), generated tokens, AI stand-in maps, the media caches
(a linked cache folder is left alone) and every test's and capture tool's sandbox. `ConfigManager.write_json_atomic`
follows a link to a JSON file on purpose (the link survives; the real asset tree is refused during tests) except under
campaigns/: there the link is replaced by the campaign's own file with the merged content (Start fresh, Prepare and the
autosave never write through a link).

### config.json ownership (map directory)
V1 keys: `creatures`, `effects` (encounter, rewritten by V1's viewer and V2), `walls` (folder-wide, rewritten
by V1's viewer only; V2 reads it for maps without their own entry), `maps`,
`tokens`, `player_sprites` (adventure, V1 launcher). New V2 keys (V1's viewer preserves them; V1's
launcher drops unknown top-level keys and unknown `maps[file]` sub-keys when it rewrites an
adventure config, which is also the map-dir config of the maps directly in map_library: §2 "Per-map walls"):
```json
"combat": {"in_combat": true, "round": 2, "active_id": "uuid-or-null", "excluded_ids": ["uuid"]},
"combat_log": [{"t": 1790693087.123, "type": "damage", "text": "Goblin takes 7 damage (3/10 HP)", "data": {"id": "..."}}],
"walls_by_map": {"Witchs Herbgarden - 32x22.jpg": [[3, 4], [3, 5]], "Mana Tree.jpg": []}
```
Per-map V2 data lives in adventure `maps[file]` next to `w/h/scale/scan_data` (e.g. `"living"`); the grid
calibration lives INSIDE `scan_data` (`"scan_data": {"v2_grid": {...}}`, §8a) because V1's launcher rewrites
entries as `{w, h, scale, scan_data}` and would drop any other sub-key; so does the copy of a map's walls
(`"v2_walls": [[gx, gy], ...]`) for the maps whose config.json V1's launcher rewrites.

## 14. How the scenes use the Session

### 14.1 `TabletopHUD` (`src/ui/hud/tabletop_hud.gd`, `class_name TabletopHUD extends CanvasLayer`, layer 10)
One HUD for both tables (`set_view_mode(&"2d" | &"3d")`). Data actions go straight through
`Session.encounter`; view requests are signals (the contract is checked by `tests/suites/hud_suite.gd`).

| Contract item | Behaviour |
|---|---|
| signal `place_map_effect_requested(effect: MapEffect, aim_only)` (`place_map_effect(e, aim_only)` emits it) | a built effect to place — a cast spell's area or an SRD spell from the effect menus: it follows the mouse (2D `TabletopTools.begin_place_effect`, 3D `EffectPlacer3D.begin_effect`), or with `aim_only` its center stays (a cone or line from its caster) and only its direction follows; the wheel then resizes it around that origin |
| signals `tool_requested`, `place_effect_requested` (cell `NO_CELL` = view center / mouse), `fit_requested`, `zoom_requested`, `toggle_requested` (&"grid"/&"fog"/&"names"/&"living" buttons; &"fullscreen" via the ⋯ menu / F; &"walls" = show / hide walls via the ⋯ menu, the map menu or Shift+W), `center_on_creature_requested` + `select_creature_requested` (initiative row click, Add creature, Duplicate), `exit_requested`, `switch_view_requested(&"3d" \| &"2d")` | top bar, menus, dock |
| signal `living_settings_changed(patch)` | a MERGE patch of LivingMapSettings keys from the ✨ popover (may include "enabled"): controllers apply `map_layer.set_living_settings(patch)`, persist `Session.set_map_setting("living", map_layer.get_living_overrides())` and answer `set_toggle_state(&"living", …)` |
| signal `living_overrides_saved(overrides)` | the Animate dialog's "Save for this map" (already written to the adventure config): controllers `reset_living_settings()` then `set_living_settings(overrides)` |
| signal `wall_suggestion_changed(cells: Array)` | the wall-suggestion panel's preview (Vector2i cells not walls yet; empty = cleared): 2D draws them blue in `WallLayer.set_suggestion`, 3D as translucent blocks in `Walls3D.show_suggestion` |
| signal `calibration_preview_changed(cal)` | the grid-calibration panel's live candidate ({} = none): the 2D `CalibrationOverlay` draws the lattice |
| `calibration_panel: GridCalibrationPanel`, `open_calibration()`, `close_calibration()` | "Calibrate grid…" (map menu `MM_CALIBRATE`, ⋯ menu, `tool_requested(&"calibrate")`): the 2D controller's calibrate tool reports the dragged rectangle with `set_rect(map_px_rect)`; the panel holds the cell counts (`counts()`, `counts_changed`), turns rect + counts into `candidate` (`candidate_changed`), offers Auto-detect (GridDetector on a worker, previewed only), ⇄ Swap, Reset (`Session.reset_grid_calibration`), **Apply & save** (`Session.calibrate_grid(candidate, true)` → `applied`; 3D and the player view follow through `geometry_changed`) and Cancel (`cancelled`). On the 3D table the request only toasts that dragging happens on the 2D table. |
| `wall_suggest_panel: WallSuggestPanel`, `open_wall_suggestions()`, `close_wall_suggestions()` | "Suggest walls…" (map menu `MM_SUGGEST_WALLS`, ⋯ menu, both tables): `WallSuggestJob.run` (WallSuggester on the map file or an animated map's poster, scaled to the calibrated grid) on a worker through `Media.run_async`; a sensitivity slider re-thresholds the cached scores at once (`WallSuggester.select`), "Map type" (Auto / Dungeon / Outdoor, back to Auto on every open; `map_type()`, `set_map_type(kind)`) and "Fill void" re-run on the cached image (so does a grid change while the panel is open — the detector's late answer or a calibration — and a result made for another grid is dropped, never previewed), the count line says how many cells are proposed / already walls, **Accept** = exactly one `EncounterState.paint_walls(cells, true)` (one log line, one `walls_changed`, one autosave) then `accepted(count)` (toasted), Cancel / Esc clears the preview. `apply_result(res)`, `set_sensitivity(v)`, `proposed_cells()`, `is_running()`. |
| `close_panels() -> bool` | Esc: closes an open wall-suggestion panel (the calibrate tool's Esc goes through the tool) |
| `set_active_tool`, `set_toggle_state` (also &"dock", &"fullscreen", &"smart_names", &"walls" → `walls_visible`, &"trees" → `trees_3d`), `set_selected_creature`, `set_view_mode` (fog is disabled in 3D with a tooltip; the view button offers the other table; 3D adds the ⋯ items "Crowded names only when selected or hovered" → `toggle_requested(&"smart_names")` and "3D trees" → `toggle_requested(&"trees")`, and the submenu "🧍 Mini size ▸ 70 … 130 %"; both tables have "🖼 Token outline ▸ Thin black / None / Original" — `TokenDisplay` settings, `HudTopBar.add_more_submenu`), `set_living_settings(effective)` (fills the popover; call after `map_ready` and on `living_analyzed`) | |
| `open_token_menu` | header (name, HP, AC, kind), Damage…/Heal…/Set HP…/Temp HP… (→ `open_hp_dialog`), Conditions ▸ (18, checkable, color icons + glyphs, descriptions as tooltips), Death saves ▸ ✓/✗/roll/Stabilize (PCs at 0 HP), Hide/Show, Initiative ▸ add/remove/roll/set…/clear, 📜 Character sheet… (player creatures; disabled with the reason when the creature is no character), ▲ Level up… (`TM_LEVEL_UP`, a character's; "(level 6 available)" when it may), ✨ Cast a spell… (`TM_CAST`: a character's spells, any SRD spell for a monster), 🔮 End concentration on … (`TM_END_CONCENTRATION`, while it concentrates), 🎨 AI token… (`TM_PORTRAIT`, a character's: `PortraitDialog`, §17.1), Edit creature…, Duplicate, Remove from map… (confirmed) |
| `open_effect_menu` | header (+ "until round N" / "N rounds left" for a spell), ⚡ Resolve <spell>… (`EM_RESOLVE`; a cast or placed spell, or a V1 preset named like an SRD spell), Resize ▸ grow/shrink + size presets, Rotate ▸ ±15°/±45° (cones/lines), Damage/Heal creatures in area… (HP dialog for everyone inside), Hide/Show, Remove |
| `open_map_menu` | Add creature here…, Place effect here ▸ category ▸ effect (and 📖 SRD spells ▸ level ▸ spell, the table ruleset's area spells: `HudSpells.place_spell`), Measure from here (→ `tool_requested(&"ruler")`; both controllers start measuring at the menu's cell for 5 s), Paint walls, Suggest walls…, Show walls (checkable), Clear walls…, Clear all effects…, Calibrate grid…, Fit, Animate map… |
| `open_hp_dialog(ids, mode)`, `open_creature_editor(id)`, `open_add_creature(cell)`, `open_enter_initiative(ids)` | `HpDialog` (Damage/Heal/Set HP/Temp HP, int or dice amounts rolled through the encounter, crit toggle, per-target preview, multi-target, Enter applies, amounts ≤ 9999), `CreatureEditorDialog` (every V1 field, 18-condition grid, death saves, token picker with thumbnails/search, add mode with auto-numbered names), `EnterInitiativeDialog` |
| `open_player_view_popup()` (📡 button; label shows the running state + client count), `open_animate_dialog()` (⋯ menu, map menu, popover "Full settings…") | |
| `open_character_sheet(character_id)`, `open_sheet_for_creature(creature_id)` (token menu, initiative row; a toast when the creature is no character) | `CharacterSheetDialog` through `Session.characters` and `Session.spells` (§17.1); an area cast from its Spells tab closes it and goes to the placement tool |
| `open_stat_block(c)` (📜 Stat block… on a monster's token or initiative row: `open_sheet_for_creature` of a non-player), `player_name(c)` (the character's `player`, "" = none) | `StatBlockDialog` (`src/ui/dialogs/stat_block_dialog.gd`, `bbcode(c, m)`): live AC / HP / conditions, then `AttackMath.monster_of`'s stat block (defenses, saves, skills, senses, traits, spellcasting, actions, bonus actions, reactions, legendary); no stat block = says so with the notes. `InitiativePanel.player_of` (set to `player_name`) puts "Mira  (Ana)" on a PC row and "Player: Ana" in its tooltip; the AI DM's snapshot gets `player` too |
| `spells_ui: HudSpells` | the HUD's spells (§17.2): `open_cast(creature_id)` (`CastSpellDialog`; after the cast an area goes to `place_map_effect`, an emanation is already placed — "moves with" or "stays there"), `open_resolve(effect_id)` (`ResolveSpellDialog`; monster save bonuses typed there are kept for the session in `typed_bonuses`), `open_level_up(character_id, parent := null)` (`LevelUpDialog`), `place_spell(spell_id, cell)` (circles and cubes at a cell land at once, cones and lines aim, `NO_CELL` follows the mouse), `static spell_menu(parent, name, ruleset, on_pick)` (level ▸ spell submenus), `static is_spell(e)`, `concentration: ConcentrationPanel` (bottom-left like the tool panels: one row per `Session.spells.concentration_check`; the table stays usable) |
| `show_dialog(d)`, `current_dialog() -> Window` | the HUD's one dialog slot (the open one closes) |
| `story_ui: HudStory` (top bar "📖 Story", rank 4) | the campaign at the table (§20): `toggle()`, `set_open(on)`, `refresh_context()`, `panel: StoryPanel` (left, under the top bar; `get_blocking_rects()` includes it while open; on the 2D table a map that was wholly in view is fitted beside it, else the view follows the free area and moves the party's and the active creature's tokens out from under it) |
| `dm_agent_ui: HudDmAgent` (top bar "🤖 AI DM", rank 4) | the AI co-DM (§23): `toggle()`, `set_open(on)` (opening it closes the Story panel and the other way round), `agent: DmAgent`, `panel: DmAgentPanel` (left, under the top bar, in `get_blocking_rects()`; the 2D table keeps the party in view as for the Story panel), `campaign()` (the open map's campaign encounter for the prompt, with `read`: the read-aloud texts read this session, `mark_read(i)` / `read_so_far(enc_dir)`, kept in memory); `read_out(text, index)` speaks a text now (📖 Story's 🔊 Read aloud); `_wire_voice` makes `show_read_aloud` speak (while 🔊 is on) and mark the text; after go_to_next_encounter the next table's agent is sent `BEGIN_TEXT` (read the first read-aloud text, then set the scene; not without a key); settings `dm_agent_language` ("en" \| "sl"), `dm_agent_model` |
| `open_rest_dialog(kind)` (&"short" \| &"long"; ⋯ "🏕 Short rest…" / "🛏 Long rest…"), `open_xp_award(chosen := [])` (⋯ "🏆 Award XP / milestone…"), `party_character_ids()` | `RestDialog` (with `Session.spells`: the rest's time passes on the table) / `XpAwardDialog` for the characters linked on the open map (§17.1). The dock's End combat opens the XP award, the characters who fought ticked, when one of them levels by XP |
| `confirm_remove_creature(id)`, `confirm_remove_effect(id)`, `confirm_clear_walls()`, `confirm_clear_effects()` | themed `ConfirmDialog`; both controllers route the Delete key here |
| `has_open_dialog()`, `accept_dialog()` (presses OK: tests, Enter) | |
| `show_toast(text, kind)` | compact, bottom-left corner (off the map center; stacked above an open tool panel), at most `MAX_TOASTS` = 3, 4 s; a repeated text bumps a "×N" counter and its timer instead of stacking; kinds info/success/warning/error; error texts repeat at most every 30 s |
| `get_blocking_rects() -> Array[Rect2]` | top bar + dock (when visible), viewport coordinates |
| `is_text_input_focused() -> bool` | LineEdit/TextEdit focus, or a HUD dialog / popover / player-view popup / animate dialog open |

Also: every HUD/dock `BaseButton` has `focus_mode = FOCUS_NONE` (Space never re-presses a button);
the top bar moves buttons into its ⋯ menu when the window is narrow; the HUD sets
`get_tree().root.theme = ThemeBuilder.create_theme()` when the root has none (popups, tooltips and
dialogs share it); the theme's default font carries explicit symbol/emoji fallbacks
(`ThemeBuilder.app_font()`, one system-font lookup per process instead of one per control); the
title shows `map (cols×rows · grid: <source>)` (`auto 97%`, `file name`, `DM`, `⚠ saved size ignored`, …;
the tooltip carries `MapCalibration.describe`) and READ-ONLY for an unreadable or wrong-shaped config. Public members
used by the controllers / tests: `top_bar` (`HudTopBar`), `dock`, `dock_button`, `effects_button`,
`player_view_button`, `living_popover`, `tool_buttons`, `toggle_buttons`, `title_label`, `view_mode`,
constants `TOP_BAR_HEIGHT`, `NO_CELL`, `ZOOM_STEP`, menu id enums `TM_*`, `EM_*`, `MM_*`.

### 14.2 `CombatDock` (`src/ui/hud/combat_dock.gd`, `class_name CombatDock extends PanelContainer`)
Header (round + active creature, collapse) and tabs Initiative | Dice | Log. Binds to
`Session.encounter` automatically (and re-binds on `Session.encounter_started/ended`);
`bind_encounter(enc)` before it enters the tree binds another encounter instead.
`place_right_of_window(top, margin, width)` anchors it inside the window; `set_collapsed(on)` /
`is_collapsed()`; `set_selected_creature(id)`. Signals `creature_activated(id)` (row click),
`message(text, kind)` (toasts), `collapsed_changed(bool)`, `hp_dialog_requested(ids, mode)`,
`edit_requested(id)`, `initiative_dialog_requested(ids)`, `remove_requested(id)`, `sheet_requested(id)` (row menu
"📜 Character sheet…", player creatures), `combat_ended(creature_ids)` (End combat; the player creatures that were in it)
(the HUD answers them with its dialogs). The same dock serves the 3D table.
- `InitiativePanel` (`initiative_panel.gd`): Start/End, Roll NPCs, Players… (enter-rolls dialog,
  opened automatically when PCs are pending), ◀ / Next ▶, rows keyed by id (updated in place, never
  rebuilt while typing): active ▶ + green, PC blue / NPC red / dead grey (skipped), pending PCs amber
  "(roll?)", condition glyph badges, HP, inline initiative field (Enter sets / empty clears → 
  `encounter.set_initiative`, focus is released afterwards), click selects + centers, double-click
  edits, right-click row menu.
- `DicePanel` (`dice_panel.gd`): quick buttons d4–d100 + 2d6, Adv/Dis toggle (rewrites plain d20
  terms only), modifier, expression box (Enter rolls and releases the focus so the table's hotkeys
  work again), red "Error: …" (invalid input never rolls), big result (crit green / fumble red),
  history (50). `roll(expr) -> DiceRoller.RollResult` logs through `encounter.roll_dice(expr, "DM")`.
- `CombatLogPanel` (`combat_log_panel.gd`): colored [TYPE] badges, timestamps, filter over all 19
  types, search, follow toggle, confirmed Clear, entry count.

### 14.3 2D tabletop (`src/tabletop/`)
`TabletopController` renders `Session.encounter` (falls back to `Session.resume_last_encounter()`,
else the launcher): view nodes keyed by id — `tokens: {id: TokenItem}`, `effect_items: {id:
AreaEffectItem}`; it listens to every encounter signal (disconnected in `_exit_tree`: the encounter
outlives scenes) and never mutates the model directly. Map: `MapLayer` (still, GIF, video with
poster → video swap, living map) → `map_ready(px)` → `Session.set_map_pixel_size(px)`; `map_failed`
→ dark placeholder board of cols×rows + toast; `map_decided` is true once either arrived (tests
wait for it). Living map: per-map `maps[file].living` overrides applied at load (global default
`living_map_default`), the analysis runs even while off so the ✨ popover shows this map's values,
L / the ✨ button toggle, popover patches and the Animate dialog's saved overrides are applied and
persisted through `Session.set_map_setting("living", …)`.
Input: GUI first; presses in `_unhandled_input` reach one tool state machine (`TabletopTools`,
`tools`; `begin_place_effect(e, aim_only)` places a built effect such as a cast spell's area): `&"select"` (click selects, drag moves with the 5-10-5 movement range and the real path,
out of range → nearest reachable cell, Shift = DM free move (every move before combat: setting up the scene), right-click cancels a drag, empty drag /
middle = pan, wheel = zoom at the cursor), `&"walls"` (W: left stroke paints or erases — the first
cell decides — right stroke erases, Bresenham fill, live preview, exactly one `paint_walls` per
stroke), `&"ruler"` (R: drag measures with the diagonal rule; the map menu's "Measure from here"
measures from that cell with the end following the mouse until a click, `tools.start_ruler_at`),
`&"place_effect"` (preview follows the mouse; circles / even cubes snap to intersections, odd cubes
to cell centers; cones / lines: origin then aim in 15° steps, Shift free; wheel = ±1 square;
affected creatures highlighted; "Place effect here" places circles / cubes at once), `&"calibrate"`
("Calibrate grid…": the HUD's `GridCalibrationPanel` opens; a left drag is the `&"measure"` gesture whose
rectangle goes live to `hud.calibration_panel.set_rect` and the `CalibrationOverlay` (rectangle with its
N × M cells, the candidate lattice in gold over the map); right-click or Esc drops the rectangle, then leaves
the tool; the panel's Apply & save changes the geometry, nothing moves before). Gestures keep
their motion and release in `_input` (a drop over the HUD still ends them) and are cancelled when
the window loses focus. Right-click: token → `hud.open_token_menu`, effect → `hud.open_effect_menu`,
empty → `open_map_menu(cell, pos)`. Hotkeys (no echo, not while typing or while a HUD dialog is
open): G W (Shift+W show / hide walls) R V N L F, Space / Shift+Space (centers only when the new active creature is off
screen), Home/0, +/-, arrows pan, Delete → `hud.confirm_remove_creature/effect`, Esc = text field →
gesture / placement / measurement → tool → selection → launcher; no WASD. Fit-to-screen fits the map
plus off-grid tokens into the area left by `hud.get_blocking_rects()`; showing / hiding the dock
shifts the view instead of re-fitting.
Tokens (`TokenItem` + `TokenOverlay`, `TokenHpBar`, art from `TokenArt`): footprint-sized base
(PC blue / NPC red / summon color / Dead grey), art sized by `TokenDisplay`, HP bar, constant-size name
pill, condition glyph badges (6 + "+N"), Dead ✕, hidden = 45 % + eye badge, active-turn aura,
selection ring, floating damage / heal numbers, initials on the base when the art is missing.
`TokenDisplay` (`src/tabletop/token_display.gd`): the remembered "Token outline" (Thin black / None / Original, ⋯ menu,
docs/MEDIA.md §3a) and 3D "Mini size", `events.changed(&"outline" | &"mini_size")` that open tokens, standees and the
player view follow, and the size rules for all views: the drawn part of the art (trimmed, so padding in the PNG
does not matter) spans `content_cells_2d(c)` = 0.85 of the footprint (Tiny 0.5) — PCs and monsters of a size class
draw the same size; V1's 200-400 % (big art) and 50 % (familiars) count as the class; otherwise `token_scale` only
nudges, down to 80 % and up at a tenth of the rate, at most 125 %; a PC never grows from it (V1's 140-200 % party
sizes only made padded art fill a cell).
Effects (`AreaEffectItem`, `EffectShapes`): 5e templates at any rotation, V1 catalog
(`AreaEffectsCatalog`, 30 entries), hidden = translucent + dashed, animations only while visible; the
name pill sits above the template, or below / left / right of it when a creature (with its own name
pill) stands on that edge (`blockers` callable from the controller, redrawn on creature moves).
Hidden areas (`HiddenAreas`, `Session.hidden_areas`): the DM's cover over what the players have not discovered,
`EncounterState.hidden` (Vector2i -> true; `paint_hidden(cells, on)` one `hidden_changed` per stroke, `set_hidden`,
`is_hidden`, `is_covered(c)` = every footprint cell covered, `reveal_around(cell, radius)` uncovers within the radius
where the straight line crosses no wall, the wall cells themselves included). Saved apart from the encounter in the
map's entry `maps[file].v2_hidden` ([[x, y], ...]; `Session.flush_hidden`, 0.5 s after a change and on leaving).
Auto-reveal (setting `hidden_auto_reveal`, default on, `Session.set_auto_reveal`; radius `hidden_reveal_ft` 15): a
party-side creature (`HiddenAreas.is_party`) that moves uncovers what it sees; Cover the whole map keeps the party's
surroundings uncovered. 2D: `HiddenLayer` (dim violet for the DM), the cover tool (H, 🌑 Cover: strokes like the
walls tool, Shift+drag a rectangle); 3D: `Cover3D` tiles and the same tool; the ⋯ and map menus: Cover / Reveal the
whole map, Reveal around the party as it moves. Phones, TV and the shared page get `hidden_cells` in the state and draw
them black over the map (below grid, tokens and effects); creatures wholly under the cover, effects centred in it and
their initiative rows are left out; a move into a covered cell is refused (`covered`).
Fog (`FogOfWarManager`): translucent DM darkness, vision lights only for living PCs / summons
(`vision_radius_ft`), occluders rebuilt on `walls_changed`. `WallLayer`: while playing every wall run is a
translucent stone-grey fill with one crisp dark + light outline per run edge (`outline_loops()`, from
`WallLayer.trace_outlines(cells)`; constant on-screen width through `set_view_scale`), the walls tool draws bold
per-cell boxes; `set_walls_visible(on)` hides them while playing (setting `walls_visible`, both tables; the
walls tool still shows them). `WallLayer.set_suggestion(cells)` draws the wall-suggestion preview (blue) from
`hud.wall_suggestion_changed`.
Exit (`_exit_to_launcher`, Esc chain, HUD Exit): `Session.goto_launcher()`; when it returns an
error the encounter stays open and `SaveFailureDialog.show_in(...)` offers Retry / Save a copy… /
Discard; `Session.quit_blocked` opens the same dialog for a refused window close. An unreadable
adventure config is toasted (`Session.adventure_load_error`).
Public surface (tests, tools): `encounter`, `tokens`, `effect_items`, `hud`, `tools`, `camera`,
`map_layer`, `board`, `map_backdrop`, `grid_overlay`, `wall_layer`, `range_overlay`,
`ruler_overlay`, `placement_overlay`, `calibration_overlay`, `fog`, `selected_id`, `selected_effect_id`, `names_visible`,
`map_decided`; `place_effect(name, cell := NO_CELL)`, `drop_effect(item, center_cells)`,
`begin_token_drag(id)`, `drop_token(anchor, free_move := false)`, `select_creature(id)`,
`select_effect(id)`, `set_tool(t)`, `open_map_menu(cell, pos)`, `token_at(world)`,
`effect_at(world)`, `screen_to_world` / `world_to_screen`, `geometry()`, `make_pathfinder(id)`.

### 14.4 3D tabletop (`src/tabletop_3d/`)
`Tabletop3DController` renders `Session.encounter` with the SAME `TabletopHUD`
(`hud.set_view_mode(&"3d")`: fog is 2D-only, everything else works): `standees: {id:
StandeeMiniature}`, `effect_items: {id: AreaEffect3D}`, `walls: Walls3D` (all wall cells as one
mesh: stone sides + map-textured caps, rebuilt on `walls_changed`, stroke highlight; `set_blocks_visible`
follows the `walls_visible` setting, the walls tool shows them anyway), `board:
Board3D` (a hidden `MapLayer` in a SubViewport feeds the board, so video maps and the living map
animate; poster or dark board on failure, never empty; grid overlay), `rig: CameraRig3D`
(orbit / pan / zoom, glide to a creature, fit into the HUD-free area), `overlay:
MovementOverlay3D` (reachable tiles, path ribbon, distance badge, ruler), `placer: EffectPlacer3D`
(the 2D snapping and aiming rules; `begin_effect(e, origin_fixed)` for a built effect such as a cast spell's area), `pointer: PointerTools3D` (one state machine: select / drag
through `Session.make_pathfinder`, pan / orbit, right-click menus, wall strokes on the ground with
the first-cell rule, ruler incl. "Measure from here", effect placement). 1 unit = 1 cell, board =
`geometry.map_px / geometry.cell_px` (map aspect kept). Standees: footprint-sized base colored by
side, art cropped to its drawn part and facing the camera, HP / temp bar, condition glyph badges,
Dead ✕ + lying flat (also Unconscious / Prone), translucent when Invisible / hidden, turn and
selection rings, effect highlight, name plate (neighbours within two cells on one row alternate two
plate heights, `set_name_tier`; with `smart_names` — setting `names_3d_smart`, ⋯ menu — a *crowded* standee,
one with another footprint center within `CROWD_CELLS` 1.6, shows its name only while selected, hovered
(`set_hovered_standee`, from the pointer's hover in the select tool), dragged or on its turn: `set_crowded`,
`set_hovered`, `set_smart_names`), floating damage numbers, alpha-accurate picking. Figure size: `TokenDisplay.mini_box`
(Medium 1.3 cells tall on a 0.8-cell base, Tiny 0.65, Small 1.0, Large 2.2, Huge 3.0, Gargantuan 3.8, width limited,
times the ⋯ "Mini size" 70-130 %); the art arrives from `TokenArt` and follows the "Token outline" setting live. 3D figures:
`TokenFigures` (src/media) finds a glTF binary for the token — `<stem>.glb` beside the token file, else
`BASE/_figures/<token folder name>/<stem>.glb` (V1 skips `_` folders) — loads it on a worker (`request(token_path, cb)`,
cached per file stamp) and normalizes it (feet on y = 0, centered, facing +Z). With the ⋯ "🗿 3D figures" setting on
(`TokenDisplay.figures_enabled()`, `figures_3d`, default on) the standee shows the figure instead of the art: scaled to
the `mini_box` height (aspect = widest side / height), fixed facing (it does not turn or lean with the camera), lying
on its back when Prone / Unconscious / Dead, a multiply overlay for the dead / petrified tint, `transparency` for hidden
/ Invisible, an additive red hit flash; picking uses its box. The figures are made off-line (image-to-3D on the DM's server), never by the app. Effect labels sit
just past the template's south edge, off the creatures inside it. `Walls3D.show_suggestion(cells)` /
`clear_suggestion()` draw the wall-suggestion preview as translucent blue blocks (`suggestion_count`).
Trees (`trees: Trees3D`, `TreeMeshes`): low-poly conifers, broadleaf crowns and shrubs on the map's tree canopies
(`CanopyFinder`, src/media/analysis: dark or richly textured green blobs at least 0.8 cell round, not lawns, crop rows,
bushes, water or banks; none on interiors with a dark void), sized from the canopy (a forest is filled with spaced
crowns), seeded by the file name, coloured from the paint under the crown, one MultiMesh per species, wind sway in the
vertex shader (the living map's wind while it animates); trunks never on walls (re-placed on `walls_changed`; a tree's
look is seeded by its place, so the others keep theirs); where creatures stand does not matter, so the forest is the
same every time the table opens. Crowns over a standee, or between the camera and any standee's head or middle (the
selected / dragged / active standee's feet too), fade to a one-layer translucent shell; picking ignores trees. ⋯ "3D trees": on by
default where canopies were found, the DM's choice is kept per map in the adventure entry's `scan_data.v2_3d.trees`
(V1's launcher keeps `scan_data`).
Living map: `maps[file].living` at load, L / ✨ toggle switches the board to the SubViewport
texture, popover patches and saved overrides are applied and persisted like 2D. Hotkeys, Delete
(HUD confirmation), Esc chain, exit / `SaveFailureDialog` and `quit_blocked` as in 2D; arrows pan.
Player-view moves arrive as `creature_changed(&"position")` and glide the standee.
Public surface: `NO_CELL`; `hud`, `rig`, `board`, `walls`, `overlay`, `placer`, `pointer`,
`standees`, `effect_items`, `trees`, `tool`, `selected_id`, `selected_effect_id`; `set_tool(t)`,
`place_effect(name, cell)`, `pick_standee(screen)`, `pick_effect(ground)`, `select_creature(id)`,
`select_effect(id)`, `move_effect_to(item, center_cells)`, `open_context_menu(screen)`,
`view_center_cells()`, `cell_in_bounds(cell)`.

### 14.5 Launcher + asset scanner
`AssetScanner` (default base = `ConfigManager.get_base_dir()`): grid dims via
`GridGeometry.resolve_dims(file, adventure_maps, img_px)` with `adventure_maps` = `maps` of
`map_library/config.json`; `resolve_dims(file, img_px)`, `adventure_maps`; statics `is_map_file`,
`is_video_path`, `poster_path_for`, `load_map_preview` (image or `<video>.poster.jpg`).
`AssetScanner.adventure_error` is non-empty when `map_library/config.json` exists but cannot be read
(the launcher's map info label says so).

**Launch semantics** (`LauncherUI` implements them; every launcher must keep them):
- The Encounter tab's rows ARE V1's adventure-config `tokens` / `player_sprites` entries (keyed by
  file name, read from and autosaved to `map_library/config.json` through
  `ConfigManager.update_adventure`); the selected map folder's saved creatures are listed separately
  ("Saved creatures: N", per row "N saved"). The launch button reads `Launch 2D (N saved + M new)`.
- Launch = `Session.start_encounter(map, spin dims, rows, [], keep_unlisted = true)`: the map-dir
  config is RE-READ at launch (not the snapshot taken at selection) and the rows only ADD or
  REUSE. Launching NEVER deletes saved creatures: a transient/empty read at selection, creatures V1
  added after the roster was listed, a removed row, a lowered Qty (the spin box cannot go below the
  saved count) or "Clear Roster" (= "add no launcher creatures") all leave the saved creatures
  exactly as they are — id, HP/max, temp HP, conditions, initiative, position, notes, sheet; only a
  size the DM picked for a row applies to that token's creatures.
- Qty above the saved count adds new creatures (row name/HP/AC/PC, size inherited from the saved
  copies unless picked); an unchanged roster changes nothing and writes nothing.
- Removals keep the rows in step so a removed monster never comes back on the next launch: a creature
  removed on a table opened with rows lowers its token's row Qty to what is left of that token on the map
  (Session, Qty 0 = V1's hidden row); "Remove from the map" in the launcher lowers the row by the number
  removed and drops it at 0.
- Deleting saved creatures happens ONLY through the explicit, confirmed
  `Start fresh (remove N saved creatures)…` button: it re-reads the file, lists every name in a
  confirmation dialog, then `Session.start_fresh_encounter(...)` writes `config.json.bak-<unix>`
  (last 5 kept; refused when the backup fails), removes them, logs the names and launches with the
  rows as brand-new creatures. Grid dims: adventure `maps[file]` override first, then the file
  name (V1 semantics).
- `Restore unsaved changes…` appears when `RecoveryStore.list_unsaved(folder)` is non-empty (a save
  failed when a table was left and no save succeeded since): it restores the newest copy through
  `Session.restore_recovery` (current file backed up first) and re-reads the roster. A successful
  save (also the dialog's Retry) removes the copies of that session.
The launcher re-selects the last selected map on start (settings `launcher_last_map`, else `last_map_path`: exit → relaunch).
- Characters (`CharactersTab`, §17): the table-wide characters with name, player, class / level, rules, sprite and
  advancement ("▲ Level 4 available", else "Milestone" / "XP 1,200"); "Adopt the party (N)…" (confirmed, lists the rows),
  New… (the new-character wizard, `NewCharacterDialog`, §17.1; its token can join the party rows: a new `pc_` file is picked up by
  a rescan), 🎨 AI token… (`PortraitDialog` for the selected character, §17.1), 📜 Sheet… and a
  double-click (`CharacterSheetDialog` away from a table), Party ▾ (Short rest…, Long rest…, Award XP / milestone… for every
  character, the party rows' ticked) and Edit… (`CharacterEditDialog`: name, player, rules, species and
  lineage, class and level, max HP and AC entered or from the rules, sprite from player_sprites; another
  character's (also an AI token) only with "Use a copy" (`copy_check`, basics `copy_of`): `Launcher._save_character` calls
  `PortraitFiles.copy_token(src, id, name, records) -> {ok, error, file, files, portrait}` (its own pc_ file, the 3D
  figures via `copy_figures(src, dst)`, an AI token's portrait and "portrait" entry with the consent, cost 0,
  `copied_from`; refused while the character has its own AI token); "Custom…" ids for options outside the ruleset; a rolling `character.json.bak-<unix>` first). Party rows
  whose sprite is a character's show its name, level, HP and AC read-only (`AdventureRoster.apply_characters`, which
  also moves a row on an earlier sprite to the current one) and are autosaved as V1's 7-key rows.
- Launch with characters: when the classic app changed characters on the map (`Session.pending_character_edits`),
  `CharacterEditsDialog` asks first: take over V1's changes, keep the characters, or decide later (Esc).
- Campaign (`CampaignTab`, the sixth tab, §19): campaigns in `BASE/campaigns`; its Run goes through
  `_run_campaign_encounter` (the same character-edits question, then the table). While it is shown the bottom bar's launch
  buttons are hidden and the header names the campaign and encounter; the launcher opens on it when the last map opened was
  a campaign map.
- Grid calibration (`MapDetailPanel`): selecting a map resolves its calibration like the Session does (saved >
  cached detection > V1's grid while `MapCalibration.detect_job` runs through `Media.run_async`); the preview
  draws the calibrated lattice (gold while editable, with the origin marked), a status line names its kind
  (`MapCalibration.kind_label`: detected / from file name / rotated / crop / default / your calibration), cell
  size, cols × rows and confidence (green = detected, amber = the saved WxH is ignored because it does not fit,
  gold = adjusted here; the detector's notes are its tooltip). Controls: cell size − / + (0.1 px; Shift 1 px,
  Ctrl 0.01 px), origin ◀ ▶ ▲ ▼ (1 px; Shift 5, Ctrl 0.1) and a drag on the preview (`MapGridPreview.editable`,
  `origin_dragged`), ⇄ Swap, **Auto-detect** (`autodetect_requested` → the launcher resolves again ignoring a
  saved calibration; the answer is shown as an edit), **Other grids ▾** (the detector's candidates with their
  cols × rows and confidence, half / double cells, the file name's grid, V1's default), **Reset** (drops the
  edits and resolves again; "Forget saved grid" when the shown grid is the saved one: `reset_requested(true)`
  → `MapCalibration.clear_saved` + resolve) and **Save calibration (C×R)** (`calibration_confirmed`; the
  `keep_btn`: `MapCalibration.save` = `scan_data.v2_grid` + `w/h`). Edits (`edit_calibration`, `nudge_cell`,
  `nudge_origin`, `swap_dims`, `use_cell_size`) never touch the Cols/Rows spin boxes or the file until saved;
  `resolved` / `edited` tell them apart. Editing Cols/Rows is the DM's own grid: saved as `w/h` and `v2_grid`
  with source `dm`. The spin boxes keep V1's meaning (`width / cols` from the corner).

### 14.6 Tools
`tools/capture/capture.gd` (+ `capture_suite.gd`): developer screenshots (launcher tabs, 2D, 3D) on
`user://capture_fixture` (fresh copies of map_library/config.json + Forest + Dungeon, token folders
linked read-only, own settings file, the party adopted as characters). Needs a display (Xvfb on headless machines):
`godot --path . -s res://tools/capture/capture.gd -- [launcher|monsters|party|characters|character_edit|character_question|preview|tabletop|tabletop_3d ...] [--out=<dir>]`
(`character_question`: the launch question after a simulated V1 sheet edit).
`tools/walkthrough/walkthrough.gd` (+ `walkthrough_suite.gd`): plays a whole DM session on
`user://walkthrough_fixture` (launcher → 2D with every tool, dialog and the player view → 3D → 2D →
exit → relaunch → the Swamp video map) and saves a screenshot per step, printing OK / FAIL lines for
each expectation: `godot --path . -s res://tools/walkthrough/walkthrough.gd -- --out=<dir> [--browser] [--skip-video]`
(`--browser` connects a real headless Chromium through `tests/net/browser_probe.py`).
`tools/capture/feature_shots.gd` (+ `feature_shots_suite.gd`): the calibration and wall-suggestion UI on a fixture
of the Cave, Temple and Forest maps (`user://feature_fixture`): the launcher panel on Underground Outpost and
Witchs Herbgarden, the 2D calibrate tool mid-drag, wall suggestions on both tables, 3D with the accepted walls, a
busy 3D board (crowded names hidden / all shown), toasts — `godot --path . -s res://tools/capture/feature_shots.gd -- --out=<dir>`
at the window's resolution (`shot <script> 1280x720` / `1920x1080`).
`tools/capture/sheet_shots.gd` (+ `sheet_shots_suite.gd`): the character sheet of a caster and a martial of each edition (at
the table and in the launcher) and a Features tab, the Short and Long Rest dialogs, the XP award and the new-character picker on
`user://sheet_fixture` (four characters linked to the Forest's party creatures by their earlier sprites):
`godot --path . -s res://tools/capture/sheet_shots.gd -- [shot ...] [--out=<dir>] [--tag=<file suffix>]` at the window's
resolution (a display is needed: Xvfb at 1280×720 and 1920×1080).
`tools/capture/portrait_shots.gd` (+ `portrait_shots_suite.gd`): every step of the new-character wizard, the consent screen,
the webcam dialog on a synthetic camera, the AI token's request card and review (the local mock), the Characters tab and the
AI token dialog (no key, a stored consent offered, Delete after a withdrawal, the pick for a character with no earlier
token), on `user://portrait_fixture` (a real player_sprites folder with copies of library sprites): `shot <abs
path>/portrait_shots.gd 1280x720 -- --out=<dir>` (docs/MEDIA.md §12). `tools/portrait_ab/portrait_ab.gd`: the one paid A/B test of the image models on
your own photo (docs/MEDIA.md §12; nothing is sent without `--adult` and `--confirm-usd`).
`tools/capture/spell_shots.gd` (+ `spell_shots_suite.gd`): the level-up wizard's steps (class with multiclass warnings, hit
points, a 2024 fighter's feat and weapon mastery, a wizard's spellbook and prepared spells, the review), the cast dialog, a
Fireball being placed over the monsters, its Resolve dialog and the Concentration panel, on `user://spell_fixture` (four
characters on the Forest map): `godot --path . -s res://tools/capture/spell_shots.gd -- [shot ...] [--out=<dir>] [--tag=…]`.
`tools/capture/campaign_shots.gd` (+ `campaign_shots_suite.gd`): the Campaign tab (no campaign, an encounter in progress,
an unprepared one), the import review, the grid dialog, the new-campaign dialog, a run on the 2D table, End encounter and the
award, on `user://campaign_fixture` (library map copies posing as a map pack with a gridded twin, four characters):
`godot --path . -s res://tools/capture/campaign_shots.gd -- [shot ...] [--out=<dir>] [--tag=…]` (a display is needed).
`tools/capture/progress_shots.gd` (+ `progress_shots_suite.gd`): a campaign's progress (§20) on `user://progress_fixture` (a homebrew
campaign on library map copies, four characters, a past session and a running one): the session start and end dialogs, the
Campaign tab's session bar, every page of the progress window, the read-aloud editor and the Story panel on the 2D and 3D tables:
`shot <abs path>/progress_shots.gd 1600x900 -- [shot ...] [--out=<dir>] [--tag=…]`.
`tools/capture/stand_in_shots.gd` (+ `stand_in_shots_suite.gd`): the AI map dialog (§21) on `user://stand_in_fixture` (a homebrew
campaign whose encounters have no map; the local Gemini mock answers with a library map, a draft, a final and one with grid
lines of its own; a synthetic photo of a pencil sketch): the ＋ Map ▾ menu, the dialog as it opens, with the sketch and an
approved price, the review with two pictures, the grid choice, after saving, and the Campaign tab with the new map:
`shot <abs path>/stand_in_shots.gd 1600x900 -- [menu|start|sketch|review|lines|saved|campaign ...] [--out=<dir>] [--tag=…]`.
`tools/capture/template_shots.gd` (+ `template_shots_suite.gd`): the 📚 picker, the Campaign tab and installed ready-made
encounters at the 2D table (§22) on `user://template_fixture`. `tools/capture/template_night_shots.gd` (+
`template_night_shots_suite.gd`): The Witchwood Road installed for four characters on `user://template_night_fixture` (token
copies, the template maps as file links): the Campaign tab with 📚 Ready-made open, the Campaign tab on The Fallen Oak (the
loot and milestone rows) and its End encounter dialog, and the first encounter at the 2D table with the Story and Phones panels
at the window's size, then a phone at 390 × 844 in headless Chromium (the Handouts tab with a template handout, Burning Hands
aimed at a wolf with a friend inside): `shot <abs path>/template_night_shots.gd 1280x720 --
[picker|campaign|end|table|phone_handout|phone_aim ...] [--out=<dir>]`.
`tools/campaign_templates/generate_map.gd` and `generate_token.gd` (+ `template_art_run.gd`): a ready-made campaign's own
battle map and creature tokens (paid, run by hand; docs/MEDIA.md §13). Every call is reserved in a spend ledger first and
committed with its real cost; `--dry-run` writes the prompt (and the layout sketch) and sends nothing:
`godot --headless --path . -s res://tools/campaign_templates/generate_map.gd -- <template id> <chapter.encounter>
--ledger=<ledger program> [--sketch] [--again] [--model=gemini-3.1-flash-image] [--size=2K] [--dry-run] [--out=<dir>]`;
`… generate_token.gd -- <template id> <chapter.encounter> <creature> --ledger=<ledger program> [--again]
[--model=gemini-3.1-flash-image] [--size=1K] [--dry-run] [--out=<dir>]`. `template_preview.gd -- [id …] --characters`
prints every ready-made build's choices, options, HP, AC and problems.
`tools/rules_import/` (Python 3 + PyYAML + poppler, development only, never run by the app): builds `res://data/rules/` (§16)
from pinned upstream commits, `python3 tools/rules_import/import_rules.py --cache <folder outside the project> [--keep-cache]
[--pdf]`; the downloads are deleted afterwards unless `--keep-cache`. `srd_pdf.py --cache <dir> --write|--verify` reads the
class tables, XP and multiclass tables, class spell lists, subclass spell tables, spell headers and two facts of each spell's
text (a consumed material, half damage on a successful save) from the official SRD PDFs into
`tools/rules_import/reference/<ruleset>.json` (with the SRD's CC-BY attribution); `test_import.py` checks the generated data
against those files (no network). A spell's save outcome follows its SRD text; where the datasets disagree the import stops
until the spell is decided by hand in `curated_<edition>.SAVE_SUCCESS` (spells with several saves keep their first).
`monsters_pdf.py --cache <dir> --write|--verify` reads every monster stat block of both PDFs (pdftohtml's bold and italic runs
mark labels and names) into `reference/<ruleset>.monsters.json`: the numbers, and per trait or action its name, the numbers in
its text and a hash of its wording. The import (`monsters.py`, entry numbers by `monster_text.py`) ships the PDF's stat
blocks and checks them field by field against the datasets (Open5e srd-2024, 5e-database 2014): a difference stops the import
until it is listed in `curated_monsters.REVIEWED`; `test_monsters.py` checks the shipped monsters against the reference and
30 stat blocks read off the PDFs by hand.
`tools/lint/lint.sh [res://x.gd ...]`: strict lint — a temp copy of the project with every GDScript
warning promoted to an error, compiled after the autoloads exist (so `Session` users are checked;
`--check-only -s` cannot). Default: every script under src, tests and tools; exit 1 on any problem.
Keep it at 0 ("no new warnings").

## 15. Tests
`tests/run_tests.sh [filter]` runs every `tests/**/test_*.gd` headless (env `GODOT`, `TEST_TIMEOUT`; it
exports `DND_ASSETS_READONLY=1`, see §13; it unsets
`GEMINI_API_KEY` and points `GEMINI_BASE_URL` / `VEO_BASE_URL` at a closed local port, MEDIA.md),
prints one line per script (plus the script's `SKIP` lines: `skip(what)` reports checks that cannot run on this
machine, they are not passes) and a summary, and exits non-zero when any script fails (non-zero exit, a
`FAIL` line, no `PASS` line, timeout or a script error). `tests/io/test_datasafety.gd` holds the
data-safety regressions (transient reads, merge-on-save, external pull, wrong shapes,
temp files/symlinks/permissions, backups, recovery copies, literal round trips, Session max latency /
backoff / poll / exit / fresh). `tests/io/test_link_safety.gd` links a folder outside the sandbox into an installed
campaign (encounter and chapter), the job and cache folders and a map pack, and checks that it keeps every byte — and the
library map behind the encounter's link its MD5 — through a player version, an AI map replacing the linked map, a map-pack
import, Start fresh, a generated token, job and cache pruning, the installer's clean-up, copying and deleting the encounter
and the campaign, and deleting the whole sandbox (`SafeFiles`, §13.4). `tests/test_walls_by_map.gd` covers the per-map walls (isolation, the inherited
list and its seeding, empty entries, V1's `walls` byte-identical, merge-on-save and the poll with concurrent V1 /
V2 edits, recovery copies, wrong shapes, launcher rewrites of maps directly in map_library — the copies, the
restore, V1's list back on inheriting maps —, animated versions); its suite `walls_by_map_suite.gd` switches maps through the launcher on the 2D / 3D tables.
Write tests as `extends "res://tests/lib/assertions.gd"` with `_initialize() -> _run.call_deferred()`, `section()`, `check()`, `check_eq()` (deep, strict types),
`finish()`. Files go to `user://test_sandbox` (`sandbox_abs()`, `reset_sandbox()`, `copy_file()`);
the real asset tree is read-only (`world_file()` / `asset_file()`). Fixtures generated from V1 Python live in
`tests/data/`. `tests/test_calibration.gd` covers `MapCalibration` (formats, the adjustments, precedence on
synthetic and library images, the cache, persistence with V1 keys intact incl. `clear_saved`, the Session flow
incl. `reset_grid_calibration`); the 2D suite drives the calibrate tool (rectangle → candidate → Apply & save,
Auto-detect, Reset) and the wall suggestion end to end on a synthetic void-room map (39 boundary cells, the
slider, Fill void = 183 cells, one `paint_walls` on Accept, Esc cancels, the map type re-run) plus the wall display
(merged outlines, view scale, show / hide from the ⋯ and map menus and Shift+W, remembered), the 3D suite the
suggestion blocks, Accept, hidden wall blocks and the crowded name plates, `tests/analysis/test_wall_suggester.gd`
the dungeon and outdoor evidence on synthetic scenes (a cottage's walls on grass with its door open, outlined
boulders next to dirt, a pond and a bush) and on library maps, `tests/analysis/test_canopy_finder.gd` the tree canopies
(a synthetic map's canopies vs. its lawn, path, pond, lily pads, crop rows and bush; walls; seeds; counts on
the forest maps, none on interiors), `tests/tabletop_3d/test_trees_3d.gd` (+ `trees_3d_suite.gd`) the crown fading, the
⋯ toggle and its per-map choice on the 3D table, `tests/tabletop/test_wall_outlines.gd` the outline
tracing, the launcher suite the panel's controls (nudges, drag, Other grids, Swap,
Save, Forget, Auto-detect), `tests/io/test_datasafety.gd` the recovery store's millisecond stamps (a copy from
the same second as this process's save is superseded; an external write only by whole seconds). The 2D / 3D
suites place tokens on a grid with an origin, `tests/net/test_e2e.gd` checks the browser against Underground
Outpost's detected grid, and the Witchs Herbgarden fixture (saved 20×20 that does not fit) resolves to 32×22
everywhere. Anything touching UI/tabletop classes lives in a suite (`tests/suites/*.gd`,
`func run(t)`, may await) started with `await run_suite(path)` (rule 0.7): `test_hud.gd` →
`hud_suite.gd` (contract + behavior), `test_scenes.gd` → `scene_suite.gd` (2D/3D/launcher on the
Session, view switches, autosave, video maps, read-only configs, roster semantics). Point
`ConfigManager.base_dir_override` at a sandbox to give the launcher a whole fake asset tree.
`tests/media/test_token_art.gd` (+ `token_art_suite.gd`) covers the token art: rim removal on synthetic stickers (inner
whites kept, the thin outline), the guards, the cache, the size rules (a padded PC and a monster draw the same size, 3D
heights per size class, Mini size), the settings, the bytes `/token/<id>` serves and the ⋯ menu on both tables.
`tests/test_characters.gd` covers the character store (paths, ids, rev, the exact round trip, unknown keys and number
literals kept, unreadable / newer / foreign files never written, the .gitignore guard, off during test runs), the record
basics, adoption of the frozen party rows and of a copy of the live `map_library/config.json`, creature matching, the roster
merge of character rows and the V1 sheet mirror; `tests/test_character_sync.gd` the Session side: linking without duplicates, the first
table seeding the state, carry-over between two maps (HP, temp HP, 0 HP / Unconscious, Dead, Exhaustion; other conditions
stay), the DM's edits at the table, V1's sheet dialog stripping the mirror (re-link by sprite, live fields taken over,
level / AC asked, apply and discard), start fresh / resume, a newer-format file only read, a read-only file reported once,
and every live config (sandbox copies) linked and read back. `tests/test_character_v1.gd` the classic app next to
the characters: a session played only in V1 (HP, death, death saves) taken into the characters, asked when the character
was played elsewhere since or on a map not opened before, never reverted; an unwritable character file holding the exit and
the next launch taking the map's values; V1's sheet dialog quirks (the Barbarian / Aasimar combo fallback, its 1 HP minimum);
answers line by line with the backups; adoption from a V1 sheet. The launcher suite adopts, edits (sprite change, party
row moved), answers the question line by line and launches through the Characters tab.
`tests/test_rules.gd` covers the rules engine on the shipped data (tables, single-class / multiclass / pact slots in both
editions incl. the SRD examples, every caster table against the slot rules, spell counts, ability scores, HP, saves,
skills, AC, speed, resources, concentration and exhaustion); `tests/test_rules_levelup.gd` the level-up plans, validation,
`apply`, Short / Long Rests, slot recovery and the custom content folder; `tests/test_rules_import.gd` runs the importer's
own tests (`tools/rules_import/test_import.py`: the class, subclass-spell and spell tables, save outcomes and consumed
materials against the PDFs; SKIP without python3), `tests/test_monster_import.gd` runs `test_monsters.py` likewise, and
`tests/test_monsters.gd` covers the monsters: lookups by id and name, challenge ratings, search and filters, custom monsters,
a stat block's creature fields (sizes and footprints, speeds, initiative per edition, rolled HP), its saves through
`SaveRolls`, roster and campaign rows keeping the link, and token suggestions (synthetic names and the DM's folders);
`tests/ui/test_monster_resolve.gd` (+ `monster_resolve_suite.gd`) resolves a Fireball over SRD monsters at the table: their
bonuses read-only from the stat block, Roll all logging their saves, a monster without one still waiting for a typed bonus.
`tests/test_sheet_rules.gd` covers the sheet's rules in both editions:
each class's saving throws as the SRD tables give them, XP thresholds, splits, awards and milestones, the slot pips, the sheet's
record edits, the state stamps, the party's Short and Long Rests (`PartyRest`: Hit Point Dice spent, never recovered, on a
Short Rest; pact slots back; half / all dice back on a Long Rest; 0 HP, a 2024 Short Rest's too, and the override; the dead;
Arcane Recovery and Sorcerous Restoration; Concentration ending), Exhaustion in the numbers the table uses (and the DM's
table edits taken back without it) and Hit Point Die rolls; `tests/test_spell_lists.gd` the Spells editor's rules
(`SpellLists`: each class's lists and counts, a Wizard's prepared spells from the spellbook, Mystic Arcanum, the 2024
Thaumaturge's cantrip, Magic Initiate as a casting feat, soft warnings, the record change and its log text);
`tests/test_sheet_sync.gd` the writes through the Session (`CharacterSync.edit`: file and V1 mirror at once, one log line, the
table's unwritten state kept, notes never in config.json, read-only files, away from a table and the next launch, rests and
awards at the table) and V1's loader, viewer save and sheet dialog on those files; `tests/ui/test_sheet.gd` (+
`sheet_suite.gd`) the dialogs through the HUD and the launcher (token menu, initiative row, ⋯ menu, End combat, the pips,
skills, saves, scores, entered numbers, texts, HP and conditions, typed and rolled Hit Point Dice, the 0 HP override, the
split, the new-character picker, the Characters tab, the Spells editor from the sheet, a Long Rest and a new caster, a 2024
Short Rest at 0 HP with its override and Arcane Recovery).
`tests/media/test_portrait.gd` covers AI tokens from a photo against the local mock (docs/MEDIA.md §12); `tests/ui/test_wizard.gd`
(+ `wizard_suite.gd`) the new-character wizard through every step (a 2024 wizard with skills and spells, a copy of another
character's sprite, a 2024 fighter at level 5, a rogue's Expertise, a 2014 cleric's domain at level 1), the ffmpeg webcam
dialog on a test source, and the AI token through the UI: nothing without a key or where the token could not be kept, the
18+ attestation and the consent screen before any photo, the synthetic webcam, the price, approval and budget (the status
names the current reason), a refusal without a retry, withdrawal, Create writing the token files and then the record (a
failed write takes them back, the job stays), the launcher's New… and 🎨 AI token… (a stored consent offered, never applied
by itself; Withdraw written into the character; Delete bringing the party row back, in config.json too; the pick when there
is no earlier token), and the token menu at the table (the creature and the party row follow; a second token replaces the
first; Delete).
`tests/test_campaigns.gd` covers campaign hosting (§19): the three formats (Python-style JSON, unknown keys kept, no write
when unchanged, rolling backups), unreadable / foreign / newer files never written, the .gitignore guard (also for maps and the
import; re-includes, and git's own answer in a real checkout), the store off during test runs, the scanner's order, the
readiness checklist, Prepare / Keep setup (other keys of the starting rows kept) / Reset, the summary (summons not counted), a
run's progress, the party's rows and the rights gate (Veo start and resume refuse a private map). `tests/test_campaign_import.gd` covers map import: the file-name
parser, the import of a folder (chapters, variants, map-pack layouts — Gridded/ and Gridless/, Day/ and Night/, DM and player
versions, files named by variant words —, the gridded twin's detected grid, unique names across campaigns, V1 keys only in
`campaigns/config.json`) and adding a map or a library stand-in (shared helpers: `tests/lib/campaign_checks.gd`).
`tests/launcher/test_campaign_ui.gd` (+ `campaign_suite.gd`) drives the
tab: a new campaign, a chapter and an encounter, a library stand-in, the import review (detection, a typed grid, the Chapter
cells and their options, a pack's grid folders), the party and its rules, Prepare / Keep setup / Reset, the grid dialog, notes
and title (saved before Prepare, End and a campaign switch), the restore of a campaign encounter's emergency copy, Run refused
in a checkout that does not ignore `campaigns/`, Run 2D with the party linked (and a map dropped in registered), back to the
launcher, End encounter with its summary and the XP award.
`tests/test_campaign_night.gd` (+ `tests/suites/campaign_night_suite.gd`) plays a campaign night across the launcher, the table
and the phones: the party panel's new character made with the campaign's 2014 rules and an AI token (local mock), written
once and in the party; its encounter run with the party and hidden goblins; its seat labelled with its player; its phone
seeing the 2014 sheet, the AI token and the portrait (gone after a withdrawal); the join card; the next encounter keeping the
phone; the 2014 level-up; every file the night writes under BASE git-ignored, no seat token or photo there.
`tests/test_campaign_phones.gd` (+ `tests/suites/campaign_phones_suite.gd`) checks campaigns and phones together: an AI stand-in map
from the local mock run from the Campaign tab with the party's phones (its exact grid on the phones and at `/map`, a token
moved there); the session's attendance from the connected seats (§20); handouts reaching exactly their phones (both devices
of a seat and the TV; never another seat, a lobby phone or a re-paired link), also while paused; a Fireball aimed on a phone
and accepted on the AI map; a milestone awarded at the table reaching a phone, whose level-up the DM approves.
`tests/test_template_night.gd` (+ `tests/suites/template_night_suite.gd`) plays a ready-made campaign (§22) with phones: The
Witchwood Road installed for four characters of the 2024 rules; a session started with their phones connected; the first
read-aloud text on the phones and the TV from the Story panel; a template handout for one seat only; Burning Hands aimed on a
phone at the SRD wolves, accepted, their saves rolled with the stat block's bonus; End encounter (the SRD XP, the template's
loot recorded and split, a template quest done); the chapter's milestone leading to a level-up sent from a phone and
approved; an AI stand-in map (local mock) replacing an encounter's library map, whose file keeps its MD5; the allies of The
Red Mesa Run (carried by `creature_rows`, no XP or difficulty, never defeated foes, allies on the phones); V1's scanner and
loader on the campaign; every template installed once under each ruleset.
`tests/test_template_packs.gd` (+ `tests/suites/template_packs_suite.gd`, fixtures `tests/lib/template_fixtures.gd`: three
templates made from shipped ones in a sandbox — an own map beside a library map with a token and a feature of its own and five
ready-made characters, an own map whose library map is missing, a library map only) covers §22's own maps, tokens and
characters: the checks (the grid filling the picture, the sidecar, maps/ and its .gdignore, positions and walls on each map,
own walls for suggested ones, tokens, features, the style line); the five characters made by the rules engine in both
rulesets (HP, AC with armor, shields, Defense and Unarmored Defense, spells, expertise) and 23 broken builds refused with their
reasons; the install (the own map linked with its exact grid and walls, the library map beside it as a private variant, the
template token as a hidden link, a missing library map no warning); the characters as the party (sprites of their own, `pc_`
copies on a second install, the party size); V1's scanner and loader; both maps at the table; Run with the characters and a
phone's lobby offering them; the 📚 picker's characters, Install all's one question and its count; and the art tools against the
local mock with a sandbox spend ledger (`tests/media/spend_ledger.py`): the dry run, no call without a ledger or when it
refuses, the reservation committed with the real cost and the total printed, the JPEG cut to whole squares with its sidecar,
--again once, a 400 at $0 and a billed refusal counted, the round token, no write into the shipped templates during tests, the
key in no written file.
`tests/test_progress.gd` covers progress and sessions (§20): the calendar (the DM's months, festival days, time across months
and years), loot (coins parsed, even splits, holders), quests / NPCs / flags, sessions (one at a time, the timeline, the recap
draft), the tracker writing progress.json and `sessions/NNN <date>.md` (Notes and Recap edited by hand taken back, the file backed
up first), encounter runs in the timeline, handouts (pictures re-encoded without EXIF, at most 2048 px, in `.handouts`),
player versions (stem rule, encounter.json, proportions, `PlayerMaps`, the library scanner), the store's guards and V1's
scanner on the result. `tests/net/test_handouts.gd`: handouts on the protocol (everyone in the state, one seat in its `me`,
`/handout/<key>` only while showing, late joiners, the classic page untouched) and the player version at `/map`;
`tests/net/test_handout_e2e.gd`: the phone (390×844) and the TV (1280×720) in Chromium (newest first within one second, long
texts on the TV); `tests/net/test_story_showings.gd` (+ `story_showings_suite.gd`): read-aloud texts ending with their encounter,
📨 Showing now and ■ Stop all, "Previously…" without NPC attitudes or flags and from the hand-edited file, corrections reaching
the phones, the showing order — frame by frame on a TV and two phones; `tests/ui/test_progress_ui.gd` (+ `progress_suite.gd`):
the session bar, every page of the progress window, the read-aloud editor, a player version from ＋ Map, the Story panel at the
table (also on a library map) and dialogs that stay open when their save fails. `tests/tabletop/test_tabletop.gd`: the Story
panel on the 2D table leaves the party in view.
`tests/media/test_stand_in.gd` covers AI stand-in maps (§21) against the local mock: the prices, the plan (aspect ratios, the
area asked for always covered), the grid check on synthetic pictures (no lines; lines at the planned size off the corner,
aligned with the edge cells padded; other lines and the choice), the prompt, the job files, every gate of the pipeline (nothing
sent while one is closed), the request (store false, the aspect ratio and size, no picture or one EXIF-free JPEG), a map and a
variant saved into an encounter (the file, campaigns/config.json with V1's keys and `v2_grid`, encounter.json, the checklist,
the table's and V1's grid, Veo's rights gate and the wall suggester on the saved grid), the DM's sketch (a private campaign map
refused, 1536 px, no EXIF, confirmed before it goes; a transparent one on white), a draft as the layout of the final, refusals
counted and never retried, another encounter opened during a grid check (nothing of the picture reaches it), the save keeping
its picture and grid while everything else waits, jobs pruned 7 days after their last change, the per-map rights and the key never on disk; `tests/ui/test_stand_in_ui.gd`
(+ `stand_in_suite.gd`) drives the dialog from the Campaign tab: the description from the encounter, the plan, the price and
the approval, the review, Use this map (not twice; the review locked while it saves), Animate, the sketch's confirmation (in
view at 1280 × 720), a picture with its own grid lines, and while a call runs: Run and another encounter's dialog waiting,
▶ Launch and Start fresh asking first, closing the dialog keeping the call, another encounter's dialog opened during the grid
check showing nothing of it.
`tests/test_spells.gd` covers spells in both editions: the areas built from the spell data (80+ placeable per edition,
spheres and cylinders as circles, squares as cubes, cones, lines with their width, walls, emanations), the line width and
emanation geometry and their V1 file form, 2D / 3D / players'-view drawing, upcast and cantrip dice, the ways to cast
(slots incl. empty ones, pact slots, Mystic Arcanum, rituals) and what each spends, ready spells, and at a sandbox table
(`Session.spells`): a cast spending its slot in the file and the V1 mirror with one log line, resolving an area (half on a
save, healing), Concentration (a new spell ends the old one and its area, the save after damage with its DC per edition —
2024 capped at 30 —, kept / lost, Stunned and 0 HP end it), a monster's free cast and its emanation following it, durations
by round (the caster's turn; kept across the end of a fight and counted from the next one), stationary emanations, time
passing in a rest, the per-turn casting limits and V1's loader and viewer save on the effects V2 wrote. `tests/test_levelup.gd` the level-up core (`LevelUp`): a 2024 wizard (HP fixed / rolled, current HP,
spellbook, prepared list), feats and ASIs (a feat's own +1, Epic Boons beyond 20, 2024 Fighting Style feats vs 2014 options),
multiclassing with and without its prerequisites, swaps, Mystic Arcanum, the options of each choice (2014 and 2024
invocations and metamagic, subclasses, fighting styles, options read from their feature text, weapon masteries, expertise)
and the undo stack (slots spent since fit the old maximums), an adopted character's entered max HP rising with its levels,
spell lists shorter than the table (the `fill` choices) and no level beyond 20. `tests/ui/test_spells_ui.gd` (+ `spells_suite.gd`) the token
menu's Cast a spell… / End concentration, the cast dialog (ready spells, upcasting, warnings, a cone aimed from its caster, a
monster's emanation), Resolve on a placed Fireball (unknown monster bonuses, one logged roll, half on a save, the summary
line), the Concentration panel after an HP dialog's damage, the level-up wizard from the sheet (rolled HP logged, spells,
review, take, undo) for a 2024 wizard, a 2014 fighter's ASI, a multiclass with its warning and an adopted party character,
Resolve on 2014 Sleep (no damage), Ice Knife and Spirit Guardians (the caster's side unticked), the disabled Level up… at 20
and the launcher's sheet. The
2D and 3D suites place a cast spell's area (it follows the mouse; a cone from its caster keeps its origin while resized).

## 16. Rules: SRD data (`res://data/rules/`) and engine (`src/core/rules/`)

Two rulesets ship, generated by `tools/rules_import` (§14.6) and never edited by hand: `srd-5.2.1` (2024 rules, default
for new campaigns) and `srd-5.1` (2014). Each folder: `ruleset.json`, `classes.json`, `subclasses.json`, `features.json`,
`spells.json`, `feats.json`, `backgrounds.json`, `species.json` (2014: `races.json`), `monsters.json`, `ATTRIBUTION.md` (the exact CC-BY-4.0
statement + what was changed) and `THIRD_PARTY_NOTICES` (the datasets' licences); `res://data/rules/ATTRIBUTION.md` holds
both statements (show it wherever SRD text appears). Lists hold one compact record per line;
every number is an integer; ids are lower-case slugs ("fire-bolt", "life-domain", "wizard-arcane-recovery").

**ruleset.json:** `id`, `edition` ("2024" | "2014"), `attribution`, `sources` (pinned commits), `xp` (XP to reach levels
1-20), `proficiency_bonus`, `hit_die_fixed` ({"6": 4, …}), `skills` ([{id, name, ability}]), `multiclass` ({min_score,
`slots`: the Multiclass Spellcaster table, `progressions`: {full|half|third|artificer: {divisor, round}}}) and `rules`, the
edition switches: `half_caster_slots_at_level_1`, `half_caster_rounding`, `prepared_model` ("table" | "known_or_formula"),
`subclass_level` (2024: 3; 2014: per class), `asi` ("feat" | "asi"), `feats`, `epic_boon_level`, `origin_bonuses`
("background" | "species"), `long_rest_hit_dice` ("all" | "half"), `hit_die_heal_min` (1 | 0), `short_rest_min_hp` (2024 1:
a Short Rest needs 1 HP | 0), `concentration_dc_min` /
`concentration_dc_max` (30 | null), `spell_slots_per_turn`, `bonus_action_spell_rule`, `cantrip_scaling_levels`,
`exhaustion` (2024 `{model: "penalty", d20_penalty: 2, speed_penalty_ft: 5}`; 2014 `{model: "levels", levels: [...]}`).

**Class:** `{id, name, hit_die, primary_abilities, primary_any?, saves, skills: {choose, from}, armor, weapons,
proficiencies_text, equipment?, multiclass: {min: {ABILITY: 13}, any?, armor, weapons, tools, skills, skills_from},
casting: {ability, progression: full|half|third|pact, prepare: known|long_rest_all|long_rest_one|spellbook, from_level?,
cantrip_swap?, ritual? ("ready": a ready Ritual spell can be cast as a ritual | "spellbook": any in the spellbook; 2014 only
Bards, Clerics, Druids and Wizards have it), prepared_formula?: {level_divisor, min}, spellbook?: {start, per_level}, divisor?,
round?, lists? {"class level":
[spell lists]} (2024 Bard Magical Secrets: Bard, Cleric, Druid and Wizard from 10)},
subclass_level, subclasses: [ids], columns: [{id, name}], resources: [...], levels: [20 rows]}`.
Level row: `{level, features: [feature ids], cantrips?, prepared? (2024) | known? (2014 known casters), slots? [9],
pact? [count, slot level], cols? {rages, rage_damage, bardic_die, channel_divinity, wild_shape, second_wind, martial_arts,
ki | focus, unarmored_movement, favored_enemy, sneak_attack, sorcery_points, invocations, weapon_mastery}, choices?,
grants?}`. Choice types: subclass, feat {category general|epic_boon} (2024), asi (2014), skills, expertise {tools?: the
tools it may take besides skills, 2014 Rogue: thieves' tools}, languages,
fighting_style {options}, weapon_mastery / invocations {count from the column's growth}, metamagic, mystic_arcanum
{spell_level}, spell_mastery, signature_spells, favored_enemy, favored_terrain, land_type, cantrips / spells {lists, into},
option {feature, options}. Grants (numbers a feature adds; the rest of a feature is text): `unarmored_ac {base, abilities,
shield}`, `speed_bonus {ft | col}`, `saves [abilities | "all"]`, `save_bonus {ability, min}` (Aura of Protection),
`half_proficiency {abilities, round, skills_only?}` (Jack of All Trades — 2024: skill checks only, not Initiative —, 2014
Remarkable Athlete), `ability_bonus` / `ability_max`
(capstones), `armor`, `initiative_proficiency` (2024 Alert), `short_rest_exhaustion` (Tireless).
Resource: `{id, name, max, recharge, level}`; max = a number, `{col}`, `{steps: {"level": n}}`, `{per_level}` or `{ability,
min, add}`, -1 = unlimited; recharge "long" | "short" (all on any rest) | "short_one" (one on a Short Rest, all on a Long
Rest) or `{"level": rule}` (Bardic Inspiration turns "short" at 5).
**Subclass:** `{id, name, class, levels: [{level, features, grants?}], spells? {"class level": [ids]} (always prepared),
expanded_spells? (2014 Fiend), spell_lists? {land: {...}}, choices? {"level": [...]}, resources?, hp_per_class_level?}`.
**Feature:** `{id, name, class, subclass?, levels, text, option_of?}`. **Spell:** `{id, name, level, school, classes, cast
(action|bonus_action|reaction|"1 minute"|…), cast_note?, ritual, concentration, range, range_ft? (Self 0, Touch 5),
components, material?, material_cost_gp?, material_consumed?, duration: {text, rounds?}, area? {shape: sphere|cylinder|cube|
square|cone|line|emanation|wall, size_ft, width_ft?, height_ft?, moves_with_caster? (false: an emanation the text calls
immobile or stationary)}, save? {ability, success: half|none} (as the SRD text says; a spell with several saves: its first),
attack? melee|ranged, rolls? [{kind: damage|heal|temp_hp|pool (a number that is no damage: 2014 Sleep's hit points), dice,
types? (every area damage roll has one), add_mod?, per_slot? | per_tier? (cantrips at 5/11/17), label?, on_hit? (the attack's
target only, on a hit: Ice Knife's piercing)}], text, higher?}`. **Species / race:** `{id, name, size, speed, darkvision?, traits, ability_bonuses? (2014), ability_choice?,
hp_per_level?, v1_race?, lineage_choice?, lineages: [{id, name, speed?, darkvision?, ability_bonuses?, hp_per_level?,
damage_type?, v1_race?}]}`. `material_consumed` follows the SRD component text ("which the spell consumes").
**Background:** 2024 `{id, name, abilities (3 options), feat {id, list?}, skills, tools,
equipment}`; 2014 `{id, name, skills, languages, equipment, feature}`. **Feat:** `{id, name, category, prerequisite, min_level?,
min_scores?, repeatable?, grants?, text, benefits}`.
**Monster** (every stat block of the SRD's monster chapters: 331 in 5.2.1 with the Giant Fly of the Figurine of Wondrous
Power, 317 in 5.1): `{id, name, size, size_options? (["Medium", "Small"]), type (lower case), tags? ("Chromatic",
"goblinoid"), swarm? (its members' size), alignment, ac, ac_note? | ac_text?, initiative? (2024 prints it), hp, hp_dice,
speed {walk, burrow?, climb?, fly?, swim?}, hover?, speed_text? (when the SRD says more: "40 ft. in wolf form"), abilities,
saves (all six: the listed bonus, else the modifier), skills? {skill id: bonus}, vulnerabilities? / resistances? /
immunities? [damage types] and `*_text` when qualified ("from nonmagical attacks"), condition_immunities? (+ `_text`),
senses {darkvision?, blindsight?, tremorsense?, truesight?, passive_perception}, senses_text?, languages, cr ("1/4"), xp,
xp_lair?, pb, gear?, traits / actions / bonus_actions / reactions / legendary_actions [entries], legendary_uses?,
legendary_uses_lair?, legendary_text?, srd_page}`. Entry: `{name (the SRD's: "Fire Breath (Recharge 5–6)"), text (the SRD
PDF's wording), attack? {type melee|ranged|melee_or_ranged, bonus, reach?, range?, long?, spell? (2014)}, hit? [{dice, avg,
type, alt? ("or 6 (1d8 + 2) … with two hands"), cond?}], save? {ability, dc, half?} (the first saving throw), damage? (that
save's rolls, or the effect's), area? {shape, size_ft, width_ft?, height_ft?}, recharge? (the lowest d6 roll), recharge_rest? (short | long),
uses? {count, per: day, lair?}, cost? (2014 legendary actions)}`.

**Custom content** (the DM's non-SRD options, git-ignored): `BASE/_rules_custom/*.json`, each an object with any of
`classes`, `subclasses`, `features`, `spells`, `species` (or `races`), `backgrounds`, `feats`, `monsters` (lists of records
in the formats above; a monster is completed: abilities 10, saves from the abilities, speed 30 ft., size Medium) and
optionally `"rulesets": ["srd-5.2.1"]` (ids or editions; default: every ruleset). Records are merged by
id after the SRD data (same id = replaced), get `custom: true` and `source: "<file>"`; custom subclasses join their class;
custom classes get 20 level rows and need no table (slots follow the progression's rule, e.g. `"progression": "half",
"round": "up"` for an Artificer). Broken files are listed in `errors` and skipped.

| Class / method | Semantics |
|---|---|
| `RulesDB.load_ruleset(id := "srd-5.2.1", custom_dir := "") -> RulesDB` | cached per id + folder; reloads when a custom file changes. `custom_dir` "" = `BASE/_rules_custom` (`default_custom_dir()`, honours `ConfigManager.base_dir_override`), "-" = none. `available()`, `clear_cache()`, `is_loaded()`, `errors` |
| `RulesDB` lookups | `class_record(id)`, `class_ids()`, `subclass_record(id)`, `subclass_ids_for(class)`, `feature(id)`, `spell(id)`, `spell_ids()`, `spells_for_class(class, up_to := 9)`, `species_record(id)`, `species_ids()`, `lineage(species, lineage)`, `background(id)`, `feat(id)`, `ids_of(kind)` ({} / empty when unknown), `level_row(class, level)`, `subclass_level_row(subclass, level)`, `rule(key, def)`, `proficiency_bonus(total)`, `xp_for_level(level)`, `level_for_xp(xp)`, `skill_ability(skill)`, `skill_name(skill)`, `hit_die_fixed(die)`, `multiclass_slots(caster_level)`, `attribution()` |
| `RulesDB` monsters | `monster(id_or_name)` ({} when unknown), `monster_ids()`, `monsters_by_cr(min, max := -1)` (one CR when max < 0; by CR, then name), `search_monsters(query, filters := {})` (every word starts a word of the name, type or tags; the exact name first, then a name starting with the query, a word match, the query inside the name, a type or tag match; filters `cr_min`, `cr_max`, `type`, `size`, `limit`), `monster_index()` (`MonsterIndex`, read on first use) |
| `MonsterIndex` | `load_from(file, custom)`, `find`, `ids`, `count`, `by_cr`, `search`, `normalized(r)` (a custom record completed), `cr_value("1/4") -> 0.25`, `id_for(name)`, `modifier(score)` |
| `MonsterFields` | a stat block at the table: `creature_fields(m, ruleset, hp := 0) -> {name, hp, hp_max, ac, speed (walking or flying, the faster; without either its best other speed), initiative_modifier (the 2024 Initiative, else DEX), size_category, token_scale (V1's 0.5 / 1 / 2 / 3 / 4 for Tiny … Gargantuan), monster}`; `link(m, ruleset) -> {ruleset, id, saves, cr, xp}` (the creature's `KEY` "monster"; V1 drops it when it saves the map), `roster_row(m, ruleset, token_path, count)` (a scale only for Tiny and Large or bigger: a row's scale also applies to the token's saved creatures), `encounter_row(m, ruleset, token, count)` (encounter.json: `srd` = the id, `size` in percent when not 100, and the link; `CampaignRun.creature_rows` and `RosterMerge` pass `monster` on to new creatures), `save_bonus(c, ability)` (null without a link; `SaveRolls.bonus` asks it, so Resolve rolls a monster's save), `save_bonuses(m)`, `footprint(m)`, `roll_hp(m, rng)` |
| `MonsterTokens` | `suggest(name, files)`, `find(name, base_dir := "")` (BASE/monster_tokens, then summon_tokens): the token whose words name part of the monster, more words better ("Adult Red Dragon" → Dragon_Red), then the monster with an age or role ("Rat" → Giant_Rat), then the same main word ("Clay Golem" → Iron_Golem); "" for a tie of that last kind or another creature ("Knight" ≠ Death_Knight); `words(text)`, `score(m, t)` |
| `Spellcasting.slots(db, class_levels) -> PackedInt32Array` | one spellcasting class: its own table; two or more: the Multiclass Spellcaster row at the combined caster level. `caster_share(db, class, level)` (2024 half casters round up, 2014 down; a class's own `divisor`/`round` wins), `multiclass_caster_level`, `slot_casters`, `casts_at` (2014 Paladin/Ranger from 2), `pact(db, class_levels) -> {count, level}`, `spell_lists(db, class, level)` (the class's own list, or its casting `lists` from that level), `cantrips`, `prepared_limit(db, class, level, mod)` (table, known, or mod + level / divisor, min 1), `prepared_kind`, `spellbook_size` (6 + 2/level), `max_spell_level` |
| `CharacterModel.new(record, db := null)` | derived numbers of a character record (`BASE/_characters/<id>/character.json`, ROADMAP §5.2); never writes the record (`refresh()` after changing it). Reads `ruleset`, `classes [{id, subclass, level?}]`, `level_log [{n, class, hp: {method: max|fixed|roll|manual, die?}, choices}]` (class levels count from the log; records without one use `classes[].level`), `abilities {base, increases [{level, source, ABILITY: n, max?}]}`, `background {id, increases}`, `species {id, lineage, ability_choices?}`, `feats`, `proficiencies {skills, expertise, saves}`, `overrides {ac, speed, hp_max, hp_bonus_per_level, initiative_bonus}`, `state {hp, hit_dice_used, slots_used, pact_used, resources_used, exhaustion}` |
| `CharacterModel` numbers | `class_levels()`, `class_ids()`, `total_level()`, `primary_class()`, `subclass_of(class)`, `proficiency_bonus()`, `ability_scores()` (origin bonuses per edition, increases capped at 20 unless allowed higher), `ability_mod(ab)`, `static modifier(score)`, `save_proficiencies()`, `save_bonus(ab)`, `skill_rank(skill)`, `skill_bonus(skill)`, `half_proficiency(ab, skill := true)`, `passive_perception()`, `initiative_bonus()` (the half-proficiency features that cover checks without a skill), `ac_options()`, `armor_class()` (entered AC wins, armour is not modelled), `speed()`, `hp_max()` (the entered `overrides.hp_max`, else `rules_hp_max()`: current CON on every level, min 1 per level, per-level bonuses; `is_hp_max_entered()`), `effective_speed()` / `effective_initiative()` / `effective_hp_max(level := -1)` (with Exhaustion: 2024 −5 ft and −2 per level, 2014 speed halved or 0 and the maximum halved from level 4 — what the token gets) and `without_exhaustion(key, value)` (a table value back), `hit_dice()`, `hit_dice_remaining()`, `spell_slots()`, `pact_slots()`, `spellcasting()` ([{class, ability, active, save_dc, attack, cantrips, prepared, prepared_kind, prepare, max_spell_level, spellbook, always_prepared, lists}]; cantrips + `extra_cantrips(class)` — 2024 Thaumaturge, Magician, and the subclass's cantrip choices up to the class's level: 2014 Circle of the Land —; then one per casting feat in `FEAT_SPELLS` with `feat: true`, prepare "feat": Magic Initiate, its list `feat_spell_list(feat)` — `spells.<feat>.list`, else the background's — and its ability `spells.<feat>.ability`), `spell_save_dc(class := "")`, `spell_attack_bonus(class := "")`, `always_prepared(class)` (subclass spells up to the class level; Circle of the Land's for the land picked in the level log), `choice(class, key)` (the newest level-up pick, e.g. "land_type"), `resources()` ([{id, name, class, max, used, recharge}]; one pool per id with the better count), `resource(id)`, `exhaustion_effects()`, `concentration_dc(damage)`, `grants()`, `summary()` |
| `LevelUpPlan.plan(model, class, subclass := "") -> Dictionary` | `subclass`: the one picked at this level (its features, same-level choices — land type, Hunter's Prey, Bonus Proficiencies, Evocation Savant, Dragon Ancestor — and spells join the plan). `{class, level, total_level, new_class, subclass, warnings, multiclass?, hp {die, con_mod, first_level, fixed, roll, gain_fixed, hp_max_before, hp_max_after_fixed, entered (an entered maximum rises by the level's hit points)}, proficiency_bonus {before, after}, features, choices [{type, key, count?, …}], spells {cantrips, prepared, max_spell_level, spellbook, save_dc, attack: {before, after}, always_prepared_new}, slots, pact, hit_dice: {before, after}, resources [{id, before, after, recharge}]}`. Spell picks: cantrips, spells (known / long_rest_one casters; `list` = the class, or `lists` when Magical Secrets widens them; a level's own picks into the known spells — 2014 Magical Secrets — are part of the Spells Known growth, not extra), spellbook (+6 / +2), optional spell_swap / cantrip_swap, and an optional `prepared` list for casters that prepare after a Long Rest (count = the new limit; a Wizard's `from: "spellbook"`); when the record lists fewer cantrips, known or spellbook spells than the table gave before this level (an adopted character, one made at a higher level), optional `fill: true` choices record them (into the same lists). `options(model)` (every class with its warnings), `prerequisites(model, class) -> {ok, missing}` |
| `LevelUpPlan.validate(model, plan, picks) -> PackedStringArray` | soft checks (counts, spell lists / levels / school, ASI over 20 or not 2 points, feat level and score prerequisites, a feat taken again that is not repeatable, subclass of the class; a pick the level offers no choice for — an ASI, a feat or a feat's +1 at a level without one —, a feat's +1 the feat does not give, an ASI with another feat or with a 2014 feat, a spell newly prepared from a spellbook that lacks it, a list pick — skills, Expertise (a skill this level adds counts), a fighting style, Mystic Arcanum, … — that is none of `LevelUp.options`); picks are keyed by each choice's `key` (its feature id, else its type). Warnings never block (decision D6) |
| `LevelUpPlan.apply(record, class, hp, picks := {}, plan := {}) -> Dictionary` | a copy with the level appended to `level_log` (records without a log get one from `classes[].level` first); applies subclass, asi, feat, `feat_increase` ({ABILITY: 1, max}: a feat's own increase, an Epic Boon's to 30), skills, expertise, languages, cantrips, spells (`known`), spellbook, `prepared` (replaces the list), `spell_swap` / `cantrip_swap` ({out, in}, in place), `mystic_arcanum` (into the class's `arcanum` list) and feature-keyed picks (`plan` needed for those); `validate` also checks the prepared count and the swaps |
| `LevelUp` | taking a level with its picks and undoing it (decisions D17, D18, D20): `take(rec, plan, hp, picks, db := null)` (LevelUpPlan.apply with the empty picks dropped, 2024 Fighting Style feats into `feats`, the log entry's `at`, the gain = the level's hit points as the rules count them, an entered `overrides.hp_max` rising by it too, the current HP up by the gain — a creature at 0 HP stays there, a first level starts full —, an undo entry `{level, class, hp_gain, hp_max_entered?, at, before: the SNAPSHOT_KEYS classes / level_log / abilities / proficiencies / feats / spells}` in `level_undo`, the last `MAX_UNDO` 5; a record at the highest level comes back unchanged, `at_max_level(model)`), `undo(rec, db := null)` (those keys back, the HP gained off the entered maximum and the current HP — never below 1 for a creature that is up —, spent slots, pact slots, Hit Point Dice and uses fit the old maximums), `can_undo`, `last`; `options(model, choice, class) -> [{id, name, text, note}]` per choice type (subclasses with their features, fighting styles — 2024 feats, 2014 options —, `option` / land / terrain with the option's paragraph of its feature text, invocations and metamagic — 2014 option features, 2024 the "### Name" sections of the options feature with their level prerequisite as a note —, feats with their level / score / already-taken notes, skills, expertise — with the tools its `tools` names, `tool_options(model, choice)`, `TOOLS`, `tool_name(id)` —, languages, the SRD weapons with their mastery, favored enemies, Mystic Arcanum spells, spellbook spells for Spell Mastery / Signature Spells), `feat_increase(feat) -> {abilities, max}` (from its "Ability Score Increase" benefit), `option_text`, `feat_text`, `pretty(id)` |
| `SpellMath` | spell numbers: `dice_at(roll, spell_level, slot_level, char_level, tiers, mod)` (per_slot per level above the spell's, a cantrip's per_tier per tier reached — levels 5 / 11 / 17 —, add_mod; same dice merge, a constant adds up, a formula of the source data is ignored), `add_dice`, `tier_of`, `roll_label`, `default_rolls(spell)` (the first roll that lands on every target — `applies_to_area`: damage with a type or healing, not an attack's `on_hit` roll nor a `pool` — and unlabelled ones of other types that land with it), `damage_after_save(total, saved, success)` (half rounded down / none), `area_of(spell) -> {shape, radius, width, self, anchored, size_ft, kind}` (spheres and cylinders → circle, cube and square → cube, cone, line and wall → line with their width, emanation → anchored unless `moves_with_caster` is false: a stationary emanation is placed around the caster and stays), `make_effect(spell, info, center)` (color from the damage type, else the school), `duration_rounds` (1 minute = 10; 0 instantaneous; -1 special), `cast_options(model, spell) -> [{kind: cantrip / slot / pact / arcanum / ritual, level, left, total, warning?}]` (empty slot levels kept: a warning, not a block; Mystic Arcanum only for the spells chosen for it, `is_arcanum`; a ritual the character cannot cast as one carries `ritual_problem(model, spell)`), `option_label`, `ready_spells(model)` (cantrips, known, prepared, extra, arcanum and always-prepared spells; then the spellbook's unprepared ones: kind "ritual" for a Ritual spell a Wizard casts from the book, else "spellbook"), `list_spells(model)`, `casting_for(model, spell, class_hint)`, `level_text`, `ordinal` |
| `RestRules.short_rest(model, spend := []) -> {ok, state, hp_gained, spent, recovered, warnings}` | spends `[{die: "d8", roll}]` (roll + CON, 2024 min 1; HP within `effective_hp_max`), pact slots back, "short" / "short_one" features, Tireless Exhaustion -1. Spell slots and Hit Point Dice are NOT restored; `ok: false` below `short_rest_min_hp` (2024: 0 HP) |
| `RestRules.long_rest(model) -> {ok, state, recovered, warnings}` | HP to the maximum after the rest's Exhaustion change, temp HP 0, all slots / pact / features, death saves reset, Exhaustion -1, Hit Point Dice: 2024 all, 2014 half of the total (min 1, largest first); `ok: false` at 0 HP |
| `RestRules.recovery_options(model)`, `recover(model, id, pick) -> {ok, state, warnings, text}`, `recover_slots(model, id, levels)` | Arcane Recovery / Natural Recovery (`kind` "slots": slot levels up to half the class level rounded up, none above 5, each level as often as spent), Magical Cunning (`"pact"`), Sorcerous Restoration (`"sorcery_points"`, half the sorcerer level); `recover` validates (over the budget: refused), gives back and spends the use, `text` "Arcane Recovery: 1st, 2nd-level slots back" |
| `SpellLists` (the Spells editor's rules) | `sections(model) -> [{id: class or feat, label, ability, feat, lists, max_level, parts: [{key: cantrips / known / prepared / spellbook / arcanum, title, count, at_least (the spellbook), min_level, max_level, exact (Mystic Arcanum's levels), lists, from: "lists" / "spellbook"}]}]` with the table's counts, `current(rec, sections)` (the picks: {section: {key: [ids], list?, ability?}}), `options(db, part, picks)` (by level then name; a Wizard's prepared from the spellbook picked; a feat's picked list), `warnings(db, sections, picks, before := {})` (soft, D6: counts, spells off the list unless already there — Magical Secrets), `apply(rec, picks)` (only the lists given), `changes_text(db, before, after)` ("Wizard prepared spells +Fireball −Sleep"), `prepares_after_long_rest(model)` |
| `Advancement` (decision D16) | records' `advancement {mode: milestone\|xp, xp, milestone_level}`. `split(total, count) -> {each, remainder}` (rounded down), `next_threshold(db, level)` (-1 at 20), `allowed_level(rec, model)` (the XP's level or the milestones', at most 20), `levels_available(rec, model)` (> 0 = "level up available"; taking a level by any means uses one up), `award_xp(rec, model, n)` (XP below the current level's threshold count from it), `grant_milestone(rec, model)` (one level more than may be reached now), `with_values(rec, mode, xp)`, `status(rec, model)`, `available_text(rec, model)` ("Level 4 available"), `format_xp(n)` |
| `CharacterBuilder` | a new character at level N: `build(id, fields, db, roll := Callable())` (species / lineage, background with its skills, 2024 increases and origin feat, class, subclass at the class's subclass level, the level log with HP "max" at level 1 then fixed or rolled, XP of the level, full HP), `STANDARD_ARRAY`, `point_cost(scores)` (27-point buy, -1 outside 8..15), `score_problems(method, scores)` (warnings), `subclass_level(db, class)` |
| `CharacterCreation` | the new-character wizard's record: `build(id, fields, db, picks := {}, spells := {}, roll := Callable())` (`base_record` = CharacterBuilder without class levels; the first level through `LevelUp.take` with its `picks` — skills, Expertise, Fighting Style, Weapon Mastery…, keyed like the plan — and no undo entry; later levels as CharacterBuilder; `spells` in SpellLists' format), `first_level_plan(fields, db)`, `first_level_subclass`, `feature_choices(plan)` (the choices other than spells and the subclass) |

## 17. Characters (`BASE/_characters`, ROADMAP §5)

One file per player character, shared by every map: `BASE/_characters/<id>/character.json` (git-ignored; `_` folders are
skipped by both apps' scanners). The format is ROADMAP §5.2 (`"format": "v2-character/1"`, `rev` + 1 per write, `ruleset`
per character, random `id` `c_` + 8 hex) plus two keys the link needs: `state.conditions` (the conditions that travel)
and `links` (what each table's creature showed when V2 last wrote or read it, below); `level_undo` holds the last levels'
snapshots (`LevelUp`, §16), `hp_rolls` the hit dice the table rolled for a phone's level-ups (`{"6:wizard": 4}`, §18.2) and `state.concentration` the spell the character concentrates on (§17.2; it stays with the
map it was cast on: the Concentrating condition does not travel). `backstory` is shared with V1's sheet
(config.json); `notes` and `player_notes` never leave the character file (config.json is in the public repository).

| Class / method | Semantics |
|---|---|
| `CharacterStore.list() -> Array[Dictionary]` | every readable record (name, then sprite, then id); `last_errors` lists the skipped files. `root_dir()`, `path_for(id)`, `load_record(id) -> {ok, exists, data, error, read_only, transient, foreign}` (the folder name is the id; `read_only`: a newer format) |
| `CharacterStore.create(fields := {}) -> Dictionary` | a new record (`CharacterRecord.create`), `{}` on failure (`last_error`); never overwrites |
| `CharacterStore.modify(id, change: Callable) -> Error` | atomic read-modify-write through `ConfigManager` (unknown keys and number literals kept); no write when unchanged. `ERR_FILE_NOT_FOUND`, `ERR_BUSY` (mid-write), `ERR_FILE_CORRUPT` (unparseable: copied to `.corrupt-<unix>`, never overwritten), `ERR_FILE_UNRECOGNIZED` (not a character file), `ERR_UNAVAILABLE` (a newer format, or the store is off), `ERR_UNAUTHORIZED` (see `privacy_error`). `update(id, patch)` (top-level keys, null removes), `update_state(id, patch, from)` (merged into `state`, stamps `updated` UTC and `from`), `backup(id)` (rolling `.bak-<unix>`), `last_record` |
| `CharacterStore.is_enabled()` | false while `DND_ASSETS_READONLY` is set without `base_dir_override`: test runs never read or write the DM's characters |
| `CharacterStore.privacy_error()` | non-empty when BASE is a git checkout whose `.gitignore` does not ignore `_characters` (then nothing is written) |
| `CharacterStore.find_by_sprite(file, records)` | the character using the sprite, else one that used it before (`sprite_aliases`) |
| `CharacterStore.adoptable_rows(dir, records)`, `adopt_party(dir, ruleset := "srd-5.2.1") -> {created, error}` | "Adopt the party": one character per enabled V1 party row (`player_sprites`) whose sprite no character uses: sprite file → character, name, level, HP and AC copied (HP and AC as entered values), class and species read from the file name (`PartyCatalog`: "Elf_Cleric2.png" → elf, cleric; names outside the SRD become custom ids), then completed from a V1 sheet the DM filled in for that sprite (`v1_sheets(dir)`: the adventure's and its map folders' player creatures, the newest file wins; `CharacterLink.with_v1_sheet`: race, class, level, scores, skills, saves, used slots and hit dice, features, equipment, backstory; V1's combo fallback ignored, and its new sheet's Human / Fighter too while the file name gave a species / class — the first launch then asks), `links["*"]` = what the row gave every table. Writes no config.json |
| `CharacterRecord` | `create(id, fields)` (every §5.2 key incl. `backstory`, no `saves` so the class's apply), `empty_state()`, `version_of(rec)`, `is_valid_id`, `slug`, `display_name`, `sprite_files(rec)`, `basics(rec, model)` / `with_basics(rec, b)` (name, player, ruleset, species / lineage, class / level while no level log decides them, entered `hp_max` / `ac` or -1 = from the rules, sprite: the old one goes to `sprite_aliases`), `from_party_row(id, file, entry, db)`, `class_label`, `species_label`, `classes_label(model)` |

**Linking (`CharacterLink`, pure).** `match(creatures, records) -> {creature id: character id}`: the creature whose
`character_sheet.character_id` names the character (first in file order), else the first player creature whose token file
is the character's sprite, then one of its earlier sprites; a creature naming a known character is never taken by its
sprite, each character gets one creature. `mirror(rec, model, previous)`: V1's 11 `new_character_sheet()` keys in V1's
order and spelling (`V1_RACES` — a lineage's or species' `v1_race`, else "Custom" —, V1 skill names alphabetically, saves in
ability order, the highest-level class, the total level, used slots with pact slots at their level, hit dice used as one
number, the DM's features text or the feature names, equipment, backstory — never the notes), then `character_id`, then other
keys of the previous sheet. `fields_for(rec, model, c)`: name, token_path (the creature's own path while it shows the sprite, else
`player_sprites/<sprite>`), hp_max, ac, speed, initiative_modifier (the max HP, speed and initiative with Exhaustion, as the sheet
shows them), is_player. `carry(rec, model, c)`: HP within the max,
temp HP, death saves and the conditions that travel (decision D4) — Dead, Unconscious / Stable at 0 HP, Exhaustion while
`state.exhaustion` > 0 —; the creature's other conditions stay on its map. `state_of(c, rec)` is the reverse (the Exhaustion
condition keeps the level, removing it clears it); `table_state(c)` = HP, temp HP, the lasting conditions (Exhaustion
included) and death saves as the table shows them. `changes(c, fields, sheet, base)`: what the classic app changed at this
table since V2 wrote it — creature fields, and V1 sheet keys when the sheet lost its `character_id` (only V1's sheet dialog
rebuilds sheets) — compared three ways with `base` = `links[<table>]`, else `links["*"]`: equal to the base = the character
changed, not the table. A race or class equal to V1's combo fallback (`v1_combo_fallback`: "Aasimar" / "Barbarian", the
first items of its sorted lists) while the sheet V1 showed held a value it cannot show (an Artificer) is no change. Live
sheet keys (slots, hit dice, features, equipment, backstory) are taken over when this table's base sheet exists ("auto"),
everything else is asked ("ask"). `state_changes(c, push, base_state, take)`: the travelling state the table changed since
`links[<table>].state` (a table never linked: its creature counts as untouched, full HP) where the push would replace it —
"auto" when the character's state last came from this table (`state.from`, the same creature), else "ask"; V1's dialog
saving 1 HP over 0 (its spin box minimum) is always asked. `apply_changes(rec, list, db)` takes table values into the
record (race → species, class, level, scores via the base scores, skills, saves, slots — unclamped for a class without
rules data —, hit dice, texts, name / HP / AC / speed / initiative as overrides, HP / temp HP / lasting conditions / death
saves into the state; a max HP, speed or initiative the table shows with Exhaustion is taken back without it). `describe(change)`
= "AC: 12 → 16" (character → table).

**Sync (`CharacterSync`, owned by the Session).** `party_rows(rows, saved, records)` (static) completes party rows from their
characters. `attach(enc, records)` links every matching creature: auto changes are imported (one log line, "this map's values go
into the character (HP: 20 → 3)"), the first table a character is played on seeds its state (`state.updated` was ""), then
one `update_creature(id, push, &"character")` with the fields, the mirror and the carried state — undecided keys keep the
table's values (an undecided sheet keeps V1's sheet) — and `links[<table>] = {creature, fields, sheet, state}` is written
(undecided keys keep their old base, so they are asked again). During play `hp` / `conditions` / `stats` changes of linked
creatures (moves, visibility and initiative stay on the map) are written back on the next `flush()` (the Session's autosave,
and its 2 s poll for another program's changes): live state, the DM's edits of name / HP max / AC / speed / initiative
(overrides), another unused player sprite picked at the table (the old one becomes an alias) and the new base (undecided
keys excepted; the sheet base stays what V2 last pushed, so a sheet V1 saved meanwhile is still found at the next launch); when
the write-back changed the Exhaustion level (the token's condition), the creature gets the new max HP, speed and initiative. `resolve(id, apply)` and `resolve_keys({character: {key: take}})` answer `pending` (config.json backed up
before a character's values replace the map's, the character file before the map's values change it). A newer-format
record is linked but never written. What a session played only in the classic app left on a map — HP, temp HP, death,
other lasting conditions, death saves — goes into the character at the next V2 launch of that map, or is asked when the
character was played elsewhere since (or the map was never opened in V2 and its creature is not untouched); never
reverted. A character write that failed is recovered the same way, and it holds `end_encounter` / `request_quit` like a
failed save (Retry / Discard).

**Sheet writes (`CharacterSync.edit`).** `edit(character_id, change: Callable, log_text := "", log_type := "edit", quiet :=
false) -> Error` (`quiet`: no log line at all, for a spell's bookkeeping): `change` gets a copy of the record and returns the
new one. With its creature on the open table the creature's unwritten
state is written first (a failing flush refuses), then one store write sets the change and `links[<table>]`, and the
creature is pushed the fields, the V1 mirror and the carried state (`update_creature(…, &"character", log_it)`):
`log_text` is logged instead of the generic line (only when the change changed something). Away from a table only the
store is written; a change of the travelling state (HP, temp HP, lasting conditions, death saves, Exhaustion) is stamped
`state.updated` with `state.from = ""`, so a map the classic app changed meanwhile asks before it overrides the character.
A newer-format record: `ERR_UNAVAILABLE`. `live_record(id)` = what the next flush would write (the creature's live state and
the DM's table edits), else the stored record; `creature_for(id)`, `is_read_only(id)`.
**`CharacterEdits`** (pure): the sheet's edits as record copies — `pip_click(used, total, index)` (pips show what is left,
then what was spent: a filled pip spends it and the ones after it, a spent one gives it back with the ones before it),
`with_slots_used` / `with_pact_used` / `with_arcanum_used` (+ `arcanum_levels(model)`) / `with_hit_dice_used` /
`with_resource_used` (each within its maximum), `with_exhaustion` (0-6), `with_death_saves`, `with_hp` (0 HP →
Unconscious, above 0 ends Unconscious / Stable and resets the death saves) / `with_temp_hp`, `with_skill_rank` (0 / 1 / 2),
`with_save` (the stored list, else the first class's), `with_score` (the derived score: the base moves, a cap's rest is an
increase from the sheet), `with_override` (`ac`, `speed`, `hp_max`, `initiative_bonus`; null = from the rules),
`with_text` (name, player, equipment, features_text, backstory, notes, player_notes), `stamped(before, after, from, any_key)`.
**`PartyRest`** (pure): `short_rest(rec, spend: [{die, roll}], db := null, force := false, recover := [{id, pick}])` /
`long_rest(rec, db := null, force := false)` → `{ok, record, result, text}` (RestRules per edition; back above 0 HP ends
Unconscious / Stable; the dead do not rest; a Long Rest at 0 HP — and a 2024 Short Rest, `short_rest_blocked(rec)` — gives
nothing unless `force`, the DM's override: as if at 1 HP; a Short Rest's recovery features through `RestRules.recover`; the rest
ends the character's Concentration in the file — a Long Rest always, a Short Rest when an hour or less is left,
`rest_ends_concentration(rec, long)`, "; concentration on Bless ends"; `SHORT_ROUNDS` 600, `LONG_ROUNDS` 4800),
`roll_hit_dice(die, count, roll: Callable)`
(one roll per die size, e.g. `EncounterState.roll_dice` so it is logged), `parse_rolls(text, size)` (physical dice typed in).

### 17.1 Character sheet, rests and advancement (DM screen)

- **`CharacterSheetDialog`** (`src/ui/dialogs/character_sheet_dialog.gd`, its parts in `src/ui/dialogs/sheet/`: `SheetCombatTab`,
  `SheetSpellsTab`, `SheetFeaturesTab`, `SheetNotesTab`, `PipRow`, `SheetUI`): `open_for(character_id, sync, tracker := null) -> bool`
  (`last_error`), sized to the window (`fit_size`, at most 1400 × 860). Header: portrait (`_characters/<id>/portrait.png`, else
  the sprite), name and player (editable), classes with subclasses and level, species · background · rules · sprite, HP /
  max / temp (at the table `EncounterState.set_hp` / `set_temp_hp`, logged), advancement (mode, XP, progress to the edition's
  next threshold, "▲ Level N available"). A banner says where edits go (this map's creature, or the file only), read only,
  Exhaustion's effect. Strip: six abilities (modifier, score spin box, save with its proficiency toggle), AC (entered, or its
  source: 10 + DEX, Unarmored Defense, the subclass — `SheetUI.ac_source`), initiative and speed (with Exhaustion), proficiency,
  passive Perception, spell save DC and attack. Skills with
  none / proficient / expertise marks. Tabs: ⚔ Combat (max HP entered or from the rules, death saves, Hit Point Dice pips,
  Exhaustion 0-6 with the edition's effect, AC / speed / initiative bonus entered, the 17 other conditions at the table,
  limited-use features with their uses and recharge chips), ✨ Spells (per class ability, DC, attack, cantrips, prepared /
  known, spellbook; slot pips per level, pact slots and Mystic Arcanum apart; the character's spells, their text on hover),
  📜 Features (the DM's features text — V1's sheet shows it —, the level-up choices, class / subclass features, species traits,
  feats, proficiencies), 📝 Notes (equipment and backstory, also in V1's sheet; DM and player notes, only in the file).
  Every edit is written at once (`commit(change, log_text)`; typing and spin boxes after 0.6 s, `queue_commit` /
  `flush_pending`, and on close); the creature on the open map follows (`CharacterSync.edit`). Signal `message(text, kind)`.
  The advancement tile's **▲ Level up…** (`open_level_up()`, the wizard over the sheet; highlighted when a level is
  available) and **↶ Undo level N** (`confirm_undo_level()` → `undo_level()`: `LevelUp.undo` through `commit`, logged "Mira's
  level 6 is undone (Wizard)"; disabled at the highest level); the Spells tab's **✨ Cast a spell…** (`open_cast()`; signal
  `cast_done(result)`), **📖 Spells…** (`open_spells_editor(focus := "")`, the `SpellsEditorDialog`) and the
  Concentration line ("🔮 Concentrating on Web (to round 11)" with **End**, `end_concentration()`; at the table the token's
  condition decides).
- **`LevelUpDialog`** (`src/ui/dialogs/level_up_dialog.gd`, parts in `src/ui/dialogs/levelup/`: `LevelUpChoices`, `LevelUpSpells`,
  `SpellPicker`):
  `open_for(character_id, sync) -> bool` (`last_error`: unreadable or newer-format records, or a character at the highest
  level: there is no level beyond it — the token menu's ▲ Level up… is disabled there too). Steps (`steps()`, `go(±1)`,
  Back next to Next, Cancel apart): **Class** (`class_tree`: own classes first, every other with its multiclass warning;
  `select_class`, the subclass picker when this level picks one, `select_subclass`; whether a level is available by XP or
  milestones — taking one anyway is allowed, D6), **Hit points** (`set_hp("fixed" | "roll", die := 0)`: a roll is logged at
  the table "Mira: 1d6 = 4"; a typed die is "manual"; the first level takes the maximum; an entered maximum rises by the same
  hit points, "Max HP 28 → 34 (+6)"), **Features & choices** (the level's
  features as text, `choices_ui: LevelUpChoices` widgets for each non-spell choice: one option, several from a list with
  "n of N" and earlier picks marked, the ASI +2 / +1 + 1 or a feat with its own +1), **Spells** (only when the level has
  spell choices: `spells_ui: LevelUpSpells`, its `pickers` = a `SpellPicker` per choice — search, level, school, C / R, the text on hover, "Chosen: …" —,
  swaps as Replace [known ▾] with [spell ▾], the prepared list preset to the current one and widened by this level's spellbook
  picks, "Not recorded yet: …" for the `fill` choices; the lists share the page's height), **Review** (before → after: level, max and current HP, proficiency, Hit Point Dice, slots, pact slots, save DC /
  attack and counts per class, resources; the picks; the new features with their text; every warning of the plan and
  `LevelUpPlan.validate`). `take()` writes `LevelUp.take` through `CharacterSync.edit` with one log line ("Mira reaches level 6
  (Wizard 6): +7 HP (rolled 5); Spellbook Haste, Fly", type info); signals `leveled(text)`, `message`.
- **`CastSpellDialog`** (`src/ui/dialogs/cast_spell_dialog.gd`): `open_for_character(id, sync, tracker)` (the ready spells —
  "Ready spells only", else every spell of the character's lists, marked "not ready" —; the header with each class's DC and
  attack) or `open_for_creature(c, tracker, ruleset)` (a monster: any spell of the ruleset, the DM's level, save DC and
  attack, nothing spent); search, level filter, the spell's text, save, area and higher-level text; **Cast with** radio buttons
  (`SpellMath.cast_options`; the lowest one left is picked, the ritual for a spellbook ritual that is not prepared — tagged
  "ritual only"; `select_spell`, `select_option(kind, level)`), the effect at that level ("4th level: 9d6 fire · DEX save DC 14,
  half on a success · place it on the map next"; an attack's damage on a hit too) and warnings (not ready, no slot left, a
  ritual the character cannot cast as one, the edition's limits this turn — `SpellTracker.turn_warnings` —, the Concentration
  it ends, not on a map). `cast()` → `SpellTracker.cast`; signals `cast_done(result)`, `message`.
- **`ResolveSpellDialog`** (`src/ui/dialogs/resolve_spell_dialog.gd`): `open_for(enc, effect, tracker, ruleset, known_bonus)`
  (the effect's spell details, or an SRD spell of its name — a V1 preset): the save and DC (editable), the rolls of the spell
  with their dice at the cast level (`default_rolls` ticked; a `pool` roll is shown, never applied: "Hit points affected: 5d8
  — no damage"; nothing to apply: the button says Apply), one expression and its total (🎲 `roll_damage()`, logged, or typed;
  the average until then), a row per creature inside (`creatures_in_effect`; `spared(c)`: a damaging spell that lets the caster
  leave creatures out — "designate … unaffected", "creatures of your choice" — starts the caster's side unticked; the party's
side is the characters and the allies): its save
  bonus (a character's, a V1
  sheet's, a bonus typed earlier this session, else "?" and no roll), 🎲 `roll_save(i)` (logged), the total, **Saved** and the
  damage it takes; `roll_all_saves()`, an optional condition on a failed save, "Remove the area afterwards" (ticked for an
  instantaneous spell). `apply()` → `SpellTracker.apply_resolve` (the damage or healing through EncounterState, one summary
  line "Fireball (3rd level): 9 fire damage, DEX DC 14 — Beholder failed (9), Giant Rat saved (4)"); signals `resolved`,
  `message`; `typed_bonuses()`.
  Each creature's damage goes through its stat block's defenses: `defended(row, amount)` (`AttackMath.after_defenses`
  with `damage_types()`, several types share it evenly; the row says "0 damage (immune to fire)"). `ask_label` /
  `ask_text()`: "🎲 Ask Ana (Mira) for a Dexterity saving throw, DC 15, …" for the player characters ticked inside
  (rows carry `pc`, `who` = the character's player).
- **`ConcentrationPanel`** (`src/ui/hud/concentration_panel.gd`, the HUD's bottom-left corner, never blocking the table): a
  row per `concentration_check` — "Mira took 12 damage — concentrating on Web", DC and CON bonus, 🎲 `roll(row)` (logged;
  disabled when the bonus is unknown), the total, ✓ Kept / ✗ Lost (`decide(row, kept)` → `SpellTracker.resolve_check`);
  it closes when every row is answered; `dismiss()` (✕) keeps the open ones' Concentration; signals `message`, `closed`.

### 17.2 Spells at the table (`SpellTracker`, decisions D19, D6)

`Session.spells` (`src/core/spell_tracker.gd`) is attached to the open encounter after `Session.characters`:
- **Buffs** (`Buffs`, `src/core/rules/buffs.gd`): `TABLE` of spells that change numbers while they last (Bless, Bane,
  Shield of Faith, Haste, Slow, Shield, Blur, Guidance, Resistance, Hunter's Mark, Hex, Longstrider, Barkskin, Protection
  from Evil and Good, and reminder-only Heroism, Sanctuary, Stoneskin, Mage Armor), kept in `creature.extra.buffs` =
  `[{id, name, by, cast_id, concentration, ends_round | rounds_left}]` (`add`, `remove_where`, `remove_everywhere`, `list`,
  `text`, `names`, `display_name`). Never written into the creature's numbers (table AC goes back into the character
  file): the rolls ask — `ac(c, ruleset)` (Barkskin's minimum per edition), `attack_dice(c)` (`roll_attack(…, extra)`),
  `save_dice(c, ability)` / `save_advantage` (inside `AttackMath.roll_save` and ResolveSpellDialog's saves),
  `damage_parts` / `with_damage(o, attacker, target)` (the caster's marks), `situation` (attackers' Disadvantage, inside
  `AttackMath.situation`) — in AttackDialog, DmRules, PlayerAttacks and SpellTargets. `cast` returns `buff: true` and
  HudSpells opens `BuffTargetsDialog` (the caster's side nearest first up to `targets`, nobody for a curse, the caster for a
  self spell; `apply()` with the cast's caster, Concentration and end round). They end with the caster's Concentration
  (`_concentration_ended`), at `ends_round` (`_due`, Shield at its caster's next turn), are rebased with the fight, and go
  on a rest (`pass_time`). Shown: ✨ on the initiative row and "Buffs: …" in its tooltip, the stat block, the attack
  dialog's reasons and the target list's AC, the AI DM's snapshot (`buffs`, the AC with them); the token menu's
  ✨ Buffs (`HudMenus.buff_menu(c, hud)`) takes them off or puts one on by hand.
  Phones: the own sheet's ✨ chips (`phone_entries(c, enc)` → `[{name, text, left}]`, `me.character.buffs`) and the AC with
  them (`ac_buffed`); the public snapshot names the buffs of player characters only (`buffs` on the creature entry, left out
  when empty), never a monster's.
  Temporary bonuses (`Buffs.CUSTOM`): ✨ Buffs → ＋ Temporary bonus… (`CustomBuffDialog`: name, AC +/-, attack rolls and saves
  "+1" / "1d4" / "-2", damage on its own hits with a type, rounds or 0 = until taken off) adds an entry with its own
  `rule` (`custom_rule(ac, attack, save, damage, type)`, `of(b)` reads an entry's rule; `own_damage` is added to the
  creature's own hits by `damage_parts`); several with different names stack.
- **`cast(spec) -> {ok, error, effect, placed, info, self}`**: `spec` = `{character_id | creature_id, spell, option {kind,
  level}, class?}` (a monster: `ruleset, dc, attack, mod, char_level`, kind `"free"`). Spends the slot (`spent(rec, option,
  model)`: a slot of that level, a pact slot or the Mystic Arcanum; cantrips, rituals and free casts spend nothing), ends the
  caster's Concentration on another spell (`end_concentration`: its areas go) and starts this one (the creature gains
  Concentrating; a character's file gets `state.concentration` = `{cast_id, spell, name, level, duration, table, creature,
  ends_round | rounds_left}`), logs "Mira casts Fireball (4th level)" (type spell; the character's write logs it so V1's
  mirror changes add no second line). An area spell returns its MapEffect (`SpellMath.make_effect`, `info` in its `"spell"`
  key, centered on the caster); an emanation is anchored to the caster and placed at once (`placed`) — a stationary one
  (Tiny Hut, Globe of Invulnerability) is placed around it with no anchor, so it stays. Works away from a table too (a
  detached tracker: the file only). `turn_warnings(creature_id, spell, option, db)`: in a fight, the casts of this turn
  (round and active creature) against the edition's `spell_slots_per_turn` (2024: one slot) and `bonus_action_spell_rule`
  (2014: only an action cantrip besides a bonus-action spell) — warnings, never a block (D6).
- **Concentration**: the encounter's `concentration_dc_rule` is `concentration_dc(c, damage)` (`max(10, half)`, capped at 30
  under the creature's 2024 rules: its character's ruleset, else the table's — `table_ruleset()`, the one most linked
  characters use); `concentration_check(info)` relays the encounter's signal with `{creature_id, name, dc, damage, spell,
  bonus (SaveRolls.bonus: a character's CON save with 2024 Exhaustion's penalty, a V1 player sheet's, else null),
  disadvantage (2014 Exhaustion 3+)}`; `resolve_check(id, kept, total, dc)` logs "Mira keeps concentrating on Web (15 vs DC
  11)" / "… loses concentration on Web (7 vs DC 11)" and removes the condition. Whenever a creature loses Concentrating —
  a failed save, 0 HP, an incapacitating condition, the DM's toggle, End concentration — its concentration areas
  (`spell.caster` + `concentration`) are removed and its character's `state.concentration` cleared ("Vex's concentration on
  Hex ends" when nothing said why). `concentration_spell(id)`, `end_concentration(id, why)`,
  `end_character_concentration(id, sync)`.
- **Durations**: spells cast in a fight end at the start of the caster's turn in `ends_round` (its turn when it is a living
  combatant, else that round's first turn): the area goes ("Grease ends (1 minute)"), a concentration spell ends with its
  Concentration ("Hold Person ends on Mira (1 minute)"). Out of a fight the rounds wait (`rounds_left`) and count from the next
  fight's first round; a fight's end keeps the rounds left. The round fields are rewritten without log lines
  (`update_effect(…, false)`, `CharacterSync.edit(…, quiet)`).
- **Emanations** follow their creature (position and size, no log line); removing a creature removes its emanations and its
  concentration areas.
- **Rests**: `pass_time(rounds, resting_ids, long)` (the rest dialogs at the table: 600 / 4800 rounds) ends every spell whose
  time left (`rounds_left(entry)`) runs out — its area and Concentration go — and the resting characters' Concentration where
  the rest ends it (a Long Rest always: "Mira ends concentration on Bless (Long Rest)").
- `apply_resolve(effect_id, rows [{id, amount, heal, condition}], summary, remove)`; `SaveRolls.expr(bonus, disadvantage)` =
  "1d20+5" / "2d20kl1+5".
- **Spells aimed at creatures** (a leveled spell with a save or spell attack, no area, not Self — Hideous Laughter, Hold
  Person, Guiding Bolt; cantrips stay in the attack list): `SpellMath.targets_of(spell, slot_level)` → `{count, range_ft,
  kind: save | attack}` ({} otherwise, and for `NOT_TARGETED`: walls, summons, objects, rays, spells usually cast on willing
  creatures); `target_count` = 1 or the text's "up to three" / "twelve or fewer creatures", plus the higher text's "one
  additional creature for each slot level above N"; `fail_conditions(spell)` reads the conditions of a failed save from the
  text ("On a failed save, it has the Prone and Incapacitated conditions", "or be paralyzed"; a choice gives its first; none
  when the text names none plainly — Command, Banishment, Bane). `SpellTargets` (`src/core/rules/`, shared by the DM and the
  phones): `pick(enc, caster, spell, slot, ids, relaxed)` (1..count distinct, on the map, seen, alive, not the caster, within
  range by `AttackMath.distance_ft`; `relaxed` — the DM — only warns), `roll(…, numbers {dc, attack, penalty, exhaustion,
  ruleset}, rng)` → `{hits [{id, name, kind, saved | hit, crit, total, d20, dc | ac, damage, types, conditions}], text (with
  the AC), public}` (`AttackMath.roll_save` / `roll_attack` with the attack's situation and cover; the first damage roll at
  the slot level, half on a save that halves, `after_defenses`; condition immunities left out), `apply(enc, hits)` → undo
  entries `{id, before, after}` (HP, temp HP, death saves, conditions), `undo(enc, entries)` (where the creature still shows
  what the spell made). The conditions are not linked to the caster's Concentration: the DM ends them. The
  **`CastSpellDialog`** lists the creatures on the map for such a spell (nearest first, distance, out of range dimmed; more
  than the count or out of range only warn), and Cast rolls and applies them, logged "Mira: Hideous Laughter: Goblin fails
  the DC 13 Wisdom save (7) — Prone, Incapacitated".
- **`RestDialog`** (`src/ui/dialogs/rest_dialog.gd`): `setup(kind, sync, ids, chosen := [], tracker := null)`; one row per
  character (ticked: `chosen`, alive; a Long Rest's 0 HP rows — and a 2024 Short Rest's — unticked with the override), Short
  Rest dice per size (spend, typed values or 🎲 rolled — logged at the table —, unrolled dice rolled when resting) and the
  recovery features (Arcane / Natural Recovery: spent slots per level; Sorcerous Restoration: points; `recover_of(row)`, over
  the budget: a warning and left out), a Long Rest's **📖 Prepared spells…** for a class that prepares after it
  (`open_spells(row)`), a preview line per character; the list as tall as the window allows. `apply()` lets the rest's time
  pass at the table (`SpellTracker.pass_time`), then writes each through `CharacterSync.edit` with one "Short Rest — …" /
  "Long Rest — …" log line (type healing); signals `rested(lines)`, `message`.
- **`SpellsEditorDialog`** (`src/ui/dialogs/spells_editor_dialog.gd`): `open_for(id, sync, focus := "") -> bool` (`last_error`:
  unreadable, newer format, no spellcasting); a tab per `SpellLists` section — a class, Magic Initiate with its list and
  ability — and a `SpellPicker` per list (`pickers[section][key]`, `set_picks(section, key, ids)`): the table's count ("at least"
  for the spellbook), the spellbook feeding a Wizard's prepared list, the character's current picks kept visible; soft warnings
  under the tabs. `save()` writes `SpellLists.apply` through `CharacterSync.edit` with one log line ("Mira's spells: Wizard
  prepared spells +Fireball −Sleep"); signals `saved(text)`, `message`. Opened from the sheet, a Long Rest ("prepared": that
  class's tab first, "📖 Change prepared spells") and the launcher right after a caster is created.
- **`XpAwardDialog`** (`src/ui/dialogs/xp_award_dialog.gd`): `setup(sync, ids, chosen := [])`; experience points (total split
  equally among the ticked characters, the remainder shown) or a milestone level; each line shows XP → new XP / the next
  threshold and the level it makes available; `apply()` logs "Mira gains 450 XP (1,350): level 2 available" / "… reaches a
  milestone: level 4 available" (type info); signals `awarded(lines)`, `message`.
- **`NewCharacterDialog`** (`src/ui/launcher/new_character_dialog.gd`, its parts `WizardSpells`, `WizardToken` and `WizardInfo`): the
  new-character wizard. Steps (`steps()`, `go(±1)`, `show_step(s)`; Back next to Next, Create on the last): **Basics** (name,
  player, rules, level 1-20), **Species** (and lineage, with their traits), **Class** (subclass from its level, HP fixed or
  rolled, the class's first-level features), **Background** (2024: +2 / +1 or +1 to its three abilities; skills, origin
  feat), **Abilities** (standard array, 27-point buy or manual; warnings, never blocking: D6), **Choices** (only when the first
  level has some: class skills — the background's marked —, Expertise counting the skills picked on the same page, Fighting
  Style, Weapon Mastery…: `LevelUpChoices` widgets, `picks`), **Spells** (only for casters: a `SpellPicker` per list of each
  spellcasting class and casting feat — a 2024 background's Magic Initiate — at the character's level, `spells_ui`),
  **Token** (`token_ui: WizardToken`, `set_token_mode`: a library sprite of player_sprites — another character's only as a
  copy, "Use a copy" → its own `pc_` file; another character's AI token only as a full copy, `token_ui.ai_copy()`: the
  copy box ticked and locked, its own `pc_` file, the portrait and the 3D figures (`_figures_rigged`, `_figures`; then no
  new figure is ordered) copied, and `ai_copy_meta(file)` as the record's "portrait" (the source's consent and model,
  `cost_usd` 0, `copied_from {character, token}`), so a withdrawal finds it like any AI token — or an AI token from the player's
  photo, `token_ui.ai_panel: PortraitPanel`, docs/MEDIA.md §12, offered only where `PortraitFiles.problem()` is empty: else
  the button is off and says why) and **Review** (the numbers, proficiencies, spells, the token image and the model that
  made it, warnings, "join the party"). `fields()`, `validate()` (a name, a class, the character's own token),
  `build_record(id, roll)` (`CharacterCreation.build`: the first level taken like a level-up with its picks, later levels'
  HP and subclass, the spells; no undo entry), `select_sprite(path)`, `character_id` (chosen when it opens: an AI token's
  file name holds it). Create writes the token files (an AI token and its portrait, or the copy), then the record
  (`CharacterStore.create`, with the `portrait` entry); when the record cannot be written the files go again and the
  wizard stays open with its job (photo and results kept for another try). Only then are the photo and results deleted and
  `created(record, join_party)` emitted with the written record: the launcher (`_character_created`) rescans for a new
  `pc_` file, adds the party row and, for a caster without spells, opens the `SpellsEditorDialog` —
  `open_spells_editor(id)`.
- **`PortraitDialog`** (`src/ui/portrait/portrait_dialog.gd`): `open_for(character_id, sync) -> bool` (`last_error`: unreadable,
  newer format, or `PortraitFiles.problem()`); the `PortraitPanel` for that character: the consent stored with its earlier AI
  token is offered ("Use Eva's consent of 2026-10-03") while it stands and the record's `player` is the one who gave it,
  never applied by itself. **Save the token** writes a new `pc_` name (never one a character uses or used) and the portrait,
  then the record through `CharacterSync.edit` (one log line at a table, where the creature shows the new token at once; the
  earlier sprite stays in `sprite_aliases`); a failed record write takes the files back, an earlier AI token file goes once
  the new one is in place. **Delete the AI token…** (`confirm_delete()` → `PortraitDeleteDialog`: the earlier sprite that
  comes back, or a pick from player_sprites when there is none — another character's only as a copy, nobody's AI token) →
  `delete_token(replacement := "", copy := false)`: the record first (`PortraitFiles.without_token`: the AI token's name stays
  an earlier sprite, so party rows and creatures on it find the character), then the files. **Withdraw** marks the stored
  consent `withdrawn_at` and offers the deletion. At a table (no launcher runs) the adventure's party row follows the sprite
  (`PortraitFiles.rekey_party_row`); the launcher moves its rows when it reads the characters. Signals `saved(text)`,
  `message`. From the Characters tab (🎨 AI token…) and a character's token menu.

## 18. Phones: seats and the per-player protocol (`src/net/`, `web/play/`, ROADMAP §6)

Each player character gets a **seat**; its join link `http://<address>/play#k=<token>` opens the player's own app on a
phone. The classic page (`/`, `/ws`, `/map`, `/token/*`) keeps its bytes and protocol; the new app talks protocol 2 on
`/v2/ws`. Seats live in `user://player_seats.json` (0600); nothing new goes into config.json.

**Routes** (one port, all behind PlayerViewGuard's Host rule, the Origin rule on every upgrade and the peer rule below):
`/play` and `/tv` (`web/play/index.html`, its files named with their version; CSP `default-src 'none'; script-src 'self';
style-src 'self'; img-src 'self' data: blob:; media-src 'self'; connect-src 'self' ws://<the request's host>; base-uri
'none'; form-action 'none'; frame-ancestors 'none'`), `/app/<name>` (allowlist: `app.js`, `board.js`, `app.css`,
`conditions.json` from ConditionCatalog; cached for good), `/v2/info` (`{app, protocols [1, 2], version, features}`),
`/v2/ws`, `/portrait/<character id>` (a seated character's accepted `_characters/<id>/portrait.png`: its record has a
`portrait` entry whose consent was not withdrawn, §17.1; 404 otherwise).
`PlayerAppFiles` serves the app's files. **LAN only (D30):** `PlayerHttpServer.peer_filter = PlayerView.allow_peer`
(`PlayerViewGuard.allows_peer`: `is_lan_peer` — loopback, RFC 1918 / ULA, link-local, 100.64/10 for VPNs such as
Tailscale — or the same /64 as one of this computer's global IPv6 addresses, `v6_prefix`) drops every other peer at
accept time; a refused address is toasted once and listed in the Connection tab.
**Over the internet (opt-in):** with `PlayerView.set_tunnel_enabled(true)` (setting `player_view_tunnel`, the
Connection tab's "Phones over the internet") and the DM signed in (`SiteAccount`), `PlayerView.tunnel` (`SiteTunnel`)
keeps a WebSocket to `/api/room/<code>` on the site (`room_code()`: random, 12 characters without look-alikes, kept in
`user://site_room.cfg`; `DND_ROOM_CODE` in tests). Each phone request or WebSocket arrives as a stream of raw HTTP/1.1
bytes and becomes a `TunnelPeer` connection (`PlayerHttpServer.add_tunnel(peer, ip)`; host = the phone's public
address; no `peer_filter`, the guard and everything else as on the LAN). Messages: binary
`[type u8][stream id u32 LE][payload]` with `T_OPEN` (`{ip}`), `T_DATA`, `T_CLOSE`, `T_ACK` (the server writes at
most `TunnelPeer.WINDOW` 4 MB unacknowledged, in 64 KB chunks), and text `{t: "ready", base}`; the site refuses with
close codes 4401 (signed out), 4403 (the code is another account's: a new code), 4409 (opened again elsewhere: off).
While live, `get_urls()` / `get_link_bases()` start with `base` (`https://play.5e.illegal.audio/join/<code>/`),
`get_link_base()` is `base` (join links, pairing, cards) and its host is an allowed name; `get_tunnel_message()` says why it is not live.
`PlayerHttpServer` additions: `ws_paths`, `upgrade_guard(conn, path, headers)` (429 answers), per-connection
`max_message` / `ping_ms` / `timeout_ms`, the upgrade's `path` / `origin` / `user_agent` on `Conn`, `send_many` (one
encoding for many sockets), `disconnect_conn`, `ws_clients(path)`, `ws_count_from(ip)`, a route's `csp`.

| Class / member | Semantics |
|---|---|
| `SeatRegistry` (`PlayerView.seats`; tests set `.path`) | `{id "s_" + 6 hex, character_id, name, player_label, token, created, rotated, policy, max_devices 1-2 (2), locked, paired, last_seen}`, one per character. `ensure(character_id, name, player)` (a new seat's label is the character's `player`), `find_by_token(t)` (SHA-256 lookup, then `Crypto.constant_time_compare`), `rotate(id)` (re-pair: new token, `paired` false), `remove`, `set_label` (printable, ≤ 40), `set_max_devices`, `set_locked`, `note_joined` / `note_left`, `list()` / `get_seat` (copies), `seat_for_character`. Tokens: 16 random bytes as base64url (22 characters). Writes are atomic and private from the first byte; a corrupt file is kept as `.corrupt-<unix>` (every phone needs a new link). Signals `changed`, `failed(message)` (the file could not be read or written: PlayerView toasts it, the Seats tab shows it) |
| `PlayerHub` (`PlayerView.hub`) | The protocol: `on_open` / `on_text` / `on_closed`, `poll(now)` (hello deadline 5 s → 4000, ticks every 5 s), `push_state(snap, map_key)` (the state goes out only when its bytes changed; a `turn` event when the visible turn moved; every seat's `me` when it changed), `flush_me()`, `kick(seat)` (4001), `revoke(seat)` (4003, new token), `remove_seat`, `set_locked`, `seat_status(seat)` (`{devices, conns: [{ip, device, since}]}`), `connections()` (every socket, the classic page's too: role, seat, name, ip, device, since, msgs, rejected), `dm_messages()`, `upgrade_refusal(ip)`, `is_blocked(ip)`, `move_own_turn`, `max_sockets_per_ip` (8). Signals `notice(text, kind)` (the HUD toasts it: a 2nd device, a roll for the DM only, blocked attempts), `seats_changed`, `dm_message(entry)`. Client text fields are read only when they are strings (`_text`), so nested arrays never reach the log |
| `PlayerProjection` | `map_id(key)` (first 16 hex of SHA-256; the key holds a path), `state_message`, `me(enc, creature, record, sheet, summons)`, `turn_flags(enc, id)` (`my_turn`, `next_up` skipping the dead and hidden others), `sheet(record)` (the owner's read-only sheet: identity, abilities with saves, 18 skills with ranks, proficiency, AC, speed and initiative with Exhaustion, passive Perception, casting per class with DC / attack, slots, pact slots, Hit Point Dice, resources, ready spells with names, feature names with their source, the DM's features text, equipment, player notes, Exhaustion, Concentration, "level N available", the portrait URL; never the DM's notes, links, file names or the table it was played on), `portrait_url(record)` (`/portrait/<id>?v=<mtime>` of an accepted portrait, else ""; part of the hub's sheet cache key), `portrait_file(record)` (the file when the record's `portrait` entry names it and its consent was not withdrawn; the route, the sheet and the join cards use it), `feature_names` |
| `PlayerActions` | `move(enc, creature_id, msg, own_turn_only, locked)` → `{ok, code, msg, id, cell}`: the seat's creature and its summons only (`owned_ids`), `validate_move`'s bounds / walls / hidden / dead, the own-turn switch (D25: the creature or the summon itself acting). `roll(msg, record, creature, locked)`: free expressions (≤ 60 characters, DiceRoller) or checks from the sheet (`skill`, `save`, `ability`, `initiative`, `attack` = spell attack; `death` / `hit_die` stay with the DM), the modifier always the server's with Exhaustion (2024 −2 per level; 2014 Disadvantage on checks from 1, on saves and attacks from 3), Advantage / Disadvantage cancelling; `manual` = real dice (D23): `{"d20": n}` for a check (the bonus added here) or `{"total": n}` (refused with `bad_total`, "1d6 cannot roll 15; pick the dice you rolled.", when the named dice cannot make it); visibility `public` or `dm` (D24). `log_text` ("Mira: Perception 1d20+5 = 19 (real d20: 14) — DM only"). `text_of(v)`: a client's text field (strings and numbers; anything else ""). Refusal codes: not_yours, not_your_turn, not_on_map, hidden, dead, outside, blocked, locked, no_map, bad_request, bad_vis, bad_expr, bad_total, bad_check, no_sheet, not_available (+ rate_limited, read_only, duplicate, unknown from the hub) |
| `JoinCards` | `html(cards)` / `write(cards, path)` / `qr_svg(text)`: printable cards (D31), eight per A4 page, with the character, the player, an SVG QR code and the link as text; escaped; the file is private (`user://join_cards.html`) |

**Protocol** (ROADMAP §6.3/§6.4; JSON text frames, type in `"t"`, inbound frames ≤ 16 KB):
- Client first: `{"t":"hello","v":2,"mode":"player"|"tv","k":<token>,"inst":<hex per page load>,"did":<hex per device,
  localStorage>,"dev":<label>,"last_seq":n,"boot":<last boot seen>}`. Unknown or revoked key → `bye` + 4003; anything
  else wrong → 4000; 10 failed hellos in a minute from one address → 4029 and its upgrades get 429 (Retry-After 60) for
  a minute. `mode: "lobby"` (no key) is a phone picking a character: §18.1.
- Server: `welcome {v, role, seat {id, character_id, name}, policy {move, roll_vis ["public","dm"], manual_dice, locked},
  features, seq, boot}`, then `state {rev, map_id, snap}` (the classic snapshot, identical bytes for every v2 socket),
  (a creature on the party's side carries `ally: true` there and in `initiative_order`: additive, classic pages ignore it),
  then the seat's `me {rev, creature_id, on_map, hidden, my_turn, next_up, summons, position, footprint, locked, move,
  character {name, hp, hp_max, hp_temp, ac, speed, conditions, death_saves, initiative {value, mod, pending}, sheet},
  pending, requests}`, then the ring's events (100) newer than `last_seq` for its audience (all of them when `boot`
  differs). `event` kinds: `roll` (`by {seat, name}, label, expr, total, detail, crit, fumble, vis, manual`; public ones
  to every phone and TV, DM-only ones to the roller), `turn` (`combat, round, active {id, name}`), `notice` (to one seat:
  a 2nd device, the DM paused the phone, "You lose 7 HP (16/31).", "You are now Prone."). `ack {re, ok, code?, msg?}` per
  action; `tick {rev, me_rev, seq}` every 5 s; `bye {code, reason}` before a close.
- Actions (A4): `move {id, cell}`, `roll {expr | check {kind, key}, adv, vis, manual, label}`. An action's `n` with the
  page's `inst` is remembered per seat (32 per inst, 4 insts): the same pair again gets its first answer, never a second
  application; an older `n` is `duplicate`. The TV may not act (`read_only`).
- Handouts (§20, additive): `state` carries `handouts [{hid, title, text, image?, at, order}]` (the ones showing to everyone; `order` grows with every showing, newest first sorts by it) only
  while some show; a seat's `me` carries `handouts` (the ones showing to it alone); an `event` of kind `handout` (the same
  fields) goes to the audience when the DM shows one, and the app opens it once its lists hold it. `image` is `/handout/<key>`
  (128 random bits, reaching only the audience), served while the handout shows and 404 after. The classic page gets none of it.
- Limits: 10 messages/s (burst 30) per socket, rolls 2/s (burst 6); refused messages are strikes (one forgiven per
  second), 20 close the socket with 1008. Sockets per address: 8 (classic and v2 together). v2 sockets are pinged every
  5 s and dropped after 15 s of silence.
- Devices (D26): one `did` is one device; the same device or page replaces its older socket (4009, no notice); another
  socket of the seat silent for 7 s is dropped as dead; more devices than `max_devices` close the oldest (4009); a 2nd
  device is announced to the DM and to the seat's other device, never to itself (it is joined before it counts as the
  seat's, its welcome carries the event number after the notice, and the ring skips events about a device on replay).
- Close codes: 4000 protocol / hello timeout, 4001 kicked (the page stays away until the player taps Reconnect), 4003
  unknown or revoked link (the page forgets the cached key), 4009 replaced (the page offers "Use it here"), 4029 too many
  failed hellos, 1008 rate-limit abuse, 1009 frame too big, 1001 server stopping.

**PlayerView additions:** `seats`, `hub`, `sync_seats()` (a seat for every character linked on the open map, a new one
labelled with the character's player; on start and on every encounter), `get_seat_rows()` (the Seats tab's rows, then the map's player creatures that are no character
yet, `missing: true`), `join_link(seat, base := "")`, `get_link_bases()` (LAN addresses, then `<hostname>.local`),
`get_link_base()` / `set_link_base()`, `kick_seat`, `repair_seat`, `remove_seat`, `lock_seat`, `set_seat_devices`,
`set_seat_label`, `get_connections()`, `get_dm_messages()`, `is_move_own_turn()` / `set_move_own_turn()` (D25),
`get_classic_moves()` / `set_classic_moves("auto" | "on" | "off")`, `classic_moves_allowed()` and `every_pc_linked()`
(D29: in "auto" the classic page's drags are refused once every player creature on the map is a character whose seat a
phone joined since its last re-pair; whatever the setting, a paused seat's tokens and, with the own-turn switch on, every
token but the active creature's and its summons' stay put there too), `write_join_cards(seat_ids := [], path := "")`
(`join_cards_path`, `user://join_cards.html`; tests redirect it), `allow_peer(ip)` / `get_refused_peers()`,
`get_seat_error()`, `get_connection_counts()` (`{seats, phones, tv, shared, connecting}`), `get_player_count()` (seats
with a phone plus shared pages; `clients_changed(count)` carries it; `get_client_count()` stays every socket). While
DND_ASSETS_READONLY is set (test runs) `seats.path` and `join_cards_path` default to `user://test_sandbox`. Signals
`seats_changed`, `notice(text, kind)`, `dm_message(entry)`, `peer_refused(ip)`. Settings: `player_view_move_own_turn`
(false), `player_view_classic_moves` ("auto"), `player_view_link_base`.

**The app** (`web/play/`: `index.html`, `app.js`, `board.js`, `app.css`; vanilla, no external resource, every text set
with `textContent`): bottom tabs Map | Character | Dice (plus ✨ Spells for a caster, §18.2, and 📨 Handouts, §20), 100dvh and the safe areas, 44 px targets. Map: the canvas board
(map image / video / GIF, the calibrated grid, effects, tokens with HP bars for PCs and condition badges — a token without
art is a blue disc for a PC or an ally (the snapshot's additive `ally` key), red for a foe; the canvas
re-measured by a ResizeObserver; redraws only on changes, ~30 fps for a video or animated effects and ~12 fps for the
active token's pulse), opening on the own token at about 46 px per square once the map's size is known (a video's comes
with its metadata: `Board.sizeKnown()`, `onMapReady`; a centering done before is redone), pan and pinch, only the own token and its summons draggable (refused moves snap
back with the reason), "Your turn!" / "You're next" banner and the initiative strip (green for PCs, blue for allies, red for
foes; the toasts move above it), the own
token drawn half-transparent while the DM hides it. Character: the read-only sheet; tapping an ability, save, skill, initiative or spell attack opens a
roll sheet (Advantage / Disadvantage, Everyone / DM only, "Rolled a real d20?"). Dice: d4-d100 with count and bonus,
Advantage / Disadvantage, an expression, real dice ("I rolled…"), the result and the table's roll history; built once,
so rolls at the table and taps update the result, the history and the controls, never what the player is typing. Reconnects:
backoff 0.5 s → 10 s with jitter; at once on `visibilitychange` (a socket quiet for more than a tick is replaced),
`pageshow`, `online` and `focus`; closed on `pagehide`; 15 s without a message → a new socket; unanswered actions are sent
again with the same `n`. Another join link opened in the same tab (`hashchange`) starts over with the new key (the view, the
roll history and the last roll too). `/tv`: the same app as a spectator (D27; the `tv` class is set before the board
measures its canvas): the map fitted beside a large initiative list (smaller chips for a long fight, then scrolled to keep
the active one in view), the turn banner, public rolls as toasts ("(real dice)" when typed in), no input. Handouts (§20): the last tab, 📨 Handouts, while some show (a badge counts the unseen ones); a handout the DM
shows opens at once in a viewer over the table (a picture fits the screen, a tap zooms; a text keeps its line breaks); the TV
shows the newest one for everyone until the DM stops it (a caption leaves a picture at least half the screen, a long text gets smaller down to
16 px, and what still does not fit scrolls by itself, pausing at both ends). Test handles: `window.__app` (the client state), `__board`, `__act(msg)`, `__wake()`.

**DM side:** `PlayerViewPopup` has tabs **Connection** (as before, plus the TV link and every connection: role, device,
address, since, messages, refused; the status line counts players on phones, shared pages and TVs apart; refused
devices from outside the network are listed with the refused names), **Seats** (`PlayersSeatsTab`: a row per seat with its art, status — connected
devices and addresses, offline since, no phone yet, paused, one device only —, the player's name, QR, Copy link, Kick
and a ⋯ menu with New link (re-pair, confirmed), Pause, One device only and Remove seat (confirmed; only for a character
not on the open map, which always keeps a seat); a seat file failure in red; "Links use" the chosen address;
📱 Pair phones… shows each character's QR code in turn with ◀ / Next ▶ and its live status; 🖨 Print join cards…
writes and opens the cards; the own-turn switch (phones and the shared page) and the classic page's rule) and **Requests** (`PlayersRequestsTab`:
rolls for the DM only and device notices, newest first, counted in the tab title). The HUD toasts `PlayerView.notice`.

**Tests:** `tests/net/test_seats.gd` (the registry, a new seat labelled with its player, its file and permissions, a file that cannot be read or written,
token buckets, join cards, phone rolls and refusals without a table, impossible real-dice totals, the LAN rule and the
same-/64 IPv6 rule); `tests/net/test_protocol.gd` (the routes and their CSP, no HTML sinks in the
app, hello and its deadline, welcome / state / me, moves and every refusal, the own-turn switch, summons, rolls and their
audiences, real dice, rate limits, replay and de-duplication, the DM's changes as notices, ticks, devices, kick, re-pair,
remove, the frame cap, flooding, failed hellos, sockets per address, D29; a 2nd device's welcome first and no notice
about itself, connections by kind, the portrait only once the record lists it, its URL, the shared page keeping pauses and the own-turn switch, nested JSON
logging no engine error (an `OS.add_logger` Logger), a corrupt seat file and a refused device reported); `tests/net/test_canary.gd` (a sentinel in
every DM-only field, none in any frame to two players, the TV or the classic page; a seat's own data only to it);
`tests/net/test_handouts.gd` / `test_handout_e2e.gd` / `test_story_showings.gd` (handouts, §20); `tests/net/test_phone_e2e.gd` (headless Chromium at 390×844 through `browser_probe.py` — now with touch `drag` and `tap`
— and `browser_driver.gd`: pairing by link, the sheet, rolls, a finger drag of the own token, another PC refused,
reconnects after a dropped socket, sleep and a server restart, names with markup, kick, re-pair, typing that survives
the table's rolls, toasts above the strip, another link in the same tab, the TV at 1280×720 undistorted with a long
fight's list on screen, a video map opening on the own token (after a switch and on a load), no console error or CSP
violation); `tests/net/test_popup.gd` adds the Seats and Requests tabs (Remove seat only away from the map, the cards written to
the redirected path, the status counts by kind). `tests/net/v2_client.gd` is
the protocol client the tests use.

### 18.1 Phone actions, requests and the photo (ROADMAP §4 A5, §6.4/§6.5, §7)

The phones act on their own character under the DM's per-seat policy; the DM always wins. Everything below lives in
memory (a restart forgets it), nothing new goes into config.json, and every player change is logged with
`data.source = "player:<seat>"` (`EncounterState.log_source`, set while the change is applied: the table's own V1 lines
carry it). Texts a player types (whispers, a Ready trigger, notes) never go into the combat log, which config.json keeps.

| Class / member | Semantics |
|---|---|
| `PlayerPolicy` | per seat (`SeatRegistry.set_policy(id, key, mode)`, kept as `policy` in the seat file when it differs): `hp` (damage, healing, Set HP) `approve` by default (decision D21), `temp_hp`, `conditions`, `resources` (slots, pact slots, Hit Point Dice, limited features) `apply` (the DM can undo), `conditions_dm` (ending a condition the table set) `approve`, `notes` (player notes, equipment) `apply`, `turn` (End turn, Ready, Delay) `apply`, `death_saves` `apply`; modes `apply` \| `approve` \| `off` (`notes` and `turn`: `apply` \| `off`). `of(seat)`, `is_valid`, `stricter(a, b)`, `LABELS`, `MODE_LABELS` |
| `PlayerEdits` (static) | `check(ctx, msg)` → the action as it will be applied or a refusal; `apply(ctx, a)` → `{ok, undo[, what]}`; `describe(a)` ("7 damage", "uses a 1st-level spell slot", "Prone", "readies an action: …", "rolls a death save: 14, success"); `undo(ctx, entry)`: only while the table (or the character file) still shows what the change made, else "changed since; nothing was undone"; an End turn is undone while the next creature still acts in that round; a change that ended the creature's Concentration (Concentrating off, an incapacitating condition, 0 HP) keeps the spell's areas and the character's `state.concentration` in its undo, and Undo puts them back ("…; Spirit Guardians is back"). `resource_info(rec, key)`, `clean_text`, `printable`, `text_rev(text)` (first 16 hex of SHA-256), `death_text`, `whole`. HP, conditions and death saves (`t: "death"`, made by the desk from a roll) need the character on the open map; slots, resources and notes work away from it (`CharacterSync.edit`). Dead, Unconscious, Stable and Exhaustion are the DM's (`dm_only`); ending another condition the phone did not set itself (`ctx.own`; Concentrating is always the player's) is `dm_set` and falls under `conditions_dm`. A note text over 4000 characters is refused (`too_long`), never cut |
| `PlayerDesk` (`PlayerView.hub.desk`) | `handle(seat, msg)` (policy `off` → `not_allowed`, `approve` → a waiting request with its `pid`, at most 5 per seat, expiring after 10 minutes or when its creature leaves the map; `apply` → applied and kept in the seat's undo ring of 20; ending a condition the table set: the stricter of `conditions_dm` and `conditions`), `roll(seat, msg)` (answers to roll requests, death saves, initiative), `ping`, `whisper`, `whisper_to`, `approve(pid)` (checked again first: a stale absolute value fails), `deny`, `changes(seat := "")`, `undo(uid)`, `request_roll(seat_ids, spec)`, `cancel_request`, `requests()`, `pending_for` / `requests_for` (the seat's "me"), `death_save_state(seat)` (`due` on the creature's own turn in a fight before its save, `ask` out of a fight, else ""), `dm_name(seat, name)` (the character with the seat's player: names repeat). Death saves: in a fight only on the creature's own turn and once a turn (`not_your_turn`, `rolled`; an undone one may be rolled again), applied with Undo; out of a fight, or with `death_saves` on `approve`, a waiting request rolled when the DM approves; a natural 20 (back up with 1 HP) is shown, then waits for the DM unless `hp` is `apply`; one waits at a time. The conditions a phone gave its creature are its own while they last (`creature_changed` prunes them). Signals `event_out`, `dm_note`, `seat_dirty`, `changed`, `pinged` |
| `PlayerLobby` (`hub.lobby`) | `mode: "lobby"`: the welcome (`features ["claim"]`), then `{"t":"lobby","seats":[{id, name, player, creature}]}` — the characters on the open map whose link no phone used yet, their token through `/token/<creature>` (names repeat); `claim` (one per socket every 10 s, 5 waiting at most) → the DM's Allow sends `{"t":"paired","k":<token>,"seat":{id,name}}` once and closes the socket (1000), Deny sends the list again with `denied`. A claim whose seat is no longer free (its own phone joined, it left the map) is dropped and its phone gets the list with `gone`; Allow checks again and refuses then. A lobby socket gets no state, no events and cannot act otherwise (`read_only`) |
| `PhonePortraits` (`hub.portraits`) | the photo flow, on while `PlayerView.is_portraits_enabled()` (setting `player_view_portraits`, off by default), `PortraitFiles.problem()` is empty and a Gemini API key is set (`problem()` says why not; the Seats tab shows it): `upload` chunks (base64 checked before decoding, ≤ 12 KB each, in order, ≤ 2 MB per photo, 20 a second), the last decoded on the worker pool (`decode_photo`: JPEG or PNG by content, the frame header's size checked before any pixel — at most 2048 px a side, the app sends 1024 —, turned upright by its EXIF orientation, normalized; only the pixels are kept, in memory; a job that ends while decoding never waits for it: the task is collected in `poll`), `request` (the player's consent `{lang, text_version, adult}` and wishes; the DM's attestation still pending: `adult: false`, `via: "phone"`, `player_says_adult`), one photo per player at a time; `open(seat)` → `PhonePortraitDialog`, `send_draft` (the chosen token as `/portrait/draft/<job>/<128-bit key>.png`, only in that phone's `me`, `no-store`, gone with the job; the token, portrait and the model and style that made them are kept as shown), `on_choice_changed` and a new paid call (the card's token is no longer the draft: the draft goes, its address answers 404, the phone is back to generating / ready / waiting), `answer` (accept → exactly the draft shown is saved, retry → back to the DM, who approves another paid call, withdraw → deleted at once, also while the phones are paused; `remove` → `withdraw_consent`), `save` (the card's chosen token, `PortraitFiles.save_token`), `reject`, `withdraw_consent(seat)` (after accept: the record's consent is marked withdrawn at once — the portrait is no longer served — and the DM is asked, `unportrait:<seat>`, to delete the token: `open_removal` opens A2's `PortraitDialog` with its delete confirmation, `dismiss_removal`), `name_of(seat)` (the character with its player, as the DM's lists name it); jobs end after 24 h. States for the phone: uploading, checking, waiting, generating, ready, review, failed, then accepted / withdrawn / rejected / expired; `removing` after a withdrawn consent |
| `PlayerRequests` (`PlayerView.requests`) | the DM's side: `waiting()` (sheet requests, claims, photos, withdrawn consents; oldest first), `approve(id)` / `deny(id)` (a photo's approve opens its card; a withdrawn consent's opens the delete confirmation, its deny keeps the token for now), `changes`, `undo`, `request_roll`, `cancel_roll`, `roll_requests`, `whisper`, `messages` / `clear_messages`, `unread_count` / `mark_read` (messages the Requests tab has not shown), `seat_policy` / `set_seat_policy`, `open_portrait`, `waiting_count` |

**Protocol additions** (§6.4; every action acked, `n`/`inst` de-duplicated as in §18):
- `hp {op: damage | heal | temp | set, amount 0-999, base}`: `temp` and `set` carry the value the phone showed (`base`), a
  stale one is refused with `current`. Acks of a waiting request carry its `pid`. `condition {name, on}`, `resource {key:
  "slot:N" | "pact" | "hit_die:dN" | <resource id>, delta}` (`delta` changes what is left: −1 spends one), `sheet {patch:
  {player_notes | equipment}, base_rev: {…} | base: {…}}` (`base_rev`: the sheet's `text_rev` of the text the phone
  showed, so the frame carries one text; text ≤ 4000 characters, else `too_long`; control characters dropped; stale →
  `current` and `current_rev`),
  `end_turn {ready? ≤ 120 characters | delay?}` (on the creature's or its summon's turn), `cancel {pid}`.
- `roll` with `rid` answers the DM's request (its check and visibility win; a blind one takes no real dice: `blind_manual`);
  `check.kind: "death"` while dying (`roll_death_save`, a real d20 too; when, see `PlayerDesk`), `"initiative"` sets a
  pending initiative.
- `ping {cell}` (1 a second, burst 3; not replayed), `whisper {text ≤ 500}` (10 a minute), `claim {seat}` (lobby),
  `upload {job, seq, last, data}`, `portrait {job, consent, style, extra}`, `portrait_answer {job, answer}` (`{answer:
  "remove"}` without a job withdraws the consent for the accepted AI token).
- Server → phone: `me.policy` (the seat's policy, `locked`, `portraits`), `me.death_save` (`due` | `ask` | ""), the
  sheet's `text_rev {player_notes, equipment}` and `too_long [keys]` (such a text is shown in full, up to 20000
  characters, and only the DM edits it), `me.pending [{pid, kind, what, status, at}]`,
  `me.requests [{rid, kind, key, label, vis, note, dc?}]` (the DC only when the DM shows it), `me.portrait {job, state, text,
  url?}`; events `roll_request`, `proposal {pid, status: approved | denied | cancelled | expired | failed, what, text}`,
  `ping {by, cell}`, `whisper {from, text, mine?}`, `portrait {job, state, text, url?}`, and `roll` with `blind: true` and no
  total, detail, crit or fumble for a blind roll; `lobby` with `gone`. New codes: `not_allowed`, `stale`, `dm_only`,
  `none_left`, `all_back`, `too_long`, `rolled`,
  `no_resource`, `bad_amount`, `no_combat`, `not_dying`, `no_request`, `blind_manual`, `too_many`, `not_waiting`, `empty`,
  `paused`, `portraits_off`, `consent`, `too_big`.
- Pause: `PlayerView.set_paused(on)` (not remembered) makes every phone view only (`paused`; the shared page's drags too),
  `lock_seat` one; taking back a request and withdrawing a photo always work.

**The app** (`web/play/`): `app.js` (connection, map, dice, the lobby, the `App` object the others build on:
`on(event)`, the bottom sheet, `openRoll`), `sheet.js` (the Character tab: − Damage / + Heal / Temp HP, the waiting
requests with ✕, conditions, slot / Hit Point Dice / resource rows that spend or give back one, death saves, initiative,
notes and equipment — the inputs live in the bottom sheet, never on the sheet; a note edited meanwhile shows the other
text before the player saves over it; a text too long for the phone has no Edit), `actions.js` (the bar under the header
with the DM's roll requests, several folded into the newest and "＋N more", flashing instead of a toast; the turn bar
over the map: Roll initiative, Death save when due, End turn, Ready…, Delay — only Death save and End turn while down or
incapacitated —, the initiative strip placed above it however tall it is; ✉ messages with the DM; a long press pings),
`photo.js` (consent in English and Slovenian with the player's own 18+ box from `/app/consent.json`, made from
`PortraitConsent.TEXT`; `<input type=file accept=image/* capture=user>` and a chooser; a square crop with drag and
pinch; at most 1024 px re-encoded as JPEG 0.85 by a canvas, so no EXIF or location survives and an iPhone's HEIC becomes
JPEG; the upload in chunks; the DM's progress; the draft with Use it / Try again / Withdraw; after accept "Remove my AI
token"). `board.js` draws pings and reports a long press, and keeps the map in place when its canvas resizes. Toasts
show at most three lines (a tap on a long one shows all of it: a message opens the messages), move to the top while a
sheet is open and to the bottom on the photo screen. An action whose frame would pass 16 KB is refused on the phone; a
1009 close refuses the last one sent instead of sending it again.

**DM side:** the HUD's `PlayerRequestsPanel` (bottom centre: what waits, one tap — ✓ / ✗, Allow / Deny, Open… / Reject
—, and the phones' changes of the last 30 s with ↶ Undo; ✕ folds it to its title line — still counting what waits —
until something new comes, ▴ unfolds it, All… opens the Requests tab; pings are toasted),
`TabletopHUD.open_roll_request(seat_ids)` (token menu `TM_ASK_ROLL` "🎲 Ask for a roll…", ⋯ "🎲 Ask players to roll…") and
`open_player_requests()`; `RollRequestDialog` (who, skill / ability / save, DC and whether players see it, everyone /
only the DM / blind, a note); the Players window's **Requests** tab (`PlayersRequestsTab`: Waiting for you, Roll
requests with Cancel, Changes from phones with Undo — the newest 12, then "Show all N changes" —, Messages with Reply…;
its title counts what waits and the messages not seen yet; a withdrawn consent has Delete… / Later); the **Seats** tab's
⋯ menu ("The phone may" ▸ per policy key, ✉ Send a message…) and its switches "Players may send a photo for an AI token"
(with why the phones do not offer it now, e.g. no API key) and "Pause every phone"; `PhonePortraitDialog` (the A2
`PortraitPanel` with the phone's photo, consent and wishes: the DM's 18+ confirmation opens the job, then the priced
approval of every call, the review, 📱 Show the player, ✓ Save the token, Reject…; closing only hides it). The 2D table's
`PingLayer` draws pings. `PortraitFiles.save_token` keeps an accepted token for both the DM's dialog and the phone.

**Tests:** `tests/net/test_phone_actions.gd` (the app's files and the consent texts, policies, requests and their
approval, deny, cancel, stale values, expiry and map changes, direct changes and undo, a condition the DM set ending
only with the DM's tap, Undo bringing back a spell the change ended, slots, Hit Point Dice, resources, notes by revision
and too long, End turn / Ready / Delay, initiative, death saves — own turn, once, out of a fight, a natural 20, the
policy —, roll requests incl. blind, pings, whispers, the lobby incl. a claim gone stale, pausing),
`tests/net/test_phone_photo.gd` (the switch and the API key, upload limits, junk base64 without an engine error, a giant
picture refused before decoding, a decode never waited for, the consent gate, EXIF and location gone, the DM's card
against the Gemini mock, the draft for that phone only, taken back when the DM's choice changes, another try, accept of
exactly the draft shown, the consent withdrawn after accept, withdraw — also while paused —, reject),
`tests/net/test_phone_hud.gd` (the corner panel and its folding, the token menu, pings),
`tests/net/test_phone_actions_e2e.gd` (headless Chromium at 390×844: damage approved, temp HP undone, conditions — one
the DM set waits —, a slot, notes edited meanwhile, a text too long to edit, the turn bar — the death save on the own
turn, nothing to ready while down, the strip above the bar —, a blind request, four requests in one row, messages and a
long one in three lines, a frame too big refused without a resend, a long-press ping, the photo from the camera input
checked as a ≤ 1024 px JPEG without EXIF through the DM's card to the accepted token and its withdrawal, the lobby, no
console error or CSP violation); the Players window's suite (`test_popup.gd`) adds the Requests tab's count of unseen
messages and "Show all", and the Seats tab's reason the phones offer no photo; the canary (`test_canary.gd`) adds
another seat's whispers, notes and roll requests, a Ready trigger, a lobby phone and a blind roll's total.
`tools/capture/phone_shots.gd` screenshots the DM's side.

### 18.2 Phone spells and level-ups (ROADMAP §4 A6, §6.4; decisions D20, D28)

The phones cast their character's spells, aim an area on the map and send level-ups; the DM accepts, places anew or
rejects each one, and always wins. Requests live in the desk's memory like §18.1's (a restart forgets them); nothing new
goes into config.json, and every change is logged with `data.source = "player:<seat>"`.

| Class / member | Semantics |
|---|---|
| `PlayerPolicy` additions | `cast` (Casting spells) `approve` by default — `apply`: a cast whose area the phone did not aim is applied at once with Undo —, `prepared` (Prepared spells) `apply`, `levelup` (Level-ups) `approve` \| `off` (D20). An aimed area always waits for the DM |
| `PlayerSpells` (static) | `check_cast(ctx, msg)` → `{t: cast, spell, name, level, option, class, area, aimed, from_self, concentration, warnings}`: the spell ready (`ready_entry`; a spellbook spell not prepared is `not_ready`, a spellbook ritual casts only as a ritual), the option one of `SpellMath.cast_options` with one left (`none_left`), the caster not down or incapacitated (`cannot_act`); `place` builds the area from the rules data — an emanation or a sphere from the caster sits on it (not aimed), a cone or line from the caster only turns, a cube from the caster touches its space, any other area lies on the grid (`outside`) within `range_ft` from the caster's space with the table's diagonal rule (`distance_ft`; `out_of_range` names the feet), snapped like `MapEffect.snapped_center`; client numbers are numbers, never text. With `ctx.dm` (the DM approves) a spent slot and the range are warnings. `apply_cast(ctx, a, placed := null)`: `SpellTracker.cast` (slot, Concentration, the log line), the area added where the phone put it (one from the caster at its place now; `placed`: the DM's own placement gets the spell details), undo `{kind: cast, before / after (spent_state), effects, cast_id, ended}`; `undo_cast` while the slots still show the cast: its Concentration ends, its areas go, the slots come back, a concentration it ended returns ("…; Spirit Guardians is back"). `check_prepare` / `apply_prepare` (a class that prepares from its list, or a Wizard's spellbook: `SpellLists.options`, at most the table's count, `full`; undone through the record key `prepared:<class>`). `sheet_part(rec, model)`: the owner's sheet gets `ruleset`, `prepare [{class, label, count, from, prepared, options}]`, `arcanum [{level, used}]`, `concentration_info {name, spell, level, ends_round \| rounds_left}` and `custom_spells` (the DM's own spells the character has, with their text: the catalog holds the SRD only). `area_entry`, `effect_of`, `option_of`, `cast_text` (with a targeted cast's result). A spell aimed at creatures (§17.2) needs `targets` (`SpellTargets.pick`: `no_target`, `dead`, `too_many_targets`, `out_of_range` "Goblin is 45 ft away; Hideous Laughter reaches 30 ft." — warnings for the DM) and rolls each save or spell attack in the check (`targets`, `hits`, `text`, `public`); the desk logs it and tells every phone at once (an `attack` event), the ack carries `text`, and the approval keeps those rolls (`ctx.rolled`: the request); `apply_cast` applies them (undo `targets`), `undo_cast` takes them back where nothing changed since. `target_part(spell)`: the sheet's `spells[].target {kind, range_ft, counts}` (creatures per slot level from the spell's own) |
| `PlayerLevelUp` (static) | `rev(rec)` (16 hex of `LevelUp.SNAPSHOT_KEYS`: a level planned on another revision is `stale`); `plan_for(ctx, msg)` → the phone wizard's data: `classes` (own first, every other with its multiclass warning), `subclass {needed, options, chosen}` (the first is chosen until the phone picks), `hp {die, con_mod, fixed, gain_fixed, extra, roll, rolled, method, max_before, entered, first_level}`, `features [{id, name, text}]`, `choices [{key, type, kind (single \| multi \| asi \| feat \| spells \| swap \| text), title, count, optional, options \| feats (with a feat's own `increase`) \| abilities \| spells \| from \| preset, from_book}]`, `review {rows, picks, warnings, summary}` when asked (`LevelUpSummary`), `custom_names`; `check` (a level available unless the DM approves — `no_level` —, not at the highest level — `max_level` —, a class and subclass of the rules, picks well formed — `clean_picks`: ids, id lists, `{ABILITY: n}`, `{out, in}`; keys that are no choice of the plan dropped —, `offered_picks`: an ASI, a feat and a feat's +1 only where the level offers one, else dropped; an ASI beyond +2 / +1 + 1, an ASI with a feat other than Ability Score Improvement, or a feat's +1 that is not one ability the feat raises, by 1, to its maximum: `bad_request` — also for `plan_for` —, the warnings); `apply` (`LevelUp.take` through `CharacterSync.edit` with the summary line, undo `{kind: level}`), `undo` (while it is the last level: `LevelUp.undo`), `hp_of` (the first level's maximum, the fixed value, or the table's roll: rolled once per level and class, logged "Mira (level 6 hit points): 1d6 = 4" and reused — also when the phone then asks for the fixed value, after an Undo of the level and after a restart: it is kept in the character file, `ROLLS_KEY` `hp_rolls`, levels an Undo can no longer reach dropped), `what_of` ("level 6 (Wizard 6) · +7 HP (rolled 5); Spellbook Haste, Fly"), `level_undo` |
| `PlayerProposals` (`desk.spells`) | `limit` (two aimed casts and one level-up per seat: `too_many`, `levelup_waits`; a cast no more than the slot, pact slot or Mystic Arcanum left once the seat's waiting casts have theirs, `same_option`: `none_left` "Your casts waiting for the DM use every 3rd-level slot left."; a prepare already waiting is answered with its `pid`, and the prepared count includes the waiting ones: `full`), `pending_extra` (the caster's own template, its `option` and level in `me.pending`, D28; a prepare's `spell`, `class`, `on`), `waiting_extra` (spell, caster, template, warnings; a level-up's summary), `levelup_plan(seat, msg)`, `adjust(pid)` (a copy of the area for the table's placement tool, `aim` for a cone or line from the caster; the spell is cast where it lands — the encounter's `effect_added`, checked again with the DM's relaxations —, Esc leaves it waiting; the DM is told — `dm_note` — when the request went meanwhile, so nothing was cast and the area stays, when the check refuses it, and what it warns about), `ghosts()` (`[{pid, label "Mira – Fireball (3rd)", effect, caster, adjusting}]`), `review(pid)` (with its `seat`), `taken(pid, text, seat_id)` (the DM's wizard took the level: approved, in the seat's changes; when the request went meanwhile the phone hears "The DM applied your level-up: …"), `hp_rolls` (by character, a copy of the file's) |
| `PlayerDesk` additions | `session` (the Session: its `spells` tracker and diagonal rule; PlayerView sets it), `spells`; an aimed cast always waits; `ctx.dm` on approval, whose result adds `warnings` — `fresh_warnings`: what the check on approval warns about that the request did not show, e.g. "Mira (Ana): casts Magic Missile (3rd level) — ⚠ no 3rd-level slot left" (cast anyway, the DM's word; `RequestRows` tells it as a warning) —; a level-up never expires; waiting rows carry `action` (the phone's `t`); level-ups outlive a map change; `context`, `take`, `find`, `apply_action`, `decide`, `note_change` for PlayerProposals; `changes()` rows carry the cast's `effect` |
| `PlayerRequests` additions | `adjust(id)`, `ghosts()`, `open_level_up(id)` (the `LevelUpDialog` preset with the request — `preset(class, subclass, hp, picks, note)`, on its Review step, `from_phone` above the table —; taking the level approves it; `last_error`) |
| `LevelUpSummary` (`src/ui/dialogs/levelup/`) | the level-up in words for the DM's wizard and the phones: `rows` (before / after), `pick_lines` (a feat's +1 with the feat: "Feat Grappler (DEX +1)"; `increase_text`), `summary_line`, `warnings`, `name_of`, `dice_text`, `slots_text` |
| `PlayerAppFiles` additions | `aim.js`, `spells.js`, `levelup.js` and `data/spells.json` (`spell_catalog()`: `{attribution: {ruleset: the CC-BY statement}, notice (how the SRD text was changed), spells: {ruleset: [the shipped SRD records]}}`, spliced from `res://data/rules/*/spells.json` without parsing; the DM's own spells never: they reach their owner in the sheet) |

**Protocol additions** (§6.4; acked, de-duplicated as in §18): `cast {spell, option {kind, level} | slot: N, area?
{center: [x, y] (cells), rotation}, targets? [creature ids]}` (acked with a `pid` when it waits, and `text` for a targeted
cast's rolls), `prepare {class, spell, on}`, `levelup_plan
{class?, subclass?, hp: fixed | roll, picks?, review?}` → `ack {ok, plan}` (its kept ack is a "duplicate": a resend asks
again), `levelup {base_rev, plan {class, subclass, hp, picks}}` (`base_rev`: the sheet's `levelup_rev`; `hp`: "fixed" |
"roll", or `{method}`; `picks` keyed like `LevelUpPlan.apply`), and `cancel {pid}` takes a cast or level-up back.
`me.pending` casts carry `spell`, `aimed` and `area` (the caster's own template, D28), level-ups `level`; `me.diagonal`
("5-10-5" | "5"); the sheet adds `PlayerSpells.sheet_part` and `levelup_rev`, `levels_available`, `at_max`; the
welcome's features `cast`, `levelup`. New codes: `cannot_act`, `bad_spell`, `not_ready`, `bad_option`, `bad_area`,
`out_of_range`, `too_many_targets`, `no_prepare`, `not_on_list`, `full`, `max_level`, `no_level`, `levelup_waits`, `newer_file`. The hub
reads a seat's character away from the map again after each of its actions, and when the file's time or size changed.

**The app:** `spells.js` — the ✨ Spells tab (casters only): spellcasting (DC, spell attack roll), the concentration
banner (time left, End = the Concentrating condition off), the casts waiting for the DM (◎ shows the area, ✕ takes it
back), slot pips (tap: use / get back; the ones waiting casts will spend dashed), 📖 Change prepared spells (the class's options; a full list takes no more, the waiting changes counted; a change waiting for the DM shows ⏳ and is not tappable; the list keeps its place when it is drawn again), the
spells by level (C, R, 🎯 for an area; dimmed when not prepared) and the SRD attribution with the reformatting notice. A
spell's sheet: level, school, casting time, range, duration, components, save / attack / area, its text and higher
levels from the catalog (fetched once, `?v=` the app's version), "Cast with" (slots from the spell's level up, pact,
Mystic Arcanum, ritual; what is left once the waiting casts have theirs: "3rd (1 left · 1 waiting)"), warnings (none left, the concentration it ends, not on the map), ✨ Cast or 🎯 Aim on the map.
A targeted spell (the sheet's `target`) lists the other creatures nearest first ("Who must save — 30 ft", out of range
dimmed): a tap picks one (up to the slot level's count), 🎯 Pick on the map taps them on the board (attack.js's rings),
and Cast stays off until one is picked; the cast sends `targets` and the toast shows the rolls.
Aiming (`aim.js`, the board's `setAim`; its template rule and snapping are `MapEffect`'s): the template moves with a
finger (by the finger's way, or under a tap; snapped as on the table) or turns around the caster in 15° steps, two
fingers move the map, creatures inside are ringed (yellow, the party's side — characters, summons, allies — blue); the bar
counts them ("3 creatures inside (1 on your side)") and gives the distance, or "Out of range: 75 ft;
the range is 60 ft." (Send off); Send to the DM; the waiting area stays dashed on the caster's own map (`setGhosts`).
`levelup.js` — "▲ Level up to N…" on the Character tab while a level is available (the waiting one with ✕ instead): a
full-screen wizard — Class (other classes folded under "Another class (multiclass)") and subclass, Hit points (fixed, or
🎲 rolled by the table), Features and the level's choices (one option, several, the ASI or a feat with its own +1),
Spells (searchable lists, "Chosen: …", swaps, a Wizard's prepared list widened by this level's spellbook spells), Review
(the server's before / after rows, the choices and warnings) — then Send to the DM; toasts show at the top while it is open. Test handles: `window.__spells`,
`__levelup`.

**DM side:** the 2D table's `ProposalLayer` (a dashed template and a "📱 Mira – Fireball (3rd)" pill at constant screen
size, kept on the screen clear of the HUD's side panels) and the 3D table's `ProposalGhosts3D` (`AreaEffect3D.is_ghost`: a bright dashed edge over a faint fill) draw
`PlayerView.requests.ghosts()`. The HUD's corner panel (`PlayerRequestsPanel.hud`) adds ✓ Accept / ✎ Adjust / ✗ Reject for
a cast (Adjust hands the area to `hud.place_map_effect`; a cone or line from the caster only turns), Review… / ✓ / ✗ for a
level-up (the wizard in the HUD's dialog slot; a feat's +1 the phone chose stays selected) and ⚡ Resolve on an accepted cast's change while its area is on the map (the HUD's toasts rise above the panel where it covers their corner, a narrow window);
the Players window's Requests tab adds Review…; the Seats tab's ⋯ menu lists the three new policies. Beside an open 📖 Story
panel (§20) the corner panel keeps to the stretch between it (and the toasts' column) and the dock, narrowed to fit (at least
`MIN_WIDTH` 440 px): `PlayerRequestsPanel.set_lane(from, to)`, set by `TabletopHUD._layout_panels`.

**Tests:** `tests/net/test_phone_spells.gd` (the catalog and the scripts, the sheet's part, a cast approved and undone,
every refusal, an aimed area kept from the other phones and the TV, accepted where it was put, range and shapes, Adjust
— also of a request taken back meanwhile —, reject, cancel, the limit, expiry, the apply policy with a concentration
coming back, prepared spells, a character away from the map, casts waiting counted against the slots, a cast with none
left the DM is told of, a prepare waiting once, Guiding Bolt at a creature rolled at once and applied as rolled),
`tests/test_spell_targets.gd` (`targets_of` and `fail_conditions` in both editions; Hideous Laughter failed and saved,
upcast, too many, out of range, the rolls kept on approval, Guiding Bolt, Undo), `tests/net/test_phone_levelup.gd` (the plan, the roll
once — also across an Undo and a restart —, the review, the submission and its refusals, approve and undo, the DM's
wizard, a subclass, the ASI / feat payload: ability picks only where the level offers them, a feat's +1 kept by Review…,
an Epic Boon; a level-up that does not expire, taken after the phone took it back), `tests/net/test_phone_spells_hud.gd` (+ `phone_spells_hud_suite.gd`: the ghost on both tables, Accept, Adjust
with the placement tool, Resolve, a cast with no slot left told as a warning, toasts above the panel, Review…), `tests/net/test_phone_spells_e2e.gd` (headless Chromium at 390×844: the tab,
the phone's template rule and snapping square for square against `MapEffect`, a spell's text, a cast approved, Fireball
dragged into place and accepted, out of range, a cone turned and rejected, the concentration banner, prepared spells, a
Wizard's and a Fighter's level-up step by step, a waiting cast in the slot pips and "Cast with", a Cleric's prepared list
keeping its place with a change waiting, toasts at the top over the level-up; no console error or CSP violation); the canary (`test_canary.gd`) adds a
waiting Fireball and level-up that reach their seat only. `tools/capture/spell_phone_shots.gd` screenshots the DM's
side.

### 18.3 Attacks (DM dialog and phone)

- **`AttackMath`** (`src/core/rules/attack_math.gd`, pure): attack options `{key, name, source, kind (melee|ranged|save),
  bonus, reach, range [normal, long], damage [{dice, type, cond}], save {ability, dc, half}, area, recharge, count,
  mastery, note}` from a stat block (`monster_attacks(m)`: actions and bonus actions with an attack roll or a save with
  damage; `multiattack(m)` gives the count per attack) or a character (`character_attacks(model)`: the record's
  `"weapons"` `[{id, bonus, name}]`, else the SRD weapons named in its equipment text (`weapons_in_text`, "+1 longsword"
  keeps the bonus); versatile and thrown options, unarmed strike (monk die), ready attack or save cantrips with tier dice).
  Weapon proficiency from the class's `weapons` categories, the 2014 single weapons (`PROF_2014`) and the 2024 monk /
  rogue martial weapons by property. `monster_of(c)`: the creature's stat block link, else one named like it ("Goblin 3"
  → 2024 Goblin Warrior, then the 2014 Goblin). `distance_ft` (nearest squares, diagonals 5 ft), `in_range` (reach, long
  range = Disadvantage), `situation(attacker, target, o, foes, exhaustion)` (conditions on both sides, Prone near/far,
  a foe within 5 ft of a ranged attacker, auto-crit on Paralyzed/Unconscious within 5 ft, `blocked` when incapacitated),
  `roll_attack(o, ac, mode, rng, cover, penalty, d20, auto_crit, crit_min)` (natural 20/1, a real d20),
  `roll_damage(o, crit, rng, with_cond)` (critical dice doubled via `crit_dice`; "if the attack roll had Advantage"
  parts with Advantage), `after_defenses(target, parts)` (stat block resistances, immunities, vulnerabilities; Petrified),
  `roll_save(target, ability, dc, rec, rng, advantage)` (auto-fail STR/DEX when paralyzed etc.; `advantage` for Magic
  Resistance against spells — the attack dialog's spell options, ResolveSpellDialog rows `magic_resistance`),
  `crit_range(model)` (Champion). Traits: `trait_names(target)` (shown as "📜 Zombie: Undead Fortitude" in the attack
  reasons and as row tooltips), `has_trait(target, prefix)`, `fortitude(target, amount, types, crit, ruleset, rng) ->
  {applies, saved, total, dc, amount, text}` (Undead Fortitude: damage to 0 HP → CON save DC 5 + damage, a success
  leaves 1 HP; never against Radiant or a critical hit), applied by AttackDialog, ResolveSpellDialog, DmRules (the AI DM)
  and PlayerAttacks.apply (phones; `a.ruleset`).
  Weapons: `data/rules/<ruleset>/weapons.json` (`RulesDB.weapon(id)`, `weapon_ids()`; custom files may add `weapons`).
- **`AttackDialog`** (`src/ui/dialogs/attack_dialog.gd`): `TabletopHUD.open_attack(attacker_id, target_id := "")` from
  the token menu (⚔ Attack… on any creature; ⚔ <acting> attacks <this>… with `acting_creature()` = the active creature
  in a fight, else the selected one). Attack, target (nearest first, out of reach marked), mode preset from
  `situation` with the reasons, cover, the Multiattack count, then two steps, each with its Roll button and a field for real
  dice: **1 To hit** (`roll_hit(fresh)`, `d20_edit`: the natural d20s, one per attack, judged as they are typed) and, once
  something was hit, **2 Damage** (`roll_damage(fresh)`, `raw_edit`: what the dice show; `AttackMath.typed_damage` adds the
  bonuses), `total_spin` = the damage to deal. The OK button names what it does (`is_ready_to_apply()`: "Roll first", "Roll the
  damage", "Missed: done", "Deal 14 to Odile") and nothing is applied before its number is on the screen: one `attack` log line +
  `EncounterState.damage`. A save action ticks the foes within its area size; step 1 rolls each one's save (or takes a typed
  total). `ask_label` tells the DM what the table rolls ("🎲 Ask Ana (Mira) to roll d20+5 …"). The sheet's Combat tab lists the
  attacks and edits the weapons (magic bonus).
  **A phone's attack** opens in the same window (`TabletopHUD.open_attack_review`, `open_review(enc, who, a, record_of)`) with its
  target, d20 and damage filled in; the DM changes anything and confirms, declines or leaves it for later. `reviewed(outcome)` →
  `PlayerDesk.approve(pid, outcome)`; the window itself applies nothing. PlayerRequestsPanel opens it by itself, one after the
  other, once each, when no window, text field or tool is in use (setting `review_phone_attacks`, ⋯ menu).
- **Advantage preselected on the phone** (`App.advHint(kind, key, {target, dist, long})`, `advNote`): the roll sheet and the attack sheet preselect ▲ / ▼ from the character's conditions (checks and initiative: Poisoned, Frightened; DEX saves: Restrained; attacks: Blinded, Frightened, Poisoned, Prone, Restrained, Invisible) and, for an attack, the target's (Blinded, Paralyzed, Petrified, Restrained, Stunned, Unconscious; Prone near or far; Invisible) and long range, with the reasons under it; the player may change it (an attack's choice is kept until another target or attack). The table still applies `situation` to attacks; checks and saves roll as picked.
- **Phone** (`PlayerAttacks`, `web/play/attack.js`): `{t: "attack", key, target, adv?, d20?, damage?}` →
  `PlayerDesk.attack`: checked (on the map, the target visible, the attack on the sheet, in reach) and rolled at once
  (`damage` = what the dice show). By the seat's `attacks` policy it waits for the DM (default; hit or miss: the ack carries
  `{waiting, pid, text}` with the roll but no result, nothing is logged or told before the DM confirms), or counts at once
  (`apply`: ack `{hit, crit, text}`), or is off. When it counts: the `attack` log line vs AC, an `attack` event to everyone
  without the AC, the damage (one undo step with the roll). Approval uses
  `PlayerAttacks.recheck`, not a re-roll. The sheet's `attacks` list feeds ⚔ Attack in the
  turn bar on the player's turn and the sheet's Attacks card (any time: opportunity attacks). Tests: `tests/test_attacks.gd`, `tests/ui/test_attack_dialog.gd`,
  `tests/net/test_phone_attacks.gd`.

## 19. Campaigns (`BASE/campaigns`, ROADMAP §4 B1 and §8)

An adventure the DM owns, hosted chapter by chapter: `BASE/campaigns/<Campaign>/<NN Chapter>/<NN Encounter>/` holds the
encounter's map files (copies; names unique across `campaigns/` because `maps{}` is keyed by file name), `encounter.json`
and its own `config.json` (the live state, so creature lists never mix). The folder is git-ignored and V2 ships no official adventure
text or maps (its ready-made campaigns, §22, are original and use the DM's library maps). `BASE/campaigns` is the adventure dir of every campaign map (`ConfigManager.adventure_dir_for`): its
`config.json` holds V1 keys only (`maps` with `{w, h, scale, scan_data}`, the grid as `scan_data.v2_grid`), because V1's
launcher rewrites it. V1 lists `campaigns` as one folder with every registered map and opens an encounter from its folder's
`config.json` (verified with V1's own code, §15). V1's launcher, as on every map, rebuilds the creature list from its own
rows (`campaigns/config.json` tokens / player_sprites, usually none) and saves it: an encounter opened there loses its
creatures on the map, while `encounter.json` keeps the starting setup (Reset puts it back) and the characters keep their
state (the next V2 run brings them back).

**Formats** (Python-style JSON through `ConfigManager.write_json_atomic`; unknown keys kept; a file that cannot be read is
never overwritten; a newer `/2` file is read only):
- `campaign.json` `{format "v2-campaign/1", code, title, private, ruleset ("srd-5.2.1" default | "srd-5.1"), source {kind:
  map-pack | owned-book | owned-pdf | homebrew, product}, advancement (milestone | xp), party [character ids], chapters [{id,
  title, folder, encounters [folders]}], created}`. A campaign folder without one reads as a campaign named after the folder.
- `encounter.json` `{format "v2-encounter/1", title, kind? ("encounter" default | "scene": no battle map, see below), map, player_map, variants [{file, label, source?}], feet_per_square,
  rights (third-party-private (default) | own | cc-by | ai), map_source {kind, file, …}, creatures [{token, name, count, hp,
  ac, positions, hidden, size?, size_category?, ally? (on the party's side)}], party_start {character id: [gx, gy]},
  read_aloud [{title, text}], notes, xp, next, loot? [{name, qty, coins?}] (what the encounter holds, not found yet),
  quests? [{id (progress.json's), ends? (this encounter resolves it)}], milestone? (the milestone its end reaches)}`.
- `progress.json` `{format "v2-progress/1", current ("<chapter folder>/<encounter folder>"), encounters {id: {status
  (unvisited | ready | in_progress | cleared | skipped), map, started, ended, rounds, defeated (foes only), pcs_downed,
  allies_down, xp, summary, awarded, loot_ids (the loot entries its loot became)}}, sessions, quests, npcs, flags, calendar,
  loot}`.

| Class / method | Semantics |
|---|---|
| `CampaignStore` (src/io) | `is_scene(data)` (kind "scene"), `add_scene(dir, chapter, title, before := "")` (an encounter of kind "scene", rights own, its map a plain `SCENE_SIZE` backdrop "<Title> scene.png" registered on a `SCENE_GRID` placeholder grid; listed in campaign.json just before the encounter folder [param before] — its folder takes the next free number, the list gives the order —, its next that encounter, and every encounter whose next was that one now names the scene), `root_dir()`, `is_enabled()` (off while `DND_ASSETS_READONLY` is set without `base_dir_override`), `privacy_error()` (BASE is a git checkout that does not ignore `campaigns/`: nothing is written), `git_ignores(base, folder)` (`git check-ignore` on one path of each kind the store writes when git can read the checkout, cached until the ignore files change; else `gitignore_covers`), `gitignore_covers(base, folder)` (the `.gitignore` rules: a re-include that names a path inside, or one matching at any depth while only the folder's contents are ignored, is not covered), `writable_error()`; `create_campaign(fields) -> dir`, `add_chapter(dir, title) -> folder`, `add_encounter(dir, chapter, title, fields, number, before) -> path` ("NN Title" folders, listed in campaign.json, before the folder [param before] when given), `list_encounter(dir, chapter, folder, before := "")`; `load_campaign / load_progress / load_encounter -> {ok, exists, data, error, read_only, transient, foreign}`, `modify_* (path, change: Callable) -> Error` (`ERR_UNAUTHORIZED`, `ERR_UNAVAILABLE`, `ERR_BUSY`, `ERR_FILE_CORRUPT`, `ERR_FILE_UNRECOGNIZED`; a rolling `.bak-<unix>` at most every `BACKUP_INTERVAL` 600 s per file), `update_encounter`, `update_campaign`, `update_encounter_progress(dir, id, patch)`, `status_of(progress, id)`, `backup(path)`; `map_names_in_use()`, `unique_map_name(wanted)`, `register_map(file, dims, cal := {})`; `rights_of(map_path)` (a campaign map without `encounter.json` is private), `upload_refusal(map_path)` ("" or why it never goes to Google); `safe_name`, `numbered_folder`, `folder_number`, `folder_title`, `encounter_id` |
| `CampaignScanner` (src/io) | (a linked folder is no campaign, chapter or encounter, §13.4) `campaigns() -> [{dir, folder, title, code, error}]`; `scan(dir)` → `{dir, title, code, ruleset, advancement, party, data, managed, read_only, error, progress, chapters [{folder, path, title, listed, encounters [scan_encounter()]}]}` (the manifest's order, then unlisted folders; `sessions/` and `_`/`.` folders are no chapters); `scan_encounter` → `{id, folder, chapter, path, title, data, maps (the map first; no posters, no `<stem>.player.<ext>`), map_file, map_path, player_map, status}`; `map_files`, `find_encounter`, `encounters`, `map_encounters` (scenes left out), `campaign_dir_of` |
| `CampaignImport` (src/io) | `parse_name(file) -> {title, chapter, number, code, dims, grid, audience, label}` ("Map 1.2 - X (Gridded)", "WWR_02_X_30x20", "Chapter 3 - X - Player", "X - Player Version", "X DM Map"; a variant word counts in brackets or as a dash-separated part, a grid or audience word also at the end — "The Grid Room" stays a title —, a bare label word at the end only next to its plain twin or another label of the same name: "Tavern Day" + "Tavern Night"); `scan_folder(dir)` (the first named subfolder names the chapter; a folder named by variant words only — "Gridded", "No Grid", "Player", "DM", "Night", "Gridded Maps" — sets that variant for the files below it and names nothing, "Chapter 1 (Gridless)" does both, and a file named by variant words only takes its folder's title; groups per chapter and title: the main map — not for players, unlabelled, a plain one before the DM's, gridless first —, the gridded twin, the player version, variants labelled by what differs from the main map; images under 256 px skipped; at most 500); `detection_source(g)` (the gridded twin when it has the map's proportions), `hint_for(g, typed)`; `run(campaign_dir, groups, {kind: map-pack \| scan \| own, code})` (chapters by title are reused, folders made, files copied as "CODE c.e Title[ - WxH].ext", "… (label).ext", "<stem>.player.<ext>", each registered — with the group's `cal` as `v2_grid` for the files of its size —, `encounter.json` with rights and `map_source`); `add_map(enc, src, code, label, library_entry, source)` (an image or a library stand-in: the encounter's map when it has none, else a variant; a stand-in brings the library entry's grid — its V1 keys only —; an animated map its poster) |
| `CampaignReadiness` (src/core) | for a scene: "Picture" (ok when its map exists) and "Scene" (info: where it leads, `CampaignRun.next_of`) instead of map, grid, walls and creatures; `check(scan, enc, records) -> {items [{key, state: ok \| warn \| todo \| info, label, text}], ready, todo, warn, placed, walls, map_px, creatures}`: an emergency copy of a failed save (warn), map present (size, variants), grid (saved `v2_grid` ok; the file name's or another saved grid a warning; the 20-column default and unregistered to do), walls of this map, creatures (starting setup vs placed: fewer placed is to do before the first run; in progress with none of the starting monsters left a warning — the classic app's viewer drops them —, Reset puts them back), party (missing sprites, other rules), read-aloud (ok with its count, info without), player version (`PlayerViewMedia.player_version`: ok "Players see <file>", a warning for one of other proportions, info "None: players see this map"), and when encounter.json has them the loot it holds (info; "Found: …" once recorded) and its milestone (info) |
| `CampaignRun` (src/core) | `creature_rows(enc_dir, data)` (tokens from the encounter folder, then monster_tokens, summon_tokens, player_sprites; `positions`, `hidden`, size, speed, initiative, `monster` and `ally` carried on, RosterMerge puts them on new creatures), `party_rows(party, records, starts) -> {rows, problems, ids}`, `register_maps(enc)`, `prepare(enc)` (rows only add or reuse: twice adds nothing), `reset(enc)` (backup first; the starting creatures at full HP, party creatures removed — the next run brings the characters back —, effects, combat and log cleared, walls kept), `capture_setup(enc)` ("Keep setup": the map's monsters, not PCs or summons, become the starting creatures with their places, written over the starting row of the same token and name so `srd` and other keys stay, with speed and initiative modifier; the characters' places become `party_start`, where a run puts party creatures it makes new), `begin(dir, enc, map_file, state)` (in progress; the first start time kept; `current` keeps the open table's EncounterState so End reads its whole in-memory log), `next_of(scan, id)` (the encounter after it: the first of its next that exists, else the next one in the campaign's order across chapters; {} at the end), `summary(dir, enc)` (CampaignSummary on that log, else config.json's last 200 lines, since the start), `end(dir, enc, result)`, `participants(enc, party)`, `progress_entry`, `is_current`; `loot_waiting(dir, enc)` (encounter.json's loot while not recorded), `record_loot(dir, enc)` (it becomes loot found here: unassigned progress.json entries stamped with the session and encounter, a timeline line, once — `LOOT_IDS`), `open_quests(dir, data)` (its quests still open: `[{id, title, ends}]`), `close_quests(dir, ids, status := "done", encounter)` |
| `CampaignSummary` (src/core) | `build(entries, creatures, since) -> {rounds, defeated, pcs_downed, allies_down, text}` ("3 rounds · defeated: Goblin 1, Red Cass · down: Mira · allies down: Teo"; died in the log, also creatures removed since, or at 0 HP / Dead now; summons — now or by a `summon` line of the log — are not counted; allies — now, or by the `ally` their death and
removal lines carry, so also one removed since — are never defeated foes), `line`, `creature_dict` |

**Campaign tab** (`CampaignTab`, src/ui/launcher; the party is `CampaignPartyPanel`, the selected encounter `CampaignEncounterView` as `detail`): the campaign picker with ＋ New… and ⚙ (`CampaignEditDialog`: title, code,
rules, advancement, where the maps come from; changing the rules offers to switch the party's characters), the party
(`campaign.json` ids as chips: 📜 Sheet…, Remove; ＋ Add ▾ lists the characters and "✨ New character (rules)…" —
`NewCharacterDialog` preset to the campaign's rules, which writes the character and its token files; it joins the party and
the launcher rescans for its new AI token —; a character on other rules is offered the switch, its
`character.json` backed up first), the chapter / encounter tree (a scene as "🎭 Title") with each status (○ not prepared, ◉ ready, ▶ in progress,
✔ cleared, ⤼ skipped) and "n / m done" per chapter, ＋ Chapter, ＋ Encounter, ＋ Scene (before the selected encounter, else at the end of the selected chapter; `open_add_scene`) and 📥 Import maps… (a folder picker, then
`CampaignImportDialog`: one row per encounter with thumbnail, title, chapter (a new one as "Title (new)": Tree reads a range
option "name:id", so the options carry no ':' or ','; `chapter_shown(i)`), files and the grid GridDetector found; "30x20"
typed in the grid column runs the detector again with that hint and keeps its grid, else the typed one; only detected and
typed grids are saved). The encounter: its title (editable), status, the map list (variants) with ＋ Map ▾ (a map image…, a
library map as a stand-in: `LibraryMapDialog`, an AI map: `StandInDialog` §21, and 🎬 Animate this map…) and 📐 Grid… (`CampaignGridDialog`: the Maps tab's `MapDetailPanel` writing
`campaigns/config.json`), the preview with the grid and the creatures (`EncounterMarkers`: monsters red, PCs blue, allies green, hidden
hollow), the readiness checklist under "✔ Ready to run", "Can run · N warnings" or "N things to do" (the badge says "Never run"
for an encounter not prepared with nothing to do), notes (saved as you type, and before every action), and 🛠 Prepare, 📌 Keep setup, ↺ Reset… (confirmed),
🏁 End encounter… (`EndEncounterDialog`: the summary, cleared / skipped, the encounter's XP, "💰 Record the loot found here"
for encounter.json's loot (ticked), its open quests as "Done: …" boxes (ticked where the encounter resolves one), "🏁 Milestone:
…" for the milestone it reaches, notes → `progress.json`; ⤼ Skipped unticks the loot, the quests and a ready-made
encounter's award, and ✔ Cleared brings their ticks back, so a skipped encounter records only what the DM ticks after
choosing it; then `XpAwardDialog` preset to the campaign's advancement with the
characters who took part ticked and the milestone as its note; a ready-made encounter without a milestone in a milestone
campaign leaves the award unticked), 🎲 Run 3D and ▶ Run 2D (a scene: "▶ Run scene", always the 2D table, 3D disabled)
(`start_selected()`: refused with ERR_UNAUTHORIZED — and both Run buttons disabled — while `campaigns/` may not be written;
an encounter never prepared is prepared first, the maps of any other are registered; `Session.start_encounter(map, ZERO, [],
party rows)` — the encounter as saved plus the party, linked to their characters (§17) —, then `CampaignRun.begin`). The
launcher's "Restore unsaved changes…" also offers the emergency copy of the Campaign tab's encounter. Settings
`campaign_last` / `campaign_last_encounter` remember the selection.

**Scenes** (encounter.json `kind` "scene"): the story between maps — the road, the tavern, meeting the patron. A scene is an
encounter whose map is a picture (the plain backdrop `add_scene` draws, or any image added with ＋ Map ▾ and chosen like a
variant), so it runs on the 2D table with everything an encounter has there: the party linked to their characters, the
phones, the Story panel, read-aloud texts, handouts and the AI DM. It has no grid, walls or monsters to prepare. The AI DM's
`go_to_next_encounter` (the DM's ✓) clears a scene — an encounter stays in progress for its 🏁 End encounter… with XP and
loot, its summary a session note —, sets `CampaignTab.pending_run {dir, id, view}` (static, kept across the scene change;
the 3D table only for a next encounter that is no scene), carries the conversation over (`HudDmAgent._carry`) and leaves the
table once the answer is done and spoken (at most `LEAVE_WAIT_S`); the launcher's `_run_pending()` selects that encounter
and runs it at once.

**Rights:** `VeoPipeline.start`, and `resume` of a job whose frame was not sent yet, refuse a map whose encounter is
`third-party-private` (Google's terms forbid uploading other people's IP) before anything is sent; the free living map is not
affected. A file the encounter names as AI-made (its map with `map_source.kind` "ai", or a variant whose `source.kind` is "ai",
`CampaignStore.ai_made`) is "ai" whatever the encounter's rights; in an encounter whose rights are "ai" every other file counts
as private (§21).

The readiness item "Player version" names what the players' views show for the chosen map (`PlayerViewMedia.player_version`,
§20): ok "Players see <file>", a warning for a player version of other proportions, info without one. Progress, sessions,
handouts and the Story panel: §20.

## 20. Progress and sessions (`BASE/campaigns`, ROADMAP §4 B3)

A campaign's progress lives in its git-ignored folder, never in config.json: `progress.json` (sessions, loot, quests, NPCs,
flags, the in-game date), `sessions/NNN <date>.md` (one Markdown file per game session), campaign.json `handouts` with their
pictures in `<Campaign>/.handouts/` (a dot-folder: V1's scanner walks campaign folders and skips only those), encounter.json
`read_aloud` (the DM's own words; decision D36: no book text and no PDF pages) and `<map stem>.player.<ext>` player versions
(D35). Every write goes through `CampaignStore` (atomic, rolling backups, refused while `campaigns/` is not git-ignored or the
store is off during test runs).

**Formats** (additions to progress.json `v2-progress/1`, §19; unknown keys kept):
- `sessions [{n, date, started, ended (missing while it runs), present [character ids], encounters [ids], notes
  ("sessions/NNN <date>.md"), notes_text, recap, timeline [{t, tz, kind, text}], in_game {start, end}, file_md5, started_tz,
  ended_tz}]`; timeline kinds: start, end, attendance, encounter, loot, quest, npc, calendar, xp, handout, read_aloud, flag, note.
  `tz` / `started_tz` / `ended_tz`: the computer's offset from UTC in minutes when the time was stamped, so a winter session
  shows its winter clock in summer (stamps without one: the offset now). One session runs at a time.
- `loot [{id "l_…", name, qty, coins? {pp, gp, ep, sp, cp}, holder ("" unassigned | "party" | character id), found {session,
  encounter, title, t}, notes}]`.
- `quests [{id "q_…", title, status (open | done | failed), notes, added, closed?, template? (a ready-made campaign's quest
  id)}]`, `npcs [{id "n_…", name, attitude
  (friendly | indifferent | hostile, the 5e attitudes), where, notes, met}]`, `flags {name: bool}`.
- `calendar {months [{name, days}], year, era, day (of the year, 1-based), minute}`: no setting's calendar ships; presets "12 months
  of 30 days" and "January to December", or the DM's own months (a one-day month is a festival day). `{}` = no date set.
- campaign.json `handouts [{id "h_…", title, kind (text | image), text, file (".handouts/<id>.<ext>"), encounter, created,
  template? (a ready-made campaign's handout id)}]`.

| Class / method | Semantics |
|---|---|
| `CampaignCalendar` (core) | `normalized`, `is_set`, `parts` ({year, era, month, month_name, day, month_days, minute}), `format(cal, with_time)` ("14 Ches 1491 DR · 09:30 (morning)"; a one-day month alone), `advance(cal, minutes)` (across months and years, also back), `with_date(cal, year, month, day, minute)`, `with_months` (the month and day kept where they exist), `parse_months` ("Name days" per line or comma, 30 by default), `months_text`, `preset_months`, `span_text` ("+1 day 2 hours") |
| `CampaignLoot` (core) | `parse_coins` ("25 gp, 10 sp", "5 gp, 15 gp"; {} for anything else), `from_text(text, qty, found)` (coins or an item), `share(coins, n)` ({each, remainder} in gp / sp / cp), `split(list, id, holders)` (one entry each, the rest to the party stash), `with_entry`, `without`, `by_holder`, `describe`, `holder_name`, `entries` (junk left out) |
| `CampaignJournal` (core) | `new_quest`, `with_status` (stamps `closed`), `quest_line`, `new_npc`, `npc_line`, `flags`, `with_flag` (null removes) |
| `CampaignSessions` (core) | `start` (refused while one runs), `end`, `add_line(progress, kind, text, now, encounter)` (the running session only; an encounter id is listed once), `with_session`, `running`, `last`, `by_number`, `next_number`, `file_name` ("003 2026-10-03.md"), `present_of`, `with_present` (a late player joins the running session), `present_text`, `timeline`, `recap_draft` (the in-game days, who was there, the lines of `RECAP_KINDS`: encounters, loot, quests, XP — never NPC attitudes or story flags, the DM's own knowledge), `last_recap` (the last ended session with a recap), `tz_now` |
| `CampaignTracker` (io) | `change(dir, op, line, kind, session_n, encounter)` (progress.json read-modify-write; a line goes into the running session; the touched sessions' files follow), `start_session(dir, present, date)` (ERR_ALREADY_EXISTS while one runs), `end_session(dir, recap, notes)`, `note(dir, kind, text, encounter)` (nothing without a running session), `set_session(dir, n, fields)`, `running`, `progress` (every session with the Notes and Recap the DM edited in its file; they reach progress.json with that session's next change), `session(dir, n)`, `party_names` ("Mira (Ana)"), `character_names`, `stamp(dir, encounter, title)` (where and when), `write_files` |
| `SessionFile` (io) | `render` (title, played, in game, present / absent, encounters, Recap, Notes, Timeline with local times; a "#" line in the notes is escaped), `sections`, `peek` / `hand_edits` (Notes and Recap the DM edited in the file since the app wrote it — `file_md5` — are taken back; the file is backed up before it is rewritten), `write_text` / `write_bytes` (atomic; refused through a linked folder below `campaigns/`: `link_error(path)`),
`write_session(dir, s, text)` (a file of that name the app has not written yet — no `file_md5` — is backed up first),
`path_of`, `clock(unix, with_date, tz)` (at the stamp's own offset), `started_at(session)` |
| `CampaignHandouts` (io) | `list`, `find`, `add_text`, `add_image(dir, src, title, encounter)` (upright by its EXIF orientation, re-encoded: at most 2048 px, PNG with transparency else JPEG, nothing of the source's metadata such as EXIF / GPS), `update`, `remove` (and its picture, never inside a linked `.handouts/`; a picture is never written through one either), `image_path`, `is_showable`, `load_upright(src)`, `encode(img, max_px, quality)` (0 px: the source's size) |
| `PlayerMaps` (io) | `add(enc_dir, map_file, src)` (upright, the map's proportions required; re-encoded at its size without the source's metadata and written atomically; an earlier one backed up; registered in campaigns/config.json for V1; named in encounter.json for the main map; refused in a linked folder below `campaigns/`), `remove` |
| `PlayerViewMedia` (net) | `player_version(map)` (encounter.json's `player_map` of its main map, else `<stem>.player.<ext>`; "" when none or of other proportions, 2 %), `player_candidate`, `player_files(map)` (every `<stem>.player.<ext>` in any letter case, as the scanners hide them), `served_map`, `same_shape`, `same_proportions`. The PlayerView serves it at `/map` (the 2 s keepalive notices one appearing or going); the DM's table keeps the map. The library scanner lists no `.player.` file as a map. |
| `PlayerHandouts` (net, `PlayerView.handouts`) | `show(h, file, seats := [], campaign)` (one showing per handout and campaign; shown again it widens its audience, to everyone it becomes public; pushes the state and every `me` at once, then the `handout` event), `update(id, campaign, h)` (a corrected title or text reaches whoever sees it; nothing opens again), `stop(hid)`, `stop_handout(id, campaign)`, `stop_all()`, `end_read_aloud_elsewhere(map)` (on every encounter start: the read-aloud texts of other encounters end), `showing()`, `showing_of(id, campaign)`, `public_list()`, `for_seat(seat)`, `route(path)` (`/handout/<key>`). Every showing carries a growing `order`. Kept in memory: a restart ends every showing. |
| `HandoutShow`, `HandoutShowButton` (ui) | the audiences (everyone, then each seat "Only Mira (Ana)"), `show(dir, h, seats)` (+ the timeline line "Handout "Letter" shown to everyone"), `read_aloud(encounter, index, card)` (a read-aloud text as a handout, id `ra:<encounter>:<i>`), `refresh(dir, h)` (an edited handout that shows), `stop`, `status_of`, `showings()` (newest first), `icon_of`; the "📨 Show ▾" menu button |
| `SessionAttendance` (ui) | who is at the table from the phones: `phones(ids)` (character id → `here`: its seat's phone connected now or within `RECENT_S` 2 h — a phone in a pocket closes its socket —, `away`: a phone joined its link once but is not here, "": no phone yet or the player view off), `default_present(states)` (the ▶ Start ticks: while a party phone is here, everyone but the players whose phone is away; else everyone), `settle(dir)` (the phones here when the session started took the DM's ticks), `watch()` (from the HUD's Story and the Campaign tab's session bar: `PlayerView.seats_changed`, coalesced per frame), `note_connected()` (a party member whose phone joins a running session is marked present with a 👥 "Bran (Luka) joined on a phone" line — once per session, so the DM's untick stays) |
| `ShowingNowBox` (ui) | "📨 Showing now (N)": every showing of any encounter or campaign, its audience and ■, and ■ Stop all; hidden while nothing shows (the Story panel and `HandoutsPage`) |

**UI.** The Campaign tab's `CampaignSessionBar` (under the campaign's line): the running session or the last one, the in-game
date, ▶ Start session… / ■ End session… (`SessionDialog`: the date, who plays — the party, ticked from the phones: 📱 connected,
"📱 not connected" unticked, `SessionAttendance` —, "Previously" with the last
recap; ending: the recap, drafted from the timeline, and the notes) and 📒 Progress… (`CampaignProgressDialog`, pages
`SessionsPage` — the list, attendance, recap, notes, the timeline, the file —, `LootPage` — add an item or coins found in an
encounter (💰 Its loot: the loot a ready-made encounter holds, recorded at once), 🎁 Give to ▾, ⚖ Split evenly among the
characters playing, totals per holder —, `QuestsPage`, `NpcsPage`,
`CalendarPage` — the date, −1 h … +7 days, the months, story flags — and `HandoutsPage` — texts and pictures, for an encounter
or the campaign, 📨 Show ▾ / ■ Stop showing; a correction to a handout that shows reaches the phones and the TV; 📨 Showing now).
Typed text is saved after 0.8 s and when the page or window closes. A dialog whose save fails stays open with what was typed. The encounter
view adds 📖 Read-aloud… (N) (`ReadAloudDialog`: titled texts, reordered, saved to encounter.json) and, under ＋ Map ▾, 👁 A
player version of this map… / ✕ Remove its player version. At the table, `StoryPanel` (📖 Story, both tables): the campaign of
the open map (else the one with a running session, else the launcher's last), its session (▶ Start… / ■ End…), the date with +1
h / +8 h / +1 day, "👁 Players see <file>", 📨 Showing now, tabs 📖 Read-aloud (each text with 🔊 Read aloud — `speak(text, index)`, set by the HUD to `HudDmAgent.read_out`: the AI DM's voice reads it word for word even while its 🔊 is off and marks it read —, 📨 Show ▾ / ■ Stop), 📨 Handouts
(this encounter's first; "Previously… (session N)" on top, shown only after its full text in a preview where the DM may shorten
it — kept as that session's recap) and 📝 Notes (the encounter's and the running session's), and 💰 Loot… / 🏆 XP… (with the
open encounter's milestone as its note) / 📒 Progress…. The optional AI recap of ROADMAP B3 is not built: recaps are drafted from the timeline.

**Timeline lines** come from `CampaignRun.begin` ("Goblin Ambush begins" / "Back to Goblin Ambush") and `end` ("Goblin Ambush
cleared: 3 rounds · …"), the XP award after End encounter and the Story panel's 🏆 XP…, handouts and read-aloud texts shown,
loot found and who got it, new quests and their status, NPCs met and their attitude, flags and the date, a late player's phone
joining (`SessionAttendance`) — while a session runs.

## 21. AI stand-in maps (`BASE/campaigns`, ROADMAP §4 B4, decision D38)

For an encounter without a map (or as a variant of its map): a battle map from the DM's own description, made by a Gemini
image model through A2's `GeminiImageClient` (`images_required = false`: a map may go without an input picture), priced and
approved per call like the AI tokens (ROADMAP §3 "Money", §7 gates), with an **exact grid**: the picture is asked for in the
aspect ratio Gemini makes that is nearest to the squares wanted, then cut to whole square cells from its corner, so the
grid needs no detection. `GridDetector` still checks the picture for grid lines the model drew anyway. The map is saved
into the encounter folder with its grid (campaigns/config.json `scan_data.v2_grid` + `w/h`) and is an ordinary campaign
map from then on: the table, the player view, the wall suggester (at the table: ⋯ → Suggest walls…) and Animate (Veo) read it.

```
description (+ an optional photo of the DM's own sketch, or an earlier picture) ─> plan (aspect ratio, cols × rows)
 ─> request card: model and size, price, session budget, the DM's approval ─> generateContent ("store": false)
 ─> GridDetector (the plan as its hint) ─> crop to whole squares (or crop / pad to the drawn lines) ─> review
 ─> Use this map ─> "<CODE c.e Title> - <cols>x<rows>.jpg" + maps{} entry with v2_grid + encounter.json
```

**The plan** (`StandInGrid.plan(cols, rows)`): the nearest of the 10 aspect ratios every image model accepts (1:1, 5:4, 4:3,
3:2, 16:9, 21:9 and their portrait twins; nearest in log ratio); one side stays as asked and the other grows to the ratio
(`rows = round(cols / aspect)` when the picture is narrower than asked, `cols = round(rows × aspect)` when wider), so the area
asked for is always on the map: 30 × 20 → 3:2, 30 × 20; 24 × 20 → 5:4, 25 × 20; 40 × 20 → 16:9, 40 × 23; 10 × 40 → 9:16,
23 × 40. 4-100 squares a side. `expected_px(aspect, size)` is Google's resolution table (1K: 1264 × 848 for 3:2; 2K and 4K
twice and four times), `px_per_square` warns below 60 px (soft on a TV). The prompt (`StandInPrompts.build`) gives the size in
squares and feet (`feet_per_square` of encounter.json), the straight-down view, no grid lines, text, labels, frame, people or
creatures, a style (painted battle map, realistic, ink and watercolour) and, with a layout picture, what to take from it.

**The grid check** (`StandInGrid.check(det, cols, rows, px)`, on a worker after every picture): no printed lattice → the
planned grid, `fit()`: the centered crop holding exactly cols × rows square cells (cell = min(W / cols, H / rows); a 2528 × 1696
picture for 30 × 20 loses 11 px of its height); lines at the planned cell size (within 4 %) → `matches`: the map is aligned to
them; other lines (within 2.5× the planned cell either way; finer or coarser lattices are textures such as tiles) →
`differs`: the DM chooses between the planned grid and the drawn one (the drawn one first when the detector is at least 60 %
sure). `align()` turns a drawn lattice into the region that starts and ends on its lines: a partial
edge cell at least half visible is padded to a whole one (the picture's edge mirrored in, `crop_pad`), a smaller one cropped.
The result (`make_map`) is the map image and its calibration (origin at the corner, source "dm" for the plan, "detected" for
drawn lines); V1's grid (`width / w`) is the same lattice.

| Class | Semantics |
|---|---|
| `StandInCatalog` (media) | the choices (Lite 1K and Nano Banana 2 1K drafts, Nano Banana 2 2K / 4K and Pro 2K / 4K finals), `estimate_cost_usd(model, size, references)` from PortraitCatalog's per-token prices and Google's image tokens per size (Lite 1K $0.03; Nano Banana 2 1K $0.07, 2K $0.10, 4K $0.15; Pro 2K $0.15, 4K $0.26), `actual_cost_usd`, `validate`, `available(models)` (priced and in the live model list), `label`, `is_draft` |
| `StandInGrid` (media) | `ASPECTS`, `nearest_aspect`, `plan`, `expected_px`, `px_per_square`, `fit`, `check`, `align`, `make_map`, `crop_pad` (thread-safe) |
| `StandInPrompts` (media) | `build({description, cols, rows, feet, style, layout})`, `STYLES`, `clean_description` (at most 2000 characters), `description_from(title, encounter data)` (the title, then the notes, else the first read-aloud text; for a ready-made encounter the first read-aloud text and the notes' "Terrain:" part only, never its story, secrets or party sizes), `terrain_note(notes)` |
| `StandInJobs` (media) | `user://stand_in_jobs/<id>/`: `job.json` (the encounter folder, the inputs, every call with its prompt, model, size, aspect, plan and cost, failed calls, `accepted`; never the key), `layout.jpg` (the layout picture as sent), `result_<n>.png\|jpg` (owner-only); one job per encounter (`for_encounter`), so paid pictures survive closing the dialog; `prune`: a job goes 7 days after its last change |
| `StandInPipeline` (media, Node) | one job at a time, kept by `CampaignEncounterView` (a call goes on when its dialog closes; Run and another encounter's dialog wait for it): `open_for(enc)` (ERR_BUSY while a call runs or a map is saved for another encounter; a grid check still running is dropped, so another encounter never shows or saves that picture), `set_sketch(img, from_file)` (a campaign map whose rights are private is refused: `CampaignStore.upload_refusal`; a transparent background becomes white; at most 1536 px, a fresh JPEG without EXIF), `confirm_own(on)` (the DM's word that the sketch is theirs to send; a draft made here always is), `use_result_as_layout(i)`, `rotate_layout`, `clear_layout`, `refresh_models`, `check(req)` (busy, nowhere to keep the map, no description, an unpriced model or size, an unconfirmed sketch, the model list, the model in it, the approved price — a stale one is refused —, the session budget `PortraitBudget` shared with AI tokens, the key), `start(req)` → `generated` → `review(i)` (worker: decode, `GridDetector.detect` with the plan as hint, `check`, `make_map`, a ≤ 1600 px preview) → `reviewed` (`current` names its job), `set_grid_use(plan \| drawn)`, `accept(code, replace := false)` (refused for another job's picture or while its grid check runs; the picture, its grid and the encounter are fixed when it starts and the grid choice, Discard, another check, a new call and other encounters wait until it is written — `is_saving()`, state `saving`; JPEG on a worker, then `StandInMaps.save`; the encounter is read again so the next map is a variant), `saved_as(i)`, `discard_result(i)`; never retries |
| `StandInMaps` (io) | `encode(image)` (JPEG 0.92), `save(enc, jpeg, cal, meta, code, replace := false)`: "<CODE c.e Title> - <cols>x<rows>.jpg" (" (AI)" for a variant; unique across campaigns/; the WxH keeps V1's file-name grid), written through a temp file (`SafeFiles`: never through a link), `CampaignStore.register_map` with the calibration, encounter.json: its `map` with `map_source {kind: "ai", model, size, created}` and rights "ai" (when the rights were the default private ones) when it had none; with `replace` its `map` and `map_source` while the earlier map becomes the first variant (`{file, label: "Library map" \| "Earlier map", source}`; a library link stays a link) and `player_map` is cleared; else `variants += {file, label: "AI", source}`; and `stand_in {file, prompt, model, size, aspect, cols, rows, layout, cost_usd, created}` → `{ok, error, file, path, main, replaced}` |

**UI.** The encounter view's ＋ Map ▾ has "✨ An AI map from your description…" (`open_stand_in()`) and "🎬 Animate this
map…" (`open_animate(path)`: the media `AnimateMapDialog`, made on first use and kept, with the map's saved grid; Veo refuses
private maps itself). `StandInDialog` (src/ui/launcher): 1 The place (the description, Fill from ▾ the notes or a read-aloud
text, style, size in squares and the plan line), 2 Layout sketch (Choose a photo… — upright by its EXIF orientation —, ⟲ ⟳ ✕,
"This is my own sketch (or a map I may share)" right under them, scrolled into view when a sketch is chosen), 3 Request (the
key and model status, the picture choice with its price, size
and pixels per square, "Spent this session" with the cap, "I approve this paid call: about $X" — cleared after every call and
whenever the price changes —, ✨ Generate ($X), the status naming the current reason Generate is off, Show what is sent) and
`StandInReview` (4 Review: the picture with the grid the map keeps, every picture of the job, the grid check line, the grid
choice when the picture has lines of its own, ↻ Use as layout, ✕ Discard, "Instead of <map>" (when the encounter has a map: the AI map replaces it, the earlier one stays a variant), ✔ Use this map — off for a picture already saved;
while it saves, the grid choice, the pictures and the actions wait — and after saving where it went with 🎬 Animate…). The
readiness item "Map" names the AI map as a way to get one. While a call runs, the Campaign tab's Run waits for it, and the
Maps tab's ▶ Launch and Start fresh ask first: leaving the launcher loses the picture, and Google may still bill it.

Not built: the Batch API (half price for overnight preparation) and an AI map for a library category.

## 22. Ready-made campaigns (`res://data/campaign_templates`)

Original adventures installed as ordinary private campaigns (§19): three campaigns (The Witchwood Road 1-3, Bones of
Xibalba 3-5, Salt and Storm 4-6) and six one-shots. Their text is original; monsters and magic items are the SRD's
(`ATTRIBUTION.md` there). An encounter may bring its own AI-painted battle map (`maps/`), a creature its own token
(`tokens/`) and a template its ready-made characters (`pregens.json`), so a group can install and play at once; the DM's
library maps are named by category and file only (never shipped) and stay beside an own map as a variant.

```
data/campaign_templates/<id>/template.json   the adventure
                            /maps/.gdignore  + <c.e Title> - <cols>x<rows>.jpg and its sidecar <…>.json   own maps
                            /tokens/.gdignore + <slug>.png and its sidecar <slug>.json                      own tokens
                            /pregens.json    the ready-made characters
```
Godot imports nothing under `maps/` and `tokens/` (their `.gdignore`); a sidecar holds what made the picture (prompt,
model, size, cost, grid, every paid call: tools/campaign_templates, docs/MEDIA.md §13).

**template.json** (`"format": "v2-campaign-template/1"`): `id` (= folder), `kind` campaign | one-shot, `title`, `code`,
`pitch`, `levels` [low, high], `party_size` [smallest, largest] (the parties it is balanced for), `balance_party` (4: the
party the encounters are written for), `rulesets` (both), `advancement`, `hooks`, `quests` / `handouts` [{id, title, text,
reward?}], `chapters` [{title, summary, milestone, encounters}].
Encounter: `title`, `level`, `difficulty` (low | moderate | high: the 2024 band; for 2014 the band of the same numbers,
Medium / Hard / Deadly), `map` {category, file}, `grid` {cell_px, origin, cols?, rows?, image_px} (positions refer to it;
without one the detector's grid), `walls` ("suggest" or {suggest, map_type, sensitivity, add, add_rects, remove,
remove_rects}; pits, gaps and water the notes let creatures enter are no walls), `party_cells` (one per character of the
largest party), `monsters` [{srd, count, flex? [min, max] (the counts another party size may get), name?, names? (one
creature each), token? (the DM's file), ally? (on the party's side: placed, never re-counted, no XP), optional? (the
encounter works without it: the texts may name it when a party size leaves it out), positions (count cells, then the
spare cells a bigger party fills), hidden?, by_ruleset? {"srd-5.1": {srd, count, flex, name, positions}}}], `read_aloud` [{title, text}] (2-5 sentences), `notes` {tactics, terrain, secrets, npcs, development},
`loot` {coins, items (SRD magic items by name; "+N" items with their bonus), other}, `quests` / `handouts` (ids),
`own_map` {file ("maps/<name>"), cols, rows, walls?}: the encounter's own map — square cells of width / cols from its corner
filling it exactly; the positions, party cells and walls refer to the same cells as on the library map (an own map is planned
from the template's grid and may add a column or row at the right or bottom); `walls` there replaces the encounter's for it
and is required when the encounter's walls are suggested from the library map (a painting gets other suggestions;
generate_map prints them as `add_rects`) —, `features` [{kind (water, pit, door, pillar, tree, rubble, stairs, fire,
furniture, bridge), cells, rects, note}]: the layout the own map is painted to (generate_map's sketch and brief). A monster
group's `token` is a file of the DM's token folders, or `"tokens/<file>.png"`: the template's own. Template keys:
`map_style` (the campaign's line after the house style of its maps, ≤ 300 characters).

**pregens.json** (`"format": "v2-pregens/1"`): `characters` [{id, name, sprite (a file of player_sprites), backstory?,
builds {ruleset: {species, lineage, background, background_increases (2024: +2/+1 or +1 to each of the background's three),
class, subclass, level (the template's first), method (standard | point_buy), scores (before bonuses), picks {"<level>": {choice
key: pick}} (the first level's choices and every later level's, keyed like LevelUpPlan's choices: skills, expertise,
weapon_mastery, fighting_style, an option's feature id …; spells are not picked here), spells (SpellLists picks for the
character's level, a feat's with its list and ability), armor (an SRD armor id or none), shield, hp, ac (what the rules
give), equipment}}}], at least as many as the template's largest party, in the order they join.

| Class / method | Semantics |
|---|---|
| `CampaignTemplate` | `ids()`, `list()`, `load_template(id)`, `templates_dir()` (`dir_override` for tests), `template_dir(id)`, `template_file(id, rel, folder)` (a file of maps/ or tokens/, "" for any other path), `encounters(t)` (play order), `rulesets`, `level_range`, `party_range`, `map_path(enc, library)`, `own_map(t, enc)` → {file, path, cols, rows}, `own_calibration(own, px)`, `own_walls_spec(enc)`, `features(enc)`, `is_template_token(token)`, `monster_groups(enc, ruleset)` (count, flex, positions and spare cells, ally), `groups_for_party(enc, ruleset, db, party, base_party)` → {groups (+ monster, label, cells), balance, exact}, `party_size_line(t, enc, ruleset, db)` ("Party size — 3: Jaguar ×2 · 4: as written · 5: Jaguar ×7"), `calibration(enc, path, px)`, `wall_cells(enc, path, cal)` / `spec_wall_cells(spec, path, cal)`, `party_cells`, `encounter_texts`, `note_lines`, `find_entry` |
| `TemplateCheck.check(t, {library, dbs, cache_dir, sprites})` | errors: ids, texts, levels, maps (the own map, else the library's), monsters in every ruleset, positions and spare cells inside the grid and off walls / each other / the party on every map the encounter has (its own and the library's beside it), a party cell per character, SRD items, difficulty on target for the written party, every other party size within one band, and the texts against the creatures placed in each ruleset and party size (`check_mentions`: a creature they name is there unless optional, "the two Empty Squires" are two); an own map: in maps/, a picture whose cols × rows square cells fill it to a pixel, its sidecar's grid the same, its own walls when the encounter's are suggested; features of a known kind on the grid; a template token a PNG in tokens/; maps/ and tokens/ with their .gdignore; `map_style`; the ready-made characters (`TemplatePregens.check`); plus each encounter's grid, walls (`library`: the library map's beside an own map), groups, balance and other sizes. `sidecar(path)` reads a picture's sidecar |
| `TemplateBalance` | `evaluate(groups, level, party, edition)` (2024 budget Low / Moderate / High; 2014 thresholds × the group multiplier, `multiplier_2014`) → `{xp, adjusted, band, limits, text}`, `matches(result, target)`, `band_range`, `steps_off`, `band_label` ("beyond Deadly"), `fit(groups [{xp, count, min, max}], level, party, base_party, edition, target)` → {counts, result, exact} (the flexible counts nearest the written difficulty per character, fewest changes; the nearest band when none fits) |
| `TemplateInstaller.install(id_or_data, {ruleset, title, party, party_size, characters, library, language})` | `CampaignStore` campaign (+ `template` block: id, version, kind, levels, party_size, `balanced_for`, `language` = the language its texts were written in), chapters and encounters with `encounter.json` written once: map, creatures as `MonsterFields.encounter_row`s counted for the party size — the given one, else the party's, else the written one —, allies marked `ally`, `read_aloud` (the texts the Story panel shows on the phones and the TV), `notes` (`notes_text`: the campaign's pitch and hooks on its first encounter — on the prelude when the template has one —, a chapter's summary on the chapter's first, then tactics, terrain, secrets, people, afterwards and the party-size line), `loot` (`planned_loot`: the coins, the items counted, the other things; End encounter or 💰 Its loot records it as found), `quests` [{id, ends?}] (the last encounter naming a quest resolves it), `milestone` (`milestone_of`: the encounter's own, else its chapter's on the chapter's last encounter; End encounter awards it), xp (allies left out), next, `party_start` with the template's cells under `"*"`, `template` block (level, difficulty, monster groups, party cells, `balanced_for`: EncounterBalance reads it); then the template's handouts as campaign.json `handouts` (text, the first encounter naming one, `template` = its id) and its quests as open progress.json `quests` (text and reward as notes, `added` = where it starts, `template` = its id): each text has one home; the map as a relative symbolic link into the encounter folder (nothing writes, replaces or deletes
| `TemplateInstaller` preludes | a template's `prelude` {title, read_aloud (2-5 sentences each, TemplateCheck), notes {npcs, development}} becomes a scene (`CampaignStore.add_scene`) before the first map: its texts, `notes_text` with the pitch, hooks and its notes, `template` {id, version, prelude: true}, status ready; `install` returns it as `prelude` (not in `encounters`). `add_prelude(dir) -> {ok, error, added, path}` adds it to a campaign installed before preludes, in the language its texts were installed in (and records that language); nothing else changes, and a second call adds nothing. `plan_of(t)`: the template's encounters in play order. `tools/campaign_templates/add_preludes.gd [-- --dry-run]` runs it over every campaign of BASE. |
| `CampaignLanguage` (src/campaign) | the table's language of a campaign from a template: `template_id(dir)`, `languages(dir)` (the template's, empty with fewer than two or without a template), `installed(dir)` (the template block's `language`, else found by the encounters' titles, else "en"), `current(dir)` (campaign.json `language` when it is one of them, else installed), `set_language(dir, lang)`, `read_aloud(dir, data)`: the encounter's texts in the current language — a text still as the template wrote it (installed language) comes from the translation (the prelude's for the prelude scene, else the template encounter with its title), one the DM changed or added stays theirs. 📖 Story's language picker (beside the title, only with languages) sets it and calls `language_changed` (the HUD: `HudDmAgent.set_language`); Story's texts, `show_read_aloud` and the AI DM's prompt and tools read through `read_aloud`; the AI DM opens in the campaign's current language. |
through it: §13.4; `map_source` {kind: library, category, file}, rights third-party-private), its grid by `MapCalibration.save`, walls in config.json, `CampaignRun.prepare`, status ready. An encounter with its own map gets that map linked the same way as its map ("<CODE c.e Title> - <cols>x<rows>.jpg", a relative link while the project lies under BASE; `map_source` {kind: ai, model, size (its sidecar's), template, file}: AI-made, so Veo may animate it) with its exact grid and its walls, and the library map, when the DM has it, linked beside it as the variant "Library map" ("… (library) - WxH") with its own grid and walls (`walls_by_map`); a missing library map is then no warning. Tokens: the template's own (`tokens/…`: linked into the encounter folder as the hidden `.token <Name>.png`, copied where links cannot be made), else the DM's file it names, else `MonsterTokens`, else `GenericToken` written as the hidden `.token <Name>.png` beside the encounter. With `characters` the ready-made characters fill the party up to its size (`TemplatePregens.install`, campaign.json `party`, their start cells): {characters}. No install-time backups are left. `installed()`: template id → the campaign folders made from it (campaign.json's template block). `template_token(t, token)`: the file of a group's own token |
| `TemplatePregens` | `load_for(id)`, `characters(data)`, `for_ruleset(id, ruleset)`, `build_of(c, ruleset)`, `label(c, ruleset, db)` ("Mara Stonebrow (Dwarf Cleric 3)"), `make(id, c, ruleset, db, sprite)` → {record, problems, levels (each level's choices with the ids they may take), spells (SpellLists sections)}: the first level through `CharacterCreation`, every later level through `LevelUpPlan.plan` + `LevelUp.take` with its picks (the subclass at its level), the spells through `SpellLists.apply`, fixed HP, armor (`ARMOR`: SRD armor with its DEX cap, category and Strength) as the entered AC, state at full HP; problems are every warning of `LevelUpPlan.validate` and `SpellLists.warnings`, a pick the rules would waste (a skill the character has, an option twice), unknown ids, a missing lineage, the score method, the 2024 background increases, armor without training (`armor_training`: the class's, grants, Protector / Warden) or Strength, a shield without training, HP and AC other than the rules give. `armor_class(model, armor, shield)` (+1 with the Defense style while armored). `check(t, dbs, sprites, errors)` / `check_characters(…)`: a build per ruleset at the template's first level, unique ids, names and sprites, a sprite of player_sprites that is no creature's token in the template, as many as its largest party. `install(t, ruleset, count, warnings)` → ids: ordinary character files (`CharacterStore.create`, the template block `{id, character}`, advancement mode the template's), each with a sprite of its own — a library sprite another character shows is copied as its own `pc_` file (`PortraitFiles`, as the wizard's "Use a copy"), so a second install never shares a face. `outline(c, ruleset, db)`: what a build still needs |
| `TemplateArt` | the art's inputs (tools/campaign_templates, docs/MEDIA.md §13): `MAP_STYLE` ("top-down orthographic painted battle map, no grid lines, no text or labels, no creatures") + the template's `map_style` (`style_line`), `brief(enc)` (title, the first read-aloud text — later ones bring the creatures —, terrain and the tactics' and secrets' sentences naming a place — `FEATURE_WORDS` —, without bracketed rules; the layout features), `map_prompt(t, enc, plan, sketch, legend)`, `grid_size(t, enc, library)` (the own map's, the template grid's or the library map's squares), `layout_sketch(enc, plan, walls)` → {image (black walls and feature patterns on white at the 1K size of the plan's aspect, cells placed as `StandInGrid.fit` places them), legend}, `own_map_entry` / `wall_rects`, `map_file` ("1.2 The Fallen Oak - 23x15.jpg"), `token_prompt(enc, group, monster)`, `token_file`, `round_token(img)` (the centred square, 512 px, transparent outside its circle) |
| `GenericToken` | `image(name, type, size)` / `write(path, …)`: a disc tinted by creature type with the initials ("The Quiet Man" → QM) |
| `EncounterBalance` | `evaluate(campaign, data, records)` / `item(…)`: an encounter's starting monsters (allies left out) against the campaign's rules for its characters (their average level; without characters the template's party and level) — the Campaign tab's "Balance" checklist row |

`CampaignRun.party_rows` places a character without its own `party_start` entry on the next `"*"` cell; Keep setup keeps
`"*"`. The Campaign tab's 📚 (`TemplatePickerDialog`) lists the templates (levels, chapters, own or library maps found,
✔ when installed already) and installs the pick with the chosen rules, number of characters and language (Language is
always shown, greyed for a template in English only); "Add the ready-made
characters" (on by default, shown when the template has them for the chosen rules) names the ones that join — as many as
play — and makes them the party (`install_requested(id, ruleset, party_size, with_characters)`), so Run puts them on the map
and the phones' lobby offers them. **Install all (N)…** (`install_all_requested`): `CampaignTab.confirm_install_all` asks once
(the templates left, the rules, the party size, the characters) and `install_all(ids, ruleset, party_size, with_characters)`
installs every template not installed yet (`ready_made_left()`), each within its own party range and rulesets. A grid with an origin (the Tide Gate, Gull Rock, the Jaguar Stair, …)
follows the map's printed grid; V1 has no grid origin and draws those maps' grid and creatures shifted by up to half a
cell. `tools/campaign_templates/template_preview.gd` draws every encounter's grid, walls and
placements on the map it opens on and prints its math (`--characters`: each ready-made build's outline);
`generate_map.gd` / `generate_token.gd` make the own maps and tokens (§14.6, docs/MEDIA.md §13); `tests/test_campaign_templates.gd` (+ `tests/suites/template_suite.gd`) checks every
template, installs all of them into a sandbox, opens every encounter at the table, the picker, and V1's scanner and
loader on the result; `tests/test_template_night.gd` (+ `tests/suites/template_night_suite.gd`) plays one with phones (§15)
and installs every template under each ruleset; `tools/capture/template_night_shots.gd` shoots it (§14.6).

## 23. AI DM (`src/dm_agent/`, Phase 1: text co-DM)

The DM types what happens; a cloud model (Gemini, the DM's own key) narrates, runs the monsters and proposes changes to
the table for the DM's ✓. Voice (Phase 2: push-to-talk and spoken narration, below) and more autonomy (Phase 3) build on the same pieces.

| Class | Semantics |
|---|---|
| `DmTools` | on one `EncounterState`: `declarations()` (Gemini functionDeclarations, among them `go_to_next_encounter` {summary} — never read-only or safe, refused in combat and without a next encounter, `next_title` / `next_encounter(summary)` callables the HUD sets —: `look_at_table`, `read_log`, `creature_details`, `look_up_rule`, `narrate`, `roll_dice`, `ask_roll`, `monster_attack`, `save_attack`, `monster_saves`, `monster_checks`, `add_monster`, `remove_creature`, `place_effect`, `remove_effect`, `set_temp_hp`, `whisper`, `show_read_aloud`, `move_creature` (a path around walls and creatures; in combat within its speed, twice with `dash`), `damage`, `heal`, `set_condition`, `show_creature`, `reveal_area`, `start_combat`, `set_initiative`, `next_turn`, `end_combat`), `READ` (look_at_table, read_log, creature_details, look_up_rule: run at once), `SAFE` (narrate, roll_dice, ask_roll, monster_saves, monster_checks, whisper, show_read_aloud: at once while `auto_safe`); `whisper_phone` and `show_text` (the HUD: `PlayerDesk.whisper_to`, `HandoutShow.show` of the open encounter's read-aloud text) are hooks like `ask_phone`; `show_read_aloud` also gets the text (`read_aloud_text`), speaks it word for word (`speak_text`) and marks it (`read_done`): fine when either the phones or the voice reached the table (its result says whether the table heard it, so the model does not repeat it), else an error; the table's snapshot lists the map's areas (`areas`) and wall cells; `ask_roll` asks the phones through `ask_phone` (the HUD: `PlayerView.hub.desk.request_roll` for the character's seat) and names the players to ask at the table; the answers' log lines (`data.rid`) are collected in `awaiting` and, once all are in, `rolls_in(lines)` sends them to the brain (`DmAgent`, after its current turn); `player_info` adds `phone` and `passive_perception` to the players' rows, `describe(name, args)` (the DM's line), `run(name, args) -> {ok, result, error, undo}` (every change through EncounterState, so logged and saved; creature changes put back hp, temp HP, conditions, visibility, cell, initiative and death saves on undo; a reveal covers the same cells again), `snapshot()` (map size, creatures with id, side, HP, AC, cell, conditions, hidden, under cover, monsters' notes; combat round, turn and order; covered cells), `recent_log(n)` |
| `DmRules` | the rules behind DmTools, with the game's rules code: `details(c)` (the stat block of `AttackMath.monster_of`: abilities, saves, skills, senses, defenses, traits and actions as text, `attacks` with `AttackMath.summary` and the Multiattack count), `attack(attacker, target, name, count, mode)` (as the DM's attack dialog: in reach, `situation` for Advantage / Disadvantage, long range, `cover_between`, `roll_attack`, `roll_damage`, `after_defenses`; one `attack` log line, then `damage`), `save_attack(attacker, targets, name)` (damage rolled once; monsters roll `roll_save` and take theirs, players come back as `players_to_roll` with the damage on a failure and a success), `look_up(query, limit)` (the core rules' sections, conditions, spells with their header, class features, feats, weapons and monsters by name, exact matches first), `checks(targets, check)` (a skill — the stat block's bonus, else the ability modifier — or an ability; logged for the DM only), `saves(targets, ability, dc)` (the stat block a creature is named after when it is not linked to one, `stat_block_save`), `add_monster(name, cell, count, hidden)` (`MonsterFields.creature_fields`, `MonsterTokens.find`, numbered names, free cells near the one asked), `rng` |
| `DmPrompt` | `build(language, campaign, table)` (campaign: {title, ruleset, chapter, encounter, next (the next encounter's title)}; a scene is named "Current scene" with what that means, the next encounter with when to go on): the instructions (`BASE/_dm_agent/instructions.md` when the DM wrote one, else `res://data/dm_agent/instructions.md`), "Speak <language>", the table's rules (the campaign's `ruleset`, 2024 by default) with the core rules summary `res://data/dm_agent/core_rules.md` (`core_rules()`: the SRD's checks, surprise in both editions, a combat turn, attacks, dying, saves and concentration, resting, conditions, in our words), the campaign (title, chapter, the encounter's read-aloud texts numbered for `show_read_aloud`, with a line to read them out word for word and "(already read)" on those in `campaign.read`, notes marked secret, milestone) and the table as JSON; rebuilt for every request |
| `DmStory` | what the prompt knows beyond the open table: `adventure(scan, current_id, progress)` (every encounter with its status and DM notes, at most `NOTES_MAX` each and `ADVENTURE_MAX` together, and the open quests), `goal(scan, current_id, next_title, progress)` ("The goal now", just before the table: the encounter's milestone, the next encounter, its open quests, the next milestone, the last encounter), `so_far(scan, progress, notes)` (ended encounters' summaries, the last recaps, the last session's note lines, the notebook), `character(rec)` ({name, who, player, skills, languages, spells, slots, gear, backstory}: `DmTools.character_info`, `party()`, the prompt's "The party"), `remember(dir, line)` / `notebook(dir)`: the tool `remember` (SAFE) writes one line into `<campaign>/dm_notebook.md`, which the DM may edit; nothing is written while the campaign store is off |
| `DmBrainGemini` (`GeminiHttp`) | `chat(system, contents, tools) -> {ok, error, content, text, calls}` on `models/<model>:generateContent` (`DEFAULT_MODEL` gemini-flash-latest, `GEMINI_BASE_URL` for a local mock); the model's content is kept as sent (thought signatures) for the history; `available()` says why not (no own key; the site does not pass text models) |
| `DmAgent` (Node) | `send(text)`, `send_heard(text)`, `nudge()`, `approve(key)`, `reject(key)`, `approve_all()`, `undo_last()`, `can_undo()`, `stop()` (cancels the brain, drops what waits), `clear()`; up to `MAX_STEPS` requests per message, the results of all of a step's calls go back together as functionResponses (a rejected one as `{rejected: true}`); text lines starting "DM:" are notes for the DM, the rest is narration (`said(text)`) until the brain has used `narrate` in the same answer (its free text after that is commentary, kept as a note); `entries` (`dm`, `say`, `note`, `action` with status pending / done / rejected / failed / undone, `error`), `pending`, `history` (trimmed to `MAX_HISTORY` at a DM message); `check_turn()`: when the turn comes to a living creature that is no player's (after `turn_delay` s, once per turn, not before every player has an initiative, never while busy: it follows the current answer) the brain gets `TURN_TEXT` and plays it, while `run_monsters` and `turn_ready` (the HUD: panel open, microphone off, key there, not leaving) say so; ■ Stop leaves that turn to the DM |
| `DmAudio` (Node) | push-to-talk from the default microphone (`audio/driver/enable_input` on; `AudioServer.set_input_device_active` and `get_input_frames` read every frame — `AudioStreamMicrophone` with `AudioEffectRecord` recorded only silence on PipeWire —, at most `MAX_SECONDS`): `start_recording() -> problem`, `stop_recording() -> WAV bytes`, `level()` (for the panel's meter), `mic_problem()`, static `to_wav(pcm16, rate, stereo)` (16 kHz mono, averaged), `floats_to_wav`, `wav_peak` (a clip under `DmVoice.MIN_PEAK` is not sent: the microphone heard nothing); speech plays through one `AudioStreamGenerator` (`BUFFER_S`), lines back to back without gaps: `play_pcm(pcm, rate)` queues a whole line, `push_pcm(pcm, rate)` a streamed piece (it starts once `PREBUFFER_S` waits; an odd byte waits for the next piece; another rate is resampled, `pcm16_to_floats`), `flush()` = nothing more for now, `stop_speaking()` (bumps `epoch`, so a stream started before it stops handing over audio), `is_speaking()` (until the generator has played everything), `speaking_changed` |
| `DmVoice` (`GeminiHttp`) | `transcribe(wav, language) -> {ok, error, text}` (the chat model writes down the clip, `transcribe_body`; told never to guess, its `NOTHING` answer is an empty text), `speak(text) -> {ok, error, pcm, rate}` (`speak_body`: responseModalities AUDIO in `voice`, setting `dm_agent_voice`, default Charon; `tts_model` from `find_tts_model` / `pick_tts`: among ids with "tts" that can generateContent, the newest version, then flash before flash-lite before pro, a release before a preview, `tts_score`), `parse_audio` (the rate from the mime type; a whole WAV file — `gemini-3.8-*` answer `audio/wav` — is unpacked with `wav_pcm`, which walks the chunks); `speak_live(text, on_pcm) -> {ok, error, streamed, stopped, cancelled}` streams through the Interactions API (`POST /interactions`, `stream_body`: `stream: true`, raw `audio/l16` at `STREAM_RATE`, `speech_config` voice) and hands each piece to `on_pcm(pcm, rate) -> bool` (false stops; `parse_stream_event`: `step.delta` audio, `error`, `interaction.completed`); a 400/404, or an error event before any audio (2.5 models: "Audio MIME type AUDIO_L16 is not supported"), sets `_no_stream` and the line (and later ones) comes whole from `speak()`. Every line goes out as `script(text, language)`: a spoken direction (the table's `language`, set from `agent.language`; a game
master's storytelling voice) before the words, which the model follows without reading it (checked live), and the words
through `clean_for_speech` (no markdown, emoji). HudDmAgent speaks every narration line this way into `DmAudio.push_pcm`
(lines waiting are joined into one request, one tone across them), and go_to_next_encounter waits for the speech to finish playing |
| `DmAgentPanel` (ui/hud) | the conversation, ✓ / ✕ on each waiting action, ✓ All, ↶ Undo, ■ Stop, 🗑 New, the language, "Narrate and roll without asking", "Play the monsters' turns" (setting `dm_agent_monsters`, on), 🔊 Speak (setting `dm_agent_speak`) and 🎤 (press, the table talks, ■ Send: `HudDmAgent` records, transcribes and calls `DmAgent.send_heard`, an entry `heard` and "(Said at the table) …" for the brain); narration (`said`) is spoken line by line while 🔊 is on, and talking stops it |

## Conjured tokens, API keys and release builds

- `SpellSummons` (`src/core/rules/spell_summons.gd`, static): spells that put something movable on the map (`SPELLS`:
  Mage Hand, Spiritual Weapon). `SpellTracker.cast` calls `summon(enc, caster, info)`: a summon creature
  (`summon_tokens/<token>`, `summoned_by` the caster, ally when the caster is) on `free_cell_near` the caster, outside
  the initiative, its spell under `extra.spell_summon` (`spell`, `cast_id`, `concentration`, `ends_round` /
  `rounds_left`); `cast` returns it as `summon`. A new cast of the same spell replaces it; it goes when its rounds run
  out (`_on_turn`, rebased across fights like areas), with the caster's Concentration (`dismiss(…, true)`) or when the
  caster is removed. `dismiss(enc, caster_id, spell_id := "", concentration_only := false) -> int`, `active(enc)`.
- `GeminiHttp.api_key()`: `GEMINI_API_KEY`, else the key saved with `save_key(key)` (`user://gemini_key.cfg`, encrypted
  with `OS.get_unique_id()`; "" removes it; never read while `DND_ASSETS_READONLY` is set). `key_source()` →
  `&"env"` / `&"saved"` / `&""`. The launcher's 🔑 API key opens `ApiKeyDialog` (site sign-in above the own key).
  `_sse_post(url, key, body, timeout, serial, on_event)` (for subclasses) POSTs and reads server-sent events as they
  arrive (`HTTPClient` polled every frame, `SseParser`; `timeout` = the longest wait for the next bytes; `cancel()`
  stops it); `on_event(event) -> bool` gets each `data:` JSON object, false stops; errors as from `_json_call`.
- `SiteAccount` (`src/io/site_account.gd`, static): the download site's account (`url()`: `DND_SITE_URL` or
  https://5e.illegal.audio). `sign_in(parent, user, pass)` saves a token (`user://site_account.cfg`, encrypted like the
  key; `DND_SITE_TOKEN` wins; never read under `DND_ASSETS_READONLY`), `me(parent)` → `{user, limits, used}`,
  `sign_out(parent)`. `GeminiHttp.can_make_images()` = own key or signed in; without an own key
  `GeminiImageClient.via_site()` sends portraits and stand-ins to `SiteAccount.gemini_base()` with
  `Authorization: Bearer` (the Worker adds the DM's key, counts the user's daily limit and answers errors in Google's
  shape with a `SITE_*` status whose message is shown as is). Veo never goes through the site (`NO_VEO_KEY_MESSAGE`).
- Site Worker (`tools/release/site/`): users, game tokens (sha256) and daily usage in D1 `5e-site` (`migrations/`);
  `/admin` for admins (add, limits, block, password, sign out games); `/api/login`, `/api/me`, `/api/logout`;
  `/api/gemini/v1beta/` (`gemini.js`: the model list and image models' `generateContent` only, secret
  `GEMINI_API_KEY`); `/api/room/<code>` and `play.5e.illegal.audio` (`room.js`: a Durable Object `Room` per code,
  owned by the first account that opens it; `/join/<code>/<rest>` sets the `5e_room` cookie and redirects to `/<rest>`,
  then GET/HEAD and WebSockets go to the game as streams, phone WebSockets framed and pings answered in the room).
  `/api/figures` (`figures.js`, D1 `figure_jobs`, R2 `figures/in|out/`): the game's POST (PNG ≤ 8 MB, the user's
  `figures_per_day`, at most 3 open), GET status (`position` while queued), `/glb`, DELETE; `/api/runner/` for a user
  with `runner = 1` (claim, token, progress = heartbeat, glb, fail = count back; a job silent 15 min is queued again,
  finished ones go after 7 days). The runner is `tools/figures/runner.py` on darkllm (`~/opt/mini3d/runner.py`, token
  in `runner/token`, systemd user unit `figure-runner.service`; views, Hunyuan3D-2 and the rig with `venv_rig`'s bpy;
  `~/opt/mini3d/.gpu.lock` shared with `pc_figure.sh`; `--once` = one job).
  `add_user.mjs` prints the SQL for a first user. Local check: `wrangler dev --local --var DEV_PLAY:1` (dev rewrites
  every host, so phone requests carry an `x-dev-play` header there).
- Exported builds (`OS.has_feature("template")`): `ConfigManager.get_base_dir()` is the executable's folder (the data
  folders ship beside it) and `ConfigManager.raw_path(res_path)` maps files Godot does not import (`data/kits`,
  `.gdignore`) there too. `tools/release/package.sh <version>` exports Linux and Windows and zips each with the
  committed public assets; `tools/release/site/` is the download Worker (login, R2 bucket `5e-releases`, see below);
  `tools/release/addon_backgrounds/` is a mechanics-only backgrounds addon unzipped beside the program;
  `tools/release/addon_adventures/README.txt` goes with the adventures addon, a zip of the DM's own
  `_campaign_templates/` (never committed; zipped by hand without `*.bak-*`). Each addon zip ships its README as
  `README-addon-<name>.txt` so the two do not overwrite each other in the game folder.
- `PortraitFiles.write_token(file, img, site_order := true, display_name := "")` starts `DND_FIGURE_CMD <token path>`
  in the background when set (the DM's `tools/figures/pc_figure.sh`: mesh on the GPU server, rig here, into
  `_figures_rigged/player_sprites`); without it, a player signed in to the site orders the figure there:
  `SiteFigures.order(token_path, name)` (`src/media/site_figures.gd`, one node under the tree root, `instance()`; open
  jobs kept in `user://site_figures.json`) uploads the PNG to `/api/figures`, polls it every 5 s, downloads the rigged
  `.glb` to `SiteFigures.figure_path(token)` (= `_figures_rigged/<token folder>/<stem>.glb`), deletes the job, emits
  `TokenDisplay.events.changed(&"figures")` and asks for the window's attention; `jobs` `[{key, token, name, id,
  status (uploading, queued, working, downloading, done, failed), stage, progress, position, message}]`, `dismiss(key)`
  (an open job is deleted on the site; still queued = the day's count back), `retry(key)` (a failed job is ordered
  again from its token, the ↻ button), signals `changed`, `finished(job)`. One job per token: `add` keeps one on its
  way, retries a failed one, replaces a finished one; `existing()`, `job_of(token)`, `SiteFigures.events.jobs_changed`
  (for views made before the node). `PortraitFiles.make_figure(token, name) -> ""|why` orders one now, also again
  (DND_FIGURE_CMD, else the site; refuses read-only assets and signed-out players). `TokenFigures.state(token)`:
  `ANIMATED` (rigged file), `STILL` (only `_figures` / beside the token), `NONE`. The launcher's party sprite library
  (`TokenLibraryTab` "player") badges every card (`figure_badge`: 3D, 3D STILL, 3D ..., 3D FAILED, NO 3D on `pc_*`
  tokens), right-click `open_figure_menu(t)` makes it (again), and `figure_button` "🗿 Make missing figures (N)" asks
  (`figure_confirm`) then orders every `pc_*` token without an animated figure or a job (`missing_figures`); its
  `make_figure` Callable is swapped by tests, `figure_message(text, kind)` goes to the status line.
  `FigureProgressPanel` (CanvasLayer 90, bottom right over every screen) shows each with `status_text(job)` and a bar.
  Campaign pregens' token copies pass `site_order = false`. The launcher's
  random dungeon / cave starts `tools/render/render_level.sh` for it when Blender's bpy is set up (not in exports).
- `TableLook3D.rich_default()`: the ✨ Rich 3D look starts off on integrated GPUs; off, the torchlit look drops
  volumetric fog, SSAO, glow and torch shadows (`KitDressing3D.set_torch_shadows`) and `apply_scaling` renders 3D at
  75% with FSR.
- `EncounterState.reset_combat() -> int` (the initiative panel's ↺ Reset, confirmed): ends the fight without the XP
  award, moves every creature back to `combat_start_positions` (taken by `start_combat`, in memory only) and clears
  every initiative roll; one log line. `TurnEconomy.dash()` returns false while the action is used.
- Launcher tabs: 🧝 Party (`PartyTab`) shows only this map's party rows (cards, ✕ Remove, double-click = sheet, Party ▾
  rests and awards); 📜 Characters has ➕ Add to party for the selected character (`add_to_party_requested`,
  `set_in_party`) and folds the stock player sprites (`Launcher.sprite_library`, a `TokenLibraryTab`) under them.
- `Vision` (`src/vision/vision.gd`, static): the map's lighting `maps[file].lighting` (bright / dim / dark; maps in
  `Generated` default to dark; the 2D top bar's lighting button and Shift+V cycle it, dim or dark turns the fog on),
  the light a creature carries (`extra.light_source`: torch, lantern, light cantrip, candle; token menu 🔦 Light) and
  its darkvision (a character's species or lineage, a party sprite's file-name race, else `extra.darkvision`).
  `sight(c, lighting, darkvision_ft, sight_ft)` sizes `FogOfWarManager`'s lights: in bright light the vision radius;
  in the dark the carried light (bright core, dim rim; without one only 10 ft around the creature) plus a grey
  `DarkvisionLight`; in dim light darkvision sees
  normally. A dim or dark map opens with the fog on. `Vision.darkvision_for(c, sync, ruleset)` is shared by both
  tables. On the 3D table `Vision3D` scales the room's ambient, sun and fill light (`apply_room`, after `apply_mood`)
  and gives each PC or summon a `SightLight` (what it sees by, `vision_radius_ft`; a carried light replaces it), a warm
  `CarriedLight` and a cool `DarkvisionLight` (OmniLight3D children of its mini).
  In dim or dark, `apply_minis` adds `MiniFill`, a directional light aimed the way the camera looks that only lights
  `MINI_LAYER` (figures and standee art, on that layer only), so the minis stay readable while the room is dark; a
  mini's own lights (`NOT_MINIS`) skip the minis. `TokenFigures` makes loaded figures matte (`_matte`: the generated
  .glb files are fully metallic, black in the dark and shiny under a light).
