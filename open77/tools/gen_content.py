#!/usr/bin/env python3
"""Turns the shop's JSON content into the Lua file both runtimes load.

    python3 open77/tools/gen_content.py [--resource open77/resources/shop] [--check]

Reads <resource>/content/catalog.json, store.json and pickmap.json, checks them against each other
and writes <resource>/shared/content.lua (a shared_script: the server and every client load it).
The kit's core files are taken as they are (../core/README.md): catalogue.json for catalog.json
(currency in "store", ageRestricted on a product or a category), and layout.json for store.json
(the sales floor, interaction points "till*" with their "target", "entrance", "mapBlip").
--check writes nothing and fails when content.lua is not what the JSON makes (the offline suite runs it).

Why a generated Lua file: the OPEN//77 server sandbox has no io and no require, and a client receives
only the files the manifest lists. One generated table is the same on both sides, and nothing about the
products has to travel in a callback answer (the game client drops a frame over 1,024 JSON values).
"""
import argparse
import hashlib
import json
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_RESOURCE = os.path.join(HERE, "..", "resources", "shop")
ID = re.compile(r"^[a-z0-9_]{1,48}$")
LUA_NAME = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
LUA_KEYWORDS = {"and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if", "in",
                "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while"}


class Bad(Exception):
    pass


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        raise Bad(f"missing {path}")
    except json.JSONDecodeError as e:
        raise Bad(f"{path}: not valid JSON ({e})")


def text_map(v, where):
    """A name in several languages: {"en": "...", ...}; a bare string is English."""
    if isinstance(v, str):
        v = {"en": v}
    if not isinstance(v, dict) or not isinstance(v.get("en"), str) or not v["en"].strip():
        raise Bad(f"{where}: needs an English text ({{\"en\": \"...\"}})")
    for lang, s in v.items():
        if not re.match(r"^[a-z]{2}$", lang) or not isinstance(s, str):
            raise Bad(f"{where}: language keys are two letters, values text ({lang!r})")
        if len(s.encode()) > 120:
            raise Bad(f"{where}.{lang}: longer than 120 bytes (cards and receipts cut it anyway)")
    return v


def vec3(v, where):
    if not (isinstance(v, list) and len(v) == 3 and all(isinstance(c, (int, float)) and math.isfinite(c) for c in v)):
        raise Bad(f"{where}: needs [x, y, z] in metres")
    return [float(c) for c in v]


def check_catalog(cat):
    cats, adult_cats = {}, set()
    for i, c in enumerate(cat.get("categories", [])):
        if not ID.match(str(c.get("id", ""))):
            raise Bad(f"catalog.categories[{i}].id: lowercase letters, digits and _ only")
        cats[c["id"]] = {"id": c["id"], "name": text_map(c.get("name"), f"category {c['id']}")}
        if c.get("ageRestricted") is True or c.get("age18") is True:
            adult_cats.add(c["id"])
    products, seen = [], set()
    for i, p in enumerate(cat.get("products", [])):
        pid = p.get("id")
        if not isinstance(pid, str) or not ID.match(pid):
            raise Bad(f"catalog.products[{i}].id {pid!r}: lowercase letters, digits and _ only, at most 48")
        if pid in seen:
            raise Bad(f"catalog: product {pid} twice")
        seen.add(pid)
        price = p.get("price")
        if not isinstance(price, int) or isinstance(price, bool) or price < 0 or price > 1_000_000:
            raise Bad(f"product {pid}: price must be whole eddies from 0 to 1,000,000")
        if p.get("category") not in cats:
            raise Bad(f"product {pid}: category {p.get('category')!r} is not in catalog.categories")
        weight = p.get("weightG", 100)
        if not isinstance(weight, int) or weight < 0 or weight > 100_000:
            raise Bad(f"product {pid}: weightG must be whole grams from 0 to 100,000")
        out = {"id": pid, "name": text_map(p.get("name"), f"product {pid}.name"), "price": price,
               "category": p["category"], "weightG": weight}
        if p.get("age18") is True or p.get("ageRestricted") is True or p["category"] in adult_cats:
            out["age18"] = True
        if "desc" in p:
            out["desc"] = text_map(p["desc"], f"product {pid}.desc")
        products.append(out)
    if not products:
        raise Bad("catalog: no products")
    currency = cat.get("currency") or (cat.get("store") or {}).get("currency") or "eddies"
    if not isinstance(currency, str) or not re.match(r"^[a-z]{2,16}$", currency):
        raise Bad("catalog.currency: a short lowercase word (eddies)")
    return {"currency": currency, "categories": list(cats.values()), "products": products}


