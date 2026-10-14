"""Downloads the Poly Haven (CC0) models the map renderer dresses rooms with, as 1k glTF, into
BASE/_render_assets/polyhaven/<id>/, and its floor textures into polyhaven_tex/ (git-ignored):
  python3 fetch_polyhaven.py [id ...]"""
import json
import os
import sys
import urllib.request

MODELS = [
    "wine_barrel_01", "wooden_crate_01", "wooden_crate_02", "treasure_chest", "WoodenTable_01", "small_wooden_table_01",
    "WoodenChair_01", "wooden_stool_01", "wooden_stool_02", "folding_wooden_stool", "GothicBed_01", "old_bed_frame",
    "wooden_bookshelf_worn", "GothicCabinet_01", "wooden_candlestick", "wooden_bucket_01", "wooden_bucket_02",
    "wicker_basket_01", "ceramic_pot", "brass_goblets", "wooden_bowl_01", "kite_shield", "ornate_medieval_dagger",
    "ornate_medieval_mace", "ornate_war_hammer", "antique_estoc", "wooden_axe", "rock_07", "rock_09", "stone_01",
    "boulder_01", "stone_fire_pit", "tree_stump_01", "dead_tree_trunk",
]
# floor textures (2k): <id>_diff / _nor_gl / _rough.jpg in polyhaven_tex/
TEXTURES = ["medieval_blocks_05", "pavement_01", "cobblestone_floor_001"]
BASE = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
OUT = os.path.join(BASE, "_render_assets", "polyhaven")
TEX_OUT = os.path.join(BASE, "_render_assets", "polyhaven_tex")
UA = {"User-Agent": "dnd-tabletop-map-renderer"}


def get(url):
    return urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60).read()


def fetch(mid):
    dest = os.path.join(OUT, mid)
    files = json.loads(get("https://api.polyhaven.com/files/" + mid))
    g = files["gltf"]["1k"]["gltf"]
    main = os.path.join(dest, mid + ".gltf")
    if os.path.exists(main):
        return "have"
    os.makedirs(dest, exist_ok=True)
    for rel, info in g.get("include", {}).items():
        path = os.path.join(dest, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(get(info["url"]))
    with open(main, "wb") as f:
        f.write(get(g["url"]))
    return "ok"


def fetch_texture(tid):
    files = json.loads(get("https://api.polyhaven.com/files/" + tid))
    os.makedirs(TEX_OUT, exist_ok=True)
    got = "have"
    for key, suffix in (("Diffuse", "_diff.jpg"), ("nor_gl", "_nor_gl.jpg"), ("Rough", "_rough.jpg")):
        path = os.path.join(TEX_OUT, tid + suffix)
        if not os.path.exists(path):
            with open(path, "wb") as f:
                f.write(get(files[key]["2k"]["jpg"]["url"]))
            got = "ok"
    return got


if __name__ == "__main__":
    for mid in sys.argv[1:] or MODELS + TEXTURES:
        try:
            print(mid, (fetch_texture if mid in TEXTURES else fetch)(mid), flush=True)
        except Exception as e:  # one missing model never stops the rest
            print(mid, "FAILED", e, flush=True)
