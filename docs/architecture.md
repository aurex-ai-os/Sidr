# Architecture Overview

## 1. Layer Separation

`ai-native-shell` separates presentation, system integration, and AI orchestration into explicit boundaries so UI iterations never compromise system stability or security:

1. **Compositor Layer (`Hyprland 0.57.2`)**
   - Manages Wayland surfaces, `wlr-layer-shell` overlays, workspace state, window geometry, and input routing.
   - Exposes IPC sockets (`HYPRLAND_INSTANCE_SIGNATURE`) consumed natively by `Quickshell.Hyprland` and external tools.
2. **Presentation Layer (`shell/` — Quickshell + Qt 6 / QML)**
   - Renders top panel, application launcher overlay, click-through PipeWire volume OSD, transient notification popups, and notification center drawer.
   - Styled centrally via `shell/themes/Tokens.qml` (Catppuccin Mocha / Garuda Mokka tokens, typography, spacing, radii, and `reducedMotion` accessibility flag).
   - Reads user overrides via `shell/config/ConfigStore.qml` (`Quickshell.Io.FileView`) with automatic fallback to safe defaults.
   - Never runs privileged operations or arbitrary shell execution directly from UI bindings.
3. **Service & Orchestration Layer (`services/` — Python 3.14)**
   - Owns the canonical configuration schema and JSON/TOML bridge (`services/src/ai_shell/config.py`), writing/validating `~/.config/ai-native-shell/config.json`.
   - Mediates D-Bus, PipeWire/WirePlumber, NetworkManager, filesystem search, and structured IPC between the UI and future agent runtime.
   - Enforces the 4-tier action risk policy before any mutating command executes.
4. **Native Systems Layer (Future `crates/` — Rust 1.100.0)**
   - Reserved for low-latency indexing, telemetry aggregation, and sandboxed IPC bridges where native performance is required.

## 2. Shell IPC Contract (`Quickshell.Io.IpcHandler`)

`shell/shell.qml` registers a Quickshell `IpcHandler` with `target: "shell"` for Hyprland keybindings and scripts (`scripts/dev-shell.sh --toggle-launcher`):

| Target | Method Signature | Behavior |
| :--- | :--- | :--- |
| `shell` | `toggleLauncher(): void` | Toggles `Launcher.qml` overlay open/closed and focuses search input when opened |
| `shell` | `openLauncher(): void` | Clears previous query, opens `Launcher.qml`, and focuses search input |
| `shell` | `openLauncherWith(prefix: string): void` | Opens `Launcher.qml` prefilled with prefix (`">"`, `":"`, `"<"`, `"ai: "`) |
| `shell` | `closeLauncher(): void` | Closes `Launcher.qml` and releases `WlrKeyboardFocus.Exclusive` |
| `shell` | `showVolumeOsd(): void` | Reveals `VolumeOsd.qml` and restarts its `1800ms` auto-hide timer |
| `shell` | `toggleNotifications(): void` | Toggles `NotificationCenter.qml` drawer and marks unread notifications read |
| `shell` | `toggleQuickSettings(): void` | Toggles `QuickSettings.qml` top-right popover |
| `shell` | `toggleAiOverlay(): void` | Toggles Right-Dock `AiDockPill.qml` upward Bento AI workspace (`Super + A`) |
| `shell` | `openAiOverlayWith(noteText: string): void` | Opens Right-Dock `AiDockPill.qml` pre-seeded with Notch scratchpad / Spotlight text |
| `shell` | `handleAiAgentEvent(payloadJson: string): void` | Updates Dock `AiBuddyAvatar` multi-session state (`thinking`/`tool`/`approval`/`done`/`error`/`idle`) |
| `shell` | `toggleOverview(): void` | Toggles `MissionControl.qml` workspace & window overview (`Super + Tab`) |
| `shell` | `openOverview(): void` | Opens `MissionControl.qml` and activates live `ScreencopyView` thumbnails |
| `shell` | `closeOverview(): void` | Closes `MissionControl.qml` and tears down `ScreencopyView` buffers |
| `shell` | `lockScreen(): void` | Closes active overlays and engages native `WlSessionLock` + PAM `LockScreen.qml` |

Invocation examples:

```bash
quickshell ipc call shell toggleLauncher
quickshell ipc -p shell/shell.qml call shell showVolumeOsd
quickshell ipc -p shell/shell.qml call shell toggleNotifications
```

## 3. JSON Configuration Bridge (`~/.config/ai-native-shell/config.json`)

