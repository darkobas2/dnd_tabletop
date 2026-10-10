"""Hand-curated SRD 5.2.1 data the datasets lack: choices per level, resources and recharge, multiclass rules."""

ASI = {"default": [4, 8, 12, 16], "fighter": [4, 6, 8, 12, 14, 16], "rogue": [4, 8, 10, 12, 16]}
EPIC_BOON_LEVEL = 19
SUBCLASS_LEVEL = 3

FIGHTING_STYLES = ["archery", "defense", "great-weapon-fighting", "two-weapon-fighting"]
# Open5e srd-2024 gives the Fighter's and the Monk's primary abilities as their saving throws; these are the SRD 5.2.1
# Core Fighter / Core Monk Traits tables' (pages 47 and 48).
SAVES_FIXES = {"fighter": ["STR", "CON"], "monk": ["STR", "DEX"]}
# Open5e srd-2024 feature names and levels that differ from the SRD 5.2.1 class tables.
FEATURE_NAME_FIXES = {"Unarmoed Movement": "Unarmored Movement", "Cleric Subclasses": "Cleric Subclass",
                      "Studdied Attacks": "Studied Attacks", "Magic Cunning": "Magical Cunning"}
FEATURE_LEVEL_FIXES = {"bard-bard-subclass": [3], "bard-expertise": [2, 9], "monk-deflect-attacks": [3],
                       "monk-stunning-strike": [5], "sorcerer-metamagic": [2, 10, 17],
                       "draconic-sorcery-dragon-companion": [18]}


def res(rid, name, maximum, recharge, level=1, **extra):
    """Recharge: "long" = all on a Long Rest; "short" = all on a Short or Long Rest;
    "short_one" = one use on a Short Rest, all on a Long Rest; a dict maps class level -> rule."""
    out = {"id": rid, "name": name, "max": maximum, "recharge": recharge, "level": level}
    out.update(extra)
    return out


def opt(feature, options, **extra):
    out = {"type": "option", "feature": feature, "options": options}
    out.update(extra)
    return out


