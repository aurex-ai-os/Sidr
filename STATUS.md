# Project Status

**Last Updated**: 2026-11-29
**Current Milestone**: Phase 6 Complete (Zero-Idle-RAM Dock AI Robot Pill & Pydantic AI V2 Architecture) — Ready for **Phase 5 (Windows `.exe` Compatibility Layer)**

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
  - Built native C++23 Hyprland plugin `integrations/hyprland/plugins/sidr-minimize/` (`libsidr-minimize.so`) delivering real in-workspace `CWindow::setHidden(bool)` minimize with a 60fps curved macOS Genie warp animation (`Render::IWindowTransformer` + `renderTextureMesh`), synced with `Dock.qml`, `TopPanel.qml`, `WindowSwitcher.qml`, `plugins.lua`, `install.sh`, and `scripts/doctor.sh`.
  - Styled `slurp` in `~/.config/hypr/scripts/screenshot.sh` and `record.sh` with dark translucent outer dim (`#11111b88`), clear interior (`#00000000`), and `2px` Mauve border (`#cba6f7ee`).
  - Rebuilt `Dock.qml`: normalized `appId` grouping merging `pinnedApps` (`kitty`, `zen`, `org.kde.dolphin`, `btop`) with live `Hyprland.toplevels`, non-color-only running dots/focus bars/pin indicators, left-click launch/focus/cycle, floating hover tooltip (`WS` badge + title), and right-click App Options Menu (New Window, Jump to Window, Toggle Floating, Pin/Unpin with JSON persistence, Close Window / Close All).
  - Expanded `IpcHandler` (`target: "shell"`) with `toggleLauncher()`, `openLauncherWith(prefix)`, `toggleQuickSettings()`, `toggleNotifications()`, `toggleAiOverlay()`, and `showVolumeOsd()`.
  - Adopted `end4-pC` Hyprland `0.57.2` Lua keybinds in `~/.config/hypr/lua/keybinds.lua` + synced reference `integrations/hyprland/keybinds.lua` (with `Ctrl + Super + Left/Right` relative workspace navigation).
- **Slice 5 (Visual Craft & Frosted Glass Upgrade)**:
  - Enabled genuine Hyprland layer blur (`blur = true`, `ignore_alpha = 0.25`, `xray = false`) for Quickshell surfaces (`^(quickshell|ai-native-shell.*)$`) in `~/.config/hypr/lua/rules.lua` + `integrations/hyprland/rules.lua`.
  - Replaced wireframe borders in `Tokens.qml`, `StyledRect.qml`, `VolumeOsd.qml`, `NotificationPopups.qml`, and `NotificationCenter.qml` with translucent frosted glass (`alpha ~0.58–0.68`), top-lit specular sheen gradients, neutral `rgba(255,255,255,0.09)` rims, and `QtQuick.Effects` `MultiEffect` ambient elevation shadows (`reducedMotion`-aware).
  - Simplified `TopPanel.qml` and `DynamicNotch.qml` into unified `height: 32` borderless frosted capsules with center-locked clock/notch and refined `Inter` / tabular `JetBrainsMono Nerd Font` typography.
  - Refactored `DesktopWidgets.qml` into a borderless editorial clock + date over wallpaper with a single cohesive frosted telemetry capsule.
  - Upgraded `Dock.qml` to Smart Window-Dodge (`dodgeActive`) frosted capsule (`radius: 18`, `44px` icons with smooth hover lift & magnification).
- **Slice 6 (Floating Window Workflow & macOS Controls)**:
  - Updated `~/.config/hypr/lua/rules.lua` (`integrations/hyprland/rules.lua`) with `default-medium-floating` (`68% 74%`, `center = true`, `float = true`) and `~/.config/hypr/lua/appearance.lua` (`integrations/hyprland/appearance.lua`) with `1px` specular white/lavender window rims, `rounding = 14`, and soft `range = 24` shadows.
  - Added guarded `plugins.lua` (`hyprbars` top-left traffic lights when `hyprbars.so` is present) + `Super + M` / `Super + Ctrl + M` minimize/restore bindings (`special:minimized`), and aligned GTK 3/4 CSD (`gtk-decoration-layout=close,minimize,maximize:`).
