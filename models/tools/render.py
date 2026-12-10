# /// script
# requires-python = ">=3.10"
# dependencies = ["pillow>=10.1", "numpy>=1.26"]
# ///
"""Preview pictures of .glb models, drawn in plain Python (no Blender, no GPU): 3/4 front view, grey floor,
soft shadow. Good enough to check a model at a glance and to make contact sheets and shop icons.

  uv run models/tools/render.py model.glb [more.glb ...] --out renders/ [--size 512] [--format png|jpg]

Writes <out>/<name>.<format> for each model.
"""
from __future__ import annotations

import argparse
import io
import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.dont_write_bytecode = True
from glb import load_mesh  # noqa: E402

BG_TOP, BG_BOT = np.array([0.80, 0.81, 0.83]), np.array([0.62, 0.63, 0.65])
FLOOR = np.array([0.50, 0.50, 0.52])
KEY = np.array([-0.55, 1.0, 0.75])
KEY = KEY / np.linalg.norm(KEY)
FILL = np.array([0.9, 0.35, 0.4])
FILL = FILL / np.linalg.norm(FILL)


def _srgb_to_lin(a):
    return np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4)


def _lin_to_srgb(a):
    a = np.clip(a, 0, 1)
    return np.where(a <= 0.0031308, a * 12.92, 1.055 * a ** (1 / 2.4) - 0.055)


