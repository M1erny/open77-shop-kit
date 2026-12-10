# /// script
# requires-python = ">=3.10"
# dependencies = ["pillow>=10.1", "numpy>=1.26"]
# ///
"""Write a manifest.json (models/FORMAT.md) for a folder of models, and draw any missing preview pictures.

  uv run models/tools/manifest.py --list goods.json --models goods [--scan produce --scan-kind produce] \
      --renders renders --out manifest.json [--licence CC0-1.0]

--list    a product list (the JSON make_pack.py reads): names, sizes and kinds come from it, the file is
          <models>/<id>.glb
--scan    every .glb in a folder; the size is read from the file, the name made from the file name
--renders preview pictures are <renders>/<id>.jpg; missing ones are drawn (256 px)
Paths in the manifest are relative to the manifest's own folder.
"""
from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.dont_write_bytecode = True
from glb import load_mesh  # noqa: E402


def facts(path: Path):
    m = load_mesh(path)
    lo, hi = m["pos"].min(0), m["pos"].max(0)
    size = hi - lo
    b = path.read_bytes()
    return {"dims": [round(float(size[0]), 4), round(float(size[2]), 4), round(float(size[1]), 4)],
            "triangles": int(len(m["tri"])), "bytes": len(b), "sha256": hashlib.sha256(b).hexdigest()}, m


def rel(p: Path, root: Path):
    return p.resolve().relative_to(root.resolve()).as_posix()


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--list")
    ap.add_argument("--models")
    ap.add_argument("--scan", action="append", default=[])
    ap.add_argument("--scan-kind", default="other")
    ap.add_argument("--scan-made-by", default="unknown", help="what to write as source.made_by for scanned files")
    ap.add_argument("--renders")
    ap.add_argument("--render-size", type=int, default=256)
    ap.add_argument("--licence")
    ap.add_argument("--note", default="Pack models in the open77-shop-kit manifest format (models/FORMAT.md).")
    ap.add_argument("--out", default="manifest.json")
    a = ap.parse_args(argv)
    out = Path(a.out)
    root = out.parent
    renders = Path(a.renders) if a.renders else None
    entries = []

    def picture(pid, mesh):
        if not renders:
            return None
        rp = renders / f"{pid}.jpg"
        if not rp.exists():
            from render import render
            renders.mkdir(parents=True, exist_ok=True)
            render(mesh, a.render_size).save(rp, quality=88)
            print(f"render {rp}")
        return rel(rp, root)

    if a.list:
        lp = Path(a.list)
        doc = json.loads(lp.read_text(encoding="utf-8"))
        models = Path(a.models) if a.models else lp.parent
        for p in doc["products"] if isinstance(doc, dict) else doc:
            f = models / f"{p['id']}.glb"
            if not f.exists():
                print(f"missing {f}", file=sys.stderr)
                continue
            fa, mesh = facts(f)
            if "size_mm" in p:          # the size asked for, so check_glb.py compares the file with it
                mm = p["size_mm"]
                mm = [float(v) for v in mm.lower().replace("mm", "").split("x")] if isinstance(mm, str) else mm
                dims = [round(v / 1000, 4) for v in mm]
            else:
                dims = p.get("dims") or fa["dims"]
            e = {"id": p["id"], "brand": p.get("brand"), "name": p.get("name") or {"en": p["id"]},
                 "size": p.get("size", ""), "kind": p["kind"], "dims": dims, "file": rel(f, root),
                 "render": picture(p["id"], mesh), "triangles": fa["triangles"], "bytes": fa["bytes"],
                 "sha256": fa["sha256"],
                 "source": {"picture": rel(lp.parent / p["picture"], root) if "picture" in p else None,
                            "made_by": "models/tools/make_label.py + make_pack.py" if "label" in p
                            else "models/tools/make_pack.py"},
                 "age_18": bool(p.get("age_18", False))}
            for k in ("tags", "price"):
                if k in p:
                    e[k] = p[k]
            entries.append(e)
    for d in a.scan:
        for f in sorted(Path(d).glob("*.glb")):
            fa, mesh = facts(f)
            name = f.stem.replace("-", " ").replace("_", " ")
            entries.append({"id": f.stem, "brand": None, "name": {"en": name[:1].upper() + name[1:]}, "size": "",
                            "kind": a.scan_kind, "dims": fa["dims"], "file": rel(f, root),
                            "render": picture(f.stem, mesh), "triangles": fa["triangles"], "bytes": fa["bytes"],
                            "sha256": fa["sha256"], "source": {"picture": None, "made_by": a.scan_made_by},
                            "age_18": False})
    ids = [e["id"] for e in entries]
    dup = {i for i in ids if ids.count(i) > 1}
    if dup:
        sys.exit(f"duplicate ids: {', '.join(sorted(dup))}")
    doc = {"note": a.note, "updated": datetime.date.today().isoformat(), "count": len(entries)}
    if a.licence:
        doc["licence"] = a.licence
    doc["products"] = entries
    out.write_text(json.dumps(doc, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"manifest {out}: {len(entries)} models")


if __name__ == "__main__":
    main()
