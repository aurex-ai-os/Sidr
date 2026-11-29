#!/usr/bin/env bash
# Start Sidr's lightweight event-driven Wayland clipboard watcher if not already running.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
RECORDER="$SCRIPT_DIR/sidr-clipboard.py"

if ! command -v wl-paste >/dev/null 2>&1; then
    exit 0
fi

if pgrep -f "wl-paste.*sidr-clipboard\.py" >/dev/null 2>&1; then
    exit 0
fi

nohup wl-paste --watch python3 "$RECORDER" --record >/dev/null 2>&1 &
