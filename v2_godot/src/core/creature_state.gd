class_name CreatureState
extends RefCounted

## One creature on the board: a lossless port of V1's CreatureState (unknown keys kept in [member extra]).

## Emitted after any mutation; the Session autosaves on it, so assign fields only through the methods below.
## [param what]: &"hp" (hp, hp_max, hp_temp, death saves), &"conditions", &"position", &"visibility",
## &"initiative", &"facing" (3D figure turned) or &"stats" (everything else).
signal changed(what: StringName)
## Kept for older callers.
signal hp_changed(new_hp: int, max_hp: int)
signal conditions_changed()
signal position_changed(new_pos: Vector2i)

## V1 key order.
const V1_KEYS: PackedStringArray = [
	"id", "name", "hp", "hp_max", "hp_temp", "ac", "speed", "conditions", "initiative",
	"initiative_modifier", "is_visible", "is_player", "size_category", "position", "token_path",
	"token_scale", "notes", "summoned_by", "summon_color", "character_sheet", "death_saves",
]
const SIZES: PackedStringArray = ["Tiny", "Small", "Medium", "Large", "Huge", "Gargantuan"]
const _FOOTPRINT_BY_SIZE := {"tiny": 1, "small": 1, "medium": 1, "large": 2, "huge": 3, "gargantuan": 4}
## V1's summon colour for launcher familiars.
const FAMILIAR_COLOR := "#d2b48c"
## The extra key of a creature on the party's side (is_ally()).
const ALLY_KEY := "ally"
## The extra key of the 3D figure's facing (FACING_KEY): degrees about the vertical axis, 0 = facing south (map
## bottom), 90 = east. Absent = 0.
const FACING_KEY := "facing_3d"

static var _crypto: Crypto = null

var id: String = ""
var name: String = "Creature"
var hp: int = 10
var hp_max: int = 10
var hp_temp: int = 0
var ac: int = 10
var speed: int = 30
var conditions: Array[String] = []
## Meaningful only when [member initiative_rolled] (V1 writes null otherwise).
var initiative: float = 0.0
var initiative_rolled: bool = false
var initiative_modifier: int = 0
var is_visible: bool = true
var is_player: bool = false
var size_category: String = "Medium"
## Top-left cell of the footprint.
var position: Vector2i = Vector2i.ZERO
var token_path: String = ""
var token_scale: float = 1.0
var notes: String = ""
var summoned_by: String = ""
var summon_color: String = ""
## V1 character sheet: null or a Dictionary, passed through untouched.
var character_sheet: Variant = null
var death_saves: Dictionary = {"successes": 0, "failures": 0}
## Unknown keys from the file, re-emitted on save.
var extra: Dictionary = {}


func _init() -> void:
	id = generate_uuid()


## [param p_hp_max] < 1 means "same as hp".
static func create(p_name: String, p_hp: int = 10, p_hp_max: int = -1) -> CreatureState:
	var c := CreatureState.new()
	c.name = p_name
	c.hp_max = maxi(1, p_hp_max if p_hp_max >= 1 else p_hp)
	c.hp = clampi(p_hp, 0, c.hp_max)
	return c


## Never fails: bad values fall back to V1 defaults, a missing id gets a fresh uuid.
static func from_dict(d: Dictionary) -> CreatureState:
	var c := CreatureState.new()
	var raw_id: Variant = d.get("id")
	var parsed_id := Coerce.to_str(raw_id, "")
	if parsed_id != "":
		c.id = parsed_id
	c._read_fields(d)
	for k: Variant in d:
		if not V1_KEYS.has(str(k)):
			c.extra[str(k)] = Coerce.deep_copy(d[k])
	return c


## V1 key order, then [member extra]; deep copies.
func to_dict() -> Dictionary:
	var conds := []
	conds.assign(conditions)
	var d := {}
	d["id"] = id
	d["name"] = name
	d["hp"] = hp
	d["hp_max"] = hp_max
	d["hp_temp"] = hp_temp
	d["ac"] = ac
	d["speed"] = speed
	d["conditions"] = conds
	if initiative_rolled:
		d["initiative"] = initiative
	else:
		d["initiative"] = null
	d["initiative_modifier"] = initiative_modifier
	d["is_visible"] = is_visible
	d["is_player"] = is_player
	d["size_category"] = size_category
	d["position"] = [position.x, position.y]
	d["token_path"] = token_path
	d["token_scale"] = token_scale
	d["notes"] = notes
	d["summoned_by"] = summoned_by
	d["summon_color"] = summon_color
	d["character_sheet"] = Coerce.deep_copy(character_sheet)
	d["death_saves"] = death_saves.duplicate(true)
	for k: String in extra:
		if not d.has(k):
			d[k] = Coerce.deep_copy(extra[k])
	return d


