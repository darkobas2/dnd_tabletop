"""SRD 5.1 (2014 rules): 5e-database 2014 + Foundry spells (area templates) + curated tables."""

import collections
import os
import re

import common as C
import curated_2014 as K
import curated_common as CC
import spells as S
from build_2024 import spell_mechanics

RULESET = "srd-5.1"
DB_FILES = ["Classes", "Levels", "Features", "Subclasses", "Spells", "Races", "Subraces", "Traits", "Feats", "Backgrounds"]


def load(db_dir):
    return {n: C.read_json(os.path.join(db_dir, f"5e-SRD-{n}.json")) for n in DB_FILES}


def _text(desc):
    return C.clean_text("\n\n".join(desc) if isinstance(desc, list) else desc)


def _feature_name(name):
    """"Spellcasting: Cleric" -> "Spellcasting"."""
    return re.sub(r"^Spellcasting: \w+$", "Spellcasting", name)


def _columns(cid, row):
    sc = row.get("class_specific") or {}
    out = {}
    if cid == "barbarian":
        out["rages"] = -1 if sc.get("rage_count", 0) >= 9999 else sc.get("rage_count", 0)
        out["rage_damage"] = sc.get("rage_damage_bonus", 0)
    elif cid == "bard":
        out["bardic_die"] = f"d{sc['bardic_inspiration_die']}"
    elif cid == "cleric":
        out["channel_divinity"] = sc.get("channel_divinity_charges", 0)
    elif cid == "monk":
        ma = sc["martial_arts"]
        out.update({"martial_arts": f"{ma['dice_count']}d{ma['dice_value']}", "ki": sc.get("ki_points", 0),
                    "unarmored_movement": sc.get("unarmored_movement", 0)})
    elif cid == "rogue":
        sa = sc["sneak_attack"]
        out["sneak_attack"] = f"{sa['dice_count']}d{sa['dice_value']}"
    elif cid == "sorcerer":
        out["sorcery_points"] = sc.get("sorcery_points", 0)
    elif cid == "warlock":
        out["invocations"] = sc.get("invocations_known", 0)
    return out


