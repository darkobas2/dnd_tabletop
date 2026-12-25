extends Node

## The Session autoload: owns the open encounter, autosaves it, holds the settings and switches scenes.

signal encounter_started(enc: EncounterState)
signal encounter_ended()
## Once per failure streak or distinct error; retries continue.
signal save_failed(error: String)
signal saved()
## config.json could not be read: the encounter is open but will never be saved.
signal load_failed(error: String)
## Another program changed config.json and its untouched entities were merged in (counts per kind).
signal external_change_merged(summary: Dictionary)
signal recovery_written(path: String)
## The window close was refused because the save failed (a recovery copy exists); the scene shows the
## dialog and calls request_quit() or discard_and_quit().
signal quit_blocked(error: String)
## The open map's grid calibration was resolved, refined by the detector, entered or saved (see calibration).
signal calibration_changed(cal: Dictionary)
## Writing a character file (BASE/_characters) failed; once per failure streak, the next save retries.
signal character_sync_failed(error: String)

## The window and launcher title. config/name stays as it is: it names the user:// folder (settings, recovery copies).
const APP_TITLE := "Interactive Tabletop"
const SETTINGS_PATH := "user://settings.cfg"
const SETTINGS_SECTION := "settings"
const AUTOSAVE_DELAY := 1.0
## Latest save after the first unsaved change, even while changes keep coming.
const AUTOSAVE_MAX_LATENCY := 3.0
const EXTERNAL_POLL_INTERVAL := 2.0
## Seconds after a change to the hidden areas before they are written (a paint stroke is one write).
const HIDDEN_SAVE_DELAY := 0.5
const RETRY_BACKOFF_MIN := 2.0
const RETRY_BACKOFF_MAX := 30.0
const SCENE_LAUNCHER := "res://scenes/launcher.tscn"
const SCENE_TABLETOP_2D := "res://scenes/tabletop.tscn"
const SCENE_TABLETOP_3D := "res://scenes/tabletop_3d.tscn"
## The UI is laid out for this window size (project.godot, canvas_items stretch); larger windows scale
## it up, smaller ones keep 1:1 text (the top bar folds into its overflow menu) instead of shrinking it.
const DESIGN_SIZE := Vector2(1600, 900)
## diagonal_rule "5-10-5" (DMG) or "5" (PHB); corner_rule "both" (no squeezing between two walls) or "any".
const DEFAULT_SETTINGS := {
	"diagonal_rule": "5-10-5",
	"corner_rule": "both",
	"player_view_port": 8080,
	"names_visible": true,
	"living_map_default": false,
	"vision_radius_ft": 60,
	"grid_autodetect": true,
	HiddenAreas.SETTING_AUTO: true,
	HiddenAreas.SETTING_FT: HiddenAreas.DEFAULT_FT,
	"names_3d_smart": true,
	"last_map_path": "",
	"last_category": "",
}

## null in the launcher.
var encounter: EncounterState = null
## Absolute; "" in the launcher.
var map_path: String = ""
## Absolute folder holding maps/tokens/player_sprites.
var adventure_dir: String = ""
## Non-empty when the adventure config could not be read at launch (grid from the file name, no per-map settings).
var adventure_load_error: String = ""
var settings: ConfigFile = ConfigFile.new()
## Tests redirect it with load_settings().
var settings_path: String = SETTINGS_PATH
var last_error: String = ""
## Rolling backup written by the last destructive launch ("" when none was needed).
var last_backup: String = ""
## Emergency copy written by the last failed exit ("" when none).
var last_recovery_path: String = ""
## Grid calibration of the open map (MapCalibration keys; "pending" while the detector still runs); {} until
## the map's pixel size is known.
var calibration: Dictionary = {}
## The open encounter's player creatures linked to their characters (BASE/_characters, ROADMAP §5.3).
var characters: CharacterSync = CharacterSync.new()
## Spells at the open table: casts, Concentration, durations (SpellTracker).
var spells: SpellTracker = SpellTracker.new()
## Action, bonus action, reaction and movement per creature per turn (TurnEconomy).
var turns: TurnEconomy = TurnEconomy.new()
## The DM's cover over the open map (what the players have not discovered).
var hidden_areas: HiddenAreas = HiddenAreas.new()
## Undo and redo of everything on the open table.
var history: TableHistory = TableHistory.new()

