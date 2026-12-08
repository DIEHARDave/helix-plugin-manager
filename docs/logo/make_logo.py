"""Generate the Helix Plugins Manager for HelixScreen (helix-plugin-manager) logos.

Usage: python make_logo.py Poppins-Bold.ttf OUTPUT_DIR [CHROME]

The mark is a printer touchscreen showing HelixScreen's own icon
(third-party/helixscreen-icon.png, kept as it is so users recognize it), a
puzzle piece plugging into the screen's right edge, and an on/off toggle
below it. It uses the same touchscreen, colors and canvas as the LaneTag for
HelixScreen logo, so the family lines up. The wordmark is Poppins Bold
(SIL OFL), converted to outlines. With CHROME (path to Chrome), it also
renders PNG previews. Needs fontTools and Pillow.
"""
import base64
import io
import os
import subprocess
import sys
import tempfile

from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from PIL import Image

FONT, OUT = sys.argv[1], sys.argv[2]
CHROME = sys.argv[3] if len(sys.argv) > 3 else None
HERE = os.path.dirname(os.path.abspath(__file__))

INK = "#1b2632"
SLATE_D = "#243241"
WHITE = "#ffffff"
DARK_TEXT = "#eef2f6"
SCREEN = "#0d141c"     # the display, off-black like HelixScreen's dark theme
BLUE = "#1d8fe0"       # HelixScreen's blue (the left of its ring)
BLUE_D = "#11609e"
TITLE = "<title>Helix Plugins Manager for HelixScreen (helix-plugin-manager)</title>"
LOGO_W, LOGO_H, MARK = 1018, 400, 400


def f(v):
    s = "%.2f" % v
    s = s.rstrip("0").rstrip(".")
    return "0" if s == "-0" else s


def helix_icon_data(px=160):
    """HelixScreen's icon, scaled down, as a data URI (embedded, so the SVG stands alone)."""
    im = Image.open(os.path.join(HERE, "third-party", "helixscreen-icon.png")).convert("RGBA")
    im = im.resize((px, px), Image.LANCZOS)
    buf = io.BytesIO()
    im.save(buf, "PNG", optimize=True)
    return "data:image/png;base64," + base64.b64encode(buf.getvalue()).decode("ascii")


ICON = helix_icon_data()


def touchscreen(cx, cy, w, h, angle):
    """A printer touchscreen: offset shadow, bezel, display with HelixScreen's icon."""
    x, y = cx - w / 2, cy - h / 2
    bezel = max(6., w * 0.07)
    dx, dy, dw, dh = x + bezel, y + bezel, w - 2 * bezel, h - 2 * bezel
    icon = min(dw, dh) * 1.3
    return "\n".join([
        '<g id="touchscreen" transform="rotate(%s %s %s)">' % (f(angle), f(cx), f(cy)),
        '<rect x="%s" y="%s" width="%s" height="%s" rx="%s" fill="%s" stroke="%s" stroke-width="3"/>'
        % (f(x + w * 0.05), f(y + h * 0.05), f(w), f(h), f(w * 0.09), BLUE_D, INK),
        '<rect x="%s" y="%s" width="%s" height="%s" rx="%s" fill="%s" stroke="%s" stroke-width="3"/>'
        % (f(x), f(y), f(w), f(h), f(w * 0.09), SLATE_D, INK),
        '<rect x="%s" y="%s" width="%s" height="%s" rx="%s" fill="%s"/>'
        % (f(dx), f(dy), f(dw), f(dh), f(w * 0.04), SCREEN),
        '<image x="%s" y="%s" width="%s" height="%s" href="%s"/>'
        % (f(dx + dw / 2 - icon / 2), f(dy + dh / 2 - icon / 2), f(icon), f(icon), ICON),
        "</g>"])


def puzzle_path(x0, y0, s):
    """A puzzle piece: knobs on the top and left edges, a socket on the right."""
    t = s * 0.19          # knob radius
    a, b = 0.36, 0.64     # where the knob's neck meets the edge
    return " ".join([
        "M %s %s" % (f(x0), f(y0)),
        "H %s" % f(x0 + s * a),
        "A %s %s 0 1 1 %s %s" % (f(t), f(t), f(x0 + s * b), f(y0)),       # top knob, out
        "H %s" % f(x0 + s),
        "V %s" % f(y0 + s * a),
        "A %s %s 0 1 0 %s %s" % (f(t), f(t), f(x0 + s), f(y0 + s * b)),   # right socket, in
        "V %s" % f(y0 + s),
        "H %s" % f(x0),
        "V %s" % f(y0 + s * b),
        "A %s %s 0 1 1 %s %s" % (f(t), f(t), f(x0), f(y0 + s * a)),       # left knob, out
        "Z"])


def puzzle(x0, y0, s, angle):
    cx, cy = x0 + s / 2, y0 + s / 2
    sh = s * 0.05
    return "\n".join([
        '<g id="puzzle" transform="rotate(%s %s %s)">' % (f(angle), f(cx), f(cy)),
        '<path d="%s" fill="%s" stroke="%s" stroke-width="3" stroke-linejoin="round"/>'
        % (puzzle_path(x0 + sh, y0 + sh, s), BLUE_D, INK),
        '<path d="%s" fill="%s" stroke="%s" stroke-width="3" stroke-linejoin="round"/>'
        % (puzzle_path(x0, y0, s), BLUE, INK),
        "</g>"])


