#!/usr/bin/env bash
# Renders interface screens headless (stage 8k): scripts/ui/shot.sh OUTDIR screen [screen...]
# Needs lune, node with Playwright, and UI_FONTS pointing at a folder with @fontsource
# packages (montserrat, merriweather, nunito, fredoka).
set -e
out="$1"; shift
mkdir -p "$out"
for screen in "$@"; do
  name="${screen//:/_}"
  lune run scripts/ui/preview.luau "$screen" "$out/$name.json" "${UI_LANG:-ru}"
  NODE_PATH="$(npm root -g)" node scripts/ui/render.js "$out/$name.json" "$out/$name.png" "${UI_FONTS:-}"
done
