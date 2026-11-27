# Project Status

**Last Updated**: 2026-11-27
**Current Milestone**: Phase 3 Slice 4 (Interactive App Dock, Persistent Pinned Apps, end4-pC Lua Keybinds, Screenshot & App-Badge Fixes)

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
- `ConfigStore.qml` + `services/src/ai_shell/config.py`: JSON/TOML bridge supporting `theme.preset` (`mokka`, `ryoku-noir`, `nord-slate`), `panel.bar_style` (`minimal-pills`, `liquid`), `panel.pinned_apps`, and `saveConfig()` persistence to `~/.config/ai-native-shell/config.json`.
- `Launcher.qml`: Unified command palette with mode pills (`Apps`, `> Shell`, `: Clipboard`, `< Keybinds`, `@ AI`).

### Phase 3 — Native OSD, Notifications, Interactive Dock & end4-pC Integration
- **Slice 1–3**: `VolumeOsd.qml`, `NotificationService.qml` / `NotificationPopups.qml` / `NotificationCenter.qml`, `StyledRect.qml`, `TopPanel.qml` (`Ambxst` minimal floating pills), `DynamicNotch.qml`, `QuickSettings.qml` (expandable Wi-Fi scanner + Ryoku theme/layout switcher), and `DesktopWidgets.qml`.
- **Slice 4 (Current)**:
  - Fixed `TopPanel.qml` active app badge width shortfall so full window titles render up to `240px` without premature eliding.
  - Styled `slurp` in `~/.config/hypr/scripts/screenshot.sh` and `record.sh` with dark translucent outer dim (`#11111b88`), clear interior (`#00000000`), and `2px` Mauve border (`#cba6f7ee`).
  - Rebuilt `Dock.qml`: normalized `appId` grouping merging `pinnedApps` (`kitty`, `zen`, `org.kde.dolphin`, `btop`) with live `Hyprland.toplevels`, non-color-only running dots/focus bars/pin indicators, left-click launch/focus/cycle, floating hover tooltip (`WS` badge + title), and right-click App Options Menu (New Window, Jump to Window, Toggle Floating, Pin/Unpin with JSON persistence, Close Window / Close All).
  - Expanded `IpcHandler` (`target: "shell"`) with `toggleLauncher()`, `openLauncherWith(prefix)`, `toggleQuickSettings()`, `toggleNotifications()`, `toggleAiOverlay()`, and `showVolumeOsd()`.
  - Adopted `end4-pC` Hyprland `0.57.2` Lua keybinds in `~/.config/hypr/lua/keybinds.lua` + synced reference `integrations/hyprland/keybinds.lua`.

---

## Verification Evidence

### 1. Hyprland, QML, Live Layers & IPC
- `Hyprland -c ~/.config/hypr/hyprland.lua --verify-config` -> **`config ok`**
- `bash -n ~/.config/hypr/scripts/screenshot.sh ~/.config/hypr/scripts/record.sh scripts/dev-shell.sh` -> **exit 0**
- `qmllint` on `ConfigStore.qml`, `StyledRect.qml`, `NotificationService.qml`, `shell.qml` -> **0 warnings, 0 errors**; remaining `PanelWindow` modules exited `0` (expected `.qmltypes` metadata notices only).
- Live reload (`hyprctl reload` + `./scripts/dev-shell.sh --replace`): `INFO: Configuration Loaded`, zero QML/JS runtime errors, `quickshell ipc show` lists all 8 IPC handlers (`toggleLauncher`, `openLauncher`, `openLauncherWith`, `closeLauncher`, `showVolumeOsd`, `toggleNotifications`, `toggleQuickSettings`, `toggleAiOverlay`).

### 2. Python Service Checks (`services/`)
- `pytest` -> **`13 passed in 0.03s`**
- `ruff check .` -> **`All checks passed!`**
- `mypy` -> **`Success: no issues found in 3 source files`**