## Recovery copies written for the open encounter (removed once a save succeeds).
var _recovery_paths: PackedStringArray = []
var _detect_task: int = -1
var _detect_holder: Dictionary = {}
var _detect_target: String = ""
var _save_timer: Timer = null
var _hidden_timer: Timer = null
var _max_timer: Timer = null
var _poll_timer: Timer = null
var _dirty: bool = false
var _fail_streak: int = 0
var _last_failed_error: String = ""
var _retry_delay: float = 0.0
## Token files of the launcher rows the open table was started with (their Qty follows removals on the table).
var _launch_rows: Dictionary = {}
## Token files of the party rows it was started with (a PC removed on the table is unticked there).
var _launch_party: Dictionary = {}
## Creature id -> [adventure config section, file, key, value before] its removal changed (undone with the removal).
var _lowered: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_save_timer = _make_timer("AutosaveTimer", true)
	_max_timer = _make_timer("AutosaveMaxLatencyTimer", true)
	_poll_timer = _make_timer("ExternalPollTimer", false)
	_save_timer.timeout.connect(flush_save)
	_hidden_timer = _make_timer("HiddenSaveTimer", true)
	_hidden_timer.timeout.connect(flush_hidden)
	hidden_areas.store = set_map_setting
	_max_timer.timeout.connect(flush_save)
	_poll_timer.timeout.connect(_poll_external)
	_poll_timer.start(EXTERNAL_POLL_INTERVAL)
	characters.failed.connect(character_sync_failed.emit)
	spells.cast_noted.connect(turns.note_cast)
	turns.pathfinder_maker = make_pathfinder
	load_settings(SETTINGS_PATH)
	get_tree().scene_changed.connect(_on_scene_changed)
	get_tree().auto_accept_quit = false
	get_tree().root.title = APP_TITLE
	get_tree().root.size_changed.connect(_update_ui_scale)
	_update_ui_scale()
	set_process(false)


## Only while a grid detection runs on the worker pool.
func _process(_delta: float) -> void:
	if _detect_task < 0:
		set_process(false)
	elif WorkerThreadPool.is_task_completed(_detect_task):
		_finish_detection()


func _update_ui_scale() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var win := Vector2(get_tree().root.size)
	if win.x <= 0.0 or win.y <= 0.0:
		return
	var stretch := minf(win.x / DESIGN_SIZE.x, win.y / DESIGN_SIZE.y)
	get_tree().root.content_scale_factor = 1.0 / stretch if stretch < 1.0 else 1.0


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		request_quit()


func _exit_tree() -> void:
	_cancel_detection()
	if flush_save() != OK:
		write_recovery_copy()
	Caches3D.release()


## Re-reads the map folder's config.json (never marking it dirty) and merges the launcher rows; dims ZERO =
## from the adventure config / file name. keep_unlisted false drops unlisted saved creatures after a rolling
## backup. Party rows of characters reuse the character's creature, and every player creature that is a character
## gets the character's numbers and carried-over state (CharacterSync). ERR_FILE_CORRUPT: the encounter opens
## read-only and load_failed is emitted.
func start_encounter(p_map_path: String, dims: Vector2i, roster_rows: Array = [],
		party_rows: Array = [], keep_unlisted: bool = true) -> Error:
	return _start(p_map_path, dims, roster_rows, party_rows, keep_unlisted, false)


## The confirmed "Start fresh": removes every saved creature of the folder (rolling backup first, refused
## without it) and adds the rows as new creatures; effects, walls and every other key stay.
func start_fresh_encounter(p_map_path: String, dims: Vector2i, roster_rows: Array = [],
		party_rows: Array = []) -> Error:
	return _start(p_map_path, dims, roster_rows, party_rows, true, true)


