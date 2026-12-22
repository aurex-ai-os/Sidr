<div align="center">

  <img src="assets/banner.jpeg" alt="Sidr: a glass-themed desktop shell" width="100%" />

  <p><strong>A liquid-glass desktop shell: a bar, and panels that flow out of it.</strong></p>

  <p>
    <a href="https://github.com/k4ditano/pleamar"><img src="https://img.shields.io/badge/pleamar-required-9ed6bd?style=for-the-badge" alt="pleamar" /></a>
    <a href="https://hyprland.org"><img src="https://img.shields.io/badge/Hyprland-33CCFF?style=for-the-badge&logo=hyprland&logoColor=white" alt="Hyprland" /></a>
    <a href="https://github.com/niri-wm/niri"><img src="https://img.shields.io/badge/niri-5A6BFF?style=for-the-badge" alt="niri" /></a>
    <img src="https://img.shields.io/badge/Umbriel-6E5A8C?style=for-the-badge" alt="Umbriel" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow.svg?style=for-the-badge" alt="MIT License" /></a>
  </p>

</div>

https://github.com/user-attachments/assets/dd7cda7a-2225-4b31-ad20-5b7cb26bac26

---

**Sidr** is a liquid-glass desktop shell for Wayland, built on [pleamar](https://github.com/k4ditano/pleamar) and forked from MIT-licensed [natepayn3/Vitreus](https://github.com/natepayn3/Vitreus). Panels grow out of the bar and fold back into it.

It runs on **Hyprland**, **niri**, **Umbriel** and **pleamar-wm**.

> [!WARNING]
> Sidr is in active development, so things can change or break between updates. Built on [pleamar](https://github.com/k4ditano/pleamar) and forked from [natepayn3/Vitreus](https://github.com/natepayn3/Vitreus) (MIT). It was built with AI tools.

## 🚀 Install

```sh
./install.sh
```

**Install on other devices:**

```sh
curl -fsSL https://raw.githubusercontent.com/aurex-ai-os/Sidr/main/install.sh | sh
```

Run it again to update. To try Sidr without changing your setup, add `--test` (`./install.sh --test`). More in **[docs/INSTALL.md](docs/INSTALL.md)**.

> **Upstream telemetry disabled:** this Sidr fork disables the upstream `natepayn3/Vitreus` GitHub release download counter ping by default. Nothing is sent to upstream release counters unless explicitly re-enabled.

## ⌨️ Keys

| Keys | Opens |
| --- | --- |
| `SUPER + Space` | Launcher |
| `SUPER + SHIFT + Space` | Settings |
| `SUPER + SHIFT + D` | Dashboard |
| `SUPER + D` | myPad |
| `SUPER + B` | Wallpaper picker |
| `SUPER + C` | Control Center |
| `SUPER + E` | Files |
| `SUPER + A` | Snap (screenshot) |
| `SUPER + L` | Lock |

## ✨ What's inside

* **Bar** in three layouts: Island, Frame or Notches
* **Launcher** for apps, files, emoji, clipboard, sums and web searches
* **Control Center**, **Dashboard**, **notifications** and a **player** with lyrics
* **myPad**: notes, drawing, a terminal, an AI chat and more
* **Wallpaper picker**, an **audio visualiser** and desktop widgets
* Its own apps: **Snap**, **Files** and **View**
* **Lock screen**, login screen and password dialog
* **Themes** (Settings > Theme, [make your own](themes/README.md)) and **add-ons** ([guide](addons/README.md))

## 🆘 Something not working?

```sh
./bin/vitreus-report
```

It writes a plain-text report with personal details blanked out. Open an issue at [aurex-ai-os/Sidr](https://github.com/aurex-ai-os/Sidr/issues/new/choose) and attach the report.

## 📄 License

[MIT](LICENSE) (original shell `Copyright (c) 2026 natepayn3`, upstream [natepayn3/Vitreus](https://github.com/natepayn3/Vitreus)). pleamar is BSD-3-Clause and not part of this repository.

## ⭐ Star History


<a href="https://www.star-history.com/?repos=aurex-ai-os%2FSidr&type=date&legend=top-left">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=aurex-ai-os/Sidr&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=aurex-ai-os/Sidr&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=aurex-ai-os/Sidr&type=date&legend=top-left" />
 </picture>
</a>