# casting.ritual: "ready" = a prepared Ritual spell can be cast as a Ritual (Spells chapter); "spellbook" = any Ritual
# spell in the spellbook (Ritual Adept).
CLASSES = {
    "barbarian": {
        "primary": ["STR"],
        "multiclass": {"armor": ["shields"], "weapons": ["martial"]},
        "resources": [res("rage", "Rage", {"col": "rages"}, "short_one")],
        "choices": {3: [{"type": "skills", "count": 1, "from": "class", "feature": "barbarian-primal-knowledge"}]},
    },
    "bard": {
        "primary": ["CHA"],
        # Magical Secrets: new prepared spells from these lists from level 10.
        "casting": {"ability": "CHA", "progression": "full", "prepare": "known", "cantrip_swap": "level_up",
                    "lists": {"10": ["bard", "cleric", "druid", "wizard"]}, "ritual": "ready"},
        "multiclass": {"armor": ["light"], "skills": 1, "tools": ["musical-instrument"]},
        "resources": [res("bardic-inspiration", "Bardic Inspiration", {"ability": "CHA", "min": 1},
                          {"1": "long", "5": "short"})],
        "choices": {2: [{"type": "expertise", "count": 2}], 9: [{"type": "expertise", "count": 2}]},
    },
    "cleric": {
        "primary": ["WIS"],
        "casting": {"ability": "WIS", "progression": "full", "prepare": "long_rest_all", "cantrip_swap": "level_up",
                    "ritual": "ready"},
        "multiclass": {"armor": ["light", "medium", "shields"]},
        "resources": [res("channel-divinity", "Channel Divinity", {"col": "channel_divinity"}, "short_one", 2),
                      res("divine-intervention", "Divine Intervention", 1, "long", 10)],
        "choices": {1: [opt("cleric-divine-order", ["protector", "thaumaturge"])],
                    7: [opt("cleric-blessed-strikes", ["divine-strike", "potent-spellcasting"])]},
    },
    "druid": {
        "primary": ["WIS"],
        "casting": {"ability": "WIS", "progression": "full", "prepare": "long_rest_all", "cantrip_swap": "level_up",
                    "ritual": "ready"},
        "multiclass": {"armor": ["light", "shields"]},
        "resources": [res("wild-shape", "Wild Shape", {"col": "wild_shape"}, "short_one", 2),
                      res("wild-resurgence", "Wild Resurgence", 1, "long", 5)],
        "choices": {1: [opt("druid-primal-order", ["magician", "warden"])],
                    7: [opt("druid-elemental-fury", ["potent-spellcasting", "primal-strike"])]},
    },
    "fighter": {
        "primary": ["STR", "DEX"], "primary_any": True,
        "multiclass": {"armor": ["light", "medium", "shields"], "weapons": ["martial"]},
        "resources": [res("second-wind", "Second Wind", {"col": "second_wind"}, "short_one"),
                      res("action-surge", "Action Surge", {"steps": {"2": 1, "17": 2}}, "short", 2),
                      res("indomitable", "Indomitable", {"steps": {"9": 1, "13": 2, "17": 3}}, "long", 9)],
        "choices": {1: [{"type": "fighting_style", "options": FIGHTING_STYLES}]},
    },
    "monk": {
        "primary": ["DEX", "WIS"],
        "multiclass": {},
        "resources": [res("focus", "Focus Points", {"col": "focus"}, "short", 2),
                      res("uncanny-metabolism", "Uncanny Metabolism", 1, "long", 2)],
        "choices": {},
    },
    "paladin": {
        "primary": ["STR", "CHA"],
        "casting": {"ability": "CHA", "progression": "half", "prepare": "long_rest_one", "ritual": "ready"},
        "multiclass": {"armor": ["light", "medium", "shields"], "weapons": ["martial"]},
        "resources": [res("lay-on-hands", "Lay On Hands", {"per_level": 5}, "long"),
                      res("channel-divinity", "Channel Divinity", {"col": "channel_divinity"}, "short_one", 3),
                      res("paladins-smite", "Paladin's Smite (free Divine Smite)", 1, "long", 2),
                      res("faithful-steed", "Faithful Steed (free Find Steed)", 1, "long", 5)],
        "choices": {1: [{"type": "weapon_mastery", "count": 2}],
                    2: [{"type": "fighting_style", "options": FIGHTING_STYLES + ["blessed-warrior"]}]},
    },
    "ranger": {
        "primary": ["DEX", "WIS"],
        "casting": {"ability": "WIS", "progression": "half", "prepare": "long_rest_one", "ritual": "ready"},
        "multiclass": {"armor": ["light", "medium", "shields"], "weapons": ["martial"], "skills": 1,
                       "skills_from": "class"},
        "resources": [res("favored-enemy", "Favored Enemy (free Hunter's Mark)", {"col": "favored_enemy"}, "long"),
                      res("tireless", "Tireless", {"ability": "WIS", "min": 1}, "long", 10),
                      res("natures-veil", "Nature's Veil", {"ability": "WIS", "min": 1}, "long", 14)],
        "choices": {1: [{"type": "weapon_mastery", "count": 2}],
                    2: [{"type": "expertise", "count": 1, "feature": "ranger-deft-explorer"},
                        {"type": "languages", "count": 2, "feature": "ranger-deft-explorer"},
                        {"type": "fighting_style", "options": FIGHTING_STYLES + ["druidic-warrior"]}],
                    9: [{"type": "expertise", "count": 2}]},
    },
    "rogue": {
        "primary": ["DEX"],
        "multiclass": {"armor": ["light"], "skills": 1, "skills_from": "class", "tools": ["thieves-tools"]},
        "resources": [res("stroke-of-luck", "Stroke of Luck", 1, "short", 20)],
        "choices": {1: [{"type": "expertise", "count": 2}, {"type": "weapon_mastery", "count": 2},
                        {"type": "languages", "count": 1, "feature": "rogue-thieves-cant"}],
                    6: [{"type": "expertise", "count": 2}]},
    },
    "sorcerer": {
        "primary": ["CHA"],
        "casting": {"ability": "CHA", "progression": "full", "prepare": "known", "cantrip_swap": "level_up",
                    "ritual": "ready"},
        "multiclass": {},
        "resources": [res("sorcery-points", "Sorcery Points", {"col": "sorcery_points"}, "long", 2),
                      res("innate-sorcery", "Innate Sorcery", 2, "long"),
                      res("sorcerous-restoration", "Sorcerous Restoration", 1, "long", 5)],
        "choices": {2: [{"type": "metamagic", "count": 2}], 10: [{"type": "metamagic", "count": 2}],
                    17: [{"type": "metamagic", "count": 2}]},
    },
    "warlock": {
        "primary": ["CHA"],
        "casting": {"ability": "CHA", "progression": "pact", "prepare": "known", "cantrip_swap": "level_up",
                    "ritual": "ready"},
        "multiclass": {"armor": ["light"]},
        "resources": [res("magical-cunning", "Magical Cunning", 1, "long", 2),
                      res("contact-patron", "Contact Patron (free Contact Other Plane)", 1, "long", 9)],
        "choices": {11: [{"type": "mystic_arcanum", "spell_level": 6}], 13: [{"type": "mystic_arcanum", "spell_level": 7}],
                    15: [{"type": "mystic_arcanum", "spell_level": 8}], 17: [{"type": "mystic_arcanum", "spell_level": 9}]},
    },
    "wizard": {
        "primary": ["INT"],
        "casting": {"ability": "INT", "progression": "full", "prepare": "spellbook", "cantrip_swap": "long_rest",
                    "spellbook": {"start": 6, "per_level": 2}, "ritual": "spellbook"},
        "multiclass": {},
        "resources": [res("arcane-recovery", "Arcane Recovery", 1, "long"),
                      res("signature-spells", "Signature Spells (each)", 2, "short", 20)],
        "choices": {2: [{"type": "expertise", "count": 1, "feature": "wizard-scholar",
                         "from": ["arcana", "history", "investigation", "medicine", "nature", "religion"]}],
                    18: [{"type": "spell_mastery", "spell_levels": [1, 2]}],
                    20: [{"type": "signature_spells", "count": 2, "spell_level": 3}]},
    },
}