func _start(p_map_path: String, dims: Vector2i, roster_rows: Array, party_rows: Array,
		keep_unlisted: bool, fresh: bool) -> Error:
	_release_encounter()
	last_error = ""
	last_backup = ""
	var abs_map := ConfigManager.absolute_path(p_map_path)
	var adv_dir := ConfigManager.adventure_dir_for(abs_map)
	var file := abs_map.get_file()
	var adv := ConfigManager.read_json(adv_dir.path_join(ConfigManager.CONFIG_FILE))
	var d := dims
	if d.x < 1 or d.y < 1:
		var adv_maps: Variant = (adv["data"] as Dictionary).get("maps") if adv["ok"] else null
		d = GridGeometry.resolve_dims(file, adv_maps if typeof(adv_maps) == TYPE_DICTIONARY else {}, Vector2.ZERO)
	var folder := abs_map.get_base_dir()
	var cfg_path := folder.path_join(ConfigManager.CONFIG_FILE)
	var enc := ConfigManager.load_encounter(folder, file)
	enc.map_path = abs_map
	enc.dims = d
	enc.geometry = GridGeometry.placeholder(d)
	var rows := _dict_rows(roster_rows)
	var records: Array[Dictionary] = []
	if enc.load_error == "":
		records = CharacterSync.load_records()
	var party :=CharacterSync.party_rows(_dict_rows(party_rows),
		enc.creatures if not fresh else ([] as Array[CreatureState]), records)
	var roster_changed := false
	if fresh and enc.load_error != "":
		last_error = "Cannot start fresh: %s" % enc.load_error
	elif fresh or not keep_unlisted or not rows.is_empty() or not party.is_empty():
		var saved_list := enc.creatures if not fresh else ([] as Array[CreatureState])
		var merged := EncounterState.merge_roster(saved_list, rows, party, keep_unlisted)
		var dropped := PackedStringArray()
		for c in enc.creatures:
			if not merged.has(c):
				dropped.append(c.name)
		if not dropped.is_empty():
			var berr := ConfigManager.write_backup(cfg_path)
			if berr != OK:
				last_error = "Not launching: the backup before removing %d saved creature(s) failed (%s)" % [
					dropped.size(), ConfigManager.last_error]
				return berr
			last_backup = ConfigManager.last_backup
		roster_changed = enc.replace_creatures(merged)
		if not dropped.is_empty():
			enc.log_event("creature", "%s: removed %d saved creature%s (%s)" % ["Start fresh" if fresh else "Launch",
				dropped.size(), "" if dropped.size() == 1 else "s", ", ".join(dropped)],
				{"names": Array(dropped), "backup": last_backup})
			roster_changed = true
	if enc.load_error == "":
		var maps: Variant = (adv["data"] as Dictionary).get("maps") if adv["ok"] else null
		var entry: Variant = (maps as Dictionary).get(file, {}) if typeof(maps) == TYPE_DICTIONARY else {}
		var level := LevelMap.layout_of(entry if typeof(entry) == TYPE_DICTIONARY else {})
		# a generated level is solid rock around its rooms: nobody starts inside it
		if not level.is_empty() and enc.settle_off_walls(level.get("party_cells", []), level.get("monster_cells", [])):
			roster_changed = true
	encounter = enc
	map_path = abs_map
	adventure_dir = adv_dir
	adventure_load_error = "" if adv["ok"] else str(adv["error"])
	enc.changed.connect(_on_encounter_changed)
	_launch_rows.clear()
	_launch_party.clear()
	if enc.load_error == "":
		for r in rows:
			_launch_rows[Coerce.to_str(r.get("token_path", r.get("path")), "").get_file()] = true
		for r in party_rows:
			_launch_party[Coerce.to_str(r.get("token_path", r.get("path")), "").get_file()] = true
		enc.creature_removed.connect(_lower_launch_row)
		enc.creature_added.connect(_raise_launch_row)
	_dirty = false
	_fail_streak = 0
	_retry_delay = 0.0
	_last_failed_error = ""
	_store_dims(file, d)
	set_setting("last_map_path", map_path)
	set_setting("last_category", _category_of(map_path))
	characters.attach(enc, records)
	spells.attach(enc, characters)
	turns.attach(enc, characters)
	hidden_areas.auto_reveal = bool(get_setting(HiddenAreas.SETTING_AUTO))
	hidden_areas.reveal_ft = int(get_setting(HiddenAreas.SETTING_FT))
	hidden_areas.attach(enc, get_map_settings())
	enc.hidden_changed.connect(_on_hidden_changed)
	if enc.load_error != "":
		last_error = enc.load_error
		load_failed.emit(enc.load_error)
	history.attach(enc, characters, spells, turns)
	encounter_started.emit(enc)
	history.rebase()
	if roster_changed:
		_mark_dirty()
	return OK if enc.load_error == "" else ERR_FILE_CORRUPT


