"""Cut the interface kit out of the UI concept screens (stage 8f).

Usage: python3 -I scripts/art/kit.py CONCEPT_DIR OUT_DIR

CONCEPT_DIR holds the twelve concept screens ("01 - ....png" ... "12 - ....png", 1672x941).
Each piece is found inside a rough box with GrabCut (the element against the painted scene),
then rebuilt as a small 9-slice: the four corners come from the element, the edges and the
middle from clean strips of the same element (no text, no icon), so the game can stretch it
to any size and write its own text on top. Pieces marked whole are kept as they are.

Writes OUT_DIR/<key>.png for every piece and OUT_DIR/kit.json (key -> slice insets).
`pack_kit` in this file then builds art/atlas/atlas_kit.png and merges the manifest.
"""

import json
import os
import sys

import cv2
import numpy as np
from PIL import Image

# key: (screen, rough box, spec). Coordinates in the spec are relative to the element's own
# bounds; a value below 1 is a fraction of its width or height.
#   c / cl, cr: corner widths (left, right); t, b: corner heights
#   xt: x of the strip the top and bottom edges come from; yl: y of the side strips
#   xc, yc: the middle patch; m, n: strip sizes
#   mirror: "left" builds the left side from the mirrored right one (an icon sits on the left),
#           "right" the other way
#   whole: kept as it is; ring: a round frame whose middle is cut out
PIECES = {
    "kit_btn_wood": ("01", (12, 188, 322, 298), dict(c=30, t=30, b=30, xt=250, yl=0.5, xc=250, mirror="left")),
    "kit_btn_gold": ("01", (522, 692, 1150, 812), dict(c=62, t=40, b=40, xt=64, yl=0.5, xc=64, m=14, mirror="right")),
    "kit_tab_on": ("10", (28, 130, 580, 236), dict(c=50, t=34, b=34, xt=440, yl=0.5, xc=440)),
    "kit_tab_off": ("10", (568, 130, 1100, 236), dict(c=50, t=32, b=32, xt=400, yl=0.5, xc=400)),
    "kit_plaque": ("07", (128, 4, 792, 126), dict(c=60, t=40, b=40, xt=78, yl=0.5, xc=78)),
    "kit_btn_orange": ("10", (1098, 806, 1636, 912), dict(c=50, t=36, b=36, xt=0.88, yl=0.5, xc=0.88)),
    "kit_btn_light": ("10", (50, 812, 570, 908), dict(c=44, t=30, b=30, xt=440, yl=0.5, xc=440, m=8)),
    "kit_btn_brown": ("12", (355, 800, 750, 905), dict(c=44, t=34, b=34, xt=314, yl=0.5, xc=314)),
    "kit_select": ("10", (600, 298, 1008, 384), dict(c=72, t=26, b=26, xt=300, yl=0.5, xc=300, m=12)),
    "kit_parch": ("10", (14, 226, 1066, 808), dict(c=62, t=66, b=66, xt=400, yl=245, xc=400, yc=245)),
    "kit_wood": ("10", (14, 790, 1660, 930), dict(c=24, t=26, b=26, xt=800, yl=0.5, xc=800)),
    "kit_frame": ("09", (230, 0, 1440, 930), dict(c=172, t=200, b=132, xt=994, yl=330, xc=588, yc=722, m=8, sky=150)),
    "kit_card": ("07", (1110, 140, 1362, 432), dict(c=26, t=26, b=26, xt=0.86, yl=0.5, xc=0.86, yc=0.55, m=10)),
    "kit_slot": ("03", (1046, 220, 1212, 432), dict(c=20, t=30, b=30, xt=0.5, yl=0.16, xc=0.5, yc=0.16, m=10, n=10)),
    "kit_rar_common": ("02", (78, 838, 372, 915), dict(c=30, t=26, b=26, xt=32, yl=0.5, xc=32, m=12)),
    "kit_rar_rare": ("02", (383, 838, 656, 915), dict(c=30, t=26, b=26, xt=32, yl=0.5, xc=32, m=12)),
    "kit_rar_epic": ("02", (668, 838, 962, 915), dict(c=30, t=26, b=26, xt=32, yl=0.5, xc=32, m=12)),
    "kit_rar_legendary": ("02", (975, 838, 1288, 915), dict(c=30, t=26, b=26, xt=32, yl=0.5, xc=32, m=12)),
    "kit_rar_mythic": ("02", (1297, 838, 1622, 915), dict(c=30, t=26, b=26, xt=32, yl=0.5, xc=32, m=12)),
    "kit_score_blue": ("12", (460, 195, 822, 285), dict(c=44, t=30, b=30, xt=46, yl=0.5, xc=46, m=12, mirror="right")),
    "kit_score_orange": ("12", (845, 195, 1210, 285), dict(c=48, t=32, b=32, xt=178, yl=0.5, xc=178)),
    "kit_ribbon": ("12", (500, 50, 1175, 200), dict(c=136, t=58, b=50, xt=504, yl=0.62, xc=504, yc=0.62, m=4)),
    "kit_header": ("12", (365, 348, 772, 410), dict(c=52, t=24, b=24, xt=339, yl=0.5, xc=339, m=6)),
    "kit_row": ("12", (1028, 415, 1542, 527), dict(c=30, t=30, b=30, xt=420, yl=0.5, xc=420, mirror="left")),
    "kit_bar_fill": ("07", (348, 332, 796, 396), dict(c=24, t=20, b=20, xt=45, yl=0.5, xc=45, m=12, mirror="right")),
    "kit_bar_track": ("07", (348, 332, 796, 396), dict(c=24, t=20, b=20, xt=-50, yl=0.5, xc=-50, m=12, mirror="left")),
    "kit_back": ("10", (18, 6, 148, 128), dict(whole=True)),
    "kit_gear": ("01", (1565, 22, 1660, 110), dict(whole=True)),
    "kit_plus": ("01", (1372, 38, 1438, 98), dict(whole=True)),
    "kit_toggle_on": ("10", (640, 418, 830, 500), dict(whole=True)),
    "kit_toggle_off": ("10", (640, 532, 830, 615), dict(whole=True)),
    "kit_ring": ("09", (1086, 470, 1314, 700), dict(ring=0.87)),
}


