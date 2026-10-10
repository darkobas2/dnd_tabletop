"""Runs V1's own config code on a sandbox, without Qt, taken from V1's source: the encounter loader (main.py), the
viewer's wall loader and its read-modify-write save (viewer/viewer_2d.py), and the launcher's rewrite of a folder
config (launcher.py _auto_save_config, run on every launch).

usage: python3 -B v1_config_probe.py <v1 root> <map folder> [<walls json to save>]
       python3 -B v1_config_probe.py <v1 root> --launcher <base> <folder name> <map file>
       python3 -B v1_config_probe.py <v1 root> --sheet-dialog <map folder> <creature id> <edits json | @file>
       python3 -B v1_config_probe.py <v1 root> --v1-tables
prints {"creatures": n, "effects": n, "walls": [[gx, gy], ...], "keys": [...], "sheets": {id: character_sheet},
"effect_dicts": [MapEffect.to_dict()]} as V1
reads the map folder (after the save, if any; for --launcher the folder V1 rewrote; for --sheet-dialog after V1's
character sheet dialog saved the creature with the edits typed in). --v1-tables prints V1's race, class and skill names
and its sheet keys.
"""
import ast
import json
import os
import sys
import types

sys.dont_write_bytecode = True  # never leave __pycache__ in V1's tree


def v1_method(path, cls, name, env):
    tree = ast.parse(open(path, encoding="utf-8").read(), path)
    for node in tree.body:
        if isinstance(node, ast.ClassDef) and node.name == cls:
            for item in node.body:
                if isinstance(item, ast.FunctionDef) and item.name == name:
                    ns = dict(env)
                    exec(compile(ast.Module(body=[item], type_ignores=[]), path, "exec"), ns)
                    return ns[name]
    raise SystemExit("%s.%s not found in %s" % (cls, name, path))


class _Widget:
    """A spin box / combo box stand-in."""

    def __init__(self, value):
        self._value = value

    def value(self):
        return self._value

    def currentText(self):
        return self._value


class _Row:
    def __init__(self, cfg):
        self._cfg = cfg

    def get_config(self):
        return dict(self._cfg)


class _Check:
    def __init__(self, on):
        self._on = on

    def isChecked(self):
        return self._on


class _Text:
    def __init__(self, text):
        self._text = text

    def text(self):
        return self._text

    def toPlainText(self):
        return self._text


def _spin(value, lo, hi):
    return _Widget(max(lo, min(hi, int(value))))


def _combo(value, items):
    """A non-editable QComboBox keeps its first item when setCurrentText() names none of its items."""
    items = sorted(items)
    return _Widget(value if value in items else items[0])


def sheet_dialog(root, encounter, creature_id, edits):
    """V1's character sheet dialog (ui/widgets/character_sheet.py) on one creature: the widgets hold what its __init__
    shows, [edits] are typed in, then its own get_updated_creature() rebuilds the sheet."""
    from core.character import ABILITIES, CLASSES, RACES, SKILLS, get_save_proficiencies, new_character_sheet
    rebuild = v1_method(os.path.join(root, "ui", "widgets", "character_sheet.py"), "CharacterSheetDialog",
                        "get_updated_creature", {"ABILITIES": ABILITIES})
    creature = next(c for c in encounter.creatures if c.id == creature_id)
    sheet = dict(creature.character_sheet or new_character_sheet())
    sheet.update({k: v for k, v in edits.items() if k in new_character_sheet()})
    fields = {"name": creature.name, "hp": creature.hp, "hp_max": creature.hp_max, "ac": creature.ac,
              "speed": creature.speed, "initiative_modifier": creature.initiative_modifier}
    fields.update({k: v for k, v in edits.items() if k in fields})
    scores = sheet.get("ability_scores", {})
    saves = sheet.get("save_proficiencies", []) or get_save_proficiencies(sheet.get("character_class", ""))
    skills = sheet.get("skill_proficiencies", [])
    used = sheet.get("spell_slots_used", [0] * 9)
    dlg = types.SimpleNamespace(
        creature=creature, name_edit=_Text(fields["name"]), hp_spin=_spin(fields["hp"], 1, 9999),
        hp_max_spin=_spin(fields["hp_max"], 1, 9999), ac_spin=_spin(fields["ac"], 0, 30),
        speed_spin=_spin(fields["speed"], 0, 120), init_mod_spin=_spin(fields["initiative_modifier"], -10, 20),
        race_combo=_combo(sheet.get("race", "Human"), RACES), class_combo=_combo(sheet.get("character_class", "Fighter"), CLASSES),
        level_spin=_spin(sheet.get("level", 1), 1, 20),
        ability_spins={ab: _spin(scores.get(ab, 10), 1, 30) for ab in ABILITIES},
        skill_checks={skill: _Check(skill in skills) for skill, _ in sorted(SKILLS.items())},
        save_checks={ab: _Check(ab in saves) for ab in ABILITIES},
        slot_used_spins=[_spin(used[i] if i < len(used) else 0, 0, 20) for i in range(9)],
        hit_dice_used_spin=_spin(sheet.get("hit_dice_used", 0), 0, 20), features_edit=_Text(sheet.get("features", "")),
        equipment_edit=_Text(sheet.get("equipment", "")), backstory_edit=_Text(sheet.get("backstory", "")))
    rebuild(dlg)


