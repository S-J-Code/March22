"""Generate the visor's UV mask from the original player GLB. No dependencies."""

import json
import math
import struct
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODEL = ROOT / "assets/models/player/player.glb"
OUTPUT = ROOT / "assets/models/player/player_visor_mask.png"
SIZE = 2048

# Outline of the glass in a front orthographic view of the unposed model.
# Coordinates refer to a 760x920 projection, centered at x=380, floor y=875,
# with 480 pixels per meter. Keep the dark frame outside the outline.
OUTLINE = [
    (325, 123), (328, 116), (339, 111), (357, 108), (379, 107),
    (400, 108), (419, 112), (430, 117), (434, 124), (433, 142),
    (430, 155), (424, 164), (416, 172), (405, 177), (394, 179),
    (389, 177), (373, 177), (366, 180), (353, 179), (341, 174),
    (333, 167), (328, 157), (325, 144),
]


def glass_strength(x: float, y: float) -> float:
    inside = False
    distance2 = float("inf")
    for i, (ax, ay) in enumerate(OUTLINE):
        bx, by = OUTLINE[(i + 1) % len(OUTLINE)]
        if (ay > y) != (by > y) and x < (bx - ax) * (y - ay) / (by - ay) + ax:
            inside = not inside
        dx, dy = bx - ax, by - ay
        t = max(0.0, min(1.0, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)))
        distance2 = min(distance2, (x - ax - t * dx) ** 2 + (y - ay - t * dy) ** 2)
    if not inside:
        return 0.0
    distance = distance2 ** 0.5
    # A brighter rim leaves the dark glass and its texture visible in the center.
    return min(1.0, distance / 2.0) * (0.34 + 0.62 * math.exp(-distance / 5.0))


def main() -> None:
    with MODEL.open("rb") as file:
        file.read(12)
        length, _ = struct.unpack("<II", file.read(8))
        gltf = json.loads(file.read(length))
        length, _ = struct.unpack("<II", file.read(8))
        binary = file.read(length)

    def accessor(index: int, fmt: str) -> list:
        a = gltf["accessors"][index]
        v = gltf["bufferViews"][a["bufferView"]]
        offset = v.get("byteOffset", 0) + a.get("byteOffset", 0)
        stride = v.get("byteStride", struct.calcsize("<" + fmt))
        return [struct.unpack_from("<" + fmt, binary, offset + i * stride) for i in range(a["count"])]

    primitive = gltf["meshes"][0]["primitives"][0]
    positions = accessor(primitive["attributes"]["POSITION"], "3f")
    uvs = accessor(primitive["attributes"]["TEXCOORD_0"], "2f")
    indices = [v[0] for v in accessor(primitive["indices"], "H")]
    mask = bytearray(SIZE * SIZE)
    for start in range(0, len(indices), 3):
        ids = indices[start:start + 3]
        points = [positions[i] for i in ids]
        if max(p[2] for p in points) < 0.055 or max(p[1] for p in points) < 1.44 or min(p[1] for p in points) > 1.61:
            continue
        (u0, v0), (u1, v1), (u2, v2) = [(uvs[i][0] * SIZE, uvs[i][1] * SIZE) for i in ids]
        denominator = (v1 - v2) * (u0 - u2) + (u2 - u1) * (v0 - v2)
        if abs(denominator) < 0.000001:
            continue
        x0 = max(0, int(min(u0, u1, u2)))
        x1 = min(SIZE - 1, int(max(u0, u1, u2)) + 1)
        y0 = max(0, int(min(v0, v1, v2)))
        y1 = min(SIZE - 1, int(max(v0, v1, v2)) + 1)
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                a = ((v1 - v2) * (x + 0.5 - u2) + (u2 - u1) * (y + 0.5 - v2)) / denominator
                b = ((v2 - v0) * (x + 0.5 - u2) + (u0 - u2) * (y + 0.5 - v2)) / denominator
                c = 1.0 - a - b
                if min(a, b, c) < -0.00001:
                    continue
                px, py, pz = (a * points[0][k] + b * points[1][k] + c * points[2][k] for k in range(3))
                if pz < 0.055:
                    continue
                strength = glass_strength(380 + px * 480, 875 - py * 480)
                offset = y * SIZE + x
                mask[offset] = max(mask[offset], round(255 * strength))

    # Extend the mask slightly across UV seams to keep mipmaps clean.
    for _ in range(3):
        expanded = mask[:]
        for y in range(1, SIZE - 1):
            for x in range(1, SIZE - 1):
                i = y * SIZE + x
                if mask[i] == 0:
                    expanded[i] = max(mask[i - 1], mask[i + 1], mask[i - SIZE], mask[i + SIZE])
        mask = expanded

    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)

    rows = bytearray()
    for y in range(SIZE):
        rows.append(0)
        for value in mask[y * SIZE:(y + 1) * SIZE]:
            rows.extend((value, value, value))
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")
    OUTPUT.write_bytes(png)
    print(f"Wrote {OUTPUT} ({sum(v > 0 for v in mask)} masked texels)")


if __name__ == "__main__":
    main()