def check_store(st):
    fp = st.get("footprint") or {}
    lo, hi = vec3(fp.get("min"), "store.footprint.min"), vec3(fp.get("max"), "store.footprint.max")
    if any(hi[k] <= lo[k] for k in range(3)):
        raise Bad("store.footprint: max must be above min on every axis")
    tills = []
    for i, t in enumerate(st.get("tills", [])):
        if not ID.match(str(t.get("id", ""))):
            raise Bad(f"store.tills[{i}].id: lowercase letters, digits and _ only")
        r = t.get("radius", 1.6)
        if not isinstance(r, (int, float)) or not 0.5 <= r <= 5:
            raise Bad(f"store.tills[{i}].radius: 0.5 to 5 metres")
        tills.append({"id": t["id"], "at": vec3(t.get("at"), f"store.tills[{i}].at"), "radius": float(r),
                      "name": text_map(t.get("name", {"en": "Till"}), f"store.tills[{i}].name")})
    if not tills:
        raise Bad("store.tills: at least one till")
    out = {"id": st.get("id", "shop"), "name": text_map(st.get("name"), "store.name"),
           "footprint": {"min": lo, "max": hi}, "tills": tills}
    if "entrance" in st:
        out["entrance"] = {"at": vec3(st["entrance"].get("at"), "store.entrance.at")}
    if "blip" in st:
        b = st["blip"]
        out["blip"] = {"at": vec3(b.get("at"), "store.blip.at"), "sprite": str(b.get("sprite", "food")),
                       "title": text_map(b.get("title", st.get("name")), "store.blip.title"),
                       "description": text_map(b.get("description", b.get("title", st.get("name"))), "store.blip.description")}
    zones = []
    for i, z in enumerate(st.get("pedestrians", [])):
        zones.append({"id": str(z.get("id", f"zone{i + 1}")), "at": vec3(z.get("at"), f"store.pedestrians[{i}].at"),
                      "radius": float(z.get("radius", 6)), "height": float(z.get("height", 5))})
    out["pedestrians"] = zones
    return out


