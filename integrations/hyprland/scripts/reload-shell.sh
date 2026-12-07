#!/usr/bin/env bash
set -euo pipefail

SHELL_QML="$HOME/projects/ai-native-shell/shell/shell.qml"
WALLPAPER_SCRIPT="$HOME/.config/hypr/scripts/set-wallpaper.sh"
LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/sidr-reload-shell.lock"

# Prevent overlapping Super+Shift+R triggers from spawning multiple bars/tabs
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
    exit 0
fi

list_shell_pids() {
    # Match both `quickshell -p .../shell.qml` and instances whose argv became `/usr/bin/quickshell`,
    # excluding zombie processes and standalone Settings/Preview windows.
    ps -C quickshell -o pid=,stat=,args= 2>/dev/null \
        | awk '$2 !~ /^Z/ && $0 !~ /settings-app\.qml|LockscreenPreviewWindow\.qml/ {print $1}' \
        | sort -n || true
}

terminate_pid_list() {
    local sig="$1"
    shift || true
    local p
    for p in "$@"; do
        [[ -n "$p" ]] && kill "-$sig" "$p" 2>/dev/null || true
    done
}

stop_all_bars() {
    pkill -x waybar 2>/dev/null || true
    pkill -x swaync 2>/dev/null || true
    pkill -x swaync-client 2>/dev/null || true
    pkill -f "[s]ystemd-inhibit.*--who=ai-native-shell" 2>/dev/null || true
    if command -v systemctl >/dev/null 2>&1; then
        systemctl --user stop swaync.service >/dev/null 2>&1 || true
    fi

    local -a qs_pids=()
    mapfile -t qs_pids < <(list_shell_pids)
    if (( ${#qs_pids[@]} > 0 )); then
        terminate_pid_list TERM "${qs_pids[@]}"
        local i
        for i in $(seq 1 20); do
            sleep 0.1
            mapfile -t qs_pids < <(list_shell_pids)
            (( ${#qs_pids[@]} == 0 )) && break
        done
        if (( ${#qs_pids[@]} > 0 )); then
            terminate_pid_list KILL "${qs_pids[@]}"
            sleep 0.15
        fi
    fi
}

enforce_single_bar() {
    local -a qs_pids=()
    mapfile -t qs_pids < <(list_shell_pids)
    if (( ${#qs_pids[@]} > 1 )); then
        local keep="${qs_pids[-1]}"
        local -a extras=()
        local p
        for p in "${qs_pids[@]}"; do
            [[ "$p" != "$keep" ]] && extras+=("$p")
        done
        terminate_pid_list TERM "${extras[@]}"
        sleep 0.35
        for p in "${extras[@]}"; do
            kill -0 "$p" 2>/dev/null && kill -KILL "$p" 2>/dev/null || true
        done
    fi
    pkill -x waybar 2>/dev/null || true
    pkill -x swaync 2>/dev/null || true
}

stop_all_bars

hyprctl reload >/dev/null 2>&1 || true

# Re-clean in case Hyprland reload spawned a bar or notification daemon
stop_all_bars

if [ -x "$WALLPAPER_SCRIPT" ]; then
    "$WALLPAPER_SCRIPT" --restore </dev/null >/dev/null 2>&1 9>&- || true
elif ! pgrep -x mpvpaper >/dev/null 2>&1; then
    pkill -x hyprpaper 2>/dev/null || true
    setsid -f hyprpaper </dev/null >/dev/null 2>&1 9>&-
fi

if [ -f "$SHELL_QML" ] && command -v quickshell >/dev/null 2>&1; then
    # Close FD 9 so quickshell does not inherit the reload lockfile descriptor
    setsid -f quickshell -p "$SHELL_QML" </dev/null >/tmp/ai-native-shell.log 2>&1 9>&-

    notif_ready=false
    for _ in $(seq 1 20); do
        sleep 0.15
        enforce_single_bar
        if command -v busctl >/dev/null 2>&1; then
            owner="$(busctl --user get-name-owner org.freedesktop.Notifications 2>/dev/null || true)"
            if [[ -n "$owner" ]] && ! pgrep -x swaync >/dev/null 2>&1; then
                notif_ready=true
                break
            fi
        fi
    done

    enforce_single_bar
    if $notif_ready && command -v notify-send >/dev/null 2>&1; then
        notify-send -i sidr "Hyprland Shell" "Reloaded Hyprland, Sidr Shell, and Wallpaper." </dev/null >/dev/null 2>&1 9>&- || true
    fi
else
    setsid -f waybar </dev/null >/dev/null 2>&1 9>&-
    setsid -f swaync </dev/null >/dev/null 2>&1 9>&-
    sleep 0.4
    notify-send -i sidr "Hyprland Shell" "Reloaded Hyprland, Waybar, SwayNC, and Wallpaper." </dev/null >/dev/null 2>&1 9>&- || true
fi
