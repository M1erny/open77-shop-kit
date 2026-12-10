#!/usr/bin/env python3
"""Check .glb pack models against the kit's rules and print a table. Standard library only.

  python3 models/tools/check_glb.py model.glb [more.glb ...] [--size 66x66x115]
  python3 models/tools/check_glb.py --manifest assets/manifest.json        (every file in it, sizes from it)

The rules (models/FORMAT.md):
  1. glTF 2.0 binary, self-contained (no external files), no extensions (no Draco, meshopt, KTX2, KHR_*).
  2. One mesh with one primitive of triangles, one material, opaque, no normal / occlusion / emissive /
     metal-roughness map.
  3. One texture: one JPEG, 512 px on its long side.
  4. Texture coordinates (TEXCOORD_0) inside 0..1; no second UV set.
  5. At most 4,000 triangles.
  6. No node transforms: the vertices are where the model is.
  7. Metres. Stands on y = 0, centred on x and z to 1 mm; within 5 % of its size (W x D x H, glTF x = W,
     y = H, z = D) when the size is known.
  8. Faces point outward (positive volume).
Exit status 1 if any file fails.
"""
from __future__ import annotations

import json
import struct
import sys
from pathlib import Path

TRI_MAX = 4000
TEX_PX = 512
CENTRE_TOL = 0.001
SIZE_TOL = 0.05
CT = {5120: ("b", 1), 5121: ("B", 1), 5122: ("h", 2), 5123: ("H", 2), 5125: ("I", 4), 5126: ("f", 4)}
NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}


def read_glb(path):
    b = Path(path).read_bytes()
    magic, ver, length = struct.unpack_from("<4sII", b, 0)
    if magic != b"glTF" or ver != 2 or length != len(b):
        raise ValueError("not a glTF 2.0 binary")
    off, js, binc = 12, None, b""
    while off < len(b):
        clen, ctype = struct.unpack_from("<I4s", b, off)
        data = b[off + 8: off + 8 + clen]
        if ctype == b"JSON":
            js = json.loads(data)
        elif ctype == b"BIN\x00":
            binc = data
        off += 8 + clen
    return js, binc, len(b)


def accessor(js, binc, i):
    a = js["accessors"][i]
    bv = js["bufferViews"][a["bufferView"]]
    fmt, size = CT[a["componentType"]]
    n = NCOMP[a["type"]]
    stride = bv.get("byteStride") or size * n
    base = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    if stride == size * n:
        flat = struct.unpack_from("<" + fmt * (n * a["count"]), binc, base)
        return [flat[k * n:(k + 1) * n] for k in range(a["count"])]
    return [struct.unpack_from("<" + fmt * n, binc, base + k * stride) for k in range(a["count"])]


def jpeg_size(data):
    if data[:2] != b"\xff\xd8":
        return None
    i = 2
    while i + 9 < len(data):
        if data[i] != 0xFF:
            i += 1
            continue
        m = data[i + 1]
        if m in (0xC0, 0xC1, 0xC2):
            h, w = struct.unpack_from(">HH", data, i + 5)
            return w, h
        if m in (0xD8, 0x01) or 0xD0 <= m <= 0xD7:
            i += 2
            continue
        i += 2 + struct.unpack_from(">H", data, i + 2)[0]
    return None