def screen(concept_dir, number):
    for file in os.listdir(concept_dir):
        if file.startswith(number + " ") and file.endswith(".png"):
            return os.path.join(concept_dir, file)
    raise SystemExit(f"no concept screen {number}")


def segment(path, box):
    """The element inside `box` as RGBA cropped to its bounds (GrabCut, largest part, holes filled)."""
    rgb = np.asarray(Image.open(path).convert("RGB"))
    bgr = cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR)
    x0, y0, x1, y1 = box
    mask = np.zeros(bgr.shape[:2], np.uint8)
    bgd, fgd = np.zeros((1, 65), np.float64), np.zeros((1, 65), np.float64)
    cv2.grabCut(bgr, mask, (x0, y0, x1 - x0, y1 - y0), bgd, fgd, 6, cv2.GC_INIT_WITH_RECT)
    m = np.where((mask == 1) | (mask == 3), 255, 0).astype(np.uint8)
    n, lab, stats, _ = cv2.connectedComponentsWithStats(m)
    if n > 1:
        m = np.where(lab == 1 + np.argmax(stats[1:, cv2.CC_STAT_AREA]), 255, 0).astype(np.uint8)
    contours, _ = cv2.findContours(m, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)
    filled = np.zeros_like(m)
    cv2.drawContours(filled, contours, -1, 255, -1)
    filled = cv2.morphologyEx(filled, cv2.MORPH_OPEN, np.ones((5, 5), np.uint8))
    ys, xs = np.where(filled > 0)
    bx0, by0, bx1, by1 = xs.min(), ys.min(), xs.max() + 1, ys.max() + 1
    soft = cv2.GaussianBlur(filled, (3, 3), 0)
    rgba = np.dstack([rgb, soft])[by0:by1, bx0:bx1]
    return rgba


def rel(v, size):
    if v < 0:
        return int(size + v)
    return int(v * size) if v < 1 else int(v)


