class_name TemplateBalance
extends RefCounted

## Encounter difficulty: the 2024 XP budget (SRD 5.2.1 Combat Encounters), the 2014 thresholds and group multiplier.

const BANDS: PackedStringArray = ["low", "moderate", "high"]
## The 2014 band of a 2024 band: the per-character numbers are the same (Low = Medium, Moderate = Hard, High = Deadly).
const BAND_2014 := {"low": "medium", "moderate": "hard", "high": "deadly"}
## Party level -> Low, Moderate, High XP per character.
const BUDGET_2024 := {
	1: [50, 75, 100], 2: [100, 150, 200], 3: [150, 225, 400], 4: [250, 375, 500], 5: [500, 750, 1100],
	6: [600, 1000, 1400], 7: [750, 1300, 1700], 8: [1000, 1700, 2100], 9: [1300, 2000, 2600], 10: [1600, 2300, 3100],
	11: [1900, 2900, 4100], 12: [2200, 3700, 4700], 13: [2600, 4200, 5400], 14: [2900, 4900, 6200],
	15: [3300, 5400, 7800], 16: [3800, 6100, 9800], 17: [4500, 7200, 11700], 18: [5000, 8700, 14200],
	19: [5500, 10700, 17200], 20: [6400, 13200, 22000],
}
## Party level -> Easy, Medium, Hard, Deadly XP per character.
const THRESHOLDS_2014 := {
	1: [25, 50, 75, 100], 2: [50, 100, 150, 200], 3: [75, 150, 225, 400], 4: [125, 250, 375, 500],
	5: [250, 500, 750, 1100], 6: [300, 600, 900, 1400], 7: [350, 750, 1100, 1700], 8: [450, 900, 1400, 2100],
	9: [550, 1100, 1600, 2400], 10: [600, 1200, 1900, 2800], 11: [800, 1600, 2400, 3600], 12: [1000, 2000, 3000, 4500],
	13: [1100, 2200, 3400, 5100], 14: [1250, 2500, 3800, 5700], 15: [1400, 2800, 4300, 6400],
	16: [1600, 3200, 4800, 7200], 17: [2000, 3900, 5900, 8800], 18: [2100, 4200, 6300, 9500],
	19: [2400, 4900, 7300, 10900], 20: [2800, 5700, 8500, 12700],
}
const NAMES_2014: PackedStringArray = ["easy", "medium", "hard", "deadly"]
## 2014 group multiplier by number of monsters: [up to this many, multiplier].
const MULTIPLIERS_2014 := [[1, 1.0], [2, 1.5], [6, 2.0], [10, 2.5], [14, 3.0], [1 << 30, 4.0]]
const MULTIPLIER_STEPS: PackedFloat32Array = [0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0]
## Difficulty steps from easiest to hardest; a "low" fight below half its budget, or a Deadly one past half again its
## threshold, is a step off its band.
const STEPS_2024: PackedStringArray = ["trivial", "low", "moderate", "high", "beyond high"]
const STEPS_2014: PackedStringArray = ["trivial", "easy", "medium", "hard", "deadly", "beyond deadly"]
## fit(): what one creature more or less than written costs against the distance to the per-character difficulty.
const CHANGE_COST := 0.04
const MAX_COMBINATIONS := 20000


