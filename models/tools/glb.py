"""Read and write small glTF 2.0 binaries (.glb) with the standard library and numpy.

write_glb() makes the kind of file the kit ships: one node, one mesh, one primitive (triangles), one opaque
material with one embedded JPEG colour texture. read_glb() returns the JSON and the binary chunk of any .glb.
"""
from __future__ import annotations

import json
import struct
from pathlib import Path

import numpy as np

GENERATOR = "open77-shop-kit models/tools/make_pack.py"


def _pad(b: bytes, fill: bytes = b"\x00") -> bytes:
    return b + fill * ((4 - len(b) % 4) % 4)


def write_glb(path, name: str, pos, nrm, uv, tri, jpeg: bytes, roughness: float = 0.5, extras: dict | None = None):
    """pos, nrm: (n, 3) float; uv: (n, 2) float, (0, 0) = top left of the picture; tri: (m, 3) int."""
    pos = np.ascontiguousarray(pos, dtype="<f4")
    nrm = np.ascontiguousarray(nrm, dtype="<f4")
    uv = np.ascontiguousarray(uv, dtype="<f4")
    idx = np.ascontiguousarray(tri, dtype="<u2" if len(pos) < 65536 else "<u4").reshape(-1)
    blobs, views = [], []
    off = 0

    def view(data: bytes, target=None):
        nonlocal off
        v = {"buffer": 0, "byteOffset": off, "byteLength": len(data)}
        if target:
            v["target"] = target
        views.append(v)
        blobs.append(_pad(data))
        off += len(blobs[-1])
        return len(views) - 1

    v_pos = view(pos.tobytes(), 34962)
    v_nrm = view(nrm.tobytes(), 34962)
    v_uv = view(uv.tobytes(), 34962)
    v_idx = view(idx.tobytes(), 34963)
    v_img = view(jpeg)
    acc = [
        {"bufferView": v_pos, "componentType": 5126, "count": len(pos), "type": "VEC3",
         "min": [float(x) for x in pos.min(0)], "max": [float(x) for x in pos.max(0)]},
        {"bufferView": v_nrm, "componentType": 5126, "count": len(nrm), "type": "VEC3"},
        {"bufferView": v_uv, "componentType": 5126, "count": len(uv), "type": "VEC2"},
        {"bufferView": v_idx, "componentType": 5123 if idx.dtype == np.dtype("<u2") else 5125,
         "count": int(idx.size), "type": "SCALAR"},
    ]
    doc = {
        "asset": {"version": "2.0", "generator": GENERATOR},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"mesh": 0, "name": name}],
        "meshes": [{"name": name, "primitives": [{
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}, "indices": 3, "material": 0, "mode": 4}]}],
        "materials": [{"name": name, "pbrMetallicRoughness": {
            "baseColorTexture": {"index": 0}, "metallicFactor": 0.0, "roughnessFactor": float(roughness)}}],
        "textures": [{"sampler": 0, "source": 0}],
        "samplers": [{"magFilter": 9729, "minFilter": 9987, "wrapS": 33071, "wrapT": 33071}],
        "images": [{"bufferView": v_img, "mimeType": "image/jpeg", "name": name}],
        "accessors": acc,
        "bufferViews": views,
        "buffers": [{"byteLength": off}],
    }
    if extras:
        doc["nodes"][0]["extras"] = extras
    js = _pad(json.dumps(doc, separators=(",", ":")).encode("utf-8"), b" ")
    binc = b"".join(blobs)
    out = struct.pack("<4sII", b"glTF", 2, 12 + 8 + len(js) + 8 + len(binc))
    out += struct.pack("<I4s", len(js), b"JSON") + js + struct.pack("<I4s", len(binc), b"BIN\x00") + binc
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_bytes(out)
    return len(out)


CT = {5120: ("b", 1), 5121: ("B", 1), 5122: ("h", 2), 5123: ("H", 2), 5125: ("I", 4), 5126: ("f", 4)}
NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}


