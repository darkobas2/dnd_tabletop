"""Renders a level exported by export_level.gd as a top-down battle map (Blender bpy, Cycles).

  python render_level.py level.json out.png [--px=100] [--samples=64] [--frames=N --fps=12]

With --frames, renders N frames of flickering torches into <out stem>_%03d.png (a loop for ffmpeg).
Godot space (x right, y up, z down the map) maps to Blender (x, -z, y): the map's top edge is +Y.
"""
import json
import math
import os
import random
import sys

import numpy as np
import bpy
import bmesh  # only importable once bpy is loaded
from mathutils import Matrix, Vector

C = Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))
WALL_H = 1.0
TORCH_COLOR = (1.0, 0.68, 0.42)
TORCH_W = 150
FLAME = None
FLOOR_TINT = {"dirt": (0.5, 0.47, 0.45)}
FLOOR_SCALE = {"stone": 0.3, "wood": 0.4, "dirt": 0.4}


def args():
    a = {"px": 100, "samples": 64, "frames": 0, "fps": 12}
    pos = []
    for s in sys.argv[1:]:
        if s.startswith("--"):
            k, _, v = s[2:].partition("=")
            a[k] = int(v) if v.isdigit() else v
        else:
            pos.append(s)
    a["json"], a["out"] = pos[0], pos[1]
    return a


def godot_xf(f):
    m = Matrix.Identity(4)
    for col in range(3):
        for row in range(3):
            m[row][col] = f[col * 3 + row]
    m[0][3], m[1][3], m[2][3] = f[9], f[10], f[11]
    return C @ m @ C.inverted()


def image(path):
    return bpy.data.images.load(path, check_existing=True)


def pbr(name, prefix, scale=0.5, tint=None, bump=1.0, grime=False, under=None):
    """A Poly Haven material on world-space UVs ([scale] repeats per cell)."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    coord = nt.nodes.new("ShaderNodeTexCoord")
    mapping = nt.nodes.new("ShaderNodeMapping")
    mapping.inputs["Scale"].default_value = (scale, scale, scale)
    nt.links.new(coord.outputs["Object"], mapping.inputs["Vector"])

    def tex(suffix, colour):
        t = nt.nodes.new("ShaderNodeTexImage")
        t.image = image(prefix + suffix)
        if not colour:
            t.image.colorspace_settings.name = "Non-Color"
        t.projection = "BOX"
        t.projection_blend = 0.2
        nt.links.new(mapping.outputs["Vector"], t.inputs["Vector"])
        return t

    diff = tex("_diff.jpg", True)
    if grime:
        g = nt.nodes.new("ShaderNodeTexNoise")
        g.inputs["Scale"].default_value = 0.35
        g.inputs["Detail"].default_value = 4.0
        nt.links.new(coord.outputs["Object"], g.inputs["Vector"])
        ramp = nt.nodes.new("ShaderNodeValToRGB")
        ramp.color_ramp.elements[0].position = 0.35
        ramp.color_ramp.elements[0].color = (0.45, 0.42, 0.38, 1)
        ramp.color_ramp.elements[1].position = 0.65
        ramp.color_ramp.elements[1].color = (1, 1, 1, 1)
        nt.links.new(g.outputs["Fac"], ramp.inputs["Fac"])
        gm = nt.nodes.new("ShaderNodeMixRGB")
        gm.blend_type = "MULTIPLY"
        gm.inputs["Fac"].default_value = 1.0
        nt.links.new(diff.outputs["Color"], gm.inputs["Color1"])
        nt.links.new(ramp.outputs["Color"], gm.inputs["Color2"])
        diff = gm
    col = diff.outputs["Color"]
    if tint:
        mix = nt.nodes.new("ShaderNodeMixRGB")
        mix.blend_type = "MULTIPLY"
        mix.inputs["Fac"].default_value = 1.0
        mix.inputs["Color2"].default_value = (*tint, 1)
        nt.links.new(col, mix.inputs["Color1"])
        col = mix.outputs["Color"]
    if under:
        # broken paving: earth showing through in patches, damp moss in others
        earth = nt.nodes.new("ShaderNodeTexImage")
        earth.image = image(under + "_diff.jpg")
        earth.projection = "BOX"
        nt.links.new(mapping.outputs["Vector"], earth.inputs["Vector"])
        dark = nt.nodes.new("ShaderNodeMixRGB")
        dark.blend_type = "MULTIPLY"
        dark.inputs["Fac"].default_value = 1.0
        dark.inputs["Color2"].default_value = (0.24, 0.23, 0.22, 1)
        nt.links.new(earth.outputs["Color"], dark.inputs["Color1"])

        def patches(scale, lo, hi, w):
            n = nt.nodes.new("ShaderNodeTexNoise")
            n.noise_dimensions = "4D"
            n.inputs["Scale"].default_value = scale
            n.inputs["Detail"].default_value = 10.0
            n.inputs["Roughness"].default_value = 0.7
            next(i for i in n.inputs if i.name == "W").default_value = w
            nt.links.new(coord.outputs["Object"], n.inputs["Vector"])
            r = nt.nodes.new("ShaderNodeMapRange")
            r.inputs["From Min"].default_value = lo
            r.inputs["From Max"].default_value = hi
            nt.links.new(n.outputs["Fac"], r.inputs["Value"])
            return r.outputs["Result"]

        m1 = nt.nodes.new("ShaderNodeMixRGB")
        nt.links.new(patches(0.6, 0.52, 0.6, 1.0), m1.inputs["Fac"])
        nt.links.new(col, m1.inputs["Color1"])
        nt.links.new(dark.outputs["Color"], m1.inputs["Color2"])
        moss = nt.nodes.new("ShaderNodeMixRGB")
        moss.blend_type = "MULTIPLY"
        moss.inputs["Color2"].default_value = (0.45, 0.6, 0.35, 1)
        nt.links.new(patches(0.9, 0.58, 0.68, 7.0), moss.inputs["Fac"])
        nt.links.new(m1.outputs["Color"], moss.inputs["Color1"])
        col = moss.outputs["Color"]
    nt.links.new(col, bsdf.inputs["Base Color"])
    rough = tex("_rough.jpg", False)
    nt.links.new(rough.outputs["Color"], bsdf.inputs["Roughness"])
    nor = tex("_nor_gl.jpg", False)
    nmap = nt.nodes.new("ShaderNodeNormalMap")
    nmap.inputs["Strength"].default_value = bump
    nt.links.new(nor.outputs["Color"], nmap.inputs["Color"])
    nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])
    return mat


def water():
    mat = bpy.data.materials.new("water")
    mat.use_nodes = True
    nt = mat.node_tree
    b = nt.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (0.02, 0.07, 0.08, 1)
    b.inputs["Roughness"].default_value = 0.08
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = 4.0
    noise.inputs["Detail"].default_value = 6.0
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.25
    nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], b.inputs["Normal"])
    return mat


def flat(name, rgba, rough=0.9, emit=None):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    b = mat.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = rgba
    b.inputs["Roughness"].default_value = rough
    if rgba[3] < 1.0:
        b.inputs["Alpha"].default_value = rgba[3]
    if emit:
        b.inputs["Emission Color"].default_value = (*emit[0], 1)
        b.inputs["Emission Strength"].default_value = emit[1]
    return mat


def rock(name, base=(0.03, 0.03, 0.032)):
    """Dark rough rock for the solid wall tops: noise-bumped, light catching on the bevelled edges."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    b = nt.nodes["Principled BSDF"]
    coord = nt.nodes.new("ShaderNodeTexCoord")
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = 3.0
    noise.inputs["Detail"].default_value = 12.0
    noise.inputs["Roughness"].default_value = 0.65
    vor = nt.nodes.new("ShaderNodeTexVoronoi")
    vor.inputs["Scale"].default_value = 2.5
    nt.links.new(coord.outputs["Object"], noise.inputs["Vector"])
    nt.links.new(coord.outputs["Object"], vor.inputs["Vector"])
    add = nt.nodes.new("ShaderNodeMath")
    add.operation = "ADD"
    nt.links.new(noise.outputs["Fac"], add.inputs[0])
    nt.links.new(vor.outputs["Distance"], add.inputs[1])
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.6
    bump.inputs["Distance"].default_value = 0.08
    nt.links.new(add.outputs["Value"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], b.inputs["Normal"])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].color = (*[c * 0.6 for c in base], 1)
    ramp.color_ramp.elements[1].color = (*[c * 2.2 for c in base], 1)
    nt.links.new(noise.outputs["Fac"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], b.inputs["Base Color"])
    b.inputs["Roughness"].default_value = 0.95
    return mat


