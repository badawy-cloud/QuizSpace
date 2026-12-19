#!/usr/bin/env python3
"""Generate the dynamic launcher-icon variants, hand-drawn with PIL.

Every variant keeps the exact geometry of the existing mark
(assets/quizspace-mark.png): the same Q ring, the same accent segment on
the left, the same dot at one-thirty and the same cream tail. Only the
palette and a small occasion motif inside the ring change, in the app's
paper / ink / brass / green material. No AI images anywhere: re-running
this script reproduces every file byte-for-byte from the drawing code.

Outputs, per variant id:
  assets/app_icons/icon_<id>.png                     512px picker preview
  android .../drawable-<density>/ic_launcher_<id>_foreground.png
  android .../mipmap-<density>/ic_launcher_<id>.png  legacy (pre-API 26)
  android .../mipmap-anydpi-v26/ic_launcher_<id>.xml adaptive icon
  android .../values/app_icon_colors.xml             adaptive backgrounds

The `default` variant only gets a picker preview: its launcher resources
(ic_launcher) already exist and stay untouched, so the icon people have
today is the icon the default alias points at.

Run from mobile_flutter/:  python3 tool/generate_app_icons.py
"""
import math
import os

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "android/app/src/main/res")
S = 2048  # supersampled canvas, downscaled on save
C = S // 2

# Q geometry, as fractions of the canvas (measured off quizspace-mark.png).
R_OUT = 0.325 * S
RING_W = 0.082 * S
SEGMENT = (132, 228)  # PIL arc angles: 0 = 3 o'clock, growing clockwise
DOT_ANGLE = 315
TAIL_FROM = (0.628 * S, 0.628 * S)
TAIL_TO = (0.742 * S, 0.742 * S)
TAIL_W = 0.080 * S

PAPER = "#F7F0DF"
INK = "#123B2F"
INK_DEEP = "#0E2E24"
BRASS = "#C9A24B"
BRASS_DEEP = "#A87F33"
GREEN = "#1E7A4F"
TEAL = "#1FB6B2"
CORAL = "#F0835F"
BRICK = "#B3402A"


def _pt(cx, cy, r, deg):
    a = math.radians(deg)
    return (cx + r * math.cos(a), cy + r * math.sin(a))


def _line(d, p1, p2, fill, width):
    d.line([p1, p2], fill=fill, width=int(width))
    for p in (p1, p2):  # round caps
        r = width / 2
        d.ellipse([p[0] - r, p[1] - r, p[0] + r, p[1] + r], fill=fill)


def _star(d, cx, cy, r_out, r_in, fill, points=5, rot=-90):
    pts = []
    for i in range(points * 2):
        r = r_out if i % 2 == 0 else r_in
        pts.append(_pt(cx, cy, r, rot + i * 180 / points))
    d.polygon(pts, fill=fill)


def _sparkle(d, cx, cy, r, fill):
    pts = []
    for i in range(8):
        pts.append(_pt(cx, cy, r if i % 2 == 0 else r * 0.22, -90 + i * 45))
    d.polygon(pts, fill=fill)


def _snowflake(d, cx, cy, r, fill, width):
    for i in range(6):
        ang = -90 + i * 60
        tip = _pt(cx, cy, r, ang)
        _line(d, (cx, cy), tip, fill, width)
        for frac, spread, ln in ((0.55, 38, 0.34), (0.8, 38, 0.24)):
            base = _pt(cx, cy, r * frac, ang)
            for s in (-spread, spread):
                _line(d, base, _pt(base[0], base[1], r * ln, ang + s),
                      fill, width * 0.8)


def _flower(img, cx, cy, r):
    d = ImageDraw.Draw(img)
    petal = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    pd = ImageDraw.Draw(petal)
    pd.ellipse([cx - r * 0.34, cy - r, cx + r * 0.34, cy - r * 0.08],
               fill="#E58AA5")
    for i in range(5):
        img.alpha_composite(petal.rotate(i * 72, center=(cx, cy)))
    d = ImageDraw.Draw(img)
    # Two leaves under the bloom.
    for s in (-1, 1):
        leaf = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        ld = ImageDraw.Draw(leaf)
        ld.ellipse([cx - r * 0.16, cy + r * 0.25, cx + r * 0.16,
                    cy + r * 0.95], fill=GREEN)
        img.alpha_composite(leaf.rotate(s * 48, center=(cx, cy)))
    d = ImageDraw.Draw(img)
    d.ellipse([cx - r * 0.30, cy - r * 0.30, cx + r * 0.30, cy + r * 0.30],
              fill=BRASS)
    d.ellipse([cx - r * 0.13, cy - r * 0.13, cx + r * 0.13, cy + r * 0.13],
              fill=BRASS_DEEP)


