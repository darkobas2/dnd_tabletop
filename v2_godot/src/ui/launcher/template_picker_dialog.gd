class_name TemplatePickerDialog
extends ConfirmationDialog

## Picks a ready-made campaign (CampaignTemplate), its rules, how many characters play and whether its ready-made
## characters join the party; the Campaign tab installs it (TemplateInstaller), the encounters counted for that party.
## Install all… asks the Campaign tab to install every template not installed yet the same way.

signal install_requested(template_id: String, ruleset: String, party_size: int, with_characters: bool, language: String)
signal install_all_requested(ruleset: String, party_size: int, with_characters: bool)

const MAX_SIZE := Vector2i(1100, 760)
const INSTALL_ALL := &"install_all"

var templates: Array[Dictionary] = []
## Template id -> the campaign folders installed from it (TemplateInstaller.installed()).
var installed: Dictionary = {}
var list: ItemList
var title_label: Label
var meta_label: Label
var pitch_label: Label
var chapters_label: RichTextLabel
var ruleset_option: OptionButton
var language_label: Label
var language_option: OptionButton
var party_spin: SpinBox
var party_note: Label
var characters_check: CheckBox
var characters_label: Label
var maps_label: Label
var install_all_button: Button


func _init() -> void:
	title = "📚 Ready-made campaigns"
	ok_button_text = "Install"
	exclusive = true
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	add_child(row)
	list = ItemList.new()
	list.custom_minimum_size = Vector2(330, 420)
	list.item_selected.connect(_show)
	row.add_child(list)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 8)
	row.add_child(right)
	title_label = Label.new()
	title_label.add_theme_font_size_override("font_size", 22)
	title_label.add_theme_color_override("font_color", LauncherStyle.GOLD_HOVER)
	right.add_child(title_label)
	meta_label = Label.new()
	meta_label.theme_type_variation = &"LauncherDim"
	right.add_child(meta_label)
	pitch_label = Label.new()
	pitch_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pitch_label.custom_minimum_size = Vector2(560, 0)
	right.add_child(pitch_label)
	chapters_label = RichTextLabel.new()
	chapters_label.bbcode_enabled = true
	chapters_label.fit_content = false
	chapters_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	chapters_label.custom_minimum_size = Vector2(560, 180)
	right.add_child(chapters_label)
	var rules_row := HBoxContainer.new()
	rules_row.add_theme_constant_override("separation", 10)
	right.add_child(rules_row)
	var rl := Label.new()
	rl.text = "Rules"
	rl.theme_type_variation = &"LauncherDim"
	rules_row.add_child(rl)
	ruleset_option = OptionButton.new()
	rules_row.add_child(ruleset_option)
	var pl := Label.new()
	pl.text = "   Characters"
	pl.theme_type_variation = &"LauncherDim"
	rules_row.add_child(pl)
	party_spin = SpinBox.new()
	party_spin.tooltip_text = "How many characters play: the encounters get monsters for that party"
	party_spin.value_changed.connect(func(_v: float) -> void:
		_note_party()
		_note_characters())
	rules_row.add_child(party_spin)
	party_note = Label.new()
	party_note.theme_type_variation = &"LauncherFaint"
	rules_row.add_child(party_note)
	ruleset_option.item_selected.connect(func(_i: int) -> void: _note_characters())
	language_label = Label.new()
	language_label.text = "   Language"
	language_label.theme_type_variation = &"LauncherDim"
	rules_row.add_child(language_label)
	language_option = OptionButton.new()
	language_option.tooltip_text = "The language of the read-aloud texts, notes, quests and handouts"
	rules_row.add_child(language_option)
	characters_check = CheckBox.new()
	characters_check.text = "Add the ready-made characters"
	characters_check.tooltip_text = "The campaign's party: as many of its ready-made characters as play, each with its sprite"
	characters_check.button_pressed = true
	characters_check.focus_mode = Control.FOCUS_NONE
	characters_check.toggled.connect(func(_on: bool) -> void: _note_characters())
	right.add_child(characters_check)
	characters_label = Label.new()
	characters_label.theme_type_variation = &"LauncherFaint"
	characters_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	characters_label.custom_minimum_size = Vector2(560, 0)
	right.add_child(characters_label)
	maps_label = Label.new()
	maps_label.theme_type_variation = &"LauncherFaint"
	maps_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	maps_label.custom_minimum_size = Vector2(560, 0)
	right.add_child(maps_label)
	install_all_button = add_button("Install all…", false, INSTALL_ALL)
	install_all_button.tooltip_text = "Every ready-made campaign not installed yet, with these rules and characters"
	custom_action.connect(func(action: StringName) -> void:
		if action == INSTALL_ALL:
			_on_install_all())
	confirmed.connect(_on_install)
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


