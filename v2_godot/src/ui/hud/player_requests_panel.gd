class_name PlayerRequestsPanel
extends PanelContainer

## The phones at the table (HUD, bottom centre): what waits for the DM's one tap (decision D21) — a cast's area is
## accepted, placed anew (✎ Adjust) or rejected, a level-up reviewed — and the phones' latest changes with Undo (and ⚡
## Resolve for a cast's area) for a short while; ✕ folds it to its title line until something new comes.

signal message(text: String, kind: StringName)
## "All…": the Players window's Requests tab.
signal open_requested()

const WIDTH := 600.0
## Narrower than this it would cut its buttons: it rather overlaps the dock.
const MIN_WIDTH := 440.0
const RECENT_S := 30.0
const MAX_ROWS := 6
const MARGIN := 14.0

var list: VBoxContainer
var title_label: Label
var fold_button: Button
## The TabletopHUD it sits in: placing an area anew, the level-up wizard, Resolve (null: those buttons are left out).
var hud: Node = null
## Folded to the title line (✕) until a new request or change comes.
var folded := false
## The stretch of the bottom edge it keeps to (viewport x from, to), e.g. beside the HUD's Story panel; empty: centred.
var lane := Vector2.ZERO
var _pv: Node = null
var _queued := false
## Changes older than this (unix) are not shown again after ✕.
var _seen_until := 0.0
## The requests that waited when it was folded.
var _seen_waiting := {}
var _timer: Timer
## Attacks whose review opened by itself once (request id -> true).
var _shown := {}
var _review_id := ""
var _review: AttackDialog = null


func _init() -> void:
	name = "PlayerRequestsPanel"
	visible = false
	custom_minimum_size = Vector2(WIDTH, 0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := ThemeBuilder.box(Color(ThemeBuilder.SURFACE, 0.97), ThemeBuilder.GOLD, 8, 10, 8)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 8
	add_theme_stylebox_override("panel", sb)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	add_child(box)
	var head := SheetUI.hbox(box, 6)
	title_label = Label.new()
	title_label.text = "📱 Phones"
	title_label.theme_type_variation = &"HeaderLabel"
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title_label)
	var all := Button.new()
	all.text = "All…"
	all.tooltip_text = "Every request, change and message (the Players window)"
	all.theme_type_variation = &"FlatButton"
	all.focus_mode = Control.FOCUS_NONE
	all.pressed.connect(func() -> void: open_requested.emit())
	head.add_child(all)
	fold_button = Button.new()
	fold_button.theme_type_variation = &"FlatButton"
	fold_button.focus_mode = Control.FOCUS_NONE
	fold_button.pressed.connect(func() -> void:
		if folded:
			unfold()
		else:
			dismiss())
	head.add_child(fold_button)
	list = SheetUI.vbox(box, 3)
	_timer = Timer.new()
	_timer.wait_time = 2.0
	_timer.timeout.connect(refresh)
	add_child(_timer)
	resized.connect(_place)


func _ready() -> void:
	_pv = get_node_or_null(^"/root/PlayerView")
	if _pv != null:
		_pv.connect("requests_changed", queue_refresh)
		_pv.connect("ping", _on_ping)
	get_viewport().size_changed.connect(_place)
	refresh()


func _exit_tree() -> void:
	if _pv != null:
		if _pv.is_connected("requests_changed", queue_refresh):
			_pv.disconnect("requests_changed", queue_refresh)
		if _pv.is_connected("ping", _on_ping):
			_pv.disconnect("ping", _on_ping)


func queue_refresh() -> void:
	if not _queued:
		_queued = true
		refresh.call_deferred()


## Shows what waits (always) and the changes of the last RECENT_S seconds not yet dismissed.
func refresh() -> void:
	_queued = false
	if _pv == null or not is_inside_tree():
		return
	var reqs: Object = _pv.get("requests")
	var waiting: Array = reqs.call("waiting")
	var now := Time.get_unix_time_from_system()
	var recent: Array = (reqs.call("changes") as Array).filter(func(e: Dictionary) -> bool:
		return float(e["at"]) > maxf(_seen_until, now - RECENT_S))
	if folded and (not recent.is_empty() or waiting.any(func(w: Dictionary) -> bool: return not _seen_waiting.has(w["id"]))):
		folded = false
	SheetUI.clear(list)
	var done := func(text: String, ok: bool) -> void:
		if text != "":
			message.emit(text, &"success" if ok else &"warning")
		queue_refresh()
	var rows := 0
	var actions := {"adjust": adjust, "review": review, "attack": review_attack} if hud != null else {}
	for w: Dictionary in waiting:
		if rows < MAX_ROWS:
			list.add_child(RequestRows.waiting_row(w, done, true, Callable(), actions))
			rows += 1
	for e: Dictionary in recent:
		if rows < MAX_ROWS:
			list.add_child(RequestRows.change_row(e, done, true, resolve if hud != null else Callable()))
			rows += 1
	var more: int = waiting.size() + recent.size() - rows
	if more > 0:
		list.add_child(SheetUI.dim("…and %d more: All…" % more))
	title_label.text = "📱 Phones — %d waiting for you" % waiting.size() if not waiting.is_empty() else "📱 Phones"
	list.visible = not folded
	fold_button.text = "▴" if folded else "✕"
	fold_button.tooltip_text = "Show what waits" if folded else "Fold to this line until something new comes"
	visible = rows > 0 and (not folded or not waiting.is_empty())
	var later := _auto_review(waiting)
	if recent.is_empty() and not later:
		_timer.stop()
	elif _timer.is_stopped():
		_timer.start()
	size = Vector2(custom_minimum_size.x, 0.0)
	_place()


