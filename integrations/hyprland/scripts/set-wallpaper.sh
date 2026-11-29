#!/usr/bin/env bash
set -euo pipefail

CONFIG_JSON="${XDG_CONFIG_HOME:-$HOME/.config}/ai-native-shell/config.json"
HYPRPAPER_CONF="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprpaper.conf"

apply_static() {
    local img_path="${1:-}"
    if [[ -z "$img_path" || ! -f "$img_path" ]]; then
        img_path=$(awk -F'=' '/^[[:space:]]*path[[:space:]]*=/ {gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2; exit}' "$HYPRPAPER_CONF" 2>/dev/null || true)
    fi

    pkill -x mpvpaper 2>/dev/null || true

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
        sleep 0.35
    fi

    if [[ -n "$img_path" && -f "$img_path" ]]; then
        hyprctl hyprpaper wallpaper ",$img_path,cover" >/dev/null 2>&1 || true
    fi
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

    pkill -x hyprpaper 2>/dev/null || true
    pkill -x mpvpaper 2>/dev/null || true
    sleep 0.1

    setsid -f mpvpaper -o "no-audio --loop-playlist --hwdec=auto --panscan=1.0" '*' "$video_path" >/tmp/mpvpaper.log 2>&1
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
        echo "Usage: $0 {static <image>|live <video>|--restore}" >&2
        exit 2
        ;;
esac
