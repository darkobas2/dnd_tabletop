class_name JsonCodec
extends RefCounted

## Lossless JSON codec, byte-compatible with Python's json module (V1 shares the files).

const INDENT := "    "

static var _token_re: RegEx = null
static var _escape_re: RegEx = null


## {ok, data, error, line, literals}. Godot parses every number as float and V1 breaks on `61.0` where it wrote
## 61, so numbers whose source literal is an integer come back as int. `literals` = {float: source text} for
## numbers Godot's parser would not print back exactly (16-17 digit floats, integers beyond int64); pass it to
## [method stringify] so untouched values round-trip verbatim.
static func parse(text: String) -> Dictionary:
	var result := {"ok": false, "data": null, "error": "", "line": 0, "literals": {}}
	var json := JSON.new()
	var err := json.parse(text)
	if err != OK:
		result["line"] = json.get_error_line() + 1
		result["error"] = "%s (line %d)" % [json.get_error_message(), json.get_error_line() + 1]
		return result
	result["ok"] = true
	result["data"] = restore_ints(text, json.data, result["literals"])
	return result


## Re-types the numbers of parsed [param data] from the literals in [param text] (containers in place; the root
## is returned). When the alignment cannot be proven (e.g. duplicate keys) integral floats become ints instead.
static func restore_ints(text: String, data: Variant, literals: Dictionary = {}) -> Variant:
	if _token_re == null:
		_token_re = RegEx.new()
		# A string token (skipped) or a number token.
		_token_re.compile("\"(?:[^\"\\\\]++|\\\\.)*+\"|-?\\d+(?:\\.\\d+)?(?:[eE][+-]?\\d+)?")
	var tokens := PackedStringArray()
	for m: RegExMatch in _token_re.search_all(text):
		var tok := m.get_string()
		if tok.unicode_at(0) != 34: # not a '"' string token
			tokens.append(tok)
	var walker := _LiteralWalker.new(tokens)
	walker.verify(data)
	if walker.ok and walker.index == tokens.size():
		walker.index = 0
		var out: Variant = walker.apply(data)
		literals.clear()
		for k: Variant in walker.kept_literals:
			if not walker.ambiguous.has(k): # two literals parsing to the same double: neither is re-emitted
				literals[k] = walker.kept_literals[k]
		return out
	return integral_floats_to_ints(data)


## Recursive; |v| < 2^53 only.
static func integral_floats_to_ints(v: Variant) -> Variant:
	match typeof(v):
		TYPE_FLOAT:
			var f: float = v
			if is_finite(f) and f == floorf(f) and absf(f) < 9007199254740992.0:
				return int(f)
			return v
		TYPE_DICTIONARY:
			var d: Dictionary = v
			for k: Variant in d.keys():
				d[k] = integral_floats_to_ints(d[k])
			return d
		TYPE_ARRAY:
			var a: Array = v
			for i in a.size():
				a[i] = integral_floats_to_ints(a[i])
			return a
	return v


## Python `json.dumps(data, indent=4)` byte for byte (ensure_ascii, no trailing newline); [param indent] "" =
## the compact single-line form. Non-JSON Godot values are converted (see to_json_safe).
static func stringify(data: Variant, indent: String = INDENT, literals: Dictionary = {}) -> String:
	var parts := PackedStringArray()
	_emit(data, indent, 0, parts, literals)
	return "".join(parts)


