"""Importer tests: the generated rules data against the tables read from the official SRD PDFs (reference/).

python3 tools/rules_import/test_import.py [--data <data/rules folder>]   (no network, no PDFs needed)
"""

import argparse
import json
import os
import re
import sys
import unittest

import curated_2014
import curated_2024

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.normpath(os.path.join(HERE, "..", "..", "data", "rules"))
RULESETS = {"srd-5.2.1": "species", "srd-5.1": "races"}
# Save outcomes decided by hand where a spell has several saves or the datasets were wrong.
DECIDED = {"srd-5.2.1": curated_2024.SAVE_SUCCESS, "srd-5.1": curated_2014.SAVE_SUCCESS}
FILES = ["ruleset", "classes", "subclasses", "features", "spells", "feats", "backgrounds"]


def load(data_dir, ruleset):
    out = {}
    for name in FILES + [RULESETS[ruleset]]:
        with open(os.path.join(data_dir, ruleset, name + ".json"), encoding="utf-8") as f:
            out[name] = json.load(f)
    with open(os.path.join(HERE, "reference", ruleset + ".json"), encoding="utf-8") as f:
        out["ref"] = json.load(f)
    return out


def norm_name(n):
    return n.replace("’", "'").lower()


def norm_feature(n):
    """"Action Surge (one use)" -> "action surge": the tables add use counts the feature names leave out."""
    return re.sub(r"\s*\([^)]*\)$", "", norm_name(n)).strip()


def norm_duration(t):
    t = t.lower().replace("concentration,", "").replace("concentration", "").replace("up to", "").strip()
    return re.sub(r"\s+", " ", t.replace("one ", "1 "))


def norm_range(t):
    return re.sub(r"\s*\(.*\)$", "", t.strip().lower())


