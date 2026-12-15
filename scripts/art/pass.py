"""Draw the stage 8r battle pass emblems and capture effects into their own small atlas.

The same look as scripts/art/extra.py (embossed gold emblems, glowing capture effects), in a
512x256 atlas of its own (icons3) so the uploaded icons2 atlas stays as it is. Writes
art/atlas/atlas_icons3.png and adds the keys to art/atlas/manifest.json.

Usage: python3 scripts/art/pass.py [EMOJI_FONT]
"""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from PIL import Image, ImageFont  # noqa: E402

from extra import CELL, centred, fit, glow, glyph, gold  # noqa: E402

ATLAS = "art/atlas/atlas_icons3.png"
MANIFEST = "art/atlas/manifest.json"

EMBLEMS = {
    "emblem_pass_boar": "\U0001f417",
    "emblem_pass_serpent": "\U0001f40d",
    "emblem_pass_scorpion": "\U0001f982",
}
CAPTURES = {
    "capture_pass_banner": ("\U0001f6a9", (255, 120, 90)),
    "capture_pass_blast": ("\U0001f4a5", (255, 190, 90)),
    "capture_pass_storm": ("\U0001f32a️", (170, 200, 255)),
}


def main():
    font_path = sys.argv[1] if len(sys.argv) > 1 else "/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf"
    font = ImageFont.truetype(font_path, 109)
    manifest = json.load(open(MANIFEST))
    atlas = Image.new("RGBA", (4 * CELL, 2 * CELL), (0, 0, 0, 0))
    for i, key in enumerate(list(EMBLEMS) + list(CAPTURES)):
        cx, cy = i % 4, i // 4
        if key in EMBLEMS:
            picture = centred(fit(gold(fit(glyph(font, EMBLEMS[key]), 104)), 112))
        else:
            text, color = CAPTURES[key]
            picture = centred(fit(glow(fit(glyph(font, text), 92), color), 122))
        atlas.alpha_composite(picture, (cx * CELL, cy * CELL))
        manifest[key] = {"atlas": "icons3", "rect": [cx * CELL, cy * CELL, CELL, CELL]}
        print(key, cx, cy)
    atlas.save(ATLAS, optimize=True)
    json.dump(manifest, open(MANIFEST, "w"), indent=1, sort_keys=True)
    open(MANIFEST, "a").write("\n")


if __name__ == "__main__":
    main()
