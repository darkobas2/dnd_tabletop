class_name ProgressPage
extends VBoxContainer

## A page of the progress window: reads progress.json, writes through CampaignTracker, saves typing after a pause.

signal message(text: String, kind: StringName)
## progress.json was written: the other pages re-read it.
signal changed()

const SAVE_DELAY := 0.8

var dir := ""
## progress.json's data as last read.
var progress: Dictionary = {}
## The campaign's encounters [{id, title}] (Found in, Met in).
var encounters: Array[Dictionary] = []
## The encounter open at the table ("" in the launcher): new loot and NPCs default to it.
var here := ""

var _pending: Dictionary = {}
var _timer: Timer


func _init() -> void:
	add_theme_constant_override("separation", 8)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = SAVE_DELAY
	_timer.timeout.connect(flush_pending)
	add_child(_timer, false, Node.INTERNAL_MODE_FRONT)


func _exit_tree() -> void:
	flush_pending()


## Shows the campaign at [param p_dir].
func open(p_dir: String, p_encounters: Array[Dictionary] = [], p_here: String = "") -> void:
	dir = p_dir
	encounters = p_encounters
	here = p_here
	reload()


func reload() -> void:
	progress = CampaignTracker.progress(dir)
	refresh()


## Fills the page from [member progress].
func refresh() -> void:
	pass


## Writes a change (see CampaignTracker.change); false (and a toast) when it failed.
func write(op: Callable, line: String = "", kind: String = "note", session_n: int = 0, encounter: String = "") -> bool:
	var err := CampaignTracker.change(dir, op, line, kind, session_n, encounter)
	if err != OK:
		message.emit("Not saved: %s" % (CampaignTracker.last_error if CampaignTracker.last_error != "" else error_string(err)), &"error")
		return false
	reload()
	changed.emit()
	return true


## Runs [param fn] after the typing pause (the latest one per [param key]).
func queue_save(key: String, fn: Callable) -> void:
	_pending[key] = fn
	_timer.start()


func flush_pending() -> void:
	if _timer != null:
		_timer.stop()
	var list := _pending.values()
	_pending.clear()
	for fn: Callable in list:
		fn.call()


## Forgets the typing not saved yet (its entry is going away).
func drop_pending() -> void:
	_timer.stop()
	_pending.clear()


func encounter_title(id: String) -> String:
	for e in encounters:
		if e["id"] == id:
			return str(e["title"])
	return id


static func button(parent: Control, text: String, tip: String, action: Callable, variation: StringName = &"") -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	if variation != &"":
		b.theme_type_variation = variation
	b.pressed.connect(action)
	parent.add_child(b)
	return b


static func make_tree(columns: PackedStringArray, expand_first: bool = true) -> Tree:
	var t := Tree.new()
	t.columns = columns.size()
	t.hide_root = true
	t.select_mode = Tree.SELECT_ROW
	t.column_titles_visible = true
	t.size_flags_vertical = Control.SIZE_EXPAND_FILL
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in columns.size():
		t.set_column_title(i, columns[i])
		t.set_column_expand(i, i == 0 and expand_first)
		t.set_column_clip_content(i, true)
	return t


static func line_edit(placeholder: String, width: float = 0.0) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	if width > 0.0:
		e.custom_minimum_size = Vector2(width, 0)
	else:
		e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return e


static func text_edit(placeholder: String, min_height: float) -> TextEdit:
	var e := TextEdit.new()
	e.placeholder_text = placeholder
	e.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	e.custom_minimum_size = Vector2(0, min_height)
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return e


static func heading(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"HeaderLabel"
	parent.add_child(l)
	return l


static func faint(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"DimLabel"
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(120, 0)
	parent.add_child(l)
	return l
