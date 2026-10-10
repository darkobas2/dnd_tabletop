"""Builds res://data/rules/srd-5.2.1 and srd-5.1 from the pinned sources.

python3 tools/rules_import/import_rules.py --cache <folder outside the repo> [--keep-cache] [--pdf]
Development only: the app reads the generated JSON and never runs this.
"""

import argparse
import os
import shutil
import subprocess
import sys

import build_2014
import build_2024
import common as C
import curated_2014
import curated_2024
import curated_common as CC
import curated_monsters
import fetch
import monsters
import pins

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.normpath(os.path.join(HERE, "..", "..", "data", "rules"))

ATTRIBUTION = {rs: pin["attribution"] for rs, pin in pins.SRD_PDFS.items()}
CHANGES = ("The SRD material in this folder was reformatted into JSON and adapted: rules text was split into records, "
           "class tables were turned into numbers, and structured fields (spell areas, saving throws, dice, resources "
           "and level-up choices) were derived from the text or added by hand. Monster stat blocks were read from the "
           "SRD PDF and split into fields, with attack bonuses, damage, saving throws and areas derived from their text.")

SOURCES = {"srd-5.2.1": [pins.OPEN5E, pins.FOUNDRY], "srd-5.1": [pins.SRD_5E_API, pins.FOUNDRY]}
SOURCE_USE = {
    pins.OPEN5E["repo"]: "srd-2024 classes, class tables, features, spells, species, backgrounds and feats; its "
                         "creatures check the monster stat blocks read from the SRD PDF",
    pins.SRD_5E_API["repo"]: "2014 classes, levels, features, subclasses, spells, races, background and feat; its "
                             "monsters check the stat blocks read from the SRD PDF",
    pins.FOUNDRY["repo"]: "spell areas, saving throws, attack types and damage/healing dice (items marked CC-BY-4.0)",
}
NOTICE_EXTRA = {
    pins.OPEN5E["repo"]: "Open5e artwork is CC-BY-NC-4.0 and is not included.",
    pins.FOUNDRY["repo"]: "Foundry icons and other assets are not included.",
}


def ruleset_record(ruleset, data):
    is24 = ruleset == "srd-5.2.1"
    rules = {
        "half_caster_slots_at_level_1": is24,
        "half_caster_rounding": "up" if is24 else "down",
        "prepared_model": "table" if is24 else "known_or_formula",
        "subclass_level": 3 if is24 else None,
        "asi": "feat" if is24 else "asi",
        "feats": "core" if is24 else "optional",
        "epic_boon_level": curated_2024.EPIC_BOON_LEVEL if is24 else None,
        "origin_bonuses": "background" if is24 else "species",
        "long_rest_hit_dice": "all" if is24 else "half",
        "hit_die_heal_min": 1 if is24 else 0,
        "short_rest_min_hp": 1 if is24 else 0,
        "concentration_dc_min": 10,
        "concentration_dc_max": 30 if is24 else None,
        "spell_slots_per_turn": 1 if is24 else None,
        "bonus_action_spell_rule": not is24,
        "cantrip_scaling_levels": [5, 11, 17],
        "exhaustion": ({"model": "penalty", "max": 6, "d20_penalty": 2, "speed_penalty_ft": 5, "long_rest": 1} if is24 else
                       {"model": "levels", "max": 6, "long_rest": 1, "levels": curated_2014.EXHAUSTION_LEVELS}),
    }
    return {
        "format": "v2-rules/1", "id": ruleset, "edition": "2024" if is24 else "2014",
        "name": "SRD 5.2.1" if is24 else "SRD 5.1", "license": "CC-BY-4.0", "attribution": ATTRIBUTION[ruleset],
        "changes": CHANGES,
        "sources": [{"name": s["name"], "repo": s["repo"], "commit": s["commit"], "license": s["license"],
                     "used_for": SOURCE_USE[s["repo"]]} for s in SOURCES[ruleset]],
        "max_level": 20, "ability_max": 20, "abilities": C.ABILITIES,
        "skills": [{"id": sid, "name": name, "ability": ab} for sid, name, ab in C.SKILLS],
        "xp": CC.XP, "proficiency_bonus": CC.PROFICIENCY,
        "hit_die_fixed": {str(k): v for k, v in C.HIT_DIE_FIXED.items()},
        "multiclass": {"min_score": 13, "slots": CC.MULTICLASS_SLOTS,
                       "progressions": {"full": {"divisor": 1, "round": "down"},
                                        "half": {"divisor": 2, "round": "up" if is24 else "down"},
                                        "third": {"divisor": 3, "round": "down"},
                                        "artificer": {"divisor": 2, "round": "up"}}},
        "rules": rules,
        "files": {k: len(v) for k, v in data.items()},
    }


