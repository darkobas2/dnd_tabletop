class_name DmAgent
extends Node

## The AI DM's conversation: the DM's messages go to the brain with the prompt of the moment (DmPrompt), the brain's
## actions run through DmTools — looking and (when auto_safe) narrating and rolling at once, every other action waits
## for the DM's ✓ — and the results go back until the brain has nothing more to do. Transcript in [member entries].

signal changed
## Narration for the players (Phase 2 speaks it).
signal said(text: String)

const MAX_STEPS := 12
const MAX_HISTORY := 60
## Tools that play a creature's turn: after one of them the turn is not announced to the brain again.
const TURN_TOOLS: Array[String] = ["move_creature", "monster_attack", "save_attack", "next_turn"]
const TURN_TEXT := "(It is now %s's turn (id %s), round %d. Play this turn: act by its tactics, then end it with next_turn.)"

## Anything with chat(system, contents, tools) -> {ok, error, content, text, calls} (a coroutine) and cancel().
var brain: Object
var tools := DmTools.new():
	set(t):
		if tools != null and tools.rolls_in.is_connected(_on_rolls_in):
			tools.rolls_in.disconnect(_on_rolls_in)
		_watch_turns(false)
		tools = t
		_turn_told = ""
		if tools != null:
			tools.rolls_in.connect(_on_rolls_in)
		_watch_turns(true)
var language := "en"
var auto_safe := true
## Creatures the players do not run take their turns without the DM asking (while [member turn_ready] says so).
var run_monsters := true
var turn_ready: Callable = func() -> bool: return true
## Seconds a turn must stand before it is played (the DM may be stepping through the order).
var turn_delay := 1.0
## The table's undo (null in tests without one): its steps are followed, the brain hears what the DM took back.
var history_steps: TableHistory = null:
	set(h):
		if history_steps != null:
			history_steps.step_undone.disconnect(_on_step.bind(true))
			history_steps.step_redone.disconnect(_on_step.bind(false))
		history_steps = h
		if h != null:
			h.step_undone.connect(_on_step.bind(true))
			h.step_redone.connect(_on_step.bind(false))
## Returns DmPrompt.build()'s campaign dictionary ({} = no campaign).
var campaign_provider: Callable = func() -> Dictionary: return {}

## [{kind: &"dm" | &"say" | &"note" | &"action" | &"roll" | &"heard" | &"error", text, status?: pending | done | rejected | failed | undone}]
var entries: Array[Dictionary] = []
## The brain's actions waiting for the DM: [{key, name, args, entry}]
var pending: Array[Dictionary] = []
var busy := false
var history: Array = []

var _undo: Array[Dictionary] = []
var _next_key := 1
var _stop := false
## What the DM took back while the brain was busy; told after its answer.
var _undone_waiting := PackedStringArray()
## The brain used narrate in the answer being made (_think): its free text after that is a note for the DM.
var _narrated := false
## Results from the phones that came while the brain was busy.
var _rolls_waiting := PackedStringArray()
## The turn ("round:id") the brain was told about or has played.
var _turn_told := ""
signal _decided


func send(text: String) -> void:
	text = text.strip_edges()
	if text == "" or busy:
		return
	_add(&"dm", text)
	history.append({"role": "user", "parts": [{"text": text}]})
	await _think()


## What was said at the table (transcribed speech of the DM and the players).
func send_heard(text: String) -> void:
	text = text.strip_edges()
	if text == "" or busy:
		return
	_add(&"heard", text)
	history.append({"role": "user", "parts": [{"text": "(Said at the table) " + text}]})
	await _think()


## The players' rolls from their phones go to the brain (after its current turn when it is busy).
func _on_rolls_in(lines: PackedStringArray) -> void:
	for l in lines:
		_add(&"roll", l)
	_rolls_waiting.append_array(lines)
	if not busy:
		await _send_rolls()


func _send_rolls() -> void:
	if _rolls_waiting.is_empty():
		return
	var text := "(Rolls from the phones: %s)" % "; ".join(_rolls_waiting)
	_rolls_waiting = PackedStringArray()
	history.append({"role": "user", "parts": [{"text": text}]})
	await _think()


func _watch_turns(on: bool) -> void:
	if tools == null or tools.enc == null:
		return
	var ini := tools.enc.initiative
	for pair: Array in [[ini.turn_changed, _on_turn_changed], [ini.order_changed, _check_turn_soon]]:
		var sig: Signal = pair[0]
		if on and not sig.is_connected(pair[1]):
			sig.connect(pair[1])
		elif not on and sig.is_connected(pair[1]):
			sig.disconnect(pair[1])


