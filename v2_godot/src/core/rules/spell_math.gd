class_name SpellMath
extends RefCounted

## Spell numbers from the rules data: damage and healing dice at a slot level (upcasting, cantrip tiers, the spellcasting
## modifier), the ways a character can cast a spell now, the spells it has ready, a spell's map area and its duration.

const DAMAGE_COLORS := {"fire": "#ff5a1f", "cold": "#7dd3fc", "lightning": "#60a5fa", "thunder": "#a5b4fc",
	"acid": "#a3e635", "poison": "#65a30d", "necrotic": "#7e22ce", "radiant": "#fde047", "force": "#c084fc",
	"psychic": "#f472b6", "bludgeoning": "#a8a29e", "piercing": "#d6d3d1", "slashing": "#e7e5e4"}
const SCHOOL_COLORS := {"evocation": "#fb923c", "conjuration": "#facc15", "abjuration": "#38bdf8",
	"enchantment": "#f472b6", "illusion": "#a78bfa", "necromancy": "#6d28d9", "transmutation": "#4ade80",
	"divination": "#e2e8f0"}
const READY_KINDS: PackedStringArray = ["cantrip", "known", "prepared", "always", "extra", "arcanum"]
## Spells with a save or an attack but no creature picked on the cast: walls, summons, objects, rays or bolts that
## split, and spells usually cast on willing creatures.
const NOT_TARGETED: PackedStringArray = ["wall-of-fire", "wall-of-stone", "wall-of-thorns", "wind-wall", "prismatic-wall",
	"blade-barrier", "forcecage", "flaming-sphere", "conjure-animals", "conjure-elemental", "arcane-hand", "arcane-sword",
	"faithful-hound", "guardian-of-faith", "sanctuary", "telekinesis", "heat-metal", "dream", "scorching-ray",
	"chain-lightning", "animal-messenger", "enlarge-reduce", "enlargereduce", "levitate", "polymorph", "true-polymorph",
	"plane-shift", "seeming"]
## Targeted spells whose damage comes later (a curse, a broken geas), not on the cast.
const NO_CAST_DAMAGE: PackedStringArray = ["bestow-curse", "dream", "geas"]
const _NUMBER_WORDS := {"one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
	"ten": 10, "eleven": 11, "twelve": 12, "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6,
	"seventh": 7, "eighth": 8, "ninth": 9}

static var _dice_rx: RegEx = null
static var _more_rx: RegEx = null
static var _up_to_rx: RegEx = null
static var _fail_rx: RegEx = null


## The dice of [param roll] (a spell's "rolls" entry) cast with a slot of [param slot_level]: per_slot is added for every
## level above the spell's; a cantrip adds per_tier for each tier [param char_level] reached; add_mod adds [param mod].
static func dice_at(roll: Dictionary, spell_level: int, slot_level: int, char_level: int = 1,
		tiers: Array = [5, 11, 17], mod: int = 0) -> String:
	var expr := str(roll.get("dice", "0")).strip_edges().to_lower().replace(" ", "")
	if spell_level == 0 and roll.has("per_tier"):
		expr = add_dice(expr, str(roll["per_tier"]), tier_of(char_level, tiers))
	elif roll.has("per_slot"):
		expr = add_dice(expr, str(roll["per_slot"]), maxi(0, slot_level - spell_level))
	if Coerce.to_bool(roll.get("add_mod"), false) and mod != 0:
		expr += "%+d" % mod
	return expr


## [param base] with [param per] added [param times] times: "8d6" + "1d6" x 2 = "10d6", "1d4+4" + "5" x 1 = "1d4+9".
## A [param per] that is no die or number (a formula of the source data) leaves [param base] unchanged.
static func add_dice(base: String, per: String, times: int) -> String:
	if times <= 0:
		return base
	var p := per.strip_edges().to_lower()
	var m := _dice().search(p)
	if m != null:
		var n := (m.get_string(1).to_int() if m.get_string(1) != "" else 1) * times
		var sides := m.get_string(2)
		var same := RegEx.create_from_string("(^|[+-])(\\d*)d%s(?![0-9])" % sides).search(base)
		if same != null:
			var count := (same.get_string(2).to_int() if same.get_string(2) != "" else 1) + n
			return base.substr(0, same.get_start(2)) + str(count) + base.substr(same.get_end(2))
		return "%s+%dd%s" % [base, n, sides]
	if p.is_valid_int():
		var total := p.to_int() * times
		var tail := RegEx.create_from_string("([+-])(\\d+)$").search(base)
		if tail != null and base.contains("d"):
			var v := tail.get_string(2).to_int() * (1 if tail.get_string(1) == "+" else -1) + total
			return base.substr(0, tail.get_start(1)) + ("%+d" % v if v != 0 else "")
		if base.is_valid_int():
			return str(base.to_int() + total)
		return "%s+%d" % [base, total]
	return base


