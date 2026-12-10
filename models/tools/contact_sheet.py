# /// script
# requires-python = ">=3.10"
# dependencies = ["pillow>=10.1", "numpy>=1.26"]
# ///
"""Contact sheet: many preview pictures on one page, each labelled, to look a batch over at once.

  uv run models/tools/contact_sheet.py renders/*.png --out contact-sheet.jpg [--cols 8] [--cell 220]
  uv run models/tools/contact_sheet.py --manifest assets/manifest.json --out sheet.jpg [--kind can,bottle]

With --manifest the labels come from the manifest (name and size) and missing renders are drawn from the
.glb files.
"""
from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.dont_write_bytecode = True


def font(size):
    try:
        return ImageFont.load_default(size)
    except TypeError:                      # Pillow < 10.1
        return ImageFont.load_default()


def fit(draw, text, f, w):
    while text and draw.textlength(text, font=f) > w:
        text = text[:-2] + "…" if len(text) > 2 else ""
    return text


def sheet(items, out, cols=8, cell=220, title=None):
    """items: [(picture path or PIL image, line1, line2)]."""
    rows = math.ceil(len(items) / cols)
    lab = int(cell * 0.2)
    head = int(cell * 0.28) if title else 0
    W, H = cols * cell, head + rows * (cell + lab)
    page = Image.new("RGB", (W, H), (236, 237, 239))
    d = ImageDraw.Draw(page)
    f1, f2 = font(max(11, cell // 15)), font(max(10, cell // 18))
    if title:
        d.text((cell * 0.1, head * 0.28), title, fill=(30, 30, 34), font=font(max(14, int(head * 0.42))))
    for n, (pic, l1, l2) in enumerate(items):
        x, y = (n % cols) * cell, head + (n // cols) * (cell + lab)
        im = pic if isinstance(pic, Image.Image) else Image.open(pic).convert("RGB")
        page.paste(im.resize((cell - 6, cell - 6), Image.LANCZOS), (x + 3, y + 3))
        d.text((x + 6, y + cell), fit(d, l1, f1, cell - 10), fill=(20, 20, 24), font=f1)
        d.text((x + 6, y + cell + lab * 0.5), fit(d, l2, f2, cell - 10), fill=(90, 90, 96), font=f2)
    Path(out).parent.mkdir(parents=True, exist_ok=True)
    page.save(out, quality=88)
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("pictures", nargs="*")
    ap.add_argument("--manifest")
    ap.add_argument("--kind", help="with --manifest: only these kinds (comma-separated)")
    ap.add_argument("--out", default="contact-sheet.jpg")
    ap.add_argument("--cols", type=int, default=8)
    ap.add_argument("--cell", type=int, default=220)
    ap.add_argument("--title")
    a = ap.parse_args(argv)
    items = []
    if a.manifest:
        mp = Path(a.manifest)
        doc = json.loads(mp.read_text(encoding="utf-8"))
        kinds = set(a.kind.split(",")) if a.kind else None
        for e in doc["products"]:
            if kinds and e["kind"] not in kinds:
                continue
            pic = mp.parent / e["render"] if e.get("render") else None
            if not pic or not pic.exists():
                from glb import load_mesh
                from render import render
                pic = render(load_mesh(mp.parent / e["file"]), 384)
            name = e["name"].get("en") if isinstance(e["name"], dict) else str(e["name"])
            dims = "x".join(f"{v * 1000:.0f}" for v in e["dims"])
            items.append((pic, name, f"{e.get('size') or e['kind']} · {dims} mm · {e['triangles']} tris"))
    else:
        items = [(p, Path(p).stem, "") for p in a.pictures]
    if not items:
        ap.error("nothing to put on the sheet")
    print(sheet(items, a.out, a.cols, a.cell, a.title))


if __name__ == "__main__":
    main()