def toggle(x, y, w, h):
    """An on/off switch, on: blue track, white knob at the right."""
    r = h / 2
    return "\n".join([
        '<g id="toggle">',
        '<rect x="%s" y="%s" width="%s" height="%s" rx="%s" fill="%s" stroke="%s" stroke-width="3"/>'
        % (f(x + h * 0.08), f(y + h * 0.08), f(w), f(h), f(r), BLUE_D, INK),
        '<rect x="%s" y="%s" width="%s" height="%s" rx="%s" fill="%s" stroke="%s" stroke-width="3"/>'
        % (f(x), f(y), f(w), f(h), f(r), BLUE, INK),
        '<circle cx="%s" cy="%s" r="%s" fill="%s" stroke="%s" stroke-width="3"/>'
        % (f(x + w - r), f(y + r), f(r * 0.72), WHITE, INK),
        "</g>"])


def mark_body():
    # Drawn back to front: the puzzle's left knob tucks under nothing; it
    # overlaps the bezel, as if plugged into the screen.
    return "\n".join([
        touchscreen(178, 160, 296, 208, -4),
        puzzle(298, 168, 96, 8),
        toggle(58, 300, 128, 62),
    ])


def text_path(text, x, baseline, size, color, path_id, tracking=0.0):
    font = TTFont(FONT)
    gs, cmap = font.getGlyphSet(), font.getBestCmap()
    s = size / font["head"].unitsPerEm
    px, ds, box = x, [], None
    for ch in text:
        g = gs[cmap[ord(ch)]]
        pen = SVGPathPen(gs, ntos=f)
        g.draw(TransformPen(pen, (s, 0, 0, -s, px, baseline)))
        ds.append(pen.getCommands())
        bp = BoundsPen(gs)
        g.draw(TransformPen(bp, (s, 0, 0, -s, px, baseline)))
        if bp.bounds:
            b = bp.bounds
            box = b if box is None else (min(box[0], b[0]), min(box[1], b[1]), max(box[2], b[2]), max(box[3], b[3]))
        px += g.width * s + tracking * size
    return '<path id="%s" fill="%s" d="%s"/>' % (path_id, color, "".join(ds)), box


def wordmark(text_color):
    x, size = 474, 100
    l1, b1 = text_path("Printer", x, 158, size, text_color, "word-printer", -0.01)
    l2, b2 = text_path("Plugins", x, 266, size, BLUE, "word-plugins", -0.01)
    # "HelixScreen" tag under the second line, right-aligned with the widest line's ink
    right = max(b1[2], b2[2])
    tsize, pad_x, h, gap = 40, 16, 56, 18
    _, tb = text_path("HelixScreen", 0, 0, tsize, WHITE, "measure")
    tw = (tb[2] - tb[0]) + 2 * pad_x
    tx, top = right - tw, b2[3] + gap
    glyphs, _ = text_path("HelixScreen", tx + pad_x - tb[0], top + h / 2 + 0.35 * tsize, tsize, WHITE,
                          "word-helixscreen")
    tag = '<g id="helixscreen-tag">\n<rect x="%s" y="%s" width="%s" height="%d" rx="12" fill="%s"/>\n%s\n</g>' % (
        f(tx), f(top), f(tw), h, BLUE, glyphs)
    return "\n".join([l1, l2, tag]), max(right, tx + tw)


MARK_LEFT = 24  # left edge of the mark's ink (the touchscreen's rotated corner)


def logo(text_color):
    """Mark + wordmark, shifted so the drawing sits centered on the canvas."""
    words, right = wordmark(text_color)
    shift = (LOGO_W - (right - MARK_LEFT)) / 2 - MARK_LEFT
    return '<g transform="translate(%s 0)">\n%s\n%s\n</g>' % (f(shift), mark_body(), words)


def svg(w, h, body):
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 %d %d" width="%d" height="%d">\n%s\n%s\n</svg>\n'
            % (w, h, w, h, TITLE, body))


def write(name, text):
    with open(os.path.join(OUT, name), "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)
    print("wrote", name)


def render(name, width, height, background):
    """PNG preview at twice the size, with headless Chrome."""
    svg_path = os.path.abspath(os.path.join(OUT, name))
    png = os.path.abspath(os.path.join(OUT, name.replace(".svg", ".png")))
    page = os.path.join(tempfile.mkdtemp(), "page.html")
    with open(page, "w", encoding="utf-8") as fh:
        fh.write('<html><body style="margin:0;background:%s"><img src="file:///%s" width="%d" height="%d">'
                 "</body></html>" % (background, svg_path.replace("\\", "/"), width * 2, height * 2))
    subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--allow-file-access-from-files",
                    "--window-size=%d,%d" % (width * 2, height * 2), "--screenshot=" + png,
                    "file:///" + page.replace("\\", "/")], check=True, capture_output=True)
    print("rendered", os.path.basename(png))


write("helix-plugin-manager-logo.svg", svg(LOGO_W, LOGO_H, logo(SLATE_D)))
write("helix-plugin-manager-logo-dark.svg", svg(LOGO_W, LOGO_H, logo(DARK_TEXT)))
# The square mark: the same drawing, scaled to fit its 400 x 400 canvas
MARK_FIT = '<g transform="translate(10 8) scale(0.94)">\n%s\n</g>'
write("helix-plugin-manager-mark.svg", svg(MARK, MARK, MARK_FIT % mark_body()))

if CHROME:
    render("helix-plugin-manager-logo.svg", LOGO_W, LOGO_H, "#ffffff")
    render("helix-plugin-manager-logo-dark.svg", LOGO_W, LOGO_H, "#0d1117")
    render("helix-plugin-manager-mark.svg", MARK, MARK, "#ffffff")
