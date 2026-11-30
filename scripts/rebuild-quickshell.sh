#!/usr/bin/env bash
# Rebuild Arch Linux extra/quickshell against the currently installed Qt6 libraries
# to eliminate Qt private ABI mismatch crashes (e.g., built against 6.12.0 on Qt 6.12.1).
set -euo pipefail

if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    echo "Run as your regular desktop user (makepkg invokes sudo only when installing)." >&2
    exit 1
fi

BUILD_DIR="${TMPDIR:-/tmp}/sidr-quickshell-rebuild"
rm -rf "$BUILD_DIR"
git clone --depth 1 https://gitlab.archlinux.org/archlinux/packaging/packages/quickshell.git "$BUILD_DIR"
cd "$BUILD_DIR"
makepkg -si --needed "$@"
