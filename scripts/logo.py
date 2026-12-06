#!/usr/bin/env python3
"""Hearth logo: the letter H drawn as a fireplace (pillars, mantel crossbar, fire below).
Writes web/public/logo.svg plus favicon/app-icon PNGs. No dependencies."""
import struct, zlib, pathlib, sys

GRID = [
    "WWWW........WWWW",
    "ABBb........ABBb",
    "BBBb........BBBb",
    "ABBb........ABBb",
    "BBBb........BBBb",
    "ABBb........ABBb",
    "MMMMMMMhrhMMMMMM",
    "mmmmmmmmmmmmmmmm",
    "BBBbddddddddBBBb",
    "ABBbdddFddddABBb",
    "BBBbddFFdFddBBBb",
    "ABBbdFYFFFFdABBb",
    "BBBbdFYYYYFdBBBb",
    "ABBbdFYwwYFdABBb",
    "BBBbdLLllLLdBBBb",
    "SSSsddddddddSSSs",
]
PAL = {
    "W": "#eef3ff", "A": "#ff6b5e", "B": "#e5383b", "b": "#a8242a",
    "M": "#f6e8d0", "m": "#b89468", "h": "#3fa05a", "r": "#ff3b3b",
    "d": "#2a1712", "f": "#e5383b", "F": "#ff9a2e", "Y": "#ffd84a", "w": "#fff3c4",
    "L": "#7a4a2a", "l": "#4a2a18", "S": "#9a8a80", "s": "#6e605a",
}

def rgba(hexs):
    h = hexs.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), 255)

def svg(grid):
    rects = []
    for y, row in enumerate(grid):
        for x, ch in enumerate(row):
            if ch in PAL:
                rects.append(f'<rect x="{x}" y="{y}" width="1" height="1" fill="{PAL[ch]}"/>')
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16" shape-rendering="crispEdges">'
            + "".join(rects) + "</svg>\n")

def png(grid, scale, size=None, bg=None):
    n = len(grid) * scale
    size = size or n
    off = (size - n) // 2
    px = [[bg or (0, 0, 0, 0) for _ in range(size)] for _ in range(size)]
    for y, row in enumerate(grid):
        for x, ch in enumerate(row):
            if ch not in PAL:
                continue
            c = rgba(PAL[ch])
            for dy in range(scale):
                for dx in range(scale):
                    px[off + y * scale + dy][off + x * scale + dx] = c
    raw = b"".join(b"\x00" + bytes(v for p in row for v in p) for row in px)
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))

if __name__ == "__main__":
    out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "web/public")
    night = (27, 18, 16, 255)
    (out / "logo.svg").write_text(svg(GRID))
    (out / "favicon.png").write_bytes(png(GRID, 4))                       # 64×64
    (out / "apple-touch-icon.png").write_bytes(png(GRID, 10, 180, night))  # 160 art + margin, on night
    (out / "icon-512.png").write_bytes(png(GRID, 28, 512, night))
    print("logo written to", out)