Both `services/src/ai_shell/config.py` and `shell/config/ConfigStore.qml` share the same validated schema (`schema_version = 1`):
- `ai_enabled` (`bool`, default `false`)
- `theme.preset` (`"mokka"` | `"ryoku-noir"` | `"nord-slate"`, default `"mokka"`), `theme.reduced_motion`, `theme.potato_mode`, `theme.glass_opacity` (`0.30..0.95`), `theme.window_rounding` (`0..24`), `theme.blur_size` (`1..20`), `theme.wallpaper_path`, `theme.wallpaper_mode` (`"static"` | `"live"`), `theme.live_wallpaper_path`, `theme.wallpaper_dir`, and `theme.live_wallpaper_dir`
- `panel.height` (`24..96`, default `38`), `panel.workspace_count` (`1..10`, default `10`), `panel.show_empty_workspaces`, `panel.bar_position` (`"top"` | `"bottom"`), `panel.show_active_title`, `panel.show_dynamic_notch`, `panel.clock_24h`, `panel.clock_format`, `panel.bar_style` (`"minimal-pills"` | `"liquid"`), `panel.pinned_apps`, `panel.show_ai_placeholder`, `panel.show_desktop_widgets`, `panel.desktop_clock_position`, `panel.widget_clock_enabled`, `panel.widget_media_enabled`, `panel.widget_weather_enabled`, `panel.widget_scratchpad_enabled`, `panel.widget_rings_enabled`, `panel.weather_location` (default `"Udaipur"`), `panel.weather_lat`, `panel.weather_lon`, `panel.dock_enabled`, `panel.dock_dodge_windows` / `dock_auto_hide`, `panel.dock_icon_size` (`24..48`), `panel.notification_timeout_ms` (`1500..15000`), `panel.osd_enabled`, `panel.traffic_lights_overlay_enabled`, `panel.audio_max_percent`, `panel.confirm_session_actions`
- `spotlight` (`enabled_apps`, `enabled_files`, `enabled_clipboard`, `enabled_actions`, `enabled_settings`, `enabled_bookmarks`, `enabled_web`, `clipboard_history_enabled`, `excluded_dirs`)
- `ai` (`dock_pill_enabled`, `provider`, `model`, `memory_paused`, `approval_strictness`)
- `safety` (`local_only`, `max_autonomous_tier <= 1`, `require_confirmation_from_tier >= 2`, `audit_log_enabled`)

If `~/.config/ai-native-shell/config.json` is missing, malformed, or fails validation, both Python (`fallback_on_error=True` / default path) and `ConfigStore.qml` safely revert to validated defaults.

## 4. Repository Layout

```text
ai-native-shell/
├── README.md
├── STATUS.md
├── docs/
│   ├── architecture.md
│   ├── roadmap.md
│   └── threat-model.md
├── scripts/
│   ├── dev-shell.sh
│   ├── doctor.sh
│   ├── open-settings.sh
│   └── sidr
├── shell/
│   ├── shell.qml
│   ├── settings-app.qml
│   ├── components/
│   │   └── StyledRect.qml
│   ├── config/
│   │   └── ConfigStore.qml
│   ├── themes/
│   │   ├── qmldir
│   │   └── Tokens.qml
│   └── modules/
│       ├── dock/
│       │   ├── Dock.qml               # Center app dock (symmetrical 3-pill anchor + dodge)
│       │   ├── DockMusicIsland.qml    # Left-dock media pill + upward player card
│       │   ├── AiBuddyAvatar.qml      # Coucou BotEngine 3D squircle Canvas port
│       │   ├── CoucouIslandPopup.qml  # Coucou obsidian floating island (Overview / Approval / Prompt)
│       │   └── AiDockPill.qml         # Symmetrical right-dock pill + hover toolbar + IPC/session state
│       ├── launcher/
│       │   ├── Launcher.qml
│       │   ├── QuickLookPane.qml
│       │   └── SpotlightEngine.js
│       ├── lockscreen/
│       │   └── LockScreen.qml
│       ├── notifications/
│       │   ├── NotificationCenter.qml
│       │   ├── NotificationPopups.qml
│       │   └── NotificationService.qml
│       ├── osd/
│       │   └── VolumeOsd.qml
│       ├── overview/
│       │   └── MissionControl.qml
│       ├── panel/
│       │   ├── DynamicNotch.qml
│       │   ├── TopPanel.qml
│       │   └── notch/
│       │       ├── NotchCalendarTab.qml
│       │       ├── NotchFocusTab.qml
│       │       ├── NotchHomeTab.qml
│       │       └── NotchOverviewTab.qml
│       ├── quicksettings/
│       │   └── QuickSettings.qml
│       └── widgets/
│           ├── DesktopWidgets.qml
│           └── cards/
│               ├── BrushMediaWidget.qml
│               ├── RingsWidget.qml
│               ├── ScratchpadWidget.qml
│               └── WeatherWidget.qml
└── services/
    ├── pyproject.toml
    ├── sidr_ai/
    │   ├── __init__.py
    │   ├── __main__.py
    │   ├── agent.py
    │   ├── broker.py
    │   ├── cli.py
    │   ├── events.py
    │   ├── hooks.py
    │   ├── memory.py
    │   ├── router.py
    │   └── skills.py
    ├── src/ai_shell/
    │   ├── __init__.py
    │   └── config.py
    └── tests/
        ├── test_config.py
        └── test_sidr_ai.py
```

## 5. Coexistence Strategy

During development, `scripts/dev-shell.sh` launches `quickshell -p shell/shell.qml` on demand without altering `~/.config/hypr/lua/autostart.lua` or removing Waybar/Rofi/SwayNC. Because only one daemon can own `org.freedesktop.Notifications` on D-Bus at a time, live notification popups in Quickshell require stopping `swaync` (or swapping `autostart.lua` once ready).
