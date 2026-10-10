extends RefCounted

## The phones' spells and level-ups at the DM's tables, run by tests/net/test_phone_spells_hud.gd through run_suite().

const Fixture := preload("res://tests/launcher/fixture_builder.gd")
const V2 := preload("res://tests/net/v2_client.gd")
const MAP := "Forest/Witchs Herbgarden - 32x22.jpg"
const PORT := 18987

var t # the test script (assertions.gd)
var S: Node
var PV: Node
var ctl: TabletopController
var enc: EncounterState
var ids := {}
var phone: RefCounted


func run(p_t) -> void:
	t = p_t
	S = t.root.get_node("Session")
	PV = t.root.get_node("PlayerView")
	_setup()
	await _open_2d()
	if ctl == null:
		t.check(false, "the 2D table opened")
		return
	phone = await _phone("mira")
	await _test_ghost_and_accept()
	await _test_adjust_on_the_table()
	await _test_resolve()
	await _test_no_slot_and_toasts()
	await _test_beside_story()
	await _test_level_up_review()
	await _test_3d()
	phone.close()
	PV.stop()
	await _frames(2)
	S.end_encounter()
	ConfigManager.base_dir_override = ""


func _setup() -> void:
	var base: String = Fixture.build(t, "phone_spells_hud", false)
	var lib := base.path_join("map_library")
	ConfigManager.base_dir_override = base
	S.load_settings(base.path_join("settings.cfg"))
	S.set_setting("grid_autodetect", false)
	PV.seats.path = base.path_join("player_seats.json")
	var db := RulesDB.load_ruleset("srd-5.2.1")
	var mira := CharacterBuilder.build(CharacterStore.new_id(), {"name": "Mira", "player": "Ana", "sprite": "Elf_Cleric2.png",
		"species": "elf", "lineage": "high-elf", "background": "sage", "background_increases": {"INT": 2, "CON": 1},
		"class": "wizard", "subclass": "evoker", "level": 5,
		"scores": {"STR": 8, "DEX": 14, "CON": 13, "INT": 15, "WIS": 12, "CHA": 10}}, db)
	mira["spells"] = {"wizard": {"cantrips": ["fire-bolt"], "spellbook": ["magic-missile", "burning-hands", "web", "fireball"],
		"prepared": ["magic-missile", "burning-hands", "web", "fireball"]}}
	mira["advancement"] = {"mode": "milestone", "milestone_level": 6}
	mira["state"]["updated"] = CharacterStore.now_iso()
	ids["mira"] = str(CharacterStore.create(mira).get("id", ""))
	CharacterStore.adopt_party(lib)
	S.start_encounter(lib.path_join(MAP), Vector2i.ZERO)
	S.resolve_character_edits(false)
	S.encounter.end_combat()
	for e in S.encounter.effects.duplicate():
		S.encounter.remove_effect(e.id)
	PV.start(PORT)


func _open_2d() -> void:
	S.goto_tabletop_2d()
	await _frames(4)
	ctl = t.current_scene as TabletopController
	enc = S.encounter
	var n := 0
	while ctl != null and not ctl.map_decided and n < 600:
		await t.process_frame
		n += 1
	if ctl != null:
		ctl.camera.snap()
	await _frames(2)


func _frames(n: int) -> void:
	for i in n:
		await t.process_frame


func _seat(key: String) -> String:
	return str(PV.seats.seat_for_character(ids[key]).get("id", ""))


func _phone(key: String) -> RefCounted:
	var c = V2.new(t)
	await c.open(PV.get_port())
	c.hello({"mode": "player", "k": str(PV.seats.get_seat(_seat(key))["token"])})
	await c.wait_type("me")
	return c


func _act(msg: Dictionary) -> Dictionary:
	var mark: int = phone.got.size()
	var n: int = phone.act(msg)
	return await phone.wait_ack(n, mark)


func _button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text and (node as Button).is_visible_in_tree():
		return node
	for c in node.get_children():
		var b := _button(c, text)
		if b != null:
			return b
	return null