- **Slice 7 (Optical Polish, SVG Icons, Restraint & Capture HUD)**:
  - Upgraded `~/.config/hypr/lua/appearance.lua` multi-pass vibrancy blur (`size = 9`, `passes = 3`, `vibrancy = 0.28`, `noise = 0.015`, `popups = true`), neutral hairline window borders (`rgba(255,255,255,0.09)` / `0.04`), deep ambient shadows (`range = 28`, `offset = { 0, 8 }`), and set `no_anim = true` + `ignore_alpha = 0.2` on `quickshell` layers in `rules.lua` for single-owner animations.
  - Added uniform `1.75px`-stroke monochrome SVG icons (`shell/assets/icons/*.svg` + `shell/components/MonoIcon.qml` using `QtQuick.Effects` `MultiEffect` colorization) across `TopPanel.qml`, `DynamicNotch.qml`, `QuickSettings.qml`, and `CapturePanel.qml`.
  - Standardized UI typography on `Inter` (`font.features: { tnum: 1 }`), converted `TopPanel.qml` right cluster to monochrome icon-first triggers, simplified `DesktopWidgets.qml` to a borderless clock & date over wallpaper, and moved CPU/RAM/GPU telemetry into `QuickSettings.qml`.
  - Created `CapturePanel.qml` (`Super + Shift + S` / `Print` / QuickSettings camera button) with Region/Full Screen, Shot/Record, Save Folder vs Clipboard-Only (`screenshot.sh` & `record.sh`), a circular shutter/stop button, 5s countdown overlay (`no_screen_share = true`), and a hover-expandable bottom-right recording indicator pill with Pause/Resume (`ffmpeg` lossless segment concat) and Terminate controls. Set Kitty `window_padding_width 14`.
- **Slice 8 (Universal Traffic Lights & 9-Tab Settings Window)**:
  - Added `TrafficLightsOverlay.qml`: floats a compact frosted `#FF5F56`/`#FFBD2E`/`#27C93F` (Close/Minimize/Maximize) pill at top-left of active floating windows whenever `hyprbars.so` is not loaded, auto-yielding if `hyprbars` or modal overlays open. When a window is maximized (`fullscreen 1`) or tiled, `TopPanel.qml` seamlessly merges into a unified top bar showing inline `TrafficLightsDots` controls beside the app title.
  - Added minimized windows restore badges (`special:minimized` count + click-to-toggle) in both `TopPanel.qml` and `Dock.qml`.
  - Configured `~/.config/kdeglobals` (`[org.kde.kdecoration2]` `ButtonsOnLeft=XIA`, `ButtonsOnRight=`) and `~/.config/kitty/kitty.conf` (`hide_window_decorations yes`).
  - Built 9-tab `end4-pC`-style `SettingsWindow.qml` (`Quick`, `General`, `Bar`, `Background`, `Themes`, `Interface`, `Services & AI`, `Advanced`, `About`) + reusable `SettingsCard`, `SettingsToggleRow`, `SettingsSliderRow`, `SettingsSegmentedRow` controls, wallpaper picker (`hyprpaper`), and `.bak`-backed persistent JSON writes in `ConfigStore.qml` synced with `services/src/ai_shell/config.py`.
  - Split `Super + I` (`toggleSettings`) vs `Super + ,` (`toggleQuickSettings`) in keybinds, `TopPanel.qml` gear button, and `IpcHandler` (`toggleSettings`, `openSettings`, `closeSettings`).
