# Project Status

**Last Updated**: 2026-11-27
**Current Milestone**: Phase 3 Slice 3 (Ambxst Minimal Floating Pills, Ryoku Themes & Editorial Canvas, Wi-Fi Quick Settings, Unified Prefix Launcher)

---

## Phase 0 — Machine Readiness (Verified)

### Verified System Audit
- **OS / Kernel**: Garuda Linux (`7.3.6-3-garuda`), Arch-based (`garuda`, `core`, `extra`, `multilib`, `chaotic-aur`)
- **CPU / RAM**: 12th Gen Intel Core i7-12700F (20 threads) / 31 GiB RAM + 31 GiB swap
- **GPU & Driver**: NVIDIA GeForce RTX 3050 8GB (`nvidia-open-dkms 620.73.04-1`, `nvidia-utils`, `egl-wayland`, `egl-wayland2`, `nvidia_drm.modeset=Y`, `nvidia_drm.fbdev=Y`)
- **Display**: `HDMI-A-1` at `1920x1080@60.00` (single desktop monitor)
- **Hardware Capabilities**:
  - Network: `NetworkManager` active (Realtek Gigabit Ethernet + TP-Link Archer T2U PLUS Wi-Fi)
  - Audio: PipeWire `1.6.12` + WirePlumber active
  - Bluetooth: **No Bluetooth hardware present** (`/sys/class/bluetooth/` empty, `bluetooth.service` inactive)
  - Power: **Desktop workstation — no battery** (`/sys/class/power_supply/` empty)
- **Installed Desktop & Shell Stack**:
  - Hyprland `0.57.2-2` (Lua config at `~/.config/hypr/hyprland.lua`, `config ok`)
  - Quickshell `0.3.2-1`
  - Qt `6.12.1-1` (`qt6-base`, `qt6-declarative`, `qt6-wayland`, `qt6-svg`, `qmllint`, `qmlformat`, `qmlls`)
  - Fallback Desktop: KDE Plasma 6 Wayland (`plasmalogin.service` preserved)
- **Installed Development Toolchains**:
  - Python `3.14.10`, `uv 0.13.10`, `ruff 0.17.6`, `mypy 2.4.0`, `pytest 9.2.0`
  - Rust `1.100.0` (`cargo 1.100.0`, `clippy 0.1.100`, `rustfmt 1.11.0-stable`, `rust-analyzer`)
  - Build/IPC tools: `git 2.56.1`, `gcc`, `clang 23.1.5`, `cmake 4.5.1`, `meson 1.12.1`, `ninja 1.13.2`, `jq 1.8.2`, `socat`, `wtype`

---

## Completed Milestones

### Phase 1 — Architecture & Repository Setup
- Repository at `~/projects/ai-native-shell` on `main` (`README.md`, `STATUS.md`, `docs/architecture.md`, `docs/roadmap.md`, `docs/threat-model.md`).
- Design system tokens (`shell/themes/Tokens.qml`) and Python service skeleton (`services/src/ai_shell/config.py`).

### Phase 2 — Core Quickshell Shell & Unified Launcher
- `ConfigStore.qml` + `services/src/ai_shell/config.py`: JSON/TOML bridge supporting `theme.preset` (`mokka`, `ryoku-noir`, `nord-slate`) and `panel.bar_style` (`minimal-pills`, `liquid`).
- `Launcher.qml`: Unified command palette with mode pills and prefix routing (`Apps`, `> Shell`, `: Clipboard via cliphist`, `< Hyprland keybinds.lua`, `@` / `ai:` AI Command Center preview).

### Phase 3 — Native OSD, Notifications & Ryoku/Ambxst Visual Upgrade
- **Slice 1**: `VolumeOsd.qml` (PipeWire reactive OSD, `mask: Region {}`, `1800ms` timer) and `NotificationService.qml` / `NotificationPopups.qml` / `NotificationCenter.qml`.
- **Slice 2**: `StyledRect.qml`, `DynamicNotch.qml`, `Dock.qml` (pinned `kitty`, `org.kde.dolphin`, `zen` + live Hyprland toplevels), `QuickSettings.qml`, `DesktopWidgets.qml`.
- **Slice 3 (Current)**:
  - Fixed `DesktopWidgets.qml` left-edge clipping (`margins { top: 68; left: 28 }`, separated Nerd Font icons from `Inter` labels), upgraded to Ryoku editorial clock (`42px`) + active theme badge + 3s telemetry.
  - Rebuilt `TopPanel.qml` into tight `Ambxst`-style content-hugging floating pills (`top: 10`, `left: 14`, `right: 14`) with occupied/active workspace dots/pills, compact app badge (`180px` max), interactive Wi-Fi pill, gear settings trigger, and live `barStyle` toggle (`minimal-pills` vs `liquid`).
  - Upgraded `QuickSettings.qml` (`width: 380`) with expandable Wi-Fi scanner/list (`nmcli dev wifi list`, IP via `nmcli dev show`, connect/disconnect), active PipeWire sink description + slider, and live Ryoku theme (`Mokka`, `Ryoku Noir`, `Nord Slate`) & layout switcher.

---

## Verification Evidence

### 1. QML, Live Hyprland Layers & IPC
- `qmllint` on `StyledRect.qml`, `ConfigStore.qml`, `NotificationService.qml`, `shell.qml`: exited `0` with **0 warnings/errors**; remaining `PanelWindow` modules exited `0` (expected static `.qmltypes` notices only for `Quickshell.Hyprland`, `Mpris`, and opaque `PanelWindow`/`Margins`).
- Live reload in Hyprland `0.57.2` via `./scripts/dev-shell.sh --replace`:
  - `INFO: Configuration Loaded`, zero QML runtime errors.
  - `hyprctl layers` confirmed `ai-native-shell-desktop-widgets` (`16/28,68`), `quickshell` top bar, and `ai-native-shell-dock`.
  - `quickshell ipc -p shell/shell.qml show` lists all 6 IPC methods: `toggleLauncher`, `openLauncher`, `closeLauncher`, `showVolumeOsd`, `toggleNotifications`, `toggleQuickSettings`.

### 2. Python Service Checks (`services/`)
- `pytest` -> **`12 passed in 0.02s`**
- `ruff check .` -> **`All checks passed!`**
- `mypy` -> **`Success: no issues found in 3 source files`**
