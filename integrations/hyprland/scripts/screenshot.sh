#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-region}"
DEST="${2:-clipboard}" # clipboard | save
RAW_GEOM="${3:-}"
OUT_DIR="${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots"

crop_from_frozen() {
  local geom="$1"
  local out_target="$2"
  local off_x="${SIDR_FROZEN_OFFSET%%,*}"
  local off_y="${SIDR_FROZEN_OFFSET##*,}"
  off_x="${off_x%%.*}"; off_y="${off_y%%.*}"
  off_x="${off_x:-0}"; off_y="${off_y:-0}"
  local pos="${geom%% *}"
  local size="${geom##* }"
  local gx="${pos%%,*}"
  local gy="${pos##*,}"
  local w="${size%%x*}"
  local h="${size##*x}"
  gx="${gx%%.*}"; gy="${gy%%.*}"; w="${w%%.*}"; h="${h%%.*}"
  local lx=$(( gx - off_x ))
  local ly=$(( gy - off_y ))
  [ "$lx" -lt 0 ] && lx=0
  [ "$ly" -lt 0 ] && ly=0
  if [ -n "${SIDR_FROZEN_LOGICAL_SIZE:-}" ]; then
    local log_w="${SIDR_FROZEN_LOGICAL_SIZE%%x*}"
    local log_h="${SIDR_FROZEN_LOGICAL_SIZE##*x}"
    local dims img_w img_h
    dims="$(magick identify -format '%w %h' "$SIDR_FROZEN_IMG" 2>/dev/null || true)"
    img_w="${dims%% *}"
    img_h="${dims##* }"
    if [ -n "$img_w" ] && [ -n "$log_w" ] && [ "$log_w" -gt 0 ] && [ "$img_w" -ne "$log_w" ]; then
      lx=$(awk "BEGIN{printf \"%d\", ($lx * $img_w / $log_w) + 0.5}")
      w=$(awk "BEGIN{printf \"%d\", ($w * $img_w / $log_w) + 0.5}")
    fi
    if [ -n "$img_h" ] && [ -n "$log_h" ] && [ "$log_h" -gt 0 ] && [ "$img_h" -ne "$log_h" ]; then
      ly=$(awk "BEGIN{printf \"%d\", ($ly * $img_h / $log_h) + 0.5}")
      h=$(awk "BEGIN{printf \"%d\", ($h * $img_h / $log_h) + 0.5}")
    fi
  fi
  if [ "$out_target" = "-" ]; then
    magick "$SIDR_FROZEN_IMG" -crop "${w}x${h}+${lx}+${ly}" +repage -depth 8 -define png:compression-level=6 PNG24:-
  else
    magick "$SIDR_FROZEN_IMG" -crop "${w}x${h}+${lx}+${ly}" +repage -depth 8 -define png:compression-level=6 "PNG24:$out_target"
  fi
}

capture_to_stdout() {
  local use_frozen=false
  if [ -n "${SIDR_FROZEN_IMG:-}" ] && [ -s "${SIDR_FROZEN_IMG:-}" ] && command -v magick >/dev/null 2>&1; then
    use_frozen=true
  fi
  case "$MODE" in
    region)
      local geom="$RAW_GEOM"
      if [ -z "$geom" ]; then
        geom=$(slurp -d -b "#11111b88" -c "#ffffffcc" -s "#00000000" -B "#171724e6" -F "Inter" -w 2 </dev/null 2>/dev/null) || exit 0
      fi
      [ -z "$geom" ] && exit 0
      if [ "$use_frozen" = true ]; then
        crop_from_frozen "$geom" "-"
      else
        grim -g "$geom" -
      fi
      ;;
    window)
      local geom="$RAW_GEOM"
      if [ -z "$geom" ]; then
        geom=$(hyprctl activewindow -j | jq -r '"\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])"')
      fi
      [ -z "$geom" ] || [ "$geom" = "null,null nullxnull" ] && exit 1
      if [ "$use_frozen" = true ]; then
        crop_from_frozen "$geom" "-"
      else
        grim -g "$geom" -
      fi
      ;;
    screen)
      if [ "$use_frozen" = true ]; then
        if [ -n "$RAW_GEOM" ]; then
          crop_from_frozen "$RAW_GEOM" "-"
        else
          cat "$SIDR_FROZEN_IMG"
        fi
      else
        grim -
      fi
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
  notify-send -i sidr "Screenshot Copied" "Copied to clipboard."
fi