def build_classes(db):
    feats_by_index = {f["index"]: f for f in db["Features"]}
    features = {}

    def add_feature(f, owner, cid, sub=None, level=None):
        fid = f"{owner}-{C.slug(_feature_name(f['name']))}"
        rec = features.get(fid)
        if rec is None:
            rec = features[fid] = C.compact({"id": fid, "name": _feature_name(f["name"]), "class": cid, "subclass": sub,
                                            "levels": [], "text": _text(f["desc"])})
            rec.setdefault("levels", [])
        if level is not None and level not in rec["levels"]:
            rec["levels"].append(level)
        return fid

    levels_by = collections.defaultdict(dict)
    sub_levels = collections.defaultdict(dict)
    for row in db["Levels"]:
        if row.get("subclass"):
            sub_levels[row["subclass"]["index"]][row["level"]] = row
        else:
            levels_by[row["class"]["index"]][row["level"]] = row
    classes = []
    for c in db["Classes"]:
        cid = c["index"]
        cur = K.CLASSES[cid]
        casting = dict(cur["casting"]) if cur.get("casting") else None
        rows, prev = [], {}
        for lv in range(1, 21):
            src = levels_by[cid][lv]
            row = {"level": lv, "features": [add_feature(feats_by_index[f["index"]], cid, cid, level=lv)
                                             for f in src.get("features", [])]}
            sc = src.get("spellcasting") or {}
            if casting:
                slots = [sc.get(f"spell_slots_level_{i}", 0) for i in range(1, 10)]
                row["cantrips"] = sc.get("cantrips_known", 0)
                if casting["prepare"] == "known":
                    row["known"] = sc.get("spells_known", 0)
                if casting["progression"] == "pact":
                    nz = [(i + 1, n) for i, n in enumerate(slots) if n]
                    row["pact"] = [nz[-1][1], nz[-1][0]] if nz else [0, 0]
                else:
                    row["slots"] = slots
            cols = _columns(cid, src)
            cols.update(K.TABLE_FIXES.get(cid, {}).get(lv, {}))
            if cols:
                row["cols"] = cols
            choices = []
            if lv == K.SUBCLASS_LEVEL[cid]:
                choices.append({"type": "subclass"})
            if lv in K.ASI.get(cid, K.ASI["default"]):
                choices.append({"type": "asi"})
            for col, ctype in K.COLUMN_CHOICES.items():
                if col in cols and cols[col] > prev.get(col, 0):
                    choices.append({"type": ctype, "count": cols[col] - prev.get(col, 0)})
            choices.extend(cur["choices"].get(lv, []))
            if choices:
                row["choices"] = choices
            if lv in K.GRANTS.get(cid, {}):
                row["grants"] = K.GRANTS[cid][lv]
            prev = cols
            rows.append(row)
        prof = [p["index"] for p in c.get("proficiencies", [])]
        armor = [a for a in ("light", "medium", "heavy") if f"{a}-armor" in prof or "all-armor" in prof] + \
                (["shields"] if "shields" in prof else [])
        weapons = [w for w in ("simple", "martial") if f"{w}-weapons" in prof]
        skill_choice = next((p for p in c.get("proficiency_choices", []) if "skill" in p.get("desc", "").lower()
                             or any("skill-" in (o.get("item") or {}).get("index", "") for o in p["from"].get("options", []))), None)
        skills = {"choose": skill_choice["choose"],
                  "from": [o["item"]["index"].replace("skill-", "") for o in skill_choice["from"]["options"]]}
        mc = cur["multiclass"]
        cols_seen = sorted({k for r in rows for k in r.get("cols", {})})
        classes.append(C.compact({
            "id": cid, "name": c["name"], "hit_die": c["hit_die"], "primary_abilities": cur["primary"],
            "primary_any": cur.get("primary_any"), "saves": C.sort_abilities(C.ability(s["index"]) for s in c["saving_throws"]),
            "skills": skills, "armor": armor, "weapons": weapons,
            "proficiencies_text": {"all": ", ".join(p["name"] for p in c.get("proficiencies", [])
                                                    if not p["index"].startswith("saving-throw"))},
            "multiclass": C.compact({"min": CC.MULTICLASS_MIN[cid], "any": cid in CC.MULTICLASS_ANY or None,
                                     "armor": mc.get("armor"), "weapons": mc.get("weapons"), "tools": mc.get("tools"),
                                     "skills": mc.get("skills"), "skills_from": mc.get("skills_from")}),
            "casting": casting, "subclass_level": K.SUBCLASS_LEVEL[cid], "subclasses": [],
            "columns": [{"id": k, "name": C.COLUMN_NAMES[k]} for k in cols_seen],
            "resources": cur["resources"], "levels": rows,
        }))
    for c in classes:
        if all(row.get("cantrips", 0) == 0 for row in c["levels"]):
            for row in c["levels"]:
                row.pop("cantrips", None)
    by_id = {c["id"]: c for c in classes}
    subclasses = []
    for s in db["Subclasses"]:
        key, cid = s["index"], s["class"]["index"]
        cur = K.SUBCLASSES[key]
        sid = cur["id"]
        lv_feats = {}
        for lv, row in sorted(sub_levels[key].items()):
            if row.get("features"):
                lv_feats[lv] = [add_feature(feats_by_index[f["index"]], sid, cid, sid, lv) for f in row["features"]]
        spells_by_level = collections.defaultdict(list)
        lands = collections.defaultdict(lambda: collections.defaultdict(list))
        for entry in s.get("spells", []):
            lv = next(int(p["index"].split("-")[-1]) for p in entry["prerequisites"] if p["type"] == "level")
            land = next((p["index"].replace("circle-of-the-land-", "") for p in entry["prerequisites"]
                         if p["type"] == "feature"), None)
            target = lands[land] if land else spells_by_level
            target[str(lv)].append(entry["spell"]["index"])
        rec = {"id": sid, "name": cur["name"], "class": cid, "text": _text(s.get("desc", [])),
               "levels": [C.compact({"level": lv, "features": f, "grants": K.SUBCLASS_GRANTS.get(key, {}).get(lv)})
                          for lv, f in lv_feats.items()],
               "choices": cur.get("choices"), "resources": cur.get("resources"),
               "hp_per_class_level": cur.get("hp_per_class_level")}
        spells_by_level.update(K.SUBCLASS_SPELL_FIXES.get(key, {}))
        if key in K.EXPANDED_LIST:
            rec["expanded_spells"] = dict(spells_by_level)
        else:
            rec["spells"] = dict(spells_by_level)
        if lands:
            rec["spell_lists"] = {k: dict(v) for k, v in sorted(lands.items())}
        subclasses.append(C.compact(rec))
        by_id[cid].setdefault("subclasses", []).append(sid)
    for f in db["Features"]:
        if f.get("parent"):
            owner = K.SUBCLASSES[f["subclass"]["index"]]["id"] if f.get("subclass") else f["class"]["index"]
            parent = f"{owner}-{C.slug(_feature_name(feats_by_index[f['parent']['index']]['name']))}"
            fid = add_feature(f, owner, f["class"]["index"], (K.SUBCLASSES[f["subclass"]["index"]]["id"]
                                                              if f.get("subclass") else None))
            features[fid]["option_of"] = parent
    order = {c: i for i, c in enumerate(CC.CLASS_ORDER)}
    classes.sort(key=lambda c: order[c["id"]])
    subclasses.sort(key=lambda s: order[s["class"]])
    for f in features.values():
        f["levels"].sort()
    return classes, subclasses, list(features.values())


