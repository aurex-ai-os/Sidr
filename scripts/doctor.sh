#!/usr/bin/env bash
# Sidr (ai-native-shell) — Environment Health Check & Diagnostics
set -u

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ -t 1 ]]; then
    C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'
    C_GREEN=$'\033[38;5;150m'; C_YELLOW=$'\033[38;5;222m'
    C_RED=$'\033[38;5;211m'; C_BLUE=$'\033[38;5;117m'
else
    C_RESET=""; C_BOLD=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_BLUE=""
fi

PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0
DISTRO_FAMILY="unknown"
DISTRO_NAME="Linux"

if [[ -r /etc/os-release ]]; then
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

fix_cmd_for() {
    local pkg="$1"
    case "$DISTRO_FAMILY" in
        arch)     echo "sudo pacman -S --needed $pkg   (or paru/yay -S $pkg)" ;;
        fedora)   echo "sudo dnf install $pkg" ;;
        ubuntu|debian) echo "sudo apt install $pkg" ;;
        opensuse) echo "sudo zypper install $pkg" ;;
        void)     echo "sudo xbps-install -S $pkg" ;;
        *)        echo "Install '$pkg' via your package manager or run ./install.sh --deps-only" ;;
    esac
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
        report_fix "$label" "Missing binary '$bin'" "$(fix_cmd_for "$pkg")"
    else
        report_warn "$label" "Optional '$bin' not installed ($(fix_cmd_for "$pkg"))"
    fi
}

printf "%s%sSidr (ai-native-shell) Doctor — %s%s\n\n" "$C_BOLD" "$C_BLUE" "$DISTRO_NAME" "$C_RESET"

echo "${C_BOLD}1. Wayland Compositor & Session${C_RESET}"
if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
    report_ok "Hyprland Session" "HYPRLAND_INSTANCE_SIGNATURE active"
else
    report_warn "Hyprland Session" "No active HYPRLAND_INSTANCE_SIGNATURE (running headless or outside Hyprland)"
fi
if command -v hyprctl >/dev/null 2>&1; then
    hver="$(hyprctl version 2>/dev/null | head -n1 || echo "installed")"
    report_ok "hyprctl" "${hver:-present}"
else
    report_fix "hyprctl" "Hyprland CLI missing" "$(fix_cmd_for hyprland)"
fi

if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && hyprctl plugins list 2>/dev/null | grep -q "sidr-minimize"; then
    report_ok "Plugin: sidr-minimize" "Loaded (native Genie minimize active)"
elif [[ -f "$HOME/.local/share/hyprland-sidr/libsidr-minimize.so" ]]; then
    report_warn "Plugin: sidr-minimize" "Built at ~/.local/share/hyprland-sidr/libsidr-minimize.so (reload Hyprland to activate)"
else
    report_warn "Plugin: sidr-minimize" "Not built yet (fallback special:minimized active; run integrations/hyprland/plugins/sidr-minimize/build.sh)"
fi

echo
echo "${C_BOLD}2. Quickshell & QML Modules${C_RESET}"
if command -v quickshell >/dev/null 2>&1; then
    qver_raw="$(quickshell --version 2>&1 || true)"
    qver="$(printf '%s\n' "$qver_raw" | grep -v -E 'without rebuilding the package|ABI|mismatch' | head -n1 || echo "present")"
    report_ok "quickshell" "${qver:-present}"
    if printf '%s\n' "$qver_raw" | grep -qi "without rebuilding the package"; then
        report_warn "quickshell Qt ABI" "Built against older Qt6 than installed Qt6 (run ./scripts/rebuild-quickshell.sh)"
    fi
else
    report_fix "quickshell" "Quickshell binary not found" "$(fix_cmd_for quickshell)"
fi

