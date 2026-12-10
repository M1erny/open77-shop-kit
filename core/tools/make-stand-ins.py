#!/usr/bin/env python3
"""Plain stand-in models for a shop you are still planning: a coloured box, can or bottle per product, at the
product's real size, with a band of a second colour where the label would be. No text, no marks.

They follow the kit's model layout (metres, base at y = 0, centred, front towards glTF +Z, one mesh, one material,
one picture) so every engine places them exactly where the real models go later. Swap them for real models by
pointing the engines at another manifest with the same ids. Their picture is a small PNG, not the 512 px JPEG
models/FORMAT.md asks of library models: stand-ins are for planning, not for the library.

  python3 core/tools/make-stand-ins.py core/examples/corner24/stand-ins.json <out-dir>

Writes <out-dir>/<id>.glb and <out-dir>/manifest.json (the model manifest). Standard library only.
"""
from __future__ import annotations

import hashlib
import json
import math
import struct
import sys
import zlib
from pathlib import Path

SIDES = 20          # round packs: sides of the cylinder
PICTURE = 64        # the picture is PICTURE x PICTURE pixels


def png(width: int, height: int, rows) -> bytes:
    raw = b"".join(b"\0" + bytes(row) for row in rows)
    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def rgb(hexcolour: str) -> tuple[int, int, int]:
    h = hexcolour.lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def picture(main: str, band: str) -> bytes:
    """Main colour, a band across the middle third (the label), and a thin light line under it."""
    a, b = rgb(main), rgb(band)
    rows = []
    for y in range(PICTURE):
        colour = b if PICTURE // 3 <= y < 2 * PICTURE // 3 else a
        if y == 2 * PICTURE // 3:
            colour = tuple(min(255, c + 70) for c in a)
        rows.append([v for _ in range(PICTURE) for v in colour])
    return png(PICTURE, PICTURE, rows)


def box(w: float, d: float, h: float):
    """24 vertices, flat faces, each face showing the whole picture (top of the picture at the top)."""
    x, z = w / 2, d / 2
    faces = [  # (normal, four corners counter-clockwise seen from outside, starting bottom-left)
        ((0, 0, 1), [(-x, 0, z), (x, 0, z), (x, h, z), (-x, h, z)]),
        ((0, 0, -1), [(x, 0, -z), (-x, 0, -z), (-x, h, -z), (x, h, -z)]),
        ((1, 0, 0), [(x, 0, z), (x, 0, -z), (x, h, -z), (x, h, z)]),
        ((-1, 0, 0), [(-x, 0, -z), (-x, 0, z), (-x, h, z), (-x, h, -z)]),
        ((0, 1, 0), [(-x, h, z), (x, h, z), (x, h, -z), (-x, h, -z)]),
        ((0, -1, 0), [(-x, 0, -z), (x, 0, -z), (x, 0, z), (-x, 0, z)]),
    ]
    pos, nor, uv, idx = [], [], [], []
    for normal, corners in faces:
        base = len(pos)
        pos += corners
        nor += [normal] * 4
        uv += [(0, 1), (1, 1), (1, 0), (0, 0)]
        idx += [base, base + 1, base + 2, base, base + 2, base + 3]
    return pos, nor, uv, idx


def cylinder(w: float, d: float, h: float, neck: float = 0.0):
    """A can (neck 0) or a bottle (the top `neck` share of the height narrows to a third of the width)."""
    rx, rz = w / 2, d / 2
    rings = [(0.0, 1.0), (h * (1 - neck), 1.0), (h, 0.35 if neck else 1.0)] if neck else [(0.0, 1.0), (h, 1.0)]
    pos, nor, uv, idx = [], [], [], []
    for y, k in rings:
        for s in range(SIDES + 1):
            # Start at the back (the picture's seam) and go round: the front (+Z) is the middle of the picture.
            a = math.pi + 2 * math.pi * s / SIDES
            pos.append((math.sin(a) * rx * k, y, math.cos(a) * rz * k))
            nor.append((math.sin(a), 0.0, math.cos(a)))
            uv.append((s / SIDES, 1 - y / h))
    row = SIDES + 1
    for ring in range(len(rings) - 1):
        for s in range(SIDES):
            a, b = ring * row + s, ring * row + s + 1
            c, e = a + row, b + row
            idx += [a, b, e, a, e, c]
    for y, k, up in ((0.0, rings[0][1], False), (h, rings[-1][1], True)):
        centre = len(pos)
        pos.append((0.0, y, 0.0))
        nor.append((0.0, 1.0 if up else -1.0, 0.0))
        uv.append((0.02, 0.02))
        first = len(pos)
        for s in range(SIDES):
            a = 2 * math.pi * s / SIDES
            pos.append((math.sin(a) * rx * k, y, math.cos(a) * rz * k))
            nor.append((0.0, 1.0 if up else -1.0, 0.0))
            uv.append((0.02, 0.02))
        for s in range(SIDES):
            a, b = first + s, first + (s + 1) % SIDES
            idx += [centre, a, b] if up else [centre, b, a]
    return pos, nor, uv, idx