## Folds to the title line: the changes shown now go, what waits stays counted there until something new comes.
func dismiss() -> void:
	_seen_until = Time.get_unix_time_from_system()
	_seen_waiting.clear()
	if _pv != null:
		for w: Dictionary in _pv.get("requests").call("waiting"):
			_seen_waiting[w["id"]] = true
	folded = true
	refresh()


func unfold() -> void:
	folded = false
	refresh()


## ✎ Adjust: the waiting cast's area goes to the table's placement tool; the spell is cast where the DM puts it.
func adjust(id: String) -> void:
	var r: Dictionary = _pv.get("requests").call("adjust", id)
	if not r["ok"]:
		message.emit(str(r["msg"]), &"warning")
		return
	var e: MapEffect = r["effect"]
	hud.call("place_map_effect", e, bool(r["aim"]))
	message.emit(("Aim the %s from its caster, click to cast it there (Esc: it keeps waiting)." if bool(r["aim"])
		else "Place the %s, click to cast it there (Esc: it keeps waiting).") % e.name, &"info")


## Review…: the level-up wizard with the phone's choices on its Review step.
func review(id: String) -> void:
	var d: Window = _pv.get("requests").call("open_level_up", id)
	if d == null:
		message.emit("Cannot open the level-up: %s" % _pv.get("requests").get("last_error"), &"warning")
		return
	d.connect("leveled", func(text: String) -> void: message.emit(text, &"success"))
	hud.call("show_dialog", d)


## The next attack that waits opens by itself, once, when the DM is not in the middle of something; a review whose
## request is gone closes. True while one still has to open.
func _auto_review(waiting: Array) -> bool:
	if hud == null:
		return false
	var attacks: Array = waiting.filter(func(w: Dictionary) -> bool: return w.get("action") == "attack").map(
		func(w: Dictionary) -> String: return str(w["id"]))
	if is_instance_valid(_review) and _review.visible and not _review_id in attacks:
		_review.hide()
	for id: String in _shown.keys():
		if not id in attacks:
			_shown.erase(id)
	if not bool(Session.get_setting(TabletopHUD.SETTING_REVIEW, true)):
		return false
	var fresh := attacks.filter(func(id: String) -> bool: return not _shown.has(id))
	if fresh.is_empty():
		return false
	if hud.call("is_text_input_focused") or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or hud.get("active_tool") != &"select":
		return true
	review_attack(fresh[0])
	return fresh.size() > 1


## A phone's attack in the attack window: the DM changes or confirms its target, roll and damage.
func review_attack(id: String) -> void:
	_shown[id] = true
	var reqs: Object = _pv.get("requests")
	var w: Dictionary = reqs.call("attack_of", id)
	var d: AttackDialog = hud.call("open_attack_review", w) if not w.is_empty() else null
	if d == null:
		message.emit("That attack cannot be opened now.", &"warning")
		return
	_review = d
	_review_id = id
	d.reviewed.connect(func(outcome: Dictionary) -> void:
		var r: Dictionary = reqs.call("approve", id, outcome) if not outcome.is_empty() else reqs.call("deny", id)
		message.emit(str(r.get("msg", "")), &"success" if r["ok"] else &"warning"))
	d.visibility_changed.connect(queue_refresh) # the next one


func resolve(effect_id: String) -> void:
	hud.get("spells_ui").call("open_resolve", effect_id)


func set_lane(p_lane: Vector2) -> void:
	if p_lane != lane:
		lane = p_lane
		_place()


## Bottom centre of the window, or as near to it as its lane allows (narrowed to fit it).
func _place() -> void:
	var vp := get_viewport_rect().size
	var w := WIDTH
	var x := roundf((vp.x - WIDTH) * 0.5)
	if lane.y > lane.x:
		w = clampf(lane.y - lane.x, MIN_WIDTH, WIDTH)
		x = roundf(clampf(x, lane.x, maxf(lane.x, lane.y - w)))
	if custom_minimum_size.x != w:
		custom_minimum_size.x = w
		size = Vector2(w, 0.0)
	position = Vector2(x, vp.y - size.y - MARGIN)


func _on_ping(cell: Vector2i, who: String) -> void:
	message.emit("📍 %s points at (%d, %d)" % [who, cell.x, cell.y], &"info")
