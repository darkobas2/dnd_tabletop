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

## Anything with chat(system, contents, tools) -> {ok, error, content, text, calls} (a coroutine) and cancel().
var brain: Object
var tools := DmTools.new():
	set(t):
		if tools != null and tools.rolls_in.is_connected(_on_rolls_in):
			tools.rolls_in.disconnect(_on_rolls_in)
		tools = t
		if tools != null:
			tools.rolls_in.connect(_on_rolls_in)
var language := "en"
var auto_safe := true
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
## The brain used narrate in the answer being made (_think): its free text after that is a note for the DM.
var _narrated := false
## Results from the phones that came while the brain was busy.
var _rolls_waiting := PackedStringArray()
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
	return not _undo.is_empty()


## Takes back the brain's last approved change of a creature or of the cover.
func undo_last() -> void:
	if _undo.is_empty():
		return
	var u: Dictionary = _undo.pop_back()
	(u["undo"] as Callable).call()
	(u["entry"] as Dictionary)["status"] = "undone"
	history.append({"role": "user", "parts": [{"text": "(The DM undid: %s)" % (u["entry"] as Dictionary)["text"]}]})
	changed.emit()


func stop() -> void:
	_stop = true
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
		var system := DmPrompt.build(language, campaign_provider.call(), tools.snapshot() if tools.enc != null else {})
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
	changed.emit()
	if not _stop and not _rolls_waiting.is_empty():
		await _send_rolls()


func _act(call: Dictionary) -> Dictionary:
	var tool_name := str(call["name"])
	var args: Dictionary = call["args"]
	var line := tools.describe(tool_name, args) if tools.enc != null else tool_name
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
	var r := tools.run(tool_name, args)
	if not entry.is_empty():
		entry["status"] = "done" if r["ok"] else "failed"
		if not r["ok"]:
			entry["text"] += " — " + str(r["error"])
	if r["ok"] and tool_name == "narrate":
		_say(str(args.get("text", "")))
		_narrated = true
	if r["ok"] and (r["undo"] as Callable).is_valid():
		_undo.append({"undo": r["undo"], "entry": entry})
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
