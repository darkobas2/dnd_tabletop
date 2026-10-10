class_name CampaignLoot
extends RefCounted

## A campaign's loot (progress.json "loot"): items and coins, where they were found and who has them.

const COINS: PackedStringArray = ["pp", "gp", "ep", "sp", "cp"]
const CP := {"pp": 1000, "gp": 100, "ep": 50, "sp": 10, "cp": 1}
const UNASSIGNED := ""
## The party's shared stash.
const PARTY := "party"
const MAX_NAME := 80
const MAX_QTY := 9999
const COIN_NAME := "Coins"


static func new_id(prefix: String) -> String:
	return prefix + Crypto.new().generate_random_bytes(4).hex_encode()


## Entries that are dictionaries with an id (anything else in the file is left out of the lists the app shows).
static func entries(v: Variant) -> Array:
	var out := []
	if typeof(v) != TYPE_ARRAY:
		return out
	for e: Variant in v:
		if typeof(e) == TYPE_DICTIONARY and Coerce.to_str((e as Dictionary).get("id"), "") != "":
			out.append(e)
	return out


## {"gp": 25, "sp": 10} when [param text] is only coin amounts ("25 gp, 10 sp", "3pp and 4 cp"), else {}.
static func parse_coins(text: String) -> Dictionary:
	var re := RegEx.create_from_string("(?i)(\\d+)\\s*(pp|gp|ep|sp|cp)\\b")
	var out := {}
	var rest := ""
	var at := 0
	for m in re.search_all(text):
		var coin := m.get_string(2).to_lower()
		out[coin] = int(out.get(coin, 0)) + m.get_string(1).to_int()
		rest += text.substr(at, m.get_start() - at) + " "
		at = m.get_end()
	rest += text.substr(at)
	for filler in [",", "+", "&", ";", " and ", "."]:
		rest = (" " + rest + " ").replace(filler, " ")
	if out.is_empty() or rest.strip_edges() != "":
		return {}
	return clean_coins(out)


## Only the five coins, as non-negative ints, zeros left out.
static func clean_coins(v: Variant) -> Dictionary:
	var out := {}
	if typeof(v) != TYPE_DICTIONARY:
		return out
	for coin in COINS:
		var n := Coerce.to_int((v as Dictionary).get(coin), 0)
		if n > 0:
			out[coin] = n
	return out


## "25 gp, 10 sp" (largest first); "no coins" when empty.
static func coins_text(coins: Dictionary) -> String:
	var bits := PackedStringArray()
	for coin in COINS:
		var n := Coerce.to_int(coins.get(coin), 0)
		if n > 0:
			bits.append("%d %s" % [n, coin])
	return ", ".join(bits) if not bits.is_empty() else "no coins"


static func value_cp(coins: Dictionary) -> int:
	var total := 0
	for coin in COINS:
		total += Coerce.to_int(coins.get(coin), 0) * int(CP[coin])
	return total


## [param cp] as gold, silver and copper (no platinum or electrum: shares are paid in plain coins).
static func from_cp(cp: int) -> Dictionary:
	return clean_coins({"gp": floori(cp / 100.0), "sp": floori((cp % 100) / 10.0), "cp": cp % 10})


