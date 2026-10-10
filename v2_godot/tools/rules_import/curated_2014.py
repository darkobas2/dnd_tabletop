"""Hand-curated SRD 5.1 data the datasets lack: choices per level, resources and recharge, multiclass rules."""

from curated_2024 import opt, res

ASI = {"default": [4, 8, 12, 16, 19], "fighter": [4, 6, 8, 12, 14, 16, 19], "rogue": [4, 8, 10, 12, 16, 19]}
SUBCLASS_LEVEL = {"barbarian": 3, "bard": 3, "cleric": 1, "druid": 2, "fighter": 3, "monk": 3, "paladin": 3,
                  "ranger": 3, "rogue": 3, "sorcerer": 1, "warlock": 1, "wizard": 2}

FIGHTER_STYLES = ["archery", "defense", "dueling", "great-weapon-fighting", "protection", "two-weapon-fighting"]
PALADIN_STYLES = ["defense", "dueling", "great-weapon-fighting", "protection"]
RANGER_STYLES = ["archery", "defense", "dueling", "two-weapon-fighting"]
TERRAINS = ["arctic", "coast", "desert", "forest", "grassland", "mountain", "swamp", "underdark"]

# casting.ritual (Ritual Casting): "ready" = a known or prepared Ritual spell; "spellbook" = any in the spellbook.
CLASSES = {
    "barbarian": {
        "primary": ["STR"],
        "multiclass": {"armor": ["shields"], "weapons": ["simple", "martial"]},
        "resources": [res("rage", "Rage", {"col": "rages"}, "long")],
        "choices": {},
    },
    "bard": {
        "primary": ["CHA"],
        "casting": {"ability": "CHA", "progression": "full", "prepare": "known", "cantrip_swap": "never", "ritual": "ready"},
        "multiclass": {"armor": ["light"], "skills": 1, "tools": ["musical-instrument"]},
        "resources": [res("bardic-inspiration", "Bardic Inspiration", {"ability": "CHA", "min": 1},
                          {"1": "long", "5": "short"})],
        "choices": {3: [{"type": "expertise", "count": 2}],
                    10: [{"type": "expertise", "count": 2},
                         {"type": "spells", "count": 2, "lists": "any", "into": "known", "feature": "bard-magical-secrets"}],
                    14: [{"type": "spells", "count": 2, "lists": "any", "into": "known", "feature": "bard-magical-secrets"}],
                    18: [{"type": "spells", "count": 2, "lists": "any", "into": "known", "feature": "bard-magical-secrets"}]},
    },
    "cleric": {
        "primary": ["WIS"],
        "casting": {"ability": "WIS", "progression": "full", "prepare": "long_rest_all", "cantrip_swap": "never",
                    "prepared_formula": {"level_divisor": 1, "min": 1}, "ritual": "ready"},
        "multiclass": {"armor": ["light", "medium", "shields"]},
        "resources": [res("channel-divinity", "Channel Divinity", {"col": "channel_divinity"}, "short", 2),
                      res("divine-intervention", "Divine Intervention", 1, "long", 10,
                          note="after a success, usable again in 7 days")],
        "choices": {},
    },
    "druid": {
        "primary": ["WIS"],
        "casting": {"ability": "WIS", "progression": "full", "prepare": "long_rest_all", "cantrip_swap": "never",
                    "prepared_formula": {"level_divisor": 1, "min": 1}, "ritual": "ready"},
        "multiclass": {"armor": ["light", "medium", "shields"]},
        "resources": [res("wild-shape", "Wild Shape", {"steps": {"2": 2, "20": -1}}, "short", 2)],
        "choices": {},
    },
    "fighter": {
        "primary": ["STR", "DEX"], "primary_any": True,
        "multiclass": {"armor": ["light", "medium", "shields"], "weapons": ["simple", "martial"]},
        "resources": [res("second-wind", "Second Wind", 1, "short"),
                      res("action-surge", "Action Surge", {"steps": {"2": 1, "17": 2}}, "short", 2),
                      res("indomitable", "Indomitable", {"steps": {"9": 1, "13": 2, "17": 3}}, "long", 9)],
        "choices": {1: [{"type": "fighting_style", "options": FIGHTER_STYLES}]},
    },
    "monk": {
        "primary": ["DEX", "WIS"],
        "multiclass": {"weapons": ["simple", "shortsword"]},
        "resources": [res("ki", "Ki", {"col": "ki"}, "short", 2)],
        "choices": {},
    },
    "paladin": {
        "primary": ["STR", "CHA"],
        "casting": {"ability": "CHA", "progression": "half", "prepare": "long_rest_all", "from_level": 2,
                    "prepared_formula": {"level_divisor": 2, "min": 1}},
        "multiclass": {"armor": ["light", "medium", "shields"], "weapons": ["simple", "martial"]},
        "resources": [res("divine-sense", "Divine Sense", {"ability": "CHA", "add": 1, "min": 1}, "long"),
                      res("lay-on-hands", "Lay on Hands", {"per_level": 5}, "long"),
                      res("channel-divinity", "Channel Divinity", 1, "short", 3),
                      res("cleansing-touch", "Cleansing Touch", {"ability": "CHA", "min": 1}, "long", 14)],
        "choices": {2: [{"type": "fighting_style", "options": PALADIN_STYLES}]},
    },
    "ranger": {
        "primary": ["DEX", "WIS"],
        "casting": {"ability": "WIS", "progression": "half", "prepare": "known", "from_level": 2},
        "multiclass": {"armor": ["light", "medium", "shields"], "weapons": ["simple", "martial"], "skills": 1,
                       "skills_from": "class"},
        "resources": [],
        "choices": {1: [{"type": "favored_enemy", "count": 1}, {"type": "favored_terrain", "count": 1, "options": TERRAINS}],
                    2: [{"type": "fighting_style", "options": RANGER_STYLES}],
                    6: [{"type": "favored_enemy", "count": 1}, {"type": "favored_terrain", "count": 1, "options": TERRAINS}],
                    10: [{"type": "favored_terrain", "count": 1, "options": TERRAINS}],
                    14: [{"type": "favored_enemy", "count": 1}]},
    },
    "rogue": {
        "primary": ["DEX"],
        "multiclass": {"armor": ["light"], "skills": 1, "skills_from": "class", "tools": ["thieves-tools"]},
        "resources": [res("stroke-of-luck", "Stroke of Luck", 1, "short", 20)],
        # Expertise: two skill proficiencies, or one and thieves' tools.
        "choices": {1: [{"type": "expertise", "count": 2, "tools": ["thieves-tools"]}],
                    6: [{"type": "expertise", "count": 2, "tools": ["thieves-tools"]}]},
    },
    "sorcerer": {
        "primary": ["CHA"],
        "casting": {"ability": "CHA", "progression": "full", "prepare": "known", "cantrip_swap": "never"},
        "multiclass": {},
        "resources": [res("sorcery-points", "Sorcery Points", {"col": "sorcery_points"}, "long", 2)],
        "choices": {3: [{"type": "metamagic", "count": 2}], 10: [{"type": "metamagic", "count": 1}],
                    17: [{"type": "metamagic", "count": 1}]},
    },
    "warlock": {
        "primary": ["CHA"],
        "casting": {"ability": "CHA", "progression": "pact", "prepare": "known", "cantrip_swap": "never"},
        "multiclass": {"armor": ["light"], "weapons": ["simple"]},
        "resources": [],
        "choices": {3: [opt("warlock-pact-boon", ["pact-of-the-chain", "pact-of-the-blade", "pact-of-the-tome"])],
                    11: [{"type": "mystic_arcanum", "spell_level": 6}], 13: [{"type": "mystic_arcanum", "spell_level": 7}],
                    15: [{"type": "mystic_arcanum", "spell_level": 8}], 17: [{"type": "mystic_arcanum", "spell_level": 9}]},
    },
    "wizard": {
        "primary": ["INT"],
        "casting": {"ability": "INT", "progression": "full", "prepare": "spellbook", "cantrip_swap": "never",
                    "prepared_formula": {"level_divisor": 1, "min": 1}, "spellbook": {"start": 6, "per_level": 2},
                    "ritual": "spellbook"},
        "multiclass": {},
        "resources": [res("arcane-recovery", "Arcane Recovery", 1, "long"),
                      res("signature-spells", "Signature Spells (each)", 2, "short", 20)],
        "choices": {18: [{"type": "spell_mastery", "spell_levels": [1, 2]}],
                    20: [{"type": "signature_spells", "count": 2, "spell_level": 3}]},
    },
}