## Builds the real grid once the map's native size is known: the DM's saved calibration, else the cached
## detection, else V1's grid now and the detector on the worker pool (geometry_changed again when it finds
## a printed grid). No-op when the calibration already refers to this size.
func set_map_pixel_size(px: Vector2) -> void:
	if encounter == null or px.x <= 0.0 or px.y <= 0.0:
		return
	if not calibration.is_empty() and calibration.get("image_px") == px and encounter.geometry.map_px == px:
		return
	_cancel_detection()
	var entry := get_map_settings()
	var file := map_path.get_file()
	var cal := MapCalibration.from_saved(entry, px)
	if cal.is_empty():
		var flagged := MapCalibration.override_warning(entry, file, px)
		var image := MapCalibration.analysis_image(map_path) if bool(get_setting("grid_autodetect")) else ""
		var hint := MapCalibration.hint_for(file, entry)
		if image != "":
			cal = MapCalibration.cached(image, px, hint)
		if cal.is_empty():
			cal = MapCalibration.provisional(file, entry, encounter.dims, px)
			if image != "":
				cal["pending"] = true
				_start_detection(image, px, hint)
		cal["flagged"] = flagged
	_apply_calibration(cal, px)


## Grid calibration of the open map (+ source / confidence / flagged / pending); {} until the size is known.
func get_grid_calibration() -> Dictionary:
	return calibration.duplicate()


func is_calibrating() -> bool:
	return bool(calibration.get("pending", false))


## An explicit calibration (DM entry, a detector candidate, tests): {cell_px, origin, cols, rows, source?,
## confidence?} applied now; [param persist] also writes it (save_grid_calibration).
func calibrate_grid(fields: Dictionary, persist: bool = false) -> Error:
	if encounter == null:
		return ERR_UNCONFIGURED
	_cancel_detection()
	var px := encounter.geometry.map_px
	var cal := MapCalibration.from_fields(fields, px)
	if cal.is_empty():
		last_error = "Invalid grid calibration"
		return ERR_INVALID_PARAMETER
	_apply_calibration(cal, px)
	return save_grid_calibration() if persist else OK


## Writes the current calibration as maps[file].scan_data.v2_grid (V1 passes it through) and w/h = cols/rows.
func save_grid_calibration() -> Error:
	if encounter == null or calibration.is_empty() or is_calibrating():
		return ERR_UNCONFIGURED
	var err := MapCalibration.save(adventure_dir, map_path.get_file(), calibration)
	if err != OK:
		last_error = ConfigManager.last_error
		return err
	calibration["saved"] = true
	calibration["flagged"] = ""
	encounter.dims = Vector2i(int(calibration["cols"]), int(calibration["rows"]))
	calibration_changed.emit(calibration)
	return OK


## Forgets the saved calibration of the open map (scan_data.v2_grid removed, w/h back to the file name) and
## resolves the grid again: the cached detection, else V1's grid now and the detector on the worker pool.
func reset_grid_calibration() -> Error:
	if encounter == null or calibration.is_empty():
		return ERR_UNCONFIGURED
	var px := encounter.geometry.map_px
	var file := map_path.get_file()
	var err := MapCalibration.clear_saved(adventure_dir, file, px)
	if err != OK:
		last_error = ConfigManager.last_error
		return err
	encounter.dims = GridGeometry.resolve_dims(file, {file: get_map_settings()}, px)
	calibration = {}
	set_map_pixel_size(px)
	return OK


func _apply_calibration(cal: Dictionary, px: Vector2) -> void:
	calibration = cal
	var geo := MapCalibration.to_geometry(cal, px)
	if not geo.equals(encounter.geometry):
		encounter.set_geometry(geo)
	calibration_changed.emit(calibration)


func _start_detection(image: String, px: Vector2, hint: Dictionary) -> void:
	_detect_target = "%s|%s" % [map_path, px]
	_detect_holder = {}
	var holder := _detect_holder
	var dir := MapCalibration.cache_dir()
	_detect_task = WorkerThreadPool.add_task(func() -> void:
		holder["result"] = MapCalibration.detect_job(image, px, hint, dir), true, "grid detection")
	set_process(true)


func _finish_detection() -> void:
	WorkerThreadPool.wait_for_task_completion(_detect_task)
	_detect_task = -1
	set_process(false)
	var result: Variant = _detect_holder.get("result")
	var target := _detect_target
	_detect_target = ""
	if encounter == null or target != "%s|%s" % [map_path, encounter.geometry.map_px]:
		return
	var px := encounter.geometry.map_px
	if typeof(result) != TYPE_DICTIONARY or (result as Dictionary).has("error") or (result as Dictionary).is_empty():
		calibration.erase("pending")
		if typeof(result) == TYPE_DICTIONARY and (result as Dictionary).has("error"):
			calibration["notes"] = str((result as Dictionary)["error"])
		calibration_changed.emit(calibration)
		return
	var cal: Dictionary = result
	cal["flagged"] = str(calibration.get("flagged", ""))
	_apply_calibration(cal, px)


