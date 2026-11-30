# Architecture Index & Schema Reference

> **Full system architecture, Mermaid data-flow diagram, and component boundary matrix:** see [docs/ARCHITECTURE.md](ARCHITECTURE.md).

## Four-Layer Architecture

`ai-native-shell` enforces strict separation between visual presentation, desktop window management, AI safety logic, and OS side effects:

1. **Presentation Layer (`shell/`)** — Unprivileged Quickshell (Qt 6.12 + Wayland) client rendering the Top Panel, Dynamic Notch, Floating Dock, Quick Settings / Control Center, Sidr Scout (`Launcher`), Snap Layouts, Window Switcher, Capture Overlay, Notifications, Lock Screen, and Settings Hub (`settings-app.qml`).
2. **Compositor Layer (`integrations/hyprland/`)** — Hyprland `hyprland.lua` configuration split into `appearance.lua`, `input.lua`, `keybinds.lua`, `rules.lua`, `plugins.lua`, native C++ `plugins/sidr-minimize`, and helper scripts (`spotlight-search.py`).
3. **AI & Safety Layer (`services/sidr_ai/`)** — On-demand Python package exposing `cli.py`, `agent.py` (`SidrAgentRunner`), `broker.py` (`SafetyBroker`), `router.py` (`ProviderRouter`), `omniroute.py`, `conversations.py` (`ConversationStore`), `memory.py` (`MemoryStore`), `skills.py` (`SkillLoader`), and `hooks.py`.
4. **Schema Layer (`services/src/ai_shell/config.py`)** — Typed configuration (`ShellConfig`, `ThemeConfig`, `PanelConfig`, `SafetyPolicyConfig`, `SpotlightConfig`, `AiConfig`) and `ActionTier` enum.

## Shell IPC Methods (`IpcHandler target: "shell"`)

Exposed from [shell/shell.qml](../shell/shell.qml):

- **Launcher / Scout**: `toggleLauncher()`, `openLauncher()`, `openLauncherWith(prefix)`, `closeLauncher()`
- **Quick Controls & Media**: `showVolumeOsd()`, `toggleQuickSettings()`, `toggleSoundPopover(expandMic)`, `toggleMusicPopup()`, `setNightLight(enabled)`, `toggleDockAutoHide()`
- **Notifications & Lock**: `toggleNotifications()`, `setDoNotDisturb(enabled)`, `lockScreen()`
- **Window Management & Capture**: `toggleSnapLayouts()`, `toggleOverview()`, `openOverview()`, `closeOverview()`, `altTabNext()`, `altTabPrev()`, `altTabStartPrev()`, `altTabConfirm()`, `altTabCancel()`, `toggleCapture()`, `openCapture(mode)`, `startRecord(area)`
- **Notch, AI & State Sync**: `toggleAiOverlay()`, `openAiOverlayWith(noteText)`, `handleAiAgentEvent(payloadJson)`, `setNotchOpen(openState)`, `toggleNotch()`, `syncWindowState()`, `openSettings()`, `dockTargetFor(spec)`

## Configuration Keys (`ShellConfig`)

Stored at `~/.config/ai-native-shell/config.json` (with internal `spotlight` keys retained for backward compatibility when Scout UI labels were updated):

- `version`, `strict_validation`, `environment_mode`
- `theme`: `accent_color`, `use_wallust`, `font_family`, `font_size_base`, `glass_opacity`, `glass_blur_radius`, `corner_radius`, `enable_animations`
- `panel`: position/height, workspace count, tray/battery toggles, dock sizes & auto-hide, corner radius, wallpaper presets, DND, night light, caffeine
- `safety`: `max_autonomous_tier`, `require_confirmation_tiers`, `audit_log_enabled`, `max_actions_per_minute`
- `spotlight`: `max_results`, `file_search_enabled`, `file_search_max_results`, `excluded_paths`, `recent_items_limit`
- `ai`: `enabled`, `provider_mode`, `model`, `endpoint`, `context_window_aware`, `clipboard_aware`

## Architecture Decision Records

- [0001 — On-Demand Python AI Runtime with Pydantic AI](decisions/0001-ai-runtime.md)
- [0002 — Four-Tier SafetyBroker with SHA-256 Digest Approvals](decisions/0002-approval-system.md)
- [0003 — Hybrid QML + Python Fast-Filter Architecture for Sidr Scout](decisions/0003-search-architecture.md)
