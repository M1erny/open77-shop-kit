"""Pack shapes: one function per kind. Each takes the cut-out packshot, the size and options, and returns
(MeshBuilder, Atlas, roughness).

Axes are glTF's: metres, +Y up, the printed front faces +Z, x to the right as you look at the front.
dims are (W, D, H): W across the front, D front to back, H height.

The round kinds (can, bottle, tub, tube) are turned from the packshot's own outline, so a bottle comes out with
the neck and shoulders of its picture. The flat kinds (bag, pouch, bar) are two puffed sheets joined at the
edges, also following the outline. box, carton, roll and lollipop are made from their size alone.

Adapted from the author's earlier pack builders (MIT).
"""
from __future__ import annotations

import math

import numpy as np

from meshbuild import MeshBuilder
from texture import Atlas, is_cutout, mean_colour

TAU = 2 * math.pi
METAL, METAL_DARK, PAPER = (198, 201, 205), (150, 153, 158), (244, 242, 236)
CARTON_BODY, CARTON_RIDGE = 0.80, 0.94      # gable carton: body top and roof ridge, as fractions of H
EDGE = 0.025                                # box sides show this much of the front picture's edge

# Profiles used when the packshot has no outline (a photo that fills its frame): (height, radius) fractions.
TEMPLATES = {
    "can": [(0, .90), (.015, .97), (.05, 1), (.93, 1), (.965, .89), (1, .87)],
    "bottle": [(0, .88), (.02, 1), (.58, 1), (.72, .62), (.80, .36), (.91, .36), (.915, .42), (1, .42)],
    "tub": [(0, .80), (.90, 1), (.91, 1.03), (1, 1.03)],
    "tube": [(0, .96), (.015, 1), (.95, 1), (.955, 1.0), (1, 1.0)],
}
ROUGH = {"can": 0.32, "bottle": 0.22, "tub": 0.45, "tube": 0.40, "bag": 0.35, "pouch": 0.45, "bar": 0.35,
         "box": 0.60, "carton": 0.55, "roll": 0.45, "lollipop": 0.30}


def _alpha(im):
    return np.asarray(im.getchannel("A")) > 127


def _span_at(a, f):
    """(lo, hi) fractions of the opaque part of the line at fraction f of a (rows of a); the nearest
    non-empty line if that one is empty."""
    n = a.shape[0]
    y = min(n - 1, max(0, int(round(f * (n - 1)))))
    for d in range(n):
        for yy in (y - d, y + d):
            if 0 <= yy < n:
                idx = np.flatnonzero(a[max(0, yy - 1): yy + 2].any(0))
                if idx.size:
                    return idx[0] / a.shape[1], (idx[-1] + 1) / a.shape[1]
    return 0.0, 1.0


def _dp(points, tol):
    """Douglas-Peucker on [(y, r, ...)] (first two numbers are the curve)."""
    if len(points) < 3:
        return points
    a, b = np.array(points[0][:2]), np.array(points[-1][:2])
    ab = b - a
    ln = np.hypot(*ab) or 1e-12
    best, bi = -1.0, 0
    for i in range(1, len(points) - 1):
        p = np.array(points[i][:2])
        d = abs(ab[0] * (a[1] - p[1]) - ab[1] * (a[0] - p[0])) / ln
        if d > best:
            best, bi = d, i
    if best <= tol:
        return [points[0], points[-1]]
    return _dp(points[:bi + 1], tol)[:-1] + _dp(points[bi:], tol)


