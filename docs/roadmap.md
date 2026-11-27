# Development Roadmap

## Phase 0 — Machine Readiness (Complete)
- System audit on Garuda Linux Mokka (Intel i7-12700F, RTX 3050, `HDMI-A-1` 1080p60).
- Installed Hyprland `0.57.2`, Quickshell `0.3.2`, Qt `6.12.1`, Python `3.14.10` (`uv`, `ruff`, `mypy`, `pytest`), Rust `1.100.0` (`cargo`, `clippy`, `rustfmt`, `rust-analyzer`), and modular baseline utilities while preserving KDE Plasma.

## Phase 1 — Architecture & Repository Setup (Complete)
- Initialize `~/projects/ai-native-shell` on `main`.
- Establish architecture docs, 4-tier threat model, roadmap, and `STATUS.md`.
- Define `Tokens.qml` design system and initialize Python `services/` skeleton with `uv`.

## Phase 2 — Core Quickshell Desktop Replacement (In Progress)
- **Slice 1 (Current)**: `shell.qml` + `TopPanel.qml` (workspaces 1–10, active window title, clock/date, PipeWire audio, NetworkManager status, AI status placeholder) + `scripts/dev-shell.sh`.
- **Slice 2**: Interactive audio/network popovers, system tray integration, and OSD widgets (volume, media).
- **Slice 3**: App launcher & clipboard palette in QML, notification center (`Quickshell.Services.Notifications`), and lock/power overlays.
- **Slice 4**: Replace Waybar/SwayNC in `~/.config/hypr/lua/autostart.lua` once feature-complete.

## Phase 3 — Local System Services & IPC Bridge
- Expand `services/` daemon exposing typed local IPC (Unix socket / D-Bus) for desktop state, workspace inspection, media/audio control, and safe file search.
- Add Rust helpers where low-latency telemetry or indexing is needed.

## Phase 4 — Action Policy Engine & Audit Trail
- Implement policy enforcement for Tier 0–3 actions with structured audit logs and interactive confirmation prompts in Quickshell.

## Phase 5 — AI-Native Shell Integration
- Wire the AI drawer/command bar (replacing the `"AI: Off (Phase 5)"` placeholder) to local-first context providers and gated tool execution.
