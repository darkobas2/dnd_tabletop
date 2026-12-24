class_name DmRules
extends RefCounted

## The AI DM's rules work on an EncounterState, with the game's own rules code (AttackMath, MonsterFields): a creature's
## stat block, a monster's attack (to hit against AC, Advantage from the situation, cover, damage after resistances), a
## save action, monsters' saving throws and a new monster from the SRD. Results are logged like the DM's attack dialog.

const ABILITIES := ["STR", "DEX", "CON", "INT", "WIS", "CHA"]

var enc: EncounterState
var ruleset := RulesDB.DEFAULT_RULESET
var rng: RandomNumberGenerator = null


func _init(p_enc: EncounterState) -> void:
	enc = p_enc


## A monster's stat block for the model: {} for a creature without one.
func details(c: CreatureState) -> Dictionary:
	var m := AttackMath.monster_of(c, ruleset)
	if m.is_empty():
		return {}
	var out := {"stat_block": str(m.get("name", "")), "cr": m.get("cr", ""), "ac": c.ac, "hp": "%d/%d" % [c.hp, c.hp_max],
		"speed": m.get("speed", {}), "abilities": m.get("abilities", {}), "saves": m.get("saves", {})}
	for k in ["skills", "senses", "languages", "immunities", "resistances", "vulnerabilities", "condition_immunities"]:
		if m.has(k) and not (m[k] is Array and (m[k] as Array).is_empty()):
			out[k] = m[k]
	for sec in ["traits", "actions", "bonus_actions", "reactions", "legendary_actions"]:
		var list: Array = m.get(sec, []) if m.get(sec) is Array else []
		if not list.is_empty():
			out[sec] = list.map(func(a: Variant) -> String:
				return "%s: %s" % [a.get("name", ""), a.get("text", "")] if a is Dictionary else str(a))
	out["attacks"] = attacks(c).map(func(o: Dictionary) -> String:
		return "%s (%s%s)" % [o["name"], AttackMath.summary(o), ", %d per Multiattack" % int(o["count"]) if int(o.get("count", 1)) > 1 else ""])
	return out


func attacks(c: CreatureState) -> Array[Dictionary]:
	return AttackMath.monster_attacks(AttackMath.monster_of(c, ruleset))


## The attack named [param attack_name] (any case; "" = the first) of [param c]; {} when it has none such.
func find_attack(c: CreatureState, attack_name: String) -> Dictionary:
	var list := attacks(c)
	var want := attack_name.strip_edges().to_lower()
	for o in list:
		if want == "" or str(o["name"]).to_lower() == want or str(o["name"]).to_lower().begins_with(want):
			return o
	return {}


