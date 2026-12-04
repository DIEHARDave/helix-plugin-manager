"""Generate the home tile icon: plugin-manager/icons/plugin-manager.png.

Usage: python make_tile_icon.py [OUTPUT_PNG]

HelixScreen uses only a plugin icon's alpha channel, as a mask painted in
the theme's color, so this is a one-color silhouette of the logo's mark: a
puzzle piece (knobs on the top and right, a socket on the left) and an
on/off toggle, on, with its knob cut out. Drawn at 4x and scaled down to
128 x 128. Needs Pillow.
"""
import os
import sys

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "..", "plugin-manager", "icons",
                                                         "plugin-manager.png")
BIG, SIZE = 512, 128


def circle(d, cx, cy, r, fill):
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=fill)


img = Image.new("L", (BIG, BIG), 0)
d = ImageDraw.Draw(img)

# Puzzle piece: body, knobs out (top, right), socket in (left)
x0, y0, s, k = 52, 92, 250, 46
d.rounded_rectangle((x0, y0, x0 + s, y0 + s), radius=18, fill=255)
circle(d, x0 + s / 2, y0 - k * 0.55, k, 255)          # top knob
circle(d, x0 + s + k * 0.55, y0 + s / 2, k, 255)      # right knob
circle(d, x0 + k * 0.55, y0 + s / 2, k, 0)            # left socket

# Toggle, on: the track, with the knob cut out as a ring
tx0, ty0, tx1, ty1 = 196, 370, 500, 500
r = (ty1 - ty0) / 2
d.rounded_rectangle((tx0 - 22, ty0 - 22, tx1 + 22, ty1 + 22), radius=r + 22, fill=0)   # gap around it
d.rounded_rectangle((tx0, ty0, tx1, ty1), radius=r, fill=255)
circle(d, tx1 - r, ty0 + r, r * 0.70, 0)

icon = Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 0))
icon.putalpha(img.resize((SIZE, SIZE), Image.LANCZOS))
os.makedirs(os.path.dirname(os.path.abspath(OUT)), exist_ok=True)
icon.save(OUT, optimize=True)
print("wrote", os.path.relpath(OUT), os.path.getsize(OUT), "bytes")
