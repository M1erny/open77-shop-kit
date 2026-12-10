"""What the Unreal level is built from: a level file (engines/unreal/levels/*.json) read into plain lists.
No engine here, so everything can be checked without Unreal:

  python3 engines/unreal/scripts/shop_level.py engines/unreal/levels/corner24.json      # prints a summary

The level file:
  name        the level's name (letters, digits, _): the map is /Game/Shop/<name>/Map
  modules     the shop's GLB modules: { name, file, solid?, pivot? }. solid modules stop a visitor (walls,
              fixtures, floor); the others (doors, signs, goods) do not collide.
  goods       optional { manifest, pickmap }: one model per product (core/schemas/model-manifest) placed at
              every facing of the pick map (core/schemas/pickmap). Products without a model are skipped.
  lights      optional: a lights.json (name, type point|spot|area, position, rotation_deg, color, power_w,
              size, cone_deg, radius: Blender's units), as open77/world/example writes it.
  start       { position, yaw }: where a visitor starts, eyes at position (store-local metres); yaw 0 faces +Y.
  exposure    optional exposure compensation (default 0).
Paths are relative to the level file. Every place is store-local: metres, +X right seen from the street,
+Y into the shop, +Z up.

Store-local to Unreal: (x, y, z) m -> (100x, -100y, 100z) cm. That is what Unreal's glTF importer does to a
module exported from Blender (glTF y-up), so modules, goods, lights and the start agree.
"""
from __future__ import annotations

import json
import math
import struct
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


def ue_point(p) -> tuple[float, float, float]:
    """Store-local metres to Unreal centimetres."""
    return (p[0] * 100.0, -p[1] * 100.0, p[2] * 100.0)


def ue_pack_yaw(yaw_deg: float) -> float:
    """A pack's yaw (0 = its front faces -Y, counter-clockwise) as Unreal's yaw for its imported GLB, whose
    front (glTF +Z) lands on Unreal +Y. Unreal's yaw turns +X towards +Y, the mirror of store-local, so it flips."""
    return _norm(-yaw_deg)


def ue_view_yaw(yaw_deg: float) -> float:
    """A person's yaw (0 = facing +Y into the shop, +90 facing -X) as Unreal's yaw (0 = facing +X)."""
    return _norm(-(yaw_deg + 90.0))


def _norm(a: float) -> float:
    a = math.fmod(a, 360.0)
    if a > 180.0:
        a -= 360.0
    if a <= -180.0:
        a += 360.0
    return round(a, 6)


def blender_axes(rot_deg):
    """The x, y and z axes of something Blender turned by these XYZ Euler angles (Rz * Ry * Rx)."""
    a, b, c = (math.radians(v) for v in rot_deg)
    ca, sa, cb, sb, cc, sc = math.cos(a), math.sin(a), math.cos(b), math.sin(b), math.cos(c), math.sin(c)
    return ((cc * cb, sc * cb, -sb),
            (cc * sb * sa - sc * ca, sc * sb * sa + cc * ca, cb * sa),
            (cc * sb * ca + sc * sa, sc * sb * ca - cc * sa, cb * ca))


def glb_json(path) -> dict:
    with open(path, "rb") as fh:
        head = fh.read(20)
        if head[:4] != b"glTF":
            raise ValueError(f"{path}: not a glTF binary")
        length = struct.unpack_from("<I", head, 12)[0]
        return json.loads(fh.read(length))


