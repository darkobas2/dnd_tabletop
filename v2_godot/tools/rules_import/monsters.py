"""Monster stat blocks of both rulesets: the official SRD PDF's stat blocks (monsters_pdf), checked field by field and
text by text against the pinned dataset (Open5e srd-2024, 5e-database 2014). The PDF wins where they differ; every
difference is reported for review (curated_monsters.REVIEWED)."""

import collections
import difflib
import os
import re

import common as C
import curated_monsters as K
import monster_text as T
import monsters_pdf as P

CREATURE_TYPES = ["aberration", "beast", "celestial", "construct", "dragon", "elemental", "fey", "fiend", "giant",
                  "humanoid", "monstrosity", "ooze", "plant", "undead"]
CONDITIONS = ["Blinded", "Charmed", "Deafened", "Exhaustion", "Frightened", "Grappled", "Incapacitated", "Invisible",
              "Paralyzed", "Petrified", "Poisoned", "Prone", "Restrained", "Stunned", "Unconscious"]
SENSES = ["blindsight", "darkvision", "tremorsense", "truesight"]
SPEEDS = ["walk", "burrow", "climb", "fly", "swim"]
SECTIONS = ["traits", "actions", "bonus_actions", "reactions", "legendary_actions"]
XP_BY_CR = {"0": 10, "1/8": 25, "1/4": 50, "1/2": 100, "1": 200, "2": 450, "3": 700, "4": 1100, "5": 1800, "6": 2300,
            "7": 2900, "8": 3900, "9": 5000, "10": 5900, "11": 7200, "12": 8400, "13": 10000, "14": 11500, "15": 13000,
            "16": 15000, "17": 18000, "18": 20000, "19": 22000, "20": 25000, "21": 33000, "22": 41000, "23": 50000,
            "24": 62000, "25": 75000, "26": 90000, "27": 105000, "28": 120000, "29": 135000, "30": 155000}


def cr_value(cr):
    a, _, b = str(cr).partition("/")
    return int(a) / int(b) if b else float(a)


