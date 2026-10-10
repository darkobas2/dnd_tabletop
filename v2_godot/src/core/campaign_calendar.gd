class_name CampaignCalendar
extends RefCounted

## A campaign's in-game date (progress.json "calendar") in the DM's own months; no setting's calendar ships.

const MINUTES_PER_DAY := 1440
const DEFAULT_MINUTE := 8 * 60
const MAX_MONTHS := 40
const MAX_MONTH_DAYS := 400
const MAX_NAME := 30
const PRESETS := {"thirty": "12 months of 30 days", "gregorian": "January to December"}
const _GREGORIAN := [["January", 31], ["February", 28], ["March", 31], ["April", 30], ["May", 31], ["June", 30],
	["July", 31], ["August", 31], ["September", 30], ["October", 31], ["November", 30], ["December", 31]]


static func preset_months(id: String) -> Array:
	var out := []
	if id == "gregorian":
		for m: Array in _GREGORIAN:
			out.append({"name": m[0], "days": m[1]})
	else:
		for i in 12:
			out.append({"name": "Month %d" % (i + 1), "days": 30})
	return out


## Whether the DM has set a date.
static func is_set(cal: Variant) -> bool:
	return typeof(cal) == TYPE_DICTIONARY and (cal as Dictionary).has("year")


## {months [{name, days}], year, era, day (1 = the first day of the year), minute (since midnight)} plus any other keys;
## junk becomes the defaults.
static func normalized(cal: Variant) -> Dictionary:
	var c: Dictionary = (cal as Dictionary).duplicate(true) if typeof(cal) == TYPE_DICTIONARY else {}
	var months := clean_months(c.get("months"))
	if months.is_empty():
		months = preset_months("thirty")
	c["months"] = months
	c["year"] = Coerce.to_int(c.get("year"), 1)
	c["era"] = Coerce.to_str(c.get("era"), "").strip_edges().left(12)
	c["day"] = clampi(Coerce.to_int(c.get("day"), 1), 1, days_in_year(months))
	c["minute"] = clampi(Coerce.to_int(c.get("minute"), DEFAULT_MINUTE), 0, MINUTES_PER_DAY - 1)
	return c


## Months as [{name, days}] (names trimmed, 1..MAX_MONTH_DAYS days, at most MAX_MONTHS); [] when none is usable.
static func clean_months(v: Variant) -> Array:
	var out := []
	if typeof(v) != TYPE_ARRAY:
		return out
	for m: Variant in v:
		if typeof(m) != TYPE_DICTIONARY or out.size() >= MAX_MONTHS:
			continue
		var n := Coerce.to_str((m as Dictionary).get("name"), "").strip_edges().left(MAX_NAME)
		var days := Coerce.to_int((m as Dictionary).get("days"), 0)
		if n != "" and days >= 1:
			out.append({"name": n, "days": mini(days, MAX_MONTH_DAYS)})
	return out


static func days_in_year(months: Array) -> int:
	var n := 0
	for m: Dictionary in months:
		n += int(m["days"])
	return maxi(1, n)


## {year, era, month (0-based), month_name, day (in the month), month_days, minute}.
static func parts(cal: Variant) -> Dictionary:
	var c := normalized(cal)
	var d: int = c["day"]
	var months: Array = c["months"]
	for i in months.size():
		var n := int(months[i]["days"])
		if d <= n:
			return {"year": c["year"], "era": c["era"], "month": i, "month_name": months[i]["name"], "day": d,
				"month_days": n, "minute": c["minute"]}
		d -= n
	return {"year": c["year"], "era": c["era"], "month": 0, "month_name": months[0]["name"], "day": 1,
		"month_days": int(months[0]["days"]), "minute": c["minute"]}


## "14 Mirtul 1491 DR · 08:00 (morning)"; a one-day month is named alone ("Midwinter 1491 DR").
static func format(cal: Variant, with_time: bool = true) -> String:
	if not is_set(cal):
		return "No date set"
	var p := parts(cal)
	var date := "%s %d" % [p["month_name"], p["year"]] if int(p["month_days"]) == 1 \
		else "%d %s %d" % [p["day"], p["month_name"], p["year"]]
	if str(p["era"]) != "":
		date += " " + str(p["era"])
	return date + (" · " + time_text(int(p["minute"])) if with_time else "")


