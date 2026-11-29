#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
APP_QML="$REPO_ROOT/shell/settings-app.qml"
TAB_FILE="${XDG_CACHE_HOME:-$HOME/.cache}/ai-native-shell/settings-tab.txt"
REQ_TAB="${1:-}"

if [[ -n "$REQ_TAB" ]]; then
    mkdir -p "$(dirname "$TAB_FILE")"
    printf '%s' "$REQ_TAB" > "$TAB_FILE"
fi

existing_addr=$(hyprctl clients -j 2>/dev/null | python3 -c '
import json, sys
for c in json.load(sys.stdin):
    if c.get("title") in ("Sidr Settings", "Shell Settings"):
        print(c.get("address", ""))
        break
' 2>/dev/null || true)

if [[ -n "$existing_addr" ]]; then
    active_ws=$(hyprctl activeworkspace -j 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin).get("id", 1))' 2>/dev/null || echo 1)
    win_ws=$(hyprctl clients -j 2>/dev/null | python3 -c '
import json, sys
addr = sys.argv[1]
for c in json.load(sys.stdin):
    if c.get("address") == addr:
        print((c.get("workspace") or {}).get("name", ""))
        break
' "$existing_addr" 2>/dev/null || true)
    if [[ "$win_ws" == special:minimized* ]]; then
        hyprctl dispatch "hl.dsp.window.move({ workspace = \"$active_ws\", window = \"address:$existing_addr\" })" >/dev/null 2>&1 || true
    fi
    hyprctl dispatch "hl.dsp.focus({ window = \"address:$existing_addr\" })" >/dev/null 2>&1 || true
    hyprctl dispatch "hl.dsp.window.alter_zorder({ mode = \"top\", window = \"address:$existing_addr\" })" >/dev/null 2>&1 || true
    exit 0
fi

export AI_SHELL_SETTINGS_TAB="$REQ_TAB"
setsid -f quickshell -p "$APP_QML" >/tmp/ai-native-shell-settings.log 2>&1