def glb(name: str, mesh, image: bytes) -> bytes:
    pos, nor, uv, idx = mesh
    blobs, views, accessors = [], [], []

    def add(data: bytes, target=None):
        offset = sum(len(b) for b in blobs)
        blobs.append(data + b"\0" * ((4 - len(data) % 4) % 4))
        view = {"buffer": 0, "byteOffset": offset, "byteLength": len(data)}
        if target:
            view["target"] = target
        views.append(view)
        return len(views) - 1

    def floats(rows, kind):
        flat = [v for r in rows for v in r]
        view = add(struct.pack("<%df" % len(flat), *flat), 34962)
        acc = {"bufferView": view, "componentType": 5126, "count": len(rows), "type": kind}
        if kind == "VEC3":
            acc["min"] = [min(r[i] for r in rows) for i in range(3)]
            acc["max"] = [max(r[i] for r in rows) for i in range(3)]
        accessors.append(acc)
        return len(accessors) - 1

    p, n, t = floats(pos, "VEC3"), floats(nor, "VEC3"), floats(uv, "VEC2")
    view = add(struct.pack("<%dH" % len(idx), *idx), 34963)
    accessors.append({"bufferView": view, "componentType": 5123, "count": len(idx), "type": "SCALAR"})
    image_view = add(image)
    doc = {
        "asset": {"version": "2.0", "generator": "open77-shop-kit make-stand-ins.py"},
        "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"name": name, "mesh": 0}],
        "meshes": [{"name": name, "primitives": [{"attributes": {"POSITION": p, "NORMAL": n, "TEXCOORD_0": t}, "indices": len(accessors) - 1, "material": 0}]}],
        "materials": [{"name": name, "pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicFactor": 0.0, "roughnessFactor": 0.6}}],
        "textures": [{"sampler": 0, "source": 0}], "samplers": [{"magFilter": 9729, "minFilter": 9987}],
        "images": [{"bufferView": image_view, "mimeType": "image/png"}],
        "accessors": accessors, "bufferViews": views,
    }
    binary = b"".join(blobs)
    doc["buffers"] = [{"byteLength": len(binary)}]
    js = json.dumps(doc, separators=(",", ":")).encode()
    js += b" " * ((4 - len(js) % 4) % 4)
    total = 12 + 8 + len(js) + 8 + len(binary)
    return (struct.pack("<III", 0x46546C67, 2, total) + struct.pack("<II", len(js), 0x4E4F534A) + js
            + struct.pack("<II", len(binary), 0x004E4942) + binary)


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__.strip().splitlines()[-4].strip())
        return 2
    spec = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    out = Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    entries = []
    for item in spec["products"]:
        w, d, h = item["dims"]
        kind = item.get("kind", "box")
        mesh = cylinder(w, d, h, 0.3) if kind == "bottle" else cylinder(w, d, h) if kind in ("can", "cup") else box(w, d, h)
        data = glb(item["id"], mesh, picture(item.get("colour", "#d0d4da"), item.get("band", "#3a6ea5")))
        (out / f"{item['id']}.glb").write_bytes(data)
        entry = {"id": item["id"], "name": item["name"], "kind": kind, "dims": [w, d, h], "file": f"{item['id']}.glb",
                 "triangles": len(mesh[3]) // 3, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest(),
                 "age_18": bool(item.get("age_18", False)), "licence": "CC0-1.0", "tags": ["stand-in"],
                 "colour": item.get("colour", "#d0d4da").lower(), "band": item.get("band", "#3a6ea5").lower()}
        entries.append(entry)
    manifest = {"format": "shop-kit-models/1",
                "note": "Plain stand-ins made by core/tools/make-stand-ins.py: coloured shapes at the products' real sizes, no text or marks. CC0.",
                "count": len(entries), "licence": "CC0-1.0", "products": entries}
    (out / "manifest.json").write_text(json.dumps(manifest, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"{out}: {len(entries)} stand-in models and manifest.json")
    return 0


if __name__ == "__main__":
    sys.exit(main())