for qmod in "Quickshell/Wayland" "Quickshell/Hyprland" "Quickshell/Services/Pam" "Quickshell/Services/Mpris" "QtQuick/Effects"; do
    if [[ -d "/usr/lib/qt6/qml/$qmod" || -d "/usr/lib64/qt6/qml/$qmod" ]]; then
        report_ok "QML: $qmod" "Available"
    else
        report_warn "QML: $qmod" "Not found under /usr/lib{,64}/qt6/qml/"
    fi
done

if command -v qmllint >/dev/null 2>&1; then
    if qmllint "$REPO_ROOT/shell/themes/Tokens.qml" "$REPO_ROOT/shell/components/StyledRect.qml" >/dev/null 2>&1; then
        report_ok "qmllint Core Check" "Tokens.qml & StyledRect.qml clean"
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
    report_fix "Portal (Hyprland)" "xdg-desktop-portal-hyprland missing" "$(fix_cmd_for xdg-desktop-portal-hyprland)"
fi

check_bin "PipeWire Audio"     "wpctl"        "wireplumber"     true
check_bin "NetworkManager"     "nmcli"        "networkmanager"  false
check_bin "Clipboard"          "wl-copy"      "wl-clipboard"    true
check_bin "Clipboard History"  "cliphist"     "cliphist"        false
check_bin "Screenshot (grim)"  "grim"         "grim"            true
check_bin "Region Select"      "slurp"        "slurp"           true
check_bin "HD Crop (ImageMagick)" "magick"    "imagemagick"     true
check_bin "Screen Recorder"    "wf-recorder"  "wf-recorder"     false
check_bin "OCR (Tesseract)"    "tesseract"    "tesseract"       false
check_bin "Media Control"      "playerctl"    "playerctl"       false
check_bin "JSON CLI"           "jq"           "jq"              true
check_bin "Live Video Wallpapers" "mpvpaper"  "mpvpaper"        false
check_bin "Night Light (LUT)"  "hyprsunset"   "hyprsunset"      false
check_bin "Brightness Control" "brightnessctl" "brightnessctl"  false
check_bin "Bluetooth CLI"      "bluetoothctl" "bluez-utils"     false
check_bin "Spotlight (ripgrep)" "rg"          "ripgrep"         false
check_bin "Spotlight PDF Preview" "pdftoppm"  "poppler"         false
check_bin "Color Picker"       "hyprpicker"   "hyprpicker"      false
check_bin "Python 3 (AI Backend)" "python3"   "python"          false
check_bin "Ollama (Local LLM)" "ollama"       "ollama"          false
check_bin "Sidr AI CLI"        "sidr"         "sidr"            false

if [[ -x "$REPO_ROOT/services/.venv/bin/python" ]] && "$REPO_ROOT/services/.venv/bin/python" -c "import pydantic_ai" >/dev/null 2>&1; then
    PAI_VER="$("$REPO_ROOT/services/.venv/bin/python" -c "import pydantic_ai; print(getattr(pydantic_ai, '__version__', 'v2'))" 2>/dev/null || echo "v2")"
    report_ok "Pydantic AI V2 Engine" "services/.venv ($PAI_VER)"
else
    report_fix "Pydantic AI V2 Engine" "Optional runtime not in services/.venv (stdlib offline fallback active)" "uv pip install --python \"$REPO_ROOT/services/.venv/bin/python\" \"pydantic-ai-slim[openai,anthropic,google]>=2.0.0\""
fi

echo
echo "${C_BOLD}4. Typography & Shell Files${C_RESET}"
if command -v fc-list >/dev/null 2>&1; then
    fc-list : family 2>/dev/null | grep -qi "Inter" \
        && report_ok "Font: Inter" "Installed" \
        || report_fix "Font: Inter" "Missing Inter font" "$(fix_cmd_for inter-font)"
    fc-list : family 2>/dev/null | grep -qi "JetBrainsMono Nerd" \
        && report_ok "Font: JetBrainsMono NF" "Installed" \
        || report_fix "Font: JetBrainsMono NF" "Missing JetBrainsMono Nerd Font" "$(fix_cmd_for ttf-jetbrains-mono-nerd)"
