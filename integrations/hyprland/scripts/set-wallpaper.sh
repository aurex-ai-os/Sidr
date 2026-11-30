#!/usr/bin/env bash
set -euo pipefail

CONFIG_JSON="${XDG_CONFIG_HOME:-$HOME/.config}/ai-native-shell/config.json"
HYPRPAPER_CONF="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprpaper.conf"

apply_static() {
    local img_path="${1:-}"
    if [[ -z "$img_path" || ! -f "$img_path" ]]; then
        img_path=$(awk -F'=' '/^[[:space:]]*path[[:space:]]*=/ {gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2; exit}' "$HYPRPAPER_CONF" 2>/dev/null || true)
    fi

    if [[ -n "$img_path" && -f "$img_path" ]]; then
        mkdir -p "$(dirname "$HYPRPAPER_CONF")"
        cat > "$HYPRPAPER_CONF" <<EOF
splash = false

wallpaper {
    monitor =
    path = $img_path
    fit_mode = cover
}
EOF
    fi

    if ! pgrep -x hyprpaper >/dev/null 2>&1; then
        setsid -f hyprpaper >/dev/null 2>&1
        sleep 0.3
    fi

    if [[ -n "$img_path" && -f "$img_path" ]]; then
        hyprctl hyprpaper wallpaper ",$img_path,cover" >/dev/null 2>&1 || true
    fi

    sleep 0.15
    pkill -x mpvpaper 2>/dev/null || true
}

apply_live() {
    local video_path="${1:-}"
    if ! command -v mpvpaper >/dev/null 2>&1; then
        echo "mpvpaper is not installed. Install with: yay -S mpvpaper" >&2
        return 1
    fi
    if [[ -z "$video_path" || ! -f "$video_path" ]]; then
        echo "Live wallpaper file not found: $video_path" >&2
        return 1
    fi

    # Ensure hyprpaper cannot sit on top of or block mpvpaper
    pkill -x hyprpaper 2>/dev/null || true

    # Avoid unnecessary restart flicker if mpvpaper is already playing this exact video
    if pgrep -af "^mpvpaper " 2>/dev/null | grep -Fq -- "$video_path"; then
        return 0
    fi

    pkill -x mpvpaper 2>/dev/null || true
    sleep 0.08

    # Run completely stripped of user mpv scripts/OSC (no-config/osc=no/uosc-free),
    # gapless loop-file=inf, direct hardware decoding, and -p -a MAX auto-pause
    # whenever windows cover the wallpaper or are maximized.
    mpvpaper -f -p -a MAX -l background -o "no-config load-scripts=no osc=no osd-level=0 no-osd-bar cursor-autohide=no no-input-default-bindings stop-screensaver=no no-resume-playback no-audio loop-file=inf hwdec=auto-safe profile=fast scale=bilinear dscale=bilinear cscale=bilinear correct-downscaling=no deband=no interpolation=no framedrop=vo panscan=1.0 video-sync=display-desync" '*' "$video_path" >/tmp/mpvpaper.log 2>&1

    sleep 0.20
    pkill -x hyprpaper 2>/dev/null || true
}

restore_from_config() {
    local mode="static"
    local static_path=""
    local live_path=""

    if [[ -f "$CONFIG_JSON" ]]; then
        eval "$(python3 - "$CONFIG_JSON" <<'PY' 2>/dev/null || true
import json, shlex, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as fh:
        data = json.load(fh)
    theme = data.get("theme", {}) if isinstance(data, dict) else {}
    print(f"mode={shlex.quote(str(theme.get('wallpaper_mode', 'static')))}")
    print(f"static_path={shlex.quote(str(theme.get('wallpaper_path', '')))}")
    print(f"live_path={shlex.quote(str(theme.get('live_wallpaper_path', '')))}")
except Exception:
    pass
PY
)"
    fi

    if [[ "$mode" == "live" ]] && command -v mpvpaper >/dev/null 2>&1 && [[ -n "$live_path" && -f "$live_path" ]]; then
        apply_live "$live_path"
    else
        apply_static "$static_path"
    fi
}

cmd="${1:---restore}"
shift || true

case "$cmd" in
    static|--static)
        apply_static "${1:-}"
        ;;
    live|--live)
        apply_live "${1:-}" || true
        ;;
    restore|--restore)
        restore_from_config
        ;;
    *)
        echo "Usage: $0 {static <image>|live <video>|restore}" >&2
        exit 1
        ;;
esac