def store_from_layout(layout, catalog_raw):
    """A store.json made from the kit's core layout.json (../core/schemas/layout.schema.json)."""
    floor = (layout.get("footprint") or {}).get("salesFloor") or {}
    points = layout.get("interactionPoints") or {}
    tills = []
    for pid, p in points.items():
        if pid.lower().startswith("till") or "checkout" in pid.lower():
            at = p.get("target") or [p["position"][0], p["position"][1], 1.0]
            tills.append({"id": re.sub(r"[^a-z0-9_]", "_", pid.lower()), "at": at, "radius": p.get("radius", 1.6),
                          "name": p.get("name", {"en": "Till"})})
    name = ((catalog_raw.get("store") or {}).get("name")) or {"en": str(layout.get("store", "Shop"))}
    out = {"id": str(layout.get("store", "shop")), "name": name, "footprint": floor, "tills": tills}
    if "entrance" in points:
        out["entrance"] = {"at": points["entrance"]["position"]}
    blip = points.get("mapBlip") or points.get("entrance")
    if blip:
        out["blip"] = {"at": blip["position"], "sprite": "food", "title": name}
    lo, hi = floor.get("min", [0, 0, 0]), floor.get("max", [1, 1, 1])
    centre = [(lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, 1.0]
    radius = round(max(hi[0] - lo[0], hi[1] - lo[1]) / 2 + 1.0, 2)
    out["pedestrians"] = [{"id": "shell", "at": centre, "radius": radius, "height": 5.0}]
    return out


def check_pickmap(pm, products, store):
    ids = {p["id"] for p in products}
    plist = pm.get("products")
    if not isinstance(plist, list) or not plist:
        raise Bad("pickmap.products: the list of product ids the facings point into")
    for pid in plist:
        if pid not in ids:
            raise Bad(f"pickmap: product {pid!r} stands on a shelf but is not in catalog.json")
    lo, hi = store["footprint"]["min"], store["footprint"]["max"]
    facings = []
    for i, f in enumerate(pm.get("facings", [])):
        if not (isinstance(f, list) and len(f) == 9):
            raise Bad(f"pickmap.facings[{i}]: 9 numbers (product x y z hx hy hz yaw out)")
        if not (isinstance(f[0], int) and 1 <= f[0] <= len(plist)):
            raise Bad(f"pickmap.facings[{i}]: product index {f[0]} out of range")
        if f[8] not in (1, 2, 3, 4):
            raise Bad(f"pickmap.facings[{i}]: out must be 1 (+x), 2 (-x), 3 (+y) or 4 (-y)")
        if not all(isinstance(v, (int, float)) and math.isfinite(v) for v in f[1:8]) or min(f[4:7]) <= 0:
            raise Bad(f"pickmap.facings[{i}]: bad numbers")
        if not all(lo[k] - 0.5 <= f[1 + k] <= hi[k] + 0.5 for k in range(3)):
            raise Bad(f"pickmap.facings[{i}] ({plist[f[0] - 1]}) stands outside store.footprint: wrong frame or origin?")
        facings.append([f[0]] + [float(v) for v in f[1:8]] + [f[8]])
    if not facings:
        raise Bad("pickmap: no facings")
    return {"products": plist, "facings": facings}


# ---- Lua writer ----------------------------------------------------------------------------------
def lua_string(s):
    out = ['"']
    for ch in s:
        o = ord(ch)
        if ch == '"':
            out.append('\\"')
        elif ch == "\\":
            out.append("\\\\")
        elif ch == "\n":
            out.append("\\n")
        elif o < 32 or o == 127:
            out.append("\\%03d" % o)
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def lua_number(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    r = repr(float(v))
    return r if ("." in r or "e" in r) else r + ".0"


def lua(v, indent=""):
    if isinstance(v, str):
        return lua_string(v)
    if isinstance(v, (bool, int, float)):
        return lua_number(v)
    if v is None:
        raise Bad("null in content: leave the key out instead")
    nxt = indent + "  "
    if isinstance(v, list):
        if all(not isinstance(x, (list, dict)) for x in v):
            return "{ " + ", ".join(lua(x) for x in v) + " }" if v else "{}"
        return "{\n" + ",\n".join(nxt + lua(x, nxt) for x in v) + ",\n" + indent + "}"
    if isinstance(v, dict):
        parts = []
        for k, x in v.items():
            key = k if (LUA_NAME.match(k) and k not in LUA_KEYWORDS) else "[" + lua_string(k) + "]"
            parts.append(nxt + key + " = " + lua(x, nxt))
        if not parts:
            return "{}"
        return "{\n" + ",\n".join(parts) + ",\n" + indent + "}"
    raise Bad(f"cannot write {type(v).__name__} to Lua")


def render(resource):
    c = os.path.join(resource, "content")
    def first(*names):
        for n in names:
            if os.path.exists(os.path.join(c, n)):
                return os.path.join(c, n)
        raise Bad(f"missing {os.path.join(c, names[0])}")
    raw = {"catalog": load(first("catalog.json", "catalogue.json")), "pickmap": load(first("pickmap.json"))}
    if os.path.exists(os.path.join(c, "store.json")) or not os.path.exists(os.path.join(c, "layout.json")):
        raw["store"] = load(first("store.json"))
    else:
        raw["store"] = store_from_layout(load(os.path.join(c, "layout.json")), raw["catalog"])
    catalog = check_catalog(raw["catalog"])
    store = check_store(raw["store"])
    pickmap = check_pickmap(raw["pickmap"], catalog["products"], store)
    digest = hashlib.sha256(json.dumps([catalog, store, pickmap], sort_keys=True).encode()).hexdigest()[:12]
    facings = "{\n" + ",\n".join("    { " + ", ".join(lua_number(x) for x in f) + " }" for f in pickmap["facings"]) + ",\n  }"
    body = [
        "-- =============================================================================",
        "-- GENERATED by open77/tools/gen_content.py from content/catalog.json, store.json",
        "-- and pickmap.json. Do not edit: change the JSON and run the tool again.",
        "-- Loaded by the server and by every client (shared_script in open77.lua).",
        "-- =============================================================================",
        "ShopContent = {",
        "  version = " + lua_string(digest) + ",",
        "  catalog = " + lua(catalog, "  ") + ",",
        "  store = " + lua(store, "  ") + ",",
        "  pickmap = {",
        "    products = " + lua(pickmap["products"], "    ") + ",",
        "    facings = " + facings.replace("\n  }", "\n    }") + ",",
        "  },",
        "}",
        "",
    ]
    stats = f"{len(catalog['products'])} products, {len(store['tills'])} till(s), {len(pickmap['facings'])} packs, version {digest}"
    return "\n".join(body), stats


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--resource", default=DEFAULT_RESOURCE)
    ap.add_argument("--check", action="store_true", help="fail when shared/content.lua is stale; write nothing")
    a = ap.parse_args()
    out = os.path.join(a.resource, "shared", "content.lua")
    try:
        text, stats = render(a.resource)
    except Bad as e:
        print("gen_content: " + str(e), file=sys.stderr)
        return 1
    if a.check:
        old = open(out, encoding="utf-8").read() if os.path.exists(out) else ""
        if old != text:
            print(f"gen_content: {out} is stale: run python3 open77/tools/gen_content.py", file=sys.stderr)
            return 1
        print("content.lua is fresh: " + stats)
        return 0
    with open(out, "w", encoding="utf-8") as f:
        f.write(text)
    print(f"written {os.path.relpath(out)}: {stats}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
