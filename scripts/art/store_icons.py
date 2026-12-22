import sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageEnhance

ROOT = "/home/user/ConquestWar/art"
OUT = sys.argv[1]
N = 1024  # icon size; Roblox scales to 512
BLACK = "/usr/share/fonts/opentype/inter/InterDisplay-Black.otf"
logo = Image.open(f"{ROOT}/logo/logo.png").convert("RGBA")


def art(name):
    return Image.open(f"{ROOT}/factions/army_{name}.jpg").convert("RGB")


def crop(im, cx, cy, w):
    """Square crop of width w (fraction of image height) centred at cx, cy (fractions)."""
    W, H = im.size
    s = int(H * w)
    x = int(W * cx - s / 2)
    y = int(H * cy - s / 2)
    x = max(0, min(W - s, x))
    y = max(0, min(H - s, y))
    return im.crop((x, y, x + s, y + s)).resize((N, N), Image.LANCZOS)


def punch(im, sat=1.25, con=1.12):
    im = ImageEnhance.Color(im).enhance(sat)
    return ImageEnhance.Contrast(im).enhance(con)


def vignette(im, strength=0.55, bottom=0.6):
    mask = Image.new("L", (N, N), 0)
    d = ImageDraw.Draw(mask)
    d.ellipse((-N * 0.25, -N * 0.25, N * 1.25, N * 1.25), fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(N * 0.12))
    dark = Image.new("RGB", (N, N), (8, 6, 14))
    out = Image.composite(im, Image.blend(im, dark, strength), mask)
    # bottom gradient for the logo
    grad = Image.new("L", (1, N))
    for y in range(N):
        t = max(0.0, (y / N - (1 - bottom * 0.55)) / (bottom * 0.55))
        grad.putpixel((0, y), int(255 * min(1, t) * 0.85))
    grad = grad.resize((N, N))
    return Image.composite(dark, out, grad)


def put_logo(im, width=0.86, y=0.97):
    lg = logo.resize((int(N * width), int(N * width * logo.height / logo.width)), Image.LANCZOS)
    shadow = Image.new("RGBA", lg.size, (0, 0, 0, 0))
    shadow.putalpha(lg.getchannel("A").point(lambda a: int(a * 0.8)))
    shadow = shadow.filter(ImageFilter.GaussianBlur(14))
    x = (N - lg.width) // 2
    top = int(N * y - lg.height)
    base = im.convert("RGBA")
    base.alpha_composite(shadow, (x, top + 10))
    base.alpha_composite(lg, (x, top))
    return base.convert("RGB")


def tag(im, text, fill=(255, 210, 74), bg=(150, 24, 24), y=0.05, size=78, x=None):
    d = ImageDraw.Draw(im)
    f = ImageFont.truetype(BLACK, size)
    l, t, r, b = d.textbbox((0, 0), text, font=f)
    w, h = r - l, b - t
    px, py = 34, 20
    x0 = (N - w) // 2 - px if x is None else x
    y0 = int(N * y)
    d.rounded_rectangle((x0, y0, x0 + w + px * 2, y0 + h + py * 2), radius=22, fill=bg, outline=(255, 226, 140), width=6)
    d.text((x0 + px - l, y0 + py - t), text, font=f, fill=fill)
    return im


def frame(im, color=(232, 184, 72)):
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, N - 1, N - 1), outline=color, width=14)
    return im


# A: the hero, close (the general with the raised sword, the present icon's look, bolder)
def v_general():
    im = punch(crop(art("classic"), 0.33, 0.52, 0.98))
    return frame(put_logo(vignette(im)))


# B: Viking vs Samurai, a diagonal split with VS
def v_versus():
    a = punch(crop(art("viking"), 0.17, 0.45, 0.95))
    b = punch(crop(art("samurai").transpose(Image.FLIP_LEFT_RIGHT), 0.83, 0.45, 0.95))
    mask = Image.new("L", (N, N), 0)
    ImageDraw.Draw(mask).polygon([(N * 0.62, 0), (N, 0), (N, N), (N * 0.38, N)], fill=255)
    im = Image.composite(b, a, mask)
    d = ImageDraw.Draw(im)
    d.line([(N * 0.62, 0), (N * 0.38, N)], fill=(255, 220, 110), width=16)
    f = ImageFont.truetype(BLACK, 190)
    l, t, r, bb = d.textbbox((0, 0), "VS", font=f)
    cx, cy = N / 2, N * 0.53
    for dx, dy in ((8, 10),):
        d.text((cx - (r - l) / 2 - l + dx, cy - (bb - t) / 2 - t + dy), "VS", font=f, fill=(0, 0, 0))
    d.text((cx - (r - l) / 2 - l, cy - (bb - t) / 2 - t), "VS", font=f, fill=(255, 214, 80), stroke_width=10, stroke_fill=(120, 20, 10))
    return frame(put_logo(vignette(im, 0.35)))


# C: four factions, a quad split around the logo: "pick your army"
def v_four():
    parts = [("classic", 0.30, 0.48), ("frost", 0.17, 0.42), ("sun", 0.17, 0.42), ("moon", 0.17, 0.45)]
    im = Image.new("RGB", (N, N))
    h = N // 2
    for i, (name, cx, cy) in enumerate(parts):
        tile = punch(crop(art(name), cx, cy, 0.9)).resize((h, h), Image.LANCZOS)
        im.paste(tile, ((i % 2) * h, (i // 2) * h))
    d = ImageDraw.Draw(im)
    d.line([(h, 0), (h, N)], fill=(232, 184, 72), width=12)
    d.line([(0, h), (N, h)], fill=(232, 184, 72), width=12)
    im = vignette(im, 0.3, 0.75)
    return frame(put_logo(im, 0.9, 0.99))


# D: winter: the frost king, a "WINTER EVENT" plaque
def v_winter():
    im = punch(crop(art("frost"), 0.17, 0.45, 0.95), 1.15)
    im = vignette(im, 0.45)
    im = put_logo(im)
    tag(im, "WINTER EVENT", fill=(255, 255, 255), bg=(28, 92, 170), y=0.04, size=100)
    return frame(im, (170, 220, 255))


# E: the sun paladin, "4 PLAYER BATTLES" (the mode as the hook)
def v_battle():
    im = punch(crop(art("sun"), 0.17, 0.43, 0.95))
    im = vignette(im, 0.45)
    im = put_logo(im)
    tag(im, "BUILD & CONQUER", y=0.04, size=92)
    return frame(im)


for name, fn in (("A_general", v_general), ("B_versus", v_versus), ("C_four", v_four), ("D_winter", v_winter), ("E_battle", v_battle)):
    img = fn()
    img.save(f"{OUT}/icon_{name}.png")
    img.resize((512, 512), Image.LANCZOS).save(f"{OUT}/icon_{name}_512.png")

# a comparison sheet, with each at the small size players see in a list (150 px)
names = ["A_general", "B_versus", "C_four", "D_winter", "E_battle"]
sheet = Image.new("RGB", (5 * 400 + 6 * 20, 400 + 150 + 60), (24, 26, 32))
for i, n in enumerate(names):
    im = Image.open(f"{OUT}/icon_{n}.png")
    sheet.paste(im.resize((400, 400), Image.LANCZOS), (20 + i * 420, 20))
    sheet.paste(im.resize((150, 150), Image.LANCZOS), (20 + i * 420 + 125, 440))
sheet.save(f"{OUT}/icons_compare.png")