def render(mesh, size=512, ss=2, az=26.0, el=None):
    pos, nrm, uv, tri = mesh["pos"], mesh["nrm"], mesh["uv"], mesh["tri"]
    if mesh.get("image"):
        tex = np.asarray(Image.open(io.BytesIO(mesh["image"])).convert("RGB")).astype(np.float32) / 255
    else:
        tex = np.full((4, 4, 3), 0.7, np.float32)
    tex = _srgb_to_lin(tex)
    if not np.any(nrm):
        nrm = np.zeros_like(pos)
    lo, hi = pos.min(0), pos.max(0)
    ctr, ext = (lo + hi) / 2, hi - lo
    rad = max(1e-4, np.linalg.norm(ext) / 2)
    flat = ext[1] < 0.45 * max(ext[0], ext[2])
    el = el if el is not None else (48.0 if flat else 16.0)
    a, e = math.radians(az), math.radians(el)
    d = np.array([math.sin(a) * math.cos(e), math.sin(e), math.cos(a) * math.cos(e)])
    fov = 2 * math.atan(18 / 70)
    cam = ctr + d * (rad / math.sin(fov / 2) * 1.12)
    f = (ctr - cam) / np.linalg.norm(ctr - cam)
    r = np.cross(f, [0, 1, 0])
    r /= np.linalg.norm(r)
    u = np.cross(r, f)
    S = size * ss
    foc = (S / 2) / math.tan(fov / 2)

    # per pixel view rays: the floor (y = 0) behind everything
    ys, xs = np.mgrid[0:S, 0:S].astype(np.float32)
    px, py = (xs + 0.5 - S / 2) / foc, -(ys + 0.5 - S / 2) / foc
    ray = f[None, None, :] + px[..., None] * r[None, None, :] + py[..., None] * u[None, None, :]
    zbuf = np.full((S, S), np.inf, np.float32)
    t_floor = np.where(ray[..., 1] < -1e-6, -cam[1] / np.minimum(ray[..., 1], -1e-6), np.inf)
    floor_hit = np.isfinite(t_floor)
    zbuf[floor_hit] = t_floor[floor_hit]           # camera-space depth == t along a ray with unit forward part
    gx = cam[0] + ray[..., 0] * np.where(floor_hit, t_floor, 0)
    gz = cam[2] + ray[..., 2] * np.where(floor_hit, t_floor, 0)

    # soft shadow and contact darkening, drawn on a top-down map of the floor
    M, span = 384, rad * 6
    def to_map(x, z):
        return (x - ctr[0] + span / 2) / span * M, (z - ctr[2] + span / 2) / span * M
    sh = Image.new("L", (M, M), 0)
    ao = Image.new("L", (M, M), 0)
    ds, da = ImageDraw.Draw(sh), ImageDraw.Draw(ao)
    proj = pos - KEY[None, :] * (pos[:, 1:2] / KEY[1])
    for t3 in tri:
        ds.polygon([to_map(proj[i, 0], proj[i, 2]) for i in t3], fill=255)
        da.polygon([to_map(pos[i, 0], pos[i, 2]) for i in t3], fill=255)
    sh = np.asarray(sh.filter(ImageFilter.GaussianBlur(M * 0.012))).astype(np.float32) / 255
    ao = np.asarray(ao.filter(ImageFilter.GaussianBlur(M * 0.02))).astype(np.float32) / 255
    mx, mz = to_map(gx, gz)
    mi = np.clip(mx.astype(np.int32), 0, M - 1)
    mj = np.clip(mz.astype(np.int32), 0, M - 1)
    inside = (mx >= 0) & (mx < M) & (mz >= 0) & (mz < M)
    shade_floor = 1 - 0.45 * np.where(inside, sh[mj, mi], 0) - 0.35 * np.where(inside, ao[mj, mi], 0)

    # the model: rasterise, keeping uv and normal per pixel
    rel = pos - cam
    cx, cy, cz = rel @ r, rel @ u, rel @ f
    sx = cx / cz * foc + S / 2
    sy = -cy / cz * foc + S / 2
    gu = np.zeros((S, S, 2), np.float32)
    gn = np.zeros((S, S, 3), np.float32)
    hit = np.zeros((S, S), bool)
    for t3 in tri:
        i0, i1, i2 = t3
        x0, y0, x1, y1, x2, y2 = sx[i0], sy[i0], sx[i1], sy[i1], sx[i2], sy[i2]
        area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
        if area >= 0 or min(cz[i0], cz[i1], cz[i2]) <= 1e-4:     # back face (screen y points down) or behind
            continue
        xa, xb = max(0, int(min(x0, x1, x2))), min(S - 1, int(max(x0, x1, x2)) + 1)
        ya, yb = max(0, int(min(y0, y1, y2))), min(S - 1, int(max(y0, y1, y2)) + 1)
        if xa > xb or ya > yb:
            continue
        yy, xx = np.mgrid[ya:yb + 1, xa:xb + 1].astype(np.float32)
        xx += 0.5
        yy += 0.5
        w0 = ((x1 - xx) * (y2 - yy) - (x2 - xx) * (y1 - yy)) / area
        w1 = ((x2 - xx) * (y0 - yy) - (x0 - xx) * (y2 - yy)) / area
        w2 = 1 - w0 - w1
        m = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6)
        if not m.any():
            continue
        iz = w0 / cz[i0] + w1 / cz[i1] + w2 / cz[i2]
        z = 1 / np.where(m, iz, 1)
        sub = zbuf[ya:yb + 1, xa:xb + 1]
        m &= z < sub
        if not m.any():
            continue
        p0, p1, p2 = w0 / cz[i0] * z, w1 / cz[i1] * z, w2 / cz[i2] * z
        sub[m] = z[m]
        hit[ya:yb + 1, xa:xb + 1] |= m
        guv = gu[ya:yb + 1, xa:xb + 1]
        gnn = gn[ya:yb + 1, xa:xb + 1]
        for k in range(2):
            guv[..., k][m] = (p0 * uv[i0, k] + p1 * uv[i1, k] + p2 * uv[i2, k])[m]
        for k in range(3):
            gnn[..., k][m] = (p0 * nrm[i0, k] + p1 * nrm[i1, k] + p2 * nrm[i2, k])[m]

    # shade
    yv = (ys / S)[..., None]
    img = _srgb_to_lin(BG_TOP) * (1 - yv) + _srgb_to_lin(BG_BOT) * yv
    fade = np.clip((t_floor - rad * 2) / (rad * 14), 0, 1)[..., None]
    floor = _srgb_to_lin(FLOOR) * shade_floor[..., None]
    img = np.where(floor_hit[..., None], floor * (1 - fade) + img * fade, img)
    if hit.any():
        th, tw = tex.shape[:2]
        uu = np.clip(gu[..., 0][hit] * tw - 0.5, 0, tw - 1)
        vv = np.clip(gu[..., 1][hit] * th - 0.5, 0, th - 1)
        x0i, y0i = np.floor(uu).astype(int), np.floor(vv).astype(int)
        x1i, y1i = np.minimum(x0i + 1, tw - 1), np.minimum(y0i + 1, th - 1)
        fx, fy = (uu - x0i)[:, None], (vv - y0i)[:, None]
        alb = (tex[y0i, x0i] * (1 - fx) * (1 - fy) + tex[y0i, x1i] * fx * (1 - fy) +
               tex[y1i, x0i] * (1 - fx) * fy + tex[y1i, x1i] * fx * fy)
        n = gn[hit]
        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-6)
        view = -ray[hit]
        view /= np.linalg.norm(view, axis=1, keepdims=True)
        n = np.where((n * view).sum(1, keepdims=True) < 0, -n, n)
        dk = np.clip(n @ KEY, 0, 1)[:, None]
        df = np.clip(n @ FILL, 0, 1)[:, None]
        sky = (0.5 + 0.5 * n[:, 1:2])
        h = view + KEY[None, :]
        h /= np.linalg.norm(h, axis=1, keepdims=True)
        spec = 0.10 * np.clip((n * h).sum(1, keepdims=True), 0, 1) ** 40
        img[hit] = alb * (0.30 + 0.25 * sky + 0.85 * dk + 0.25 * df) + spec
    pic = Image.fromarray(np.clip(_lin_to_srgb(img) * 255 + 0.5, 0, 255).astype(np.uint8), "RGB")
    return pic.resize((size, size), Image.LANCZOS) if ss > 1 else pic


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("models", nargs="+")
    ap.add_argument("--out", default="renders")
    ap.add_argument("--size", type=int, default=512)
    ap.add_argument("--format", choices=["png", "jpg"], default="png")
    a = ap.parse_args(argv)
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    for p in a.models:
        pic = render(load_mesh(p), a.size)
        dst = out / (Path(p).stem + "." + a.format)
        pic.save(dst, quality=88) if a.format == "jpg" else pic.save(dst)
        print(f"render {dst}")


if __name__ == "__main__":
    main()