def bevelled(ob, width=0.07):
    """Welds the per-cell faces into one solid and bevels its edges."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    bmesh.ops.dissolve_limit(bm, angle_limit=0.01, verts=bm.verts, edges=bm.edges)
    bm.to_mesh(ob.data)
    bm.free()
    mod = ob.modifiers.new("bevel", "BEVEL")
    mod.width = width
    mod.segments = 3
    mod.limit_method = "ANGLE"


def mesh_object(name, verts, faces, mat):
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.update()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    ob.data.materials.append(mat)
    return ob


def quads(cells, z):
    verts, faces = [], []
    for x, y in cells:
        i = len(verts)
        verts += [(x, -y, z), (x + 1, -y, z), (x + 1, -y - 1, z), (x, -y - 1, z)]
        faces.append((i, i + 3, i + 2, i + 1))
    return verts, faces


def blocks(cells, h, cols, rows):
    """Solid wall cells: tops and the sides facing open cells or the map edge."""
    solid = set(map(tuple, cells))
    verts, faces = [], []

    def face(pts):
        i = len(verts)
        verts.extend(pts)
        faces.append(tuple(range(i, i + 4)))

    for x, y in solid:
        x0, x1, y0, y1 = x, x + 1, -y, -y - 1
        face([(x0, y0, h), (x0, y1, h), (x1, y1, h), (x1, y0, h)])
        if (x, y - 1) not in solid:
            face([(x0, y0, 0), (x0, y0, h), (x1, y0, h), (x1, y0, 0)])
        if (x, y + 1) not in solid:
            face([(x1, y1, 0), (x1, y1, h), (x0, y1, h), (x0, y1, 0)])
        if (x - 1, y) not in solid:
            face([(x0, y1, 0), (x0, y1, h), (x0, y0, h), (x0, y0, 0)])
        if (x + 1, y) not in solid:
            face([(x1, y0, 0), (x1, y0, h), (x1, y1, h), (x1, y1, 0)])
    return verts, faces


def rims(cells, h, width, cols, rows, res=10, seed=1):
    """A masonry band along the walls where they meet open floor (a little above the rock), as one welded solid:
    the wall cells' sub-squares ([res] per cell) within [width] of an open cell."""
    solid = set(map(tuple, cells))
    n = max(1, round(width * res))
    band = set()
    ragged = smooth_noise(np.random.default_rng(seed), rows * res, cols * res, res * 0.4)
    for x, y in solid:
        near = [(x + dx, y + dy) for dx in (-1, 0, 1) for dy in (-1, 0, 1)
                if (dx or dy) and 0 <= x + dx < cols and 0 <= y + dy < rows and (x + dx, y + dy) not in solid]
        if not near:
            continue
        for i in range(res):
            for j in range(res):
                for ox, oy in near:
                    # distance in sub-squares from this sub-square to the open cell (Chebyshev, 0 = touching)
                    gx = (ox - x) * res
                    gy = (oy - y) * res
                    dx = max(gx - i - 1, i - (gx + res), -1) + 1
                    dy = max(gy - j - 1, j - (gy + res), -1) + 1
                    if max(dx, dy) < n + (ragged[y * res + j, x * res + i] - 0.5) * res * 0.25:
                        band.add((x * res + i, y * res + j))
                        break
    verts, faces = [], []
    index = {}

    def v(p):
        if p not in index:
            index[p] = len(verts)
            verts.append(p)
        return index[p]

    k = 1.0 / res
    for gx, gy in band:
        x0, x1, y0, y1 = gx * k, (gx + 1) * k, -gy * k, -(gy + 1) * k
        faces.append((v((x0, y0, h)), v((x0, y1, h)), v((x1, y1, h)), v((x1, y0, h))))
        if (gx, gy - 1) not in band:
            faces.append((v((x0, y0, 0)), v((x0, y0, h)), v((x1, y0, h)), v((x1, y0, 0))))
        if (gx, gy + 1) not in band:
            faces.append((v((x1, y1, 0)), v((x1, y1, h)), v((x0, y1, h)), v((x0, y1, 0))))
        if (gx - 1, gy) not in band:
            faces.append((v((x0, y1, 0)), v((x0, y1, h)), v((x0, y0, h)), v((x0, y0, 0))))
        if (gx + 1, gy) not in band:
            faces.append((v((x1, y0, 0)), v((x1, y0, h)), v((x1, y1, h)), v((x1, y1, 0))))
    return verts, faces


