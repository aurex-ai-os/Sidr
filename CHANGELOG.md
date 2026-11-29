# Changelog

All notable changes to **Sidr (`ai-native-shell`)** are documented in this file using the [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) specification.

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
