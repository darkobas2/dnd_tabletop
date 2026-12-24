class_name HudMenus
extends RefCounted

## Builds and handles the HUD context menus (token, effect, map); actions go through Session.encounter.

const SIZE_PRESETS: Array[int] = [1, 2, 3, 4, 5, 6, 8, 10, 12, 15, 20]
const ROTATIONS: Array[int] = [15, -15, 45, -45]
static var _dots: Dictionary = {}


## Small colored disc used as the icon of a condition item.
static func condition_dot(cond: String) -> Texture2D:
	var hex := ConditionCatalog.color_hex_of(cond)
	if not _dots.has(hex):
		_dots[hex] = ThemeBuilder.dot_icon(12, Color.html(hex).lightened(0.15))
	return _dots[hex]


static func fill_token_menu(hud: TabletopHUD, m: PopupMenu, c: CreatureState) -> void:
	var enc := Session.encounter
	var kind := "PC" if c.is_player else ("summon" if c.is_summon() else "NPC")
	hud.menu_header(m, "%s — %d/%d HP%s · AC %d · %s" % [c.name, c.hp, c.hp_max,
		" (+%d temp)" % c.hp_temp if c.hp_temp > 0 else "", c.ac, kind])
	m.add_item("🗡 Damage…", TabletopHUD.TM_DAMAGE_DLG)
	m.add_item("💚 Heal…", TabletopHUD.TM_HEAL_DLG)
	m.add_item("🎯 Set HP…", TabletopHUD.TM_SET_HP_DLG)
	m.add_item("🛡 Temp HP…", TabletopHUD.TM_TEMP_HP_DLG)
	hud.menu_sep(m)
	var acting := hud.acting_creature()
	if acting != null and acting != c and not acting.is_dead():
		m.add_item("⚔ %s attacks %s…" % [acting.name, c.name], TabletopHUD.TM_ATTACKED)
	m.add_item("⚔ Attack…", TabletopHUD.TM_ATTACK)
	m.set_item_tooltip(m.item_count - 1, "%s attacks: click the target on the map (A on the acting creature)" % c.name)
	var conds := PopupMenu.new()
	conds.name = "Conditions"
	conds.hide_on_checkable_item_selection = false
	var names := ConditionCatalog.sorted_names()
	for i in names.size():
		conds.add_icon_check_item(condition_dot(names[i]), "%s  %s" % [ConditionCatalog.glyph_of(names[i]), names[i]], i)
		conds.set_item_checked(i, c.has_condition(names[i]))
		conds.set_item_tooltip(i, ConditionCatalog.description_of(names[i]))
	conds.id_pressed.connect(_on_condition_picked.bind(c.id, conds))
	m.add_child(conds)
	var active := c.conditions.size()
	m.add_submenu_node_item("Conditions" + ("  (%d)" % active if active > 0 else ""), conds, hud.non_action_id(m))
	if c.is_player and c.hp <= 0 and not c.is_dead():
		var ds := PopupMenu.new()
		ds.name = "DeathSaves"
		ds.add_item("✓ Success  (%d/3)" % int(c.death_saves.get("successes", 0)), TabletopHUD.TM_DEATH_SUCCESS)
		ds.add_item("✗ Failure  (%d/3)" % int(c.death_saves.get("failures", 0)), TabletopHUD.TM_DEATH_FAILURE)
		ds.add_item("🎲 Roll a death save", TabletopHUD.TM_DEATH_ROLL)
		ds.add_item("💚 Stabilize", TabletopHUD.TM_STABILIZE)
		ds.set_item_disabled(ds.get_item_index(TabletopHUD.TM_STABILIZE), c.has_condition("Stable"))
		ds.id_pressed.connect(handle_token.bind(hud, c.id))
		m.add_child(ds)
		m.add_submenu_node_item("Death saves  ✓%d ✗%d" % [int(c.death_saves.get("successes", 0)), int(c.death_saves.get("failures", 0))], ds, hud.non_action_id(m))
	hud.menu_sep(m)
	if hud.view_mode == &"3d":
		var turn := PopupMenu.new()
		turn.name = "Turn"
		turn.add_item("↺ Turn left 45°  (Q)", TabletopHUD.TM_TURN_LEFT)
		turn.add_item("↻ Turn right 45°  (E)", TabletopHUD.TM_TURN_RIGHT)
		turn.add_item("⤓ Face the map's bottom", TabletopHUD.TM_FACE_SOUTH)
		turn.id_pressed.connect(handle_token.bind(hud, c.id))
		m.add_child(turn)
		m.add_submenu_node_item("🔄 Turn  (Shift+Q / E: 15°)", turn, hud.non_action_id(m))
	var light := PopupMenu.new()
	light.name = "Light"
	var carried := str(c.extra.get(Vision.LIGHT_KEY, ""))
	light.add_radio_check_item("No light", TabletopHUD.TM_LIGHT_NONE)
	light.set_item_checked(0, carried == "")
	for i in Vision.LIGHT_ORDER.size():
		var spec: Dictionary = Vision.LIGHTS[Vision.LIGHT_ORDER[i]]
		light.add_radio_check_item("%s  (%d + %d ft)" % [spec["name"], int(spec["bright"]), int(spec["dim"])],
			TabletopHUD.TM_LIGHT_NONE + 1 + i)
		light.set_item_checked(i + 1, carried == Vision.LIGHT_ORDER[i])
	light.id_pressed.connect(handle_token.bind(hud, c.id))
	m.add_child(light)
	var lit := Vision.light_of(c)
	m.add_submenu_node_item("🔦 Light: %s" % (lit["name"] if not lit.is_empty() else "none"), light, hud.non_action_id(m))
	m.add_child(buff_menu(c, hud))
	var bnames := Buffs.names(c)
	m.add_submenu_node_item("✨ Buffs: %s" % (bnames if bnames != "" else "none"), m.get_node("Buffs") as PopupMenu, hud.non_action_id(m))
	m.add_item("👁 Show to players" if not c.is_visible else "🙈 Hide from players", TabletopHUD.TM_VISIBILITY)
	var init := PopupMenu.new()
	init.name = "Initiative"
	var in_init := enc.is_in_initiative(c.id)
	init.add_item("Remove from initiative" if in_init else "Add to initiative", TabletopHUD.TM_INITIATIVE)
	init.add_item("🎲 Roll initiative (1d20 %+d)" % c.initiative_modifier, TabletopHUD.TM_INIT_ROLL)
	init.add_item("Set initiative…", TabletopHUD.TM_INIT_SET)
	init.add_item("Clear initiative", TabletopHUD.TM_INIT_CLEAR)
	init.set_item_disabled(init.get_item_index(TabletopHUD.TM_INIT_CLEAR), not c.initiative_rolled)
	init.id_pressed.connect(handle_token.bind(hud, c.id))
	m.add_child(init)
	var init_text := "Initiative  %s" % (_fmt_init(c.initiative) if c.initiative_rolled else "—")
	m.add_submenu_node_item(init_text, init, hud.non_action_id(m))
	if not c.is_player:
		m.add_item("📜 Stat block…", TabletopHUD.TM_SHEET)
		m.set_item_tooltip(m.item_count - 1, "Its resistances, immunities, traits, spells and actions")
	if c.is_player:
		m.add_item("📜 Character sheet…", TabletopHUD.TM_SHEET)
		var cid := Session.characters.character_of(c.id)
		if cid == "":
			m.set_item_disabled(m.item_count - 1, true)
			m.set_item_tooltip(m.item_count - 1, "Not a character yet: adopt the party in the launcher's Characters tab")
		else:
			var rec := Session.characters.record(cid)
			var model := CharacterModel.new(rec) if not rec.is_empty() else null
			var avail := Advancement.available_text(rec, model) if model != null else ""
			m.add_item("▲ Level up…" + ("  (%s)" % avail.to_lower() if avail != "" else ""), TabletopHUD.TM_LEVEL_UP)
			if model != null and LevelUp.at_max_level(model):
				m.set_item_disabled(m.item_count - 1, true)
				m.set_item_tooltip(m.item_count - 1, "Level %d is the highest level" % model.db.max_level())
			m.add_item("🎨 AI token…", TabletopHUD.TM_PORTRAIT)
			m.set_item_tooltip(m.item_count - 1, "A token in the player's likeness from a photo (paid, with the player's consent)")
			m.add_item("🎲 Ask for a roll…", TabletopHUD.TM_ASK_ROLL)
			m.set_item_tooltip(m.item_count - 1, "A check or saving throw this player rolls on the phone"
				if PlayerView.is_running() else "Start the player view (📡 Players) first")
			m.set_item_disabled(m.item_count - 1, not PlayerView.is_running())
	m.add_item("✨ Cast a spell…", TabletopHUD.TM_CAST)
	m.set_item_tooltip(m.item_count - 1, "The character's spells, or any SRD spell for a monster (you give its save DC)"
		if Session.characters.character_of(c.id) != "" or not c.is_player else "Any SRD spell (not a character yet)")
	if c.has_condition(SpellTracker.CONDITION):
		var spell := Session.spells.concentration_spell(c.id)
		m.add_item("🔮 End concentration%s" % (" on " + spell if spell != "" else ""), TabletopHUD.TM_END_CONCENTRATION)
	m.add_item("✏ Edit creature…", TabletopHUD.TM_EDIT)
	m.add_item("⧉ Duplicate", TabletopHUD.TM_DUPLICATE)
	hud.menu_sep(m)
	m.add_item("🗑 Remove from map…", TabletopHUD.TM_REMOVE)
	m.id_pressed.connect(handle_token.bind(hud, c.id))