def check(path, dims=None):
    """-> row dict with 'fails' (list of broken rules)."""
    fails = []
    js, binc, nbytes = read_glb(path)
    row = {"id": Path(path).stem, "bytes": nbytes}
    if js.get("asset", {}).get("version") != "2.0":
        fails.append("asset.version is not 2.0")
    if js.get("extensionsUsed") or js.get("extensionsRequired"):
        fails.append(f"extensions {js.get('extensionsUsed')}")
    for key in ("buffers", "images"):
        for x in js.get(key, []):
            if "uri" in x:
                fails.append(f"external {key} file")
    meshes, mats = js.get("meshes", []), js.get("materials", [])
    texs, imgs = js.get("textures", []), js.get("images", [])
    if len(meshes) != 1 or len(meshes[0]["primitives"]) != 1:
        fails.append(f"{len(meshes)} meshes / {sum(len(m['primitives']) for m in meshes)} primitives (want 1 / 1)")
    if len(mats) != 1:
        fails.append(f"{len(mats)} materials (want 1)")
    if len(texs) != 1 or len(imgs) != 1:
        fails.append(f"{len(texs)} textures / {len(imgs)} images (want 1 / 1)")
    for m in mats:
        if m.get("alphaMode", "OPAQUE") != "OPAQUE":
            fails.append("material is not opaque")
        for k in ("normalTexture", "occlusionTexture", "emissiveTexture"):
            if k in m:
                fails.append(k)
        pbr = m.get("pbrMetallicRoughness", {})
        if "metallicRoughnessTexture" in pbr:
            fails.append("metallicRoughnessTexture")
        if "baseColorTexture" not in pbr:
            fails.append("no baseColorTexture")
    for im in imgs:
        if im.get("mimeType") != "image/jpeg":
            fails.append(f"image is {im.get('mimeType')} (want image/jpeg)")
        if "bufferView" not in im:
            continue
        bv = js["bufferViews"][im["bufferView"]]
        data = binc[bv.get("byteOffset", 0): bv.get("byteOffset", 0) + bv["byteLength"]]
        wh = jpeg_size(data)
        row["tex"] = f"{wh[0]}x{wh[1]}" if wh else "?"
        if not wh or max(wh) != TEX_PX:
            fails.append(f"texture {wh} (want {TEX_PX} px on the long side)")
    for n in js.get("nodes", []):
        for k in ("matrix", "translation", "rotation", "scale"):
            if k in n:
                ident = {"translation": [0, 0, 0], "rotation": [0, 0, 0, 1], "scale": [1, 1, 1]}.get(k)
                if k == "matrix" or [round(x, 6) for x in n[k]] != ident:
                    fails.append(f"node {k}")
    if not meshes:
        row["fails"] = fails
        return row
    prim = meshes[0]["primitives"][0]
    if prim.get("mode", 4) != 4:
        fails.append("not triangles")
    pos = accessor(js, binc, prim["attributes"]["POSITION"])
    idx = [i[0] for i in accessor(js, binc, prim["indices"])] if "indices" in prim else list(range(len(pos)))
    tris = len(idx) // 3
    row["tris"] = tris
    if tris > TRI_MAX:
        fails.append(f"{tris} triangles (max {TRI_MAX})")
    if "TEXCOORD_0" not in prim["attributes"]:
        fails.append("no TEXCOORD_0")
    else:
        uv = accessor(js, binc, prim["attributes"]["TEXCOORD_0"])
        bad = sum(1 for u, v in uv if not (-1e-6 <= u <= 1 + 1e-6 and -1e-6 <= v <= 1 + 1e-6))
        if bad:
            fails.append(f"{bad} UVs outside 0..1")
    if "TEXCOORD_1" in prim["attributes"]:
        fails.append("TEXCOORD_1")
    lo = [min(p[i] for p in pos) for i in range(3)]
    hi = [max(p[i] for p in pos) for i in range(3)]
    size = [hi[i] - lo[i] for i in range(3)]
    row["size"] = "x".join(f"{s * 1000:.0f}" for s in (size[0], size[2], size[1]))     # W x D x H mm
    if abs(lo[1]) > 1e-4:
        fails.append(f"base at y={lo[1]:.4f} (want 0)")
    if abs(lo[0] + hi[0]) / 2 > CENTRE_TOL or abs(lo[2] + hi[2]) / 2 > CENTRE_TOL:
        fails.append("not centred on x / z")
    if max(size) > 3.0:
        fails.append(f"{max(size):.1f} m long: not in metres?")
    if dims:
        W, D, H = dims
        dev = max(abs(size[0] - W) / W, abs(size[2] - D) / D, abs(size[1] - H) / H)
        row["dev"] = f"{dev * 100:.1f}%"
        if dev > SIZE_TOL:
            fails.append(f"size {row['size']} mm vs {W * 1000:.0f}x{D * 1000:.0f}x{H * 1000:.0f}")
    else:
        row["dev"] = "n/a"
    vol = 0.0
    for k in range(0, len(idx) - 2, 3):
        a, b, c = pos[idx[k]], pos[idx[k + 1]], pos[idx[k + 2]]
        vol += (a[0] * (b[1] * c[2] - b[2] * c[1]) - a[1] * (b[0] * c[2] - b[2] * c[0])
                + a[2] * (b[0] * c[1] - b[1] * c[0])) / 6
    if vol <= 0:
        fails.append("inside out (volume <= 0)")
    row["fails"] = fails
    return row


def parse_size(v):
    parts = v.lower().replace("mm", "").split("x")
    return [float(p) / 1000 for p in parts]


def main(argv):
    paths, dims_for, size = [], {}, None
    i = 0
    while i < len(argv):
        if argv[i] == "--manifest":
            mp = Path(argv[i + 1])
            doc = json.loads(mp.read_text(encoding="utf-8"))
            for e in doc["products"]:
                p = str(mp.parent / e["file"])
                paths.append(p)
                dims_for[p] = e.get("dims")
            i += 2
        elif argv[i] == "--size":
            size = parse_size(argv[i + 1])
            i += 2
        elif argv[i] in ("-h", "--help"):
            print(__doc__)
            return 0
        else:
            paths.append(argv[i])
            i += 1
    if not paths:
        print(__doc__)
        return 2
    print(f"{'file':34s} {'tris':>5s} {'tex':>7s} {'W x D x H mm':>14s} {'dev':>6s} {'KB':>5s}  result")
    nfail = 0
    for p in paths:
        try:
            r = check(p, dims_for.get(p) or size)
        except Exception as e:      # noqa: BLE001
            r = {"id": Path(p).stem, "fails": [f"unreadable: {e}"], "bytes": 0}
        ok = not r["fails"]
        nfail += not ok
        print(f"{r['id'][:34]:34s} {r.get('tris', 0):5d} {r.get('tex', '?'):>7s} {r.get('size', '?'):>14s} "
              f"{r.get('dev', '?'):>6s} {r['bytes'] // 1024:5d}  {'PASS' if ok else 'FAIL: ' + '; '.join(r['fails'])}")
    print(f"\n{len(paths) - nfail} / {len(paths)} pass")
    return 1 if nfail else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
