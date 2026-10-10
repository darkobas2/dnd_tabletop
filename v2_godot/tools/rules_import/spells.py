"""Spell geometry, saves and rolls: Foundry dnd5e item data, checked against the SRD wording."""

import glob
import os
import re

import yaml

from common import ABILITY_NAMES, DAMAGE_TYPES, dice_str

SHAPES = {"sphere": "sphere", "radius": "sphere", "cylinder": "cylinder", "cube": "cube", "square": "square",
          "cone": "cone", "line": "line", "wall": "wall", "circle": "sphere"}
NUM = r"(\d+)"
DICE_RE = re.compile(r"^(\d+d\d+([+-]\d+)?|\d+)$")


def load_foundry(pack_dir):
    """{lower-case name: item} for every spell item of a Foundry pack, keeping only CC-BY-4.0 items."""
    out = {}
    for path in glob.glob(os.path.join(pack_dir, "**", "*.yml"), recursive=True):
        if os.path.basename(path) == "_folder.yml":
            continue
        with open(path, encoding="utf-8") as f:
            d = yaml.safe_load(f)
        if d.get("type") != "spell":
            continue
        if ((d.get("system") or {}).get("source") or {}).get("license") != "CC-BY-4.0":
            continue
        out[d["name"].lower().replace("’", "'")] = d
    return out


def _num(v):
    try:
        return int(float(str(v).strip()))
    except (TypeError, ValueError):
        return None


def foundry_area(d, text=""):
    t = (d["system"].get("target") or {}).get("template") or {}
    shape = SHAPES.get(t.get("type") or "")
    size = _num(t.get("size"))
    if not shape or not size:
        return None
    area = {"shape": shape, "size_ft": size}
    if _num(t.get("width")) and shape in ("line", "wall"):
        area["width_ft"] = _num(t.get("width"))
    if _num(t.get("height")) and shape in ("cylinder", "wall"):
        area["height_ft"] = _num(t.get("height"))
    rng = (d["system"].get("range") or {}).get("units")
    if t.get("type") == "radius" and rng == "self":
        area["shape"] = "emanation"
    if "emanation" in text.lower() and area["shape"] == "sphere" and rng == "self":
        area["shape"] = "emanation"
    return area


def text_area(text):
    """The first area of effect named in the spell text."""
    t = text.replace("‑", "-").replace("‐", "-")
    pats = [
        (r"\b" + NUM + r"-foot-radius, " + NUM + r"[- ]?foot[- ]?(?:high|tall) cylinder", lambda m: {"shape": "cylinder", "size_ft": int(m[1]), "height_ft": int(m[2])}),
        (r"\b" + NUM + r"-foot-radius sphere", lambda m: {"shape": "sphere", "size_ft": int(m[1])}),
        (r"\b" + NUM + r"-foot-radius cylinder", lambda m: {"shape": "cylinder", "size_ft": int(m[1])}),
        (r"\b" + NUM + r"-foot emanation", lambda m: {"shape": "emanation", "size_ft": int(m[1])}),
        (r"\b" + NUM + r"-foot cone", lambda m: {"shape": "cone", "size_ft": int(m[1])}),
        (r"\b" + NUM + r"-foot cube", lambda m: {"shape": "cube", "size_ft": int(m[1])}),
        (r"\b" + NUM + r"-foot(?:-| )square", lambda m: {"shape": "square", "size_ft": int(m[1])}),
        (r"\bline " + NUM + r" feet long and " + NUM + r" feet wide", lambda m: {"shape": "line", "size_ft": int(m[1]), "width_ft": int(m[2])}),
        (r"\b" + NUM + r"-foot-radius", lambda m: {"shape": "sphere", "size_ft": int(m[1])}),
    ]
    best = None
    low = t.lower()
    for pat, make in pats:
        m = re.search(pat, low)
        if m and (best is None or m.start() < best[0]):
            best = (m.start(), make(m))
    return best[1] if best else None


def text_save(text):
    m = re.search(r"\b(Strength|Dexterity|Constitution|Intelligence|Wisdom|Charisma) saving throw", text, re.I)
    return ABILITY_NAMES[m.group(1).lower()] if m else None


HALF_RE = re.compile(r"half as much damage|half the initial damage|takes half damage", re.I)


def text_save_success(text):
    """"half" when the SRD text gives half damage on a successful save, else "none"."""
    return "half" if HALF_RE.search(text or "") else "none"


def decide_save_success(rec, text, decided, errors):
    """save.success as the SRD text says. A disagreement with the datasets must be decided by hand ([decided]: spell
    id -> value, e.g. spells with several saves); an undecided one goes to [errors]."""
    save = rec.get("save")
    if not save or text_save(text) is None:
        return
    want = text_save_success(text)
    if rec["id"] in decided:
        save["success"] = decided[rec["id"]]
    elif save["success"] != want:
        errors.append(f"spell {rec['name']}: the SRD text says {want} on a successful save, the dataset {save['success']}")


STATIONARY_RE = re.compile(r"\bimmobile\b|\bremains stationary\b", re.I)


