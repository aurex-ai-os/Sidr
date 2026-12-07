#!/usr/bin/env bash
# Sidr (ai-native-shell) — Environment Health Check & Self-Healing Doctor
set -u

REPO_ROOT="$(cd -- "$(dirname -- "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"

FIX_MODE=false
AUTO_YES=false
DRY_RUN=false

usage() {
    cat <<EOF
Usage: $(basename "$0") [--fix] [--yes | -y] [--dry-run]

Checks Sidr environment health (read-only by default).
  --fix       Repair missing dirs, symlinks, Hyprland source, .exe MIME, conflicts & deps
  --yes, -y   Auto-accept repair & required package prompts during --fix
  --dry-run   Preview --fix actions without modifying files or packages
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --fix)     FIX_MODE=true; shift ;;
        --yes|-y)  AUTO_YES=true; shift ;;
        --dry-run) DRY_RUN=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *)         echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

if [[ -t 1 ]]; then
    C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'
    C_GREEN=$'\033[38;5;150m'; C_YELLOW=$'\033[38;5;222m'
    C_RED=$'\033[38;5;211m'; C_BLUE=$'\033[38;5;117m'
else
    C_RESET=""; C_BOLD=""; C_DIM=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_BLUE=""
fi

PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0
DISTRO_FAMILY="unknown"
DISTRO_NAME="Linux"
MISSING_PKGS=()
CONFLICT_NOTIFIERS=()
NEEDS_DIRS=false
NEEDS_SYMLINKS=false
NEEDS_HYPR_SOURCE=false
NEEDS_EXE_MIME=false
NEEDS_BINFMT=false

if [[ -e /etc/NIXOS ]] || command -v nixos-rebuild >/dev/null 2>&1; then
    DISTRO_FAMILY="nixos"
    DISTRO_NAME="NixOS"
elif [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    source /etc/os-release
    DISTRO_NAME="${PRETTY_NAME:-${ID:-Linux}}"
    combined="${ID:-} ${ID_LIKE:-}"
    case "${combined,,}" in
        *arch*|*garuda*|*cachyos*|*endeavouros*|*manjaro*) DISTRO_FAMILY="arch" ;;
        *fedora*)                                           DISTRO_FAMILY="fedora" ;;
        *ubuntu*|*pop*|*mint*)                              DISTRO_FAMILY="ubuntu" ;;
        *debian*)                                           DISTRO_FAMILY="debian" ;;
        *opensuse*|*suse*)                                  DISTRO_FAMILY="opensuse" ;;
        *void*)                                             DISTRO_FAMILY="void" ;;
    esac
fi

map_pkg() {
    local pkg="$1"
    case "$DISTRO_FAMILY:$pkg" in
        arch:python)                      echo "python" ;;
        fedora:python|ubuntu:python|debian:python|opensuse:python|void:python|nixos:python) echo "python3" ;;
        fedora:glib2|opensuse:glib2)      echo "glib2" ;;
        ubuntu:glib2|debian:glib2)        echo "libglib2.0-bin" ;;
        void:glib2)                       echo "glib" ;;
        nixos:glib2)                      echo "glib" ;;
        fedora:imagemagick|opensuse:imagemagick|void:imagemagick) echo "ImageMagick" ;;
        fedora:inter-font)                echo "rsms-inter-fonts" ;;
        ubuntu:inter-font|debian:inter-font) echo "fonts-inter" ;;
        opensuse:inter-font)              echo "inter-fonts" ;;
        void:inter-font)                  echo "font-inter" ;;
        nixos:inter-font)                 echo "inter" ;;
        fedora:ttf-jetbrains-mono-nerd|opensuse:ttf-jetbrains-mono-nerd) echo "jetbrains-mono-fonts" ;;
        ubuntu:ttf-jetbrains-mono-nerd|debian:ttf-jetbrains-mono-nerd) echo "fonts-jetbrains-mono" ;;
        nixos:ttf-jetbrains-mono-nerd)    echo "nerd-fonts.jetbrains-mono" ;;
        fedora:bluez-utils|opensuse:bluez-utils|ubuntu:bluez-utils|debian:bluez-utils) echo "bluez" ;;
        fedora:python-gobject|opensuse:python-gobject|void:python-gobject) echo "python3-gobject" ;;
        ubuntu:python-gobject|debian:python-gobject) echo "python3-gi" ;;
        nixos:python-gobject) echo "python3Packages.pygobject3" ;;
        fedora:breeze-icons|ubuntu:breeze-icons|debian:breeze-icons) echo "breeze-icon-theme" ;;
        opensuse:breeze-icons) echo "breeze5-icons" ;;
        nixos:breeze-icons) echo "kdePackages.breeze-icons" ;;
        fedora:wine-gecko)                echo "mingw32-wine-gecko mingw64-wine-gecko" ;;
        arch:7z|opensuse:7z|void:7z)      echo "7zip" ;;
        fedora:7z)                        echo "p7zip-plugins" ;;
        ubuntu:7z|debian:7z)              echo "p7zip-full" ;;
        nixos:7z)                         echo "p7zip" ;;
        arch:ttf-liberation)              echo "ttf-liberation" ;;
        fedora:ttf-liberation)            echo "liberation-sans-fonts" ;;
        ubuntu:ttf-liberation|debian:ttf-liberation) echo "fonts-liberation2" ;;
        opensuse:ttf-liberation)          echo "liberation-fonts" ;;
        void:ttf-liberation)              echo "liberation-fonts-ttf" ;;
        nixos:ttf-liberation)             echo "liberation_ttf" ;;
        *)                                echo "$pkg" ;;
    esac
}

fix_cmd_for() {
    local pkg
    pkg="$(map_pkg "$1")"
    case "$DISTRO_FAMILY" in
        arch)          echo "sudo pacman -S --needed $pkg   (or paru/yay -S $pkg)" ;;
        fedora)        echo "sudo dnf install $pkg" ;;
        ubuntu|debian) echo "sudo apt install $pkg" ;;
        opensuse)      echo "sudo zypper install $pkg" ;;
        void)          echo "sudo xbps-install -S $pkg" ;;
        nixos)         echo "nix profile install nixpkgs#$pkg" ;;
        *)             echo "Install '$pkg' via your package manager or run ./install.sh --deps-only" ;;
    esac
}