## "08:00 (morning)".
static func time_text(minute: int) -> String:
	var m := posmod(minute, MINUTES_PER_DAY)
	return "%02d:%02d (%s)" % [floori(m / 60.0), m % 60, part_of_day(m)]


static func part_of_day(minute: int) -> String:
	var h := floori(posmod(minute, MINUTES_PER_DAY) / 60.0)
	if h >= 5 and h < 12:
		return "morning"
	if h >= 12 and h < 17:
		return "afternoon"
	if h >= 17 and h < 21:
		return "evening"
	return "night"


## The date [param minutes] later (earlier when negative), across months and years.
static func advance(cal: Variant, minutes: int) -> Dictionary:
	var c := normalized(cal)
	var per_year := days_in_year(c["months"]) * MINUTES_PER_DAY
	var total: int = (int(c["day"]) - 1) * MINUTES_PER_DAY + int(c["minute"]) + minutes
	var year: int = c["year"]
	if total < 0 or total >= per_year:
		var years := floori(float(total) / per_year)
		year += years
		total -= years * per_year
	c["year"] = year
	c["day"] = floori(float(total) / MINUTES_PER_DAY) + 1
	c["minute"] = total % MINUTES_PER_DAY
	return c


## The calendar on [param day] of month [param month] (0-based) of [param year] at [param minute].
static func with_date(cal: Variant, year: int, month: int, day: int, minute: int) -> Dictionary:
	var c := normalized(cal)
	var months: Array = c["months"]
	var m := clampi(month, 0, months.size() - 1)
	var doy := 0
	for i in m:
		doy += int(months[i]["days"])
	c["year"] = year
	c["day"] = doy + clampi(day, 1, int(months[m]["days"]))
	c["minute"] = clampi(minute, 0, MINUTES_PER_DAY - 1)
	return c


## The calendar with new months (the date keeps its month and day where they still exist).
static func with_months(cal: Variant, months: Array) -> Dictionary:
	var clean := clean_months(months)
	if clean.is_empty():
		return normalized(cal)
	var p := parts(cal)
	var c := normalized(cal)
	c["months"] = clean
	return with_date(c, int(p["year"]), int(p["month"]), int(p["day"]), int(p["minute"]))


## One month per line or comma: "Hammer 30", "Midwinter: 1", "Alturiak" (30 days).
static func parse_months(text: String) -> Array:
	var out := []
	for raw in text.replace(",", "\n").replace(";", "\n").split("\n"):
		var line := raw.strip_edges()
		if line == "":
			continue
		var days := 30
		var label := line
		var cut := line.rfind(" ")
		var tail := line.substr(cut + 1) if cut >= 0 else ""
		if tail.is_valid_int():
			days = tail.to_int()
			label = line.substr(0, cut)
		label = label.strip_edges().trim_suffix(":").strip_edges()
		if label != "" and days >= 1:
			out.append({"name": label.left(MAX_NAME), "days": mini(days, MAX_MONTH_DAYS)})
		if out.size() >= MAX_MONTHS:
			break
	return out


static func months_text(months: Array) -> String:
	var lines := PackedStringArray()
	for m: Dictionary in clean_months(months):
		lines.append("%s %d" % [m["name"], m["days"]])
	return "\n".join(lines)


## "+1 day 8 hours", "−30 minutes".
static func span_text(minutes: int) -> String:
	var m := absi(minutes)
	var bits := PackedStringArray()
	var days := floori(m / float(MINUTES_PER_DAY))
	var hours := floori((m % MINUTES_PER_DAY) / 60.0)
	if days > 0:
		bits.append("%d day%s" % [days, "" if days == 1 else "s"])
	if hours > 0:
		bits.append("%d hour%s" % [hours, "" if hours == 1 else "s"])
	if m % 60 > 0 or bits.is_empty():
		bits.append("%d minute%s" % [m % 60, "" if m % 60 == 1 else "s"])
	return ("−" if minutes < 0 else "+") + " ".join(bits)
