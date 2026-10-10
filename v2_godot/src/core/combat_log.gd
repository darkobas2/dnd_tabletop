class_name CombatLog
extends RefCounted

## Timestamped combat log (V1 model): ring buffer of 1000 entries, the last 200 persisted under "combat_log".

signal entry_added(entry: Dictionary)
signal cleared()

const MAX_ENTRIES := 1000
const PERSIST_LIMIT := 200
const TYPES: PackedStringArray = [
	"dice", "damage", "healing", "hp", "temp_hp", "condition", "death", "turn", "combat",
	"initiative", "movement", "effect", "summon", "visibility", "edit", "creature", "walls", "info", "spell",
]
## V1 EVENT_COLORS plus colors for the V2 types.
const TYPE_COLORS := {
	"combat": "#e94560", "damage": "#e74c3c", "healing": "#27ae60", "dice": "#f39c12",
	"initiative": "#9b59b6", "condition": "#3498db", "movement": "#1abc9c", "death": "#2c3e50",
	"info": "#aaaaaa", "turn": "#e94560",
	"hp": "#e67e22", "temp_hp": "#5dade2", "effect": "#ff7f50", "summon": "#d2b48c",
	"visibility": "#95a5a6", "edit": "#b39ddb", "creature": "#f5b041", "walls": "#c0392b", "spell": "#a78bfa",
}

var _entries: Array[Dictionary] = []


func add(type: String, text: String, data: Dictionary = {}) -> Dictionary:
	var entry := {
		"t": floor(Time.get_unix_time_from_system() * 1000.0 + 0.5) / 1000.0, # ms precision round-trips through JSON exactly
		"type": type if type != "" else "info",
		"text": text,
		"data": JsonCodec.to_json_safe(data),
	}
	_entries.append(entry)
	if _entries.size() > MAX_ENTRIES:
		_entries = _entries.slice(_entries.size() - MAX_ENTRIES)
	entry_added.emit(entry)
	return entry


func clear() -> void:
	_entries.clear()
	cleared.emit()


func size() -> int:
	return _entries.size()


## Oldest first; the entries themselves are shared, do not modify them.
func get_entries() -> Array[Dictionary]:
	return _entries.duplicate()


## [param type] "" or "all" = every type; the search is case-insensitive.
func filter(type: String = "", search: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var needle := search.strip_edges().to_lower()
	for e in _entries:
		if type != "" and type != "all" and e["type"] != type:
			continue
		if needle != "" and not str(e["text"]).to_lower().contains(needle):
			continue
		out.append(e)
	return out


func to_array(limit: int = PERSIST_LIMIT) -> Array:
	var start := maxi(0, _entries.size() - maxi(0, limit))
	var out := []
	for i in range(start, _entries.size()):
		out.append(_entries[i].duplicate(true))
	return out


## Silent replace (no signals); invalid items are skipped.
func from_array(arr: Array) -> void:
	_entries.clear()
	for item: Variant in arr:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var src: Dictionary = item
		var data: Variant = src.get("data", {})
		var e := {
			"t": Coerce.to_float(src.get("t"), 0.0),
			"type": Coerce.to_str(src.get("type"), "info"),
			"text": Coerce.to_str(src.get("text"), ""),
			"data": (data as Dictionary).duplicate(true) if typeof(data) == TYPE_DICTIONARY else {},
		}
		_entries.append(e)
	if _entries.size() > MAX_ENTRIES:
		_entries = _entries.slice(_entries.size() - MAX_ENTRIES)


## Local "HH:MM:SS".
static func format_time(t: float) -> String:
	var bias_min: int = Time.get_time_zone_from_system().get("bias", 0)
	var local := int(floor(t)) + bias_min * 60
	var d := Time.get_datetime_dict_from_unix_time(local)
	return "%02d:%02d:%02d" % [d["hour"], d["minute"], d["second"]]


## V1 line format: "[HH:MM:SS] [TYPE] text (details)".
static func format_entry(e: Dictionary) -> String:
	var s := "[%s] [%s] %s" % [format_time(Coerce.to_float(e.get("t"), 0.0)),
		str(e.get("type", "info")).to_upper(), str(e.get("text", ""))]
	var data: Variant = e.get("data")
	if typeof(data) == TYPE_DICTIONARY and str((data as Dictionary).get("details", "")) != "":
		s += " (%s)" % str(data["details"])
	return s


static func color_hex_of(type: String) -> String:
	return TYPE_COLORS.get(type, "#aaaaaa")


static func color_of(type: String) -> Color:
	return Color.html(color_hex_of(type))