# Numbers features add to the sheet, by class level (the rest of each feature is shown as text).
GRANTS = {
    "barbarian": {1: {"unarmored_ac": {"base": 10, "abilities": ["DEX", "CON"], "shield": True}},
                  5: {"speed_bonus": {"ft": 10, "armor": "no_heavy"}},
                  20: {"ability_bonus": {"STR": 4, "CON": 4}, "ability_max": {"STR": 25, "CON": 25}}},
    # Jack of All Trades: ability checks using a skill the bard lacks (not Initiative).
    "bard": {2: {"half_proficiency": {"abilities": "all", "round": "down", "skills_only": True}}},
    "monk": {1: {"unarmored_ac": {"base": 10, "abilities": ["DEX", "WIS"], "shield": False}},
             2: {"speed_bonus": {"col": "unarmored_movement", "armor": "none"}},
             14: {"saves": ["all"]},
             20: {"ability_bonus": {"DEX": 4, "WIS": 4}, "ability_max": {"DEX": 25, "WIS": 25}}},
    "paladin": {6: {"save_bonus": {"ability": "CHA", "min": 1}}},
    "ranger": {10: {"short_rest_exhaustion": 1}},
    "rogue": {15: {"saves": ["WIS", "CHA"]}},
}
SUBCLASS_GRANTS = {
    "draconic-sorcery": {3: {"unarmored_ac": {"base": 10, "abilities": ["DEX", "CHA"], "shield": False}}},
}
FEAT_GRANTS = {"alert": {"initiative_proficiency": True}}

# Columns that feed a choice when they grow at a level.
COLUMN_CHOICES = {"invocations": "invocations", "weapon_mastery": "weapon_mastery"}