- **Phase 3.5 (Modular Desktop Widget Stack, Brush Media Card, SoundPopover Enhancements & Live Video Wallpaper)**:
  - Bundled OFL dry-brush handwritten script font `Caveat` (`shell/assets/fonts/Caveat.ttf` via `FontLoader` -> `Tokens.fontBrushScript`) and 9 bespoke monochrome dry-brush SVGs (`shell/assets/icons/brush/brush-{prev,play,pause,next,scrubber-thumb,note-single,note-double,note-beamed,spark}.svg`).
  - Upgraded `DesktopWidgets.qml` to a configurable frosted-glass (`radius: 22`, `width: 316`) widget stack (`WlrLayer.Bottom`, interactive `Region` mask, Smart Window Dimming `0.78 <-> 1.0` when active workspace windows exist) below the editorial clock: `BrushMediaWidget.qml` (6 floating animated note particles during playback + organic brush scrubber + `playerctl` live timer for `length <= 0` streams), `WeatherWidget.qml` (Open-Meteo Jaipur `26.9124, 75.7873` cached JSON + Canvas WMO glyph), `ScratchpadWidget.qml` (debounced `FileView` sync with `~/.local/share/ai-native-shell/scratchpad.md`), and `RingsWidget.qml` (CPU / RAM / RTX 3050 GPU load & temp `Canvas` rings).
  - Added mouse-wheel `±5%` scroll volume/unmute support to `micPill` and `appPill` stream sliders in `SoundPopover.qml` and middle-click output mute toggle on the TopPanel volume button.
  - Added Live Video Wallpaper mode (`wallpaper_mode` `"static" | "live"`, `live_wallpaper_path`) and per-widget visibility flags to `ConfigStore.qml` and `services/src/ai_shell/config.py`, `~/.config/hypr/scripts/set-wallpaper.sh` (`integrations/hyprland/scripts/set-wallpaper.sh`, `autostart.lua --restore`), and Settings Hub `Background` tab controls with graceful `yay -S mpvpaper` notice when `mpvpaper` is absent.
- **Phase 3.5 — Milestone 3.5A Complete (Noctalia-Style Bento Dynamic Notch Control Center)**:
  - Refactored `DynamicNotch.qml` into a wide `704x430` Bento Control Center featuring a `52px` vertical left icon rail (`home`, `calendar`, `timer`, `sparkles` via `MonoIcon`) and a clean top header bar (active section title, **Pin**, **Settings Gear**, **Lock**, and **Close** controls) while preserving the minimal media-free collapsed pill (tabular `Inter` clock + active/paused Focus countdown badge only).
  - Created `shell/modules/panel/notch/NotchHomeTab.qml` with a full-width Hero Profile Banner (blurred `ConfigStore.wallpaperPath` crop, circular `~/.face` / monogram avatar, `$USER`, `@hostname`, `/proc/uptime`, `ai-native-shell · Phase 3.5` badge, wallpaper-picker shortcut -> `SettingsWindow.showTab("background")`), an asymmetrical bottom split (`~62%` upper synced scratchpad + lower `38px` accent clock/date/Jaipur weather card; `~38%` `2x3` quick-toggle grid for **Wi-Fi**, **Bluetooth**, **Caffeine** `systemd-inhibit`, **Night Light** `hyprsunset`, **DND** synced with `ConfigStore.doNotDisturb` / `NotificationService`, and **Lock**).
  - Kept `NotchCalendarTab.qml` (`Mon–Sun` grid, `<`/`>`/`Today`, world clocks), `NotchFocusTab.qml` (`25m`/`5m`/`15m`, `−1m`/`+1m`, `notify-send` alert + completion chime & optional `Auto-Loop` every round), and `NotchOverviewTab.qml` (full scratchpad + AI handoff) cleanly accessible from the vertical icon rail.
  - Wired native Hyprland `4200K` GLSL Night Light (`~/.config/hypr/shaders/nightlight.glsl`, falling back cleanly from `hyprsunset` when absent), Bluetooth adapter detection/toast feedback, customizable Open-Meteo city geocoding weather location (`weather_location` default `Udaipur`, `24.5854, 73.7125` synced across `WeatherWidget`, `DynamicNotch`, and `LockScreen`), `kdialog` default wallpaper folder/file pickers (`wallpaper_dir`, `live_wallpaper_dir`), and a 3-column `ffmpeg` live video wallpaper preview grid in `SettingsWindow.qml`.
  - Converted `SettingsWindow.qml` from an embedded `PanelWindow` overlay into a standalone `FloatingWindow` application (`shell/settings-app.qml`, `scripts/open-settings.sh`, `~/.local/share/applications/sidr-settings.desktop`), branded **Sidr Settings** with a bespoke SVG icon (`shell/assets/icons/sidr-settings.svg`), prioritized search ranking in `Launcher.qml`, `Super + I`, gear shortcuts, and frozen-screen screenshot capture (`CapturePanel.qml`, `screenshot.sh`, `ocr.sh`, `lens.sh`).
  - **Efficiency & Polish Pass**: Added click-away wallpaper blur + Escape/Done defocus for `ScratchpadWidget.qml` (via dynamic `Region` click-catcher in `DesktopWidgets.qml`) and `NotchOverviewTab.qml`; stripped user `mpv` scripts/OSC (`no-config load-scripts=no osc=no osd-level=0 no-osd-bar cursor-autohide=no no-input-default-bindings no-resume-playback loop-file=inf hwdec=auto-safe`) and enabled `-p -a MAX` auto-pause in `set-wallpaper.sh`; eliminated continuous background polling in `TopPanel.qml` (`8s` network safety tick), `TrafficLightsOverlay.qml` (`1.5s`), `RingsWidget.qml` (procfs `4s` / GPU `20s` paused when desktop is covered), and `BrushMediaWidget.qml` (particles & bar sync paused when covered), dropping Quickshell idle CPU usage from `14.0%` to `1.3%`.