func _on_turn_changed(c: CreatureState, round_num: int) -> void:
	if tools.enc.restoring: # the DM went back to this turn: theirs to play or to hand over
		_turn_told = _turn_key()
		return
	if c == null or _turn_told != "%d:%s" % [round_num, c.id]:
		_turn_told = ""
	_check_turn_soon()


func _check_turn_soon() -> void:
	if not is_inside_tree() or _turn_key() == "" or _turn_key() == _turn_told:
		return
	await get_tree().create_timer(turn_delay).timeout
	await check_turn()


## The turn of a creature the players do not run, "" on any other turn and until every player has an initiative.
func _turn_key() -> String:
	if tools == null or tools.enc == null:
		return ""
	var ini := tools.enc.initiative
	var c := ini.get_active()
	if c == null or c.is_player or c.is_dead() or not ini.get_pending_players().is_empty():
		return ""
	return "%d:%s" % [ini.round_number, c.id]


## Has the brain play the monster whose turn it is, once per turn; a busy brain gets to it when it is done.
func check_turn() -> void:
	var key := _turn_key()
	if key == "" or key == _turn_told or busy or not run_monsters or brain == null or not bool(turn_ready.call()):
		return
	_turn_told = key
	var c := tools.enc.initiative.get_active()
	_add(&"note", "%s's turn" % c.name)
	history.append({"role": "user", "parts": [{"text": TURN_TEXT % [c.name, c.id, tools.enc.initiative.round_number]}]})
	await _think()


## The brain sees the table again and continues (after the DM changed something themselves).
func nudge() -> void:
	if not busy:
		history.append({"role": "user", "parts": [{"text": "(The table changed. Look at it and continue.)"}]})
		await _think()


func approve(key: int) -> void:
	_decide(key, true)


func reject(key: int) -> void:
	_decide(key, false)


func approve_all() -> void:
	for p in pending.duplicate():
		_decide(int(p["key"]), true)


func can_undo() -> bool:
	return _undo.any(func(u: Dictionary) -> bool: return u["entry"]["status"] != "undone")


## Takes back the brain's last approved change of a creature or of the cover.
func undo_last() -> void:
	while not _undo.is_empty() and _undo.back()["entry"]["status"] == "undone":
		_undo.pop_back()
	if _undo.is_empty():
		return
	var u: Dictionary = _undo.pop_back()
	if history_steps != null and int(u["step"]) > 0 and history_steps.last_id() == int(u["step"]):
		_undo.append(u)
		history_steps.undo() # _on_step does the rest
		return
	(u["undo"] as Callable).call()
	_mark_undone(u["entry"], true)


func _mark_undone(entry: Dictionary, undone: bool) -> void:
	entry["status"] = "undone" if undone else "done"
	var text := "(The DM %s: %s)" % ["undid" if undone else "did again", entry["text"]]
	if busy: # never between the brain's action and its result
		_undone_waiting.append(text)
	else:
		history.append({"role": "user", "parts": [{"text": text}]})
	changed.emit()


## The table's own undo or redo reached an action of the brain.
func _on_step(id: int, undone: bool) -> void:
	for i in range(_undo.size() - 1, -1, -1):
		var u := _undo[i]
		if int(u["step"]) == id and undone != (u["entry"]["status"] == "undone"):
			_mark_undone(u["entry"], undone)


func stop() -> void:
	_stop = true
	_turn_told = _turn_key() # a stopped turn is the DM's
	if brain != null and brain.has_method("cancel"):
		brain.call("cancel")
	for p in pending.duplicate():
		_decide(int(p["key"]), false)


func clear() -> void:
	stop()
	_rolls_waiting = PackedStringArray()
	if tools != null:
		tools.awaiting.clear()
	history.clear()
	_undone_waiting.clear()
	entries.clear()
	_undo.clear()
	changed.emit()