## Waits for a running detection (its result is dropped).
func _cancel_detection() -> void:
	if _detect_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_detect_task)
		_detect_task = -1
	_detect_target = ""
	_detect_holder = {}
	set_process(false)


## Re-opens the last map as saved (e.g. a tabletop scene started from the editor); ERR_DOES_NOT_EXIST without one.
func resume_last_encounter() -> Error:
	var last := str(get_setting("last_map_path"))
	if last == "" or not FileAccess.file_exists(last):
		return ERR_DOES_NOT_EXIST
	return start_encounter(last, Vector2i.ZERO)


## When the save fails the encounter stays open, a recovery copy is written and the error is returned
## for the Retry / Save a copy / Discard dialog; so is a character file that could not be written (the map itself
## was saved). [param discard] closes without saving.
func end_encounter(discard: bool = false) -> Error:
	if encounter == null:
		return OK
	if not discard:
		var err := flush_save()
		if err != OK:
			write_recovery_copy()
			return err
		if _characters_unsaved():
			return ERR_FILE_CANT_WRITE
	_close_encounter()
	return OK


## OK when nothing is pending. On failure the encounter stays dirty and a retry is scheduled with backoff. The
## characters' live state is written first (its failures: character_sync_failed).
func flush_save() -> Error:
	if _save_timer != null:
		_save_timer.stop()
	if _max_timer != null:
		_max_timer.stop()
	_flush_characters()
	if encounter == null or not _dirty:
		return OK
	var err := ConfigManager.save_encounter(encounter)
	if err == OK:
		_dirty = false
		_fail_streak = 0
		_retry_delay = 0.0
		_last_failed_error = ""
		_drop_recovery_copies() # the file holds everything now
		saved.emit()
		if _merged_anything(ConfigManager.last_merge):
			external_change_merged.emit(ConfigManager.last_merge)
		return OK
	last_error = ConfigManager.last_error
	_fail_streak += 1
	if _fail_streak == 1 or last_error != _last_failed_error:
		save_failed.emit(last_error)
	_last_failed_error = last_error
	_retry_delay = clampf(_retry_delay * 2.0, RETRY_BACKOFF_MIN, RETRY_BACKOFF_MAX)
	if _save_timer != null and _save_timer.is_inside_tree():
		_save_timer.start(_retry_delay)
	return err


func is_dirty() -> bool:
	return _dirty


## Consecutive failed saves (0 after a success).
func get_fail_streak() -> int:
	return _fail_streak


## What the poll does every EXTERNAL_POLL_INTERVAL while not dirty: pulls another program's changes into the
## live encounter. Returns the merge counts ({} when unchanged).
func check_external_now() -> Dictionary:
	if encounter == null:
		return {}
	history.settle()
	var res := ConfigManager.check_external(encounter)
	if _merged_anything(res):
		history.rebase()
		external_change_merged.emit(res)
	_flush_characters()
	return res


## Emergency copy of the full encounter state (RecoveryStore); returns the path or "".
func write_recovery_copy() -> String:
	if encounter == null:
		return ""
	var cfg := encounter.to_config(encounter.raw_config)
	var p := RecoveryStore.write(encounter.folder, cfg, {"map_path": map_path, "error": last_error})
	if p != "":
		last_recovery_path = p
		_recovery_paths.append(p)
		recovery_written.emit(p)
	return p


func _drop_recovery_copies() -> void:
	for p in _recovery_paths:
		RecoveryStore.remove(p)
	_recovery_paths.clear()
	last_recovery_path = ""


## "Save a copy…": the full config to any path.
func save_copy(path: String) -> Error:
	if encounter == null:
		last_error = "No encounter is open"
		return ERR_UNCONFIGURED
	var err := ConfigManager.write_json_atomic(path, encounter.to_config(encounter.raw_config))
	if err != OK:
		last_error = ConfigManager.last_error
	return err