static func _fmt_init(v: float) -> String:
	return str(int(roundf(v))) if is_equal_approx(v, roundf(v)) else str(snappedf(v, 0.01))


static func _on_condition_picked(index: int, creature_id: String, menu: PopupMenu) -> void:
	var enc := Session.encounter
	var names := ConditionCatalog.sorted_names()
	if enc == null or index < 0 or index >= names.size() or enc.get_creature(creature_id) == null:
		return
	var on := enc.toggle_condition(creature_id, names[index])
	if is_instance_valid(menu):
		menu.set_item_checked(index, on)


static func handle_token(id: int, hud: TabletopHUD, creature_id: String) -> void:
	var enc := Session.encounter
	var c := enc.get_creature(creature_id) if enc != null else null
	if c == null:
		return
	match id:
		TabletopHUD.TM_DAMAGE_DLG: hud.open_hp_dialog([creature_id], &"damage")
		TabletopHUD.TM_HEAL_DLG: hud.open_hp_dialog([creature_id], &"heal")
		TabletopHUD.TM_SET_HP_DLG: hud.open_hp_dialog([creature_id], &"set")
		TabletopHUD.TM_TEMP_HP_DLG: hud.open_hp_dialog([creature_id], &"temp")
		TabletopHUD.TM_ATTACK: hud.begin_targeting(creature_id)
		TabletopHUD.TM_ATTACKED:
			var acting := hud.acting_creature()
			if acting != null:
				hud.open_attack(acting.id, creature_id)
		TabletopHUD.TM_DEATH_SUCCESS: enc.death_save_success(creature_id)
		TabletopHUD.TM_DEATH_FAILURE: enc.death_save_failure(creature_id)
		TabletopHUD.TM_DEATH_ROLL:
			var r := enc.roll_death_save(creature_id)
			hud.show_toast("%s rolls %d on the death save: %s" % [c.name, int(r.get("roll", 0)), str(r.get("result", ""))])
		TabletopHUD.TM_STABILIZE: enc.stabilize(creature_id)
		TabletopHUD.TM_VISIBILITY: enc.set_visible(creature_id, not c.is_visible)
		TabletopHUD.TM_TURN_LEFT: enc.turn_creature(creature_id, TabletopHUD.TURN_STEP)
		TabletopHUD.TM_TURN_RIGHT: enc.turn_creature(creature_id, -TabletopHUD.TURN_STEP)
		TabletopHUD.TM_FACE_SOUTH: enc.set_facing(creature_id, 0.0)
		_ when id >= TabletopHUD.TM_LIGHT_NONE and id <= TabletopHUD.TM_LIGHT_NONE + Vision.LIGHT_ORDER.size():
			var key: Variant = null if id == TabletopHUD.TM_LIGHT_NONE else Vision.LIGHT_ORDER[id - TabletopHUD.TM_LIGHT_NONE - 1]
			enc.update_creature(creature_id, {Vision.LIGHT_KEY: key})
		TabletopHUD.TM_INITIATIVE: enc.set_in_initiative(creature_id, not enc.is_in_initiative(creature_id))
		TabletopHUD.TM_INIT_ROLL:
			var res := enc.roll_initiative(creature_id)
			if res != null and res.ok():
				hud.show_toast("%s rolled %d initiative (%s)" % [c.name, res.total, res.details])
		TabletopHUD.TM_INIT_SET: hud.open_enter_initiative([creature_id])
		TabletopHUD.TM_INIT_CLEAR: enc.set_initiative(creature_id, null)
		TabletopHUD.TM_EDIT: hud.open_creature_editor(creature_id)
		TabletopHUD.TM_SHEET: hud.open_sheet_for_creature(creature_id)
		TabletopHUD.TM_CAST: hud.spells_ui.open_cast(creature_id)
		TabletopHUD.TM_LEVEL_UP: hud.spells_ui.open_level_up(Session.characters.character_of(creature_id))
		TabletopHUD.TM_PORTRAIT: open_portrait(hud, Session.characters.character_of(creature_id))
		TabletopHUD.TM_ASK_ROLL:
			var seat: Dictionary = PlayerView.seats.seat_for_character(Session.characters.character_of(creature_id))
			hud.open_roll_request(PackedStringArray([str(seat.get("id", ""))]))
		TabletopHUD.TM_END_CONCENTRATION: Session.spells.end_concentration(creature_id)
		TabletopHUD.TM_DUPLICATE: duplicate_creature(hud, c)
		TabletopHUD.TM_REMOVE: hud.confirm_remove_creature(creature_id)


