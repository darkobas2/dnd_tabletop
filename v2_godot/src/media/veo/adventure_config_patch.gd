class_name AdventureConfigPatch
extends RefCounted
## Byte-exact read-modify-write of an adventure config.json (V1 format): its own reader keeps ints as ints (Godot's
## parser would write 20 as 20.0) and the writer matches Python's json.dump(indent=4), so untouched keys survive
## unchanged; writes are atomic and an unparsable file is backed up and left alone.

const FILE_NAME := "config.json"
const MAX_DEPTH := 256
const DEFAULT_COLS := 20   ## V1's fallback when neither the config nor the file name gives a grid


class _Reader:
	var s := ""
	var i := 0
	var n := 0
	var err := ""
	var lex := {}   # float value -> its source text (Godot's to_float()/formatting can be 1 ulp off)


## V1: the first folder below the project root (map_library for map_library/<Category>/x.jpg, a classic encounter
## folder for its maps); outside the project the nearest "map_library" ancestor, else the map's own folder.
static func adventure_dir_for(map_path: String, project_root: String = "") -> String:
	var p := map_path.simplify_path()
	var base := project_root if project_root != "" else ProjectSettings.globalize_path("res://..").simplify_path()
	if base != "" and p.begins_with(base + "/"):
		var rel := p.substr(base.length() + 1)
		if rel.contains("/"):
			return base.path_join(rel.get_slice("/", 0))
	var d := p.get_base_dir()
	var probe := d
	while probe.length() > 1:
		if probe.get_file() == "map_library":
			return probe
		var up := probe.get_base_dir()
		if up == probe:
			break
		probe = up
	return d


## {ok, exists, data, error, text, lexemes}; ok is false for a missing file too (check exists).
static func read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "exists": false, "data": null, "error": "", "text": ""}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"ok": false, "exists": true, "data": null, "text": "",
			"error": "cannot open %s (%s)" % [path, error_string(FileAccess.get_open_error())]}
	var text := f.get_as_text()
	f.close()
	var r := parse(text)
	return {"ok": r.ok, "exists": true, "data": r.data, "error": r.error, "text": text, "lexemes": r.lexemes}


## V1's grid resolution: the adventure entry's w/h, else "<cols>x<rows>" in the file name, else DEFAULT_COLS with
## 0 rows (= derive them from the image aspect, which only a caller with the pixel size can do).
static func resolve_grid(adventure_dir: String, file_name: String) -> Vector2i:
	var e := get_map_entry(adventure_dir, file_name)
	var w := int(e.get("w", 0)) if (e.get("w") is int or e.get("w") is float) else 0
	var h := int(e.get("h", 0)) if (e.get("h") is int or e.get("h") is float) else 0
	if w > 0:
		return Vector2i(w, maxi(h, 0))
	var named := grid_from_name(file_name)
	if named.x > 0:
		return named
	return Vector2i(DEFAULT_COLS, 0)


## "Witchs Herbgarden - 32x22.jpg" -> (32, 22); ZERO when absent.
static func grid_from_name(file_name: String) -> Vector2i:
	var re := RegEx.create_from_string("(\\d+)\\s*[xX]\\s*(\\d+)")
	var m := re.search(file_name.get_basename())
	if m == null:
		return Vector2i.ZERO
	var w := int(m.get_string(1))
	var h := int(m.get_string(2))
	return Vector2i(w, h) if w > 0 and h > 0 else Vector2i.ZERO


## V1 square cells; at least 1.
static func rows_for(cols: int, px: Vector2i) -> int:
	if px.x <= 0 or px.y <= 0:
		return maxi(cols, 1)
	return maxi(1, roundi(float(px.y) / (float(px.x) / maxi(cols, 1))))


## The shape V1's launcher writes.
static func new_map_entry(cols: int, rows: int) -> Dictionary:
	return {"w": clampi(cols, 1, 200), "h": clampi(rows, 1, 200), "scale": 1.0, "scan_data": {}}