# ------------------------------------------------------------------ round kinds
def lathe(im, dims, kind, opt):
    W, D, H = dims
    top = METAL if kind == "can" else mean_colour(im, (0.25, 0, 0.75, 0.04))
    bot = METAL_DARK if kind == "can" else tuple(int(c * 0.8) for c in mean_colour(im, (0.2, 0.96, 0.8, 1)))
    atlas = Atlas(im, [top, bot, mean_colour(im, (0, 0.3, 0.05, 0.7)), PAPER])
    if is_cutout(im):
        a = _alpha(im)
        n = 128
        prof = []
        widest = max(hi - lo for lo, hi in (_span_at(a, k / (n - 1)) for k in range(n)))
        for k in range(n):
            t = k / (n - 1)                       # picture row, 0 = top
            lo, hi = _span_at(a, t)
            prof.append(((1 - t) * H, (hi - lo) / widest * W / 2, (lo + hi) / 2, (hi - lo) / 2))
        prof = prof[::-1]                         # bottom to top
    else:
        prof = [(y * H, r * W / 2, 0.5, 0.5) for y, r in TEMPLATES[kind]]
    tol = max(0.0003, 0.004 * max(W, H))
    keep = _dp(prof, tol)
    while len(keep) > 44:
        tol *= 1.3
        keep = _dp(prof, tol)
    prof = keep
    segs = int(opt.get("segments", 32)) // 4 * 4
    zs = D / W
    th = [-math.pi + TAU * k / segs for k in range(segs + 1)]
    mb = MeshBuilder()
    for j in range(len(prof) - 1):
        (y0, r0, c0, h0), (y1, r1, c1, h1) = prof[j], prof[j + 1]
        dy, dr = y1 - y0, r1 - r0
        for k in range(segs):
            a0, a1 = th[k], th[k + 1]
            front = math.cos((a0 + a1) / 2) > 0
            pts = [(r0 * math.sin(a0), y0, r0 * math.cos(a0) * zs), (r0 * math.sin(a1), y0, r0 * math.cos(a1) * zs),
                   (r1 * math.sin(a1), y1, r1 * math.cos(a1) * zs), (r1 * math.sin(a0), y1, r1 * math.cos(a0) * zs)]
            uvf = atlas.front if front else atlas.back
            uvs = [uvf(c0 + h0 * math.sin(a0), 1 - y0 / H), uvf(c0 + h0 * math.sin(a1), 1 - y0 / H),
                   uvf(c1 + h1 * math.sin(a1), 1 - y1 / H), uvf(c1 + h1 * math.sin(a0), 1 - y1 / H)]
            am = (a0 + a1) / 2
            mb.poly(pts, uvs, (dy * math.sin(am), -dr, dy * math.cos(am)), smooth=True)
    ring = lambda r, y: [(r * math.sin(a), y, r * math.cos(a) * zs) for a in th[:-1]]  # noqa: E731
    yb, rb = prof[0][:2]
    yt, rt = prof[-1][:2]
    if rb > 1e-5:
        mb.poly(ring(rb, yb), [atlas.sw(1)] * segs, (0, -1, 0), smooth=False)
    if rt > 1e-5:
        if kind == "can":                 # a rim and a sunken lid
            ri, drop = rt * 0.88, min(0.003, H * 0.03)
            outer, inner, low = ring(rt, yt), ring(ri, yt), ring(ri, yt - drop)
            for k in range(segs):
                k2 = (k + 1) % segs
                mb.poly([outer[k], outer[k2], inner[k2], inner[k]], [atlas.sw(0)] * 4, (0, 1, 0), smooth=False)
                am = th[k] + math.pi / segs
                mb.poly([inner[k], inner[k2], low[k2], low[k]], [atlas.sw(1)] * 4,
                        (-math.sin(am), 0, -math.cos(am)), smooth=False)
            mb.poly(low, [atlas.sw(0)] * segs, (0, 1, 0), smooth=False)
        else:
            mb.poly(ring(rt, yt), [atlas.sw(0)] * segs, (0, 1, 0), smooth=False)
    rough = 0.12 if (kind == "bottle" and opt.get("material") == "glass") else ROUGH[kind]
    return mb, atlas, rough


