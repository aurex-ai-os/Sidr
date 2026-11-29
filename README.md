<div align="center">

<img src="shell/assets/icons/sidr-settings.svg" width="84" height="84" alt="Sidr emblem" />

# Sidr (`ai-native-shell`)

**A bespoke Liquid Glass & Bento-grid Wayland desktop shell built on Quickshell + Hyprland.**

[![Wayland](https://img.shields.io/badge/Wayland-Hyprland%200.57+-89b4fa?style=for-the-badge&logo=wayland&logoColor=11111b)](https://hyprland.org/)
[![Quickshell](https://img.shields.io/badge/Quickshell-0.3.2%20(Qt6)-cba6f7?style=for-the-badge&logo=qt&logoColor=11111b)](https://quickshell.outfoxxed.me/)
[![Zero Idle Bloat](https://img.shields.io/badge/Idle%20CPU-~1.3%25%20·%200%20GPU%20Idle-a6e3a1?style=for-the-badge)](#highlights--architecture)
[![License](https://img.shields.io/badge/License-All%20Rights%20Reserved-f38ba8?style=for-the-badge)](LICENSE)

*Inspired by the structural polish of `end-4/dots-hyprland` and macOS Sequoia / Noctalia optics — engineered natively in QML without Electron or web-view overhead.*

</div>

---

## Visual Showcase

> Generated at native resolution via [`scripts/capture-showcase.sh`](scripts/capture-showcase.sh) (`grim` + Hyprland IPC).

<table>
  <tr>
    <td width="50%" align="center">
      <a href="assets/screenshots/01-desktop-overview.png">
        <img src="assets/screenshots/01-desktop-overview.png" alt="Desktop Overview" />
      </a>
      <br />
      <strong>Desktop Overview</strong> — Borderless clock, Brush Media card, Udaipur weather, synced scratchpad, CPU/RAM/GPU rings & smart-dodge Dock
    </td>
    <td width="50%" align="center">
      <a href="assets/screenshots/02-dynamic-notch-bento.png">
        <img src="assets/screenshots/02-dynamic-notch-bento.png" alt="Dynamic Notch Bento Hub" />
      </a>
      <br />
      <strong>Bento Dynamic Notch</strong> — Minimal tabular clock pill expanding into a `704x430` Noctalia-style hub with Wi-Fi, Bluetooth, Caffeine, Night Light, Calendar & Focus Pomodoro
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <a href="assets/screenshots/03-mission-control.png">
        <img src="assets/screenshots/03-mission-control.png" alt="Mission Control Super+Tab" />
      </a>
      <br />
      <strong>Mission Control (<code>Super + Tab</code>)</strong> — Zero-idle-GPU live <code>ScreencopyView</code> cards, drag-and-drop workspace assignment & one-click layout presets
    </td>
    <td width="50%" align="center">
      <a href="assets/screenshots/04-settings-hub.png">
        <img src="assets/screenshots/04-settings-hub.png" alt="Sidr Settings Standalone App" />
      </a>
      <br />
      <strong>Sidr Settings (<code>Super + I</code>)</strong> — Standalone 9-tab <code>FloatingWindow</code> with live JSON sync, folder pickers, video wallpaper thumbnails & Open-Meteo city geocoding
    </td>
  </tr>
</table>

To capture the native PAM lock screen (`05-lockscreen.png`, skipped by default so scripts never lock your terminal unexpectedly), run:

```bash
./scripts/capture-showcase.sh --include-lock
```

---

## Highlights & Architecture

- **Noctalia-Style Bento Dynamic Notch (`shell/modules/panel/DynamicNotch.qml`)**: Clean tabular `Inter` collapsed pill showing clock + active Focus countdown badge, expanding into a vertical icon rail (`Home`, `Calendar`, `Focus`, `Scratchpad`) with live system toggles (`Wi-Fi`, `Bluetooth`, `Caffeine` `systemd-inhibit`, native GLSL/hyprsunset `4200K` `Night Light`, `DND`, and `Lock`).
- **Smart-Dodge Dock & Same-Workspace Switcher (`shell/modules/dock/Dock.qml`, `shell/modules/switcher/WindowSwitcher.qml`)**: Smooth hover-magnifying frosted dock with right-click management, live `MPRIS` music island pill, and a scoped `Alt + Tab` switcher cycling only open windows on the active workspace.
- **Modular Desktop Widget Stack (`shell/modules/widgets/`)**: Frosted cards (`BrushMediaWidget` with bundled `Caveat` brush script and particle notes, `WeatherWidget`, `ScratchpadWidget` with click-away wallpaper blur defocus, and `RingsWidget`) pausing telemetry timers automatically whenever covered by active windows (`~1.3%` idle CPU).
- **Mission Control (`Super + Tab` · `shell/modules/overview/MissionControl.qml`)**: Full-screen `WlrLayer.Overlay` wrapped in `Loader { active: open }` so live `ScreencopyView` dmabuf/GBM allocations exist **only** while visible (`0 MB / 0%` GPU idle), with keyboard navigation, Space-strip drag-and-drop, and `Centered Float` / `Split View` / `Cascade` presets.
- **Native Lock Screen (`Super + L` · `shell/modules/lockscreen/LockScreen.qml`)**: Multi-monitor-safe `WlSessionLock` + real Linux PAM authentication (`Quickshell.Services.Pam`) with masked password entry, horizontal error shake, live MPRIS card, and 2-click Sleep / Restart / Shut Down controls.
- **Frozen-Screen HD Capture HUD (`Super + Shift + S` / `Print` · `shell/modules/capture/CapturePanel.qml`)**: Freezes the compositor frame (`grim -l 0`) *before* taking overlay focus so auto-hiding docks, popovers, tooltips, and menus stay frozen while selecting, cropping lossless 24-bit `PNG24` screenshots (`screenshot.sh`), `tesseract` OCR (`ocr.sh`), or Google Lens lookups (`lens.sh`).
- **Standalone Sidr Settings App (`Super + I` · `shell/settings-app.qml`)**: Listed first in App Launcher for related searches (`sidr`, `settings`, `wallpaper`, `theme`, etc.), synced atomically with `.bak`-backed `~/.config/ai-native-shell/config.json` and `services/src/ai_shell/config.py`.
- **Window Snapping & Traffic-Light Optics (`shell/modules/snap/SnapOverlay.qml`, `shell/modules/window-controls/TrafficLightsOverlay.qml`)**: Same-workspace Snap Assist, drag-to-edge zone previews, `hyprbars` integration with automatic `+compact-bar` fallback when client XDG `min_height` exceeds tight quarter zones, and inline maximized bar traffic lights.

---

## Installation

### Quick Start (Recommended)

```bash
git clone https://github.com/<your-handle>/ai-native-shell.git ~/projects/ai-native-shell
cd ~/projects/ai-native-shell
./install.sh
```

`install.sh` is modeled after `end-4/dots-hyprland` safety conventions:
- **Never run as root**: aborts if invoked with `EUID == 0`, acquiring `sudo` solely during package installation.
- **Cross-distro repo resolution**: Arch/Garuda/CachyOS (`pacman` + `paru`/`yay`), Fedora (`copr errornointernet/quickshell`), Ubuntu (`ppa:avengemedia/danklinux`), Debian/openSUSE (OBS `home:AvengeMedia:danklinux`), Void (`xbps-install`), and NixOS instructions.
- **Atomic timestamped backups & clean uninstall**: writes manifests under `~/.local/state/ai-native-shell/backups/<YYYYMMDD-HHMMSS>/` and uses non-destructive drop-in config integration.

### Installer Options & Health Check

```bash
./install.sh --dry-run          # Preview every command and package without changes
./install.sh --deps-only --yes  # Install system dependencies & user services only
./install.sh --config-only      # Deploy symlinks, Hyprland drop-ins & XDG desktop files
./install.sh --uninstall        # Restore latest backup manifest and unlink files
./scripts/doctor.sh             # Audit compositor, Quickshell, QML modules, portals & fonts
./scripts/dev-shell.sh --replace
```

---

## Keybindings Reference

Verified against [`integrations/hyprland/keybinds.lua`](integrations/hyprland/keybinds.lua):

| Binding | Action |
| :--- | :--- |
| `Super` (tap) / `Super + Space` | Toggle Unified App Launcher (`>` Shell, `:` Clip, `<` Keybinds, `@` AI) |
| `Super + Tab` | Toggle **Mission Control** (`ScreencopyView` Workspace Overview) |
| `Alt + Tab` / `Alt + Shift + Tab` | Cycle open windows on the **same workspace** |
| `Super + I` | Launch / focus standalone **Sidr Settings** app |
| `Super + ,` | Toggle **Quick Settings** control popover |
| `Super + N` | Toggle **Notification Center** drawer |
| `Super + L` / `Super + Alt + L` | Lock screen (`WlSessionLock` + PAM, `hyprlock` fallback) |
| `Super + Shift + S` / `Print` | Open Frozen-Screen **Capture, OCR & Lens HUD** |
| `Super + Shift + T` / `Super + Shift + A` | Open HUD directly in **Grab Text (OCR)** / **Google Lens** mode |
| `Shift + Print` / `Ctrl + Print` | Instant active-window / full-screen lossless PNG screenshot |
| `Super + Shift + V` / `Super + Ctrl + V` | Start 5s countdown region / full-screen `wf-recorder` video |
| `Super + D` | Toggle Maximize (auto-merges TopPanel & yields window titlebars) |
| `Super + M` / `Super + Ctrl + M` | Minimize active window to Dock / Restore last minimized window |
| `Super + V` / `Super + /` / `Super + A` | Open Clipboard History / Keybinds Cheat-Sheet / AI Command Center |

---

## Configuration & Potato-PC / Low-Spec Tuning

All visual, bar, dock, wallpaper, and performance preferences live in `~/.config/ai-native-shell/config.json` (editable live via `Sidr Settings` `Super + I`):

- **Low-Spec / Battery Tuning**:
  - Enable **`Reduced Motion`** (`"reduced_motion": true`) to collapse QML animations and ambient `MultiEffect` drop shadows to `0ms`.
  - Lower **`Blur Size`** (`"blur_size"`) or **`Glass Opacity`** (`"glass_opacity"`) in `Settings -> Themes`.
  - Use **`Static Wallpaper`** mode (`"wallpaper_mode": "static"`) or toggle off `Widget Rings` when unneeded (`mpvpaper` live wallpapers already auto-pause under fullscreen/maximized windows via `-p -a MAX`).
- **Docs**: [`docs/architecture.md`](docs/architecture.md) · [`docs/threat-model.md`](docs/threat-model.md) · [`STATUS.md`](STATUS.md) · [`CHANGELOG.md`](CHANGELOG.md)

---

## Roadmap

- **Phase 3.5 — Complete (`3.5A`–`3.5D`)**: Bento Dynamic Notch, Smart Widgets & Live Video Wallpapers, Native `WlSessionLock` + PAM Lock Screen, Frozen HD Capture HUD, Standalone `Sidr Settings` App, and `Super + Tab` Mission Control Overview. *(Omarchy Workflows moved to Optional Future Scrapbook.)*
- **Milestone 3.5F (Next)**: Traffic-Light Window Controls & Settings Sync final polish pass.
- **Phase 5**: Zero-Idle-RAM (`<= 1 GB`) Native Windows `.exe` Compatibility Layer (`hybrid-run` + `binfmt_misc` + on-demand prefix).
- **Phase 6**: Local-First Pydantic AI V2 Agent Runtime with 4-tier permission gating ([`docs/threat-model.md`](docs/threat-model.md)).

---

## License Notice

**Copyright (c) 2026 Sidr / ai-native-shell Authors. All Rights Reserved.**

Licensed strictly for **unmodified personal, non-commercial desktop use**. Copying, mirroring, commercial use, resale, paid bundling, or redistributing modified forks or design assets (`SVGs`, themes, shaders, screenshots) is strictly prohibited under [`LICENSE`](LICENSE).
