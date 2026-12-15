#!/usr/bin/env bash
# Sidr (ai-native-shell) — Cross-Distro Idempotent Installer
# Modeled after end-4/dots-hyprland setup safety guarantees:
#   - Aborts if invoked directly as root (requests sudo strictly for system packages)
#   - Distro & repo resolution (Arch, Fedora COPR, Ubuntu PPA, Debian/openSUSE OBS, Nix)
#   - Timestamped backup manifest in ~/.local/state/ai-native-shell/backups/
#   - Clean --uninstall restoration
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
APP_ID="ai-native-shell"
SHELL_NAME="Sidr"

QS_TARGET="$HOME/.config/quickshell/$APP_ID"
HYPR_CONF_DIR="$HOME/.config/hypr/$APP_ID"
HYPR_MAIN_CONF="$HOME/.config/hypr/hyprland.conf"
HYPR_LUA_CONF="$HOME/.config/hypr/hyprland.lua"
DESKTOP_DIR="$HOME/.local/share/applications"
ICON_DIR="$HOME/.local/share/icons/hicolor/scalable/apps"
DATA_DIR="$HOME/.local/share/$APP_ID"
SIDR_CFG_DIR="$HOME/.config/sidr"
SIDR_DATA_DIR="$HOME/.local/share/sidr"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/$APP_ID"
BACKUP_BASE="${XDG_STATE_HOME:-$HOME/.local/state}/$APP_ID/backups"
SDDM_THEME_BACKUP="/var/lib/ai-native-shell/backups/sddm/sidr-theme.original"

MODE="full"         # full | deps | config | sddm | uninstall
MODE_SELECTED=false
INSTALL_SDDM="ask"  # ask | true | false
INSTALL_HERMES="ask"  # ask | true | false
INSTALL_ZEN="ask"     # ask | true | false
INSTALL_WINE="ask"    # ask | true | false
ARCH_SYSTEM_UPDATED=false
SKIP_DEPS=false
AUTO_YES=false
DRY_RUN=false
SUDO_KEEPALIVE_PID=""
SDDM_POLICY_RC_D_CREATED=false
DISTRO_FAMILY="unknown"
DISTRO_ID="unknown"
DISTRO_VERSION_ID=""
DISTRO_NAME="Linux"
PKG_MGR="unknown"
AUR_HELPER=""
MISSING_REQ_TOOLS=()
MISSING_WINE_TOOLS=()

# Colors (disabled automatically when not a TTY)
if [[ -t 1 ]]; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_DIM=$'\033[2m'
    C_MAUVE=$'\033[38;5;183m'
    C_BLUE=$'\033[38;5;117m'
    C_GREEN=$'\033[38;5;150m'
    C_YELLOW=$'\033[38;5;222m'
    C_RED=$'\033[38;5;211m'
else
    C_RESET=""; C_BOLD=""; C_DIM=""; C_MAUVE=""; C_BLUE=""; C_GREEN=""; C_YELLOW=""; C_RED=""
fi

info() { printf "%s[INFO]%s %s\n" "$C_BLUE" "$C_RESET" "$*"; }
ok()   { printf "%s[OK]%s   %s\n" "$C_GREEN" "$C_RESET" "$*"; }
warn() { printf "%s[WARN]%s %s\n" "$C_YELLOW" "$C_RESET" "$*"; }
err()  { printf "%s[ERR]%s  %s\n" "$C_RED" "$C_RESET" "$*" >&2; }

step_banner() {
    printf "\n%s%s==> %s%s\n" "$C_BOLD" "$C_MAUVE" "$*" "$C_RESET"
}

cleanup_sddm_policy_guard() {
    if $SDDM_POLICY_RC_D_CREATED; then
        # Remove only the temporary guard created by this installer; never touch
        # an administrator's pre-existing policy-rc.d.
        sudo sh -c 'if grep -q "sidr-installer-temporary-policy-rc-d" /usr/sbin/policy-rc.d 2>/dev/null; then rm -f /usr/sbin/policy-rc.d; fi' 2>/dev/null || true
        SDDM_POLICY_RC_D_CREATED=false
    fi
}

cleanup() {
    cleanup_sddm_policy_guard
    if [[ -n "$SUDO_KEEPALIVE_PID" ]] && kill -0 "$SUDO_KEEPALIVE_PID" 2>/dev/null; then
        kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT INT TERM

usage() {
    cat <<EOF
${C_BOLD}${SHELL_NAME} (${APP_ID}) Installer${C_RESET}

Usage: ./install.sh [OPTIONS]

Subcommands (mutually exclusive; default runs full installation):
  --deps-only     Install core & optional system dependencies only
  --config-only   Deploy shell files, Hyprland drop-ins, and XDG assets only
  --sddm-only     Deploy Sidr SDDM theme and set SDDM as primary login manager
  --uninstall     Restore latest backup manifest and remove deployed files

Modifiers:
  --no-deps       Skip system dependency installation cleanly
  --with-sddm     Include Sidr SDDM login theme + primary DM setup without prompting
  --no-sddm       Skip SDDM installation/configuration during install
  --with-hermes   Include Hermes AI agent installation and setup without prompting
  --no-hermes     Skip Hermes AI agent installation
  --with-zen      Include Zen browser installation and set as default without prompting
  --no-zen        Skip Zen browser installation
  --with-wine     Include optional Windows (.exe) tools (wine, winetricks, wine-gecko, 7z, ttf-liberation, wtype)
  --no-wine       Skip optional Windows (.exe) tools
  --silent-boot   Disabled: boot settings are no longer modified by the installer
  --yes, -y       Non-interactive mode (auto-accept required deps; optional integrations remain opt-in)
  --arch-system-updated Confirm Garuda/Arch was fully updated and rebooted before package installation
  --dry-run       Preview every step and command without making changes
  -h, --help      Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --deps-only|--config-only|--sddm-only|--uninstall)
            if $MODE_SELECTED; then
                err "Choose only one installer mode (got another mode flag: $1)."
                exit 2
            fi
            MODE_SELECTED=true
            case "$1" in
                --deps-only) MODE="deps" ;;
                --config-only) MODE="config" ;;
                --sddm-only) MODE="sddm"; INSTALL_SDDM="true" ;;
                --uninstall) MODE="uninstall" ;;
            esac
            shift
            ;;
        --no-deps)     SKIP_DEPS=true; shift ;;
        --with-sddm)   INSTALL_SDDM="true"; shift ;;
        --no-sddm)     INSTALL_SDDM="false"; shift ;;
        --with-hermes) INSTALL_HERMES="true"; shift ;;
        --no-hermes)   INSTALL_HERMES="false"; shift ;;
        --with-zen)    INSTALL_ZEN="true"; shift ;;
        --no-zen)      INSTALL_ZEN="false"; shift ;;
        --with-wine)   INSTALL_WINE="true"; shift ;;
        --no-wine)     INSTALL_WINE="false"; shift ;;
        --silent-boot)
            err "--silent-boot is disabled: the old implementation changed bootloader/initramfs settings without a safe rollback."
            err "Install Sidr without this option; configure Plymouth and boot settings separately after creating a recoverable system snapshot."
            exit 2
            ;;
        --arch-system-updated) ARCH_SYSTEM_UPDATED=true; shift ;;
        --yes|-y)      AUTO_YES=true; shift ;;
        --dry-run)     DRY_RUN=true; shift ;;
        -h|--help)     usage; exit 0 ;;
        *)
            err "Unknown argument: $1"
            usage
            exit 1
            ;;
    esac
done

# Strict non-root guard
if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    err "Do not run install.sh directly as root (EUID == 0)."
    err "Run as your regular desktop user; sudo is elevated strictly for system package installs."
    exit 1
fi

run_cmd() {
    if $DRY_RUN; then
        printf "  %s[DRY-RUN]%s %s\n" "$C_DIM" "$C_RESET" "$*"
        return 0
    fi
    "$@"
}

run_with_retry() {
    local desc="$1"
    shift
    if $DRY_RUN; then
        printf "  %s[DRY-RUN]%s %s\n" "$C_DIM" "$C_RESET" "$*"
        return 0
    fi
    local attempt=1
    while true; do
        if "$@"; then
            return 0
        fi
        warn "Command failed ($desc)."
        if $AUTO_YES; then
            if (( attempt < 2 )); then
                attempt=$((attempt + 1))
                info "Retrying ($attempt/2) in 2s..."
                sleep 2
                continue
            fi
            warn "Skipping '$desc' after retry in --yes mode."
            return 1
        fi
        printf "  Choose [R]etry / [S]kip / [A]bort: "
        read -r reply
        case "${reply,,}" in
            r|retry) continue ;;
            s|skip)  warn "Skipped: $desc"; return 1 ;;
            *)       err "Aborted by user."; exit 1 ;;
        esac
    done
}

# Debian-family package maintainer scripts may start a newly installed display
# manager immediately. When SDDM was explicitly requested, temporarily deny
# service starts during apt installs so the current graphical session remains
# in control. Preserve any administrator-provided policy-rc.d.
apt_install_safely() {
    local desc="$1"
    shift
    if [[ "$INSTALL_SDDM" != "true" ]] || $DRY_RUN; then
        run_with_retry "$desc" "$@"
        return $?
    fi

    ensure_sudo
    if sudo test -e /usr/sbin/policy-rc.d; then
        warn "Existing /usr/sbin/policy-rc.d found; preserving it during package install."
        run_with_retry "$desc" "$@"
        return $?
    fi

    if ! sudo sh -c 'set -C; umask 022; cat > /usr/sbin/policy-rc.d' <<'EOF'
#!/bin/sh
# sidr-installer-temporary-policy-rc-d
exit 101
EOF
    then
        warn "Could not install temporary service-start guard; proceeding with package manager defaults."
        run_with_retry "$desc" "$@"
        return $?
    fi
    SDDM_POLICY_RC_D_CREATED=true
    if ! sudo chmod 755 /usr/sbin/policy-rc.d; then
        cleanup_sddm_policy_guard
        warn "Could not activate temporary service-start guard; proceeding with package manager defaults."
        run_with_retry "$desc" "$@"
        return $?
    fi

    local status=0
    run_with_retry "$desc" "$@" || status=$?
    cleanup_sddm_policy_guard
    return "$status"
}

ensure_sudo() {
    if $DRY_RUN; then
        info "[DRY-RUN] Would acquire and refresh sudo credentials for package installation."
        return 0
    fi
    if ! command -v sudo >/dev/null 2>&1; then
        err "sudo is required for dependency installation."
        exit 1
    fi
    info "Authenticating sudo (cached cleanly until exit)..."
    sudo -v
    (
        while kill -0 "$$" 2>/dev/null; do
            sudo -n true 2>/dev/null || exit 0
            sleep 50
        done
    ) &
    SUDO_KEEPALIVE_PID="$!"
}