def _sun(d, cx, cy, r):
    for i in range(8):
        ang = i * 45 + 22.5
        _line(d, _pt(cx, cy, r * 0.78, ang), _pt(cx, cy, r * 1.12, ang),
              CORAL, r * 0.16)
    d.ellipse([cx - r * 0.62, cy - r * 0.62, cx + r * 0.62, cy + r * 0.62],
              fill=BRASS)
    d.ellipse([cx - r * 0.62, cy - r * 0.62, cx + r * 0.62, cy + r * 0.62],
              outline=BRASS_DEEP, width=int(r * 0.07))


def _leaf(img, cx, cy, r):
    leaf = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(leaf)
    # Pointed leaf: two arcs meeting at the tips, drawn as a polygon of
    # sampled points so the silhouette stays smooth at small sizes.
    pts = []
    for i in range(41):
        t = i / 40
        x = cx + (t - 0.5) * 2 * r
        y = cy - math.sin(math.pi * t) * r * 0.52
        pts.append((x, y))
    for i in range(40, -1, -1):
        t = i / 40
        x = cx + (t - 0.5) * 2 * r
        y = cy + math.sin(math.pi * t) * r * 0.52
        pts.append((x, y))
    d.polygon(pts, fill="#D97B36")
    _line(d, (cx - r * 0.92, cy), (cx + r * 0.92, cy), BRICK, r * 0.07)
    for t in (-0.45, -0.1, 0.25):
        _line(d, (cx + t * r, cy),
              (cx + (t + 0.28) * r, cy - r * 0.30), BRICK, r * 0.05)
        _line(d, (cx + t * r, cy),
              (cx + (t + 0.28) * r, cy + r * 0.30), BRICK, r * 0.05)
    _line(d, (cx - r * 0.95, cy), (cx - r * 1.18, cy + r * 0.22),
          BRICK, r * 0.09)
    img.alpha_composite(leaf.rotate(38, center=(cx, cy)))


def _lantern(d, cx, cy, r):
    top = cy - r
    # Hanging ring and cap.
    d.ellipse([cx - r * 0.14, top, cx + r * 0.14, top + r * 0.28],
              outline=BRASS, width=int(r * 0.09))
    d.polygon([(cx - r * 0.42, top + r * 0.52), (cx + r * 0.42, top + r * 0.52),
               (cx + r * 0.20, top + r * 0.30), (cx - r * 0.20, top + r * 0.30)],
              fill=BRASS)
    # Glass body: warm glow inside a brass frame.
    body = [(cx - r * 0.52, top + r * 0.58), (cx + r * 0.52, top + r * 0.58),
            (cx + r * 0.38, top + r * 1.52), (cx - r * 0.38, top + r * 1.52)]
    d.polygon(body, fill="#F2C14E")
    d.polygon(body, outline=BRASS, width=int(r * 0.09))
    for frac in (-0.26, 0.0, 0.26):
        _line(d, (cx + frac * r * 2 * 0.52, top + r * 0.58),
              (cx + frac * r * 2 * 0.38, top + r * 1.52), BRASS_DEEP,
              r * 0.055)
    # Base and finial drop.
    d.polygon([(cx - r * 0.40, top + r * 1.52), (cx + r * 0.40, top + r * 1.52),
               (cx + r * 0.24, top + r * 1.72), (cx - r * 0.24, top + r * 1.72)],
              fill=BRASS)
    _line(d, (cx, top + r * 1.72), (cx, top + r * 1.92), BRASS, r * 0.07)
    d.ellipse([cx - r * 0.10, top + r * 1.88, cx + r * 0.10, top + r * 2.08],
              fill=BRASS)


def _crescent(img, cx, cy, r, fill):
    mask = Image.new("L", (S, S), 0)
    md = ImageDraw.Draw(mask)
    md.ellipse([cx - r, cy - r, cx + r, cy + r], fill=255)
    md.ellipse([cx - r * 0.42, cy - r * 1.02, cx + r * 1.42, cy + r * 0.82],
               fill=0)
    solid = Image.new("RGBA", (S, S), fill)
    img.paste(solid, (0, 0), mask)


