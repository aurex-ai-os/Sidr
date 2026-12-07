# Changelog

All notable changes to **Sidr (`ai-native-shell`)** are documented in this file using the [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) specification.

## [0.4.0] — 2026-12-07 (AI Companion, Sidr Store & Deterministic Windows `.exe` Hardening)

### Added
- **Living AI Companion, Visual Canvases & Hybrid AI Subsystem**:
  - Added Desktop Mochi Stage (`SidrCompanionStage`), Cursor Ask Bar (`Super + Ctrl + A`), 9-tab Companion Panel (`Super + Alt + A`), Game Mode AI Sidebar (`Super + Shift + G`), Screen Annotation Overlay (`Super + Ctrl + D`), `AgentCornerOverlay`, `RemindersOverlay`, `OnboardingWizard`, and 8 interactive Visual Canvases (`VisualResponseCard`).
  - Modularized AI providers & failover, SQLite FTS5 memory & Brain Sync, local Voice pipeline (PipeWire/Parakeet/Whisper/Vosk/Piper), AT-SPI + Zen grounded computer use, recoverable background agents, `systemd --user` routines, SSRF-hardened web research & document indexing, `SKILL.md` skills, `stdio`/HTTP+SSE MCP client, `bwrap` developer workspace, and Unix socket daemon.
- **Unified Sidr Store (`Super + Ctrl + S`), Web Apps & Tiered Windows `.exe` Engine (`services/sidr_store/`, `services/sidr_exe/`)**:
  - Built Liquid Glass Bento Store aggregating Native Linux (`pacman`/`paru`/`yay`, `flatpak`), Windows `.exe`/MSIX/Nano-VM (`hybrid-run`), and Web Apps (`sidr-webapp`).
  - Added Phase 1 Windows compatibility recipes (`recipes.py` for Microsoft Office, WebView2, Adobe Creative Cloud/Photoshop/Acrobat), MSIX VFS mapping + `VCLibs` runtime bridging + `.appinstaller` HTTP/HTTPS fetch (`msix_unpacker.py`), `7z` SFX archive extraction fallback, and `hybrid-run --setup-runtimes` shared read-only `wine-base` pre-seeding.
- **Installer & Doctor Windows Compatibility Integration (`install.sh`, `scripts/doctor.sh`)**:
  - Added `7z` (`7zip`/`p7zip-plugins`/`p7zip-full`/`p7zip`) and static TrueType fonts (`ttf-liberation` / `liberation-sans-fonts` / `fonts-liberation2` / `liberation-fonts` / `liberation-fonts-ttf` / `liberation_ttf`) to `--with-wine` dependency checks across supported distros.
  - Wired `configure_exe_handlers` in `install.sh` to automatically run `hybrid-run --refresh` on existing Wine prefixes/base (or `hybrid-run --setup-runtimes` for fresh `--with-wine` installs), and added static TTF + `7z` + `FASTPATH_SCHEMA=2` checks and auto-repair to `scripts/doctor.sh --fix`.

### Changed & Fixed
- **JavaFX, Swing & Wine Font Reliability**:
  - Provisioned static TrueType fonts (`font_version = "4"`, `Liberation Sans` / `Noto Sans`) instead of variable `Inter.ttc` aliases, eliminating JavaFX `LogicalFont.getDefaultAAMode` `NullPointerException`s across Wine prefixes.
  - Exported `JAVA_TOOL_OPTIONS="-Dprism.order=sw -Dsun.java2d.d3d=false"` in both `_base_env` / `.sidr-fastpath.env` (`manager.py`) and `bin/hybrid-run` whenever DXVK is inactive, eliminating JavaFX `prism_d3d` `exit code 3` crashes and Swing/Java2D blank white windows under `wined3d` (verified live on `TLauncher 2.9382`).
  - Versioned fast-path caches with `FASTPATH_SCHEMA=2` so older prefixes automatically refresh on next launch without manual intervention.
- **Non-Destructive Crash Handling & Fast Startup**:
  - Added `"gdiplus"` to `skip_heavy_auto` in `services/sidr_exe/manager.py` so prefixes use Wine's built-in `gdiplus.dll` instead of stalling 180s downloading 1.44 GB of Windows 7 SP1 (`KB976932-X86`/`X64`).
  - Changed `services/sidr_ai/exe_heal.py` generic `nonzero_exit` recommendations from destructive `--prune` to `--no-dxvk --refresh --prefix <id> <exe>`.
  - Fixed `_make_tree_writable` in `services/sidr_exe/manager.py` to include `stat.S_IRUSR` so `0300` directories clean up properly on explicit `--prune`, and removed two unused `# type: ignore[return-value]` comments for clean `mypy --strict`.

## [0.3.5] — 2026-11-29 (Phase 3.5A–3.5D Release Prep)

### Added
- **Native Hyprland Genie Minimize Plugin (`integrations/hyprland/plugins/sidr-minimize/`)**:
  - Built a native C++23 Hyprland `IWindowTransformer` plugin (`libsidr-minimize.so`) exposing `hl.plugin.sidr.minimize` / `restore` (and `sidr:minimize` / `sidr:restore` dispatchers) that uses real in-place `CWindow::setHidden(bool)` + dynamic `sidr-minimized` tagging so minimized windows remain on their real workspace instead of moving into `special:minimized`.
  - Renders a 60fps+ VSync-paced `24x28` triangle-mesh macOS Genie S-curve funnel warp directly on GPU FBOs via `g_pHyprOpenGL->renderTextureMesh`, with curved top-and-spout easing, reverse unfold on restore toward exact Dock icon coordinates, automatic tiled layout reflow (`removeTarget` / `newTarget`), and clean fallback to silent `special:minimized` when unbuilt.
