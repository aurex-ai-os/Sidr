#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SHELL_QML="$REPO_ROOT/shell/shell.qml"
SECTION="${1:-home}"

if command -v quickshell >/dev/null 2>&1 && [[ -f "$SHELL_QML" ]]; then
    if quickshell ipc -p "$SHELL_QML" call shell openStoreSection "$SECTION" >/dev/null 2>&1; then
        exit 0
    fi
fi

exec "$REPO_ROOT/bin/sidr" store library
