#!/usr/bin/env python3
"""Ritar App Store-skärmbilder och headerbilder ur råa simulatorbilder.

  python3 scripts/store_images.py RAW_DIR

RAW_DIR innehåller <sv|nb|en>-<1-hem|2-action|3-topplista|5-last>.png från
demoläget på en 6,9-tums iPhone (1320x2868). Resultat:
  fastlane/screenshots/<sv|no|en-US>/iphone-0N-*.png   1320x2868
  fastlane/creative/<sv|no|en-US>/header.png            5244x2950
"""
import os
import sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.join(os.path.dirname(__file__), "..")
RAW = sys.argv[1]
FONT = "/System/Library/Fonts/SFNS.ttf"
W, H = 1320, 2868
YELLOW = (255, 204, 77)
TOP, BOTTOM = (24, 14, 42), (92, 30, 58)

LOCALES = {"sv": "sv", "nb": "no", "en": "en-US"}

TEXT = {
    "sv": [
        ("1-hem", "En bild.", "Samma stund.", "När Action! går tar alla en bild"),
        ("2-action", "Snabbast", "får mest poäng", "100 p om du hinner inom en minut"),
        ("3-topplista", "Dagens", "topplista", "Vem var snabbast idag?"),
        ("5-last", "Dela först,", "se sen", "Vännernas bilder låses upp när du delat"),
        ("privat", "Privat", "på riktigt", ["I er egen iCloud", "Krypterade bilder", "Borta efter 24 timmar", "Ingen reklam eller spårning"]),
    ],
    "nb": [
        ("1-hem", "Ett bilde.", "Samme øyeblikk.", "Når Action! kommer, tar alle et bilde"),
        ("2-action", "Raskest", "får flest poeng", "100 p hvis du rekker det innen ett minutt"),
        ("3-topplista", "Dagens", "toppliste", "Hvem var raskest i dag?"),
        ("5-last", "Del først,", "se etterpå", "Vennenes bilder låses opp når du har delt"),
        ("privat", "Virkelig", "privat", ["I deres egen iCloud", "Krypterte bilder", "Borte etter 24 timer", "Ingen reklame eller sporing"]),
    ],
    "en": [
        ("1-hem", "One photo.", "Same moment.", "When Action! goes off, everyone shoots"),
        ("2-action", "Fastest", "scores the most", "100 points if you make it within a minute"),
        ("3-topplista", "Today's", "leaderboard", "Who was fastest today?"),
        ("5-last", "Share first,", "then see", "Friends' photos unlock once you've shared"),
        ("privat", "Truly", "private", ["In your own iCloud", "Encrypted photos", "Gone after 24 hours", "No ads, no tracking"]),
    ],
}
HEADER = {
    "sv": ("Action! Alla tar en bild samtidigt.", ["Bara dina vänner", "Krypterat i iCloud", "Borta efter 24 h"]),
    "nb": ("Action! Alle tar et bilde samtidig.", ["Bare vennene dine", "Kryptert i iCloud", "Borte etter 24 t"]),
    "en": ("Action! Everyone takes a photo at once.", ["Only your friends", "Encrypted in iCloud", "Gone after 24 h"]),
}


def font(size, weight="Bold"):
    f = ImageFont.truetype(FONT, size)
    f.set_variation_by_name(weight)
    return f


def background(w, h):
    img = Image.new("RGB", (w, h))
    d = ImageDraw.Draw(img)
    for y in range(h):
        t = y / (h - 1)
        d.line([(0, y), (w, y)], fill=tuple(int(a + (b - a) * t) for a, b in zip(TOP, BOTTOM)))
    glow = Image.new("RGB", (w, h), (0, 0, 0))
    gd = ImageDraw.Draw(glow)
    r = int(w * 0.55)
    gd.ellipse([w * 0.75 - r, h * 0.1 - r, w * 0.75 + r, h * 0.1 + r], fill=(150, 60, 40))
    gd.ellipse([w * 0.1 - r, h * 0.85 - r, w * 0.1 + r, h * 0.85 + r], fill=(70, 40, 120))
    glow = glow.filter(ImageFilter.GaussianBlur(w // 5))
    return Image.blend(img, Image.composite(glow, img, Image.new("L", (w, h), 255)), 0.45)


def rounded(img, radius):
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, img.size[0] - 1, img.size[1] - 1], radius, fill=255)
    out = img.convert("RGBA")
    out.putalpha(mask)
    return out


