#!/usr/bin/env python3
"""Take the texture out of .glb files: writes <out>/<name>.jpg (or .png). Standard library only.

For engines that want a mesh and its picture as two uploads (Roblox: a MeshPart's TextureID is its own Image
asset).

  python3 models/tools/glb_texture.py assets/goods/*.glb --out textures/
"""
from __future__ import annotations

import json
import struct
import sys
from pathlib import Path


def texture_of(path):
    b = Path(path).read_bytes()
    off, js, binc = 12, None, b""
    while off < len(b):
        clen, ctype = struct.unpack_from("<I4s", b, off)
        if ctype == b"JSON":
            js = json.loads(b[off + 8: off + 8 + clen])
        elif ctype == b"BIN\x00":
            binc = b[off + 8: off + 8 + clen]
        off += 8 + clen
    if not js or not js.get("images"):
        return None, None
    im = js["images"][0]
    if "bufferView" not in im:
        return None, None
    bv = js["bufferViews"][im["bufferView"]]
    data = binc[bv.get("byteOffset", 0): bv.get("byteOffset", 0) + bv["byteLength"]]
    return data, ".png" if im.get("mimeType") == "image/png" else ".jpg"


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0 if argv else 2
    out = Path("textures")
    if "--out" in argv:
        i = argv.index("--out")
        out = Path(argv[i + 1])
        argv = argv[:i] + argv[i + 2:]
    out.mkdir(parents=True, exist_ok=True)
    n = 0
    for p in argv:
        data, ext = texture_of(p)
        if data is None:
            print(f"{p}: no embedded picture", file=sys.stderr)
            continue
        dst = out / (Path(p).stem + ext)
        dst.write_bytes(data)
        n += 1
        print(dst)
    return 0 if n == len(argv) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
