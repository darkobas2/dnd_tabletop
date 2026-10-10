class_name EncounterBalance
extends RefCounted

## A campaign encounter's difficulty for the party it has now (its starting monsters, allies left out).


## TemplateBalance.evaluate() of [param data] (encounter.json) for the campaign's characters, plus {party, level}; {} when
## no starting creature has a stat block's XP. The level is the characters' average; without characters the template's.
static func evaluate(campaign: Dictionary, data: Dictionary, records: Array[Dictionary]) -> Dictionary:
	var groups := []
	for row: Variant in (data["creatures"] if typeof(data.get("creatures")) == TYPE_ARRAY else []):
		if typeof(row) != TYPE_DICTIONARY or Coerce.to_bool((row as Dictionary).get("ally"), false):
			continue
		var link: Variant = (row as Dictionary).get(MonsterFields.KEY)
		if typeof(link) != TYPE_DICTIONARY or not (link as Dictionary).has("xp"):
			continue
		groups.append({"name": Coerce.to_str((row as Dictionary).get("name"), "?"), "xp": Coerce.to_int(link["xp"], 0),
			"count": maxi(0, Coerce.to_int((row as Dictionary).get("count"), 1))})
	if groups.is_empty():
		return {}
	var block: Dictionary = data[TemplateInstaller.KEY] if typeof(data.get(TemplateInstaller.KEY)) == TYPE_DICTIONARY else {}
	var party: PackedStringArray = campaign.get("party", PackedStringArray())
	var levels := 0
	var found := 0
	for r in records:
		if str(r.get("id", "")) in party:
			levels += maxi(1, CharacterModel.new(r).total_level())
			found += 1
	var size := found if found > 0 else Coerce.to_int(block.get("balanced_for"), 0)
	var level := roundi(float(levels) / found) if found > 0 else Coerce.to_int(block.get("level"), 0)
	if size < 1 or level < 1:
		return {}
	var edition := "2014" if str(campaign.get("ruleset", "")) == "srd-5.1" else "2024"
	var res := TemplateBalance.evaluate(groups, level, size, edition)
	res["party"] = size
	res["level"] = level
	return res


## A readiness item {key "balance", state "info", label, text} for the Campaign tab's checklist; {} without one.
static func item(campaign: Dictionary, data: Dictionary, records: Array[Dictionary]) -> Dictionary:
	var res := evaluate(campaign, data, records)
	if res.is_empty():
		return {}
	var xp := ("%s adjusted XP" if res["edition"] == "2014" else "%s XP") % TemplateBalance.format_number(res["adjusted"])
	var text := "%s for %d character%s of level %d (%s)" % [TemplateBalance.band_label(res), int(res["party"]),
		"" if int(res["party"]) == 1 else "s", int(res["level"]), xp]
	return {"key": "balance", "state": "info", "label": "Balance", "text": text}
