class_name DiceRoller
extends RefCounted

## 5e dice expressions (superset of V1's); invalid input never rolls (see [method parse] for the grammar).

const MAX_COUNT := 100
const MAX_SIDES := 1000
const MAX_TERMS := 20
const MAX_CONSTANT := 1000000

static var _dice_re: RegEx = null
static var _const_re: RegEx = null


class RollResult:
	extends RefCounted
	var input: String = ""
	## Lower-case, whitespace removed (V1 log lines).
	var expression: String = ""
	## After adv/dis expansion, e.g. "2d20kh1+5".
	var canonical: String = ""
	var total: int = 0
	## dice: {kind, sign, count, sides, keep, keep_n, notation, rolls (roll order), kept (desc), dropped (desc),
	## subtotal}; const: {kind, sign, value, subtotal}.
	var terms: Array[Dictionary] = []
	## V1 style kept dice per term, e.g. "[5, 1] [4]".
	var details: String = ""
	## e.g. "2d20kh1 [17] (dropped 4) + 5".
	var breakdown: String = ""
	## Natural 20 / 1 when exactly one d20 is kept in the whole roll.
	var is_crit: bool = false
	var is_fumble: bool = false
	## Non-empty for invalid input (nothing was rolled).
	var error: String = ""
	var rolls: Array[int] = []
	var kept: Array[int] = []
	## Sum of the constants.
	var modifier: int = 0
	## V1: kept dice per dice term, descending.
	var individual_rolls: Array = []
	var roller: String = ""
	var timestamp: float = 0.0

	func ok() -> bool:
		return error == ""

	## V1 DiceResult fields plus V2 extras.
	func to_dict() -> Dictionary:
		return {
			"expression": input, "individual_rolls": individual_rolls.duplicate(true), "total": total,
			"timestamp": Time.get_datetime_string_from_unix_time(int(timestamp), false) + "+00:00",
			"roller": roller, "canonical": canonical, "details": details, "breakdown": breakdown,
			"is_crit": is_crit, "is_fumble": is_fumble, "error": error,
		}


## [param rng] makes rolls deterministic (tests).
static func roll(expr: String, rng: RandomNumberGenerator = null, roller: String = "") -> RollResult:
	var res := RollResult.new()
	res.input = expr
	res.roller = roller
	res.timestamp = Time.get_unix_time_from_system()
	var parsed := parse(expr)
	res.expression = parsed["expression"]
	if not parsed["ok"]:
		res.error = parsed["error"]
		return res
	res.canonical = parsed["canonical"]
	var detail_parts := PackedStringArray()
	var d20_kept: Array[int] = []
	for t: Dictionary in parsed["terms"]:
		var term := t.duplicate(true)
		var sgn: int = term["sign"]
		if term["kind"] == "const":
			term["subtotal"] = sgn * int(term["value"])
			res.modifier += term["subtotal"]
		else:
			var count: int = term["count"]
			var sides: int = term["sides"]
			var rolled: Array[int] = []
			for i in count:
				rolled.append(rng.randi_range(1, sides) if rng != null else randi_range(1, sides))
			var sorted_desc := rolled.duplicate()
			sorted_desc.sort()
			sorted_desc.reverse()
			var n_keep := _kept_count(term["keep"], term["keep_n"], count)
			var kept_dice: Array[int] = []
			var dropped: Array[int] = []
			var keep_low: bool = term["keep"] in ["kl", "dh"]
			for i in count:
				var in_keep := (i >= count - n_keep) if keep_low else (i < n_keep)
				if in_keep:
					kept_dice.append(sorted_desc[i])
				else:
					dropped.append(sorted_desc[i])
			var sum := 0
			for v in kept_dice:
				sum += v
			term["rolls"] = rolled
			term["kept"] = kept_dice
			term["dropped"] = dropped
			term["subtotal"] = sgn * sum
			res.rolls.append_array(rolled)
			res.kept.append_array(kept_dice)
			res.individual_rolls.append(kept_dice.duplicate())
			detail_parts.append("[%s]" % ", ".join(kept_dice.map(func(v: int) -> String: return str(v))))
			if sides == 20 and sgn > 0:
				d20_kept.append_array(kept_dice)
		res.total += int(term["subtotal"])
		res.terms.append(term)
	res.details = " ".join(detail_parts)
	res.breakdown = _breakdown(res.terms)
	if d20_kept.size() == 1:
		res.is_crit = d20_kept[0] == 20
		res.is_fumble = d20_kept[0] == 1
	return res