## The AI token dialog for a character on the table (its creature shows the token once it is saved).
static func open_portrait(hud: TabletopHUD, character_id: String) -> void:
	var d := PortraitDialog.new()
	if character_id == "" or not d.open_for(character_id, Session.characters):
		d.queue_free()
		hud.show_toast("Cannot make an AI token: %s" % (d.last_error if d.last_error != "" else "not a character"), &"error")
		return
	d.message.connect(hud.show_toast)
	d.saved.connect(func(text: String) -> void: hud.show_toast(text, &"success"))
	hud.show_dialog(d)


## Copies a creature next to the original (first free cell to the right, else the same cell).
static func duplicate_creature(hud: TabletopHUD, c: CreatureState) -> void:
	var enc := Session.encounter
	var copy := c.clone_as_new()
	copy.name = hud.numbered_name(_base_name(c.name))
	if typeof(copy.character_sheet) == TYPE_DICTIONARY: # a copy is not the character
		(copy.character_sheet as Dictionary).erase(CharacterLink.ID_KEY)
	var n := copy.get_footprint()
	var occupied := enc.occupied_cells()
	var target := c.position
	for dx in range(1, enc.geometry.cols + 1):
		var cell := c.position + Vector2i(dx * n, 0)
		if not enc.geometry.in_bounds(cell, n):
			break
		var free := true
		for fc in copy.footprint_cells_at(cell):
			if occupied.has(fc) or enc.has_wall(fc):
				free = false
		if free:
			target = cell
			break
	copy.position = target
	if enc.add_creature(copy):
		hud.select_creature_requested.emit(copy.id)
		hud.show_toast("%s added" % copy.name, &"success")


