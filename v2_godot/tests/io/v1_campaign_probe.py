"""Runs V1's own scanner (scanner.py) and encounter loader (main.py) on a sandbox base, read-only, the way V1's launcher
lists folders and opens a map: what V1 sees of campaigns/.

usage: python3 -B v1_campaign_probe.py <v1 root> <base> [<encounter folder> ...]
prints {"folders": {name: {"maps": [{name, path, w, h, scale, scan_data_keys}], "tokens": [names]}},
        "encounters": {folder: {"creatures": [{name, is_player, is_visible, position, token}], "effects": n}}}
"""
import ast
import json
import os
import sys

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


def main():
    root = os.path.abspath(sys.argv[1])
    base = os.path.abspath(sys.argv[2])
    sys.path.insert(0, root)
    from core.game_state import EncounterState
    from scanner import DNDScanner

    scanner = DNDScanner(base)
    scanner.scan_all()
    folders = {}
    for name, folder in scanner.folders.items():
        folders[name] = {
            "maps": [{"name": m.name, "path": os.path.relpath(m.path, base), "w": m.width_squares, "h": m.height_squares,
                      "scale": m.scale, "scan_data_keys": sorted((m.scan_data or {}).keys())} for m in folder.maps],
            "tokens": sorted(t.name for t in folder.tokens),
        }
    load_encounter = v1_method(os.path.join(root, "main.py"), "DNDApp", "_load_encounter",
                               {"os": os, "json": json, "EncounterState": EncounterState})
    encounters = {}
    for enc_dir in sys.argv[3:]:
        enc = load_encounter(None, os.path.abspath(enc_dir))
        encounters[enc_dir] = {
            "creatures": [{"name": c.name, "is_player": c.is_player, "is_visible": c.is_visible,
                           "position": list(c.position), "token": os.path.basename(c.token_path)} for c in enc.creatures],
            "effects": len(enc.effects),
        }
    print(json.dumps({"folders": folders, "encounters": encounters}))


if __name__ == "__main__":
    main()
