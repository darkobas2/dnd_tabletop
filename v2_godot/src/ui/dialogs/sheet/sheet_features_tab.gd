class_name SheetFeaturesTab
extends VBoxContainer

## The sheet's features as text (numbers are automated, features are read): level-up choices, class and subclass
## features, species traits, feats, proficiencies; above them the DM's own features text (the classic app shows it).

var sheet: CharacterSheetDialog
var own_edit: TextEdit
var text: RichTextLabel

var _sig := ""
var _setting := false # text set by refresh(), not typed


func _init(p_sheet: CharacterSheetDialog) -> void:
	sheet = p_sheet
	name = "Features"
	add_theme_constant_override("separation", 4)
	var cap := SheetUI.dim("Your features text — the classic app's sheet shows it (empty: the feature names below)")
	cap.add_theme_font_size_override("font_size", 12)
	add_child(cap)
	own_edit = TextEdit.new()
	own_edit.custom_minimum_size = Vector2(0, 54)
	own_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	own_edit.placeholder_text = "e.g. Fighting Style: Defense; Lucky (3/day)"
	own_edit.text_changed.connect(func() -> void:
		if not _setting:
			sheet.queue_commit("features_text", _commit_own))
	own_edit.focus_exited.connect(func() -> void:
		if sheet.has_pending("features_text"):
			sheet.flush_pending())
	add_child(own_edit)
	text = RichTextLabel.new()
	text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	text.selection_enabled = true
	text.custom_minimum_size = Vector2(300, 120)
	add_child(text)


func _commit_own() -> void:
	var t := own_edit.text
	sheet.commit(func(r: Dictionary) -> Dictionary: return CharacterEdits.with_text(r, "features_text", t))


func refresh() -> void:
	if not own_edit.has_focus() and not sheet.has_pending("features_text"):
		var own := Coerce.to_str(sheet.record.get("features_text"), "")
		if own_edit.text != own:
			_setting = true
			own_edit.text = own
			_setting = false
	var r := sheet.record
	var sig := JSON.stringify([r.get("ruleset"), r.get("classes"), r.get("level_log"), r.get("feats"), r.get("species"),
		r.get("background"), r.get("proficiencies")])
	if sig == _sig:
		return
	_sig = sig
	text.clear()
	var m := sheet.model
	_choices(m)
	for cid in m.class_ids():
		_class_features(m, cid)
	_species(m)
	_feats(m)
	_proficiencies(m)


func _heading(t: String) -> void:
	text.push_font_size(15)
	text.push_color(ThemeBuilder.GOLD_HOVER)
	text.add_text(t)
	text.pop()
	text.pop()
	text.newline()


func _entry(title: String, body: String) -> void:
	text.push_bold()
	text.add_text(title)
	text.pop()
	text.newline()
	if body.strip_edges() != "":
		text.push_color(ThemeBuilder.TEXT_DIM)
		text.add_text(body.strip_edges())
		text.pop()
		text.newline()
	text.newline()


## "Level 3 · Wizard: subclass Evoker; spellbook Shield, Sleep" for every level-up pick.
func _choices(m: CharacterModel) -> void:
	var lines := PackedStringArray()
	for e in m.level_log():
		var picks := SheetUI.dict(e.get("choices"))
		var hp := SheetUI.dict(e.get("hp"))
		var parts := PackedStringArray()
		if str(hp.get("method", "")) == "roll" and Coerce.to_num(hp.get("die")) != null:
			parts.append("HP roll %d" % Coerce.to_int(hp["die"], 0))
		for k: String in picks:
			var v: Variant = picks[k]
			if (typeof(v) == TYPE_ARRAY and (v as Array).is_empty()) or v == null or str(v) == "":
				continue
			parts.append("%s %s" % [_choice_label(m, k), _value_text(m, v)])
		if not parts.is_empty():
			lines.append("Level %d · %s: %s" % [Coerce.to_int(e.get("n"), 0), CharacterRecord.class_label(str(e["class"]), m.db),
				"; ".join(parts)])
	if lines.is_empty():
		return
	_heading("Choices")
	text.push_color(ThemeBuilder.TEXT)
	text.add_text("\n".join(lines))
	text.pop()
	text.newline()
	text.newline()


func _choice_label(m: CharacterModel, key: String) -> String:
	var f := m.db.feature(key)
	if not f.is_empty():
		return str(f.get("name", key))
	return {"asi": "ability scores", "spellbook": "spellbook"}.get(key, key.replace("_", " ").replace("-", " "))


