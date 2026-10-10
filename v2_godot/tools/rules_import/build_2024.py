"""SRD 5.2.1 (2024 rules): Open5e srd-2024 + Foundry spells24 + curated tables."""

import collections
import os
import re

import common as C
import curated_2024 as K
import curated_common as CC
import spells as S
from srd_pdf import normalize_value

RULESET = "srd-5.2.1"
PREFIX = "srd-2024_"
O5_FILES = ["CharacterClass", "ClassFeature", "ClassFeatureItem", "Spell", "SpellCastingOption", "Species",
            "SpeciesTrait", "Background", "BackgroundBenefit", "Feat", "FeatBenefit"]
COLUMN_KEYS = {
    "cantrips": "cantrips", "prepared-spells": "prepared", "spell-slots": "pact_slots", "slot-level": "pact_level",
    "rages": "rages", "rage-damage": "rage_damage", "weapon-mastery-count": "weapon_mastery", "bardic-die": "bardic_die",
    "channel-divinity-uses": "channel_divinity", "wild-shape-uses": "wild_shape", "second-wind-uses": "second_wind",
    "focus-points": "focus", "martial-arts-dice": "martial_arts", "unarmored-movement": "unarmored_movement",
    "favored-enemy-uses": "favored_enemy", "sneak-attack-column-data": "sneak_attack", "sorcery-points": "sorcery_points",
    "eldritch-invocation-count": "invocations", "proficiency-bonus": None,
}
for _i, _o in enumerate(["1st", "2nd", "3rd", "4th", "5th", "6th", "7th", "8th", "9th"], start=1):
    COLUMN_KEYS[f"slots-{_o}"] = f"s{_i}"
SPELL_KEYS = {"cantrips", "prepared", "pact_slots", "pact_level"} | {f"s{i}" for i in range(1, 10)}


def strip(pk):
    return pk[len(PREFIX):] if pk.startswith(PREFIX) else pk


def load(o5_dir):
    return {n: C.read_json(os.path.join(o5_dir, n + ".json")) for n in O5_FILES}


def _core_traits(desc):
    rows = dict(re.findall(r"^\|([^|]+)\|([^|]+)\|$", desc, re.M))
    skills_txt = rows.get("Skill Proficiencies", "")
    m = re.match(r"Choose (\d+):\s*(.*)$", skills_txt)
    if m:
        names = re.split(r",\s*(?:or\s+)?|\s+or\s+", m.group(2).strip().rstrip("."))
        skills = {"choose": int(m.group(1)), "from": [C.skill_id(n) for n in names if n.strip()]}
    else:
        m = re.match(r"Choose any (\d+) skills", skills_txt)
        skills = {"choose": int(m.group(1)), "from": [s[0] for s in C.SKILLS]}
    armor_txt = rows.get("Armor Training", "None")
    armor = [a for a in ("light", "medium", "heavy") if a in armor_txt.lower()] + (["shields"] if "shield" in armor_txt.lower() else [])
    weapons_txt = rows.get("Weapon Proficiencies", "")
    weapons = [w for w in ("simple", "martial") if w in weapons_txt.lower()]
    return {"skills": skills, "armor": armor, "armor_text": armor_txt, "weapons": weapons, "weapons_text": weapons_txt,
            "tools_text": rows.get("Tool Proficiencies", ""), "equipment": rows.get("Starting Equipment", "")}