def build_spells(db, foundry, report):
    out = []
    errors = []
    for s in db["Spells"]:
        sid, name = s["index"], s["name"]
        text, higher = _text(s["desc"]), _text(s.get("higher_level", []))
        dur = s["duration"]
        dur_text = ("Concentration, up to " + dur[len("Up to "):]) if s["concentration"] and dur.lower().startswith("up to") else dur
        material = (s.get("material") or "").rstrip(".")
        cost = re.search(r"worth (?:at least )?([\d,]+) ?gp", material, re.I)
        rec = {
            "id": sid, "name": name, "level": s["level"], "school": s["school"]["index"],
            "classes": sorted(c["index"] for c in s["classes"]),
            "cast": C.casting_kind(s["casting_time"]), "ritual": bool(s["ritual"]), "concentration": bool(s["concentration"]),
            "range": s["range"], "range_ft": C.range_feet(s["range"]), "components": s["components"],
            "material": material[:1].lower() + material[1:] if material else "",
            "material_cost_gp": int(cost.group(1).replace(",", "")) if cost else None,
            "material_consumed": S.consumed(material),
            "duration": C.compact({"text": dur_text, "rounds": C.duration_rounds(dur_text)}),
        }
        fd = foundry.get(name.lower())
        if fd is None:
            report.append(f"spell {name}: not in Foundry spells")
        mech = spell_mechanics(name, text, higher, fd, report)
        mech.update(_db_mechanics(s, mech, report))
        rec.update(mech)
        rec["text"] = text
        rec["higher"] = higher
        for k, v in K.SPELL_FIXES.get(sid, {}).items():
            rec[k] = v
        S.mark_stationary(rec)
        S.decide_save_success(rec, rec["text"], K.SAVE_SUCCESS, errors)
        out.append(C.compact(rec))
    if errors:
        raise ValueError("save outcomes to decide in curated_2014.SAVE_SUCCESS:\n" + "\n".join(errors))
    out.sort(key=lambda r: (r["level"], r["name"]))
    return out


def _db_mechanics(s, mech, report):
    """5e-database's own save, attack and dice; they win where the Foundry item is silent."""
    out = {}
    dc = s.get("dc")
    if dc and not mech.get("save"):
        out["save"] = {"ability": C.ability(dc["dc_type"]["index"]), "success": "half" if dc.get("dc_success") == "half" else "none"}
    elif dc and mech.get("save") and C.ability(dc["dc_type"]["index"]) != mech["save"]["ability"]:
        report.append(f"spell {s['name']}: save 5e-database {dc['dc_type']['index']} vs {mech['save']['ability']}")
    if s.get("attack_type") and not mech.get("attack"):
        out["attack"] = s["attack_type"]
    rolls = []
    for d in s.get("damage", []) if isinstance(s.get("damage"), list) else ([s["damage"]] if s.get("damage") else []):
        rolls.append(_db_roll("damage", d.get("damage_at_slot_level") or d.get("damage_at_character_level") or {},
                              [d["damage_type"]["index"]] if d.get("damage_type") else [],
                              bool(d.get("damage_at_character_level"))))
    if s.get("heal_at_slot_level"):
        rolls.append(_db_roll("heal", s["heal_at_slot_level"], [], False))
    rolls = [r for r in rolls if r]
    if rolls and not mech.get("rolls"):
        out["rolls"] = rolls
    elif rolls and mech.get("rolls"):
        mine = {(r["dice"]) for r in mech["rolls"]}
        for r in rolls:
            if r["dice"] not in mine:
                report.append(f"spell {s['name']}: 5e-database roll {r['dice']} not in the item rolls {sorted(mine)}")
    return out


def _db_roll(kind, table, types, by_char_level):
    if not table:
        return None
    keys = sorted(table, key=int)
    base = table[keys[0]]
    m = re.match(r"^(\d+)d(\d+)(.*)$", base.replace(" ", ""))
    if not m:
        return None
    r = {"kind": kind, "dice": f"{m.group(1)}d{m.group(2)}"}
    if types:
        r["types"] = types
    if "MOD" in m.group(3):
        r["add_mod"] = True
    if len(keys) > 1:
        m2 = re.match(r"^(\d+)d(\d+)", table[keys[1]].replace(" ", ""))
        if m2 and m2.group(2) == m.group(2):
            step = int(m2.group(1)) - int(m.group(1))
            if step > 0:
                r["per_tier" if by_char_level else "per_slot"] = f"{step}d{m.group(2)}"
    return r