## "Goblin 3" -> "Goblin".
static func _base_name(name: String) -> String:
	var parts := name.rsplit(" ", true, 1)
	return parts[0] if parts.size() == 2 and parts[1].is_valid_int() else name


static func fill_effect_menu(hud: TabletopHUD, m: PopupMenu, e: MapEffect) -> void:
	var enc := Session.encounter
	var inside := enc.creatures_in_effect(e.id).size()
	var sp := e.spell()
	var lasts := ""
	if Coerce.to_num(sp.get("ends_round")) != null:
		lasts = " · until round %d" % Coerce.to_int(sp["ends_round"], 0)
	elif Coerce.to_num(sp.get("rounds_left")) != null:
		lasts = " · %d rounds left" % Coerce.to_int(sp["rounds_left"], 0)
	hud.menu_header(m, "%s — %s, %d sq · %d creature%s inside%s" % [e.name, e.shape, e.radius, inside, "" if inside == 1 else "s", lasts])
	if HudSpells.is_spell(e):
		m.add_item("⚡ Resolve %s…" % e.name, TabletopHUD.EM_RESOLVE)
		m.set_item_tooltip(m.item_count - 1, "One damage roll, a save for each creature inside, half on a success where the spell says so")
		hud.menu_sep(m)
	var resize := PopupMenu.new()
	resize.name = "Resize"
	resize.add_item("Grow  +1 square", TabletopHUD.EM_GROW)
	resize.add_item("Shrink  −1 square", TabletopHUD.EM_SHRINK)
	resize.set_item_disabled(resize.get_item_index(TabletopHUD.EM_SHRINK), e.radius <= 1)
	resize.add_separator()
	for s in SIZE_PRESETS:
		resize.add_radio_check_item("%d sq  (%d ft)" % [s, s * GridGeometry.FEET_PER_CELL], TabletopHUD.EM_SIZE_BASE + s)
		resize.set_item_checked(resize.item_count - 1, s == e.radius)
	resize.id_pressed.connect(handle_effect.bind(hud, e.id))
	m.add_child(resize)
	m.add_submenu_node_item("Resize  (%d sq)" % e.radius, resize, hud.non_action_id(m))
	var rotate := PopupMenu.new()
	rotate.name = "Rotate"
	for i in ROTATIONS.size():
		rotate.add_item("Rotate %+d°" % ROTATIONS[i], [TabletopHUD.EM_ROT_CW_15, TabletopHUD.EM_ROT_CCW_15, TabletopHUD.EM_ROT_CW_45, TabletopHUD.EM_ROT_CCW_45][i])
	rotate.id_pressed.connect(handle_effect.bind(hud, e.id))
	m.add_child(rotate)
	var directional := e.shape in ["cone", "line"]
	m.add_submenu_node_item("Rotate  (%d°)" % roundi(e.rotation) if directional else "Rotate", rotate, hud.non_action_id(m))
	if not directional:
		m.set_item_disabled(m.item_count - 1, true)
		m.set_item_tooltip(m.item_count - 1, "Only cones and lines have a direction")
	hud.menu_sep(m)
	m.add_item("🗡 Damage creatures in area…", TabletopHUD.EM_DAMAGE_AREA)
	m.add_item("💚 Heal creatures in area…", TabletopHUD.EM_HEAL_AREA)
	for id in [TabletopHUD.EM_DAMAGE_AREA, TabletopHUD.EM_HEAL_AREA]:
		m.set_item_disabled(m.get_item_index(id), inside == 0)
	hud.menu_sep(m)
	m.add_item("👁 Show to players" if not e.visible else "🙈 Hide from players", TabletopHUD.EM_VISIBILITY)
	m.add_item("🗑 Remove effect", TabletopHUD.EM_REMOVE)
	m.id_pressed.connect(handle_effect.bind(hud, e.id))


