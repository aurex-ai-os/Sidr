# Sidr (`ai-native-shell`)

<p align="center">
  <strong>Local-first AI-native Wayland desktop shell built on Hyprland + Quickshell (Qt 6.12) + Python</strong>
</p>

<p align="center">
  <img alt="Hyprland" src="https://img.shields.io/badge/Compositor-Hyprland-58a6ff?style=flat-square&logo=linux&logoColor=white" />
  <img alt="Quickshell" src="https://img.shields.io/badge/Shell-Quickshell%20Qt6-a371f7?style=flat-square" />
  <img alt="Safety Broker" src="https://img.shields.io/badge/AI%20Safety-4--Tier%20%2B%20SHA--256%20Digest-3fb950?style=flat-square" />
  <img alt="Checks" src="https://img.shields.io/badge/Python%20Tests-37%20Passing-3fb950?style=flat-square" />
</p>

---

## Showcase

| Desktop Overview (`Dock` + `Dynamic Notch`) | Dynamic Notch Bento (`AI` + `Approval Card`) |
| :---: | :---: |
| ![Desktop Overview](assets/screenshots/01-desktop-overview.png) | ![Dynamic Notch Bento](assets/screenshots/02-dynamic-notch-bento.png) |

| Mission Control (`Super + Tab`) | Settings Hub (`Super + I`) |
| :---: | :---: |
| ![Mission Control](assets/screenshots/03-mission-control.png) | ![Settings Hub](assets/screenshots/04-settings-hub.png) |

---

## Engineering & Hardening Documentation

Start here to inspect verified capabilities, architecture boundaries, security invariants, benchmarks, and real limitations:

| Document | Purpose |
| :--- | :--- |
| [**`STATUS.md`**](STATUS.md) | Evidence-backed feature status distinguishing Implemented vs Unit/E2E-Tested vs Desktop-Verified vs Unverified |
| [**`docs/ARCHITECTURE.md`**](docs/ARCHITECTURE.md) | End-to-end Mermaid system diagram, login-to-execution lifecycle, and 10-component boundary matrix |
| [**`docs/AI_SECURITY.md`**](docs/AI_SECURITY.md) | Threat model, 4-tier `ActionTier` policy, SHA-256 `args_digest` verification, and adversarial test results |
| [**`docs/TESTING.md`**](docs/TESTING.md) | Exact test commands, 9 test categories, 3 critical E2E scenarios, and regression policy |
| [**`docs/PERFORMANCE.md`**](docs/PERFORMANCE.md) | Reproducible RSS memory, cold CLI latency, Scout backend, and IPC timings (`./scripts/bench.sh`) |
| [**`docs/INSTALLATION_TESTING.md`**](docs/INSTALLATION_TESTING.md) | Honest distro compatibility matrix (Garuda verified vs untested clean VMs) + `--dry-run` / `doctor.sh` logs |
| [**`docs/decisions/`**](docs/decisions/0001-ai-runtime.md) | Architecture Decision Records ([AI Runtime](docs/decisions/0001-ai-runtime.md), [Approval System](docs/decisions/0002-approval-system.md), [Search](docs/decisions/0003-search-architecture.md)) |
| [**`CONTRIBUTING.md`**](CONTRIBUTING.md) & [**`SECURITY.md`**](SECURITY.md) | 5-minute contributor setup, PR standards, troubleshooting, and vulnerability reporting |

---

## Core Capabilities

- **Wayland Chrome (`shell/`)**: Dynamic Notch (`Window`, `Clipboard`, `Vitals`, and `AI` tabs with Coucou Mochi), floating magnification Dock (with optional C++ `sidr-minimize` genie animation), Quick Settings, Snap Layouts, Window Switcher (`Alt + Tab`), Mission Control, and PAM-backed Lock Screen.
- **Custom SDDM Login Greeter (`integrations/sddm/sidr/`)**: Optional Qt 6 QML login manager theme (prompted during `./install.sh`, or installed standalone via `./install.sh --sddm-only`), where the Coucou Mochi avatar pops out with wave animations and greets the user by name on boot.
- **Sidr Scout (`Super + Space`)**: Hybrid instant app/FX/calculator/command launcher (`>`, `:`, `<`, `@`) backed by `spotlight-search.py` (`77 ms` `$HOME` file query benchmarked).
- **Screen Capture HUD (`Super + Shift + S` / `Print`)**: Frozen-region screenshot, annotation, OCR, and `wf-recorder` video capture with selectable System Audio + Microphone recording.
- **Zero-Idle AI Runtime (`services/sidr_ai`)**: On-demand Python CLI (`0 MiB` idle Python RAM) routing across OmniRoute, OpenAI, Anthropic, Gemini, Ollama, or deterministic Offline Diagnostics.
- **Cryptographic Human-in-the-Loop Safety (`SafetyBroker`)**: Blocks Tier 3 root/destructive operations unconditionally; queues Tier 2 edits with unified diffs, pre-edit snapshots, JSONL audit redaction, and SHA-256 `args_digest` verification so queued operations cannot mutate between diff preview and approval.

---

## Quick Start

### Check & Self-Heal Your Environment First
```bash
git clone https://github.com/aurex-ai-os/Sidr.git
cd Sidr
./scripts/doctor.sh          # read-only audit (or: sidr doctor)
./scripts/doctor.sh --fix    # auto-repair dirs, symlinks, .exe MIME, conflicts & deps
```

### Install Safely (Non-Destructive Dry Run First)
```bash
./install.sh --dry-run
./install.sh
```

Useful installer flags: `--deps-only`, `--config-only`, `--sddm-only`, `--no-deps`, `--with-sddm`, `--no-sddm`, `--with-wine`, `--no-wine`, `--with-hermes`, `--no-hermes`, `--with-zen`, `--no-zen`, `--dry-run`, `--yes` / `-y`, `--uninstall`. (`./install.sh` audits required tools `[Y/n]` separately from optional Windows `.exe` `wine` support `[y/N]` to keep the base footprint lean.)  
*(Note: Tested live on Garuda Linux; Arch/Fedora/Ubuntu/Debian/openSUSE/Void/NixOS branches have static syntax checks only — see [docs/INSTALLATION_TESTING.md](docs/INSTALLATION_TESTING.md).)*

### Launch or Reload Inside Hyprland
```bash
./scripts/dev-shell.sh --replace
```

---

## Default Keybindings

| Keybinding | Action |
| :--- | :--- |
| `Super + Space` / `Super` tap | Open **Sidr Scout** (`>`, `:`, `<`, `@` modes) |
| `Super + Tab` | Toggle **Mission Control** Workspace Overview |
| `Super + I` | Open standalone **Sidr Settings** app |
| `Super + ,` | Toggle **Quick Settings** popover |
| `Super + Shift + S` / `Print` | Open **Capture HUD** (Screenshot, OCR, Video + Audio) |
| `Super + L` | Lock screen (`WlSessionLock` + PAM) |
| `Alt + Tab` | Window Switcher (current workspace) |

---

## Low-Spec Tuning

Lower blur/effect overhead in `~/.config/ai-native-shell/config.json`:

```json
{
  "theme": {
    "glass_blur_radius": 0,
    "enable_animations": false
  }
}
```

---

## License

Copyright © 2026 `aurex-ai-os`. All rights reserved. See [`LICENSE`](LICENSE) for terms.
