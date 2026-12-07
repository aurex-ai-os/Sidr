# Native Computer Use Architecture (`services/sidr_ai/computer_use/`)

> Every screen capture, window inspection, vision analysis call, and UI input action in Sidr routes exclusively through `ToolRegistry` and `SafetyBroker` (`services/sidr_ai/tools/desktop.py` -> `services/sidr_ai/security/broker.py`). No tool or QML shortcut bypasses risk tiers, config gates, secret redaction, audit logging, or `EmergencyStopLatch`.

## 1. Subsystem Modules

| Module | Responsibility |
| :--- | :--- |
| `portals.py` | Detects `WAYLAND_DISPLAY`, `HYPRLAND_INSTANCE_SIGNATURE`, XDG Desktop Portal `ScreenCast`/`RemoteDesktop` via `gdbus`, `hyprctl`, `grim`, `slurp`, `tesseract`, `ydotool`, and `wtype`. Queries active window, clients, and workspaces via `hyprctl -j`. |
| `capture.py` | Captures region, window, or full screen via XDG ScreenCast portal hook or native Wayland `grim`/`slurp` + Hyprland geometry. Cleans up `/tmp` captures immediately unless `computer_use.retain_screenshots=true`. |
| `ocr.py` | Extracts text locally via `tesseract` CLI and scrubs tokens/secrets through `sidr_ai.security.redaction.redact_secrets`. |
| `vision.py` | Enforces `ModelCapabilities.supports_vision`, `safety.local_only`, `computer_use.allow_cloud_vision`, and explicit approval consent before multimodal image analysis. |
| `verification.py` | Verifies expected window class/title/address before input injection, aborts mid-sequence on unexpected window focus changes or `EmergencyStopLatch`, and records post-action window state. |
| `input_control.py` | Guarded `hyprctl dispatch` window/workspace control and `RemoteDesktop` portal / `wtype` / `ydotool` pointer & keyboard injection with chunked mid-sequence abort checks. |

## 2. Policy & Risk Tiers

Defaults (`ShellConfig.computer_use`):
- `enabled = true`
- `allow_input_control = false`
- `allow_cloud_vision = false`
- `retain_screenshots = false`

`SafetyBroker` classification:
- **Tier 0 (`READ_ONLY`)**: `desktop_context` (active window, open windows, workspaces, capability diagnostics).
- **Tier 1 (`REVERSIBLE`)**: `capture_screen(mode="region"|"window")`, `ocr_screen(mode="region"|"window")`, `analyze_screen` (local vision model + region/window), `desktop_window_action(action="focus"|"workspace")`.
- **Tier 2 (`IMPACTFUL`, approval required by default)**:
  - `capture_screen(mode="screen")` / `ocr_screen(mode="screen")` (full-screen capture)
  - `analyze_screen` when uploading to a cloud vision model (also requires `safety.local_only=false` and `computer_use.allow_cloud_vision=true`)
  - `desktop_window_action(action="move"|"resize")`
  - `desktop_input_action` (additionally blocked outright unless `computer_use.allow_input_control=true`)

## 3. CLI, Privacy Indicator & Emergency Stop

- **CLI**:
  - `sidr desktop status` — returns JSON diagnostics (`capabilities`, active window/workspaces, `computer_use` config, `emergency_stop` state).
  - `sidr desktop capture --mode region|window|screen [--geometry "x,y wxh"] [--window target]`
  - `sidr desktop ocr --mode region|window|screen [--geometry "x,y wxh"] [--lang eng]`
- **Runtime Events & Dock UI**:
  - Desktop capture/OCR/vision/input tools emit `computer_use.active` and `computer_use.stopped` JSONL events (and Quickshell IPC status updates).
  - `AiDockPill.qml` displays a red `CU · Stop` privacy badge whenever screen capture or desktop input is active; clicking it runs `sidr stop` (`EmergencyStopLatch`).
  - `SettingsWindow.qml` exposes Computer Use policy toggles synced cleanly via `ConfigStore.qml`.
