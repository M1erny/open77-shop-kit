# Corner 24: a small example store for the OPEN//77 world pipeline (CC0, see LICENSE in this folder).
#
#   blender -b --factory-startup -P open77/world/example/make_example.py -- <out dir> [--blend file.blend]
#
# Writes one GLB per module into <out dir>:
#   Corner24_Shell.glb      floor, walls with a shop window and a door gap, ceiling, sign
#   Corner24_Fixtures.glb   a till counter, a two-sided shelf, a wall shelf, a fridge with glass doors
#   Corner24_Products.glb   generic packs; every pack is a node named pick.<productId>.<n> with the
#                           extras {"product": id, "faces": "+x"|"-x"|"+y"|"-y"} (the side its shelf
#                           faces); world/tools/glb_pickmap.py turns them into the shop's pick map
#   Corner24_Doors.glb      two sliding door leaves (Door_Leaf_L, Door_Leaf_R), closed
#   Corner24_Collision.glb  one box per solid thing (walls, counter, shelves, fridge, floor)
# and lights.json (store-local lights for ncwe-headless --lights).
#
# The store frame (the same as the resource's content/store.json): metres, +X right when you stand on
# the street facing the shop, +Y into the shop, +Z up; the origin is on the floor, in the middle of the
# door, on the shop-window line. Colours only, no textures: nothing here needs a licence of its own.
import bpy, bmesh, json, math, os, sys

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.abspath(argv[0] if argv else "glb")
BLEND = argv[argv.index("--blend") + 1] if "--blend" in argv else None
os.makedirs(OUT, exist_ok=True)

for o in list(bpy.data.objects):
    bpy.data.objects.remove(o, do_unlink=True)
for c in list(bpy.data.collections):
    bpy.data.collections.remove(c)

COLL = {}
for name in ("Shell", "Fixtures", "Products", "Doors", "Collision"):
    c = bpy.data.collections.new(name)
    bpy.context.scene.collection.children.link(c)
    COLL[name] = c

