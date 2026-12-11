"""Pack the ready-made interface assets (Four Banners UI Assets: 5 sheets + atlas_manifest.json,
stage 8g) into two 1024 atlases and merge them into art/atlas/manifest.json.

Each sheet sprite is scaled down, gets its 9-slice insets (measured on the full-size sheets) and
lands under the game's piece key; several keys may share one picture (aliases).

Usage: python3 -I scripts/art/assets.py ASSET_DIR [ATLAS_DIR]
"""

import json
import os
import sys

from PIL import Image

# key: (sprite, scale, insets at full size (left, top, right, bottom) or None, max side for icons)
B = (52, 50, 52, 50)  # bevelled buttons, title plaque, progress track
SPEC = {
    # buttons: normal / hover / pressed
    "kit_btn_wood": ("wood_normal", 0.45, B),
    "kit_btn_wood_hover": ("wood_hover", 0.45, B),
    "kit_btn_wood_pressed": ("wood_pressed", 0.45, B),
    "kit_tab_on": ("blue_normal", 0.45, B),
    "kit_tab_on_hover": ("blue_hover", 0.45, B),
    "kit_tab_on_pressed": ("blue_pressed", 0.45, B),
    "kit_btn_gold": ("gold_normal", 0.45, B),
    "kit_btn_gold_hover": ("gold_hover", 0.45, B),
    "kit_btn_gold_pressed": ("gold_pressed", 0.45, B),
    "kit_btn_light": ("parchment_normal", 0.45, B),
    "kit_btn_light_hover": ("parchment_hover", 0.45, B),
    "kit_btn_off": ("parchment_disabled", 0.45, B),
    # panels
    "kit_wood": ("wood_window", 0.42, (34, 34, 34, 34)),
    "kit_parch": ("parchment_window", 0.42, (80, 80, 80, 80)),
    "kit_panel_blue": ("blue_panel", 0.42, (76, 76, 76, 76)),
    "kit_card": ("dark_panel", 0.42, (76, 76, 76, 76)),
    "kit_header": ("wood_title", 0.45, B),
    "kit_caption": ("parchment_caption", 0.45, (52, 48, 52, 48)),
    # controls
    "kit_bar_track": ("progress_track", 0.42, B),
    "kit_bar_fill": ("progress_blue", 0.42, (44, 38, 44, 38)),
    "kit_bar_gold": ("progress_gold", 0.42, (44, 38, 44, 38)),
    "kit_bar_green": ("progress_green", 0.42, (44, 38, 44, 38)),
    "kit_bar_red": ("progress_red", 0.42, (44, 38, 44, 38)),
    "kit_bar_gray": ("progress_gray", 0.42, (44, 38, 44, 38)),
    "kit_toggle_on": ("toggle_on", 0.42, None),
    "kit_toggle_off": ("toggle_off", 0.42, None),
    "kit_knob": ("slider_knob", 0.42, None),
    "kit_input": ("input_field", 0.42, (52, 70, 52, 70)),
    "kit_scroll_track": ("scrollbar_track", 0.42, (34, 28, 34, 28)),
    "kit_scroll_thumb": ("scrollbar_thumb", 0.42, (40, 34, 40, 34)),
    # frames
    "kit_rar_common": ("rarity_common", 0.45, (50, 50, 50, 50)),
    "kit_rar_rare": ("rarity_rare", 0.45, (50, 50, 50, 50)),
    "kit_rar_epic": ("rarity_epic", 0.45, (50, 50, 50, 50)),
    "kit_rar_legendary": ("rarity_legendary", 0.45, (50, 50, 50, 50)),
    "kit_rar_mythic": ("rarity_mythic", 0.45, (50, 50, 50, 50)),
    "kit_ring": ("portrait_frame", 0.45, None),
    "kit_slot": ("square_button", 0.45, (52, 52, 52, 52)),
    "kit_ribbon_red": ("ribbon_red", 0.5, (70, 22, 70, 22)),
    # icons
    "kit_back": ("back", None, None, 112),
    "kit_close": ("close", None, None, 112),
    "kit_gear": ("settings", None, None, 112),
    "kit_plus": ("plus", None, None, 112),
    "icon_check": ("check", None, None, 112),
    "icon_lock": ("lock", None, None, 112),
    "icon_hourglass": ("hourglass", None, None, 112),
    "icon_refresh": ("refresh", None, None, 112),
    "icon_trophy": ("trophy", None, None, 112),
    "icon_swords": ("swords", None, None, 112),
    "icon_scroll": ("quest_scroll", None, None, 112),
    "icon_castle": ("castle", None, None, 112),
    "icon_shield": ("rank_shield", None, None, 112),
    "icon_banner": ("banner", None, None, 112),
    "icon_shop": ("shop", None, None, 112),
    "icon_crown": ("crown", None, None, 112),
    # resources
    "res_embers": ("ember_crystal", None, None, 112),
    "res_gold": ("coin", None, None, 112),
    "res_wood": ("wood_logs", None, None, 112),
    "res_stone": ("stones", None, None, 112),
    "icon_key": ("gold_key", None, None, 112),
    "icon_chest": ("reward_chest", None, None, 112),
    "icon_star": ("experience_star", None, None, 112),
    "icon_dot": ("notification_dot", None, None, 64),
}
# keys that show the same picture as another key
ALIASES = {
    "kit_tab_off": "kit_btn_wood_pressed",
    "kit_tab_off_hover": "kit_btn_wood_hover",
    "kit_plaque": "kit_header",
    "kit_frame": "kit_parch",
}
SIZE, PAD = 1024, 3