COLUMN_CHOICES = {"invocations": "invocations"}

# Numbers features add to the sheet, by class level (the rest of each feature is shown as text).
GRANTS = {
    "barbarian": {1: {"unarmored_ac": {"base": 10, "abilities": ["DEX", "CON"], "shield": True}},
                  5: {"speed_bonus": {"ft": 10, "armor": "no_heavy"}},
                  20: {"ability_bonus": {"STR": 4, "CON": 4}, "ability_max": {"STR": 24, "CON": 24}}},
    "bard": {2: {"half_proficiency": {"abilities": "all", "round": "down"}}},
    "monk": {1: {"unarmored_ac": {"base": 10, "abilities": ["DEX", "WIS"], "shield": False}},
             2: {"speed_bonus": {"col": "unarmored_movement", "armor": "none"}},
             14: {"saves": ["all"]}},
    "paladin": {6: {"save_bonus": {"ability": "CHA", "min": 1}}},
    "rogue": {15: {"saves": ["WIS"]}},
}
SUBCLASS_GRANTS = {
    "draconic": {1: {"unarmored_ac": {"base": 13, "abilities": ["DEX"], "shield": False}}},
    "champion": {7: {"half_proficiency": {"abilities": ["STR", "DEX", "CON"], "round": "up"}}},
    "life": {1: {"armor": ["heavy"]}},
}
FEAT_GRANTS = {}

