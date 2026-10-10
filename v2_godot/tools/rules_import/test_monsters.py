"""Monster tests: the shipped monsters.json of both rulesets against the stat blocks read from the official SRD PDFs
(reference/<ruleset>.monsters.json), plus 30 stat blocks checked by hand against the PDFs.

python3 tools/rules_import/test_monsters.py [--data <data/rules folder>]   (no network, no PDFs needed)
"""

import argparse
import json
import os
import re
import sys
import unittest

import curated_monsters as K
import monster_text as T
from monsters_pdf import numbers, text_hash

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.normpath(os.path.join(HERE, "..", "..", "data", "rules"))
EDITION = {"srd-5.2.1": "2024", "srd-5.1": "2014"}
COUNTS = {"srd-5.2.1": 331, "srd-5.1": 317}
SECTIONS = ["traits", "actions", "bonus_actions", "reactions", "legendary_actions"]
ABILITIES = ["STR", "DEX", "CON", "INT", "WIS", "CHA"]
SIZES = ["Tiny", "Small", "Medium", "Large", "Huge", "Gargantuan"]
TYPES = ["aberration", "beast", "celestial", "construct", "dragon", "elemental", "fey", "fiend", "giant", "humanoid",
         "monstrosity", "ooze", "plant", "undead"]
DAMAGE = ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing", "poison", "psychic",
          "radiant", "slashing", "thunder"]
CONDITIONS = ["Blinded", "Charmed", "Deafened", "Exhaustion", "Frightened", "Grappled", "Incapacitated", "Invisible",
              "Paralyzed", "Petrified", "Poisoned", "Prone", "Restrained", "Stunned", "Unconscious"]

