"""Generate the Printer Plugins Manager (web page) logos and favicons.

Usage: python make_web_logo.py Poppins-Bold.ttf OUTPUT_DIR

The mark is a printer printing a blue puzzle piece (a plugin) with a green
on/off toggle on its face; the nozzle is laying down the piece's top knob.
It is drawn like the PrintWarden and Layout Editor marks (flat, ink
outlines), so the Printer Tools logos look like one family. The wordmark is
Poppins Bold (SIL OFL), converted to outlines, with a blue MANAGER tag.

The screen plugin (Helix Plugins Manager) keeps its own logo, made by
make_logo.py. This one is for the web page in web/.

Small sizes: 32-48 px drop the layer lines and the nozzle's rod and draw a
bigger piece and toggle; 16 px also drops the bed and the hotend. favicon.svg holds the light and dark small mark and follows the browser's
color scheme. Dark variants (-dark) give the outer outline a light edge.
PNG and ICO output needs resvg-py and Pillow (pip install resvg-py pillow).
"""
import io, sys
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.boundsPen import BoundsPen

FONT, OUT = sys.argv[1], sys.argv[2]
NAME, TITLE = "printer-plugins-manager", "Printer Plugins Manager"

INK = "#1b2632"
SLATE_D = "#243241"
SLATE = "#3a4e63"
SLATE_L = "#5a7189"
GLASS = "#12202e"
BLUE = "#2b8fe0"
BLUE_D = "#1d6db3"
GREEN = "#3ecf6e"
GOLD = "#f2b632"
WHITE = "#ffffff"
LIGHT = "#eef2f6"
BG_DARK = "#0f1720"
EDGE_DARK = "#7590ad"
ACCENT = BLUE

# the printer fills x 51..349, y 53..351 (with its outline)
MARK_VIEW = (40, 42, 320, 320)


def f(v):
    s = f"{v:.2f}".rstrip("0").rstrip(".")
    return "0" if s == "-0" else s


def piece_path(x, y, s):
    """puzzle piece: square with knobs on the top and right edges"""
    r = 0.17 * s
    return (f"M{f(x)} {f(y)}H{f(x+0.33*s)}A{f(r)} {f(r)} 0 1 1 {f(x+0.67*s)} {f(y)}H{f(x+s)}"
            f"V{f(y+0.33*s)}A{f(r)} {f(r)} 0 1 1 {f(x+s)} {f(y+0.67*s)}V{f(y+s)}H{f(x)}Z")


def toggle(x, y, w, sw):
    h = w * 0.5
    return (f'<g id="toggle"><rect x="{f(x)}" y="{f(y)}" width="{f(w)}" height="{f(h)}" rx="{f(h/2)}" fill="{GREEN}" stroke="{INK}" stroke-width="{f(sw)}"/>'
            f'<circle cx="{f(x+w-h/2)}" cy="{f(y+h/2)}" r="{f(h/2-sw*1.3)}" fill="{WHITE}" stroke="{INK}" stroke-width="{f(sw*0.8)}"/></g>')


def hotend(cx, top, s, sw):
    return (f'<g id="hotend"><rect x="{f(cx-0.5*s)}" y="{f(top)}" width="{f(s)}" height="{f(0.55*s)}" rx="{f(0.1*s)}" fill="{LIGHT}" stroke="{INK}" stroke-width="{f(sw)}"/>'
            f'<path d="M{f(cx-0.3*s)} {f(top+0.55*s)}H{f(cx+0.3*s)}L{f(cx+0.1*s)} {f(top+0.95*s)}H{f(cx-0.1*s)}Z" fill="{GOLD}" stroke="{INK}" stroke-width="{f(sw)}" stroke-linejoin="round"/></g>')


