"""Pack the cut pieces into 1024x1024 atlases for Roblox (stage 8b).

Usage: python3 -I scripts/art/pack.py CUT_DIR SHEETS_DIR OUT_DIR

Writes:
  atlas_big.png     generals, units, shop items, modes (204 px cells)
  atlas_icons1.png  small icons (128 px cells)
  atlas_icons2.png  more small icons
  atlas_ui.png      9-slice interface pieces at near native size
  bg_menu.png, bg_loading.png  1024 wide backgrounds
  store/game_icon.png (512), store/thumb_N.png (1920x1080) for the Creator Dashboard
  manifest.json     key -> atlas, rect and slice insets
"""

import json
import os
import sys

from PIL import Image

SIZE = 1024
PAD = 4

BIG = ("general_", "unit_", "pack_", "shop_", "mode_")

# Slice insets (left, top, right, bottom) in native pixels of each piece; pieces
# without an entry are drawn whole (ScaleType Fit).
SLICE = {
    "ui_window": (40, 40, 40, 40),
    "ui_card": (34, 34, 34, 34),
    "ui_tooltip": (26, 26, 26, 26),
    "ui_ribbon": (92, 30, 92, 30),
    "ui_plate": (30, 20, 30, 20),
    "ui_divider": (24, 0, 24, 0),
    "ui_btn_gold": (36, 36, 36, 36),
    "ui_btn_steel": (36, 36, 36, 36),
    "ui_btn_green": (36, 36, 36, 36),
    "ui_btn_red": (36, 36, 36, 36),
    "ui_btn_off": (36, 36, 36, 36),
    "ui_square": (40, 40, 40, 40),
    "ui_tab_on": (60, 60, 60, 12),
    "ui_tab_off": (60, 60, 60, 12),
    "ui_bar_frame": (45, 40, 45, 40),
    "ui_bar_fill": (17, 12, 17, 12),
    "ui_pill": (48, 44, 48, 44),
    "ui_slider": (12, 8, 12, 8),
    "ui_check_box": (44, 44, 44, 44),
}


def fit(image, cell):
    """Image scaled to fit a cell with padding, centered on a transparent square."""
    inner = cell - 2 * PAD
    scale = min(inner / image.width, inner / image.height)
    w, h = max(1, round(image.width * scale)), max(1, round(image.height * scale))
    small = image.resize((w, h), Image.LANCZOS)
    out = Image.new("RGBA", (cell, cell), (0, 0, 0, 0))
    out.paste(small, ((cell - w) // 2, (cell - h) // 2))
    return out


def grid_atlas(name, keys, pieces, cell, manifest):
    per_row = SIZE // cell
    atlas = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    for i, key in enumerate(keys):
        x, y = (i % per_row) * cell, (i // per_row) * cell
        atlas.paste(fit(pieces[key], cell), (x, y))
        manifest[key] = {"atlas": name, "rect": [x, y, cell, cell]}
    return atlas


def shelf_atlas(name, keys, pieces, manifest):
    for scale in (1.0, 0.9, 0.8, 0.7, 0.6):
        atlas = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
        entries = {}
        x = y = shelf = 0
        ok = True
        order = sorted(keys, key=lambda k: -pieces[k].height)
        for key in order:
            image = pieces[key]
            w, h = round(image.width * scale), round(image.height * scale)
            if x + w + PAD > SIZE:
                x, y, shelf = 0, y + shelf + PAD, 0
            if y + h + PAD > SIZE:
                ok = False
                break
            atlas.paste(image.resize((w, h), Image.LANCZOS), (x + PAD, y + PAD))
            entry = {"atlas": name, "rect": [x + PAD, y + PAD, w, h]}
            if key in SLICE:
                entry["slice"] = [round(v * scale) for v in SLICE[key]]
            entries[key] = entry
            x += w + PAD
            shelf = max(shelf, h + PAD)
        if ok:
            manifest.update(entries)
            print(name, "scale", scale)
            return atlas
    raise SystemExit("UI pieces do not fit")


def main():
    cut_dir, sheets_dir, out_dir = sys.argv[1], sys.argv[2], sys.argv[3]
    os.makedirs(os.path.join(out_dir, "store"), exist_ok=True)
    pieces = {}
    for file in sorted(os.listdir(cut_dir)):
        if file.endswith(".png"):
            pieces[file[:-4]] = Image.open(os.path.join(cut_dir, file)).convert("RGBA")
    ui = [k for k in pieces if k.startswith("ui_")]
    big = [k for k in pieces if k.startswith(BIG)]
    small = sorted(k for k in pieces if k not in ui and k not in big)
    manifest = {}
    grid_atlas("big", sorted(big), pieces, 204, manifest).save(os.path.join(out_dir, "atlas_big.png"))
    per = (SIZE // 128) ** 2
    grid_atlas("icons1", small[:per], pieces, 128, manifest).save(os.path.join(out_dir, "atlas_icons1.png"))
    grid_atlas("icons2", small[per:], pieces, 128, manifest).save(os.path.join(out_dir, "atlas_icons2.png"))
    shelf_atlas("ui", ui, pieces, manifest).save(os.path.join(out_dir, "atlas_ui.png"))

    for name in ("bg_menu", "bg_loading"):
        image = Image.open(os.path.join(sheets_dir, name + ".png")).convert("RGB")
        h = round(image.height * SIZE / image.width)
        image.resize((SIZE, h), Image.LANCZOS).save(os.path.join(out_dir, name + ".png"))

    icon = Image.open(os.path.join(sheets_dir, "game_icon.png")).convert("RGB")
    icon.resize((512, 512), Image.LANCZOS).save(os.path.join(out_dir, "store", "game_icon.png"))
    for n in (1, 2, 3):
        image = Image.open(os.path.join(sheets_dir, f"thumb_{n}.png")).convert("RGB")
        h = image.width * 9 // 16
        top = (image.height - h) // 2
        image = image.crop((0, top, image.width, top + h)).resize((1920, 1080), Image.LANCZOS)
        image.save(os.path.join(out_dir, "store", f"thumb_{n}.png"))

    with open(os.path.join(out_dir, "manifest.json"), "w") as f:
        json.dump(manifest, f, indent=1, sort_keys=True)
    print(len(manifest), "pieces;", len(big), "big,", len(small), "small,", len(ui), "ui")


if __name__ == "__main__":
    main()