class RulesData(unittest.TestCase):
    data_dir = DATA
    cache = {}

    def rs(self, ruleset):
        if ruleset not in self.cache:
            self.cache[ruleset] = load(self.data_dir, ruleset)
        return self.cache[ruleset]

    def assertNoMismatch(self, bad, what):
        self.assertEqual(bad, [], f"{what}: {len(bad)} mismatches, first: {bad[:12]}")

    def test_tables_from_pdf(self):
        for ruleset in RULESETS:
            d = self.rs(ruleset)
            ref = d["ref"]
            self.assertEqual(d["ruleset"]["xp"], ref["advancement"]["xp"], ruleset)
            self.assertEqual(d["ruleset"]["proficiency_bonus"], ref["advancement"]["proficiency_bonus"], ruleset)
            self.assertEqual(d["ruleset"]["multiclass"]["slots"], ref["multiclass_slots"], ruleset)

    def test_class_tables_match_pdf(self):
        """Every number of every class table at every level (slots, pact, cantrips, prepared/known, resources)."""
        for ruleset in RULESETS:
            d = self.rs(ruleset)
            classes = {c["id"]: c for c in d["classes"]}
            bad = []
            for cid, table in d["ref"]["classes"].items():
                levels = classes[cid]["levels"]
                for lv, row in table["rows"].items():
                    got = levels[int(lv) - 1]
                    flat = dict(got.get("cols", {}))
                    flat["prof"] = d["ruleset"]["proficiency_bonus"][int(lv) - 1]
                    for k in ("cantrips", "prepared", "known"):
                        if k in got:
                            flat[k] = got[k]
                    for i, n in enumerate(got.get("slots", [])):
                        flat[f"s{i + 1}"] = n
                    if "pact" in got:
                        flat["pact_slots"], flat["pact_level"] = got["pact"]
                    for col in table["columns"]:
                        if flat.get(col) != row[col]:
                            bad.append(f"{ruleset} {cid} L{lv} {col}: data {flat.get(col)} PDF {row[col]}")
            self.assertNoMismatch(bad, "class tables")

    def test_5e_database_2024_errors_absent(self):
        """The nine 2024 class-table errors found in 5e-database must not reach the data."""
        d = self.rs("srd-5.2.1")
        classes = {c["id"]: c for c in d["classes"]}
        druid, wizard = classes["druid"]["levels"], classes["wizard"]["levels"]
        self.assertEqual([druid[6]["cantrips"], druid[15]["cantrips"]], [3, 4])
        self.assertEqual([wizard[lv - 1]["prepared"] for lv in range(14, 21)], [18, 19, 21, 22, 23, 24, 25])

    def test_class_features_match_pdf_2024(self):
        d = self.rs("srd-5.2.1")
        feats = {f["id"]: f for f in d["features"]}
        bad = []
        for c in d["classes"]:
            table = d["ref"]["classes"][c["id"]]["rows"]
            for row in c["levels"]:
                want = {norm_feature(n) for n in re.split(r",\s*(?![^()]*\))", table[str(row["level"])]["features"]) if n}
                want.discard("subclass feature")
                got = {norm_feature(feats[f]["name"]) for f in row["features"]}
                if want != got:
                    bad.append(f"{c['id']} L{row['level']}: data {sorted(got)} PDF {sorted(want)}")
        self.assertNoMismatch(bad, "class features")

    def test_subclass_levels_match_pdf(self):
        """Subclass features exist exactly at the subclass level and the table's "... feature" rows."""
        bad = []
        for rs in RULESETS:
            d = self.rs(rs)
            classes = {c["id"]: c for c in d["classes"]}
            for s in d["subclasses"]:
                rows = d["ref"]["classes"][s["class"]]["rows"]
                want = {classes[s["class"]]["subclass_level"]}
                want |= {int(lv) for lv, r in rows.items()
                         if re.search(r"\b(Subclass|Path|College|Domain|Circle|Archetype|Tradition|Oath|Origin|Patron) feature\b",
                                      r["features"])}
                got = {row["level"] for row in s["levels"] if row["features"]}
                if want != got:
                    bad.append(f"{rs} {s['id']}: data {sorted(got)} PDF {sorted(want)}")
        self.assertNoMismatch(bad, "subclass levels")

    def test_spells_match_pdf(self):
        for ruleset in RULESETS:
            d = self.rs(ruleset)
            ref = {norm_name(k): v for k, v in d["ref"]["spells"].items()}
            spells = {norm_name(s["name"]): s for s in d["spells"]}
            self.assertEqual(sorted(spells), sorted(ref), f"{ruleset} spell names")
            bad = []
            for name, r in ref.items():
                s = spells[name]
                checks = [("level", s["level"], r["level"]), ("school", s["school"], r["school"]),
                          ("classes", s["classes"], r["classes"]), ("ritual", s.get("ritual", False), r["ritual"])]
                if "casting" in r:
                    checks.append(("cast", s["cast"], r["casting"]))
                if "components" in r:
                    checks.append(("components", s["components"], r["components"]))
                if "duration" in r:
                    checks.append(("duration", norm_duration(s["duration"]["text"]), norm_duration(r["duration"])))
                    checks.append(("concentration", s.get("concentration", False), r["concentration"]))
                if "range" in r:
                    checks.append(("range", norm_range(s["range"]), norm_range(r["range"])))
                for key, got, want in checks:
                    if got != want:
                        bad.append(f"{ruleset} {s['name']} {key}: data {got} PDF {want}")
            self.assertNoMismatch(bad, f"{ruleset} spells")

    def test_save_outcomes_match_pdf(self):
        """Half damage on a successful save exactly where the SRD text says so (spells with several saves: the first,
        as decided by hand)."""
        for ruleset in RULESETS:
            d = self.rs(ruleset)
            ref = {norm_name(k): v for k, v in d["ref"]["spells"].items()}
            bad = []
            for s in d["spells"]:
                if "save" not in s:
                    continue
                want = DECIDED[ruleset].get(s["id"], "half" if ref[norm_name(s["name"])].get("half") else "none")
                if s["save"]["success"] != want:
                    bad.append(f"{ruleset} {s['name']}: data {s['save']['success']} SRD {want}")
            self.assertNoMismatch(bad, f"{ruleset} save outcomes")
        for sid in ("disintegrate", "phantasmal-killer", "dream", "geas", "black-tentacles"):
            self.assertEqual(self.spell("srd-5.1", sid)["save"]["success"], "none", sid)
        self.assertEqual(self.spell("srd-5.1", "prismatic-spray")["save"]["success"], "half")
        for sid in ("contagion", "dream", "contact-other-plane", "ensnaring-strike", "black-tentacles"):
            self.assertEqual(self.spell("srd-5.2.1", sid)["save"]["success"], "none", sid)
        self.assertEqual(self.spell("srd-5.2.1", "delayed-blast-fireball")["save"]["success"], "half")

    def test_save_outcome_rule(self):
        """The importer stops on a save outcome the datasets and the SRD text disagree on, until it is decided."""
        try:
            import spells
        except ImportError:
            self.skipTest("PyYAML is not installed")
        text = "Each creature makes a Dexterity saving throw, taking 3d6 Fire damage on a failed save."
        errors = []
        spells.decide_save_success({"id": "x", "name": "X", "save": {"ability": "DEX", "success": "half"}}, text, {}, errors)
        self.assertEqual(len(errors), 1)
        rec = {"id": "x", "name": "X", "save": {"ability": "DEX", "success": "half"}}
        spells.decide_save_success(rec, text, {"x": "none"}, errors)
        self.assertEqual((len(errors), rec["save"]["success"]), (1, "none"))
        half = text[:-1] + " or half as much damage on a successful one."
        spells.decide_save_success({"id": "y", "name": "Y", "save": {"ability": "DEX", "success": "half"}}, half, {}, errors)
        self.assertEqual(len(errors), 1)

    def test_consumed_materials_match_pdf(self):
        """material_consumed exactly for the spells whose SRD components say "which the spell consumes"."""
        for ruleset in RULESETS:
            d = self.rs(ruleset)
            ref = {norm_name(k): v for k, v in d["ref"]["spells"].items()}
            bad = [f"{ruleset} {s['name']}: data {bool(s.get('material_consumed'))}" for s in d["spells"]
                   if bool(s.get("material_consumed")) != bool(ref[norm_name(s["name"])].get("consumed"))
                   or bool(s.get("material_consumed")) != ("consume" in s.get("material", "").lower())]
            self.assertNoMismatch(bad, f"{ruleset} consumed materials")
        for sid in ("bless", "gate", "true-strike", "shapechange"):
            self.assertNotIn("material_consumed", self.spell("srd-5.2.1", sid), sid)
        self.assertTrue(self.spell("srd-5.2.1", "revivify")["material_consumed"])

    def test_subclass_spells_match_pdf(self):
        """Always-prepared (and the 2014 Fiend's expanded) spells per class level, Circle of the Land per land."""
        for ruleset in RULESETS:
            d = self.rs(ruleset)
            subs = {s["id"]: s for s in d["subclasses"]}
            bad = []
            for sid, tables in d["ref"]["subclass_spells"].items():
                for key, table in tables.items():
                    pairs = table.items() if key == "spell_lists" else [(None, table)]
                    for land, rows in pairs:
                        got = subs[sid].get(key, {})
                        got = got.get(land, {}) if land else got
                        if {lv: sorted(v) for lv, v in got.items()} != {lv: sorted(v) for lv, v in rows.items()}:
                            bad.append(f"{ruleset} {sid} {key} {land or ''}: data {got} PDF {rows}")
            self.assertNoMismatch(bad, f"{ruleset} subclass spells")
            self.assertEqual(len(d["ref"]["subclass_spells"]), len({s["id"] for s in d["subclasses"]
                                                                  if s.get("spells") or s.get("spell_lists") or s.get("expanded_spells")}))

    def test_every_spell_has_text(self):
        for ruleset in RULESETS:
            self.assertEqual([s["name"] for s in self.rs(ruleset)["spells"] if not s.get("text", "").strip()], [], ruleset)
        cc = self.spell("srd-5.2.1", "conjure-celestial")["text"]
        self.assertIn("Healing Light", cc)
        self.assertIn("6d12 Radiant damage on a failed save or half as much damage", cc)

    def test_spell_counts_and_scope(self):
        d24, d14 = self.rs("srd-5.2.1"), self.rs("srd-5.1")
        self.assertEqual(len(d24["spells"]), 339)
        self.assertEqual(len(d14["spells"]), 319)
        names24 = {s["name"] for s in d24["spells"]}
        names14 = {s["name"] for s in d14["spells"]}
        for gone in ("Arcane Vigor", "Hunger of Hadar", "Cloud of Daggers", "Aura of Vitality", "Toll the Dead"):
            self.assertNotIn(gone, names24 | names14)
        self.assertIn("Befuddlement", names24)
        self.assertIn("Shining Smite", names24)
        self.assertIn("Feeblemind", names14)
        self.assertIn("Branding Smite", names14)
        self.assertNotIn("Feebleblind", names24)

    def spell(self, ruleset, sid):
        return next(s for s in self.rs(ruleset)["spells"] if s["id"] == sid)

    def test_spell_mechanics(self):
        fb = self.spell("srd-5.2.1", "fireball")
        self.assertEqual(fb["area"], {"shape": "sphere", "size_ft": 20})
        self.assertEqual(fb["save"], {"ability": "DEX", "success": "half"})
        self.assertEqual(fb["rolls"], [{"kind": "damage", "dice": "8d6", "types": ["fire"], "per_slot": "1d6"}])
        self.assertEqual(fb["range_ft"], 150)
        for rs in RULESETS:
            lb = self.spell(rs, "lightning-bolt")
            self.assertEqual(lb["area"], {"shape": "line", "size_ft": 100, "width_ft": 5}, rs)
            fs = self.spell(rs, "flame-strike")
            self.assertEqual((fs["area"]["shape"], fs["area"]["size_ft"], fs["area"]["height_ft"]), ("cylinder", 10, 40), rs)
            sg = self.spell(rs, "spirit-guardians")
            self.assertEqual((sg["area"]["shape"], sg["area"]["size_ft"]), ("emanation", 15), rs)
            self.assertEqual(sg["save"]["ability"], "WIS", rs)
            self.assertTrue(sg["concentration"], rs)
            self.assertEqual(sg["duration"]["rounds"], 100, rs)
        self.assertEqual([(r["dice"], r["types"]) for r in self.spell("srd-5.2.1", "flame-strike")["rolls"]],
                         [("5d6", ["fire"]), ("5d6", ["radiant"])])
        self.assertEqual([(r["dice"], r["types"]) for r in self.spell("srd-5.1", "flame-strike")["rolls"]],
                         [("4d6", ["fire"]), ("4d6", ["radiant"])])
        cw24, cw14 = self.spell("srd-5.2.1", "cure-wounds"), self.spell("srd-5.1", "cure-wounds")
        self.assertEqual((cw24["rolls"][0]["dice"], cw24["rolls"][0]["per_slot"]), ("2d8", "2d8"))
        self.assertEqual((cw14["rolls"][0]["dice"], cw14["rolls"][0]["per_slot"]), ("1d8", "1d8"))
        self.assertTrue(cw24["rolls"][0]["add_mod"] and cw14["rolls"][0]["add_mod"])
        self.assertEqual(self.spell("srd-5.2.1", "healing-word")["rolls"][0]["dice"], "2d4")
        self.assertEqual(self.spell("srd-5.1", "healing-word")["rolls"][0]["dice"], "1d4")
        for rs in RULESETS:
            fbolt = self.spell(rs, "fire-bolt")
            self.assertEqual((fbolt["attack"], fbolt["rolls"][0]["dice"], fbolt["rolls"][0]["per_tier"]), ("ranged", "1d10", "1d10"))
            self.assertEqual(self.spell(rs, "cone-of-cold")["area"], {"shape": "cone", "size_ft": 60}, rs)
            self.assertEqual(self.spell(rs, "moonbeam")["area"]["shape"], "cylinder", rs)
            self.assertEqual(self.spell(rs, "sacred-flame")["save"], {"ability": "DEX", "success": "none"}, rs)

    def test_area_spells(self):
        """About 80-90 area spells per edition, each with a known shape and a size."""
        shapes = {"sphere", "cylinder", "cube", "square", "cone", "line", "emanation", "wall"}
        for rs in RULESETS:
            areas = [s for s in self.rs(rs)["spells"] if "area" in s]
            self.assertGreaterEqual(len(areas), 75, rs)
            for s in areas:
                self.assertIn(s["area"]["shape"], shapes, s["name"])
                self.assertGreater(s["area"]["size_ft"], 0, s["name"])

    def test_area_damage_rolls_are_typed(self):
        """Resolve applies an area spell's damage rolls: each has a damage type (Sleep's 2014 pool is no damage)."""
        for rs in RULESETS:
            for s in self.rs(rs)["spells"]:
                if "area" not in s:
                    continue
                for r in s.get("rolls", []):
                    self.assertIn(r["kind"], {"damage", "heal", "temp_hp", "pool"}, s["name"])
                    if r["kind"] == "damage":
                        self.assertTrue(r.get("types"), f"{rs} {s['name']}: damage roll {r['dice']} without a type")
        sleep = self.spell("srd-5.1", "sleep")
        self.assertEqual([(r["kind"], r["dice"], r["per_slot"]) for r in sleep["rolls"]], [("pool", "5d8", "2d8")])
        ice = self.spell("srd-5.2.1", "ice-knife")["rolls"]
        self.assertEqual([(r["types"], r.get("on_hit", False)) for r in ice], [(["piercing"], True), (["cold"], False)])

    def test_curated_spell_areas(self):
        """Areas checked by hand against the SRD text."""
        for rs in RULESETS:
            self.assertEqual(self.spell(rs, "call-lightning")["area"], {"shape": "sphere", "size_ft": 5}, rs)
            self.assertEqual(self.spell(rs, "gust-of-wind")["area"], {"shape": "line", "size_ft": 60, "width_ft": 10}, rs)
            self.assertNotIn("moves_with_caster", self.spell(rs, "spirit-guardians")["area"], rs)
            self.assertFalse(self.spell(rs, "globe-of-invulnerability")["area"]["moves_with_caster"], rs)
        self.assertFalse(self.spell("srd-5.2.1", "tiny-hut")["area"]["moves_with_caster"])
        self.assertFalse(self.spell("srd-5.2.1", "speak-with-plants")["area"]["moves_with_caster"])
        self.assertEqual(self.spell("srd-5.1", "wall-of-stone")["area"]["width_ft"], 1)
        self.assertNotIn("area", self.spell("srd-5.1", "control-weather"))
        self.assertEqual([r.get("per_slot") for r in self.spell("srd-5.1", "flame-strike")["rolls"]], ["1d6", None])

    def test_ritual_casting_and_rest_rules(self):
        rituals = {"srd-5.1": {"bard": "ready", "cleric": "ready", "druid": "ready", "wizard": "spellbook"},
                   "srd-5.2.1": {"bard": "ready", "cleric": "ready", "druid": "ready", "paladin": "ready", "ranger": "ready",
                                 "sorcerer": "ready", "warlock": "ready", "wizard": "spellbook"}}
        for rs, want in rituals.items():
            got = {c["id"]: c["casting"]["ritual"] for c in self.rs(rs)["classes"] if (c.get("casting") or {}).get("ritual")}
            self.assertEqual(got, want, rs)
        self.assertEqual(self.rs("srd-5.2.1")["ruleset"]["rules"]["short_rest_min_hp"], 1)
        self.assertEqual(self.rs("srd-5.1")["ruleset"]["rules"]["short_rest_min_hp"], 0)

    def test_references_resolve(self):
        for rs, sp_file in RULESETS.items():
            d = self.rs(rs)
            feats = {f["id"] for f in d["features"]}
            self.assertEqual(len(feats), len(d["features"]), f"{rs} duplicate feature ids")
            spells = {s["id"] for s in d["spells"]}
            subs = {s["id"]: s for s in d["subclasses"]}
            for c in d["classes"]:
                self.assertEqual(len(c["levels"]), 20)
                self.assertEqual(len(c["subclasses"]), 1, c["id"])
                for row in c["levels"]:
                    for f in row["features"]:
                        self.assertIn(f, feats, f"{rs} {c['id']} L{row['level']}")
                for sid in c["subclasses"]:
                    self.assertEqual(subs[sid]["class"], c["id"])
            for s in d["subclasses"]:
                for row in s["levels"]:
                    for f in row["features"]:
                        self.assertIn(f, feats, f"{rs} {s['id']}")
                for key in ("spells", "expanded_spells"):
                    for ids in s.get(key, {}).values():
                        self.assertTrue(set(ids) <= spells, f"{rs} {s['id']} {key}")
                for table in s.get("spell_lists", {}).values():
                    for ids in table.values():
                        self.assertTrue(set(ids) <= spells, f"{rs} {s['id']} spell_lists")
            classes = {c["id"] for c in d["classes"]}
            for sp in d["spells"]:
                self.assertTrue(set(sp["classes"]) <= classes, sp["name"])
            feat_ids = {f["id"] for f in d["feats"]}
            for b in d["backgrounds"]:
                if "feat" in b:
                    self.assertIn(b["feat"]["id"], feat_ids, b["name"])

    def test_subclass_spells(self):
        life24 = next(s for s in self.rs("srd-5.2.1")["subclasses"] if s["id"] == "life-domain")
        self.assertEqual(life24["spells"]["3"], ["aid", "bless", "cure-wounds", "lesser-restoration"])
        self.assertEqual(life24["spells"]["9"], ["greater-restoration", "mass-cure-wounds"])
        land24 = next(s for s in self.rs("srd-5.2.1")["subclasses"] if s["id"] == "circle-of-the-land")
        self.assertEqual(sorted(land24["spell_lists"]), ["arid", "polar", "temperate", "tropical"])
        self.assertEqual(land24["spell_lists"]["arid"]["5"], ["fireball"])
        life14 = next(s for s in self.rs("srd-5.1")["subclasses"] if s["id"] == "life-domain")
        self.assertEqual(sorted(life14["spells"]["1"]), ["bless", "cure-wounds"])
        fiend14 = next(s for s in self.rs("srd-5.1")["subclasses"] if s["id"] == "the-fiend")
        self.assertIn("fireball", fiend14["expanded_spells"]["5"])
        land14 = next(s for s in self.rs("srd-5.1")["subclasses"] if s["id"] == "circle-of-the-land")
        self.assertEqual(len(land14["spell_lists"]), 7)

    def test_species_backgrounds_feats(self):
        d24, d14 = self.rs("srd-5.2.1"), self.rs("srd-5.1")
        self.assertEqual(len(d24["species"]), 9)
        self.assertEqual(sum(len(s.get("lineages", [])) for s in d24["species"]), 24)
        self.assertTrue(all("ability_bonuses" not in s for s in d24["species"]))
        self.assertEqual(len(d24["backgrounds"]), 4)
        self.assertEqual(len(d24["feats"]), 17)
        self.assertEqual(sorted({f["category"] for f in d24["feats"]}), ["epic_boon", "fighting_style", "general", "origin"])
        self.assertEqual(len(d14["races"]), 9)
        self.assertEqual(sum(1 for r in d14["races"] if r.get("lineage_choice") == "Subrace"), 4)
        dwarf = next(r for r in d14["races"] if r["id"] == "dwarf")
        self.assertEqual((dwarf["speed"], dwarf["ability_bonuses"]), (25, {"CON": 2}))
        self.assertEqual(dwarf["lineages"][0]["hp_per_level"], 1)
        self.assertEqual([b["name"] for b in d14["backgrounds"]], ["Acolyte"])
        self.assertEqual([f["name"] for f in d14["feats"]], ["Grappler"])
        names = {s["name"] for s in d24["species"]} | {s["name"] for s in d14["races"]}
        for gone in ("Aasimar", "Tabaxi", "Kenku", "Firbolg", "Tortle", "Goblin"):
            self.assertNotIn(gone, names)
        self.assertNotIn("artificer", {c["id"] for c in d24["classes"]} | {c["id"] for c in d14["classes"]})

    def test_attribution_and_notices(self):
        for rs in RULESETS:
            folder = os.path.join(self.data_dir, rs)
            with open(os.path.join(folder, "ATTRIBUTION.md"), encoding="utf-8") as f:
                attribution = f.read()
            self.assertIn(self.rs(rs)["ruleset"]["attribution"], attribution)
            self.assertIn("Creative Commons Attribution 4.0 International License", attribution)
            self.assertIn("reformatted into JSON", attribution)
            with open(os.path.join(folder, "THIRD_PARTY_NOTICES"), encoding="utf-8") as f:
                notes = f.read()
            self.assertIn("Copyright 2021 Andrew Clayton", notes)
            self.assertIn("Adrian Padua, Christopher Ward" if rs == "srd-5.1" else "Copyright (c) 2018 Ean Moody", notes)
            for s in self.rs(rs)["ruleset"]["sources"]:
                self.assertRegex(s["commit"], r"^[0-9a-f]{40}$")
            self.assertEqual(self.rs(rs)["ref"]["attribution"], self.rs(rs)["ruleset"]["attribution"], f"{rs} reference/")
        with open(os.path.join(self.data_dir, "ATTRIBUTION.md"), encoding="utf-8") as f:
            top = f.read()
        for rs in RULESETS:
            self.assertIn(self.rs(rs)["ruleset"]["attribution"], top)
        self.assertIn("SRD 5.2.1", self.rs("srd-5.2.1")["ruleset"]["attribution"])
        self.assertIn("SRD 5.1", self.rs("srd-5.1")["ruleset"]["attribution"])

    def test_compact_and_small(self):
        for rs in RULESETS:
            folder = os.path.join(self.data_dir, rs)
            total = 0
            for name in os.listdir(folder):
                path = os.path.join(folder, name)
                total += os.path.getsize(path)
                if name.endswith(".json"):
                    with open(path, encoding="utf-8") as f:
                        lines = f.read().splitlines()
                    self.assertFalse(any(line.startswith(" ") for line in lines), f"{rs}/{name} is indented")
            self.assertLess(total, 2_000_000, rs)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", default=DATA)
    args, rest = ap.parse_known_args()
    RulesData.data_dir = os.path.abspath(args.data)
    prog = unittest.main(argv=[sys.argv[0]] + rest, exit=False, verbosity=1)
    return 0 if prog.result.wasSuccessful() else 1


if __name__ == "__main__":
    sys.exit(main())
