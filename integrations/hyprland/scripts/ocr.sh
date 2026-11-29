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
        geom=$(slurp -d -b "#11111b88" -c "#cba6f7ee" -s "#00000000" -B "#171724e6" -F "Inter" -w 2 </dev/null 2>/dev/null) || return 1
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

TMP_IMG="$(mktemp --tmpdir ai-shell-ocr-XXXXXX.png)"
trap 'rm -f "$TMP_IMG"' EXIT

if ! capture_to_file "$TMP_IMG" || [ ! -s "$TMP_IMG" ]; then
  exit 0
fi

TEXT="$(tesseract "$TMP_IMG" stdout --psm 6 -l eng 2>/dev/null || true)"
if [ -z "${TEXT//[[:space:]]/}" ]; then
  TEXT="$(tesseract "$TMP_IMG" stdout --psm 3 -l eng 2>/dev/null || true)"
fi

CLEAN_TEXT="$(printf '%s' "$TEXT" | python3 -c 'import sys; print(sys.stdin.read().strip(), end="")')"

if [ -z "$CLEAN_TEXT" ]; then
  notify-send "Grab Text" "No readable text detected in selection."
  exit 0
fi

printf '%s' "$CLEAN_TEXT" | wl-copy

if [ "$DEST" = "save" ]; then
  mkdir -p "$OUT_DIR"
  TXT_FILE="$OUT_DIR/text_$(date +%Y%m%d_%H%M%S).txt"
  printf '%s\n' "$CLEAN_TEXT" > "$TXT_FILE"
  PREVIEW="$(printf '%s' "$CLEAN_TEXT" | tr '\n' ' ' | cut -c1-110)"
  notify-send "Text Grabbed" "Saved to $TXT_FILE and copied: $PREVIEW"
else
  PREVIEW="$(printf '%s' "$CLEAN_TEXT" | tr '\n' ' ' | cut -c1-110)"
  notify-send "Text Copied" "$PREVIEW"
fi
