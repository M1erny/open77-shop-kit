#!/usr/bin/env bash
# Rebuild the kit's example goods and check every model in assets/.
#   assets/build.sh            labels -> models -> renders -> manifest -> check -> contact sheet
# Needs uv (https://docs.astral.sh/uv/); it fetches Pillow and numpy by itself.
# Without uv: pip install pillow numpy, then set RUN="python3".
set -euo pipefail
cd "$(dirname "$0")"
RUN=${RUN:-"uv run -q"}
T=../models/tools

$RUN $T/make_label.py --list src/goods.json
$RUN $T/make_pack.py --list src/goods.json --out goods --renders renders --render-size 256 --render-format jpg
$RUN $T/manifest.py --list src/goods.json --models goods --scan produce --scan-kind produce \
  --scan-made-by "modelled and painted in code (no photos)" --renders renders --licence CC0-1.0 \
  --note "open77-shop-kit example goods: plain generic packs and fresh produce. CC0 1.0 (assets/LICENSE)." \
  --out manifest.json
python3 $T/check_glb.py --manifest manifest.json
$RUN $T/contact_sheet.py --manifest manifest.json --out contact-sheet.jpg --cols 12 --cell 200 \
  --title "open77-shop-kit example goods (CC0): $(python3 -c 'import json;print(json.load(open("manifest.json"))["count"])') models"