# ------------------------------------------------------------------ flat kinds (two puffed sheets)
def pillow(im, dims, kind, opt):
    """bag: crisps-style bag standing up, crimped top and bottom. pouch: stand-up pouch, crimped top, flat
    bottom. bar: flow-wrapped bar lying down, print on top, crimped ends left and right."""
    W, D, H = dims
    lying = kind == "bar"
    body = mean_colour(im, (0.1, 0.2, 0.9, 0.8))
    atlas = Atlas(im, [body, tuple(int(c * 0.85) for c in body), mean_colour(im, (0, 0, 1, 0.06)), PAPER])
    a = _alpha(im)
    if lying:
        a = a.T                                        # the sheet's "major" lines are the picture's columns
    c0, c1 = {"bag": (0.07, 0.07), "pouch": (0.08, 0.0), "bar": (0.07, 0.07)}[kind]
    c0, c1 = opt.get("crimp", [c0, c1]) if isinstance(opt.get("crimp"), list) else (c0, c1)
    flat = {"bag": 0.5, "pouch": 0.45, "bar": 0.3}[kind]
    nmaj, nmin = (16, 12) if lying else (18, 12)
    maj = sorted(set([j / nmaj for j in range(nmaj + 1)] + [c0, 1 - c1, c0 + 0.02, 1 - c1 - 0.02]))
    maj = [m for m in maj if 0 <= m <= 1]
    half = (H if lying else D) / 2
    tmin = min(0.0006, half * 0.2)

    def pm(m):
        if m < c0 - 1e-9 or m > 1 - c1 + 1e-9:
            return 0.0
        x = (m - c0) / max(1e-9, 1 - c0 - c1)
        if kind == "pouch":
            return math.sin(min(1.0, x / 0.55) * math.pi / 2) ** 0.6
        return math.sin(math.pi * x) ** (0.3 if lying else 0.45)

    rows_f, rows_b, uv_f, uv_b, edge_uv = [], [], [], [], []
    for m in maj:
        lo, hi = _span_at(a, m)
        rf, rb, uf, ub = [], [], [], []
        for i in range(nmin + 1):
            u = i / nmin
            minor = lo + (hi - lo) * u
            th = tmin + (half - tmin) * (math.sin(math.pi * u) ** flat) * pm(m)
            if lying:
                s, t = m, minor
                x, z = (s - 0.5) * W, (t - 0.5) * D
                rf.append((x, half + th, z))
                rb.append((x, half - th, z))
            else:
                s, t = minor, m
                x, y = (s - 0.5) * W, (1 - t) * H
                rf.append((x, y, th))
                rb.append((x, y, -th))
            uf.append(atlas.front(s, t))
            ub.append(atlas.back(s, t))
        rows_f.append(rf)
        rows_b.append(rb)
        uv_f.append(uf)
        uv_b.append(ub)
    mb = MeshBuilder()
    up = (0, 1, 0) if lying else (0, 0, 1)
    mb.quad_grid(rows_f, uv_f, lambda c: up)
    mb.quad_grid(rows_b, uv_b, lambda c: tuple(-v for v in up))
    # join the two sheets all round the outline
    ring = [(0, i) for i in range(nmin + 1)] + [(j, nmin) for j in range(1, len(maj))] + \
           [(len(maj) - 1, i) for i in range(nmin - 1, -1, -1)] + [(j, 0) for j in range(len(maj) - 2, 0, -1)]
    for k in range(len(ring)):
        (j0, i0), (j1, i1) = ring[k], ring[(k + 1) % len(ring)]
        p0f, p1f, p0b, p1b = rows_f[j0][i0], rows_f[j1][i1], rows_b[j0][i0], rows_b[j1][i1]
        cx = (p0f[0] + p1f[0]) / 2
        hint = (cx, 0, (p0f[2] + p1f[2]) / 2) if lying else (cx, (p0f[1] + p1f[1]) / 2 - H / 2, 0)
        bottom = (not lying) and kind == "pouch" and j0 == j1 == len(maj) - 1
        uv = [atlas.sw(1)] * 4 if bottom else [uv_f[j0][i0], uv_f[j1][i1], uv_f[j1][i1], uv_f[j0][i0]]
        mb.poly([p0f, p1f, p1b, p0b], uv, hint, smooth=False)
    return mb, atlas, ROUGH[kind]


