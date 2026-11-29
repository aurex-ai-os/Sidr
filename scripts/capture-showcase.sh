#!/usr/bin/env bash
# Sidr (ai-native-shell) — Automated High-Resolution Showcase Capture
# Captures crisp 24-bit PNG screenshots into assets/screenshots/ using grim + Hyprland IPC.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$REPO_ROOT/assets/screenshots"
SHELL_QML="$REPO_ROOT/shell/shell.qml"
INCLUDE_LOCK=false
WAIT_SEC="${SHOWCASE_WAIT:-0.75}"

for arg in "$@"; do
    case "$arg" in
        --include-lock) INCLUDE_LOCK=true ;;
        -h|--help)
            cat <<EOF
Usage: ./scripts/capture-showcase.sh [--include-lock]

Captures crisp native-resolution PNGs into assets/screenshots/:
  01-desktop-overview.png     Desktop wallpaper, widgets, TopPanel & Dock
  02-dynamic-notch-bento.png  Expanded Noctalia-style Bento Dynamic Notch
  03-mission-control.png      Super + Tab Mission Control live ScreencopyView grid
  04-settings-hub.png         Standalone Sidr Settings FloatingWindow
  05-lockscreen.png           Native WlSessionLock + PAM screen (only with --include-lock)
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

mkdir -p "$OUT_DIR"

if [[ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] || [[ -z "${WAYLAND_DISPLAY:-}" ]]; then
    cat <<EOF
[INFO] Headless or non-Hyprland environment detected.
To generate live showcase PNGs inside a running Sidr + Hyprland session:
  1. Launch shell:   ./scripts/dev-shell.sh --replace
  2. Capture shots:  ./scripts/capture-showcase.sh
  3. Include lock:   ./scripts/capture-showcase.sh --include-lock
Target directory created cleanly: $OUT_DIR
EOF
    exit 0
fi

for cmd in grim hyprctl jq quickshell; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Error: required tool '$cmd' not found in PATH." >&2
        exit 1
    fi
done

orig_ws="$(hyprctl activeworkspace -j | jq -r '.id // 1')"
mon_geom="$(hyprctl monitors -j | jq -r '[.[] | select(.focused == true)][0] // .[0] | "\(.x // 0) \(.y // 0) \(.width // 1920) \(.height // 1080)"')"
read -r mon_x mon_y mon_w mon_h <<< "$mon_geom"
center_x=$(( mon_x + mon_w / 2 ))
notch_y=$(( mon_y + 22 ))
rest_x=$(( mon_x + mon_w / 2 ))
rest_y=$(( mon_y + mon_h / 2 ))

# Use an empty workspace (9) briefly for clean desktop + Dynamic Notch captures
empty_ws=9

cleanup() {
    quickshell ipc -p "$SHELL_QML" call shell setNotchOpen false >/dev/null 2>&1 || true
    quickshell ipc -p "$SHELL_QML" call shell closeOverview >/dev/null 2>&1 || true
    quickshell ipc -p "$SHELL_QML" call shell closeLauncher >/dev/null 2>&1 || true
    pkill -f '[s]ettings-app.qml' >/dev/null 2>&1 || true
    hyprctl dispatch "hl.dsp.focus({ workspace = $orig_ws })" >/dev/null 2>&1 || hyprctl dispatch "workspace $orig_ws" >/dev/null 2>&1 || true
}
trap cleanup EXIT INT TERM

echo "==> Capturing Sidr showcase PNGs to $OUT_DIR ..."

# 1. Clean Desktop + Widgets + TopPanel
hyprctl dispatch "hl.dsp.focus({ workspace = $empty_ws })" >/dev/null 2>&1 || hyprctl dispatch "workspace $empty_ws" >/dev/null 2>&1
hyprctl dispatch movecursor "$rest_x" "$rest_y" >/dev/null 2>&1 || true
sleep "$WAIT_SEC"
grim -t png "$OUT_DIR/01-desktop-overview.png"
echo "  [OK] 01-desktop-overview.png"

# 2. Expanded Dynamic Notch Bento Control Center
quickshell ipc -p "$SHELL_QML" call shell setNotchOpen true >/dev/null 2>&1
sleep "$WAIT_SEC"
grim -t png "$OUT_DIR/02-dynamic-notch-bento.png"
quickshell ipc -p "$SHELL_QML" call shell setNotchOpen false >/dev/null 2>&1
sleep 0.3
echo "  [OK] 02-dynamic-notch-bento.png"

# 3. Standalone Sidr Settings Hub (over clean wallpaper)
"$REPO_ROOT/scripts/open-settings.sh" >/dev/null 2>&1
sleep 1.1
grim -t png "$OUT_DIR/04-settings-hub.png"
pkill -f '[s]ettings-app.qml' >/dev/null 2>&1 || true
sleep 0.25
echo "  [OK] 04-settings-hub.png"

# Return to user workspace for populated Mission Control
hyprctl dispatch "hl.dsp.focus({ workspace = $orig_ws })" >/dev/null 2>&1 || hyprctl dispatch "workspace $orig_ws" >/dev/null 2>&1
sleep 0.45

# 4. Mission Control Workspace & Window Overview
quickshell ipc -p "$SHELL_QML" call shell openOverview >/dev/null 2>&1
sleep "$WAIT_SEC"
grim -t png "$OUT_DIR/03-mission-control.png"
quickshell ipc -p "$SHELL_QML" call shell closeOverview >/dev/null 2>&1
sleep 0.25
echo "  [OK] 03-mission-control.png"

# 5. Lock Screen (interactive only when --include-lock is explicitly requested)
if $INCLUDE_LOCK; then
    echo "  [INFO] Engaging LockScreen for 05-lockscreen.png (unlock with your password afterwards)..."
    quickshell ipc -p "$SHELL_QML" call shell lockScreen >/dev/null 2>&1 || true
    sleep 1.0
    if grim -t png "$OUT_DIR/05-lockscreen.png" 2>/dev/null; then
        echo "  [OK] 05-lockscreen.png"
    else
        echo "  [WARN] Compositor blocked grim while WlSessionLock is active."
    fi
else
    echo "  [SKIP] 05-lockscreen.png skipped cleanly (pass --include-lock to capture live PAM lock surface)."
fi

echo "==> Showcase capture finished."