def door(x, z, yaw, mat, frame):
    """A plank door standing in the doorway, framed by two stone posts."""
    ob = add_box("door", (0.9, 0.3, 0.9), mat)
    ob.location = (x, -z, 0.45)
    ob.rotation_euler = (0, 0, math.radians(yaw))
    for side in (-1, 1):
        post = add_box("door_post", (0.12, 0.4, 1.06), frame)
        a = math.radians(yaw)
        post.location = (x + side * 0.52 * math.cos(a), -z + side * 0.52 * math.sin(a), 0.53)
        post.rotation_euler = (0, 0, a)


def add_box(name, size, mat):
    bpy.ops.mesh.primitive_cube_add(size=1)
    ob = bpy.context.active_object
    ob.name = name
    ob.scale = size
    ob.data.materials.append(mat)
    bev = ob.modifiers.new("bevel", "BEVEL")
    bev.width = 0.015
    bev.segments = 2
    return ob


TEXTURED = {}


def textured(m, wood, stone):
    """A flat-coloured kit material as wood grain or stone, keeping its colour."""
    if m.name in TEXTURED:
        return TEXTURED[m.name]
    b = m.node_tree.nodes.get("Principled BSDF") if m.use_nodes else None
    if b is None or b.inputs["Base Color"].is_linked:
        TEXTURED[m.name] = m
        return m
    c = b.inputs["Base Color"].default_value
    r, g, bl = c[0], c[1], c[2]
    mx, mn = max(r, g, bl), min(r, g, bl)
    sat = (mx - mn) / mx if mx > 0 else 0
    warm = r >= g >= bl and sat > 0.15
    if mx < 0.02 or (sat > 0.35 and not warm and mx > 0.5):
        TEXTURED[m.name] = m  # metal, cloth, gems: keep
        return m
    prefix = wood if warm else stone
    tint = tuple(0.7 * (0.5 + 0.5 * v / max(mx, 0.01)) for v in (r, g, bl)) if warm else (0.75, 0.75, 0.78)
    out = pbr(m.name + "_tex", prefix, 3.0, tint, 0.8)
    TEXTURED[m.name] = out
    return out


def smooth_noise(rng, H, W, step):
    """Value noise: random values every [step] samples, bilinear between them."""
    gh, gw = int(H / step) + 2, int(W / step) + 2
    g = rng.random((gh, gw))
    y = np.arange(H) / step
    x = np.arange(W) / step
    y0, x0 = np.floor(y).astype(int), np.floor(x).astype(int)
    fy, fx = (y - y0)[:, None], (x - x0)[None, :]
    fy, fx = fy * fy * (3 - 2 * fy), fx * fx * (3 - 2 * fx)
    a = g[y0][:, x0]
    b = g[y0][:, x0 + 1]
    c = g[y0 + 1][:, x0]
    d = g[y0 + 1][:, x0 + 1]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy


def soft_mask(cells, cols, rows, seed, res=10):
    """The cells' mask blurred and roughened: 0..1 per sample ([res] per cell), edges wandering inside their cells."""
    m = np.zeros((rows * res, cols * res), dtype=np.float32)
    for x, y in cells:
        m[y * res:(y + 1) * res, x * res:(x + 1) * res] = 1.0
    pad = res
    m = np.pad(m, pad, mode="edge")
    for _ in range(3):  # box blur, ~a third of a cell
        k = res // 2
        c = np.cumsum(np.pad(m, ((0, 0), (k + 1, k)), mode="edge"), axis=1)
        m = (c[:, 2 * k + 1:] - c[:, :-2 * k - 1]) / (2 * k + 1)
        c = np.cumsum(np.pad(m, ((k + 1, k), (0, 0)), mode="edge"), axis=0)
        m = (c[2 * k + 1:, :] - c[:-2 * k - 1, :]) / (2 * k + 1)
    m = m[pad:-pad, pad:-pad]
    rng = np.random.default_rng(seed)
    noise = np.zeros_like(m)
    for octave, amp in ((6, 0.25), (3, 0.12), (1.5, 0.05)):
        noise += (smooth_noise(rng, rows * res, cols * res, octave) - 0.5) * amp
    hf = np.clip((m + noise - 0.4) / 0.25, 0, 1)
    return hf * hf * (3 - 2 * hf)


def height_grid(hf, res, z_of):
    H, W = hf.shape
    verts, faces = [], []
    k = 1.0 / res
    for j in range(H + 1):
        for i in range(W + 1):
            z = z_of(hf[min(j, H - 1), min(i, W - 1)])
            verts.append((i * k, -j * k, z))
    for j in range(H):
        for i in range(W):
            a = j * (W + 1) + i
            faces.append((a, a + W + 1, a + W + 2, a + 1))
    return verts, faces


STONE_MAT = {}