# ------------------------------------------------------------------ boxes
def box(im, dims, kind, opt):
    W, D, H = dims
    atlas = Atlas(im, [mean_colour(im, (0, 0, 1, 0.05)), tuple(int(c * 0.8) for c in mean_colour(im, (0, 0.95, 1, 1))),
                       mean_colour(im), PAPER])
    mb = MeshBuilder()
    x0, x1, z0, z1 = -W / 2, W / 2, -D / 2, D / 2
    s = lambda x: x / W + 0.5          # noqa: E731
    t = lambda y: 1 - y / H            # noqa: E731
    side = lambda z: EDGE * (0.5 - z / D)   # noqa: E731
    F = [(x0, 0, z1), (x1, 0, z1), (x1, H, z1), (x0, H, z1)]
    mb.poly(F, [atlas.front(s(p[0]), t(p[1])) for p in F], (0, 0, 1), smooth=False)
    B = [(x0, 0, z0), (x1, 0, z0), (x1, H, z0), (x0, H, z0)]
    mb.poly(B, [atlas.back(s(p[0]), t(p[1])) for p in B], (0, 0, -1), smooth=False)
    L = [(x0, 0, z0), (x0, 0, z1), (x0, H, z1), (x0, H, z0)]
    mb.poly(L, [atlas.front(side(p[2]), t(p[1])) for p in L], (-1, 0, 0), smooth=False)
    R = [(x1, 0, z0), (x1, 0, z1), (x1, H, z1), (x1, H, z0)]
    mb.poly(R, [atlas.front(1 - side(p[2]), t(p[1])) for p in R], (1, 0, 0), smooth=False)
    T = [(x0, H, z0), (x1, H, z0), (x1, H, z1), (x0, H, z1)]
    mb.poly(T, [atlas.front(s(p[0]), side(p[2])) for p in T], (0, 1, 0), smooth=False)
    Bo = [(x0, 0, z0), (x1, 0, z0), (x1, 0, z1), (x0, 0, z1)]
    mb.poly(Bo, [atlas.sw(1)] * 4, (0, -1, 0), smooth=False)
    return mb, atlas, ROUGH["box"]


def carton(im, dims, kind, opt):
    """Gable-top carton (milk, juice). The packshot is the whole front: fin, roof panel and body, with the roof
    from CARTON_RIDGE to CARTON_BODY of the height (make_label.py draws it that way)."""
    W, D, H = dims
    atlas = Atlas(im, [mean_colour(im, (0, 0, 1, 0.04)), tuple(int(c * 0.8) for c in mean_colour(im, (0, 0.95, 1, 1))),
                       mean_colour(im), PAPER])
    mb = MeshBuilder()
    bh, rh, ft = CARTON_BODY * H, CARTON_RIDGE * H, 0.05 * D
    x0, x1 = -W / 2, W / 2
    s = lambda x: x / W + 0.5          # noqa: E731
    t = lambda y: 1 - y / H            # noqa: E731
    for sign, uvf in ((1, atlas.front), (-1, atlas.back)):
        zb = sign * D / 2
        for q in ([(x0, 0, zb), (x1, 0, zb), (x1, bh, zb), (x0, bh, zb)],
                  [(x0, bh, zb), (x1, bh, zb), (x1, rh, sign * ft), (x0, rh, sign * ft)],
                  [(x0, rh, sign * ft), (x1, rh, sign * ft), (x1, H, sign * ft), (x0, H, sign * ft)]):
            hint = (0, 0.6 if q[0][1] == bh else 0, sign)
            mb.poly(q, [uvf(s(p[0]), t(p[1])) for p in q], hint, smooth=False)
    top = [(x0, H, -ft), (x1, H, -ft), (x1, H, ft), (x0, H, ft)]
    mb.poly(top, [atlas.front(s(p[0]), 0.0) for p in top], (0, 1, 0), smooth=False)
    for sx in (-1, 1):
        x = sx * W / 2
        su = (lambda z: EDGE * (0.5 - z / D)) if sx < 0 else (lambda z: 1 - EDGE * (0.5 - z / D))
        hexa = [(x, 0, -D / 2), (x, 0, D / 2), (x, bh, D / 2), (x, rh, ft), (x, rh, -ft), (x, bh, -D / 2)]
        mb.poly(hexa, [atlas.front(su(p[2]), t(p[1])) for p in hexa], (sx, 0, 0), smooth=False)
        fin = [(x, rh, -ft), (x, rh, ft), (x, H, ft), (x, H, -ft)]
        mb.poly(fin, [atlas.front(su(p[2]), t(p[1])) for p in fin], (sx, 0, 0), smooth=False)
    bo = [(x0, 0, -D / 2), (x1, 0, -D / 2), (x1, 0, D / 2), (x0, 0, D / 2)]
    mb.poly(bo, [atlas.sw(1)] * 4, (0, -1, 0), smooth=False)
    return mb, atlas, ROUGH["carton"]