def build_classes(o5, report):
    classes_pk = {c["pk"]: c["fields"] for c in o5["CharacterClass"]}
    items = collections.defaultdict(list)
    for it in o5["ClassFeatureItem"]:
        items[it["fields"]["parent"]].append(it["fields"])
    feats_by_parent = collections.defaultdict(list)
    for f in o5["ClassFeature"]:
        feats_by_parent[f["fields"]["parent"]].append(f)
    classes, subclasses, features = [], [], []
    for pk, cf in classes_pk.items():
        if cf["subclass_of"]:
            continue
        cid = strip(pk)
        cur = K.CLASSES[cid]
        cols = collections.defaultdict(dict)
        level_feats = collections.defaultdict(list)
        core = None
        for f in feats_by_parent[pk]:
            ff = f["fields"]
            suffix = f["pk"][len(pk) + 1:]
            col_items = [it for it in items[f["pk"]] if it["column_value"] is not None]
            if col_items:
                if suffix not in COLUMN_KEYS:
                    raise ValueError(f"{cid}: unknown table column {suffix!r}")
                key = COLUMN_KEYS[suffix]
                for it in col_items if key else []:
                    cols[key][it["level"]] = normalize_value(it["column_value"])
            if (ff["desc"] or "").strip() == "[Column data]":
                continue
            if suffix == "core-traits":
                core = _core_traits(ff["desc"])
                continue
            if suffix.endswith("spell-list"):
                continue
            name = K.FEATURE_NAME_FIXES.get(ff["name"], ff["name"])
            fid = f"{cid}-{C.slug(name)}"
            levels = sorted({it["level"] for it in items[f["pk"]] if it["column_value"] is None})
            levels = K.FEATURE_LEVEL_FIXES.get(fid, levels)
            features.append(C.compact({"id": fid, "name": name, "class": cid, "levels": levels,
                                       "text": C.clean_text(ff["desc"])}))
            for lv in levels:
                level_feats[lv].append(fid)
        casting = dict(cur["casting"]) if cur.get("casting") else None
        levels = []
        prev = {}
        for lv in range(1, 21):
            row = {"level": lv, "features": level_feats.get(lv, [])}
            vals = {k: v.get(lv, 0) for k, v in cols.items()}
            if casting and casting["progression"] in ("full", "half"):
                row["cantrips"] = vals.get("cantrips", 0)
                row["prepared"] = vals.get("prepared", 0)
                row["slots"] = [vals.get(f"s{i}", 0) for i in range(1, 10)]
            elif casting and casting["progression"] == "pact":
                row["cantrips"] = vals.get("cantrips", 0)
                row["prepared"] = vals.get("prepared", 0)
                row["pact"] = [vals.get("pact_slots", 0), vals.get("pact_level", 0)]
            other = {k: v for k, v in vals.items() if k not in SPELL_KEYS}
            if other:
                row["cols"] = other
            choices = []
            if lv == K.SUBCLASS_LEVEL:
                choices.append({"type": "subclass"})
            if lv in K.ASI.get(cid, K.ASI["default"]):
                choices.append({"type": "feat", "category": "general"})
            if lv == K.EPIC_BOON_LEVEL:
                choices.append({"type": "feat", "category": "epic_boon"})
            for col, ctype in K.COLUMN_CHOICES.items():
                if col in other and other[col] > prev.get(col, 0):
                    choices.append({"type": ctype, "count": other[col] - prev.get(col, 0)})
            choices.extend(cur["choices"].get(lv, []))
            if choices:
                row["choices"] = choices
            if lv in K.GRANTS.get(cid, {}):
                row["grants"] = K.GRANTS[cid][lv]
            prev = other
            levels.append(row)
        if core is None:
            raise ValueError(f"{cid}: no core traits table")
        mc = dict(cur["multiclass"])
        mc_out = C.compact({"min": CC.MULTICLASS_MIN[cid], "any": cid in CC.MULTICLASS_ANY or None,
                            "armor": mc.get("armor"), "weapons": mc.get("weapons"), "tools": mc.get("tools"),
                            "skills": mc.get("skills"), "skills_from": mc.get("skills_from")})
        classes.append(C.compact({
            "id": cid, "name": cf["name"], "hit_die": int(cf["hit_dice"].lstrip("Dd")),
            "primary_abilities": cur["primary"], "primary_any": cur.get("primary_any"),
            "saves": K.SAVES_FIXES.get(cid) or C.sort_abilities(C.ability(s) for s in cf["saving_throws"]),
            "skills": core["skills"], "armor": core["armor"], "weapons": core["weapons"],
            "proficiencies_text": C.compact({"armor": core["armor_text"], "weapons": core["weapons_text"],
                                             "tools": core["tools_text"]}),
            "equipment": core["equipment"], "multiclass": mc_out, "casting": casting,
            "subclass_level": K.SUBCLASS_LEVEL, "subclasses": [],
            "columns": [{"id": k, "name": C.COLUMN_NAMES[k]} for k in sorted(set(cols) - SPELL_KEYS)],
            "resources": cur.get("resources", []), "levels": levels,
        }))
    for c in classes:
        if all(row.get("cantrips", 0) == 0 for row in c["levels"]):
            for row in c["levels"]:
                row.pop("cantrips", None)
    by_id = {c["id"]: c for c in classes}
    for pk, cf in classes_pk.items():
        if not cf["subclass_of"]:
            continue
        sid, cid = strip(pk), strip(cf["subclass_of"])
        cur = K.SUBCLASSES[sid]
        level_feats = collections.defaultdict(list)
        spells_by_level, lists = {}, {}
        for f in feats_by_parent[pk]:
            ff = f["fields"]
            name = K.FEATURE_NAME_FIXES.get(ff["name"], ff["name"])
            fid = f"{sid}-{C.slug(name)}"
            levels = K.FEATURE_LEVEL_FIXES.get(fid, sorted({it["level"] for it in items[f["pk"]]}))
            features.append(C.compact({"id": fid, "name": name, "class": cid, "subclass": sid, "levels": levels,
                                       "text": C.clean_text(ff["desc"])}))
            for lv in levels:
                level_feats[lv].append(fid)
            for title, table in _spell_tables(ff["desc"]):
                target = spells_by_level if title is None else lists.setdefault(title, {})
                target.update(table)
        if not level_feats:
            report.append(f"{sid}: no features")
        sub = C.compact({
            "id": sid, "name": cf["name"], "class": cid,
            "levels": [C.compact({"level": lv, "features": level_feats[lv], "grants": K.SUBCLASS_GRANTS.get(sid, {}).get(lv)})
                       for lv in sorted(level_feats)],
            "spells": spells_by_level, "spell_lists": lists, "choices": cur.get("choices"),
            "resources": cur.get("resources"), "hp_per_class_level": cur.get("hp_per_class_level"),
        })
        subclasses.append(sub)
        by_id[cid].setdefault("subclasses", []).append(sid)
    order = {c: i for i, c in enumerate(CC.CLASS_ORDER)}
    classes.sort(key=lambda c: order[c["id"]])
    subclasses.sort(key=lambda s: order[s["class"]])
    return classes, subclasses, features


