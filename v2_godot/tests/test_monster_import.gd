extends "res://tests/lib/assertions.gd"

## The monster importer's own tests (tools/rules_import/test_monsters.py): every shipped stat block against the one read
## from the official SRD PDFs, 30 checked by hand, the parsed attacks and saves, attribution. Needs python3, else SKIP.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	section("monster importer tests")
	var probe := []
	if OS.execute("python3", ["--version"], probe) != 0:
		skip("python3 is not available")
		check(FileAccess.file_exists("res://tools/rules_import/reference/srd-5.2.1.monsters.json"), "PDF reference is present")
		finish()
		return
	var script := ProjectSettings.globalize_path("res://tools/rules_import/test_monsters.py")
	var data := ProjectSettings.globalize_path("res://data/rules")
	var out := []
	var code := OS.execute("python3", ["-B", script, "--data", data, "-v"], out, true)
	var text := "\n".join(PackedStringArray(out))
	var ran := 0
	var current := ""
	var name_re := RegEx.create_from_string("^(test_\\w+) \\(")
	# unittest -v prints "test_x (...)" and, for documented tests, the result on the docstring's line.
	var result_re := RegEx.create_from_string("\\.\\.\\. (ok|FAIL|ERROR)$")
	for line in text.split("\n"):
		var m := name_re.search(line)
		if m != null:
			current = m.get_string(1)
		var r := result_re.search(line.strip_edges())
		if r != null and current != "":
			ran += 1
			check(r.get_string(1) == "ok", current)
			current = ""
	check(ran >= 10, "%d monster importer tests ran" % ran)
	check(code == 0, "monster importer tests exit cleanly")
	if code != 0:
		print(text.right(3000))
	finish()