SUBCLASSES = {
    "path-of-the-berserker": {"resources": [res("intimidating-presence", "Intimidating Presence", 1, "long", 14)]},
    "college-of-lore": {"choices": {3: [{"type": "skills", "count": 3, "feature": "college-of-lore-bonus-proficiencies"}],
                                    6: [{"type": "spells", "count": 2, "lists": ["cleric", "druid", "wizard"],
                                         "feature": "college-of-lore-magical-discoveries"}]}},
    "life-domain": {},
    "circle-of-the-land": {"choices": {3: [{"type": "land_type", "options": ["arid", "polar", "temperate", "tropical"]}]},
                           "resources": [res("natural-recovery", "Natural Recovery", 1, "long", 6)]},
    "champion": {"choices": {7: [{"type": "fighting_style", "options": FIGHTING_STYLES,
                                  "feature": "champion-additional-fighting-style"}]}},
    "warrior-of-the-open-hand": {"resources": [res("wholeness-of-body", "Wholeness of Body", {"ability": "WIS", "min": 1}, "long", 6)]},
    "oath-of-devotion": {"resources": [res("holy-nimbus", "Holy Nimbus", 1, "long", 20)]},
    "hunter": {"choices": {3: [opt("hunter-hunters-prey", ["colossus-slayer", "horde-breaker"])],
                           7: [opt("hunter-defensive-tactics", ["escape-the-horde", "multiattack-defense"])]}},
    "thief": {},
    "draconic-sorcery": {"choices": {6: [opt("draconic-sorcery-elemental-affinity", ["acid", "cold", "fire", "lightning", "poison"])]},
                         "resources": [res("dragon-wings", "Dragon Wings", 1, "long", 14),
                                       res("dragon-companion", "Dragon Companion (free Summon Dragon)", 1, "long", 18)],
                         "hp_per_class_level": 1},
    "fiend-patron": {"resources": [res("dark-ones-own-luck", "Dark One's Own Luck", {"ability": "CHA", "min": 1}, "long", 6),
                                   res("hurl-through-hell", "Hurl Through Hell", 1, "long", 14)]},
    "evoker": {"choices": {3: [{"type": "spells", "count": 2, "lists": ["wizard"], "school": "evocation", "max_level": 2,
                                "into": "spellbook", "feature": "evoker-evocation-savant"}]}},
}

# Species lineages and ancestries (24 options) with the numbers the sheet needs.
LINEAGES = {
    "dragonborn": {"choice": "Draconic Ancestry", "options": [
        ("black", "Black", "acid"), ("blue", "Blue", "lightning"), ("brass", "Brass", "fire"), ("bronze", "Bronze", "lightning"),
        ("copper", "Copper", "acid"), ("gold", "Gold", "fire"), ("green", "Green", "poison"), ("red", "Red", "fire"),
        ("silver", "Silver", "cold"), ("white", "White", "cold")]},
    "elf": {"choice": "Elven Lineage", "options": [("drow", "Drow", None), ("high-elf", "High Elf", None), ("wood-elf", "Wood Elf", None)]},
    "gnome": {"choice": "Gnomish Lineage", "options": [("forest-gnome", "Forest Gnome", None), ("rock-gnome", "Rock Gnome", None)]},
    "goliath": {"choice": "Giant Ancestry", "options": [
        ("cloud", "Cloud's Jaunt (Cloud Giant)", None), ("fire", "Fire's Burn (Fire Giant)", None),
        ("frost", "Frost's Chill (Frost Giant)", None), ("hill", "Hill's Tumble (Hill Giant)", None),
        ("stone", "Stone's Endurance (Stone Giant)", None), ("storm", "Storm's Thunder (Storm Giant)", None)]},
    "tiefling": {"choice": "Fiendish Legacy", "options": [("abyssal", "Abyssal", None), ("chthonic", "Chthonic", None),
                                                          ("infernal", "Infernal", None)]},
}
LINEAGE_OVERRIDES = {"wood-elf": {"speed": 35}, "drow": {"darkvision": 120}}
SPECIES_EXTRA = {"dwarf": {"hp_per_level": 1, "v1_race": "Dwarf (Hill)"}, "dragonborn": {"v1_race": "Dragonborn"},
                 "goliath": {"v1_race": "Goliath"}, "halfling": {"v1_race": "Halfling (Lightfoot)"},
                 "human": {"v1_race": "Human"}, "tiefling": {"v1_race": "Tiefling"}, "orc": {}, "elf": {}, "gnome": {}}
V1_LINEAGE = {"drow": "Elf (Dark/Drow)", "high-elf": "Elf (High)", "wood-elf": "Elf (Wood)",
              "forest-gnome": "Gnome (Forest)", "rock-gnome": "Gnome (Rock)"}

