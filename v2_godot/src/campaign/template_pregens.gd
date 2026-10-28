class_name TemplatePregens
extends RefCounted

## A ready-made campaign's characters (pregens.json): one build per ruleset, made by the rules engine the way the
## new-character wizard makes a character (the first level's picks, then every later level's, then the spells of the
## character's level), checked strictly (a DM may override a rule; a ready-made character may not), and created as
## ordinary characters for a new campaign's party.

const FILE := "pregens.json"
const FORMAT_PREFIX := "v2-pregens/"
## How a build's ability scores were made (CharacterBuilder.score_problems checks them).
const METHODS: PackedStringArray = ["standard", "point_buy"]
## SRD armor: base AC, the DEX modifier it adds (-1: all of it, 2: at most +2, 0: none), its category and the Strength it
## needs.
const ARMOR := {
	"padded": {"name": "Padded Armor", "base": 11, "dex": -1, "category": "light", "str": 0},
	"leather": {"name": "Leather Armor", "base": 11, "dex": -1, "category": "light", "str": 0},
	"studded-leather": {"name": "Studded Leather Armor", "base": 12, "dex": -1, "category": "light", "str": 0},
	"hide": {"name": "Hide Armor", "base": 12, "dex": 2, "category": "medium", "str": 0},
	"chain-shirt": {"name": "Chain Shirt", "base": 13, "dex": 2, "category": "medium", "str": 0},
	"scale-mail": {"name": "Scale Mail", "base": 14, "dex": 2, "category": "medium", "str": 0},
	"breastplate": {"name": "Breastplate", "base": 14, "dex": 2, "category": "medium", "str": 0},
	"half-plate": {"name": "Half Plate Armor", "base": 15, "dex": 2, "category": "medium", "str": 0},
	"ring-mail": {"name": "Ring Mail", "base": 14, "dex": 0, "category": "heavy", "str": 0},
	"chain-mail": {"name": "Chain Mail", "base": 16, "dex": 0, "category": "heavy", "str": 13},
	"splint": {"name": "Splint Armor", "base": 17, "dex": 0, "category": "heavy", "str": 15},
	"plate": {"name": "Plate Armor", "base": 18, "dex": 0, "category": "heavy", "str": 15},
}
const SHIELD_AC := 2
## Level-up options that bring armor training (2024: Divine Order, Primal Order).
const OPTION_ARMOR := {"protector": ["heavy"], "warden": ["medium"]}
const FEAT_ABILITIES: PackedStringArray = ["INT", "WIS", "CHA"]
const ID_PATTERN := "^[a-z0-9]+(-[a-z0-9]+)*$"


## {ok, exists, data, error} of the template's pregens.json; a template without one is ok and not "exists".
static func load_for(id: String) -> Dictionary:
	var path := CampaignTemplate.template_dir(id).path_join(FILE)
	if not FileAccess.file_exists(path):
		return {"ok": true, "exists": false, "data": {}, "error": ""}
	var parsed := JsonCodec.parse(FileAccess.get_file_as_string(path))
	if not parsed["ok"] or typeof(parsed["data"]) != TYPE_DICTIONARY:
		return {"ok": false, "exists": true, "data": {}, "error": "%s: %s" % [path, str(parsed.get("error", "not a JSON object"))]}
	var data: Dictionary = parsed["data"]
	if not Coerce.to_str(data.get("format"), "").begins_with(FORMAT_PREFIX):
		return {"ok": false, "exists": true, "data": data, "error": "%s is no file of ready-made characters" % path}
	return {"ok": true, "exists": true, "data": data, "error": ""}


