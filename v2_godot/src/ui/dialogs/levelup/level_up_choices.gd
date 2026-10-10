class_name LevelUpChoices
extends RefCounted

## The level-up's choices other than spells as widgets; picks go into [member picks] as LevelUpPlan.apply reads them.

signal changed()

const SPELL_TYPES: PackedStringArray = ["cantrips", "spells", "spellbook", "prepared", "spell_swap", "cantrip_swap"]
const MULTI_TYPES: PackedStringArray = ["skills", "expertise", "invocations", "metamagic", "languages", "weapon_mastery",
	"favored_enemy", "spell_mastery", "signature_spells"]
const SINGLE_TYPES: PackedStringArray = ["fighting_style", "option", "land_type", "favored_terrain", "mystic_arcanum"]
const TITLES := {"asi": "Ability Score Improvement or a feat", "fighting_style": "Fighting Style", "skills": "Skills",
	"expertise": "Expertise", "invocations": "Eldritch Invocations", "metamagic": "Metamagic", "languages": "Languages",
	"weapon_mastery": "Weapon Mastery", "favored_enemy": "Favored Enemy", "favored_terrain": "Favored Terrain",
	"land_type": "Land", "mystic_arcanum": "Mystic Arcanum", "spell_mastery": "Spell Mastery",
	"signature_spells": "Signature Spells"}

var model: CharacterModel
var class_id := ""
## Shared with the dialog: choice key -> pick.
var picks: Dictionary = {}
## The widgets by choice key (tests drive them): {kind: "single"|"multi"|"feat"|"asi"|"text", ...}.
var widgets: Dictionary = {}


func _init(p_model: CharacterModel, p_class: String, p_picks: Dictionary) -> void:
	model = p_model
	class_id = p_class
	picks = p_picks


static func is_spell_choice(c: Dictionary) -> bool:
	return str(c.get("type", "")) in SPELL_TYPES


static func title_of(db: RulesDB, c: Dictionary) -> String:
	var t := str(c.get("type", ""))
	var feature := db.feature(str(c.get("feature", "")))
	var base := str(feature.get("name", "")) if not feature.is_empty() else str(TITLES.get(t, LevelUp.pretty(t)))
	match t:
		"feat":
			base = "Epic Boon or another feat" if str(c.get("category", "")) == "epic_boon" else "Ability Score Improvement or another feat"
		"mystic_arcanum":
			base += " (%s level)" % SpellMath.ordinal(Coerce.to_int(c.get("spell_level"), 6))
	var n := Coerce.to_int(c.get("count"), 1)
	return "%s — choose %d" % [base, n] if t in MULTI_TYPES and n > 0 else base


## A framed block for [param c] in [param parent].
func build(parent: Control, c: Dictionary) -> void:
	var t := str(c.get("type", ""))
	if t == "subclass" or is_spell_choice(c):
		return
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"InsetPanel"
	parent.add_child(panel)
	var box := SheetUI.vbox(panel, 4)
	SheetUI.header(box, title_of(model.db, c))
	var key := str(c.get("key", t))
	if t == "asi":
		_asi(box, key, c, true)
	elif t == "feat":
		_feat(box, key, c)
	elif t in SINGLE_TYPES:
		_single(box, key, LevelUp.options(model, c, class_id))
	elif t in MULTI_TYPES:
		_multi(box, key, _multi_options(c), Coerce.to_int(c.get("count"), 1))
	else:
		_text(box, key)