def build_races(db):
    traits = {t["index"]: t for t in db["Traits"]}
    subs = collections.defaultdict(list)
    for s in db["Subraces"]:
        subs[s["race"]["index"]].append(s)

    def bonuses(lst):
        return {C.ability(b["ability_score"]["index"]): b["bonus"] for b in lst}

    def trait_list(refs):
        return [{"name": traits[t["index"]]["name"], "text": _text(traits[t["index"]]["desc"])} for t in refs]

    out = []
    for r in db["Races"]:
        rid = r["index"]
        rec = {"id": rid, "name": r["name"], "creature_type": "Humanoid", "size": [r["size"]],
               "size_text": r.get("size_description", ""), "speed": r["speed"],
               "ability_bonuses": bonuses(r.get("ability_bonuses", [])), "traits": trait_list(r.get("traits", [])),
               "languages": [lang["name"] for lang in r.get("languages", [])]}
        opt_ = r.get("ability_bonus_options")
        if opt_:
            rec["ability_choice"] = {"count": opt_["choose"], "bonus": 1,
                                     "from": [C.ability(o["ability_score"]["index"]) for o in opt_["from"]["options"]]}
        dv = next((t for t in r.get("traits", []) if "darkvision" in t["index"]), None)
        if dv:
            m = re.search(r"(\d+) feet", _text(traits[dv["index"]]["desc"]))
            rec["darkvision"] = int(m.group(1)) if m else 60
        rec.update(K.RACES.get(rid, {}))
        lin = []
        for s in subs.get(rid, []):
            lin.append(C.compact({"id": s["index"], "name": s["name"], "ability_bonuses": bonuses(s.get("ability_bonuses", [])),
                                  "traits": trait_list(s.get("racial_traits", [])), **K.SUBRACES.get(s["index"], {})}))
        if rid == "dragonborn":
            rec["lineage_choice"] = "Draconic Ancestry"
            lin = [{"id": i, "name": n, "damage_type": d, "breath": {"shape": shape, "save": save,
                                                                      "size_ft": 30 if shape == "line" else 15, "width_ft": 5 if shape == "line" else None}}
                   for i, n, d, shape, save in K.DRAGONBORN_ANCESTRY]
            for x in lin:
                x["breath"] = C.compact(x["breath"])
        elif lin:
            rec["lineage_choice"] = "Subrace"
        if lin:
            rec["lineages"] = lin
        out.append(C.compact(rec))
    return out


def build_backgrounds(db):
    out = []
    for b in db["Backgrounds"]:
        skills = [p["index"].replace("skill-", "") for p in b.get("starting_proficiencies", []) if p["index"].startswith("skill-")]
        feat = b.get("feature") or {}
        out.append(C.compact({
            "id": b["index"], "name": b["name"], "skills": skills,
            "languages": (b.get("language_options") or {}).get("choose"),
            "equipment": ", ".join(e["equipment"]["name"] + (f" ({e['quantity']})" if e.get("quantity", 1) > 1 else "")
                                   for e in b.get("starting_equipment", [])),
            "feature": {"name": feat.get("name", ""), "text": _text(feat.get("desc", []))},
        }))
    return out


def build_feats(db):
    out = []
    for f in db["Feats"]:
        pre = {C.ability(p["ability_score"]["index"]): p["minimum_score"] for p in f.get("prerequisites", [])
               if p.get("ability_score")}
        out.append(C.compact({"id": f["index"], "name": f["name"], "category": "general",
                              "prerequisite": ", ".join(f"{k} {v}" for k, v in pre.items()), "min_scores": pre,
                              "text": _text(f["desc"])}))
    return out


def build(db_dir, foundry_root, report):
    db = load(db_dir)
    foundry = S.load_foundry(os.path.join(foundry_root, "packs", "_source", "spells"))
    classes, subclasses, features = build_classes(db)
    spells = build_spells(db, foundry, report)
    ids = {s["id"] for s in spells}
    for sub in subclasses:
        tables = [sub.get("spells", {}), sub.get("expanded_spells", {})] + list(sub.get("spell_lists", {}).values())
        for table in tables:
            for lv, names in table.items():
                missing = [n for n in names if n not in ids]
                if missing:
                    raise ValueError(f"{sub['id']}: unknown spells {missing} at level {lv}")
    return {"classes": classes, "subclasses": subclasses, "features": features, "spells": spells,
            "races": build_races(db), "backgrounds": build_backgrounds(db), "feats": build_feats(db)}
