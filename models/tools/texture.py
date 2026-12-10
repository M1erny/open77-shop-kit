"""The pack's picture side: cut the packshot out, read its outline, and paint the one 512 px texture.

Texture layout (one atlas, 512 x 512 px), chosen by the packshot's shape:

  portrait packshot (taller than wide)        landscape packshot (wider than tall)
  +-------------+------+--+                   +---------------------------+
  |             |      |s0|                   |                           |
  |   FRONT     | BACK |s1|                   |          FRONT            |
  |  (packshot) |      |s2|                   |                           |
  |             |      |s3|                   +---------------------------+
  |             |      |  |                   |          BACK             |
  +-------------+------+--+                   +---------------------------+
                                              |s0|s1|s2|s3|
FRONT is the packshot as it is; BACK is its mirror image, blurred and a little faded (the side nobody reads);
s0..s3 are plain colour swatches for caps, lids, ends and bases.
"""
from __future__ import annotations

import io

import numpy as np
from PIL import Image, ImageFilter

TEX = 512
GAP = 4
# rects in pixels: x0, y0, x1, y1
PORTRAIT = {"front": (0, 0, 320, 512), "back": (324, 0, 452, 512),
            "sw": [(456, 4 + 60 * i, 508, 56 + 60 * i) for i in range(4)]}
LANDSCAPE = {"front": (0, 0, 512, 320), "back": (0, 324, 512, 452),
             "sw": [(4 + 60 * i, 456, 56 + 60 * i, 508) for i in range(4)]}
WORK_PX = 1024          # packshots are scaled down to this long side first


# ------------------------------------------------------------------ packshot
def load_packshot(path, key="auto", turn=0):
    """RGBA packshot cropped to the product. key: 'auto' (use the picture's own transparency, else cut a plain
    background away from the borders), 'none' (keep the whole picture)."""
    im = Image.open(path)
    im = im.convert("RGBA")
    if turn:
        im = im.rotate(turn, resample=Image.BICUBIC, expand=True)
    if max(im.size) > WORK_PX:
        s = WORK_PX / max(im.size)
        im = im.resize((max(1, round(im.width * s)), max(1, round(im.height * s))), Image.LANCZOS)
    a = np.asarray(im)
    alpha = a[..., 3]
    has_alpha = (alpha < 250).mean() > 0.01
    if not has_alpha and key == "auto":
        mask = _key_background(a[..., :3])
        if mask is not None:
            a = a.copy()
            a[..., 3] = mask
            im = Image.fromarray(a, "RGBA")
    bbox = im.getchannel("A").point(lambda v: 255 if v > 12 else 0).getbbox()
    if not bbox:
        raise ValueError(f"{path}: the picture is empty (fully transparent)")
    return im.crop(bbox)


def _key_background(rgb, tol=30.0):
    """Alpha mask that removes a plain background joined to the borders (white, grey or any one colour), or
    None if the border is not one plain colour (a photo that fills its frame)."""
    h, w, _ = rgb.shape
    border = np.concatenate([rgb[0], rgb[-1], rgb[:, 0], rgb[:, -1]]).astype(np.float32)
    ref = np.median(border, axis=0)
    if np.abs(border - ref).max(axis=1).mean() > 12:
        return None
    s = min(1.0, 384 / max(h, w))
    small = np.asarray(Image.fromarray(rgb).resize((max(1, round(w * s)), max(1, round(h * s))), Image.BILINEAR))
    cand = np.abs(small.astype(np.float32) - ref).max(axis=2) < tol
    bg = np.zeros_like(cand)
    bg[0], bg[-1], bg[:, 0], bg[:, -1] = cand[0], cand[-1], cand[:, 0], cand[:, -1]
    for _ in range(4 * max(cand.shape)):
        g = bg.copy()
        g[1:] |= bg[:-1]
        g[:-1] |= bg[1:]
        g[:, 1:] |= bg[:, :-1]
        g[:, :-1] |= bg[:, 1:]
        g &= cand
        if (g == bg).all():
            break
        bg = g
    if bg.mean() < 0.02:
        return None
    m = Image.fromarray(((~bg) * 255).astype(np.uint8)).resize((w, h), Image.BILINEAR)
    m = m.filter(ImageFilter.GaussianBlur(0.8))
    return np.asarray(m)


