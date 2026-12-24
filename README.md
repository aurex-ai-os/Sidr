<div align="center">

  <img src="assets/sidr-banner.png" alt="Sidr Design: a liquid-glass desktop shell" width="100%" />

  <h1>Sidr Design</h1>

  <p><strong>A liquid-glass Wayland desktop shell: a bar, panels, widgets, and tools designed to move as one.</strong></p>

  <p>
    <a href="https://github.com/k4ditano/pleamar"><img src="https://img.shields.io/badge/pleamar-required-9ed6bd?style=for-the-badge" alt="pleamar" /></a>
    <a href="https://hyprland.org"><img src="https://img.shields.io/badge/Hyprland-33CCFF?style=for-the-badge&logo=hyprland&logoColor=white" alt="Hyprland" /></a>
    <a href="https://github.com/niri-wm/niri"><img src="https://img.shields.io/badge/niri-5A6BFF?style=for-the-badge" alt="niri" /></a>
    <img src="https://img.shields.io/badge/Umbriel-6E5A8C?style=for-the-badge" alt="Umbriel" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-All_Rights_Reserved-e05d44?style=for-the-badge" alt="All Rights Reserved" /></a>
  </p>

</div>

---

**Sidr Design** is a liquid-glass desktop shell for Wayland, built on [pleamar](https://github.com/k4ditano/pleamar). Panels grow smoothly out of the bar and fold back into it, with consistent themes, animations, and desktop controls.

It runs on **Hyprland**, **niri**, **Umbriel**, and **pleamar-wm**.

> [!WARNING]
> Sidr Design is in active development, so features and layouts may evolve between updates. See [LICENSE](LICENSE) for full licensing and third-party notices.

## 🎬 Demo

<p align="center">
  <a href="assets/sidr-demo.mp4">
    <img src="assets/sidr-banner.png" alt="Watch the Sidr Design demo video" width="100%" />
  </a>
  <br />
  <a href="https://github.com/aurex-ai-os/Sidr/raw/main/assets/sidr-demo.mp4"><strong>▶ Watch / Download Sidr Design Demo (720p MP4, ~22 MB)</strong></a>
</p>

## 🚀 Install

```sh
./install.sh
```

**Install on another device:**

```sh
curl -fsSL https://raw.githubusercontent.com/aurex-ai-os/Sidr/main/install.sh | sh
```

Run it again to update. To try Sidr Design without changing your existing setup, add `--test` (`./install.sh --test`). More details in **[docs/INSTALL.md](docs/INSTALL.md)**.

> **Upstream telemetry disabled:** Sidr Design disables the upstream release download counter ping by default. Nothing is sent externally unless explicitly re-enabled.

## ⌨️ Keys

| Keys | Opens |
| --- | --- |
| `SUPER + Space` (or bare `SUPER` tap, configurable) | Launcher |
| `SUPER + I` | Settings |
| `SUPER + SHIFT + D` | Dashboard |
| `SUPER + D` | myPad |
| `SUPER + B` | Wallpaper picker (static & 4K live) |
| `SUPER + C` | Control Center |
| `SUPER + E` | Files |
| `SUPER + SHIFT + S` | Capture Bar (Shot / Record / Text / Lens) |
| `SUPER + L` | Lock screen |
| `Alt + Tab` | Window switcher |

## ✨ What's inside

* **Bar** in multiple layouts: Island, Frame, Notches, plus app **Dock** with open/pinned separator
* **Launcher** for apps, files, emoji, clipboard, math, and web searches
* **Control Center**, **Dashboard**, **notifications**, and **media player** with lyrics
* **Capture Bar** for screenshots, recording, OCR text extraction, and Lens lookup
* **Window Modes**: live toggle between **Tiling** and **Floating** (with title bars & traffic lights)
* **Keybind Studio**: beginner-friendly GUI shortcut creator + bare `Super` tap actions
* **Trackpad Gestures**: 3-finger overview/workspace/show-desktop and 4-finger fullscreen/minimize
* **myPad**: notes, drawing, terminal, AI chat, and desktop widgets
* **Wallpapers**: static & hardware-decoded 4K live wallpapers (`mpvpaper`) with smooth transitions
* **Security & Lock**: custom lock screen, SDDM theme, in-shell GUI **Change password** & **Add fingerprint** panels, and safe multi-backend `fprintd` / `open-fprintd` support
* **Themes** (Glass, Obsidian, Doodle, Cassette, UwU, Cyber, [make your own](themes/README.md)) and **add-ons** ([guide](addons/README.md))

## 🆘 Something not working?

```sh
./bin/sidr-report
```

It writes a plain-text report with personal details blanked out. Open an issue at [aurex-ai-os/Sidr](https://github.com/aurex-ai-os/Sidr/issues/new/choose) and attach the report.

## 📄 License

**Sidr Design** additions, modifications, UI designs, scripts, branding, documentation, and visual assets are **Copyright (c) 2026 Sidr Design (aurex-ai-os) — All Rights Reserved**. Forking, mirroring, redistribution, sublicensing, or derivative works of Sidr Design additions or the combined package are prohibited without prior written permission. See **[LICENSE](LICENSE)** for full terms.

Portions of the underlying shell foundation originate from upstream MIT-licensed software (`Copyright (c) 2026 natepayn3`), preserved verbatim in [LICENSE](LICENSE). `pleamar` is BSD-3-Clause and is not part of this repository.

## ⭐ Star History

<a href="https://www.star-history.com/?repos=aurex-ai-os%2FSidr&type=date&legend=top-left">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=aurex-ai-os/Sidr&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=aurex-ai-os/Sidr&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=aurex-ai-os/Sidr&type=date&legend=top-left" />
 </picture>
</a>