# 5e-database 2014 values that differ from the SRD 5.1 class tables.
TABLE_FIXES = {"warlock": {4: {"invocations": 2}, 6: {"invocations": 3}}}

# SRD 5.1 subclass names; ids follow the names (the 2024 ids where the subclass carries over).
SUBCLASSES = {
    "berserker": {"id": "path-of-the-berserker", "name": "Path of the Berserker"},
    "lore": {"id": "college-of-lore", "name": "College of Lore",
             "choices": {3: [{"type": "skills", "count": 3, "feature": "college-of-lore-bonus-proficiencies"}],
                         6: [{"type": "spells", "count": 2, "lists": "any", "feature": "college-of-lore-additional-magical-secrets"}]}},
    "life": {"id": "life-domain", "name": "Life Domain"},
    "land": {"id": "circle-of-the-land", "name": "Circle of the Land",
             "choices": {2: [{"type": "cantrips", "count": 1, "lists": ["druid"], "feature": "circle-of-the-land-bonus-cantrip"},
                             {"type": "land_type", "options": ["arctic", "coast", "desert", "forest", "grassland", "mountain",
                                                               "swamp"]}]},
             "resources": [res("natural-recovery", "Natural Recovery", 1, "long", 2)]},
    "champion": {"id": "champion", "name": "Champion",
                 "choices": {10: [{"type": "fighting_style", "options": FIGHTER_STYLES,
                                   "feature": "champion-additional-fighting-style"}]}},
    "open-hand": {"id": "way-of-the-open-hand", "name": "Way of the Open Hand",
                  "resources": [res("wholeness-of-body", "Wholeness of Body", 1, "long", 6)]},
    "devotion": {"id": "oath-of-devotion", "name": "Oath of Devotion",
                 "resources": [res("holy-nimbus", "Holy Nimbus", 1, "long", 20)]},
    "hunter": {"id": "hunter", "name": "Hunter",
               "choices": {3: [opt("hunter-hunters-prey", ["colossus-slayer", "giant-killer", "horde-breaker"])],
                           7: [opt("hunter-defensive-tactics", ["escape-the-horde", "multiattack-defense", "steel-will"])],
                           11: [opt("hunter-multiattack", ["volley", "whirlwind-attack"])],
                           15: [opt("hunter-superior-hunters-defense", ["evasion", "stand-against-the-tide", "uncanny-dodge"])]}},
    "thief": {"id": "thief", "name": "Thief"},
    "draconic": {"id": "draconic-bloodline", "name": "Draconic Bloodline",
                 "choices": {1: [opt("draconic-bloodline-dragon-ancestor",
                                     ["black", "blue", "brass", "bronze", "copper", "gold", "green", "red", "silver", "white"])]},
                 "hp_per_class_level": 1},
    "fiend": {"id": "the-fiend", "name": "The Fiend",
              "resources": [res("dark-ones-own-luck", "Dark One's Own Luck", 1, "short", 6),
                            res("hurl-through-hell", "Hurl Through Hell", 1, "long", 14)]},
    "evocation": {"id": "school-of-evocation", "name": "School of Evocation"},
}
# Subclasses whose spells join the class list instead of being always prepared.
EXPANDED_LIST = {"fiend"}
# Subclass spell rows 5e-database gets wrong, by class level (the SRD 5.1 tables; the importer tests compare them).
SUBCLASS_SPELL_FIXES = {"life": {"7": ["death-ward", "guardian-of-faith"]}}

