"""Copies of a shop's GLB modules without coplanar overlaps, for the Unreal level only. No engine here.

Why: when two surfaces of different materials lie on one plane (a coloured stripe over a wall, a fridge liner on
its frame, a label on a box), the depth test cannot tell them apart and the picture changes with the angle:
they flicker as a visitor walks, and one of them shows only from some directions.

What: all modules are read together (overlaps across modules count). Each pair of primitives that shares a
plane within GAP is found by sampling points of one primitive's triangles inside the other's, and the overlay
(the primitive whose own area is the more covered) has the vertices of those triangles moved PUSH metres along
their own normal. Nothing else in the file changes: the binary chunk is patched in place and the POSITION
min/max of the accessors updated. The source GLBs are never written.

  python3 engines/unreal/scripts/shop_unflicker.py <level.json> <out-dir> [--check]
writes <out-dir>/<file> for each module that needed it, and <out-dir>/unflicker.json; --check only reports what
is left (in the copies already in <out-dir>, else in the sources).
Needs numpy (shop.sh runs it with `uv run --with numpy`). A module with "unflicker": false is left as it is.
"""
from __future__ import annotations

import json
import struct
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import shop_level  # noqa: E402

LEVEL = None
OUT = None
GAP = 0.0006        # surfaces closer than 0.6 mm count as one plane
PUSH = 0.0015       # the overlay is lifted 1.5 mm: far below what anyone sees, far above the depth buffer's step

COMP = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}


def read_glb(path):
    data = Path(path).read_bytes()
    jlen = struct.unpack_from("<I", data, 12)[0]
    j = json.loads(data[20:20 + jlen])
    boff = 20 + jlen + 8
    blen = struct.unpack_from("<I", data, 20 + jlen)[0]
    return j, bytearray(data[boff:boff + blen])


def write_glb(path, j, binary):
    js = json.dumps(j, separators=(",", ":")).encode()
    js += b" " * ((4 - len(js) % 4) % 4)
    b = bytes(binary) + b"\0" * ((4 - len(binary) % 4) % 4)
    total = 12 + 8 + len(js) + 8 + len(b)
    Path(path).write_bytes(struct.pack("<III", 0x46546C67, 2, total) + struct.pack("<II", len(js), 0x4E4F534A) + js
                           + struct.pack("<II", len(b), 0x004E4942) + b)


def accessor_view(j, binary, index):
    """(array view into the binary, writable) for an accessor; strided views are handled."""
    acc = j["accessors"][index]
    view = j["bufferViews"][acc["bufferView"]]
    dtype = np.dtype(COMP[acc["componentType"]])
    n = NCOMP[acc["type"]]
    start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    stride = view.get("byteStride", dtype.itemsize * n)
    buf = np.frombuffer(binary, dtype=np.uint8)
    return np.lib.stride_tricks.as_strided(buf[start:].view(dtype), shape=(acc["count"], n),
                                           strides=(stride, dtype.itemsize), writeable=True) if stride % dtype.itemsize == 0 and start % dtype.itemsize == 0 \
        else None