## Coins added up.
static func add_coins(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := {}
	for coin in COINS:
		out[coin] = Coerce.to_int(a.get(coin), 0) + Coerce.to_int(b.get(coin), 0)
	return clean_coins(out)


## An even split of [param coins] among [param n]: {each, remainder} (shares in gp / sp / cp).
static func share(coins: Dictionary, n: int) -> Dictionary:
	var total := value_cp(coins)
	if n <= 0:
		return {"each": {}, "remainder": clean_coins(coins)}
	var each := floori(float(total) / n)
	return {"each": from_cp(each), "remainder": from_cp(total - each * n)}


## A new item entry.
static func item(item_name: String, qty: int = 1, found: Dictionary = {}, notes: String = "") -> Dictionary:
	return {"id": new_id("l_"), "name": item_name.strip_edges().left(MAX_NAME), "qty": clampi(qty, 1, MAX_QTY),
		"holder": UNASSIGNED, "found": found.duplicate(true), "notes": notes}


static func coin_entry(coins: Dictionary, found: Dictionary = {}, holder: String = UNASSIGNED) -> Dictionary:
	return {"id": new_id("l_"), "name": COIN_NAME, "qty": 1, "coins": clean_coins(coins), "holder": holder,
		"found": found.duplicate(true), "notes": ""}


## An entry from what the DM typed: coins when it is only coin amounts, else an item.
static func from_text(text: String, qty: int = 1, found: Dictionary = {}) -> Dictionary:
	var coins := parse_coins(text)
	if not coins.is_empty():
		return coin_entry(coins, found)
	if text.strip_edges() == "":
		return {}
	return item(text, qty, found)


static func is_coins(entry: Dictionary) -> bool:
	return typeof(entry.get("coins")) == TYPE_DICTIONARY


static func index_of(list: Array, id: String) -> int:
	for i in list.size():
		if typeof(list[i]) == TYPE_DICTIONARY and Coerce.to_str((list[i] as Dictionary).get("id"), "") == id:
			return i
	return -1


## [param list] with [param fields] merged into the entry [param id] (null removes a key).
static func with_entry(list: Array, id: String, fields: Dictionary) -> Array:
	var out := list.duplicate(true)
	var i := index_of(out, id)
	if i < 0:
		return out
	for k: Variant in fields:
		if fields[k] == null:
			(out[i] as Dictionary).erase(k)
		else:
			out[i][k] = Coerce.deep_copy(fields[k])
	return out


static func without(list: Array, id: String) -> Array:
	var out := list.duplicate(true)
	var i := index_of(out, id)
	if i >= 0:
		out.remove_at(i)
	return out


## The coin entry [param id] split evenly among [param holders]: one entry each, the remainder to the party's stash.
static func split(list: Array, id: String, holders: PackedStringArray) -> Array:
	var i := index_of(list, id)
	if i < 0 or holders.is_empty() or not is_coins(list[i]):
		return list.duplicate(true)
	var entry: Dictionary = list[i]
	var found: Dictionary = entry["found"] if typeof(entry.get("found")) == TYPE_DICTIONARY else {}
	var s := share(entry["coins"], holders.size())
	var out := list.duplicate(true)
	out.remove_at(i)
	var at := i
	for h in holders:
		if not (s["each"] as Dictionary).is_empty():
			out.insert(at, coin_entry(s["each"], found, h))
			at += 1
	if not (s["remainder"] as Dictionary).is_empty():
		out.insert(at, coin_entry(s["remainder"], found, PARTY))
	return out


## holder -> {coins, items: [descriptions]}.
static func by_holder(list: Array) -> Dictionary:
	var out := {}
	for e: Dictionary in entries(list):
		var h := Coerce.to_str(e.get("holder"), UNASSIGNED)
		var slot: Dictionary = out.get(h, {"coins": {}, "items": []})
		if is_coins(e):
			slot["coins"] = add_coins(slot["coins"], e["coins"])
		else:
			(slot["items"] as Array).append(describe(e))
		out[h] = slot
	return out


## "Potion of Healing ×2" or "25 gp, 10 sp".
static func describe(entry: Dictionary) -> String:
	if is_coins(entry):
		return coins_text(entry["coins"])
	var qty := Coerce.to_int(entry.get("qty"), 1)
	return Coerce.to_str(entry.get("name"), "?") + (" ×%d" % qty if qty > 1 else "")


## "Unassigned", "Party stash" or the character's name from [param names] (id -> name).
static func holder_name(holder: String, names: Dictionary) -> String:
	if holder == UNASSIGNED:
		return "Unassigned"
	if holder == PARTY:
		return "Party stash"
	return str(names.get(holder, holder))