RACES = {
    "dwarf": {"v1_race": "Dwarf (Hill)"}, "elf": {"v1_race": "Elf (High)"}, "halfling": {"v1_race": "Halfling (Lightfoot)"},
    "human": {"v1_race": "Human"}, "dragonborn": {"v1_race": "Dragonborn"}, "gnome": {"v1_race": "Gnome (Rock)"},
    "half-elf": {"v1_race": "Half-Elf"}, "half-orc": {"v1_race": "Half-Orc"}, "tiefling": {"v1_race": "Tiefling"},
}
SUBRACES = {"hill-dwarf": {"hp_per_level": 1, "v1_race": "Dwarf (Hill)"}, "high-elf": {"v1_race": "Elf (High)"},
            "lightfoot-halfling": {"v1_race": "Halfling (Lightfoot)"}, "rock-gnome": {"v1_race": "Gnome (Rock)"}}
DRAGONBORN_ANCESTRY = [
    ("black", "Black", "acid", "line", "DEX"), ("blue", "Blue", "lightning", "line", "DEX"),
    ("brass", "Brass", "fire", "line", "DEX"), ("bronze", "Bronze", "lightning", "line", "DEX"),
    ("copper", "Copper", "acid", "line", "DEX"), ("gold", "Gold", "fire", "cone", "DEX"),
    ("green", "Green", "poison", "cone", "CON"), ("red", "Red", "fire", "cone", "DEX"),
    ("silver", "Silver", "cold", "cone", "CON"), ("white", "White", "cold", "cone", "CON"),
]

EXHAUSTION_LEVELS = ["Disadvantage on ability checks", "Speed halved", "Disadvantage on attack rolls and saving throws",
                     "Hit point maximum halved", "Speed reduced to 0", "Death"]

