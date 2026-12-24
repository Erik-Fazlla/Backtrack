"""Make offline label fonts (MapLibre SDF glyph files) from Roboto (Apache 2.0).

python tools/make_glyphs.py <path to roboto-regular.ttf>
Writes assets/map/fonts/Roboto/<start>-<end>.pbf for the whole basic plane.
Ranges the font does not cover get a valid empty file, so a label in another
script is skipped instead of blocking the map tile.
"""
import os
import sys

import numpy as np
from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw, ImageFont

SIZE, BUF, RADIUS, CUTOFF, UP = 24, 3, 8, 0.25, 8
ASCENDER = 25  # what MapLibre's text layout is tuned for (Noto/Open Sans)
OUT = 'assets/map/fonts/Roboto'


def varint(n):
    out = bytearray()
    while True:
        b = n & 127
        n >>= 7
        out.append(b | (128 if n else 0))
        if not n:
            return bytes(out)


def num(field, v):
    return varint(field << 3) + varint(v)


def blob(field, b):
    return varint(field << 3 | 2) + varint(len(b)) + b


def zigzag(n):
    return n * 2 if n >= 0 else -n * 2 - 1


def edge_distance(mask):
    """Signed distance (in final pixels) to the outline, + = outside."""
    pad = np.pad(mask, 1, mode='edge')
    edge = mask & ~(pad[:-2, 1:-1] & pad[2:, 1:-1] & pad[1:-1, :-2] & pad[1:-1, 2:])
    ys, xs = np.nonzero(edge)
    h, w = mask.shape
    cy = np.arange(UP / 2, h, UP)[:, None, None]
    cx = np.arange(UP / 2, w, UP)[None, :, None]
    d = np.sqrt(((cy - ys - .5) ** 2 + (cx - xs - .5) ** 2).min(axis=2)) / UP
    inside = mask[UP // 2::UP, UP // 2::UP]
    return np.where(inside, -d, d)


def glyph(font, code):
    ch = chr(code)
    advance = round(font.getlength(ch) / UP)
    x0, y0, x1, y1 = font.getbbox(ch, anchor='ls')
    body = num(1, code)
    if x1 <= x0 or y1 <= y0:
        return body + num(3, 0) + num(4, 0) + num(5, 0) + num(6, 0) + num(7, advance)
    left, top = x0 // UP, -(-(-y0) // UP)  # floor left, ceil top
    w = -(-(x1 - left * UP) // UP)
    h = -(-(y1 + top * UP) // UP)
    img = Image.new('L', ((w + 2 * BUF) * UP, (h + 2 * BUF) * UP))
    ImageDraw.Draw(img).text(((BUF - left) * UP, (BUF + top) * UP), ch,
                             font=font, fill=255, anchor='ls')
    d = edge_distance(np.asarray(img) > 127)
    sdf = np.clip(255 - 255 * (d / RADIUS + CUTOFF), 0, 255).astype(np.uint8)
    return (body + blob(2, sdf.tobytes()) + num(3, w) + num(4, h)
            + num(5, zigzag(left)) + num(6, zigzag(top - ASCENDER)) + num(7, advance))


def main():
    path = sys.argv[1]
    have = set(TTFont(path).getBestCmap())
    font = ImageFont.truetype(path, SIZE * UP)
    os.makedirs(OUT, exist_ok=True)
    for start in range(0, 65536, 256):
        rng = f'{start}-{start + 255}'
        stack = blob(1, b'Roboto') + blob(2, rng.encode())
        for c in range(max(start, 32), start + 256):
            if c in have:
                stack += blob(3, glyph(font, c))
        with open(f'{OUT}/{rng}.pbf', 'wb') as f:
            f.write(blob(1, stack))
    print('glyphs', len([c for c in have if c < 65536]),
          'greek', all(c in have for c in range(0x3B1, 0x3CA)))


main()
