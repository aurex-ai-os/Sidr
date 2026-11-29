#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_DIR="${SIDR_PLUGIN_DIR:-${HOME}/.local/share/hyprland-sidr}"

if ! command -v g++ >/dev/null 2>&1; then
    echo "error: g++ not found (install gcc / base-devel to build sidr-minimize)" >&2
    exit 1
fi

if ! pkg-config --exists hyprland 2>/dev/null; then
    echo "error: hyprland development headers not found (pkg-config hyprland missing)" >&2
    exit 1
fi

make -C "${SCRIPT_DIR}" install INSTALL_DIR="${INSTALL_DIR}"
echo "Installed ${INSTALL_DIR}/libsidr-minimize.so"
