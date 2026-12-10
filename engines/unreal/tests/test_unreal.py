"""Checks for the Unreal builder that need no engine. From the kit's root:

  uv run --no-project --with numpy python engines/unreal/tests/test_unreal.py
  (or python3 engines/unreal/tests/test_unreal.py when numpy is installed)

1. every script compiles (the in-editor ones too);
2. store-local -> Unreal: places, a pack's yaw, a person's yaw, light directions;
3. the demo level's goods: every pack of the pick map placed, standing on its shelf;
4. unflicker: a decal on a wall is lifted off it, then nothing is left to fix;
5. the Vulkan layer builds with gcc (when Vulkan's headers are there).
Writes only to engines/unreal/.work/test.
"""
import json
import math
import py_compile
import shutil
import struct
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
UNREAL = HERE.parent
KIT = UNREAL.parent.parent
WORK = UNREAL / ".work" / "test"
sys.path.insert(0, str(UNREAL / "scripts"))

import shop_level  # noqa: E402

passed = 0


def check(name, ok, detail=""):
    global passed
    if not ok:
        raise SystemExit(f"FAIL {name} {detail}")
    passed += 1
    print(f"ok   {name}")


def close(a, b, tol=1e-6):
    return all(abs(x - y) <= tol for x, y in zip(a, b))


# 1 ------------------------------------------------------------------------------------------------
for script in sorted((UNREAL / "scripts").glob("*.py")):
    py_compile.compile(str(script), doraise=True)
check("scripts compile", True)

# 2 ------------------------------------------------------------------------------------------------
check("point", close(shop_level.ue_point((1.0, 2.0, 3.0)), (100.0, -200.0, 300.0)))


def ue_front(ue_yaw):
    """Where a GLB's front (glTF +Z, Unreal +Y once imported) points after an Unreal yaw."""
    t = math.radians(ue_yaw)
    return (-math.sin(t), math.cos(t))


for pack_yaw, store_front in ((0, (0, -1)), (90, (1, 0)), (-90, (-1, 0)), (180, (0, 1)), (30, (0.5, -math.sqrt(3) / 2))):
    want = (store_front[0], -store_front[1])                 # store-local direction in Unreal's axes
    check(f"pack yaw {pack_yaw}", close(ue_front(shop_level.ue_pack_yaw(pack_yaw)), want, 1e-9))

for view_yaw, store_dir in ((0, (0, 1)), (90, (-1, 0)), (-90, (1, 0)), (180, (0, -1))):
    t = math.radians(shop_level.ue_view_yaw(view_yaw))
    check(f"view yaw {view_yaw}", close((math.cos(t), math.sin(t)), (store_dir[0], -store_dir[1]), 1e-9))

x, y, z = shop_level.blender_axes((0, 0, 0))
check("a light with no turn shines straight down", close((-z[0], z[1], -z[2]), (0, 0, -1)))

# 3 ------------------------------------------------------------------------------------------------
if WORK.exists():
    shutil.rmtree(WORK)
WORK.mkdir(parents=True)
subprocess.run([sys.executable, str(KIT / "core/tools/make-stand-ins.py"), str(KIT / "core/examples/corner24/stand-ins.json"),
                str(WORK / "stand-ins")], check=True, stdout=subprocess.DEVNULL)
level_file = WORK / "level.json"
level_file.write_text(json.dumps({
    "name": "Test", "modules": [],
    "goods": {"manifest": "stand-ins/manifest.json", "pickmap": str(KIT / "core/examples/corner24/pickmap.json")},
    "start": {"position": [0, -1.5, 1.62], "yaw": 0},
}))
level = shop_level.Level(level_file)
models, placements, warnings = level.goods()
pickmap = json.loads((KIT / "core/examples/corner24/pickmap.json").read_text())
check("every pack placed", len(placements) == len(pickmap["facings"]) and not warnings, f"{len(placements)} {warnings}")
check("every model file found", all(Path(m["file"]).exists() for m in models))
first = pickmap["facings"][0]
p0 = placements[0]
check("a pack stands on its shelf level", abs(p0["location"][2] - (first[3] - first[6]) * 100) < 1e-6)
check("start faces into the shop", level.start()["yaw"] == -90.0)

