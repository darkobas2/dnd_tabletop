class_name BuffTargetsDialog
extends ConfirmationDialog

## Who a buff spell lands on (Bless: up to 3; Shield: the caster): the creatures on the map nearest the caster first, the
## caster's side ticked for a buff, nothing for a curse (Bane, Hunter's Mark), the caster alone for a self spell. OK puts
## Buffs.add on each ticked one with the cast's caster, concentration and duration, so it ends with them.

var encounter: EncounterState = null
var spell_id := ""
## The cast's details (SpellTracker info: name, caster, cast_id, concentration, ends_round / rounds_left).
var info: Dictionary = {}
var rows: Array[Dictionary] = [] # {id, check: CheckBox}
var hint: Label
var _list: VBoxContainer


func _init() -> void:
	name = "BuffTargetsDialog"
	theme = ThemeBuilder.create_theme()
	ok_button_text = "Apply"
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)
	hint = Label.new()
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(440, 0)
	box.add_child(hint)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(440, 260)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list)
	confirmed.connect(apply)
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


## false when [param p_spell_id] is no buff or there is no map.
func open_for(enc: EncounterState, p_spell_id: String, p_info: Dictionary) -> bool:
	if enc == null or not Buffs.is_buff(p_spell_id):
		return false
	encounter = enc
	spell_id = p_spell_id
	info = p_info
	var r := Buffs.rule(spell_id)
	var caster := enc.get_creature(str(info.get("caster", "")))
	var n := int(r.get("targets", 1))
	title = "✨ %s: who?" % info.get("name", spell_id)
	hint.text = "%s: %s. Tick %s." % [info.get("name", spell_id), r.get("text", ""),
		"the caster" if bool(r.get("self", false)) else ("up to %d creature%s" % [n, "s" if n > 1 else ""])]
	var order := enc.creatures.duplicate()
	if caster != null:
		order.sort_custom(func(a: CreatureState, b: CreatureState) -> bool:
			return AttackMath.distance_ft(caster, a) < AttackMath.distance_ft(caster, b))
	var ticked := 0
	for c: CreatureState in order:
		if c.is_dead():
			continue
		var cb := CheckBox.new()
		var d := AttackMath.distance_ft(caster, c) if caster != null else 0
		cb.text = "%s%s" % [c.name, " · %d ft" % d if caster != null and c != caster else (" (caster)" if c == caster else "")]
		cb.focus_mode = Control.FOCUS_NONE
		var want := false
		if bool(r.get("self", false)):
			want = c == caster
		elif not bool(r.get("foe", false)) and ticked < n and (caster == null or AttackMath.same_side(caster, c)):
			want = true
		cb.button_pressed = want
		if want:
			ticked += 1
		_list.add_child(cb)
		rows.append({"id": c.id, "check": cb})
	return true


func chosen() -> Array[String]:
	var out: Array[String] = []
	for row in rows:
		if (row["check"] as CheckBox).button_pressed:
			out.append(str(row["id"]))
	return out


func apply() -> int:
	var entry := {"name": str(info.get("name", spell_id)), "by": str(info.get("caster", "")), "cast_id": str(info.get("cast_id", "")),
		"concentration": bool(info.get("concentration", false))}
	for k in ["ends_round", "rounds_left"]:
		if info.has(k):
			entry[k] = int(info[k])
	var n := 0
	for id in chosen():
		Buffs.add(encounter, encounter.get_creature(id), spell_id, entry)
		n += 1
	return n
