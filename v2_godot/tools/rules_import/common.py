"""Helpers shared by both ruleset builders."""

import json
import os
import re

ABILITIES = ["STR", "DEX", "CON", "INT", "WIS", "CHA"]
ABILITY_NAMES = {"strength": "STR", "dexterity": "DEX", "constitution": "CON", "intelligence": "INT",
                 "wisdom": "WIS", "charisma": "CHA", "str": "STR", "dex": "DEX", "con": "CON", "int": "INT",
                 "wis": "WIS", "cha": "CHA"}
SKILLS = [
    ("acrobatics", "Acrobatics", "DEX"), ("animal-handling", "Animal Handling", "WIS"), ("arcana", "Arcana", "INT"),
    ("athletics", "Athletics", "STR"), ("deception", "Deception", "CHA"), ("history", "History", "INT"),
    ("insight", "Insight", "WIS"), ("intimidation", "Intimidation", "CHA"), ("investigation", "Investigation", "INT"),
    ("medicine", "Medicine", "WIS"), ("nature", "Nature", "INT"), ("perception", "Perception", "WIS"),
    ("performance", "Performance", "CHA"), ("persuasion", "Persuasion", "CHA"), ("religion", "Religion", "INT"),
    ("sleight-of-hand", "Sleight of Hand", "DEX"), ("stealth", "Stealth", "DEX"), ("survival", "Survival", "WIS"),
]
SKILL_BY_NAME = {name.lower(): sid for sid, name, _ in SKILLS}


def skill_id(name):
    """Skill id from its name; tolerates broken words ("Na ture")."""
    key = re.sub(r"[^a-z]", "", name.lower())
    for sid, sname, _ in SKILLS:
        if re.sub(r"[^a-z]", "", sname.lower()) == key:
            return sid
    raise KeyError(name)
DAMAGE_TYPES = ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing", "poison",
                "psychic", "radiant", "slashing", "thunder"]
HIT_DIE_FIXED = {6: 4, 8: 5, 10: 6, 12: 7}
COLUMN_NAMES = {
    "rages": "Rages", "rage_damage": "Rage Damage", "weapon_mastery": "Weapon Mastery", "bardic_die": "Bardic Die",
    "channel_divinity": "Channel Divinity", "wild_shape": "Wild Shape", "second_wind": "Second Wind",
    "focus": "Focus Points", "ki": "Ki Points", "martial_arts": "Martial Arts", "unarmored_movement": "Unarmored Movement",
    "favored_enemy": "Favored Enemy", "sneak_attack": "Sneak Attack", "sorcery_points": "Sorcery Points",
    "invocations": "Eldritch Invocations",
}


def slug(text):
    t = text.lower().replace("’", "").replace("'", "")
    return re.sub(r"[^a-z0-9]+", "-", t).strip("-")


def ability(text):
    return ABILITY_NAMES[text.strip().lower()]


def sort_abilities(abilities):
    return sorted(set(abilities), key=ABILITIES.index)


def clean_text(text):
    """SRD text as plain paragraphs; typographic apostrophes kept as typed in the source."""
    if text is None:
        return ""
    if isinstance(text, list):
        text = "\n\n".join(t for t in text if t)
    text = text.replace("\r\n", "\n").replace(" ", " ")
    text = re.sub(r"[ \t]+\n", "\n", text)
    return re.sub(r"\n{3,}", "\n\n", text).strip()


def strip_html(text):
    """Foundry descriptions: HTML plus [[...]] / @UUID[...]{label} enrichers."""
    t = re.sub(r"@\w+\[[^\]]*\]\{([^}]*)\}", r"\1", text or "")
    t = re.sub(r"@\w+\[[^\]]*\]", "", t)
    t = re.sub(r"\[\[/?\w+ ([^\]]*)\]\]", r"\1", t)
    t = re.sub(r"\[\[[^\]]*\]\]", "", t)
    t = re.sub(r"</p>\s*<p>", "\n\n", t)
    t = re.sub(r"<br\s*/?>", "\n", t)
    t = re.sub(r"<li>", "\n- ", t)
    t = re.sub(r"<[^>]+>", "", t)
    t = t.replace("&amp;", "&").replace("&nbsp;", " ").replace("&lt;", "<").replace("&gt;", ">")
    return clean_text(re.sub(r"[ \t]{2,}", " ", t))


def duration_rounds(text):
    """Rounds of a spell duration (1 minute = 10 rounds); None when open-ended."""
    t = text.lower().replace("concentration,", "").replace("concentration", "").replace("up to", "").strip()
    t = t.replace("one ", "1 ")
    if t.startswith("instantaneous"):
        return 0
    m = re.match(r"^(\d+)\s*(round|minute|hour|day)s?\b", t)
    if not m:
        return None
    n = int(m.group(1))
    return n * {"round": 1, "minute": 10, "hour": 600, "day": 14400}[m.group(2)]


def range_feet(text):
    """Feet for a range text; 0 for Self, 5 for Touch, None when not a distance."""
    t = text.strip().lower()
    if t.startswith("self"):
        return 0
    if t.startswith("touch"):
        return 5
    m = re.match(r"^([\d,]+)\s*(feet|foot|ft)", t)
    if m:
        return int(m.group(1).replace(",", ""))
    m = re.match(r"^(\d+)\s*miles?", t)
    if m:
        return int(m.group(1)) * 5280
    return None


def casting_kind(text):
    """"1 bonus action" / "bonus-action" -> "bonus_action"; "1minute" -> "1 minute"."""
    t = text.strip().lower().replace("-", " ")
    t = re.sub(r"^(\d+)(minute|minutes|hour|hours)", r"\1 \2", t)
    t = re.sub(r"^1 (action|bonus action|reaction)", r"\1", t)
    for kind in ("bonus action", "reaction", "action"):
        if t.startswith(kind):
            return kind.replace(" ", "_")
    m = re.match(r"^(\d+ (?:minute|minutes|hour|hours))\b", t)
    return m.group(1) if m else t


def dice_str(number, denomination, bonus=""):
    if not number or not denomination:
        return str(bonus).strip() if bonus else ""
    d = f"{int(number)}d{int(denomination)}"
    b = str(bonus or "").strip()
    if b and re.match(r"^[+-]?\d+$", b) and int(b) != 0:
        d += f"{int(b):+d}"
    return d


def write_json(path, data):
    """Compact JSON: one record per line for top-level lists, otherwise one line."""
    os.makedirs(os.path.dirname(path), exist_ok=True)

    def one(v):
        return json.dumps(v, ensure_ascii=False, separators=(",", ":"))

    with open(path, "w", encoding="utf-8") as f:
        if isinstance(data, list):
            f.write("[\n" + ",\n".join(one(r) for r in data) + "\n]\n")
        else:
            f.write(one(data) + "\n")


def read_json(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def compact(d):
    """Drops None and empty values."""
    return {k: v for k, v in d.items() if v is not None and v != [] and v != {} and v != ""}
