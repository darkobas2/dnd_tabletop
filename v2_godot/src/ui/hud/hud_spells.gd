class_name HudSpells
extends RefCounted

## The HUD's spells: casting (token menu, character sheet) and placing the cast area, Resolve on a spell's area, the
## Concentration prompt after damage, the level-up wizard and its undo, SRD area spells in the effect menus.

var hud: TabletopHUD
var concentration: ConcentrationPanel = null
## Save bonuses typed for monsters this session (creature id -> bonus), offered at the next resolve.
var typed_bonuses: Dictionary = {}


func _init(p_hud: TabletopHUD) -> void:
	hud = p_hud
	concentration = ConcentrationPanel.new()
	concentration.setup(Session.spells)
	concentration.message.connect(hud.show_toast)
	Session.spells.concentration_check.connect(_on_check)
	Session.spells.message.connect(hud.show_toast)


func detach() -> void:
	if Session.spells.concentration_check.is_connected(_on_check):
		Session.spells.concentration_check.disconnect(_on_check)
	if Session.spells.message.is_connected(hud.show_toast):
		Session.spells.message.disconnect(hud.show_toast)


## The cast dialog for the creature [param creature_id]: a character's spells, or any SRD spell for a monster.
func open_cast(creature_id: String) -> CastSpellDialog:
	var enc := Session.encounter
	var c := enc.get_creature(creature_id) if enc != null else null
	if c == null:
		return null
	var d := CastSpellDialog.new()
	var cid := Session.characters.character_of(creature_id)
	var ok := d.open_for_character(cid, Session.characters, Session.spells) if cid != "" \
		else d.open_for_creature(c, Session.spells, Session.spells.table_ruleset())
	if not ok:
		d.queue_free()
		hud.show_toast("Cannot cast: %s" % d.last_error, &"error")
		return null
	d.cast_done.connect(on_cast_done)
	d.message.connect(hud.show_toast)
	hud.show_dialog(d)
	return d


## After a cast: an area goes to the placement tool (an emanation is already around its creature).
func on_cast_done(r: Dictionary) -> void:
	var info: Dictionary = r.get("info", {})
	var e: MapEffect = r.get("effect")
	var who := str(info.get("caster_name", ""))
	# Placing the area, choosing who it lands on and resolving it belong to the cast: one undo.
	Session.history.tag(TableHistory.cast_tag(info))
	if bool(r.get("buff", false)) and Session.encounter != null:
		var d := BuffTargetsDialog.new()
		if d.open_for(Session.encounter, str(info.get("id", "")), info):
			d.confirmed.connect(func() -> void: Session.history.tag(TableHistory.cast_tag(info), true))
			hud.show_dialog(d)
			return
		d.queue_free()
	if e == null:
		var conjured: CreatureState = r.get("summon")
		if conjured != null:
			hud.show_toast("%s casts %s: drag it on the map." % [who, info.get("name", "")], &"success")
		elif SpellSummons.conjures(str(info.get("id", ""))) and Session.encounter != null:
			hud.show_toast("%s cast; no free square near %s for it." % [info.get("name", ""), who], &"warning")
		else:
			hud.show_toast("%s casts %s." % [who, info.get("name", "")], &"success")
		return
	if bool(r.get("placed", false)):
		hud.show_toast(("%s: the emanation moves with %s." if e.anchor_id != "" else "%s: placed around %s; it stays there.")
			% [e.name, who], &"success")
		return
	if Session.encounter == null or Coerce.to_str(info.get("caster"), "") == "":
		hud.show_toast("%s cast; not on an open map, so the area is not placed." % info.get("name", ""), &"info")
		return
	var aim := bool(r.get("self", false)) and e.is_directional()
	hud.place_map_effect(e, aim)
	var tip := "Aim the %s from %s (15° steps, Shift = free), click to place, Esc to cancel." % [e.name, who] if aim \
		else "Place the %s: move it with the mouse, click to place, Esc to cancel." % e.name
	hud.show_toast(tip)


## "⚡ Resolve <spell>…" on a placed area.
func open_resolve(effect_id: String) -> ResolveSpellDialog:
	var enc := Session.encounter
	var e := enc.get_effect(effect_id) if enc != null else null
	if e == null:
		return null
	var d := ResolveSpellDialog.new()
	if not d.open_for(enc, e, Session.spells, Session.spells.table_ruleset(), typed_bonuses):
		d.queue_free()
		hud.show_toast("%s is no spell of the rules: use Damage creatures in area… instead." % e.name, &"info")
		return null
	d.message.connect(hud.show_toast)
	d.resolved.connect(func(summary: String) -> void:
		typed_bonuses = d.typed_bonuses()
		Session.history.tag(TableHistory.cast_tag(d.info), true)
		hud.show_toast(summary, &"success"))
	hud.show_dialog(d)
	return d


