#!/usr/bin/env bash
# sync-sddm-avatar.sh — Sync a user's profile avatar (and optionally Sidr SDDM theme)
# so SDDM displays it even when $HOME is mode 0700.
set -euo pipefail

TARGET_USER="${1:-${SUDO_USER:-${USER:-}}}"
SRC_IMAGE="${2:-}"
THEME_SRC="${3:-}"

if [[ -z "$TARGET_USER" ]]; then
    echo "Usage: $0 <username> <image_path> [sddm_theme_src_dir]" >&2
    exit 1
fi

if [[ -z "$SRC_IMAGE" || ! -f "$SRC_IMAGE" ]]; then
    echo "Source image not found: $SRC_IMAGE" >&2
    exit 1
fi

SDDM_FACES_DIR="/usr/share/sddm/faces"
SDDM_THEME_DST="/usr/share/sddm/themes/sidr"
ACCOUNTS_ICONS_DIR="/var/lib/AccountsService/icons"

mkdir -p "$SDDM_FACES_DIR"

install_managed_avatar() {
    local target="$1"
    if [[ -e "$target" || -L "$target" ]]; then
        if [[ -f "$target.sidr-managed" ]]; then
            : # Already managed by Sidr; retain the original backup.
        elif [[ ! -e "$target.sidr-backup" && ! -L "$target.sidr-backup" ]]; then
            cp -a "$target" "$target.sidr-backup"
        else
            echo "Refusing to replace unmarked avatar $target because a backup already exists." >&2
            return 1
        fi
    fi
    install -m 0644 "$SRC_IMAGE" "$target"
    touch "$target.sidr-managed"
}

install_managed_avatar "$SDDM_FACES_DIR/${TARGET_USER}.face.icon"

if [[ -d "$SDDM_THEME_DST" ]]; then
    mkdir -p "$SDDM_THEME_DST/assets"
    install -m 0644 "$SRC_IMAGE" "$SDDM_THEME_DST/assets/user-${TARGET_USER}.face"
    if [[ -n "$THEME_SRC" && -f "$THEME_SRC/Main.qml" ]]; then
        install -m 0644 "$THEME_SRC/Main.qml" "$SDDM_THEME_DST/Main.qml"
    fi
fi

if [[ -d "$ACCOUNTS_ICONS_DIR" ]]; then
    install_managed_avatar "$ACCOUNTS_ICONS_DIR/${TARGET_USER}"
fi

echo "Synced avatar for $TARGET_USER to $SDDM_FACES_DIR/${TARGET_USER}.face.icon"
