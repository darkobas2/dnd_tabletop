class_name PlayerHandouts
extends RefCounted

## Handouts showing on the phones and the TV; a picture is served at an unguessable /handout/<key> only while it shows.

signal changed()

const PREFIX := "/handout/"
const KEY_BYTES := 16
const MAX_SHOWING := 24
## Read-aloud texts shown as handouts: "ra:<encounter id>:<index>".
const READ_ALOUD_PREFIX := "ra:"

var hub: PlayerHub = null
## Sends the state and every seat's "me" at once.
var push: Callable

## {hid, id, campaign, title, text, file, mime, key, seats (empty = everyone), at, order}
var _showing: Array[Dictionary] = []
## Grows with every showing: phones and the TV sort by it (several can start within one second).
var _order := 0


func bind(p_hub: PlayerHub, p_push: Callable) -> void:
	hub = p_hub
	push = p_push


## Shows [param h] ({id, title, text}) with its picture [param file] ("" for a text) to [param seats] (seat ids; empty =
## everyone). Shown again, a handout keeps its showing and widens its audience. Returns the showing.
func show(h: Dictionary, file: String, seats: PackedStringArray = PackedStringArray(), campaign: String = "") -> Dictionary:
	var id := Coerce.to_str(h.get("id"), "")
	var s := _find(id, campaign) if id != "" else {}
	if s.is_empty():
		s = {"hid": "s" + Crypto.new().generate_random_bytes(6).hex_encode(), "id": id, "campaign": campaign,
			"seats": PackedStringArray(seats), "key": "", "file": "", "mime": ""}
		_showing.append(s)
		while _showing.size() > MAX_SHOWING:
			_showing.remove_at(0)
	elif seats.is_empty():
		s["seats"] = PackedStringArray()
	elif not (s["seats"] as PackedStringArray).is_empty():
		var widened := PackedStringArray(s["seats"])
		for seat in seats:
			if not widened.has(seat):
				widened.append(seat)
		s["seats"] = widened
	s["title"] = Coerce.to_str(h.get("title"), "Handout").left(CampaignHandouts.MAX_TITLE)
	s["text"] = Coerce.to_str(h.get("text"), "").left(CampaignHandouts.MAX_TEXT)
	s["at"] = int(Time.get_unix_time_from_system())
	_order += 1
	s["order"] = _order
	if file != "" and FileAccess.file_exists(file):
		if s["file"] != file or s["key"] == "":
			s["key"] = _new_key()
		s["file"] = file
		s["mime"] = PlayerViewMedia.token_mime(file)
	else:
		s["file"] = ""
		s["key"] = ""
	changed.emit()
	if push.is_valid():
		push.call()
	if hub != null:
		var entry := entry_of(s)
		if seats.is_empty():
			hub.post_event("handout", entry, "")
		else:
			for seat in seats:
				hub.post_event("handout", entry, seat)
	return s.duplicate(true)


## A corrected title or text of handout [param id] reaches whoever sees it, without opening it again; false when it
## does not show.
func update(id: String, campaign: String, h: Dictionary) -> bool:
	var s := _find(id, campaign)
	if s.is_empty():
		return false
	var title := Coerce.to_str(h.get("title"), s["title"]).left(CampaignHandouts.MAX_TITLE)
	var text := Coerce.to_str(h.get("text"), s["text"]).left(CampaignHandouts.MAX_TEXT)
	if title == s["title"] and text == s["text"]:
		return true
	s["title"] = title
	s["text"] = text
	changed.emit()
	if push.is_valid():
		push.call()
	return true


## Ends a showing (its picture's address stops working at once).
func stop(hid: String) -> bool:
	for i in _showing.size():
		if _showing[i]["hid"] == hid:
			_showing.remove_at(i)
			_after_stop()
			return true
	return false


## Ends the showing of handout [param id] (of [param campaign]).
func stop_handout(id: String, campaign: String = "") -> bool:
	var s := _find(id, campaign)
	return stop(str(s["hid"])) if not s.is_empty() else false


func stop_all() -> void:
	if _showing.is_empty():
		return
	_showing.clear()
	_after_stop()


## Ends the read-aloud texts of every encounter but the one of [param map_path] (an encounter folder of campaigns/, else
## none): they belong to the table that was left. How many ended.
func end_read_aloud_elsewhere(map_path: String) -> int:
	var here := CampaignScanner.encounter_of(map_path)
	var keep := "%s%s:" % [READ_ALOUD_PREFIX, here["id"]] if not here.is_empty() else ""
	var ended := 0
	for i in range(_showing.size() - 1, -1, -1):
		var id := str(_showing[i]["id"])
		var kept: bool = keep != "" and id.begins_with(keep) and _showing[i]["campaign"] == here["dir"]
		if id.begins_with(READ_ALOUD_PREFIX) and not kept:
			_showing.remove_at(i)
			ended += 1
	if ended > 0:
		_after_stop()
	return ended


## Copies for the DM, oldest first.
func showing() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for s in _showing:
		out.append(s.duplicate(true))
	return out


## The showing of handout [param id]; {} when it is not showing.
func showing_of(id: String, campaign: String = "") -> Dictionary:
	var s := _find(id, campaign)
	return s.duplicate(true) if not s.is_empty() else {}


## What every phone and the TV see: the handouts shown to everyone, newest last.
func public_list() -> Array:
	var out := []
	for s in _showing:
		if (s["seats"] as PackedStringArray).is_empty():
			out.append(entry_of(s))
	return out


## The handouts shown to [param seat_id] alone (its "me" carries them).
func for_seat(seat_id: String) -> Array:
	var out := []
	for s in _showing:
		if (s["seats"] as PackedStringArray).has(seat_id):
			out.append(entry_of(s))
	return out


## The client's view of a showing: {hid, title, text, image?, at, order}.
static func entry_of(s: Dictionary) -> Dictionary:
	var e := {"hid": s["hid"], "title": s["title"], "text": s["text"], "at": s["at"], "order": s["order"]}
	if str(s.get("key", "")) != "":
		e["image"] = PREFIX + str(s["key"])
	return e


## The answer for /handout/<key>, or {} for another path.
func route(path: String) -> Dictionary:
	if not path.begins_with(PREFIX):
		return {}
	var key := path.substr(PREFIX.length())
	for s in _showing:
		if str(s["key"]) != "" and str(s["key"]) == key and FileAccess.file_exists(str(s["file"])):
			return {"status": 200, "mime": s["mime"], "file": s["file"], "cache": "private, max-age=600", "ranges": false}
	return {"status": 404, "mime": "text/plain; charset=utf-8", "body": "Not showing".to_utf8_buffer()}


func _find(id: String, campaign: String) -> Dictionary:
	for s in _showing:
		if s["id"] == id and s["campaign"] == campaign:
			return s
	return {}


func _after_stop() -> void:
	changed.emit()
	if push.is_valid():
		push.call()


## 128 random bits as base64url (22 characters).
static func _new_key() -> String:
	var b64 := Marshalls.raw_to_base64(Crypto.new().generate_random_bytes(KEY_BYTES))
	return b64.replace("+", "-").replace("/", "_").replace("=", "")
