class_name SheetUI
extends RefCounted

## Builders shared by the character sheet, the rest and XP dialogs: captions, stat tiles, chips, compact spin boxes.

const RECHARGE := {"short": "Short Rest", "short_one": "Short Rest: 1 back · Long Rest: all", "long": "Long Rest"}


static func caption(text: String) -> Label:
	var l := Label.new()
	l.text = text.to_upper()
	l.theme_type_variation = &"FaintLabel"
	l.add_theme_font_size_override("font_size", 10)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l


static func value_label(text: String, font_size: int = 20, color: Color = ThemeBuilder.TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l


static func dim(text: String, wrap_width: float = 0.0) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"DimLabel"
	if wrap_width > 0.0:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(wrap_width, 0) # autowrap labels need a width
	return l


static func header(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"HeaderLabel"
	parent.add_child(l)
	return l


static func hbox(parent: Control, separation: int = 6) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", separation)
	parent.add_child(h)
	return h


static func vbox(parent: Control, separation: int = 6) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", separation)
	parent.add_child(v)
	return v


## A framed block: caption on top, [param content] below (a stat tile).
static func tile(title: String, content: Control, min_width: float = 92.0) -> PanelContainer:
	var p := PanelContainer.new()
	p.theme_type_variation = &"InsetPanel"
	p.custom_minimum_size = Vector2(min_width, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	p.add_child(box)
	box.add_child(caption(title))
	content.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(content)
	return p


## A small rounded label (badges such as "Short Rest" or "Level 4 available").
static func chip(text: String, color: Color, tip: String = "") -> PanelContainer:
	var p := PanelContainer.new()
	var sb := ThemeBuilder.box(Color(color, 0.16), color.darkened(0.2), 9, 7, 1)
	p.add_theme_stylebox_override("panel", sb)
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 11)
	l.add_theme_color_override("font_color", color.lightened(0.25))
	p.add_child(l)
	p.tooltip_text = tip
	p.mouse_filter = Control.MOUSE_FILTER_PASS if tip != "" else Control.MOUSE_FILTER_IGNORE
	return p


static func spin(lo: int, hi: int, width: float = 64.0, tip: String = "") -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 1
	s.rounded = true
	s.select_all_on_focus = true
	s.custom_minimum_size = Vector2(width, 0)
	s.tooltip_text = tip
	s.alignment = HORIZONTAL_ALIGNMENT_CENTER
	return s


static func signed(n: int) -> String:
	return "%+d" % n


## 1 -> "1st", 2 -> "2nd", 11 -> "11th".
static func ordinal(n: int) -> String:
	var suffix := "th"
	if n % 100 < 11 or n % 100 > 13:
		match n % 10:
			1: suffix = "st"
			2: suffix = "nd"
			3: suffix = "rd"
	return "%d%s" % [n, suffix]


static func recharge_text(rule: String) -> String:
	return str(RECHARGE.get(rule, rule.capitalize()))


## Display names of spell ids (ids the ruleset lacks are shown as they are).
static func spell_names(db: RulesDB, ids: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	for sid: Variant in (ids if typeof(ids) == TYPE_ARRAY or typeof(ids) == TYPE_PACKED_STRING_ARRAY else []):
		out.append(str(db.spell(str(sid)).get("name", CharacterRecord.display_name(str(sid)))))
	return out


static func dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}


## Removes and frees every child of [param box] (a rebuilt list never shows its old rows for a frame).
static func clear(box: Node) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


## The sprite or portrait of a character as a texture (null when there is none).
static func portrait_of(rec: Dictionary) -> Texture2D:
	var own := CharacterStore.root_dir().path_join(str(rec.get("id", ""))).path_join("portrait.png")
	var sprite := Coerce.to_str(rec.get("sprite"), "")
	var paths := [own]
	if sprite != "":
		paths.append(ConfigManager.get_base_dir().path_join("player_sprites").path_join(sprite))
	for p: String in paths:
		if FileAccess.file_exists(p):
			var img := Image.load_from_file(p)
			if img != null and not img.is_empty():
				return ImageTexture.create_from_image(img)
	return null


## Disables (or enables) every input below [param node].
static func set_inputs_enabled(node: Node, on: bool) -> void:
	for child in node.get_children():
		if child is SpinBox:
			(child as SpinBox).editable = on
		elif child is LineEdit:
			(child as LineEdit).editable = on
		elif child is TextEdit:
			(child as TextEdit).editable = on
		elif child is BaseButton:
			(child as BaseButton).disabled = not on
		elif child is PipRow:
			(child as PipRow).editable = on
		set_inputs_enabled(child, on)


## Where the unarmored AC comes from: "10 + DEX", "Unarmored Defense" (Barbarian, Monk) or the subclass ("Draconic
## Bloodline").
static func ac_source(m: CharacterModel) -> String:
	var best := {}
	for o in m.ac_options():
		if best.is_empty() or int(o["value"]) > int(best["value"]):
			best = o
	var src := str(best.get("source", "base"))
	if src == "base":
		return "10 + DEX"
	if not m.db.class_record(src).is_empty():
		return "Unarmored Defense"
	return str(m.db.subclass_record(src).get("name", CharacterRecord.display_name(src)))
