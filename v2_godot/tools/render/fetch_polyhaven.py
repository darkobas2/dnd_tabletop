"""Downloads the Poly Haven (CC0) models the map renderer dresses rooms with, as 1k glTF, into
BASE/_render_assets/polyhaven/<id>/ (git-ignored):  python3 fetch_polyhaven.py [id ...]"""
import json
import os
import sys
import urllib.request

MODELS = [
    "barrel_03", "wine_barrel_01", "wooden_barrels_01", "wooden_crate_01", "wooden_crate_02", "CheeseBox_01",
    "treasure_chest", "WoodenTable_01", "WoodenTable_02", "round_wooden_table_01", "small_wooden_table_01",
    "WoodenChair_01", "wooden_stool_01", "wooden_stool_02", "folding_wooden_stool", "GothicBed_01", "old_bed_frame",
    "wooden_bookshelf_worn", "GothicCabinet_01", "wooden_candlestick", "brass_candleholders", "Lantern_01",
    "wooden_lantern_01", "wooden_bucket_01", "wooden_bucket_02", "wicker_basket_01", "ceramic_pot",
    "antique_ceramic_vase_01", "brass_goblets", "wooden_bowl_01", "metal_jug", "wine_bottles_01", "kite_shield",
    "ornate_medieval_dagger", "ornate_medieval_mace", "ornate_war_hammer", "antique_estoc", "wooden_axe", "rock_07",
    "rock_09", "stone_01", "namaqualand_stones_01", "rock_moss_set_01", "boulder_01", "gothic_statue", "marble_bust_01",
    "stone_fire_pit", "tree_stump_01", "decorative_book_set_01", "dead_tree_trunk",
]
BASE = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
OUT = os.path.join(BASE, "_render_assets", "polyhaven")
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


if __name__ == "__main__":
    for mid in sys.argv[1:] or MODELS:
        try:
            print(mid, fetch(mid), flush=True)
        except Exception as e:  # one missing model never stops the rest
            print(mid, "FAILED", e, flush=True)