## Validates without rolling: [sign] term (sign term)*, term = INT | [COUNT]d(SIDES|%)[kh|kl|dh|dl N][adv|dis].
## adv/dis on a dice term doubles that term keeping the highest/lowest; trailing after a constant or a final
## plain 1d20 (1d20+5adv) it applies to every plain 1d20 term.
static func parse(expr: String) -> Dictionary:
	_ensure_regex()
	var norm := _normalize(expr)
	var out := {"ok": false, "error": "", "expression": norm, "canonical": "", "terms": []}
	if norm == "":
		out["error"] = "Empty dice expression"
		return out
	# Signed tokens like V1's re.split(r"(?=[+-])", "+" + expr).
	var src := norm if norm.begins_with("+") or norm.begins_with("-") else "+" + norm
	var tokens := PackedStringArray()
	var start := 0
	for i in range(1, src.length() + 1):
		if i == src.length() or src[i] == "+" or src[i] == "-":
			tokens.append(src.substr(start, i - start))
			start = i
	if tokens.size() > MAX_TERMS:
		out["error"] = "Too many terms (max %d) in expression '%s'" % [MAX_TERMS, expr]
		return out
	var terms: Array[Dictionary] = []
	var trailing := ""
	for ti in tokens.size():
		var tok := tokens[ti]
		var sgn := -1 if tok.begins_with("-") else 1
		var body := tok.substr(1)
		var is_last := ti == tokens.size() - 1
		if body == "":
			out["error"] = "Expected a term after '%s' in expression '%s'" % [tok, expr]
			return out
		var m := _dice_re.search(body)
		if m != null:
			var count_str := m.get_string(1)
			var count := 1 if count_str == "" else _safe_int(count_str)
			var sides_str := m.get_string(2)
			var sides := 100 if sides_str == "%" else _safe_int(sides_str)
			var keep := m.get_string(3)
			var keep_n := _safe_int(m.get_string(4)) if keep != "" else 0
			var adv := m.get_string(5)
			if count < 1 or count > MAX_COUNT:
				out["error"] = "Dice count must be 1-%d (got '%s') in expression '%s'" % [MAX_COUNT, count_str, expr]
				return out
			if sides < 1 or sides > MAX_SIDES:
				out["error"] = "Dice sides must be 1-%d (got '%s') in expression '%s'" % [MAX_SIDES, sides_str, expr]
				return out
			if keep != "" and adv != "":
				out["error"] = "Cannot combine '%s' with '%s' in '%s'" % [keep, adv, body]
				return out
			if keep in ["kh", "kl"] and keep_n < 1:
				out["error"] = "Keep count must be at least 1 in '%s'" % body
				return out
			if keep in ["dh", "dl"] and keep_n >= count:
				out["error"] = "'%s' drops every die" % body
				return out
			var term := {"kind": "dice", "sign": sgn, "count": count, "sides": sides,
				"keep": keep, "keep_n": keep_n}
			if adv != "":
				if is_last and _is_plain_d20(term):
					trailing = adv
				else:
					_apply_adv(term, adv)
			terms.append(term)
			continue
		m = _const_re.search(body)
		if m != null:
			var digits := m.get_string(1)
			if digits.length() > 7 or _safe_int(digits) > MAX_CONSTANT:
				out["error"] = "Constant too large in expression '%s'" % expr
				return out
			if m.get_string(2) != "":
				if not is_last:
					out["error"] = "Unrecognised token '%s' in expression '%s'" % [body, expr]
					return out
				trailing = m.get_string(2)
			terms.append({"kind": "const", "sign": sgn, "value": _safe_int(digits)})
			continue
		out["error"] = "Unrecognised token '%s' in expression '%s'" % [body, expr]
		return out
	if trailing != "":
		var plain_d20 := false
		for t in terms:
			if _is_plain_d20(t):
				plain_d20 = true
		if plain_d20:
			for t in terms:
				if _is_plain_d20(t):
					_apply_adv(t, trailing)
		else:
			out["error"] = "'%s' needs a d20 term in expression '%s'" % [trailing, expr]
			return out
	var canon := ""
	for i in terms.size():
		var t := terms[i]
		t["notation"] = _notation(t) if t["kind"] == "dice" else str(t["value"])
		if i > 0 or int(t["sign"]) < 0:
			canon += "+" if int(t["sign"]) > 0 else "-"
		canon += t["notation"]
	out["ok"] = true
	out["canonical"] = canon
	out["terms"] = terms
	return out


static func is_valid(expr: String) -> bool:
	return parse(expr)["ok"]


