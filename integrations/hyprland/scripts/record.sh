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
  AUDIO_MODE="none"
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
AUDIO_MODE=$(printf '%q' "$AUDIO_MODE")
GEOM=$(printf '%q' "$GEOM")
PART_NUM=$PART_NUM
FINAL_FILE=$(printf '%q' "$FINAL_FILE")
EOF
}

teardown_audio_mix() {
  if ! command -v pactl >/dev/null 2>&1; then
    return 0
  fi
  local mod_file="$SESSION_DIR/mix_mods"
  if [ -f "$mod_file" ]; then
    mapfile -t mods < <(tac "$mod_file" 2>/dev/null || cat "$mod_file")
    for mid in "${mods[@]}"; do
      [ -n "$mid" ] && pactl unload-module "$mid" >/dev/null 2>&1 || true
    done
    rm -f "$mod_file"
  fi
  # Defensive sweep for any orphaned sidr_rec_mix loopback/null-sink
  while IFS=$'\t' read -r mid mname margs _; do
    if [[ "$margs" == *"sidr_rec_mix"* ]]; then
      pactl unload-module "$mid" >/dev/null 2>&1 || true
    fi
  done < <(pactl list short modules 2>/dev/null || true)
}

setup_audio_device() {
  local mode="${AUDIO_MODE:-none}"
  if [ "$mode" = "none" ] || ! command -v pactl >/dev/null 2>&1; then
    return 0
  fi

  local def_sink=""
  local def_src=""
  if [ "$mode" = "sys" ] || [ "$mode" = "both" ]; then
    def_sink=$(pactl get-default-sink 2>/dev/null || true)
  fi
  if [ "$mode" = "mic" ] || [ "$mode" = "both" ]; then
    def_src=$(pactl get-default-source 2>/dev/null || true)
  fi

  if [ "$mode" = "sys" ]; then
    [ -n "$def_sink" ] && printf '%s.monitor' "$def_sink"
    return 0
  fi
  if [ "$mode" = "mic" ]; then
    [ -n "$def_src" ] && printf '%s' "$def_src"
    return 0
  fi

  # mode = both: mix system sink monitor + mic source via temporary null sink
  if [ -n "$def_sink" ] && [ -n "$def_src" ]; then
    if [ -f "$SESSION_DIR/mix_mods" ] && pactl list short sources 2>/dev/null | grep -q "sidr_rec_mix\.monitor"; then
      printf 'sidr_rec_mix.monitor'
      return 0
    fi
    teardown_audio_mix
    local m_sink m_sys m_mic
    m_sink=$(pactl load-module module-null-sink sink_name=sidr_rec_mix sink_properties=device.description=SidrRecMix 2>/dev/null || true)
    if [ -n "$m_sink" ]; then
      m_sys=$(pactl load-module module-loopback source="${def_sink}.monitor" sink=sidr_rec_mix latency_msec=20 2>/dev/null || true)
      m_mic=$(pactl load-module module-loopback source="$def_src" sink=sidr_rec_mix latency_msec=20 2>/dev/null || true)
      {
        printf '%s\n' "$m_sink"
        [ -n "$m_sys" ] && printf '%s\n' "$m_sys"
        [ -n "$m_mic" ] && printf '%s\n' "$m_mic"
      } > "$SESSION_DIR/mix_mods"
      printf 'sidr_rec_mix.monitor'
      return 0
    fi
  fi

  # Graceful fallback if only one device exists
  if [ -n "$def_sink" ]; then
    printf '%s.monitor' "$def_sink"
  elif [ -n "$def_src" ]; then
    printf '%s' "$def_src"
  fi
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

  local audio_dev
  audio_dev=$(setup_audio_device || true)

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
  )
  if [ -n "$audio_dev" ]; then
    wf_args+=( "--audio=${audio_dev}" )
  fi
  wf_args+=( -f "$seg_file" )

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
    teardown_audio_mix
    STATE="idle"
    write_meta
    notify-send -i sidr "Screen Recording Failed" "Check $LOG_FILE for details."
    return 1
  fi
  signal_waybar
}

finalize_session() {
  stop_active_segment
  read_meta
  teardown_audio_mix
  if [ ! -d "$SESSION_DIR" ]; then
    return 0
  fi

  mapfile -t parts < <(find "$SESSION_DIR" -maxdepth 1 -name 'part_*.mp4' -size +0c | sort)
  if [ "${#parts[@]}" -eq 0 ]; then
    rm -rf "$SESSION_DIR"
    notify-send -i sidr "Screen Recording" "No video data captured."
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
    notify-send -i sidr "Screen Recording" "Recording copied to clipboard (not saved to folder)."
  elif [ -s "$FINAL_FILE" ]; then
    rm -rf "$SESSION_DIR"
    notify-send -i sidr "Screen Recording" "Saved to $FINAL_FILE"
  else
    rm -rf "$SESSION_DIR"
    notify-send -i sidr "Screen Recording" "Recording failed to finalize."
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
    AUDIO_REQ="${5:-${SIDR_REC_AUDIO:-none}}"
    case "$AUDIO_REQ" in
      sys|mic|both|none) AUDIO_MODE="$AUDIO_REQ" ;;
      *) AUDIO_MODE="none" ;;
    esac

    if is_pid_running; then
      finalize_session
    fi
    teardown_audio_mix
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
