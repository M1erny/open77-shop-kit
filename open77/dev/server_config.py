#!/usr/bin/env python3
"""Writes the shop's test settings into an OPEN//77 server.jsonc (used by dev/local_stack.sh sync).

    python3 dev/server_config.py <server.jsonc> [--x X --y Y --z Z --yaw DEG] [--provider NAME]
                                 [--load RESOURCE ...] [shop resource names ...]

For each shop resource name (its folder name, e.g. "shop"):
  * resources.load gets the name (and open77_transactions before it, for the eddies provider);
  * convars <name>_origin "x,y,z" and <name>_yaw "deg" (the store's spot), <name>_provider;
  * startup.commands get "<name>.trace on" (every callback in the server log, test sessions only)
    and, for eddies, "ensure open77_transactions" and the mint rule the shop's goods need;
  * the convar open77_pedestrians_exclusions gets a circle around the first pedestrian zone of the
    shop's content/store.json, so walkers stay out even before the resource registers its zones.
--load adds other resources (archivexl, a world resource) to resources.load.

The file is JSON with comments (JSONC). Full-line // comments are dropped when it is written; the
first change keeps a copy as server.jsonc.bak-shopkit. Nothing is written when nothing changes.
"""
import argparse
import json
import math
import os
import re
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def load_jsonc(path):
    text = open(path, encoding="utf-8").read()
    stripped = re.sub(r"(?m)^\s*//.*$", "", text)
    stripped = re.sub(r",(\s*[}\]])", r"\1", stripped)          # trailing commas
    return json.loads(stripped, strict=False), stripped != text


def add_unique(lst, item, before=None):
    if item in lst:
        return
    if before and before in lst:
        lst.insert(lst.index(before), item)
    else:
        lst.append(item)


def store_zone(name, x, y, z, yaw):
    """The first pedestrian zone of <kit>/resources/<name>/content/store.json in world space."""
    path = os.path.join(HERE, "..", "resources", name, "content", "store.json")
    if not os.path.exists(path):
        return None
    zones = json.load(open(path, encoding="utf-8")).get("pedestrians") or []
    if not zones:
        return None
    zn = zones[0]
    a = math.radians(yaw)
    lx, ly, lz = zn["at"]
    wx = x + lx * math.cos(a) - ly * math.sin(a)
    wy = y + lx * math.sin(a) + ly * math.cos(a)
    return "%.2f,%.2f,%.2f,%g,%g" % (wx, wy, z + lz, zn.get("radius", 6), zn.get("height", 5))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("config")
    ap.add_argument("names", nargs="*")
    ap.add_argument("--x", default="")
    ap.add_argument("--y", default="")
    ap.add_argument("--z", default="")
    ap.add_argument("--yaw", default="")
    ap.add_argument("--provider", default="")
    ap.add_argument("--load", action="append", default=[])
    a = ap.parse_args()

    cfg, had_comments = load_jsonc(a.config)
    before = json.dumps(cfg, sort_keys=True)
    load = cfg.setdefault("resources", {}).setdefault("load", [])
    convars = cfg.setdefault("convars", {})
    cmds = cfg.setdefault("startup", {}).setdefault("commands", [])
    placed = all(v != "" for v in (a.x, a.y, a.z, a.yaw))

    for name in a.names:
        if not re.match(r"^[a-z0-9_\-]+$", name):
            sys.exit(f"{name}: a resource name is lowercase letters, digits, _ and -")
        add_unique(load, name)
        if a.provider:
            convars[f"{name}_provider"] = a.provider
        if a.provider == "eddies":
            add_unique(load, "open77_transactions", before=name)
            add_unique(cmds, "ensure open77_transactions")
            add_unique(cmds, f"tunable.set open77_transactions mint1 {name} sys:{name}.store * 5000")
            add_unique(cmds, f"tunable.set open77_transactions mint2 {name} sys:{name}.testfunds money 100000")
        add_unique(cmds, f"{name}.trace on")
        if placed:
            x, y, z, yaw = float(a.x), float(a.y), float(a.z), float(a.yaw)
            convars[f"{name}_origin"] = "%.2f,%.2f,%.2f" % (x, y, z)
            convars[f"{name}_yaw"] = "%g" % yaw
            zone = store_zone(name, x, y, z, yaw)
            if zone and name == a.names[0]:
                convars["open77_pedestrians_exclusions"] = zone
    for name in a.load:
        add_unique(load, name)

    if json.dumps(cfg, sort_keys=True) == before:
        print("server.jsonc: nothing to change")
        return 0
    backup = a.config + ".bak-shopkit"
    if not os.path.exists(backup):
        shutil.copy2(a.config, backup)
        print(f"server.jsonc: the original is kept as {os.path.basename(backup)}"
              + (" (its // comments are not in the new file)" if had_comments else ""))
    with open(a.config, "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2, ensure_ascii=False)
        f.write("\n")
    print("server.jsonc changed: restart the server for convars and resources.load (dev/local_stack.sh down, up)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
