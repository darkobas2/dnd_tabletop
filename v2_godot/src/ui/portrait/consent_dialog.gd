class_name PortraitConsentDialog
extends ConfirmationDialog

## The player's consent screen (decision D15): the English and Slovenian texts side by side, "I agree · Strinjam se" or
## "No, thanks · Ne, hvala". Shown only after the DM confirmed that the player is 18 or older.

## [param consent]: PortraitConsent.record(BOTH, true) when the player agreed, else {}.
signal answered(consent: Dictionary)

const MAX_SIZE := Vector2i(1080, 560)

var columns: HBoxContainer
var _answered := false


func _init() -> void:
	name = "PortraitConsentDialog"
	title = "The player's consent · Soglasje igralca"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	ok_button_text = "%s · %s" % [PortraitConsent.TEXT["en"]["agree"], PortraitConsent.TEXT["sl"]["agree"]]
	cancel_button_text = "%s · %s" % [PortraitConsent.TEXT["en"]["decline"], PortraitConsent.TEXT["sl"]["decline"]]
	get_ok_button().theme_type_variation = &"PrimaryButton"
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	add_child(box)
	var note := SheetUI.dim("Hand the laptop to the player. Version %d of the text." % PortraitConsent.TEXT_VERSION)
	box.add_child(note)
	columns = SheetUI.hbox(box, 16)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for lang in PortraitConsent.LANGS:
		columns.add_child(_column(lang))
	confirmed.connect(func() -> void: _answer(true))
	canceled.connect(func() -> void: _answer(false))
	visibility_changed.connect(func() -> void:
		if not visible:
			_answer.call_deferred(false)
			queue_free.call_deferred())


func _ready() -> void:
	var view := get_tree().root.get_visible_rect().size
	min_size = Vector2i(mini(MAX_SIZE.x, int(view.x) - 40), mini(MAX_SIZE.y, int(view.y) - 60))


func _column(lang: String) -> Control:
	var t: Dictionary = PortraitConsent.TEXT[lang]
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"InsetPanel"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var box := SheetUI.vbox(panel, 8)
	var lang_label := SheetUI.caption(String(t["lang"]))
	box.add_child(lang_label)
	var head := Label.new()
	head.text = String(t["title"])
	head.add_theme_font_size_override("font_size", 19)
	head.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.custom_minimum_size = Vector2(440, 0)
	box.add_child(head)
	var text := RichTextLabel.new()
	text.bbcode_enabled = false
	text.selection_enabled = true
	text.custom_minimum_size = Vector2(440, 330)
	text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	text.add_theme_font_size_override("normal_font_size", 15)
	text.add_text(String(t["intro"]))
	text.newline()
	text.newline()
	for p: String in t["points"]:
		text.push_color(ThemeBuilder.TEXT)
		text.add_text("•  " + p)
		text.pop()
		text.newline()
	box.add_child(text)
	return panel


func _answer(agreed: bool) -> void:
	if _answered:
		return
	_answered = true
	answered.emit(PortraitConsent.record(PortraitConsent.BOTH, true) if agreed else {})