class Level:
    def __init__(self, path):
        self.path = Path(path).resolve()
        self.base = self.path.parent
        self.doc = json.loads(self.path.read_text(encoding="utf-8"))
        self.name = self.doc["name"]
        if not self.name.replace("_", "").isalnum():
            raise ValueError("level name: letters, digits and _ only")

    def _file(self, rel) -> Path:
        return (self.base / rel).resolve()

    def modules(self, patched_dir: Path | None = None) -> list[dict]:
        """Each module: name, file (a coplanar-fixed copy from patched_dir when it is there and newer), solid,
        pivot (store-local metres of the module's own origin)."""
        out = []
        for m in self.doc.get("modules", []):
            source = self._file(m["file"])
            use = source
            if patched_dir is not None:
                copy = Path(patched_dir) / source.name
                if copy.exists() and source.exists() and copy.stat().st_mtime >= source.stat().st_mtime:
                    use = copy
            out.append({"name": m["name"], "file": str(use), "source": str(source), "solid": bool(m.get("solid", False)),
                        "pivot": tuple(m.get("pivot", (0.0, 0.0, 0.0)))})
        return out

    def goods(self) -> tuple[list[dict], list[dict], list[str]]:
        """(models, placements, warnings). models: { id, file, dims }; placements: { model, location (cm),
        yaw (Unreal degrees) } with the pack standing on its base, as the GLB's origin is."""
        g = self.doc.get("goods")
        if not g:
            return [], [], []
        manifest_path = self._file(g["manifest"])
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        pickmap = json.loads(self._file(g["pickmap"]).read_text(encoding="utf-8"))
        by_id = {m["id"]: m for m in manifest.get("products", [])}
        model_of = pickmap.get("models") or pickmap["products"]
        warnings, used, placements = [], {}, []
        for f in pickmap["facings"]:
            idx, x, y, z, hx, hy, hz, yaw = f[:8]
            model_id = model_of[idx - 1]
            entry = by_id.get(model_id)
            if entry is None:
                if model_id not in used:
                    warnings.append(f"no model {model_id} in {manifest_path.name}: its packs are left out")
                    used[model_id] = None
                continue
            used[model_id] = entry
            placements.append({"model": model_id, "location": ue_point((x, y, z - hz)), "yaw": ue_pack_yaw(yaw)})
        models = [{"id": k, "file": str((manifest_path.parent / v["file"]).resolve()), "dims": v["dims"]}
                  for k, v in used.items() if v is not None]
        return models, placements, warnings

    def lights(self) -> list[dict]:
        """Lights in Unreal's terms. Power stays in Blender's units (a P-watt lamp: P / 4 pi candela-like units),
        as the modules' glowing materials carry Blender's emission strengths: kept together, signs and lamps agree."""
        rel = self.doc.get("lights")
        if not rel:
            return []
        out = []
        for light in json.loads(self._file(rel).read_text(encoding="utf-8"))["lights"]:
            x, _, z = blender_axes(light.get("rotation_deg", (0, 0, 0)))
            forward = (-z[0], z[1], -z[2])               # Blender lights shine down their own -Z; y flipped for Unreal
            right = (x[0], -x[1], x[2])
            out.append({
                "name": light["name"], "type": light["type"], "location": ue_point(light["position"]),
                "forward": forward, "right": right, "color": tuple(light.get("color", (1, 1, 1))),
                "intensity": float(light["power_w"]) / (4.0 * math.pi),
                "size": tuple(v * 100.0 for v in light.get("size", (0.5, 0.5))),
                "cone_deg": float(light.get("cone_deg") or 60.0),
                "radius": float(light.get("radius") or 0.05) * 100.0,
            })
        return out

    def start(self) -> dict:
        s = self.doc.get("start", {"position": (0.0, -1.5, 1.62), "yaw": 0.0})
        return {"location": ue_point(s["position"]), "yaw": ue_view_yaw(float(s.get("yaw", 0.0)))}

    def exposure(self) -> float:
        return float(self.doc.get("exposure", 0.0))


def main(argv) -> int:
    if len(argv) != 2:
        print("usage: shop_level.py <level.json>")
        return 2
    level = Level(argv[1])
    problems = 0
    print(f"level {level.name} ({level.path})")
    for m in level.modules():
        exists = Path(m["file"]).exists()
        problems += not exists
        size = f"{Path(m['file']).stat().st_size / 1e6:6.2f} MB" if exists else "MISSING"
        print(f"  module {m['name']:12s} {'solid' if m['solid'] else 'open ':5s} {size}  {m['file']}")
    try:
        models, placements, warnings = level.goods()
    except FileNotFoundError as e:
        print(f"  goods: MISSING {e.filename}")
        models, placements, warnings = [], [], []
        problems += 1
    for w in warnings:
        print("  warning: " + w)
    missing = [m for m in models if not Path(m["file"]).exists()]
    problems += len(missing)
    for m in missing:
        print(f"  MISSING model file {m['file']}")
    print(f"  goods: {len(placements)} packs of {len(models)} models")
    try:
        lights = level.lights()
    except FileNotFoundError as e:
        print(f"  lights: MISSING {e.filename}")
        lights = []
        problems += 1
    print(f"  lights: {len(lights)}" + (f" (first {lights[0]['name']}, {lights[0]['intensity']:.2f})" if lights else ""))
    s = level.start()
    print(f"  start: {tuple(round(v, 1) for v in s['location'])} cm, yaw {s['yaw']}")
    if problems:
        print(f"  {problems} missing: see the level file's note for how to make them")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
