#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-region}"
DEST="${2:-clipboard}" # clipboard | save
RAW_GEOM="${3:-}"
OUT_DIR="${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots"

capture_to_file() {
  local out_file="$1"
  case "$MODE" in
    region)
      local geom="$RAW_GEOM"
      if [ -z "$geom" ]; then
        geom=$(slurp -d -b "#11111b88" -c "#89b4faee" -s "#00000000" -B "#171724e6" -F "Inter" -w 2 </dev/null 2>/dev/null) || return 1
      fi
      [ -z "$geom" ] && return 1
      grim -g "$geom" "$out_file"
      ;;
    window)
      local geom
      geom=$(hyprctl activewindow -j | jq -r '"\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])"')
      [ -z "$geom" ] || [ "$geom" = "null,null nullxnull" ] && return 1
      grim -g "$geom" "$out_file"
      ;;
    screen)
      grim "$out_file"
      ;;
    *)
      echo "Usage: $0 {region|window|screen} [clipboard|save] [geom]" >&2
      return 1
      ;;
  esac
}

TMP_IMG="$(mktemp --tmpdir ai-shell-lens-XXXXXX.png)"
trap 'rm -f "$TMP_IMG"' EXIT

if ! capture_to_file "$TMP_IMG" || [ ! -s "$TMP_IMG" ]; then
  exit 0
fi

wl-copy --type image/png < "$TMP_IMG"

if [ "$DEST" = "save" ]; then
  mkdir -p "$OUT_DIR"
  cp "$TMP_IMG" "$OUT_DIR/lens_$(date +%Y%m%d_%H%M%S).png"
fi

UPLOAD_JSON="$(curl -sS --max-time 8 -F "files[]=@$TMP_IMG" "https://uguu.se/upload" 2>/dev/null || true)"
LENS_URL="$(printf '%s' "$UPLOAD_JSON" | python3 -c '
import json, sys, urllib.parse
try:
    data = json.load(sys.stdin)
    files = data.get("files") or []
    if data.get("success") and files and files[0].get("url"):
        img_url = urllib.parse.quote(files[0]["url"], safe="")
        print(f"https://lens.google.com/uploadbyurl?url={img_url}", end="")
except Exception:
    pass
')"

if [ -n "$LENS_URL" ]; then
  xdg-open "$LENS_URL" >/dev/null 2>&1 &
  notify-send "Google Lens" "Opening selection in Google Lens (image also copied)."
else
  xdg-open "https://lens.google.com/" >/dev/null 2>&1 &
  notify-send "Google Lens" "Copied image to clipboard — press Ctrl+V in Google Lens."
fi