## Same id.
func duplicate_state() -> CreatureState:
	return CreatureState.from_dict(to_dict())


## Fresh id.
func clone_as_new() -> CreatureState:
	var c := CreatureState.from_dict(to_dict())
	c.id = generate_uuid()
	return c


## Squares per side. An explicit size wins; for a Medium/unknown NPC token_scale >= 2.0 infers it (V1 used 2/3 for
## Large/Huge art). Player characters stay 1x1: their 140-200 % party sizes only enlarged the picture.
func get_footprint() -> int:
	var key := size_category.strip_edges().to_lower()
	if key in ["tiny", "small", "large", "huge", "gargantuan"]:
		return _FOOTPRINT_BY_SIZE[key]
	if token_scale >= 2.0 and not is_player:
		return clampi(roundi(token_scale), 1, 4)
	return 1


func footprint_cells() -> Array[Vector2i]:
	return footprint_cells_at(position)


func footprint_cells_at(anchor: Vector2i) -> Array[Vector2i]:
	var n := get_footprint()
	var out: Array[Vector2i] = []
	for dy in n:
		for dx in n:
			out.append(anchor + Vector2i(dx, dy))
	return out


func is_dead() -> bool:
	return conditions.has("Dead")


func is_down() -> bool:
	return hp <= 0 or is_dead()


## A PC at 0 HP still making death saves.
func is_dying() -> bool:
	return is_player and hp <= 0 and not is_dead() and not conditions.has("Stable")


func is_summon() -> bool:
	return summoned_by != ""


## On the party's side though no player character (a campaign encounter's "ally" key, kept in [member extra]; V1 drops
## it): never a foe, never XP.
func is_ally() -> bool:
	return not is_player and Coerce.to_bool(extra.get(ALLY_KEY), false)


func has_condition(cond: String) -> bool:
	return conditions.has(cond)


## null when not rolled (V1).
func get_initiative() -> Variant:
	if initiative_rolled:
		return initiative
	return null


## 5e: temp HP absorbs first. Reaching 0 HP: PCs fall Unconscious (Dead when the leftover >= hp_max),
## NPCs and summons die. Damage at 0 HP: a death-save failure (2 on a crit) or death at >= hp_max.
## HP damage removes Stable; 0 HP ends Concentrating, otherwise concentration_dc = max(10, amount / 2).
func apply_damage(amount: int, is_crit: bool = false) -> Dictionary:
	var r := {
		"amount": amount, "is_crit": is_crit, "absorbed": 0, "hp_damage": 0,
		"hp_before": hp, "hp": hp, "temp_before": hp_temp, "hp_temp": hp_temp, "overflow": 0,
		"dropped_to_zero": false, "died": false, "massive": false, "death_save_failures": 0,
		"concentration_dc": 0, "conditions_added": [], "conditions_removed": [],
	}
	if amount <= 0:
		return r
	var added: Array = r["conditions_added"]
	var removed: Array = r["conditions_removed"]
	var saves_before := death_saves.duplicate()
	var absorbed := mini(hp_temp, amount)
	hp_temp -= absorbed
	var remaining := amount - absorbed
	r["absorbed"] = absorbed
	var hp_before := hp
	if remaining > 0 and not is_dead():
		if hp_before > 0:
			hp = maxi(hp_before - remaining, 0)
			r["hp_damage"] = hp_before - hp
			var overflow := remaining - hp_before
			r["overflow"] = maxi(overflow, 0)
			if hp == 0:
				r["dropped_to_zero"] = true
				if not is_player:
					_die(added, removed)
				elif overflow >= hp_max:
					r["massive"] = true
					_die(added, removed)
				elif _add_cond("Unconscious"):
					added.append("Unconscious")
		else:
			if not is_player:
				_die(added, removed)
			elif remaining >= hp_max:
				r["massive"] = true
				_die(added, removed)
			else:
				var n := 2 if is_crit else 1
				r["death_save_failures"] = n
				_set_saves(_save_count("successes"), mini(_save_count("failures") + n, 3))
				if _save_count("failures") >= 3:
					_die(added, removed)
				elif _add_cond("Unconscious"):
					added.append("Unconscious")
		if not is_dead() and _remove_cond("Stable"):
			removed.append("Stable")
	if hp <= 0 or is_dead():
		if _remove_cond("Concentrating"):
			removed.append("Concentrating")
	elif has_condition("Concentrating"):
		r["concentration_dc"] = maxi(10, floori(amount / 2.0))
	r["died"] = added.has("Dead")
	r["hp"] = hp
	r["hp_temp"] = hp_temp
	_emit_hp_if(hp_before != hp or absorbed > 0 or saves_before != death_saves)
	_emit_conditions_if(not added.is_empty() or not removed.is_empty())
	return r