MATS = {}
def mat(name, rgb, rough=0.6, metal=0.0, alpha=1.0, emit=0.0):
    key = name
    if key in MATS:
        return MATS[key]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (*rgb, 1.0)
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metal
    if alpha < 1.0:
        bsdf.inputs["Alpha"].default_value = alpha
        for attr, value in (("surface_render_method", "BLENDED"), ("blend_method", "BLEND")):
            try:
                setattr(m, attr, value)
            except (AttributeError, TypeError):
                pass
    if emit > 0:
        bsdf.inputs["Emission Color"].default_value = (*rgb, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emit
    MATS[key] = m
    return m

def link(obj, coll):
    COLL[coll].objects.link(obj)
    return obj

def box(name, coll, lo, hi, material=None):
    """An axis-aligned box from corner lo to corner hi (store frame), origin at its centre."""
    sx, sy, sz = (hi[0] - lo[0]), (hi[1] - lo[1]), (hi[2] - lo[2])
    me = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co.x *= sx; v.co.y *= sy; v.co.z *= sz
    bm.to_mesh(me); bm.free()
    if material:
        me.materials.append(material)
    o = bpy.data.objects.new(name, me)
    o.location = ((lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2)
    return link(o, coll)

def cylinder(name, coll, centre_xy, z0, radius, height, material, segments=14, cap=None):
    me = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=segments, radius1=radius, radius2=radius, depth=height)
    bm.to_mesh(me); bm.free()
    me.materials.append(material)
    if cap:
        me.materials.append(cap)
        for p in me.polygons:
            if abs(p.normal.z) > 0.9:
                p.material_index = 1
    o = bpy.data.objects.new(name, me)
    o.location = (centre_xy[0], centre_xy[1], z0 + height / 2)
    return link(o, coll)

# ---------------------------------------------------------------------------------------------
# Shell: 6 m wide (x -3..3), 6 m deep (y 0..6), 3 m high
# ---------------------------------------------------------------------------------------------
W, D, H, T = 3.0, 6.0, 3.0, 0.15
wall = mat("Wall", (0.78, 0.80, 0.82), 0.8)
floor = mat("Floor", (0.22, 0.23, 0.25), 0.4)
ceiling = mat("Ceiling", (0.90, 0.90, 0.90), 0.9)
glass = mat("Glass", (0.55, 0.70, 0.75), 0.05, alpha=0.25)
trim = mat("Trim", (0.10, 0.11, 0.12), 0.35, metal=0.6)
sign = mat("SignNeon", (0.10, 0.85, 0.95), 0.3, emit=6.0)
light = mat("LightPanel", (1.0, 0.97, 0.92), 0.5, emit=8.0)

box("Floor", "Shell", (-W, 0, -0.05), (W, D, 0.0), floor)
box("Ceiling", "Shell", (-W, 0, H), (W, D, H + 0.05), ceiling)
box("Wall_Left", "Shell", (-W - T, 0, 0), (-W, D + T, H), wall)
box("Wall_Right", "Shell", (W, 0, 0), (W + T, D + T, H), wall)
box("Wall_Back", "Shell", (-W, D, 0), (W, D + T, H), wall)
# the front: a low wall under the windows, glass, a header over the door gap (x -0.9..0.9)
for side, (x0, x1) in (("L", (-W - T, -0.9)), ("R", (0.9, W + T))):
    box(f"Front_Base_{side}", "Shell", (x0, -0.05, 0), (x1, 0.05, 0.6), trim)
    box(f"Front_Glass_{side}", "Shell", (x0, -0.02, 0.6), (x1, 0.02, 2.6), glass)
    box(f"Front_Header_{side}", "Shell", (x0, -0.05, 2.6), (x1, 0.05, H), trim)
box("Door_Header", "Shell", (-0.9, -0.05, 2.3), (0.9, 0.05, H), trim)
for i, y in enumerate((1.5, 3.5, 5.0)):
    box(f"Light_Panel_{i}", "Shell", (-1.6, y - 0.15, H - 0.02), (1.6, y + 0.15, H), light)
box("Sign_Board", "Shell", (-1.8, -0.25, H - 0.35), (1.8, -0.05, H + 0.25), trim)
bpy.ops.object.text_add(location=(0, -0.26, H - 0.05), rotation=(math.radians(90), 0, 0))
txt = bpy.context.object
txt.data.body = "CORNER 24"
txt.data.size = 0.36
txt.data.align_x = "CENTER"
txt.data.align_y = "CENTER"
txt.data.extrude = 0.01
bpy.ops.object.convert(target="MESH")
txt = bpy.context.object
txt.name = "Sign_Text"
txt.data.materials.clear()
txt.data.materials.append(sign)
for c in list(txt.users_collection):
    c.objects.unlink(txt)
link(txt, "Shell")

# ---------------------------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------------------------
wood = mat("CounterWood", (0.42, 0.30, 0.20), 0.55)
metal = mat("ShelfMetal", (0.80, 0.82, 0.85), 0.35, metal=0.7)
dark = mat("DarkPlastic", (0.08, 0.08, 0.09), 0.5)
screen = mat("TillScreen", (0.20, 0.60, 1.00), 0.2, emit=3.0)
fridge_light = mat("FridgeLight", (0.85, 0.95, 1.0), 0.4, emit=10.0)

# till counter (left front); the customer stands on its +x side
box("Counter", "Fixtures", (-2.8, 1.0, 0.0), (-1.8, 2.4, 0.9), wood)
box("Counter_Top", "Fixtures", (-2.85, 0.95, 0.9), (-1.75, 2.45, 0.95), dark)
box("Till_Base", "Fixtures", (-2.45, 1.5, 0.95), (-2.15, 1.9, 1.02), dark)
box("Till_Screen", "Fixtures", (-2.3, 1.55, 1.02), (-2.28, 1.85, 1.25), screen)

SHELF_LEVELS = (0.12, 0.52, 0.92, 1.32)
# two-sided shelf in the middle: x -0.3..0.3, y 2.5..4.5, 1.6 m high
box("Gondola_Back", "Fixtures", (-0.02, 2.5, 0.0), (0.02, 4.5, 1.6), metal)
box("Gondola_Base", "Fixtures", (-0.3, 2.5, 0.0), (0.3, 4.5, 0.1), dark)
for i, z in enumerate(SHELF_LEVELS[1:]):
    box(f"Gondola_Shelf_L{i}", "Fixtures", (-0.3, 2.5, z - 0.02), (-0.02, 4.5, z), metal)
    box(f"Gondola_Shelf_R{i}", "Fixtures", (0.02, 2.5, z - 0.02), (0.3, 4.5, z), metal)
for end, y0 in (("Front", 2.48), ("Back", 4.5)):
    box(f"Gondola_End_{end}", "Fixtures", (-0.3, y0, 0.0), (0.3, y0 + 0.02, 1.6), metal)
# wall shelf on the right: x 2.6..3.0, y 1.5..4.5
WALL_LEVELS = (0.12, 0.52, 0.92, 1.32, 1.72)
box("WallShelf_Back", "Fixtures", (2.97, 1.5, 0.0), (3.0, 4.5, 2.0), metal)
box("WallShelf_Base", "Fixtures", (2.6, 1.5, 0.0), (2.97, 4.5, 0.1), dark)
for i, z in enumerate(WALL_LEVELS[1:]):
    box(f"WallShelf_Shelf_{i}", "Fixtures", (2.6, 1.5, z - 0.02), (2.97, 4.5, z), metal)
# fridge on the back wall: x -2.0..1.0, y 5.3..6.0, 2.1 m high, three glass doors facing -y
FRIDGE_LEVELS = (0.30, 0.75, 1.20, 1.65)
box("Fridge_Back", "Fixtures", (-2.0, 5.95, 0.0), (1.0, 6.0, 2.1), dark)
box("Fridge_Top", "Fixtures", (-2.0, 5.3, 2.0), (1.0, 6.0, 2.1), dark)
box("Fridge_Bottom", "Fixtures", (-2.0, 5.3, 0.0), (1.0, 6.0, 0.28), dark)
box("Fridge_Side_L", "Fixtures", (-2.05, 5.3, 0.0), (-2.0, 6.0, 2.1), dark)
box("Fridge_Side_R", "Fixtures", (1.0, 5.3, 0.0), (1.05, 6.0, 2.1), dark)
for i, z in enumerate(FRIDGE_LEVELS[1:]):
    box(f"Fridge_Shelf_{i}", "Fixtures", (-2.0, 5.4, z - 0.02), (1.0, 5.95, z), metal)
box("Fridge_Light", "Fixtures", (-1.95, 5.32, 1.96), (0.95, 5.38, 1.99), fridge_light)
for i in range(3):
    x0 = -2.0 + i
    box(f"Fridge_Door_{i}", "Fixtures", (x0 + 0.02, 5.27, 0.3), (x0 + 0.98, 5.29, 1.98), glass)
    box(f"Fridge_Handle_{i}", "Fixtures", (x0 + 0.85, 5.22, 0.9), (x0 + 0.88, 5.26, 1.4), metal)

# ---------------------------------------------------------------------------------------------
# Products: generic packs, no brands. Shapes: can, bottle, box, cup, bar, bag.
# ---------------------------------------------------------------------------------------------
def col(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))