## Rolls [param count] attacks (0 = the Multiattack count) and deals the damage: {ok, error, text, damage, hits}.
## [param mode] "advantage" / "disadvantage" overrides the situation's.
func attack(attacker: CreatureState, target: CreatureState, attack_name: String, count: int = 0, mode: String = "") -> Dictionary:
	var o := find_attack(attacker, attack_name)
	if o.is_empty():
		return {"ok": false, "error": "%s has no attack called %s. Its attacks: %s." % [attacker.name, attack_name,
			", ".join(attacks(attacker).map(func(a: Dictionary) -> String: return a["name"]))]}
	if str(o.get("kind")) == "save":
		return {"ok": false, "error": "%s is a save action: use save_attack." % o["name"]}
	var dist := AttackMath.distance_ft(attacker, target)
	var reach := AttackMath.in_range(o, dist)
	if not reach["ok"]:
		return {"ok": false, "error": "%s cannot reach %s: %s." % [attacker.name, target.name, reach["why"]]}
	var sit := AttackMath.situation(attacker, target, o, AttackMath.foes_of(enc, attacker), {}, enc.effects)
	if str(sit.get("blocked", "")) != "":
		return {"ok": false, "error": "%s cannot attack: %s." % [attacker.name, sit["blocked"]]}
	var m := str(sit["mode"])
	if bool(reach["long"]):
		m = AttackMath.combine(m == "adv", true)
	if mode == "advantage":
		m = "adv"
	elif mode == "disadvantage":
		m = "dis"
	var cover_name := AttackMath.cover_between(attacker, target, enc.walls, enc.creatures)
	var n := count if count > 0 else maxi(1, int(o.get("count", 1)))
	var parts := PackedStringArray()
	var total := 0
	var hits := 0
	var any_crit := false
	for i in n:
		var r := AttackMath.roll_attack(o, Buffs.ac(target, ruleset), m, rng, int(AttackMath.COVER.get(cover_name, 0)), 0, 0,
			bool(sit.get("auto_crit", false)), 20, Buffs.attack_dice(attacker))
		var dmg := {}
		var after := {"total": 0}
		if r["hit"]:
			dmg = AttackMath.roll_damage(Buffs.with_damage(o, attacker, target), r["crit"], rng, "advantage" if m == "adv" else "")
			after = AttackMath.after_defenses(target, dmg["parts"], ruleset)
			total += int(after["total"])
			hits += 1
			any_crit = any_crit or bool(r["crit"])
		parts.append(AttackMath.result_text(o, target.name, r, dmg, int(after["total"]) if r["hit"] else -1))
	var why := PackedStringArray()
	for k in ["adv", "dis"]:
		for reason: Variant in sit[k]:
			why.append(("advantage: " if k == "adv" else "disadvantage: ") + str(reason))
	if cover_name != "":
		why.append(cover_name + " cover")
	var types := []
	for p: Dictionary in o.get("damage", []):
		types.append(str(p.get("type", "")))
	var fort := AttackMath.fortitude(target, total, types, any_crit, ruleset, rng)
	if str(fort["text"]) != "":
		parts.append(str(fort["text"]))
	total = int(fort["amount"])
	var text := "%s: %s" % [attacker.name, "; ".join(parts)]
	enc.log_event("attack", text, {"id": attacker.id, "target": target.id, "attack": o["name"], "damage": total,
		"missile": AttackMath.missile(o), "count": n, "source": "ai_dm"})
	if total > 0:
		enc.damage(target.id, total, any_crit)
	return {"ok": true, "error": "", "text": text, "damage": total, "hits": hits, "of": n, "situation": ", ".join(why)}


## A save action of [param attacker] against [param targets]: the damage is rolled once; monsters roll their saves now
## and take theirs; players are left to roll ({players: [{name, id}], dc, ability, full, half}).
func save_attack(attacker: CreatureState, targets: Array, attack_name: String) -> Dictionary:
	var o := find_attack(attacker, attack_name)
	if o.is_empty() or str(o.get("kind")) != "save":
		return {"ok": false, "error": "%s has no save action called %s." % [attacker.name, attack_name]}
	var sv: Dictionary = o["save"]
	var dc := int(sv.get("dc", 10))
	var dmg := AttackMath.roll_damage(o, false, rng)
	var half := bool(sv.get("half", false))
	var lines := PackedStringArray()
	var players := []
	for t: CreatureState in targets:
		var full := int(AttackMath.after_defenses(t, dmg["parts"], ruleset)["total"])
		if t.is_player:
			players.append({"id": t.id, "name": t.name, "damage_if_failed": full, "damage_if_saved": floori(full / 2.0) if half else 0})
			continue
		var s := AttackMath.roll_save(t, str(sv["ability"]), dc, {}, rng)
		var amount := full if not s["saved"] else (floori(full / 2.0) if half else 0)
		var fort := AttackMath.fortitude(t, amount, (dmg["parts"] as Array).map(func(p: Dictionary) -> String: return str(p.get("type", ""))),
			false, ruleset, rng)
		amount = int(fort["amount"])
		lines.append("%s %s %d (%d damage%s)" % [t.name, "saves" if s["saved"] else "fails", int(s["total"]), amount,
			"; " + str(fort["text"]) if bool(fort["applies"]) else ""])
		if amount > 0:
			enc.damage(t.id, amount)
	var text := "%s: %s DC %d %s save, %d damage — %s" % [attacker.name, o["name"], dc, sv["ability"], int(dmg["total"]),
		", ".join(lines) if not lines.is_empty() else "the players roll"]
	enc.log_event("attack", text, {"id": attacker.id, "attack": o["name"], "source": "ai_dm"})
	return {"ok": true, "error": "", "text": text, "dc": dc, "ability": sv["ability"], "players_to_roll": players}


