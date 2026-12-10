"""Cut the ChatGPT art sheets into single pieces (stage 8b).

Usage: python3 -I scripts/art/cut.py IN_DIR OUT_DIR

Every sheet is a grid with known rows and columns. Rows and columns are found from the
alpha projection: tiny specks are dropped, extra gaps (pieces of one sparkly icon) are
merged until the expected count is left. Each piece is written cropped to its alpha
bounding box, so later steps decide the final size.
"""

import os
import sys

import numpy as np
from PIL import Image

# sheet -> (keys per row). Keys name the pieces; "" leaves a cell out.
SHEETS = {
    "sheet_generals": [["general_1", "general_2"], ["general_3", "general_4"]],
    "sheet_emblems": [["side_1", "side_2"], ["side_3", "side_4"]],
    "sheet_resources": [
        ["res_gold", "res_wood", "res_embers", "res_pop"],
        ["key_field", "key_royal", "key_winter", "res_shards"],
    ],
    "sheet_units": [["unit_Guard", "unit_Ranger", "unit_Rider"], ["unit_Ram", "unit_Worker", "unit_Hero"]],
    "sheet_buildings": [
        ["bld_TownHall", "bld_House", "bld_Storehouse", "bld_Barracks"],
        ["bld_Stable", "bld_Forge", "bld_Tower", "bld_Palisade"],
    ],
    "sheet_orders": [
        ["order_move", "order_attack", "order_stop", "order_rally"],
        ["order_repair", "signal_attack", "signal_defend", "signal_help"],
    ],
    "sheet_research": [
        ["rs_Axes", "rs_Picks", "rs_Weapons1", "rs_Weapons2", "rs_Armor1"],
        ["rs_Armor2", "rs_Masonry", "rs_HeroSword", "rs_HeroArmor", "rs_HeroVitality"],
    ],
    "sheet_ranks": [["rank_Recruit", "rank_Soldier", "rank_Veteran", "rank_Master", "rank_Warlord"]],
    "sheet_winter": [
        ["winter_medal", "winter_chest", "winter_tower"],
        ["winter_mug", "winter_branch", "winter_banner"],
    ],
    "sheet_shop": [
        ["pack_handful", "pack_campfire", "pack_bonfire"],
        ["pack_signal", "pack_beacon", "pack_eternal"],
        ["shop_pass", "shop_starter", "shop_present"],
    ],
    "sheet_flag_1": [
        ["emblem_swords", "emblem_shield", "emblem_star", "emblem_tree"],
        ["emblem_anchor", "emblem_moon", "emblem_sun", "emblem_wolf"],
        ["emblem_bear", "emblem_eagle", "emblem_fleur", "emblem_lion"],
    ],
    "sheet_flag_2": [
        ["emblem_fire", "emblem_crown", "emblem_dragon", "emblem_trident"],
        ["emblem_vanguard", "emblem_winter_fox", "emblem_winter_owl", "emblem_winter_snowman"],
        ["emblem_winter_reindeer", "emblem_winter_bonfire", "emblem_winter_star"],
    ],
    "sheet_flag_3": [
        ["emblem_month01", "emblem_month02", "emblem_month03", "emblem_month04"],
        ["emblem_month05", "emblem_month06", "emblem_month07", "emblem_month08"],
        ["emblem_month09", "emblem_month10", "emblem_month11", "emblem_month12"],
    ],
    "sheet_modes": [["mode_quick_ffa", "mode_quick_2v2", "mode_ranked_ffa"], ["mode_ranked_duel", "mode_custom", "mode_training"]],
    "sheet_levels": [[f"level_{i}" for i in range(1, 6)], [f"level_{i}" for i in range(6, 11)]],
    "sheet_capture": [
        ["capture_plain", "capture_gold", "capture_leaves"],
        ["capture_embers", "capture_petals", "capture_azure"],
        ["capture_thunder", "capture_royal", "capture_phoenix"],
    ],
    "sheet_achievements": [
        ["ach_legend", "ach_first_beacon", "ach_arena_winner", "ach_courier"],
        ["ach_wall_breaker", "ach_hero_hunter", "ach_economist", "ach_team_player"],
        ["ach_brothers", "ach_ice_conqueror", "ach_duelist", "ach_season_veteran"],
    ],
    "ui_panels": [
        ["ui_window", "ui_card", "ui_tooltip"],
        ["ui_ribbon", "ui_plate", "ui_divider"],
    ],
    "ui_buttons": [
        ["ui_btn_gold", "ui_btn_steel", "ui_btn_green", "ui_btn_red", "ui_btn_off"],
        ["ui_round", "ui_square", "ui_tab_on", "ui_tab_off", "ui_close"],
    ],
    "ui_bars": [
        ["ui_bar_frame", "ui_bar_fill", "ui_pill", "ui_slider", "ui_knob"],
        ["ui_toggle_off", "ui_toggle_on", "ui_check_box", "ui_check", "ui_badge"],
    ],
}