## {} when absent or unreadable.
static func get_map_entry(adventure_dir: String, file_name: String) -> Dictionary:
	var r := read(adventure_dir.path_join(FILE_NAME))
	if not r.ok or not r.data is Dictionary:
		return {}
	var maps: Variant = r.data.get("maps")
	if not maps is Dictionary:
		return {}
	var e: Variant = maps.get(file_name)
	return (e as Dictionary).duplicate(true) if e is Dictionary else {}


## Merges into maps[file_name] (creating the file or "maps" as needed): {ok, error, path}.
static func set_map_entry(adventure_dir: String, file_name: String, fields: Dictionary) -> Dictionary:
	var path := adventure_dir.path_join(FILE_NAME)
	var r := read(path)
	if r.exists and not r.ok:
		var backup := path + ".corrupt-%d" % int(Time.get_unix_time_from_system())
		var copied := DirAccess.copy_absolute(path, backup) == OK
		return {"ok": false, "path": path, "error": "%s could not be read (%s), so it was left untouched%s." % [
			path.get_file(), r.error, (" (copy saved as %s)" % backup.get_file()) if copied else ""]}
	var data: Dictionary = {}
	if r.ok:
		if not r.data is Dictionary:
			return {"ok": false, "path": path, "error": "%s is not a JSON object, so it was left untouched." % path.get_file()}
		data = r.data
	if not data.has("maps"):
		data["maps"] = {}
	if not data["maps"] is Dictionary:
		return {"ok": false, "path": path, "error": "\"maps\" in %s is not an object, so it was left untouched." % path.get_file()}
	var maps: Dictionary = data["maps"]
	var entry: Dictionary = maps[file_name] if maps.get(file_name) is Dictionary else {}
	for k in fields:
		entry[String(k)] = fields[k]
	maps[file_name] = entry
	var err := write_atomic(path, data, String(r.text).ends_with("\n"), r.get("lexemes", {}))
	if err != OK:
		return {"ok": false, "path": path, "error": "could not write %s (%s)" % [path, error_string(err)]}
	return {"ok": true, "path": path, "error": ""}


## [param lexemes] from parse(): untouched floats are written exactly as they were read.
static func write_atomic(path: String, data: Variant, trailing_newline: bool = false, lexemes: Dictionary = {}) -> Error:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(stringify(data, 4, lexemes) + ("\n" if trailing_newline else ""))
	var werr := f.get_error()
	f.close()
	if werr != OK:
		DirAccess.remove_absolute(tmp)
		return werr
	var err := DirAccess.rename_absolute(tmp, path)
	if err != OK:
		DirAccess.remove_absolute(tmp)
	return err


## Strict JSON plus Python's NaN/Infinity; integers stay int. {ok, data, error, lexemes: {float: source spelling}}.
static func parse(text: String) -> Dictionary:
	var p := _Reader.new()
	p.s = text
	p.n = text.length()
	if p.n > 0 and text.unicode_at(0) == 0xFEFF:   # BOM
		p.i = 1
	_ws(p)
	var v: Variant = _value(p, 0)
	if p.err == "":
		_ws(p)
		if p.i < p.n:
			p.err = "unexpected data after the JSON value at offset %d" % p.i
	if p.err != "":
		return {"ok": false, "data": null, "error": "invalid JSON: " + p.err, "lexemes": {}}
	return {"ok": true, "data": v, "error": "", "lexemes": p.lex}


static func _ws(p: _Reader) -> void:
	while p.i < p.n:
		var c := p.s.unicode_at(p.i)
		if c == 0x20 or c == 0x0A or c == 0x0D or c == 0x09:
			p.i += 1
		else:
			return


static func _value(p: _Reader, depth: int) -> Variant:
	if depth > MAX_DEPTH:
		p.err = "nesting deeper than %d" % MAX_DEPTH
		return null
	if p.i >= p.n:
		p.err = "unexpected end of data"
		return null
	var c := p.s.unicode_at(p.i)
	match c:
		0x7B:   # {
			return _object(p, depth)
		0x5B:   # [
			return _array(p, depth)
		0x22:   # "
			return _string(p)
	var maybe_word := c == 0x74 or c == 0x66 or c == 0x6E or c == 0x4E or c == 0x49 \
		or (c == 0x2D and p.i + 1 < p.n and p.s.unicode_at(p.i + 1) == 0x49)   # t f n N I -I
	if maybe_word:
		for lit: Array in [["true", true], ["false", false], ["null", null], ["NaN", NAN], ["Infinity", INF],
				["-Infinity", -INF]]:
			var word: String = lit[0]
			if p.s.substr(p.i, word.length()) == word:
				p.i += word.length()
				return lit[1]
		p.err = "invalid value at offset %d" % p.i
		return null
	return _number(p)