def _spell_tables(desc):
    """("arid" | None, {class level: [spell ids]}) for each always-prepared spell table in a feature text."""
    out = []
    for block in re.split(r"\n(?=Table: )", desc or ""):
        m = re.match(r"Table: (.+)", block)
        rows = re.findall(r"^\|(\d+)\|([^|]+)\|$", block, re.M)
        if not rows:
            continue
        title = m.group(1).strip() if m else ""
        land = re.match(r"(Arid|Polar|Temperate|Tropical) Land", title)
        table = {lv: [C.slug(n) for n in re.split(r",\s*", names.strip())] for lv, names in rows}
        out.append((land.group(1).lower() if land else None, table))
    return out


def build_spells(o5, foundry, report):
    out = []
    errors = []
    for s in o5["Spell"]:
        f = s["fields"]
        sid, name = strip(s["pk"]), f["name"]
        text, higher = C.clean_text(f["desc"]), C.clean_text(f["higher_level"])
        fd = foundry.get(name.lower())
        if fd is None:
            report.append(f"spell {name}: not in Foundry spells24")
        dur = (f["duration"] or "").strip()
        dur_text = ("Concentration, up to " + dur) if f["concentration"] else dur[:1].upper() + dur[1:]
        cost = _gp(f.get("material_cost")) or _gp_text(f.get("material_specified") or "")
        rec = {
            "id": sid, "name": name, "level": f["level"], "school": f["school"],
            "classes": sorted(strip(c) for c in f["classes"]),
            "cast": (S.foundry_cast(fd) if fd else None) or C.casting_kind(f["casting_time"]),
            "cast_note": f.get("reaction_condition") or "",
            "ritual": bool(f["ritual"]), "concentration": bool(f["concentration"]),
            "range": f["range_text"], "range_ft": C.range_feet(f["range_text"]),
            "components": [c for c, on in (("V", f["verbal"]), ("S", f["somatic"]), ("M", f["material"])) if on],
            "material": f["material_specified"] or "", "material_cost_gp": cost,
            # Open5e's material_consumed flag is wrong for 26 spells; the SRD component text says it.
            "material_consumed": S.consumed(f["material_specified"]),
            "duration": C.compact({"text": dur_text, "rounds": C.duration_rounds(dur_text)}),
        }
        rec.update(spell_mechanics(name, text, higher, fd, report))
        rec["text"] = text
        rec["higher"] = higher
        for k, v in K.SPELL_FIXES.get(sid, {}).items():
            rec[k] = v
        S.mark_stationary(rec)
        S.decide_save_success(rec, rec["text"], K.SAVE_SUCCESS, errors)
        out.append(C.compact(rec))
    if errors:
        raise ValueError("save outcomes to decide in curated_2024.SAVE_SUCCESS:\n" + "\n".join(errors))
    out.sort(key=lambda r: (r["level"], r["name"]))
    return out