func open() -> void:
	templates = CampaignTemplate.list()
	installed = TemplateInstaller.installed()
	list.clear()
	for t in templates:
		var lv: Vector2i = t["levels"]
		list.add_item("%s %s  ·  level %s%s" % ["🏰" if t["kind"] == "campaign" else "🎲", t["title"],
			str(lv.x) if lv.x == lv.y else "%d–%d" % [lv.x, lv.y], "  ✔" if installed.has(t["id"]) else ""])
	if not templates.is_empty():
		list.select(0)
		_show(0)
	get_ok_button().disabled = templates.is_empty()
	var left := not_installed().size()
	install_all_button.disabled = left == 0
	install_all_button.text = "Install all (%d)…" % left if left > 0 else "All installed"


## Ids of the templates no campaign was installed from yet, in list order.
func not_installed() -> PackedStringArray:
	var out := PackedStringArray()
	for t in templates:
		if not installed.has(t["id"]) and str(t["error"]) == "":
			out.append(str(t["id"]))
	return out


func popup_fit() -> void:
	var view := get_tree().root.get_visible_rect().size
	min_size = Vector2i(mini(MAX_SIZE.x, int(view.x) - 40), mini(MAX_SIZE.y, int(view.y) - 60))
	popup_centered(min_size)


func selected_id() -> String:
	var sel := list.get_selected_items()
	return str(templates[sel[0]]["id"]) if not sel.is_empty() else ""


## "en" or a translation of the selected template.
func selected_language() -> String:
	return str(language_option.get_selected_metadata()) if language_option.item_count > 0 else "en"


