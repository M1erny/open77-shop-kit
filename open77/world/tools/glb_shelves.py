#!/usr/bin/env python3
"""Fills the shelves: one products GLB for the world export, with a pack wherever the pick map says.

    python3 world/tools/glb_shelves.py pickmap.json manifest.json Products.glb [--catalog catalog.json]

  pickmap.json   where every pack stands (resources/shop/content/pickmap.json, or the kit's
                 core/tools/fill-shelves.mjs output)
  manifest.json  the pack models (the kit's models/ format: one mesh each, standing on y = 0, centred,
                 front towards glTF +Z, metres; models/FORMAT.md)
  --catalog      maps a product to its model ("model" in the catalogue; default: the product's own id)

Every pack becomes a node named pick.<productId>.<n> with the extras {"product", "faces"}: the GLB
goes into world/build_world.sh as one module, and world/tools/glb_pickmap.py reads the same pick map
back out of it. Models are instanced (each mesh is stored once). A model whose size differs from its
facing's box by more than 10 % is reported; --fit scales each pack to its box instead.
Python 3 standard library only.
"""
import argparse
import json
import math
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glb import Glb  # noqa: E402

FACES = {1: "+x", 2: "-x", 3: "+y", 4: "-y"}


class Builder:
    def __init__(self):
        self.json = {"asset": {"version": "2.0", "generator": "open77 shop kit glb_shelves.py"},
                     "scenes": [{"nodes": []}], "scene": 0, "nodes": [], "meshes": [], "materials": [],
                     "textures": [], "images": [], "samplers": [], "accessors": [], "bufferViews": [],
                     "buffers": [{"byteLength": 0}]}
        self.bin = bytearray()

    def add_model(self, glb):
        """Copies one model's meshes and what they use; answers the new index of each of its meshes."""
        j = glb.json
        view_base, acc_base = len(self.json["bufferViews"]), len(self.json["accessors"])
        img_base, smp_base = len(self.json["images"]), len(self.json["samplers"])
        tex_base, mat_base = len(self.json["textures"]), len(self.json["materials"])
        mesh_base = len(self.json["meshes"])
        while len(self.bin) % 4:
            self.bin.append(0)
        bin_base = len(self.bin)
        self.bin += glb.bin
        for v in j.get("bufferViews", []):
            v = dict(v)
            if v.get("buffer", 0) != 0:
                raise SystemExit("a model with more than one buffer is not supported")
            v["byteOffset"] = v.get("byteOffset", 0) + bin_base
            self.json["bufferViews"].append(v)
        for a in j.get("accessors", []):
            a = dict(a)
            if "bufferView" in a:
                a["bufferView"] += view_base
            self.json["accessors"].append(a)
        for im in j.get("images", []):
            im = dict(im)
            if "bufferView" in im:
                im["bufferView"] += view_base
            self.json["images"].append(im)
        self.json["samplers"] += [dict(s) for s in j.get("samplers", [])]
        for t in j.get("textures", []):
            t = dict(t)
            if "source" in t:
                t["source"] += img_base
            if "sampler" in t:
                t["sampler"] += smp_base
            self.json["textures"].append(t)

        def retex(o):
            if isinstance(o, dict):
                return {k: (v + tex_base if k == "index" and isinstance(v, int) else retex(v)) for k, v in o.items()}
            if isinstance(o, list):
                return [retex(x) for x in o]
            return o
        self.json["materials"] += [retex(m) for m in j.get("materials", [])]
        for m in j.get("meshes", []):
            m = json.loads(json.dumps(m))
            for p in m["primitives"]:
                p["attributes"] = {k: v + acc_base for k, v in p["attributes"].items()}
                if "indices" in p:
                    p["indices"] += acc_base
                if "material" in p:
                    p["material"] += mat_base
            self.json["meshes"].append(m)
        return list(range(mesh_base, len(self.json["meshes"])))

    def write(self, path):
        for k in ("textures", "images", "samplers", "materials"):
            if not self.json[k]:
                del self.json[k]
        while len(self.bin) % 4:
            self.bin.append(0)
        self.json["buffers"][0]["byteLength"] = len(self.bin)
        j = json.dumps(self.json, separators=(",", ":")).encode()
        j += b" " * (-len(j) % 4)
        body = struct.pack("<II", len(j), 0x4E4F534A) + j + struct.pack("<II", len(self.bin), 0x004E4942) + bytes(self.bin)
        with open(path, "wb") as f:
            f.write(struct.pack("<III", 0x46546C67, 2, 12 + len(body)) + body)