func _multi_options(c: Dictionary) -> Array[Dictionary]:
	var t := str(c.get("type", ""))
	if t == "expertise" and typeof(c.get("from")) != TYPE_ARRAY:
		var out: Array[Dictionary] = []
		for sid in model.db.skill_ids():
			if model.skill_rank(sid) < 2:
				out.append({"id": sid, "name": model.db.skill_name(sid), "text": "",
					"note": "" if model.skill_rank(sid) == 1 else "not proficient yet"})
		out.append_array(LevelUp.tool_options(model, c))
		return out
	var opts := LevelUp.options(model, c, class_id)
	# Picks of the same kind at earlier levels (an invocation, a mastery, a language) are marked.
	var before := {}
	for e in model.level_log():
		var picks_then: Dictionary = e.get("choices", {}) if typeof(e.get("choices")) == TYPE_DICTIONARY else {}
		for k: String in picks_then:
			if (k == t or k.begins_with(t + "-")) and typeof(picks_then[k]) == TYPE_ARRAY:
				for id: Variant in picks_then[k]:
					before[str(id)] = true
	for o in opts:
		if before.has(o["id"]) and str(o.get("note", "")) == "":
			o["note"] = "chosen at an earlier level"
		elif t == "skills" and model.skill_rank(str(o["id"])) > 0 and str(o.get("note", "")) == "":
			o["note"] = "proficient already"
	return opts


func _single(box: VBoxContainer, key: String, options: Array[Dictionary]) -> void:
	var opt := OptionButton.new()
	opt.add_item("— choose —")
	opt.set_item_metadata(0, "")
	for o in options:
		opt.add_item(str(o["name"]) + ("  (%s)" % o["note"] if str(o.get("note", "")) != "" else ""))
		opt.set_item_metadata(opt.item_count - 1, o["id"])
	opt.custom_minimum_size = Vector2(280, 0)
	box.add_child(opt)
	var text := SheetUI.dim("", 560)
	box.add_child(text)
	var current := Coerce.to_str(picks.get(key), "")
	for i in opt.item_count:
		if str(opt.get_item_metadata(i)) == current:
			opt.select(i)
	var show := func(i: int) -> void:
		var id := str(opt.get_item_metadata(i))
		picks[key] = id
		text.text = ""
		for o in options:
			if o["id"] == id:
				text.text = _short(str(o.get("text", "")), 420)
		changed.emit()
	opt.item_selected.connect(show)
	show.call(opt.selected)
	widgets[key] = {"kind": "single", "option": opt}


func _multi(box: VBoxContainer, key: String, options: Array[Dictionary], count: int) -> void:
	var counter := SheetUI.dim("")
	box.add_child(counter)
	var grid := GridContainer.new()
	grid.columns = 3 if options.size() > 8 else 2
	grid.add_theme_constant_override("h_separation", 12)
	box.add_child(grid)
	var checks: Array[CheckBox] = []
	var chosen: Array = picks.get(key, []) if typeof(picks.get(key)) == TYPE_ARRAY else []
	var refresh := func() -> void:
		var ids: Array = []
		for cb in checks:
			if cb.button_pressed:
				ids.append(str(cb.get_meta("id")))
		picks[key] = ids
		counter.text = "%d of %d chosen" % [ids.size(), count]
		counter.add_theme_color_override("font_color", ThemeBuilder.OK if ids.size() == count else
			(ThemeBuilder.WARN if ids.size() > count else ThemeBuilder.TEXT_DIM))
		changed.emit()
	for o in options:
		var cb := CheckBox.new()
		cb.text = str(o["name"]) + (" ⚠" if str(o.get("note", "")) != "" else "")
		cb.set_meta("id", o["id"])
		cb.focus_mode = Control.FOCUS_NONE
		cb.button_pressed = o["id"] in chosen
		var tip := _short(str(o.get("text", "")), 600)
		if str(o.get("note", "")) != "":
			tip = ("%s\n%s" % [o["note"], tip]).strip_edges()
		cb.tooltip_text = tip
		cb.custom_minimum_size = Vector2(200, 0)
		cb.toggled.connect(func(_on: bool) -> void: refresh.call())
		grid.add_child(cb)
		checks.append(cb)
	refresh.call()
	widgets[key] = {"kind": "multi", "checks": checks}