add_missing_pkg() {
    local mapped p
    mapped="$(map_pkg "$1")"
    for p in $mapped; do
        [[ " ${MISSING_PKGS[*]} " != *" $p "* ]] && MISSING_PKGS+=("$p")
    done
}

report_ok()   { PASS_COUNT=$((PASS_COUNT + 1)); printf "  %s[OK]%s   %-26s %s\n" "$C_GREEN" "$C_RESET" "$1" "$2"; }
report_warn() { WARN_COUNT=$((WARN_COUNT + 1)); printf "  %s[WARN]%s %-26s %s\n" "$C_YELLOW" "$C_RESET" "$1" "$2"; }
report_fix()  { FAIL_COUNT=$((FAIL_COUNT + 1)); printf "  %s[FIX]%s  %-26s %s\n         -> %s\n" "$C_RED" "$C_RESET" "$1" "$2" "$3"; }

check_bin() {
    local label="$1"
    local bin="$2"
    local pkg="$3"
    local required="${4:-true}"
    if command -v "$bin" >/dev/null 2>&1; then
        report_ok "$label" "$(command -v "$bin")"
    elif [[ "$required" == "true" ]]; then
        add_missing_pkg "$pkg"
        report_fix "$label" "Missing binary '$bin'" "$(fix_cmd_for "$pkg")"
    else
        report_warn "$label" "Optional '$bin' not installed ($(fix_cmd_for "$pkg"))"
    fi
}

run_action() {
    if $DRY_RUN; then
        printf "  %s[DRY-RUN]%s %s\n" "$C_DIM" "$C_RESET" "$*"
        return 0
    fi
    "$@"
}

prompt_yn() {
    local prompt_text="$1"
    local default_yes="$2"
    if $AUTO_YES; then
        [[ "$default_yes" == "true" ]] && return 0 || return 1
    fi
    if $DRY_RUN || [[ ! -t 0 ]]; then
        [[ "$default_yes" == "true" ]] && return 0 || return 1
    fi
    local reply=""
    printf "  %s" "$prompt_text"
    read -r reply || reply=""
    case "${reply,,}" in
        y|yes) return 0 ;;
        n|no)  return 1 ;;
        *)     [[ "$default_yes" == "true" ]] && return 0 || return 1 ;;
    esac
}