## Capped at hp_max (an hp above it is never lowered); Dead is never revived ({blocked: "dead"});
## from 0 HP removes Unconscious and Stable and resets the death saves.
func apply_healing(amount: int) -> Dictionary:
	var r := {"amount": amount, "healed": 0, "hp_before": hp, "hp": hp, "revived": false,
		"blocked": "", "conditions_removed": []}
	if amount <= 0:
		return r
	if is_dead():
		r["blocked"] = "dead"
		return r
	var before := hp
	if hp < hp_max:
		hp = mini(hp + amount, hp_max)
	var removed: Array = r["conditions_removed"]
	var saves_changed := false
	if before <= 0 and hp > 0:
		r["revived"] = true
		for cond in ["Unconscious", "Stable"]:
			if _remove_cond(cond):
				removed.append(cond)
		saves_changed = _set_saves(0, 0)
	r["healed"] = hp - before
	r["hp"] = hp
	_emit_hp_if(before != hp or saves_changed)
	_emit_conditions_if(not removed.is_empty())
	return r


## Clamped to 0..hp_max. Crossing to 0: PCs gain Unconscious, others Dead; rising from 0 wakes the
## creature and resets its death saves.
func set_hp(value: int) -> Dictionary:
	var before := hp
	hp = clampi(value, 0, hp_max)
	var added := []
	var removed := []
	var saves_changed := false
	if before > 0 and hp == 0 and not is_dead():
		if is_player:
			if _add_cond("Unconscious"):
				added.append("Unconscious")
			if _remove_cond("Concentrating"):
				removed.append("Concentrating")
		else:
			_die(added, removed)
	elif before <= 0 and hp > 0 and not is_dead():
		for cond in ["Unconscious", "Stable"]:
			if _remove_cond(cond):
				removed.append(cond)
		saves_changed = _set_saves(0, 0)
	_emit_hp_if(before != hp or saves_changed)
	_emit_conditions_if(not added.is_empty() or not removed.is_empty())
	return {"hp_before": before, "hp": hp, "conditions_added": added, "conditions_removed": removed}


func set_temp_hp(value: int) -> bool:
	var v := maxi(0, value)
	if v == hp_temp:
		return false
	hp_temp = v
	_emit_hp_if(true)
	return true


## 5e: temporary HP don't stack, the higher value stays.
func gain_temp_hp(value: int) -> bool:
	return set_temp_hp(maxi(hp_temp, value))


func set_hp_max(value: int) -> bool:
	var v := maxi(1, value)
	if v == hp_max:
		return false
	hp_max = v
	hp = mini(hp, hp_max)
	_emit_hp_if(true)
	return true


## Third success: Stable (stays Unconscious, saves reset per 5e). "invalid" when not dying.
func death_save_success() -> String:
	if not is_dying():
		return "invalid"
	var s := mini(_save_count("successes") + 1, 3)
	if s >= 3:
		_become_stable()
		return "stable"
	_set_saves(s, _save_count("failures"))
	_emit_hp_if(true)
	return "success"


## Third failure: Dead. "invalid" when not dying.
func death_save_failure(n: int = 1) -> String:
	if not is_dying() or n <= 0:
		return "invalid"
	var f := mini(_save_count("failures") + n, 3)
	_set_saves(_save_count("successes"), f)
	var added := []
	var removed := []
	if f >= 3:
		_die(added, removed)
	_emit_hp_if(true)
	_emit_conditions_if(not added.is_empty() or not removed.is_empty())
	return "dead" if f >= 3 else "failure"


## Medicine check / Spare the Dying.
func stabilize() -> bool:
	if not is_dying():
		return false
	_become_stable()
	return true


## 5e: 1 = two failures, 2-9 failure, 10-19 success, 20 = regain 1 HP. A [param roll] outside 1..20 rolls.
func roll_death_save(roll: int = 0, rng: RandomNumberGenerator = null) -> Dictionary:
	if not is_dying():
		return {"roll": 0, "result": "invalid"}
	var d20 := roll
	if d20 < 1 or d20 > 20:
		d20 = rng.randi_range(1, 20) if rng != null else randi_range(1, 20)
	if d20 == 20:
		set_hp(1)
		return {"roll": d20, "result": "revived"}
	if d20 >= 10:
		return {"roll": d20, "result": death_save_success()}
	return {"roll": d20, "result": death_save_failure(2 if d20 == 1 else 1)}