def mark_stationary(rec):
    """An emanation the text calls immobile or stationary stays where it was cast: area.moves_with_caster false."""
    area = rec.get("area")
    if area and area.get("shape") == "emanation" and STATIONARY_RE.search(rec.get("text") or ""):
        rec["area"] = dict(area, moves_with_caster=False)


def consumed(material):
    """The SRD component text says the spell consumes the material."""
    return True if re.search(r"\bconsume", material or "", re.I) else None


def text_damage(text):
    """{(dice, type)} named in the text: "8d6 Fire damage", "3d8 radiant damage"."""
    types = "|".join(DAMAGE_TYPES)
    return {(m.group(1), m.group(2).lower()) for m in
            re.finditer(r"\b(\d+d\d+)(?: ?\+ ?your spellcasting ability modifier)? (" + types + r") damage", text, re.I)}


def _scaling(part, cantrip):
    sc = part.get("scaling") or {}
    if (sc.get("mode") or "") not in ("whole", "half"):
        return None
    if sc.get("formula"):
        return str(sc["formula"]).strip()
    n = _num(sc.get("number")) or 1
    if not part.get("number"):
        return None
    return dice_str(n * int(part["number"]) if cantrip else n, part["denomination"])


def foundry_rolls(d):
    s = d["system"]
    level = int(s.get("level") or 0)
    rolls = []
    seen = set()
    acts = [a for a in (s.get("activities") or {}).values() if a.get("type") in ("save", "attack", "damage", "heal")]
    for a in acts:
        parts = []
        if a.get("type") == "heal" and a.get("healing"):
            parts.append(("heal", a["healing"]))
        for p in (a.get("damage") or {}).get("parts") or []:
            parts.append(("damage", p))
        for kind, p in parts:
            custom = (p.get("custom") or {})
            if custom.get("enabled") and custom.get("formula"):
                dice = custom["formula"]
            else:
                dice = dice_str(p.get("number"), p.get("denomination"), "" if "@" in str(p.get("bonus")) else p.get("bonus"))
            # Foundry formulas that reference item data have no portable meaning.
            if not dice or not DICE_RE.match(dice):
                continue
            types = sorted(t for t in (p.get("types") or []) if t != "healing" and t != "temphp")
            r = {"kind": "temp_hp" if "temphp" in (p.get("types") or []) else kind, "dice": dice}
            if types:
                r["types"] = types
            if "@mod" in str(p.get("bonus") or ""):
                r["add_mod"] = True
            per = _scaling(p, level == 0)
            if per and level == 0:
                r["per_tier"] = per
            elif per:
                r["per_slot"] = per
            key = (r["kind"], r["dice"], tuple(types))
            if key in seen:
                continue
            seen.add(key)
            if len(acts) > 1 and a.get("name"):
                r["label"] = a["name"]
            rolls.append(r)
    return rolls


def foundry_save(d):
    for a in (d["system"].get("activities") or {}).values():
        if a.get("type") != "save":
            continue
        ab = (a.get("save") or {}).get("ability")
        if isinstance(ab, list):
            ab = ab[0] if ab else None
        if ab:
            dmg = a.get("damage") or {}
            half = dmg.get("onSave") == "half" and bool(dmg.get("parts"))
            return {"ability": ABILITY_NAMES[ab], "success": "half" if half else "none"}
    return None


def foundry_attack(d):
    for a in (d["system"].get("activities") or {}).values():
        if a.get("type") == "attack":
            t = ((a.get("attack") or {}).get("type") or {}).get("value")
            return t or None
    return None


def same_area(a, b):
    if not a or not b:
        return a == b
    keys = ("shape", "size_ft", "width_ft", "height_ft")
    norm = {"square": "cube"}
    return all((norm.get(a.get(k), a.get(k)) if k == "shape" else a.get(k)) ==
               (norm.get(b.get(k), b.get(k)) if k == "shape" else b.get(k)) for k in keys if a.get(k) and b.get(k))


def text_per_slot(higher):
    """"increases by 1d6 for each spell slot level above 3" -> "1d6" (only when the text names a single increase)."""
    found = re.findall(r"increases by (\d+d\d+) for (?:each|every) (?:spell )?slot level above", higher or "", re.I)
    return found[0] if len(set(found)) == 1 else None


def text_rolls(text, higher):
    """Damage rolls named in the text, for spells the item data does not model."""
    per = text_per_slot(higher)
    out = []
    for dice, dtype in sorted(text_damage(text), key=lambda d: text.lower().find(d[0])):
        r = {"kind": "damage", "dice": dice, "types": [dtype]}
        if per and per.split("d")[1] == dice.split("d")[1]:
            r["per_slot"] = per
        out.append(r)
    return out


def foundry_cast(d):
    """"action" / "bonus_action" / "reaction" / "10 minutes" / "8 hours" from the item's activation."""
    act = d["system"].get("activation") or {}
    kind = act.get("type") or ""
    if kind in ("action", "reaction"):
        return kind
    if kind == "bonus":
        return "bonus_action"
    n = _num(act.get("value")) or 1
    if kind in ("minute", "hour"):
        return f"{n} {kind}{'s' if n != 1 else ''}"
    return None