## True when [param e] can be resolved (its spell details, or an SRD spell of its name).
static func is_spell(e: MapEffect) -> bool:
	if e == null:
		return false
	if not e.spell().is_empty():
		return true
	return not ResolveSpellDialog.spell_by_name(RulesDB.load_ruleset(Session.spells.table_ruleset()), e.name).is_empty()


## The level-up wizard for [param character_id] (child of [param parent] when given, e.g. the sheet).
func open_level_up(character_id: String, parent: Window = null) -> LevelUpDialog:
	var d := LevelUpDialog.new()
	if not d.open_for(character_id, Session.characters):
		d.queue_free()
		hud.show_toast("Cannot level up: %s" % d.last_error, &"error")
		return null
	d.message.connect(hud.show_toast)
	d.leveled.connect(func(text: String) -> void: hud.show_toast(text, &"success"))
	if parent != null and is_instance_valid(parent):
		parent.add_child(d)
		d.popup_centered()
	else:
		hud.show_dialog(d)
	return d


## A spell's area from the effect menus at [param cell] (NO_CELL: follows the mouse): circles and cubes land at once,
## cones and lines aim from the cell. Nobody cast it: resolving asks for the save DC.
func place_spell(spell_id: String, cell: Vector2i) -> MapEffect:
	var enc := Session.encounter
	if enc == null:
		return null
	var db := RulesDB.load_ruleset(Session.spells.table_ruleset())
	var sp := db.spell(spell_id)
	var info := {"id": spell_id, "ruleset": db.id, "name": str(sp.get("name", spell_id)), "level": int(sp.get("level", 0)),
		"base_level": int(sp.get("level", 0)), "caster": "", "character": "", "dc": 13, "char_level": 5,
		"concentration": Coerce.to_bool(sp.get("concentration"), false), "duration": SpellTracker.duration_text(sp)}
	var rounds := SpellMath.duration_rounds(sp)
	if rounds > 0:
		if enc.initiative.in_combat:
			info["ends_round"] = enc.initiative.round_number + rounds
		else:
			info["rounds_left"] = rounds
	var center := Vector2(cell) + Vector2(0.5, 0.5)
	var e := SpellMath.make_effect(sp, info, center)
	if e == null:
		return null
	if e.shape == MapEffect.EMANATION:
		e.shape = "circle"
	e.set_center(MapEffect.snapped_center(e.shape, e.radius, center))
	if cell != TabletopHUD.NO_CELL and e.shape in ["circle", "cube"]:
		enc.add_effect(e)
	else:
		hud.place_map_effect(e, cell != TabletopHUD.NO_CELL)
	return e


## Level ▸ spell submenus of the ruleset's area spells; [param on_pick] gets the spell id.
static func spell_menu(parent: PopupMenu, menu_name: String, ruleset: String, on_pick: Callable) -> PopupMenu:
	var db := RulesDB.load_ruleset(ruleset)
	var root := PopupMenu.new()
	root.name = menu_name
	var by_level := {}
	for sid in db.spell_ids():
		var sp := db.spell(sid)
		if SpellMath.area_of(sp).is_empty():
			continue
		var lvl := int(sp.get("level", 0))
		if not by_level.has(lvl):
			by_level[lvl] = []
		(by_level[lvl] as Array).append(sp)
	var levels := by_level.keys()
	levels.sort()
	for lvl: int in levels:
		var sub := PopupMenu.new()
		sub.name = "Level%d" % lvl
		var spells: Array = by_level[lvl]
		spells.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]) < str(b["name"]))
		for i in spells.size():
			var sp: Dictionary = spells[i]
			var area := SpellMath.area_of(sp)
			sub.add_item(str(sp["name"]), i)
			sub.set_item_tooltip(i, "%d-ft %s%s" % [int(area["size_ft"]), area["kind"], ", concentration" if Coerce.to_bool(
				sp.get("concentration"), false) else ""])
		sub.id_pressed.connect(func(idx: int) -> void: on_pick.call(str(spells[idx]["id"])))
		root.add_child(sub)
		root.add_submenu_node_item("Cantrips" if lvl == 0 else "%s level" % SpellMath.ordinal(lvl), sub,
			TabletopHUD.NON_ACTION_ID + root.item_count)
	parent.add_child(root)
	return root


func _on_check(info: Dictionary) -> void:
	if concentration.tracker != Session.spells:
		concentration.setup(Session.spells)
	concentration.add_check(info)
