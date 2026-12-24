class_name StatBlockDialog
extends AcceptDialog

## A monster's stat block at the table (📜 Stat block… on a token or an initiative row): the creature's live AC, HP and
## conditions, then its SRD stat block (AttackMath.monster_of): defenses (resistances, immunities, vulnerabilities,
## condition immunities), senses, saves and skills, traits, spellcasting and the other actions. A creature that matches
## no stat block shows what the table knows of it.

var text: RichTextLabel


func _init() -> void:
	title = "Stat block"
	ok_button_text = "Close"
	text = RichTextLabel.new()
	text.bbcode_enabled = true
	text.fit_content = false
	text.scroll_active = true
	text.selection_enabled = true
	text.custom_minimum_size = Vector2(560, 520)
	add_child(text)


## Shows [param c] with stat block [param m] ({} = none); false when there is nothing to show.
func open_for(c: CreatureState, m: Dictionary) -> bool:
	if c == null:
		return false
	title = "📜 " + c.name
	text.text = bbcode(c, m)
	return true


static func bbcode(c: CreatureState, m: Dictionary) -> String:
	var out := PackedStringArray()
	out.append("[font_size=20][b]%s[/b][/font_size]" % _esc(c.name))
	if not m.is_empty():
		var kind := "%s %s%s" % [m.get("size", ""), m.get("type", ""), (" (%s)" % m["tags"]) if str(m.get("tags", "")) != "" else ""]
		out.append("[i]%s, %s[/i]%s" % [_esc(kind.strip_edges()), _esc(str(m.get("alignment", ""))),
			("  ·  stat block: " + _esc(str(m.get("name", "")))) if str(m.get("name", "")) != c.name else ""])
	var live := "[b]AC[/b] %d   [b]HP[/b] %d / %d%s   [b]Speed[/b] %s" % [c.ac, c.hp, c.hp_max,
		(" +%d temp" % c.hp_temp) if c.hp_temp > 0 else "", _speed(m, c)]
	out.append(live)
	if not c.conditions.is_empty():
		out.append("[b]Conditions[/b] " + _esc(", ".join(c.conditions)))
	if Buffs.text(c) != "":
		out.append("[color=#fcd34d][b]✨ Buffs[/b][/color] %s (AC with them: %d)" % [_esc(Buffs.text(c)), Buffs.ac(c)])
	if m.is_empty():
		out.append("")
		out.append("[i]No stat block matches this creature's name. Link one in ✏ Edit creature, or see its notes.[/i]")
		if c.notes.strip_edges() != "":
			out.append("[b]Notes[/b] " + _esc(c.notes))
		return "\n".join(out)
	if str(m.get("ac_note", m.get("ac_text", ""))) != "":
		out.append("[color=#9ca3af]AC %s (%s); stat block HP %s (%s)[/color]" % [m.get("ac", ""), _esc(str(m.get("ac_note", m.get("ac_text", "")))),
			m.get("hp", ""), m.get("hp_dice", "")])
	else:
		out.append("[color=#9ca3af]Stat block: AC %s, HP %s (%s)[/color]" % [m.get("ac", ""), m.get("hp", ""), m.get("hp_dice", "")])
	out.append("")
	var ab: Dictionary = m.get("abilities", {}) if m.get("abilities") is Dictionary else {}
	var cells := PackedStringArray()
	for k in ["STR", "DEX", "CON", "INT", "WIS", "CHA"]:
		var score := int(ab.get(k, 10))
		cells.append("[b]%s[/b] %d (%+d)" % [k, score, floori((score - 10) / 2.0)])
	out.append("   ".join(cells))
	out.append("")
	var defenses := {"Vulnerable": _list(m, "vulnerabilities"), "Resists": _list(m, "resistances"),
		"Immune": _list(m, "immunities"), "Condition immunities": _list(m, "condition_immunities")}
	var any_defense := false
	for label: String in defenses:
		if defenses[label] != "":
			any_defense = true
			out.append("[color=#fbbf24][b]%s[/b][/color] %s" % [label, _esc(defenses[label])])
	if not any_defense:
		out.append("[color=#9ca3af]No resistances, immunities or vulnerabilities.[/color]")
	_line(out, "Saves", _bonuses(m.get("saves")))
	_line(out, "Skills", _bonuses(m.get("skills")))
	_line(out, "Senses", str(m.get("senses_text", "")) if str(m.get("senses_text", "")) != "" else _senses(m.get("senses")))
	_line(out, "Languages", str(m.get("languages", "")))
	_line(out, "CR", "%s (%s XP), proficiency +%s" % [m.get("cr", "?"), m.get("xp", "?"), m.get("pb", "?")])
	for part: Array in [["Traits", "traits"], ["Actions", "actions"], ["Bonus actions", "bonus_actions"], ["Reactions", "reactions"],
			["Legendary actions", "legendary_actions"]]:
		var items: Array = m.get(part[1], []) if m.get(part[1]) is Array else []
		if items.is_empty():
			continue
		out.append("")
		out.append("[font_size=16][b]%s[/b][/font_size]" % part[0])
		if part[1] == "legendary_actions" and str(m.get("legendary_text", "")) != "":
			out.append("[i]%s[/i]" % _esc(str(m["legendary_text"])))
		for it: Variant in items:
			if it is Dictionary:
				var nm := str((it as Dictionary).get("name", ""))
				var body := _esc(str((it as Dictionary).get("text", ""))).replace("\n", "\n    ")
				var col := "#a78bfa" if nm.to_lower().contains("spellcasting") else "#e5e7eb"
				out.append("[color=%s][b]%s.[/b][/color] %s" % [col, _esc(nm), body])
	return "\n".join(out)


static func _line(out: PackedStringArray, label: String, value: String) -> void:
	if value.strip_edges() != "":
		out.append("[b]%s[/b] %s" % [label, _esc(value)])


static func _list(m: Dictionary, key: String) -> String:
	var txt := str(m.get(key + "_text", ""))
	if txt != "":
		return txt
	var v: Variant = m.get(key)
	if v is Array:
		var parts := PackedStringArray()
		for x: Variant in v:
			parts.append(str(x).capitalize() if key != "condition_immunities" else str(x))
		return ", ".join(parts)
	return str(v) if v != null and str(v) != "" else ""


static func _bonuses(v: Variant) -> String:
	if not v is Dictionary:
		return ""
	var parts := PackedStringArray()
	for k: String in v:
		parts.append("%s %+d" % [k.capitalize() if k.length() > 3 else k, int(v[k])])
	return ", ".join(parts)


static func _senses(v: Variant) -> String:
	if not v is Dictionary:
		return ""
	var parts := PackedStringArray()
	for k: String in v:
		parts.append(("passive Perception %d" % int(v[k])) if k == "passive_perception" else "%s %s ft" % [k.capitalize(), v[k]])
	return ", ".join(parts)


static func _speed(m: Dictionary, c: CreatureState) -> String:
	if str(m.get("speed_text", "")) != "":
		return str(m["speed_text"])
	var v: Variant = m.get("speed")
	if not v is Dictionary or (v as Dictionary).is_empty():
		return "%d ft" % c.speed
	var parts := PackedStringArray()
	for k: String in v:
		parts.append(("%s ft" % v[k]) if k == "walk" else "%s %s ft" % [k, v[k]])
	return ", ".join(parts)


static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")