def v1_tables():
    from core.character import CLASSES, RACES, SKILLS, new_character_sheet
    return {"races": list(RACES), "classes": list(CLASSES), "skills": sorted(SKILLS), "sheet_keys": list(new_character_sheet())}


def launcher_rewrite(root, env, base, folder_name, map_name):
    """V1's launcher with [map_name] of [folder_name] selected and the folder's saved rows: its config rewrite."""
    from scanner import DNDScanner, TokenData
    auto_save = v1_method(os.path.join(root, "launcher.py"), "LauncherWindow", "_auto_save_config", env)
    scanner = DNDScanner(base)
    scanner.scan_all()
    folder = scanner.folders[folder_name]
    selected = next(m for m in folder.maps if m.name == map_name)
    saved = {}
    try:
        with open(os.path.join(folder.path, "config.json"), encoding="utf-8") as f:
            saved = json.load(f)
    except (OSError, ValueError):
        pass
    launcher = types.SimpleNamespace(
        _updating=False, scanner=scanner, folder_combo=_Widget(folder_name), map_list=_Widget(map_name),
        width_spin=_Widget(selected.width_squares), height_spin=_Widget(selected.height_squares),
        grid_scale_slider=_Widget(int(round(selected.scale * 100))),
        token_rows={TokenData(path=k, name=k): _Row(v) for k, v in saved.get("tokens", {}).items()},
        player_rows={TokenData(path=k, name=k): _Row(v) for k, v in saved.get("player_sprites", {}).items()})
    auto_save(launcher)
    return folder.path


def main():
    root = os.path.abspath(sys.argv[1])
    sys.path.insert(0, root)
    from core.game_state import EncounterState

    env = {"os": os, "json": json, "EncounterState": EncounterState}
    load_encounter = v1_method(os.path.join(root, "main.py"), "DNDApp", "_load_encounter", env)
    viewer = os.path.join(root, "viewer", "viewer_2d.py")
    load_walls = v1_method(viewer, "_MapGraphicsView", "_load_walls", env)
    save = v1_method(viewer, "MapViewer", "_save_creatures", env)

    if sys.argv[2] == "--v1-tables":
        print(json.dumps(v1_tables()))
        return
    if sys.argv[2] == "--launcher":
        folder = launcher_rewrite(root, env, os.path.abspath(sys.argv[3]), sys.argv[4], sys.argv[5])
    elif sys.argv[2] == "--sheet-dialog":
        folder = os.path.abspath(sys.argv[3])
    else:
        folder = os.path.abspath(sys.argv[2])
    encounter = load_encounter(None, folder)
    if sys.argv[2] == "--sheet-dialog":
        edits = sys.argv[5]
        if edits.startswith("@"):  # a file: Godot's OS.execute drops the double quotes of an argument
            with open(edits[1:], encoding="utf-8") as f:
                edits = f.read()
        sheet_dialog(root, encounter, sys.argv[4], json.loads(edits))
        with open(os.path.join(folder, "config.json"), encoding="utf-8") as f:
            walls = json.load(f).get("walls", [])
        save(types.SimpleNamespace(folder_path=folder, encounter=encounter, _pending_walls=walls))
        encounter = load_encounter(None, folder)
    elif sys.argv[2] != "--launcher" and len(sys.argv) > 3:
        viewer_self = types.SimpleNamespace(folder_path=folder, encounter=encounter,
                                            _pending_walls=json.loads(sys.argv[3]))
        save(viewer_self)
        encounter = load_encounter(None, folder)
    view = types.SimpleNamespace(parent_viewer=types.SimpleNamespace(folder_path=folder), walls=set())
    load_walls(view)
    with open(os.path.join(folder, "config.json"), encoding="utf-8") as f:
        keys = list(json.load(f).keys())
    print(json.dumps({"creatures": len(encounter.creatures), "effects": len(encounter.effects),
                      "walls": sorted([list(w) for w in view.walls]), "keys": keys,
                      "sheets": {c.id: c.character_sheet for c in encounter.creatures},
                      "effect_dicts": [e.to_dict() for e in encounter.effects]}))


if __name__ == "__main__":
    main()