- **Phase 3.5 — Milestone 3.5C Complete (Native macOS Sonoma/Sequoia Lock Screen)**:
  - Built `shell/modules/lockscreen/LockScreen.qml` using Quickshell `WlSessionLock` + per-screen `WlSessionLockSurface` (opaque dark base beneath blurred `ConfigStore.wallpaperPath` scrim) and `Quickshell.Services.Pam` (`PamContext` against `USER` / `login` PAM service) with masked `TextInput`, Enter & arrow submit, verification spinner state, and `reducedMotion`-aware horizontal shake + `"Incorrect password"` on failed attempts.
  - Designed Sonoma/Sequoia layout: top-center `96px` light tabular `Inter` clock (`font.features: ({ "tnum": 1 })`), date, & cached Jaipur weather pill; top-right network/lock capsule; conditional bottom-center Now Playing `Mpris` mini-card, user avatar (`~/.face` / `~/.face.icon` or monogram), frosted password pill; and bottom-right **Sleep**, **Restart**, and **Shut Down** controls with 2-click confirmation.
  - Registered `lockScreen()` on `IpcHandler`, wired `QuickSettings.qml` Lock button (`lockRequested`), updated `~/.config/hypr/lua/keybinds.lua` (`integrations/hyprland/keybinds.lua`) for `Super + L` / `Super + ALT + L`, and updated `~/.config/hypr/hypridle.conf` `lock_cmd` with `|| pidof hyprlock || hyprlock` fallback (backed up `.bak`).
- **Phase 3.5 — Milestone 3.5D Complete (Mission Control Workspace & Window Overview)**:
  - Built `shell/modules/overview/MissionControl.qml` triggered by `Super + Tab` (`toggleOverview()`, `openOverview()`, `closeOverview()` in `shell.qml`) and TopPanel active workspace pill click (`overviewRequested`).
  - Wrapped the overlay tree inside `Loader { active: overviewWin.open }` so `ScreencopyView` dmabuf streams and GBM resources allocate strictly while visible and tear down immediately (`0 MB` / `0%` GPU idle overhead).
  - Implemented top Spaces strip (`1`–`5` + occupied extras, live mini proportional window rects, counts, `+` empty workspace jump), proportional overlap-free masonry grouping per workspace, bottom-left icon+title badges, hover close (`×`) button, pointer drag-and-drop reassignment (`movetoworkspacesilent`), full keyboard navigation (`Arrows`/`Tab`, `Enter`, `1`–`9` / `Shift+1`–`9`, `Del`/`Backspace`, `Esc`), and one-click layout presets (**Centered Float**, **Split View**, **Cascade**).
  - Updated `~/.config/hypr/lua/keybinds.lua` (`Super + Tab` -> `toggleOverview`, keeping `Super + A` for AI Command Center) and `~/.config/hypr/lua/rules.lua` (`ai-native-shell-overview` blur rule, synced in `integrations/hyprland/`).
  - Note: **Omarchy Workflows** moved to Optional Future Scrapbook; **Milestone 3.5F (Traffic-Light Window Controls & Settings Sync)** is queued next.