## Any string; the catalog only drives the UI.
func add_condition(cond: String) -> bool:
	var ok := _add_cond(cond)
	_emit_conditions_if(ok)
	return ok


func remove_condition(cond: String) -> bool:
	var ok := _remove_cond(cond)
	_emit_conditions_if(ok)
	return ok


## Returns the new state.
func toggle_condition(cond: String) -> bool:
	if has_condition(cond):
		remove_condition(cond)
		return false
	add_condition(cond)
	return true


## Returns true when the state changed.
func set_condition(cond: String, on: bool) -> bool:
	return add_condition(cond) if on else remove_condition(cond)


func move_to(cell: Vector2i) -> bool:
	if cell == position:
		return false
	position = cell
	position_changed.emit(position)
	changed.emit(&"position")
	return true


func facing() -> float:
	return Coerce.to_float(extra.get(FACING_KEY), 0.0)


## Wrapped into [0, 360); 0 removes the key.
func set_facing(degrees: float) -> bool:
	var deg := snappedf(fposmod(degrees, 360.0), 0.1)
	if is_equal_approx(deg, 360.0):
		deg = 0.0
	if is_equal_approx(deg, facing()):
		return false
	if deg == 0.0:
		extra.erase(FACING_KEY)
	else:
		extra[FACING_KEY] = deg
	changed.emit(&"facing")
	return true


## Facing toward [param dir] (cells: x east, y south).
static func facing_toward(dir: Vector2) -> float:
	return rad_to_deg(atan2(dir.x, dir.y))


func set_visible(on: bool) -> bool:
	if on == is_visible:
		return false
	is_visible = on
	changed.emit(&"visibility")
	return true


## null = not rolled; numeric strings accepted.
func set_initiative(value: Variant) -> bool:
	var num: Variant = Coerce.to_num(value)
	var rolled := typeof(num) == TYPE_FLOAT
	var v: float = num if rolled else 0.0
	if rolled == initiative_rolled and (not rolled or is_equal_approx(v, initiative)):
		return false
	initiative_rolled = rolled
	initiative = v
	changed.emit(&"initiative")
	return true


## Editor write of V1 keys, parsed like [method from_dict]; "id" is ignored, unknown keys go to
## [member extra] (null removes). Returns the keys whose value changed.
func apply_fields(fields: Dictionary) -> PackedStringArray:
	var before := to_dict()
	var hp_before := [hp, hp_max, hp_temp, death_saves.duplicate()]
	var conds_before := conditions.duplicate()
	var pos_before := position
	var vis_before := is_visible
	var init_before := [initiative_rolled, initiative]
	var known := {}
	for k: Variant in fields:
		var key := str(k)
		if key == "id":
			continue
		if V1_KEYS.has(key):
			known[key] = fields[k]
		elif fields[k] == null:
			extra.erase(key)
		else:
			extra[key] = Coerce.deep_copy(fields[k])
	_read_fields(known, true)
	var after := to_dict()
	var changed_keys := PackedStringArray()
	for k: String in after:
		if not before.has(k) or str(before[k]) != str(after[k]):
			changed_keys.append(k)
	for k: String in before:
		if not after.has(k):
			changed_keys.append(k)
	if [hp, hp_max, hp_temp, death_saves] != hp_before:
		hp_changed.emit(hp, hp_max)
		changed.emit(&"hp")
	if conditions != conds_before:
		conditions_changed.emit()
		changed.emit(&"conditions")
	if position != pos_before:
		position_changed.emit(position)
		changed.emit(&"position")
	if is_visible != vis_before:
		changed.emit(&"visibility")
	if [initiative_rolled, initiative] != init_before:
		changed.emit(&"initiative")
	for k in changed_keys:
		if not k in ["hp", "hp_max", "hp_temp", "death_saves", "conditions", "position",
				"is_visible", "initiative"]:
			changed.emit(&"stats")
			break
	return changed_keys


## uuid4 in the same textual form as Python's uuid module.
static func generate_uuid() -> String:
	if _crypto == null:
		_crypto = Crypto.new()
	var b := _crypto.generate_random_bytes(16)
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	var h := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]


