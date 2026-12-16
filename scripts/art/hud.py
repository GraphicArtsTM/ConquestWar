"""Pack the match HUD kit (Generals Conquest HUD Match Kit, stage 8u: sprites/<group>/*.png) into
hud atlases and merge them into art/atlas/manifest.json.

Halo pixels of the kit (alpha 1..8 around every sprite) are cleared before scaling, so they do
not show up as a dark rim when a piece is stretched. Panels get 9-slice insets measured on the
full-size sprites; icons are fitted into their max side.

Usage: python3 -I scripts/art/hud.py KIT_SPRITES_DIR [ATLAS_DIR]
"""

import json
import os
import sys

from PIL import Image

# key: (group/sprite, scale, insets at full size (left, top, right, bottom)) or (sprite, None, None, max side)
SPEC = {
    # plates
    "hud_plate": ("panels/player_nameplate", 0.4, (44, 44, 44, 44)),
    "hud_toast": ("panels/toast_panel", 0.4, (64, 44, 64, 44)),
    "hud_general": ("panels/general_status_panel", 0.3, (200, 50, 46, 50)),
    "hud_card": ("panels/building_card", 0.4, (40, 40, 40, 40)),
    "hud_troop_sel": ("panels/troop_card_selected", 0.45, (46, 46, 46, 46)),
    "hud_plaque": ("common/objective_plaque", 0.4, (64, 44, 64, 44)),
    "hud_squad": ("common/selected_squad_panel", 0.35, (205, 56, 52, 56)),
    "hud_minimap_frame": ("common/minimap_frame", 0.5, (44, 44, 44, 44)),
    "hud_res_bar": ("panels/resource_bar_three_slots", 0.45, None),
    "hud_build": ("construction/build_normal", 0.3, (72, 72, 72, 72)),
    "hud_build_hover": ("construction/build_hover", 0.3, (72, 72, 72, 72)),
    "hud_build_pressed": ("construction/build_pressed", 0.3, (72, 72, 72, 72)),
    # icons: orders, camera, social
    "hud_hammer": ("construction/build_hammer", None, None, 128),
    "act_follow": ("actions/order_follow", None, None, 112),
    "act_stop": ("actions/order_stop", None, None, 112),
    "act_return": ("actions/order_return_to_base", None, None, 112),
    "act_home": ("actions/camera_home", None, None, 112),
    "act_general": ("actions/camera_general", None, None, 112),
    "act_battle": ("actions/camera_battle", None, None, 112),
    "act_queue": ("actions/order_queue", None, None, 112),
    "act_rally": ("actions/rally_point", None, None, 112),
    "act_group": ("actions/troop_group", None, None, 112),
    "act_manual": ("actions/manual_general", None, None, 112),
    "act_chat": ("actions/quick_chat", None, None, 112),
    "act_ping": ("actions/ally_ping", None, None, 112),
    "act_gift": ("actions/ally_gift", None, None, 112),
    "act_warning": ("actions/attack_warning", None, None, 112),
    "act_repair": ("actions/repair_tools", None, None, 112),
    # icons: troops and buildings in the kit's style
    "ub_Worker": ("units_buildings/worker", None, None, 112),
    "ub_Guard": ("units_buildings/guard", None, None, 112),
    "ub_Ranger": ("units_buildings/archer", None, None, 112),
    "ub_Rider": ("units_buildings/cavalry", None, None, 112),
    "ub_Ram": ("units_buildings/battering_ram", None, None, 112),
    "ub_TownHall": ("units_buildings/town_hall", None, None, 128),
    "ub_House": ("units_buildings/house", None, None, 128),
    "ub_Storehouse": ("units_buildings/storage", None, None, 128),
    "ub_Barracks": ("units_buildings/barracks", None, None, 128),
    "ub_Stable": ("units_buildings/stable", None, None, 128),
    "ub_Forge": ("units_buildings/forge", None, None, 128),
    "ub_Tower": ("units_buildings/tower", None, None, 128),
    "ub_Palisade": ("units_buildings/palisade", None, None, 128),
    "ub_Crystal": ("units_buildings/field_crystal", None, None, 112),
    "ub_Veteran": ("units_buildings/veteran_star", None, None, 96),
    "ub_Bandits": ("units_buildings/bandit_camp", None, None, 112),
    # team banners, beacons and the rest
    # team banners by RulesConfig.sides: Blue diamond, Amber sun, Green triangle, Purple moon
    "team_Blue": ("common/team_blue", None, None, 96),
    "team_Amber": ("common/team_amber", None, None, 96),
    "team_Green": ("common/team_green", None, None, 96),
    "team_Purple": ("common/team_purple", None, None, 96),
    "beacon_mine": ("common/beacon_blue", None, None, 96),
    "beacon_enemy": ("common/beacon_amber", None, None, 96),
    "beacon_free": ("common/beacon_neutral", None, None, 96),
    "hud_pop": ("common/population_helmet", None, None, 96),
    "hud_flag": ("common/capture_flag", None, None, 96),
    "hud_tower": ("common/minimap_base", None, None, 96),
    "hud_joy_base": ("panels/joystick_base", None, None, 192),
    "hud_joy_thumb": ("panels/joystick_thumb", None, None, 112),
}
SIZE, PAD, PREFIX = 1024, 3, "hud"


def load(sprite_dir):
    sprites = {}
    for spec in SPEC.values():
        name = spec[0]
        if name in sprites:
            continue
        image = Image.open(os.path.join(sprite_dir, name + ".png")).convert("RGBA")
        alpha = image.getchannel("A").point(lambda a: 0 if a <= 8 else a)
        image.putalpha(alpha)
        sprites[name] = image.crop(image.getbbox())
    return sprites


def prepare(sprites):
    pieces = {}
    for key, spec in SPEC.items():
        image = sprites[spec[0]]
        scale, insets = spec[1], spec[2]
        if scale is None:
            scale = spec[3] / max(image.size)
        w, h = max(1, round(image.width * scale)), max(1, round(image.height * scale))
        small = image.resize((w, h), Image.LANCZOS)
        slice_ = None
        if insets:
            slice_ = [max(2, round(v * scale)) for v in insets]
            assert slice_[0] + slice_[2] < w and slice_[1] + slice_[3] < h, (key, slice_, w, h)
        pieces[key] = (small, slice_)
    return pieces


def pack(pieces):
    atlases, entries = [], {}
    remaining = sorted(pieces, key=lambda k: (-pieces[k][0].height, k))
    while remaining:
        atlas = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
        name = f"{PREFIX}{len(atlases) + 1}"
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
    return atlases, entries


def main():
    sprite_dir = sys.argv[1]
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    atlas_dir = sys.argv[2] if len(sys.argv) > 2 else os.path.join(root, "art", "atlas")
    atlases, entries = pack(prepare(load(sprite_dir)))
    for name, image, used in atlases:
        image.save(os.path.join(atlas_dir, f"atlas_{name}.png"))
        print(name, "used height", used)
    path = os.path.join(atlas_dir, "manifest.json")
    manifest = {
        k: v for k, v in json.load(open(path)).items() if not v.get("atlas", "").startswith(PREFIX) and k not in entries
    }
    manifest.update(entries)
    json.dump(manifest, open(path, "w"), indent=1, sort_keys=True)
    print(len(entries), "pieces from the HUD kit,", len(manifest), "in all")


if __name__ == "__main__":
    main()