# Read off the SRD PDFs by hand: (ac, hp, hp dice, speed, abilities, cr, xp, {extra fields}, [(entry, expected)]).
# Entry expectations: "+N" attack bonus, "NdM+K" a damage roll of its text, "DC N" its save DC.
SPOT = {
    "srd-5.2.1": {
        "Goblin Warrior": (15, 10, "3d6", {"walk": 30}, [8, 15, 10, 10, 8, 8], "1/4", 50,
                           {"initiative": 2, "skills": {"stealth": 6}, "size": "Small", "type": "fey"},
                           [("Scimitar", ["+4", "1d6+2", "1d4"]), ("Shortbow", ["+4", "1d6+2"])]),
        "Adult Red Dragon": (19, 256, "19d12+133", {"walk": 40, "climb": 40, "fly": 80}, [27, 10, 25, 16, 13, 23], "17",
                             18000, {"initiative": 12, "xp_lair": 20000, "pb": 6, "immunities": ["fire"],
                                     "saves": {"STR": 8, "DEX": 6, "CON": 7, "INT": 3, "WIS": 7, "CHA": 6},
                                     "legendary_uses": 3, "legendary_uses_lair": 4},
                             [("Rend", ["+14", "1d10+8", "2d4"]), ("Fire Breath (Recharge 5\u20136)", ["DC 21", "17d6"])]),
        "Werewolf": (15, 71, "11d8+22", {"walk": 30}, [16, 14, 14, 10, 11, 10], "3", 700,
                     {"initiative": 4, "size_options": ["Medium", "Small"], "skills": {"perception": 4, "stealth": 4}},
                     [("Bite (Wolf or Hybrid Form Only)", ["+5", "2d8+3", "DC 12"]), ("Scratch", ["+5", "2d6+3"])]),
        "Lich": (20, 315, "42d8+126", {"walk": 30}, [11, 16, 16, 21, 14, 16], "21", 33000,
                 {"initiative": 17, "xp_lair": 41000, "pb": 7, "resistances": ["cold", "lightning"],
                  "immunities": ["necrotic", "poison"],
                  "condition_immunities": ["Charmed", "Exhaustion", "Frightened", "Paralyzed", "Poisoned"],
                  "saves": {"STR": 0, "DEX": 10, "CON": 10, "INT": 12, "WIS": 9, "CHA": 3}},
                 [("Eldritch Burst", ["+12", "4d12+5"]), ("Paralyzing Touch", ["+12", "3d6+5"]), ("Spellcasting", ["DC 20"])]),
        "Owlbear": (13, 59, "7d10+21", {"walk": 40, "climb": 40}, [20, 12, 17, 3, 12, 7], "3", 700,
                    {"initiative": 1, "skills": {"perception": 5}, "size": "Large"}, [("Rend", ["+7", "2d8+5"])]),
        "Bandit": (12, 11, "2d8+2", {"walk": 30}, [11, 12, 12, 10, 10, 10], "1/8", 25, {"initiative": 1},
                   [("Scimitar", ["+3", "1d6+1"]), ("Light Crossbow", ["+3", "1d8+1"])]),
        "Bugbear Warrior": (14, 33, "6d8+6", {"walk": 30}, [15, 14, 13, 8, 11, 9], "1", 200,
                            {"skills": {"stealth": 6, "survival": 2}, "tags": "Goblinoid"},
                            [("Grab", ["+4", "2d6+2"]), ("Light Hammer", ["+4", "3d4+2"])]),
        "Young Green Dragon": (18, 136, "16d10+48", {"walk": 40, "fly": 80, "swim": 40}, [19, 12, 17, 16, 13, 15], "8",
                               3900, {"pb": 3, "immunities": ["poison"], "condition_immunities": ["Poisoned"],
                                      "saves": {"STR": 4, "DEX": 4, "CON": 3, "INT": 3, "WIS": 4, "CHA": 2}},
                               [("Rend", ["+7", "2d6+4", "2d6"]), ("Poison Breath (Recharge 5\u20136)", ["DC 14", "12d6"])]),
        "Swarm of Rats": (10, 14, "4d8-4", {"walk": 30, "climb": 30}, [9, 11, 9, 2, 10, 3], "1/4", 50,
                          {"swarm": "Tiny", "type": "beast", "resistances": ["bludgeoning", "piercing", "slashing"],
                           "saves": {"STR": -1, "DEX": 2, "CON": -1, "INT": -4, "WIS": 0, "CHA": -4}},
                          [("Bites", ["+2", "2d4", "1d4"])]),
        "Gelatinous Cube": (6, 63, "6d10+30", {"walk": 15}, [14, 3, 20, 1, 6, 1], "2", 450,
                            {"initiative": -4, "immunities": ["acid"],
                             "condition_immunities": ["Blinded", "Charmed", "Deafened", "Exhaustion", "Frightened", "Prone"]},
                            [("Pseudopod", ["+4", "3d6+2"]), ("Engulf", ["DC 12", "3d6"])]),
        "Tarrasque": (25, 697, "34d20+340", {"walk": 60, "burrow": 40, "climb": 60}, [30, 11, 30, 3, 11, 11], "30",
                      155000, {"initiative": 18, "pb": 9, "size": "Gargantuan",
                               "saves": {"STR": 10, "DEX": 9, "CON": 10, "INT": 5, "WIS": 9, "CHA": 9}},
                      [("Bite", ["+19", "4d12+10"]), ("Claw", ["+19", "4d8+10"])]),
        "Mage": (15, 81, "18d8", {"walk": 30}, [9, 14, 11, 17, 12, 11], "6", 2300,
                 {"saves": {"STR": -1, "DEX": 2, "CON": 0, "INT": 6, "WIS": 4, "CHA": 0}},
                 [("Arcane Burst", ["+6", "3d8+3"]), ("Spellcasting", ["DC 14"])]),
        "Giant Fly": (11, 19, "3d10+3", {"walk": 30, "fly": 60}, [14, 13, 13, 2, 10, 3], "0", 0,
                      {"initiative": 1, "size": "Large"}, []),
        "Skeleton": (14, 13, "2d8+4", {"walk": 30}, [10, 16, 15, 6, 8, 5], "1/4", 50,
                     {"vulnerabilities": ["bludgeoning"], "immunities": ["poison"],
                      "condition_immunities": ["Exhaustion", "Poisoned"]},
                     [("Shortsword", ["+5", "1d6+3"]), ("Shortbow", ["+5", "1d6+3"])]),
        "Mastiff": (12, 5, "1d8+1", {"walk": 40}, [13, 14, 12, 3, 12, 7], "1/8", 25,
                    {"saves": {"STR": 1, "DEX": 2, "CON": 1, "INT": -4, "WIS": 3, "CHA": -2}}, [("Bite", ["+3", "1d6+1"])]),
    },
    "srd-5.1": {
        "Goblin": (15, 7, "2d6", {"walk": 30}, [8, 14, 10, 10, 8, 8], "1/4", 50,
                   {"ac_note": "leather armor, shield", "skills": {"stealth": 6}, "tags": "goblinoid"},
                   [("Scimitar", ["+4", "1d6+2"]), ("Shortbow", ["+4", "1d6+2"])]),
        "Adult Red Dragon": (19, 256, "19d12+133", {"walk": 40, "climb": 40, "fly": 80}, [27, 10, 25, 16, 13, 21], "17",
                             18000, {"pb": 6, "legendary_uses": 3, "immunities": ["fire"],
                                     "saves": {"STR": 8, "DEX": 6, "CON": 13, "INT": 3, "WIS": 7, "CHA": 11}},
                             [("Bite", ["+14", "2d10+8", "2d6"]), ("Fire Breath (Recharge 5\u20136)", ["DC 21", "18d6"])]),
        "Werewolf": (11, 58, "9d8+18", {"walk": 30}, [15, 13, 14, 10, 11, 10], "3", 700,
                     {"skills": {"perception": 4, "stealth": 3}, "speed_text": "30 ft. (40 ft. in wolf form)"},
                     [("Bite (Wolf or Hybrid Form Only)", ["+4", "1d8+2", "DC 12"])]),
        "Lich": (17, 135, "18d8+54", {"walk": 30}, [11, 16, 16, 20, 14, 16], "21", 33000,
                 {"resistances": ["cold", "lightning", "necrotic"],
                  "saves": {"STR": 0, "DEX": 3, "CON": 10, "INT": 12, "WIS": 9, "CHA": 3},
                  "condition_immunities": ["Charmed", "Exhaustion", "Frightened", "Paralyzed", "Poisoned"]},
                 [("Spellcasting", ["DC 20"]), ("Paralyzing Touch", ["+12", "3d6", "DC 18"])]),
        "Owlbear": (13, 59, "7d10+21", {"walk": 40}, [20, 12, 17, 3, 12, 7], "3", 700, {"skills": {"perception": 3}},
                    [("Beak", ["+7", "1d10+5"]), ("Claws", ["+7", "2d8+5"])]),
        "Bandit": (12, 11, "2d8+2", {"walk": 30}, [11, 12, 12, 10, 10, 10], "1/8", 25, {"ac_note": "leather armor"},
                   [("Scimitar", ["+3", "1d6+1"]), ("Light Crossbow", ["+3", "1d8+1"])]),
        "Bugbear": (16, 27, "5d8+5", {"walk": 30}, [15, 14, 13, 8, 11, 9], "1", 200,
                    {"skills": {"stealth": 6, "survival": 2}},
                    [("Morningstar", ["+4", "2d8+2"]), ("Javelin", ["+4", "2d6+2", "1d6+2"])]),
        "Kraken": (18, 472, "27d20+189", {"walk": 20, "swim": 60}, [30, 11, 25, 22, 18, 20], "23", 50000,
                   {"saves": {"STR": 17, "DEX": 7, "CON": 14, "INT": 13, "WIS": 11, "CHA": 5},
                    "condition_immunities": ["Frightened", "Paralyzed"]},
                   [("Bite", ["+17", "3d8+10"])]),
        "Swarm of Bats": (12, 22, "5d8", {"walk": 0, "fly": 30}, [5, 15, 10, 2, 12, 4], "1/4", 50,
                          {"swarm": "Tiny", "resistances": ["bludgeoning", "piercing", "slashing"]},
                          [("Bites", ["+4", "2d4", "1d4"])]),
        "Gelatinous Cube": (6, 84, "8d10+40", {"walk": 15}, [14, 3, 20, 1, 6, 1], "2", 450,
                            {"condition_immunities": ["Blinded", "Charmed", "Deafened", "Exhaustion", "Frightened", "Prone"]},
                            [("Pseudopod", ["+4", "3d6"]), ("Engulf", ["DC 12"])]),
        "Tarrasque": (25, 676, "33d20+330", {"walk": 40}, [30, 11, 30, 3, 11, 11], "30", 155000,
                      {"saves": {"STR": 10, "DEX": 0, "CON": 10, "INT": 5, "WIS": 9, "CHA": 9}},
                      [("Bite", ["+19", "4d12+10"]), ("Horns", ["+19", "4d10+10"])]),
        "Mage": (12, 40, "9d8", {"walk": 30}, [9, 14, 11, 17, 12, 11], "6", 2300,
                 {"ac_note": "15 with mage armor", "saves": {"STR": -1, "DEX": 2, "CON": 0, "INT": 6, "WIS": 4, "CHA": 0}},
                 [("Spellcasting", ["DC 14"]), ("Dagger", ["+5", "1d4+2"])]),
        "Skeleton": (13, 13, "2d8+4", {"walk": 30}, [10, 14, 15, 6, 8, 5], "1/4", 50,
                     {"ac_note": "armor scraps", "vulnerabilities": ["bludgeoning"], "immunities": ["poison"]},
                     [("Shortsword", ["+4", "1d6+2"]), ("Shortbow", ["+4", "1d6+2"])]),
        "Elf, Drow": (15, 13, "3d8", {"walk": 30}, [10, 14, 10, 11, 11, 12], "1/4", 50,
                      {"skills": {"perception": 2, "stealth": 4}, "tags": "elf"},
                      [("Hand Crossbow", ["+4", "1d6+2", "DC 13"])]),
        "Cult Fanatic": (13, 33, "6d8+6", {"walk": 30}, [11, 14, 12, 10, 13, 14], "2", 450,
                         {"skills": {"deception": 4, "persuasion": 4, "religion": 2}},
                         [("Spellcasting", ["DC 11"]), ("Dagger", ["+4", "1d4+2"])]),
    },
}