def _kaaba(d, cx, cy, r):
    # Simple cube: front, top and side faces, brass band (kiswah trim).
    fx0, fx1 = cx - r * 0.78, cx + r * 0.34
    fy0, fy1 = cy - r * 0.52, cy + r * 0.78
    dx, dy = r * 0.46, -r * 0.40
    d.polygon([(fx0, fy0), (fx1, fy0), (fx1 + dx, fy0 + dy),
               (fx0 + dx, fy0 + dy)], fill="#3A3A38")          # top
    d.polygon([(fx1, fy0), (fx1 + dx, fy0 + dy), (fx1 + dx, fy1 + dy),
               (fx1, fy1)], fill="#2A2A28")                    # side
    d.rectangle([fx0, fy0, fx1, fy1], fill="#191919")          # front
    band_y0, band_y1 = fy0 + r * 0.30, fy0 + r * 0.52
    d.rectangle([fx0, band_y0, fx1, band_y1], fill=BRASS)
    d.polygon([(fx1, band_y0), (fx1 + dx, band_y0 + dy),
               (fx1 + dx, band_y1 + dy), (fx1, band_y1)], fill=BRASS_DEEP)
    # Door.
    d.rectangle([fx0 + r * 0.14, fy1 - r * 0.52, fx0 + r * 0.40, fy1],
                fill=BRASS_DEEP)


def _burst(d, cx, cy, r, fill):
    for i in range(10):
        ang = i * 36
        _line(d, _pt(cx, cy, r * 0.30, ang), _pt(cx, cy, r * 0.82, ang),
              fill, r * 0.09)
        tip = _pt(cx, cy, r, ang)
        d.ellipse([tip[0] - r * 0.09, tip[1] - r * 0.09,
                   tip[0] + r * 0.09, tip[1] + r * 0.09], fill=fill)


def draw_foreground(variant):
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if variant.get("halo"):
        hr = R_OUT - RING_W - 0.012 * S
        halo = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        ImageDraw.Draw(halo).ellipse(
            [C - hr, C - hr, C + hr, C + hr], fill=(247, 240, 223, 26))
        img.alpha_composite(halo)
        d = ImageDraw.Draw(img)

    bbox = [C - R_OUT, C - R_OUT, C + R_OUT, C + R_OUT]
    d.ellipse(bbox, outline=variant["ring"], width=int(RING_W))
    d.arc(bbox, SEGMENT[0], SEGMENT[1], fill=variant["segment"],
          width=int(RING_W))
    dot = _pt(C, C, R_OUT - RING_W / 2, DOT_ANGLE)
    dr = RING_W * 0.52
    d.ellipse([dot[0] - dr, dot[1] - dr, dot[0] + dr, dot[1] + dr],
              fill=variant["segment"])
    _line(d, TAIL_FROM, TAIL_TO, variant["tail"], TAIL_W)

    motif = variant["motif"]
    m = 0.134 * S  # motif radius, inside the ring with room to breathe
    if motif == "snow":
        _snowflake(d, C, C, m, "#EAF6F8", m * 0.13)
        d.ellipse([C - m * 0.14, C - m * 0.14, C + m * 0.14, C + m * 0.14],
                  fill=BRASS)
        for ang, rr in ((200, 0.20), (340, 0.20), (95, 0.205)):
            p = _pt(C, C, rr * S, ang)
            _snowflake(d, p[0], p[1], m * 0.30, (234, 246, 248, 190),
                       m * 0.05)
    elif motif == "flower":
        _flower(img, C, C, m * 1.02)
    elif motif == "sun":
        _sun(d, C, C, m)
    elif motif == "leaf":
        _leaf(img, C, C, m * 1.05)
    elif motif == "lantern":
        _lantern(d, C, C - m * 0.04, m * 0.92)
        for ang in (215, 330):
            p = _pt(C, C, 0.205 * S, ang)
            _sparkle(d, p[0], p[1], m * 0.20, PAPER)
    elif motif == "crescent":
        _crescent(img, C - m * 0.18, C, m * 0.92, BRASS_DEEP)
        d = ImageDraw.Draw(img)
        _star(d, C + m * 0.52, C - m * 0.42, m * 0.34, m * 0.15, BRASS)
        for (dx, dy, col) in ((-0.95, 0.85, CORAL), (0.15, 1.0, TEAL),
                              (0.95, 0.75, GREEN), (-1.05, -0.75, GREEN),
                              (1.05, -0.95, CORAL)):
            p = (C + dx * m, C + dy * m)
            d.ellipse([p[0] - m * 0.09, p[1] - m * 0.09,
                       p[0] + m * 0.09, p[1] + m * 0.09], fill=col)
    elif motif == "kaaba":
        _kaaba(d, C, C, m * 1.05)
        for ang in (225, 320):
            p = _pt(C, C, 0.205 * S, ang)
            _sparkle(d, p[0], p[1], m * 0.18, BRASS)
    elif motif == "fireworks":
        _burst(d, C - m * 0.42, C - m * 0.38, m * 0.72, BRASS)
        _burst(d, C + m * 0.55, C + m * 0.30, m * 0.52, CORAL)
        _sparkle(d, C + m * 0.62, C - m * 0.72, m * 0.22, TEAL)
        _sparkle(d, C - m * 0.85, C + m * 0.72, m * 0.18, PAPER)
    return img