## Saving throws of monsters: [{name, total, saved}] (logged).
func saves(targets: Array, ability: String, dc: int) -> Array:
	var out := []
	for t: CreatureState in targets:
		var s := AttackMath.roll_save(t, ability, dc, {}, rng)
		var b: Variant = s["bonus"] if s["bonus"] != null else stat_block_save(t, ability)
		if s["bonus"] == null and b != null and not bool(s.get("auto_fail", false)):
			var nat := int(s["d20"]) if int(s["d20"]) > 0 else (rng.randi_range(1, 20) if rng != null else randi_range(1, 20))
			s = {"d20": nat, "total": nat + int(b), "saved": nat + int(b) >= dc, "bonus": b}
		out.append({"name": t.name, "total": int(s["total"]), "saved": bool(s["saved"]),
			"bonus_known": s["bonus"] != null})
		enc.log_event("dice", "%s: %s save %d vs DC %d: %s" % [t.name, ability, int(s["total"]), dc,
			"success" if s["saved"] else "failure"], {"total": s["total"], "roller": t.name, "source": "ai_dm"})
	return out


## Rules text for [param query]: the core rules' sections, conditions, spells, class features, feats, weapons and
## monsters whose name matches (best first, at most [param limit]): [{kind, name, text}].
func look_up(query: String, limit: int = 3) -> Array:
	var q := query.strip_edges().to_lower()
	if q == "":
		return []
	var exact := []
	var partial := []
	var add := func(kind: String, rule_name: String, text: String) -> void:
		var n := rule_name.to_lower()
		var hit := {"kind": kind, "name": rule_name, "text": text.strip_edges().left(1800)}
		if n == q:
			exact.append(hit)
		elif n.contains(q) or (q.length() > 3 and q.contains(n)):
			partial.append(hit)
	for sec in DmPrompt.core_rules().split("\n## "):
		var lines := sec.split("\n", true, 1)
		if lines.size() == 2:
			add.call("core rules", lines[0].trim_prefix("# ").strip_edges(), lines[1])
	for c: String in ConditionCatalog.names():
		add.call("condition", c, ConditionCatalog.description_of(c))
	var db := RulesDB.load_ruleset(ruleset)
	for id in db.spell_ids():
		var sp := db.spell(id)
		add.call("spell", str(sp.get("name", id)), "Level %s %s; casting time %s; range %s; duration %s%s.\n%s%s" % [
			sp.get("level", 0), sp.get("school", ""), sp.get("cast", ""), sp.get("range", ""), sp.get("duration", ""),
			"; concentration" if sp.get("concentration", false) else "", sp.get("text", ""),
			"\nAt higher levels: " + str(sp["higher"]) if str(sp.get("higher", "")) != "" else ""])
	for kind in ["features", "feats", "weapons"]:
		for id in db.ids_of(kind):
			var r: Dictionary = db.feature(id) if kind == "features" else (db.feat(id) if kind == "feats" else db.weapon(id))
			var text := str(r.get("text", "")) if kind != "weapons" else JSON.stringify(r)
			add.call(kind.trim_suffix("s"), str(r.get("name", id)), text)
	var out := exact + partial
	if out.size() < limit:
		var m := AttackMath.monster_named(query.strip_edges(), ruleset)
		if not m.is_empty():
			out.append({"kind": "monster", "name": str(m.get("name", "")), "text": "Use creature_details for a creature on the map; CR %s, AC %s, HP %s." % [m.get("cr", ""), m.get("ac", ""), m.get("hp", "")]})
	return out.slice(0, limit)


