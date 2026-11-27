# Project Status

**Last Updated**: 2026-11-27
**Current Milestone**: Phase 1 (Architecture & Repository Setup) + Phase 2 Slice 1 (Minimal Quickshell TopPanel MVP)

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
- [x] Python service skeleton initialized in `services/` with `uv` (`pyproject.toml`, config schema, smoke tests)

## Phase 2 — Minimal Quickshell Shell (Slice 1)
- [x] Modular shell entry point (`shell/shell.qml`)
- [x] Top bar MVP (`shell/modules/panel/TopPanel.qml`): workspaces 1–10 with non-color-only active indicators, active window title, live clock/date, PipeWire volume/mute, NetworkManager status, and `"AI: Off (Phase 5)"` placeholder pill
- [x] Non-destructive dev launch script (`scripts/dev-shell.sh`)

---

## Verification Evidence

### 1. QML & Quickshell Checks
- `qmllint` (`Tokens.qml`):
  - Command: `/usr/lib/qt6/bin/qmllint -I /usr/lib/qt6/qml -I shell shell/themes/Tokens.qml`
  - Result: **exit 0** (warning only: `Type Tokens not declared as singleton in qmldir but using pragma Singleton [import]`)
- `qmllint` (`shell.qml`, `TopPanel.qml`):
  - Command: `/usr/lib/qt6/bin/qmllint -I /usr/lib/qt6/qml -I shell shell/shell.qml shell/modules/panel/TopPanel.qml`
  - Result: **exit 0** (expected static-tooling warnings only: `Quickshell.Hyprland` C++ plugin import, `PanelWindow` / `Margins` opaque type metadata in `quickshell-window.qmltypes`)
- Quickshell runtime load check (`2.5s` smoke run inside active KDE Wayland session):
  - Command: `quickshell -p shell/shell.qml`
  - Output: `INFO: Configuration Loaded` (zero QML syntax/runtime errors; expected warning `WARN: $HYPRLAND_INSTANCE_SIGNATURE is unset. Cannot connect to hyprland.` because Hyprland is not the active session yet; upstream package warning `Quickshell was built against Qt 6.12.0 but the system has updated to Qt 6.12.1`)
- Launch script check:
  - Command: `bash -n scripts/dev-shell.sh` -> **exit 0**

### 2. Python Service Checks (`services/`)
- `uv venv --system-site-packages --allow-existing` -> created `.venv` using CPython `3.14.10`
- `pytest` -> **`6 passed in 0.01s`** (`tests/test_config.py`)
- `ruff check .` -> **`All checks passed!`**
- `mypy` -> **`Success: no issues found in 3 source files`**

### 3. Not Yet Tested
- Live Hyprland workspace switching, active window title updates, and `TopPanel` rendering under a running Hyprland session (requires logging out of KDE Plasma into Hyprland).
