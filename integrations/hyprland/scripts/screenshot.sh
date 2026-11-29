#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-region}"
DEST="${2:-clipboard}" # clipboard | save
RAW_GEOM="${3:-}"
OUT_DIR="${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots"

capture_to_stdout() {
  case "$MODE" in
    region)
      local geom="$RAW_GEOM"
      if [ -z "$geom" ]; then
        geom=$(slurp -d -b "#11111b88" -c "#ffffffcc" -s "#00000000" -B "#171724e6" -F "Inter" -w 2 </dev/null 2>/dev/null) || exit 0
      fi
      [ -z "$geom" ] && exit 0
      grim -g "$geom" -
      ;;
    window)
      local geom
      geom=$(hyprctl activewindow -j | jq -r '"\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])"')
      [ -z "$geom" ] || [ "$geom" = "null,null nullxnull" ] && exit 1
      grim -g "$geom" -
      ;;
    screen)
      grim -
      ;;
    *)
      echo "Usage: $0 {region|window|screen} [clipboard|save] [geom]" >&2
      exit 1
      ;;
  esac
}

if [ "$DEST" = "save" ]; then
  mkdir -p "$OUT_DIR"
  FILE="$OUT_DIR/screenshot_$(date +%Y%m%d_%H%M%S).png"
  if ! capture_to_stdout > "$FILE"; then
    rm -f "$FILE"
    exit 0
  fi
  if [ ! -s "$FILE" ]; then
    rm -f "$FILE"
    exit 0
  fi
  wl-copy --type image/png < "$FILE"
  notify-send -i "$FILE" "Screenshot Captured" "Saved to $FILE and copied to clipboard."
else
  TMP_IMG="$(mktemp --tmpdir ai-shell-shot-XXXXXX.png)"
  trap 'rm -f "$TMP_IMG"' EXIT
  if ! capture_to_stdout > "$TMP_IMG"; then
    exit 0
  fi
  [ -s "$TMP_IMG" ] || exit 0
  wl-copy --type image/png < "$TMP_IMG"
  notify-send "Screenshot Copied" "Copied to clipboard."
fi
