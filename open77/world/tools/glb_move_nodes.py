#!/usr/bin/env python3
"""Moves named nodes of a GLB by an offset in the store frame and writes a copy. Used to park sliding
doors open for a world export: NCWE's door tool is in the editor (NCWE Studio, Windows) only, so a
headless export ships the doors as static meshes, and closed doors would block the entrance.

    python3 world/tools/glb_move_nodes.py Doors.glb build/Doors_Open.glb Door_Leaf_L=-0.85,0,0 Door_Leaf_R=0.85,0,0

Offsets are metres in the store frame (+X right, +Y into the shop, +Z up). Every named node must exist.
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glb import Glb  # noqa: E402


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("moves", nargs="+", metavar="NODE=dx,dy,dz")
    a = ap.parse_args()
    glb = Glb(a.src)
    moves = {}
    for m in a.moves:
        name, _, off = m.partition("=")
        d = [float(v) for v in off.split(",")]
        if len(d) != 3:
            raise SystemExit(f"{m}: give dx,dy,dz")
        moves[name] = d
    found = set()
    for node in glb.json.get("nodes", []):
        d = moves.get(node.get("name"))
        if d is None:
            continue
        if "matrix" in node:
            raise SystemExit(f"{node['name']}: has a matrix; export with translation/rotation/scale")
        t = node.setdefault("translation", [0.0, 0.0, 0.0])
        # store (dx, dy, dz) -> glTF (dx, dz, -dy); nodes at the root (their parent frame is glTF's)
        t[0] += d[0]
        t[1] += d[2]
        t[2] -= d[1]
        found.add(node["name"])
    missing = set(moves) - found
    if missing:
        raise SystemExit("nodes not found: " + ", ".join(sorted(missing)))
    glb.write(a.dst)
    print(f"written {a.dst} ({len(found)} node(s) moved)")


if __name__ == "__main__":
    main()