## [param groups]: [{name, xp, count}]. {edition, xp, monsters, multiplier, adjusted, band, limits, text}.
static func evaluate(groups: Array, level: int, party: int, edition: String) -> Dictionary:
	var lvl := clampi(level, 1, 20)
	var pcs := maxi(1, party)
	var xp := 0
	var counted := 0
	var parts := PackedStringArray()
	for g: Dictionary in groups:
		var n := maxi(0, int(g.get("count", 1)))
		var each := maxi(0, int(g.get("xp", 0)))
		if n == 0:
			continue
		xp += n * each
		if each > 0:
			counted += n
		parts.append("%d × %s (%s XP)" % [n, str(g.get("name", "?")), format_number(each)])
	var monsters := " + ".join(parts) if not parts.is_empty() else "no monsters"
	var out := {"edition": edition, "xp": xp, "monsters": counted, "multiplier": 1.0, "adjusted": xp, "band": "", "limits": []}
	var who := "%d character%s of level %d" % [pcs, "" if pcs == 1 else "s", lvl]
	if edition == "2014":
		var mult := multiplier_2014(counted, pcs)
		var adjusted := int(round(xp * mult))
		var limits := []
		for v: int in THRESHOLDS_2014[lvl]:
			limits.append(v * pcs)
		var band := "trivial"
		for i in limits.size():
			if adjusted >= int(limits[i]):
				band = NAMES_2014[i]
		out["multiplier"] = mult
		out["adjusted"] = adjusted
		out["band"] = band
		out["limits"] = limits
		out["text"] = "Balance (2014 rules, %s): %s = %s XP × %s for %d monster%s = %s adjusted XP; Easy %s · Medium %s · Hard %s · Deadly %s → %s." % [
			who, monsters, format_number(xp), _mult(mult), counted, "" if counted == 1 else "s", format_number(adjusted), format_number(limits[0]),
			format_number(limits[1]), format_number(limits[2]), format_number(limits[3]), band_label(out)]
		return out
	var budget := []
	for v: int in BUDGET_2024[lvl]:
		budget.append(v * pcs)
	var band24 := "beyond high"
	for i in range(budget.size() - 1, -1, -1):
		if xp <= int(budget[i]):
			band24 = BANDS[i]
	out["band"] = band24
	out["limits"] = budget
	out["text"] = "Balance (2024 rules, %s): %s = %s XP; budget Low %s · Moderate %s · High %s → %s." % [
		who, monsters, format_number(xp), format_number(budget[0]), format_number(budget[1]), format_number(budget[2]), band_label(out)]
	return out


## The 2014 multiplier for [param monsters] monsters, one step up for a party under 3 and one down for 6 or more.
static func multiplier_2014(monsters: int, party: int) -> float:
	if monsters <= 0:
		return 1.0
	var m := 1.0
	for row: Array in MULTIPLIERS_2014:
		if monsters <= int(row[0]):
			m = float(row[1])
			break
	var i := MULTIPLIER_STEPS.find(m)
	if party < 3:
		i += 1
	elif party >= 6:
		i -= 1
	return MULTIPLIER_STEPS[clampi(i, 0, MULTIPLIER_STEPS.size() - 1)]


## Whether [param result] is the [param target] band; for 2014 the band of the same per-character numbers (Deadly
## up to half again its threshold).
static func matches(result: Dictionary, target: String) -> bool:
	if not target in BANDS:
		return false
	if str(result.get("edition")) != "2014":
		# a "low" fight still spends more than half of its budget
		return str(result["band"]) == target and (target != "low" or int(result["xp"]) * 2 > int(result["limits"][0]))
	var want: String = BAND_2014[target]
	if str(result["band"]) != want:
		return false
	return want != "deadly" or int(result["adjusted"]) <= int(round(float(result["limits"][3]) * 1.5))


## [lo, hi] (both included) of [param target] in the result's "adjusted" XP for [param party] characters.
static func band_range(level: int, party: int, edition: String, target: String) -> Vector2i:
	var lvl := clampi(level, 1, 20)
	var pcs := maxi(1, party)
	if edition == "2014":
		var t: Array = THRESHOLDS_2014[lvl]
		var i: int = {"low": 1, "moderate": 2, "high": 3}.get(target, 2)
		if i == 3:
			return Vector2i(int(t[3]) * pcs, roundi(int(t[3]) * pcs * 1.5))
		return Vector2i(int(t[i]) * pcs, int(t[i + 1]) * pcs - 1)
	var b: Array = BUDGET_2024[lvl]
	var j := maxi(0, BANDS.find(target))
	if j == 0:
		return Vector2i(floori(int(b[0]) * pcs / 2.0) + 1, int(b[0]) * pcs)
	return Vector2i(int(b[j - 1]) * pcs + 1, int(b[j]) * pcs)