run_audit() {
    PASS_COUNT=0
    WARN_COUNT=0
    FAIL_COUNT=0
    MISSING_PKGS=()
    CONFLICT_NOTIFIERS=()
    NEEDS_DIRS=false
    NEEDS_SYMLINKS=false
    NEEDS_HYPR_SOURCE=false
    NEEDS_EXE_MIME=false
    NEEDS_BINFMT=false
    NEEDS_PREFIX_REFRESH=false
    NEEDS_GPU_RUNTIMES=false
    NEEDS_QUICKSHELL_REBUILD=false

    printf "%s%sSidr (ai-native-shell) Doctor — %s%s\n\n" "$C_BOLD" "$C_BLUE" "$DISTRO_NAME" "$C_RESET"

    echo "${C_BOLD}1. Wayland Compositor & Session${C_RESET}"
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        report_ok "Hyprland Session" "HYPRLAND_INSTANCE_SIGNATURE active"
    else
        report_warn "Hyprland Session" "No active HYPRLAND_INSTANCE_SIGNATURE (running headless or outside Hyprland)"
    fi
    if command -v hyprctl >/dev/null 2>&1; then
        local hver
        hver="$(hyprctl version 2>/dev/null | head -n1 || echo "installed")"
        report_ok "hyprctl" "${hver:-present}"
    else
        add_missing_pkg "hyprland"
        report_fix "hyprctl" "Hyprland CLI missing" "$(fix_cmd_for hyprland)"
    fi

    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && hyprctl plugins list 2>/dev/null | grep -q "sidr-minimize"; then
        report_ok "Plugin: sidr-minimize" "Loaded (native Genie minimize active)"
    elif [[ -f "$HOME/.local/share/hyprland-sidr/libsidr-minimize.so" ]]; then
        report_warn "Plugin: sidr-minimize" "Built at ~/.local/share/hyprland-sidr/libsidr-minimize.so (reload Hyprland to activate)"
    else
        report_warn "Plugin: sidr-minimize" "Not built yet (fallback special:minimized active; run integrations/hyprland/plugins/sidr-minimize/build.sh)"
    fi

    if [[ ! -f "$HOME/.config/hypr/hyprland.lua" ]] && [[ -f "$HOME/.config/hypr/hyprland.conf" ]]; then
        if grep -Eq 'source\s*=\s*.*(ai-native-shell|sidr)/main\.conf' "$HOME/.config/hypr/hyprland.conf"; then
            report_ok "Hyprland Drop-In" "Sourced in ~/.config/hypr/hyprland.conf"
        else
            NEEDS_HYPR_SOURCE=true
            report_fix "Hyprland Drop-In" "Missing source = .../main.conf in ~/.config/hypr/hyprland.conf" "Run: ./scripts/doctor.sh --fix"
        fi
    fi

    echo
    echo "${C_BOLD}2. Quickshell & QML Modules${C_RESET}"
    if command -v quickshell >/dev/null 2>&1; then
        local qver_raw="" qver="" qs_bin="" sys_qt="" built_qt=""
        qs_bin="$(command -v quickshell)"
        qver_raw="$(quickshell --version 2>&1 || true)"
        qver="$(printf '%s\n' "$qver_raw" | grep -v -E 'without rebuilding the package|ABI|mismatch' | head -n1 || echo "present")"
        report_ok "quickshell" "${qver:-present}"
        if command -v qtpaths6 >/dev/null 2>&1; then
            sys_qt="$(qtpaths6 --qt-version 2>/dev/null || true)"
        fi
        if [[ -z "$sys_qt" ]] && command -v pacman >/dev/null 2>&1; then
            sys_qt="$(pacman -Q qt6-base 2>/dev/null | awk '{print $2}' | cut -d'-' -f1 || true)"
        fi
        if command -v strings >/dev/null 2>&1; then
            built_qt="$(strings "$qs_bin" 2>/dev/null | grep -E '^6\.[0-9]+\.[0-9]+$' | head -n1 || true)"
        fi
        if printf '%s\n' "$qver_raw" | grep -qi "without rebuilding the package" || { [[ -n "$built_qt" && -n "$sys_qt" && "$built_qt" != "$sys_qt" ]]; }; then
            NEEDS_QUICKSHELL_REBUILD=true
            report_warn "quickshell Qt ABI" "Built against Qt ${built_qt:-older}, installed Qt is ${sys_qt:-newer} — can cause SEGV crashes (run ./scripts/rebuild-quickshell.sh)"
        fi
    else
        add_missing_pkg "quickshell"
        report_fix "quickshell" "Quickshell binary not found" "$(fix_cmd_for quickshell)"
    fi

    local qmod
    for qmod in "Quickshell/Wayland" "Quickshell/Hyprland" "Quickshell/Services/Pam" "Quickshell/Services/Mpris" "QtQuick/Effects" "QtQuick/Shapes" "QtQuick/Controls" "QtQuick/Dialogs" "QtMultimedia" "Qt/labs/folderlistmodel"; do
        if [[ -d "/usr/lib/qt6/qml/$qmod" || -d "/usr/lib64/qt6/qml/$qmod" ]]; then
            report_ok "QML: $qmod" "Available"
        else
            report_warn "QML: $qmod" "Not found under /usr/lib{,64}/qt6/qml/"
        fi
    done

    if command -v qmllint >/dev/null 2>&1; then
        if qmllint "$REPO_ROOT/shell/themes/Tokens.qml" "$REPO_ROOT/shell/components/StyledRect.qml" "$REPO_ROOT/shell/modules/desktop/DesktopOpenWithModal.qml" >/dev/null 2>&1; then
            report_ok "qmllint Core Check" "Tokens.qml, StyledRect.qml & DesktopOpenWithModal.qml clean"
        else
            report_warn "qmllint Core Check" "Notices reported on core QML files"
        fi
    else
        report_warn "qmllint" "Optional Qt6 QML linter not installed"
    fi

    echo
    echo "${C_BOLD}3. Portals, Audio, Capture & Tools${C_RESET}"
    if [[ -x /usr/lib/xdg-desktop-portal-hyprland || -x /usr/libexec/xdg-desktop-portal-hyprland ]] || pgrep -x xdg-desktop-portal-hyprland >/dev/null 2>&1; then
        report_ok "Portal (Hyprland)" "xdg-desktop-portal-hyprland present"
    else
        add_missing_pkg "xdg-desktop-portal-hyprland"
        report_fix "Portal (Hyprland)" "xdg-desktop-portal-hyprland missing" "$(fix_cmd_for xdg-desktop-portal-hyprland)"
    fi

    local svc
    for svc in dunst mako swaync fnott; do
        if pgrep -x "$svc" >/dev/null 2>&1 || { command -v systemctl >/dev/null 2>&1 && systemctl --user is-enabled "${svc}.service" >/dev/null 2>&1; }; then
            CONFLICT_NOTIFIERS+=("$svc")
        fi
    done
    if (( ${#CONFLICT_NOTIFIERS[@]} == 0 )); then
        report_ok "Notification Daemon" "No conflicting daemons (${CONFLICT_NOTIFIERS[*]:-clean})"
    else
        report_fix "Notification Daemon" "Conflicting daemon(s): ${CONFLICT_NOTIFIERS[*]}" "Run: ./scripts/doctor.sh --fix"
    fi

    check_bin "PipeWire Audio"        "wpctl"         "wireplumber"    true
    check_bin "NetworkManager"        "nmcli"         "networkmanager" false
    check_bin "Clipboard"             "wl-copy"       "wl-clipboard"   true
    check_bin "Clipboard History"     "cliphist"      "cliphist"       false
    check_bin "Screenshot (grim)"     "grim"          "grim"           true
    check_bin "Region Select"         "slurp"         "slurp"          true
    check_bin "HD Crop (ImageMagick)" "magick"        "imagemagick"    true
    check_bin "Screen Recorder"       "wf-recorder"   "wf-recorder"    false
    check_bin "OCR (Tesseract)"       "tesseract"     "tesseract"      false
    check_bin "Media Control"         "playerctl"     "playerctl"      false
    check_bin "JSON CLI"              "jq"            "jq"             true
    check_bin "Live Video Wallpapers" "mpvpaper"      "mpvpaper"       false
    check_bin "Night Light (LUT)"     "hyprsunset"    "hyprsunset"     false
    check_bin "Brightness Control"    "brightnessctl" "brightnessctl"  false
    check_bin "Bluetooth CLI"         "bluetoothctl"  "bluez-utils"    false
    check_bin "KDE Connect CLI"       "kdeconnect-cli" "kdeconnect"    false
    check_bin "Pacman (Parcel)"       "pacman"        "pacman"         false
    check_bin "Desktop Trash/Launch"  "gio"           "glib2"          true
    check_bin "XDG MIME Tools"        "xdg-mime"      "xdg-utils"      true
    check_bin "Browse File Picker"    "kdialog"       "kdialog"        false
    check_bin "Desktop Compress"      "zip"           "zip"            false
    check_bin "Spotlight (ripgrep)"   "rg"            "ripgrep"        false
    check_bin "Spotlight PDF Preview" "pdftoppm"      "poppler"        false
    check_bin "Color Picker"          "hyprpicker"    "hyprpicker"     false
    check_bin "Python 3 (AI Backend)" "python3"       "python"         true
    check_bin "Ollama (Local LLM)"    "ollama"        "ollama"         false

    if command -v python3 >/dev/null 2>&1 && python3 -c "import gi; gi.require_version('Gio', '2.0'); from gi.repository import Gio" >/dev/null 2>&1; then
        report_ok "Desktop MIME Icons (Gio)" "PyGObject Gio available (fast MIME & file-type icon lookup)"
    else
        report_warn "Desktop MIME Icons (Gio)" "PyGObject Gio not found; using extension fallback ($(fix_cmd_for python-gobject))"
    fi

    if [[ -d /usr/share/icons/breeze || -d /usr/share/icons/breeze-dark || -d /usr/share/icons/Papirus ]]; then
        report_ok "XDG Icon Theme" "Breeze / Papirus MIME icons available"
    else
        report_warn "XDG Icon Theme" "No breeze/Papirus icon theme found ($(fix_cmd_for breeze-icons))"
    fi

    if [[ -d "$HOME/.config/sidr" && -d "$HOME/.local/share/sidr" && -d "$HOME/.local/share/sidr/icons" && -d "$HOME/.local/bin" && -d "$HOME/.local/share/applications" ]]; then
        report_ok "Sidr State Dirs" "~/.config/sidr & ~/.local/share/sidr (+ icons) present"
    else
        NEEDS_DIRS=true
        report_fix "Sidr State Dirs" "Missing ~/.config/sidr, ~/.local/share/sidr(/icons), or ~/.local/bin" "Run: ./scripts/doctor.sh --fix"
    fi

    if [[ -L "$HOME/.local/bin/sidr" && -x "$HOME/.local/bin/sidr" ]]; then
        report_ok "Sidr AI CLI" "$HOME/.local/bin/sidr"
    elif command -v sidr >/dev/null 2>&1; then
        report_ok "Sidr AI CLI" "$(command -v sidr)"
    else
        NEEDS_SYMLINKS=true
        report_fix "Sidr AI CLI" "Missing ~/.local/bin/sidr symlink" "Run: ./scripts/doctor.sh --fix"
    fi

    if [[ -x "$REPO_ROOT/services/.venv/bin/python" ]] && "$REPO_ROOT/services/.venv/bin/python" -c "import pydantic_ai" >/dev/null 2>&1; then
        local pai_ver
        pai_ver="$("$REPO_ROOT/services/.venv/bin/python" -c "import pydantic_ai; print(getattr(pydantic_ai, '__version__', 'v2'))" 2>/dev/null || echo "v2")"
        report_ok "Pydantic AI V2 Engine" "services/.venv ($pai_ver)"
    else
        report_warn "Pydantic AI V2 Engine" "Optional runtime not in services/.venv (stdlib offline fallback active)"
    fi

    echo
    echo "${C_BOLD}4. Typography & Shell Files${C_RESET}"
    if command -v fc-list >/dev/null 2>&1; then
        if fc-list : family 2>/dev/null | grep -qi "Inter"; then
            report_ok "Font: Inter" "Installed"
        else
            add_missing_pkg "inter-font"
            report_fix "Font: Inter" "Missing Inter font" "$(fix_cmd_for inter-font)"
        fi
        if fc-list : family 2>/dev/null | grep -qi "JetBrainsMono Nerd"; then
            report_ok "Font: JetBrainsMono NF" "Installed"
        else
            add_missing_pkg "ttf-jetbrains-mono-nerd"
            report_fix "Font: JetBrainsMono NF" "Missing JetBrainsMono Nerd Font" "$(fix_cmd_for ttf-jetbrains-mono-nerd)"
        fi
    fi

    local f
    for f in \
        "$REPO_ROOT/shell/shell.qml" \
        "$REPO_ROOT/shell/settings-app.qml" \
        "$REPO_ROOT/shell/modules/desktop/DesktopCanvas.qml" \
        "$REPO_ROOT/shell/modules/desktop/DesktopContextMenu.qml" \
        "$REPO_ROOT/shell/modules/desktop/DesktopInfoModal.qml" \
        "$REPO_ROOT/shell/modules/desktop/DesktopOpenWithModal.qml" \
        "$REPO_ROOT/shell/modules/desktop/desktop_items.py" \
        "$REPO_ROOT/services/tests/test_desktop_items.py" \
        "$REPO_ROOT/services/tests/test_updater.py" \
        "$REPO_ROOT/shell/modules/window-controls/TrafficLightsOverlay.qml" \
        "$REPO_ROOT/shell/modules/widgets/DesktopWidgetWrapper.qml" \
        "$REPO_ROOT/shell/modules/widgets/DesktopWidgets.qml" \
        "$REPO_ROOT/shell/modules/overview/MissionControl.qml" \
        "$REPO_ROOT/shell/modules/lockscreen/LockScreen.qml" \
        "$REPO_ROOT/shell/modules/lockscreen/LockscreenScene.qml" \
        "$REPO_ROOT/shell/modules/lockscreen/LockscreenPreviewWindow.qml" \
        "$REPO_ROOT/shell/modules/settings/LockscreenPanel.qml" \
        "$REPO_ROOT/shell/modules/notifications/NotchNotificationView.qml" \
        "$REPO_ROOT/shell/modules/notifications/NotificationCenter.qml" \
        "$REPO_ROOT/shell/assets/sounds/notification-chime.wav" \
        "$REPO_ROOT/shell/modules/display/DisplayModeSwitcher.qml" \
        "$REPO_ROOT/shell/modules/panel/notch/NotchKdeConnectTab.qml" \
        "$REPO_ROOT/shell/modules/bluetooth/BluetoothPopover.qml" \
        "$REPO_ROOT/shell/modules/parcel/ParcelPopover.qml" \
        "$REPO_ROOT/shell/modules/desktop/DragOverlay.qml" \
        "$REPO_ROOT/shell/components/AudioSpectrum.qml" \
        "$REPO_ROOT/shell/modules/settings/ShortcutsTab.qml" \
        "$REPO_ROOT/shell/modules/settings/ControllersTab.qml" \
        "$REPO_ROOT/shell/modules/settings/UpdatesTab.qml" \
        "$REPO_ROOT/scripts/kde_connect_helper.py" \
        "$REPO_ROOT/scripts/parcel_backend.py" \
        "$REPO_ROOT/scripts/sidr-spectrum.py" \
        "$REPO_ROOT/scripts/lockscreen_wallpapers.py" \
        "$REPO_ROOT/scripts/lockscreen_spectrum.py" \
        "$REPO_ROOT/scripts/sidr-shortcuts.py" \
        "$REPO_ROOT/scripts/sidr-gamepad.py" \
        "$REPO_ROOT/scripts/sidr-updater.py" \
        "$REPO_ROOT/scripts/dev-shell.sh" \
        "$REPO_ROOT/scripts/open-settings.sh" \
        "$REPO_ROOT/scripts/rebuild-quickshell.sh" \
        "$REPO_ROOT/integrations/hyprland/scripts/reload-shell.sh" \
        "$REPO_ROOT/integrations/sddm/sidr/Main.qml" \
        "$REPO_ROOT/integrations/sddm/sidr/SidrBuddyAvatar.qml" \
        "$REPO_ROOT/scripts/sync-sddm-avatar.sh"; do
        if [[ -f "$f" ]]; then
            report_ok "File: $(basename "$f")" "Present"
        else
            report_fix "File: $(basename "$f")" "Missing $f" "Re-clone or verify repository checkout"
        fi
    done

    echo
    echo "${C_BOLD}5. Primary Login Manager (SDDM + Sidr Theme)${C_RESET}"
    check_bin "SDDM Greeter" "sddm" "sddm" false
    if [[ -L /etc/systemd/system/display-manager.service ]]; then
        local dm_unit
        dm_unit="$(basename "$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || true)")"
        if [[ "$dm_unit" == "sddm.service" ]]; then
            report_ok "Primary Display Manager" "sddm.service"
        else
            report_warn "Primary Display Manager" "Currently '$dm_unit' (run ./install.sh --sddm-only to switch to SDDM)"
        fi
    else
        report_warn "Primary Display Manager" "No display-manager.service symlink (run ./install.sh --sddm-only)"
    fi

    if [[ -f /usr/share/sddm/themes/sidr/Main.qml ]]; then
        report_ok "SDDM Theme: sidr" "/usr/share/sddm/themes/sidr"
    else
        report_warn "SDDM Theme: sidr" "Not deployed system-wide yet (run ./install.sh --sddm-only)"
    fi

    if [[ -f /etc/sddm.conf.d/10-sidr.conf ]] && grep -q '^Current=sidr' /etc/sddm.conf.d/10-sidr.conf; then
        report_ok "SDDM Config" "/etc/sddm.conf.d/10-sidr.conf (Current=sidr)"
    else
        report_warn "SDDM Config" "Current=sidr not active in /etc/sddm.conf.d/10-sidr.conf (run ./install.sh --sddm-only)"
    fi

    if [[ -f /usr/share/sddm/themes/sidr/Main.qml ]]; then
        if [[ -f "$HOME/.face" || -f "$HOME/.face.icon" ]]; then
            if [[ -f "/usr/share/sddm/faces/${USER}.face.icon" ]] && grep -q "currentUserIconSource" /usr/share/sddm/themes/sidr/Main.qml 2>/dev/null; then
                report_ok "SDDM Profile Avatar" "/usr/share/sddm/faces/${USER}.face.icon & theme synced"
            else
                report_warn "SDDM Profile Avatar" "Update SDDM greeter avatar via Settings -> Sync Avatar to SDDM (or sudo ./scripts/sync-sddm-avatar.sh \"\$USER\" ~/.face ./integrations/sddm/sidr)"
            fi
        fi
    fi

    echo
    echo "${C_BOLD}6. Windows Apps (.exe) Compatibility Layer (Optional)${C_RESET}"
    check_bin "Wine Runtime"       "wine"         "wine"          false
    check_bin "Winetricks"         "winetricks"   "winetricks"    false
    check_bin "Archive Extractor"  "7z"           "7z"            false
    check_bin "Vulkan Info"        "vulkaninfo"   "vulkan-tools"  false
    if [[ -x "$REPO_ROOT/bin/hybrid-run" ]] && [[ -L "$HOME/.local/bin/hybrid-run" && -x "$HOME/.local/bin/hybrid-run" ]]; then
        report_ok "hybrid-run" "$HOME/.local/bin/hybrid-run -> $REPO_ROOT/bin/hybrid-run"
    elif [[ -x "$REPO_ROOT/bin/hybrid-run" ]]; then
        NEEDS_SYMLINKS=true
        report_fix "hybrid-run" "Missing ~/.local/bin/hybrid-run symlink" "Run: ./scripts/doctor.sh --fix"
    else
        report_warn "hybrid-run" "Missing executable $REPO_ROOT/bin/hybrid-run"
    fi
    if [[ -f /proc/sys/fs/binfmt_misc/sidr-exe ]] && grep -qi "enabled" /proc/sys/fs/binfmt_misc/sidr-exe 2>/dev/null; then
        report_ok "binfmt_misc (MZ)" "Active (/proc/sys/fs/binfmt_misc/sidr-exe)"
    else
        NEEDS_BINFMT=true
        report_warn "binfmt_misc (MZ)" "Not registered yet (optional: ./scripts/setup-binfmt.sh --install)"
    fi
    if command -v wine >/dev/null 2>&1 || command -v wine64 >/dev/null 2>&1; then
        local gecko_found="" gdir
        for gdir in /usr/share/wine/gecko /usr/share/wine-gecko /opt/wine/gecko; do
            if [[ -d "$gdir" ]] && [[ -n "$(ls -A "$gdir" 2>/dev/null)" ]]; then
                gecko_found="$gdir"
                break
            fi
        done
        if [[ -n "$gecko_found" ]]; then
            report_ok "Wine Gecko (HTML)" "$gecko_found"
        else
            case "$DISTRO_FAMILY" in
                arch|fedora|opensuse|void)
                    add_missing_pkg "wine-gecko"
                    report_fix "Wine Gecko (HTML)" "Missing wine-gecko (embedded WebBrowser/HTML panes render blank)" "$(fix_cmd_for wine-gecko)"
                    ;;
                *)
                    report_warn "Wine Gecko (HTML)" "Missing Gecko runtime (embedded HTML panes render blank; run: winetricks gecko)"
                    ;;
            esac
        fi

        local mime_desktop="$HOME/.local/share/applications/sidr-hybrid-run.desktop"
        if [[ -f "$mime_desktop" ]] \
            && grep -qF "Exec=$HOME/.local/bin/hybrid-run" "$mime_desktop" 2>/dev/null \
            && command -v xdg-mime >/dev/null 2>&1 \
            && [[ "$(xdg-mime query default application/x-ms-dos-executable 2>/dev/null || true)" == "sidr-hybrid-run.desktop" ]]; then
            report_ok "XDG .exe MIME Handler" "sidr-hybrid-run.desktop"
        else
            NEEDS_EXE_MIME=true
            report_fix "XDG .exe MIME Handler" "sidr-hybrid-run.desktop missing, outdated, or not default" "Run: ./scripts/doctor.sh --fix"
        fi

        local ttf_found="" font_cand
        for font_cand in \
            /usr/share/fonts/liberation/LiberationSans-Regular.ttf \
            /usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf \
            /usr/share/fonts/liberation-sans/LiberationSans-Regular.ttf \
            /usr/share/fonts/noto/NotoSans-Regular.ttf \
            /usr/share/fonts/truetype/noto/NotoSans-Regular.ttf \
            /run/current-system/sw/share/X11/fonts/LiberationSans-Regular.ttf; do
            if [[ -f "$font_cand" ]]; then
                ttf_found="$font_cand"
                break
            fi
        done
        if [[ -n "$ttf_found" ]]; then
            report_ok "Wine Static TTF Fonts" "$ttf_found"
        else
            add_missing_pkg "ttf-liberation"
            report_fix "Wine Static TTF Fonts" "Missing Liberation/Noto static TTF fonts (risk of JavaFX LogicalFont NPE)" "$(fix_cmd_for ttf-liberation)"
        fi

        local fp_file stale_fp=0 total_fp=0
        shopt -s nullglob
        for fp_file in "$HOME/.local/share/sidr/prefixes"/*/.sidr-fastpath.env; do
            total_fp=$((total_fp + 1))
            if ! grep -q '^FASTPATH_SCHEMA=3$' "$fp_file" 2>/dev/null; then
                stale_fp=$((stale_fp + 1))
            fi
        done
        shopt -u nullglob
        if (( total_fp > 0 )); then
            if (( stale_fp == 0 )); then
                report_ok "Wine Fast-Path Schema" "${total_fp} prefix(es) on FASTPATH_SCHEMA=3"
            else
                NEEDS_PREFIX_REFRESH=true
                report_fix "Wine Fast-Path Schema" "${stale_fp}/${total_fp} prefix(es) using stale .sidr-fastpath.env" "Run: ./scripts/doctor.sh --fix (or hybrid-run --refresh)"
            fi
        fi

        if [[ -f "$HOME/.local/share/sidr/dxvk/x64/d3d11.dll" || -d /usr/share/dxvk || -d /usr/share/wine/dxvk ]]; then
            report_ok "Wine DXVK (D3D9-11)" "Available"
        else
            NEEDS_GPU_RUNTIMES=true
            report_fix "Wine DXVK (D3D9-11)" "Missing DXVK (needed for Chromium/DirectX hardware rendering)" "Run: ./scripts/doctor.sh --fix (or hybrid-run --install-runtimes dxvk)"
        fi

        if [[ -f "$HOME/.local/share/sidr/vkd3d/x64/d3d12.dll" || -d /usr/share/vkd3d-proton || -d /usr/share/wine/vkd3d-proton ]]; then
            report_ok "Wine VKD3D-Proton (D3D12)" "Available"
        else
            NEEDS_GPU_RUNTIMES=true
            report_warn "Wine VKD3D-Proton (D3D12)" "Optional DX12 translation absent (run: hybrid-run --install-runtimes vkd3d)"
        fi
    fi
    if [[ -e /usr/local/bin/hybrid-run && ! -L /usr/local/bin/hybrid-run ]]; then
        report_warn "/usr/local/bin/hybrid-run" "Regular file copy instead of symlink (run: sudo ln -sf $REPO_ROOT/bin/hybrid-run /usr/local/bin/hybrid-run)"
    fi
    if [[ -d "$HOME/.local/share/sidr/wine-base" ]]; then
        local sidr_wine_mb
        sidr_wine_mb="$(du -sm "$HOME/.local/share/sidr/wine-base" "$HOME/.local/share/sidr/prefixes" 2>/dev/null | awk '{sum+=$1} END {print sum+0}')"
        if (( sidr_wine_mb <= 1024 )); then
            report_ok "Wine Prefix Quota" "${sidr_wine_mb} MB / 1024 MB"
        else
            report_warn "Wine Prefix Quota" "${sidr_wine_mb} MB exceeds 1024 MB cap (run hybrid-run --prune)"
        fi
    else
        report_ok "Wine Prefix Quota" "0 MB / 1024 MB (base prefix provisioned on first .exe launch)"
    fi

    local win_app_count=0 win_icon_count=0
    shopt -s nullglob
    local -a win_apps=("$HOME/.local/share/applications"/sidr-win-*.desktop)
    local -a win_icons=("$HOME/.local/share/sidr/icons"/*)
    shopt -u nullglob
    win_app_count="${#win_apps[@]}"
    win_icon_count="${#win_icons[@]}"
    report_ok "Windows App Launchers" "${win_app_count} registered desktop entries, ${win_icon_count} extracted icons"

    echo
    echo "${C_BOLD}7. Sidr AI Runtime, Config & SQLite Databases (sidr doctor)${C_RESET}"
    local sidr_py=""
    if [[ -x "$REPO_ROOT/services/.venv/bin/python" ]]; then
        sidr_py="$REPO_ROOT/services/.venv/bin/python"
    elif command -v python3 >/dev/null 2>&1; then
        sidr_py="$(command -v python3)"
    fi

    if [[ -n "$sidr_py" ]] && [[ -f "$REPO_ROOT/services/sidr_ai/observability/diagnostics.py" ]]; then
        local ai_doc_json=""
        if ai_doc_json="$(PYTHONPATH="$REPO_ROOT/services:$REPO_ROOT/services/src" "$sidr_py" -m sidr_ai.cli doctor 2>/dev/null)"; then
            local ai_summary
            ai_summary="$(
                "$sidr_py" -c '
import json, sys
d = json.loads(sys.argv[1])
cfg = d.get("config", {})
sec = d.get("security", {})
dbs = d.get("databases", {})
init_cnt = sum(1 for v in dbs.values() if v.get("exists"))
tot_kb = round(int(d.get("total_db_bytes", 0)) / 1024.0, 1)
print(f"status={d.get(\"status\")}, config_valid={cfg.get(\"valid\")}, dbs_init={init_cnt}/4 ({tot_kb} KiB), stop={sec.get(\"emergency_stop\", {}).get(\"stopped\", False)}, pending={sec.get(\"pending_approvals\", 0)}")
' "$ai_doc_json" 2>/dev/null || echo "healthy"
            )"
            report_ok "Sidr AI Runtime (doctor)" "$ai_summary"
        else
            # Keep scripts/doctor.sh non-blocking if optional AI dependencies are absent,
            # while still flagging explicit config/database corruption when JSON returned.
            if [[ -n "$ai_doc_json" ]] && "$sidr_py" -c 'import json,sys; d=json.loads(sys.argv[1]); sys.exit(0 if d.get("ok") else 1)' "$ai_doc_json" 2>/dev/null; then
                report_ok "Sidr AI Runtime (doctor)" "healthy"
            elif [[ -n "$ai_doc_json" ]]; then
                local ai_err
                ai_err="$("$sidr_py" -c 'import json,sys; d=json.loads(sys.argv[1]); issues=d.get("issues") or []; print("; ".join(issues) if issues else (d.get("config",{}).get("error") or d.get("status","degraded")))' "$ai_doc_json" 2>/dev/null || echo "degraded")"
                report_warn "Sidr AI Runtime (doctor)" "Degraded: $ai_err"
            else
                report_warn "Sidr AI Runtime (doctor)" "Optional Python AI runtime dependencies unavailable in $sidr_py"
            fi
        fi
    else
        report_warn "Sidr AI Runtime (doctor)" "Python interpreter not found; skipping AI DB & config audit"
    fi

    echo
    printf "Summary: %s%d OK%s | %s%d WARN%s | %s%d FIX%s\n" \
        "$C_GREEN" "$PASS_COUNT" "$C_RESET" \
        "$C_YELLOW" "$WARN_COUNT" "$C_RESET" \
        "$C_RED" "$FAIL_COUNT" "$C_RESET"
}

run_fixes() {
    printf "\n%s%s==> Applying Self-Healing Fixes (--fix)%s\n" "$C_BOLD" "$C_BLUE" "$C_RESET"

    # 1. Directories & permissions
    if $NEEDS_DIRS || [[ ! -d "$HOME/.config/sidr" || ! -d "$HOME/.local/share/sidr" || ! -d "$HOME/.local/share/sidr/icons" || ! -d "$HOME/.local/bin" ]]; then
        run_action mkdir -p "$HOME/.config/sidr" "$HOME/.local/share/sidr" "$HOME/.local/share/sidr/icons" "$HOME/.local/bin" "$HOME/.local/share/applications" "$HOME/Desktop"
        run_action chmod 700 "$HOME/.config/sidr"
    fi
    [[ -f "$REPO_ROOT/scripts/sync-sddm-avatar.sh" ]] && run_action chmod +x "$REPO_ROOT/scripts/sync-sddm-avatar.sh"
    run_action chmod +x "$REPO_ROOT/scripts/"*.sh "$REPO_ROOT/scripts/"*.py 2>/dev/null || true

    # 2. Repair symlinks & executable bits
    if $NEEDS_SYMLINKS || [[ ! -L "$HOME/.local/bin/sidr" || ! -L "$HOME/.local/bin/hybrid-run" ]]; then
        run_action mkdir -p "$HOME/.local/bin"
        if [[ -f "$REPO_ROOT/bin/sidr" ]]; then
            run_action chmod +x "$REPO_ROOT/bin/sidr"
            run_action ln -sf "$REPO_ROOT/bin/sidr" "$HOME/.local/bin/sidr"
        elif [[ -f "$REPO_ROOT/scripts/sidr" ]]; then
            run_action chmod +x "$REPO_ROOT/scripts/sidr"
            run_action ln -sf "$REPO_ROOT/scripts/sidr" "$HOME/.local/bin/sidr"
        fi
        if [[ -f "$REPO_ROOT/bin/hybrid-run" ]]; then
            run_action chmod +x "$REPO_ROOT/bin/hybrid-run"
            run_action ln -sf "$REPO_ROOT/bin/hybrid-run" "$HOME/.local/bin/hybrid-run"
        fi
    fi

    # 3. Re-wire missing Hyprland drop-in source
    if $NEEDS_HYPR_SOURCE; then
        local hypr_main="$HOME/.config/hypr/hyprland.conf"
        local drop_in="$HOME/.config/hypr/ai-native-shell/main.conf"
        [[ -f "$HOME/.config/hypr/sidr/main.conf" ]] && drop_in="$HOME/.config/hypr/sidr/main.conf"
        if $DRY_RUN; then
            printf "  %s[DRY-RUN]%s Append source = %s to %s\n" "$C_DIM" "$C_RESET" "$drop_in" "$hypr_main"
        elif [[ -f "$hypr_main" ]]; then
            printf '\n# >>> ai-native-shell >>>\nsource = %s\n# <<< ai-native-shell <<<\n' "$drop_in" >> "$hypr_main"
            printf "  %s[FIXED]%s Wired %s in %s\n" "$C_GREEN" "$C_RESET" "$drop_in" "$hypr_main"
        fi
    fi

    # 4. Wine .exe MIME association & optional binfmt_misc
    if command -v wine >/dev/null 2>&1 || command -v wine64 >/dev/null 2>&1; then
        local mime_desktop="$HOME/.local/share/applications/sidr-hybrid-run.desktop"
        local -a exe_mimes=("application/x-ms-dos-executable" "application/x-msdownload" "application/x-msi")
        if $NEEDS_EXE_MIME; then
            if $DRY_RUN; then
                printf "  %s[DRY-RUN]%s Write %s & run xdg-mime default sidr-hybrid-run.desktop %s\n" "$C_DIM" "$C_RESET" "$mime_desktop" "${exe_mimes[*]}"
            else
                mkdir -p "$HOME/.local/share/applications"
                cat > "$mime_desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Sidr Hybrid Wine Runner
Exec=$HOME/.local/bin/hybrid-run %f
MimeType=application/x-ms-dos-executable;application/x-msdownload;application/x-msi;
NoDisplay=true
Terminal=false
EOF
                if command -v xdg-mime >/dev/null 2>&1; then
                    xdg-mime default sidr-hybrid-run.desktop "${exe_mimes[@]}" >/dev/null 2>&1 || true
                fi
                if command -v update-desktop-database >/dev/null 2>&1; then
                    update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
                fi
                printf "  %s[FIXED]%s Registered sidr-hybrid-run.desktop for .exe/.msi files\n" "$C_GREEN" "$C_RESET"
            fi
        fi

        if $NEEDS_BINFMT && [[ -x "$REPO_ROOT/scripts/setup-binfmt.sh" ]]; then
            if $DRY_RUN; then
                printf "  %s[DRY-RUN]%s Offer/run %s/scripts/setup-binfmt.sh --install\n" "$C_DIM" "$C_RESET" "$REPO_ROOT"
            elif prompt_yn "Register MZ magic bytes via ./scripts/setup-binfmt.sh --install (sudo)? [y/N]: " "false"; then
                "$REPO_ROOT/scripts/setup-binfmt.sh" --install || true
            fi
        fi

        if $NEEDS_GPU_RUNTIMES && [[ -x "$REPO_ROOT/bin/hybrid-run" ]]; then
            if $DRY_RUN; then
                printf "  %s[DRY-RUN]%s %s/bin/hybrid-run --install-runtimes dxvk,vkd3d --yes-runtimes\n" "$C_DIM" "$C_RESET" "$REPO_ROOT"
            elif prompt_yn "Download & install missing DXVK/VKD3D-Proton runtimes into ~/.local/share/sidr/? [Y/n]: " "true"; then
                "$REPO_ROOT/bin/hybrid-run" --install-runtimes dxvk,vkd3d --yes-runtimes >/dev/null 2>&1 || true
            fi
        fi

        if $NEEDS_PREFIX_REFRESH && [[ -x "$REPO_ROOT/bin/hybrid-run" ]]; then
            if $DRY_RUN; then
                printf "  %s[DRY-RUN]%s %s/bin/hybrid-run --refresh\n" "$C_DIM" "$C_RESET" "$REPO_ROOT"
            elif "$REPO_ROOT/bin/hybrid-run" --refresh >/dev/null 2>&1; then
                printf "  %s[FIXED]%s Refreshed Wine fast-path schema (FASTPATH_SCHEMA=3, static TTF fonts, Chromium/Java flags)\n" "$C_GREEN" "$C_RESET"
            else
                printf "  %s[WARN]%s hybrid-run --refresh failed\n" "$C_YELLOW" "$C_RESET"
            fi
        fi
    fi

    # 5. Stop & mask conflicting notification daemons
    if (( ${#CONFLICT_NOTIFIERS[@]} > 0 )); then
        if $DRY_RUN; then
            printf "  %s[DRY-RUN]%s Prompt to stop & mask conflicting notification daemon(s): %s\n" "$C_DIM" "$C_RESET" "${CONFLICT_NOTIFIERS[*]}"
        elif prompt_yn "Stop & mask conflicting notification daemon(s) (${CONFLICT_NOTIFIERS[*]})? [Y/n]: " "true"; then
            local nd
            for nd in "${CONFLICT_NOTIFIERS[@]}"; do
                pkill -x "$nd" 2>/dev/null || true
                if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
                    systemctl --user disable --now "${nd}.service" 2>/dev/null || true
                    systemctl --user mask "${nd}.service" 2>/dev/null || true
                fi
            done
            printf "  %s[FIXED]%s Stopped & masked: %s\n" "$C_GREEN" "$C_RESET" "${CONFLICT_NOTIFIERS[*]}"
        fi
    fi

    # 6. Install missing required distro packages in one batched command
    if (( ${#MISSING_PKGS[@]} > 0 )); then
        local -a pkg_cmd=()
        case "$DISTRO_FAMILY" in
            arch)
                local -a flags=(--needed)
                $AUTO_YES && flags+=(--noconfirm)
                pkg_cmd=(sudo pacman -S "${flags[@]}" "${MISSING_PKGS[@]}")
                ;;
            fedora)
                local -a flags=()
                $AUTO_YES && flags+=(-y)
                pkg_cmd=(sudo dnf install "${flags[@]}" "${MISSING_PKGS[@]}")
                ;;
            ubuntu|debian)
                local -a flags=()
                $AUTO_YES && flags+=(-y)
                pkg_cmd=(sudo apt-get install "${flags[@]}" "${MISSING_PKGS[@]}")
                ;;
            opensuse)
                pkg_cmd=(sudo zypper --non-interactive install -y "${MISSING_PKGS[@]}")
                ;;
            void)
                pkg_cmd=(sudo xbps-install -Sy "${MISSING_PKGS[@]}")
                ;;
            nixos)
                local -a refs=()
                local mp
                for mp in "${MISSING_PKGS[@]}"; do
                    refs+=("nixpkgs#$mp")
                done
                pkg_cmd=(nix profile install "${refs[@]}")
                ;;
        esac

        if (( ${#pkg_cmd[@]} > 0 )); then
            if $DRY_RUN; then
                printf "  %s[DRY-RUN]%s %s\n" "$C_DIM" "$C_RESET" "${pkg_cmd[*]}"
            elif prompt_yn "Install missing required package(s) (${MISSING_PKGS[*]})? [Y/n]: " "true"; then
                "${pkg_cmd[@]}" || true
            fi
        fi
    fi

    # 7. Rebuild Quickshell if Qt private ABI mismatch detected on Arch
    if $NEEDS_QUICKSHELL_REBUILD && [[ "$DISTRO_FAMILY" == "arch" ]] && [[ -x "$REPO_ROOT/scripts/rebuild-quickshell.sh" ]]; then
        if $DRY_RUN; then
            printf "  %s[DRY-RUN]%s %s/scripts/rebuild-quickshell.sh --restart\n" "$C_DIM" "$C_RESET" "$REPO_ROOT"
        elif prompt_yn "Rebuild Arch quickshell against installed Qt6 now (fixes Qt ABI SEGV crashes)? [y/N]: " "false"; then
            "$REPO_ROOT/scripts/rebuild-quickshell.sh" --restart || true
        fi
    fi
}

run_audit

if $FIX_MODE; then
    run_fixes
    if ! $DRY_RUN; then
        echo
        echo "${C_BOLD}Re-running post-fix audit...${C_RESET}"
        run_audit
    else
        echo
        printf "%s[DRY-RUN]%s No changes applied during --fix --dry-run.\n" "$C_YELLOW" "$C_RESET"
        exit 0
    fi
fi

if (( FAIL_COUNT == 0 )); then
    printf "%s[READY]%s Sidr environment is healthy and ready to launch.\n" "$C_GREEN$C_BOLD" "$C_RESET"
    exit 0
else
    printf "%s[ACTION NEEDED]%s Run ./scripts/doctor.sh --fix (or sidr doctor --fix) to repair [FIX] items.\n" "$C_RED$C_BOLD" "$C_RESET"
    exit 1
fi
