#!/bin/bash
# Captures a burst of full-display frames of the menu bar placement from the scripted demo
# (`--demo-scene=menubar`, made-up sessions only) into a scratch folder, for picking stills.
#
#   scripts/demo/menubar-stills.sh [out-dir]       DISPLAY_NO=2 (screencapture's number for the display with no island)
#
# The real menu bar stays visible during the run, so the frames show whatever else is in it (other apps'
# icons, a calendar event). They are scratch files: crop tightly around the pill and the card, look at every
# crop, and delete the frames. Your running triage is quit while this runs and relaunched afterwards with the
# arguments it had. Leave the mouse alone; the run takes about 45 seconds.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${1:-/tmp/triage-stills}"
DISPLAY_NO="${DISPLAY_NO:-2}"
INTERVAL="${INTERVAL:-0.7}"
FRAMES="${FRAMES:-52}"
mkdir -p "$OUT"; rm -f "$OUT"/f_*.png

RESTORE_APP=""; RESTORE_ARGS=""
if pid=$(pgrep -x Triage | head -1) && [ -n "$pid" ]; then
  cmd=$(ps -p "$pid" -o command=)
  RESTORE_APP="${cmd%%/Contents/MacOS/*}"
  rest="${cmd#*/Contents/MacOS/Triage}"; RESTORE_ARGS="${rest# }"
fi
# A normal quit, not a kill, so the menu bar item is removed cleanly.
quit_triage() {
  osascript -e 'tell application id "io.github.dkeg.triage" to quit' >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do pgrep -x Triage >/dev/null || return 0; sleep 0.5; done
  pkill -x Triage 2>/dev/null || true; sleep 1
}
restore() {
  quit_triage
  if [ -n "$RESTORE_APP" ]; then
    # shellcheck disable=SC2086
    open -n "$RESTORE_APP" ${RESTORE_ARGS:+--args $RESTORE_ARGS}
  fi
}
trap restore EXIT

quit_triage
rm -f /tmp/triage-demo-go /tmp/triage-demo-t0
open -n "$ROOT/build/Triage.app" --args --demo-story --demo-scene=menubar --demo-backdrop=wallpaper
for _ in $(seq 1 100); do [ -f /tmp/triage-demo-t0 ] && break; sleep 0.2; done
[ -f /tmp/triage-demo-t0 ] || { echo "the demo did not start" >&2; exit 1; }
T0=$(cat /tmp/triage-demo-t0)
for i in $(seq 0 $((FRAMES - 1))); do
  at=$(python3 -c "print($i * $INTERVAL)")
  sleep "$(python3 -c "import time; print(max(0, $T0 + $at - time.time()))")"
  screencapture -x -D "$DISPLAY_NO" "$OUT/f_$(printf %02d "$i")_t${at}.png"
done
echo "saved $FRAMES frames in $OUT"