# ------------------------------------------------------------------ roll and lollipop
def roll(im, dims, kind, opt):
    """A roll of sweets lying along X (W long, H across). The landscape packshot wraps the front half; the back
    half shows its mirror image, so the label meets itself at the top and bottom."""
    W, D, H = dims
    if im.height > im.width:
        im = im.rotate(90, expand=True)
    end = mean_colour(im, (0, 0.1, 0.05, 0.9))
    atlas = Atlas(im, [mean_colour(im), tuple(int(c * 0.85) for c in end), end, PAPER])
    r, zs, segs, nx = H / 2, D / H, 24, 6
    ph = [-math.pi + TAU * k / segs for k in range(segs + 1)]      # 0 = toward +Z, +90 deg = up
    mb = MeshBuilder()
    for i in range(nx):
        xa, xb = -W / 2 + W * i / nx, -W / 2 + W * (i + 1) / nx
        for k in range(segs):
            a0, a1 = ph[k], ph[k + 1]
            front = math.cos((a0 + a1) / 2) > 0
            uvf = atlas.front if front else atlas.back
            pts = [(xa, r + r * math.sin(a0), r * math.cos(a0) * zs), (xb, r + r * math.sin(a0), r * math.cos(a0) * zs),
                   (xb, r + r * math.sin(a1), r * math.cos(a1) * zs), (xa, r + r * math.sin(a1), r * math.cos(a1) * zs)]
            uvs = [uvf(p[0] / W + 0.5, (1 - (p[1] - r) / r) / 2) for p in pts]
            am = (a0 + a1) / 2
            mb.poly(pts, uvs, (0, math.sin(am), math.cos(am)), smooth=True)
    for sx in (-1, 1):
        ring = [(sx * W / 2, r + r * math.sin(a), r * math.cos(a) * zs) for a in ph[:-1]]
        mb.poly(ring, [atlas.sw(2)] * segs, (sx, 0, 0), smooth=False)
    return mb, atlas, ROUGH["roll"]


