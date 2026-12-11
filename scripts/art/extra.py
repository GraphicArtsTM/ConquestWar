"""Draw the stage 8i emblems and capture effects into free cells of the icons2 atlas.

Emblems are embossed gold like the painted ones (a silhouette from the emoji font, filled with
a gold gradient, a dark rim and a light bevel); capture effects keep their colours with a soft
glow. Updates art/atlas/atlas_icons2.png and art/atlas/manifest.json in place.

Usage: python3 -I scripts/art/extra.py [EMOJI_FONT]
"""

import json
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ATLAS = "art/atlas/atlas_icons2.png"
MANIFEST = "art/atlas/manifest.json"
CELL = 128

EMBLEMS = {
    "emblem_diamond": "♦️",
    "emblem_mountain": "⛰️",
    "emblem_hammer": "⚒️",
    "emblem_castle": "\U0001f3f0",
    "emblem_horse": "\U0001f40e",
    "emblem_unicorn": "\U0001f984",
    "emblem_kraken": "\U0001f419",
}
CAPTURES = {
    "capture_stars": ("\U0001f31f", (255, 230, 140)),
    "capture_frost": ("❄️", (140, 210, 255)),
    "capture_arcane": ("\U0001f52e", (190, 120, 255)),
}


def glyph(font, text):
    """The emoji drawn at the font's bitmap size (109 px for Noto Color Emoji), cropped."""
    img = Image.new("RGBA", (160, 160), (0, 0, 0, 0))
    ImageDraw.Draw(img).text((80, 80), text, font=font, anchor="mm", embedded_color=True)
    box = img.getchannel("A").getbbox()
    return img.crop(box)


def fit(img, side):
    w, h = img.size
    k = side / max(w, h)
    return img.resize((max(1, round(w * k)), max(1, round(h * k))), Image.LANCZOS)


def centred(img):
    cell = Image.new("RGBA", (CELL, CELL), (0, 0, 0, 0))
    cell.alpha_composite(img, ((CELL - img.width) // 2, (CELL - img.height) // 2))
    return cell


def gold(sil):
    """Embossed gold from a silhouette (an RGBA image whose alpha is the shape)."""
    mask = sil.getchannel("A").point(lambda a: 255 if a > 90 else 0)
    w, h = mask.size
    # vertical gradient: light at the top, deep gold at the bottom
    grad = Image.new("RGBA", (w, h))
    px = grad.load()
    for y in range(h):
        t = y / max(1, h - 1)
        r = round(252 - 60 * t)
        g = round(226 - 76 * t)
        b = round(150 - 92 * t)
        for x in range(w):
            px[x, y] = (r, g, b, 255)
    # inner detail: the emoji's own light and dark, faintly, so features still read
    lum = sil.convert("L").point(lambda v: v)
    detail = ImageChops.multiply(grad.convert("RGB"), Image.merge("RGB", [lum.point(lambda v: 150 + v * 105 // 255)] * 3))
    body = Image.merge("RGBA", (*detail.split(), mask))
    # bevel: light from the top left, shade to the bottom right
    soft = mask.filter(ImageFilter.GaussianBlur(2.2))
    light = ImageChops.subtract(soft, ImageChops.offset(soft, 2, 2))
    shade = ImageChops.subtract(soft, ImageChops.offset(soft, -2, -2))
    body_rgb = body.convert("RGB")
    body_rgb = ImageChops.add(body_rgb, Image.merge("RGB", [light.point(lambda v: v * 3 // 4)] * 3))
    body_rgb = ImageChops.subtract(body_rgb, Image.merge("RGB", [shade.point(lambda v: v // 2)] * 3))
    body = Image.merge("RGBA", (*body_rgb.split(), mask))
    # dark brown rim around the shape
    rim_mask = mask.filter(ImageFilter.MaxFilter(5))
    rim = Image.new("RGBA", (w, h), (72, 44, 18, 255))
    rim.putalpha(rim_mask)
    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    out.alpha_composite(rim)
    out.alpha_composite(body)
    return out


def glow(img, color):
    w, h = img.size
    pad = 14
    base = Image.new("RGBA", (w + pad * 2, h + pad * 2), (0, 0, 0, 0))
    halo = Image.new("RGBA", base.size, color + (0,))
    alpha = Image.new("L", base.size, 0)
    alpha.paste(img.getchannel("A"), (pad, pad))
    halo.putalpha(alpha.filter(ImageFilter.GaussianBlur(7)).point(lambda a: min(255, a * 3 // 2)))
    base.alpha_composite(halo)
    base.alpha_composite(img, (pad, pad))
    return base


def free_cells(manifest, atlas_name):
    used = set()
    for entry in manifest.values():
        if entry["atlas"] != atlas_name:
            continue
        x, y, w, h = entry["rect"]
        for cx in range(x // CELL, (x + w - 1) // CELL + 1):
            for cy in range(y // CELL, (y + h - 1) // CELL + 1):
                used.add((cx, cy))
    return [(cx, cy) for cy in range(8) for cx in range(8) if (cx, cy) not in used]


def main():
    font_path = sys.argv[1] if len(sys.argv) > 1 else "/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf"
    font = ImageFont.truetype(font_path, 109)
    manifest = json.load(open(MANIFEST))
    atlas = Image.open(ATLAS).convert("RGBA")
    todo = [k for k in list(EMBLEMS) + list(CAPTURES) if k not in manifest]
    cells = free_cells(manifest, "icons2")
    assert len(cells) >= len(todo), "not enough free cells"
    for key, (cx, cy) in zip(todo, cells):
        if key in EMBLEMS:
            picture = centred(fit(gold(fit(glyph(font, EMBLEMS[key]), 104)), 112))
        else:
            text, color = CAPTURES[key]
            picture = centred(fit(glow(fit(glyph(font, text), 92), color), 122))
        atlas.paste(Image.new("RGBA", (CELL, CELL), (0, 0, 0, 0)), (cx * CELL, cy * CELL))
        atlas.alpha_composite(picture, (cx * CELL, cy * CELL))
        manifest[key] = {"atlas": "icons2", "rect": [cx * CELL, cy * CELL, CELL, CELL]}
        print(key, cx, cy)
    atlas.save(ATLAS, optimize=True)
    json.dump(manifest, open(MANIFEST, "w"), indent=1, sort_keys=True)
    open(MANIFEST, "a").write("\n")


if __name__ == "__main__":
    main()
