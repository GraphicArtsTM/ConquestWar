# Community announcement images (930x480 as Roblox shows them, rendered at 2x: 1860x960).
# python3 scripts/art/announcements.py <out dir> [ads]
# "ads": 1920x1080 ad images for Roblox Ads Manager instead.
import sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageEnhance

ROOT = "/home/user/ConquestWar/art"
OUT = sys.argv[1]
ADS = len(sys.argv) > 2 and sys.argv[2] == "ads"
W, H = (1920, 1080) if ADS else (1860, 960)
BLACK = "/usr/share/fonts/opentype/inter/InterDisplay-Black.otf"
BOLD = "/usr/share/fonts/opentype/inter/InterDisplay-ExtraBold.otf"
GOLD = (255, 212, 80)
logo = Image.open(f"{ROOT}/logo/logo.png").convert("RGBA")


def cover(path, fx=0.5, fy=0.5, zoom=1.0):
    """Fill W x H from an image, keeping its ratio; fx/fy: where the crop sits (0..1)."""
    im = Image.open(path).convert("RGB")
    s = max(W / im.width, H / im.height) * zoom
    im = im.resize((int(im.width * s + 0.5), int(im.height * s + 0.5)), Image.LANCZOS)
    x = int((im.width - W) * fx)
    y = int((im.height - H) * fy)
    im = im.crop((x, y, x + W, y + H))
    im = ImageEnhance.Color(im).enhance(1.15)
    return ImageEnhance.Contrast(im).enhance(1.06)


def shade(im, side="bottom", amount=0.88, reach=0.55):
    """A dark gradient for the text: from the bottom, the left or the right."""
    dark = Image.new("RGB", (W, H), (10, 8, 20))
    if side in ("left", "right"):
        g = Image.new("L", (W, 1))
        for x in range(W):
            t = x / W if side == "right" else 1 - x / W
            v = max(0.0, (t - (1 - reach)) / reach)
            g.putpixel((x, 0), int(255 * amount * min(1, v) ** 1.2))
        g = g.resize((W, H))
    else:
        g = Image.new("L", (1, H))
        for y in range(H):
            v = max(0.0, (y / H - (1 - reach)) / reach)
            g.putpixel((0, y), int(255 * amount * min(1, v) ** 1.1))
        g = g.resize((W, H))
    out = Image.composite(dark, im, g)
    # a soft vignette at the edges
    m = Image.new("L", (W, H), 0)
    ImageDraw.Draw(m).ellipse((-W * 0.2, -H * 0.35, W * 1.2, H * 1.35), fill=255)
    m = m.filter(ImageFilter.GaussianBlur(120))
    return Image.composite(out, Image.blend(out, dark, 0.45), m)


def text_size(font, s):
    b = font.getbbox(s)
    return b[2] - b[0], b[3] - b[1], b[1]