fi

for f in "$REPO_ROOT/shell/shell.qml" "$REPO_ROOT/shell/settings-app.qml" "$REPO_ROOT/shell/modules/overview/MissionControl.qml" "$REPO_ROOT/shell/modules/lockscreen/LockScreen.qml" "$REPO_ROOT/integrations/sddm/sidr/Main.qml" "$REPO_ROOT/integrations/sddm/sidr/SidrBuddyAvatar.qml"; do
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

echo
echo "${C_BOLD}6. Windows Apps (.exe) Compatibility Layer (Optional)${C_RESET}"
check_bin "Wine Runtime"       "wine"         "wine"          false
check_bin "Winetricks"         "winetricks"   "winetricks"    false
check_bin "Vulkan Info"        "vulkaninfo"   "vulkan-tools"  false
if [[ -x "$REPO_ROOT/bin/hybrid-run" ]]; then
    report_ok "hybrid-run" "$REPO_ROOT/bin/hybrid-run"
else
    report_warn "hybrid-run" "Missing executable $REPO_ROOT/bin/hybrid-run"
fi
if [[ -f /proc/sys/fs/binfmt_misc/sidr-exe ]] && grep -qi "enabled" /proc/sys/fs/binfmt_misc/sidr-exe 2>/dev/null; then
    report_ok "binfmt_misc (MZ)" "Active (/proc/sys/fs/binfmt_misc/sidr-exe)"
else
    report_warn "binfmt_misc (MZ)" "Not registered yet (optional: ./scripts/setup-binfmt.sh)"
fi
if command -v wine >/dev/null 2>&1 || command -v wine64 >/dev/null 2>&1; then
    if [[ -f "$HOME/.local/share/applications/sidr-hybrid-run.desktop" ]] \
        && command -v xdg-mime >/dev/null 2>&1 \
        && [[ "$(xdg-mime query default application/x-ms-dos-executable 2>/dev/null || true)" == "sidr-hybrid-run.desktop" ]]; then
        report_ok "XDG .exe MIME Handler" "sidr-hybrid-run.desktop"
    else
        report_warn "XDG .exe MIME Handler" "sidr-hybrid-run.desktop not set as default (run ./install.sh --config-only)"
    fi
fi
if [[ -d "$HOME/.local/share/sidr/wine-base" ]]; then
    sidr_wine_mb="$(du -sm "$HOME/.local/share/sidr/wine-base" "$HOME/.local/share/sidr/prefixes" 2>/dev/null | awk '{sum+=$1} END {print sum+0}')"
    if (( sidr_wine_mb <= 1024 )); then
        report_ok "Wine Prefix Quota" "${sidr_wine_mb} MB / 1024 MB"
    else
        report_warn "Wine Prefix Quota" "${sidr_wine_mb} MB exceeds 1024 MB cap (run hybrid-run --prune)"
    fi
else
    report_ok "Wine Prefix Quota" "0 MB / 1024 MB (base prefix provisioned on first .exe launch)"
fi

echo
printf "Summary: %s%d OK%s | %s%d WARN%s | %s%d FIX%s\n" \
    "$C_GREEN" "$PASS_COUNT" "$C_RESET" \
    "$C_YELLOW" "$WARN_COUNT" "$C_RESET" \
    "$C_RED" "$FAIL_COUNT" "$C_RESET"

if (( FAIL_COUNT == 0 )); then
    printf "%s[READY]%s Sidr environment is healthy and ready to launch.\n" "$C_GREEN$C_BOLD" "$C_RESET"
    exit 0
else
    printf "%s[ACTION NEEDED]%s Resolve the [FIX] items above or run: ./install.sh --deps-only\n" "$C_RED$C_BOLD" "$C_RESET"
    exit 1
fi