func _value_text(m: CharacterModel, v: Variant) -> String:
	match typeof(v):
		TYPE_DICTIONARY:
			var parts := PackedStringArray()
			for k: Variant in v:
				parts.append("%s %s" % [str(k), SheetUI.signed(Coerce.to_int(v[k], 0))])
			return ", ".join(parts)
		TYPE_ARRAY:
			var names := PackedStringArray()
			for x: Variant in v:
				names.append(_name_of(m, str(x)))
			return ", ".join(names)
	return _name_of(m, str(v))


## The display name of an id of any kind (subclass, feat, spell, skill, feature).
func _name_of(m: CharacterModel, id: String) -> String:
	for rec: Dictionary in [m.db.subclass_record(id), m.db.feat(id), m.db.spell(id), m.db.feature(id), m.db.class_record(id)]:
		if rec.has("name"):
			return str(rec["name"])
	if LevelUp.TOOLS.has(id):
		return LevelUp.tool_name(id)
	var skill := m.db.skill_name(id)
	return skill if skill != id else CharacterRecord.display_name(id)


func _class_features(m: CharacterModel, cid: String) -> void:
	var lv := m.class_level(cid)
	var sub := m.subclass_of(cid)
	_heading("%s %d%s" % [CharacterRecord.class_label(cid, m.db), lv,
		" · %s" % str(m.db.subclass_record(sub).get("name", CharacterRecord.display_name(sub))) if sub != "" else ""])
	var seen := {}
	for i in range(1, lv + 1):
		var ids: Array = (m.db.level_row(cid, i).get("features", []) as Array).duplicate()
		ids.append_array(m.db.subclass_level_row(sub, i).get("features", []))
		for fid: Variant in ids:
			if seen.has(fid):
				continue
			seen[fid] = true
			var f := m.db.feature(str(fid))
			_entry("Level %d · %s" % [i, str(f.get("name", CharacterRecord.display_name(str(fid))))], str(f.get("text", "")))
	if seen.is_empty():
		text.push_color(ThemeBuilder.TEXT_DIM)
		text.add_text("No rules data for this class: write its features in your features text above.")
		text.pop()
		text.newline()
		text.newline()


func _species(m: CharacterModel) -> void:
	var sp := SheetUI.dict(sheet.record.get("species"))
	var sid := Coerce.to_str(sp.get("id"), "")
	var srec := m.db.species_record(sid)
	if srec.is_empty():
		return
	_heading(CharacterRecord.species_label(sheet.record, m.db))
	for t: Variant in srec.get("traits", []):
		if typeof(t) == TYPE_DICTIONARY:
			_entry(str((t as Dictionary).get("name", "")), str((t as Dictionary).get("text", "")))
	var lin := m.db.lineage(sid, Coerce.to_str(sp.get("lineage"), ""))
	for t: Variant in lin.get("traits", []):
		if typeof(t) == TYPE_DICTIONARY:
			_entry(str((t as Dictionary).get("name", "")), str((t as Dictionary).get("text", "")))


func _feats(m: CharacterModel) -> void:
	var ids := m.feat_ids()
	if ids.is_empty():
		return
	_heading("Feats")
	for fid in ids:
		var f := m.db.feat(fid)
		var body := str(f.get("text", ""))
		for b: Variant in f.get("benefits", []):
			if typeof(b) == TYPE_DICTIONARY:
				body += "\n• %s. %s" % [(b as Dictionary).get("name", ""), (b as Dictionary).get("text", "")]
		_entry(str(f.get("name", CharacterRecord.display_name(fid))), body)


func _proficiencies(m: CharacterModel) -> void:
	var lines := PackedStringArray()
	for cid in m.class_ids():
		var t := str(m.db.class_record(cid).get("proficiencies_text", ""))
		if t != "":
			lines.append("%s: %s" % [CharacterRecord.class_label(cid, m.db), t])
	var prof := SheetUI.dict(sheet.record.get("proficiencies"))
	for k: String in ["armor", "weapons", "tools", "languages"]:
		var list: Variant = prof.get(k)
		if typeof(list) == TYPE_ARRAY and not (list as Array).is_empty():
			lines.append("%s: %s" % [k.capitalize(), ", ".join(PackedStringArray(list))])
	if lines.is_empty():
		return
	_heading("Proficiencies")
	text.push_color(ThemeBuilder.TEXT_DIM)
	text.add_text("\n".join(lines))
	text.pop()
	text.newline()
