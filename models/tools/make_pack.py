# /// script
# requires-python = ">=3.10"
# dependencies = ["pillow>=10.1", "numpy>=1.26"]
# ///
"""Pack-model builder: a packshot picture + a kind + a size -> one game-ready .glb.

One product:
  uv run models/tools/make_pack.py --picture cola.png --kind can --size 66x66x115 [--id cola-033] [--out my-models]

A list of products (JSON, see models/README.md):
  uv run models/tools/make_pack.py --list goods.json --out my-models [--only id1,id2] [--manifest]

--size is W x D x H in millimetres: W across the front, D front to back, H height.
Kinds: can, bottle, bag, pouch, bar, box, carton, tub, tube, roll, lollipop
       (also: cup = tub, flowpack = bar, glass = bottle with a glassy finish).

Every file: one mesh, one material, one 512 px JPEG texture, at most 4,000 triangles, metres, base at y = 0,
centred, printed front toward +Z. Also writes <out>/renders/<id>.png (a preview) and, with --textures,
<out>/textures/<id>.jpg (the texture on its own, for engines that take a mesh and a picture separately).
No Blender needed: Python 3.10+, Pillow and numpy.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.dont_write_bytecode = True

from glb import load_mesh, write_glb  # noqa: E402
from shapes import build, kind_name  # noqa: E402
from texture import load_packshot  # noqa: E402

TRI_MAX = 4000


def parse_size(v):
    """'66x66x115' (mm) or [66, 66, 115] (mm) -> (W, D, H) in metres."""
    if isinstance(v, str):
        parts = v.lower().replace("mm", "").replace("*", "x").split("x")
        v = [float(p) for p in parts]
    if len(v) != 3 or min(v) <= 0:
        raise ValueError(f"size must be three positive numbers W x D x H in mm, got {v!r}")
    return tuple(float(x) / 1000 for x in v)


def finish(pos, nrm, dims):
    """Centre on x / z, base at y = 0, exactly at dims (W, D, H)."""
    lo, hi = pos.min(0), pos.max(0)
    size = hi - lo
    want = np.array([dims[0], dims[2], dims[1]])          # glTF x = W, y = H, z = D
    sc = np.where(size > 1e-9, want / np.maximum(size, 1e-9), 1.0)
    ctr = np.array([(lo[0] + hi[0]) / 2, lo[1], (lo[2] + hi[2]) / 2])
    pos = (pos - ctr) * sc
    nrm = nrm / sc
    nrm /= np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-12)
    return pos, nrm, sc


def make_one(p, base: Path, out: Path, renders: Path | None, textures: Path | None, render_size=512,
             render_format="png"):
    pid = p["id"]
    pic = Path(p["picture"])
    if not pic.is_absolute():
        pic = base / pic
    dims = parse_size(p["size_mm"]) if "size_mm" in p else tuple(float(x) for x in p["dims"])
    opt = dict(p.get("options", {}))
    im = load_packshot(pic, key=opt.get("key", "auto"), turn=opt.get("turn", 0))
    mb, atlas, rough = build(im, dims, p["kind"], opt)
    pos, nrm, uv, tri = mb.arrays()
    pos, nrm, sc = finish(pos, nrm, dims)
    if len(tri) > TRI_MAX:
        raise ValueError(f"{pid}: {len(tri)} triangles, more than {TRI_MAX}")
    jpg = atlas.jpeg()
    glb = out / f"{pid}.glb"
    nbytes = write_glb(glb, pid, pos, nrm, uv, tri, jpg, roughness=rough)
    if textures:
        textures.mkdir(parents=True, exist_ok=True)
        (textures / f"{pid}.jpg").write_bytes(jpg)
    rpath = None
    if renders:
        from render import render
        renders.mkdir(parents=True, exist_ok=True)
        rpath = renders / f"{pid}.{render_format}"
        pic_out = render(load_mesh(glb), render_size)
        pic_out.save(rpath, quality=88) if render_format == "jpg" else pic_out.save(rpath)
    return {"id": pid, "kind": kind_name(p["kind"]), "file": glb, "render": rpath, "triangles": int(len(tri)),
            "bytes": nbytes, "sha256": hashlib.sha256(glb.read_bytes()).hexdigest(),
            "dims": [round(d, 4) for d in dims], "fix": [round(float(s), 3) for s in sc]}


def manifest_entry(p, r, root: Path, licence=None):
    """One products[] entry in the kit's manifest format (models/FORMAT.md)."""
    e = {
        "id": r["id"],
        "brand": p.get("brand"),
        "name": p.get("name") or {"en": r["id"]},
        "size": p.get("size", ""),
        "kind": r["kind"],
        "dims": r["dims"],
        "file": Path(r["file"]).resolve().relative_to(root.resolve()).as_posix(),
        "render": Path(r["render"]).resolve().relative_to(root.resolve()).as_posix() if r["render"] else None,
        "triangles": r["triangles"],
        "bytes": r["bytes"],
        "sha256": r["sha256"],
        "source": {"picture": p.get("picture_ref", p["picture"]), "made_by": p.get("made_by", "make_pack.py")},
        "age_18": bool(p.get("age_18", False)),
    }
    for k in ("price", "tags", "options"):
        if k in p:
            e[k] = p[k]
    if licence:
        e["licence"] = licence
    return e