- **Phase 4 Complete (macOS Tahoe Spotlight Replacement)**:
  - Styled `shell/modules/launcher/Launcher.qml` in macOS Tahoe floating pill form (`420×50px` glass pill + 4 circular `48×48` mode orbs `Ctrl+1..4`) centered in the upper third over an unblurred/un-dimmed desktop (`ignore_alpha = 0.25` via `blur-sidr-launcher` in `rules.lua`), expanding progressively downward on input, orb click, or `Tab` scope (`Files`, `Settings`, `Bookmarks`, `Clipboard`, `Ask AI`), with **Top Hit** + grouped section dividers, browse sub-bars (App Categories & File Sort pills), and 2-letter Quick Keys (`lk`, `mc`, `nl`, `pp`, `ss`, `oc`, etc.).
  - Built pure-JS `shell/modules/launcher/SpotlightEngine.js` (`.pragma library`) for <1ms math evaluation, unit conversions, currency conversions (`spotlight-search.py --fx` cache & offline fallback), frequency + time-of-day routine scoring, and full macOS operator/Boolean chip parsing (`kind:`, `name:`, `ext:`, `contains:`, `author:`, `created:`, `modified:`, `size:`, `"..."`, `AND`/`OR`/`NOT`/`-term`).
  - Added distro-agnostic local search, auto full-text content matching & inline live web results backend `integrations/hyprland/scripts/spotlight-search.py` (auto-probing `rg`, `fd`/`fdfind`, `balooctl6`/`balooctl`, `tracker3`, and Python `os.scandir` fallback while automatically matching both filenames and file contents on plain `>=3` char queries with Boolean `-exclude`/`AND`/`OR` support, live `--web` DuckDuckGo Lite + Wikipedia OpenSearch results, browser bookmarks, and `define <word>` dictionary lookup).
  - Created `shell/modules/launcher/QuickLookPane.qml` (`Space` split-pane preview with image thumbnails, `pdftoppm` PDF page-1 renders, syntax-tinted code/text excerpts, directory listings, file metadata pills, `Ctrl` full-path footer, `Ctrl+R` FileManager1 reveal, and `Ctrl+C` `wl-copy`).
  - Built Quick Actions library (Lock, Mission Control, Night Light toggle, Potato-PC Mode toggle, Reload Shell, `hyprpicker` Color Picker, Screenshot Region, OCR, Empty Trash + Clipboard text transforms `UPPERCASE`, `lowercase`, `Title Case`, `Base64 Encode/Decode`, `URL Encode/Decode`, `Word/Char Count`) and opt-in Wayland clipboard store (`integrations/hyprland/scripts/sidr-clipboard.py` + `sidr-clip-watch.sh` saving to `~/.local/share/sidr/clipboard.json` capped at 200 entries while ignoring `x-kde-passwordManagerHint`).
  - Added **Spotlight & Search** category + Potato-PC Mode controls across `ConfigStore.qml`, `services/src/ai_shell/config.py`, `SettingsWindow.qml`, `scripts/doctor.sh`, and `tests/test_config.py`.