## Skill or ability checks of monsters ([param check]: a skill id like "stealth", or STR...CHA): [{name, total, bonus}]
## (logged; their stat block's skill bonus, else the ability modifier).
func checks(targets: Array, check: String) -> Array:
	var out := []
	var key := check.strip_edges().to_lower().replace(" ", "-")
	var db := RulesDB.load_ruleset(ruleset)
	for t: CreatureState in targets:
		var m := AttackMath.monster_of(t, ruleset)
		var skills: Dictionary = m.get("skills", {}) if m.get("skills") is Dictionary else {}
		var ab: Dictionary = m.get("abilities", {}) if m.get("abilities") is Dictionary else {}
		var bonus := 0
		var label := key
		if key in db.skill_ids():
			label = db.skill_name(key)
			bonus = int(skills[key]) if skills.has(key) else MonsterIndex.modifier(Coerce.to_int(ab.get(db.skill_ability(key)), 10))
		else:
			var a := key.to_upper().left(3)
			label = "%s check" % a
			bonus = MonsterIndex.modifier(Coerce.to_int(ab.get(a), 10))
		var nat := rng.randi_range(1, 20) if rng != null else randi_range(1, 20)
		out.append({"name": t.name, "total": nat + bonus, "bonus": bonus, "stat_block": not m.is_empty()})
		enc.log_event("dice", "%s: %s %d" % [t.name, label, nat + bonus], {"total": nat + bonus, "roller": t.name, "vis": "dm",
			"source": "ai_dm"})
	return out


## The save bonus of the stat block a creature is named after (one not linked to it), else null.
func stat_block_save(c: CreatureState, ability: String) -> Variant:
	var m := AttackMath.monster_of(c, ruleset)
	if m.is_empty():
		return null
	var sv: Dictionary = m.get("saves", {}) if m.get("saves") is Dictionary else {}
	if sv.has(ability):
		return int(sv[ability])
	var ab: Dictionary = m.get("abilities", {}) if m.get("abilities") is Dictionary else {}
	return MonsterIndex.modifier(Coerce.to_int(ab.get(ability), 10))


## [param count] creatures of the SRD monster [param monster_name] from [param cell] on (free cells nearby), with the
## DM's token for it: {ok, error, ids, names}.
func add_monster(monster_name: String, cell: Vector2i, count: int, hidden: bool) -> Dictionary:
	var m := AttackMath.monster_named(monster_name.strip_edges(), ruleset)
	if m.is_empty():
		var found := RulesDB.load_ruleset(ruleset).search_monsters(monster_name)
		if not found.is_empty():
			m = found[0]
	if m.is_empty():
		return {"ok": false, "error": "No SRD monster called %s." % monster_name}
	var fields := MonsterFields.creature_fields(m, ruleset)
	fields["token_path"] = MonsterTokens.find(str(m.get("name", "")))
	var base := str(m.get("name", "Monster"))
	var taken := enc.creatures.filter(func(c: CreatureState) -> bool: return AttackMath.base_name(c.name) == base).size()
	var ids := []
	var names := []
	var occupied := enc.occupied_cells()
	for i in clampi(count, 1, 12):
		var c := CreatureState.from_dict(fields)
		c.id = CreatureState.generate_uuid()
		c.name = base if taken + count <= 1 else "%s %d" % [base, taken + i + 1]
		c.position = _free_cell(cell, c.get_footprint(), occupied)
		c.is_visible = not hidden
		for f in c.footprint_cells():
			occupied[f] = c.id
		if enc.add_creature(c):
			ids.append(c.id)
			names.append(c.name)
	return {"ok": not ids.is_empty(), "error": "" if not ids.is_empty() else "Could not add %s." % base, "ids": ids, "names": names}


func _free_cell(near: Vector2i, size: int, occupied: Dictionary) -> Vector2i:
	for r in 8:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var p := near + Vector2i(dx, dy)
				if _fits(p, size, occupied):
					return p
	return near


func _fits(p: Vector2i, size: int, occupied: Dictionary) -> bool:
	if p.x < 0 or p.y < 0 or p.x + size > enc.dims.x or p.y + size > enc.dims.y:
		return false
	for dy in size:
		for dx in size:
			var q := p + Vector2i(dx, dy)
			if occupied.has(q) or enc.has_wall(q):
				return false
	return true