## Writes a recovery file back to [param folder]/config.json: the current file is backed up first, a
## corrupt-file protection is lifted for this explicit action, and the recovery file is removed on success.
func restore_recovery(recovery_path: String, folder: String) -> Error:
	var r := RecoveryStore.read(recovery_path)
	if not r["ok"]:
		last_error = "Cannot read the recovery file %s: %s" % [recovery_path, r["error"]]
		return ERR_FILE_CORRUPT
	var cfg_path := ConfigManager.absolute_path(folder).path_join(ConfigManager.CONFIG_FILE)
	var berr := ConfigManager.write_backup(cfg_path)
	if berr != OK:
		last_error = ConfigManager.last_error
		return berr
	if ConfigManager.is_corrupt(cfg_path):
		ConfigManager.clear_corrupt(cfg_path)
	var err := ConfigManager.write_json_atomic(cfg_path, r["data"])
	if err != OK:
		last_error = ConfigManager.last_error
		return err
	RecoveryStore.note_saved(folder)
	RecoveryStore.remove(recovery_path)
	return OK


## V1's edits of the open map's characters waiting for the DM: [{character_id, creature_id, name, sprite, changes}]
## (CharacterLink.changes; CharacterLink.describe makes a line of each).
func pending_character_edits() -> Array[Dictionary]:
	return characters.pending.duplicate()


## [param apply]: the table's values (V1's edits) go into the characters; otherwise the characters' values replace
## them on this map. [param character_id] "" = every pending character.
func resolve_character_edits(apply: bool, character_id: String = "") -> Error:
	if encounter == null:
		return ERR_UNCONFIGURED
	var err := characters.resolve(character_id, apply)
	if err != OK:
		last_error = characters.last_error
	return err


## The DM's answers line by line: {character id: {key: true (the map's value goes into the character) | false (the
## character's value replaces it on the map)}}; unanswered lines are asked again at the next launch.
func resolve_character_choices(take: Dictionary) -> Error:
	if encounter == null:
		return ERR_UNCONFIGURED
	var err := characters.resolve_keys(take)
	if err != OK:
		last_error = characters.last_error
	return err


## With the settings' diagonal and corner rules.
func make_pathfinder(creature_id: String) -> TabletopPathfinder:
	if encounter == null:
		return null
	var pf := encounter.make_pathfinder(creature_id, get_diagonal_rule())
	pf.corner_rule = get_corner_rule()
	return pf


## When the save fails nothing changes: the error is returned (a recovery copy exists) for the scene's dialog.
func goto_launcher() -> Error:
	var err := end_encounter()
	if err != OK:
		return err
	return get_tree().change_scene_to_file(SCENE_LAUNCHER)


func goto_tabletop_2d() -> Error:
	flush_save()
	return get_tree().change_scene_to_file(SCENE_TABLETOP_2D)


func goto_tabletop_3d() -> Error:
	flush_save()
	return get_tree().change_scene_to_file(SCENE_TABLETOP_3D)


## Window close: saves and quits. When the save fails a recovery copy is written and quit_blocked is emitted
## for the scene's dialog (also when a character file could not be written); without a listener the app quits anyway
## (the recovery copy is the safety net).
func request_quit() -> void:
	var err := flush_save()
	if encounter == null or (err == OK and not _characters_unsaved()):
		get_tree().quit()
		return
	if err != OK:
		write_recovery_copy()
	if quit_blocked.get_connections().is_empty():
		get_tree().quit()
		return
	quit_blocked.emit(last_error)


## A linked character's live state is still unwritten after the last flush (last_error says why).
func _characters_unsaved() -> bool:
	if not characters.has_pending_writes():
		return false
	last_error = ("A character file could not be written (%s). The map itself was saved: when it opens again its HP and "
		+ "conditions go into the character.") % characters.last_error
	return true


func discard_and_quit() -> void:
	end_encounter(true)
	get_tree().quit()


## Also makes [param path] the file set_setting() writes to.
func load_settings(path: String = SETTINGS_PATH) -> void:
	settings_path = path
	settings = ConfigFile.new()
	if FileAccess.file_exists(path):
		var err := settings.load(path)
		if err != OK:
			push_warning("Session: cannot read %s (%s); using defaults" % [path, error_string(err)])
			settings = ConfigFile.new()


## [param default] null = DEFAULT_SETTINGS[key].
func get_setting(key: String, default: Variant = null) -> Variant:
	var def: Variant = DEFAULT_SETTINGS.get(key) if default == null else default
	return settings.get_value(SETTINGS_SECTION, key, def)