ALPHA = 40


def segments(profile, want, what):
    """Runs of non-empty entries in profile, reduced to `want` runs."""
    # A faint glow or shadow may bridge two rows: ignore near-empty lines.
    filled = profile > profile.max() * 0.01
    runs = []
    start = None
    for i, on in enumerate(filled):
        if on and start is None:
            start = i
        elif not on and start is not None:
            runs.append([start, i])
            start = None
    if start is not None:
        runs.append([start, len(filled)])
    total = profile.sum()
    # Drop specks: runs that carry almost nothing.
    runs = [r for r in runs if profile[r[0] : r[1]].sum() > total * 0.002]
    while len(runs) > want:
        gaps = [runs[i + 1][0] - runs[i][1] for i in range(len(runs) - 1)]
        i = int(np.argmin(gaps))
        runs[i] = [runs[i][0], runs[i + 1][1]]
        del runs[i + 1]
    while len(runs) < want and runs:
        # Pieces overlap along this axis (a crown above the next row): split the
        # longest run at its thinnest line.
        i = max(range(len(runs)), key=lambda k: runs[k][1] - runs[k][0])
        r0, r1 = runs[i]
        lo, hi = r0 + (r1 - r0) // 5, r1 - (r1 - r0) // 5
        cut_at = lo + int(np.argmin(profile[lo:hi]))
        runs[i : i + 1] = [[r0, cut_at], [cut_at, r1]]
    if len(runs) != want:
        raise SystemExit(f"{what}: found {len(runs)} parts, expected {want}")
    return runs


def cut(path, rows, out_dir):
    image = Image.open(path).convert("RGBA")
    rgba = np.array(image)
    mask = rgba[:, :, 3] > ALPHA
    row_runs = segments(mask.sum(axis=1), len(rows), f"{path} rows")
    for (y0, y1), keys in zip(row_runs, rows):
        band = mask[y0:y1]
        col_runs = segments(band.sum(axis=0), len(keys), f"{path} row at {y0}")
        for (x0, x1), key in zip(col_runs, keys):
            if not key:
                continue
            cell = mask[y0:y1, x0:x1]
            ys = np.where(cell.any(axis=1))[0]
            xs = np.where(cell.any(axis=0))[0]
            box = (x0 + xs[0], y0 + ys[0], x0 + xs[-1] + 1, y0 + ys[-1] + 1)
            image.crop(box).save(os.path.join(out_dir, key + ".png"))


def main():
    in_dir, out_dir = sys.argv[1], sys.argv[2]
    os.makedirs(out_dir, exist_ok=True)
    for name, rows in SHEETS.items():
        path = os.path.join(in_dir, name + ".png")
        if not os.path.exists(path):
            print("missing", name, "(its pieces keep their emoji)")
            continue
        cut(path, rows, out_dir)
        print("cut", name)


if __name__ == "__main__":
    main()