## Deep copy in JSON-native types: Vector2/Vector2i -> [x, y], Color -> "#rrggbb", NaN/Inf -> null,
## objects -> str().
static func to_json_safe(v: Variant) -> Variant:
	match typeof(v):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return v
		TYPE_FLOAT:
			var f: float = v
			if is_finite(f):
				return f
			return null
		TYPE_STRING_NAME, TYPE_NODE_PATH:
			return str(v)
		TYPE_VECTOR2I:
			var vi: Vector2i = v
			return [vi.x, vi.y]
		TYPE_VECTOR2:
			var vf: Vector2 = v
			return [float(vf.x), float(vf.y)]
		TYPE_COLOR:
			var col: Color = v
			return "#" + col.to_html(false)
		TYPE_DICTIONARY:
			var src: Dictionary = v
			var out := {}
			for k: Variant in src:
				out[_key_string(k)] = to_json_safe(src[k])
			return out
		TYPE_ARRAY, TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, \
		TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY:
			var arr := []
			for e: Variant in v:
				arr.append(to_json_safe(e))
			return arr
	return str(v)


## Python `repr(float)`: shortest round-trip digits, positional for 1e-4 <= |x| < 1e16, "-0.0" keeps its sign.
static func format_float(f: float) -> String:
	if not is_finite(f):
		return "null"
	if f == 0.0:
		return "-0.0" if is_negative_zero(f) else "0.0"
	var s := JSON.stringify(f, "", false, true)
	var epos := s.find("e")
	if epos == -1:
		return s
	# Godot switches to exponent notation at 1e15; Python only at 1e16.
	var mantissa := s.substr(0, epos)
	var exponent := s.substr(epos + 1).to_int()
	if exponent < -4 or exponent >= 16:
		return s
	var negative := mantissa.begins_with("-")
	if negative:
		mantissa = mantissa.substr(1)
	var digits := mantissa.replace(".", "")
	var point := mantissa.find(".")
	if point == -1:
		point = mantissa.length()
	var new_point := point + exponent
	var out := ""
	if new_point <= 0:
		out = "0." + "0".repeat(-new_point) + digits
	elif new_point >= digits.length():
		out = digits + "0".repeat(new_point - digits.length()) + ".0"
	else:
		out = digits.substr(0, new_point) + "." + digits.substr(new_point)
	return ("-" + out) if negative else out


static func is_negative_zero(f: float) -> bool:
	if f != 0.0:
		return false
	var bytes := PackedFloat64Array([f]).to_byte_array()
	return (bytes[7] & 0x80) != 0


## Python string quoting with ensure_ascii (lower-case \uXXXX, surrogate pairs).
static func quote(s: String) -> String:
	if _escape_re == null:
		_escape_re = RegEx.new()
		_escape_re.compile("[^\\x20\\x21\\x23-\\x5b\\x5d-\\x7e]")
	if _escape_re.search(s) == null:
		return "\"" + s + "\""
	var parts := PackedStringArray(["\""])
	var run_start := 0
	for i in s.length():
		var c := s.unicode_at(i)
		if c >= 0x20 and c <= 0x7e and c != 34 and c != 92:
			continue
		if i > run_start:
			parts.append(s.substr(run_start, i - run_start))
		run_start = i + 1
		match c:
			34: parts.append("\\\"")
			92: parts.append("\\\\")
			10: parts.append("\\n")
			13: parts.append("\\r")
			9: parts.append("\\t")
			8: parts.append("\\b")
			12: parts.append("\\f")
			_:
				if c > 0xFFFF:
					var v := c - 0x10000
					parts.append("\\u%04x\\u%04x" % [0xD800 + (v >> 10), 0xDC00 + (v & 0x3FF)])
				else:
					parts.append("\\u%04x" % c)
	if run_start < s.length():
		parts.append(s.substr(run_start))
	parts.append("\"")
	return "".join(parts)


static func _key_string(k: Variant) -> String:
	match typeof(k):
		TYPE_STRING:
			return k
		TYPE_NIL:
			return "null"
		TYPE_BOOL:
			return "true" if k else "false"
		TYPE_FLOAT:
			return format_float(k)
	return str(k)