# Spell data the sources lack or get wrong, each checked by hand against the SRD 5.2.1 text (None removes a key).
SPELL_FIXES = {
    # The piercing damage is the attack's, on a hit; the burst's cold damage hits everyone in the area.
    "ice-knife": {"attack": "ranged", "area": {"shape": "sphere", "size_ft": 5}, "save": {"ability": "DEX", "success": "none"},
                  "rolls": [{"kind": "damage", "dice": "1d10", "types": ["piercing"], "on_hit": True, "label": "On a hit"},
                            {"kind": "damage", "dice": "2d6", "types": ["cold"], "per_slot": "1d6"}]},
    # The bolt hits each creature within 5 feet of a point; the 60-foot cloud is not the damage area.
    "call-lightning": {"area": {"shape": "sphere", "size_ft": 5},
                       "rolls": [{"kind": "damage", "dice": "3d10", "types": ["lightning"], "per_slot": "1d10",
                                  "label": "Lightning Bolt"},
                                 {"kind": "damage", "dice": "4d10", "types": ["lightning"], "per_slot": "1d10",
                                  "label": "Lightning Bolt (Pre-Existing Storm)"}]},
    "magnificent-mansion": {"area": None},
    "conjure-animals": {"save": {"ability": "DEX", "success": "none"}},
    "plant-growth": {"cast": "action", "cast_note": "Action (Overgrowth) or 8 hours (Enrichment)"},
    # Open5e has no text for Greater Invisibility and drops Conjure Celestial's two lights (SRD 5.2.1 text).
    "greater-invisibility": {"text": "A creature you touch has the Invisible condition until the spell ends."},
    "conjure-celestial": {"text": (
        "You conjure a spirit from the Upper Planes, which manifests as a pillar of light in a 10-foot-radius, "
        "40-foot-high Cylinder centered on a point within range. For each creature you can see in the Cylinder, choose "
        "which of these lights shines on it:\n\n"
        "- **Healing Light.** The target regains Hit Points equal to 4d12 plus your spellcasting ability modifier.\n"
        "- **Searing Light.** The target makes a Dexterity saving throw, taking 6d12 Radiant damage on a failed save or "
        "half as much damage on a successful one.\n\n"
        "Until the spell ends, Bright Light fills the Cylinder, and when you move on your turn, you can also move the "
        "Cylinder up to 30 feet. Whenever the Cylinder moves into the space of a creature you can see and whenever a "
        "creature you can see enters the Cylinder or ends its turn there, you can bathe it in one of the lights. A "
        "creature can be affected by this spell only once per turn.")},
}

# Save outcomes where the SRD 5.2.1 text and the datasets disagree, decided by hand against the text.
SAVE_SUCCESS = {
    "black-tentacles": "none",  # a success takes no damage
    "contact-other-plane": "none",
    "contagion": "none",
    "dream": "none",
    "ensnaring-strike": "none",
    "delayed-blast-fireball": "half",
    "earthquake": "none",  # the quake's save knocks prone; the half-damage save is a collapsing structure's
    "prismatic-wall": "none",  # the blinding Constitution save; the layers' Dexterity saves halve damage
    "storm-of-vengeance": "none",  # the first save (thunder, deafened); the half-damage save is the lightning's
}

# Cross-check findings checked by hand: the importer reports only findings not listed here.
REVIEWED = {
    "Conjure Animals": "the first saving throw named is the caster's own Advantage; the pack forces a Dexterity save",
    "Delayed Blast Fireball": "the item data stores the bead's size; the text's 20-foot-radius Sphere is used",
    "Teleport": "mishap damage, not a casting roll",
    "Wish": "stress damage, not a casting roll",
    "Tsunami": "later-round damage shrinks by 1d10 each round; the casting roll is kept",
    "Ice Knife": "missing from the item data; mechanics curated from the text",
    "Arcane Hand": "damage rolls from the text (two hand options)",
    "Divine Favor": "damage rolls from the text",
    "Faithful Hound": "damage rolls from the text",
    "Fire Shield": "damage rolls from the text (warm or chill shield)",
    "Magnificent Mansion": "an extradimensional dwelling, no area on the map",
}