PRODUCTS = {
    # id: (shape, (width, depth, height) m, body colour, cap/label colour)
    "water_still":      ("bottle", (0.065, 0.065, 0.22), "#8FD3F4", "#1E6FB8"),
    "cola_soda":        ("can",    (0.066, 0.066, 0.115), "#B3202A", "#EDEDED"),
    "lemon_soda":       ("can",    (0.066, 0.066, 0.115), "#F2D129", "#2E8B3A"),
    "energy_drink":     ("can",    (0.058, 0.058, 0.155), "#1B1B1F", "#38E07B"),
    "iced_coffee":      ("bottle", (0.06, 0.06, 0.18), "#6B4A33", "#E8DCC8"),
    "orange_juice":     ("box",    (0.09, 0.065, 0.20), "#F28C28", "#FFFFFF"),
    "salted_crisps":    ("bag",    (0.17, 0.07, 0.24), "#E3B23C", "#C0392B"),
    "pretzel_sticks":   ("box",    (0.12, 0.05, 0.20), "#8E5A2B", "#F5E6C8"),
    "milk_chocolate":   ("bar",    (0.16, 0.025, 0.08), "#5A2E1A", "#D9C3A5"),
    "instant_noodles":  ("cup",    (0.095, 0.095, 0.11), "#E74C3C", "#FDF2E9"),
    "ham_sandwich":     ("box",    (0.13, 0.07, 0.13), "#F4E1C1", "#4C7A34"),
    "rice_ball":        ("box",    (0.10, 0.05, 0.10), "#FAFAFA", "#2C3E50"),
    "synth_beer":       ("can",    (0.066, 0.066, 0.165), "#C9A227", "#1D3557"),
    "red_wine":         ("bottle", (0.075, 0.075, 0.30), "#4A0E1A", "#D4AF37"),
    "aa_batteries":     ("box",    (0.07, 0.025, 0.12), "#2D3436", "#FDCB6E"),
    "pocket_tissues":   ("box",    (0.11, 0.035, 0.055), "#DFE6E9", "#74B9FF"),
}

