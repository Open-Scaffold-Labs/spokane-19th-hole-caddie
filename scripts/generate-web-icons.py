#!/usr/bin/env python3
"""Draws the web client's icons: web/icons/icon.svg plus icon-192.png, icon-512.png and icon-maskable-512.png.

Everything is drawn from the same few shapes on a 512 x 512 grid (Yardage Book blue background, a flag on a green, two
contour lines), so the SVG and the PNGs agree. The maskable icon is full bleed with the artwork pulled in to 72% so
Android's circle or squircle mask never clips it. Needs Pillow. Run: python3 scripts/generate-web-icons.py
"""
import pathlib
from PIL import Image, ImageDraw

OUT = pathlib.Path(__file__).resolve().parent.parent / "web/icons"
BLUE, PAPER, WHITE, GREEN = "#1d4e89", "#f6f5f2", "#ffffff", "#146c43"
SCALE = 4  # supersampling for smooth edges


def art(scale, offset):
    """Shapes as (kind, args, color) in 512-grid units, mapped by scale/offset."""
    def p(x, y):
        return (offset + x * scale, offset + y * scale)
    return [
        ("poly", [p(262, 96), p(396, 150), p(262, 204)], WHITE),
        ("rect", [p(250, 96), p(262, 372)], WHITE),
        ("ellipse", [p(176, 352), p(346, 396)], PAPER),
        ("ellipse", [p(228, 360), p(284, 380)], GREEN),
        ("arc", [p(104, 330), p(408, 430)], WHITE),
        ("arc", [p(64, 352), p(448, 470)], WHITE),
    ]


def png(size, maskable):
    img = Image.new("RGB", (size * SCALE, size * SCALE), BLUE)
    d = ImageDraw.Draw(img)
    full = size * SCALE
    k = full / 512
    scale, offset = (0.72 * k, (512 * 0.14) * k) if maskable else (k, 0)
    if not maskable:
        # rounded square, with transparent corners handled below
        img = Image.new("RGBA", (full, full), (0, 0, 0, 0))
        d = ImageDraw.Draw(img)
        d.rounded_rectangle([0, 0, full - 1, full - 1], radius=96 * k, fill=BLUE)
    for kind, a, color in art(scale, offset):
        if kind == "poly":
            d.polygon(a, fill=color)
        elif kind == "rect":
            d.rectangle([a[0], (a[1][0] + 12 * scale, a[1][1])], fill=color)
        elif kind == "ellipse":
            d.ellipse([a[0], a[1]], fill=color)
        else:
            d.arc([a[0], a[1]], 20, 160, fill=color, width=max(2, round(7 * scale)))
    return img.resize((size, size), Image.LANCZOS)


def svg():
    parts = [
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="512" height="512">',
        '<title>Spokane 19th Hole</title>',
        f'<rect width="512" height="512" rx="96" fill="{BLUE}"/>',
        f'<polygon points="262,96 396,150 262,204" fill="{WHITE}"/>',
        f'<rect x="250" y="96" width="12" height="276" fill="{WHITE}"/>',
        f'<ellipse cx="261" cy="374" rx="85" ry="22" fill="{PAPER}"/>',
        f'<ellipse cx="256" cy="370" rx="28" ry="10" fill="{GREEN}"/>',
        f'<path d="M104 380 A152 50 0 0 0 408 380" fill="none" stroke="{WHITE}" stroke-width="7"/>',
        f'<path d="M64 402 A192 59 0 0 0 448 402" fill="none" stroke="{WHITE}" stroke-width="7"/>',
        '</svg>',
    ]
    return "\n".join(parts) + "\n"


OUT.mkdir(parents=True, exist_ok=True)
(OUT / "icon.svg").write_text(svg())
png(192, False).save(OUT / "icon-192.png", optimize=True)
png(512, False).save(OUT / "icon-512.png", optimize=True)
png(512, True).save(OUT / "icon-maskable-512.png", optimize=True)
print("wrote icons to", OUT)