func _think() -> void:
	if brain == null:
		_add(&"error", "No brain set up.")
		return
	busy = true
	_stop = false
	changed.emit()
	var start := history.size()
	_narrated = false
	for _step in MAX_STEPS:
		_trim_history()
		var system := DmPrompt.build(language, campaign_provider.call(), tools.snapshot() if tools.enc != null else {},
			tools.party() if tools.enc != null else [])
		var r: Dictionary = await brain.call("chat", system, history, DmTools.declarations())
		if _stop:
			break
		if not r.get("ok", false):
			_add(&"error", str(r.get("error", "The brain did not answer.")))
			# A refused request must not stay in the conversation: the next message starts from before this turn.
			history.resize(start)
			break
		history.append(r["content"])
		_show_text(str(r.get("text", "")))
		var calls: Array = r.get("calls", [])
		if calls.is_empty():
			break
		# Gemini wants an answer to every call of the turn, also to the ones a stop cut off.
		var responses := []
		for call: Dictionary in calls:
			var answer: Dictionary = {"cancelled": true, "by": "the DM"} if _stop else await _act(call)
			var fr := {"name": call["name"], "response": answer}
			if call.has("id"):
				fr["id"] = call["id"]
			responses.append({"functionResponse": fr})
		history.append({"role": "user", "parts": responses})
		if _stop:
			break
	busy = false
	if not _undone_waiting.is_empty():
		history.append({"role": "user", "parts": [{"text": "\n".join(_undone_waiting)}]})
		_undone_waiting.clear()
	changed.emit()
	if _stop:
		return
	if not _rolls_waiting.is_empty():
		await _send_rolls()
	else:
		await check_turn()


func _act(call: Dictionary) -> Dictionary:
	var tool_name := str(call["name"])
	var args: Dictionary = call["args"]
	var line := tools.describe(tool_name, args) if tools.enc != null else tool_name
	if tool_name in TURN_TOOLS:
		_turn_told = _turn_key()
	if DmTools.is_read(tool_name) or (auto_safe and DmTools.is_safe(tool_name)):
		return _run(tool_name, args, _add(&"action", line, "done") if not DmTools.is_read(tool_name) else {})
	var entry := _add(&"action", line, "pending")
	var p := {"key": _next_key, "name": tool_name, "args": args, "entry": entry, "approved": null}
	_next_key += 1
	pending.append(p)
	changed.emit()
	while p["approved"] == null:
		await _decided
	if not p["approved"]:
		entry["status"] = "rejected"
		changed.emit()
		return {"rejected": true, "by": "the DM"}
	return _run(tool_name, args, entry)


func _run(tool_name: String, args: Dictionary, entry: Dictionary) -> Dictionary:
	if history_steps != null:
		history_steps.settle()
	var r := tools.run(tool_name, args)
	var step := history_steps.settle() if history_steps != null else 0
	if not entry.is_empty():
		entry["status"] = "done" if r["ok"] else "failed"
		if not r["ok"]:
			entry["text"] += " — " + str(r["error"])
	if r["ok"] and tool_name == "narrate":
		_say(str(args.get("text", "")))
		_narrated = true
	if r["ok"] and (r["undo"] as Callable).is_valid():
		_undo.append({"undo": r["undo"], "entry": entry, "step": step})
	changed.emit()
	return r["result"]


func _decide(key: int, ok: bool) -> void:
	for p in pending:
		if int(p["key"]) == key:
			pending.erase(p)
			p["approved"] = ok
			_decided.emit()
			return


## Text the brain wrote itself: "DM:" lines are for the DM only, the rest is narration -- until the brain has
## narrated with the narrate action in this answer: free text after that is its commentary ("I answered the question
## and set the scene"), so it goes to the DM as a note and is never read out.
func _show_text(text: String) -> void:
	var say := PackedStringArray()
	for line in text.split("\n"):
		var l := line.strip_edges()
		if l.begins_with("DM:"):
			_add(&"note", l.trim_prefix("DM:").strip_edges())
		elif l != "" and _narrated:
			_add(&"note", l)
		elif l != "":
			say.append(l)
	if not say.is_empty():
		_say(" ".join(say))


func _say(text: String) -> void:
	_add(&"say", text)
	said.emit(text)


func _add(kind: StringName, text: String, status: String = "") -> Dictionary:
	var e := {"kind": kind, "text": text}
	if status != "":
		e["status"] = status
	entries.append(e)
	changed.emit()
	return e


## Drops the oldest turns, starting the history again at a message of the DM's (never between an action and its result).
func _trim_history() -> void:
	if history.size() <= MAX_HISTORY:
		return
	var cut := history.size() - MAX_HISTORY
	while cut < history.size():
		var c: Dictionary = history[cut]
		if c.get("role") == "user" and (c.get("parts", []) as Array).any(func(p: Variant) -> bool: return p is Dictionary and p.has("text")):
			break
		cut += 1
	history = history.slice(cut)