static func _object(p: _Reader, depth: int) -> Variant:
	var out := {}
	p.i += 1
	_ws(p)
	if p.i < p.n and p.s.unicode_at(p.i) == 0x7D:
		p.i += 1
		return out
	while p.err == "":
		_ws(p)
		if p.i >= p.n or p.s.unicode_at(p.i) != 0x22:
			p.err = "expected a string key at offset %d" % p.i
			return null
		var key: Variant = _string(p)
		_ws(p)
		if p.i >= p.n or p.s.unicode_at(p.i) != 0x3A:
			p.err = "expected ':' at offset %d" % p.i
			return null
		p.i += 1
		_ws(p)
		var v: Variant = _value(p, depth + 1)
		if p.err != "":
			return null
		out[key] = v
		_ws(p)
		if p.i < p.n and p.s.unicode_at(p.i) == 0x2C:
			p.i += 1
			continue
		if p.i < p.n and p.s.unicode_at(p.i) == 0x7D:
			p.i += 1
			return out
		p.err = "expected ',' or '}' at offset %d" % p.i
	return null


static func _array(p: _Reader, depth: int) -> Variant:
	var out := []
	p.i += 1
	_ws(p)
	if p.i < p.n and p.s.unicode_at(p.i) == 0x5D:
		p.i += 1
		return out
	while p.err == "":
		_ws(p)
		var v: Variant = _value(p, depth + 1)
		if p.err != "":
			return null
		out.append(v)
		_ws(p)
		if p.i < p.n and p.s.unicode_at(p.i) == 0x2C:
			p.i += 1
			continue
		if p.i < p.n and p.s.unicode_at(p.i) == 0x5D:
			p.i += 1
			return out
		p.err = "expected ',' or ']' at offset %d" % p.i
	return null


static func _string(p: _Reader) -> Variant:
	var start := p.i
	p.i += 1
	var out := ""
	while true:
		var q := p.s.find("\"", p.i)
		if q < 0:
			p.err = "unterminated string starting at offset %d" % start
			return null
		var b := p.s.find("\\", p.i)
		if b < 0 or b > q:
			out += p.s.substr(p.i, q - p.i)
			p.i = q + 1
			return out
		out += p.s.substr(p.i, b - p.i)
		if b + 1 >= p.n:
			p.err = "unterminated escape at offset %d" % b
			return null
		var e := p.s.unicode_at(b + 1)
		p.i = b + 2
		match e:
			0x22, 0x5C, 0x2F:
				out += String.chr(e)
			0x62:
				out += "\b"
			0x66:
				out += "\f"
			0x6E:
				out += "\n"
			0x72:
				out += "\r"
			0x74:
				out += "\t"
			0x75:
				var cp := _hex4(p, p.i)
				if cp < 0:
					return null
				p.i += 4
				if cp >= 0xD800 and cp <= 0xDBFF and p.s.substr(p.i, 2) == "\\u":
					var lo := _hex4(p, p.i + 2)
					if lo >= 0xDC00 and lo <= 0xDFFF:
						cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00)
						p.i += 6
				out += String.chr(cp)
			_:
				p.err = "invalid escape at offset %d" % b
				return null
	return null


static func _hex4(p: _Reader, at: int) -> int:
	var h := p.s.substr(at, 4)
	if h.length() != 4 or not h.is_valid_hex_number():
		p.err = "invalid \\u escape at offset %d" % at
		return -1
	return h.hex_to_int()