## Saves immediately.
func set_setting(key: String, value: Variant) -> void:
	if settings.has_section_key(SETTINGS_SECTION, key):
		var old: Variant = settings.get_value(SETTINGS_SECTION, key)
		if typeof(old) == typeof(value) and old == value:   # == between some types is a script error
			return
	settings.set_value(SETTINGS_SECTION, key, value)
	var err := settings.save(settings_path)
	if err != OK:
		push_warning("Session: cannot save %s (%s)" % [settings_path, error_string(err)])


func get_diagonal_rule() -> TabletopPathfinder.DiagonalRule:
	if str(get_setting("diagonal_rule")) == "5":
		return TabletopPathfinder.DiagonalRule.FIVE_FEET
	return TabletopPathfinder.DiagonalRule.FIVE_TEN_FIVE


func get_corner_rule() -> TabletopPathfinder.CornerRule:
	if str(get_setting("corner_rule")) == "any":
		return TabletopPathfinder.CornerRule.BLOCK_IF_ANY
	return TabletopPathfinder.CornerRule.BLOCK_IF_BOTH


## Adventure maps[file] of the open map (w, h, scale, scan_data, living, ...).
func get_map_settings() -> Dictionary:
	if map_path == "":
		return {}
	return ConfigManager.get_map_entry(adventure_dir, map_path.get_file())


## maps[file][key] = value (null removes). A new entry gets the current w/h (+ scale, scan_data) so V1 still
## reads the right grid. ERR_BUSY while another program writes the file, ERR_FILE_CORRUPT when unreadable.
func set_map_setting(key: String, value: Variant) -> Error:
	if map_path == "":
		return ERR_UNCONFIGURED
	var d := encounter.dims if encounter != null else Vector2i(GridGeometry.DEFAULT_COLS, GridGeometry.DEFAULT_COLS)
	var err := ConfigManager.set_map_entry(adventure_dir, map_path.get_file(), {key: value},
		{"w": d.x, "h": d.y, "scale": 1.0, "scan_data": {}})
	if err != OK:
		last_error = ConfigManager.last_error
	return err


## Writes the cover of the open map now (it is written half a second after each change anyway).
func flush_hidden() -> Error:
	if _hidden_timer != null:
		_hidden_timer.stop()
	var err := hidden_areas.flush()
	if err != OK:
		push_warning("The hidden areas could not be saved: " + last_error)
	return err


## Uncovering around the party as it moves (a setting for every map).
func set_auto_reveal(on: bool) -> void:
	set_setting(HiddenAreas.SETTING_AUTO, on)
	hidden_areas.auto_reveal = on
	if on:
		hidden_areas.reveal_party()


func _on_hidden_changed() -> void:
	if _hidden_timer != null and _hidden_timer.is_inside_tree():
		_hidden_timer.start(HIDDEN_SAVE_DELAY)


func _make_timer(timer_name: String, one_shot: bool) -> Timer:
	var t := Timer.new()
	t.name = timer_name
	t.one_shot = one_shot
	add_child(t)
	return t


## A new encounter is starting: save (or write a recovery copy) and close the open one.
func _release_encounter() -> void:
	if encounter == null:
		return
	flush_hidden()
	if flush_save() != OK:
		write_recovery_copy()
	_close_encounter()


func _close_encounter() -> void:
	_cancel_detection()
	history.detach()
	spells.detach()
	turns.detach()
	hidden_areas.detach()
	if _hidden_timer != null:
		_hidden_timer.stop()
	characters.detach()
	if encounter != null and encounter.changed.is_connected(_on_encounter_changed):
		encounter.changed.disconnect(_on_encounter_changed)
	if encounter != null and encounter.creature_removed.is_connected(_lower_launch_row):
		encounter.creature_removed.disconnect(_lower_launch_row)
		encounter.creature_added.disconnect(_raise_launch_row)
	_lowered.clear()
	_launch_rows.clear()
	_launch_party.clear()
	encounter = null
	map_path = ""
	adventure_dir = ""
	adventure_load_error = ""
	calibration = {}
	_recovery_paths.clear() # an unsaved (discarded) encounter keeps its copies for the launcher
	_dirty = false
	_fail_streak = 0
	_retry_delay = 0.0
	if _save_timer != null:
		_save_timer.stop()
	if _max_timer != null:
		_max_timer.stop()
	encounter_ended.emit()


func _on_encounter_changed() -> void:
	_mark_dirty()


func _mark_dirty() -> void:
	_dirty = true
	if _save_timer != null and _save_timer.is_inside_tree():
		_save_timer.start(AUTOSAVE_DELAY)
	if _max_timer != null and _max_timer.is_inside_tree() and _max_timer.is_stopped():
		_max_timer.start(AUTOSAVE_MAX_LATENCY)


