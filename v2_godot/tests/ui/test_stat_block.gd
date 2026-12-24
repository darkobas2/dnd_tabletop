extends "res://tests/lib/assertions.gd"

## A monster's stat block at the table (StatBlockDialog): defenses, traits, spellcasting, the live numbers; a creature
## with no stat block; the player's real name in the initiative list.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	reset_sandbox()
	section("stat block")
	var z := CreatureState.new()
	z.name = "Zombie 2"
	z.ac = 8
	z.hp = 9
	z.hp_max = 15
	z.conditions.append("Prone")
	var m := AttackMath.monster_of(z, "srd-5.2.1")
	check(str(m.get("id", "")) == "zombie", "Zombie 2 is the Zombie's stat block")
	var d := StatBlockDialog.new()
	root.add_child(d)
	check(d.open_for(z, m), "opens")
	var txt := d.text.get_parsed_text()
	check(txt.contains("Zombie 2") and txt.contains("HP 9 / 15") and txt.contains("AC 8") and txt.contains("Prone"), "the live AC, HP and conditions")
	check(txt.contains("Immune Poison") and txt.contains("Condition immunities Exhaustion, Poisoned"), "its immunities")
	check(txt.contains("Undead Fortitude") and txt.contains("unless the damage is Radiant"), "its traits (Undead Fortitude)")
	check(txt.contains("Slam") and txt.contains("CON 16 (+3)") and txt.contains("Darkvision 60 ft"), "actions, abilities, senses")
	var p := CreatureState.new()
	p.name = "Priest"
	var pm := AttackMath.monster_of(p, "srd-5.2.1")
	var ptxt := StatBlockDialog.bbcode(p, pm)
	check(ptxt.contains("Spellcasting") and ptxt.contains("Spirit Guardians") and ptxt.contains("spell save DC 13"), "the spells it casts")
	check(StatBlockDialog.bbcode(p, AttackMath.monster_of(p, "srd-5.1")).contains("Spellcasting"), "the 2014 stat block too")
	var odd := CreatureState.new()
	odd.name = "Mr. Whiskers"
	odd.notes = "A [cat] with opinions"
	var otxt := StatBlockDialog.bbcode(odd, AttackMath.monster_of(odd, "srd-5.2.1"))
	check(otxt.contains("No stat block matches") and StatBlockDialog.bbcode(odd, {}).contains("[lb]cat]"), "no stat block: says so, with its notes")
	d.queue_free()

	section("the player's name in the initiative list")
	var enc := EncounterState.new()
	var pc := CreatureState.new()
	pc.name = "Mira"
	pc.is_player = true
	enc.add_creature(pc, false)
	var gob := CreatureState.new()
	gob.name = "Goblin"
	enc.add_creature(gob, false)
	var panel := InitiativePanel.new()
	panel.player_of = func(c: CreatureState) -> String: return "Ana" if c.name == "Mira" else "Bob"
	root.add_child(panel)
	panel.bind_encounter(enc)
	for i in 3:
		await process_frame
	var row_of := func(c: CreatureState) -> Dictionary: return panel._rows.get(c.id, {})
	check(not row_of.call(pc).is_empty() and (row_of.call(pc)["name"] as Label).text.begins_with("Mira  (Ana)"), "Mira  (Ana)")
	check(((row_of.call(pc)["panel"] as Control).tooltip_text).begins_with("Player: Ana"), "and in its tooltip")
	check((row_of.call(gob)["name"] as Label).text == "Goblin", "a monster gets no player")
	panel.queue_free()
	finish()
