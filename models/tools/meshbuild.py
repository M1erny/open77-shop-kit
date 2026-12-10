"""A tiny mesh builder: add polygons with texture coordinates, get welded triangles with normals.

Every polygon is given with a hint, a direction that points out of the model at that face; the polygon is
turned round when its own normal points the other way, so every face points outward whatever order its
corners were listed in. Smooth polygons share normals with smooth neighbours that meet them at less than
SMOOTH_DEG; flat ones keep their own.
"""
from __future__ import annotations

import math

import numpy as np

SMOOTH_DEG = 50.0


def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def _dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


class MeshBuilder:
    def __init__(self):
        self.tris = []      # (p0, p1, p2, uv0, uv1, uv2, smooth)

    def poly(self, pts, uvs, hint, smooth=True):
        """pts: corners (x, y, z) in order round the polygon (convex); uvs: (u, v) per corner, (0, 0) = top left
        of the texture; hint: a vector pointing outward."""
        pts = [tuple(float(c) for c in p) for p in pts]
        uvs = [(float(u), float(v)) for u, v in uvs]
        # Newell normal of the whole polygon
        n = [0.0, 0.0, 0.0]
        for i, a in enumerate(pts):
            b = pts[(i + 1) % len(pts)]
            n[0] += (a[1] - b[1]) * (a[2] + b[2])
            n[1] += (a[2] - b[2]) * (a[0] + b[0])
            n[2] += (a[0] - b[0]) * (a[1] + b[1])
        if hint is not None and _dot(n, hint) < 0:
            pts, uvs = pts[::-1], uvs[::-1]
        for i in range(1, len(pts) - 1):
            a, b, c = pts[0], pts[i], pts[i + 1]
            cr = _cross(_sub(b, a), _sub(c, a))
            if _dot(cr, cr) < 1e-18:          # degenerate (a pole, a closed crimp): leave it out
                continue
            self.tris.append((a, b, c, uvs[0], uvs[i], uvs[i + 1], smooth))

    def quad_grid(self, P, UV, hint_fn, smooth=True):
        """P, UV: rows of corners (lists of lists); one quad per cell; hint_fn(centre) -> outward vector."""
        for j in range(len(P) - 1):
            for i in range(len(P[j]) - 1):
                q = [P[j][i], P[j][i + 1], P[j + 1][i + 1], P[j + 1][i]]
                quv = [UV[j][i], UV[j][i + 1], UV[j + 1][i + 1], UV[j + 1][i]]
                c = tuple(sum(p[k] for p in q) / 4 for k in range(3))
                self.poly(q, quv, hint_fn(c), smooth)

    def arrays(self):
        """-> pos (n, 3), nrm (n, 3), uv (n, 2), tri (m, 3): welded, smooth normals by angle."""
        T = self.tris
        fn = []
        for a, b, c, *_ in T:
            cr = _cross(_sub(b, a), _sub(c, a))
            ln = math.sqrt(_dot(cr, cr))
            fn.append((cr[0] / ln, cr[1] / ln, cr[2] / ln, ln))
        key = lambda p: (round(p[0], 6), round(p[1], 6), round(p[2], 6))      # noqa: E731
        at = {}
        for ti, t in enumerate(T):
            if t[6]:
                for p in t[:3]:
                    at.setdefault(key(p), []).append(ti)
        cos_lim = math.cos(math.radians(SMOOTH_DEG))
        verts, index, tris = [], {}, []
        for ti, t in enumerate(T):
            own = fn[ti]
            tri = []
            for k in range(3):
                p, uv = t[k], t[3 + k]
                if t[6]:
                    s = [0.0, 0.0, 0.0]
                    for tj in at[key(p)]:
                        f = fn[tj]
                        if f[0] * own[0] + f[1] * own[1] + f[2] * own[2] >= cos_lim:
                            s[0] += f[0] * f[3]
                            s[1] += f[1] * f[3]
                            s[2] += f[2] * f[3]
                    ln = math.sqrt(s[0] ** 2 + s[1] ** 2 + s[2] ** 2) or 1.0
                    n = (s[0] / ln, s[1] / ln, s[2] / ln)
                else:
                    n = own[:3]
                kk = (key(p), round(uv[0], 6), round(uv[1], 6), round(n[0], 3), round(n[1], 3), round(n[2], 3))
                if kk not in index:
                    index[kk] = len(verts)
                    verts.append((p, n, uv))
                tri.append(index[kk])
            tris.append(tri)
        pos = np.array([v[0] for v in verts], dtype=np.float64)
        nrm = np.array([v[1] for v in verts], dtype=np.float64)
        uv = np.array([v[2] for v in verts], dtype=np.float64)
        return pos, nrm, uv, np.array(tris, dtype=np.int64)