func _poll_external() -> void:
	if encounter == null or _dirty:
		return
	var res := ConfigManager.check_external(encounter, 3)
	if _merged_anything(res):
		history.rebase()
		external_change_merged.emit(res)
	_flush_characters() # another program's HP changes of a character


## The characters' files catch up with the table: no step of their own.
func _flush_characters() -> void:
	if not characters.has_pending_writes():
		return
	history.settle()
	characters.flush()
	history.absorb()


func _on_scene_changed() -> void:
	flush_save()


func _store_dims(file: String, d: Vector2i) -> void:
	var entry := ConfigManager.get_map_entry(adventure_dir, file)
	if Coerce.to_int(entry.get("w"), -1) == d.x and Coerce.to_int(entry.get("h"), -1) == d.y:
		return
	var err := ConfigManager.set_map_entry(adventure_dir, file, {"w": d.x, "h": d.y},
		{"scale": 1.0, "scan_data": {}})
	if err != OK:
		push_warning("Session: cannot store grid size: " + ConfigManager.last_error)


static func _merged_anything(counts: Dictionary) -> bool:
	for k: Variant in counts:
		if int(counts[k]) > 0:
			return true
	return false


## A creature removed on the table lowers its launcher row's Qty to what is left on the map, so the next launch does
## not bring it back (Qty 0 = V1's hidden row, settings kept).
func _lower_launch_row(c: CreatureState) -> void:
	var file := c.token_path.get_file()
	if encounter != null and _launch_party.has(file):
		_untick_party_row(file, c.id)
	if encounter == null or not _launch_rows.has(file):
		return
	var tokens: Variant = ConfigManager.load_adventure(adventure_dir).get("tokens")
	if typeof(tokens) != TYPE_DICTIONARY or typeof((tokens as Dictionary).get(file)) != TYPE_DICTIONARY:
		return
	var left := 0
	for o in encounter.creatures:
		if o.token_path.get_file() == file:
			left += 1
	var entry: Dictionary = tokens[file]
	if Coerce.to_int(entry.get("count"), 1) > left:
		_lowered[c.id] = ["tokens", file, "count", entry.get("count", 1)]
		entry["count"] = left
		if ConfigManager.update_adventure(adventure_dir, {"tokens": tokens}) != OK:
			push_warning("Launcher row %s not lowered: %s" % [file, ConfigManager.last_error])


static func _dict_rows(rows: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r: Variant in rows:
		if typeof(r) == TYPE_DICTIONARY:
			out.append(r)
	return out


static func _category_of(path: String) -> String:
	var parent := path.get_base_dir()
	if parent.get_base_dir().get_file() == "map_library":
		return parent.get_file()
	return ""


## The last creature of a party row removed on the table: the row is unticked (enabled false) so the next launch does
## not bring the character back; ticking it in the launcher does.
func _untick_party_row(file: String, creature_id: String) -> void:
	for o in encounter.creatures:
		if o.token_path.get_file() == file:
			return
	var sprites: Variant = ConfigManager.load_adventure(adventure_dir).get("player_sprites")
	if typeof(sprites) != TYPE_DICTIONARY or typeof((sprites as Dictionary).get(file)) != TYPE_DICTIONARY:
		return
	var entry: Dictionary = sprites[file]
	if not Coerce.to_bool(entry.get("enabled"), true):
		return
	_lowered[creature_id] = ["player_sprites", file, "enabled", true]
	entry["enabled"] = false
	if ConfigManager.update_adventure(adventure_dir, {"player_sprites": sprites}) != OK:
		push_warning("Party row %s not unticked: %s" % [file, ConfigManager.last_error])


## The creature is back (the removal undone): so is what its launcher row said.
func _raise_launch_row(c: CreatureState) -> void:
	if not _lowered.has(c.id):
		return
	var was: Array = _lowered[c.id]
	_lowered.erase(c.id)
	var rows: Variant = ConfigManager.load_adventure(adventure_dir).get(was[0])
	if typeof(rows) != TYPE_DICTIONARY or typeof((rows as Dictionary).get(was[1])) != TYPE_DICTIONARY:
		return
	rows[was[1]][was[2]] = was[3]
	if ConfigManager.update_adventure(adventure_dir, {was[0]: rows}) != OK:
		push_warning("Launcher row %s not put back: %s" % [was[1], ConfigManager.last_error])
