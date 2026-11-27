# Project Status

**Last Updated**: 2026-11-27
**Current Milestone**: Phase 3 Slice 2 (Glassmorphic Design Upgrade: StyledRect, DynamicNotch, Dock, QuickSettings & DesktopWidgets)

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

### Phase 2 — Core Quickshell Shell & Launcher
- `TopPanel.qml` (workspaces 1–10 with Lua-aware `Hyprland.dispatch`, active window title, PipeWire/NetworkManager pills), `ConfigStore.qml`, `Launcher.qml` (`DesktopEntries.applications`, `ai:`/`/ai` prefix), and `IpcHandler`.

### Phase 3 — Native OSD, Notifications & Glassmorphic Desktop Upgrade
- **Slice 1**: `VolumeOsd.qml` (PipeWire reactive OSD, `mask: Region {}`, `1800ms` timer) and `NotificationService.qml` / `NotificationPopups.qml` / `NotificationCenter.qml`.
- **Slice 2 (Current)**:
  - `Tokens.qml` glass tokens + `shell/components/StyledRect.qml` (`"bar"`, `"popup"`, `"pill"`, `"focus"`, `"internal"` variants with 1px inner highlight rim).
  - `TopPanel.qml` refactored into 3 floating glass islands + `DynamicNotch.qml` (top-center pill with live clock, animated audio visualizer bars, hover/click-expand MPRIS mini-hub, and `"Ask AI (Phase 5)"` trigger).
  - `Dock.qml` (bottom floating dock with pinned apps + live `Hyprland.toplevels`, non-color-only active bars/dots, hover lift, click-to-focus).
  - `QuickSettings.qml` (PipeWire slider + mute, NetworkManager status, DND + Reduced Motion toggles, Lock / Shot / Reload quick actions, `toggleQuickSettings()` IPC).
  - `DesktopWidgets.qml` (`WlrLayer.Bottom` click-through editorial clock + 3s CPU/RAM/RTX 3050 telemetry widget controlled by `ConfigStore.showDesktopWidgets`).
  - `scripts/dev-shell.sh --replace` cleanly stops temporary `waybar`/`swaync` and launches `quickshell -p shell/shell.qml`.

---

## Verification Evidence

### 1. QML, Live Hyprland Layers & IPC
- `qmllint` on `StyledRect.qml`, `ConfigStore.qml`, `NotificationService.qml`, `shell.qml`: exited `0` with **0 warnings/errors**; remaining `PanelWindow` modules exited `0` (expected static-tooling metadata notices only for `Quickshell.Hyprland` and opaque `PanelWindow`/`Margins` in `.qmltypes`).
- Live swap via `./scripts/dev-shell.sh --replace` in Hyprland `0.57.2`:
  - `INFO: Configuration Loaded` with zero QML runtime errors and zero `NotificationServer` bus conflicts.
  - `hyprctl layers` confirmed active Wayland surfaces: `ai-native-shell-desktop-widgets` (`Layer 1 bottom`), `quickshell` (`Layer 2 top`), and `ai-native-shell-dock` (`Layer 2 top`).
  - `quickshell ipc -p shell/shell.qml show` lists all 6 IPC methods: `toggleLauncher`, `openLauncher`, `closeLauncher`, `showVolumeOsd`, `toggleNotifications`, `toggleQuickSettings`; `toggleQuickSettings` call exited `0`.

### 2. Python Service Checks (`services/`)
- `pytest` -> **`10 passed in 0.02s`**
- `ruff check .` -> **`All checks passed!`**
- `mypy` -> **`Success: no issues found in 3 source files`**