def quat_matrix(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def node_transform(node):
    if "matrix" in node:
        m = np.array(node["matrix"], dtype=float).reshape(4, 4).T
        return m[:3, :3], m[:3, 3]
    r = quat_matrix(node.get("rotation", (0, 0, 0, 1)))
    s = np.diag(node.get("scale", (1, 1, 1)))
    return r @ s, np.array(node.get("translation", (0, 0, 0)), dtype=float)


def walk_nodes(j):
    """(node, linear 3x3, translation) in the file's world, through the node tree from the scene's roots."""
    out = []

    def visit(i, lin, move):
        node = j["nodes"][i]
        l2, m2 = node_transform(node)
        lin_w, move_w = lin @ l2, lin @ m2 + move
        out.append((node, lin_w, move_w))
        for c in node.get("children", []):
            visit(c, lin_w, move_w)

    for root in j["scenes"][j.get("scene", 0)]["nodes"]:
        visit(root, np.eye(3), np.zeros(3))
    return out


def load(patched=False):
    """Every primitive of every module: world triangles plus what is needed to write it back."""
    files, prims = {}, []
    skip = {m["name"] for m in LEVEL.doc.get("modules", []) if m.get("unflicker") is False}
    for module in LEVEL.modules(patched_dir=OUT if patched else None):
        if module["name"] in skip:
            continue
        j, binary = read_glb(module["file"])
        files[module["name"]] = {"module": module, "json": j, "bin": binary, "touched": False}
        pivot = np.array(module["pivot"], dtype=float)
        for node, lin, move in walk_nodes(j):
            if "mesh" not in node:
                continue
            for pi, prim in enumerate(j["meshes"][node["mesh"]]["primitives"]):
                if prim.get("mode", 4) != 4:
                    continue
                pos = accessor_view(j, binary, prim["attributes"]["POSITION"])
                if pos is None:
                    raise SystemExit("%s: unaligned POSITION accessor" % module["name"])
                idx = (accessor_view(j, binary, prim["indices"])[:, 0].astype(np.int64) if "indices" in prim
                       else np.arange(len(pos)))
                tris = idx.reshape(-1, 3)
                world = pos.astype(float) @ lin.T + move + pivot
                mat = j["materials"][prim["material"]]["name"] if "material" in prim else "-"
                prims.append({"file": module["name"], "node": node.get("name", "?"), "mat": mat, "prim": prim, "pi": pi,
                              "lin": lin, "pos": pos, "tris": tris, "world": world})
    return files, prims


def triangles(p):
    v = p["world"][p["tris"]]                       # (T, 3, 3)
    n = np.cross(v[:, 1] - v[:, 0], v[:, 2] - v[:, 0])
    area2 = np.linalg.norm(n, axis=1)
    ok = area2 > 2e-8
    n[ok] /= area2[ok, None]
    return v, n, area2 / 2, ok


def find_overlaps(prims):
    """{(a, b): {"tris_a": set, "area_a": m2}} for primitive pairs on one plane; a is the one sampled."""
    # Every triangle into buckets by its plane: canonical normal direction (sign fixed), normal rounded, offset rounded.
    rows = []
    for k, p in enumerate(prims):
        v, n, area, ok = triangles(p)
        p["v"], p["n"], p["area"], p["ok"] = v, n, area, ok
        p["total"] = float(area[ok].sum())
        for t in np.nonzero(ok)[0]:
            nn = n[t]
            sign = 1.0 if (nn[np.argmax(np.abs(nn))] > 0) else -1.0
            c = nn * sign
            d = float(c @ v[t, 0])
            rows.append((k, int(t), tuple(np.round(c * 40).astype(int)), d))
    buckets = defaultdict(list)
    for k, t, key, d in rows:
        buckets[(key, int(np.floor(d / GAP)))].append((k, t, d))
    pairs = defaultdict(lambda: {"tris": set(), "area": 0.0, "full": 0.0})
    seen = set()
    for (key, b), items in buckets.items():
        near = items + buckets.get((key, b + 1), []) + buckets.get((key, b - 1), [])
        owners = {k for k, _, _ in near}
        if len(owners) < 2:
            continue
        by_prim = defaultdict(list)
        for k, t, d in near:
            by_prim[k].append(t)
        for k, t, d in items:
            if (k, t) in seen:
                continue
            p = prims[k]
            tri = p["v"][t]
            samples = np.array([tri.mean(0), (tri[0] * 4 + tri[1] + tri[2]) / 6, (tri[1] * 4 + tri[0] + tri[2]) / 6,
                                (tri[2] * 4 + tri[0] + tri[1]) / 6])
            for k2, ts in by_prim.items():
                if k2 == k or (prims[k2]["file"], prims[k2]["node"], prims[k2]["mat"]) == (p["file"], p["node"], p["mat"]):
                    continue
                q = prims[k2]
                # Only surfaces that face the same way fight: back to back (a floor under a counter's base),
                # one of them is always hidden.
                same = [t2 for t2 in ts if float(q["n"][t2] @ p["n"][t]) > 0.5]
                if not same:
                    continue
                other = q["v"][same]                  # (M, 3, 3)
                inside = inside_count(samples, other, q["n"][same])
                if inside:
                    seen.add((k, t))
                    e = pairs[(k, k2)]
                    e["tris"].add(t)
                    e["area"] += float(p["area"][t])
                    if inside == len(samples):      # the whole triangle lies on the other surface
                        e["full"] += float(p["area"][t])
                    break
    return pairs


def inside_count(points, tris, normals):
    """How many of the points lie inside one of the triangles (all on nearly one plane)? Barycentric test in 3D."""
    a, b, c = tris[:, 0], tris[:, 1], tris[:, 2]
    count = 0
    for pt in points:
        dist = np.abs(np.einsum("ij,ij->i", pt - a, normals))
        cand = dist < GAP
        if not cand.any():
            continue
        v0, v1, v2 = (c - a)[cand], (b - a)[cand], (pt - a[cand])
        d00, d01, d02 = (v0 * v0).sum(1), (v0 * v1).sum(1), (v0 * v2).sum(1)
        d11, d12 = (v1 * v1).sum(1), (v1 * v2).sum(1)
        den = d00 * d11 - d01 * d01
        good = np.abs(den) > 1e-18
        u = np.where(good, (d11 * d02 - d01 * d12) / np.where(good, den, 1), -1)
        w = np.where(good, (d00 * d12 - d01 * d02) / np.where(good, den, 1), -1)
        if np.any((u >= -1e-6) & (w >= -1e-6) & (u + w <= 1 + 1e-6)):
            count += 1
    return count


def decide(prims, pairs):
    """For each pair, the overlay: the primitive whose own area lies more wholly on the other (a poster on a wall:
    all of the poster, none of the wall). When neither lies wholly on the other (a partial overlap), the one whose
    area is the more touched. Returns {k: set(triangles)}."""
    lift = defaultdict(set)
    report = []
    done = set()
    for (a, b) in list(pairs):
        if (a, b) in done:
            continue
        done.add((a, b)); done.add((b, a))
        ea, eb = pairs.get((a, b)), pairs.get((b, a))
        fa = ea["full"] / max(prims[a]["total"], 1e-9) if ea else 0.0
        fb = eb["full"] / max(prims[b]["total"], 1e-9) if eb else 0.0
        if abs(fa - fb) < 1e-9:
            fa = ea["area"] / max(prims[a]["total"], 1e-9) if ea else 0.0
            fb = eb["area"] / max(prims[b]["total"], 1e-9) if eb else 0.0
        top, base, e = (a, b, ea) if fa >= fb else (b, a, eb)
        lift[top] |= e["tris"]
        report.append({"lifted": "%s/%s/%s" % (prims[top]["file"], prims[top]["node"], prims[top]["mat"]),
                       "over": "%s/%s/%s" % (prims[base]["file"], prims[base]["node"], prims[base]["mat"]),
                       "area_m2": round(e["area"], 3), "covered": round(max(fa, fb), 3)})
    report.sort(key=lambda r: -r["area_m2"])
    return lift, report


def apply(files, prims, lift):
    for k, ts in lift.items():
        p = prims[k]
        delta = np.zeros((len(p["pos"]), 3))
        for t in ts:
            for vi in p["tris"][t]:
                delta[vi] += p["n"][t]
        moved = np.linalg.norm(delta, axis=1) > 0
        delta[moved] = delta[moved] / np.linalg.norm(delta[moved], axis=1)[:, None] * PUSH
        local = delta @ np.linalg.inv(p["lin"]).T          # world direction back into the node's frame
        p["pos"][:] = (p["pos"].astype(float) + local).astype(np.float32)
        acc = files[p["file"]]["json"]["accessors"][p["prim"]["attributes"]["POSITION"]]
        acc["min"] = [float(x) for x in p["pos"].min(0)]
        acc["max"] = [float(x) for x in p["pos"].max(0)]
        files[p["file"]]["touched"] = True


def main():
    global LEVEL, OUT
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 2:
        print("usage: shop_unflicker.py <level.json> <out-dir> [--check]")
        return 2
    LEVEL = shop_level.Level(args[0])
    OUT = Path(args[1])
    check = "--check" in sys.argv
    reports = []
    for n in range(6):                       # a lifted surface can land on a third one: go again until none is left
        files, prims = load(patched=n > 0 or check)
        pairs = find_overlaps(prims)
        lift, report = decide(prims, pairs)
        area = sum(r["area_m2"] for r in report)
        print("pass %d: %d primitive pairs on one plane, %.2f m2" % (n + 1, len(report), area))
        for r in report[:8 if n == 0 else 3]:
            print("  %7.3f m2  lift %s  over %s" % (r["area_m2"], r["lifted"], r["over"]))
        if check or not report:
            break
        reports.append(report)
        apply(files, prims, lift)
        OUT.mkdir(parents=True, exist_ok=True)
        for f in files.values():
            if f["touched"]:
                write_glb(OUT / Path(f["module"]["source"]).name, f["json"], f["bin"])
    if not check:
        OUT.mkdir(parents=True, exist_ok=True)
        (OUT / "unflicker.json").write_text(json.dumps({"gap": GAP, "push": PUSH, "passes": reports}, indent=1), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