static func handle_effect(id: int, hud: TabletopHUD, effect_id: String) -> void:
	var enc := Session.encounter
	var e := enc.get_effect(effect_id) if enc != null else null
	if e == null:
		return
	if id > TabletopHUD.EM_SIZE_BASE and id <= TabletopHUD.EM_SIZE_BASE + 40:
		enc.update_effect(effect_id, {"radius": id - TabletopHUD.EM_SIZE_BASE})
		return
	match id:
		TabletopHUD.EM_GROW: enc.update_effect(effect_id, {"radius": mini(40, e.radius + 1)})
		TabletopHUD.EM_SHRINK: enc.update_effect(effect_id, {"radius": maxi(1, e.radius - 1)})
		TabletopHUD.EM_ROT_CW_15: enc.update_effect(effect_id, {"rotation": fposmod(e.rotation + 15.0, 360.0)})
		TabletopHUD.EM_ROT_CCW_15: enc.update_effect(effect_id, {"rotation": fposmod(e.rotation - 15.0, 360.0)})
		TabletopHUD.EM_ROT_CW_45: enc.update_effect(effect_id, {"rotation": fposmod(e.rotation + 45.0, 360.0)})
		TabletopHUD.EM_ROT_CCW_45: enc.update_effect(effect_id, {"rotation": fposmod(e.rotation - 45.0, 360.0)})
		TabletopHUD.EM_VISIBILITY: enc.update_effect(effect_id, {"visible": not e.visible})
		TabletopHUD.EM_REMOVE: enc.remove_effect(effect_id)
		TabletopHUD.EM_RESOLVE: hud.spells_ui.open_resolve(effect_id)
		TabletopHUD.EM_DAMAGE_AREA, TabletopHUD.EM_HEAL_AREA:
			var ids: Array = []
			for c in enc.creatures_in_effect(effect_id):
				ids.append(c.id)
			if ids.is_empty():
				hud.show_toast("No creature stands in %s." % e.name, &"warning")
			else:
				hud.open_hp_dialog(ids, &"damage" if id == TabletopHUD.EM_DAMAGE_AREA else &"heal")