def compose(e, spec):
    h, w = e.shape[:2]
    if spec.get("mirror") == "left":
        e = np.concatenate([e[:, w // 2 :][:, ::-1], e[:, w // 2 :]], axis=1)
    elif spec.get("mirror") == "right":
        e = np.concatenate([e[:, : w - w // 2], e[:, : w - w // 2][:, ::-1]], axis=1)
    h, w = e.shape[:2]
    cl = cr = spec["c"]
    t, b = spec["t"], spec["b"]
    m, n = spec.get("m", 16), spec.get("n", 16)
    xt = rel(spec["xt"], w)
    yl = rel(spec["yl"], h) - n // 2
    xc = rel(spec["xc"], w)
    yc = rel(spec.get("yc", spec["yl"]), h) - n // 2
    # keep the strips between the corners (the spec is picked on the screen by eye)
    fixed = (min(max(xt, cl), w - cr - m), min(max(xc, cl), w - cr - m))
    fixed += (min(max(yl, t), h - b - n), min(max(yc, t), h - b - n))
    if fixed != (xt, xc, yl, yc):
        print("  strips moved inside the corners:", (xt, xc, yl, yc), "->", fixed)
    xt, xc, yl, yc = fixed
    top = np.concatenate([e[:t, :cl], e[:t, xt : xt + m], e[:t, w - cr :]], axis=1)
    mid = np.concatenate([e[yl : yl + n, :cl], e[yc : yc + n, xc : xc + m], e[yl : yl + n, w - cr :]], axis=1)
    bot = np.concatenate([e[h - b :, :cl], e[h - b :, xt : xt + m], e[h - b :, w - cr :]], axis=1)
    return np.concatenate([top, mid, bot], axis=0), (cl, t, cr, b)


def ring(e, inner):
    h, w = e.shape[:2]
    yy, xx = np.mgrid[0:h, 0:w]
    r = min(w, h) / 2
    d = np.sqrt((xx - w / 2 + 0.5) ** 2 + (yy - h / 2 + 0.5) ** 2)
    out = e.copy()
    edge = np.clip((r * inner - d) / 1.5, 0, 1)  # 1 inside the hole
    out[..., 3] = (out[..., 3] * (1 - edge)).astype(np.uint8)
    # round outside as well (the background around the ring)
    outside = np.clip((d - r + 1) / 1.5, 0, 1)
    out[..., 3] = (out[..., 3] * (1 - outside)).astype(np.uint8)
    return out


def bleed(piece):
    """Colours under transparent pixels taken from the nearest solid ones: no sky-coloured halo
    when Roblox filters the picture."""
    a = piece[..., 3:4].astype(np.float32) / 255
    rgb = piece[..., :3].astype(np.float32)
    acc, weight = rgb * a, a.copy()
    for k in (5, 15, 45):
        acc = acc + cv2.GaussianBlur(rgb * a, (k, k), 0)
        weight = weight + cv2.GaussianBlur(a[..., 0], (k, k), 0)[..., None]
    filled = acc / np.maximum(weight, 1e-4)
    out = piece.copy()
    clear = piece[..., 3] < 8
    out[clear, :3] = np.clip(filled[clear], 0, 255).astype(np.uint8)
    return out


def drop_specks(piece):
    """Clears loose bits of background (a twig, a cloud edge) around the element."""
    solid = (piece[..., 3] > 20).astype(np.uint8)
    n, lab, stats, _ = cv2.connectedComponentsWithStats(solid)
    if n <= 2:
        return piece
    biggest = stats[1:, cv2.CC_STAT_AREA].max()
    out = piece.copy()
    for k in range(1, n):
        if stats[k, cv2.CC_STAT_AREA] < biggest * 0.02:
            out[lab == k, 3] = 0
    return out


def cut(concept_dir, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    slices = {}
    for key, (number, box, spec) in PIECES.items():
        e = segment(screen(concept_dir, number), box)
        if "sky" in spec:
            # the painted sky above the frame's lower corners came out as part of the element
            top = e[: spec["sky"]].astype(int)
            sky = (top[..., 2] > top[..., 0] + 25) & (top[..., 2] > 140)
            e[: spec["sky"]][sky, 3] = 0
        if spec.get("whole"):
            piece = e
        elif "ring" in spec:
            piece = ring(e, spec["ring"])
        else:
            piece, insets = compose(e, spec)
            slices[key] = list(insets)
        piece = bleed(drop_specks(piece))
        Image.fromarray(piece).save(os.path.join(out_dir, key + ".png"))
        print(key, piece.shape[1], "x", piece.shape[0])
    json.dump(slices, open(os.path.join(out_dir, "kit.json"), "w"), indent=1, sort_keys=True)


def pack_kit(kit_dir, atlas_dir):
    """Shelf-pack the kit pieces into atlas_kit.png and merge them into manifest.json."""
    size, pad = 1024, 4
    slices = json.load(open(os.path.join(kit_dir, "kit.json")))
    pieces = {
        f[:-4]: Image.open(os.path.join(kit_dir, f)).convert("RGBA") for f in sorted(os.listdir(kit_dir)) if f.endswith(".png")
    }
    atlas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    entries = {}
    x = y = shelf = 0
    for key in sorted(pieces, key=lambda k: (-pieces[k].height, k)):
        image = pieces[key]
        w, h = image.size
        if x + w + pad > size:
            x, y, shelf = 0, y + shelf + pad, 0
        if y + h + pad > size:
            raise SystemExit("kit pieces do not fit in 1024x1024")
        atlas.paste(image, (x + pad, y + pad))
        entry = {"atlas": "kit", "rect": [x + pad, y + pad, w, h]}
        if key in slices:
            entry["slice"] = slices[key]
        entries[key] = entry
        x += w + pad
        shelf = max(shelf, h + pad)
    atlas.save(os.path.join(atlas_dir, "atlas_kit.png"))
    path = os.path.join(atlas_dir, "manifest.json")
    manifest = {k: v for k, v in json.load(open(path)).items() if v.get("atlas") != "kit"}
    manifest.update(entries)
    json.dump(manifest, open(path, "w"), indent=1, sort_keys=True)
    print("kit atlas:", len(entries), "pieces, used height", y + shelf)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--pack":
        pack_kit(sys.argv[2], os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "art", "atlas"))
    else:
        cut(sys.argv[1], sys.argv[2])