## Cantrip tiers reached at [param char_level] (2014 and 2024: levels 5, 11 and 17).
static func tier_of(char_level: int, tiers: Array) -> int:
	var n := 0
	for t: Variant in tiers:
		if char_level >= Coerce.to_int(t, 99):
			n += 1
	return n


## "8d6 fire", "2d8+3 healing", "Lightning Bolt (Pre-Existing Storm): 4d10 lightning".
static func roll_label(roll: Dictionary, dice: String) -> String:
	var types: Array = roll.get("types", []) if typeof(roll.get("types")) == TYPE_ARRAY else []
	var what := " ".join(PackedStringArray(types)) if not types.is_empty() else ""
	match str(roll.get("kind", "damage")):
		"heal": what = "healing"
		"temp_hp": what = "temporary HP"
	var text := ("%s %s" % [dice, what]).strip_edges()
	var label := str(roll.get("label", ""))
	return "%s: %s" % [label, text] if label != "" else text


## Indexes of the rolls a resolve applies by default: the first that lands on every target, plus unlabelled ones of
## other damage types that land with it (Ice Storm's cold, Flame Strike's radiant). Left out: a spell attack's damage
## on a hit (Ice Knife's piercing), rolls that are no damage or healing (2014 Sleep's pool) and an area's untyped damage.
static func default_rolls(spell: Dictionary) -> Array[int]:
	var rolls: Array = spell.get("rolls", []) if typeof(spell.get("rolls")) == TYPE_ARRAY else []
	var out: Array[int] = []
	var first: Dictionary = {}
	for i in rolls.size():
		var r: Dictionary = rolls[i] if typeof(rolls[i]) == TYPE_DICTIONARY else {}
		if not applies_to_area(r, spell):
			continue
		if first.is_empty():
			first = r
			out.append(i)
			continue
		var types: Array = r.get("types", []) if typeof(r.get("types")) == TYPE_ARRAY else []
		if str(r.get("kind", "")) == str(first.get("kind", "")) and not r.has("label") and not first.has("label") \
				and not types.is_empty() and types != first.get("types", []):
			out.append(i)
	return out


## True when [param roll] is damage or healing that lands on every target of [param spell] (not an attack's hit).
static func applies_to_area(roll: Dictionary, spell: Dictionary) -> bool:
	var kind := str(roll.get("kind", ""))
	if Coerce.to_bool(roll.get("on_hit"), false) or not kind in ["damage", "heal", "temp_hp"]:
		return false
	var typed := typeof(roll.get("types")) == TYPE_ARRAY and not (roll["types"] as Array).is_empty()
	return kind != "damage" or typed or typeof(spell.get("area")) != TYPE_DICTIONARY


## The damage a target takes from [param total]: half (rounded down) on a save that halves, none on one that negates.
static func damage_after_save(total: int, saved: bool, success: String) -> int:
	if not saved:
		return total
	return floori(total / 2.0) if success == "half" else 0


## The creatures [param spell] cast with a slot of [param slot_level] is aimed at: {count, range_ft, kind: "save" |
## "attack"}; {} for a cantrip, an area, a spell from the caster (Self) or one with neither a save nor a spell attack.
## count: one, or the text's "up to three creatures", plus the higher-level text's "one additional creature for each
## slot level above N".
static func targets_of(spell: Dictionary, slot_level: int = 0) -> Dictionary:
	var lvl := Coerce.to_int(spell.get("level"), 0)
	var reach := Coerce.to_int(spell.get("range_ft"), -1)
	if lvl < 1 or typeof(spell.get("area")) == TYPE_DICTIONARY or reach <= 0 or str(spell.get("range", "")).begins_with("Self") \
			or str(spell.get("id", "")) in NOT_TARGETED:
		return {}
	var kind := ""
	if str(spell.get("attack", "")) in ["melee", "ranged"]:
		kind = "attack"
	elif typeof(spell.get("save")) == TYPE_DICTIONARY and not (spell["save"] as Dictionary).is_empty():
		kind = "save"
	else:
		return {}
	return {"count": target_count(spell, slot_level), "range_ft": reach, "kind": kind}


