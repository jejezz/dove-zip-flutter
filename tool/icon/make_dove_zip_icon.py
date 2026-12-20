#!/usr/bin/env python3
"""Dove Zip 앱 아이콘과 압축 파일 아이콘을 그려서 모든 플랫폼 파일을 만든다.

    python3 tool/icon/make_dove_zip_icon.py

방식 2(conventions/icons.md "대표 모양 + 발자국 도장"). 대표 모양은 귀가 접힌 흰 문서에
비둘기(assets/icon/source_prop.png, Icons8)를 얹고 아래에 보라→분홍 지퍼 띠를 두른 압축
파일이다. 앱 아이콘과 탐색기·Finder가 압축 파일에 보여 주는 아이콘이 같은 그림을 쓴다.
플랫폼별 크기·모양은 generate_icons.py(공통 파일)의 함수를 그대로 쓴다. Pillow가 필요하다.

  assets/icon/source_glyph.png               그린 결과(투명 배경 1024px). 손으로 고치지 않는다
  assets/icon/app_icon_1024.png, app_icon.png
  macos/…/AppIcon.appiconset                 크림색 판 + 모양
  windows/…/app_icon.ico, linux/…/app_icon.png   판 없이 모양만
  windows/runner/resources/archive_icon.ico  압축 파일 아이콘 (IDI_ARCHIVE_ICON, app.iss가 쓴다)
  macos/Runner/ArchiveIcon.icns              압축 파일 아이콘 (Info.plist CFBundleTypeIconFile)

Linux에는 압축 파일 아이콘이 없다. 파일 관리자가 MIME 형식과 아이콘 테마로 고른다.
"""
from __future__ import annotations

import math
import shutil
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
import generate_icons as gi  # noqa: E402

PROP = gi.ICON_DIR / 'source_prop.png'

SS = 4096            # 그리는 캔버스 (180 단위 좌표 → SS)
K = SS / 180
WHITE = (0xFF, 0xFF, 0xFF, 255)
CREAM = (0xF3, 0xEE, 0xE8)
MAIN = (0x7A, 0x3F, 0xE0, 255)      # 도장 테두리·발자국
BAND_START = (0x7C, 0x6C, 0xFF)     # 지퍼 띠: 왼쪽 위 → 오른쪽 아래
BAND_END = (0xE9, 0x61, 0xFF)
PAGE_TOP = (0xFF, 0xFF, 0xFF)
PAGE_BOTTOM = (0xEC, 0xEA, 0xF6)
EAR = (0xDC, 0xD8, 0xF0)
STROKE = (0xB9, 0xB4, 0xD6)
# 작은 크기에서는 옅은 윤곽이 흰 배경에 묻혀 문서로 보이지 않으므로 진한 윤곽을 쓴다.
STROKE_SMALL = (0x86, 0x7C, 0xB8)
SMALL_MAX = 32

STAMP_PX = 388.5     # 도장 바깥 지름(마스터 1024px 기준). 모든 앱이 같다
HEIGHT = 0.93        # 캔버스에서 모양+도장의 높이
MAC_GLYPH = 640

# 문서는 256 단위 좌표로 그린다.
LEFT, TOP, RIGHT, BOTTOM = 40, 12, 216, 244
CORNER, EAR_SIZE, STROKE_W = 12, 52, 5
BAND_TOP, ZIP_Y, ZIP_X = 168, 205, (56, 204)
TOOTH = (9, 12, 4)    # 너비, 높이, 간격
DOVE = (62, 58, 118)  # x, y, 크기
# 문서 좌표 → 캔버스: 높이 164단위, 왼쪽 위 (18, 8)단위
DOC = 164 * K / (BOTTOM - TOP + STROKE_W)
DX = 18 * K - (LEFT - STROKE_W / 2) * DOC
DY = 8 * K - (TOP - STROKE_W / 2) * DOC


def to_px(points):
    return [(x * DOC + DX, y * DOC + DY) for x, y in points]


def arc(cx, cy, r, start, end, n=16):
    return [(cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a)))
            for a in (start + (end - start) * i / n for i in range(n + 1))]


def page_mask(inset: float) -> Image.Image:
    """오른쪽 위 귀가 잘린 둥근 문서."""
    l, t, r, b = LEFT + inset, TOP + inset, RIGHT - inset, BOTTOM - inset
    c = CORNER - inset
    cut = EAR_SIZE - inset * (2 - math.sqrt(2))
    outline = (arc(l + c, t + c, c, 180, 270) + [(r - cut, t), (r, t + cut)]
               + arc(r - c, b - c, c, 0, 90) + arc(l + c, b - c, c, 90, 180))
    mask = Image.new('L', (SS, SS), 0)
    ImageDraw.Draw(mask).polygon(to_px(outline), fill=255)
    return mask


def ramp(size: tuple[int, int], start, end, diagonal: bool) -> Image.Image:
    n = 256
    img = Image.new('RGB', (n, n))
    for y in range(n):
        for x in range(n):
            t = (x + y) / (2 * n - 2) if diagonal else y / (n - 1)
            img.putpixel((x, y), tuple(round(a + (b - a) * t) for a, b in zip(start, end)))
    return img.resize(size, Image.BILINEAR)


