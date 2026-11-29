#!/usr/bin/env bash
set -euo pipefail

MIME="${1:-video/mp4}"
MIME="${MIME%%;*}"
SUB="${MIME#video/}"
case "$SUB" in
  mp4) EXT="mp4" ;;
  webm) EXT="webm" ;;
  x-matroska|matroska) EXT="mkv" ;;
  quicktime) EXT="mov" ;;
  x-msvideo|avi) EXT="avi" ;;
  *) EXT="mp4" ;;
esac

CACHE_ROOT="${XDG_CACHE_HOME:-$HOME/.cache}/ai-native-shell"
VIDEO_DIR="$CACHE_ROOT/clip-videos"
THUMB_DIR="$CACHE_ROOT/clip-thumbs"
mkdir -p "$VIDEO_DIR" "$THUMB_DIR"

TMP_FILE=$(mktemp "$VIDEO_DIR/.incoming.XXXXXX")
trap 'rm -f "$TMP_FILE"' EXIT

# Read stdin (cap at 200 MiB to keep cache bounded)
head -c $((200 * 1024 * 1024)) > "$TMP_FILE"
SIZE_BYTES=$(stat -c%s "$TMP_FILE" 2>/dev/null || echo 0)
[ "$SIZE_BYTES" -gt 128 ] || exit 0

HASH=$(sha256sum "$TMP_FILE" | cut -c1-16)
VIDEO_FILE="$VIDEO_DIR/${HASH}.${EXT}"
THUMB_FILE="$THUMB_DIR/vid_${HASH}.jpg"

if [ ! -s "$VIDEO_FILE" ]; then
  mv -f "$TMP_FILE" "$VIDEO_FILE"
else
  touch "$VIDEO_FILE"
fi

# Generate poster frame if missing
if [ ! -s "$THUMB_FILE" ] && command -v ffmpeg >/dev/null 2>&1; then
  ffmpeg -y -v error -ss 00:00:00.2 -i "$VIDEO_FILE" -vframes 1 -vf "scale=320:-1" "$THUMB_FILE" 2>/dev/null \
    || ffmpeg -y -v error -i "$VIDEO_FILE" -vframes 1 -vf "scale=320:-1" "$THUMB_FILE" 2>/dev/null \
    || rm -f "$THUMB_FILE"
fi

# Human size & ffprobe metadata
HUMAN_SIZE=$(numfmt --to=iec-i --suffix=B "$SIZE_BYTES" 2>/dev/null || echo "${SIZE_BYTES}B")
DIMS=""
DUR=""
if command -v ffprobe >/dev/null 2>&1; then
  DIMS=$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=s=x:p=0 "$VIDEO_FILE" 2>/dev/null | head -n1 || true)
  RAW_DUR=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$VIDEO_FILE" 2>/dev/null | head -n1 || true)
  if [ -n "$RAW_DUR" ] && [ "$RAW_DUR" != "N/A" ]; then
    SECS=$(printf '%.0f' "$RAW_DUR" 2>/dev/null || echo 0)
    if [ "$SECS" -ge 60 ]; then
      DUR="$((SECS / 60))m$((SECS % 60))s"
    else
      DUR="${SECS}s"
    fi
  fi
fi

META="$HUMAN_SIZE"
[ -n "$DIMS" ] && META="$DIMS $META"
[ -n "$DUR" ] && META="$DUR $META"

# Dedupe against top cliphist entry so watcher + explicit store never double-add
TOP_LINE=$(cliphist list 2>/dev/null | head -n1 || true)
if [[ "$TOP_LINE" == *"${HASH}.${EXT} ]]"* ]]; then
  exit 0
fi

printf '[[ %s %s | %s ]]\n' "$MIME" "$META" "$VIDEO_FILE" | cliphist store

# Prune old cached videos beyond latest 20
mapfile -t OLD_VIDS < <(ls -1t "$VIDEO_DIR" 2>/dev/null | tail -n +21 || true)
for f in "${OLD_VIDS[@]}"; do
  rm -f "$VIDEO_DIR/$f"
done