# 4 ------------------------------------------------------------------------------------------------
try:
    import numpy  # noqa: F401
except ImportError:
    print("skip unflicker: no numpy (run with: uv run --no-project --with numpy python ...)")
else:
    def quad_glb(path):
        """A 2 x 2 m wall (material Wall) and a 1 x 1 m poster on the same plane (material Poster), both facing -Y."""
        def quad(x0, x1, z0, z1):
            return [(x0, z0, 0.0), (x1, z0, 0.0), (x1, z1, 0.0), (x0, z1, 0.0)]  # glTF: y up; the plane z = 0 faces +Z
        verts = quad(-1, 1, 0, 2) + quad(-0.5, 0.5, 0.5, 1.5)
        idx = [0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7]
        pos = struct.pack("<24f", *[c for v in verts for c in v])
        ind = struct.pack("<12H", *idx)
        blob = pos + ind
        views = [{"buffer": 0, "byteOffset": 0, "byteLength": 48}, {"buffer": 0, "byteOffset": 48, "byteLength": 48},
                 {"buffer": 0, "byteOffset": 96, "byteLength": 12}, {"buffer": 0, "byteOffset": 108, "byteLength": 12}]
        acc = [{"bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3", "min": [-1, 0, 0], "max": [1, 2, 0]},
               {"bufferView": 1, "componentType": 5126, "count": 4, "type": "VEC3", "min": [-0.5, 0.5, 0], "max": [0.5, 1.5, 0]},
               {"bufferView": 2, "componentType": 5123, "count": 6, "type": "SCALAR"},
               {"bufferView": 3, "componentType": 5123, "count": 6, "type": "SCALAR"}]
        # the two quads use separate vertex ranges: re-point the poster's accessor at its own bytes
        views[1]["byteOffset"] = 48
        idx2 = struct.pack("<6H", 0, 1, 2, 0, 2, 3)
        blob = pos[:48] + pos[48:] + ind[:12] + idx2
        doc = {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"name": "Wall", "mesh": 0}],
               "meshes": [{"primitives": [{"attributes": {"POSITION": 0}, "indices": 2, "material": 0},
                                          {"attributes": {"POSITION": 1}, "indices": 3, "material": 1}]}],
               "materials": [{"name": "Wall"}, {"name": "Poster"}], "accessors": acc, "bufferViews": views,
               "buffers": [{"byteLength": len(blob)}]}
        js = json.dumps(doc).encode()
        js += b" " * ((4 - len(js) % 4) % 4)
        path.write_bytes(struct.pack("<III", 0x46546C67, 2, 28 + len(js) + len(blob)) + struct.pack("<II", len(js), 0x4E4F534A) + js
                         + struct.pack("<II", len(blob), 0x004E4942) + blob)

    quad_glb(WORK / "wall.glb")
    (WORK / "flicker.json").write_text(json.dumps({"name": "Flicker", "modules": [{"name": "Wall", "file": "wall.glb", "solid": True}]}))
    run = [sys.executable, str(UNREAL / "scripts/shop_unflicker.py"), str(WORK / "flicker.json"), str(WORK / "glb")]
    out = subprocess.run(run, check=True, capture_output=True, text=True).stdout
    check("unflicker finds the poster on the wall", "pass 1: 1 primitive pairs" in out and "lift Wall/Wall/Poster" in out, out)
    data = (WORK / "glb/wall.glb").read_bytes()
    jl = struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20:20 + jl])
    check("the poster moved 1.5 mm off the wall, the wall did not",
          abs(doc["accessors"][1]["max"][2] - 0.0015) < 1e-6 and doc["accessors"][0]["max"][2] == 0, str(doc["accessors"][:2]))
    again = subprocess.run(run + ["--check"], check=True, capture_output=True, text=True).stdout
    check("nothing left to fix", "pass 1: 0 primitive pairs" in again, again)

# 5 ------------------------------------------------------------------------------------------------
gcc = shutil.which("gcc")
includes = [p for p in [*Path.home().glob("Apps/UnrealEngine*/Engine/Source/ThirdParty/Vulkan/Include"), Path("/usr/include")]
            if (p / "vulkan/vk_layer.h").exists()]