func _show(index: int) -> void:
	if index < 0 or index >= templates.size():
		return
	var info: Dictionary = templates[index]
	var r := CampaignTemplate.load_template(str(info["id"]))
	var t: Dictionary = r["data"]
	var lv: Vector2i = info["levels"]
	var ps: Variant = info["party_size"]
	title_label.text = str(info["title"])
	meta_label.text = "%s · levels %s · %s characters · %d encounter%s" % ["Campaign" if info["kind"] == "campaign" else "One-shot",
		str(lv.x) if lv.x == lv.y else "%d–%d" % [lv.x, lv.y],
		"%d–%d" % [int(ps[0]), int(ps[1])] if typeof(ps) == TYPE_ARRAY and (ps as Array).size() == 2 else "3–5",
		int(info["encounters"]), "" if int(info["encounters"]) == 1 else "s"]
	pitch_label.text = str(info["pitch"])
	var lines := PackedStringArray()
	var missing := PackedStringArray()
	var maps := 0
	var own := 0
	for ch: Variant in CampaignTemplate.chapters(t):
		lines.append("[color=#fbbf24]%s[/color]" % str((ch as Dictionary).get("title", "")))
		for e: Variant in (ch as Dictionary).get("encounters", []):
			var ed: Dictionary = e
			var m: Dictionary = ed.get("map", {})
			var o := CampaignTemplate.own_map(t, ed)
			var has_own := not o.is_empty() and FileAccess.file_exists(str(o["path"]))
			lines.append("   • %s  [color=#64748b](%s, level %d)[/color]" % [str(ed.get("title", "")),
				"its own map" if has_own else str(m.get("file", "")).get_basename(), Coerce.to_int(ed.get("level"), 1)])
			maps += 1
			own += 1 if has_own else 0
			if not has_own and not FileAccess.file_exists(CampaignTemplate.map_path(ed)):
				missing.append("%s/%s" % [m.get("category", ""), m.get("file", "")])
	chapters_label.text = "\n".join(lines)
	var sizes := CampaignTemplate.party_range(t)
	party_spin.min_value = sizes.x
	party_spin.max_value = sizes.y
	party_spin.set_value_no_signal(clampi(CampaignTemplate.balance_party(t), sizes.x, sizes.y))
	party_spin.set_meta("written", CampaignTemplate.balance_party(t))
	_note_party()
	language_option.clear()
	for lang in CampaignTemplate.languages(str(info["id"])):
		language_option.add_item(CampaignTemplate.language_name(lang))
		language_option.set_item_metadata(language_option.item_count - 1, lang)
	language_option.disabled = language_option.item_count < 2
	language_option.tooltip_text = "The language of the read-aloud texts, notes, quests and handouts" \
		if language_option.item_count > 1 else "This adventure is in English only"
	ruleset_option.clear()
	for rid in CampaignTemplate.rulesets(t):
		ruleset_option.add_item(CharactersTab.ruleset_label(rid))
		ruleset_option.set_item_metadata(ruleset_option.item_count - 1, rid)
	if own > 0:
		maps_label.text = ("%d of its %d encounters bring their own map; the campaign links them (nothing is copied), each "
			+ "with your library's map as a variant when you have it.") % [own, maps]
	else:
		maps_label.text = "Uses %d maps of your library; the campaign links them (nothing is copied)." % maps
	maps_label.text += (" Monsters come with their SRD stats and tokens; read-aloud texts, handouts, quests and loot wait in "
		+ "📖 Story and 📒 Progress. Installed privately in campaigns/.")
	if installed.has(info["id"]):
		maps_label.text += "\n✔ Installed already (%s): installing again makes another campaign." % ", ".join(PackedStringArray(
			(installed[info["id"]] as Array).map(func(d: Variant) -> String: return str(d).get_file())))
	if not missing.is_empty():
		maps_label.text += "\n⚠ Not in your library: " + ", ".join(missing)
	maps_label.add_theme_color_override("font_color", LauncherStyle.WARN if not missing.is_empty() else LauncherStyle.TEXT_FAINT)
	_note_characters()


func _note_party() -> void:
	party_note.text = "as written" if int(party_spin.value) == int(party_spin.get_meta("written", 0)) \
		else "monsters added or left out to match"


## The ready-made characters the selected template adds under the chosen rules, as many as play.
func characters() -> Array[Dictionary]:
	var id := selected_id()
	var rid := str(ruleset_option.get_selected_metadata()) if ruleset_option.item_count > 0 else ""
	if id == "" or rid == "":
		return []
	return TemplatePregens.for_ruleset(id, rid).slice(0, int(party_spin.value))


func _note_characters() -> void:
	var rid := str(ruleset_option.get_selected_metadata()) if ruleset_option.item_count > 0 else ""
	var all: Array[Dictionary] = []
	if rid != "":
		all = TemplatePregens.for_ruleset(selected_id(), rid)
	characters_check.visible = not all.is_empty()
	characters_label.visible = not all.is_empty()
	if all.is_empty():
		return
	var db := RulesDB.load_ruleset(rid)
	var names := PackedStringArray()
	for c in characters():
		names.append(TemplatePregens.label(c, rid, db))
	characters_label.text = ("%s join the party, each with a sprite of its own; phones pick them in the lobby." % ", ".join(names)) \
		if characters_check.button_pressed else "No characters: add the party's own in the Campaign tab."
	characters_check.text = "Add the ready-made characters (%d of %d)" % [names.size(), all.size()]


func _on_install() -> void:
	var id := selected_id()
	if id != "":
		install_requested.emit(id, str(ruleset_option.get_selected_metadata()), int(party_spin.value),
			characters_check.visible and characters_check.button_pressed, selected_language())


func _on_install_all() -> void:
	if not_installed().is_empty():
		return
	var rid := str(ruleset_option.get_selected_metadata()) if ruleset_option.item_count > 0 else RulesDB.DEFAULT_RULESET
	hide()
	install_all_requested.emit(rid, int(party_spin.value), characters_check.button_pressed)
