#!/usr/bin/env python3
"""Renders the app icons as 1024x1024 RGB PNGs with nothing but the standard
library, on Paul's dark blue.

    scripts/make-icon.py              # Treasurr: a faceted gem
    scripts/make-icon.py family       # Paul's TV: a TV with a play button

A real icon is A1-9."""
import math
import struct
import sys
import zlib

W = H = 1024
# Deep navy at the top left to a brighter blue at the bottom right.
STOPS = [(0.0, (6, 16, 46)), (0.55, (18, 50, 128)), (1.0, (52, 112, 230))]
WHITE = (255, 255, 255)


def gradient(t):
    for (t0, c0), (t1, c1) in zip(STOPS, STOPS[1:]):
        if t <= t1:
            f = (t - t0) / (t1 - t0)
            return [c0[i] + (c1[i] - c0[i]) * f for i in range(3)]
    return list(STOPS[-1][1])


def star(cx, cy, s):
    k = 0.2
    return [(cx, cy - s), (cx + s * k, cy - s * k), (cx + s, cy), (cx + s * k, cy + s * k),
            (cx, cy + s), (cx - s * k, cy + s * k), (cx - s, cy), (cx - s * k, cy - s * k)]


def rounded_rect(x0, y0, x1, y1, r, steps=10):
    """A rounded rectangle as a polygon (corners as short arcs)."""
    pts = []
    for cx, cy, a0 in ((x1 - r, y0 + r, -90), (x1 - r, y1 - r, 0), (x0 + r, y1 - r, 90), (x0 + r, y0 + r, 180)):
        for i in range(steps + 1):
            a = math.radians(a0 + 90 * i / steps)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return pts


# Each shape: (polygon, color, alpha over what's below).
GEM = [
    ([(352, 318), (432, 446), (226, 446)], WHITE, 0.74),               # crown, left
    ([(352, 318), (672, 318), (592, 446), (432, 446)], WHITE, 0.97),   # crown, table
    ([(672, 318), (798, 446), (592, 446)], WHITE, 0.84),               # crown, right
    ([(226, 446), (432, 446), (512, 812)], WHITE, 0.82),               # pavilion, left
    ([(432, 446), (592, 446), (512, 812)], WHITE, 0.96),               # pavilion, middle
    ([(592, 446), (798, 446), (512, 812)], WHITE, 0.68),               # pavilion, right
    (star(782, 236, 54), WHITE, 0.92),
    (star(236, 262, 30), WHITE, 0.85),
    (star(800, 690, 22), WHITE, 0.75),
]

TV = [
    # Stand: two legs and a foot.
    ([(420, 700), (452, 700), (404, 800), (372, 800)], WHITE, 0.9),
    ([(572, 700), (604, 700), (652, 800), (620, 800)], WHITE, 0.9),
    (rounded_rect(330, 790, 694, 826, 18), WHITE, 0.9),
    # The set: a white bezel, a blue screen, a play button.
    (rounded_rect(172, 262, 852, 722, 72), WHITE, 0.97),
    (rounded_rect(214, 304, 810, 680, 44), (20, 56, 140), 1.0),
    ([(452, 388), (452, 596), (628, 492)], WHITE, 0.96),
    # A little shine on the screen, and stars.
    ([(236, 330), (380, 330), (236, 470)], WHITE, 0.10),
    (star(842, 196, 50), WHITE, 0.92),
    (star(180, 168, 28), WHITE, 0.82),
    (star(886, 820, 22), WHITE, 0.72),
]

SUB = 4  # vertical subsamples per pixel; horizontal coverage is exact


def coverage(poly, py):
    """Fraction of each pixel in row py covered by poly."""
    cov = {}
    n = len(poly)
    for s in range(SUB):
        y = py + (s + 0.5) / SUB
        xs = []
        for i in range(n):
            (x0, y0), (x1, y1) = poly[i], poly[(i + 1) % n]
            if (y0 <= y < y1) or (y1 <= y < y0):
                xs.append(x0 + (y - y0) * (x1 - x0) / (y1 - y0))
        xs.sort()
        for a, b in zip(xs[0::2], xs[1::2]):
            ia, ib = int(a), int(b)
            if ia == ib:
                cov[ia] = cov.get(ia, 0) + (b - a) / SUB
                continue
            cov[ia] = cov.get(ia, 0) + (ia + 1 - a) / SUB
            for x in range(ia + 1, ib):
                cov[x] = cov.get(x, 0) + 1 / SUB
            if b > ib:
                cov[ib] = cov.get(ib, 0) + (b - ib) / SUB
    return cov


def render(shapes, out):
    rows = []
    bounds = [(min(p[1] for p in poly), max(p[1] for p in poly)) for poly, _, _ in shapes]
    for py in range(H):
        row = [gradient((px + py) / (2 * (W - 1))) for px in range(W)]
        for (poly, color, alpha), (top, bottom) in zip(shapes, bounds):
            if py + 1 < top or py > bottom:
                continue
            for px, c in coverage(poly, py).items():
                if 0 <= px < W:
                    a = min(c, 1) * alpha
                    row[px] = [v * (1 - a) + color[i] * a for i, v in enumerate(row[px])]
        rows.append(b"\x00" + bytes(int(round(min(max(v, 0), 255))) for px in row for v in px))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b"")
    with open(out, "wb") as f:
        f.write(png)


if __name__ == "__main__":
    app = sys.argv[1] if len(sys.argv) > 1 else "treasurr"
    if app == "family":
        render(TV, sys.argv[2] if len(sys.argv) > 2 else "Family/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
    elif app == "treasurr":
        render(GEM, sys.argv[2] if len(sys.argv) > 2 else "Treasurr/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
    else:
        sys.exit("usage: make-icon.py [treasurr|family] [out.png]")