def mark(uid, small=False, tiny=False, dark=False):
    small = small or tiny
    edge = EDGE_DARK if dark else INK   # outer outline: ink vanishes on dark backgrounds
    k = 1.7 if tiny else 1.4 if small else 1.0
    o = ['<g id="printer-plugins-mark">']
    # printer: body, build volume, gantry
    o.append(f'<rect id="frame" x="56" y="64" width="288" height="282" rx="22" fill="{SLATE}" stroke="{edge}" stroke-width="{f(10*k)}"/>')
    o.append(f'<rect id="volume" x="80" y="104" width="240" height="196" rx="10" fill="{GLASS}" stroke="{INK}" stroke-width="{f(6*k)}"/>')
    o.append(f'<rect id="gantry" x="56" y="64" width="288" height="34" rx="14" fill="{SLATE_D}" stroke="{edge}" stroke-width="{f(10*k)}"/>')
    if not tiny:
        o.append(f'<rect id="bed" x="96" y="276" width="208" height="14" rx="4" fill="{SLATE_L}" stroke="{INK}" stroke-width="{f(4*k)}"/>')
    # the piece being printed
    x, y, s = 116, 158, 116
    if small:
        x, y, s = 100, 144, 150
    p = piece_path(x, y, s)
    o.append(f'<path id="piece" d="{p}" fill="{BLUE}" stroke="{INK}" stroke-width="{f(8*k)}" stroke-linejoin="round"/>')
    if not small:
        o.append(f'<clipPath id="{uid}-pc"><path d="{p}"/></clipPath><g id="layers" clip-path="url(#{uid}-pc)" stroke="{BLUE_D}" stroke-width="3.5">')
        for yy in range(y - 24, y + s + 2, 12):
            o.append(f'<line x1="{x-10}" y1="{yy}" x2="{x+s+40}" y2="{yy}"/>')
        o.append("</g>")
        o.append(f'<path d="{p}" fill="none" stroke="{INK}" stroke-width="8" stroke-linejoin="round"/>')
    o.append(toggle(x + 0.155 * s, y + 0.36 * s, 0.69 * s, 7 * k))
    # carriage on the gantry, rod, hotend on the top knob
    cx = x + 0.5 * s
    o.append(f'<rect id="carriage" x="{f(cx-26)}" y="58" width="52" height="46" rx="9" fill="{BLUE}" stroke="{INK}" stroke-width="{f(8*k)}"/>')
    if not small:
        o.append(f'<rect id="rod" x="{f(cx-6)}" y="104" width="12" height="4" fill="{SLATE_L}" stroke="{INK}" stroke-width="4"/>')
    if not tiny:
        o.append(hotend(cx, 108, 44, 6 * k))
    o.append("</g>")
    return "\n".join(o)


# ---------------- shared lockup code (same in the Layout Editor's make_logo.py) ----------------
_FONT = TTFont(FONT)


def glyphs(text, x, baseline, size, tracking=-0.01):
    gs, cmap = _FONT.getGlyphSet(), _FONT.getBestCmap()
    s = size / _FONT["head"].unitsPerEm
    ds, box, px = [], None, x
    for ch in text:
        g = gs[cmap[ord(ch)]]
        sp, bp = SVGPathPen(gs, ntos=lambda v: f(v)), BoundsPen(gs)
        t = (s, 0, 0, -s, px, baseline)
        g.draw(TransformPen(sp, t))
        g.draw(TransformPen(bp, t))
        ds.append(sp.getCommands())
        if bp.bounds:
            b = bp.bounds
            box = b if box is None else (min(box[0], b[0]), min(box[1], b[1]), max(box[2], b[2]), max(box[3], b[3]))
        px += g.width * s + tracking * size
    return "".join(ds), box, px


def wordmark(w1, w2, tag, x, baseline, size, dark):
    """w1 in ink/light, w2 in the accent, a tag under it right-aligned with
    the ink. Returns svg and the ink box (tag included)."""
    d1, b1, x1 = glyphs(w1, x, baseline, size)
    d2, b2, _ = glyphs(w2, x1 + 0.25 * size, baseline, size)
    box = (b1[0], min(b1[1], b2[1]), b2[2], max(b1[3], b2[3]))
    k = size / 128
    ts, pad, h, gap = 40 * k, 16 * k, 56 * k, 11 * k
    _, _, end = glyphs(tag, 0, 0, ts, 0.02)
    rw = end - 0.02 * ts + 2 * pad
    rx, top = box[2] - rw, box[3] + gap
    dt, _, _ = glyphs(tag, rx + pad, top + h / 2 + 0.35 * ts, ts, 0.02)
    svg = (f'<g id="wordmark" aria-label="{TITLE}"><path fill="{LIGHT if dark else SLATE_D}" d="{d1}"/>'
           f'<path fill="{ACCENT}" d="{d2}"/><g id="tag"><rect x="{f(rx)}" y="{f(top)}" width="{f(rw)}" height="{f(h)}" '
           f'rx="{f(12*k)}" fill="{ACCENT}"/><path fill="{WHITE}" d="{dt}"/></g></g>')
    return svg, (box[0], box[1], box[2], top + h)


def doc(vb, body, w=None, h=None, bg=None):
    x, y, vw, vh = vb
    back = f'<rect x="{f(x)}" y="{f(y)}" width="{f(vw)}" height="{f(vh)}" fill="{bg}"/>\n' if bg else ""
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{f(x)} {f(y)} {f(vw)} {f(vh)}" width="{f(w or vw)}" height="{f(h or vh)}">\n'
            f"<title>{TITLE}</title>\n{back}{body}\n</svg>\n")


