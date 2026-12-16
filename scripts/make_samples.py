#!/usr/bin/env python3
"""Writes the sample models in samples/ and the .blend test files in tests/fixtures/.

Standard library only. The .blend files are synthetic: a real header, a thumbnail block
and an end block, in each layout Blender has used (plain, gzip, zstd, and the Blender 5 header).
"""
import base64
import gzip
import json
import math
import os
import shutil
import struct
import subprocess
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SAMPLES = os.path.join(ROOT, "samples")
FIXTURES = os.path.join(ROOT, "tests", "fixtures")


# ---------------------------------------------------------------- shapes

def torus_knot(p=2, q=3, segments=220, sides=18, radius=0.11):
    """Vertices, normals and triangles of a (p, q) torus knot tube."""
    def curve(t):
        r = 0.5 + 0.22 * math.cos(q * t)
        return (r * math.cos(p * t), 0.22 * math.sin(q * t), r * math.sin(p * t))

    def sub(a, b): return tuple(x - y for x, y in zip(a, b))
    def cross(a, b): return (a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0])
    def norm(a):
        l = math.sqrt(sum(x * x for x in a)) or 1
        return tuple(x / l for x in a)

    verts, normals, tris = [], [], []
    for i in range(segments):
        t = 2 * math.pi * i / segments
        c, n = curve(t), curve(t + 0.001)
        tangent = norm(sub(n, c))
        side = norm(cross(tangent, (0, 1, 0)))
        up = norm(cross(side, tangent))
        for j in range(sides):
            a = 2 * math.pi * j / sides
            d = tuple(math.cos(a) * s + math.sin(a) * u for s, u in zip(side, up))
            verts.append(tuple(cc + radius * dd for cc, dd in zip(c, d)))
            normals.append(d)
    for i in range(segments):
        for j in range(sides):
            a = i * sides + j
            b = ((i + 1) % segments) * sides + j
            c = ((i + 1) % segments) * sides + (j + 1) % sides
            d = i * sides + (j + 1) % sides
            tris += [(a, b, c), (a, c, d)]
    return verts, normals, tris


def cube():
    """A cube with its own vertices per face, so each face gets the whole texture."""
    faces = [((1, 0, 0), (0, 0, -1), (0, 1, 0)), ((-1, 0, 0), (0, 0, 1), (0, 1, 0)),
             ((0, 1, 0), (1, 0, 0), (0, 0, -1)), ((0, -1, 0), (1, 0, 0), (0, 0, 1)),
             ((0, 0, 1), (1, 0, 0), (0, 1, 0)), ((0, 0, -1), (-1, 0, 0), (0, 1, 0))]
    verts, normals, uvs, tris = [], [], [], []
    for n, u, v in faces:
        base = len(verts)
        for su, sv in [(-1, -1), (1, -1), (1, 1), (-1, 1)]:
            verts.append(tuple(0.5 * (n[k] + su * u[k] + sv * v[k]) for k in range(3)))
            normals.append(n)
            uvs.append(((su + 1) / 2, 1 - (sv + 1) / 2))
        tris += [(base, base + 1, base + 2), (base, base + 2, base + 3)]
    return verts, normals, uvs, tris


def pebble(rings=40, segments=64):
    """A lumpy sphere, Z-up like a 3D scan."""
    verts, tris = [], []
    for r in range(rings + 1):
        phi = math.pi * r / rings
        for s in range(segments):
            th = 2 * math.pi * s / segments
            bump = 1 + 0.08 * math.sin(3 * th) * math.sin(4 * phi) + 0.04 * math.cos(7 * th + 2 * phi)
            verts.append((0.6 * bump * math.sin(phi) * math.cos(th),
                          0.45 * bump * math.sin(phi) * math.sin(th),
                          0.35 * bump * math.cos(phi) + 0.35))
    for r in range(rings):
        for s in range(segments):
            a = r * segments + s
            b = r * segments + (s + 1) % segments
            c = (r + 1) * segments + (s + 1) % segments
            d = (r + 1) * segments + s
            tris += [(a, d, c), (a, c, b)]
    return verts, tris


# ---------------------------------------------------------------- pictures

