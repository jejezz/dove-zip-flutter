#!/usr/bin/env python3
"""Generate Dove Zip's archive file icon (dove-zip only, not from the templates).

    python3 tool/icon/generate_file_icons.py

Explorer and Finder show this icon on the archives Dove Zip opens, so they
read as files, not as the app. The design: a white document with a folded
corner, the app's glyph (assets/icon/source_glyph.png) large on top, and a
band in the app plate's violet → pink gradient with a white zipper along the
bottom. Re-run it after changing source_glyph.png (generate_icons.py does not).

Needs Pillow (`pip3 install pillow`). Writes:

  assets/icon/archive_icon_1024.png         master, for docs and review
  windows/runner/resources/archive_icon.ico embedded in the exe as icon
                                            resource IDI_ARCHIVE_ICON (102),
                                            used by installer/windows/app.iss
  macos/Runner/ArchiveIcon.icns             CFBundleTypeIconFile in Info.plist

Linux has no equivalent: there the file manager picks a file's icon from its
MIME type and icon theme, not from the default app.
"""
from __future__ import annotations

import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
ICON_DIR = ROOT / 'assets/icon'
GLYPH = ICON_DIR / 'source_glyph.png'

# Same colours as generate_icons.py's plate (PLATE_START → PLATE_END).
PLATE_START = (0x7C, 0x6C, 0xFF)
PLATE_END = (0xE9, 0x61, 0xFF)
PAGE_TOP = (0xFF, 0xFF, 0xFF)
PAGE_BOTTOM = (0xEC, 0xEA, 0xF6)
EAR = (0xDC, 0xD8, 0xF0)
STROKE = (0xB9, 0xB4, 0xD6)
WHITE = (0xFF, 0xFF, 0xFF)

# The design lives on a 256-unit grid (the reviewed SVG candidate "B").
GRID = 256
LEFT, TOP, RIGHT, BOTTOM = 40, 12, 216, 244
CORNER = 12          # rounded corners
EAR_SIZE = 52        # folded top-right corner
STROKE_W = 5
BAND_TOP = 168
ZIP_Y = 205          # zipper centre line
ZIP_X = (56, 204)
TOOTH = (9, 12, 4)   # width, height, gap
DOVE = (62, 58, 118)  # x, y, size

MASTER = 1024
SUPERSAMPLE = 4
WINDOWS_ICON_SIZES = [256, 128, 64, 48, 40, 32, 24, 20, 16]
SHARPEN_MAX = 48


def arc(cx: float, cy: float, r: float, start: float, end: float, n: int = 16):
    return [(cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a)))
            for a in (start + (end - start) * i / n for i in range(n + 1))]


def page_outline(inset: float = 0) -> list[tuple[float, float]]:
    """The document: rounded rectangle with the top-right corner cut off."""
    l, t, r, b = LEFT + inset, TOP + inset, RIGHT - inset, BOTTOM - inset
    c = max(0.0, CORNER - inset)
    cut = EAR_SIZE - inset * (2 - math.sqrt(2))
    return (arc(l + c, t + c, c, 180, 270) + [(r - cut, t), (r, t + cut)]
            + arc(r - c, b - c, c, 0, 90) + arc(l + c, b - c, c, 90, 180))


def ear_outline() -> list[tuple[float, float]]:
    x, y = RIGHT - EAR_SIZE, TOP
    return [(x, y)] + arc(x + CORNER, y + EAR_SIZE - CORNER, CORNER, 180, 90, 8) + [(RIGHT, y + EAR_SIZE)]


def scaled(points, k):
    return [(x * k, y * k) for x, y in points]


def mask_of(points, size: int) -> Image.Image:
    m = Image.new('L', (size, size), 0)
    ImageDraw.Draw(m).polygon(points, fill=255)
    return m


def vertical(size: int, top, bottom) -> Image.Image:
    col = Image.new('RGB', (1, size))
    for y in range(size):
        t = y / max(1, size - 1)
        col.putpixel((0, y), tuple(round(top[c] + (bottom[c] - top[c]) * t) for c in range(3)))
    return col.resize((size, size))


