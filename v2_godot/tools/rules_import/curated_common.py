"""Tables both SRDs print identically (checked against the PDFs by the importer tests)."""

XP = [0, 300, 900, 2700, 6500, 14000, 23000, 34000, 48000, 64000, 85000, 100000, 120000, 140000, 165000,
      195000, 225000, 265000, 305000, 355000]
PROFICIENCY = [2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 6, 6]

# Multiclass Spellcaster table = the full-caster progression.
MULTICLASS_SLOTS = [
    [2, 0, 0, 0, 0, 0, 0, 0, 0], [3, 0, 0, 0, 0, 0, 0, 0, 0], [4, 2, 0, 0, 0, 0, 0, 0, 0], [4, 3, 0, 0, 0, 0, 0, 0, 0],
    [4, 3, 2, 0, 0, 0, 0, 0, 0], [4, 3, 3, 0, 0, 0, 0, 0, 0], [4, 3, 3, 1, 0, 0, 0, 0, 0], [4, 3, 3, 2, 0, 0, 0, 0, 0],
    [4, 3, 3, 3, 1, 0, 0, 0, 0], [4, 3, 3, 3, 2, 0, 0, 0, 0], [4, 3, 3, 3, 2, 1, 0, 0, 0], [4, 3, 3, 3, 2, 1, 0, 0, 0],
    [4, 3, 3, 3, 2, 1, 1, 0, 0], [4, 3, 3, 3, 2, 1, 1, 0, 0], [4, 3, 3, 3, 2, 1, 1, 1, 0], [4, 3, 3, 3, 2, 1, 1, 1, 0],
    [4, 3, 3, 3, 2, 1, 1, 1, 1], [4, 3, 3, 3, 3, 1, 1, 1, 1], [4, 3, 3, 3, 3, 2, 1, 1, 1], [4, 3, 3, 3, 3, 2, 2, 1, 1],
]

MULTICLASS_MIN = {
    "barbarian": {"STR": 13}, "bard": {"CHA": 13}, "cleric": {"WIS": 13}, "druid": {"WIS": 13},
    "fighter": {"STR": 13, "DEX": 13}, "monk": {"DEX": 13, "WIS": 13}, "paladin": {"STR": 13, "CHA": 13},
    "ranger": {"DEX": 13, "WIS": 13}, "rogue": {"DEX": 13}, "sorcerer": {"CHA": 13}, "warlock": {"CHA": 13},
    "wizard": {"INT": 13},
}
# Classes whose prerequisite is met by any one of the listed scores.
MULTICLASS_ANY = {"fighter"}

CLASS_ORDER = ["barbarian", "bard", "cleric", "druid", "fighter", "monk", "paladin", "ranger", "rogue", "sorcerer",
               "warlock", "wizard"]