def png(width, height, pixel):
    """A PNG file from pixel(x, y) -> (r, g, b, a)."""
    rows = b"".join(b"\0" + bytes(c for x in range(width) for c in pixel(x, y)) for y in range(height))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


def checker(x, y):
    on = (x // 32 + y // 32) % 2 == 0
    return (245, 166, 35, 255) if on else (32, 32, 36, 255)


def badge(x, y, size=128):
    """A soft orange disc on transparency: a stand-in for a Blender viewport thumbnail."""
    dx, dy = x - size / 2 + 0.5, y - size / 2 + 0.5
    d = math.sqrt(dx * dx + dy * dy) / (size * 0.42)
    if d > 1:
        return (0, 0, 0, 0)
    light = max(0.0, 1 - math.sqrt((dx + 18) ** 2 + (dy + 22) ** 2) / (size * 0.6))
    return (int(160 + 95 * light), int(80 + 90 * light), int(20 + 40 * light), 255)


# ---------------------------------------------------------------- writers

def write_obj(path, verts, normals, tris):
    with open(path, "w") as f:
        f.write("# torus knot, written by peek3d/scripts/make_samples.py\n")
        f.writelines(f"v {x:.5f} {y:.5f} {z:.5f}\n" for x, y, z in verts)
        f.writelines(f"vn {x:.5f} {y:.5f} {z:.5f}\n" for x, y, z in normals)
        f.writelines(f"f {a+1}//{a+1} {b+1}//{b+1} {c+1}//{c+1}\n" for a, b, c in tris)


def write_stl(path, verts, tris):
    with open(path, "wb") as f:
        f.write(b"peek3d sample".ljust(80, b"\0") + struct.pack("<I", len(tris)))
        for a, b, c in tris:
            f.write(struct.pack("<3f", 0, 0, 0))
            for v in (a, b, c):
                f.write(struct.pack("<3f", *verts[v]))
            f.write(b"\0\0")


def write_ply(path, verts, tris):
    with open(path, "w") as f:
        f.write(f"ply\nformat ascii 1.0\nelement vertex {len(verts)}\nproperty float x\nproperty float y\n"
                f"property float z\nelement face {len(tris)}\nproperty list uchar int vertex_indices\nend_header\n")
        f.writelines(f"{x:.5f} {y:.5f} {z:.5f}\n" for x, y, z in verts)
        f.writelines(f"3 {a} {b} {c}\n" for a, b, c in tris)


def gltf(verts, normals, tris, uvs=None, image=None, color=(1, 1, 1, 1), metallic=0.0, roughness=0.5):
    """The JSON and binary buffer of a one-mesh glTF."""
    blob = bytearray()
    views, accessors = [], []

    def add(data, target=None):
        while len(blob) % 4:
            blob.append(0)
        view = {"buffer": 0, "byteOffset": len(blob), "byteLength": len(data)}
        if target:
            view["target"] = target
        blob.extend(data)
        views.append(view)
        return len(views) - 1

    def accessor(values, kind, component, count, extra=None):
        fmt = {5126: "f", 5125: "I"}[component]
        view = add(struct.pack(f"<{len(values)}{fmt}", *values), 34963 if component == 5125 else 34962)
        a = {"bufferView": view, "componentType": component, "count": count, "type": kind}
        a.update(extra or {})
        accessors.append(a)
        return len(accessors) - 1

    flat = [c for v in verts for c in v]
    lo = [min(v[k] for v in verts) for k in range(3)]
    hi = [max(v[k] for v in verts) for k in range(3)]
    attributes = {"POSITION": accessor(flat, "VEC3", 5126, len(verts), {"min": lo, "max": hi}),
                  "NORMAL": accessor([c for n in normals for c in n], "VEC3", 5126, len(normals))}
    if uvs:
        attributes["TEXCOORD_0"] = accessor([c for uv in uvs for c in uv], "VEC2", 5126, len(uvs))
    indices = accessor([i for t in tris for i in t], "SCALAR", 5125, len(tris) * 3)
    pbr = {"baseColorFactor": list(color), "metallicFactor": metallic, "roughnessFactor": roughness}
    doc = {"asset": {"version": "2.0", "generator": "peek3d make_samples.py"},
           "scene": 0, "scenes": [{"nodes": [0]}],
           "nodes": [{"mesh": 0, "rotation": [0.0, 0.3826834, 0.0, 0.9238795]}],
           "meshes": [{"primitives": [{"attributes": attributes, "indices": indices, "material": 0}]}],
           "materials": [{"pbrMetallicRoughness": pbr}],
           "accessors": accessors, "bufferViews": views}
    if image:
        doc["images"] = [{"bufferView": add(image), "mimeType": "image/png"}]
        doc["textures"] = [{"source": 0}]
        pbr["baseColorTexture"] = {"index": 0}
    while len(blob) % 4:
        blob.append(0)
    doc["buffers"] = [{"byteLength": len(blob)}]
    return doc, bytes(blob)


def write_glb(path, doc, blob):
    text = json.dumps(doc, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    body = struct.pack("<II", len(text), 0x4E4F534A) + text + struct.pack("<II", len(blob), 0x004E4942) + blob
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, 12 + len(body)) + body)


