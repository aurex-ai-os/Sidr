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
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/$APP_ID"
BACKUP_BASE="${XDG_STATE_HOME:-$HOME/.local/state}/$APP_ID/backups"

MODE="full"         # full | deps | config | sddm | uninstall
INSTALL_SDDM="ask"  # ask | true | false
INSTALL_HERMES="ask"  # ask | true | false
INSTALL_ZEN="ask"     # ask | true | false
AUTO_YES=false
DRY_RUN=false
SUDO_KEEPALIVE_PID=""
DISTRO_FAMILY="unknown"
DISTRO_ID="unknown"
DISTRO_VERSION_ID=""
DISTRO_NAME="Linux"
PKG_MGR="unknown"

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

cleanup() {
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
  --with-sddm     Include Sidr SDDM login theme + primary DM setup without prompting
  --no-sddm       Skip SDDM installation/configuration during install
  --with-hermes   Include Hermes AI agent installation and setup without prompting
  --no-hermes     Skip Hermes AI agent installation
  --with-zen      Include Zen browser installation and set as default without prompting
  --no-zen        Skip Zen browser installation
  --yes, -y       Non-interactive mode (accept defaults automatically; enables SDDM, Hermes, and Zen unless --no-* flags)
  --dry-run       Preview every step and command without making changes
  -h, --help      Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --deps-only)   MODE="deps"; shift ;;
        --config-only) MODE="config"; shift ;;
        --sddm-only)   MODE="sddm"; INSTALL_SDDM="true"; shift ;;
        --uninstall)   MODE="uninstall"; shift ;;
        --with-sddm)   INSTALL_SDDM="true"; shift ;;
        --no-sddm)     INSTALL_SDDM="false"; shift ;;
        --with-hermes) INSTALL_HERMES="true"; shift ;;
        --no-hermes)   INSTALL_HERMES="false"; shift ;;
        --with-zen)    INSTALL_ZEN="true"; shift ;;
        --no-zen)      INSTALL_ZEN="false"; shift ;;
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
}

install_deps() {
    step_banner "Step 1/4 — Installing Dependencies ($DISTRO_NAME / $PKG_MGR)"

    local sddm_enabled=false
    [[ "$INSTALL_SDDM" == "true" ]] && sddm_enabled=true

    case "$DISTRO_FAMILY" in
        nixos)
            warn "Immutable Nix store detected ($DISTRO_NAME)."
            cat <<EOF
  Add these packages to your NixOS configuration.nix or home-manager flake:
    environment.systemPackages = with pkgs; [
      hyprland quickshell qt6.qtsvg qt6.qtimageformats qt6.qtmultimedia
      qt6.qt5compat qt6.qtdeclarative pipewire wireplumber playerctl grim slurp wf-recorder
      wl-clipboard cliphist imagemagick jq curl python3 tesseract kdialog
      ffmpeg inter nerd-fonts.jetbrains-mono mpvpaper hyprsunset brightnessctl
    ];
EOF
            if $sddm_enabled; then
                cat <<EOF
    # Optional Sidr SDDM primary display manager:
    services.displayManager.sddm = {
      enable = true;
      wayland.enable = true;
    };
EOF
            fi
            cat <<EOF
  Or run imperatively:
    nix profile install nixpkgs#quickshell nixpkgs#hyprland nixpkgs#grim nixpkgs#slurp nixpkgs#wf-recorder nixpkgs#wl-clipboard nixpkgs#jq