def import_piece(path, xf, nature, wood=None, stone=None):
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=path)
    new = [o for o in bpy.data.objects if o not in before]
    holder = bpy.data.objects.new("piece", None)
    bpy.context.scene.collection.objects.link(holder)
    for o in new:
        if o.parent is None:
            o.parent = holder
        if wood and not nature and o.type == "MESH":
            for slot in o.material_slots:
                if not slot.material:
                    continue
                if "pillar" in os.path.basename(path):
                    if "m" not in STONE_MAT:
                        STONE_MAT["m"] = pbr("pillar_stone", stone, 1.2, (0.6, 0.58, 0.56), 1.5)
                    slot.material = STONE_MAT["m"]
                else:
                    slot.material = textured(slot.material, wood, stone)
        if nature and o.type == "MESH":
            for slot in o.material_slots:
                m = slot.material
                if m and m.use_nodes and "Principled BSDF" in m.node_tree.nodes:
                    b = m.node_tree.nodes["Principled BSDF"]
                    c = b.inputs["Base Color"].default_value
                    b.inputs["Base Color"].default_value = (c[0] * 0.5, c[1] * 0.5, c[2] * 0.5, 1)
    holder.matrix_world = godot_xf(xf)
    return new


# --- dressing: what makes a room look lived in (render only, nothing here blocks the grid) ---------------------

# Poly Haven models (CC0, tools/render/fetch_polyhaven.py) in place of the kit's toy-like pieces
PH_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "_render_assets", "polyhaven")
BARRELS = ["wine_barrel_01"]
CRATES = ["wooden_crate_01", "wooden_crate_02", "folding_wooden_stool"]
TABLES = ["WoodenTable_01", "small_wooden_table_01"]
STOOLS = ["wooden_stool_01", "wooden_stool_02", "folding_wooden_stool"]
CANDLES = ["wooden_candlestick"]
WEAPONS = ["kite_shield", "ornate_medieval_mace", "ornate_war_hammer", "antique_estoc", "wooden_axe", "ornate_medieval_dagger"]
ROCKS = ["rock_07", "rock_09", "stone_01", "boulder_01"]
CROCKERY = ["brass_goblets", "wooden_bowl_01", "ceramic_pot", "wooden_bucket_01", "wooden_bucket_02", "wicker_basket_01"]
# kit stem prefix -> models (first match)
SUBST = [
    ("barrel", BARRELS), ("keg", BARRELS), ("crates", CRATES), ("box", CRATES), ("chest", ["treasure_chest"]),
    ("table", TABLES), ("chair", ["WoodenChair_01"]), ("stool", STOOLS), ("bed_frame", ["GothicBed_01", "old_bed_frame"]),
    ("bed_decorated", ["GothicBed_01"]), ("shel", ["wooden_bookshelf_worn", "GothicCabinet_01"]), ("candle", CANDLES),
    ("sword_shield", WEAPONS), ("rubble", ROCKS),
    ("coin", CROCKERY), ("bottle", CROCKERY), ("plate", CROCKERY), ("trunk_small", ["treasure_chest"]),
    ("nature/stone_large", ["boulder_01", "rock_07", "rock_09"]), ("nature/stone_small", ROCKS),
    ("nature/campfire", ["stone_fire_pit"]), ("nature/log", ["dead_tree_trunk"]), ("nature/stump", ["tree_stump_01"]),
]
LIGHTED = set(CANDLES) | {"Lantern_01", "wooden_lantern_01"}


PH_TEX = os.path.join(os.path.dirname(PH_DIR), "polyhaven_tex")
# room role -> Poly Haven floor texture (worn blocks, rough laid stone, cobbles) and repeats per cell
ROOM_FLOOR = {"crypt": "pavement_01", "storage": "cobblestone_floor_001", "barracks": "cobblestone_floor_001",
              "": "medieval_blocks_05"}
FLOOR_TEX_TINT = {"medieval_blocks_05": (0.52, 0.54, 0.6), "pavement_01": (0.7, 0.7, 0.72)}
FLOOR_TEX_SCALE = {"pavement_01": 0.18, "medieval_blocks_05": 0.32, "cobblestone_floor_001": 0.4}


def ph_tex(tid):
    """The texture prefix when it was fetched, else None."""
    p = os.path.join(PH_TEX, tid)
    return p if os.path.exists(p + "_diff.jpg") else None


def ph_path(mid):
    return os.path.join(PH_DIR, mid, mid + ".gltf")


def substitute(stem, rng):
    """A Poly Haven model for a kit stem, or None (the kit piece stays)."""
    for prefix, models in SUBST:
        if stem.startswith(prefix):
            have = [m for m in models if os.path.exists(ph_path(m))]
            return rng.choice(have) if have else None
    return None


# role -> kit pieces along its walls, [fit (cells)]
WALL_CLUTTER = {
    "storage": [("barrel_small", 0.45), ("box_small", 0.4), ("box_stacked", 0.6), ("keg", 0.5), ("barrel_small_stack", 0.6),
                ("trunk_small_A", 0.45), ("box_small_decorated", 0.4), ("crates_stacked", 0.7)],
    "guard": [("chair", 0.45), ("stool", 0.35), ("sword_shield", 0.5), ("barrel_small", 0.45), ("table_small", 0.55),
              ("bottle_A_brown", 0.15), ("plate_food_A", 0.25)],
    "barracks": [("bed_floor", 0.8), ("bed_frame", 0.85), ("trunk_small_B", 0.45), ("stool", 0.35), ("sword_shield", 0.5)],
    "shrine": [("candle_triple", 0.3), ("candle_lit", 0.2), ("candle_melted", 0.2), ("pillar_decorated", 0.5),
               ("table_small_decorated_A", 0.5)],
    "crypt": [("trunk_large_A", 0.85), ("candle_melted", 0.2), ("rubble_half", 0.5), ("coin_stack_small", 0.2),
              ("trunk_large_C", 0.85)],
    "hall": [("chair", 0.45), ("barrel_large_decorated", 0.55), ("shelf_small_candles", 0.6), ("keg_decorated", 0.5),
             ("table_medium_tablecloth", 0.8)],
    "flooded": [("rubble_half", 0.5), ("barrel_small", 0.45), ("box_small", 0.4)],
    "": [("barrel_small", 0.45), ("rubble_half", 0.45), ("box_small", 0.4), ("candle_melted", 0.2)],
}
SMALL_LITTER = [("coin", 0.12), ("bottle_B_brown", 0.13), ("bottle_C_green", 0.13), ("plate_small", 0.18), ("candle_thin", 0.12),
                ("key", 0.12)]