def load(asset_dir):
    manifest = json.load(open(os.path.join(asset_dir, "atlas_manifest.json")))
    sprites = {}
    for sheet in manifest["atlases"]:
        image = Image.open(os.path.join(asset_dir, sheet["file"])).convert("RGBA")
        for name, r in sheet["sprites"].items():
            sprites[name] = image.crop((r["x"], r["y"], r["x"] + r["width"], r["y"] + r["height"]))
    return sprites


def prepare(sprites):
    pieces = {}
    for key, spec in SPEC.items():
        image = sprites[spec[0]]
        scale, insets = spec[1], spec[2]
        if scale is None:  # an icon: fit into the max side, keep proportions
            side = spec[3]
            scale = side / max(image.size)
        w, h = max(1, round(image.width * scale)), max(1, round(image.height * scale))
        small = image.resize((w, h), Image.LANCZOS)
        slice_ = None
        if insets:
            slice_ = [max(2, round(v * scale)) for v in insets]
            assert slice_[0] + slice_[2] < w and slice_[1] + slice_[3] <= h, (key, slice_, w, h)
        pieces[key] = (small, slice_)
    return pieces


def pack(pieces):
    """Shelf-pack into as many 1024 atlases as needed: assets1, assets2, ..."""
    atlases, entries = [], {}
    order = sorted(pieces, key=lambda k: (-pieces[k][0].height, k))
    remaining = list(order)
    while remaining:
        atlas = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
        name = f"assets{len(atlases) + 1}"
        x = y = shelf = 0
        left = []
        for key in remaining:
            image, slice_ = pieces[key]
            w, h = image.size
            if x + w + PAD > SIZE:
                x, y, shelf = 0, y + shelf + PAD, 0
            if y + h + PAD > SIZE:
                left.append(key)
                continue
            atlas.paste(image, (x + PAD, y + PAD))
            entry = {"atlas": name, "rect": [x + PAD, y + PAD, w, h]}
            if slice_:
                entry["slice"] = slice_
            entries[key] = entry
            x += w + PAD
            shelf = max(shelf, h + PAD)
        atlases.append((name, atlas, y + shelf))
        if len(left) == len(remaining):
            raise SystemExit("a piece is larger than an atlas")
        remaining = left
    for alias, key in ALIASES.items():
        entries[alias] = dict(entries[key])
    return atlases, entries


def main():
    asset_dir = sys.argv[1]
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    atlas_dir = sys.argv[2] if len(sys.argv) > 2 else os.path.join(root, "art", "atlas")
    atlases, entries = pack(prepare(load(asset_dir)))
    for name, image, used in atlases:
        image.save(os.path.join(atlas_dir, f"atlas_{name}.png"))
        print(name, "used height", used)
    path = os.path.join(atlas_dir, "manifest.json")
    manifest = {
        k: v for k, v in json.load(open(path)).items() if not v.get("atlas", "").startswith("assets") and k not in entries
    }
    manifest.update(entries)
    json.dump(manifest, open(path, "w"), indent=1, sort_keys=True)
    print(len(entries), "pieces from the asset sheets,", len(manifest), "in all")


if __name__ == "__main__":
    main()
