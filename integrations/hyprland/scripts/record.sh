#!/usr/bin/env bash
set -euo pipefail

CMD="${1:-toggle}"
SESSION_DIR="${XDG_RUNTIME_DIR:-/tmp}/ai-shell-rec-session"
PID_FILE="$SESSION_DIR/wf-recorder.pid"
META_FILE="$SESSION_DIR/session.env"
LOG_FILE="/tmp/ai-shell-recorder.log"
OUT_DIR="${XDG_VIDEOS_DIR:-$HOME/Videos}/Recordings"

signal_waybar() {
  pkill -RTMIN+8 waybar 2>/dev/null || true
}

ensure_even_geom() {
  local raw="$1"
  local xy wh x y w h
  xy="${raw%% *}"
  wh="${raw#* }"
  x="${xy%%,*}"
  y="${xy#*,}"
  w="${wh%%x*}"
  h="${wh#*x}"
  w=$(( w - (w % 2) ))
  h=$(( h - (h % 2) ))
  [ "$w" -lt 2 ] && w=2
  [ "$h" -lt 2 ] && h=2
  printf '%s,%s %sx%s' "$x" "$y" "$w" "$h"
}

is_pid_running() {
  if [ -f "$PID_FILE" ]; then
    local pid
    pid=$(cat "$PID_FILE" 2>/dev/null || true)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      return 0
    fi
    rm -f "$PID_FILE"
  fi
  return 1
}

read_meta() {
  STATE="idle"
  AREA_MODE="screen"
  DEST_MODE="clipboard"
  GEOM=""
  PART_NUM=0
  FINAL_FILE=""
  if [ -f "$META_FILE" ]; then
    # shellcheck disable=SC1090
    source "$META_FILE"
  fi
}

write_meta() {
  mkdir -p "$SESSION_DIR"
  cat > "$META_FILE" <<EOF
STATE=$(printf '%q' "$STATE")
AREA_MODE=$(printf '%q' "$AREA_MODE")
DEST_MODE=$(printf '%q' "$DEST_MODE")
GEOM=$(printf '%q' "$GEOM")
PART_NUM=$PART_NUM
FINAL_FILE=$(printf '%q' "$FINAL_FILE")
EOF
}

stop_active_segment() {
  if is_pid_running; then
    local pid
    pid=$(cat "$PID_FILE")
    kill -INT "$pid" 2>/dev/null || true
    for _ in $(seq 1 50); do
      if ! kill -0 "$pid" 2>/dev/null; then
        break
      fi
      sleep 0.1
    done
    rm -f "$PID_FILE"
  fi
}

launch_segment() {
  local seg_file
  PART_NUM=$(( PART_NUM + 1 ))
  seg_file=$(printf '%s/part_%03d.mp4' "$SESSION_DIR" "$PART_NUM")

  local wf_args=(
    -c libx264
    -r 60
    -p preset=veryfast
    -p crf=14
    -p color_range=tv
    -p colorspace=bt709
    -p color_primaries=bt709
    -p color_trc=bt709
    -F "scale=in_range=full:out_color_matrix=bt709:out_range=tv,format=yuv420p"
    -f "$seg_file"
  )

  if [ "$AREA_MODE" = "region" ] && [ -n "$GEOM" ]; then
    wf-recorder -g "$GEOM" "${wf_args[@]}" >"$LOG_FILE" 2>&1 &
  else
    wf-recorder "${wf_args[@]}" >"$LOG_FILE" 2>&1 &
  fi

  local pid=$!
  echo "$pid" > "$PID_FILE"
  STATE="recording"
  write_meta
  sleep 0.25
  if ! kill -0 "$pid" 2>/dev/null; then
    rm -f "$PID_FILE"
    STATE="idle"
    write_meta
    notify-send "Screen Recording Failed" "Check $LOG_FILE for details."
    return 1
  fi
  signal_waybar
}

