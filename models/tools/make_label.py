# /// script
# requires-python = ">=3.10"
# dependencies = ["pillow>=10.1", "numpy>=1.26"]
# ///
"""Plain label art: draws a generic packshot (a cut-out PNG) for a kind, from a few words and colours.
Use it for placeholder goods, for an own-label range, or to try make_pack.py without a photo.

One label:
  uv run models/tools/make_label.py --kind can --size 66x66x115 --title COLA --sub classic \
      --amount "0.33 l" --bg "#5a2a1e" --fg "#f6e7c8" --accent "#d9a441" --pattern band --out cola.png

A list (the same JSON make_pack.py reads; each product with a "label" block, see assets/src/goods.json):
  uv run models/tools/make_label.py --list goods.json

Patterns: none, band, stripes, dots, bubbles, wave, rays, chips, swirl.
The picture shows what make_pack.py wants for the kind: the front, the printed top of a bar, the side of a
roll. The font is Pillow's built-in one (Aileron, CC0), so the result is the same on every machine.
"""
from __future__ import annotations

import argparse
import json
import math
import random
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.dont_write_bytecode = True
from shapes import CARTON_BODY, CARTON_RIDGE, kind_name  # noqa: E402

PX = 1000          # long side of the finished picture
SS = 2             # drawn at twice the size, then scaled down (smooth edges)
METAL = (201, 204, 208)


def hexc(c, default=(128, 128, 128)):
    if c is None:
        return default
    if isinstance(c, (list, tuple)):
        return tuple(int(v) for v in c[:3])
    c = c.lstrip("#")
    return tuple(int(c[i:i + 2], 16) for i in (0, 2, 4))


def mix(a, b, t):
    return tuple(int(round(a[i] * (1 - t) + b[i] * t)) for i in range(3))


def font(size):
    try:
        return ImageFont.load_default(max(6, int(size)))
    except TypeError:
        sys.exit("make_label.py needs Pillow 10.1 or newer (pip install -U pillow)")


def fit_text(d, text, maxw, maxh, max_lines=2):
    """-> (font, lines): the biggest size at which text fits in maxw x maxh on up to max_lines lines."""
    words = text.split()
    options = [[text]]
    if max_lines >= 2 and len(words) > 1:
        for k in range(1, len(words)):
            options.append([" ".join(words[:k]), " ".join(words[k:])])
    best = None
    for lines in options:
        lo, hi = 4, int(maxh)
        while lo < hi:
            mid = (lo + hi + 1) // 2
            f = font(mid)
            w = max(d.textlength(ln, font=f) for ln in lines)
            h = mid * 1.05 * len(lines)
            if w <= maxw and h <= maxh:
                lo = mid
            else:
                hi = mid - 1
        if best is None or lo > best[0]:
            best = (lo, lines)
    return font(best[0]), best[1], best[0]


