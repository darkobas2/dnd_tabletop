"""Numbers of a monster's trait or action read from its SRD text: attack, damage, saving throw, area, recharge, uses."""

import re

DAMAGE_TYPES = ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing", "poison",
                "psychic", "radiant", "slashing", "thunder"]
ABILITY = {"strength": "STR", "dexterity": "DEX", "constitution": "CON", "intelligence": "INT", "wisdom": "WIS",
           "charisma": "CHA"}
_TYPES = "|".join(DAMAGE_TYPES)
# "12 (2d6 + 5) Bludgeoning damage", "1 Piercing damage"
DAMAGE_RE = re.compile(r"\b(\d+)(?: \((\d+d\d+(?: [+-] \d+)?)\))? (%s) damage\b" % _TYPES, re.I)
ATTACK_2024 = re.compile(r"^(Melee or Ranged|Melee|Ranged) Attack Roll: ([+-]\d+)(.*?)(?:\bHit(?: or Miss)?:|\bMiss:|$)")
ATTACK_2014 = re.compile(r"^(Melee or Ranged|Melee|Ranged) (Weapon|Spell) Attack: ([+-]\d+) to hit(.*?)(?:\bHit:|$)")
SAVE_2024 = re.compile(r"\b(Strength|Dexterity|Constitution|Intelligence|Wisdom|Charisma) Saving Throw: DC (\d+)")
SAVE_2014 = re.compile(r"\bDC (\d+) (Strength|Dexterity|Constitution|Intelligence|Wisdom|Charisma) saving throw", re.I)
SHAPES = "Cone|Cube|Line|Sphere|Emanation|Cylinder"
AREA_LINE_2024 = re.compile(r"(\d+)-foot-long, (\d+)-foot-wide Line", re.I)
AREA_LINE_2014 = re.compile(r"(\d+)-foot line that is (\d+) feet wide|line that is (\d+) feet long and (\d+) feet wide", re.I)
AREA_RE = re.compile(r"(\d+)-foot(?:-radius)?,? (?:(\d+)-foot-(?:high|tall) )?(%s)\b" % SHAPES, re.I)


def typography(text):
    """The text style of the shipped data: straight quotes and an ASCII minus (the SRD sets some as en dashes: "1d4 \u2013
    1"); other en and em dashes as the SRD prints them."""
    t = (text.replace("\u2019", "'").replace("\u2018", "'").replace("\u201c", '"').replace("\u201d", '"')
         .replace("\u2212", "-").replace("\u00a0", " "))
    return re.sub(r"(\d+d\d+) \u2013 (\d)", r"\1 - \2", t)


def dice(expr):
    """"2d6 + 5" -> "2d6+5"."""
    return re.sub(r"\s+", "", expr)


def damage_list(text):
    """[{dice, avg, type, alt?, cond?}] in text order: "or N (..)" is an alternative, "... damage if/when ..." a
    condition."""
    out = []
    prev_end = None
    for m in DAMAGE_RE.finditer(text):
        avg = int(m.group(1))
        rec = {"dice": dice(m.group(2)) if m.group(2) else str(avg), "avg": avg, "type": m.group(3).lower()}
        if prev_end is not None and re.match(r"^(?:,| in melee| at range)? or $", text[prev_end:m.start()]):
            rec["alt"] = True
        tail = re.match(r"^,? (if|when|while|against|in melee|at range)\b([^.;]*?)(?=,? or \d|[.;]|$)", text[m.end():])
        if tail:
            rec["cond"] = (tail.group(1) + tail.group(2)).strip().rstrip(",")
        out.append(rec)
        prev_end = m.end()
    return out


def _reach_range(clause):
    out = {}
    m = re.search(r"reach (\d+) ft", clause)
    if m:
        out["reach"] = int(m.group(1))
    m = re.search(r"range (\d+)(?: ft\.)?(?:/(\d+))? ft", clause)
    if m:
        out["range"] = int(m.group(1))
        if m.group(2):
            out["long"] = int(m.group(2))
    return out