func _used(level: int) -> int:
	return int(CharacterEdits.nine(S.characters.live_record(ids["mira"]).get("state", {}).get("slots_used"))[level - 1])


func _effect(name: String) -> MapEffect:
	for e in enc.effects:
		if e.name == name:
			return e
	return null


func _mouse(pressed: bool, screen: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	ev.position = screen
	ev.global_position = screen
	if pressed:
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT
	t.root.push_input(ev, true)


func _hover(screen: Vector2, from: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = screen
	ev.global_position = screen
	ev.relative = screen - from
	t.root.push_input(ev, true)


func _test_ghost_and_accept() -> void:
	t.section("an aimed area at the table: the ghost, ✓ Accept")
	var layer := ctl.board.get_node_or_null("Proposals") as ProposalLayer
	t.check(layer != null and layer.ghosts.is_empty(), "the 2D table has the ghost layer, empty")
	var ack := await _act({"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [14, 6]}})
	await _frames(3)
	t.check(ack.get("ok") == true and layer.ghosts.size() == 1 and layer.ghosts[0]["label"] == "Mira – Fireball (3rd)"
		and layer.is_processing(), "the phone's Fireball: a dashed ghost on the table")
	var panel := ctl.hud.requests_panel
	t.check(panel.visible and panel.title_label.text.contains("1 waiting"), "the corner panel counts it")
	t.check(_button(panel.list, "✓ Accept") != null and _button(panel.list, "✎ Adjust") != null and _button(panel.list, "✗ Reject") != null,
		"✓ Accept, ✎ Adjust, ✗ Reject")
	_button(panel.list, "✓ Accept").pressed.emit()
	await _frames(3)
	var fx := _effect("Fireball")
	t.check(fx != null and fx.get_center() == Vector2(14, 6) and ctl.effect_items.has(fx.id) and layer.ghosts.is_empty() and _used(3) == 1,
		"accepted: the Fireball on the board where the phone put it, the slot spent, no ghost")
	enc.remove_effect(fx.id)


func _test_adjust_on_the_table() -> void:
	t.section("✎ Adjust: the DM places it with the placement tool")
	await _act({"t": "cast", "spell": "fireball", "slot": 3, "area": {"center": [14, 6]}})
	await _frames(3)
	var panel := ctl.hud.requests_panel
	_button(panel.list, "✎ Adjust").pressed.emit()
	await _frames(2)
	t.check(ctl.tools.placing and ctl.tools.place_effect != null and ctl.tools.place_effect.name == "Fireball" and not ctl.tools.place_aiming,
		"the placement tool holds the Fireball")
	var layer := ctl.board.get_node("Proposals") as ProposalLayer
	t.check(layer.ghosts.size() == 1 and layer.ghosts[0]["adjusting"] == true, "its ghost stays while the DM places it")
	var geo := enc.geometry
	var at := ctl.world_to_screen(geo.cells_to_world(Vector2(16.1, 10.2)))
	_hover(at, at + Vector2(4, 4))
	await _frames(1)
	_mouse(true, at)
	_mouse(false, at)
	await _frames(4)
	var fx := _effect("Fireball")
	t.check(fx != null and fx.get_center() == Vector2(16, 10) and str(fx.spell().get("caster")) == S.characters.creature_for(ids["mira"]).id
		and PV.requests.waiting().is_empty() and _used(3) == 2 and layer.ghosts.is_empty(), "clicked: cast there, the request done")
	var ev: Dictionary = await phone.wait_for(func(m: Dictionary) -> bool: return m.get("t") == "event" and m.get("kind") == "proposal" and m.get("status") == "approved")
	t.check(not ev.is_empty(), "the phone hears it was approved")
	await _act({"t": "cast", "spell": "burning-hands", "slot": 1, "area": {"rotation": 0}})
	await _frames(3)
	_button(panel.list, "✎ Adjust").pressed.emit()
	await _frames(2)
	t.check(ctl.tools.placing and ctl.tools.place_aiming and ctl.tools.place_effect.get_center() == Vector2(7.5, 0.5),
		"a cone from the caster: only its direction follows the mouse")
	ctl.set_tool(&"select")
	await _frames(2)
	t.check(not ctl.tools.placing and PV.requests.waiting().size() == 1, "Esc: it keeps waiting")
	PV.requests.deny(str(PV.requests.waiting()[0]["id"]))


func _test_resolve() -> void:
	t.section("⚡ Resolve from the panel")
	await _frames(2)
	var panel := ctl.hud.requests_panel
	panel.unfold()
	var r := _button(panel.list, "⚡ Resolve")
	t.check(r != null, "the accepted cast offers ⚡ Resolve")
	if r != null:
		r.pressed.emit()
		await _frames(2)
		t.check(ctl.hud.current_dialog() is ResolveSpellDialog, "...which opens the Resolve dialog")
		ctl.hud.current_dialog().hide()
		await _frames(2)
	for e in enc.effects.duplicate():
		enc.remove_effect(e.id)


func _set_used(level: int, n: int) -> void:
	S.characters.edit(ids["mira"], func(r: Dictionary) -> Dictionary: return CharacterEdits.with_slots_used(r, level, n,
		CharacterModel.new(r, RulesDB.load_ruleset("srd-5.2.1"))))


func _test_no_slot_and_toasts() -> void:
	t.section("✓ Accept with no slot left warns; toasts rise above the panel in a narrow window")
	_set_used(3, 0)
	var ack := await _act({"t": "cast", "spell": "magic-missile", "slot": 3})
	await _frames(3)
	_set_used(3, 2)
	var hud := ctl.hud
	var panel := hud.requests_panel
	panel.unfold()
	var toasts: Control = hud.get("_toast_box")
	var accept := _button(panel.list, "✓ Accept")
	t.check(ack.get("ok") == true and accept != null, "Magic Missile at 3rd level waits; the DM's sheet spends the last 3rd-level slot meanwhile")
	if accept == null:
		return
	accept.pressed.emit()
	await _frames(2)
	var last := toasts.get_child(toasts.get_child_count() - 1) as PanelContainer if toasts.get_child_count() > 0 else null
	var sb := last.get_theme_stylebox("panel") as StyleBoxFlat if last != null else null
	var warn: Color = TabletopHUD.TOAST_COLORS[&"warning"]
	t.check(last != null and str(last.get_meta("toast_text", "")) == "Mira (Ana): casts Magic Missile (3rd level) — ⚠ no 3rd-level slot left"
		and sb != null and is_equal_approx(sb.bg_color.r, warn.r) and is_equal_approx(sb.bg_color.g, warn.g),
		"cast at the DM's word: a warning toast says no slot was left (%s)" % str(last.get_meta("toast_text", "")) if last != null else "")
	var keep := await _act({"t": "cast", "spell": "magic-missile", "slot": 1})
	await _frames(3)
	panel.position = Vector2(340.0, panel.position.y) # where a 1280-px window centres it
	await _frames(1)
	var bottom: float = hud.root.size.y + toasts.offset_bottom
	t.check(panel.visible and bottom <= panel.position.y - 4.0, "a narrow window: the toasts sit above the Phones panel (%d ≤ %d)" % [bottom, panel.position.y])
	panel.position = Vector2(500.0, panel.position.y)
	await _frames(1)
	t.check(toasts.offset_bottom == -16.0, "a wide one: they stay in the corner")
	PV.requests.deny(str(keep.get("pid", "")))
	_set_used(3, 0)
	_set_used(1, 0)


func _test_beside_story() -> void:
	t.section("1280 × 720 with the 📖 Story panel open: the Phones panel, the dock and the toasts keep clear of it")
	var keep := await _act({"t": "cast", "spell": "magic-missile", "slot": 1})
	await _frames(3)
	var hud := ctl.hud
	var panel := hud.requests_panel
	panel.unfold()
	var old_size: Vector2i = t.root.size
	var old_scale: Vector2i = t.root.content_scale_size
	for c: Node in (hud.get("_toast_box") as Control).get_children():
		c.free() # made for the wider window
	t.root.size = Vector2i(1280, 720)
	t.root.content_scale_size = Vector2i(1280, 720)
	await _frames(3)
	hud.story_ui.set_open(true)
	hud.show_toast("A toast beside the Story panel", &"info")
	await _frames(3)
	var story := hud.story_ui.panel.get_global_rect()
	var phones := panel.get_global_rect()
	var toast := Rect2()
	for c: Control in (hud.get("_toast_box") as Control).get_children():
		if str(c.get_meta("toast_text", "")) == "A toast beside the Story panel":
			toast = c.get_global_rect()
	t.check(panel.visible and not phones.intersects(story) and not phones.intersects(hud.dock.get_global_rect())
		and phones.size.x >= PlayerRequestsPanel.MIN_WIDTH and phones.end.y <= 720.0,
		"the Phones panel sits between the Story panel and the dock (%s; Story %s)" % [phones, story])
	t.check(toast.has_area() and not toast.intersects(story) and not toast.intersects(phones) and toast.end.y <= 720.0,
		"a toast stays in its corner under the Story panel (%s)" % toast)
	hud.story_ui.set_open(false)
	await _frames(3)
	t.check(is_equal_approx(panel.size.x, PlayerRequestsPanel.WIDTH) and is_equal_approx(panel.position.x, 340.0),
		"the Story panel closed: centred again at its full width (%s)" % panel.get_global_rect())
	t.root.content_scale_size = old_scale
	t.root.size = old_size
	await _frames(3)
	PV.requests.deny(str(keep.get("pid", "")))
	_set_used(1, 0)


func _test_level_up_review() -> void:
	t.section("a level-up: Review… opens the wizard")
	var me: Dictionary = phone.of_type("me")[-1]
	var ack := await _act({"t": "levelup", "base_rev": me["character"]["sheet"]["levelup_rev"], "plan": {"class": "wizard", "hp": "fixed",
		"picks": {"spellbook": ["haste", "fly"]}}})
	await _frames(3)
	t.check(ack.get("ok") == true and ack.has("pid"), "the phone's level-up waits")
	var panel := ctl.hud.requests_panel
	panel.unfold()
	var review := _button(panel.list, "Review…")
	t.check(review != null and _button(panel.list, "✓") != null, "Review… and ✓ / ✗")
	review.pressed.emit()
	await _frames(3)
	var d := ctl.hud.current_dialog() as LevelUpDialog
	t.check(d != null and d.step == "review" and (d.picks["spellbook"] as Array) == ["haste", "fly"]
		and d.from_phone == "Mira (Ana) sent this level-up from the phone; change anything before you take it.",
		"the wizard on its Review step with the phone's picks")
	if d != null:
		d.take()
		await _frames(2)
		t.check(PV.requests.waiting().is_empty() and CharacterModel.new(S.characters.live_record(ids["mira"])).total_level() == 6,
			"▲ Take level: Mira is level 6, the request done")


func _test_3d() -> void:
	t.section("the 3D table draws the ghost too")
	await _act({"t": "cast", "spell": "web", "slot": 2, "area": {"center": [9, 3]}})
	S.goto_tabletop_3d()
	await _frames(6)
	var t3 := t.current_scene as Tabletop3DController
	var ghosts := t3.get_node_or_null("ProposalGhosts") as ProposalGhosts3D if t3 != null else null
	t.check(ghosts != null and ghosts.items.size() == 1 and ghosts.items[0].is_ghost and ghosts.items[0].effect.name == "📱 Mira – Web (2nd)"
		and ghosts.items[0].effect.get_center() == Vector2(9, 3), "a dashed Web named after Mira")
	PV.requests.deny(str(PV.requests.waiting()[0]["id"]))
	await _frames(2)
	t.check(ghosts.items.is_empty(), "rejected: gone")
	S.goto_tabletop_2d()
	await _frames(4)