RUG_ROLES = {"hall": (0.28, 0.05, 0.04), "barracks": (0.08, 0.12, 0.18), "shrine": (0.22, 0.15, 0.04), "guard": (0.16, 0.08, 0.05)}
PROTO = {}
LIGHT_AT = []
RUGS = False
GRIME = False


def place(path, x, y, fit, yaw, lift=0.0, wood=None, stone=None, dim=1.0, rng=None):
    """A model standing at cell point (x, y), scaled so its footprint fits [fit] cells; linked copies after the first
    import. A kit piece with a Poly Haven stand-in becomes that."""
    if rng is not None and path.endswith(".glb"):
        base = os.path.basename(path)[:-4]
        stem = ("nature/" + base) if os.sep + "kenney_nature" + os.sep in path else base
        mid = substitute(stem, rng)
        if mid:
            path = ph_path(mid)
            wood = None
            dim = 1.0
            if mid in LIGHTED:
                LIGHT_AT.append((x, -y, fit * 1.6))
    if path not in PROTO:
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=path)
        new = [o for o in bpy.data.objects if o not in before]
        meshes = [o for o in new if o.type == "MESH"]
        if not meshes:
            PROTO[path] = None
            return
        lo = Vector((1e9, 1e9, 1e9))
        hi = Vector((-1e9, -1e9, -1e9))
        bpy.context.view_layer.update()
        for o in meshes:
            for c in o.bound_box:
                w = o.matrix_world @ Vector(c)
                lo = Vector(map(min, lo, w))
                hi = Vector(map(max, hi, w))
        for o in meshes:
            o.matrix_world = Matrix.Translation(Vector((-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, -lo.z))) @ o.matrix_world
            o.parent = None
            if wood:
                for slot in o.material_slots:
                    if slot.material:
                        slot.material = textured(slot.material, wood, stone)
            elif dim != 1.0:
                for slot in o.material_slots:
                    m = slot.material
                    if m and m.use_nodes and "Principled BSDF" in m.node_tree.nodes:
                        b = m.node_tree.nodes["Principled BSDF"]
                        c = b.inputs["Base Color"].default_value
                        b.inputs["Base Color"].default_value = (c[0] * dim, c[1] * dim * 0.95, c[2] * dim * 0.9, 1)
        for o in new:
            if o.type != "MESH":
                bpy.data.objects.remove(o)
        for o in meshes:
            o.hide_render = True
        PROTO[path] = (meshes, max(hi.x - lo.x, hi.y - lo.y, 1e-3))
    proto = PROTO[path]
    if proto is None:
        return
    meshes, size = proto
    k = fit / size
    m = Matrix.Translation((x, -y, lift)) @ Matrix.Rotation(yaw, 4, "Z") @ Matrix.Scale(k, 4)
    for o in meshes:
        c = o.copy()
        c.hide_render = False
        c.matrix_world = m @ o.matrix_world
        bpy.context.scene.collection.objects.link(c)


def decal(name, x, y, w, h, yaw, mat, z=0.004):
    v = [(-w / 2, -h / 2, 0), (w / 2, -h / 2, 0), (w / 2, h / 2, 0), (-w / 2, h / 2, 0)]
    ob = mesh_object(name, v, [(0, 1, 2, 3)], mat)
    ob.location = (x, -y, z)
    ob.rotation_euler = (0, 0, yaw)
    me = ob.data
    uv = me.uv_layers.new()
    for i, l in enumerate(me.loops):
        uv.data[i].uv = [(0, 0), (1, 0), (1, 1), (0, 1)][l.vertex_index]
    return ob