def main(argv=None):
    ap = argparse.ArgumentParser(description="Packshot + kind + size -> one .glb",
                                 formatter_class=argparse.RawDescriptionHelpFormatter, epilog=__doc__)
    ap.add_argument("--picture", help="packshot: PNG with transparency, or a JPG/PNG on a plain background")
    ap.add_argument("--kind", help="can, bottle, bag, pouch, bar, box, carton, tub, tube, roll, lollipop")
    ap.add_argument("--size", help="W x D x H in mm, e.g. 66x66x115")
    ap.add_argument("--id", help="file name (default: the picture's name)")
    ap.add_argument("--glass", action="store_true", help="bottle: glassy finish")
    ap.add_argument("--list", help="JSON list of products (see models/README.md)")
    ap.add_argument("--only", help="with --list: comma-separated ids")
    ap.add_argument("--out", default="out", help="folder for the .glb files (default: out)")
    ap.add_argument("--renders", help="folder for preview pictures (default: <out>/renders)")
    ap.add_argument("--no-render", action="store_true", help="skip the preview pictures")
    ap.add_argument("--render-size", type=int, default=512)
    ap.add_argument("--render-format", choices=["png", "jpg"], default="png")
    ap.add_argument("--textures", action="store_true", help="also write <out>/textures/<id>.jpg")
    ap.add_argument("--manifest", nargs="?", const="", default=None,
                    help="write a manifest (default <out>/manifest.json) in the format of models/FORMAT.md")
    ap.add_argument("--manifest-root", help="paths in the manifest are relative to this folder (default: its own)")
    a = ap.parse_args(argv)

    if a.list:
        lp = Path(a.list)
        doc = json.loads(lp.read_text(encoding="utf-8"))
        prods = doc["products"] if isinstance(doc, dict) else doc
        base = lp.parent
        if a.only:
            want = set(a.only.split(","))
            prods = [p for p in prods if p["id"] in want]
    elif a.picture and a.kind and a.size:
        prods = [{"id": a.id or Path(a.picture).stem, "picture": str(Path(a.picture).resolve()), "kind": a.kind,
                  "size_mm": a.size, "options": {"material": "glass"} if a.glass else {}}]
        base = Path.cwd()
    else:
        ap.error("give --picture, --kind and --size, or --list")
    out = Path(a.out)
    renders = None if a.no_render else Path(a.renders) if a.renders else out / "renders"
    textures = out / "textures" if a.textures else None
    rep, entries, failed = [], [], 0
    for p in prods:
        try:
            r = make_one(p, base, out, renders, textures, a.render_size, a.render_format)
        except Exception as e:      # noqa: BLE001
            failed += 1
            print(f"FAILED {p.get('id')}: {e}", file=sys.stderr)
            continue
        rep.append(r)
        fix = "" if all(abs(s - 1) < 0.005 for s in r["fix"]) else "  (stretched " + " x ".join(map(str, r["fix"])) + ")"
        print(f"{r['id']:32s} {r['kind']:9s} {r['triangles']:5d} tris {r['bytes'] // 1024:4d} KB  {r['file']}{fix}")
        if a.manifest is not None:
            entries.append((p, r))
    if a.manifest is not None:
        mp = Path(a.manifest) if a.manifest else out / "manifest.json"
        root = Path(a.manifest_root) if a.manifest_root else mp.parent
        doc = {"note": "Pack models made with open77-shop-kit models/tools/make_pack.py.",
               "count": len(entries), "products": [manifest_entry(p, r, root) for p, r in entries]}
        mp.parent.mkdir(parents=True, exist_ok=True)
        mp.write_text(json.dumps(doc, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"manifest {mp}")
    print(f"built {len(rep)} / {len(prods)}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