## How many creatures [param spell] targets at [param slot_level] (targets_of's count).
static func target_count(spell: Dictionary, slot_level: int) -> int:
	if _more_rx == null:
		_more_rx = RegEx.create_from_string("(?i)(?:one|an) additional (?:creature|humanoid|beast|target)s? for each (?:spell )?"
			+ "(?:slot )?level(?: of \\w+)? (?:above|beyond) (?:the )?(\\w+)")
		_up_to_rx = RegEx.create_from_string("(?i)\\b(?:up to (\\w+)|(\\w+) or fewer) (?:creatures|targets)\\b")
	var lvl := Coerce.to_int(spell.get("level"), 0)
	var count := 1
	var up := _up_to_rx.search(str(spell.get("text", "")))
	if up != null:
		count = maxi(1, _number_of(up.get_string(1) + up.get_string(2), 1))
	var more := _more_rx.search(str(spell.get("higher", "")))
	if more != null:
		count += maxi(0, slot_level - _number_of(more.get_string(1), lvl))
	return count


## The conditions (ConditionCatalog names) a target of [param spell] gets on a failed save, as the text says ("On a failed
## save, it has the Prone and Incapacitated conditions", "must succeed on a Wisdom saving throw or be paralyzed"). A
## choice ("blinded or deafened (your choice)") gives the first; none when the text names none plainly.
static func fail_conditions(spell: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	if typeof(spell.get("save")) != TYPE_DICTIONARY:
		return out
	if _fail_rx == null:
		_fail_rx = RegEx.create_from_string("(?i)(?:on a failed save|if (?:it|the target|the creature) fails(?: the saving throw|"
			+ " the save| its save)?,|(?:saving throw|save)(?: of \\w+)?,? or)([^.;]*)")
	var known := ConditionCatalog.names()
	for m in _fail_rx.search_all(str(spell.get("text", "")).replace("**", "")):
		var clause := m.get_string(1).to_lower()
		var choice := clause.contains("either") or clause.contains("your choice")
		for stop: String in [" until ", " for ", " while ", " unless ", " if ", " when ", " and unable", " and can't", " (",
				" as long", " instead", ":"]:
			var at := clause.find(stop)
			if at >= 0:
				clause = clause.left(at)
		var found := PackedStringArray()
		for w in RegEx.create_from_string("[a-z]+").search_all(clause):
			var cond := w.get_string().capitalize()
			if cond in known and not cond in ["Concentrating", "Dead", "Stable", "Exhaustion"] and not cond in found:
				found.append(cond)
		if choice and found.size() > 1:
			found = found.slice(0, 1)
		for cond in found:
			if not cond in out:
				out.append(cond)
	return out


## "3", "three", "1st", "fifth" -> the number; [param fallback] for anything else.
static func _number_of(word: String, fallback: int) -> int:
	var w := word.to_lower()
	var digits := w.trim_suffix("st").trim_suffix("nd").trim_suffix("rd").trim_suffix("th")
	if digits.is_valid_int():
		return digits.to_int()
	return int(_NUMBER_WORDS.get(w, fallback))


## The map area of [param spell]: {shape: MapEffect shape, radius (squares), width (squares, lines), self (it starts at the
## caster: range Self), anchored (an emanation that moves with the caster; a stationary one is placed around the caster and
## stays), size_ft, kind (the data's shape)}; {} without one. Spheres and cylinders are circles, squares are cubes, walls
## are lines with their thickness.
static func area_of(spell: Dictionary) -> Dictionary:
	var a: Dictionary = spell.get("area", {}) if typeof(spell.get("area")) == TYPE_DICTIONARY else {}
	if a.is_empty():
		return {}
	var size_ft := Coerce.to_int(a.get("size_ft"), 5)
	var squares := maxi(1, roundi(size_ft / 5.0))
	var width := maxi(1, ceili(Coerce.to_int(a.get("width_ft"), 5) / 5.0))
	var from_self := Coerce.to_int(spell.get("range_ft"), -1) == 0 or str(spell.get("range", "")).begins_with("Self")
	var out := {"radius": squares, "width": 1, "self": from_self, "anchored": false, "size_ft": size_ft,
		"kind": str(a.get("shape", ""))}
	match str(a.get("shape", "")):
		"cube", "square":
			out["shape"] = "cube"
		"cone":
			out["shape"] = "cone"
		"line", "wall":
			out["shape"] = "line"
			out["width"] = width
		"emanation":
			out["shape"] = MapEffect.EMANATION
			out["anchored"] = Coerce.to_bool(a.get("moves_with_caster"), true)
		_:
			out["shape"] = "circle"
	return out


## Template color: the first damage type's, else the school's.
static func color_of(spell: Dictionary) -> String:
	for r: Variant in (spell.get("rolls", []) if typeof(spell.get("rolls")) == TYPE_ARRAY else []):
		if typeof(r) == TYPE_DICTIONARY and typeof((r as Dictionary).get("types")) == TYPE_ARRAY:
			for t: Variant in r["types"]:
				if DAMAGE_COLORS.has(str(t)):
					return DAMAGE_COLORS[str(t)]
	return str(SCHOOL_COLORS.get(str(spell.get("school", "")), "#ff4500"))


static func animation_of(spell: Dictionary) -> String:
	var color := color_of(spell)
	if color in [DAMAGE_COLORS["fire"], DAMAGE_COLORS["lightning"], DAMAGE_COLORS["radiant"]]:
		return "flicker"
	if str(spell.get("school", "")) == "conjuration" or MapEffect.EMANATION == str(area_of(spell).get("shape", "")):
		return "swirl"
	return "pulse" if Coerce.to_bool(spell.get("concentration"), false) else ""


## Rounds the spell lasts (1 minute = 10); 0 instantaneous; -1 until dispelled or special.
static func duration_rounds(spell: Dictionary) -> int:
	var d: Variant = spell.get("duration")
	if typeof(d) != TYPE_DICTIONARY or Coerce.to_num((d as Dictionary).get("rounds")) == null:
		return -1
	return maxi(0, Coerce.to_int(d["rounds"], 0))


## How [param model]'s character can cast [param spell] now: [{kind, level, left, total, warning?}], kind "cantrip", "slot"
## (one per level from the spell's, empty ones too: casting with none left is a warning, not a block), "pact", "arcanum"
## (Mystic Arcanum, once per Long Rest, for the spells chosen for it) and "ritual" (no slot; "warning" when the character
## cannot cast it as one). left / total -1 = unlimited.
static func cast_options(model: CharacterModel, spell: Dictionary) -> Array[Dictionary]:
	var lvl := Coerce.to_int(spell.get("level"), 0)
	var out: Array[Dictionary] = []
	if lvl == 0:
		out.append({"kind": "cantrip", "level": 0, "left": -1, "total": -1})
		return out
	var st: Dictionary = model.data.get("state", {}) if typeof(model.data.get("state")) == TYPE_DICTIONARY else {}
	var used := CharacterEdits.nine(st.get("slots_used"))
	var slots := model.spell_slots()
	for i in range(lvl - 1, 9):
		if slots[i] > 0:
			out.append({"kind": "slot", "level": i + 1, "left": maxi(0, slots[i] - int(used[i])), "total": slots[i]})
	var pact := model.pact_slots()
	if int(pact["count"]) > 0 and int(pact["level"]) >= lvl:
		out.append({"kind": "pact", "level": int(pact["level"]), "total": int(pact["count"]),
			"left": maxi(0, int(pact["count"]) - Coerce.to_int(st.get("pact_used"), 0))})
	if lvl in CharacterEdits.arcanum_levels(model) and is_arcanum(model, str(spell.get("id", ""))):
		var spent: Array = st.get("arcanum_used") if typeof(st.get("arcanum_used")) == TYPE_ARRAY else []
		var gone := spent.any(func(v: Variant) -> bool: return Coerce.to_int(v, 0) == lvl)
		out.append({"kind": "arcanum", "level": lvl, "left": 0 if gone else 1, "total": 1})
	if Coerce.to_bool(spell.get("ritual"), false):
		var ritual := {"kind": "ritual", "level": lvl, "left": -1, "total": -1}
		var why := ritual_problem(model, spell)
		if why != "":
			ritual["warning"] = why
		out.append(ritual)
	return out


## True when [param spell_id] is one of the character's Mystic Arcanum spells (spells.<class>.arcanum).
static func is_arcanum(model: CharacterModel, spell_id: String) -> bool:
	var spells: Dictionary = model.data.get("spells", {}) if typeof(model.data.get("spells")) == TYPE_DICTIONARY else {}
	for cid: Variant in spells:
		var lists: Variant = spells[cid]
		if typeof(lists) == TYPE_DICTIONARY and typeof((lists as Dictionary).get("arcanum")) == TYPE_ARRAY \
				and spell_id in lists["arcanum"]:
			return true
	return false


## Why the character cannot cast [param spell] as a ritual now ("" when it can): its class needs ritual casting (2014: a
## Bard's, Cleric's, Druid's or Wizard's Ritual Casting) and the spell ready, a Wizard's in the spellbook.
static func ritual_problem(model: CharacterModel, spell: Dictionary) -> String:
	var sid := str(spell.get("id", ""))
	var any_class := false
	var ready := ready_spells(model)
	for sc in model.spellcasting():
		var how := str(Spellcasting.casting(model.db, str(sc["class"])).get("ritual", ""))
		if how == "":
			continue
		any_class = true
		for r in ready:
			if r["id"] == sid and r["class"] == sc["class"] and (how == "spellbook" or not str(r["kind"]) in ["spellbook", "ritual"]):
				return ""
	if not any_class:
		return "none of the character's classes casts rituals"
	return "only a spell the character has ready (a Wizard's: in the spellbook) can be cast as a ritual"


## "3rd-level slot (2 left)", "Pact slot, 3rd level (1 left)", "Mystic Arcanum (used)", "Ritual (no slot)", "Cantrip".
static func option_label(o: Dictionary) -> String:
	var lvl := Coerce.to_int(o.get("level"), 0)
	var left := Coerce.to_int(o.get("left"), -1)
	var count := "" if left < 0 else (" (%d left)" % left if left > 0 else " (none left)")
	match str(o.get("kind", "")):
		"cantrip": return "Cantrip"
		"slot": return "%s-level slot%s" % [ordinal(lvl), count]
		"pact": return "Pact slot, %s level%s" % [ordinal(lvl), count]
		"arcanum": return "Mystic Arcanum%s" % ("" if left > 0 else " (used)")
		"ritual": return "Ritual (no slot, 10 minutes longer)"
		"free": return "%s level" % ordinal(lvl) if lvl > 0 else "Cantrip"
	return str(o.get("kind", ""))


## The spells [param model]'s character has ready: cantrips, known or prepared spells, the subclass's always-prepared ones,
## extra ones (Magical Secrets) and Mystic Arcanum spells. [{id, class, kind}] in class then level order; a Wizard's
## spellbook spells that are not prepared come last, kind "ritual" (Ritual Casting: ready as a ritual) or "spellbook".
static func ready_spells(model: CharacterModel) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen := {}
	var spells: Dictionary = model.data.get("spells", {}) if typeof(model.data.get("spells")) == TYPE_DICTIONARY else {}
	var classes := PackedStringArray(spells.keys())
	for sc in model.spellcasting():
		if not str(sc["class"]) in classes:
			classes.append(str(sc["class"]))
	var book: Array[Dictionary] = []
	for cid in classes:
		var lists: Dictionary = spells.get(cid, {}) if typeof(spells.get(cid)) == TYPE_DICTIONARY else {}
		var picked: Array[Dictionary] = []
		for key: String in ["cantrips", "known", "prepared", "extra", "arcanum"]:
			for sid: Variant in (lists.get(key) if typeof(lists.get(key)) == TYPE_ARRAY else []):
				picked.append({"id": str(sid), "class": cid, "kind": "cantrip" if key == "cantrips" else key})
		for sid in model.always_prepared(cid):
			picked.append({"id": sid, "class": cid, "kind": "always"})
		var from_book := str(Spellcasting.casting(model.db, cid).get("ritual", "")) == "spellbook"
		for sid: Variant in (lists.get("spellbook") if typeof(lists.get("spellbook")) == TYPE_ARRAY else []):
			var ritual := from_book and Coerce.to_bool(model.db.spell(str(sid)).get("ritual"), false)
			book.append({"id": str(sid), "class": cid, "kind": "ritual" if ritual else "spellbook"})
		picked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return _level(model.db, a["id"]) < _level(model.db, b["id"]))
		for p in picked:
			if not seen.has(p["id"]):
				seen[p["id"]] = true
				out.append(p)
	for p in book:
		if not seen.has(p["id"]):
			seen[p["id"]] = true
			out.append(p)
	return out