static func _number(p: _Reader) -> Variant:
	var start := p.i
	var is_float := false
	if p.i < p.n and p.s.unicode_at(p.i) == 0x2D:
		p.i += 1
	var digits_start := p.i
	while p.i < p.n:
		var c := p.s.unicode_at(p.i)
		if c >= 0x30 and c <= 0x39:
			p.i += 1
		elif c == 0x2E or c == 0x65 or c == 0x45 or ((c == 0x2B or c == 0x2D) and p.i > start and \
				(p.s.unicode_at(p.i - 1) == 0x65 or p.s.unicode_at(p.i - 1) == 0x45)):
			is_float = true
			p.i += 1
		else:
			break
	var tok := p.s.substr(start, p.i - start)
	if p.i == digits_start or not (tok.is_valid_int() or tok.is_valid_float()):
		p.err = "invalid value at offset %d" % start
		return null
	if not is_float and tok.trim_prefix("-").length() <= 18:
		return tok.to_int()
	var f := tok.to_float()
	if not p.lex.has(f):
		p.lex[f] = tok
	return f


## Python json.dumps(v, indent=4) with ensure_ascii; [param lexemes] see parse().
static func stringify(v: Variant, indent: int = 4, lexemes: Dictionary = {}) -> String:
	var out := PackedStringArray()
	_emit(v, out, 0, " ".repeat(indent), lexemes)
	return "".join(out)


static func _emit(v: Variant, out: PackedStringArray, level: int, ind: String, lex: Dictionary) -> void:
	match typeof(v):
		TYPE_NIL:
			out.append("null")
		TYPE_BOOL:
			out.append("true" if v else "false")
		TYPE_INT:
			out.append(str(v))
		TYPE_FLOAT:
			out.append(String(lex[v]) if lex.has(v) else _float_repr(v))
		TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH:
			out.append(quote(String(v)))
		TYPE_DICTIONARY:
			var d: Dictionary = v
			if d.is_empty():
				out.append("{}")
				return
			var inner := "\n" + ind.repeat(level + 1)
			out.append("{")
			var first := true
			for k in d:
				out.append(inner if first else "," + inner)
				first = false
				out.append(quote(str(k)))
				out.append(": ")
				_emit(d[k], out, level + 1, ind, lex)
			out.append("\n" + ind.repeat(level) + "}")
		TYPE_ARRAY, TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, \
				TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY:
			var a: Array = Array(v)
			if a.is_empty():
				out.append("[]")
				return
			var inner := "\n" + ind.repeat(level + 1)
			out.append("[")
			for i in a.size():
				out.append(inner if i == 0 else "," + inner)
				_emit(a[i], out, level + 1, ind, lex)
			out.append("\n" + ind.repeat(level) + "]")
		TYPE_VECTOR2, TYPE_VECTOR2I:
			_emit([v.x, v.y], out, level, ind, lex)
		_:
			out.append(quote(str(v)))


## Python's float repr ("19.0", "1e-07", NaN/Infinity as json.dumps writes them).
static func _float_repr(f: float) -> String:
	if is_nan(f):
		return "NaN"
	if is_inf(f):
		return "Infinity" if f > 0.0 else "-Infinity"
	if f == 0.0:
		return "-0.0" if 1.0 / f < 0.0 else "0.0"
	return var_to_str(f)


## Python's ensure_ascii escaping (lower-case \uXXXX, surrogate pairs above U+FFFF).
static func quote(s: String) -> String:
	var plain := true
	for i in s.length():
		var c := s.unicode_at(i)
		if c < 0x20 or c > 0x7E or c == 0x22 or c == 0x5C:
			plain = false
			break
	if plain:
		return "\"" + s + "\""
	var out := PackedStringArray(["\""])
	for i in s.length():
		var c := s.unicode_at(i)
		match c:
			0x22: out.append("\\\"")
			0x5C: out.append("\\\\")
			0x0A: out.append("\\n")
			0x0D: out.append("\\r")
			0x09: out.append("\\t")
			0x08: out.append("\\b")
			0x0C: out.append("\\f")
			_:
				if c >= 0x20 and c <= 0x7E:
					out.append(String.chr(c))
				elif c > 0xFFFF:
					var v := c - 0x10000
					out.append("\\u%04x\\u%04x" % [0xD800 + (v >> 10), 0xDC00 + (v & 0x3FF)])
				else:
					out.append("\\u%04x" % c)
	out.append("\"")
	return "".join(out)
