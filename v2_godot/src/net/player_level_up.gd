class_name PlayerLevelUp
extends RefCounted

## A level-up from the phone (decision D20): the wizard's data, the submission and the level taken once the DM approves.

const MAX_PICKS := 40
const MAX_ID := 64
const FEATURE_TEXT := 900
const OPTION_TEXT := 600
## Character file key: the hit dice the table rolled for the phone, {"<level>:<class>": die}.
const ROLLS_KEY := "hp_rolls"
const ASI_FEAT := "ability-score-improvement"


## The revision of what a level changes (classes, level log, scores, proficiencies, feats, spells): a level-up planned
## on another one is stale.
static func rev(rec: Dictionary) -> String:
	var snap := {}
	for k in LevelUp.SNAPSHOT_KEYS:
		snap[k] = rec.get(k)
	return PlayerEdits.text_rev(JSON.stringify(snap, "", true))


## The wizard's data for [param msg] {class, subclass, hp: "fixed" | "roll" (the table rolls it once), picks, review}:
## {ok, plan} or a refusal.
static func plan_for(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	var rec: Dictionary = ctx.get("rec", {})
	if rec.is_empty():
		return PlayerActions.refuse("no_sheet")
	var db := PlayerSpells.db_of(rec)
	var model := CharacterModel.new(rec, db)
	if LevelUp.at_max_level(model):
		return PlayerActions.refuse("max_level")
	var cid := PlayerActions.text_of(msg.get("class")).left(MAX_ID)
	if cid == "":
		cid = model.primary_class()
	if not cid in db.class_ids():
		return PlayerActions.refuse("bad_request")
	var picks: Variant = clean_picks(msg.get("picks", {}))
	if picks == null:
		return PlayerActions.refuse("bad_request")
	var the_plan := LevelUpPlan.plan(model, cid, PlayerActions.text_of(msg.get("subclass")).left(MAX_ID))
	if not offered_picks(db, the_plan, picks):
		return PlayerActions.refuse("bad_request")
	_with_subclass(model, the_plan, picks)
	var hp := hp_of(ctx, model, the_plan, _method(msg.get("hp")) == "roll")
	var out := {"rev": rev(rec), "name": Coerce.to_str(rec.get("name"), ""), "level": model.total_level(),
		"available": Advancement.levels_available(rec, model), "available_text": Advancement.available_text(rec, model),
		"classes": _classes(model), "class": cid, "class_name": str(the_plan.get("class_name", cid)),
		"class_level": int(the_plan.get("level", 1)), "total_level": int(the_plan.get("total_level", 1)),
		"subclass": _subclass(model, the_plan), "hp": _hp_entry(ctx, model, the_plan, hp),
		"features": _features(db, the_plan), "choices": _choices(model, the_plan, picks), "warnings": the_plan.get("warnings", [])}
	if msg.get("review") == true:
		var after := CharacterModel.new(LevelUp.take(rec, the_plan, hp, picks, db), db)
		out["review"] = {"rows": LevelUpSummary.rows(model, after, rec, the_plan, hp),
			"picks": Array(LevelUpSummary.pick_lines(db, picks)), "warnings": Array(LevelUpSummary.warnings(model, the_plan, picks, rec)),
			"summary": LevelUpSummary.summary_line(model, after, the_plan, hp, picks, str(ctx.get("name", "")))}
	var names := {}
	for c: Dictionary in out["choices"]:
		for sid: Variant in c.get("spells", []):
			if Coerce.to_bool(db.spell(str(sid)).get("custom"), false):
				names[str(sid)] = str(db.spell(str(sid)).get("name", sid))
	out["custom_names"] = names
	return {"ok": true, "plan": out}


## A submission {base_rev, plan: {class, subclass, hp: "fixed" | "roll", picks}}: {ok, t: "levelup", class, subclass, hp,
## picks, plan, level, class_name, class_level, warnings, summary, what} or a refusal.
static func check(ctx: Dictionary, msg: Dictionary) -> Dictionary:
	var rec: Dictionary = ctx.get("rec", {})
	if rec.is_empty():
		return PlayerActions.refuse("no_sheet")
	var sync: CharacterSync = ctx.get("sync")
	if (sync != null and sync.is_read_only(str(ctx.get("cid", "")))) or CharacterRecord.version_of(rec) > CharacterRecord.VERSION:
		return PlayerActions.refuse("newer_file")
	var db := PlayerSpells.db_of(rec)
	var model := CharacterModel.new(rec, db)
	if LevelUp.at_max_level(model):
		return PlayerActions.refuse("max_level")
	if Advancement.levels_available(rec, model) <= 0 and not bool(ctx.get("dm", false)):
		return PlayerActions.refuse("no_level")
	var p: Variant = msg.get("plan")
	if typeof(p) != TYPE_DICTIONARY:
		return PlayerActions.refuse("bad_request")
	if PlayerActions.text_of(msg.get("base_rev")) != rev(rec):
		var no := PlayerActions.refuse("stale")
		no["msg"] = "Your character changed meanwhile; look at the level-up again."
		no["current"] = rev(rec)
		return no
	var cid := PlayerActions.text_of((p as Dictionary).get("class")).left(MAX_ID)
	if not cid in db.class_ids():
		return PlayerActions.refuse("bad_request")
	var sub := PlayerActions.text_of(p.get("subclass")).left(MAX_ID)
	if sub != "" and not sub in db.subclass_ids_for(cid):
		return PlayerActions.refuse("bad_request")
	var picks: Variant = clean_picks(p.get("picks", {}))
	if picks == null:
		return PlayerActions.refuse("bad_request")
	var the_plan := LevelUpPlan.plan(model, cid, sub)
	if not offered_picks(db, the_plan, picks):
		return PlayerActions.refuse("bad_request")
	_with_subclass(model, the_plan, picks)
	var hp := hp_of(ctx, model, the_plan, _method(p.get("hp")) == "roll")
	var after := CharacterModel.new(LevelUp.take(rec, the_plan, hp, picks, db), db)
	var warnings := LevelUpSummary.warnings(model, the_plan, picks, rec)
	var summary := LevelUpSummary.summary_line(model, after, the_plan, hp, picks, str(ctx.get("name", "")))
	var what := what_of(summary)
	if not warnings.is_empty():
		what += " · ⚠ %d" % warnings.size()
	return {"ok": true, "t": "levelup", "class": cid, "subclass": str(the_plan.get("subclass", "")), "hp": hp, "picks": picks,
		"plan": the_plan, "level": int(the_plan.get("total_level", 1)), "class_name": str(the_plan.get("class_name", cid)),
		"class_level": int(the_plan.get("level", 1)), "warnings": warnings, "summary": summary, "what": what}


## "level 6 (Wizard 6) · +7 HP (rolled 5); Spellbook Haste, Fly".
static func describe(a: Dictionary) -> String:
	if str(a.get("what", "")) != "":
		return str(a["what"])
	return "level %d (%s %d)" % [int(a.get("level", 0)), a.get("class_name", ""), int(a.get("class_level", 0))]


## The request's words from the log's line: "Mira reaches level 6 (Wizard 6): +7 HP …" -> "level 6 (Wizard 6) · +7 HP …".
static func what_of(summary: String) -> String:
	var at := summary.find(" reaches ")
	var rest := summary.substr(at + 9) if at >= 0 else summary
	var colon := rest.find("): ")
	return rest.left(colon + 1) + " · " + rest.substr(colon + 3) if colon >= 0 else rest


## Takes the level (LevelUp.take, with its undo entry) through CharacterSync: {ok, undo}.
static func apply(ctx: Dictionary, a: Dictionary) -> Dictionary:
	var sync: CharacterSync = ctx.get("sync")
	var cid := str(ctx.get("cid", ""))
	if sync == null or cid == "":
		return PlayerActions.refuse("no_sheet")
	var rec := sync.live_record(cid)
	var db := PlayerSpells.db_of(rec)
	var the_plan: Dictionary = a["plan"]
	var hp: Dictionary = a["hp"]
	var picks: Dictionary = a["picks"]
	var err := sync.edit(cid, func(r: Dictionary) -> Dictionary: return LevelUp.take(r, the_plan, hp, picks, db), str(a["summary"]), "info")
	if err != OK:
		var no := PlayerActions.refuse("no_sheet")
		no["msg"] = "Not saved: %s" % sync.last_error
		return no
	return {"ok": true, "undo": level_undo(cid, sync.live_record(cid))}


## The undo entry of the level [param rec] took last.
static func level_undo(cid: String, rec: Dictionary) -> Dictionary:
	var last := LevelUp.last(rec)
	return {"kind": "level", "character": cid, "level": int(last.get("level", 0)), "at": str(last.get("at", "")),
		"class": str(last.get("class", ""))}


## Undoes the level while it is still the character's last one: {ok, msg}.
static func undo(ctx: Dictionary, entry: Dictionary) -> Dictionary:
	var u: Dictionary = entry.get("undo", {})
	var sync: CharacterSync = ctx.get("sync")
	var cid := str(u.get("character", ""))
	var live := sync.live_record(cid) if sync != null else {}
	if live.is_empty():
		return {"ok": false, "msg": "The character could not be read."}
	var last := LevelUp.last(live)
	if last.is_empty() or int(last.get("level", 0)) != int(u.get("level", -1)) or str(last.get("at", "")) != str(u.get("at", "")):
		return {"ok": false, "msg": "%s changed since; nothing was undone." % entry.get("name", "")}
	var db := PlayerSpells.db_of(live)
	var text := "%s's level %d is undone (%s)" % [entry.get("name", ""), int(u["level"]), CharacterRecord.class_label(str(u.get("class", "")), db)]
	var err := sync.edit(cid, func(r: Dictionary) -> Dictionary: return LevelUp.undo(r, db), text, "info")
	return {"ok": err == OK, "msg": "" if err == OK else sync.last_error}


## The level's hit points as LevelUp.take reads them: the first level's maximum, the fixed value, or the table's roll —
## rolled once per level and class ([param roll]), logged, and reused after an Undo or a restart too.
static func hp_of(ctx: Dictionary, model: CharacterModel, the_plan: Dictionary, roll: bool) -> Dictionary:
	var h: Dictionary = the_plan.get("hp", {})
	if bool(h.get("first_level", false)):
		return {"method": "max"}
	var level := int(the_plan.get("total_level", 0))
	var die := rolled(ctx, level, str(the_plan.get("class", "")))
	if not roll and die <= 0:
		return {"method": "fixed"}
	if die <= 0:
		die = _roll(ctx, model, int(h.get("die", 8)), level)
		_keep_roll(ctx, model, "%d:%s" % [level, the_plan.get("class", "")], die)
	return {"method": "roll", "die": die}


## The die the table rolled for [param level] in [param class_id] (0: none yet).
static func rolled(ctx: Dictionary, level: int, class_id: String) -> int:
	var key := "%d:%s" % [level, class_id]
	var mine: Dictionary = (ctx.get("hp_rolls", {}) as Dictionary).get(str(ctx.get("cid", "")), {})
	if int(mine.get(key, 0)) > 0:
		return int(mine[key])
	var kept: Variant = (ctx.get("rec", {}) as Dictionary).get(ROLLS_KEY)
	return clampi(Coerce.to_int((kept as Dictionary).get(key), 0), 0, 100) if typeof(kept) == TYPE_DICTIONARY else 0


## The roll goes into the character file (and memory, should the write fail); rolls of levels an Undo can no longer
## reach are dropped.
static func _keep_roll(ctx: Dictionary, model: CharacterModel, key: String, die: int) -> void:
	var cid := str(ctx.get("cid", ""))
	var rolls: Dictionary = ctx.get("hp_rolls", {})
	(rolls.get_or_add(cid, {}) as Dictionary)[key] = die
	var sync: CharacterSync = ctx.get("sync")
	if sync == null or cid == "":
		return
	var oldest := model.total_level() + 1 - LevelUp.MAX_UNDO
	sync.edit(cid, func(r: Dictionary) -> Dictionary:
		var kept := {}
		var old: Variant = r.get(ROLLS_KEY)
		for k: Variant in (old as Dictionary if typeof(old) == TYPE_DICTIONARY else {}):
			if str(k).get_slice(":", 0).to_int() >= oldest:
				kept[str(k)] = old[k]
		kept[key] = die
		r[ROLLS_KEY] = kept
		return r, "", "edit", true)


## Picks as LevelUpPlan.apply reads them, or null when one is malformed: ids, lists of ids, ability increases and swaps.
static func clean_picks(v: Variant) -> Variant:
	if typeof(v) != TYPE_DICTIONARY or (v as Dictionary).size() > MAX_PICKS:
		return null
	var out := {}
	for k: Variant in v:
		if typeof(k) != TYPE_STRING or not _is_id(str(k)):
			return null
		var x: Variant = v[k]
		match typeof(x):
			TYPE_STRING:
				if str(x) != "" and not _is_id(str(x)):
					return null
				out[k] = str(x)
			TYPE_ARRAY:
				if (x as Array).size() > MAX_PICKS or (x as Array).any(func(i: Variant) -> bool: return typeof(i) != TYPE_STRING or not _is_id(str(i))):
					return null
				out[k] = (x as Array).duplicate()
			TYPE_DICTIONARY:
				var d: Variant = _clean_dict(x)
				if d == null:
					return null
				out[k] = d
			TYPE_NIL:
				pass
			_:
				return null
	return out


## Drops picks the plan offers no choice for; false for an ASI beyond +2 / +1 + 1, or a feat's +1 the feat does not give.
static func offered_picks(db: RulesDB, the_plan: Dictionary, picks: Dictionary) -> bool:
	var keys := {"subclass": true}
	var kind := ""
	for c: Dictionary in the_plan.get("choices", []):
		keys[str(c.get("key", c.get("type", "")))] = true
		if str(c.get("type", "")) in ["asi", "feat"]:
			kind = str(c["type"])
	if kind != "":
		keys["asi"] = true
		keys["feat"] = true
	if kind == "feat":
		keys["feat_increase"] = true
	for k: String in picks.keys():
		if not keys.has(k):
			picks.erase(k)
	var asi: Variant = picks.get("asi", {})
	var inc: Variant = picks.get("feat_increase", {})
	var fid: Variant = picks.get("feat", "")
	if typeof(asi) != TYPE_DICTIONARY or typeof(inc) != TYPE_DICTIONARY or typeof(fid) != TYPE_STRING:
		return false
	if not _asi_shape(asi):
		return false
	if kind == "asi":
		return (asi as Dictionary).is_empty() or str(fid) == ""
	if not (asi as Dictionary).is_empty() and str(fid) != ASI_FEAT:
		return false
	if (inc as Dictionary).is_empty():
		return true
	var grow := LevelUp.feat_increase(db.feat(str(fid)))
	var abilities := (inc as Dictionary).keys().filter(func(k: Variant) -> bool: return str(k) != "max")
	return not grow.is_empty() and abilities.size() == 1 and str(abilities[0]) in grow["abilities"] \
		and int(inc[abilities[0]]) == 1 and int((inc as Dictionary).get("max", -1)) == int(grow["max"])


## +2 to one score or +1 to one or two (an unfinished pick only warns): abilities only, at most 2 in all.
static func _asi_shape(asi: Dictionary) -> bool:
	var total := 0
	for k: Variant in asi:
		if not str(k) in CharacterModel.ABILITIES or int(asi[k]) < 1 or int(asi[k]) > 2:
			return false
		total += int(asi[k])
	return asi.size() <= 2 and total <= 2


## An ability increase {"INT": 2} (a feat's own adds "max"), or a swap {out, in}; null otherwise.
static func _clean_dict(x: Dictionary) -> Variant:
	if x.has("out") or x.has("in"):
		if x.size() != 2 or typeof(x.get("out")) != TYPE_STRING or typeof(x.get("in")) != TYPE_STRING \
				or not _is_id(str(x["out"])) or not _is_id(str(x["in"])):
			return null
		return {"out": str(x["out"]), "in": str(x["in"])}
	if x.size() > 7:
		return null
	var out := {}
	for k: Variant in x:
		var n: Variant = PlayerEdits.whole(x[k], 0, 30)
		if typeof(k) != TYPE_STRING or n == null or not (str(k) in CharacterModel.ABILITIES or str(k) == "max"):
			return null
		out[str(k)] = int(n)
	return out


## "fixed" or "roll", given as text or as {method}.
static func _method(v: Variant) -> String:
	if typeof(v) == TYPE_DICTIONARY:
		return PlayerActions.text_of((v as Dictionary).get("method"))
	return PlayerActions.text_of(v)


static func _is_id(s: String) -> bool:
	if s == "" or s.length() > MAX_ID:
		return false
	for ch in s:
		if not (ch == "-" or ch == "_" or (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9")):
			return false
	return true


## The subclass picked at this level goes into the picks (LevelUp.take sets it from there).
static func _with_subclass(model: CharacterModel, the_plan: Dictionary, picks: Dictionary) -> void:
	var sub := str(the_plan.get("subclass", ""))
	picks.erase("subclass")
	if sub != "" and model.subclass_of(str(the_plan.get("class", ""))) == "":
		picks["subclass"] = sub


static func _roll(ctx: Dictionary, model: CharacterModel, die: int, level: int) -> int:
	var enc: EncounterState = ctx.get("enc")
	var who := "%s (level %d hit points)" % [str(ctx.get("name", Coerce.to_str(model.data.get("name"), ""))), level]
	if enc != null and ctx.get("creature") != null:
		var r := enc.roll_dice("1d%d" % die, who, ctx.get("rng"))
		return r.total if r.ok() else 1
	return DiceRoller.roll("1d%d" % die, ctx.get("rng")).total


static func _classes(model: CharacterModel) -> Array:
	var own := model.class_ids()
	var opts := LevelUpPlan.options(model)
	opts.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ia := own.find(str(a["class"]))
		var ib := own.find(str(b["class"]))
		if (ia >= 0) != (ib >= 0):
			return ia >= 0
		return ia < ib if ia >= 0 else str(a["name"]) < str(b["name"]))
	var out: Array = []
	for o in opts:
		out.append({"id": str(o["class"]), "name": str(o["name"]), "level": int(o["level"]), "new_class": bool(o["new_class"]),
			"own": str(o["class"]) in own, "warnings": Array(o["warnings"])})
	return out


static func _subclass(model: CharacterModel, the_plan: Dictionary) -> Dictionary:
	var cid := str(the_plan.get("class", ""))
	var row := model.db.level_row(cid, int(the_plan.get("level", 1)))
	var needed := model.subclass_of(cid) == "" and (row.get("choices", []) as Array).any(func(c: Variant) -> bool:
		return typeof(c) == TYPE_DICTIONARY and str((c as Dictionary).get("type", "")) == "subclass")
	var out := {"needed": needed, "chosen": str(the_plan.get("subclass", "")), "options": []}
	if needed:
		out["options"] = _options(LevelUp.options(model, {"type": "subclass"}, cid))
	return out


static func _hp_entry(ctx: Dictionary, model: CharacterModel, the_plan: Dictionary, hp: Dictionary) -> Dictionary:
	var h: Dictionary = the_plan.get("hp", {})
	var extra := maxi(0, int(h.get("hp_max_after_fixed", 0)) - int(h.get("hp_max_before", 0)) - int(h.get("gain_fixed", 0)))
	var die := rolled(ctx, int(the_plan.get("total_level", 0)), str(the_plan.get("class", "")))
	return {"die": int(h.get("die", 8)), "con_mod": int(h.get("con_mod", 0)), "first_level": bool(h.get("first_level", false)),
		"fixed": int(h.get("fixed", 0)), "gain_fixed": int(h.get("gain_fixed", 0)) + extra, "extra": extra,
		"roll": str(h.get("roll", "")), "rolled": _rolled_value(die), "method": str(hp.get("method", "fixed")),
		"max_before": model.hp_max() if model.total_level() > 0 else 0, "entered": bool(h.get("entered", false))}


## The die the table rolled, null before it rolled.
static func _rolled_value(die: int) -> Variant:
	if die > 0:
		return die
	return null


static func _features(db: RulesDB, the_plan: Dictionary) -> Array:
	var out: Array = []
	for fid: Variant in the_plan.get("features", []):
		var f := db.feature(str(fid))
		out.append({"id": str(fid), "name": str(f.get("name", LevelUp.pretty(str(fid)))),
			"text": _short(str(f.get("text", "")), FEATURE_TEXT)})
	return out


## The level's choices for the phone, each with what may be picked: {key, type, kind (single, multi, asi, feat, spells,
## swap, text), title, count, optional, fill, options | feats | abilities | spells | from, preset}.
static func _choices(model: CharacterModel, the_plan: Dictionary, picks: Dictionary) -> Array:
	var db := model.db
	var cid := str(the_plan.get("class", ""))
	var spells: Dictionary = model.data.get("spells", {}) if typeof(model.data.get("spells")) == TYPE_DICTIONARY else {}
	var mine: Dictionary = spells.get(cid, {}) if typeof(spells.get(cid)) == TYPE_DICTIONARY else {}
	var spell_ui := LevelUpSpells.new(db, cid, picks, mine)
	var scores := model.ability_scores()
	var abilities: Array = []
	for ab: String in CharacterModel.ABILITIES:
		abilities.append({"id": ab, "score": int(scores[ab])})
	var out: Array = []
	for c: Dictionary in the_plan.get("choices", []):
		var t := str(c.get("type", ""))
		if t == "subclass":
			continue
		var e := {"key": str(c.get("key", t)), "type": t, "count": Coerce.to_int(c.get("count"), 1),
			"optional": Coerce.to_bool(c.get("optional"), false), "fill": Coerce.to_bool(c.get("fill"), false)}
		if LevelUpChoices.is_spell_choice(c):
			e["title"] = spell_ui.title_of(c)
			e["spells"] = Array(spell_ui.ids_for(c))
			if t in ["spell_swap", "cantrip_swap"]:
				e["kind"] = "swap"
				var from: Array = mine.get("cantrips" if t == "cantrip_swap" else "known", []) \
					if typeof(mine.get("cantrips" if t == "cantrip_swap" else "known")) == TYPE_ARRAY else []
				e["from"] = from.map(func(s: Variant) -> Dictionary: return {"id": str(s), "name": str(db.spell(str(s)).get("name", s))})
			else:
				e["kind"] = "spells"
				if t == "prepared":
					e["preset"] = mine.get("prepared", []) if typeof(mine.get("prepared")) == TYPE_ARRAY else []
					e["from_book"] = str(c.get("from", "")) == "spellbook"
		else:
			e["title"] = LevelUpChoices.title_of(db, c)
			match t:
				"asi":
					e["kind"] = "asi"
					e["abilities"] = abilities
					if str(db.rule("feats", "")) != "":
						e["feats"] = _options(LevelUp.options(model, {"type": "feat", "category": "general"}, cid))
				"feat":
					e["kind"] = "feat"
					e["abilities"] = abilities
					var feats := LevelUp.options(model, {"type": "feat", "category": str(c.get("category", "general")),
						"total_level": model.total_level() + 1}, cid)
					var list := _options(feats)
					for o: Dictionary in list:
						var grow := LevelUp.feat_increase(db.feat(str(o["id"])))
						if not grow.is_empty():
							o["increase"] = {"abilities": Array(grow["abilities"]), "max": int(grow["max"])}
					e["feats"] = list
				_:
					if t in LevelUpChoices.SINGLE_TYPES:
						e["kind"] = "single"
						e["options"] = _options(LevelUp.options(model, c, cid))
					elif t in LevelUpChoices.MULTI_TYPES:
						e["kind"] = "multi"
						e["options"] = _options(_multi_options(model, c, cid))
					else:
						e["kind"] = "text"
		out.append(e)
	return out


## A multi-pick's options, the ones taken at earlier levels (or a skill already known) noted.
static func _multi_options(model: CharacterModel, c: Dictionary, cid: String) -> Array[Dictionary]:
	var t := str(c.get("type", ""))
	if t == "expertise" and typeof(c.get("from")) != TYPE_ARRAY:
		var out: Array[Dictionary] = []
		for sid in model.db.skill_ids():
			if model.skill_rank(sid) < 2:
				out.append({"id": sid, "name": model.db.skill_name(sid), "text": "", "note": "" if model.skill_rank(sid) == 1 else "not proficient yet"})
		out.append_array(LevelUp.tool_options(model, c))
		return out
	var opts := LevelUp.options(model, c, cid)
	var before := {}
	for e in model.level_log():
		var then: Dictionary = e.get("choices", {}) if typeof(e.get("choices")) == TYPE_DICTIONARY else {}
		for k: String in then:
			if (k == t or k.begins_with(t + "-")) and typeof(then[k]) == TYPE_ARRAY:
				for id: Variant in then[k]:
					before[str(id)] = true
	for o in opts:
		if before.has(o["id"]) and str(o.get("note", "")) == "":
			o["note"] = "chosen at an earlier level"
		elif t == "skills" and model.skill_rank(str(o["id"])) > 0 and str(o.get("note", "")) == "":
			o["note"] = "proficient already"
	return opts


static func _options(list: Array) -> Array:
	var out: Array = []
	for o: Dictionary in list:
		out.append({"id": str(o.get("id", "")), "name": str(o.get("name", "")), "text": _short(str(o.get("text", "")), OPTION_TEXT),
			"note": str(o.get("note", ""))})
	return out


static func _short(text: String, n: int) -> String:
	var t := text.strip_edges().replace("**", "")
	return t if t.length() <= n else t.left(n) + "…"