def headline(im, s, cx, y, size, fill=GOLD, anchor="center", max_w=None):
    font = ImageFont.truetype(BLACK, size)
    while max_w and text_size(font, s)[0] > max_w and size > 40:
        size -= 4
        font = ImageFont.truetype(BLACK, size)
    tw, th, top = text_size(font, s)
    x = cx - tw / 2 if anchor == "center" else cx
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    stroke = max(6, size // 12)
    # shadow
    d.text((x + 6, y - top + 10), s, font=font, fill=(0, 0, 0, 170), stroke_width=stroke, stroke_fill=(0, 0, 0, 170))
    layer = layer.filter(ImageFilter.GaussianBlur(8))
    d = ImageDraw.Draw(layer)
    d.text((x, y - top), s, font=font, fill=fill, stroke_width=stroke, stroke_fill=(40, 18, 6))
    # a light top half for a metal look
    im.alpha_composite(layer)
    return y + th


def ribbon(im, s, cx, y, size=50, bg=(176, 30, 30), fg=(255, 255, 255), anchor="center"):
    font = ImageFont.truetype(BOLD, size)
    tw, th, top = text_size(font, s)
    padx, pady = int(size * 0.75), int(size * 0.38)
    w, h = tw + padx * 2, th + pady * 2
    x = cx - w / 2 if anchor == "center" else cx
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    d.rounded_rectangle((x + 4, y + 8, x + w + 4, y + h + 8), radius=h // 2, fill=(0, 0, 0, 140))
    layer = layer.filter(ImageFilter.GaussianBlur(6))
    d = ImageDraw.Draw(layer)
    d.rounded_rectangle((x, y, x + w, y + h), radius=h // 2, fill=bg + (255,), outline=GOLD + (255,), width=5)
    d.text((x + padx, y + pady - top), s, font=font, fill=fg)
    im.alpha_composite(layer)
    return y + h


def put_logo(im, width, x, y):
    lg = logo.resize((int(width), int(width * logo.height / logo.width)), Image.LANCZOS)
    sh = Image.new("RGBA", lg.size, (0, 0, 0, 0))
    sh.putalpha(lg.getchannel("A").point(lambda a: int(a * 0.75)))
    sh = sh.filter(ImageFilter.GaussianBlur(10))
    im.alpha_composite(sh, (int(x), int(y) + 8))
    im.alpha_composite(lg, (int(x), int(y)))


def save(im, name):
    rgb = im.convert("RGB")
    rgb.save(f"{OUT}/{name}.png", optimize=True)
    return rgb


def bottom_card(bg, title, sub, logo_w=520, title_size=120, color=GOLD, ribbon_bg=(176, 30, 30)):
    im = shade(bg).convert("RGBA")
    put_logo(im, logo_w, (W - logo_w) / 2, 40)
    y = headline(im, title, W / 2, H - 330, title_size, fill=color, max_w=W - 160)
    ribbon(im, sub, W / 2, y + 40, bg=ribbon_bg)
    return im


def side_card(bg, side, title_lines, sub, extra=None, title_size=112, color=GOLD, ribbon_bg=(176, 30, 30)):
    im = shade(bg, side=side, amount=0.9, reach=0.62).convert("RGBA")
    col_w = W * 0.5
    cx = W - col_w / 2 - 50 if side == "right" else col_w / 2 + 50
    lw = 460
    put_logo(im, lw, cx - lw / 2, 70)
    y = 70 + lw * logo.height / logo.width + 40
    for line in title_lines:
        y = headline(im, line, cx, y, title_size, fill=color, max_w=col_w - 40) + 22
    y = ribbon(im, sub, cx, y + 26, bg=ribbon_bg)
    if extra:
        ribbon(im, extra, cx, y + 22, size=40, bg=(28, 30, 60))
    return im


shots = []
if ADS:
    im = bottom_card(cover(f"{ROOT}/store/thumb_2.jpg", fy=0.35), "LEAD YOUR ARMY!", "PLAY FREE NOW")
    shots.append(save(im, "ad_1_army"))
    im = side_card(cover(f"{ROOT}/store/thumb_3.jpg", fx=0.0), "right", ["BUILD.", "CONQUER."], "REAL-TIME STRATEGY",
                   extra="DUELS  ·  2 VS 2  ·  4-PLAYER BATTLES")
    shots.append(save(im, "ad_2_build"))
    im = bottom_card(cover(f"{ROOT}/store/thumb_1.jpg", fy=0.3), "CAPTURE THE BEACONS!", "WIN THE WAR", title_size=110)
    shots.append(save(im, "ad_3_beacons"))
    im = side_card(cover(f"{ROOT}/factions/army_samurai.jpg", fx=0.0), "right", ["CHOOSE YOUR", "FACTION"], "14 ARMIES TO COLLECT",
                   title_size=100)
    shots.append(save(im, "ad_4_factions"))
    sw, sh = W // 3, H // 3
    sheet = Image.new("RGB", (sw * 2 + 30, (sh + 10) * 2 + 10), (30, 30, 36))
    for i, s in enumerate(shots):
        sheet.paste(s.resize((sw, sh), Image.LANCZOS), (10 + (i % 2) * (sw + 10), 10 + (i // 2) * (sh + 10)))
    sheet.save(f"{OUT}/ads_all.jpg", quality=88)
    sys.exit(0)
# 1. Coming soon
im = side_card(cover(f"{ROOT}/atlas/bg_menu.png", fx=0.0), "right", ["COMING", "SOON"], "OPENS IN 2 DAYS",
               extra="JOIN: 50 EMBERS + A SPECIAL EMBLEM")
shots.append(save(im, "01_coming_soon"))
# 2. Release day
im = bottom_card(cover(f"{ROOT}/store/thumb_2.jpg", fy=0.35), "THE WAR BEGINS!", "PLAY NOW")
shots.append(save(im, "02_release"))
# 3. Bring a friend
im = side_card(cover(f"{ROOT}/store/thumb_3.jpg", fx=0.0), "right", ["BRING A", "FRIEND"], "A ROYAL KEY FOR YOU BOTH",
               extra="WHEN YOUR FRIEND REACHES LEVEL 5")
shots.append(save(im, "03_bring_a_friend"))
# 4. New Year
im = side_card(cover(f"{ROOT}/factions/army_frost.jpg", fx=0.0), "right", ["HAPPY", "NEW YEAR!"], "GIFT: 31 DEC - 2 JAN",
               color=(225, 242, 255), ribbon_bg=(24, 92, 170))
shots.append(save(im, "04_new_year"))
# 5. Double XP weekend
im = side_card(cover(f"{ROOT}/factions/army_sun.jpg", fx=0.0), "right", ["DOUBLE XP", "WEEKEND"], "x2 XP  +  x2 BATTLE PASS XP")
shots.append(save(im, "05_double_xp"))
# 6. Thank you
im = bottom_card(cover(f"{ROOT}/store/thumb_1.jpg", fy=0.3), "THANK YOU, COMMANDERS!", "ONE WEEK OF WAR", title_size=104)
shots.append(save(im, "06_thank_you"))
# 7. Last week of winter
im = side_card(cover(f"{ROOT}/factions/army_north.jpg", fx=0.0), "right", ["LAST WEEK", "OF WINTER"], "WINTER REWARDS END 1 MARCH",
               color=(225, 242, 255), ribbon_bg=(24, 92, 170))
shots.append(save(im, "07_winter_ends"))

# a contact sheet to compare
sw, sh = W // 3, H // 3
sheet = Image.new("RGB", (sw * 2 + 30, (sh + 10) * ((len(shots) + 1) // 2) + 10), (30, 30, 36))
for i, s in enumerate(shots):
    sheet.paste(s.resize((sw, sh), Image.LANCZOS), (10 + (i % 2) * (sw + 10), 10 + (i // 2) * (sh + 10)))
sheet.save(f"{OUT}/all.jpg", quality=88)
