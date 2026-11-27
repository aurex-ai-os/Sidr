# Project Status

**Last Updated**: 2026-11-27
**Current Milestone**: Phase 2 Slice 2 (Native Quickshell Launcher, IPC Handler & JSON Config Bridge)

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
- [x] **Slice 2**:
  - Live JSON `ConfigStore` (`shell/config/ConfigStore.qml` using `Quickshell.Io.FileView` with `watchChanges` and safe default fallbacks)
  - Native Quickshell application launcher (`shell/modules/launcher/Launcher.qml` using `DesktopEntries.applications`, `WlrLayer.Overlay`, `WlrKeyboardFocus.Exclusive`, `IconImage`, keyboard/mouse navigation, and `ai:` / `/ai` Phase 5 prefix view)
  - Shell `IpcHandler` (`target: "shell"` exposing `toggleLauncher()`, `openLauncher()`, `closeLauncher()`)
  - TopPanel `"󰣇 Apps"` trigger button + `scripts/dev-shell.sh --toggle-launcher`

---

## Verification Evidence

### 1. QML & Quickshell Checks
- `qmllint` (`ConfigStore.qml`):
  - Command: `/usr/lib/qt6/bin/qmllint -I /usr/lib/qt6/qml -I shell shell/config/ConfigStore.qml`
  - Result: **exit 0** (0 warnings, 0 errors)
- `qmllint` (`shell.qml`, `Launcher.qml`, `TopPanel.qml`):
  - Command: `/usr/lib/qt6/bin/qmllint -I /usr/lib/qt6/qml -I shell shell/shell.qml shell/modules/launcher/Launcher.qml shell/modules/panel/TopPanel.qml`
  - Result: **exit 0** (expected static-tooling metadata warnings only for `Quickshell.Hyprland` plugin import and opaque `PanelWindow`/`Margins` in `.qmltypes`)
- Quickshell runtime load & live IPC check (inside active KDE Wayland session):
  - `quickshell -p shell/shell.qml` -> `INFO: Configuration Loaded`
  - `quickshell ipc -p shell/shell.qml show` -> exit `0`, lists `target shell` with `openLauncher()`, `closeLauncher()`, `toggleLauncher()`
  - `quickshell ipc -p shell/shell.qml call shell toggleLauncher` -> exit `0`
  - `quickshell ipc -p shell/shell.qml call shell closeLauncher` -> exit `0`
  - Observed upstream notes: `WARN: $HYPRLAND_INSTANCE_SIGNATURE is unset` (expected outside Hyprland) and `WARN: Quickshell was built against Qt 6.12.0 but the system has updated to Qt 6.12.1`
- Launch script check:
  - `bash -n scripts/dev-shell.sh` -> **exit 0**

### 2. Python Service Checks (`services/`)
- `pytest` -> **`10 passed in 0.02s`** (`tests/test_config.py`, covering TOML/JSON loading, `save_default_config`, malformed JSON fallback, schema validation, and Tier 3 guardrails)
- `ruff check .` -> **`All checks passed!`**
- `mypy` -> **`Success: no issues found in 3 source files`**

### 3. Not Yet Tested
- Live Hyprland workspace switching, active window title updates, exclusive keyboard focus in `Launcher.qml`, and `entry.execute()` behavior under a running Hyprland session (requires logging out of KDE Plasma into Hyprland).