def blot(name, rgba, rough, seed, edge=0.35):
    """A stain / puddle: a colour cut out by a noisy round mask."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    b = nt.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = rgba
    b.inputs["Roughness"].default_value = rough
    uv = nt.nodes.new("ShaderNodeTexCoord")
    grad = nt.nodes.new("ShaderNodeTexGradient")
    grad.gradient_type = "SPHERICAL"
    mapping = nt.nodes.new("ShaderNodeMapping")
    mapping.inputs["Location"].default_value = (-0.5, -0.5, 0)
    mapping.inputs["Scale"].default_value = (2, 2, 2)
    nt.links.new(uv.outputs["UV"], mapping.inputs["Vector"])
    nt.links.new(mapping.outputs["Vector"], grad.inputs["Vector"])
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.noise_dimensions = "4D"
    noise.inputs["Scale"].default_value = 4.0
    w_in = next((i for i in noise.inputs if i.name == "W"), None)
    if w_in is not None:
        w_in.default_value = seed
    nt.links.new(uv.outputs["UV"], noise.inputs["Vector"])
    mix = nt.nodes.new("ShaderNodeMath")
    mix.operation = "MULTIPLY_ADD"
    nt.links.new(noise.outputs["Fac"], mix.inputs[0])
    mix.inputs[1].default_value = 0.8
    nt.links.new(grad.outputs["Fac"], mix.inputs[2])
    ramp = nt.nodes.new("ShaderNodeMapRange")
    ramp.inputs["From Min"].default_value = 0.3 + edge
    ramp.inputs["From Max"].default_value = 0.6 + edge
    ramp.inputs["To Max"].default_value = rgba[3]
    nt.links.new(mix.outputs["Value"], ramp.inputs["Value"])
    nt.links.new(ramp.outputs["Result"], b.inputs["Alpha"])
    return mat


def rug(name, colour, border):
    """A woven rug: a field, a border band and a fringe pattern."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    b = nt.nodes["Principled BSDF"]
    b.inputs["Roughness"].default_value = 1.0
    uv = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(uv.outputs["UV"], sep.inputs["Vector"])

    def edge_dist(axis):
        m = nt.nodes.new("ShaderNodeMath")
        m.operation = "PINGPONG"
        m.inputs[1].default_value = 0.5
        nt.links.new(sep.outputs[axis], m.inputs[0])
        return m

    mn = nt.nodes.new("ShaderNodeMath")
    mn.operation = "MINIMUM"
    nt.links.new(edge_dist("X").outputs[0], mn.inputs[0])
    nt.links.new(edge_dist("Y").outputs[0], mn.inputs[1])
    band = nt.nodes.new("ShaderNodeValToRGB")
    band.color_ramp.interpolation = "CONSTANT"
    band.color_ramp.elements[0].color = (*border, 1)
    band.color_ramp.elements[1].position = 0.06
    band.color_ramp.elements[1].color = (*colour, 1)
    e = band.color_ramp.elements.new(0.1)
    e.color = (*border, 1)
    e2 = band.color_ramp.elements.new(0.12)
    e2.color = (*colour, 1)
    nt.links.new(mn.outputs[0], band.inputs["Fac"])
    wave = nt.nodes.new("ShaderNodeTexWave")
    wave.inputs["Scale"].default_value = 40
    wave.inputs["Distortion"].default_value = 2
    nt.links.new(uv.outputs["UV"], wave.inputs["Vector"])
    mul = nt.nodes.new("ShaderNodeMixRGB")
    mul.blend_type = "MULTIPLY"
    mul.inputs["Fac"].default_value = 0.25
    nt.links.new(band.outputs["Color"], mul.inputs["Color1"])
    nt.links.new(wave.outputs["Color"], mul.inputs["Color2"])
    wear = nt.nodes.new("ShaderNodeTexNoise")
    wear.inputs["Scale"].default_value = 6.0
    wear.inputs["Detail"].default_value = 8.0
    nt.links.new(uv.outputs["UV"], wear.inputs["Vector"])
    worn = nt.nodes.new("ShaderNodeMixRGB")
    worn.blend_type = "MULTIPLY"
    worn.inputs["Fac"].default_value = 0.6
    nt.links.new(mul.outputs["Color"], worn.inputs["Color1"])
    nt.links.new(wear.outputs["Color"], worn.inputs["Color2"])
    nt.links.new(worn.outputs["Color"], b.inputs["Base Color"])
    return mat