# shelf runs: (name, faces, along axis, start, end, fixed coordinate of the pack centre line,
#              levels (shelf tops), max height, products per level)
RUNS = [
    # gondola left side (faces -x: the aisle on the left), packs centred 0.14 m from the back board
    ("gondola_l", "-x", "y", 2.55, 4.45, -0.16, SHELF_LEVELS, 0.36,
     [["salted_crisps", "pretzel_sticks"], ["milk_chocolate", "instant_noodles"],
      ["salted_crisps", "milk_chocolate"], ["pretzel_sticks", "instant_noodles"]]),
    # gondola right side (faces +x)
    ("gondola_r", "+x", "y", 2.55, 4.45, 0.16, SHELF_LEVELS, 0.36,
     [["aa_batteries", "pocket_tissues"], ["instant_noodles", "rice_ball"],
      ["pocket_tissues", "aa_batteries"], ["milk_chocolate", "pretzel_sticks"]]),
    # wall shelf (faces -x)
    ("wall", "-x", "y", 1.55, 4.45, 2.78, WALL_LEVELS, 0.36,
     [["water_still", "orange_juice"], ["water_still", "iced_coffee"], ["synth_beer", "red_wine"],
      ["red_wine", "synth_beer"], ["pocket_tissues", "aa_batteries"]]),
    # fridge (faces -y: the doors), packs 0.3 m behind the glass
    ("fridge", "-y", "x", -1.95, 0.95, 5.62, FRIDGE_LEVELS, 0.42,
     [["cola_soda", "lemon_soda", "energy_drink"], ["iced_coffee", "orange_juice", "water_still"],
      ["ham_sandwich", "rice_ball", "cola_soda"], ["energy_drink", "lemon_soda", "synth_beer"]]),
]

def deselect_all():
    for x in bpy.context.view_layer.objects:
        x.select_set(False)

count = {}
def pack(pid, faces, cx, cy, z0):
    deselect_all()
    shape, (w, d, h), body_hex, cap_hex = PRODUCTS[pid]
    body = mat("P_" + pid, col(body_hex), 0.45 if shape in ("can", "bottle") else 0.7,
               metal=0.6 if shape == "can" else 0.0)
    cap = mat("P_" + pid + "_cap", col(cap_hex), 0.5)
    n = count.get(pid, 0) + 1
    count[pid] = n
    name = f"pick.{pid}.{n:03d}"
    if shape in ("can", "bottle", "cup"):
        o = cylinder(name, "Products", (cx, cy), z0, w / 2, h, body, cap=cap)
        if shape == "bottle":                       # a narrower neck, the cap colour
            neck = cylinder(name + "_neck", "Products", (cx, cy), z0 + h, w / 5, h * 0.18, cap)
            neck.parent = None
            bpy.context.view_layer.update()
            # join the neck into the pack: one node per pack keeps the pick map simple
            deselect_all()
            o.select_set(True); neck.select_set(True)
            bpy.context.view_layer.objects.active = o
            bpy.ops.object.join()
            o = bpy.context.view_layer.objects.active
            o.name = name
    else:
        o = box(name, "Products", (cx - w / 2, cy - d / 2, z0), (cx + w / 2, cy + d / 2, z0 + h), body)
        # a label band on the front face
        band = box(name + "_label", "Products", (cx - w * 0.42, cy - d / 2 - 0.002, z0 + h * 0.35),
                   (cx + w * 0.42, cy - d / 2, z0 + h * 0.65), cap)
        deselect_all()
        o.select_set(True); band.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.join()
        o = bpy.context.view_layer.objects.active
        o.name = name
    # the pack's own frame is the store frame turned so that its front faces the aisle
    yaw = {"-y": 0.0, "+y": 180.0, "-x": -90.0, "+x": 90.0}[faces]
    if yaw:
        # rotate about the pack's own vertical axis through its centre
        bpy.context.view_layer.update()
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.origin_set(type="ORIGIN_GEOMETRY", center="BOUNDS")
        o.rotation_euler = (0, 0, math.radians(yaw))
    else:
        bpy.context.view_layer.objects.active = o
        o.select_set(True)
        bpy.ops.object.origin_set(type="ORIGIN_GEOMETRY", center="BOUNDS")
    o.select_set(False)
    o["product"] = pid
    o["faces"] = faces
    return o

