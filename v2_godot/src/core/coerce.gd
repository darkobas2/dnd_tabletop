class_name Coerce
extends RefCounted

## Null-safe conversions for JSON values; every function returns [param def] instead of failing.


## Float, or null when not numeric (numeric strings accepted).
static func to_num(v: Variant) -> Variant:
	match typeof(v):
		TYPE_INT:
			return float(v)
		TYPE_FLOAT:
			var f: float = v
			if is_finite(f):
				return f
		TYPE_STRING, TYPE_STRING_NAME:
			var s := str(v).strip_edges()
			if s.is_valid_float():
				return s.to_float()
	return null


## Integer (floats are rounded, bools are 0/1).
static func to_int(v: Variant, def: int) -> int:
	if typeof(v) == TYPE_INT:
		return v
	if typeof(v) == TYPE_BOOL:
		return 1 if v else 0
	var n: Variant = to_num(v)
	if typeof(n) == TYPE_FLOAT:
		return roundi(n)
	return def


static func to_float(v: Variant, def: float) -> float:
	var n: Variant = to_num(v)
	if typeof(n) == TYPE_FLOAT:
		return n
	return def


## Bool (numbers: != 0; strings: true/false/1/0/yes/no).
static func to_bool(v: Variant, def: bool) -> bool:
	match typeof(v):
		TYPE_BOOL:
			return v
		TYPE_INT, TYPE_FLOAT:
			return v != 0
		TYPE_STRING, TYPE_STRING_NAME:
			var s := str(v).strip_edges().to_lower()
			if s in ["true", "1", "yes"]:
				return true
			if s in ["false", "0", "no", ""]:
				return false
	return def


## String (null -> def; integral floats without ".0").
static func to_str(v: Variant, def: String) -> String:
	match typeof(v):
		TYPE_NIL:
			return def
		TYPE_STRING:
			return v
		TYPE_INT:
			return str(v)
		TYPE_FLOAT:
			var f: float = v
			if f == floorf(f) and absf(f) < 1e15:
				return str(int(f))
			return str(f)
	return str(v)


## Grid cell from [x, y] (numbers), Vector2 or Vector2i.
static func to_cell(v: Variant, def: Vector2i) -> Vector2i:
	match typeof(v):
		TYPE_VECTOR2I:
			return v
		TYPE_VECTOR2:
			var vf: Vector2 = v
			return Vector2i(roundi(vf.x), roundi(vf.y))
		TYPE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, \
		TYPE_PACKED_FLOAT64_ARRAY:
			if v.size() >= 2:
				var x: Variant = to_num(v[0])
				var y: Variant = to_num(v[1])
				if typeof(x) == TYPE_FLOAT and typeof(y) == TYPE_FLOAT:
					return Vector2i(roundi(x), roundi(y))
	return def


static func deep_copy(v: Variant) -> Variant:
	if typeof(v) == TYPE_DICTIONARY or typeof(v) == TYPE_ARRAY:
		return v.duplicate(true)
	return v