def model_size(glb):
    lo, hi = [math.inf] * 3, [-math.inf] * 3
    for m in range(len(glb.json.get("meshes", []))):
        for p in glb.json["meshes"][m]["primitives"]:
            a = glb.json["accessors"][p["attributes"]["POSITION"]]
            lo = [min(x, y) for x, y in zip(lo, a["min"])]
            hi = [max(x, y) for x, y in zip(hi, a["max"])]
    return lo, hi


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("pickmap")
    ap.add_argument("manifest")
    ap.add_argument("out")
    ap.add_argument("--catalog", help="catalog.json / catalogue.json: product -> model id")
    ap.add_argument("--fit", action="store_true", help="scale each pack to its facing's box")
    a = ap.parse_args()

    pm = json.load(open(a.pickmap, encoding="utf-8"))
    man = json.load(open(a.manifest, encoding="utf-8"))
    base = os.path.dirname(os.path.abspath(a.manifest))
    files = {p["id"]: os.path.join(base, p["file"]) for p in man.get("products", [])}
    model_of = {}
    if a.catalog:
        for p in json.load(open(a.catalog, encoding="utf-8")).get("products", []):
            model_of[p["id"]] = p.get("model", p["id"])

    b = Builder()
    meshes, sizes, missing, warned, count = {}, {}, set(), set(), {}
    for f in pm["facings"]:
        pid = pm["products"][f[0] - 1]
        mid = model_of.get(pid, pid)
        if mid not in meshes:
            if mid not in files:
                missing.add(mid)
                continue
            g = Glb(files[mid])
            if any(k in n for n in g.json.get("nodes", []) for k in ("translation", "rotation", "scale", "matrix")):
                raise SystemExit(f"{files[mid]}: has node transforms (models/FORMAT.md rule 6)")
            meshes[mid] = b.add_model(g)
            sizes[mid] = model_size(g)
        x, y, z, hx, hy, hz, yaw, out = f[1:9]
        lo, hi = sizes[mid]
        w, h, d = hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]       # glTF x (width), y (height), z (depth)
        scale = None
        if a.fit:
            scale = [2 * hx / w if w else 1, 2 * hz / h if h else 1, 2 * hy / d if d else 1]
        elif mid not in warned and (abs(w - 2 * hx) > 0.1 * w or abs(h - 2 * hz) > 0.1 * h or abs(d - 2 * hy) > 0.1 * d):
            warned.add(mid)
            print(f"note: {mid} is {w:.3f} x {d:.3f} x {h:.3f} m, its facings {2 * hx:.3f} x {2 * hy:.3f} x {2 * hz:.3f} m (--fit scales it)")
        count[pid] = count.get(pid, 0) + 1
        t = math.radians(yaw)
        node = {"name": f"pick.{pid}.{count[pid]:03d}", "extras": {"product": pid, "faces": FACES[out]},
                # store (x, y, z - hz) is the base's centre: glTF (x, z, -y); yaw about store +Z = about glTF +Y
                "translation": [x, z - hz - (lo[1] * (scale[1] if scale else 1)), -y],
                "rotation": [0.0, math.sin(t / 2), 0.0, math.cos(t / 2)]}
        if scale:
            node["scale"] = scale
        ms = meshes[mid]
        if len(ms) == 1:
            node["mesh"] = ms[0]
        else:
            node["children"] = []
            for m in ms:
                b.json["nodes"].append({"mesh": m})
                node["children"].append(len(b.json["nodes"]) - 1)
        b.json["nodes"].append(node)
        b.json["scenes"][0]["nodes"].append(len(b.json["nodes"]) - 1)
    if missing:
        raise SystemExit("models not in the manifest: " + ", ".join(sorted(missing)) + " (a catalogue 'model' field maps a product to one)")
    b.write(a.out)
    print(f"written {a.out}: {sum(count.values())} packs of {len(count)} products, {len(meshes)} models")


if __name__ == "__main__":
    main()
