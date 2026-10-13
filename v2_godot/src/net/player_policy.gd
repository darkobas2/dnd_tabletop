class_name PlayerPolicy
extends RefCounted

## What a seat's phone may change by itself (ROADMAP §6.4, decision D21): the seat's own choices over the defaults.

const APPLY := "apply"
const APPROVE := "approve"
const OFF := "off"
## Damage and healing, and ending a condition the table set, wait for the DM's tap; the rest applies at once and the DM
## can undo it. An attack is rolled at once; its damage waits for the DM's tap. Death saves apply on the creature's own turn in a fight; out of a fight the DM confirms each one. A spell
## is cast once the DM accepts it (an aimed area always waits for the DM), a level-up only with the DM's approval (D20).
const DEFAULTS := {"hp": APPROVE, "temp_hp": APPLY, "conditions": APPLY, "conditions_dm": APPROVE, "resources": APPLY,
	"notes": APPLY, "turn": APPLY, "death_saves": APPLY, "cast": APPROVE, "prepared": APPLY, "levelup": APPROVE, "attacks": APPROVE}
const MODES := {
	"hp": [APPROVE, APPLY, OFF], "temp_hp": [APPLY, APPROVE, OFF], "conditions": [APPLY, APPROVE, OFF],
	"conditions_dm": [APPROVE, APPLY, OFF], "resources": [APPLY, APPROVE, OFF], "notes": [APPLY, OFF], "turn": [APPLY, OFF],
	"death_saves": [APPLY, APPROVE, OFF], "cast": [APPROVE, APPLY, OFF], "prepared": [APPLY, APPROVE, OFF],
	"levelup": [APPROVE, OFF], "attacks": [APPROVE, APPLY, OFF],
}
const LABELS := {"hp": "Damage and healing", "temp_hp": "Temporary HP", "conditions": "Conditions",
	"conditions_dm": "End conditions you set", "resources": "Spell slots, Hit Point Dice, resources",
	"notes": "Notes, equipment, weapons in hand", "turn": "End turn, Ready, Delay", "death_saves": "Death saves on their turn",
	"cast": "Casting spells", "prepared": "Prepared spells", "levelup": "Level-ups",
	"attacks": "Damage of their attacks"}
const MODE_LABELS := {APPLY: "Apply at once (you can undo)", APPROVE: "Ask me first", OFF: "Not from the phone"}


## The seat's policy: every key of DEFAULTS, the seat's valid choices over the defaults.
static func of(seat: Dictionary) -> Dictionary:
	var out := DEFAULTS.duplicate()
	var own: Variant = seat.get("policy")
	if typeof(own) == TYPE_DICTIONARY:
		for k: String in DEFAULTS:
			var v: Variant = (own as Dictionary).get(k)
			if typeof(v) == TYPE_STRING and v in MODES[k]:
				out[k] = v
	return out


static func is_valid(key: String, mode: String) -> bool:
	return MODES.has(key) and mode in MODES[key]


## The more careful of two modes (off, then approve, then apply).
static func stricter(a: String, b: String) -> String:
	for m in [OFF, APPROVE]:
		if a == m or b == m:
			return m
	return APPLY


## The policy entries that differ from the defaults (what the seat file keeps).
static func stored(policy: Dictionary) -> Dictionary:
	var out := {}
	for k: String in DEFAULTS:
		if policy.has(k) and is_valid(k, str(policy[k])) and str(policy[k]) != DEFAULTS[k]:
			out[k] = str(policy[k])
	return out