## With [param only_present], absent keys keep their value.
func _read_fields(d: Dictionary, only_present: bool = false) -> void:
	if not only_present or d.has("name"):
		name = Coerce.to_str(d.get("name"), "Creature")
	if not only_present or d.has("hp_max"):
		hp_max = maxi(1, Coerce.to_int(d.get("hp_max"), 10))
	if not only_present or d.has("hp"):
		hp = maxi(0, Coerce.to_int(d.get("hp"), hp_max))
	if not only_present or d.has("hp_temp"):
		hp_temp = maxi(0, Coerce.to_int(d.get("hp_temp"), 0))
	if not only_present or d.has("ac"):
		ac = Coerce.to_int(d.get("ac"), 10)
	if not only_present or d.has("speed"):
		speed = maxi(0, Coerce.to_int(d.get("speed"), 30))
	if not only_present or d.has("conditions"):
		conditions.clear()
		var raw: Variant = d.get("conditions")
		if typeof(raw) == TYPE_ARRAY or typeof(raw) == TYPE_PACKED_STRING_ARRAY:
			for item: Variant in raw:
				if item != null:
					conditions.append(str(item))
	if not only_present or d.has("initiative"):
		var ini: Variant = d.get("initiative")
		var num: Variant = Coerce.to_num(ini)
		initiative_rolled = typeof(num) == TYPE_FLOAT
		initiative = float(num) if initiative_rolled else 0.0
	if not only_present or d.has("initiative_modifier"):
		initiative_modifier = Coerce.to_int(d.get("initiative_modifier"), 0)
	if not only_present or d.has("is_visible"):
		is_visible = Coerce.to_bool(d.get("is_visible"), true)
	if not only_present or d.has("is_player"):
		is_player = Coerce.to_bool(d.get("is_player"), false)
	if not only_present or d.has("size_category"):
		size_category = Coerce.to_str(d.get("size_category"), "Medium")
		if size_category == "":
			size_category = "Medium"
	if not only_present or d.has("position"):
		position = Coerce.to_cell(d.get("position"), Vector2i.ZERO)
	if not only_present or d.has("token_path"):
		token_path = Coerce.to_str(d.get("token_path"), "")
	if not only_present or d.has("token_scale"):
		token_scale = Coerce.to_float(d.get("token_scale"), 1.0)
		if token_scale <= 0.0:
			token_scale = 1.0
	if not only_present or d.has("notes"):
		notes = Coerce.to_str(d.get("notes"), "")
	if not only_present or d.has("summoned_by"):
		summoned_by = Coerce.to_str(d.get("summoned_by"), "")
	if not only_present or d.has("summon_color"):
		summon_color = Coerce.to_str(d.get("summon_color"), "")
	if not only_present or d.has("character_sheet"):
		character_sheet = Coerce.deep_copy(d.get("character_sheet"))
	if not only_present or d.has("death_saves"):
		death_saves = _read_death_saves(d.get("death_saves"))


static func _read_death_saves(v: Variant) -> Dictionary:
	var out := {"successes": 0, "failures": 0}
	if typeof(v) == TYPE_DICTIONARY:
		var src: Dictionary = v
		out["successes"] = clampi(Coerce.to_int(src.get("successes"), 0), 0, 3)
		out["failures"] = clampi(Coerce.to_int(src.get("failures"), 0), 0, 3)
		for k: Variant in src:
			if not str(k) in ["successes", "failures"]:
				out[str(k)] = Coerce.deep_copy(src[k])
	return out


func _save_count(key: String) -> int:
	return Coerce.to_int(death_saves.get(key), 0)


func _set_saves(successes: int, failures: int) -> bool:
	if _save_count("successes") == successes and _save_count("failures") == failures \
			and typeof(death_saves.get("successes")) == TYPE_INT \
			and typeof(death_saves.get("failures")) == TYPE_INT:
		return false
	death_saves["successes"] = successes
	death_saves["failures"] = failures
	return true


func _become_stable() -> void:
	_set_saves(0, 0)
	var added_any := _add_cond("Stable")
	if is_player and _add_cond("Unconscious"):
		added_any = true
	_emit_hp_if(true)
	_emit_conditions_if(added_any)


func _die(added: Array, removed: Array) -> void:
	if _add_cond("Dead"):
		added.append("Dead")
	for cond in ["Unconscious", "Stable", "Concentrating"]:
		if _remove_cond(cond):
			removed.append(cond)


func _add_cond(cond: String) -> bool:
	if cond == "" or conditions.has(cond):
		return false
	conditions.append(cond)
	return true


func _remove_cond(cond: String) -> bool:
	if not conditions.has(cond):
		return false
	conditions.erase(cond)
	return true


func _emit_hp_if(cond: bool) -> void:
	if cond:
		hp_changed.emit(hp, hp_max)
		changed.emit(&"hp")


func _emit_conditions_if(cond: bool) -> void:
	if cond:
		conditions_changed.emit()
		changed.emit(&"conditions")