## Every spell the character's classes may cast up to their highest spell level (their own lists, or the wider ones
## Magical Secrets opens), for casting a spell that is not marked ready (a warning, never a block).
static func list_spells(model: CharacterModel) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen := {}
	for sc in model.spellcasting():
		var cid := str(sc["class"])
		var top := maxi(int(sc["max_spell_level"]), 0)
		var lists := PackedStringArray(sc["lists"])
		if not cid in lists:
			lists.append(cid)
		for l in lists:
			for sp in model.db.spells_for_class(l, top):
				if not seen.has(sp["id"]):
					seen[sp["id"]] = true
					out.append({"id": str(sp["id"]), "class": cid, "kind": "list"})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var la := _level(model.db, a["id"])
		var lb := _level(model.db, b["id"])
		return la < lb or (la == lb and str(a["id"]) < str(b["id"])))
	return out


## The spellcasting entry (CharacterModel.spellcasting) a spell is cast with: the class whose list or picks hold it,
## else the highest-level caster.
static func casting_for(model: CharacterModel, spell_id: String, class_hint: String = "") -> Dictionary:
	var casting := model.spellcasting()
	if casting.is_empty():
		return {}
	var sp := model.db.spell(spell_id)
	var best: Dictionary = {}
	for sc in casting:
		if class_hint != "" and sc["class"] == class_hint:
			return sc
		var lists := PackedStringArray(sc["lists"])
		lists.append(str(sc["class"]))
		var on := false
		for l in lists:
			on = on or l in sp.get("classes", [])
		if on and (best.is_empty() or model.class_level(sc["class"]) > model.class_level(best["class"])):
			best = sc
	if best.is_empty():
		for sc in casting:
			if best.is_empty() or model.class_level(sc["class"]) > model.class_level(best["class"]):
				best = sc
	return best


