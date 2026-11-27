# Architecture Overview

## 1. Layer Separation

`ai-native-shell` separates presentation, system integration, and AI orchestration into explicit boundaries so UI iterations never compromise system stability or security:

1. **Compositor Layer (`Hyprland 0.57.2`)**
   - Manages Wayland surfaces, `wlr-layer-shell` overlays, workspace state, window geometry, and input routing.
   - Exposes IPC sockets (`HYPRLAND_INSTANCE_SIGNATURE`) consumed natively by `Quickshell.Hyprland` and external tools.
2. **Presentation Layer (`shell/` — Quickshell + Qt 6 / QML)**
   - Renders panels, launchers, notification overlays, OSDs, and future AI command/drawer surfaces.
   - Styled centrally via `shell/themes/Tokens.qml` (Catppuccin Mocha / Garuda Mokka tokens, typography, spacing, radii, and `reducedMotion` accessibility flag).
   - Never runs privileged operations or arbitrary shell execution directly from UI bindings.
3. **Service & Orchestration Layer (`services/` — Python 3.14)**
   - Validates shell and agent configuration schemas (`services/ai_shell/config.py`).
   - Mediates D-Bus, PipeWire/WirePlumber, NetworkManager, filesystem search, and structured IPC between the UI and future agent runtime.
   - Enforces the 4-tier action risk policy before any mutating command executes.
4. **Native Systems Layer (Future `crates/` — Rust 1.100.0)**
   - Reserved for low-latency indexing, telemetry aggregation, and sandboxed IPC bridges where native performance is required.

## 2. Repository Layout

```text
ai-native-shell/
├── README.md
├── STATUS.md
├── docs/
│   ├── architecture.md
│   ├── roadmap.md
│   └── threat-model.md
├── scripts/
│   └── dev-shell.sh
├── shell/
│   ├── shell.qml
│   ├── themes/
│   │   ├── qmldir
│   │   └── Tokens.qml
│   └── modules/
│       └── panel/
│           └── TopPanel.qml
└── services/
    ├── pyproject.toml
    ├── src/ai_shell/
    │   ├── __init__.py
    │   └── config.py
    └── tests/
        └── test_config.py
```

## 3. Coexistence Strategy

During Phase 2 development, `scripts/dev-shell.sh` launches `quickshell -p shell/shell.qml` on demand without altering `~/.config/hypr/lua/autostart.lua` or removing Waybar. Waybar remains the stable baseline until Quickshell covers panel, notifications, launcher, and lock/OSD parity.
