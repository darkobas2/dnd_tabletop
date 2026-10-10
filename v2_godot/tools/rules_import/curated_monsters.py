"""Hand-decided facts of the monster import."""

# SRD stat block name -> the dataset's record (5e-database renames two and splits shapechangers into one record per
# form; the first form carries the numbers every form shares).
DATASET_NAMES = {
    "srd-5.1": {
        "Elf, Drow": "Drow", "Gnome, Deep (Svirfneblin)": "Deep Gnome (Svirfneblin)",
        "Vampire": "Vampire, Vampire Form", "Werebear": "Werebear, Human Form", "Wereboar": "Wereboar, Human Form",
        "Wererat": "Wererat, Human Form", "Weretiger": "Weretiger, Human Form", "Werewolf": "Werewolf, Human Form",
    },
}

# Dataset records that are no stat block of the SRD: the other forms of a shapechanger and variants the SRD only
# describes in a sidebar.
NOT_STAT_BLOCKS = {
    "srd-5.1": {
        "Vampire, Bat Form", "Vampire, Mist Form", "Werebear, Bear Form", "Werebear, Hybrid Form", "Wereboar, Boar Form",
        "Wereboar, Hybrid Form", "Wererat, Hybrid Form", "Wererat, Rat Form", "Weretiger, Hybrid Form",
        "Weretiger, Tiger Form", "Werewolf, Hybrid Form", "Werewolf, Wolf Form", "Giant Rat (Diseased)",
        "Swarm of Beetles", "Swarm of Centipedes", "Swarm of Spiders", "Swarm of Wasps",
    },
}

# (ruleset, stat block, ability or "xp") -> (what the PDF prints, the value shipped): slips of the SRD PDF that its own
# tables contradict (the save's MOD column, the XP of the challenge rating).
PDF_ERRATA = {
    ("srd-5.2.1", "Young White Dragon", "INT"): (2, -2),
    ("srd-5.2.1", "Archmage", "xp"): (8000, 8400),
}

# Where the dataset differs from the SRD PDF, checked by hand; the import ships the PDF's values and text.
REVIEWED = {
    "srd-5.2.1": {
        "Awakened Tree": "Slam: Open5e 13 (2d8 + 4), the SRD 14 (3d6 + 4)",
        "Axe Beak": "Beak: Open5e 5 (1d6 + 2), the SRD 6 (1d8 + 2)",
        "Bandit Captain": "Parry: Open5e keeps the 2014 wording",
        "Black Pudding": "Open5e lists Parry for its reaction Split",
        "Erinyes": "Open5e drops \"(Requires Magic Rope)\" from the action's name",
        "Priest": "Spellcasting: Open5e leaves out the save DC",
        "Mastiff": "the SRD gives a Wisdom save of +3",
        "Octopus": "Open5e's Constitution and Charisma are broken",
        "Panther": "the SRD gives Stealth +7",
        "Swarm of Rats": "the SRD gives a Dexterity save of +2",
    },
    "srd-5.1": {
        "Flying Sword": "5e-database names Deafened as Blinded", "Rug of Smothering": "5e-database names Deafened as Blinded",
        "Shrieker": "5e-database names Deafened as Blinded", "Violet Fungus": "5e-database names Deafened as Blinded",
        "Black Pudding": "5e-database names Deafened as Blinded", "Ochre Jelly": "5e-database names Deafened as Blinded",
        "Shambling Mound": "5e-database names Deafened as Blinded",
        "Azer": "AC 17 (natural armor, shield)", "Basilisk": "AC 15 (natural armor)", "Lizardfolk": "AC 15",
        "Dretch": "CR 1/4 is 50 XP", "Brass Dragon Wyrmling": "CR 1 is 200 XP", "Riding Horse": "CR 1/4 is 50 XP",
        "Gnome, Deep (Svirfneblin)": "CR 1/2 is 100 XP",
        "Hezrou": "the SRD calls the attack Claw", "Quasit": "the SRD calls the attack Claws",
        "Ghast": "the SRD calls the trait Turning Defiance", "Assassin": "the SRD names the trait Sneak Attack",
        "Night Hag": "Night Hag Items is a sidebar of the SRD, not a trait",
        "Ice Devil": "the SRD adds cold to the damage immunities",
        "Adult Brass Dragon": "the SRD gives burrow 30 ft.",
        "Adult Bronze Dragon": "5e-database leaves out Change Shape",
        "Adult Gold Dragon": "5e-database leaves out Change Shape",
        "Adult Silver Dragon": "5e-database leaves out Change Shape; the CC SRD prints Wing Attack's DC as 21",
        "Half-Red Dragon Veteran": "5e-database leaves out the skills", "Black Bear": "5e-database leaves out the skills",
        "Swarm of Ravens": "5e-database leaves out the skills", "Spy": "5e-database leaves out Sleight of Hand",
        "Kraken": "the CC SRD prints +17 to hit", "Gynosphinx": "the CC SRD prints Claw at +8 to hit",
        "Shadow": "the CC SRD drops the sentence about Stealth +6",
        "Blink Dog": "the SRD gives passive Perception 13", "Spider": "the SRD gives passive Perception 10",
        "Crocodile": "the SRD gives swim 30 ft.", "Giant Wasp": "the SRD gives no swim speed",
        "Hunter Shark": "the SRD gives blindsight, not darkvision", "Cult Fanatic": "HP 33 (6d8 + 6)",
        "Werebear": "5e-database splits the stat block into one record per form",
        "Wereboar": "5e-database splits the stat block into one record per form",
        "Wererat": "5e-database splits the stat block into one record per form",
        "Weretiger": "5e-database splits the stat block into one record per form",
        "Werewolf": "5e-database splits the stat block into one record per form",
    },
}
