extends SceneTree

## Base for headless test scripts: one PASS/FAIL line per check, finish() quits with 1 on failure, files go to
## user://test_sandbox (never into the real map_library).

const SANDBOX := "user://test_sandbox"

var _pass: int = 0
var _fail: int = 0
var _section: String = "main"
var _failures := PackedStringArray()


func section(title: String) -> void:
	_section = title
	print("== ", title)


func check(cond: bool, what: String) -> bool:
	if cond:
		_pass += 1
		print("PASS [%s] %s" % [_section, what])
	else:
		_fail += 1
		var line := "FAIL [%s] %s" % [_section, what]
		print(line)
		_failures.append(line)
	return cond


## Checks that cannot run on this machine: a SKIP line (tests/run_tests.sh lists it), never a pass.
func skip(what: String) -> void:
	print("SKIP [%s] %s" % [_section, what])


## Deep equality with strict JSON types (int != float) unless [param loose_numbers].
func check_eq(actual: Variant, expected: Variant, what: String, loose_numbers: bool = false) -> bool:
	var diffs := deep_diff(actual, expected, "", loose_numbers)
	if diffs.is_empty():
		return check(true, what)
	return check(false, "%s: %s" % [what, "; ".join(diffs.slice(0, 5))])


## Runs a suite script (`func run(t)`, may await). Checks touching UI/tabletop classes belong in a suite: an -s
## script is compiled before the autoloads exist, so referencing classes that use `Session` there breaks them.
func run_suite(path: String) -> void:
	var script: GDScript = load(path)
	if script == null or not script.can_instantiate():
		check(false, "suite %s compiles" % path)
		return
	var suite: Object = script.new()
	await suite.call("run", self)


func finish() -> void:
	print("\n%d passed, %d failed" % [_pass, _fail])
	for f in _failures:
		print("  - " + f)
	quit(1 if _fail > 0 else 0)


## Differences between two JSON-like values; dictionary order is ignored.
func deep_diff(a: Variant, b: Variant, path: String = "", loose_numbers: bool = false) -> PackedStringArray:
	var out := PackedStringArray()
	var ta := typeof(a)
	var tb := typeof(b)
	var num := [TYPE_INT, TYPE_FLOAT]
	if loose_numbers and ta in num and tb in num:
		if float(a) != float(b):
			out.append("%s: %s != %s" % [path, str(a), str(b)])
		return out
	var arrays := [TYPE_ARRAY, TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY,
		TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY]
	if ta in arrays and tb in arrays:
		if a.size() != b.size():
			out.append("%s: size %d != %d" % [path, a.size(), b.size()])
			return out
		for i in a.size():
			out.append_array(deep_diff(a[i], b[i], "%s[%d]" % [path, i], loose_numbers))
		return out
	if ta != tb:
		out.append("%s: type %s != %s (%s vs %s)" % [path, type_string(ta), type_string(tb), str(a), str(b)])
		return out
	if ta == TYPE_DICTIONARY:
		var da: Dictionary = a
		var db: Dictionary = b
		for k: Variant in da:
			if not db.has(k):
				out.append("%s/%s: missing on the right" % [path, str(k)])
			else:
				out.append_array(deep_diff(da[k], db[k], "%s/%s" % [path, str(k)], loose_numbers))
		for k: Variant in db:
			if not da.has(k):
				out.append("%s/%s: missing on the left" % [path, str(k)])
		return out
	if a != b:
		out.append("%s: %s != %s" % [path, str(a), str(b)])
	return out


func sandbox_abs(rel: String = "") -> String:
	var base := ProjectSettings.globalize_path(SANDBOX)
	return base if rel == "" else base.path_join(rel)


func reset_sandbox() -> void:
	var base := sandbox_abs()
	if DirAccess.dir_exists_absolute(base):
		_rm_rf(base)
	DirAccess.make_dir_recursive_absolute(base)


func write_text(abs_path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var f := FileAccess.open(abs_path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func read_text(abs_path: String) -> String:
	return FileAccess.get_file_as_string(abs_path)


## Binary safe; creates the destination folder (a link there is replaced, never written through).
func copy_file(src_abs: String, dst_abs: String) -> bool:
	return SafeFiles.copy_file(src_abs, dst_abs) == OK


## A file of the real asset tree next to the project (res://../<rel>); read-only.
func asset_file(rel: String) -> String:
	return ProjectSettings.globalize_path("res://").rstrip("/").get_base_dir().path_join(rel)


func world_file(rel: String) -> String:
	return asset_file(rel)


## Frozen test data (the live configs change between sessions).
func fixture_file(rel: String) -> String:
	return ProjectSettings.globalize_path("res://tests/data/fixtures").path_join(rel)


func _rm_rf(dir: String) -> void:
	if not dir.contains("test_sandbox"):
		push_error("refusing to delete outside the test sandbox: " + dir)
		return
	SafeFiles.remove_tree(dir)