static func fill_map_menu(hud: TabletopHUD, m: PopupMenu, cell: Vector2i) -> void:
	var enc := Session.encounter
	hud.menu_header(m, "Cell (%d, %d)" % [cell.x, cell.y])
	m.add_item("➕ Add creature here…", TabletopHUD.MM_ADD_CREATURE)
	var place := effects_submenu(m, "PlaceEffect", func(effect_name: String) -> void: hud.place_effect_requested.emit(effect_name, cell))
	HudSpells.spell_menu(place, "SrdSpells", Session.spells.table_ruleset(),
		func(spell_id: String) -> void: hud.spells_ui.place_spell(spell_id, cell))
	place.add_submenu_node_item("📖 SRD spells", place.get_node("SrdSpells"), TabletopHUD.NON_ACTION_ID + 900)
	m.add_submenu_node_item("✨ Place effect here", place, hud.non_action_id(m))
	hud.menu_sep(m)
	m.add_item("📏 Measure from here", TabletopHUD.MM_MEASURE)
	m.add_item("🧱 Paint walls", TabletopHUD.MM_WALLS)
	m.add_item("🧱 Suggest walls…", TabletopHUD.MM_SUGGEST_WALLS)
	m.set_item_tooltip(m.item_count - 1, "Propose wall cells from the map image (dungeon walls, building walls, big rocks); you review them before they are added")
	m.add_check_item("Show walls  (Shift+W)", TabletopHUD.MM_SHOW_WALLS)
	m.set_item_checked(m.get_item_index(TabletopHUD.MM_SHOW_WALLS), hud.walls_visible)
	m.add_item("Clear walls…", TabletopHUD.MM_CLEAR_WALLS)
	m.set_item_disabled(m.get_item_index(TabletopHUD.MM_CLEAR_WALLS), enc == null or enc.walls.is_empty())
	m.add_item("Clear all effects…", TabletopHUD.MM_CLEAR_EFFECTS)
	m.set_item_disabled(m.get_item_index(TabletopHUD.MM_CLEAR_EFFECTS), enc == null or enc.effects.is_empty())
	hud.menu_sep(m)
	m.add_item("🌑 Cover / reveal  (H)", TabletopHUD.MM_COVER)
	m.set_item_tooltip(m.item_count - 1, TabletopHUD.COVER_TIP)
	m.add_item("🌑 Cover the whole map", TabletopHUD.MM_COVER_ALL)
	m.add_item("☀ Reveal the whole map", TabletopHUD.MM_REVEAL_ALL)
	m.set_item_disabled(m.get_item_index(TabletopHUD.MM_REVEAL_ALL), enc == null or enc.hidden.is_empty())
	m.add_check_item("Reveal around the party as it moves", TabletopHUD.MM_AUTO_REVEAL)
	m.set_item_checked(m.get_item_index(TabletopHUD.MM_AUTO_REVEAL), bool(Session.get_setting(HiddenAreas.SETTING_AUTO)))
	hud.menu_sep(m)
	m.add_item("▦ Calibrate grid…", TabletopHUD.MM_CALIBRATE)
	m.set_item_tooltip(m.item_count - 1, "Drag a rectangle over N × M cells of the map to set the cell size and origin (2D table)")
	m.add_item("⛶ Fit map to screen", TabletopHUD.MM_FIT)
	m.add_item("🎬 Animate map…", TabletopHUD.MM_ANIMATE)
	m.id_pressed.connect(handle_map.bind(hud, cell))