## 2014 ASI (or a feat) and the 2024 Ability Score Improvement feat: +2 to one score or +1 to two.
func _asi(box: VBoxContainer, _key: String, c: Dictionary, allow_feat: bool) -> void:
	var row := SheetUI.hbox(box, 8)
	var mode := OptionButton.new()
	mode.add_item("+2 to one score")
	mode.add_item("+1 to two scores")
	row.add_child(mode)
	var first := _ability_option()
	var second := _ability_option()
	row.add_child(first)
	row.add_child(second)
	var info := SheetUI.dim("")
	row.add_child(info)
	var feat_opt: OptionButton = null
	if allow_feat and str(c.get("type", "")) == "asi" and str(model.db.rule("feats", "")) != "":
		var feats := LevelUp.options(model, {"type": "feat", "category": "general"}, class_id)
		if not feats.is_empty():
			var frow := SheetUI.hbox(box, 8)
			frow.add_child(SheetUI.dim("or a feat instead"))
			feat_opt = OptionButton.new()
			feat_opt.add_item("— none —")
			feat_opt.set_item_metadata(0, "")
			for f in feats:
				feat_opt.add_item(str(f["name"]) + ("  (%s)" % f["note"] if str(f.get("note", "")) != "" else ""))
				feat_opt.set_item_metadata(feat_opt.item_count - 1, f["id"])
			frow.add_child(feat_opt)
	var asi: Dictionary = picks.get("asi", {}) if typeof(picks.get("asi")) == TYPE_DICTIONARY else {}
	var keys := asi.keys()
	if keys.size() == 2:
		mode.select(1)
	if keys.size() >= 1:
		_select_ability(first, str(keys[0]))
	if keys.size() == 2:
		_select_ability(second, str(keys[1]))
	var apply := func() -> void:
		var feat_id := str(feat_opt.get_item_metadata(feat_opt.selected)) if feat_opt != null else ""
		second.visible = mode.selected == 1
		mode.disabled = feat_id != ""
		first.disabled = feat_id != ""
		second.disabled = feat_id != ""
		var out := {}
		if feat_id == "":
			var a := str(first.get_item_metadata(first.selected))
			if mode.selected == 0:
				out[a] = 2
			else:
				var b := str(second.get_item_metadata(second.selected))
				out[a] = 1
				out[b] = int(out.get(b, 0)) + 1
		picks["asi"] = out
		if str(c.get("type", "")) == "asi":
			picks["feat"] = feat_id
		var parts := PackedStringArray()
		for ab: String in out:
			parts.append("%s %d → %d" % [ab, model.ability_score(ab), model.ability_score(ab) + int(out[ab])])
		info.text = ", ".join(parts)
		info.add_theme_color_override("font_color", ThemeBuilder.WARN if out.keys().any(func(ab: Variant) -> bool:
			return model.ability_score(str(ab)) + int(out[ab]) > 20) else ThemeBuilder.TEXT_DIM)
		changed.emit()
	mode.item_selected.connect(func(_i: int) -> void: apply.call())
	first.item_selected.connect(func(_i: int) -> void: apply.call())
	second.item_selected.connect(func(_i: int) -> void: apply.call())
	if feat_opt != null:
		feat_opt.item_selected.connect(func(_i: int) -> void: apply.call())
	apply.call()
	widgets["asi"] = {"kind": "asi", "mode": mode, "first": first, "second": second, "feat": feat_opt}


