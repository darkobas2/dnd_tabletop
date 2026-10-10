class_name PortraitConsent
extends RefCounted
## The player's consent to send a photo to Google (decisions D7, D15): versioned texts in English and Slovenian, and the
## record kept in the job and, after accept, in character.json: {at, text_version, adult: true, lang, player} (plus
## withdrawn_at once the player withdrew it).

const TEXT_VERSION := 2
const LANGS: PackedStringArray = ["en", "sl"]
## Both texts side by side (the consent screen at a mixed table).
const BOTH := "en+sl"
const TEXT := {
	"en": {
		"lang": "English",
		"title": "Your photo → an AI token",
		"intro": "To draw your character's token in your likeness, the DM's laptop sends one downscaled photo of you and your "
			+ "character choices (species, class, style and your wishes) to Google's Gemini API, paid from the DM's account.",
		"points": [
			"Google does not use it to train its models (a paid service).",
			"Google keeps the photo and the result for 55 days to detect abuse. The DM cannot delete that copy.",
			"On this laptop the photo is kept only until the token is accepted, and deleted after 24 hours at the latest. It never goes into the token library or the game files.",
			"You can withdraw at any time: the photo is deleted and you get a token from the library instead.",
			"You must be 18 or older. Players under 18 get a token from the library.",
		],
		"agree": "I agree",
		"decline": "No, thanks",
	},
	"sl": {
		"lang": "Slovenščina",
		"title": "Tvoja fotografija → žeton z umetno inteligenco",
		"intro": "Da bo žeton tvojega lika podoben tebi, prenosnik vodje igre (DM) pošlje eno pomanjšano fotografijo tebe in "
			+ "izbire za tvoj lik (vrsta, razred, slog in tvoje želje) Googlovemu vmesniku Gemini API, ki ga plača vodja igre.",
		"points": [
			"Google je ne uporablja za učenje svojih modelov (plačljiva storitev).",
			"Google fotografijo in rezultat hrani 55 dni zaradi odkrivanja zlorab. Vodja igre te kopije ne more izbrisati.",
			"Na tem prenosniku je fotografija shranjena le, dokler žetona ne sprejmeš, in najpozneje po 24 urah izbrisana. Nikoli ne pride v knjižnico žetonov ali v datoteke igre.",
			"Soglasje lahko kadar koli prekličeš: fotografija se izbriše, namesto nje pa dobiš žeton iz knjižnice.",
			"Imeti moraš vsaj 18 let. Igralci, mlajši od 18 let, dobijo žeton iz knjižnice.",
		],
		"agree": "Strinjam se",
		"decline": "Ne, hvala",
	},
}
## What the DM confirms before the player sees the consent screen.
const ATTESTATION := "I confirm that this player is 18 or older."
const MINOR_NOTE := "Players under 18 get a token from the library: the AI token is not available for them."


## The consent screen of [param lang] as plain text.
static func text_of(lang: String) -> String:
	var t: Dictionary = TEXT.get(lang, TEXT["en"])
	var lines := PackedStringArray([String(t.title), "", String(t.intro), ""])
	for p: String in t.points:
		lines.append("• " + p)
	return "\n".join(lines)


## The record of an accepted consent screen; [param adult]: the DM's attestation; [param player]: who agreed.
static func record(lang: String, adult: bool, player: String = "") -> Dictionary:
	return {"at": PortraitJobs.now_iso(), "text_version": TEXT_VERSION, "adult": adult,
		"lang": lang if lang in LANGS or lang == BOTH else "en", "player": player.strip_edges()}


## True for a record of the current text with the DM's 18+ attestation that was not withdrawn.
static func is_valid(consent: Variant) -> bool:
	if not consent is Dictionary:
		return false
	var c: Dictionary = consent
	return c.get("adult") == true and _int(c.get("text_version")) == TEXT_VERSION and str(c.get("at", "")) != "" \
		and str(c.get("withdrawn_at", "")) == ""


## Why a paid call may not use [param consent] ("" = it may).
static func problem(consent: Variant) -> String:
	if not consent is Dictionary or (consent as Dictionary).is_empty():
		return "The player has not accepted the consent screen."
	if str((consent as Dictionary).get("withdrawn_at", "")) != "":
		return "The player withdrew this consent."
	if (consent as Dictionary).get("adult") != true:
		return "The DM has not confirmed that the player is 18 or older."
	if _int((consent as Dictionary).get("text_version")) != TEXT_VERSION:
		return "The consent was given to an earlier text: the player has to accept the current one."
	return "" if is_valid(consent) else "The consent record is incomplete."


## A stored consent counts again only for the same player (the character's player field) and while it stands.
static func reusable(consent: Variant, player: String) -> bool:
	return is_valid(consent) and _norm(str((consent as Dictionary).get("player", ""))) == _norm(player)


## A copy marked as withdrawn now.
static func withdrawn(consent: Dictionary) -> Dictionary:
	var c := consent.duplicate(true)
	c["withdrawn_at"] = PortraitJobs.now_iso()
	return c


static func _norm(s: String) -> String:
	return s.strip_edges().to_lower()


## JSON numbers arrive as floats.
static func _int(v: Variant) -> int:
	return int(v) if v is int or v is float else 0
