class_name SessionAttendance
extends RefCounted

## Who is at the table, from the players' phones (the ▶ Start ticks, a late phone marked present).

const HERE := "here"
const AWAY := "away"
## A phone seen this long ago still counts as here: a phone in a pocket closes its socket.
const RECENT_S := 2 * 3600

static var _watcher: SessionAttendance = null
## "<campaign dir>|<session n>|<character id>" of the phones already noted.
static var _noted := {}
var _queued := false


## Character id -> HERE (phone connected now or within RECENT_S), AWAY (a phone used the link, not here) or "".
static func phones(ids: PackedStringArray) -> Dictionary:
	var out := {}
	var pv := HandoutShow.player_view()
	var on := pv != null and bool(pv.call("is_running"))
	var now := Time.get_unix_time_from_system()
	for id in ids:
		out[id] = ""
		var seat: Dictionary = pv.get("seats").seat_for_character(id) if on else {}
		if seat.is_empty():
			continue
		if int(pv.get("hub").seat_status(str(seat["id"])).get("devices", 0)) > 0:
			out[id] = HERE
		elif bool(seat.get("paired", false)):
			var seen := str(seat.get("last_seen", ""))
			var t := Time.get_unix_time_from_datetime_string(seen.trim_suffix("Z")) if seen != "" else 0
			out[id] = HERE if t > 0 and now - t <= RECENT_S else AWAY
	return out


## The ticks to start with: while a party phone is here, everyone but the players whose phone is away; else everyone.
static func default_present(states: Dictionary) -> PackedStringArray:
	var any_here := states.values().has(HERE)
	var out := PackedStringArray()
	for id: String in states:
		if not any_here or states[id] != AWAY:
			out.append(id)
	return out


## The DM's ticks at the start win: the phones already here are not noted again.
static func settle(dir: String) -> void:
	var run := CampaignTracker.running(dir)
	if run.is_empty():
		return
	var states := phones(PackedStringArray(CampaignTracker.party_names(dir).keys()))
	for id: String in states:
		if states[id] == HERE:
			_noted["%s|%d|%s" % [dir, int(run["n"]), id]] = true


## From now on a party member's phone joining a running session marks them present.
static func watch() -> void:
	var pv := HandoutShow.player_view()
	if pv == null or _watcher != null:
		return
	_watcher = SessionAttendance.new()
	pv.connect("seats_changed", _watcher._queue)


## Marks the party members whose phone is connected present in each running session, once per session; the names marked.
static func note_connected() -> PackedStringArray:
	var done := PackedStringArray()
	var pv := HandoutShow.player_view()
	if pv == null or not bool(pv.call("is_running")) or not CampaignStore.is_enabled():
		return done
	var here := PackedStringArray()
	for s: Dictionary in pv.get("seats").list():
		if int(pv.get("hub").seat_status(str(s["id"])).get("devices", 0)) > 0:
			here.append(str(s["character_id"]))
	if here.is_empty():
		return done
	for c: Dictionary in CampaignScanner.campaigns():
		var dir := str(c["dir"])
		var cur := CampaignTracker.running(dir)
		var m := CampaignStore.load_campaign(dir)
		if cur.is_empty() or not m["ok"]:
			continue
		var listed: Variant = (m["data"] as Dictionary).get("party")
		var party: Array = listed if typeof(listed) == TYPE_ARRAY else []
		var present := CampaignSessions.present_of(cur)
		for id in here:
			var key := "%s|%d|%s" % [dir, int(cur["n"]), id]
			if not party.has(id) or _noted.has(key):
				continue
			_noted[key] = true
			if present.has(id):
				continue
			var who := str(CampaignTracker.party_names(dir).get(id, id))
			var err := CampaignTracker.change(dir, func(p: Dictionary) -> Dictionary: return CampaignSessions.with_present(p, id),
				"%s joined on a phone" % who, "attendance")
			if err == OK:
				done.append(who)
	return done


func _queue() -> void:
	if not _queued:
		_queued = true
		_check.call_deferred()


func _check() -> void:
	_queued = false
	note_connected()