## Band steps between [param result] (evaluate()) and [param target]: 0 when it matches.
static func steps_off(result: Dictionary, target: String) -> int:
	return absi(_step(result) - (BANDS.find(target) + (2 if str(result.get("edition")) == "2014" else 1)))


## "Moderate", "beyond Deadly", … for [param result].
static func band_label(result: Dictionary) -> String:
	var steps := STEPS_2014 if str(result.get("edition")) == "2014" else STEPS_2024
	var s := steps[clampi(_step(result), 0, steps.size() - 1)]
	return "beyond " + s.trim_prefix("beyond ").capitalize() if s.begins_with("beyond ") else s.capitalize()


static func _step(result: Dictionary) -> int:
	var band := str(result.get("band", ""))
	var limits: Array = result.get("limits", [])
	if str(result.get("edition")) == "2014":
		if band == "deadly" and limits.size() == 4 and int(result["adjusted"]) > roundi(float(limits[3]) * 1.5):
			band = "beyond deadly"
		return maxi(0, STEPS_2014.find(band))
	if band == "low" and not limits.is_empty() and int(result["xp"]) * 2 <= int(limits[0]):
		band = "trivial"
	return maxi(0, STEPS_2024.find(band))


## Counts for [param groups] ([{xp, count, min, max}]) that keep the encounter at [param target] for [param party]
## characters, as near as possible to its written difficulty per character with as few changes as possible:
## {counts, result (evaluate()), exact}. When no count lands in the band, the nearest one is taken (exact false).
static func fit(groups: Array, level: int, party: int, base_party: int, edition: String, target: String) -> Dictionary:
	var written := PackedInt32Array()
	var lo := PackedInt32Array()
	var hi := PackedInt32Array()
	for g: Dictionary in groups:
		var c := maxi(0, int(g.get("count", 0)))
		written.append(c)
		lo.append(clampi(int(g.get("min", c)), 0, c))
		hi.append(maxi(c, int(g.get("max", c))))
	var base := evaluate(_counted(groups, written), level, maxi(1, base_party), edition)
	var want := maxf(1.0, float(base["adjusted"]) * maxi(1, party) / float(maxi(1, base_party)))
	var band := band_range(level, party, edition, target)
	var counts := lo.duplicate()
	var best := {}
	var best_key := []
	for n in MAX_COMBINATIONS:
		var res := evaluate(_counted(groups, counts), level, party, edition)
		var eff := int(res["adjusted"])
		var exact := matches(res, target)
		var changes := 0
		for i in counts.size():
			changes += absi(counts[i] - written[i])
		var key := [0 if exact else 1, 0 if exact else (band.x - eff if eff < band.x else eff - band.y),
			absf(eff - want) / want + CHANGE_COST * changes, changes]
		if best.is_empty() or _less(key, best_key):
			best = {"counts": counts.duplicate(), "result": res, "exact": exact}
			best_key = key
		var i := 0
		while i < counts.size() and counts[i] >= hi[i]:
			counts[i] = lo[i]
			i += 1
		if i == counts.size():
			break
		counts[i] += 1
	return best


static func _counted(groups: Array, counts: PackedInt32Array) -> Array:
	var out := []
	for i in groups.size():
		var g: Dictionary = (groups[i] as Dictionary).duplicate()
		g["count"] = counts[i]
		out.append(g)
	return out


static func _less(a: Array, b: Array) -> bool:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return a[i] < b[i]
	return false


## XP each character gets when [param total] is shared by [param party].
static func share(total: int, party: int) -> int:
	return floori(float(total) / float(maxi(1, party)))


## "1,234".
static func format_number(v: Variant) -> String:
	var s := str(int(v))
	var out := ""
	while s.length() > 3:
		out = "," + s.right(3) + out
		s = s.left(s.length() - 3)
	return s + out


static func _mult(m: float) -> String:
	return str(int(m)) if is_equal_approx(m, roundf(m)) else str(m)