def load(data_dir, ruleset):
    with open(os.path.join(data_dir, ruleset, "monsters.json"), encoding="utf-8") as f:
        data = json.load(f)
    with open(os.path.join(HERE, "reference", ruleset + ".monsters.json"), encoding="utf-8") as f:
        ref = json.load(f)
    with open(os.path.join(data_dir, ruleset, "ruleset.json"), encoding="utf-8") as f:
        info = json.load(f)
    return data, ref, info


def entry_texts(rec):
    for sec in SECTIONS:
        for e in rec.get(sec, []):
            yield sec, e


class Monsters(unittest.TestCase):
    data_dir = DATA
    cache = {}

    def rs(self, ruleset):
        if ruleset not in self.cache:
            self.cache[ruleset] = load(self.data_dir, ruleset)
        return self.cache[ruleset]

    def by_name(self, ruleset):
        return {m["name"]: m for m in self.rs(ruleset)[0]}

    def assertNoMismatch(self, bad, what):
        self.assertEqual(bad, [], f"{what}: {len(bad)} mismatches, first: {bad[:10]}")

    def test_counts_and_names_match_pdf(self):
        for ruleset, count in COUNTS.items():
            data, ref, info = self.rs(ruleset)
            self.assertEqual(len(data), count, ruleset)
            self.assertEqual(ref["count"], count, ruleset)
            self.assertEqual(sorted(m["name"] for m in data), sorted(ref["monsters"]), ruleset)
            self.assertEqual(info["files"]["monsters"], count, ruleset)

    def test_headers_match_pdf(self):
        """AC, HP, speed text, abilities, saves, skills, CR, XP and proficiency of every stat block."""
        for ruleset in COUNTS:
            data = self.by_name(ruleset)
            bad = []
            for name, ref in self.rs(ruleset)[1]["monsters"].items():
                m = data[name]
                saves = {a: ref["saves"].get(a, (s - 10) // 2) for a, s in ref["abilities"].items()}
                want = {"ac": ref["ac"], "hp": ref["hp"], "hp_dice": ref["hp_dice"], "abilities": ref["abilities"],
                        "saves": saves, "skills": ref["skills"], "cr": ref["cr"], "xp": ref["xp"],
                        "xp_lair": ref.get("xp_lair"), "size": ref["size"]}
                for (rs, mon, key), (printed, fixed) in K.PDF_ERRATA.items():
                    if rs == ruleset and mon == name:
                        target = saves if key in saves else want
                        self.assertEqual(target[key], printed, f"{name}: the PDF's slip is gone")
                        target[key] = fixed
                if EDITION[ruleset] == "2024":
                    want.update({"initiative": ref["initiative"], "pb": ref["pb"]})
                got = {k: m.get(k, {} if k == "skills" else None) for k in want}
                if got != want:
                    bad.append((name, {k: (got[k], want[k]) for k in want if got[k] != want[k]}))
                if ref.get("size_alt") and m.get("size_options") != [ref["size"], ref["size_alt"]]:
                    bad.append((name, "size_options"))
            self.assertNoMismatch(bad, ruleset)

    def test_entries_match_pdf(self):
        """Names, order and wording of every trait and action, and the numbers in their text."""
        for ruleset in COUNTS:
            data = self.by_name(ruleset)
            edition = EDITION[ruleset]
            bad = []
            for name, ref in self.rs(ruleset)[1]["monsters"].items():
                m = data[name]
                for sec in SECTIONS:
                    want = ref.get("sections", {}).get(sec, [])
                    got = m.get(sec, [])
                    if [e["name"] for e in got] != [e["name"] for e in want]:
                        bad.append((name, sec, "names"))
                        continue
                    for g, w in zip(got, want):
                        if text_hash(g["text"]) != w["hash"]:
                            bad.append((name, g["name"], "text"))
                        nums = {k: w[k] for k in ("attack", "dc", "dice") if k in w}
                        if numbers(g["text"], edition) != nums:
                            bad.append((name, g["name"], "numbers"))
                if ref.get("legendary_intro") and text_hash(m.get("legendary_text", "")) != ref["legendary_intro"]:
                    bad.append((name, "legendary_text"))
            self.assertNoMismatch(bad, ruleset)

    def test_parsed_numbers_follow_the_text(self):
        """attack / hit / damage / save of every entry repeat what its text says."""
        for ruleset in COUNTS:
            edition = EDITION[ruleset]
            bad = []
            parsed = {"attack": 0, "save": 0, "hit": 0, "damage": 0, "area": 0, "recharge": 0, "uses": 0}
            for m in self.rs(ruleset)[0]:
                for _sec, e in entry_texts(m):
                    nums = numbers(e["text"], edition)
                    for k in parsed:
                        parsed[k] += k in e
                    if "attack" in e and e["attack"]["bonus"] != nums.get("attack"):
                        bad.append((m["name"], e["name"], "attack"))
                    if "attack" in nums and ("attack" not in e or (re.search(r"Hit: \d", e["text"]) and "hit" not in e)):
                        bad.append((m["name"], e["name"], "attack or hit not parsed"))
                    if re.search(r"Saving Throw: DC|DC \d+ \w+ saving throw", e["text"]) and "save" not in e:
                        bad.append((m["name"], e["name"], "save not parsed"))
                    if "save" in e and e["save"]["dc"] not in nums.get("dc", []):
                        bad.append((m["name"], e["name"], "save"))
                    pairs = [[d[0], d[1]] for d in nums.get("dice", [])]
                    for roll in e.get("hit", []) + e.get("damage", []):
                        if "d" in roll["dice"] and [roll["avg"], roll["dice"]] not in pairs:
                            bad.append((m["name"], e["name"], roll["dice"]))
                        self.assertIn(roll["type"], DAMAGE)
            self.assertNoMismatch(bad, ruleset)
            for k, n in parsed.items():
                self.assertGreater(n, 10, f"{ruleset}: entries with {k}")

    def test_save_and_area_wordings(self):
        """Lines and half damage in the 2014 wordings, and the saving throw of an entry that deals the damage."""
        cases = [
            ("srd-5.1", "Ankheg", "Acid Spray (Recharge 6)", "area", {"shape": "line", "size_ft": 30, "width_ft": 5}),
            ("srd-5.1", "Air Elemental", "Whirlwind (Recharge 4\u20136)", "save", {"ability": "STR", "dc": 13, "half": True}),
            ("srd-5.1", "Otyugh", "Tentacle Slam", "save", {"ability": "CON", "dc": 14, "half": True}),
            ("srd-5.1", "Androsphinx", "Roar (3/Day)", "save", {"ability": "CON", "dc": 18, "half": True}),
            ("srd-5.2.1", "Sphinx of Valor", "Roar (3/Day)", "save", {"ability": "CON", "dc": 20, "half": True}),
        ]
        for ruleset, name, entry, key, want in cases:
            e = {x["name"]: x for _s, x in entry_texts(self.by_name(ruleset)[name])}[entry]
            self.assertEqual(e.get(key), want, f"{ruleset} {name}: {entry}")
        self.assertEqual(T.area("spits acid in a 30-foot line that is 5 feet wide"), {"shape": "line", "size_ft": 30, "width_ft": 5})
        frightened = ("First. Each creature that fails a DC 18 Wisdom saving throw is frightened. Third. Each creature makes a DC 18 "
                      "Constitution saving throw, taking 44 (8d10) thunder damage on a failed save, or half as much damage on a "
                      "successful one.")
        self.assertEqual(T.save(frightened, "2014")[0], {"ability": "CON", "dc": 18, "half": True})
        self.assertEqual(T.save("Each creature must make a DC 12 Wisdom saving throw or be charmed.", "2014")[0],
                         {"ability": "WIS", "dc": 12})

    def test_spot_checks(self):
        """30 stat blocks read off the PDFs by hand (not through the importer's PDF reader)."""
        total = 0
        for ruleset, spots in SPOT.items():
            data = self.by_name(ruleset)
            for name, (ac, hp, dice, speed, abilities, cr, xp, extra, entries) in spots.items():
                m = data[name]
                self.assertEqual((m["ac"], m["hp"], m["hp_dice"], m["speed"], [m["abilities"][a] for a in ABILITIES],
                                  m["cr"], m["xp"]), (ac, hp, dice, speed, abilities, cr, xp), name)
                for k, v in extra.items():
                    self.assertEqual(m.get(k), v, f"{name}: {k}")
                actions = {e["name"]: e for _s, e in entry_texts(m)}
                for ename, facts in entries:
                    e = actions[ename]
                    rolls = [r["dice"] for r in e.get("hit", []) + e.get("damage", [])]
                    for fact in facts:
                        if fact.startswith("+"):
                            self.assertEqual(e["attack"]["bonus"], int(fact), f"{name}: {ename}")
                        elif fact.startswith("DC "):
                            self.assertIn(f"DC {fact[3:]}", e["text"], f"{name}: {ename}")
                        else:
                            self.assertIn(fact, rolls, f"{name}: {ename}")
                total += 1
        self.assertEqual(total, 30)

    def test_schema(self):
        for ruleset in COUNTS:
            ids = set()
            for m in self.rs(ruleset)[0]:
                self.assertRegex(m["id"], r"^[a-z0-9]+(-[a-z0-9]+)*$")
                self.assertNotIn(m["id"], ids)
                ids.add(m["id"])
                self.assertIn(m["size"], SIZES, m["name"])
                self.assertIn(m["type"], TYPES, m["name"])
                self.assertEqual(sorted(m["abilities"]), sorted(ABILITIES), m["name"])
                self.assertEqual(sorted(m["saves"]), sorted(ABILITIES), m["name"])
                self.assertIn("passive_perception", m["senses"], m["name"])
                self.assertIn("walk", m["speed"], m["name"])
                for key in ("vulnerabilities", "resistances", "immunities"):
                    self.assertTrue(set(m.get(key, [])) <= set(DAMAGE), m["name"])
                self.assertTrue(set(m.get("condition_immunities", [])) <= set(CONDITIONS), m["name"])
                self.assertRegex(m["cr"], r"^(\d+|1/[248])$")
                self.assertGreaterEqual(m["pb"], 2)
                text = json.dumps(m, ensure_ascii=False)
                self.assertNotRegex(text, "[\u2019\u2018\u201c\u201d\u2212\u00ad]", m["name"])
                self.assertNotRegex(text, r"\d\.\d", m["name"] + ": every number is an integer")
                for _sec, e in entry_texts(m):
                    self.assertTrue(e["name"] and e["text"].strip(), m["name"])
                    self.assertNotIn("  ", e["text"], m["name"])

    def test_size_and_compact(self):
        for ruleset in COUNTS:
            path = os.path.join(self.data_dir, ruleset, "monsters.json")
            self.assertLess(os.path.getsize(path), 700_000, ruleset)
            with open(path, encoding="utf-8") as f:
                lines = f.read().splitlines()
            self.assertEqual(len(lines), COUNTS[ruleset] + 2, "one monster per line")

    def test_attribution(self):
        for ruleset in COUNTS:
            _data, ref, info = self.rs(ruleset)
            self.assertEqual(ref["attribution"], info["attribution"], ruleset)
            with open(os.path.join(self.data_dir, ruleset, "ATTRIBUTION.md"), encoding="utf-8") as f:
                text = f.read()
            self.assertIn(info["attribution"], text)
            self.assertIn("Monster stat blocks were read from the SRD PDF", text)
        with open(os.path.join(self.data_dir, "ATTRIBUTION.md"), encoding="utf-8") as f:
            self.assertIn("Monster stat blocks", f.read())

    def test_curated_names_exist(self):
        for ruleset in COUNTS:
            names = set(self.by_name(ruleset))
            for name in K.REVIEWED[ruleset]:
                self.assertIn(name, names, f"{ruleset}: REVIEWED {name}")
            for name in K.DATASET_NAMES.get(ruleset, {}):
                self.assertIn(name, names, f"{ruleset}: DATASET_NAMES {name}")
        for (ruleset, name, _ab) in K.PDF_ERRATA:
            self.assertIn(name, set(self.by_name(ruleset)))

    def test_only_srd_monsters(self):
        """Monsters the SRD leaves out are absent: the DM types those in from his own books."""
        for ruleset in COUNTS:
            names = {n.lower() for n in self.by_name(ruleset)}
            for gone in ("beholder", "mind flayer", "displacer beast", "nothic"):
                self.assertNotIn(gone, names)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", default=DATA)
    args, rest = ap.parse_known_args()
    Monsters.data_dir = os.path.abspath(args.data)
    prog = unittest.main(argv=[sys.argv[0]] + rest, exit=False, verbosity=1)
    return 0 if prog.result.wasSuccessful() else 1


if __name__ == "__main__":
    sys.exit(main())