## The characters of a pregens.json in order.
static func characters(data: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Variant in (data["characters"] if typeof(data.get("characters")) == TYPE_ARRAY else []):
		if typeof(c) == TYPE_DICTIONARY:
			out.append(c)
	return out


## The template's characters that have a build for [param ruleset].
static func for_ruleset(id: String, ruleset: String) -> Array[Dictionary]:
	var r := load_for(id)
	var out: Array[Dictionary] = []
	if r["ok"]:
		for c in characters(r["data"]):
			if not build_of(c, ruleset).is_empty():
				out.append(c)
	return out


static func build_of(c: Dictionary, ruleset: String) -> Dictionary:
	var builds: Variant = c.get("builds")
	if typeof(builds) == TYPE_DICTIONARY and typeof((builds as Dictionary).get(ruleset)) == TYPE_DICTIONARY:
		return builds[ruleset]
	return {}


## "Brannoc Hale (Human Fighter 3)".
static func label(c: Dictionary, ruleset: String, db: RulesDB) -> String:
	var b := build_of(c, ruleset)
	var name := Coerce.to_str(c.get("name"), "?")
	if b.is_empty() or db == null:
		return name
	var species := str(db.species_record(Coerce.to_str(b.get("species"), "")).get("name", ""))
	var klass := CharacterRecord.class_label(Coerce.to_str(b.get("class"), ""), db)
	return "%s (%s %s %d)" % [name, species, klass, Coerce.to_int(b.get("level"), 1)] if species != "" \
		else "%s (%s %d)" % [name, klass, Coerce.to_int(b.get("level"), 1)]


## The character as the rules engine makes it: {record, problems, levels: [{level, choices}], spells (SpellLists
## sections at its level)}. [param id]: the record's id; [param sprite]: the file it shows.
static func make(id: String, c: Dictionary, ruleset: String, db: RulesDB, sprite: String = "") -> Dictionary:
	var out := {"record": {}, "problems": PackedStringArray(), "levels": [], "spells": []}
	var problems: PackedStringArray = out["problems"]
	var b := build_of(c, ruleset)
	if b.is_empty() or db == null:
		problems.append("no build for %s" % ruleset)
		return out
	_check_basics(b, db, problems)
	if not problems.is_empty():
		return out
	var cid := Coerce.to_str(b.get("class"), "")
	var sub := Coerce.to_str(b.get("subclass"), "")
	var level := clampi(Coerce.to_int(b.get("level"), 1), 1, db.max_level())
	var at_sub := CharacterBuilder.subclass_level(db, cid)
	if sub != "" and level < at_sub:
		problems.append("the subclass comes at level %d" % at_sub)
	var picks := _level_picks(b, level, problems)
	var f := {"name": Coerce.to_str(c.get("name"), "").strip_edges(), "player": "", "sprite": sprite,
		"species": Coerce.to_str(b.get("species"), ""), "lineage": Coerce.to_str(b.get("lineage"), ""),
		"background": Coerce.to_str(b.get("background"), ""), "background_increases": b.get("background_increases", {}),
		"class": cid, "subclass": sub, "level": 1, "scores": b.get("scores", {}), "hp_method": "fixed"}
	var first := CharacterCreation.first_level_plan(f, db)
	var first_picks: Dictionary = (picks.get(1, {}) as Dictionary).duplicate(true)
	var base := CharacterModel.new(CharacterCreation.base_record(id, f, db), db)
	var with_sub := first_picks.duplicate(true)
	if at_sub <= 1 and _offers_subclass(first):
		with_sub["subclass"] = sub
	_add(problems, 1, LevelUpPlan.validate(base, _feature_plan(first), with_sub))
	_add(problems, 1, _repeats(base, _feature_plan(first), first_picks))
	(out["levels"] as Array).append({"level": 1, "choices": _with_options(base, _feature_plan(first), cid)})
	var rec := CharacterCreation.build(id, f, db, first_picks, {})
	for lv in range(2, level + 1):
		var before := CharacterModel.new(rec, db)
		var plan := LevelUpPlan.plan(before, cid, sub if lv == at_sub else "")
		var choices: Dictionary = (picks.get(lv, {}) as Dictionary).duplicate(true)
		if _offers_subclass(plan):
			choices["subclass"] = sub
		_add(problems, lv, LevelUpPlan.validate(before, _feature_plan(plan), choices))
		_add(problems, lv, _repeats(before, _feature_plan(plan), choices))
		(out["levels"] as Array).append({"level": lv, "choices": _with_options(before, _feature_plan(plan), cid)})
		rec = LevelUp.take(rec, plan, {"method": "fixed"}, choices, db)
	rec.erase(LevelUp.UNDO_KEY)
	var model := CharacterModel.new(rec, db)
	var secs := SpellLists.sections(model)
	out["spells"] = secs
	var spells: Dictionary = b["spells"] if typeof(b.get("spells")) == TYPE_DICTIONARY else {}
	_check_spells(spells, secs, db, problems)
	if not spells.is_empty():
		rec = SpellLists.apply(rec, spells)
	model = CharacterModel.new(rec, db)
	var armor := Coerce.to_str(b.get("armor"), "")
	var shield := Coerce.to_bool(b.get("shield"), false)
	_check_armor(model, armor, shield, problems)
	if armor != "" or shield:
		(rec["overrides"] as Dictionary)["ac"] = armor_class(model, armor, shield)
	model = CharacterModel.new(rec, db)
	if Coerce.to_num(b.get("hp")) == null or Coerce.to_int(b.get("hp"), 0) != model.hp_max():
		problems.append("HP %s stated, the rules give %d" % [str(b.get("hp", "none")), model.hp_max()])
	if Coerce.to_num(b.get("ac")) == null or Coerce.to_int(b.get("ac"), 0) != model.armor_class():
		problems.append("AC %s stated, the rules give %d" % [str(b.get("ac", "none")), model.armor_class()])
	rec["equipment"] = Coerce.to_str(b.get("equipment"), "")
	rec["backstory"] = Coerce.to_str(c.get("backstory"), "")
	(rec["advancement"] as Dictionary)["xp"] = db.xp_for_level(level)
	rec["state"] = CharacterRecord.empty_state(model.hp_max())
	out["record"] = rec
	return out


## The AC the character has in [param armor] (an ARMOR id, "" = none) with or without a shield: the armor's base and
## DEX, +2 for the shield, +1 with the Defense fighting style while armored; unarmored the best of the rules' options.
static func armor_class(model: CharacterModel, armor: String, shield: bool) -> int:
	if armor == "":
		var best := 0
		for opt in model.ac_options():
			best = maxi(best, int(opt["value"]) + (SHIELD_AC if shield and bool(opt["shield"]) else 0))
		return best
	var a: Dictionary = ARMOR.get(armor, {"base": 10, "dex": -1})
	var dex := model.ability_mod("DEX")
	var cap := int(a["dex"])
	var ac := int(a["base"]) + (dex if cap < 0 else (mini(dex, cap) if cap > 0 else 0))
	if shield:
		ac += SHIELD_AC
	if str(model.choice(model.primary_class(), "fighting_style")) == "defense":
		ac += 1
	return ac


## The armor categories the character is trained in ("light", "medium", "heavy", "shields").
static func armor_training(model: CharacterModel) -> PackedStringArray:
	var out := PackedStringArray()
	var listed: Variant = model.db.class_record(model.primary_class()).get("armor")
	for a: Variant in (listed if typeof(listed) == TYPE_ARRAY else []):
		out.append(str(a))
	for g in model.grants():
		for a: Variant in (g["grant"] as Dictionary).get("armor", []):
			out.append(str(a))
	for e in model.level_log():
		var picks: Variant = e.get("choices")
		for v: Variant in ((picks as Dictionary).values() if typeof(picks) == TYPE_DICTIONARY else []):
			if typeof(v) == TYPE_STRING and OPTION_ARMOR.has(str(v)):
				out.append_array(PackedStringArray(OPTION_ARMOR[str(v)]))
	return out


## TemplateCheck's part: the template's pregens.json against the rules of each of its rulesets and the DM's
## player_sprites ([param sprites_dir], unchecked when the folder is missing). Appends to [param errors].
static func check(t: Dictionary, dbs: Dictionary, sprites_dir: String, errors: PackedStringArray) -> void:
	var r := load_for(Coerce.to_str(t.get("id"), ""))
	if not r["exists"]:
		return
	if not r["ok"]:
		errors.append(str(r["error"]))
		return
	check_characters(t, characters(r["data"]), dbs, sprites_dir, errors)


## check() of a list of characters (pregens.json's "characters").
static func check_characters(t: Dictionary, list: Array[Dictionary], dbs: Dictionary, sprites_dir: String,
		errors: PackedStringArray) -> void:
	var id := Coerce.to_str(t.get("id"), "")
	var sizes := CampaignTemplate.party_range(t)
	if list.size() < sizes.y:
		errors.append("%s: %d ready-made characters for parties of up to %d" % [id, list.size(), sizes.y])
	var npc := {}
	for e in CampaignTemplate.encounters(t):
		for g: Variant in (e["data"]["monsters"] if typeof((e["data"] as Dictionary).get("monsters")) == TYPE_ARRAY else []):
			var tok := Coerce.to_str((g as Dictionary).get("token"), "") if typeof(g) == TYPE_DICTIONARY else ""
			if tok != "":
				npc[tok] = str((e["data"] as Dictionary).get("title", ""))
	var seen := {}
	var level := CampaignTemplate.level_range(t).x
	var check_files := DirAccess.dir_exists_absolute(sprites_dir)
	for c in list:
		var name := Coerce.to_str(c.get("name"), "").strip_edges()
		var where := "%s: ready-made %s" % [id, name if name != "" else "(unnamed)"]
		var key := Coerce.to_str(c.get("id"), "")
		if not RegEx.create_from_string(ID_PATTERN).search(key):
			errors.append("%s: id %s: lower-case words joined by '-'" % [where, JSON.stringify(key)])
		var sprite := Coerce.to_str(c.get("sprite"), "")
		for k: String in ["id:" + key, "name:" + name.to_lower(), "sprite:" + sprite]:
			if seen.has(k):
				errors.append("%s: another ready-made character has the same %s" % [where, k.get_slice(":", 0)])
			seen[k] = true
		if name == "":
			errors.append("%s: no name" % where)
		if sprite == "" or sprite.contains("/"):
			errors.append("%s: the sprite must be a file of player_sprites" % where)
		elif npc.has(sprite):
			errors.append("%s: %s is a creature's token in %s (one face for two figures)" % [where, sprite, npc[sprite]])
		elif check_files and not FileAccess.file_exists(sprites_dir.path_join(sprite)):
			errors.append("%s: %s is not in player_sprites" % [where, sprite])
		for rs in CampaignTemplate.rulesets(t):
			if not dbs.has(rs):
				continue
			if build_of(c, rs).is_empty():
				errors.append("%s: no build for %s" % [where, rs])
				continue
			if Coerce.to_int(build_of(c, rs).get("level"), 0) != level:
				errors.append("%s (%s): level %s, the template starts at %d" % [where, rs, str(build_of(c, rs).get("level")), level])
			for p in make("c_check", c, rs, dbs[rs], sprite)["problems"]:
				errors.append("%s (%s): %s" % [where, rs, p])


## Creates the first [param count] characters of [param t] that have a [param ruleset] build in the character store, in
## the template's order: their ids. Every character shows a sprite of its own: one another character shows already is
## copied as the new one's own pc_ file (PortraitFiles), as the wizard does. What was left out goes to [param warnings].
static func install(t: Dictionary, ruleset: String, count: int, warnings: Array) -> PackedStringArray:
	var ids := PackedStringArray()
	if count < 1:
		return ids
	var id := Coerce.to_str(t.get("id"), "")
	var list := for_ruleset(id, ruleset)
	if list.is_empty():
		return ids
	var db := RulesDB.load_ruleset(ruleset)
	var records := CharacterStore.list()
	var taken := {}
	for r in records:
		if Coerce.to_str(r.get("sprite"), "") != "":
			taken[Coerce.to_str(r.get("sprite"), "")] = true
	var used := PortraitFiles.used_names(records)
	for c in list.slice(0, count):
		var name := Coerce.to_str(c.get("name"), "?")
		var cid := CharacterStore.new_id()
		var sprite := Coerce.to_str(c.get("sprite"), "")
		var src := PortraitFiles.sprites_dir().path_join(sprite)
		if sprite == "" or not FileAccess.file_exists(src):
			warnings.append("%s was not added: the sprite %s is not in player_sprites" % [name, sprite])
			continue
		var copy := ""
		if taken.has(sprite):
			copy = PortraitFiles.token_file_name(cid, name, taken.keys() + used)
			var img: Variant = MediaFiles.load_image_file(src).get("image")
			if not img is Image or PortraitFiles.write_token(copy, img, false) == "":
				warnings.append("%s was not added: %s is another character's sprite and its copy was not written (%s)" % [
					name, sprite, PortraitFiles.last_error if img is Image else "the sprite cannot be read"])
				continue
		var made := make(cid, c, ruleset, db, copy if copy != "" else sprite)
		var rec: Dictionary = made["record"]
		if rec.is_empty():
			warnings.append("%s was not added: %s" % [name, "; ".join(made["problems"])])
		else:
			(rec["advancement"] as Dictionary)["mode"] = Coerce.to_str(t.get("advancement"), "milestone")
			rec[TemplateInstaller.KEY] = {"id": id, "character": Coerce.to_str(c.get("id"), "")}
			if CharacterStore.create(rec).is_empty():
				warnings.append("%s was not added: %s" % [name, CharacterStore.last_error])
				rec = {}
		if rec.is_empty():
			if copy != "":
				PortraitFiles.remove_files(PackedStringArray([PortraitFiles.sprites_dir().path_join(copy)]))
			continue
		taken[Coerce.to_str(rec.get("sprite"), "")] = true
		used.append(Coerce.to_str(rec.get("sprite"), ""))
		ids.append(cid)
	return ids


## What a build still needs, for writing one: per level the choices with their counts and options, then the spell lists
## with their counts, the HP and AC the rules give and every problem.
static func outline(c: Dictionary, ruleset: String, db: RulesDB) -> PackedStringArray:
	var out := PackedStringArray()
	var made := make("c_outline", c, ruleset, db, Coerce.to_str(c.get("sprite"), ""))
	for lv: Dictionary in made["levels"]:
		var parts := PackedStringArray()
		for ch: Dictionary in lv["choices"]:
			var ids: PackedStringArray = ch.get("ids", PackedStringArray())
			parts.append("%s ×%d%s" % [str(ch.get("key", ch.get("type", ""))), Coerce.to_int(ch.get("count"), 1),
				(" of " + ", ".join(ids)) if not ids.is_empty() else ""])
		out.append("level %d picks: %s" % [int(lv["level"]), "; ".join(parts) if not parts.is_empty() else "none"])
	for sec: Dictionary in made["spells"]:
		var parts := PackedStringArray()
		for part: Dictionary in sec["parts"]:
			parts.append("%s %s%d" % [part["key"], "≥" if bool(part["at_least"]) else "", int(part["count"])])
		out.append("spells %s (%s): %s" % [sec["id"], ", ".join(PackedStringArray(sec["lists"])), ", ".join(parts)])
	var rec: Dictionary = made["record"]
	if not rec.is_empty():
		var m := CharacterModel.new(rec, db)
		out.append("HP %d · AC %d · speed %d" % [m.hp_max(), m.armor_class(), m.speed()])
	for p: String in made["problems"]:
		out.append("problem: " + p)
	return out


## Ids, ability scores, origin increases: what the engine needs before it can build anything.
static func _check_basics(b: Dictionary, db: RulesDB, problems: PackedStringArray) -> void:
	var sid := Coerce.to_str(b.get("species"), "")
	var sp := db.species_record(sid)
	if sp.is_empty():
		problems.append("unknown species %s" % JSON.stringify(sid))
	else:
		var lid := Coerce.to_str(b.get("lineage"), "")
		var lineages: Array = sp["lineages"] if typeof(sp.get("lineages")) == TYPE_ARRAY else []
		if lineages.is_empty() and lid != "":
			problems.append("%s has no lineage %s" % [sp.get("name", sid), lid])
		elif not lineages.is_empty() and db.lineage(sid, lid).is_empty():
			problems.append("%s needs one of its lineages (%s)" % [sp.get("name", sid), ", ".join(PackedStringArray(lineages.map(
				func(l: Variant) -> String: return str((l as Dictionary).get("id", "")) if typeof(l) == TYPE_DICTIONARY else str(l))))])
	var bg_id := Coerce.to_str(b.get("background"), "")
	var bg := db.background(bg_id)
	if bg.is_empty():
		problems.append("unknown background %s" % JSON.stringify(bg_id))
	var cid := Coerce.to_str(b.get("class"), "")
	if db.class_record(cid).is_empty():
		problems.append("unknown class %s" % JSON.stringify(cid))
	else:
		var sub := Coerce.to_str(b.get("subclass"), "")
		if sub != "" and not sub in db.subclass_ids_for(cid):
			problems.append("%s is no %s subclass" % [sub, cid])
	var method := Coerce.to_str(b.get("method"), "")
	var scores: Variant = b.get("scores")
	if not method in METHODS:
		problems.append("ability scores by %s: one of %s" % [JSON.stringify(method), ", ".join(METHODS)])
	elif typeof(scores) != TYPE_DICTIONARY or CharacterModel.ABILITIES.any(func(ab: String) -> bool:
			return Coerce.to_num((scores as Dictionary).get(ab)) == null):
		problems.append("scores need all six abilities")
	else:
		for p in CharacterBuilder.score_problems(method, scores):
			problems.append(p)
	var inc: Dictionary = b["background_increases"] if typeof(b.get("background_increases")) == TYPE_DICTIONARY else {}
	if str(db.rule("origin_bonuses", "background")) != "background":
		if not inc.is_empty():
			problems.append("background increases are no rule of %s (the species gives them)" % db.id)
	elif not bg.is_empty():
		var allowed := PackedStringArray(bg.get("abilities", []))
		var values := []
		for ab: Variant in inc:
			values.append(Coerce.to_int(inc[ab], 0))
			if not str(ab) in allowed:
				problems.append("%s gives no increase to %s" % [bg.get("name", bg_id), ab])
		values.sort()
		if values != [1, 2] and not (values == [1, 1, 1] and inc.size() == allowed.size()):
			problems.append("background increases: +2 and +1, or +1 to each of %s" % ", ".join(allowed))


## {level: picks} from the build's "picks" ({"1": {...}, "3": {...}}).
static func _level_picks(b: Dictionary, level: int, problems: PackedStringArray) -> Dictionary:
	var out := {}
	var raw: Variant = b.get("picks")
	if raw != null and typeof(raw) != TYPE_DICTIONARY:
		problems.append("picks must be an object keyed by level")
		return out
	for k: Variant in (raw if typeof(raw) == TYPE_DICTIONARY else {}):
		var lv := str(k).to_int() if str(k).is_valid_int() else 0
		if lv < 1 or lv > level or typeof(raw[k]) != TYPE_DICTIONARY:
			problems.append("picks for level %s, which the character does not take" % str(k))
			continue
		out[lv] = raw[k]
	return out


## The plan with only the choices a build picks itself: the subclass and every feature choice (spells are the
## build's "spells", for its level).
static func _feature_plan(plan: Dictionary) -> Dictionary:
	var out := plan.duplicate()
	var choices := []
	for c: Variant in plan.get("choices", []):
		if typeof(c) == TYPE_DICTIONARY and (str((c as Dictionary).get("type", "")) == "subclass"
				or not str((c as Dictionary).get("type", "")) in CharacterCreation.SPELL_TYPES):
			choices.append(c)
	out["choices"] = choices
	return out


## The plan's choices, each with the ids it may take ("ids", LevelUp.options()).
static func _with_options(model: CharacterModel, plan: Dictionary, class_id: String) -> Array:
	var out := []
	for c: Dictionary in plan.get("choices", []):
		var d := c.duplicate()
		var ids := PackedStringArray()
		for o in LevelUp.options(model, c, class_id):
			ids.append(str(o["id"]))
		d["ids"] = ids
		out.append(d)
	return out


## Picks the rules would not waste: a skill the character is proficient in already, or one option taken twice.
static func _repeats(model: CharacterModel, plan: Dictionary, picks: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for c: Dictionary in plan.get("choices", []):
		var key := str(c.get("key", c.get("type", "")))
		var picked: Array = picks[key] if typeof(picks.get(key)) == TYPE_ARRAY else []
		var seen := {}
		for p: Variant in picked:
			if seen.has(str(p)):
				out.append("%s: %s is chosen twice" % [key, p])
			seen[str(p)] = true
			if str(c.get("type", "")) == "skills" and model.skill_rank(str(p)) >= 1:
				out.append("%s: the character has %s already" % [key, model.db.skill_name(str(p))])
	return out


static func _offers_subclass(plan: Dictionary) -> bool:
	return (plan.get("choices", []) as Array).any(func(c: Variant) -> bool:
		return typeof(c) == TYPE_DICTIONARY and str((c as Dictionary).get("type", "")) == "subclass")


static func _check_spells(spells: Dictionary, secs: Array[Dictionary], db: RulesDB, problems: PackedStringArray) -> void:
	var known := {}
	for sec in secs:
		known[str(sec["id"])] = sec
	for sid: Variant in spells:
		if not known.has(str(sid)):
			problems.append("spells for %s, which gives the character no spells" % sid)
		elif typeof(spells[sid]) != TYPE_DICTIONARY:
			problems.append("spells of %s must be an object" % sid)
	for sec in secs:
		var mine: Dictionary = spells[sec["id"]] if typeof(spells.get(sec["id"])) == TYPE_DICTIONARY else {}
		if bool(sec["feat"]):
			if not Coerce.to_str(mine.get("list"), "") in PackedStringArray(sec["lists"]):
				problems.append("%s: its spell list is one of %s" % [sec["label"], ", ".join(PackedStringArray(sec["lists"]))])
			if not Coerce.to_str(mine.get("ability"), "") in FEAT_ABILITIES:
				problems.append("%s: its spellcasting ability is one of %s" % [sec["label"], ", ".join(FEAT_ABILITIES)])
	for w in SpellLists.warnings(db, secs, spells):
		problems.append(w)


static func _check_armor(model: CharacterModel, armor: String, shield: bool, problems: PackedStringArray) -> void:
	var training := armor_training(model)
	if armor != "":
		if not ARMOR.has(armor):
			problems.append("unknown armor %s (one of %s)" % [JSON.stringify(armor), ", ".join(PackedStringArray(ARMOR.keys()))])
			return
		var a: Dictionary = ARMOR[armor]
		if not str(a["category"]) in training:
			problems.append("%s needs %s armor training" % [a["name"], a["category"]])
		if model.ability_score("STR") < int(a["str"]):
			problems.append("%s needs Strength %d" % [a["name"], int(a["str"])])
	if shield and not "shields" in training:
		problems.append("a Shield needs shield training")


static func _add(problems: PackedStringArray, level: int, list: PackedStringArray) -> void:
	for w in list:
		problems.append("level %d: %s" % [level, w])