def attribution_md(ruleset):
    srcs = "\n".join(f"- {s['name']} ({s['url']}), {SOURCE_USE[s['repo']]}." for s in SOURCES[ruleset])
    pdf = pins.SRD_PDFS[ruleset]
    return (f"# Attribution\n\n{ATTRIBUTION[ruleset]}\n\n## Changes\n\n{CHANGES}\n\n## Data sources\n\n"
            f"The SRD text and numbers were taken from these datasets at pinned commits and checked against the official "
            f"SRD PDF tables:\n\n{srcs}\n\nThe monster stat blocks (monsters.json) were read from the official SRD PDF "
            f"({pdf['url']}, SHA-256 {pdf['sha256']}).\n\nThe datasets' licence notices are in THIRD_PARTY_NOTICES.\n")


def notices(ruleset, files):
    parts = []
    for s in SOURCES[ruleset]:
        with open(files[s["repo"]][s["license_file"]], encoding="utf-8") as f:
            text = f.read().strip()
        extra = NOTICE_EXTRA.get(s["repo"], "")
        parts.append(f"{s['name']} — {s['url']}\nUsed for: {SOURCE_USE[s['repo']]}.\n"
                     + (f"{extra}\n" if extra else "") + f"\n{text}\n")
    sep = "\n" + "=" * 78 + "\n\n"
    return sep.join(parts)


def write_ruleset(ruleset, data, files, out_root):
    out = os.path.join(out_root, ruleset)
    if os.path.isdir(out):
        shutil.rmtree(out)
    os.makedirs(out)
    for name, records in data.items():
        C.write_json(os.path.join(out, name + ".json"), records)
    C.write_json(os.path.join(out, "ruleset.json"), ruleset_record(ruleset, data))
    with open(os.path.join(out, "ATTRIBUTION.md"), "w", encoding="utf-8") as f:
        f.write(attribution_md(ruleset))
    with open(os.path.join(out, "THIRD_PARTY_NOTICES"), "w", encoding="utf-8") as f:
        f.write(notices(ruleset, files))
    return out


def write_top_attribution(out_root):
    parts = [f"## {name}\n\n{ATTRIBUTION[rs]}\n" for rs, name in (("srd-5.2.1", "SRD 5.2.1 (srd-5.2.1)"),
                                                                      ("srd-5.1", "SRD 5.1 (srd-5.1)"))]
    with open(os.path.join(out_root, "ATTRIBUTION.md"), "w", encoding="utf-8") as f:
        changes = CHANGES.replace("in this folder", "in the ruleset folders")
        f.write("# Attribution\n\n" + "\n".join(parts) + f"\n{changes} Each folder's ATTRIBUTION.md and "
                "THIRD_PARTY_NOTICES list the datasets used.\n")


def unreviewed(report, reviewed):
    out = []
    for line in report:
        name = line.split(":", 1)[0].replace("spell ", "", 1)
        if name not in reviewed:
            out.append(line)
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--cache", required=True, help="download folder outside the repository")
    ap.add_argument("--out", default=DATA, help="output folder (default: data/rules in the project)")
    ap.add_argument("--keep-cache", action="store_true", help="keep the downloads (default: deleted after the import)")
    ap.add_argument("--pdf", action="store_true", help="also verify reference/ against the official SRD PDFs")
    args = ap.parse_args(argv)
    cache = os.path.abspath(args.cache)
    if os.path.commonpath([cache, os.path.abspath(os.path.join(HERE, "..", ".."))]) == os.path.abspath(os.path.join(HERE, "..", "..")):
        sys.exit("--cache must be outside the project")
    files, foundry = fetch.fetch_all(cache)
    o5_dir = os.path.dirname(files[pins.OPEN5E["repo"]][pins.O5_2024 + "Spell.json"])
    db_dir = os.path.dirname(files[pins.SRD_5E_API["repo"]][pins.DB_2014 + "5e-SRD-Spells.json"])
    status = 0
    for ruleset, builder, reviewed, src in (("srd-5.2.1", build_2024, curated_2024.REVIEWED, o5_dir),
                                            ("srd-5.1", build_2014, curated_2014.REVIEWED, db_dir)):
        report = []
        data = builder.build(src, foundry, report)
        monster_report = []
        data["monsters"] = monsters.build(ruleset, src, fetch.fetch_pdf(cache, ruleset), monster_report)
        out = write_ruleset(ruleset, data, files, args.out)
        open_items = unreviewed(report, reviewed) + [
            line for line in monster_report
            if line.split(":", 1)[0][len("monster "):] not in curated_monsters.REVIEWED[ruleset]]
        print(f"{ruleset}: {', '.join(f'{len(v)} {k}' for k, v in data.items())} -> {out}", flush=True)
        for line in open_items:
            print(f"  REVIEW {line}", flush=True)
        if open_items:
            status = 1
    write_top_attribution(args.out)
    if args.pdf:
        import monsters_pdf
        import srd_pdf
        status |= srd_pdf.main(["--cache", cache, "--verify", "--keep"])
        status |= monsters_pdf.main(["--cache", cache, "--verify", "--keep"])
    for test in ("test_import.py", "test_monsters.py"):
        status |= subprocess.run([sys.executable, "-B", os.path.join(HERE, test), "--data", args.out]).returncode
    if not args.keep_cache:
        shutil.rmtree(cache, ignore_errors=True)
        print(f"removed {cache}")
    return status


if __name__ == "__main__":
    sys.exit(main())