static func _emit(v: Variant, indent: String, level: int, out: PackedStringArray, literals: Dictionary = {}) -> void:
	match typeof(v):
		TYPE_NIL:
			out.append("null")
		TYPE_BOOL:
			out.append("true" if v else "false")
		TYPE_INT:
			out.append(str(v))
		TYPE_FLOAT:
			if not literals.is_empty() and literals.has(v):
				out.append(str(literals[v]))
			else:
				out.append(format_float(v))
		TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH:
			out.append(quote(str(v)))
		TYPE_DICTIONARY:
			var d: Dictionary = v
			if d.is_empty():
				out.append("{}")
				return
			var inner := "\n" + indent.repeat(level + 1) if indent != "" else ""
			var sep := "," + inner if indent != "" else ", "
			out.append("{" + inner)
			var first := true
			for k: Variant in d:
				if not first:
					out.append(sep)
				first = false
				out.append(quote(_key_string(k)))
				out.append(": ")
				_emit(d[k], indent, level + 1, out, literals)
			out.append(("\n" + indent.repeat(level) if indent != "" else "") + "}")
		TYPE_ARRAY, TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, \
		TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY:
			if v.size() == 0:
				out.append("[]")
				return
			var inner := "\n" + indent.repeat(level + 1) if indent != "" else ""
			var sep := "," + inner if indent != "" else ", "
			out.append("[" + inner)
			var first := true
			for e: Variant in v:
				if not first:
					out.append(sep)
				first = false
				_emit(e, indent, level + 1, out, literals)
			out.append(("\n" + indent.repeat(level) if indent != "" else "") + "]")
		_:
			var safe: Variant = to_json_safe(v)
			if typeof(safe) == TYPE_STRING and typeof(v) != TYPE_STRING:
				out.append(quote(safe))
			else:
				_emit(safe, indent, level, out, literals)


## Pairs every parsed float with its source literal in document order.
class _LiteralWalker:
	var literals: PackedStringArray
	var index: int = 0
	var ok: bool = true
	## {float: literal} for floats that would not print back as their source.
	var kept_literals: Dictionary = {}
	## Doubles reached from two different literals.
	var ambiguous: Dictionary = {}

	func _init(p_literals: PackedStringArray) -> void:
		literals = p_literals

	## Pass 1: prove that value #i was parsed from literal #i.
	func verify(v: Variant) -> void:
		if not ok:
			return
		match typeof(v):
			TYPE_FLOAT:
				if index >= literals.size():
					ok = false
					return
				var expected := literals[index].to_float()
				index += 1
				var f: float = v
				if f != expected and absf(f - expected) > 1e-9 * maxf(1.0, absf(expected)):
					ok = false
			TYPE_DICTIONARY:
				var d: Dictionary = v
				for k: Variant in d:
					verify(d[k])
			TYPE_ARRAY:
				for e: Variant in v:
					verify(e)

	func _remember(f: float, lit: String) -> void:
		if kept_literals.has(f) and str(kept_literals[f]) != lit:
			ambiguous[f] = true
		kept_literals[f] = lit

	## Pass 2: integer literals become ints; literals that do not print back exactly are remembered
	## (0.0 and non-finite values excluded: many literals map to them).
	func apply(v: Variant) -> Variant:
		match typeof(v):
			TYPE_FLOAT:
				var lit := literals[index]
				index += 1
				var f: float = v
				if lit.contains(".") or lit.contains("e") or lit.contains("E"):
					if f != 0.0 and is_finite(f) and JsonCodec.format_float(f) != lit:
						_remember(f, lit)
					return v
				var digits := lit.length() - (1 if lit.begins_with("-") else 0)
				if digits > 18:
					if f != 0.0 and is_finite(f):
						_remember(f, lit) # beyond int64: keep the float, write the literal back
					return v
				return lit.to_int()
			TYPE_DICTIONARY:
				var d: Dictionary = v
				for k: Variant in d.keys():
					d[k] = apply(d[k])
				return d
			TYPE_ARRAY:
				var a: Array = v
				for i in a.size():
					a[i] = apply(a[i])
				return a
		return v
