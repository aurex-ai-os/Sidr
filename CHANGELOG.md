# Changelog

All notable changes to **Sidr (`ai-native-shell`)** are documented in this file using the [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) specification.

## [Unreleased] — 2026-12-07

### Added
- **Global Appearance & Theme Customization**:
  - Added reactive light, dark, and automatic appearance modes; ten light/dark preset palettes; twelve accent swatches; custom HEX colors; semantic UI tokens; live preview; and reset controls.
  - Added saved, renameable user themes with JSON import/export, palette overrides, persistent preferences, and optional wallpaper-derived accent colors.
  - Added opt-in GTK/Qt palette and Hyprland border synchronization that preserves user configuration, plus a documented manual persistence and multi-monitor smoke procedure (`docs/APPEARANCE_SMOKE_TEST.md`).
- **Unified Wallpaper Library**:
  - Rooted wallpaper browsing in `~/Pictures/Wallpaper`; static images, video loops, and animated GIF/APNG items appear in one gallery with Static or Live tags.
- **Windows Layered-Window Rendering Route**:
  - Added managed-prefix detection for Wine's layered-window-capable Wayland driver and prefer `wayland,x11` when the Wayland socket, Wine 11.11+, and matching drivers are available. Explicit prefix driver settings remain respected; fast-path schema is now 4.
  - Added a Win32 layered-alpha visual probe and Opera verification steps in `docs/WINDOWS_TRANSPARENCY.md`; the document records that desktop smoke testing is still required and that the VM path is unchanged.

### Changed
- Updated shared shell components to consume semantic appearance tokens and reorganized Settings around the appearance and system controls.
- Updated the installer to require confirmation that Garuda/Arch was fully updated and rebooted before package installation; it never performs an implicit whole-system upgrade, and the dry-run now shows the actual `pacman -S` operation.
- Made SDDM, Hermes, and Zen opt-in even with `--yes`; disabled bootloader/initramfs mutation; stopped changing user groups, audio units, notification daemons, and MIME defaults automatically; and require an interactive review before AUR package builds.
- Back up and restore existing Quickshell/Hyprland files, app links, SDDM configuration/theme/avatar, and binfmt paths. Uninstall applies manifests newest-to-oldest and preserves changed live files in `uninstall-preserved/` directories.
- Reject conflicting installer modes and leave unknown user files untouched when no backup manifest is available.
- Debian-family apt installs temporarily block package-triggered service starts when SDDM is explicitly selected, preserve an existing `policy-rc.d`, and restore the temporary guard afterward.
- Updated the README for the appearance system, Wine Wayland routing, wallpaper library, and explicit SDDM opt-in.

## [0.4.0] — 2026-12-07 (AI Companion, Sidr Store & Deterministic Windows `.exe` Hardening)

### Added
- **Living AI Companion, Visual Canvases & Hybrid AI Subsystem**:
  - Added Desktop Mochi Stage (`SidrCompanionStage`), Cursor Ask Bar (`Super + Ctrl + A`), 9-tab Companion Panel (`Super + Alt + A`), Game Mode AI Sidebar (`Super + Shift + G`), Screen Annotation Overlay (`Super + Ctrl + D`), `AgentCornerOverlay`, `RemindersOverlay`, `OnboardingWizard`, and 8 interactive Visual Canvases (`VisualResponseCard`).
  - Modularized AI providers & failover, SQLite FTS5 memory & Brain Sync, local Voice pipeline (PipeWire/Parakeet/Whisper/Vosk/Piper), AT-SPI + Zen grounded computer use, recoverable background agents, `systemd --user` routines, SSRF-hardened web research & document indexing, `SKILL.md` skills, `stdio`/HTTP+SSE MCP client, `bwrap` developer workspace, and Unix socket daemon.
- **Unified Sidr Store (`Super + Ctrl + S`), Web Apps & Tiered Windows `.exe` Engine (`services/sidr_store/`, `services/sidr_exe/`)**:
  - Built Liquid Glass Bento Store aggregating Native Linux (`pacman`/`paru`/`yay`, `flatpak`), Windows `.exe`/MSIX/Nano-VM (`hybrid-run`), and Web Apps (`sidr-webapp`).
  - Added Phase 1 Windows compatibility recipes (`recipes.py` for Microsoft Office, WebView2, Adobe Creative Cloud/Photoshop/Acrobat), MSIX VFS mapping + `VCLibs` runtime bridging + `.appinstaller` HTTP/HTTPS fetch (`msix_unpacker.py`), `7z` SFX archive extraction fallback, `hybrid-run --setup-runtimes` shared read-only `wine-base` pre-seeding, and static TrueType/corefonts mapping (`font_version = "6"`, `Arial`/`Liberation Sans`/`Noto Sans`).
  - Added Chromium/ANGLE/Electron 7z-SFX detection & auto-extraction (`services/sidr_exe/analyzer.py`, `manager.py`), automatic `--no-sandbox --test-type --disable-gpu` injection (eliminating unsupported-flag banners, white Speed Dial / `Ctrl+Tab` frames, and frozen Chromium installer spinners — verified live on `Opera Air 140.0.6074.79`), helper EXE exclusions (`_SKIP_INSTALLER_EXE_RE` ignoring `opera_crashreporter.exe`/`opera_autoupdate.exe`), schema-versioned fast-path (`FASTPATH_SCHEMA=3`, `DEFAULT_APP_ARGS`), JavaFX/Swing `wined3d` D3D bypass (`JAVA_TOOL_OPTIONS=-Dprism.order=sw -Dsun.java2d.d3d=false`), and interactive/GUI missing-runtime downloader (`services/sidr_exe/runtimes.py` for DXVK, VKD3D-Proton, Wine Mono via `curl` Happy Eyeballs).
- **Installer & Doctor Windows Compatibility Integration (`install.sh`, `scripts/doctor.sh`)**:
  - Added `7z`, `ttf-liberation`, DXVK, VKD3D-Proton, and `FASTPATH_SCHEMA=3` audits and auto-setup (`hybrid-run --install-runtimes` / `--refresh` / `--setup-runtimes`) across `install.sh` and `scripts/doctor.sh --fix`.

### Changed & Fixed
- **JavaFX, Swing, Chromium & Wine Font Reliability**:
  - Removed stale `inter.ttc` symlinks on refresh, added `~/.local/share/sidr/corefonts` (`Arial`/`Verdana`/`Times`/`Georgia`/`Trebuchet`) static TrueType registration (`font_version = "6"`), eliminating JavaFX `LogicalFont.getDefaultAAMode` `NullPointerException`s and Chromium serif fallbacks (`verified live on TLauncher 2.9382` & `Opera Air 140.0.6074.79`).
  - Fixed `_copy_d3d_dlls` `PermissionError` when writing DXVK/VKD3D DLLs into hardlink-cloned read-only `system32`/`syswow64` directories.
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