def document(stroke) -> Image.Image:
    canvas = Image.new('RGBA', (SS, SS), (0, 0, 0, 0))
    outer, inner = page_mask(-STROKE_W / 2), page_mask(STROKE_W / 2)
    canvas.paste(stroke + (255,), (0, 0), outer)
    canvas.paste(ramp((SS, SS), PAGE_TOP, PAGE_BOTTOM, False), (0, 0), inner)

    band = inner.copy()
    ImageDraw.Draw(band).rectangle((0, 0, SS, BAND_TOP * DOC + DY), fill=0)
    canvas.paste(ramp((SS, SS), BAND_START, BAND_END, True), (0, 0), band)

    draw = ImageDraw.Draw(canvas)
    w, h, gap = TOOTH
    x, i = ZIP_X[0], 0
    while x + w <= ZIP_X[1]:
        y = ZIP_Y if i % 2 else ZIP_Y - h
        (x0, y0), (x1, y1) = to_px([(x, y), (x + w, y + h)])
        draw.rounded_rectangle((x0, y0, x1, y1), radius=2.5 * DOC, fill=WHITE)
        x, i = x + w + gap, i + 1

    ex, ey = RIGHT - EAR_SIZE, TOP + EAR_SIZE
    ear = to_px([(ex, TOP)] + arc(ex + CORNER, ey - CORNER, CORNER, 180, 90, 8) + [(RIGHT, ey)])
    draw.polygon(ear, fill=EAR)
    draw.line(ear + [ear[0]], fill=stroke, width=round(STROKE_W * DOC), joint='curve')

    gx, gy, gs = DOVE
    dove = gi.fit(Image.open(PROP).convert('RGBA'), round(gs * DOC))
    (cx, cy), = to_px([(gx + gs / 2, gy + gs / 2)])
    canvas.alpha_composite(dove, (round(cx - dove.width / 2), round(cy - dove.height / 2)))
    return canvas


def ellipse(d, cx, cy, rx, ry, rot, fill) -> None:
    a = math.radians(rot)
    poly = []
    for i in range(72):
        t = 2 * math.pi * i / 72
        x, y = rx * math.cos(t), ry * math.sin(t)
        poly.append(((cx + x * math.cos(a) - y * math.sin(a)) * K,
                     (cy + x * math.sin(a) + y * math.cos(a)) * K))
    d.polygon(poly, fill=fill)


def paw(d, cx, cy, s, fill) -> None:
    ellipse(d, cx, cy + 8 * s, 12 * s, 10 * s, 0, fill)
    for dx, dy, rot in ((-15, -4, -20), (-6, -14, 0), (6, -14, 0), (15, -4, 20)):
        ellipse(d, cx + dx * s, cy + dy * s, 4.5 * s, 6 * s, rot, fill)


def draw_glyph(stroke=STROKE) -> Image.Image:
    """문서를 -6° 기울이고 도장을 찍는다. 최종 도장 지름이 STAMP_PX가 되게 배율을 맞춘다."""
    base = document(stroke).rotate(6, resample=Image.BICUBIC, center=(SS / 2, SS / 2))
    sc = 1.0
    for _ in range(10):
        page = base.copy()
        d = ImageDraw.Draw(page)
        ellipse(d, 136, 140, 32 * sc, 32 * sc, 0, MAIN)
        ellipse(d, 136, 140, 28 * sc, 28 * sc, 0, WHITE)
        paw(d, 136, 140 + 3 * sc, 0.8 * sc, MAIN)
        art = page.crop(page.getbbox())
        f = gi.MASTER * HEIGHT / art.height
        px = 64 * sc * K * f
        if abs(px - STAMP_PX) < 0.5:
            break
        sc *= STAMP_PX / px
    art = art.resize((round(art.width * f), round(art.height * f)), Image.LANCZOS)
    return gi.centre(Image.new('RGBA', (gi.MASTER, gi.MASTER), (0, 0, 0, 0)), art)


def cream_plate(size: int) -> Image.Image:
    return Image.new('RGB', (size, size), CREAM)


def main() -> None:
    glyph, small = draw_glyph(), draw_glyph(STROKE_SMALL)
    glyph.save(gi.ICON_DIR / 'source_glyph.png')
    print('glyph    assets/icon/source_glyph.png')

    def bare(_glyph: Image.Image, size: int) -> Image.Image:
        """판 없는 모양. 작은 크기는 진한 윤곽 판을 쓰고 살짝 또렷하게 한다."""
        icon = (small if size <= SMALL_MAX else glyph).resize((size, size), Image.LANCZOS)
        if size <= gi.SHARPEN_MAX:
            icon = icon.filter(ImageFilter.UnsharpMask(radius=0.6, percent=120, threshold=0))
        return icon

    gi.gradient = cream_plate
    gi.MAC_GLYPH = MAC_GLYPH
    gi.windows_icon = bare

    mac = gi.macos_icon(glyph)
    mac.save(gi.ICON_DIR / 'app_icon_1024.png')
    mac.resize((256, 256), Image.LANCZOS).save(gi.ICON_DIR / 'app_icon.png')
    print('master   assets/icon/app_icon_1024.png, app_icon.png (256)')
    gi.write_macos(mac)
    gi.write_windows(glyph)
    gi.write_linux(glyph)

    # 압축 파일 아이콘: 같은 모양, 판 없음.
    resources = gi.ROOT / 'windows/runner/resources'
    shutil.copyfile(resources / 'app_icon.ico', resources / 'archive_icon.ico')
    print('Windows  windows/runner/resources/archive_icon.ico')
    glyph.save(gi.ROOT / 'macos/Runner/ArchiveIcon.icns', format='ICNS',
               append_images=[bare(glyph, s) for s in (16, 32, 64, 128, 256, 512)])
    print('macOS    macos/Runner/ArchiveIcon.icns')


if __name__ == '__main__':
    main()