def diagonal(size: int) -> Image.Image:
    small = 256
    img = Image.new('RGB', (small, small))
    for y in range(small):
        for x in range(small):
            t = (x + y) / (2 * small - 2)
            img.putpixel((x, y), tuple(
                round(PLATE_START[c] + (PLATE_END[c] - PLATE_START[c]) * t) for c in range(3)))
    return img.resize((size, size), Image.BILINEAR)


def master() -> Image.Image:
    size = MASTER * SUPERSAMPLE
    k = size / GRID
    canvas = Image.new('RGBA', (size, size), (0, 0, 0, 0))

    outer = mask_of(scaled(page_outline(-STROKE_W / 2), k), size)
    inner = mask_of(scaled(page_outline(STROKE_W / 2), k), size)

    # Soft shadow under the page.
    shadow = Image.new('RGBA', (size, size), (0, 0, 0, 255))
    shadow.putalpha(outer.point(lambda v: v * 50 // 255))
    shadow = shadow.filter(ImageFilter.GaussianBlur(5 * k))
    canvas.alpha_composite(shadow, (0, round(4 * k)))

    canvas.paste(Image.new('RGBA', (size, size), STROKE + (255,)), (0, 0), outer)
    canvas.paste(vertical(size, PAGE_TOP, PAGE_BOTTOM), (0, 0), inner)

    # Gradient band along the bottom, clipped to the page inside the stroke.
    band = inner.copy()
    ImageDraw.Draw(band).rectangle((0, 0, size, BAND_TOP * k), fill=0)
    canvas.paste(diagonal(size), (0, 0), band)

    # White zipper teeth, alternating above and below the centre line.
    draw = ImageDraw.Draw(canvas)
    w, h, gap = TOOTH
    x, i = ZIP_X[0], 0
    while x + w <= ZIP_X[1]:
        y = ZIP_Y if i % 2 else ZIP_Y - h
        draw.rounded_rectangle((x * k, y * k, (x + w) * k, (y + h) * k), radius=2.5 * k, fill=WHITE)
        x, i = x + w + gap, i + 1

    # Folded corner.
    ear = scaled(ear_outline(), k)
    draw.polygon(ear, fill=EAR)
    draw.line(ear + [ear[0]], fill=STROKE, width=round(STROKE_W * k), joint='curve')

    # The app glyph.
    gx, gy, gs = DOVE
    glyph = Image.open(GLYPH).convert('RGBA')
    glyph = glyph.crop(glyph.getbbox())
    scale = gs * k / max(glyph.size)
    glyph = glyph.resize((round(glyph.width * scale), round(glyph.height * scale)), Image.LANCZOS)
    canvas.alpha_composite(glyph, (round(gx * k + (gs * k - glyph.width) / 2),
                                   round(gy * k + (gs * k - glyph.height) / 2)))

    return canvas.resize((MASTER, MASTER), Image.LANCZOS)


def at(icon: Image.Image, size: int) -> Image.Image:
    small = icon.resize((size, size), Image.LANCZOS)
    if size <= SHARPEN_MAX:
        small = small.filter(ImageFilter.UnsharpMask(radius=0.6, percent=120, threshold=0))
    return small


def main() -> None:
    icon = master()
    out = ICON_DIR / 'archive_icon_1024.png'
    icon.save(out)
    print(f'master   {out.relative_to(ROOT)}')

    ico = ROOT / 'windows/runner/resources/archive_icon.ico'
    if ico.parent.exists():
        frames = [at(icon, s) for s in WINDOWS_ICON_SIZES]
        frames[0].save(ico, format='ICO', sizes=[(s, s) for s in WINDOWS_ICON_SIZES],
                       append_images=frames[1:])
        print(f'Windows  {ico.relative_to(ROOT)} ({"/".join(map(str, WINDOWS_ICON_SIZES))})')

    icns = ROOT / 'macos/Runner/ArchiveIcon.icns'
    if icns.parent.exists():
        sizes = [16, 32, 64, 128, 256, 512]
        icon.save(icns, format='ICNS', append_images=[at(icon, s) for s in sizes])
        print(f'macOS    {icns.relative_to(ROOT)}')


if __name__ == '__main__':
    main()