- **Standalone Release Tooling & Docs**:
  - Added strict proprietary source-available personal-use [`LICENSE`](LICENSE) (`All Rights Reserved`).
  - Built cross-distro [`install.sh`](install.sh) (`--deps-only`, `--config-only`, `--uninstall`, `--yes`, `--dry-run`, non-root `EUID == 0` guard, `sudo` keepalive, retry prompts, timestamped backup manifests, Arch/Fedora/Ubuntu/Debian/openSUSE/Void/Nix repo setup) and [`scripts/doctor.sh`](scripts/doctor.sh).
  - Built [`scripts/capture-showcase.sh`](scripts/capture-showcase.sh) and generated native-resolution showcase PNGs in `assets/screenshots/`.
- **Mission Control (`Super + Tab` · Milestone 3.5D)**:
  - Built `shell/modules/overview/MissionControl.qml` with `Loader`-gated zero-idle-overhead `ScreencopyView` live thumbnails, top Spaces strip (`1`–`5` + occupied extras + `+` empty workspace jump), drag-and-drop `movetoworkspacesilent` reassignment, keyboard navigation (`Arrows`/`Tab`, `Enter`, `1`–`9`, `Del`), and `Centered Float` / `Split View` / `Cascade` layout presets.
- **Native Lock Screen (`Super + L` · Milestone 3.5C)**:
  - Built `shell/modules/lockscreen/LockScreen.qml` using Quickshell `WlSessionLock` and `Quickshell.Services.Pam` (`PamContext`) with `96px` light tabular clock, weather pill, MPRIS mini-card, blurred wallpaper scrim, error shake animation, and power actions.
- **Sidr Settings Standalone App & Branding (`Super + I`)**:
  - Converted Settings Hub into a standalone `FloatingWindow` (`shell/settings-app.qml`, `scripts/open-settings.sh`, `sidr-settings.desktop`), designed bespoke SVG icon (`shell/assets/icons/sidr-settings.svg`), added Launcher keyword & priority ranking, and added Open-Meteo city geocoding, folder pickers, and `ffmpeg` live video wallpaper thumbnails.
- **Frozen-Screen HD Capture & Snap Alignment**:
  - Upgraded `CapturePanel.qml`, `screenshot.sh`, `ocr.sh`, and `lens.sh` with pre-focus `grim -l 0` screen freeze (`Freeze` toggle pill), 24-bit lossless `PNG24:` cropping, HiDPI coordinate scaling, and `+compact-bar` quarter-snap handling for apps enforcing tall XDG `min_height` (e.g., Zen Browser).
- **Dynamic Notch Bento Control Center (Milestone 3.5A)**:
  - Refactored `DynamicNotch.qml` into a `704x430` Noctalia-style Bento dashboard (`NotchHomeTab`, `NotchCalendarTab`, `NotchFocusTab`, `NotchOverviewTab`) with native GLSL `4200K` Night Light, Bluetooth detection, Caffeine inhibit, focus auto-loop chimes, and DND sync.

### Changed
- Scoped `Alt + Tab` window switcher (`WindowSwitcher.qml`) and `Snap Assist` (`SnapOverlay.qml`) strictly to open windows on the active workspace.
- Eliminated same-workspace transition animations when selecting windows on the active workspace inside `MissionControl.qml`.
- Optimized idle CPU/GPU usage (`14.0% -> ~1.3%`) via click-away scratchpad blur defocus, stripped `mpvpaper` OSC/scripts, `-p -a MAX` live wallpaper auto-pause, and visibility-gated widget telemetry timers.

## [0.3.0] — 2026-11-28 (Phase 3 — Visual Craft, Dock & Capture HUD)
- Built frosted-glass `Tokens.qml` / `StyledRect.qml` / `MonoIcon.qml` design system and multi-pass Hyprland layer vibrancy rules.
- Implemented `TopPanel.qml` (`minimal-pills` and `liquid` styles), `NotificationService.qml` / `NotificationPopups.qml` / `NotificationCenter.qml`, `VolumeOsd.qml`, `QuickSettings.qml`, and `SoundPopover.qml`.
- Built smart-dodge `Dock.qml` with Music Island card and minimize/maximize workflow integration (`TrafficLightsOverlay.qml`, `SnapOverlay.qml`, `CapturePanel.qml`).

## [0.2.0] — 2026-11-27 (Phase 2 — Config Bridge & Unified Command Launcher)
- Implemented atomic JSON config bridge between `shell/config/ConfigStore.qml` and `services/src/ai_shell/config.py` (`mokka`, `ryoku-noir`, `nord-slate` presets).
- Built `Launcher.qml` supporting Applications, `> Shell`, `: Clipboard`, `< Keybinds`, and `@ AI` modes.

## [0.1.0] — 2026-11-27 (Phase 0–1 — Architecture & Workstation Baseline)
- Completed machine audit on Garuda Linux Mokka (Hyprland `0.57.2`, Quickshell `0.3.2`, Qt `6.12.1`).
- Established `docs/architecture.md`, `docs/threat-model.md`, `docs/roadmap.md`, `STATUS.md`, and Python service test suite (`pytest`, `ruff`, `mypy`).