static func handle_map(id: int, hud: TabletopHUD, cell: Vector2i) -> void:
	match id:
		TabletopHUD.MM_ADD_CREATURE: hud.open_add_creature(cell)
		TabletopHUD.MM_MEASURE: hud.tool_requested.emit(&"ruler")
		TabletopHUD.MM_WALLS: hud.tool_requested.emit(&"walls")
		TabletopHUD.MM_SUGGEST_WALLS: hud.open_wall_suggestions()
		TabletopHUD.MM_SHOW_WALLS: hud.toggle_requested.emit(&"walls")
		TabletopHUD.MM_CALIBRATE: hud.tool_requested.emit(&"calibrate")
		TabletopHUD.MM_CLEAR_WALLS: hud.confirm_clear_walls()
		TabletopHUD.MM_CLEAR_EFFECTS: hud.confirm_clear_effects()
		TabletopHUD.MM_FIT: hud.fit_requested.emit()
		TabletopHUD.MM_ANIMATE: hud.open_animate_dialog()
		TabletopHUD.MM_COVER: hud.tool_requested.emit(&"cover")
		TabletopHUD.MM_COVER_ALL: hud.cover_all()
		TabletopHUD.MM_REVEAL_ALL: hud.reveal_all()
		TabletopHUD.MM_AUTO_REVEAL: hud.toggle_auto_reveal()


## Category ▸ effect submenus of the AreaEffectsCatalog; [param on_pick] gets the effect name.
static func effects_submenu(parent: PopupMenu, menu_name: String, on_pick: Callable) -> PopupMenu:
	var cats := PopupMenu.new()
	cats.name = menu_name
	var categorized := AreaEffectsCatalog.get_effects_by_category()
	var next_id := 1
	for cat: String in categorized:
		var sub := PopupMenu.new()
		sub.name = cat
		var spells: Array = categorized[cat]
		for i in spells.size():
			var info: Dictionary = AreaEffectsCatalog.CATALOG.get(spells[i], {})
			sub.add_item(str(spells[i]), i)
			sub.set_item_tooltip(i, "%s, %d squares" % [str(info.get("shape", "circle")).capitalize(), int(info.get("radius", 1))])
		sub.id_pressed.connect(func(idx: int) -> void: on_pick.call(str(spells[idx])))
		cats.add_child(sub)
		cats.add_submenu_node_item(cat, sub, TabletopHUD.NON_ACTION_ID + next_id)
		next_id += 1
	parent.add_child(cats)
	return cats


## The token menu's ✨ Buffs submenu: each buff on [param c] to take off, then every buff the rules know to put on by hand
## (no caster: it stays until taken off).
static func buff_menu(c: CreatureState, hud: TabletopHUD = null) -> PopupMenu:
	var menu := PopupMenu.new()
	menu.name = "Buffs"
	var have := Buffs.list(c)
	for i in have.size():
		var b: Dictionary = have[i]
		menu.add_item("✕ Remove %s" % b["name"], i)
		menu.set_item_tooltip(menu.item_count - 1, str(Buffs.of(b).get("text", "")))
	if not have.is_empty():
		menu.add_separator()
	menu.add_item("＋ Temporary bonus (AC, attack, saves, damage)…", 999)
	menu.set_item_tooltip(menu.item_count - 1, "A bonus you type: a magic item, a blessing, a potion; for some rounds or until taken off")
	var ids := Buffs.TABLE.keys()
	ids.sort()
	for j in ids.size():
		var id := str(ids[j])
		menu.add_item("＋ " + Buffs.display_name(id), 1000 + j)
		menu.set_item_tooltip(menu.item_count - 1, str(Buffs.TABLE[id].get("text", "")))
	menu.id_pressed.connect(func(pick: int) -> void:
		var enc := Session.encounter
		var live := enc.get_creature(c.id) if enc != null else null
		if live == null:
			return
		if pick == 999:
			var d := CustomBuffDialog.new()
			if d.open_for(enc, live) and hud != null:
				hud.show_dialog(d)
			else:
				d.queue_free()
		elif pick >= 1000:
			Buffs.add(enc, live, str(ids[pick - 1000]))
		elif pick < have.size():
			var gone: Dictionary = have[pick]
			Buffs.remove_where(enc, live, func(b: Dictionary) -> bool:
				return str(b["id"]) == str(gone["id"]) and str(b.get("by", "")) == str(gone.get("by", ""))))
	return menu