def dress(d, rng, wood, stone):
    kit = d.get("kit_dir", "")
    if not kit:
        return
    nat = d.get("nature_dir", "")
    walls = set(map(tuple, d["walls"]))
    taken = set(map(tuple, d.get("taken", [])))
    doors = {(int(x), int(z)) for x, z, _ in d.get("doors", [])}
    floor = [tuple(c) for cells in d["floors"].values() for c in cells]
    floor_set = set(floor)
    near_door = {(x + dx, y + dy) for x, y in doors for dx in (-1, 0, 1) for dy in (-1, 0, 1)}
    used = set(taken) | near_door
    room_of = {}
    for x0, y0, w, h, role in d.get("rooms", []):
        for x in range(x0, x0 + w):
            for y in range(y0, y0 + h):
                room_of[(x, y)] = (role, x0, y0, w, h)
    sides = ((0, -1), (0, 1), (-1, 0), (1, 0))

    # along the walls
    for c in floor:
        if c in used:
            continue
        role = room_of.get(c, ("",))[0]
        wall_sides = [s for s in sides if (c[0] + s[0], c[1] + s[1]) in walls]
        if not wall_sides or rng.random() > (0.6 if role else 0.15):
            continue
        sx, sy = rng.choice(wall_sides)
        stem, fit = rng.choice(WALL_CLUTTER.get(role, WALL_CLUTTER[""]))
        off = 0.5 - fit / 2 - 0.04
        place(os.path.join(kit, stem + ".glb"), c[0] + 0.5 + sx * off + rng.uniform(-0.1, 0.1) * (sy != 0),
              c[1] + 0.5 + sy * off + rng.uniform(-0.1, 0.1) * (sx != 0), fit, math.atan2(sx, sy) + rng.uniform(-0.3, 0.3),
              0, wood, stone, 1.0, rng)
        used.add(c)

    # fallen stone at the foot of the walls, damp grime along them
    rubble = [os.path.join(kit, "rubble_half.glb"), os.path.join(kit, "rubble_large.glb")]
    grime = blot("wallgrime", (0.02, 0.018, 0.015, 0.55), 1.0, 3.0, 0.25)
    for c in floor:
        for sx, sy in sides:
            if (c[0] + sx, c[1] + sy) not in walls:
                continue
            gx, gy = c[0] + 0.5 + sx * 0.38, c[1] + 0.5 + sy * 0.38
            if GRIME: decal("wallgrime", gx, gy, 1.2 if sy else 0.7, 0.7 if sy else 1.2, 0, grime, 0.002)
            if rng.random() < 0.3 and c not in near_door:
                place(rng.choice(rubble), c[0] + 0.5 + sx * 0.33 + rng.uniform(-0.3, 0.3) * (sy != 0),
                      c[1] + 0.5 + sy * 0.33 + rng.uniform(-0.3, 0.3) * (sx != 0), rng.uniform(0.25, 0.45),
                      rng.uniform(0, 6.28), 0, wood, stone, 1.0, rng)
                if nat:
                    for _ in range(rng.randint(2, 5)):
                        place(os.path.join(nat, rng.choice(["stone_smallA", "stone_smallC", "stone_smallE"]) + ".glb"),
                              c[0] + 0.5 + sx * rng.uniform(0.15, 0.45) + rng.uniform(-0.4, 0.4) * (sy != 0),
                              c[1] + 0.5 + sy * rng.uniform(0.15, 0.45) + rng.uniform(-0.4, 0.4) * (sx != 0),
                              rng.uniform(0.06, 0.16), rng.uniform(0, 6.28), 0, None, None, 0.35, rng)

    # small things on the floor, anywhere
    for c in rng.sample(floor, min(len(floor), len(floor) // 6)):
        if c in taken:
            continue
        stem, fit = rng.choice(SMALL_LITTER)
        place(os.path.join(kit, stem + ".glb"), c[0] + rng.uniform(0.15, 0.85), c[1] + rng.uniform(0.15, 0.85), fit * 1.3,
              rng.uniform(0, 6.28), 0, wood, stone, 1.0, rng)
    if nat:
        for c in rng.sample(floor, min(len(floor), len(floor) // 4)):
            for _ in range(rng.randint(1, 3)):
                place(os.path.join(nat, rng.choice(["stone_smallA", "stone_smallC", "stone_smallE"]) + ".glb"),
                      c[0] + rng.uniform(0.05, 0.95), c[1] + rng.uniform(0.05, 0.95), rng.uniform(0.05, 0.14),
                      rng.uniform(0, 6.28), 0, None, None, 0.35, rng)

    # rugs down the middle of some rooms
    for x0, y0, w, h, role in d.get("rooms", []):
        if RUGS and role == "hall" and w >= 4 and h >= 4 and rng.random() < 0.4:
            long_x = w >= h
            rw, rh = (w - 2.2, min(h - 2.2, 2.2)) if long_x else (min(w - 2.2, 2.2), h - 2.2)
            col = RUG_ROLES[role]
            decal("rug", x0 + w / 2, y0 + h / 2, rw, rh, 0, rug("rug_" + role, col, (0.3, 0.22, 0.1)), 0.006)

    # stains, puddles, soot
    for i, c in enumerate(rng.sample(floor, min(len(floor), len(floor) // 9))):
        kind = rng.random()
        s = rng.uniform(0.5, 1.6)
        if kind < 0.45:
            mat = blot("grime%d" % i, (0.04, 0.035, 0.03, 0.35), 1.0, rng.random() * 10)
        elif kind < 0.7:
            mat = blot("puddle%d" % i, (0.05, 0.06, 0.065, 0.45), 0.02, rng.random() * 10, 0.4)
            s *= 0.7
        elif room_of.get(c, ("",))[0] in ("crypt", "guard", "barracks"):
            mat = blot("blood%d" % i, (0.15, 0.02, 0.015, 0.5), 0.3, rng.random() * 10, 0.42)
            s *= 0.6
        else:
            mat = blot("soot%d" % i, (0.02, 0.02, 0.02, 0.3), 1.0, rng.random() * 10)
        decal("stain", c[0] + rng.uniform(0.2, 0.8), c[1] + rng.uniform(0.2, 0.8), s, s * rng.uniform(0.6, 1.0),
              rng.uniform(0, 6.28), mat, 0.003 + i * 1e-5)

    # dark, dusty corners (cobwebs from above)
    for c in floor:
        for dx, dy in ((-1, -1), (1, -1), (-1, 1), (1, 1)):
            if (c[0] + dx, c[1]) in walls and (c[0], c[1] + dy) in walls and rng.random() < 0.6:
                mat = blot("corner", (0.6, 0.6, 0.62, 0.22), 1.0, rng.random() * 10, 0.3)
                decal("web", c[0] + 0.5 + dx * 0.4, c[1] + 0.5 + dy * 0.4, 0.55, 0.55, rng.uniform(0, 6.28), mat, 0.008)


def main():
    a = args()
    d = json.load(open(a["json"]))
    cols, rows = d["cols"], d["rows"]
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    tex = d["textures"]
    cave = d["setting"] == "cave"

    if cave:
        pool = soft_mask(d["water"], cols, rows, d.get("seed", 1) + 1) if d["water"] else np.zeros((rows * 10, cols * 10))
        v, f = height_grid(pool, 10, lambda t: -0.12 * t)
        mesh_object("floor_cave", v, f, pbr("floor_cave", tex["dirt"], 0.4, FLOOR_TINT["dirt"], 1.0, True)).data.shade_smooth()
        if d["water"]:
            v, f = quads([(x, y) for x in range(cols) for y in range(rows)], -0.05)
            mesh_object("water", v, f, water())
    floors = dict(d["floors"])
    if not cave and ph_tex("medieval_blocks_05") and "stone" in floors:
        role_at = {}
        for x0, y0, w, h, role in d.get("rooms", []):
            for x in range(x0, x0 + w):
                for y in range(y0, y0 + h):
                    role_at[(x, y)] = role
        by_tex = {}
        for c in floors.pop("stone"):
            tid = ROOM_FLOOR.get(role_at.get(tuple(c), ""), ROOM_FLOOR[""])
            by_tex.setdefault(tid, []).append(c)
        for tid, cells in by_tex.items():
            v, f = quads(cells, 0.0)
            mesh_object("floor_" + tid, v, f, pbr("floor_" + tid, ph_tex(tid), FLOOR_TEX_SCALE[tid], FLOOR_TEX_TINT.get(tid, (0.8, 0.78, 0.75)), 1.3,
                                                   True, tex["dirt"]))
    for kind, cells in ({} if cave else floors).items():
        v, f = quads(cells, 0.0)
        mesh_object("floor_" + kind, v, f, pbr("floor_" + kind, tex[kind], FLOOR_SCALE.get(kind, 0.5), FLOOR_TINT.get(kind), 1.0, True,
                                                 tex["dirt"] if kind == "stone" else None))
    if cave:
        # open ground sinks under the floor
        v, f = height_grid(soft_mask(d["walls"], cols, rows, d.get("seed", 1)), 10, lambda t: t * (WALL_H + 0.1) - 0.1)
        walls = mesh_object("walls", v, f, rock("cave_rock", (0.05, 0.045, 0.04)))
        walls.data.shade_smooth()
    else:
        v, f = blocks(d["walls"], WALL_H, cols, rows)
        walls = mesh_object("walls", v, f, rock("wall_top"))
        bevelled(walls)
    if not cave:
        v, f = rims(d["walls"], WALL_H + 0.06, 0.32, cols, rows, 16, d.get("seed", 1))
        rim_tex = ph_tex("medieval_blocks_05") or tex["stone"]
        rim = mesh_object("rims", v, f, pbr("rim", rim_tex, 0.7, (0.6, 0.6, 0.62), 1.5))
        bevelled(rim, 0.03)
    if d["water"] and not cave:
        v, f = quads(d["water"], 0.03)
        mesh_object("water", v, f, water())
    if d["pits"]:
        v, f = quads(d["pits"], 0.02)
        mesh_object("pits", v, f, flat("pits", (0.01, 0.01, 0.01, 1)))
    prng = random.Random(d.get("seed", 1) + 99)
    for p in d["pieces"]:
        mid = substitute(p.get("stem", ""), prng)
        if mid:
            fit = p["fit"]
            place(ph_path(mid), p["at"][0], p["at"][2], max(fit[0], fit[2]) * 0.95, math.radians(p["yaw"]))
            if mid in LIGHTED:
                LIGHT_AT.append((p["at"][0], -p["at"][2], 0.5))
        else:
            import_piece(p["glb"], p["xf"], p.get("nature", False), tex["wood"], tex["stone"])
    door_mat = pbr("door", tex["wood"], 1.5, (0.75, 0.55, 0.4), 1.0)
    for x, z, yaw in d.get("doors", []):
        door(x, z, yaw, door_mat, pbr("door_frame", tex["stone"], 1.0, (0.7, 0.7, 0.72)))

    rng = random.Random(d.get("seed", 1))
    dress(d, rng, tex["wood"], tex["stone"])
    stones = []
    floor_cells = [c for cells in d["floors"].values() for c in cells]
    taken = {(int(p["xf"][9]), int(p["xf"][11])) for p in d["pieces"]}
    if stones:
        for x, y in rng.sample(floor_cells, min(len(floor_cells) // 10, 60)):
            if (x, y) in taken:
                continue
            k = 0.12 + rng.random() * 0.12
            ang = rng.random() * 6.283
            ox, oy = 0.2 + rng.random() * 0.6, 0.2 + rng.random() * 0.6
            xf = [k * math.cos(ang), 0, -k * math.sin(ang), 0, k, 0, k * math.sin(ang), 0, k * math.cos(ang), x + ox, 0, y + oy]
            import_piece(rng.choice(stones), xf, True)

    global FLAME
    FLAME = flat("flame", (1, 0.6, 0.2, 1), 0.5, ((1.0, 0.55, 0.15), 12.0))
    lights = []
    for x, y, z in d["lights"]:
        ld = bpy.data.lights.new("torch", "POINT")
        ld.color = TORCH_COLOR
        ld.energy = TORCH_W
        ld.shadow_soft_size = 0.15
        ob = bpy.data.objects.new("torch", ld)
        ob.location = (x, -z, y + 0.5)  # above the pillar tops, so they catch the light
        sc.collection.objects.link(ob)
        lights.append(ob)
        bpy.ops.mesh.primitive_uv_sphere_add(radius=0.04, location=(x, -z, y - 0.12))
        flame = bpy.context.active_object
        flame.data.materials.append(FLAME)
        flame.visible_shadow = False

    for x, y, z in LIGHT_AT:
        ld = bpy.data.lights.new("candle", "POINT")
        ld.color = (1.0, 0.6, 0.3)
        ld.energy = 12
        ld.shadow_soft_size = 0.05
        ob = bpy.data.objects.new("candle", ld)
        ob.location = (x, y, z + 0.1)
        sc.collection.objects.link(ob)

    # cool moonlight from above so unlit rooms still read
    sun = bpy.data.lights.new("sun", "SUN")
    sun.energy = 0.55 if lights else 2.0
    sun.color = (0.7, 0.8, 1.0)
    sun.angle = math.radians(8)
    so = bpy.data.objects.new("sun", sun)
    so.rotation_euler = (math.radians(25), math.radians(15), math.radians(30))
    sc.collection.objects.link(so)
    world = bpy.data.worlds.new("world")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.025, 0.028, 0.035, 1)
    world.node_tree.nodes["Background"].inputs["Strength"].default_value = 1.0
    sc.world = world

    cam_d = bpy.data.cameras.new("cam")
    cam_d.type = "ORTHO"
    cam_d.ortho_scale = max(cols, rows)
    cam = bpy.data.objects.new("cam", cam_d)
    cam.location = (cols / 2, -rows / 2, 20)
    sc.collection.objects.link(cam)
    sc.camera = cam
    sc.render.resolution_x = cols * a["px"]
    sc.render.resolution_y = rows * a["px"]
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = a["samples"]
    sc.cycles.use_denoising = True
    sc.view_settings.view_transform = "AgX"
    sc.view_settings.look = "AgX - Medium High Contrast"
    sc.render.image_settings.file_format = "PNG"

    if a.get("dry"):
        for ob in sc.objects:
            if ob.name.startswith("door"):
                print("DRY", ob.name, tuple(round(v, 2) for v in ob.location), tuple(round(v, 2) for v in ob.dimensions),
                      round(math.degrees(ob.rotation_euler.z)))
        return
    if not a["frames"]:
        sc.render.filepath = a["out"]
        bpy.ops.render.render(write_still=True)
        return
    rng = random.Random(1)
    phase = [(rng.random() * 6.3, rng.random() * 6.3) for _ in lights]
    n = a["frames"]
    stem = os.path.splitext(a["out"])[0]
    for i in range(n):
        t = i / n * 2 * math.pi  # periodic: the loop has no seam
        for ob, (p1, p2) in zip(lights, phase):
            ob.data.energy = TORCH_W * (0.85 + 0.1 * math.sin(3 * t + p1) + 0.05 * math.sin(7 * t + p2))
        sc.render.filepath = "%s_%03d.png" % (stem, i)
        bpy.ops.render.render(write_still=True)


main()