def _gp(v):
    try:
        n = int(float(str(v)))
        return n if n > 0 else None
    except (TypeError, ValueError):
        return None


def _gp_text(text):
    m = re.search(r"worth (?:at least )?([\d,]+)\+? ?GP", text, re.I)
    return int(m.group(1).replace(",", "")) if m else None


def spell_mechanics(name, text, higher, fd, report):
    """area / save / attack / rolls from Foundry, cross-checked against the SRD text."""
    rec = {}
    t_area = S.text_area(text)
    f_area = S.foundry_area(fd, text) if fd else None
    area = t_area or f_area
    if t_area and f_area and not S.same_area(t_area, f_area):
        report.append(f"spell {name}: area text {t_area} vs Foundry {f_area} (text used)")
        area = t_area
    elif t_area and f_area:
        area = dict(f_area)
        area.update({k: v for k, v in t_area.items() if v})
    if area:
        rec["area"] = area
    f_save = S.foundry_save(fd) if fd else None
    t_save = S.text_save(text)
    if f_save and t_save and f_save["ability"] != t_save:
        report.append(f"spell {name}: save text {t_save} vs Foundry {f_save['ability']}")
    if f_save:
        rec["save"] = f_save
    elif t_save and re.search(r"\b(?:make|makes|succeed on) an? \w+ saving throw|\bsaving throw\b", text):
        rec["save"] = {"ability": t_save, "success": "half" if re.search(r"half as much damage", text, re.I) else "none"}
    att = S.foundry_attack(fd) if fd else None
    if att:
        rec["attack"] = att
    rolls = S.foundry_rolls(fd) if fd else []
    t_dmg = S.text_damage(text)
    for r in rolls:
        if r["kind"] == "damage" and not r.get("types"):
            types = sorted({t for d, t in t_dmg if d == r["dice"]})
            if types:
                r["types"] = types
    if not any(r["kind"] == "damage" for r in rolls) and t_dmg:
        rolls = S.text_rolls(text, higher) + rolls
        report.append(f"spell {name}: damage rolls taken from the text")
    if rolls:
        low = text.lower()

        def pos(r):
            hits = [low.find(f"{r['dice']} {t}") for t in r.get("types", [])]
            hits = [h for h in hits if h >= 0]
            return min(hits) if hits else len(low)
        rec["rolls"] = sorted(rolls, key=pos)
    f_dmg = {(r["dice"], t) for r in rolls if r["kind"] == "damage" for t in r.get("types", [])}
    missing = {d for d in t_dmg if d not in f_dmg}
    if missing:
        report.append(f"spell {name}: text damage {sorted(missing)} not in the rolls")
    return rec