if gcc and includes:
    so = WORK / "libshopkit_no_calibrated_ts.so"
    subprocess.run([gcc, "-shared", "-fPIC", "-O2", "-Wall", "-Werror", "-fvisibility=hidden", f"-I{includes[0]}", "-o", str(so),
                    str(UNREAL / "vklayer/no_calibrated_ts.c")], check=True)
    symbols = subprocess.run(["nm", "-D", "--defined-only", str(so)], capture_output=True, text=True).stdout
    check("the Vulkan layer builds and exports its two entry points",
          "vkGetInstanceProcAddr" in symbols and "vkGetDeviceProcAddr" in symbols, symbols)
    manifest = json.loads((UNREAL / "vklayer/VK_LAYER_SHOPKIT_no_calibrated_timestamps.json").read_text())
    check("the layer's manifest names the library shop.sh builds", manifest["layer"]["library_path"] == "./" + so.name)
else:
    print("skip vklayer: no gcc or no Vulkan headers (they come with Unreal, or the vulkan-headers package)")

# 6 ------------------------------------------------------------------------------------------------
# The launcher, end to end, with a stand-in for the editor that records how it was called and says "ok".
fake = WORK / "FakeEngine"
editor = fake / "Engine/Binaries/Linux/UnrealEditor"
editor.parent.mkdir(parents=True)
editor.write_text('#!/bin/sh\nprintf "%s\\n" "$@" > "$SHOP_OUT/editor-args.txt"\n'
                  'env | grep -E "^(VK_ADD_IMPLICIT_LAYER_PATH|SHOPKIT_CALIBRATED_TS_FIX|SHOP_LEVEL)=" > "$SHOP_OUT/editor-env.txt"\n'
                  'printf ok > "$SHOP_OUT/status"\n')
editor.chmod(0o755)
if includes and includes[0] != Path("/usr/include"):
    (fake / "Engine/Source/ThirdParty/Vulkan").mkdir(parents=True)
    (fake / "Engine/Source/ThirdParty/Vulkan/Include").symlink_to(includes[0])
env = dict(**__import__("os").environ, UE_ROOT=str(fake), SHOP_WORK=str(WORK / "launcher"))
try:
    import numpy  # noqa: F401,F811
    has_numpy = True
except ImportError:
    has_numpy = False
if has_numpy:
    (WORK / "flicker.json").write_text(json.dumps({"name": "Flicker", "modules": [{"name": "Wall", "file": "wall.glb", "solid": True}],
                                                    "start": {"position": [0, -1, 1.6], "yaw": 0}}))
    res = subprocess.run(["bash", str(UNREAL / "shop.sh"), "build", str(WORK / "flicker.json")], env=env, capture_output=True, text=True)
    check("shop.sh build runs the builder and reads its status", res.returncode == 0 and "shop_build.py: ok" in res.stdout, res.stdout + res.stderr)
    args = (WORK / "launcher/out/editor-args.txt").read_text()
    check("the editor gets the project copy and the build script",
          str(WORK / "launcher/project/ShopKit.uproject") in args and "shop_build.py" in args and "-RenderOffscreen" in args, args)
    ini = (WORK / "launcher/project/Config/DefaultEngine.ini").read_text()
    check("the project copy opens the level's map", "GameDefaultMap=/Game/Shop/Flicker/Map.Map" in ini)
    seen = (WORK / "launcher/out/editor-env.txt").read_text()
    check("the editor runs with the level file", f"SHOP_LEVEL={WORK / 'flicker.json'}" in seen, seen)
    if includes:
        check("the editor runs with the Vulkan layer", "SHOPKIT_CALIBRATED_TS_FIX=1" in seen and "VK_ADD_IMPLICIT_LAYER_PATH" in seen, seen)
    check("build made the unflickered copy first", (WORK / "launcher/out/glb/wall.glb").exists())
res = subprocess.run(["bash", str(UNREAL / "shop.sh"), "walk", str(WORK / "level.json"), "fast"], env=env, capture_output=True, text=True)
args = (WORK / "launcher/out/editor-args.txt").read_text() if res.returncode == 0 else res.stdout + res.stderr
check("shop.sh walk passes the preset's settings explicitly", "-game" in args and "r.ScreenPercentage 60" in args and "slomo 0.3" in args, args)

print(f"{passed} checks passed")