def pb_for_cr(cr):
    """Proficiency bonus by challenge rating (both editions): +2 up to CR 4, +1 per 4 CRs after."""
    return max(2, 2 + (int(cr_value(cr)) - 1) // 4) if cr_value(cr) >= 1 else 2


def cr_text(v):
    v = float(v)
    return {0.125: "1/8", 0.25: "1/4", 0.5: "1/2"}.get(v, str(int(v)))


def parse_kind(kind):
    """"Medium or Small Humanoid (Wizard), Neutral" -> size, size options, type, tags, swarm, alignment."""
    m = re.match(r"^(Tiny|Small|Medium|Large|Huge|Gargantuan)(?: or (Tiny|Small|Medium|Large))? (.+)$", kind)
    out = {"size": m.group(1)}
    if m.group(2):
        out["size_options"] = [m.group(1), m.group(2)]
    depth, cut = 0, -1
    for i, ch in enumerate(m.group(3)):
        depth += {"(": 1, ")": -1}.get(ch, 0)
        if ch == "," and depth == 0:
            cut = i
    rest, out["alignment"] = m.group(3)[:cut].strip(), m.group(3)[cut + 1:].strip()
    tm = re.match(r"^(.*?)(?: \(([^)]*)\))?$", rest)
    body, tags = tm.group(1), tm.group(2)
    sm = re.match(r"^[Ss]warm of (Tiny|Small|Medium) (\w+?)s?$", body)
    if sm:
        out["swarm"] = sm.group(1)
        body = sm.group(2)
    out["type"] = body.strip().lower()
    if out["type"] not in CREATURE_TYPES:
        raise ValueError(f"unknown creature type in {kind!r}")
    if tags:
        out["tags"] = tags
    return out


def parse_speed(text):
    """{walk, burrow?, climb?, fly?, swim?}, hover, and the text itself when it says more ("40 ft. in wolf form")."""
    t = text.strip()
    speed = {}
    m = re.match(r"^(\d+) ft\.", t)
    speed["walk"] = int(m.group(1)) if m else 0
    for kind, n in re.findall(r"\b(burrow|climb|fly|swim) (\d+) ft\.", t, re.I):
        speed.setdefault(kind.lower(), int(n))
    hover = "(hover)" in t.lower()
    plain = ", ".join([f"{speed['walk']} ft."] + [f"{k} {speed[k]} ft." for k in SPEEDS[1:] if k in speed
                                                   and re.search(rf"\b{k} {speed[k]} ft\.", t, re.I)])
    rebuilt = re.sub(r"\s+", " ", t.lower().replace("(hover)", "")).replace(" ,", ",").strip()
    order = [x.strip() for x in rebuilt.split(",")]
    same = sorted(order) == sorted(x.strip().lower() for x in plain.split(","))
    return speed, hover, (None if same else t)


def damage_types(text):
    """Damage types named in a resistance or immunity text, and whether it says more than the list."""
    low = text.lower()
    types = [d for d in T.DAMAGE_TYPES if re.search(rf"\b{d}\b", low)]
    rest = re.sub(r"\b(%s|and)\b|[\s,;]" % "|".join(T.DAMAGE_TYPES), "", low)
    return types, rest == ""


def conditions_of(text):
    return [c for c in CONDITIONS if re.search(rf"\b{c}\b", text, re.I)]


def parse_senses(text):
    out = {}
    for s in SENSES:
        m = re.search(rf"\b{s} (\d+) ft\.", text, re.I)
        if m:
            out[s] = int(m.group(1))
    m = re.search(r"passive Perception (\d+)", text, re.I)
    if m:
        out["passive_perception"] = int(m.group(1))
    return out


def _immunities(blk, edition):
    """(damage text, condition text) of the stat block: 2024 writes both on one line, split by a semicolon."""
    if edition == "2014":
        return blk.get("immunities", ""), blk.get("condition_immunities", "")
    text = blk.get("immunities", "")
    if ";" in text:
        dmg, cond = text.split(";", 1)
        return dmg.strip(), cond.strip()
    if conditions_of(text) and not damage_types(text)[0]:
        return "", text
    return text, ""


def _legendary(intro, edition):
    out = {}
    if not intro:
        return out
    m = re.search(r"Legendary Action Uses: (\d+)(?: \((\d+) in Lair\))?", intro) if edition == "2024" else \
        re.search(r"can take (\d+) legendary actions", intro)
    if m:
        out["legendary_uses"] = int(m.group(1))
        if edition == "2024" and m.group(2):
            out["legendary_uses_lair"] = int(m.group(2))
    out["legendary_text"] = T.typography(intro)
    return out


def record(blk, texts, intro, ruleset):
    """The shipped record of one PDF stat block."""
    edition = "2024" if ruleset == "srd-5.2.1" else "2014"
    name = T.typography(blk["name"])
    rec = {"id": C.slug(name), "name": name}
    rec.update(parse_kind(T.typography(blk["kind"])))
    rec["ac"] = blk["ac"]
    if blk.get("ac_note"):
        rec["ac_note"] = T.typography(blk["ac_note"])
    if blk.get("ac_text"):
        rec["ac_text"] = T.typography(blk["ac_text"])
    if edition == "2024":
        rec["initiative"] = blk["initiative"]
    rec["hp"] = blk["hp"]
    rec["hp_dice"] = blk["hp_dice"]
    speed, hover, speed_text = parse_speed(T.typography(blk["speed"]))
    rec["speed"] = speed
    if hover:
        rec["hover"] = True
    if speed_text:
        rec["speed_text"] = speed_text
    rec["abilities"] = dict(blk["abilities"])
    mods = {a: (s - 10) // 2 for a, s in blk["abilities"].items()}
    saves = dict(mods)
    saves.update(blk["saves"])
    for (rs, mon, key), (_printed, fixed) in K.PDF_ERRATA.items():
        if rs == ruleset and mon == blk["name"] and key in saves:
            saves[key] = fixed
    rec["saves"] = saves
    if blk["skills"]:
        rec["skills"] = dict(blk["skills"])
    dmg_imm, cond_imm = _immunities(blk, edition)
    for key, text in (("vulnerabilities", blk.get("vulnerabilities", "")), ("resistances", blk.get("resistances", "")),
                      ("immunities", dmg_imm)):
        if text:
            types, plain = damage_types(text)
            rec[key] = types
            if not plain:
                rec[key + "_text"] = T.typography(text)
    if cond_imm:
        rec["condition_immunities"] = conditions_of(cond_imm)
        if "(" in cond_imm:
            rec["condition_immunities_text"] = T.typography(cond_imm)
    senses_text = T.typography(blk.get("senses", ""))
    rec["senses"] = parse_senses(senses_text)
    if "(" in senses_text:
        rec["senses_text"] = senses_text
    rec["languages"] = T.typography(blk.get("languages", ""))
    rec["cr"] = blk["cr"]
    rec["xp"] = K.PDF_ERRATA.get((ruleset, blk["name"], "xp"), (None, blk["xp"]))[1]
    if blk.get("xp_lair"):
        rec["xp_lair"] = blk["xp_lair"]
    rec["pb"] = blk.get("pb") or pb_for_cr(blk["cr"])
    if blk.get("gear"):
        rec["gear"] = T.typography(blk["gear"])
    for sec in SECTIONS:
        entries = []
        for e in texts.get(sec, []):
            ename, etext = T.typography(e["name"]), T.typography(e["text"])
            entries.append(dict({"name": ename, "text": etext}, **T.mechanics(ename, etext, edition)))
        if entries:
            rec[sec] = entries
    rec.update(_legendary(intro, edition))
    rec["srd_page"] = blk["page"]
    return C.compact(rec)


def _o5_dataset(o5_dir):
    """Open5e srd-2024 creatures by name: header values and entries [(name, text)] per section."""
    data = {n: C.read_json(os.path.join(o5_dir, n + ".json")) for n in ("Creature", "CreatureAction", "CreatureTrait")}
    acts, traits = collections.defaultdict(list), collections.defaultdict(list)
    for a in data["CreatureAction"]:
        acts[a["fields"]["parent"]].append(a["fields"])
    for t in data["CreatureTrait"]:
        traits[t["fields"]["parent"]].append(t["fields"])
    full = {"strength": "STR", "dexterity": "DEX", "constitution": "CON", "intelligence": "INT", "wisdom": "WIS",
            "charisma": "CHA"}
    kinds = {"ACTION": "actions", "BONUS_ACTION": "bonus_actions", "REACTION": "reactions",
             "LEGENDARY_ACTION": "legendary_actions"}
    out = {}
    for c in data["Creature"]:
        f = c["fields"]
        secs = collections.defaultdict(list)
        for t in traits[c["pk"]]:
            secs["traits"].append((t["name"], t["desc"]))
        for a in sorted(acts[c["pk"]], key=lambda a: a["order_in_statblock"] or 0):
            secs[kinds[a["action_type"]]].append((a["name"], a["desc"]))
        out[f["name"]] = {
            "ac": f["armor_class"], "hp": f["hit_points"], "hp_dice": T.dice(f["hit_dice"] or ""),
            "cr": cr_text(f["challenge_rating"]), "initiative": f["initiative_bonus"],
            "size": f["size"].capitalize(), "type": f["type"], "alignment": f["alignment"],
            "speed": {k: f[k] for k in SPEEDS if f.get(k)}, "hover": bool(f["hover"]),
            "abilities": {full[k]: f["ability_score_" + k] for k in full},
            "saves": {full[k]: f["saving_throw_" + k] for k in full if f["saving_throw_" + k] is not None},
            "skills": {k[len("skill_bonus_"):].replace("_", "-"): v for k, v in f.items()
                       if k.startswith("skill_bonus_") and v is not None},
            "vulnerabilities": sorted(f["damage_vulnerabilities"]), "resistances": sorted(f["damage_resistances"]),
            "immunities": sorted(f["damage_immunities"]),
            "condition_immunities": sorted(x.capitalize() for x in f["condition_immunities"]),
            "senses": {s: f[s + "_range"] for s in SENSES if f.get(s + "_range")},
            "passive_perception": f["passive_perception"], "languages": f["languages_desc"], "sections": dict(secs),
        }
    return out


def _db_feet(v):
    m = re.match(r"^(\d+)", str(v))
    return int(m.group(1)) if m else 0


def _db_dataset(db_dir):
    """5e-database 2014 monsters by name (forms of a shapechanger keep their own records)."""
    full = {"strength": "STR", "dexterity": "DEX", "constitution": "CON", "intelligence": "INT", "wisdom": "WIS",
            "charisma": "CHA"}
    out = {}
    for m in C.read_json(os.path.join(db_dir, "5e-SRD-Monsters.json")):
        saves, skills = {}, {}
        for p in m.get("proficiencies", []):
            idx = p["proficiency"]["index"]
            if idx.startswith("saving-throw-"):
                saves[idx[-3:].upper()] = p["value"]
            elif idx.startswith("skill-"):
                skills[idx[len("skill-"):]] = p["value"]
        secs = {}
        for key, sec in (("special_abilities", "traits"), ("actions", "actions"), ("reactions", "reactions"),
                         ("legendary_actions", "legendary_actions")):
            if m.get(key):
                secs[sec] = [(a["name"], a["desc"]) for a in m[key]]
        types = {}
        for key in ("damage_vulnerabilities", "damage_resistances", "damage_immunities"):
            types[key[len("damage_"):]] = sorted({d for text in m[key] for d in damage_types(text)[0]})
        speed = {k: _db_feet(v) for k, v in m["speed"].items() if k in SPEEDS}
        out[m["name"]] = {
            "ac": m["armor_class"][0]["value"], "hp": m["hit_points"], "hp_dice": T.dice(m.get("hit_points_roll") or m["hit_dice"]),
            "cr": cr_text(m["challenge_rating"]), "xp": m["xp"], "size": m["size"], "type": m["type"],
            "alignment": m["alignment"], "speed": speed, "hover": bool(m["speed"].get("hover")),
            "abilities": {full[k]: m[k] for k in full}, "saves": saves, "skills": skills,
            "condition_immunities": sorted(c["index"].capitalize() for c in m["condition_immunities"]),
            "senses": {s: _db_feet(v) for s, v in m["senses"].items() if s in SENSES},
            "passive_perception": m["senses"].get("passive_perception"), "languages": m["languages"],
            "sections": secs, **types,
        }
    return out


def load_dataset(ruleset, src_dir):
    if ruleset == "srd-5.2.1":
        doc = C.read_json(os.path.join(src_dir, "Document.json"))[0]["fields"]
        if "cc-by-40" not in doc.get("licenses", []):
            raise ValueError(f"Open5e srd-2024 is not marked CC-BY-4.0: {doc.get('licenses')}")
        return _o5_dataset(src_dir)
    return _db_dataset(src_dir)


def dataset_words(ds):
    """Every word of the dataset's texts: helps tell a soft hyphen at a PDF line end from a real one."""
    out = set()
    for m in ds.values():
        for items in m["sections"].values():
            for _n, text in items:
                out.update(w.lower() for w in P.WORD_RE.findall(text or ""))
    return out


def _lenient(text, ruleset):
    """A dataset's text as compared with the PDF's: its known quirks and wording drift removed on both sides."""
    t = text or ""
    if ruleset == "srd-5.2.1":
        # Open5e: markdown emphasis, leftover 5etools tags, "DM" for "GM", no "Hit:" labels, spell notes dropped.
        t = re.sub(r" ?\[[^\]]*\]\|XPHB\|\w+", "", t)
        t = re.sub(r"\|XPHB\|[\w ]*", "", t)
        t = t.replace("**", "").replace("_", "").replace(" DM", " GM").replace("DM's", "GM's")
        t = re.sub(r"\b(Hit or Miss|Hit|Miss|Trigger|Response|First Failure|Second Failure|Subsequent Failures):?", "", t)
        t = re.sub(r"\((?:level \d+ version|[^()]*only[^()]*|[^()]*hour[^()]*)\)", "", t)
    else:
        # 5e-database follows an older printing of SRD 5.1 that writes "5 ft." where the CC release has "5 feet".
        t = re.sub(r"\b(\d+) feet\b", r"\1 ft.", t)
    return P.norm_text(t).lower()


def _base_name(name):
    name = re.sub(r"\s*\((?:Recharge|Costs|\d+/Day)[^)]*\)", "", name)
    return re.sub(r"\s*\([^)]*Form Only\)", "", name).replace("\u2019", "'").strip().lower()


def _similar(a, b):
    return difflib.SequenceMatcher(None, a, b, autojunk=False).ratio() >= 0.85


def cross_check(rec, blk, texts, ds, ruleset, report):
    """Report where the dataset differs from the SRD PDF (the record follows the PDF). Open5e srd-2024 leaves out many
    damage and condition entries and calls Tiny and "Medium or Small" creatures Small: only what it names is checked."""
    name = rec["name"]
    diffs = []
    is24 = ruleset == "srd-5.2.1"
    checks = [("ac", rec["ac"], ds.get("ac")), ("hp", rec["hp"], ds.get("hp")), ("hp_dice", rec["hp_dice"], ds.get("hp_dice")),
              ("cr", rec["cr"], ds.get("cr")), ("abilities", rec["abilities"], ds.get("abilities")),
              ("skills", rec.get("skills", {}), ds.get("skills")),
              ("speed", {k: v for k, v in rec["speed"].items() if v}, {k: v for k, v in ds.get("speed", {}).items() if v}),
              ("senses", {k: v for k, v in rec.get("senses", {}).items() if k != "passive_perception"}, ds.get("senses")),
              ("passive_perception", rec.get("senses", {}).get("passive_perception"), ds.get("passive_perception")),
              ("saves", rec["saves"] if is24 else blk["saves"], ds.get("saves"))]
    if is24:
        checks.append(("initiative", rec["initiative"], ds.get("initiative")))
    else:
        checks.append(("xp", rec["xp"], ds.get("xp")))
        checks.append(("size", rec["size"], ds.get("size")))
    for key, pdf_v, ds_v in checks:
        if ds_v is not None and pdf_v != ds_v:
            diffs.append(f"{key} {ds_v} (dataset) / {pdf_v} (PDF)")
    for key in ("vulnerabilities", "resistances", "immunities", "condition_immunities"):
        extra = sorted(set(ds.get(key, [])) - set(rec.get(key, [])))
        missing = sorted(set(rec.get(key, [])) - set(ds.get(key, [])))
        if extra or (missing and not is24):
            diffs.append(f"{key} {ds.get(key)} (dataset) / {rec.get(key, [])} (PDF)")
    if ds.get("type", "").lower().replace("swarm of tiny beasts", "beast") != rec["type"]:
        diffs.append(f"type {ds.get('type')} (dataset) / {rec['type']} (PDF)")
    texts_off, numbers_off = [], []
    edition = "2024" if is24 else "2014"
    for sec in SECTIONS:
        pdf_entries = texts.get(sec, [])
        ds_entries = ds.get("sections", {}).get(sec, [])
        pdf_names = {_base_name(e["name"]) for e in pdf_entries}
        ds_names = {_base_name(n) for n, _t in ds_entries}
        if ds_names - pdf_names or (pdf_names - ds_names and not is24):
            diffs.append(f"{sec} {sorted(ds_names - pdf_names)} (dataset only) {sorted(pdf_names - ds_names)} (PDF only)")
        by_name = {_base_name(n): t for n, t in ds_entries}
        for e in pdf_entries:
            t = by_name.get(_base_name(e["name"]))
            if t is None:
                continue
            if P.numbers(T.typography(t), edition) != P.numbers(T.typography(e["text"]), edition):
                numbers_off.append(e["name"])
            elif not _similar(_lenient(t, ruleset), _lenient(e["text"], ruleset)):
                texts_off.append(e["name"])
    if numbers_off:
        diffs.append("numbers in " + ", ".join(numbers_off))
    if texts_off:
        diffs.append("wording of " + ", ".join(texts_off))
    for d in diffs:
        report.append(f"monster {name}: {d}")


def build(ruleset, src_dir, pdf, report):
    """Every SRD stat block of the PDF as a record; the dataset is the cross-check."""
    ds = load_dataset(ruleset, src_dir)
    blocks, texts, intros = P.extract(ruleset, pdf, with_text=True, extra_vocab=dataset_words(ds))
    aliases = K.DATASET_NAMES.get(ruleset, {})
    out = []
    used = set()
    for name, blk in blocks.items():
        if blk.get("stray") or blk.get("cr_text") or blk["ac"] is None or len(blk["abilities"]) != 6:
            raise ValueError(f"{ruleset}: stat block {name!r} was not read completely: {blk}")
        rec = record(blk, texts[name], intros[name], ruleset)
        # CR 0 creatures without an effective attack give 0 XP.
        if rec["xp"] not in (XP_BY_CR[rec["cr"]], 0 if rec["cr"] == "0" else -1) or rec["pb"] != pb_for_cr(rec["cr"]):
            report.append(f"monster {name}: XP {rec['xp']} or PB +{rec['pb']} is not that of CR {rec['cr']}")
        ds_name = aliases.get(name, name)
        if ds_name in ds:
            used.add(ds_name)
            cross_check(rec, blk, texts[name], ds[ds_name], ruleset, report)
        else:
            report.append(f"monster {name}: not in the dataset")
        out.append(rec)
    for n in sorted(set(ds) - used):
        if n not in K.NOT_STAT_BLOCKS.get(ruleset, ()):
            report.append(f"monster {n}: in the dataset, not an SRD stat block")
    ids = collections.Counter(r["id"] for r in out)
    dup = [i for i, c in ids.items() if c > 1]
    if dup:
        raise ValueError(f"{ruleset}: duplicate monster ids {dup}")
    out.sort(key=lambda r: r["name"].lower())
    return out