## 2024: the Ability Score Improvement feat or another one (an Epic Boon at 19), with the feat's own +1.
func _feat(box: VBoxContainer, key: String, c: Dictionary) -> void:
	var feats := LevelUp.options(model, {"type": "feat", "category": str(c.get("category", "general")),
		"total_level": model.total_level() + 1}, class_id)
	var opt := OptionButton.new()
	opt.custom_minimum_size = Vector2(300, 0)
	for f in feats:
		opt.add_item(str(f["name"]) + ("  (%s)" % f["note"] if str(f.get("note", "")) != "" else ""))
		opt.set_item_metadata(opt.item_count - 1, f["id"])
	box.add_child(opt)
	var text := SheetUI.dim("", 560)
	box.add_child(text)
	var asi_box := SheetUI.vbox(box, 4)
	var inc_row := SheetUI.hbox(box, 8)
	inc_row.add_child(SheetUI.dim("+1 to"))
	var inc := OptionButton.new()
	inc_row.add_child(inc)
	var current := Coerce.to_str(picks.get("feat"), "ability-score-improvement")
	for i in opt.item_count:
		if str(opt.get_item_metadata(i)) == current:
			opt.select(i)
	var built := {"asi": false}
	var on_feat := func(i: int) -> void:
		var fid := str(opt.get_item_metadata(i)) if i >= 0 else ""
		picks["feat"] = fid
		picks[key] = fid
		var f := model.db.feat(fid)
		text.text = _short(LevelUp.feat_text(f), 500)
		var is_asi := fid == "ability-score-improvement"
		asi_box.visible = is_asi
		if is_asi and not built["asi"]:
			built["asi"] = true
			_asi(asi_box, "asi", {"type": "feat"}, false)
		elif is_asi:
			var mode: OptionButton = widgets["asi"]["mode"]
			mode.item_selected.emit(mode.selected) # the increase comes back with the feat
		if not is_asi:
			picks.erase("asi")
		var grow := LevelUp.feat_increase(f)
		inc_row.visible = not grow.is_empty() and not is_asi
		# The +1 already picked (a phone's, or before the feat changed) stays when the feat raises that ability too.
		var kept := _increase_ability(picks.get("feat_increase"))
		inc.clear()
		for ab: String in grow.get("abilities", []):
			inc.add_item("%s (%d)" % [ab, model.ability_score(ab)])
			inc.set_item_metadata(inc.item_count - 1, ab)
			if ab == kept:
				inc.select(inc.item_count - 1)
		_set_increase(inc, grow, inc_row.visible)
		changed.emit()
	inc.item_selected.connect(func(_i: int) -> void:
		_set_increase(inc, LevelUp.feat_increase(model.db.feat(str(picks.get("feat", "")))), inc_row.visible)
		changed.emit())
	opt.item_selected.connect(on_feat)
	on_feat.call(opt.selected)
	widgets[key] = {"kind": "feat", "option": opt, "increase": inc}


func _set_increase(inc: OptionButton, grow: Dictionary, shown: bool) -> void:
	if grow.is_empty() or inc.item_count == 0 or not shown:
		picks.erase("feat_increase")
		return
	var ab := str(inc.get_item_metadata(maxi(0, inc.selected)))
	picks["feat_increase"] = {ab: 1, "max": int(grow.get("max", 20))}


static func _increase_ability(v: Variant) -> String:
	if typeof(v) == TYPE_DICTIONARY:
		for k: Variant in v:
			if str(k) != "max":
				return str(k)
	return ""


func _text(box: VBoxContainer, key: String) -> void:
	var edit := LineEdit.new()
	edit.placeholder_text = "Write the choice (kept in the level log)"
	edit.text = Coerce.to_str(picks.get(key), "")
	edit.custom_minimum_size = Vector2(320, 0)
	edit.text_changed.connect(func(t: String) -> void:
		picks[key] = t.strip_edges()
		changed.emit())
	box.add_child(edit)
	widgets[key] = {"kind": "text", "edit": edit}


func _ability_option() -> OptionButton:
	var o := OptionButton.new()
	for ab: String in CharacterModel.ABILITIES:
		o.add_item("%s %d" % [ab, model.ability_score(ab)])
		o.set_item_metadata(o.item_count - 1, ab)
	return o


static func _select_ability(o: OptionButton, ab: String) -> void:
	for i in o.item_count:
		if str(o.get_item_metadata(i)) == ab:
			o.select(i)


static func _short(text: String, n: int) -> String:
	var t := text.strip_edges().replace("**", "").replace("\n\n", "\n")
	return t if t.length() <= n else t.left(n) + "…"
