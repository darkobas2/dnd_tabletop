class_name HandoutShow
extends RefCounted

## Shows handouts and read-aloud texts on the phones and the TV, to everyone or one seat, noted in the timeline.

const EVERYONE := "Everyone (phones and TV)"
## Read-aloud texts shown as handouts: "ra:<encounter id>:<index>".
const READ_ALOUD_PREFIX := PlayerHandouts.READ_ALOUD_PREFIX
## The last session's recap shown as a handout: "recap:<n>".
const RECAP_PREFIX := "recap:"


## [{label, seats}]: everyone, then each player's seat.
static func targets() -> Array[Dictionary]:
	var out: Array[Dictionary] = [{"label": EVERYONE, "seats": PackedStringArray()}]
	var pv := player_view()
	if pv == null:
		return out
	var rows: Array = pv.get("seats").list()
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	for s: Dictionary in rows:
		out.append({"label": "Only " + seat_label(s), "seats": PackedStringArray([str(s["id"])])})
	return out


static func seat_label(s: Dictionary) -> String:
	var who := str(s.get("name", ""))
	var player := str(s.get("player_label", ""))
	return "%s (%s)" % [who, player] if player != "" and player != who else who


## "everyone" or the players' names.
static func audience_text(seats: PackedStringArray) -> String:
	if seats.is_empty():
		return "everyone"
	var pv := player_view()
	var names := PackedStringArray()
	for id in seats:
		var s: Dictionary = pv.get("seats").get_seat(id) if pv != null else {}
		names.append(seat_label(s) if not s.is_empty() else id)
	return ", ".join(names)


## Shows handout [param h] of the campaign at [param dir] to [param seats] (empty = everyone); the showing ({} when
## there is nothing to show or the player view is not there).
static func show(dir: String, h: Dictionary, seats: PackedStringArray = PackedStringArray()) -> Dictionary:
	var pv := player_view()
	var file := CampaignHandouts.image_path(dir, h) if dir != "" else ""
	if pv == null or (file == "" and Coerce.to_str(h.get("text"), "").strip_edges() == ""):
		return {}
	var s: Dictionary = pv.get("handouts").show(h, file, seats, dir)
	var spoken := Coerce.to_str(h.get("id"), "").begins_with(READ_ALOUD_PREFIX)
	CampaignTracker.note(dir, "read_aloud" if spoken else "handout", "%s \"%s\" shown to %s" % [
		"Read-aloud" if spoken else "Handout", Coerce.to_str(h.get("title"), "?"), audience_text(seats)])
	return s


## A read-aloud text of an encounter as a handout.
static func read_aloud(encounter_id: String, index: int, card: Dictionary) -> Dictionary:
	return {"id": "%s%s:%d" % [READ_ALOUD_PREFIX, encounter_id, index], "title": Coerce.to_str(card.get("title"), "Read-aloud"),
		"text": Coerce.to_str(card.get("text"), "")}


## A handout edited while it shows: the phones and the TV get the new title and text (nothing opens again).
static func refresh(dir: String, h: Dictionary) -> bool:
	var pv := player_view()
	return pv != null and bool(pv.get("handouts").update(Coerce.to_str(h.get("id"), ""), dir, h))


## Every showing (of any campaign), newest first.
static func showings() -> Array[Dictionary]:
	var pv := player_view()
	var out: Array[Dictionary] = pv.get("handouts").showing() if pv != null else ([] as Array[Dictionary])
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("order", 0)) > int(b.get("order", 0)))
	return out


## 📖 a read-aloud text, 📜 the last recap, 🖼 a picture, ✉ a text handout.
static func icon_of(s: Dictionary) -> String:
	var id := str(s.get("id", ""))
	if id.begins_with(READ_ALOUD_PREFIX):
		return "📖"
	if id.begins_with(RECAP_PREFIX):
		return "📜"
	return "🖼" if str(s.get("key", "")) != "" else "✉"


static func stop(dir: String, id: String) -> bool:
	var pv := player_view()
	return pv != null and bool(pv.get("handouts").stop_handout(id, dir))


## The showing of handout [param id]; {} when it does not show.
static func showing_of(dir: String, id: String) -> Dictionary:
	var pv := player_view()
	return pv.get("handouts").showing_of(id, dir) if pv != null else {}


## "Showing to everyone" / "Showing to Mira (Ana)" / "".
static func status_of(dir: String, id: String) -> String:
	var s := showing_of(dir, id)
	if s.is_empty():
		return ""
	return "Showing to %s" % audience_text(s["seats"])


static func server_running() -> bool:
	var pv := player_view()
	return pv != null and bool(pv.call("is_running"))


## The PlayerView autoload, looked up by path so this class compiles before the autoloads exist (test scripts).
static func player_view() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null("PlayerView") if tree != null else null
