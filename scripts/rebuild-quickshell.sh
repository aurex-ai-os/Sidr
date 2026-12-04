#!/usr/bin/env bash
# Rebuild Arch Linux extra/quickshell against the currently installed Qt6 libraries
# to eliminate Qt private ABI mismatch crashes (e.g., built against 6.12.0 on Qt 6.12.1).
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${TMPDIR:-/tmp}/sidr-quickshell-rebuild"
CHECK_ONLY=false
RESTART_SHELL=false
PASS_ARGS=()

for arg in "$@"; do
    case "$arg" in
        --check) CHECK_ONLY=true ;;
        --restart) RESTART_SHELL=true ;;
        *) PASS_ARGS+=("$arg") ;;
    esac
done

detect_qt_versions() {
    local qs_bin="" sys_qt="" built_qt=""
    qs_bin="$(command -v quickshell || true)"
    if [[ -z "$qs_bin" ]]; then
        printf '%s|%s\n' "" ""
        return 1
    fi
    if command -v qtpaths6 >/dev/null 2>&1; then
        sys_qt="$(qtpaths6 --qt-version 2>/dev/null || true)"
    fi
    if [[ -z "$sys_qt" ]] && command -v pacman >/dev/null 2>&1; then
        sys_qt="$(pacman -Q qt6-base 2>/dev/null | awk '{print $2}' | cut -d'-' -f1 || true)"
    fi
    if command -v strings >/dev/null 2>&1; then
        built_qt="$(strings "$qs_bin" 2>/dev/null | grep -E '^6\.[0-9]+\.[0-9]+$' | head -n1 || true)"
    fi
    printf '%s|%s\n' "$built_qt" "$sys_qt"
}

if $CHECK_ONLY; then
    IFS='|' read -r built_qt sys_qt <<<"$(detect_qt_versions || true)"
    if [[ -z "$built_qt" || -z "$sys_qt" ]]; then
        echo "Unable to determine Quickshell vs Qt6 build versions."
        exit 2
    fi
    if [[ "$built_qt" == "$sys_qt" ]]; then
        echo "OK: quickshell built against Qt $built_qt matches installed Qt $sys_qt."
        exit 0
    else
        echo "MISMATCH: quickshell was built against Qt $built_qt, installed qt6-base is $sys_qt."
        exit 1
    fi
fi

if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    echo "Run as your regular desktop user (makepkg invokes sudo only when installing)." >&2
    exit 1
fi

for req in git makepkg pacman; do
    if ! command -v "$req" >/dev/null 2>&1; then
        echo "Missing required build tool: $req" >&2
        exit 1
    fi
done

cleanup() {
    rm -rf "$BUILD_DIR"
}
trap cleanup EXIT INT TERM

rm -rf "$BUILD_DIR"
git clone --depth 1 https://gitlab.archlinux.org/archlinux/packaging/packages/quickshell.git "$BUILD_DIR"
cd "$BUILD_DIR"
makepkg -si --needed "${PASS_ARGS[@]}"

if $RESTART_SHELL && [[ -x "$REPO_ROOT/scripts/dev-shell.sh" ]]; then
    "$REPO_ROOT/scripts/dev-shell.sh" --replace || true
fi