def read_glb(path):
    """-> (json dict, binary chunk bytes, file size)."""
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
    """One accessor as a numpy array (count, components)."""
    a = js["accessors"][i]
    bv = js["bufferViews"][a["bufferView"]]
    fmt, size = CT[a["componentType"]]
    n = NCOMP[a["type"]]
    stride = bv.get("byteStride") or size * n
    base = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    dt = np.dtype("<" + fmt)
    if stride == size * n:
        arr = np.frombuffer(binc, dtype=dt, count=a["count"] * n, offset=base)
    else:
        rows = [np.frombuffer(binc, dtype=dt, count=n, offset=base + k * stride) for k in range(a["count"])]
        arr = np.concatenate(rows) if rows else np.zeros(0, dt)
    arr = arr.reshape(a["count"], n).astype(np.float64 if fmt == "f" else np.int64)
    if a.get("normalized") and fmt != "f":
        arr = arr / float(2 ** (8 * size) - 1)
    return arr


def image_bytes(js, binc, i=0):
    """The bytes and mime type of image i (embedded through a bufferView)."""
    im = js["images"][i]
    bv = js["bufferViews"][im["bufferView"]]
    o = bv.get("byteOffset", 0)
    return binc[o: o + bv["byteLength"]], im.get("mimeType", "")


def load_mesh(path):
    """Every triangle primitive of a .glb, merged, with node transforms applied (translation / rotation / scale /
    matrix, one level deep is enough for the kit's files but the full tree is walked).
    -> dict(pos (n, 3), nrm (n, 3) or None, uv (n, 2) or None, tri (m, 3), image bytes or None, js)."""
    js, binc, _ = read_glb(path)
    P, N, U, T = [], [], [], []
    base = 0

    def mat_of(node):
        if "matrix" in node:
            return np.array(node["matrix"], dtype=np.float64).reshape(4, 4).T
        m = np.eye(4)
        t = node.get("translation", [0, 0, 0])
        x, y, z, w = node.get("rotation", [0, 0, 0, 1])
        s = node.get("scale", [1, 1, 1])
        r = np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                      [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                      [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])
        m[:3, :3] = r * np.array(s)[None, :]
        m[:3, 3] = t
        return m

    def walk(ni, parent):
        nonlocal base
        node = js["nodes"][ni]
        m = parent @ mat_of(node)
        if "mesh" in node:
            for prim in js["meshes"][node["mesh"]]["primitives"]:
                if prim.get("mode", 4) != 4:
                    continue
                p = accessor(js, binc, prim["attributes"]["POSITION"])
                p = (np.c_[p, np.ones(len(p))] @ m.T)[:, :3]
                P.append(p)
                if "NORMAL" in prim["attributes"]:
                    n = accessor(js, binc, prim["attributes"]["NORMAL"]) @ np.linalg.inv(m[:3, :3])
                    N.append(n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12))
                else:
                    N.append(np.zeros_like(p))
                U.append(accessor(js, binc, prim["attributes"]["TEXCOORD_0"]) if "TEXCOORD_0" in prim["attributes"]
                         else np.zeros((len(p), 2)))
                idx = (accessor(js, binc, prim["indices"]).reshape(-1) if "indices" in prim
                       else np.arange(len(p)))
                T.append(idx.reshape(-1, 3) + base)
                base += len(p)
        for c in node.get("children", []):
            walk(c, m)

    scene = js.get("scenes", [{"nodes": list(range(len(js.get("nodes", []))))}])[js.get("scene", 0)]
    for ni in scene["nodes"]:
        walk(ni, np.eye(4))
    img = image_bytes(js, binc, 0)[0] if js.get("images") else None
    return {"pos": np.concatenate(P), "nrm": np.concatenate(N), "uv": np.concatenate(U),
            "tri": np.concatenate(T).astype(np.int64), "image": img, "js": js}