## The whole-roll adv/dis toggle: every plain 1d20 becomes 2d20kh1 / 2d20kl1 (without one, the last
## plain dice term is doubled). Invalid input or mode returns [param expr] unchanged.
static func with_advantage(expr: String, mode: String) -> String:
	var m := mode.strip_edges().to_lower()
	if m != "adv" and m != "dis":
		return expr
	var p := parse(expr)
	if not p["ok"]:
		return expr
	var terms: Array[Dictionary] = p["terms"]
	var hit := false
	for t in terms:
		if _is_plain_d20(t):
			_apply_adv(t, m)
			hit = true
	if not hit:
		for i in range(terms.size() - 1, -1, -1):
			if terms[i]["kind"] == "dice" and terms[i]["keep"] == "":
				_apply_adv(terms[i], m)
				break
	var canon := ""
	for i in terms.size():
		var t := terms[i]
		var notation: String = _notation(t) if t["kind"] == "dice" else str(t["value"])
		if i > 0 or int(t["sign"]) < 0:
			canon += "+" if int(t["sign"]) > 0 else "-"
		canon += notation
	return canon


## (min, max) total; ZERO for invalid input.
static func bounds(expr: String) -> Vector2i:
	var p := parse(expr)
	if not p["ok"]:
		return Vector2i.ZERO
	var lo := 0
	var hi := 0
	for t: Dictionary in p["terms"]:
		var sgn: int = t["sign"]
		var tmin := 0
		var tmax := 0
		if t["kind"] == "const":
			tmin = int(t["value"])
			tmax = tmin
		else:
			var k := _kept_count(t["keep"], t["keep_n"], t["count"])
			tmin = k
			tmax = k * int(t["sides"])
		if sgn > 0:
			lo += tmin
			hi += tmax
		else:
			lo -= tmax
			hi -= tmin
	return Vector2i(lo, hi)


## 1d20 + modifier (V1 initiative roll).
static func roll_d20(modifier: int = 0, rng: RandomNumberGenerator = null, roller: String = "") -> RollResult:
	var expr := "1d20"
	if modifier > 0:
		expr += "+%d" % modifier
	elif modifier < 0:
		expr += "%d" % modifier
	return roll(expr, rng, roller)


static func _ensure_regex() -> void:
	if _dice_re == null:
		_dice_re = RegEx.new()
		_dice_re.compile("^(\\d*)d(\\d+|%)(?:(kh|kl|dh|dl)(\\d+))?(adv|dis)?$")
		_const_re = RegEx.new()
		_const_re.compile("^(\\d+)(adv|dis)?$")


static func _normalize(expr: String) -> String:
	var parts := PackedStringArray()
	for i in expr.length():
		var c := expr.unicode_at(i)
		if c > 32 and c != 0xA0 and c != 0x3000:
			parts.append(expr[i])
	return "".join(parts).to_lower()


static func _safe_int(s: String) -> int:
	if s.length() > 9:
		return 2147483647
	return s.to_int()


static func _is_plain_d20(t: Dictionary) -> bool:
	return t["kind"] == "dice" and int(t["count"]) == 1 and int(t["sides"]) == 20 and t["keep"] == ""


static func _apply_adv(t: Dictionary, adv: String) -> void:
	t["count"] = 2
	t["keep"] = "kh" if adv == "adv" else "kl"
	t["keep_n"] = 1


static func _kept_count(keep: String, keep_n: int, count: int) -> int:
	match keep:
		"kh", "kl":
			return clampi(keep_n, 0, count)
		"dh", "dl":
			return clampi(count - keep_n, 0, count)
	return count


static func _notation(t: Dictionary) -> String:
	var s := "%dd%d" % [int(t["count"]), int(t["sides"])]
	if t["keep"] != "":
		s += "%s%d" % [t["keep"], int(t["keep_n"])]
	return s


static func _breakdown(terms: Array[Dictionary]) -> String:
	var s := ""
	for i in terms.size():
		var t := terms[i]
		var neg := int(t["sign"]) < 0
		if i == 0:
			s += "-" if neg else ""
		else:
			s += " - " if neg else " + "
		if t["kind"] == "const":
			s += str(t["value"])
			continue
		var kept_str := ", ".join((t["kept"] as Array).map(func(v: int) -> String: return str(v)))
		s += "%s [%s]" % [t["notation"], kept_str]
		var dropped: Array = t["dropped"]
		if not dropped.is_empty():
			s += " (dropped %s)" % ", ".join(dropped.map(func(v: int) -> String: return str(v)))
	return s
