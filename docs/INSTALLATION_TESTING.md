# Installation, Upgrade & Compatibility Matrix

> Honest record of verified installation paths versus static/untested distro branches in [`install.sh`](../install.sh) and [`scripts/doctor.sh`](../scripts/doctor.sh).

---

## 1. Distribution Compatibility Matrix

| Distribution / Family | Installer Branch (`install.sh`) | Package Manager | Live Clean-VM Install Status | Dry-Run / Syntax Verified | Notes |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Garuda Linux** (Arch derivative) | `arch` | `pacman` + `paru` | Earlier installer revisions were tested on the reference host; **the safety changes in this revision are not yet live-tested** | Earlier dry-run/syntax results do not validate these changes | Requires a full Garuda system update and reboot before package installation; then confirm interactively or pass `--arch-system-updated` |
| **Arch / CachyOS / EndeavourOS / Manjaro** | `arch` | `pacman` (+ `paru`/`yay`) | **Untested on clean machine** | Yes (`bash -n install.sh`) | Shares the `arch` installer branch (`quickshell` + Qt6 + AUR `mpvpaper`/`hyprsunset`) |
| **Fedora** | `fedora` | `dnf` + COPR `errornointernet/quickshell` | **Untested live** | Yes (`bash -n install.sh`) | Static branch enables COPR repo and installs Qt6/Hyprland packages |
| **Ubuntu / Pop!_OS / Mint** | `ubuntu` | `apt` + PPA `ppa:avengemedia/danklinux` | **Untested live** | Yes (`bash -n install.sh`) | Static branch adds `danklinux` PPA before `apt-get install` |
| **Debian** | `debian` | `apt` + OBS `home:AvengeMedia:danklinux` | **Untested live** | Yes (`bash -n install.sh`) | Static branch adds OBS GPG keyring and apt source list |
| **openSUSE Tumbleweed** | `opensuse` | `zypper` + OBS repo | **Untested live** | Yes (`bash -n install.sh`) | Static branch adds `danklinux` OBS `.repo` |
| **Void Linux** | `void` | `xbps-install` | **Untested live** | Yes (`bash -n install.sh`) | Warns that `quickshell` may require building from source |
| **NixOS** | `nixos` | Declarative `configuration.nix` / `nix profile` | **Untested live** | Yes (`bash -n install.sh`) | Prints package snippet instead of mutating `/nix/store` |

> The syntax/live-check entries above describe earlier revisions. At the time of the last documented verification, the newer installer safety changes had not been run; distro branches outside Garuda Linux have not been executed end-to-end on clean virtual machines. Community test logs from clean installs on Fedora, Ubuntu, Debian, openSUSE, Void, and NixOS are welcome via pull requests.

GitHub Actions runs non-mutating `--config-only --dry-run` and `--uninstall --dry-run` previews on Ubuntu. These checks cover the preview paths only; they do not validate dependency installation, repository setup, service integration, or distro-specific package names.

---

## 2. Observed Installer Dry-Run & Doctor Results

### Historical `./install.sh --dry-run` observation (`2026-11-30`)

The old note incorrectly described `pacman -Syu` as the real install command and claimed the installer enabled PipeWire services. The live package path used `pacman -S`, while the dry-run printed `-Syu`; this mismatch has been corrected. The installer now requires confirmation that Garuda/Arch was fully updated and rebooted before any package install. The `--silent-boot` path is disabled pending a rollback-safe implementation. This revision's dry-run has not been executed, so no new run result is claimed here.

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

1. **Backup Manifests**: Existing managed Quickshell/Hyprland targets, desktop entries, icons, and CLI links are moved under `~/.local/state/ai-native-shell/backups/<timestamp>/` before deployment. Uninstall applies manifests newest-to-oldest, preserves replaced live files in each backup's `uninstall-preserved/` folder, and marks manifests as applied. If no manifest exists, it leaves user files untouched.
2. **Modular Hyprland Preservation**: When `~/.config/hypr/hyprland.lua` already exists, `install.sh` leaves the modular Lua layout intact rather than clobbering user edits.
3. **Config Preservation on Uninstall**: Running `./install.sh --uninstall` restores the latest user backup manifest and keeps `~/.config/ai-native-shell/config.json`. SDDM theme/config and avatar backups are restored when present. Installed system packages are intentionally left installed.
4. **Root Execution Guard**: Running `./install.sh` as `root` (`EUID == 0`) aborts immediately because user XDG directories and Quickshell symlinks must belong to the unprivileged desktop user.
5. **Opt-in system changes**: SDDM and binfmt registration require explicit action; notification services, group membership, existing MIME defaults, and audio service state are left unchanged. Bootloader/initramfs modification is disabled.