def phone(shot, width):
    """Skärmbilden i en enkel svart ram med skugga."""
    scale = width / shot.size[0]
    screen = rounded(shot.resize((width, int(shot.size[1] * scale)), Image.LANCZOS), int(150 * scale))
    bezel = int(26 * scale)
    w, h = screen.size[0] + 2 * bezel, screen.size[1] + 2 * bezel
    body = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(body).rounded_rectangle([0, 0, w - 1, h - 1], int(150 * scale) + bezel, fill=(12, 10, 16, 255),
                                           outline=(80, 70, 90, 255), width=max(2, bezel // 6))
    body.alpha_composite(screen, (bezel, bezel))
    return body


def paste_shadowed(canvas, item, x, y, blur=40):
    shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    mask = item.split()[3].point(lambda a: int(a * 0.55))
    shadow.paste((0, 0, 0, 255), (x, y + blur // 2), mask)
    shadow = shadow.filter(ImageFilter.GaussianBlur(blur))
    canvas.alpha_composite(shadow)
    canvas.alpha_composite(item, (x, y))


def centered(d, y, text, f, fill):
    w = d.textlength(text, font=f)
    d.text(((W - w) / 2, y), text, font=f, fill=fill)


def fit(d, text, size, maxw, weight="Bold"):
    while d.textlength(text, font=font(size, weight)) > maxw:
        size -= 4
    return font(size, weight)


def screenshot(lang, n, key, l1, l2, sub):
    canvas = background(W, H).convert("RGBA")
    d = ImageDraw.Draw(canvas)
    maxw = W - 140
    big = min(fit(d, l1, 132, maxw).size, fit(d, l2, 132, maxw).size)
    centered(d, 150, l1, font(big), (255, 255, 255))
    centered(d, 150 + big * 1.1, l2, font(big), YELLOW)
    if isinstance(sub, list):
        y = 1300
        icon = Image.open(os.path.join(ROOT, "SCA/Assets.xcassets/AppIcon.appiconset/AppIcon.png")).convert("RGB").resize((440, 440), Image.LANCZOS)
        paste_shadowed(canvas, rounded(icon, 98), (W - 440) // 2, 640)
        f = font(68, "Semibold")
        for line in sub:
            card_w, card_h = W - 200, 240
            x0 = 100
            layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
            ImageDraw.Draw(layer).rounded_rectangle([x0, y, x0 + card_w, y + card_h], 60, fill=(255, 255, 255, 28), outline=(255, 255, 255, 60), width=3)
            canvas.alpha_composite(layer)
            d2 = ImageDraw.Draw(canvas)
            d2.ellipse([x0 + 60, y + card_h / 2 - 22, x0 + 104, y + card_h / 2 + 22], fill=YELLOW)
            d2.text((x0 + 150, y + card_h / 2), line, font=fit(d2, line, 80, card_w - 200, "Semibold"), fill=(255, 255, 255), anchor="lm")
            y += card_h + 70
        return canvas
    f = fit(d, sub, 58, maxw, "Medium")
    centered(d, 150 + big * 2.25, sub, f, (255, 255, 255, 190))
    shot = Image.open(os.path.join(RAW, f"{lang}-{key}.png")).convert("RGB")
    top = int(150 + big * 2.25 + 130)
    width = int((H - top + 300) / shot.size[1] * shot.size[0])
    width = min(width, int(W * 0.84))
    p = phone(shot, width)
    paste_shadowed(canvas, p, (W - p.size[0]) // 2, top)
    return canvas


def header(lang):
    HW, HH = 5244, 2950
    canvas = background(HW, HH).convert("RGBA")
    d = ImageDraw.Draw(canvas)
    tagline, chips = HEADER[lang]
    x = 760
    icon = Image.open(os.path.join(ROOT, "SCA/Assets.xcassets/AppIcon.appiconset/AppIcon.png")).convert("RGB").resize((340, 340), Image.LANCZOS)
    paste_shadowed(canvas, rounded(icon, 76), x, 560, blur=50)
    d.text((x, 980), "Smile Camera", font=font(270), fill=(255, 255, 255))
    d.text((x, 1290), "Action", font=font(270), fill=YELLOW)
    d.text((x, 1660), tagline, font=fit(d, tagline, 120, 2050, "Semibold"), fill=(255, 255, 255))
    cy, cx = 1940, x
    f = font(84, "Semibold")
    for chip in chips:
        w = int(d.textlength(chip, font=f)) + 190
        if cx + w > x + 2100:
            cx, cy = x, cy + 190
        chip_layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        ImageDraw.Draw(chip_layer).rounded_rectangle([cx, cy, cx + w, cy + 150], 75, fill=(255, 255, 255, 30), outline=(255, 255, 255, 70), width=4)
        canvas.alpha_composite(chip_layer)
        d = ImageDraw.Draw(canvas)
        d.ellipse([cx + 55, cy + 57, cx + 91, cy + 93], fill=YELLOW)
        d.text((cx + 120, cy + 75), chip, font=f, fill=(255, 255, 255), anchor="lm")
        cx += w + 40
    for k, cxp, y, w in [("3-topplista", 4150, 640, 760), ("1-hem", 3400, 480, 840)]:
        shot = Image.open(os.path.join(RAW, f"{lang}-{k}.png")).convert("RGB")
        p = phone(shot, w)
        paste_shadowed(canvas, p, cxp - p.size[0] // 2, y, blur=60)
    return canvas.convert("RGB")


for lang, locale in LOCALES.items():
    out = os.path.join(ROOT, "fastlane/screenshots", locale)
    os.makedirs(out, exist_ok=True)
    for f in os.listdir(out):
        os.remove(os.path.join(out, f))
    for i, (key, l1, l2, sub) in enumerate(TEXT[lang], 1):
        img = screenshot(lang, i, key, l1, l2, sub).convert("RGB")
        img.save(os.path.join(out, f"iphone-{i:02d}-{key}.png"))
    cdir = os.path.join(ROOT, "fastlane/creative", locale)
    os.makedirs(cdir, exist_ok=True)
    header(lang).save(os.path.join(cdir, "header.png"))
    print(locale, "klar")