VARIANTS = [
    dict(id="default", bg="#0B1020", ring=TEAL, segment=CORAL,
         tail="#FBF3E4", motif="none"),
    dict(id="winter", bg="#102A3A", ring="#7FC8D8", segment="#EAF6F8",
         tail=PAPER, motif="snow", halo=True),
    dict(id="spring", bg=PAPER, ring=INK, segment=GREEN,
         tail=BRASS, motif="flower"),
    dict(id="summer", bg="#FBEBC0", ring="#149A93", segment=CORAL,
         tail=INK, motif="sun"),
    dict(id="autumn", bg="#F1DFC2", ring=INK, segment=BRICK,
         tail=BRASS_DEEP, motif="leaf"),
    dict(id="ramadan", bg=INK, ring=PAPER, segment=BRASS,
         tail=BRASS, motif="lantern", halo=True),
    dict(id="eid_fitr", bg=PAPER, ring=INK, segment=BRASS,
         tail=GREEN, motif="crescent"),
    dict(id="eid_adha", bg=INK_DEEP, ring=PAPER, segment=BRASS,
         tail=BRASS, motif="kaaba", halo=True),
    dict(id="new_year", bg="#10182E", ring=PAPER, segment=BRASS,
         tail=CORAL, motif="fireworks", halo=True),
]

FOREGROUND_DENSITIES = {"mdpi": 108, "hdpi": 162, "xhdpi": 216,
                        "xxhdpi": 324, "xxxhdpi": 432}
LEGACY_DENSITIES = {"mdpi": 48, "hdpi": 72, "xhdpi": 96,
                    "xxhdpi": 144, "xxxhdpi": 192}
ADAPTIVE_XML = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
  <background android:drawable="@color/ic_launcher_{id}_background"/>
  <foreground>
      <inset
          android:drawable="@drawable/ic_launcher_{id}_foreground"
          android:inset="16%" />
  </foreground>
</adaptive-icon>
"""


def composite(variant, fg, size):
    """Background + foreground inset 16%, exactly as the adaptive icon."""
    img = Image.new("RGBA", (size, size), variant["bg"])
    inner = round(size * 0.68)
    img.alpha_composite(fg.resize((inner, inner), Image.LANCZOS),
                        ((size - inner) // 2, (size - inner) // 2))
    return img


def save(img, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, optimize=True)
    print("wrote", os.path.relpath(path, ROOT))


def main():
    colors = []
    for variant in VARIANTS:
        vid = variant["id"]
        fg = draw_foreground(variant)
        save(composite(variant, fg, 512),
             os.path.join(ROOT, f"assets/app_icons/icon_{vid}.png"))
        if vid == "default":
            continue  # existing ic_launcher resources stay untouched
        colors.append(
            f'    <color name="ic_launcher_{vid}_background">'
            f'{variant["bg"]}</color>')
        for density, px in FOREGROUND_DENSITIES.items():
            save(fg.resize((px, px), Image.LANCZOS),
                 os.path.join(RES, f"drawable-{density}",
                              f"ic_launcher_{vid}_foreground.png"))
        for density, px in LEGACY_DENSITIES.items():
            save(composite(variant, fg, px),
                 os.path.join(RES, f"mipmap-{density}",
                              f"ic_launcher_{vid}.png"))
        xml_path = os.path.join(RES, "mipmap-anydpi-v26",
                                f"ic_launcher_{vid}.xml")
        os.makedirs(os.path.dirname(xml_path), exist_ok=True)
        with open(xml_path, "w", encoding="utf-8") as f:
            f.write(ADAPTIVE_XML.format(id=vid))
        print("wrote", os.path.relpath(xml_path, ROOT))
    colors_path = os.path.join(RES, "values/app_icon_colors.xml")
    with open(colors_path, "w", encoding="utf-8") as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
                + "\n".join(colors) + "\n</resources>\n")
    print("wrote", os.path.relpath(colors_path, ROOT))


if __name__ == "__main__":
    main()