def bleed(im):
    """RGB picture whose transparent parts take the colour of the nearest opaque ones (no fringes when the
    texture is filtered), then lose their transparency."""
    a = np.asarray(im).astype(np.float32)
    rgb, al = a[..., :3], a[..., 3] > 127
    if al.all():
        return Image.fromarray(a[..., :3].astype(np.uint8), "RGB")
    known = al.copy()
    out = rgb * known[..., None]
    for _ in range(64):
        if known.all():
            break
        acc = np.zeros_like(out)
        cnt = np.zeros(known.shape, np.float32)
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)):
            sh = np.roll(np.roll(out, dy, 0), dx, 1)
            sk = np.roll(np.roll(known, dy, 0), dx, 1)
            acc += sh * sk[..., None]
            cnt += sk
        new = (~known) & (cnt > 0)
        out[new] = acc[new] / cnt[new][:, None]
        known = known | new
    if not known.all():
        out[~known] = rgb[al].mean(0)
    return Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), "RGB")


def mean_colour(im, box=(0, 0, 1, 1)):
    """Mean colour of the opaque pixels in a box given as fractions (x0, y0, x1, y1)."""
    w, h = im.size
    c = im.crop((int(box[0] * w), int(box[1] * h), max(int(box[0] * w) + 1, int(box[2] * w)),
                 max(int(box[1] * h) + 1, int(box[3] * h))))
    a = np.asarray(c).reshape(-1, 4).astype(np.float32)
    m = a[:, 3] > 127
    if not m.any():
        a = np.asarray(im).reshape(-1, 4).astype(np.float32)
        m = a[:, 3] > 127
    return tuple(int(round(x)) for x in a[m, :3].mean(0))


def spans(im, n, axis="rows", thr=127):
    """The product's outline: for n evenly spaced rows (or columns), the opaque span as fractions
    [(lo, hi)], None where the line is empty. Rows run top to bottom, columns left to right."""
    a = np.asarray(im.getchannel("A")) > thr
    if axis == "cols":
        a = a.T
    H = a.shape[0]
    out = []
    for k in range(n):
        y = min(H - 1, int((k + 0.5) / n * H)) if n > 1 else H // 2
        lo_hi = None
        lines = a[max(0, y - 1): y + 2].any(0)
        idx = np.flatnonzero(lines)
        if idx.size:
            lo_hi = (idx[0] / a.shape[1], (idx[-1] + 1) / a.shape[1])
        out.append(lo_hi)
    return out


def is_cutout(im):
    """True when the packshot has a real outline (not a full rectangle)."""
    a = np.asarray(im.getchannel("A"))
    return (a < 128).mean() > 0.02


# ------------------------------------------------------------------ atlas
class Atlas:
    """The 512 px texture and the functions that turn picture places into texture coordinates."""

    def __init__(self, im, swatches, back_fade=0.15):
        self.layout = PORTRAIT if im.height >= im.width else LANDSCAPE
        self.img = Image.new("RGB", (TEX, TEX), swatches[0])
        front = bleed(im)
        self._paste(front, self.layout["front"])
        x0, y0, x1, y1 = self.layout["back"]
        back = front.transpose(Image.FLIP_LEFT_RIGHT)
        back = back.resize((x1 - x0, y1 - y0), Image.LANCZOS).filter(ImageFilter.GaussianBlur(3))
        b = np.asarray(back).astype(np.float32) * (1 - back_fade) + 235 * back_fade
        self._paste(Image.fromarray(np.clip(b, 0, 255).astype(np.uint8)), self.layout["back"])
        for c, r in zip(swatches, self.layout["sw"]):
            self.img.paste(tuple(int(v) for v in c), (r[0] - 2, r[1] - 2, r[2] + 2, r[3] + 2))
        self.swatches = [tuple(int(v) for v in c) for c in swatches]

    def _paste(self, im, rect):
        x0, y0, x1, y1 = rect
        w, h = x1 - x0, y1 - y0
        big = im.resize((w + 2 * GAP, h + 2 * GAP), Image.LANCZOS)    # a margin round each region: no seams
        self.img.paste(big, (x0 - GAP, y0 - GAP))
        self.img.paste(im.resize((w, h), Image.LANCZOS), (x0, y0))

    def _uv(self, rect, s, t):
        x0, y0, x1, y1 = rect
        s = min(1.0, max(0.0, s))
        t = min(1.0, max(0.0, t))
        return ((x0 + 0.5 + s * (x1 - x0 - 1)) / TEX, (y0 + 0.5 + t * (y1 - y0 - 1)) / TEX)

    def front(self, s, t):
        """(s, t): place on the packshot, 0..1 from its top left."""
        return self._uv(self.layout["front"], s, t)

    def back(self, s, t):
        """The back of the place (s, t) seen through the pack: the mirrored picture."""
        return self._uv(self.layout["back"], 1 - s, t)

    def sw(self, i):
        x0, y0, x1, y1 = self.layout["sw"][i]
        return ((x0 + x1) / 2 / TEX, (y0 + y1) / 2 / TEX)

    def jpeg(self, quality=88):
        buf = io.BytesIO()
        self.img.save(buf, "JPEG", quality=quality, optimize=True)
        return buf.getvalue()