def write_gltf(path, doc, blob):
    doc["buffers"][0]["uri"] = "data:application/octet-stream;base64," + base64.b64encode(blob).decode()
    with open(path, "w") as f:
        json.dump(doc, f)


def blend(header, large, size=128):
    """A minimal .blend: header, a REND block, the TEST thumbnail block (bottom row first), ENDB."""
    pixels = bytearray()
    for y in reversed(range(size)):
        for x in range(size):
            pixels += bytes(badge(x, y, size))
    test = struct.pack("<ii", size, size) + bytes(pixels)
    def block(code, data):
        if large:   # code, SDNAnr, old pointer, length (64-bit), count (64-bit)
            return code + struct.pack("<iQqq", 0, 0, len(data), 1) + data
        return code + struct.pack("<iQii", len(data), 0, 0, 1) + data   # 8-byte pointers
    return header + block(b"REND", b"\0" * 72) + block(b"TEST", test) + block(b"ENDB", b"")


def main():
    os.makedirs(SAMPLES, exist_ok=True)
    os.makedirs(FIXTURES, exist_ok=True)
    verts, normals, tris = torus_knot()
    write_obj(os.path.join(SAMPLES, "torus-knot.obj"), verts, normals, tris)
    # STL is Z-up: turn the knot so it stands the same way after Peek3D turns it back.
    write_stl(os.path.join(SAMPLES, "torus-knot.stl"), [(x, -z, y) for x, y, z in verts], tris)
    pv, pt = pebble()
    write_ply(os.path.join(SAMPLES, "pebble.ply"), pv, pt)

    cv, cn, cuv, ct = cube()
    write_glb(os.path.join(SAMPLES, "crate.glb"), *gltf(cv, cn, ct, cuv, png(256, 256, checker), roughness=0.7))
    write_gltf(os.path.join(SAMPLES, "gold-knot.gltf"),
               *gltf(verts, normals, tris, color=(1.0, 0.71, 0.29, 1), metallic=1.0, roughness=0.3))

    plain = blend(b"BLENDER-v293", large=False)
    with open(os.path.join(FIXTURES, "legacy-plain.blend"), "wb") as f:
        f.write(plain)
    with open(os.path.join(FIXTURES, "legacy-gzip.blend"), "wb") as f:
        f.write(gzip.compress(plain))
    v5 = blend(b"BLENDER17-01v0500", large=True)
    with open(os.path.join(FIXTURES, "blender5.blend"), "wb") as f:
        f.write(v5)
    if shutil.which("zstd"):
        out = os.path.join(FIXTURES, "blender5-zstd.blend")
        subprocess.run(["zstd", "-q", "-f", "-o", out], input=v5, check=True)
    with open(os.path.join(FIXTURES, "no-thumbnail.blend"), "wb") as f:
        f.write(b"BLENDER-v293" + b"DNA1" + struct.pack("<iQii", 0, 0, 0, 1) + b"ENDB" + struct.pack("<iQii", 0, 0, 0, 1))
    print("samples:", sorted(os.listdir(SAMPLES)))
    print("fixtures:", sorted(os.listdir(FIXTURES)))


if __name__ == "__main__":
    main()