def attack(text, edition):
    """{type: melee|ranged|melee_or_ranged, bonus, reach?, range?, long?, spell?} or None."""
    if edition == "2024":
        m = ATTACK_2024.match(text)
        if not m:
            return None
        out = {"type": m.group(1).lower().replace(" ", "_"), "bonus": int(m.group(2))}
        out.update(_reach_range(m.group(3) or ""))
        return out
    m = ATTACK_2014.match(text)
    if not m:
        return None
    out = {"type": m.group(1).lower().replace(" ", "_"), "bonus": int(m.group(3))}
    if m.group(2) == "Spell":
        out["spell"] = True
    out.update(_reach_range(m.group(4)))
    return out


def save(text, edition):
    """(save {ability, dc, half?}, start, end) of the entry's saving throw: the first one that deals damage, else the
    first; the text up to the next saving throw is its part (half damage, the damage it deals). A 2014 "If the saving
    throw is successful, the target takes half" after a second saving throw still belongs to the first."""
    found = list((SAVE_2024 if edition == "2024" else SAVE_2014).finditer(text))
    if not found:
        return None, -1, -1
    parts = [(m, found[i + 1].start() if i + 1 < len(found) else len(text)) for i, m in enumerate(found)]
    m, end = next(((m, e) for m, e in parts if DAMAGE_RE.search(text[m.end():e])), parts[0])
    ability, dc = (m.group(1), m.group(2)) if edition == "2024" else (m.group(2), m.group(1))
    rec = {"ability": ABILITY[ability.lower()], "dc": int(dc)}
    half = r"Success: Half damage" if edition == "2024" else r"half as much damage|takes half the (?:\w+ )?damage"
    if re.search(half, text[m.end():end], re.I) or (edition == "2014" and m is found[0] and
                                                    re.search(r"If the saving throw is successful, the target takes half", text)):
        rec["half"] = True
    return rec, m.start(), end


def area(text):
    """{shape, size_ft, width_ft?, height_ft?} of the first area the text names."""
    m = AREA_LINE_2024.search(text) or AREA_LINE_2014.search(text)
    if m:
        size, width = (m.group(1), m.group(2)) if m.group(1) else (m.group(3), m.group(4))
        return {"shape": "line", "size_ft": int(size), "width_ft": int(width)}
    m = AREA_RE.search(text)
    if not m:
        return None
    out = {"shape": m.group(3).lower(), "size_ft": int(m.group(1))}
    if m.group(2):
        out["height_ft"] = int(m.group(2))
    return out


def name_info(name):
    """Recharge, uses and legendary cost written in an entry's name."""
    out = {}
    m = re.search(r"\(Recharge (\d)(?:[\u2013-]6)?\)", name)
    if m:
        out["recharge"] = int(m.group(1))
    m = re.search(r"\(Recharges? after a (Short or Long|Long) Rest\)", name, re.I)
    if m:
        out["recharge_rest"] = "short" if m.group(1).lower().startswith("short") else "long"
    m = re.search(r"\((\d+)/Day(?: Each)?(?:, or (\d+)/Day in Lair)?\)", name, re.I)
    if m:
        out["uses"] = {"count": int(m.group(1)), "per": "day"}
        if m.group(2):
            out["uses"]["lair"] = int(m.group(2))
    m = re.search(r"\(Costs (\d+) Actions\)", name)
    if m:
        out["cost"] = int(m.group(1))
    return out


def mechanics(name, text, edition):
    """The parsed numbers of one entry (keys only where the text has them)."""
    out = name_info(name)
    att = attack(text, edition)
    sv, at, end = save(text, edition)
    if att:
        out["attack"] = att
        hit = re.search(r"\bHit(?: or Miss)?: ", text)
        if hit:
            dmg = damage_list(text[hit.end():at if at > hit.start() else len(text)])
            if dmg:
                out["hit"] = dmg
    if sv:
        out["save"] = sv
        dmg = damage_list(text[at:end])
        if dmg:
            out["damage"] = dmg
    elif not att:
        dmg = damage_list(text)
        if dmg:
            out["damage"] = dmg
    ar = area(text)
    if ar and (sv or "damage" in out):
        out["area"] = ar
    return out
