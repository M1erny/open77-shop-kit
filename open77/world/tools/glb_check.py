#!/usr/bin/env python3
"""Checks GLB modules against what the headless NCWE export and WolvenKit's cook were seen to take,
before a 5-minute cook tells you.

    python3 world/tools/glb_check.py world/example/glb/*.glb

Per file: size in the store frame, triangles, vertices, materials, textures (and their pixel sizes).
Warnings, not errors, for what was learned on game 2.5 (December 2026):
  * a model over 150,000 triangles is split by ncwe-headless per material, then per piece; a dense
    single piece can still lose its indices in WolvenKit's cook and be LEFT OUT (exit 3). Keep dense
    groups under about 40,000 vertices per object;
  * textures are cooked at a power of two from 256 to 4,096 px (--textures, default 2,048);
  * one package should stay under 64 MiB (OPEN//77's documented cap per package): textures are most
    of it;
  * a module far from the origin, or bigger than a shop, usually means centimetres or a wrong origin.
Exit status 1 only when a file cannot be read or has no mesh.
"""
import math
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glb import Glb, apply, to_store  # noqa: E402

MAX_TRIANGLES = 150_000
DENSE_VERTICES = 40_000


def image_size(glb, image):
    data = None
    if "bufferView" in image:
        v = glb.json["bufferViews"][image["bufferView"]]
        data = glb.bin[v.get("byteOffset", 0):v.get("byteOffset", 0) + v["byteLength"]]
    elif "uri" in image and not image["uri"].startswith("data:"):
        p = os.path.join(os.path.dirname(glb.path), image["uri"])
        if os.path.exists(p):
            data = open(p, "rb").read()
    if not data:
        return None
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return struct.unpack(">II", data[16:24])
    if data[:2] == b"\xff\xd8":
        i = 2
        while i < len(data) - 9:
            if data[i] != 0xFF:
                i += 1
                continue
            marker = data[i + 1]
            if marker in (0xC0, 0xC1, 0xC2):
                h, w = struct.unpack(">HH", data[i + 5:i + 9])
                return w, h
            i += 2 + struct.unpack(">H", data[i + 2:i + 4])[0]
    return None


def check(path):
    glb = Glb(path)
    warn = []
    tri = verts = 0
    lo, hi = [math.inf] * 3, [-math.inf] * 3
    meshes = 0
    for _, node, m in glb.walk():
        if "mesh" not in node:
            continue
        meshes += 1
        pts = glb.positions(node["mesh"])
        t = glb.triangles(node["mesh"])
        tri += t
        verts += len(pts)
        if len(pts) > DENSE_VERTICES:
            warn.append(f"{node.get('name', '?')}: {len(pts):,} vertices in one object (keep dense groups under "
                        f"{DENSE_VERTICES:,}: WolvenKit's cook was seen to lose indices on big pieces)")
        for p in pts:
            s = to_store(apply(m, p))
            for k in range(3):
                lo[k] = min(lo[k], s[k])
                hi[k] = max(hi[k], s[k])
        name = node.get("name", "")
        if any(ord(c) > 127 for c in name):
            warn.append(f"{name!r}: a non-ASCII node name (keep names ASCII for the cooked archive)")
    if meshes == 0:
        raise ValueError("no mesh nodes")
    if tri > MAX_TRIANGLES:
        warn.append(f"{tri:,} triangles: over {MAX_TRIANGLES:,}, ncwe-headless splits it per material, then per piece")
    size = [hi[k] - lo[k] for k in range(3)]
    if max(size) > 60:
        warn.append(f"{size[0]:.1f} x {size[1]:.1f} x {size[2]:.1f} m: bigger than a shop (centimetres instead of metres?)")
    far = max(max(abs(lo[k]), abs(hi[k])) for k in range(3))
    if far > 100:
        warn.append(f"reaches {far:.0f} m from the origin: every module must be built around the store origin")
    images = glb.json.get("images", [])
    tex = []
    for img in images:
        wh = image_size(glb, img)
        if wh:
            tex.append(wh)
            w, h = wh
            if max(w, h) > 4096:
                warn.append(f"a {w}x{h} texture: the cook takes at most 4,096 px (it is scaled down)")
            elif (w & (w - 1)) or (h & (h - 1)):
                warn.append(f"a {w}x{h} texture: not a power of two (the cook fits it to the power of two below)")
    tex_bytes = sum(w * h for w, h in tex)   # ~1 byte/px after BC1/BC5 with mips; a rough guide
    if tex_bytes > 48 * 1048576:
        warn.append(f"textures of about {tex_bytes / 1048576:.0f} MiB once cooked: the package's documented cap is 64 MiB")
    print(f"{os.path.basename(path)}: {meshes} objects, {tri:,} triangles, {verts:,} vertices, "
          f"{len(glb.json.get('materials', []))} materials, {len(tex)} textures"
          + (f" (largest {max(max(t) for t in tex)} px)" if tex else ""))
    print(f"  store frame x {lo[0]:.2f}..{hi[0]:.2f}  y {lo[1]:.2f}..{hi[1]:.2f}  z {lo[2]:.2f}..{hi[2]:.2f}")
    for w in warn:
        print("  warning:", w)
    return warn


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    bad = 0
    for p in sys.argv[1:]:
        try:
            check(p)
        except (ValueError, OSError, KeyError) as e:
            print(f"{p}: ERROR {e}")
            bad += 1
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