def build_species(o5):
    traits = collections.defaultdict(list)
    for t in o5["SpeciesTrait"]:
        traits[t["fields"]["parent"]].append(t["fields"])
    out = []
    for sp in o5["Species"]:
        sid = strip(sp["pk"])
        rec = {"id": sid, "name": sp["fields"]["name"], "creature_type": "Humanoid", "traits": []}
        for t in sorted(traits[sp["pk"]], key=lambda t: t["order"]):
            if t["type"] == "SIZE":
                rec["size"] = re.findall(r"\b(Tiny|Small|Medium|Large)\b", t["desc"])
                rec["size_text"] = t["desc"]
            elif t["type"] == "SPEED":
                rec["speed"] = int(re.match(r"(\d+)", t["desc"]).group(1))
            else:
                if t["name"] == "Darkvision":
                    rec["darkvision"] = int(re.search(r"(\d+) feet", t["desc"]).group(1))
                rec["traits"].append({"name": t["name"], "text": C.clean_text(t["desc"])})
        rec.update(K.SPECIES_EXTRA.get(sid, {}))
        lin = K.LINEAGES.get(sid)
        if lin:
            rec["lineage_choice"] = lin["choice"]
            rec["lineages"] = [C.compact({"id": lid, "name": lname, "damage_type": dtype, "v1_race": K.V1_LINEAGE.get(lid),
                                          **K.LINEAGE_OVERRIDES.get(lid, {})}) for lid, lname, dtype in lin["options"]]
        out.append(C.compact(rec))
    return out


def build_backgrounds(o5):
    ben = collections.defaultdict(dict)
    for b in o5["BackgroundBenefit"]:
        ben[b["fields"]["parent"]][b["fields"]["type"]] = b["fields"]["desc"]
    out = []
    for bg in o5["Background"]:
        b = ben[bg["pk"]]
        feat = b["feat"].strip()
        m = re.match(r"(.+?) \((\w+)\)$", feat)
        out.append({
            "id": strip(bg["pk"]), "name": bg["fields"]["name"],
            "abilities": [C.ability(a) for a in re.split(r",\s*", b["ability_score"])],
            "feat": {"id": C.slug(m.group(1)), "list": m.group(2).lower()} if m else {"id": C.slug(feat)},
            "skills": [C.skill_id(n) for n in re.split(r"\s+and\s+|,\s*", b["skill_proficiency"])],
            "tools": b["tool_proficiency"], "equipment": b["equipment"].replace("*", ""),
        })
    return out


def build_feats(o5):
    ben = collections.defaultdict(list)
    for b in o5["FeatBenefit"]:
        ben[b["fields"]["parent"]].append(b["fields"])
    cats = {"Origin": "origin", "General": "general", "Fighting Style": "fighting_style", "Epic Boon": "epic_boon"}
    out = []
    for ft in o5["Feat"]:
        f = ft["fields"]
        benefits = [{"name": b["name"], "text": C.clean_text(b["desc"])} for b in ben[ft["pk"]]]
        level = re.search(r"Level (\d+)\+", f["prerequisite"] or "")
        out.append(C.compact({
            "id": strip(ft["pk"]), "name": f["name"], "category": cats[f["type"]],
            "prerequisite": f["prerequisite"], "min_level": int(level.group(1)) if level else None,
            "repeatable": any(b["name"] == "Repeatable" for b in benefits) or None,
            "grants": K.FEAT_GRANTS.get(strip(ft["pk"])),
            "text": C.clean_text(f["desc"]), "benefits": benefits,
        }))
    return out


def build(o5_dir, foundry_root, report):
    doc = C.read_json(os.path.join(o5_dir, "Document.json"))[0]["fields"]
    if "cc-by-40" not in doc.get("licenses", []):
        raise ValueError(f"Open5e srd-2024 is not marked CC-BY-4.0: {doc.get('licenses')}")
    o5 = load(o5_dir)
    foundry = S.load_foundry(os.path.join(foundry_root, "packs", "_source", "spells24"))
    classes, subclasses, features = build_classes(o5, report)
    spells = build_spells(o5, foundry, report)
    ids = {s["id"] for s in spells}
    for sub in subclasses:
        for table in [sub.get("spells", {})] + list(sub.get("spell_lists", {}).values()):
            for lv, names in table.items():
                for n in names:
                    if n not in ids:
                        raise ValueError(f"{sub['id']}: unknown spell {n} at level {lv}")
    return {
        "classes": classes, "subclasses": subclasses, "features": features, "spells": spells,
        "species": build_species(o5), "backgrounds": build_backgrounds(o5), "feats": build_feats(o5),
    }