- **Phase 6 Complete (Zero-Idle-RAM Dock AI Pill & Pydantic AI V2 Architecture)**:
  - Built on-demand `services/sidr_ai/` (`broker.py`, `memory.py`, `skills.py`, `router.py`, `agent.py`, `cli.py`, `events.py`, `hooks.py`) powered by genuine **`pydantic-ai-slim` V2 (`2.77.0`)** (`Agent`, `@agent.tool`, dynamic `ApprovalRequired`, `DeferredToolRequests` / `DeferredToolResults` turn serialization via `ModelMessagesTypeAdapter`, and `run_stream_events` JSONL streaming) alongside zero-dependency pure-stdlib offline diagnostics fallback (`0 MB` idle Python RAM), provider-neutral routing (Ollama, `llama.cpp`, Gemini, Anthropic, OpenAI, OpenRouter via `~/.config/sidr/secrets.env`), progressive `<1,000`-token `SKILL.md` header loading, secret-scrubbing persistent memory (`USER.md`/`MEMORY.md`), composable `CodeMode`/`SummarizingCompaction`/`MCP` lazy loader, unified `+`/`-` diff previews, and 4-tier atomic pre-write snapshots + `audit.jsonl`.
  - Upgraded symmetrical 3-pill bottom dock (`shell/modules/dock/AiDockPill.qml` + `AiBuddyAvatar.qml`) with Coucou-grade interactive QML physics using Sidr's original squircle-robot companion: cursor-tracking pupils, squash-and-stretch springs (`SpringAnimation`), poke/slap annoyed/dizzy reactions, double-click greet hop, idle sleeping `Zzz`, busy sweat-drop hint, hover quick-action pill toolbar (`Ask` / `Check` / `Clip`) with floating tooltips, urgency-sorted multi-session switching, and a colorized `+`/`-` unified diff Approval Card (`Enter`/`Esc`) honoring `reducedMotion`/`potatoMode`.
  - Wired Lock Screen `AiBuddyAvatar` companion mirror + pending approval count badge in `LockScreen.qml`, **AI Robot** settings + **Install CLI Agent Hooks** & 0-RAM `systemd --user` timer generator in `SettingsWindow.qml` / `ConfigStore.qml`, `scripts/sidr` CLI wrapper, and optional Python/Ollama checks in `install.sh` + `scripts/doctor.sh`.
- **Public Release Prep Complete (`LICENSE`, Installer, Doctor, Showcase, Docs)**:
  - Created strict proprietary personal-use `LICENSE` (`All Rights Reserved`), production cross-distro `install.sh` (`--deps-only`, `--config-only`, `--uninstall`, `--yes`, `--dry-run`, non-root guard, COPR/PPA/OBS/Nix support, timestamped backup manifests), `scripts/doctor.sh`, `scripts/capture-showcase.sh` + native showcase PNGs (`assets/screenshots/01..04.png`), `README.md`, and `CHANGELOG.md`.
  - Restricted `Alt + Tab` (`WindowSwitcher.qml`) strictly to open windows on the active workspace.

---

## Verification Evidence

### 1. Hyprland, QML, Live Layers & IPC
- `Hyprland -c ~/.config/hypr/hyprland.lua --verify-config` -> **`config ok`**
- `bash -n install.sh scripts/doctor.sh scripts/sidr` & `python3 -m py_compile services/sidr_ai/*.py` -> **exit 0**
- `qmllint` on `AiBuddyAvatar.qml`, `AiDockPill.qml`, `Dock.qml`, `LockScreen.qml`, `SettingsWindow.qml` -> exited `0` (zero warnings on `AiBuddyAvatar.qml`, clean `AiDockPill.qml`).
- Live reload (`./scripts/dev-shell.sh --replace`): `INFO: Configuration Loaded`, verified `sidr agent-event --state approval` / `tool` (`"ipc_delivered": true`), Bento approval card (`Enter`/`Esc`), and 3-pill dock symmetry.

### 2. Python Service Checks (`services/`)
- `.venv/bin/pytest -q` -> **`25 passed in 0.48s`** (`tests/test_config.py` + `tests/test_sidr_ai.py`, including `FunctionModel` Pydantic AI V2 `ApprovalRequired` -> `DeferredToolRequests` -> `DeferredToolResults` end-to-end resume)
- `.venv/bin/mypy` -> **`Success: no issues found in 14 source files`**
- `.venv/bin/ruff check src sidr_ai tests` -> **`All checks passed!`**
- `.venv/bin/mypy src sidr_ai tests` -> **`Success: no issues found in 14 source files`**