def place(svg, x, y, size):
    k = size / MARK_VIEW[2]
    return f'<g transform="translate({f(x - MARK_VIEW[0]*k)} {f(y - MARK_VIEW[1]*k)}) scale({f(k)})">{svg}</g>'


def build(w1, w2, tag):
    files = {}
    for dark in (False, True):
        sfx = "-dark" if dark else ""
        files[f"{NAME}-mark{sfx}.svg"] = doc(MARK_VIEW, mark("m", dark=dark))
        files[f"{NAME}-mark-small{sfx}.svg"] = doc(MARK_VIEW, mark("s", small=True, dark=dark))
        files[f"{NAME}-mark-tiny{sfx}.svg"] = doc(MARK_VIEW, mark("t", tiny=True, dark=dark))
    # favicon.svg: one file, follows the browser's color scheme
    files["favicon.svg"] = (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{" ".join(map(str, MARK_VIEW))}">\n<title>{TITLE}</title>\n'
        '<style>.d{display:none}@media (prefers-color-scheme: dark){.l{display:none}.d{display:inline}}</style>\n'
        f'<g class="l">{mark("fl", small=True)}</g>\n<g class="d">{mark("fd", small=True, dark=True)}</g>\n</svg>\n')
    PAD, MS, GAP, WS = 24, 240, 28, 112
    SMS, SWS, SGAP = 260, 96, 20
    for dark in (False, True):
        sfx = "-dark" if dark else ""
        _, box = wordmark(w1, w2, tag, 0, 0, WS, dark)
        base = PAD + MS / 2 - (box[1] + box[3]) / 2
        wm, box = wordmark(w1, w2, tag, PAD + MS + GAP - box[0], base, WS, dark)
        files[f"{NAME}-logo{sfx}.svg"] = doc((0, 0, box[2] + PAD, MS + 2 * PAD), place(mark("h", dark=dark), PAD, PAD, MS) + "\n" + wm)
        _, box = wordmark(w1, w2, tag, 0, 0, SWS, dark)
        W = max(SMS, box[2] - box[0]) + 2 * PAD
        wm, box = wordmark(w1, w2, tag, W / 2 - (box[0] + box[2]) / 2, PAD + SMS + SGAP - box[1], SWS, dark)
        files[f"{NAME}-logo-stacked{sfx}.svg"] = doc((0, 0, W, box[3] + PAD), place(mark("v", dark=dark), (W - SMS) / 2, PAD, SMS) + "\n" + wm)
    for n, svg in files.items():
        open(f"{OUT}/{n}", "w", encoding="utf-8").write(svg)

    try:
        import resvg_py
        from PIL import Image
    except ImportError:
        print("resvg-py / Pillow missing: SVGs only")
        return

    def png(svg, w, h=None):
        i = svg.index(' width="')
        svg = svg[:i] + f' width="{w}" height="{h or w}"' + svg[svg.index(">", i):]
        return bytes(resvg_py.svg_to_bytes(svg_string=svg))

    def save(n, data):
        open(f"{OUT}/{n}", "wb").write(data)

    for dark in (False, True):
        sfx = "-dark" if dark else ""
        imgs = []
        for s in (16, 32, 48):
            data = png(files[f"{NAME}-mark-tiny{sfx}.svg" if s == 16 else f"{NAME}-mark-small{sfx}.svg"], s)
            save(f"favicon{sfx}-{s}.png", data)
            imgs.append(Image.open(io.BytesIO(data)).convert("RGBA"))
        imgs[-1].save(f"{OUT}/favicon{sfx}.ico", sizes=[(16, 16), (32, 32), (48, 48)], append_images=imgs[:-1])
        for s in (192, 512):
            save(f"icon{sfx}-{s}.png", png(files[f"{NAME}-mark{sfx}.svg"], s))
        m = 180 * 0.1
        save(f"apple-touch-icon{sfx}.png", png(doc((0, 0, 180, 180), place(mark("a", dark=dark), m, m, 180 - 2 * m),
                                                    bg=BG_DARK if dark else LIGHT), 180))
        for n in (f"{NAME}-logo{sfx}", f"{NAME}-logo-stacked{sfx}"):
            vb = [float(v) for v in files[n + ".svg"].split('viewBox="')[1].split('"')[0].split()]
            save(n + ".png", png(files[n + ".svg"], round(vb[2] * 2), round(vb[3] * 2)))
    print("wrote", len(files), "SVGs + PNGs/ICO to", OUT)


build("Printer", "Plugins", "MANAGER")