finalize_session() {
  stop_active_segment
  read_meta
  if [ ! -d "$SESSION_DIR" ]; then
    return 0
  fi

  mapfile -t parts < <(find "$SESSION_DIR" -maxdepth 1 -name 'part_*.mp4' -size +0c | sort)
  if [ "${#parts[@]}" -eq 0 ]; then
    rm -rf "$SESSION_DIR"
    notify-send "Screen Recording" "No video data captured."
    return 0
  fi

  if [ "$DEST_MODE" = "save" ]; then
    mkdir -p "$OUT_DIR"
  fi

  if [ "${#parts[@]}" -eq 1 ]; then
    mv -f "${parts[0]}" "$FINAL_FILE"
  else
    local list_file="$SESSION_DIR/concat.txt"
    : > "$list_file"
    for p in "${parts[@]}"; do
      printf "file '%s'\n" "$p" >> "$list_file"
    done
    ffmpeg -y -v error -f concat -safe 0 -i "$list_file" -c copy "$FINAL_FILE"
  fi

  if [ "$DEST_MODE" = "clipboard" ] && [ -s "$FINAL_FILE" ]; then
    if [ -x "$HOME/.config/hypr/scripts/clip-video-store.sh" ]; then
      "$HOME/.config/hypr/scripts/clip-video-store.sh" video/mp4 < "$FINAL_FILE" || true
    fi
    wl-copy --type video/mp4 < "$FINAL_FILE"
    rm -rf "$SESSION_DIR"
    rm -f "$FINAL_FILE"
    notify-send "Screen Recording" "Recording copied to clipboard (not saved to folder)."
  elif [ -s "$FINAL_FILE" ]; then
    rm -rf "$SESSION_DIR"
    notify-send "Screen Recording" "Saved to $FINAL_FILE"
  else
    rm -rf "$SESSION_DIR"
    notify-send "Screen Recording" "Recording failed to finalize."
  fi
  signal_waybar
}

case "$CMD" in
  status)
    read_meta
    if is_pid_running; then
      echo "recording"
    elif [ "$STATE" = "paused" ]; then
      echo "paused"
    else
      echo "idle"
    fi
    ;;
  start)
    AREA_MODE="${2:-screen}"
    DEST_MODE="${3:-clipboard}"
    RAW_GEOM="${4:-}"

    if is_pid_running; then
      finalize_session
    fi
    rm -rf "$SESSION_DIR"
    mkdir -p "$SESSION_DIR"

    if [ "$AREA_MODE" = "region" ]; then
      if [ -z "$RAW_GEOM" ]; then
        RAW_GEOM=$(slurp -d -b "#11111b88" -c "#f38ba8ee" -s "#00000000" -B "#171724e6" -F "Inter" -w 2 </dev/null 2>/dev/null) || exit 0
        [ -z "$RAW_GEOM" ] && exit 0
      fi
      GEOM=$(ensure_even_geom "$RAW_GEOM")
    elif [ "$AREA_MODE" = "window" ]; then
      RAW_GEOM=$(hyprctl activewindow -j | jq -r '"\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])"' 2>/dev/null || true)
      if [ -n "$RAW_GEOM" ] && [ "$RAW_GEOM" != "null,null nullxnull" ]; then
        AREA_MODE="region"
        GEOM=$(ensure_even_geom "$RAW_GEOM")
      else
        GEOM=""
      fi
    else
      GEOM=""
    fi

    if [ "$DEST_MODE" = "clipboard" ]; then
      FINAL_FILE="$SESSION_DIR/clipboard_output.mp4"
    else
      FINAL_FILE="$OUT_DIR/recording_$(date +%Y%m%d_%H%M%S).mp4"
    fi

    PART_NUM=0
    STATE="recording"
    write_meta
    launch_segment
    ;;
  pause)
    read_meta
    if is_pid_running; then
      stop_active_segment
      STATE="paused"
      write_meta
      signal_waybar
    fi
    ;;
  resume)
    read_meta
    if [ "$STATE" = "paused" ]; then
      launch_segment
    fi
    ;;
  stop)
    finalize_session
    ;;
  toggle|region|screen)
    DEST_MODE="${2:-clipboard}"
    read_meta
    if is_pid_running || [ "$STATE" = "paused" ]; then
      finalize_session
      exit 0
    fi
    AREA_MODE=$( [ "$CMD" = "region" ] && echo "region" || echo "screen" )
    exec "$0" start "$AREA_MODE" "$DEST_MODE"
    ;;
  *)
    echo "Usage: $0 {start|pause|resume|stop|status|toggle|region|screen} ..." >&2
    exit 1
    ;;
esac
