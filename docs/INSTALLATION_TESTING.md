# Installation, Upgrade & Compatibility Matrix

> Honest record of verified installation paths versus static/untested distro branches in [`install.sh`](../install.sh) and [`scripts/doctor.sh`](../scripts/doctor.sh).

---

## 1. Distribution Compatibility Matrix

| Distribution / Family | Installer Branch (`install.sh`) | Package Manager | Live Clean-VM Install Status | Dry-Run / Syntax Verified | Notes |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Garuda Linux** (Arch derivative) | `arch` | `pacman` + `paru` | **Tested on reference host** (`Garuda Linux`, `Hyprland v0.57.2`, `Quickshell 0.3.2`) | Yes (`--dry-run` with both `y`/`n` SDDM prompt paths, `--sddm-only --dry-run`, `--uninstall --dry-run` exit `0`, `./scripts/doctor.sh` `39 OK \| 6 WARN \| 0 FIX`) | Reference desktop (prompts interactively for SDDM in full mode, or `--with-sddm` / `--sddm-only`) |
| **Arch / CachyOS / EndeavourOS / Manjaro** | `arch` | `pacman` (+ `paru`/`yay`) | **Untested on clean machine** | Yes (`bash -n install.sh`) | Shares the `arch` installer branch (`quickshell` + Qt6 + AUR `mpvpaper`/`hyprsunset`) |
| **Fedora** | `fedora` | `dnf` + COPR `errornointernet/quickshell` | **Untested live** | Yes (`bash -n install.sh`) | Static branch enables COPR repo and installs Qt6/Hyprland packages |
| **Ubuntu / Pop!_OS / Mint** | `ubuntu` | `apt` + PPA `ppa:avengemedia/danklinux` | **Untested live** | Yes (`bash -n install.sh`) | Static branch adds `danklinux` PPA before `apt-get install` |
| **Debian** | `debian` | `apt` + OBS `home:AvengeMedia:danklinux` | **Untested live** | Yes (`bash -n install.sh`) | Static branch adds OBS GPG keyring and apt source list |
| **openSUSE Tumbleweed** | `opensuse` | `zypper` + OBS repo | **Untested live** | Yes (`bash -n install.sh`) | Static branch adds `danklinux` OBS `.repo` |
| **Void Linux** | `void` | `xbps-install` | **Untested live** | Yes (`bash -n install.sh`) | Warns that `quickshell` may require building from source |
| **NixOS** | `nixos` | Declarative `configuration.nix` / `nix profile` | **Untested live** | Yes (`bash -n install.sh`) | Prints package snippet instead of mutating `/nix/store` |

> Distro branches outside Garuda Linux exist in `install.sh` and pass `bash -n`, but have **not** been executed end-to-end on clean virtual machines yet. Community test logs from clean installs on Fedora, Ubuntu, Debian, openSUSE, Void, and NixOS are welcome via pull requests.

---

## 2. Observed Installer Dry-Run & Doctor Results

### `./install.sh --dry-run` (Observed on `2026-11-30`)
- Detected `Garuda Linux (family: arch, pkg: pacman)`.
- Planned non-destructive steps:
  1. `pacman -Syu --needed quickshell hyprland qt6-svg qt6-imageformats qt6-multimedia qt6-5compat pipewire wireplumber playerctl grim slurp wf-recorder wl-clipboard cliphist jq curl python imagemagick inter-font ttf-jetbrains-mono-nerd brightnessctl bluez-utils networkmanager tesseract kdialog ffmpeg xdg-desktop-portal-hyprland xdg-desktop-portal-gtk` + `paru -S --needed mpvpaper hyprsunset`.
  2. Enabled user PipeWire services (`pipewire.service`, `pipewire-pulse.service`, `wireplumber.service`) and runtime directories.
  3. Linked `~/.config/quickshell/ai-native-shell -> <repo>/shell`, copied Hyprland scripts/configs to `~/.config/hypr/ai-native-shell/`, preserved existing modular `~/.config/hypr/hyprland.lua`, backed up existing desktop entry/icon under `~/.local/state/ai-native-shell/backups/<timestamp>/`, and linked `~/.local/bin/sidr -> <repo>/scripts/sidr`.
- Exited `0`.

### `./install.sh --uninstall --dry-run` (Observed on `2026-11-30`)
- Planned safe removal of `sidr-settings.desktop` and `sidr-settings.svg`.
- Reported: `Uninstall complete. Your personal ~/.config/ai-native-shell/config.json was preserved.`
- Exited `0`. *(Note: destructive `--uninstall` without `--dry-run` was not executed against the reference host's live config to avoid disrupting the active desktop session.)*

### `./scripts/doctor.sh` (Observed on `2026-11-30`)
- Reported `Summary: 39 OK | 6 WARN | 0 FIX` (`[READY] Sidr environment is healthy and ready to launch`).
- Confirmed active Hyprland session, Quickshell `0.3.2`, required QML modules (`Quickshell/Wayland`, `Quickshell/Hyprland`, `Quickshell/Services/Pam`, `Quickshell/Services/Mpris`, `QtQuick/Effects`), `Pydantic AI V2 Engine services/.venv (2.77.0)`, Inter & JetBrainsMono Nerd Font, core QML entrypoints, and repo SDDM theme files (`Main.qml`, `SidrBuddyAvatar.qml`).
- Remaining 6 `[WARN]` items correspond to optional tools (`hyprsunset`, `ollama`) and pending system SDDM deployment (`/usr/share/sddm/themes/sidr`, `/etc/sddm.conf.d/10-sidr.conf`, switching `plasmalogin.service` -> `sddm.service` via `./install.sh --sddm-only`).

---

## 3. Rollback & Recovery Guarantees

1. **Backup Manifests**: Every existing file overwritten by `install.sh` is first moved under `~/.local/state/ai-native-shell/backups/<YYYYMMDD-HHMMSS>/`.
2. **Modular Hyprland Preservation**: When `~/.config/hypr/hyprland.lua` already exists, `install.sh` leaves the modular Lua layout intact rather than clobbering user edits.
3. **Config Preservation on Uninstall**: Running `./install.sh --uninstall` restores backup manifests and removes installer-deployed symlinks/desktop entries while keeping `~/.config/ai-native-shell/config.json`.
4. **Root Execution Guard**: Running `./install.sh` as `root` (`EUID == 0`) aborts immediately because user XDG directories, Quickshell symlinks, and PipeWire user units must belong to the unprivileged desktop user.