def text_block(d, box, text, fill, max_lines=2, bold=True, stroke=None):
    x0, y0, x1, y1 = box
    f, lines, size = fit_text(d, text, (x1 - x0), (y1 - y0), max_lines)
    total = size * 1.05 * len(lines)
    y = (y0 + y1) / 2 - total / 2
    sw = max(1, size // 16) if bold else 0
    for ln in lines:
        w = d.textlength(ln, font=f)
        d.text(((x0 + x1) / 2 - w / 2, y), ln, font=f, fill=fill, stroke_width=sw, stroke_fill=stroke or fill)
        y += size * 1.05


def pattern(img, box, kind, accent, bg, seed):
    """Draw a simple pattern in accent inside box (x0, y0, x1, y1)."""
    rnd = random.Random(seed)
    x0, y0, x1, y1 = [int(v) for v in box]
    w, h = x1 - x0, y1 - y0
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    a = accent + (255,)
    soft = accent + (110,)
    if kind == "band":
        d.rectangle([x0, y0 + h * 0.30, x1, y0 + h * 0.62], fill=a)
    elif kind == "stripes":
        step = max(8, w // 6)
        for k in range(-h // step - 2, w // step + 3):
            x = x0 + k * step
            d.polygon([(x, y1), (x + step * 0.45, y1), (x + step * 0.45 + h, y0), (x + h, y0)], fill=soft)
    elif kind == "dots":
        r = max(3, min(w, h) // 18)
        for j in range(int(h / (r * 3.2)) + 1):
            for i in range(int(w / (r * 3.2)) + 1):
                cx = x0 + (i + 0.5 * (j % 2)) * r * 3.2
                cy = y0 + j * r * 3.2
                d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=soft)
    elif kind == "bubbles":
        for _ in range(26):
            r = rnd.uniform(0.015, 0.06) * min(w, h * 1.5)
            cx, cy = rnd.uniform(x0, x1), rnd.uniform(y0, y1)
            d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=a, width=max(2, int(r * 0.18)))
    elif kind == "wave":
        pts = [(x0, y1)]
        for i in range(41):
            x = x0 + w * i / 40
            pts.append((x, y0 + h * (0.66 + 0.06 * math.sin(i / 40 * math.tau * 1.5))))
        pts.append((x1, y1))
        d.polygon(pts, fill=a)
        pts2 = [(x0, y1)] + [(x0 + w * i / 40, y0 + h * (0.78 + 0.05 * math.sin(i / 40 * math.tau * 1.5 + 1.3)))
                             for i in range(41)] + [(x1, y1)]
        d.polygon(pts2, fill=mix(accent, bg, 0.45) + (255,))
    elif kind == "rays":
        cx, cy = x0 + w / 2, y0 + h * 0.42
        R = math.hypot(w, h)
        for k in range(16):
            a0, a1 = k / 16 * math.tau, (k + 0.5) / 16 * math.tau
            d.polygon([(cx, cy), (cx + R * math.cos(a0), cy + R * math.sin(a0)),
                       (cx + R * math.cos(a1), cy + R * math.sin(a1))], fill=soft)
    elif kind == "chips":
        for _ in range(9):
            cx, cy = rnd.uniform(x0 + w * 0.12, x1 - w * 0.12), rnd.uniform(y0 + h * 0.68, y0 + h * 0.80)
            rx, ry = w * rnd.uniform(0.09, 0.13), w * rnd.uniform(0.05, 0.075)
            d.ellipse([cx - rx, cy - ry, cx + rx, cy + ry], fill=a, outline=mix(accent, (90, 50, 10), 0.35) + (255,),
                      width=max(2, int(w * 0.006)))
    elif kind == "swirl":
        cx, cy = x0 + w / 2, y0 + h / 2
        for k in range(5):
            r0 = (k + 1) / 5 * min(w, h) * 0.5
            d.arc([cx - r0, cy - r0, cx + r0, cy + r0], start=k * 40, end=k * 40 + 220, fill=a,
                  width=max(3, int(min(w, h) * 0.04)))
    img.alpha_composite(layer)


def label(img, box, spec, seed=1, small=False, round_=False):
    """The label itself (background, pattern, title, sub, amount) in box."""
    d = ImageDraw.Draw(img)
    x0, y0, x1, y1 = [int(v) for v in box]
    bg, fg, ac = hexc(spec.get("bg"), (230, 230, 230)), hexc(spec.get("fg"), (20, 20, 20)), hexc(spec.get("accent"), (200, 60, 60))
    d.rectangle([x0, y0, x1, y1], fill=bg)
    pattern(img, box, spec.get("pattern", "none"), ac, bg, seed)
    d = ImageDraw.Draw(img)
    w, h = x1 - x0, y1 - y0
    land = w > h * 1.3
    if spec.get("_ball"):
        title_box = (x0 + w * 0.18, y0 + h * 0.34, x1 - w * 0.18, y0 + h * 0.66)
        sub_box = amt_box = None
    elif land:
        title_box = (x0 + w * 0.10, y0 + h * 0.12, x1 - w * 0.10, y0 + h * 0.62)
        sub_box = (x0 + w * 0.18, y0 + h * 0.62, x1 - w * 0.18, y0 + h * 0.80)
        amt_box = (x1 - w * 0.28, y0 + h * 0.80, x1 - w * 0.06, y1 - h * 0.04)
    else:
        title_box = (x0 + w * 0.08, y0 + h * (0.10 if small else 0.14), x1 - w * 0.08, y0 + h * 0.50)
        sub_box = (x0 + w * 0.12, y0 + h * 0.50, x1 - w * 0.12, y0 + h * 0.62)
        amt_box = (x0 + w * 0.30, y1 - h * 0.15, x1 - w * 0.30, y1 - h * 0.05)
        if round_:          # a round pack shows the middle of its label: keep the words there
            title_box = (x0 + w * 0.20, title_box[1], x1 - w * 0.20, title_box[3])
            sub_box = (x0 + w * 0.22, sub_box[1], x1 - w * 0.22, sub_box[3])
    text_block(d, title_box, spec.get("title", "").upper(), fg, 2, True, None)
    if spec.get("sub") and sub_box:
        text_block(d, sub_box, spec["sub"], fg, 1, False)
    if spec.get("amount") and amt_box:
        ax0, ay0, ax1, ay1 = amt_box
        d.rounded_rectangle([ax0, ay0, ax1, ay1], radius=(ay1 - ay0) / 2, fill=fg)
        text_block(d, (ax0 + (ax1 - ax0) * 0.12, ay0 + (ay1 - ay0) * 0.12, ax1 - (ax1 - ax0) * 0.12,
                       ay1 - (ay1 - ay0) * 0.12), spec["amount"], bg, 1, False)


def crimp_band(d, box, colour, teeth_side, n=None):
    """A crimped seal: ridged band, toothed edge on teeth_side ('top', 'bottom', 'left', 'right')."""
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    dark = mix(colour, (0, 0, 0), 0.18)
    d.rectangle(box, fill=colour)
    vertical = teeth_side in ("top", "bottom")
    n = n or (int(w / max(4, h * 0.35)) if vertical else int(h / max(4, w * 0.35)))
    for k in range(n):
        if vertical:
            x = x0 + (k + 0.5) * w / n
            d.line([(x, y0), (x, y1)], fill=dark, width=max(1, int(w / n * 0.25)))
        else:
            y = y0 + (k + 0.5) * h / n
            d.line([(x0, y), (x1, y)], fill=dark, width=max(1, int(h / n * 0.25)))
    # teeth: cut little triangles out of the edge
    t = (h if vertical else w) * 0.22
    clear = (0, 0, 0, 0)
    for k in range(n * 2):
        if vertical:
            xa, xb = x0 + k * w / (n * 2), x0 + (k + 1) * w / (n * 2)
            y = y0 if teeth_side == "top" else y1
            s = 1 if teeth_side == "top" else -1
            d.polygon([(xa, y), (xb, y), ((xa + xb) / 2, y + s * t)], fill=clear)
        else:
            ya, yb = y0 + k * h / (n * 2), y0 + (k + 1) * h / (n * 2)
            x = x0 if teeth_side == "left" else x1
            s = 1 if teeth_side == "left" else -1
            d.polygon([(x, ya), (x, yb), (x + s * t, (ya + yb) / 2)], fill=clear)


def draw(kind, size_mm, spec, seed=1):
    """-> RGBA PIL image (the packshot) for this kind, size (W, D, H mm) and label spec."""
    kind = kind_name(kind)
    W, D, H = size_mm
    fw, fh = (W, D) if kind == "bar" else (W, H)          # picture: front; a bar's printed top
    s = PX * SS / max(fw, fh)
    w, h = max(8, int(fw * s)), max(8, int(fh * s))
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    bg, fg, ac = hexc(spec.get("bg")), hexc(spec.get("fg")), hexc(spec.get("accent"))
    liquid = hexc(spec.get("liquid"), mix(bg, (255, 255, 255), 0.4))
    if kind == "can":
        d.polygon([(w * 0.065, 0), (w * 0.935, 0), (w, h * 0.055), (w, h * 0.95), (w * 0.95, h), (w * 0.05, h),
                   (0, h * 0.95), (0, h * 0.055)], fill=METAL)
        label(img, (0, h * 0.06, w, h * 0.94), spec, seed, round_=True)
        d = ImageDraw.Draw(img)
        d.line([(0, h * 0.06), (w, h * 0.06)], fill=mix(METAL, (0, 0, 0), 0.25), width=max(2, h // 200))
    elif kind == "bottle":
        glass = spec.get("material") == "glass"
        if glass:
            prof = [(0, .20), (.05, .20), (.055, .19), (.26, .19), (.36, .30), (.44, .44), (.50, .50), (.97, .50),
                    (1, .47)]
            cap = (0, 0.055, 0.42)
            band = (0.54, 0.88)
        else:
            prof = [(0, .17), (.07, .17), (.075, .21), (.09, .21), (.095, .18), (.16, .18), (.22, .27), (.30, .42),
                    (.36, .50), (.95, .50), (.98, .48), (1, .44)]
            cap = (0, 0.07, 0.34)
            band = (0.42, 0.80)
        left = [(w * (0.5 - r), h * y) for y, r in prof]
        right = [(w * (0.5 + r), h * y) for y, r in prof][::-1]
        d.polygon(left + right, fill=liquid)
        hl = Image.new("RGBA", img.size, (0, 0, 0, 0))     # a soft highlight down the body
        ImageDraw.Draw(hl).rectangle([w * 0.18, h * 0.30, w * 0.26, h * 0.96], fill=(255, 255, 255, 70))
        img.alpha_composite(hl.filter(ImageFilter.GaussianBlur(w * 0.03)))
        mask = img.getchannel("A")
        d = ImageDraw.Draw(img)
        cap_c = METAL if glass else ac
        d.rectangle([w * (0.5 - cap[2] / 2), 0, w * (0.5 + cap[2] / 2), h * cap[1]], fill=cap_c)
        for k in range(1, 9):
            x = w * (0.5 - cap[2] / 2) + k * w * cap[2] / 9
            d.line([(x, h * 0.004), (x, h * cap[1] * 0.96)], fill=mix(cap_c, (0, 0, 0), 0.2), width=max(1, w // 160))
        lab = Image.new("RGBA", img.size, (0, 0, 0, 0))
        label(lab, (0, h * band[0], w, h * band[1]), spec, seed, round_=True)
        img.alpha_composite(lab)
        img.putalpha(Image.fromarray(
            np.maximum(np.asarray(mask), np.asarray(img.getchannel("A")))))
    elif kind == "tub":
        top_w, bot_w, lid = 1.0, 0.80, 0.09
        d.rectangle([0, 0, w, h * lid], fill=ac)
        d.rectangle([0, h * lid * 0.82, w, h * lid], fill=mix(ac, (0, 0, 0), 0.2))
        body = Image.new("RGBA", img.size, (0, 0, 0, 0))
        label(body, (0, h * lid, w, h), spec, seed, small=True, round_=True)
        m = Image.new("L", img.size, 0)
        ImageDraw.Draw(m).polygon([(w * (1 - top_w * 0.97) / 2, h * lid), (w * (1 + top_w * 0.97) / 2, h * lid),
                                   (w * (1 + bot_w) / 2, h), (w * (1 - bot_w) / 2, h)], fill=255)
        body.putalpha(m)
        img.alpha_composite(body)
    elif kind == "tube":
        label(img, (0, h * 0.05, w, h * 0.97), spec, seed, round_=True)
        d = ImageDraw.Draw(img)
        d.rectangle([0, 0, w, h * 0.05], fill=ac)
        d.rectangle([0, h * 0.97, w, h], fill=METAL)
    elif kind in ("bag", "pouch"):
        top = 0.075
        bot = 0.07 if kind == "bag" else 0.0
        label(img, (0, h * top, w, h * (1 - bot)), spec, seed)
        d = ImageDraw.Draw(img)
        crimp_band(d, (0, 0, w, h * top), mix(bg, (255, 255, 255), 0.12), "top")
        if bot:
            crimp_band(d, (0, h * (1 - bot), w, h), mix(bg, (255, 255, 255), 0.12), "bottom")
        else:
            r = w * 0.06                                  # rounded bottom corners, a zip line
            for cx in (r, w - r):
                m = Image.new("L", img.size, 255)
                md = ImageDraw.Draw(m)
                md.rectangle([cx - r if cx < w / 2 else cx, h - r, cx if cx < w / 2 else cx + r, h], fill=0)
                md.pieslice([cx - r, h - 2 * r, cx + r, h], 0, 360, fill=255)
                img.putalpha(Image.fromarray(np.minimum(
                    np.asarray(img.getchannel("A")), np.asarray(m))))
            d = ImageDraw.Draw(img)
            d.line([(0, h * 0.11), (w, h * 0.11)], fill=mix(bg, (0, 0, 0), 0.25), width=max(2, h // 250))
    elif kind == "bar":
        end = 0.075
        label(img, (w * end, 0, w * (1 - end), h), spec, seed)
        d = ImageDraw.Draw(img)
        crimp_band(d, (0, 0, w * end, h), mix(bg, (255, 255, 255), 0.1), "left")
        crimp_band(d, (w * (1 - end), 0, w, h), mix(bg, (255, 255, 255), 0.1), "right")
    elif kind == "box":
        label(img, (0, 0, w, h), spec, seed)
        d = ImageDraw.Draw(img)
        d.rectangle([0, 0, w - 1, h - 1], outline=mix(bg, (0, 0, 0), 0.25), width=max(2, w // 160))
    elif kind == "carton":
        fin, roof = 1 - CARTON_RIDGE, 1 - CARTON_BODY
        label(img, (0, h * roof, w, h), spec, seed)
        d = ImageDraw.Draw(img)
        d.rectangle([0, 0, w, h * fin], fill=mix(bg, (0, 0, 0), 0.12))
        d.rectangle([0, h * fin, w, h * roof], fill=mix(bg, (255, 255, 255), 0.25))
        d.rectangle([0, h * fin, w, h * (fin + 0.012)], fill=mix(bg, (0, 0, 0), 0.2))
        text_block(d, (w * 0.15, h * (fin + 0.03), w * 0.85, h * (roof - 0.03)), spec.get("sub") or spec.get("title", ""),
                   mix(fg, bg, 0.2), 1, False)
    elif kind == "roll":
        label(img, (w * 0.03, 0, w * 0.97, h), spec, seed)
        d = ImageDraw.Draw(img)
        d.rectangle([0, 0, w * 0.03, h], fill=METAL)
        d.rectangle([w * 0.97, 0, w, h], fill=METAL)
    elif kind == "lollipop":
        r = w / 2
        stick = Image.new("RGBA", img.size, (0, 0, 0, 0))
        ImageDraw.Draw(stick).rectangle([w * 0.43, r, w * 0.57, h], fill=(244, 242, 236, 255))
        img.alpha_composite(stick)
        ball = Image.new("RGBA", img.size, (0, 0, 0, 0))
        label(ball, (0, 0, w, w), {**spec, "_ball": True}, seed, small=True)
        m = Image.new("L", img.size, 0)
        ImageDraw.Draw(m).ellipse([0, 0, w, w], fill=255)
        ball.putalpha(m)
        img.alpha_composite(ball)
    else:
        raise ValueError(f"make_label.py has no drawing for kind {kind!r}")
    out = img.resize((max(4, w // SS), max(4, h // SS)), Image.LANCZOS)
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description="Draw a plain generic packshot", epilog=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--list", help="products JSON (with 'label' blocks); writes each product's 'picture'")
    ap.add_argument("--kind")
    ap.add_argument("--size", help="W x D x H mm")
    ap.add_argument("--title", default="")
    ap.add_argument("--sub", default="")
    ap.add_argument("--amount", default="")
    ap.add_argument("--bg", default="#e8e8e8")
    ap.add_argument("--fg", default="#202020")
    ap.add_argument("--accent", default="#d04040")
    ap.add_argument("--liquid", help="bottle: colour of the drink")
    ap.add_argument("--glass", action="store_true", help="bottle: glass bottle with a metal cap")
    ap.add_argument("--pattern", default="band")
    ap.add_argument("--out", default="label.png")
    a = ap.parse_args(argv)
    if a.list:
        lp = Path(a.list)
        doc = json.loads(lp.read_text(encoding="utf-8"))
        prods = doc["products"] if isinstance(doc, dict) else doc
        for n, p in enumerate(prods):
            if "label" not in p:
                continue
            size = p.get("size_mm") or [v * 1000 for v in p["dims"]]
            if isinstance(size, str):
                size = [float(v) for v in size.lower().replace("mm", "").split("x")]
            spec = dict(p["label"])
            spec.setdefault("material", p.get("options", {}).get("material"))
            out = lp.parent / p["picture"]
            out.parent.mkdir(parents=True, exist_ok=True)
            draw(p["kind"], size, spec, seed=n + 1).save(out)
            print(f"label {out}")
        return 0
    if not (a.kind and a.size):
        ap.error("give --kind and --size (or --list)")
    size = [float(v) for v in a.size.lower().replace("mm", "").split("x")]
    spec = {"title": a.title, "sub": a.sub, "amount": a.amount, "bg": a.bg, "fg": a.fg, "accent": a.accent,
            "liquid": a.liquid, "pattern": a.pattern, "material": "glass" if a.glass else None}
    draw(a.kind, size, spec).save(a.out)
    print(f"label {a.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