# Spell data the sources lack or get wrong, each checked by hand against the SRD 5.1 text (None removes a key).
SPELL_FIXES = {
    "wall-of-ice": {"area": {"shape": "wall", "size_ft": 10, "width_ft": 1, "height_ft": 10}},
    "wall-of-stone": {"area": {"shape": "wall", "size_ft": 10, "width_ft": 1, "height_ft": 10}},  # 6 inches thick
    "gust-of-wind": {"area": {"shape": "line", "size_ft": 60, "width_ft": 10}},
    # The bolt hits each creature within 5 feet of a point; the 60-foot cloud is not the damage area.
    "call-lightning": {"area": {"shape": "sphere", "size_ft": 5}},
    # "the fire damage or the radiant damage (your choice) increases by 1d6"
    "flame-strike": {"rolls": [{"kind": "damage", "dice": "4d6", "types": ["fire"], "per_slot": "1d6"},
                               {"kind": "damage", "dice": "4d6", "types": ["radiant"]}]},
    # Sleep's 5d8 is a pool of hit points the spell affects, not damage.
    "sleep": {"rolls": [{"kind": "pool", "dice": "5d8", "per_slot": "2d8", "label": "Hit points affected"}]},
    "control-weather": {"area": None},  # 5 miles
    "arcane-eye": {"classes": ["wizard"]},
    "create-food-and-water": {"classes": ["cleric", "paladin"]},
    "divination": {"classes": ["cleric"]},
    "faerie-fire": {"classes": ["bard", "druid"]},
    "meld-into-stone": {"classes": ["cleric", "druid"]},
    "mass-cure-wounds": {"school": "evocation"},
    "mass-heal": {"school": "evocation"},
    "revivify": {"school": "necromancy"},
    "glyph-of-warding": {"duration": {"text": "Until dispelled or triggered"}},
    "symbol": {"duration": {"text": "Until dispelled or triggered"}},
    "find-the-path": {"duration": {"text": "Concentration, up to 1 day", "rounds": 14400}},
    "forbiddance": {"duration": {"text": "1 day", "rounds": 14400}},
    "project-image": {"duration": {"text": "Concentration, up to 1 day", "rounds": 14400}},
}

# Save outcomes where the SRD 5.1 text and the datasets disagree, decided by hand against the text.
SAVE_SUCCESS = {
    "black-tentacles": "none",  # a success takes no damage
    "disintegrate": "none",
    "dream": "none",
    "geas": "none",
    "phantasmal-killer": "none",
    "prismatic-spray": "half",  # the five damaging rays
    "earthquake": "none",  # the quake's save knocks prone; the half-damage save is a collapsing structure's
    "storm-of-vengeance": "none",  # the first save (thunder, deafened); the half-damage save is the lightning's
}

# Cross-check findings checked by hand: the importer reports only findings not listed here.
REVIEWED = {
    "Arcane Hand": "damage rolls from the text (two hand options)",
    "Arcane Sword": "damage rolls from the text",
    "Bestow Curse": "damage rolls from the text (one curse option)",
    "Divine Favor": "damage rolls from the text",
    "Flame Blade": "damage rolls from the text",
    "Wish": "stress damage, not a casting roll",
    "Disintegrate": "5e-database drops the +40; the item roll 10d6+40 matches the text",
    "False Life": "5e-database drops the +4; the item roll 1d4+4 matches the text",
    "Finger of Death": "5e-database drops the +30; the item roll 7d8+30 matches the text",
    "Regenerate": "5e-database drops the +15; the item roll 4d8+15 matches the text",
    "Magic Missile": "5e-database sums the three darts; the roll is per dart (1d4+1)",
    "Earthquake": "the first save named is for Concentration; the quake forces a Dexterity save",
    "Irresistible Dance": "the text first names the Dexterity disadvantage; the save to end it is Wisdom",
    "Prismatic Wall": "each layer has its own save; the blinding flash is Constitution, the layers mostly Dexterity",
    "Tiny Hut": "an immobile dome centred on the caster; kept as a sphere",
    "Wall of Ice": "ten 10-foot panels; stored as one panel of the wall",
}