EOF
            return 0
            ;;
        arch)
            ensure_sudo
            local pac_flags=(--needed)
            $AUTO_YES && pac_flags+=(--noconfirm)

            local -a arch_core=(
                hyprland qt6-declarative qt6-svg qt6-imageformats qt6-multimedia qt6-5compat
                pipewire wireplumber playerctl grim slurp wf-recorder wl-clipboard
                cliphist jq curl python imagemagick inter-font
                ttf-jetbrains-mono-nerd brightnessctl bluez-utils networkmanager
                tesseract kdialog ffmpeg xdg-desktop-portal-hyprland xdg-desktop-portal-gtk
            )
            $sddm_enabled && arch_core+=(sddm)
            local -a aur_needed=()
            local -a repo_avail=()

            if $DRY_RUN; then
                run_cmd sudo pacman -Syu "${pac_flags[@]}" quickshell "${arch_core[@]}"
                run_cmd paru -S --needed mpvpaper hyprsunset
                return 0
            fi

            for pkg in quickshell "${arch_core[@]}" mpvpaper hyprsunset; do
                if pacman -Si "$pkg" >/dev/null 2>&1; then
                    repo_avail+=("$pkg")
                else
                    aur_needed+=("$pkg")
                fi
            done

            if (( ${#repo_avail[@]} > 0 )); then
                run_with_retry "pacman core packages" sudo pacman -S "${pac_flags[@]}" "${repo_avail[@]}"
            fi

            if (( ${#aur_needed[@]} > 0 )); then
                local aur_helper=""
                if command -v paru >/dev/null 2>&1; then
                    aur_helper="paru"
                elif command -v yay >/dev/null 2>&1; then
                    aur_helper="yay"
                fi
                if [[ -n "$aur_helper" ]]; then
                    local aur_flags=(--needed)
                    $AUTO_YES && aur_flags+=(--noconfirm)
                    run_with_retry "$aur_helper AUR packages" "$aur_helper" -S "${aur_flags[@]}" "${aur_needed[@]}" || true
                else
                    warn "No AUR helper (paru/yay) found for: ${aur_needed[*]}"
                    warn "Install manually when ready: yay -S ${aur_needed[*]}"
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
            local -a fed_pkgs=(
                quickshell hyprland qt6-qtdeclarative qt6-qtsvg qt6-qtimageformats qt6-qtmultimedia
                qt6-qt5compat pipewire wireplumber playerctl grim slurp wf-recorder
                wl-clipboard jq curl python3 rsms-inter-fonts jetbrains-mono-fonts
                ImageMagick brightnessctl bluez NetworkManager tesseract kdialog
                ffmpeg-free xdg-desktop-portal-hyprland xdg-desktop-portal-gtk
            )
            $sddm_enabled && fed_pkgs+=(sddm)
            run_with_retry "dnf package install" sudo dnf install "${dnf_flags[@]}" "${fed_pkgs[@]}"
            ;;
        ubuntu)
            ensure_sudo
            local apt_flags=()
            $AUTO_YES && apt_flags+=(-y)
            run_with_retry "apt update & software-properties-common" sudo apt-get update
            run_with_retry "install add-apt-repository" sudo apt-get install -y software-properties-common
            info "Enabling Ubuntu PPA ppa:avengemedia/danklinux for Quickshell..."
            run_with_retry "add PPA danklinux" sudo add-apt-repository -y ppa:avengemedia/danklinux
            run_with_retry "apt update after PPA" sudo apt-get update
            local -a ubu_pkgs=(
                quickshell hyprland qml6-module-qtquick-effects
                qml6-module-qtquick-layouts qt6-svg-dev
                qml6-module-qt5compat-graphicaleffects qt6-image-formats-plugins
                qt6-multimedia-dev pipewire wireplumber playerctl grim slurp
                wf-recorder wl-clipboard jq curl python3 fonts-inter
                fonts-jetbrains-mono imagemagick brightnessctl bluez
                network-manager tesseract-ocr kdialog ffmpeg xdg-desktop-portal-hyprland
            )
            $sddm_enabled && ubu_pkgs+=(sddm)
            run_with_retry "apt install dependencies" sudo apt-get install "${apt_flags[@]}" "${ubu_pkgs[@]}"
            ;;
        debian)
            ensure_sudo
            local apt_flags=()
            $AUTO_YES && apt_flags+=(-y)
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
            run_with_retry "apt update after OBS repo" sudo apt-get update
            local -a deb_pkgs=(
                quickshell hyprland qml6-module-qtquick-effects
                qml6-module-qtquick-layouts qt6-svg-dev
                qml6-module-qt5compat-graphicaleffects qt6-image-formats-plugins
                pipewire wireplumber playerctl grim slurp wf-recorder wl-clipboard
                jq curl python3 fonts-inter fonts-jetbrains-mono imagemagick
                brightnessctl bluez network-manager tesseract-ocr kdialog ffmpeg
            )
            $sddm_enabled && deb_pkgs+=(sddm)
            run_with_retry "apt install Debian packages" sudo apt-get install "${apt_flags[@]}" "${deb_pkgs[@]}"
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
            local -a suse_pkgs=(
                quickshell hyprland qt6-declarative-imports qt6-svg qt6-imageformats qt6-multimedia
                qt6-5compat pipewire wireplumber playerctl grim slurp wf-recorder
                wl-clipboard jq curl python3 inter-fonts jetbrains-mono-fonts
                ImageMagick brightnessctl bluez NetworkManager tesseract-ocr kdialog
            )
            $sddm_enabled && suse_pkgs+=(sddm-qt6)
            run_with_retry "zypper install" sudo zypper "${zyp_flags[@]}" install -y "${suse_pkgs[@]}"
            ;;
        void)
            ensure_sudo
            local -a void_pkgs=(
                hyprland qt6-declarative qt6-svg qt6-imageformats qt6-multimedia qt6-5compat
                pipewire wireplumber playerctl grim slurp wf-recorder wl-clipboard
                jq curl python3 font-inter nerd-fonts-symbols-ttf ImageMagick
                brightnessctl NetworkManager tesseract kdialog ffmpeg
            )
            $sddm_enabled && void_pkgs+=(sddm)
            run_with_retry "xbps-install core" sudo xbps-install -Sy "${void_pkgs[@]}"
            warn "On Void Linux, build quickshell from source if not packaged in xbps."
            ;;
        *)
            warn "Unrecognized distro ($DISTRO_NAME). Install Hyprland, Quickshell, Qt6 SVG/Effects, PipeWire, grim, slurp, wf-recorder, wl-clipboard, jq, ImageMagick, Inter & JetBrainsMono Nerd Font manually."
            ;;
    esac
    ok "Dependency phase complete."
}

install_setups() {
    step_banner "Step 2/4 — Enabling User Audio, Hardware Groups & Runtime Directories"

    run_cmd mkdir -p "$DATA_DIR" "$CACHE_DIR" "$BACKUP_BASE" "$DESKTOP_DIR" "$ICON_DIR"

    if command -v systemctl >/dev/null 2>&1; then
        if systemctl --user show-environment >/dev/null 2>&1; then
            for svc in pipewire pipewire-pulse wireplumber; do
                if systemctl --user list-unit-files "${svc}.service" >/dev/null 2>&1; then
                    run_cmd systemctl --user enable --now "${svc}.service" || warn "Could not enable ${svc}.service"
                fi
            done
        else
            warn "No active systemd user session; skipping user audio service activation."
        fi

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

    # Add user to video/input groups for brightnessctl / input handling if missing
    local -a needed_groups=()
    for grp in video input; do
        if getent group "$grp" >/dev/null 2>&1 && ! id -nG "$USER" | grep -qw "$grp"; then
            needed_groups+=("$grp")
        fi
    done
    if (( ${#needed_groups[@]} > 0 )); then
        if $DRY_RUN; then
            info "[DRY-RUN] sudo usermod -aG $(IFS=,; echo "${needed_groups[*]}") $USER"
        elif command -v sudo >/dev/null 2>&1; then
            info "Adding $USER to groups: ${needed_groups[*]} (for brightness/input support)"
            ensure_sudo
            sudo usermod -aG "$(IFS=,; echo "${needed_groups[*]}")" "$USER" || warn "usermod failed cleanly; continuing."
        fi
    fi
    ok "System & user services configured."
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
    ts="$(date +%Y%m%d-%H%M%S)"
    local backup_dir="$BACKUP_BASE/$ts"
    local manifest="$backup_dir/manifest.txt"

    run_cmd mkdir -p "$backup_dir" "$(dirname "$QS_TARGET")" "$HYPR_CONF_DIR"
    if ! $DRY_RUN; then
        : > "$manifest"
    fi

    # 1. Symlink shell/ -> ~/.config/quickshell/ai-native-shell
    if [[ -L "$QS_TARGET" ]] && [[ "$(readlink -f "$QS_TARGET")" == "$REPO_ROOT/shell" ]]; then
        ok "Quickshell symlink already points to $REPO_ROOT/shell"
    else
        backup_target_to_manifest "$QS_TARGET" "$backup_dir" "$manifest" "SYMLINK"
        run_cmd ln -s "$REPO_ROOT/shell" "$QS_TARGET"
        ok "Linked $QS_TARGET -> $REPO_ROOT/shell"
    fi

    # 2. Deploy integration scripts/shaders/Lua configs into ~/.config/hypr/ai-native-shell/
    run_cmd cp -r "$REPO_ROOT/integrations/hyprland/"* "$HYPR_CONF_DIR/"
    run_cmd chmod +x "$HYPR_CONF_DIR/scripts/"*.sh "$HYPR_CONF_DIR/scripts/"*.py 2>/dev/null || true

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

layerrule = blur on, ignore_alpha 0.2, match:namespace ^(quickshell|ai-native-shell.*)$
layerrule = blur on, ignore_alpha 0.15, match:namespace ^ai-native-shell-overview$
layerrule = no_screen_share on, match:namespace ^ai-native-shell-recording-indicator$
EOF
        printf 'COPY|%s|\n' "$HYPR_CONF_DIR" >> "$manifest"
    fi

    # Non-destructive Hyprland entry hook
    if [[ -f "$HYPR_LUA_CONF" ]]; then
        ok "Detected modular Hyprland Lua config ($HYPR_LUA_CONF); leaving existing Lua layout intact."
    elif [[ -f "$HYPR_MAIN_CONF" ]]; then
        local marker="# >>> ai-native-shell >>>"
        if grep -qF "$marker" "$HYPR_MAIN_CONF"; then
            ok "Hyprland drop-in block already present in $HYPR_MAIN_CONF"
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

    # 3. Install Sidr Settings .desktop entry & bespoke SVG icon
    local desktop_target="$DESKTOP_DIR/sidr-settings.desktop"
    local icon_target="$ICON_DIR/sidr-settings.svg"
    backup_target_to_manifest "$desktop_target" "$backup_dir" "$manifest" "COPY"
    backup_target_to_manifest "$icon_target" "$backup_dir" "$manifest" "COPY"

    if $DRY_RUN; then
        info "[DRY-RUN] Install $desktop_target and $icon_target"
        info "[DRY-RUN] Link ~/.local/bin/sidr -> $REPO_ROOT/scripts/sidr"
        info "[DRY-RUN] Link ~/.local/bin/hybrid-run -> $REPO_ROOT/bin/hybrid-run"
    else
        sed "s|/home/hell/projects/ai-native-shell|$REPO_ROOT|g" \
            "$REPO_ROOT/integrations/applications/sidr-settings.desktop" > "$desktop_target"
        cp "$REPO_ROOT/integrations/icons/sidr-settings.svg" "$icon_target"
        mkdir -p "$HOME/.local/bin"
        ln -sf "$REPO_ROOT/scripts/sidr" "$HOME/.local/bin/sidr"
        chmod +x "$REPO_ROOT/scripts/sidr" || true
        if [[ -f "$REPO_ROOT/bin/hybrid-run" ]]; then
            ln -sf "$REPO_ROOT/bin/hybrid-run" "$HOME/.local/bin/hybrid-run"
            chmod +x "$REPO_ROOT/bin/hybrid-run" || true
        fi
        command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$DESKTOP_DIR" >/dev/null 2>&1 || true
        command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
    fi
    ok "Desktop entry, Sidr Settings icon, and Sidr AI CLI installed."
    if ! command -v ollama >/dev/null 2>&1; then
        info "Optional local LLM: install 'ollama' cleanly if you want local models beyond Offline Diagnostics."
    fi
    if ! command -v wine >/dev/null 2>&1; then
        info "Optional Windows (.exe) layer: install 'wine' and run './scripts/setup-binfmt.sh' to execute .exe apps directly."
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

    if ! command -v sddm >/dev/null 2>&1; then
        case "$DISTRO_FAMILY" in
            arch)
                local pac_flags=(--needed)
                $AUTO_YES && pac_flags+=(--noconfirm)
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
                run_with_retry "install sddm" sudo apt-get install "${apt_flags[@]}" sddm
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
        info "[DRY-RUN] sudo rm -rf $sddm_theme_dst && sudo cp -r $sddm_theme_src $sddm_theme_dst"
        [[ -n "$wall_src" ]] && info "[DRY-RUN] sudo cp $wall_src $sddm_theme_dst/assets/wallpaper.jpg"
        info "[DRY-RUN] Write $sddm_conf_file (Current=sidr)"
    else
        sudo mkdir -p /usr/share/sddm/themes "$sddm_conf_dir"
        sudo rm -rf "$sddm_theme_dst"
        sudo cp -r "$sddm_theme_src" "$sddm_theme_dst"
        if [[ -n "$wall_src" && -r "$wall_src" ]]; then
            sudo cp "$wall_src" "$sddm_theme_dst/assets/wallpaper.jpg"
            sudo chmod 644 "$sddm_theme_dst/assets/wallpaper.jpg"
        fi
        sudo chmod -R a+rX "$sddm_theme_dst"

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
                else
                    mkdir -p "$DATA_DIR"
                    printf '%s\n' "$cur_dm" > "$DATA_DIR/previous-dm.txt"
                    sudo systemctl disable "$cur_dm" || warn "Could not disable $cur_dm"
                fi
            fi
            run_cmd sudo systemctl enable sddm.service
            ok "Configured sddm.service as primary display manager (takes effect on next boot/TTY switch)."
        fi
    fi
}

uninstall_files() {
    step_banner "Uninstalling Sidr & Restoring Latest Backup"

    local latest_dir=""
    if [[ -d "$BACKUP_BASE" ]]; then
        latest_dir="$(find "$BACKUP_BASE" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1 || true)"
    fi

    if [[ -n "$latest_dir" && -f "$latest_dir/manifest.txt" ]]; then
        info "Using manifest: $latest_dir/manifest.txt"
        while IFS='|' read -r kind target bpath; do
            [[ -z "$kind" ]] && continue
            case "$kind" in
                SYMLINK|COPY)
                    if [[ -e "$target" || -L "$target" ]]; then
                        run_cmd rm -rf "$target"
                    fi
                    if [[ -n "$bpath" && ( -e "$bpath" || -L "$bpath" ) ]]; then
                        run_cmd mkdir -p "$(dirname "$target")"
                        run_cmd mv "$bpath" "$target"
                        ok "Restored $target"
                    fi
                    ;;
                APPEND_CONF)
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
    else
        warn "No backup manifest found in $BACKUP_BASE; removing known Sidr targets safely."
        for p in "$QS_TARGET" "$HYPR_CONF_DIR" "$DESKTOP_DIR/sidr-settings.desktop" "$ICON_DIR/sidr-settings.svg"; do
            [[ -e "$p" || -L "$p" ]] && run_cmd rm -rf "$p"
        done
    fi
    [[ -L "$HOME/.local/bin/hybrid-run" ]] && run_cmd rm -f "$HOME/.local/bin/hybrid-run"

    if [[ -e "/etc/sddm.conf.d/10-sidr.conf" || -d "/usr/share/sddm/themes/sidr" ]]; then
        ensure_sudo
        run_cmd sudo rm -f /etc/sddm.conf.d/10-sidr.conf
        run_cmd sudo rm -rf /usr/share/sddm/themes/sidr
        if [[ -f "$DATA_DIR/previous-dm.txt" ]]; then
            local prev_dm
            prev_dm="$(head -n1 "$DATA_DIR/previous-dm.txt" || true)"
            if [[ -n "$prev_dm" && "$prev_dm" != "sddm.service" ]]; then
                run_cmd sudo systemctl disable sddm.service || true
                run_cmd sudo systemctl enable "$prev_dm" || true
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
    Super + Space / Super tap   App Launcher (>, :, <, @ modes)
    Super + Tab                 Mission Control Overview
    Super + L                   Native WlSessionLock + PAM Lock Screen
    Super + I                   Sidr Settings Standalone App
    Super + ,                   Quick Settings Control Popover
    Super + Shift + S / Print   Frozen-Screen Capture, OCR & Google Lens HUD
    Alt + Tab                   Same-Workspace Window Switcher

  Additional Features:
    - Hermes AI: Run 'hermes' in terminal for AI assistance
    - Zen Browser: Privacy-focused browser with Firefox compatibility
    - SDDM Login: Custom Sidr theme (if installed)

  Launch now: ./scripts/dev-shell.sh --replace
EOF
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
        INSTALL_SDDM="true"
        info "Non-interactive (--yes): including Sidr SDDM login theme & primary DM setup."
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
        INSTALL_HERMES="true"
        info "Non-interactive (--yes): including Hermes AI agent installation."
        return 0
    fi

    if [[ ! -t 0 ]]; then
        INSTALL_HERMES="false"
        info "Non-interactive input detected: skipping optional Hermes installation."
        return 0
    fi

    printf "\n%sOptional AI Agent:%s Install Hermes AI agent for terminal AI assistance? [Y/n]: " "$C_BOLD" "$C_RESET"
    local reply=""
    read -r reply || reply=""
    case "${reply,,}" in
        n|no)
            INSTALL_HERMES="false"
            info "Skipping Hermes installation."
            ;;
        *)
            INSTALL_HERMES="true"
            ok "Hermes AI agent installation selected."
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
        INSTALL_ZEN="true"
        info "Non-interactive (--yes): including Zen browser installation."
        return 0
    fi

    if [[ ! -t 0 ]]; then
        INSTALL_ZEN="false"
        info "Non-interactive input detected: skipping optional Zen browser installation."
        return 0
    fi

    printf "\n%sOptional Browser:%s Install Zen browser and set as default? [Y/n]: " "$C_BOLD" "$C_RESET"
    local reply=""
    read -r reply || reply=""
    case "${reply,,}" in
        n|no)
            INSTALL_ZEN="false"
            info "Skipping Zen browser installation."
            ;;
        *)
            INSTALL_ZEN="true"
            ok "Zen browser installation selected."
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