def lollipop(im, dims, kind, opt):
    """A wrapped ball on a paper stick. The packshot shows the whole lollipop, ball on top; the ball is the top
    square of the picture."""
    W, D, H = dims
    ball_t = min(1.0, im.width / im.height)          # the ball's share of the picture's height
    body = mean_colour(im, (0.2, 0.05, 0.8, ball_t * 0.9))
    atlas = Atlas(im, [body, tuple(int(c * 0.8) for c in body), body, PAPER])
    rb, zs = W / 2, D / W
    yc = H - rb
    segs, rings = 20, 12
    th = [-math.pi + TAU * k / segs for k in range(segs + 1)]
    la = [-math.pi / 2 + math.pi * j / rings for j in range(rings + 1)]
    mb = MeshBuilder()
    P = lambda a, l: (rb * math.cos(l) * math.sin(a), yc + rb * math.sin(l), rb * math.cos(l) * math.cos(a) * zs)  # noqa: E731
    for j in range(rings):
        for k in range(segs):
            a0, a1, l0, l1 = th[k], th[k + 1], la[j], la[j + 1]
            front = math.cos((a0 + a1) / 2) > 0
            uvf = atlas.front if front else atlas.back
            pts = [P(a0, l0), P(a1, l0), P(a1, l1), P(a0, l1)]
            uvs = [uvf((p[0] / rb + 1) / 2, ball_t * (1 - (p[1] - yc) / rb) / 2) for p in pts]
            c = P((a0 + a1) / 2, (l0 + l1) / 2)
            mb.poly(pts, uvs, (c[0], c[1] - yc, c[2]), smooth=True)
    # the gathered wrapper under the ball, then the stick
    rs = max(0.0016, W * 0.07)
    yn0, yn1 = yc - rb * 0.88, yc - rb * 1.32
    n = 10
    ang = [TAU * k / n for k in range(n)]
    cone_top = [(rb * 0.45 * math.sin(a), yn0, rb * 0.45 * math.cos(a) * zs) for a in ang]
    cone_bot = [(rs * 1.7 * math.sin(a), yn1, rs * 1.7 * math.cos(a) * zs) for a in ang]
    for k in range(n):
        k2 = (k + 1) % n
        am = ang[k] + math.pi / n
        mb.poly([cone_bot[k], cone_bot[k2], cone_top[k2], cone_top[k]], [atlas.sw(0)] * 4,
                (math.sin(am), -0.3, math.cos(am)), smooth=True)
    mb.poly(cone_top, [atlas.sw(0)] * n, (0, 1, 0), smooth=False)
    mb.poly(cone_bot, [atlas.sw(1)] * n, (0, -1, 0), smooth=False)
    st_b = [(rs * math.sin(a), 0.0, rs * math.cos(a) * zs) for a in ang]
    st_t = [(rs * math.sin(a), yc - rb * 0.5, rs * math.cos(a) * zs) for a in ang]
    for k in range(n):
        k2 = (k + 1) % n
        am = ang[k] + math.pi / n
        mb.poly([st_b[k], st_b[k2], st_t[k2], st_t[k]], [atlas.sw(3)] * 4, (math.sin(am), 0, math.cos(am)), smooth=True)
    mb.poly(st_b, [atlas.sw(3)] * n, (0, -1, 0), smooth=False)
    mb.poly(st_t, [atlas.sw(3)] * n, (0, 1, 0), smooth=False)
    return mb, atlas, ROUGH["lollipop"]


KINDS = {"can": lathe, "bottle": lathe, "tub": lathe, "tube": lathe, "bag": pillow, "pouch": pillow,
         "bar": pillow, "box": box, "carton": carton, "roll": roll, "lollipop": lollipop}
ALIASES = {"cup": "tub", "flowpack": "bar", "crisps": "bag", "chips": "bag", "tin": "can", "pet": "bottle",
           "glass": "bottle", "crisps-tube": "tube", "cereal": "box", "milk": "carton"}
# What each kind's packshot shows: the front, or (bar) the printed top of a pack lying down.
PICTURE = {"bar": "the printed top (the pack lies down, long side across)", "roll": "the side (lying along X)"}


def kind_name(k):
    k = (k or "").lower()
    return ALIASES.get(k, k)


def build(im, dims, kind, opt):
    if (kind or "").lower() == "glass":
        opt = {**opt, "material": "glass"}
    kind = kind_name(kind)
    if kind not in KINDS:
        raise ValueError(f"unknown kind {kind!r}; kinds: {', '.join(sorted(KINDS))}")
    return KINDS[kind](im, dims, kind, opt)