ensure_arch_system_updated() {
    $ARCH_SYSTEM_UPDATED && return 0
    if $DRY_RUN; then
        warn "Dry-run only: on Garuda/Arch, fully update and reboot the host before installing packages."
        return 0
    fi
    if $AUTO_YES || [[ ! -t 0 ]]; then
        err "Refusing Arch/Garuda package installation without --arch-system-updated."
        err "First complete Garuda's full system update (garuda-update/update), reboot, then rerun with --arch-system-updated."
        return 1
    fi
    printf "\n%sArch/Garuda safety check:%s Run the full distribution update and reboot before installing Sidr packages. Have you done that? [y/N]: " "$C_BOLD" "$C_RESET"
    local reply=""
    read -r reply || reply=""
    case "${reply,,}" in
        y|yes)
            ARCH_SYSTEM_UPDATED=true
            return 0
            ;;
        *)
            err "Update and reboot Garuda/Arch first, then rerun the installer."
            return 1
            ;;
    esac
}

detect_distro() {
    if [[ -e /etc/NIXOS ]] || command -v nixos-rebuild >/dev/null 2>&1; then
        DISTRO_FAMILY="nixos"
        DISTRO_ID="nixos"
        DISTRO_NAME="NixOS"
        PKG_MGR="nix"
        return 0
    fi

    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        source /etc/os-release
        DISTRO_ID="${ID:-unknown}"
        DISTRO_VERSION_ID="${VERSION_ID:-}"
        DISTRO_NAME="${PRETTY_NAME:-$DISTRO_ID}"
        local id_like="${ID_LIKE:-}"
        local combined="${DISTRO_ID,,} ${id_like,,}"

        case "$combined" in
            *arch*|*garuda*|*cachyos*|*endeavouros*|*manjaro*)
                DISTRO_FAMILY="arch"
                PKG_MGR="pacman"
                ;;
            *fedora*)
                DISTRO_FAMILY="fedora"
                PKG_MGR="dnf"
                ;;
            *ubuntu*|*pop*|*mint*)
                DISTRO_FAMILY="ubuntu"
                PKG_MGR="apt"
                ;;
            *debian*)
                DISTRO_FAMILY="debian"
                PKG_MGR="apt"
                ;;
            *opensuse*|*suse*)
                DISTRO_FAMILY="opensuse"
                PKG_MGR="zypper"
                ;;
            *void*)
                DISTRO_FAMILY="void"
                PKG_MGR="xbps-install"
                ;;
            *)
                if command -v nix-env >/dev/null 2>&1 && [[ -d /nix/store ]]; then
                    DISTRO_FAMILY="nixos"
                    PKG_MGR="nix"
                elif command -v pacman >/dev/null 2>&1; then
                    DISTRO_FAMILY="arch"; PKG_MGR="pacman"
                elif command -v dnf >/dev/null 2>&1; then
                    DISTRO_FAMILY="fedora"; PKG_MGR="dnf"
                elif command -v apt-get >/dev/null 2>&1; then
                    DISTRO_FAMILY="debian"; PKG_MGR="apt"
                elif command -v zypper >/dev/null 2>&1; then
                    DISTRO_FAMILY="opensuse"; PKG_MGR="zypper"
                fi
                ;;
        esac
    fi

    if [[ "$DISTRO_FAMILY" == "arch" ]]; then
        if command -v paru >/dev/null 2>&1; then
            AUR_HELPER="paru"
        elif command -v yay >/dev/null 2>&1; then
            AUR_HELPER="yay"
        fi
    fi
}

_has_any_bin() {
    local b
    for b in "$@"; do
        if command -v "$b" >/dev/null 2>&1; then
            return 0
        fi
    done
    return 1
}

audit_dependencies() {
    MISSING_REQ_TOOLS=()
    MISSING_WINE_TOOLS=()

    local -a req_checks=(
        "quickshell|quickshell"
        "hyprland|Hyprland hyprctl"
        "python3|python3"
        "gio|gio"
        "xdg-utils|xdg-mime"
        "wl-clipboard|wl-copy"
        "grim|grim"
        "slurp|slurp"
        "jq|jq"
        "curl|curl"
        "brightnessctl|brightnessctl"
        "playerctl|playerctl"
        "pipewire|pw-play paplay wpctl"
        "fprintd|fprintd-list"
    )
    local entry label bins
    for entry in "${req_checks[@]}"; do
        label="${entry%%|*}"
        bins="${entry#*|}"
        # shellcheck disable=SC2086
        if _has_any_bin $bins; then
            ok "Required: $label"
        else
            warn "Missing required: $label"
            MISSING_REQ_TOOLS+=("$label")
        fi
    done

    local -a wine_checks=(
        "wine|wine wine64"
        "winetricks|winetricks"
        "wtype|wtype"
        "7z|7z"
    )
    for entry in "${wine_checks[@]}"; do
        label="${entry%%|*}"
        bins="${entry#*|}"
        # shellcheck disable=SC2086
        if _has_any_bin $bins; then
            ok "Optional (.exe): $label"
        else
            info "Optional (.exe) not present: $label"
            MISSING_WINE_TOOLS+=("$label")
        fi
    done

    local has_static_ttf=false font_cand
    for font_cand in \
        /usr/share/fonts/liberation/LiberationSans-Regular.ttf \
        /usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf \
        /usr/share/fonts/liberation-sans/LiberationSans-Regular.ttf \
        /usr/share/fonts/noto/NotoSans-Regular.ttf \
        /usr/share/fonts/truetype/noto/NotoSans-Regular.ttf \
        /run/current-system/sw/share/X11/fonts/LiberationSans-Regular.ttf; do
        if [[ -f "$font_cand" ]]; then
            has_static_ttf=true
            break
        fi
    done
    if $has_static_ttf; then
        ok "Optional (.exe): static TrueType fonts (Liberation/Noto)"
    else
        info "Optional (.exe) not present: ttf-liberation (static TrueType fonts for Wine/JavaFX)"
        MISSING_WINE_TOOLS+=("ttf-liberation")
    fi

    case "$DISTRO_FAMILY" in
        arch|fedora|opensuse|void)
            local has_gecko=false gdir
            for gdir in /usr/share/wine/gecko /usr/share/wine-gecko /opt/wine/gecko; do
                if [[ -d "$gdir" ]] && [[ -n "$(ls -A "$gdir" 2>/dev/null)" ]]; then
                    has_gecko=true
                    break
                fi
            done
            if $has_gecko; then
                ok "Optional (.exe): wine-gecko"
            else
                info "Optional (.exe) not present: wine-gecko (needed for embedded HTML panes)"
                MISSING_WINE_TOOLS+=("wine-gecko")
            fi
            ;;
    esac
}

_prompt_yn() {
    local prompt_text="$1"
    local default_yes="$2" # "true" for [Y/n], "false" for [y/N]
    if $AUTO_YES; then
        [[ "$default_yes" == "true" ]] && return 0 || return 1
    fi
    if $DRY_RUN || [[ ! -t 0 ]]; then
        [[ "$default_yes" == "true" ]] && return 0 || return 1
    fi
    local reply=""
    printf "\n%s" "$prompt_text"
    read -r reply || reply=""
    case "${reply,,}" in
        y|yes) return 0 ;;
        n|no)  return 1 ;;
        *)     [[ "$default_yes" == "true" ]] && return 0 || return 1 ;;
    esac
}

_map_tool_to_pkg() {
    local family="$1"
    local tool="$2"
    case "$family:$tool" in
        arch:quickshell)    echo "quickshell" ;;
        arch:hyprland)      echo "hyprland" ;;
        arch:python3)       echo "python" ;;
        arch:gio)           echo "glib2" ;;
        arch:xdg-utils)     echo "xdg-utils" ;;
        arch:wl-clipboard)  echo "wl-clipboard" ;;
        arch:grim)          echo "grim" ;;
        arch:slurp)         echo "slurp" ;;
        arch:jq)            echo "jq" ;;
        arch:curl)          echo "curl" ;;
        arch:brightnessctl) echo "brightnessctl" ;;
        arch:playerctl)     echo "playerctl" ;;
        arch:pipewire)      echo "pipewire wireplumber" ;;
        arch:fprintd)       echo "fprintd" ;;
        arch:wine)           echo "wine" ;;
        arch:wine-gecko)     echo "wine-gecko" ;;
        arch:winetricks)     echo "winetricks" ;;
        arch:wtype)          echo "wtype" ;;
        arch:7z)             echo "7zip" ;;
        arch:ttf-liberation) echo "ttf-liberation" ;;

        fedora:quickshell)    echo "quickshell" ;;
        fedora:hyprland)      echo "hyprland" ;;
        fedora:python3)       echo "python3" ;;
        fedora:gio)           echo "glib2" ;;
        fedora:xdg-utils)     echo "xdg-utils" ;;
        fedora:wl-clipboard)  echo "wl-clipboard" ;;
        fedora:grim)          echo "grim" ;;
        fedora:slurp)         echo "slurp" ;;
        fedora:jq)            echo "jq" ;;
        fedora:curl)          echo "curl" ;;
        fedora:brightnessctl) echo "brightnessctl" ;;
        fedora:playerctl)     echo "playerctl" ;;
        fedora:pipewire)      echo "pipewire wireplumber pipewire-utils" ;;
        fedora:fprintd)       echo "fprintd" ;;
        fedora:wine)           echo "wine" ;;
        fedora:wine-gecko)     echo "mingw32-wine-gecko mingw64-wine-gecko" ;;
        fedora:winetricks)     echo "winetricks" ;;
        fedora:wtype)          echo "wtype" ;;
        fedora:7z)             echo "p7zip-plugins" ;;
        fedora:ttf-liberation) echo "liberation-sans-fonts" ;;

        ubuntu:quickshell|debian:quickshell)       echo "quickshell" ;;
        ubuntu:hyprland|debian:hyprland)           echo "hyprland" ;;
        ubuntu:python3|debian:python3)             echo "python3" ;;
        ubuntu:gio|debian:gio)                     echo "libglib2.0-bin" ;;
        ubuntu:xdg-utils|debian:xdg-utils)         echo "xdg-utils" ;;
        ubuntu:wl-clipboard|debian:wl-clipboard)   echo "wl-clipboard" ;;
        ubuntu:grim|debian:grim)                   echo "grim" ;;
        ubuntu:slurp|debian:slurp)                 echo "slurp" ;;
        ubuntu:jq|debian:jq)                       echo "jq" ;;
        ubuntu:curl|debian:curl)                   echo "curl" ;;
        ubuntu:brightnessctl|debian:brightnessctl) echo "brightnessctl" ;;
        ubuntu:playerctl|debian:playerctl)         echo "playerctl" ;;
        ubuntu:pipewire|debian:pipewire)           echo "pipewire wireplumber pulseaudio-utils" ;;
        ubuntu:fprintd|debian:fprintd)              echo "fprintd" ;;
        ubuntu:wine|debian:wine)                   echo "wine" ;;
        ubuntu:winetricks|debian:winetricks)       echo "winetricks" ;;
        ubuntu:wtype|debian:wtype)                 echo "wtype" ;;
        ubuntu:7z|debian:7z)                       echo "p7zip-full" ;;
        ubuntu:ttf-liberation|debian:ttf-liberation) echo "fonts-liberation2" ;;

        opensuse:quickshell)    echo "quickshell" ;;
        opensuse:hyprland)      echo "hyprland" ;;
        opensuse:python3)       echo "python3" ;;
        opensuse:gio)           echo "glib2-tools" ;;
        opensuse:xdg-utils)     echo "xdg-utils" ;;
        opensuse:wl-clipboard)  echo "wl-clipboard" ;;
        opensuse:grim)          echo "grim" ;;
        opensuse:slurp)         echo "slurp" ;;
        opensuse:jq)            echo "jq" ;;
        opensuse:curl)          echo "curl" ;;
        opensuse:brightnessctl) echo "brightnessctl" ;;
        opensuse:playerctl)     echo "playerctl" ;;
        opensuse:pipewire)      echo "pipewire wireplumber" ;;
        opensuse:fprintd)       echo "fprintd" ;;
        opensuse:wine)           echo "wine" ;;
        opensuse:wine-gecko)     echo "wine-gecko" ;;
        opensuse:winetricks)     echo "winetricks" ;;
        opensuse:wtype)          echo "wtype" ;;
        opensuse:7z)             echo "7zip" ;;
        opensuse:ttf-liberation) echo "liberation-fonts" ;;

        nixos:quickshell)    echo "quickshell" ;;
        nixos:hyprland)      echo "hyprland" ;;
        nixos:python3)       echo "python3" ;;
        nixos:gio)           echo "glib" ;;
        nixos:xdg-utils)     echo "xdg-utils" ;;
        nixos:wl-clipboard)  echo "wl-clipboard" ;;
        nixos:grim)          echo "grim" ;;
        nixos:slurp)         echo "slurp" ;;
        nixos:jq)            echo "jq" ;;
        nixos:curl)          echo "curl" ;;
        nixos:brightnessctl) echo "brightnessctl" ;;
        nixos:playerctl)     echo "playerctl" ;;
        nixos:pipewire)      echo "pipewire wireplumber" ;;
        nixos:fprintd)       echo "fprintd" ;;
        nixos:wine)           echo "wineWowPackages.stable" ;;
        nixos:winetricks)     echo "winetricks" ;;
        nixos:wtype)          echo "wtype" ;;
        nixos:7z)             echo "p7zip" ;;
        nixos:ttf-liberation) echo "liberation_ttf" ;;

        void:hyprland)      echo "hyprland" ;;
        void:python3)       echo "python3" ;;
        void:gio)           echo "glib" ;;
        void:xdg-utils)     echo "xdg-utils" ;;
        void:wl-clipboard)  echo "wl-clipboard" ;;
        void:grim)          echo "grim" ;;
        void:slurp)         echo "slurp" ;;
        void:jq)            echo "jq" ;;
        void:curl)          echo "curl" ;;
        void:brightnessctl) echo "brightnessctl" ;;
        void:playerctl)     echo "playerctl" ;;
        void:pipewire)      echo "pipewire wireplumber" ;;
        void:fprintd)       echo "fprintd" ;;
        void:wine)           echo "wine" ;;
        void:wine-gecko)     echo "wine-gecko" ;;
        void:winetricks)     echo "winetricks" ;;
        void:wtype)          echo "wtype" ;;
        void:7z)             echo "7zip" ;;
        void:ttf-liberation) echo "liberation-fonts-ttf" ;;
    esac
}

