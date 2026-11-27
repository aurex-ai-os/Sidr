# Project Status

**Last Updated**: 2026-11-27
**Current Milestone**: Phase 3 Slice 1 (Native PipeWire Volume OSD & Quickshell Notification Center)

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

## Phase 1 — Architecture & Repository Setup
- [x] Repository initialized at `~/projects/ai-native-shell` on `main`
- [x] Core documentation created (`README.md`, `STATUS.md`, `docs/architecture.md`, `docs/roadmap.md`, `docs/threat-model.md`)
- [x] Design tokens created (`shell/themes/Tokens.qml` + `shell/themes/qmldir`)
- [x] Python service skeleton & JSON config bridge (`services/src/ai_shell/config.py` targeting `~/.config/ai-native-shell/config.json`)

## Phase 2 — Minimal Quickshell Shell
- [x] **Slice 1**: Modular entry point (`shell/shell.qml`), `TopPanel.qml` (workspaces 1–10 with non-color-only active indicators, active window title, live clock/date, PipeWire volume/mute, NetworkManager status, AI status pill), and `scripts/dev-shell.sh`
- [x] **Slice 2**: Live JSON `ConfigStore`, native `Launcher.qml` (`DesktopEntries.applications`, `WlrLayer.Overlay`, `WlrKeyboardFocus.Exclusive`, `ai:`/`/ai` Phase 5 prefix view), and `IpcHandler` (`toggleLauncher`, `openLauncher`, `closeLauncher`)

## Phase 3 — Native OSD & Notification Center
- [x] **Slice 1**:
  - `shell/modules/osd/VolumeOsd.qml`: `PwObjectTracker` on `Pipewire.defaultAudioSink`, startup-noise suppression, click-through `mask: Region {}`, `WlrLayer.Overlay`, `MUTED` badge + progress bar, `1800ms` auto-hide timer, and `showVolumeOsd()` IPC
  - `shell/modules/notifications/NotificationService.qml`: `NotificationServer` (`keepOnReload`, `actionsSupported`, `bodySupported`, `imageSupported`), in-memory history, unread tracking, and DND state
  - `shell/modules/notifications/NotificationPopups.qml`: top-right transient toast stack with urgency bar, actions, dismiss, and timeout
  - `shell/modules/notifications/NotificationCenter.qml`: right-side overlay drawer with DND switch, per-item dismiss, and Clear All
  - `TopPanel.qml` notification bell + unread/DND badge (left-click drawer, right-click DND) and `toggleNotifications()` IPC

---

## Verification Evidence

### 1. QML & Quickshell Checks
- `qmllint` (`ConfigStore.qml`, `NotificationService.qml`, `shell.qml`):
  - Exited `0` with **0 warnings, 0 errors**
- `qmllint` (`VolumeOsd.qml`, `NotificationPopups.qml`, `NotificationCenter.qml`, `Launcher.qml`, `TopPanel.qml`):
  - Exited `0` (expected static-tooling metadata warnings only for `Quickshell.Hyprland` plugin import and opaque `PanelWindow`/`Margins` in `.qmltypes`)
- Quickshell runtime load & live IPC check (inside active KDE Wayland session):
  - `quickshell -p shell/shell.qml` -> `INFO: Configuration Loaded`
  - `quickshell ipc -p shell/shell.qml show` -> exit `0`, lists `target shell` with `toggleLauncher()`, `openLauncher()`, `closeLauncher()`, `showVolumeOsd()`, and `toggleNotifications()`
  - `quickshell ipc -p shell/shell.qml call shell <fn>` -> exit `0` across all 5 IPC functions
  - Observed runtime notes: `quickshell.service.notifications` logs a non-fatal warning in Plasma/SwayNC sessions when another daemon already owns `org.freedesktop.Notifications` on D-Bus; `$HYPRLAND_INSTANCE_SIGNATURE` warning is expected outside Hyprland; upstream package warning `Quickshell was built against Qt 6.12.0 but the system has updated to Qt 6.12.1`
- Launch script check:
  - `bash -n scripts/dev-shell.sh` -> **exit 0**

### 2. Python Service Checks (`services/`)
- `pytest` -> **`10 passed in 0.02s`**
- `ruff check .` -> **`All checks passed!`**
- `mypy` -> **`Success: no issues found in 3 source files`**

### 3. Live Hyprland Session Verification
- Verified inside active Hyprland `0.57.2` session (`HDMI-A-1` 1920x1080):
  - `waybar`/`swaync` stopped cleanly without exiting Hyprland; `quickshell -p shell/shell.qml` claimed `org.freedesktop.Notifications` with zero bus conflicts and registered layer `quickshell` at `10,6 1900x38`.
  - Discovered and fixed Hyprland `0.57.2` Lua-mode workspace dispatch in `TopPanel.qml` (`Hyprland.usingLua ? "hl.dsp.focus({ workspace = N })" : "workspace N"`), verified `hyprctl dispatch 'hl.dsp.focus({ workspace = 1 })'` -> `ok`.
  - Delivered live desktop notification via `notify-send` cleanly with zero QML runtime errors.
