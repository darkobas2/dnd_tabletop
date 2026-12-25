class_name PlayerRequests
extends RefCounted

## The DM's side of the phones (PlayerView.requests): what waits for a tap (sheet requests, casts and their areas,
## level-ups, phones asking for a character, photos for AI tokens), the phones' applied changes with Undo, roll requests,
## whispers and seat policies.

var hub: PlayerHub
## Messages up to this time (unix) were seen in the Requests tab.
var read_at := 0.0
## Why the last open_level_up() opened nothing.
var last_error := ""


func _init(p_hub: PlayerHub) -> void:
	hub = p_hub


## Everything waiting for the DM, oldest first: [{id, kind (proposal | claim | portrait | portrait_removal), seat, name,
## text, at}].
func waiting() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.append_array(hub.desk.waiting())
	out.append_array(hub.lobby.waiting())
	out.append_array(hub.portraits.waiting())
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["at"]) < float(b["at"]))
	return out


## Yes to a waiting item: a sheet request is applied, a phone gets its character, a photo's request card opens, a
## withdrawn consent opens the AI token's delete confirmation.
func approve(id: String, changed_to: Dictionary = {}) -> Dictionary:
	if id.begins_with("p_"):
		return hub.desk.approve(id, changed_to)
	if id.begins_with("l_"):
		return hub.lobby.allow(id)
	if id.begins_with("portrait:"):
		var d := hub.portraits.open(id.substr(9))
		return {"ok": d != null, "msg": "" if d != null else "That photo is gone."}
	if id.begins_with("unportrait:"):
		var dlg := hub.portraits.open_removal(id.substr(11))
		return {"ok": dlg != null, "msg": "" if dlg != null else "The character's AI token cannot be opened now."}
	return {"ok": false, "msg": "Unknown request."}


## No to a waiting item (a photo is deleted).
func deny(id: String) -> Dictionary:
	if id.begins_with("p_"):
		return hub.desk.deny(id)
	if id.begins_with("l_"):
		return hub.lobby.deny(id)
	if id.begins_with("portrait:"):
		return hub.portraits.reject(id.substr(9))
	if id.begins_with("unportrait:"):
		var r := hub.portraits.dismiss_removal(id.substr(11))
		if r["ok"]:
			r["msg"] = "The AI token stays for now; the consent stays withdrawn."
		return r
	return {"ok": false, "msg": "Unknown request."}


## The phones' applied changes, newest first ([param seat_id] "" = all): {uid, seat, name, what, text, at, status}.
func changes(seat_id: String = "") -> Array[Dictionary]:
	return hub.desk.changes(seat_id)


func undo(uid: String) -> Dictionary:
	return hub.desk.undo(uid)


## Asks the seats for a check or save ({kind, key, dc, vis: public | dm | blind, show_dc, note}); the request ids.
func request_roll(seat_ids: PackedStringArray, spec: Dictionary) -> PackedStringArray:
	return hub.desk.request_roll(seat_ids, spec)


func cancel_roll(rid: String) -> bool:
	return hub.desk.cancel_request(rid)


func roll_requests() -> Array[Dictionary]:
	return hub.desk.requests()


func whisper(seat_id: String, text: String) -> bool:
	return hub.desk.whisper_to(seat_id, text)


## Rolls for the DM only, answers, whispers, notes and device notices, oldest first.
func messages() -> Array[Dictionary]:
	return hub.dm_messages()


func clear_messages() -> void:
	hub.clear_dm_messages()


## Messages that came after the DM last looked at them.
func unread_count() -> int:
	return hub.dm_messages().filter(func(e: Dictionary) -> bool: return float(e.get("time", 0.0)) > read_at).size()


func mark_read() -> void:
	read_at = Time.get_unix_time_from_system()


## The seat's policy (PlayerPolicy keys).
func seat_policy(seat_id: String) -> Dictionary:
	return PlayerPolicy.of(hub.seats.get_seat(seat_id))


func set_seat_policy(seat_id: String, key: String, mode: String) -> void:
	hub.seats.set_policy(seat_id, key, mode)
	hub.flush_me()


## A waiting cast's area to place anew on the table (PlayerProposals.adjust): {ok, effect, aim, msg}; the cast happens
## once it lands.
func adjust(id: String) -> Dictionary:
	return hub.desk.spells.adjust(id)


## The waiting casts' templates the DM's tables draw as ghosts (PlayerProposals.ghosts).
func ghosts() -> Array[Dictionary]:
	return hub.desk.spells.ghosts()


## A phone's level-up in the level-up wizard on its Review step (the DM may change it there); taking the level approves
## the request. Null when it cannot open (last_error).
func open_level_up(id: String) -> LevelUpDialog:
	var r: Dictionary = hub.desk.spells.review(id)
	last_error = str(r.get("msg", ""))
	if not r["ok"]:
		return null
	var d := LevelUpDialog.new()
	if not d.open_for(str(r["character_id"]), hub.sync if hub.sync != null else CharacterSync.new()):
		last_error = d.last_error
		d.queue_free()
		return null
	d.preset(str(r["class"]), str(r["subclass"]), r["hp"], r["picks"], str(r["note"]))
	var seat_id := str(r.get("seat", ""))
	d.leveled.connect(func(text: String) -> void: hub.desk.spells.taken(id, text, seat_id))
	return d


## A waiting attack for the DM's review: {creature (the attacker's id), attack (PlayerAttacks.check)}; {} when it is gone.
func attack_of(id: String) -> Dictionary:
	var e: Dictionary = hub.desk.find(id)
	if e.is_empty() or (e["a"] as Dictionary).get("t") != "attack":
		return {}
	return {"creature": str(e["creature"]), "attack": e["a"]}


## The photo request card of a seat (null when it sent none).
func open_portrait(seat_id: String) -> PhonePortraitDialog:
	return hub.portraits.open(seat_id)


## How many items wait for the DM.
func waiting_count() -> int:
	return hub.desk.waiting().size() + hub.lobby.waiting().size() + hub.portraits.waiting().size()
