#!/bin/bash
# Makes every picture and clip in docs/media from the app's own views, without recording the screen.
#
#   scripts/demo/render.sh [folder]     folder = where the raw frames go (default: a temporary one, deleted afterwards)
#
# Triage draws a scripted story with made-up sessions in a window outside every screen (DemoRender.swift), so
# nothing of your desktop can get in, and you can keep using the Mac and your own triage meanwhile. Needs ffmpeg
# and Google Chrome (for the one-pager), about 4 GB of free space, and a minute or two.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MEDIA="$ROOT/docs/media"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
command -v ffmpeg >/dev/null || { echo "ffmpeg is required (brew install ffmpeg)" >&2; exit 1; }
RAW="${1:-}"
if [ -z "$RAW" ]; then RAW="$(mktemp -d)"; trap 'rm -rf "$RAW"' EXIT; fi
mkdir -p "$RAW"

if [ -z "${SKIP_RENDER:-}" ]; then
  swift build -c release --package-path "$ROOT" --product Triage
  "$ROOT/.build/release/Triage" "--demo-render=$RAW"
fi

# clip <scene> <height> <poster second>
clip() {
  local in=(-f rawvideo -pix_fmt rgba -s "1440x$2" -r 30 -i "$RAW/$1.rgba") n="$MEDIA/triage-$1"
  ffmpeg -v error -y "${in[@]}" -c:v libx264 -preset slow -crf 20 -pix_fmt yuv420p -movflags +faststart -an "$n.mp4"
  ffmpeg -v error -y "${in[@]}" -c:v libvpx-vp9 -crf 32 -b:v 0 -pix_fmt yuv420p -row-mt 1 -an "$n.webm"
  ffmpeg -v error -y "${in[@]}" -vf "fps=15,scale=720:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128[p];[b][p]paletteuse=dither=bayer:bayer_scale=4" -loop 0 "$n.gif"
  still "$1" "$2" "$3" null "$n-poster.png"
  # The README and any links use the -wallpaper names; both sets are the same clips.
  for e in .mp4 .webm .gif -poster.png; do cp "$n$e" "$n-wallpaper$e"; done
}
# still <scene> <height> <second> <filter> <out>
still() {
  ffmpeg -v error -y -f rawvideo -pix_fmt rgba -s "1440x$2" -r 30 -ss "$3" -i "$RAW/$1.rgba" -frames:v 1 -vf "$4" -pix_fmt rgb24 -update 1 "$5"
}

clip demo 940 13.0
clip pill 220 5.6
clip music 220 4.2

for n in 1-idle-pill 2-request-card 3-card-with-terminals 4-question; do
  ffmpeg -v error -y -i "$RAW/$n.png" -pix_fmt rgb24 -update 1 "$MEDIA/menubar/$n.png"
done

still demo 940 4.6 crop=1200:880:120:0 "$MEDIA/one-pager/expanded.png"
still pill 220 1.0 crop=1200:220:120:0 "$MEDIA/one-pager/pill-idle.png"
still pill 220 3.0 crop=1200:220:120:0 "$MEDIA/one-pager/pill-active.png"
still pill 220 5.6 crop=1200:220:120:0 "$MEDIA/one-pager/pill-pending.png"

CARD_AT=4.6 "$ROOT/scripts/demo/social.sh"
if [ -x "$CHROME" ]; then
  "$CHROME" --headless --disable-gpu --hide-scrollbars --force-device-scale-factor=2 --window-size=1600,1922 \
    "--screenshot=$MEDIA/one-pager.png" "file://$ROOT/docs/one-pager.html" 2>/dev/null
else
  echo "Google Chrome not found: docs/media/one-pager.png was not updated" >&2
fi
ls -l "$MEDIA" "$MEDIA/menubar" "$MEDIA/one-pager" | awk 'NF > 5 { print $5, $9 }'
