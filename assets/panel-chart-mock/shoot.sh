#!/bin/bash
# Screenshot every variant in dark and light into the decision page folder.
# Usage: shoot.sh <out-dir>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$1"
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
for f in "$here"/v*.html; do
    name="$(basename "$f" .html)"
    for theme in dark light; do
        "$chrome" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=2 \
            --window-size=640,860 --screenshot="$out/$name-$theme.png" \
            "file://$f?theme=$theme" >/dev/null 2>&1
        echo "$out/$name-$theme.png"
    done
done