static func ordinal(n: int) -> String:
	var suffix := "th"
	if n % 100 < 11 or n % 100 > 13:
		match n % 10:
			1: suffix = "st"
			2: suffix = "nd"
			3: suffix = "rd"
	return "%d%s" % [n, suffix]


## "Fireball (3rd-level evocation)", "Fire Bolt (evocation cantrip)".
static func level_text(spell: Dictionary) -> String:
	var lvl := Coerce.to_int(spell.get("level"), 0)
	var school := str(spell.get("school", ""))
	return "%s cantrip" % school.capitalize() if lvl == 0 else "%s-level %s" % [ordinal(lvl), school]


static func _level(db: RulesDB, spell_id: String) -> int:
	return Coerce.to_int(db.spell(spell_id).get("level"), 0)


static func _dice() -> RegEx:
	if _dice_rx == null:
		_dice_rx = RegEx.create_from_string("^(\\d*)d(\\d+)$")
	return _dice_rx


## A MapEffect for [param spell]'s area centered on [param center] (cells; emanations are placed with anchor_to), carrying
## [param info] as its "spell" details; null when the spell has no area.
static func make_effect(spell: Dictionary, info: Dictionary, center: Vector2 = Vector2.ZERO) -> MapEffect:
	var area := area_of(spell)
	if area.is_empty():
		return null
	var e := MapEffect.create(str(spell.get("name", "Spell")), str(area["shape"]), center, int(area["radius"]), color_of(spell),
		0.35, animation_of(spell))
	e.width = int(area["width"])
	e.extra[MapEffect.SPELL_KEY] = info.duplicate(true)
	return e