GAP = 0.02
for name, faces, axis, a0, a1, fixed, levels, _maxh, rows in RUNS:
    for level, row in zip(levels, rows):
        # split the run evenly between the products of this level, fill each part with facings
        part = (a1 - a0) / len(row)
        for k, pid in enumerate(row):
            w = PRODUCTS[pid][1][0]
            start = a0 + k * part
            nfit = max(1, int((part + GAP) // (w + GAP)))
            used = nfit * w + (nfit - 1) * GAP
            first = start + (part - used) / 2 + w / 2
            for i in range(nfit):
                a = first + i * (w + GAP)
                cx, cy = (fixed, a) if axis == "y" else (a, fixed)
                pack(pid, faces, cx, cy, level + 0.002)

# ---------------------------------------------------------------------------------------------
# Doors: two leaves in the door gap, closed (world/tools/glb_move_nodes.py parks them open)
# ---------------------------------------------------------------------------------------------
door_glass = mat("DoorGlass", (0.6, 0.75, 0.8), 0.05, alpha=0.3)
for side, (x0, x1) in (("L", (-0.9, 0.0)), ("R", (0.0, 0.9))):
    leaf = box(f"Door_Leaf_{side}", "Doors", (x0, -0.03, 0.0), (x1, 0.03, 2.3), door_glass)
    frame = box(f"Door_Leaf_{side}_frame", "Doors", (x0, -0.035, 0.0), (x1, 0.035, 0.08), trim)
    deselect_all()
    leaf.select_set(True); frame.select_set(True)
    bpy.context.view_layer.objects.active = leaf
    bpy.ops.object.join()
    leaf = bpy.context.view_layer.objects.active
    leaf.name = f"Door_Leaf_{side}"
    leaf.select_set(False)

# ---------------------------------------------------------------------------------------------
# Collision: one box per solid thing (axis-aligned; world/tools/glb_boxes_json.py)
# ---------------------------------------------------------------------------------------------
cm = mat("Collision", (1.0, 0.0, 1.0), 1.0)
for nm, lo, hi in [
    ("C_Floor", (-W - T, -0.5, -0.3), (W + T, D + T, 0.0)),
    ("C_Wall_Left", (-W - T, 0, 0), (-W, D + T, H)),
    ("C_Wall_Right", (W, 0, 0), (W + T, D + T, H)),
    ("C_Wall_Back", (-W, D, 0), (W, D + T, H)),
    ("C_Front_L", (-W - T, -0.05, 0), (-0.9, 0.05, H)),
    ("C_Front_R", (0.9, -0.05, 0), (W + T, 0.05, H)),
    ("C_Door_Header", (-0.9, -0.05, 2.3), (0.9, 0.05, H)),
    ("C_Counter", (-2.85, 0.95, 0), (-1.75, 2.45, 1.0)),
    ("C_Gondola", (-0.3, 2.48, 0), (0.3, 4.52, 1.6)),
    ("C_WallShelf", (2.6, 1.5, 0), (3.0, 4.5, 2.0)),
    ("C_Fridge", (-2.05, 5.22, 0), (1.05, 6.0, 2.1)),
]:
    box(nm, "Collision", lo, hi, cm)

# ---------------------------------------------------------------------------------------------
# Export
# ---------------------------------------------------------------------------------------------
def export(coll_name, file_name):
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    objs = list(COLL[coll_name].objects)
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    path = os.path.join(OUT, file_name)
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_extras=True,
                              export_apply=True, export_yup=True, export_cameras=False, export_lights=False)
    print(f"written {path} ({len(objs)} objects)")

export("Shell", "Corner24_Shell.glb")
export("Fixtures", "Corner24_Fixtures.glb")
export("Products", "Corner24_Products.glb")
export("Doors", "Corner24_Doors.glb")
export("Collision", "Corner24_Collision.glb")

lights = {"units": "metres, store-local (content/store.json frame)",
          "note": "for ncwe-headless --lights: spot / point / area (area becomes a point); power in Cycles watts",
          "lights": []}
for i, y in enumerate((1.5, 3.5, 5.0)):
    for j, x in enumerate((-1.0, 1.0)):
        lights["lights"].append({"name": f"L_Panel_{i}{j}", "type": "area", "position": [x, y, H - 0.05],
                                 "rotation_deg": [0, 0, 0], "color": [1.0, 0.97, 0.92], "power_w": 60.0,
                                 "size": [1.4, 0.3], "kelvin": 4000})
lights["lights"].append({"name": "L_Fridge", "type": "point", "position": [-0.5, 5.5, 1.9], "rotation_deg": [0, 0, 0],
                         "color": [0.85, 0.95, 1.0], "power_w": 30.0, "kelvin": 6500})
lights["lights"].append({"name": "L_Sign", "type": "point", "position": [0, -0.8, H], "rotation_deg": [0, 0, 0],
                         "color": [0.1, 0.85, 0.95], "power_w": 40.0})
with open(os.path.join(OUT, "lights.json"), "w") as f:
    json.dump(lights, f, indent=1)
print("written", os.path.join(OUT, "lights.json"))
print("packs:", sum(count.values()), "of", len(count), "products")
if BLEND:
    bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(BLEND))
