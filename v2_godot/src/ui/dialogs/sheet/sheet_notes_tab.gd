class_name SheetNotesTab
extends GridContainer

## The sheet's texts: equipment and backstory (the classic app's sheet shows them too), the DM's and the player's notes
## (only in the character file, never in a map's config.json).

const FIELDS := [
	["equipment", "Equipment", "Also in the classic app's sheet"],
	["backstory", "Backstory", "Also in the classic app's sheet"],
	["notes", "DM notes", "Only in the character file"],
	["player_notes", "Player notes", "Only in the character file"],
]

var sheet: CharacterSheetDialog
## key -> TextEdit
var edits: Dictionary = {}

var _setting := false # text set by refresh(), not typed


func _init(p_sheet: CharacterSheetDialog) -> void:
	sheet = p_sheet
	name = "Notes"
	columns = 2
	add_theme_constant_override("h_separation", 10)
	add_theme_constant_override("v_separation", 6)
	for f: Array in FIELDS:
		var key: String = f[0]
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 2)
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.size_flags_vertical = Control.SIZE_EXPAND_FILL
		add_child(box)
		var head := SheetUI.hbox(box, 6)
		var l := Label.new()
		l.text = f[1]
		l.theme_type_variation = &"HeaderLabel"
		head.add_child(l)
		var note := Label.new()
		note.text = f[2]
		note.theme_type_variation = &"FaintLabel"
		head.add_child(note)
		var e := TextEdit.new()
		e.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		e.size_flags_vertical = Control.SIZE_EXPAND_FILL
		e.custom_minimum_size = Vector2(240, 70)
		e.text_changed.connect(func() -> void:
			if not _setting:
				sheet.queue_commit(key, _commit.bind(key)))
		e.focus_exited.connect(func() -> void:
			if sheet.has_pending(key):
				sheet.flush_pending())
		box.add_child(e)
		edits[key] = e


func _commit(key: String) -> void:
	var t := (edits[key] as TextEdit).text
	sheet.commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_text(r, key, t))


func refresh() -> void:
	for key: String in edits:
		var e: TextEdit = edits[key]
		if e.has_focus() or sheet.has_pending(key):
			continue
		var t := Coerce.to_str(sheet.record.get(key), "")
		if e.text != t:
			_setting = true
			e.text = t
			_setting = false
