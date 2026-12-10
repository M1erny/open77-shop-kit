"""Small GLB (glTF 2.0 binary) reader and writer for the world tools. Python 3 standard library only.

The store frame used everywhere in this kit: metres, +X right when you stand on the street facing the
shop, +Y into the shop, +Z up (Blender's frame). glTF files are +Y up: a glTF point (x, y, z) is the
store point (x, -z, y). Blender's glTF exporter does that turn for you.
"""
import json
import math
import struct

GLB_MAGIC, CHUNK_JSON, CHUNK_BIN = 0x46546C67, 0x4E4F534A, 0x004E4942
COMPONENT = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}
WIDTH = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


class Glb:
    def __init__(self, path):
        data = open(path, "rb").read()
        magic, version, length = struct.unpack_from("<III", data, 0)
        if magic != GLB_MAGIC or version != 2:
            raise ValueError(f"{path}: not a glTF 2.0 binary (.glb)")
        jlen, jtype = struct.unpack_from("<II", data, 12)
        if jtype != CHUNK_JSON:
            raise ValueError(f"{path}: the first chunk is not JSON")
        self.path = path
        self.json = json.loads(data[20:20 + jlen])
        self.bin = b""
        at = 20 + jlen
        if at + 8 <= len(data):
            blen, btype = struct.unpack_from("<II", data, at)
            if btype == CHUNK_BIN:
                self.bin = data[at + 8:at + 8 + blen]

    # ---- accessors -------------------------------------------------------------------------
    def accessor(self, index):
        """The values of one accessor as a list of tuples."""
        a = self.json["accessors"][index]
        if "bufferView" not in a:
            return [(0.0,) * WIDTH[a["type"]]] * a["count"]
        view = self.json["bufferViews"][a["bufferView"]]
        fmt = COMPONENT[a["componentType"]]
        n = WIDTH[a["type"]]
        size = struct.calcsize("<" + fmt)
        stride = view.get("byteStride", size * n)
        base = view.get("byteOffset", 0) + a.get("byteOffset", 0)
        return [struct.unpack_from("<" + fmt * n, self.bin, base + k * stride) for k in range(a["count"])]

    def positions(self, mesh_index):
        """Every POSITION of a mesh (all primitives), in the mesh's own frame (glTF axes)."""
        out = []
        for prim in self.json["meshes"][mesh_index]["primitives"]:
            out.extend(self.accessor(prim["attributes"]["POSITION"]))
        return out

    def triangles(self, mesh_index):
        n = 0
        for prim in self.json["meshes"][mesh_index]["primitives"]:
            if prim.get("mode", 4) != 4:
                continue
            if "indices" in prim:
                n += self.json["accessors"][prim["indices"]]["count"] // 3
            else:
                n += self.json["accessors"][prim["attributes"]["POSITION"]]["count"] // 3
        return n

    # ---- the node tree -----------------------------------------------------------------------
    def walk(self):
        """(node index, node, world matrix) for every node of the default scene, parents first."""
        js = self.json
        scene = js.get("scenes", [{}])[js.get("scene", 0)] if js.get("scenes") else {"nodes": list(range(len(js.get("nodes", []))))}
        stack = [(i, IDENTITY) for i in reversed(scene.get("nodes", []))]
        while stack:
            i, parent = stack.pop()
            node = js["nodes"][i]
            world = mul(parent, local_matrix(node))
            yield i, node, world
            for c in reversed(node.get("children", [])):
                stack.append((c, world))

    def write(self, path):
        """Writes the (possibly edited) JSON with the same binary chunk."""
        j = json.dumps(self.json, separators=(",", ":")).encode()
        j += b" " * (-len(j) % 4)
        b = self.bin + b"\0" * (-len(self.bin) % 4)
        chunks = struct.pack("<II", len(j), CHUNK_JSON) + j
        if b:
            chunks += struct.pack("<II", len(b), CHUNK_BIN) + b
        with open(path, "wb") as f:
            f.write(struct.pack("<III", GLB_MAGIC, 2, 12 + len(chunks)) + chunks)


# ---- 4x4 matrices, column-major as glTF stores them ---------------------------------------------
IDENTITY = (1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0)


def mul(a, b):
    out = [0.0] * 16
    for col in range(4):
        for row in range(4):
            out[col * 4 + row] = sum(a[k * 4 + row] * b[col * 4 + k] for k in range(4))
    return tuple(out)


def local_matrix(node):
    if "matrix" in node:
        return tuple(float(v) for v in node["matrix"])
    tx, ty, tz = node.get("translation", (0.0, 0.0, 0.0))
    qx, qy, qz, qw = node.get("rotation", (0.0, 0.0, 0.0, 1.0))
    sx, sy, sz = node.get("scale", (1.0, 1.0, 1.0))
    r = (1 - 2 * (qy * qy + qz * qz), 2 * (qx * qy + qz * qw), 2 * (qx * qz - qy * qw),
         2 * (qx * qy - qz * qw), 1 - 2 * (qx * qx + qz * qz), 2 * (qy * qz + qx * qw),
         2 * (qx * qz + qy * qw), 2 * (qy * qz - qx * qw), 1 - 2 * (qx * qx + qy * qy))
    return (r[0] * sx, r[1] * sx, r[2] * sx, 0.0,
            r[3] * sy, r[4] * sy, r[5] * sy, 0.0,
            r[6] * sz, r[7] * sz, r[8] * sz, 0.0,
            tx, ty, tz, 1.0)


def apply(m, p):
    x, y, z = p
    return (m[0] * x + m[4] * y + m[8] * z + m[12],
            m[1] * x + m[5] * y + m[9] * z + m[13],
            m[2] * x + m[6] * y + m[10] * z + m[14])


def to_store(p):
    """glTF (Y up) -> store frame (Z up)."""
    return (p[0], -p[2], p[1])


def axis_columns(m):
    """The node's three local axes in glTF world space (with scale)."""
    return (m[0], m[1], m[2]), (m[4], m[5], m[6]), (m[8], m[9], m[10])


def length(v):
    return math.sqrt(sum(c * c for c in v))