prompt_wine_choice() {
    if [[ "$INSTALL_WINE" != "ask" ]]; then
        [[ "$INSTALL_WINE" == "true" ]] && info "Optional Windows (.exe) support enabled via CLI flag."
        [[ "$INSTALL_WINE" == "false" ]] && info "Skipping optional Windows (.exe) tools (--no-wine)."
        return 0
    fi
    if (( ${#MISSING_WINE_TOOLS[@]} == 0 )); then
        INSTALL_WINE="false"
        return 0
    fi
    if $DRY_RUN || $AUTO_YES || [[ ! -t 0 ]]; then
        INSTALL_WINE="false"
        info "Keeping lean base footprint: skipping optional Windows (.exe) tools (${MISSING_WINE_TOOLS[*]}). Pass --with-wine to include."
        return 0
    fi
    if _prompt_yn "${C_BOLD}Optional Windows (.exe) Layer:${C_RESET} Install missing wine/winetricks/wine-gecko/7z/ttf-liberation/wtype (${MISSING_WINE_TOOLS[*]})? [y/N]: " "false"; then
        INSTALL_WINE="true"
        ok "Optional Windows (.exe) tools selected."
    else
        INSTALL_WINE="false"
        info "Skipping optional Windows (.exe) tools (base footprint remains 0 MB Wine overhead)."
    fi
}

cleanup_conflicting_notifiers() {
    local -a conflicts=()
    local -a active_procs=()
    local -a active_units=()
    local svc
    for svc in dunst mako swaync fnott; do
        if pgrep -x "$svc" >/dev/null 2>&1; then
            active_procs+=("$svc")
            conflicts+=("$svc")
        fi
        if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
            if systemctl --user is-enabled "${svc}.service" >/dev/null 2>&1 || systemctl --user is-active "${svc}.service" >/dev/null 2>&1; then
                active_units+=("${svc}.service")
                [[ " ${conflicts[*]} " != *" $svc "* ]] && conflicts+=("$svc")
            fi
        fi
    done

    if (( ${#conflicts[@]} == 0 )); then
        ok "No conflicting notification daemons running (Quickshell owns org.freedesktop.Notifications)."
        return 0
    fi

    warn "Conflicting notification daemon(s) detected: ${conflicts[*]}"
    warn "Leaving them untouched to preserve your existing desktop setup; Quickshell notifications may not appear until you choose one notification daemon."
}

install_deps() {
    step_banner "Step 1/4 — Auditing & Installing Dependencies ($DISTRO_NAME / $PKG_MGR)"

    audit_dependencies
    if $SKIP_DEPS; then
        info "Skipping system dependency installation (--no-deps)."
        return 0
    fi

    prompt_wine_choice

    local sddm_enabled=false
    [[ "$INSTALL_SDDM" == "true" ]] && sddm_enabled=true

    local -a batch_pkgs=()
    local t mapped p
    for t in "${MISSING_REQ_TOOLS[@]}"; do
        mapped="$(_map_tool_to_pkg "$DISTRO_FAMILY" "$t")"
        if [[ -z "$mapped" ]]; then
            err "No package mapping for required dependency '$t' on $DISTRO_NAME."
            err "Install it for this distribution, then rerun ./install.sh --deps-only."
            return 1
        fi
        for p in $mapped; do
            [[ " ${batch_pkgs[*]} " != *" $p "* ]] && batch_pkgs+=("$p")
        done
    done

    # Core Qt6 / portal / font runtime packages ensured when installing required deps or SDDM
    local -a core_extra=()
    case "$DISTRO_FAMILY" in
        arch)
            core_extra=(qt6-declarative qt6-svg qt6-imageformats qt6-multimedia qt6-5compat imagemagick zip python-gobject breeze-icons inter-font ttf-jetbrains-mono-nerd xdg-desktop-portal-hyprland xdg-desktop-portal-gtk)
            $sddm_enabled && core_extra+=(sddm)
            ;;
        fedora)
            core_extra=(qt6-qtdeclarative qt6-qtsvg qt6-qtimageformats qt6-qtmultimedia qt6-qt5compat ImageMagick zip python3-gobject breeze-icon-theme rsms-inter-fonts jetbrains-mono-fonts xdg-desktop-portal-hyprland xdg-desktop-portal-gtk)
            $sddm_enabled && core_extra+=(sddm)
            ;;
        ubuntu|debian)
            core_extra=(qml6-module-qtquick-effects qml6-module-qtquick-layouts qml6-module-qt-labs-folderlistmodel qt6-svg-dev qml6-module-qt5compat-graphicaleffects qt6-image-formats-plugins imagemagick zip python3-gi breeze-icon-theme fonts-inter fonts-jetbrains-mono xdg-desktop-portal-hyprland)
            $sddm_enabled && core_extra+=(sddm)
            ;;
        opensuse)
            core_extra=(qt6-declarative-imports qt6-svg qt6-imageformats qt6-multimedia qt6-5compat ImageMagick zip python3-gobject breeze5-icons inter-fonts jetbrains-mono-fonts)
            $sddm_enabled && core_extra+=(sddm-qt6)
            ;;
        void)
            core_extra=(qt6-declarative qt6-svg qt6-imageformats qt6-multimedia qt6-5compat ImageMagick zip python3-gobject breeze-icons font-inter)
            $sddm_enabled && core_extra+=(sddm)
            ;;
        nixos)
            core_extra=(qt6.qtsvg qt6.qtimageformats qt6.qtmultimedia qt6.qt5compat qt6.qtdeclarative imagemagick zip python3Packages.pygobject3 kdePackages.breeze-icons inter nerd-fonts.jetbrains-mono)
            ;;
    esac

    if (( ${#MISSING_REQ_TOOLS[@]} > 0 )) || $sddm_enabled; then
        for p in "${core_extra[@]}"; do
            if (( ${#MISSING_REQ_TOOLS[@]} > 0 )) || [[ "$p" == "sddm" || "$p" == "sddm-qt6" ]]; then
                [[ " ${batch_pkgs[*]} " != *" $p "* ]] && batch_pkgs+=("$p")
            fi
        done
    fi

    local -a wine_pkgs=()
    if [[ "$INSTALL_WINE" == "true" ]]; then
        for t in "${MISSING_WINE_TOOLS[@]}"; do
            mapped="$(_map_tool_to_pkg "$DISTRO_FAMILY" "$t")"
            for p in $mapped; do
                [[ " ${wine_pkgs[*]} " != *" $p "* ]] && wine_pkgs+=("$p")
            done
        done
    fi

    if (( ${#batch_pkgs[@]} == 0 && ${#wine_pkgs[@]} == 0 )); then
        ok "All required dependencies are already installed (0 packages needed)."
        return 0
    fi

    local do_req=false
    if (( ${#batch_pkgs[@]} > 0 )); then
        if $DRY_RUN; then
            do_req=true
        elif _prompt_yn "${C_BOLD}Required Dependencies:${C_RESET} Install (${batch_pkgs[*]}) in a single batched command via $PKG_MGR? [Y/n]: " "true"; then
            do_req=true
        else
            err "Required dependencies remain missing: ${batch_pkgs[*]}"
            return 1
        fi
    fi

    local -a all_pkgs=()
    $do_req && all_pkgs+=("${batch_pkgs[@]}")
    if (( ${#wine_pkgs[@]} > 0 )); then
        all_pkgs+=("${wine_pkgs[@]}")
    fi

    if (( ${#all_pkgs[@]} == 0 )); then
        return 0
    fi

    case "$DISTRO_FAMILY" in
        nixos)
            if command -v nix >/dev/null 2>&1; then
                local -a nix_refs=()
                for p in "${all_pkgs[@]}"; do
                    nix_refs+=("nixpkgs#$p")
                done
                if $DRY_RUN; then
                    run_cmd nix profile install "${nix_refs[@]}"
                elif nix profile --help >/dev/null 2>&1; then
                    run_with_retry "nix profile install" nix profile install "${nix_refs[@]}"
                elif command -v nix-env >/dev/null 2>&1; then
                    local -a nix_attrs=()
                    for p in "${all_pkgs[@]}"; do
                        nix_attrs+=(-iA "nixos.$p")
                    done
                    run_with_retry "nix-env install" nix-env "${nix_attrs[@]}"
                fi
            else
                warn "Nix CLI not found; add packages (${all_pkgs[*]}) to configuration.nix."
            fi
            ;;
        arch)
            local pac_flags=(--needed)
            $AUTO_YES && pac_flags+=(--noconfirm)
            local -a repo_avail=()
            local -a aur_needed=()

            if $DRY_RUN; then
                info "[DRY-RUN] Real install command is pacman -S (not a whole-system update). Fully update Garuda/Arch first."
                run_cmd sudo pacman -S "${pac_flags[@]}" "${all_pkgs[@]}"
                [[ -n "$AUR_HELPER" ]] && info "[DRY-RUN] AUR fallback (${AUR_HELPER}) available for any non-repo packages."
                return 0
            fi

            ensure_arch_system_updated || return 1
            ensure_sudo

            for pkg in "${all_pkgs[@]}"; do
                if pacman -Si "$pkg" >/dev/null 2>&1; then
                    repo_avail+=("$pkg")
                else
                    aur_needed+=("$pkg")
                fi
            done

            if (( ${#repo_avail[@]} > 0 )); then
                run_with_retry "pacman batched install" sudo pacman -S "${pac_flags[@]}" "${repo_avail[@]}"
            fi
            if (( ${#aur_needed[@]} > 0 )); then
                if [[ -n "$AUR_HELPER" ]]; then
                    if $AUTO_YES || [[ ! -t 0 ]]; then
                        warn "Skipping AUR packages in non-interactive mode: ${aur_needed[*]}"
                        warn "Review their PKGBUILDs, then install manually with $AUR_HELPER -S ${aur_needed[*]}"
                    elif _prompt_yn "${C_BOLD}AUR Packages:${C_RESET} Build and install (${aur_needed[*]}) using $AUR_HELPER? Review PKGBUILDs first. [y/N]: " "false"; then
                        run_with_retry "$AUR_HELPER AUR packages" "$AUR_HELPER" -S --needed "${aur_needed[@]}" || true
                    else
                        warn "Skipped AUR packages: ${aur_needed[*]}"
                    fi
                else
                    warn "No AUR helper (paru/yay) found for: ${aur_needed[*]}"
                    err "Required dependencies are unavailable from configured repositories: ${aur_needed[*]}"
                    return 1
                fi
            fi
            ;;
        fedora)
            ensure_sudo
            local dnf_flags=()
            $AUTO_YES && dnf_flags+=(-y)
            if $DRY_RUN || ! dnf list --available quickshell >/dev/null 2>&1; then
                info "Enabling Fedora COPR repo errornointernet/quickshell..."
                run_with_retry "COPR quickshell" sudo dnf copr enable -y errornointernet/quickshell
            fi
            run_with_retry "dnf batched install" sudo dnf install "${dnf_flags[@]}" "${all_pkgs[@]}"
            ;;
        ubuntu)
            ensure_sudo
            local apt_flags=()
            $AUTO_YES && apt_flags+=(-y)
            if ! command -v quickshell >/dev/null 2>&1; then
                run_with_retry "apt update & software-properties-common" sudo apt-get update
                run_with_retry "install add-apt-repository" sudo apt-get install -y software-properties-common
                info "Enabling Ubuntu PPA ppa:avengemedia/danklinux for Quickshell..."
                run_with_retry "add PPA danklinux" sudo add-apt-repository -y ppa:avengemedia/danklinux
            fi
            run_with_retry "apt update" sudo apt-get update
            apt_install_safely "apt batched install" sudo apt-get install "${apt_flags[@]}" "${all_pkgs[@]}"
            ;;
        debian)
            ensure_sudo
            local apt_flags=()
            $AUTO_YES && apt_flags+=(-y)
            if ! command -v quickshell >/dev/null 2>&1; then
                local deb_ver="${DISTRO_VERSION_ID:-12}"
                local obs_suite="Debian_${deb_ver}"
                [[ "${DISTRO_ID,,}" == "debian" && -z "${DISTRO_VERSION_ID:-}" ]] && obs_suite="Debian_Testing"
                local obs_base="https://download.opensuse.org/repositories/home:/AvengeMedia:/danklinux/${obs_suite}"
                info "Configuring OBS repository ($obs_suite) for Quickshell on Debian..."
                run_with_retry "apt base prerequisites" sudo apt-get update
                run_with_retry "apt curl gnupg" sudo apt-get install -y curl gnupg ca-certificates
                if $DRY_RUN; then
                    info "[DRY-RUN] curl -fsSL ${obs_base}/Release.key | gpg --dearmor | sudo tee /usr/share/keyrings/danklinux-obs.gpg"
                    info "[DRY-RUN] write /etc/apt/sources.list.d/home:AvengeMedia:danklinux.list"
                else
                    curl -fsSL "${obs_base}/Release.key" | gpg --dearmor | sudo tee /usr/share/keyrings/danklinux-obs.gpg >/dev/null
                    printf 'deb [signed-by=/usr/share/keyrings/danklinux-obs.gpg] %s/ /\n' "$obs_base" \
                        | sudo tee /etc/apt/sources.list.d/home:AvengeMedia:danklinux.list >/dev/null
                fi
            fi
            run_with_retry "apt update" sudo apt-get update
            apt_install_safely "apt batched install" sudo apt-get install "${apt_flags[@]}" "${all_pkgs[@]}"
            ;;
        opensuse)
            ensure_sudo
            local zyp_flags=(--non-interactive)
            local obs_url="https://download.opensuse.org/repositories/home:/AvengeMedia:/danklinux/openSUSE_Tumbleweed/home:AvengeMedia:danklinux.repo"
            if ! $DRY_RUN && ! zypper repos | grep -qi "danklinux"; then
                info "Adding openSUSE OBS repo home:AvengeMedia:danklinux..."
                run_with_retry "zypper addrepo" sudo zypper addrepo -f "$obs_url" || true
            elif $DRY_RUN; then
                run_cmd sudo zypper addrepo -f "$obs_url"
            fi
            run_with_retry "zypper refresh" sudo zypper --gpg-auto-import-keys refresh
            run_with_retry "zypper batched install" sudo zypper "${zyp_flags[@]}" install -y "${all_pkgs[@]}"
            ;;
        void)
            ensure_sudo
            run_with_retry "xbps-install batched" sudo xbps-install -Sy "${all_pkgs[@]}"
            warn "On Void Linux, build quickshell from source if not packaged in xbps."
            ;;
        *)
            err "Unrecognized distro ($DISTRO_NAME); cannot install required packages: ${all_pkgs[*]}"
            return 1
            ;;
    esac
    audit_dependencies
    if (( ${#MISSING_REQ_TOOLS[@]} > 0 )); then
        err "Dependency installation did not provide required tools: ${MISSING_REQ_TOOLS[*]}"
        return 1
    fi
    ok "Dependency phase complete."
}

install_setups() {
    step_banner "Step 2/4 — Enabling User Audio, Notification Ownership & Runtime Directories"

    run_cmd mkdir -p "$DATA_DIR" "$SIDR_CFG_DIR" "$SIDR_DATA_DIR" "$HOME/.local/bin" "$CACHE_DIR" "$BACKUP_BASE" "$DESKTOP_DIR" "$ICON_DIR"
    $DRY_RUN || chmod 700 "$SIDR_CFG_DIR" 2>/dev/null || true
    cleanup_conflicting_notifiers

    if command -v systemctl >/dev/null 2>&1; then
        if $DRY_RUN; then
            info "[DRY-RUN] Would verify NetworkManager / bluetooth units if present."
        else
            if systemctl list-unit-files NetworkManager.service 2>/dev/null | grep -q NetworkManager; then
                systemctl is-enabled NetworkManager.service >/dev/null 2>&1 || warn "NetworkManager exists but is disabled; enable with: sudo systemctl enable --now NetworkManager"
            fi
            if [[ -d /sys/class/bluetooth ]] && [[ -n "$(ls -A /sys/class/bluetooth 2>/dev/null || true)" ]]; then
                systemctl is-enabled bluetooth.service >/dev/null 2>&1 || warn "Bluetooth adapter found; enable with: sudo systemctl enable --now bluetooth"
            fi
        fi
    fi

    ok "Runtime directories configured; existing user services and group membership were left unchanged."
}

backup_target_to_manifest() {
    local target="$1"
    local backup_dir="$2"
    local manifest="$3"
    local action_kind="$4"

    if [[ -e "$target" || -L "$target" ]]; then
        local rel="${target#"$HOME/"}"
        local bpath="$backup_dir/$rel"
        run_cmd mkdir -p "$(dirname "$bpath")"
        run_cmd mv "$target" "$bpath"
        if ! $DRY_RUN; then
            printf '%s|%s|%s\n' "$action_kind" "$target" "$bpath" >> "$manifest"
        fi
        info "Backed up existing $target -> $bpath"
    else
        if ! $DRY_RUN; then
            printf '%s|%s|\n' "$action_kind" "$target" >> "$manifest"
        fi
    fi
}

install_files() {
    step_banner "Step 3/4 — Deploying Sidr Files & Non-Destructive Hyprland Hooks"

    local ts
    ts="$(date +%Y%m%d-%H%M%S)-$$"
    local backup_dir="$BACKUP_BASE/$ts"
    local manifest="$backup_dir/manifest.txt"

    run_cmd mkdir -p "$backup_dir" "$(dirname "$QS_TARGET")"
    if ! $DRY_RUN; then
        : > "$manifest"
    fi

    # 1. Symlink shell/ -> ~/.config/quickshell/ai-native-shell
    if [[ -L "$QS_TARGET" ]] && [[ "$(readlink -f "$QS_TARGET")" == "$REPO_ROOT/shell" ]]; then
        ok "Quickshell symlink already points to $REPO_ROOT/shell"
        if ! $DRY_RUN; then
            printf 'SYMLINK|%s|\n' "$QS_TARGET" >> "$manifest"
        fi
    else
        backup_target_to_manifest "$QS_TARGET" "$backup_dir" "$manifest" "SYMLINK"
        run_cmd ln -s "$REPO_ROOT/shell" "$QS_TARGET"
        ok "Linked $QS_TARGET -> $REPO_ROOT/shell"
    fi

    # 2. Deploy integration scripts/shaders/Lua configs into ~/.config/hypr/ai-native-shell/
    backup_target_to_manifest "$HYPR_CONF_DIR" "$backup_dir" "$manifest" "COPY"
    run_cmd mkdir -p "$HYPR_CONF_DIR"
    run_cmd cp -r "$REPO_ROOT/integrations/hyprland/"* "$HYPR_CONF_DIR/"
    run_cmd chmod +x "$HYPR_CONF_DIR/scripts/"*.sh "$HYPR_CONF_DIR/scripts/"*.py 2>/dev/null || true
    if [[ -d "$HOME/.config/hypr/scripts" ]]; then
        backup_target_to_manifest "$HOME/.config/hypr/scripts/reload-shell.sh" "$backup_dir" "$manifest" "COPY"
        run_cmd cp "$REPO_ROOT/integrations/hyprland/scripts/reload-shell.sh" "$HOME/.config/hypr/scripts/reload-shell.sh"
        run_cmd chmod +x "$HOME/.config/hypr/scripts/reload-shell.sh" 2>/dev/null || true
    fi

    # Build optional native Hyprland Genie minimize plugin if compiler + headers exist
    if [[ -x "$REPO_ROOT/integrations/hyprland/plugins/sidr-minimize/build.sh" ]] \
        && command -v g++ >/dev/null 2>&1 \
        && pkg-config --exists hyprland 2>/dev/null; then
        if $DRY_RUN; then
            info "[DRY-RUN] Build libsidr-minimize.so -> ~/.local/share/hyprland-sidr/libsidr-minimize.so"
        else
            if "$REPO_ROOT/integrations/hyprland/plugins/sidr-minimize/build.sh" >/dev/null 2>&1; then
                ok "Built native Hyprland Genie minimize plugin (~/.local/share/hyprland-sidr/libsidr-minimize.so)"
            else
                warn "Optional sidr-minimize plugin build failed; falling back to special:minimized."
            fi
        fi
    fi

    # Generate clean drop-in main.conf for Hyprland .conf users
    if $DRY_RUN; then
        info "[DRY-RUN] Write drop-in config: $HYPR_CONF_DIR/main.conf"
    else
        cat > "$HYPR_CONF_DIR/main.conf" <<EOF
# Sidr (ai-native-shell) — Hyprland Drop-In Integration
# Managed by install.sh; uninstall removes this cleanly.
exec-once = quickshell -p $QS_TARGET/shell.qml
$( [[ -f "$HOME/.local/share/hyprland-sidr/libsidr-minimize.so" ]] && echo "plugin = $HOME/.local/share/hyprland-sidr/libsidr-minimize.so" )

layerrule = blur on, ignore_alpha 0.2, match:namespace ^ai-native-shell-(panel|notch|dock|dock-ai|dock-ai-popup|dock-music|dock-music-popup|dock-tooltip|dock-menu|quicksettings|notification-center|notifications|bluetooth|sound|parcel|switcher|volume-osd|displaymode|lockscreen-preview|open-with|snap-layouts|snap-assist|capture)$
layerrule = blur on, ignore_alpha 0.15, match:namespace ^ai-native-shell-overview$
layerrule = no_screen_share on, match:namespace ^ai-native-shell-recording-indicator$
windowrule = float on, center on, match:class ^(.*\.exe|wine.*|explorer\.exe)$
EOF
    fi

    # Non-destructive Hyprland entry hook
    if [[ -f "$HYPR_LUA_CONF" ]]; then
        ok "Detected modular Hyprland Lua config ($HYPR_LUA_CONF); leaving existing Lua layout intact."
    elif [[ -f "$HYPR_MAIN_CONF" ]]; then
        local marker="# >>> ai-native-shell >>>"
        if grep -qF "$marker" "$HYPR_MAIN_CONF"; then
            ok "Hyprland drop-in block already present in $HYPR_MAIN_CONF"
            if ! $DRY_RUN; then
                printf 'APPEND_CONF|%s|\n' "$HYPR_MAIN_CONF" >> "$manifest"
            fi
        else
            local bak_conf="$backup_dir/hyprland.conf.pre-sidr"
            run_cmd cp "$HYPR_MAIN_CONF" "$bak_conf"
            if $DRY_RUN; then
                info "[DRY-RUN] Append source = $HYPR_CONF_DIR/main.conf to $HYPR_MAIN_CONF"
            else
                cat >> "$HYPR_MAIN_CONF" <<EOF

# >>> ai-native-shell >>>
source = $HYPR_CONF_DIR/main.conf
# <<< ai-native-shell <<<
EOF
                printf 'APPEND_CONF|%s|%s\n' "$HYPR_MAIN_CONF" "$bak_conf" >> "$manifest"
            fi
            ok "Appended idempotent source block to $HYPR_MAIN_CONF"
        fi
    else
        info "No ~/.config/hypr/hyprland.conf yet — launch manually via ./scripts/dev-shell.sh or source $HYPR_CONF_DIR/main.conf."
    fi

    # 3. Install Sidr Settings .desktop entry, CLI symlinks & state dirs
    run_cmd mkdir -p "$SIDR_CFG_DIR" "$SIDR_DATA_DIR" "$SIDR_DATA_DIR/icons" "$HOME/.local/bin" "$HOME/Desktop"
    $DRY_RUN || chmod 700 "$SIDR_CFG_DIR" 2>/dev/null || true

    local desktop_target="$DESKTOP_DIR/sidr-settings.desktop"
    local icon_target="$ICON_DIR/sidr-settings.svg"
    local sidr_icon_target="$ICON_DIR/sidr.svg"
    local store_desktop_target="$DESKTOP_DIR/sidr-store.desktop"
    local store_icon_target="$ICON_DIR/sidr-store.svg"
    local sidr_link_target="$HOME/.local/bin/sidr"
    local hybrid_link_target="$HOME/.local/bin/hybrid-run"
    local webapp_link_target="$HOME/.local/bin/sidr-webapp"
    local launch_webapp_link_target="$HOME/.local/bin/sidr-launch-webapp"
    backup_target_to_manifest "$desktop_target" "$backup_dir" "$manifest" "COPY"
    backup_target_to_manifest "$icon_target" "$backup_dir" "$manifest" "COPY"
    backup_target_to_manifest "$sidr_icon_target" "$backup_dir" "$manifest" "COPY"
    backup_target_to_manifest "$store_desktop_target" "$backup_dir" "$manifest" "COPY"
    backup_target_to_manifest "$store_icon_target" "$backup_dir" "$manifest" "COPY"
    backup_target_to_manifest "$sidr_link_target" "$backup_dir" "$manifest" "COPY"
    backup_target_to_manifest "$hybrid_link_target" "$backup_dir" "$manifest" "COPY"
    backup_target_to_manifest "$webapp_link_target" "$backup_dir" "$manifest" "COPY"
    backup_target_to_manifest "$launch_webapp_link_target" "$backup_dir" "$manifest" "COPY"

    if $DRY_RUN; then
        info "[DRY-RUN] Install $desktop_target, $store_desktop_target, and icons"
        info "[DRY-RUN] Link ~/.local/bin/sidr, sidr-webapp, sidr-launch-webapp, hybrid-run"
    else
        sed "s|/home/hell/projects/ai-native-shell|$REPO_ROOT|g" \
            "$REPO_ROOT/integrations/applications/sidr-settings.desktop" > "$desktop_target"
        cp "$REPO_ROOT/integrations/icons/sidr-settings.svg" "$icon_target"
        if [[ -f "$REPO_ROOT/assets/icons/sidr.svg" ]]; then
            cp "$REPO_ROOT/assets/icons/sidr.svg" "$sidr_icon_target"
        elif [[ -f "$REPO_ROOT/integrations/icons/sidr.svg" ]]; then
            cp "$REPO_ROOT/integrations/icons/sidr.svg" "$sidr_icon_target"
        fi
        if [[ -f "$REPO_ROOT/integrations/applications/sidr-store.desktop" ]]; then
            sed "s|/home/hell/projects/ai-native-shell|$REPO_ROOT|g" \
                "$REPO_ROOT/integrations/applications/sidr-store.desktop" > "$store_desktop_target"
        fi
        if [[ -f "$REPO_ROOT/integrations/icons/sidr-store.svg" ]]; then
            cp "$REPO_ROOT/integrations/icons/sidr-store.svg" "$store_icon_target"
        fi
        local sidr_src="$REPO_ROOT/bin/sidr"
        [[ -f "$sidr_src" ]] || sidr_src="$REPO_ROOT/scripts/sidr"
        ln -sf "$sidr_src" "$sidr_link_target"
        chmod +x "$sidr_src" "$REPO_ROOT/scripts/sidr" "$REPO_ROOT/scripts/"*.sh "$REPO_ROOT/scripts/"*.py 2>/dev/null || true
        for extra_bin in hybrid-run sidr-webapp sidr-launch-webapp; do
            if [[ -f "$REPO_ROOT/bin/$extra_bin" ]]; then
                case "$extra_bin" in
                    hybrid-run) link_target="$hybrid_link_target" ;;
                    sidr-webapp) link_target="$webapp_link_target" ;;
                    sidr-launch-webapp) link_target="$launch_webapp_link_target" ;;
                esac
                ln -sf "$REPO_ROOT/bin/$extra_bin" "$link_target"
                chmod +x "$REPO_ROOT/bin/$extra_bin" || true
            fi
        done
        command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$DESKTOP_DIR" >/dev/null 2>&1 || true
        command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
    fi
    ok "Desktop entry, Sidr Settings icon, and Sidr AI CLI installed."
    if ! command -v ollama >/dev/null 2>&1; then
        info "Optional local LLM: install 'ollama' cleanly if you want local models beyond Offline Diagnostics."
    fi
    configure_exe_handlers "$backup_dir" "$manifest"
}

configure_exe_handlers() {
    if ! command -v wine >/dev/null 2>&1 && ! command -v wine64 >/dev/null 2>&1 && [[ "$INSTALL_WINE" != "true" ]]; then
        info "Optional Windows (.exe) layer: install 'wine' and run './scripts/setup-binfmt.sh' to execute .exe apps directly."
        return 0
    fi

    local mime_desktop="$DESKTOP_DIR/sidr-hybrid-run.desktop"
    local backup_dir="${1:-}"
    local manifest="${2:-}"
    local -a exe_mimes=(
        "application/x-ms-dos-executable"
        "application/x-msdownload"
        "application/x-msi"
    )

    if $DRY_RUN; then
        info "[DRY-RUN] Write $mime_desktop (Exec=$HOME/.local/bin/hybrid-run %f, NoDisplay=true)"
        info "[DRY-RUN] Leave current .exe/.msi default associations unchanged (manual opt-in available)."
        info "[DRY-RUN] update-desktop-database $DESKTOP_DIR"
        if [[ -x "$REPO_ROOT/scripts/setup-binfmt.sh" ]]; then
            info "[DRY-RUN] $REPO_ROOT/scripts/setup-binfmt.sh --install (registers :sidr-exe:M::MZ::/usr/local/bin/hybrid-run:)"
        fi
        if [[ -f "$HOME/.local/share/sidr/wine-base/system.reg" ]] || [[ -n "$(ls -A "$HOME/.local/share/sidr/prefixes" 2>/dev/null)" ]]; then
            info "[DRY-RUN] $REPO_ROOT/bin/hybrid-run --refresh (update static TTF fonts, FASTPATH_SCHEMA=3, Chromium/Java flags)"
        elif [[ "$INSTALL_WINE" == "true" ]]; then
            info "[DRY-RUN] $REPO_ROOT/bin/hybrid-run --setup-runtimes (pre-seed read-only wine-base with static fonts & runtimes)"
        fi
        if [[ "$INSTALL_WINE" == "true" ]] && [[ ! -f "$HOME/.local/share/sidr/dxvk/x64/d3d11.dll" || ! -f "$HOME/.local/share/sidr/vkd3d/x64/d3d12.dll" ]]; then
            info "[DRY-RUN] $REPO_ROOT/bin/hybrid-run --install-runtimes dxvk,vkd3d --yes-runtimes (download DXVK/VKD3D-Proton into ~/.local/share/sidr/)"
        fi
        return 0
    fi

    if [[ -n "$backup_dir" && -n "$manifest" ]]; then
        backup_target_to_manifest "$mime_desktop" "$backup_dir" "$manifest" "COPY"
    fi
    mkdir -p "$DESKTOP_DIR"
    cat > "$mime_desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Sidr Hybrid Wine Runner
Exec=$HOME/.local/bin/hybrid-run %f
MimeType=application/x-ms-dos-executable;application/x-msdownload;application/x-msi;
NoDisplay=true
Terminal=false
EOF

    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$DESKTOP_DIR" >/dev/null 2>&1 || true
    fi
    ok "Installed optional .exe/.msi handler; existing default application associations were left unchanged."
    info "To make Sidr the default manually: xdg-mime default sidr-hybrid-run.desktop ${exe_mimes[*]}"

    if [[ -x "$REPO_ROOT/scripts/setup-binfmt.sh" ]]; then
        if [[ -f /proc/sys/fs/binfmt_misc/sidr-exe ]] && grep -qi "enabled" /proc/sys/fs/binfmt_misc/sidr-exe 2>/dev/null; then
            ok "binfmt_misc (MZ) already active."
        elif $AUTO_YES; then
            info "Skipping system-wide binfmt_misc registration in --yes mode; run scripts/setup-binfmt.sh --install manually if desired."
        elif [[ -t 0 ]] && _prompt_yn "${C_BOLD}Kernel binfmt_misc:${C_RESET} Register MZ magic bytes via ./scripts/setup-binfmt.sh --install (sudo)? [y/N]: " "false"; then
            "$REPO_ROOT/scripts/setup-binfmt.sh" --install || warn "setup-binfmt.sh --install failed; run manually later."
        else
            info "Skipped binfmt_misc registration (run anytime: ./scripts/setup-binfmt.sh --install)."
        fi
    fi

    if [[ -x "$REPO_ROOT/bin/hybrid-run" ]] && (command -v wine >/dev/null 2>&1 || command -v wine64 >/dev/null 2>&1); then
        if [[ "$INSTALL_WINE" == "true" ]] && [[ ! -f "$HOME/.local/share/sidr/dxvk/x64/d3d11.dll" || ! -f "$HOME/.local/share/sidr/vkd3d/x64/d3d12.dll" ]]; then
            local -a missing_rts=()
            [[ ! -f "$HOME/.local/share/sidr/dxvk/x64/d3d11.dll" && ! -d /usr/share/dxvk ]] && missing_rts+=("dxvk")
            [[ ! -f "$HOME/.local/share/sidr/vkd3d/x64/d3d12.dll" && ! -d /usr/share/vkd3d-proton ]] && missing_rts+=("vkd3d")
            if (( ${#missing_rts[@]} > 0 )); then
                local rt_csv
                rt_csv="$(IFS=,; echo "${missing_rts[*]}")"
                if $AUTO_YES || [[ "$INSTALL_WINE" == "true" && ! -t 0 ]] || _prompt_yn "${C_BOLD}Vulkan Direct3D Runtimes:${C_RESET} Download & set up missing (${rt_csv}) into ~/.local/share/sidr/? [Y/n]: " "true"; then
                    if "$REPO_ROOT/bin/hybrid-run" --install-runtimes "$rt_csv" --yes-runtimes >/dev/null 2>&1; then
                        ok "Installed Vulkan Direct3D runtime(s): ${rt_csv}"
                    else
                        warn "Optional runtime download (${rt_csv}) failed; hybrid-run will prompt on demand."
                    fi
                fi
            fi
        fi

        local sidr_base_reg="$HOME/.local/share/sidr/wine-base/system.reg"
        local has_prefixes=false
        if [[ -d "$HOME/.local/share/sidr/prefixes" ]] && [[ -n "$(ls -A "$HOME/.local/share/sidr/prefixes" 2>/dev/null)" ]]; then
            has_prefixes=true
        fi
        if [[ -f "$sidr_base_reg" ]] || $has_prefixes; then
            if "$REPO_ROOT/bin/hybrid-run" --refresh >/dev/null 2>&1; then
                ok "Refreshed Sidr Wine base & prefixes (static TTF fonts, FASTPATH_SCHEMA=3, Chromium/Java flags)."
            else
                warn "hybrid-run --refresh failed; run 'hybrid-run --refresh' manually if needed."
            fi
        elif [[ "$INSTALL_WINE" == "true" ]]; then
            info "Pre-seeding shared read-only Sidr wine-base (static TTF fonts & base runtimes)..."
            if "$REPO_ROOT/bin/hybrid-run" --setup-runtimes >/dev/null 2>&1; then
                ok "Pre-seeded read-only Sidr wine-base."
            else
                warn "hybrid-run --setup-runtimes skipped (wine-base will provision automatically on first .exe launch)."
            fi
        fi
    fi
}

install_sddm() {
    step_banner "Deploying Sidr SDDM Login Theme & Enabling Primary Display Manager"

    local sddm_theme_src="$REPO_ROOT/integrations/sddm/sidr"
    local sddm_theme_dst="/usr/share/sddm/themes/sidr"
    local sddm_conf_dir="/etc/sddm.conf.d"
    local sddm_conf_file="$sddm_conf_dir/10-sidr.conf"
    local shell_cfg="$HOME/.config/ai-native-shell/config.json"

    if [[ ! -d "$sddm_theme_src" ]]; then
        err "Missing SDDM theme directory: $sddm_theme_src"
        return 1
    fi

    ensure_sudo

    if ! $DRY_RUN && sudo test -e "$sddm_conf_file" \
        && sudo test -e "$sddm_conf_file.sidr-backup" \
        && ! sudo grep -qF 'Sidr (ai-native-shell) — Primary SDDM Greeter Configuration' "$sddm_conf_file"; then
        err "Refusing to overwrite unmarked SDDM configuration because an earlier backup already exists."
        return 1
    fi

    if ! command -v sddm >/dev/null 2>&1; then
        case "$DISTRO_FAMILY" in
            arch)
                local pac_flags=(--needed)
                $AUTO_YES && pac_flags+=(--noconfirm)
                ensure_arch_system_updated || return 1
                run_with_retry "install sddm" sudo pacman -S "${pac_flags[@]}" sddm
                ;;
            fedora)
                local dnf_flags=()
                $AUTO_YES && dnf_flags+=(-y)
                run_with_retry "install sddm" sudo dnf install "${dnf_flags[@]}" sddm
                ;;
            ubuntu|debian)
                local apt_flags=()
                $AUTO_YES && apt_flags+=(-y)
                apt_install_safely "install sddm" sudo apt-get install "${apt_flags[@]}" sddm
                ;;
            opensuse)
                run_with_retry "install sddm" sudo zypper --non-interactive install -y sddm-qt6
                ;;
            void)
                run_with_retry "install sddm" sudo xbps-install -Sy sddm
                ;;
            nixos)
                warn "On NixOS, enable SDDM declaratively via services.displayManager.sddm.enable = true and theme packaging."
                ;;
        esac
    fi

    # Resolve user static wallpaper if available so greeter matches LockScreen without $HOME permission issues
    local wall_src=""
    if command -v jq >/dev/null 2>&1 && [[ -r "$shell_cfg" ]]; then
        wall_src="$(jq -r '.theme.wallpaper_path // ""' "$shell_cfg" 2>/dev/null || true)"
    fi
    if [[ -z "$wall_src" || ! -r "$wall_src" ]] && [[ -r "/usr/share/wallpapers/City-Horizon/contents/images/1920x1080.jpg" ]]; then
        wall_src="/usr/share/wallpapers/City-Horizon/contents/images/1920x1080.jpg"
    fi

    if $DRY_RUN; then
        info "[DRY-RUN] sudo mkdir -p /usr/share/sddm/themes $sddm_conf_dir"
        info "[DRY-RUN] Preserve any pre-existing $sddm_theme_dst at $SDDM_THEME_BACKUP before installing Sidr's theme."
        info "[DRY-RUN] Install Sidr theme without deleting an unbacked-up theme."
        [[ -n "$wall_src" ]] && info "[DRY-RUN] sudo cp $wall_src $sddm_theme_dst/assets/wallpaper.jpg"
        info "[DRY-RUN] Write $sddm_conf_file (Current=sidr)"
    else
        sudo mkdir -p /usr/share/sddm/themes "$sddm_conf_dir"
        if sudo test -e "$sddm_theme_dst" && ! sudo test -e "$SDDM_THEME_BACKUP" \
            && ! sudo test -f "$sddm_theme_dst/.sidr-managed"; then
            sudo mkdir -p "$(dirname "$SDDM_THEME_BACKUP")"
            sudo mv "$sddm_theme_dst" "$SDDM_THEME_BACKUP"
        elif sudo test -e "$sddm_theme_dst" && sudo test -f "$sddm_theme_dst/.sidr-managed"; then
            sudo rm -rf "$sddm_theme_dst"
        elif sudo test -e "$sddm_theme_dst"; then
            err "Refusing to replace unmarked SDDM theme at $sddm_theme_dst because a backup already exists at $SDDM_THEME_BACKUP."
            return 1
        fi
        sudo cp -r "$sddm_theme_src" "$sddm_theme_dst"
        sudo touch "$sddm_theme_dst/.sidr-managed"
        if [[ -n "$wall_src" && -r "$wall_src" ]]; then
            sudo cp "$wall_src" "$sddm_theme_dst/assets/wallpaper.jpg"
            sudo chmod 644 "$sddm_theme_dst/assets/wallpaper.jpg"
        fi
        local face_src=""
        if command -v jq >/dev/null 2>&1 && [[ -r "$shell_cfg" ]]; then
            face_src="$(jq -r '.profile.avatarPath // ""' "$shell_cfg" 2>/dev/null || true)"
        fi
        if [[ -z "$face_src" || ! -r "$face_src" ]]; then
            for candidate_face in "$HOME/.face" "$HOME/.face.icon"; do
                if [[ -r "$candidate_face" ]]; then
                    face_src="$candidate_face"
                    break
                fi
            done
        fi
        if [[ -n "$face_src" && -r "$face_src" && -x "$REPO_ROOT/scripts/sync-sddm-avatar.sh" ]]; then
            sudo "$REPO_ROOT/scripts/sync-sddm-avatar.sh" "$USER" "$face_src" "$sddm_theme_src"
        fi
        sudo chmod -R a+rX "$sddm_theme_dst"

        if sudo test -e "$sddm_conf_file"; then
            if ! sudo test -e "$sddm_conf_file.sidr-backup"; then
                sudo cp -a "$sddm_conf_file" "$sddm_conf_file.sidr-backup"
                info "Backed up existing SDDM configuration to $sddm_conf_file.sidr-backup"
            fi
        fi
        sudo tee "$sddm_conf_file" >/dev/null <<'EOF'
# Sidr (ai-native-shell) — Primary SDDM Greeter Configuration
[Theme]
Current=sidr
CursorTheme=breeze_cursors

[Wayland]
SessionDir=/usr/share/wayland-sessions
EOF
        ok "Installed Sidr SDDM theme -> $sddm_theme_dst ($sddm_conf_file)"
    fi

    # Switch systemd display-manager.service cleanly to sddm.service on next boot
    if command -v systemctl >/dev/null 2>&1; then
        local dm_symlink="/etc/systemd/system/display-manager.service"
        local cur_dm=""
        if [[ -L "$dm_symlink" ]]; then
            cur_dm="$(basename "$(readlink -f "$dm_symlink" 2>/dev/null || true)")"
        fi

        if [[ "$cur_dm" == "sddm.service" ]]; then
            ok "Primary display manager already set to sddm.service."
        else
            if [[ -n "$cur_dm" ]]; then
                if $DRY_RUN; then
                    info "[DRY-RUN] Record previous DM '$cur_dm' -> $DATA_DIR/previous-dm.txt"
                    info "[DRY-RUN] sudo systemctl disable $cur_dm"
                    info "[DRY-RUN] Enable sddm.service; restore '$cur_dm' if that fails."
                else
                    mkdir -p "$DATA_DIR"
                    printf '%s\n' "$cur_dm" > "$DATA_DIR/previous-dm.txt"
                    sudo systemctl disable "$cur_dm" || warn "Could not disable $cur_dm"
                fi
            fi
            if ! run_cmd sudo systemctl enable sddm.service; then
                if [[ -n "$cur_dm" ]] && ! $DRY_RUN; then
                    sudo systemctl enable "$cur_dm" || warn "Could not restore previous display manager $cur_dm."
                fi
                err "Could not enable SDDM; the previous display manager was restored where possible."
                return 1
            fi
            ok "Configured sddm.service as primary display manager (takes effect on next boot/TTY switch)."
        fi
    fi
}

uninstall_files() {
    step_banner "Uninstalling Sidr & Restoring Backups"

    local latest_dir=""
    local uninstall_id="$(date +%Y%m%d-%H%M%S)-$$"
    local -a manifest_dirs=()
    if [[ -d "$BACKUP_BASE" ]]; then
        mapfile -t manifest_dirs < <(find "$BACKUP_BASE" -mindepth 2 -maxdepth 2 -type f -name manifest.txt -printf '%h\n' | sort -r)
    fi

    if (( ${#manifest_dirs[@]} > 0 )); then
        for latest_dir in "${manifest_dirs[@]}"; do
            info "Applying backup manifest: $latest_dir/manifest.txt"
            while IFS='|' read -r kind target bpath; do
                [[ -z "$kind" ]] && continue
                case "$kind" in
                    SYMLINK|COPY)
                        if [[ -e "$target" || -L "$target" ]]; then
                            local preserved_path="$latest_dir/uninstall-preserved/$uninstall_id/${target#"$HOME/"}"
                            run_cmd mkdir -p "$(dirname "$preserved_path")"
                            run_cmd mv "$target" "$preserved_path"
                        fi
                        if [[ -n "$bpath" && ( -e "$bpath" || -L "$bpath" ) ]]; then
                            run_cmd mkdir -p "$(dirname "$target")"
                            run_cmd mv "$bpath" "$target"
                            ok "Restored $target"
                        fi
                        ;;
                    APPEND_CONF)
                        if [[ -f "$target" ]]; then
                            local preserved_path="$latest_dir/uninstall-preserved/$uninstall_id/${target#"$HOME/"}"
                            run_cmd mkdir -p "$(dirname "$preserved_path")"
                            if $DRY_RUN; then
                                info "[DRY-RUN] Preserve current $target under $preserved_path before restoring/removing the Sidr block."
                            else
                                cp -a "$target" "$preserved_path"
                            fi
                        fi
                        if [[ -n "$bpath" && -f "$bpath" ]]; then
                            run_cmd cp "$bpath" "$target"
                            ok "Restored original $target"
                        elif [[ -f "$target" ]]; then
                            if ! $DRY_RUN; then
                                python3 -c '
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
txt = re.sub(r"\n?# >>> ai-native-shell >>>.*?# <<< ai-native-shell <<<\n?", "\n", txt, flags=re.S)
p.write_text(txt, encoding="utf-8")
' "$target"
                            else
                                info "[DRY-RUN] Strip # >>> ai-native-shell >>> block from $target"
                            fi
                        fi
                        ;;
                esac
            done < "$latest_dir/manifest.txt"
            if ! $DRY_RUN; then
                mv "$latest_dir/manifest.txt" "$latest_dir/manifest.uninstalled.txt"
            fi
        done
    else
        warn "No backup manifest found in $BACKUP_BASE; leaving user files untouched because ownership cannot be established."
    fi

    local avatar_user="${SUDO_USER:-${USER:-}}"
    if [[ -n "$avatar_user" ]]; then
        local avatar_path
        for avatar_path in \
            "/usr/share/sddm/faces/${avatar_user}.face.icon" \
            "/var/lib/AccountsService/icons/${avatar_user}"; do
            if [[ -f "$avatar_path.sidr-managed" ]]; then
                ensure_sudo
                local avatar_recovery="/var/lib/ai-native-shell/backups/uninstall-preserved/$uninstall_id/$(basename "$avatar_path")"
                run_cmd sudo mkdir -p "$(dirname "$avatar_recovery")"
                run_cmd sudo mv "$avatar_path" "$avatar_recovery"
                run_cmd sudo mv "$avatar_path.sidr-managed" "$avatar_recovery.sidr-managed"
                if [[ -e "$avatar_path.sidr-backup" || -L "$avatar_path.sidr-backup" ]]; then
                    run_cmd sudo mv "$avatar_path.sidr-backup" "$avatar_path"
                fi
            fi
        done
    fi

    if [[ -f /etc/binfmt.d/sidr-exe.conf ]] \
        && grep -qF ':sidr-exe:M::MZ::/usr/local/bin/hybrid-run:' /etc/binfmt.d/sidr-exe.conf \
        && [[ -L /usr/local/bin/hybrid-run ]] \
        && [[ "$(readlink /usr/local/bin/hybrid-run 2>/dev/null || true)" == "$REPO_ROOT/bin/hybrid-run" ]]; then
        if $DRY_RUN; then
            "$REPO_ROOT/scripts/setup-binfmt.sh" --uninstall --dry-run
        else
            "$REPO_ROOT/scripts/setup-binfmt.sh" --uninstall
        fi
    fi

    local sidr_sddm_config_managed=false
    local sidr_sddm_theme_managed=false
    [[ -f /etc/sddm.conf.d/10-sidr.conf ]] \
        && grep -qF 'Sidr (ai-native-shell) — Primary SDDM Greeter Configuration' /etc/sddm.conf.d/10-sidr.conf \
        && sidr_sddm_config_managed=true
    [[ -f /usr/share/sddm/themes/sidr/.sidr-managed ]] && sidr_sddm_theme_managed=true
    if $sidr_sddm_config_managed || $sidr_sddm_theme_managed || [[ -e "$SDDM_THEME_BACKUP" ]] || [[ -f "$DATA_DIR/previous-dm.txt" ]]; then
        ensure_sudo
        if $sidr_sddm_config_managed && [[ -e /etc/sddm.conf.d/10-sidr.conf.sidr-backup ]]; then
            local config_recovery="/var/lib/ai-native-shell/backups/uninstall-preserved/$uninstall_id/10-sidr.conf"
            run_cmd sudo mkdir -p "$(dirname "$config_recovery")"
            run_cmd sudo mv /etc/sddm.conf.d/10-sidr.conf "$config_recovery"
            run_cmd sudo mv /etc/sddm.conf.d/10-sidr.conf.sidr-backup /etc/sddm.conf.d/10-sidr.conf
        elif $sidr_sddm_config_managed; then
            local config_recovery="/var/lib/ai-native-shell/backups/uninstall-preserved/$uninstall_id/10-sidr.conf"
            run_cmd sudo mkdir -p "$(dirname "$config_recovery")"
            run_cmd sudo mv /etc/sddm.conf.d/10-sidr.conf "$config_recovery"
        fi
        if $sidr_sddm_theme_managed; then
            local theme_recovery="/var/lib/ai-native-shell/backups/uninstall-preserved/$uninstall_id/sidr-theme"
            run_cmd sudo mkdir -p "$(dirname "$theme_recovery")"
            run_cmd sudo mv /usr/share/sddm/themes/sidr "$theme_recovery"
        fi
        if $DRY_RUN; then
            info "[DRY-RUN] Restore $SDDM_THEME_BACKUP to /usr/share/sddm/themes/sidr if present."
        elif sudo test -e "$SDDM_THEME_BACKUP"; then
            if sudo test -e /usr/share/sddm/themes/sidr; then
                warn "Preserving current SDDM theme; original backup remains at $SDDM_THEME_BACKUP."
            else
                run_cmd sudo mkdir -p /usr/share/sddm/themes
                run_cmd sudo mv "$SDDM_THEME_BACKUP" /usr/share/sddm/themes/sidr
            fi
        fi
        if [[ -f "$DATA_DIR/previous-dm.txt" ]]; then
            local prev_dm
            prev_dm="$(head -n1 "$DATA_DIR/previous-dm.txt" || true)"
            if [[ -n "$prev_dm" && "$prev_dm" != "sddm.service" ]]; then
                local current_dm=""
                [[ -L /etc/systemd/system/display-manager.service ]] \
                    && current_dm="$(basename "$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || true)")"
                if [[ "$current_dm" == "sddm.service" ]]; then
                    run_cmd sudo systemctl disable sddm.service || true
                    run_cmd sudo systemctl enable "$prev_dm" || true
                else
                    warn "Display manager changed since Sidr installation; leaving current selection '$current_dm' untouched."
                fi
            fi
        fi
    fi

    ok "Uninstall complete. Your personal ~/.config/ai-native-shell/config.json was preserved."
}

print_post_install_summary() {
    step_banner "Sidr Installation Complete"
    local hl_ver qs_ver hermes_ver zen_ver
    hl_ver="$(hyprctl version -j 2>/dev/null | jq -r '.tag // "installed"' 2>/dev/null || command -v Hyprland || echo "not in PATH")"
    qs_ver="$(quickshell --version 2>/dev/null | head -n1 || echo "not in PATH")"
    hermes_ver="$(hermes --version 2>/dev/null | head -n1 || echo "not installed")"
    zen_ver="$(zen-browser --version 2>/dev/null | head -n1 || (command -v zen-browser >/dev/null 2>&1 && echo "installed") || echo "not installed")"

    printf "  %sHyprland:%s   %s\n" "$C_BOLD" "$C_RESET" "$hl_ver"
    printf "  %sQuickshell:%s %s\n" "$C_BOLD" "$C_RESET" "$qs_ver"
    printf "  %sHermes AI:%s  %s\n" "$C_BOLD" "$C_RESET" "$hermes_ver"
    printf "  %sZen Browser:%s %s\n\n" "$C_BOLD" "$C_RESET" "$zen_ver"
    cat <<EOF
  Keybindings Cheat-Sheet:
    Super + Space / Super tap   App Launcher / Sidr Scout (>, :, <, @, /exe)
    Super + Tab                 Mission Control Overview
    Super + P / XF86Display     Display Projection Switcher (Primary / Mirror / Extend / External)
    Super + L                   Native WlSessionLock + PAM Lock Screen
    Super + N                   Toggle Notch Notification Center
    Super + I                   Sidr Settings Hub (Personalisation, Desktop, Shortcuts, Controllers, Updates)
    Super + E                   Dolphin File Manager
    Super + Shift + E           Toggle Desktop Widget Edit Mode (drag/resize/presets)
    Super + ,                   Quick Settings Control Popover
    Super + Shift + S / Print   Frozen-Screen Capture, OCR & Google Lens HUD
    Alt + Tab                   Same-Workspace Window Switcher

  Desktop, Notch & Shell Features:
    - Desktop, Personalisation & Updates: Interactive Desktop (Stacks/Quick Look/Open With), Lock Screen Customizer, GitHub Auto-Updater
    - Dynamic Notch & Popovers: Grouped Notch Notifications, KDE Connect Phone tab, Bluetooth battery/devices, Parcel Arch/AUR manager, and live PipeWire Audio Spectrum
    - Windows (.exe) Layer: '/exe' in Scout, Dock extracted icons, Dark/Light & HiDPI ClearType sync, L:\ home drive
    - Hermes AI / Zen / SDDM: Installed when enabled, with automatic profile avatar & wallpaper sync

  Launch now: ./scripts/dev-shell.sh --replace
EOF
    if [[ "$DISTRO_FAMILY" == "arch" ]] && [[ -x "$REPO_ROOT/scripts/rebuild-quickshell.sh" ]]; then
        if ! "$REPO_ROOT/scripts/rebuild-quickshell.sh" --check >/dev/null 2>&1; then
            warn "Quickshell Qt ABI mismatch detected — run './scripts/rebuild-quickshell.sh --restart' to rebuild against installed Qt6."
        fi
    fi
}

install_hermes() {
    step_banner "Installing Hermes AI Agent"
    
    if command -v hermes >/dev/null 2>&1; then
        info "Hermes is already installed: $(hermes --version 2>/dev/null | head -1)"
        ok "Hermes installation skipped (already present)."
        return 0
    fi
    
    info "Installing Hermes AI agent from Nous Research..."
    
    if $DRY_RUN; then
        info "[DRY-RUN] Would run: curl -fsSL https://hermes-agent.nousresearch.com/install.sh | bash"
        return 0
    fi
    
    if curl -fsSL https://hermes-agent.nousresearch.com/install.sh | bash; then
        ok "Hermes installed successfully!"
        
        # Configure Hermes with default profile
        if [[ ! -f "$HOME/.hermes/config.yaml" ]]; then
            info "Setting up Hermes default configuration..."
            mkdir -p "$HOME/.hermes"
            cat > "$HOME/.hermes/config.yaml" <<'EOF'
# Hermes AI Agent Configuration
model:
  provider: auto
  name: ""

memory:
  enabled: true

tools:
  enabled: true
EOF
        fi
        
        ok "Hermes configured at ~/.hermes/config.yaml"
    else
        warn "Hermes installation failed. You can install it manually later."
    fi
}

install_zen_browser() {
    step_banner "Installing Zen Browser"
    
    if command -v zen-browser >/dev/null 2>&1 || [[ -f "$HOME/.local/bin/zen-browser" ]]; then
        info "Zen browser is already installed."
        ok "Zen browser installation skipped (already present)."
        
        # Set as default if requested
        if xdg-settings get default-web-browser 2>/dev/null | grep -qv "zen"; then
            info "Setting Zen as default browser..."
            xdg-settings set default-web-browser zen-browser.desktop 2>/dev/null || true
        fi
        return 0
    fi
    
    info "Installing Zen browser..."
    
    case "$DISTRO_FAMILY" in
        arch)
            if $DRY_RUN; then
                info "[DRY-RUN] Would install zen-browser-bin from AUR"
                return 0
            fi
            
            local aur_helper=""
            if command -v paru >/dev/null 2>&1; then
                aur_helper="paru"
            elif command -v yay >/dev/null 2>&1; then
                aur_helper="yay"
            fi
            
            if [[ -n "$aur_helper" ]]; then
                local aur_flags=(--needed)
                $AUTO_YES && aur_flags+=(--noconfirm)
                run_with_retry "zen-browser-bin" "$aur_helper" -S "${aur_flags[@]}" zen-browser-bin || warn "Zen browser installation failed"
            else
                warn "No AUR helper found. Install zen-browser-bin manually with: yay -S zen-browser-bin"
            fi
            ;;
        fedora|ubuntu|debian)
            if $DRY_RUN; then
                info "[DRY-RUN] Would download and install Zen browser AppImage"
                return 0
            fi
            
            info "Downloading Zen browser AppImage..."
            local zen_url="https://github.com/zen-browser/desktop/releases/latest/download/zen-browser.AppImage"
            local zen_install_dir="$HOME/.local/bin"
            
            mkdir -p "$zen_install_dir"
            
            if curl -fL -o "$zen_install_dir/zen-browser" "$zen_url"; then
                chmod +x "$zen_install_dir/zen-browser"
                
                # Create desktop entry
                mkdir -p "$HOME/.local/share/applications"
                cat > "$HOME/.local/share/applications/zen-browser.desktop" <<EOF
[Desktop Entry]
Version=1.0
Name=Zen Browser
Comment=Privacy-focused browser built on Firefox
Exec=$zen_install_dir/zen-browser %u
Icon=zen-browser
Terminal=false
Type=Application
Categories=Network;WebBrowser;
MimeType=text/html;text/xml;application/xhtml+xml;x-scheme-handler/http;x-scheme-handler/https;
EOF
                ok "Zen browser installed at $zen_install_dir/zen-browser"
            else
                warn "Failed to download Zen browser. Install manually from: https://zen-browser.app"
            fi
            ;;
        *)
            warn "Zen browser automatic installation not supported on $DISTRO_NAME"
            info "Install manually from: https://zen-browser.app or https://aur.archlinux.org/packages/zen-browser-bin"
            return 0
            ;;
    esac
    
    # Set as default browser
    if command -v xdg-settings >/dev/null 2>&1; then
        info "Setting Zen as default browser..."
        xdg-settings set default-web-browser zen-browser.desktop 2>/dev/null || warn "Could not set Zen as default browser"
    fi
    
    ok "Zen browser installation complete!"
}

prompt_sddm_choice() {
    if [[ "$INSTALL_SDDM" != "ask" ]]; then
        if [[ "$INSTALL_SDDM" == "true" ]]; then
            info "Sidr SDDM login theme + primary DM setup enabled via CLI flag."
        else
            info "Skipping SDDM installation and setup (--no-sddm)."
        fi
        return 0
    fi

    if $AUTO_YES; then
        INSTALL_SDDM="false"
        info "Non-interactive (--yes): skipping optional SDDM setup; use --with-sddm or --sddm-only to opt in."
        return 0
    fi

    if $DRY_RUN; then
        INSTALL_SDDM="false"
        info "[DRY-RUN] Optional SDDM setup skipped by default (use --with-sddm to preview)."
        return 0
    fi

    if [[ ! -t 0 ]]; then
        local reply=""
        if read -r -t 1 reply 2>/dev/null; then
            case "${reply,,}" in
                y|yes)
                    INSTALL_SDDM="true"
                    ok "Sidr SDDM login theme & primary DM setup selected."
                    ;;
                *)
                    INSTALL_SDDM="false"
                    info "Skipping SDDM installation & setup."
                    ;;
            esac
            return 0
        fi
        INSTALL_SDDM="false"
        info "Non-interactive input detected without --with-sddm/--yes: skipping optional SDDM setup."
        return 0
    fi

    printf "\n%sOptional Login Screen:%s Install custom Sidr SDDM theme & set SDDM as primary display manager? [y/N]: " "$C_BOLD" "$C_RESET"
    local reply=""
    read -r reply || reply=""
    case "${reply,,}" in
        y|yes)
            INSTALL_SDDM="true"
            ok "Sidr SDDM login theme & primary DM setup selected."
            ;;
        *)
            INSTALL_SDDM="false"
            info "Skipping SDDM setup (you can install it anytime via: ./install.sh --sddm-only)."
            ;;
    esac
}

prompt_hermes_choice() {
    if [[ "$INSTALL_HERMES" != "ask" ]]; then
        [[ "$INSTALL_HERMES" == "true" ]] && info "Hermes AI agent installation enabled via CLI flag."
        [[ "$INSTALL_HERMES" == "false" ]] && info "Skipping Hermes AI agent installation (--no-hermes)."
        return 0
    fi

    if $AUTO_YES; then
        INSTALL_HERMES="false"
        info "Non-interactive (--yes): skipping optional Hermes installation; use --with-hermes to opt in."
        return 0
    fi

    if $DRY_RUN || [[ ! -t 0 ]]; then
        INSTALL_HERMES="false"
        info "Skipping optional Hermes installation (pass --with-hermes to include)."
        return 0
    fi

    printf "\n%sOptional AI Agent:%s Install Hermes AI agent for terminal AI assistance? [y/N]: " "$C_BOLD" "$C_RESET"
    local reply=""
    read -r reply || reply=""
    case "${reply,,}" in
        y|yes)
            INSTALL_HERMES="true"
            ok "Hermes AI agent installation selected."
            ;;
        *)
            INSTALL_HERMES="false"
            info "Skipping Hermes installation."
            ;;
    esac
}

prompt_zen_choice() {
    if [[ "$INSTALL_ZEN" != "ask" ]]; then
        [[ "$INSTALL_ZEN" == "true" ]] && info "Zen browser installation enabled via CLI flag."
        [[ "$INSTALL_ZEN" == "false" ]] && info "Skipping Zen browser installation (--no-zen)."
        return 0
    fi

    if $AUTO_YES; then
        INSTALL_ZEN="false"
        info "Non-interactive (--yes): skipping optional Zen installation; use --with-zen to opt in."
        return 0
    fi

    if $DRY_RUN || [[ ! -t 0 ]]; then
        INSTALL_ZEN="false"
        info "Skipping optional Zen browser installation (pass --with-zen to include)."
        return 0
    fi

    printf "\n%sOptional Browser:%s Install Zen browser and set as default? [y/N]: " "$C_BOLD" "$C_RESET"
    local reply=""
    read -r reply || reply=""
    case "${reply,,}" in
        y|yes)
            INSTALL_ZEN="true"
            ok "Zen browser installation selected."
            ;;
        *)
            INSTALL_ZEN="false"
            info "Skipping Zen browser installation."
            ;;
    esac
}

main() {
    detect_distro
    info "Detected OS: $DISTRO_NAME (family: $DISTRO_FAMILY, pkg: $PKG_MGR)"
    $DRY_RUN && warn "DRY-RUN MODE ACTIVE — no files or packages will be modified."

    case "$MODE" in
        uninstall)
            uninstall_files
            exit 0
            ;;
        deps)
            prompt_sddm_choice
            prompt_hermes_choice
            prompt_zen_choice
            install_deps
            install_setups
            [[ "$INSTALL_HERMES" == "true" ]] && install_hermes
            [[ "$INSTALL_ZEN" == "true" ]] && install_zen_browser
            ;;
        config)
            install_files
            ;;
        sddm)
            install_sddm
            ;;
        full)
            prompt_sddm_choice
            prompt_hermes_choice
            prompt_zen_choice
            install_deps
            install_setups
            install_files
            if [[ "$INSTALL_SDDM" == "true" ]]; then
                install_sddm
            fi
            if [[ "$INSTALL_HERMES" == "true" ]]; then
                install_hermes
            fi
            if [[ "$INSTALL_ZEN" == "true" ]]; then
                install_zen_browser
            fi
            ;;
    esac

    step_banner "Step 4/4 — Running Post-Install Health Check (scripts/doctor.sh)"
    if $DRY_RUN; then
        info "[DRY-RUN] Would run: $REPO_ROOT/scripts/doctor.sh"
    else
        "$REPO_ROOT/scripts/doctor.sh" || true
    fi

    print_post_install_summary
}

main
