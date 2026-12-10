#!/usr/bin/env python3
"""Collision boxes for ncwe-headless (--collision boxes.json) from a collision GLB.

    python3 world/tools/glb_boxes_json.py Collision.glb build/collision_boxes.json [--joined 24]

Writes [{"min": [x, y, z], "max": [x, y, z]}, ...] in the store frame (metres, +Z up).

Two ways to model collision in Blender:
  * one object per box (the default here): each mesh node becomes the axis-aligned box around it;
  * many boxes joined into ONE mesh (--joined 24): every 24 vertices in vertex order are one box
    (a cube with split normals has 6 faces x 4 own vertices; a cube without, --joined 8).
    Blender keeps the vertex order of joined cubes; the index order is NOT per box, so do not split
    by faces.
Keep collision boxes axis-aligned in the store frame: a box turned by 30 degrees becomes the larger
box around it (the tool says which ones).
"""
import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glb import Glb, apply, to_store  # noqa: E402


def aabb(points):
    return ({"min": [round(min(p[k] for p in points), 4) for k in range(3)],
             "max": [round(max(p[k] for p in points), 4) for k in range(3)]})


def turned(m):
    """True when the node's matrix is not a 90-degree multiple turn (its AABB would grow)."""
    for col in range(3):
        v = m[col * 4:col * 4 + 3]
        big = sorted(abs(c) for c in v)
        if big[1] > 1e-4:
            return True
    return False


def boxes_of(path, joined=0):
    glb = Glb(path)
    boxes, warnings = [], []
    for _, node, m in glb.walk():
        if "mesh" not in node:
            continue
        name = node.get("name", "?")
        pts = [to_store(apply(m, p)) for p in glb.positions(node["mesh"])]
        if not pts:
            continue
        if turned(m):
            warnings.append(f"{name}: turned by a non-right angle; its box is the larger box around it")
        if joined:
            if len(pts) % joined:
                raise SystemExit(f"{name}: {len(pts)} vertices is not a multiple of {joined} (--joined {joined})")
            for b in range(0, len(pts), joined):
                boxes.append(aabb(pts[b:b + joined]))
        else:
            boxes.append(aabb(pts))
    return boxes, warnings


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("glb")
    ap.add_argument("out")
    ap.add_argument("--joined", type=int, default=0, metavar="N",
                    help="boxes are joined in one mesh, N vertices each in vertex order (24, or 8)")
    a = ap.parse_args()
    boxes, warnings = boxes_of(a.glb, a.joined)
    for w in warnings:
        print("warning:", w)
    for bx in boxes:
        if any(bx["max"][k] - bx["min"][k] <= 0 for k in range(3)):
            raise SystemExit(f"a flat box {bx}: give every collision box some thickness")
    with open(a.out, "w") as f:
        json.dump(boxes, f, indent=1)
    for bx in boxes:
        print("x[%6.2f,%6.2f] y[%6.2f,%6.2f] z[%5.2f,%5.2f]" % (bx["min"][0], bx["max"][0], bx["min"][1], bx["max"][1],
                                                              bx["min"][2], bx["max"][2]))
    print(len(boxes), "boxes ->", a.out)


if __name__ == "__main__":
    main()
