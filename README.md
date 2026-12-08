# Sidr (`ai-native-shell`)

<p align="center">
  <strong>Local-first AI-native Wayland desktop shell built on Hyprland + Quickshell (Qt 6.12) + Python</strong>
</p>

<p align="center">
  <img alt="Hyprland" src="https://img.shields.io/badge/Compositor-Hyprland-58a6ff?style=flat-square&logo=linux&logoColor=white" />
  <img alt="Quickshell" src="https://img.shields.io/badge/Shell-Quickshell%20Qt6-a371f7?style=flat-square" />
  <img alt="Safety Broker" src="https://img.shields.io/badge/AI%20Safety-4--Tier%20%2B%20HMAC%20Digest-3fb950?style=flat-square" />
  <img alt="Checks" src="https://img.shields.io/badge/Python%20Tests-197%20Passing-3fb950?style=flat-square" />
  <img alt="Ruff" src="https://img.shields.io/badge/Ruff-Clean-3fb950?style=flat-square" />
</p>

---

## What's New & Recent Updates

- **Living AI Companion & Game Mode Sidebar (`shell/modules/companion/`)**:
  - **Desktop Mochi Stage (`SidrCompanionStage`)**: Transparent click-through stage with drag/pin, gentle wander, and a toggleable **420px Game Mode AI Sidebar** (`Super + Shift + G`).
  - **Cursor Ask Bar (`Super + Ctrl + A`)**: Floating frosted-glass quick prompt bar with Lite mode, local Voice toggle, and Mochi state feedback.
  - **9-Tab Companion Control Panel (`Super + Alt + A`)**: Dedicated panel managing AI threads, providers, memory/brain sync, voice, routines, developer tools, MCP, skills, and safety settings.
  - **Non-Intrusive Overlays & Onboarding**: Bottom-right Computer Use execution HUD with instant **Emergency Stop** (`AgentCornerOverlay`), top-right commitment/focus Reminders with working **15-minute Snooze** & Dismiss (`RemindersOverlay`), **Click-Through Screen Annotation Overlay** (`ScreenAnnotationOverlay`, `Super + Ctrl + D` Pen/Lasso OCR), and a 4-step **`OnboardingWizard`**.
- **Interactive Visual Intelligence Canvases (`shell/modules/visual/`, `services/sidr_ai/visual/`)**:
  - Rich expandable response cards (`VisualResponseCard`) inside the Dynamic Island supporting interactive **3D Scenes**, **Layered DAG Flowcharts**, **2D Geometry**, **Equirectangular Maps**, **LaTeX Math Primitives**, **Radial Mindmaps**, **2D SMILES Molecules**, **Interactive Quizzes**, beat-paced explanations, and one-click Markdown/SVG export.
- **Hybrid AI Runtime, Brain Sync & Optional Unix Daemon (`services/sidr_ai/`)**:
  - Unified failover router across **OmniRoute, OpenAI-compatible, Anthropic, Gemini, Ollama, `llama.cpp`, and Offline Diagnostics** with extended thinking / reasoning-effort mapping, `sidr feedback` memory tuning, Brain Sync (`sidr memory sync`), optional low-latency Unix socket daemon (`sidr daemon start|stop|status`), and secure `0600` stdin/JSON secrets management (`sidr secrets`).
- **Voice, Grounded Computer Use & Autonomous Workflows**:
  - Local-first Voice pipeline (PipeWire capture, CPU VAD + barge-in, **Parakeet / Whisper / Vosk STT**, **Piper TTS**, spatial SFX feedback), **AT-SPI accessibility-tree grounding** + **Zen Browser tab awareness** + verified input control, recoverable **12-state background agents** (`Manager`, `Researcher`, `Coder`, `Organizer`), scheduled **`systemd --user` routines/commitments/focus mode**, **SSRF-safe Web Research & SQLite FTS5 Document Indexing**, **Declarative `SKILL.md` packs**, **Hardened `stdio` & HTTP/SSE MCP client**, and **Scoped Developer Workspace (`sidr dev`)** with `bwrap`-sandboxed test runs and diff reviews.
- **Unified Bento Sidr Store (`Super + Ctrl + S`), Web Apps & Tiered Windows `.exe` Engine**:
  - Liquid Glass Bento App Store (`StoreWindow`, `StoreAppCard`, `StoreDetailDrawer`) searching and installing **Native Linux (`pacman`/`paru`/`yay`, `flatpak`)**, **Windows `.exe`/MSIX/Nano-VM (`hybrid-run`)**, and **Desktop Web Apps (`sidr-webapp`)** in one place.
  - Multi-tier Windows compatibility (`services/sidr_exe/`): **Tier-1 shell fast-path** (`FASTPATH_SCHEMA=4`) with CoW cloning, static TrueType/corefonts (`Arial`/`Liberation Sans`/`Noto Sans`, preventing JavaFX `LogicalFont` NPEs & serif fallbacks), automatic JavaFX/Swing `wined3d` D3D bypass (`-Dprism.order=sw -Dsun.java2d.d3d=false`), Chromium/Electron 7z-SFX auto-extraction + `--no-sandbox --test-type --disable-gpu` flags, native Wine Wayland routing for supported layered windows, interactive/GUI missing-runtime downloader (`DXVK`, `VKD3D-Proton`, `Wine Mono` in `~/.local/share/sidr/`), MS/Adobe recipes, and non-destructive auto-heal; **Tier-1.5 Zero-VM MSIX unpacker**; and **Tier-2 Hot-Snapshot Seamless Nano-VM**.
- **Boot Experience & Shell Stability Fixes**:
  - Silent Plymouth `#070B14` boot splash + GPU-accelerated cursive `BootSplash` reveal (`0 MB` after unload) + custom **SDDM Qt6 Greeter** (`integrations/sddm/sidr/`).
  - Fixed **empty notification action buttons** (`NotificationActionButtons.qml`) so unlabeled `"default"` actions (e.g., Kitty) render as `"Open"` and blank spacer actions are hidden cleanly.
  - Fixed Quickshell **`qrc:/qs-blackhole` path resolution** across Dock, Companion, Settings, and Lockscreen modules using `Tokens.shellDir` / `Tokens.repoRoot` (`Quickshell.shellDir`).
- **Global Appearance & Wallpaper Library**:
  - Added live light/dark/automatic themes, ten two-mode presets, custom accent colors, semantic shell tokens, saved/importable/exportable user themes, and optional wallpaper accent sync, GTK/Qt palette sync, and Hyprland border sync.
  - Settings wallpaper browsing uses `~/Pictures/Wallpaper` and presents static images, videos, and animated GIF/APNG together with Static or Live tags.
- **Windows Transparency on Wayland**:
  - Sidr-managed Wine prefixes prefer Wine's native Wayland driver when supported, with X11 fallback and explicit per-prefix choices preserved. See the diagnosis and Opera smoke procedure in [`docs/WINDOWS_TRANSPARENCY.md`](docs/WINDOWS_TRANSPARENCY.md); the VM launch path is not changed.

---

## Showcase

| Desktop Overview (`Dock` + `Dynamic Notch`) | Dynamic Notch Bento (`AI` + `Approval Card`) |
| :---: | :---: |
| ![Desktop Overview](assets/screenshots/01-desktop-overview.png) | ![Dynamic Notch Bento](assets/screenshots/02-dynamic-notch-bento.png) |

| Mission Control (`Super + Tab`) | Settings Hub (`Super + I`) |
| :---: | :---: |
| ![Mission Control](assets/screenshots/03-mission-control.png) | ![Settings Hub](assets/screenshots/04-settings-hub.png) |

---

## Feature Overview

### 1. Wayland Desktop Chrome & Productivity UI (`shell/`)
- **Global Appearance (`Settings → Appearance`, `shell/themes/`)**: Reactive Light/Dark/Automatic modes, ten paired semantic palettes, twelve accent swatches, custom HEX input, saved/importable/exportable themes, live updates across shell surfaces, and optional wallpaper/GTK/Qt/Hyprland integrations.
- **Wallpaper Library (`~/Pictures/Wallpaper`)**: One gallery for still images, video loops, and animated GIF/APNG wallpapers, with Static/Live tags and a single managed scan folder.
- **Dynamic Notch Bento & Island (`DynamicNotch`, `SidrIslandPopup`)**: Multi-tab control center (`Home`, `Calendar`, `Focus`, `Overview`, `AI`) with native GLSL Night Light, MPRIS media card, live system vitals, clipboard drawer, Bluetooth/audio quick controls, Caffeine inhibit, and AI thread responses.
- **Smart-Dodge Magnification Dock & Genie Minimize (`Dock.qml`, `integrations/hyprland/plugins/sidr-minimize/`)**: Optional native C++23 Hyprland GPU mesh genie animation minimizing/restoring windows toward exact Dock coordinates with `24x28` FBO warping.
- **Interactive Desktop Canvas & Modular Widgets (`shell/modules/desktop/`, `shell/modules/widgets/`)**: Finder-style `~/Desktop` grid/freeform canvas with rubber-band marquee selection, collapsible Stacks, 7 color tags, `Space` Quick Look, inline rename, MIME/XDG icons (`desktop_items.py`), foreground-locked *Open With* chooser, and relocatable/resizable desktop widgets (`Super + Shift + E` Liquid Glass edit mode, zero RAM when disabled).
- **Sidr Scout (`Super + Space`)**: Instant hybrid launcher supporting Applications, `> Shell`, `: Clipboard`, `< Keybinds`, `@ AI`, `/exe`, emoji picker (`Super + .`), FX currency conversion, and Quick Look previews (`spotlight-search.py`).
- **Screen Capture HUD (`Super + Shift + S` / `Print`)**: Frozen-screen (`grim -l 0`) region capture, annotations, Pen/Lasso OCR (`Super + Ctrl + D`, `Super + Shift + T`), Lens (`Super + Shift + A`), and `wf-recorder` video capture with System Audio + Microphone toggles.
- **Window Management, Lock Screen & Boot Pipeline**: Snap Layouts (`Super + Z`), active-workspace `Alt + Tab` Window Switcher, Mission Control (`Super + Tab`) drag-and-drop workspace overview, PAM-backed `WlSessionLock` Lock Screen (`Super + L`) with live video wallpaper cache & audio spectrum widgets, standalone Settings Hub (`Super + I`), optional Qt6 SDDM theme (`--sddm-only`), Plymouth splash, and cursive `BootSplash`.
- **Notifications (`shell/modules/notifications/`)**: App-grouped popups and Notification Center with PipeWire chime toggle, `"Open"` fallback for unlabeled `"default"` actions, and DND synchronization.

### 2. AI Runtime, Companion & Specialist Subsystems (`services/sidr_ai/`)
- **Multi-Provider Failover & Hybrid Daemon**: Supports OmniRoute, OpenAI-compatible, Anthropic, Gemini, Ollama, `llama.cpp`, and deterministic Offline Diagnostics with capability matching, thinking-effort control, exponential cooldown failover, zero-idle CLI (`0 MiB` RAM) or optional Unix-socket daemon (`sidr daemon`), and stdin-safe `0600` secret storage (`sidr secrets`).
- **Persistent SQLite Memory & Brain Sync (`memory/`)**: WAL + FTS5 porter index (`memory.db`) with BM25 + TF-IDF + recency/confidence/project-scope ranking, contradiction detection, turn feedback learning (`sidr feedback`), Markdown import/export, and cross-session sync (`sidr memory sync`).
- **Interactive Visual Canvases (`visual/`, `shell/modules/visual/`)**: Structured bounded schemas rendering 3D scenes, DAG flowcharts, 2D geometry, maps, math formulas, mindmaps, 2D molecules, and interactive quizzes, plus beat-synchronized visual explanations and XML-escaped SVG/Markdown exports.
- **Native Computer Use & Grounding (`computer_use/`)**: Wayland screen capture, secret-scrubbed Tesseract OCR, AT-SPI UI tree inspection, grounded coordinate verification, Zen Browser tab integration, click-through screen callouts (`sidr desktop annotate`), and instant `EmergencyStopLatch`.
- **Local-First Voice (`voice/`)**: PipeWire/PulseAudio capture, CPU VAD + barge-in (<100ms TTS interrupt), Parakeet/Whisper/Vosk local STT, Piper TTS, wake-word filtering, idle model unloading, and UI sound cues.
- **Background Agents & Routines (`runtime/`, `agents/`, `automation/`)**: 12-state SQLite `TaskManager` (`tasks.db`) with crash recovery and step-level retry, least-privilege scoped `Researcher`/`Coder`/`Organizer`/`Manager` agents, plus timezone/DST-aware `systemd --user` routines (`automation.db`), commitments tracker, focus mode, and battery/startup triggers.
- **Web Research & Document Intelligence (`research/`, `documents/`)**: Multi-query web search (`SearXNG`, `DuckDuckGo`, `Brave`), DNS/redirect-validated SSRF-safe HTML extraction with untrusted-content delimiters, conflict-aware `[n]` citations, and SHA-256 incremental FTS5 document indexing (`Markdown`, `HTML`, `Code`, `DOCX`, `XLSX`, `PPTX`, `PDF` + OCR fallback).
- **Skills, MCP & Developer Workspace (`skills/`, `mcp/`, `developer/`)**: Declarative `SKILL.md` validator/installer, JSON-RPC 2.0 `stdio` (scrubbed env) and SSRF-hardened `streamable-http`/`sse` MCP client (`mcp.<server>.<tool>`), plus scoped Git inspection, `bwrap`-sandboxed test execution, and automated diff code review (`sidr dev`).
- **Cryptographic Safety (`security/`, `SafetyBroker`)**: 4-tier `ActionTier` enforcement blocking destructive Tier 3 operations (`sudo`, `git push --force`, `git reset --hard`), queuing Tier 2 mutations with unified diffs, canonical symlink-safe `PathPolicy`, `0600` HMAC-SHA256 single-use approval tokens, outbound secret redaction, HMAC-chained `audit.jsonl`, and persistent `sidr stop` kill switch.

### 3. Universal App Ecosystem (`store`, `webapp`, `sidr_exe`)
- **Sidr Store (`Super + Ctrl + S`)**: Unified Bento store browsing and installing Native Linux packages (`pacman`/`paru`/`yay`, `flatpak`), Windows `.exe`/MSIX packages, and Web Apps from one UI (`sidr store`) with `Loader`-gated zero-idle memory usage.
- **Sidr Web Apps (`bin/sidr-webapp`, `bin/sidr-launch-webapp`)**: One-command site-to-desktop installation (`sidr webapp install whatsapp|figma.com|https://...`) with Chromium `--app=` / Zen & Firefox integration and `.desktop` generation.
- **Windows Apps Compatibility (`bin/hybrid-run`, `services/sidr_exe/`)**:
  - *Tier 1 (Shell Fast-Path)*: CoW Wine prefixes (`<= 1024 MB` quota + LRU pruning), static PE/Inno/NSIS/Launch4j/7z-SFX/Chromium analysis (`recipes.py` + `runtimes.py` interactive/GUI prompts for DXVK/VKD3D-Proton/Wine Mono), static TrueType/corefonts system fonts (`Arial`/`Liberation Sans`/`Noto Sans`), automatic JavaFX/Java2D `wined3d` & Chromium (`--no-sandbox --test-type --disable-gpu`) bypasses, supported Wine native Wayland layered-window routing, HiDPI/dark-theme registry sync, `.sidr-fastpath.env` schema-versioned (`FASTPATH_SCHEMA=4`, `DEFAULT_APP_ARGS`) Python bypass, `hybrid-run --setup-runtimes` / `--install-runtimes`, and non-destructive self-healing (`exe_heal.py`).
  - *Tier 1.5 (Zero-VM MSIX)*: Direct extraction, VFS path mapping, `VCLibs` runtime bridging, HTTP/HTTPS `.appinstaller` fetch, and Wine launch for `.msix`/`.appx`/`.msixbundle` packages.
  - *Tier 2 (Seamless Nano-VM)*: Auto-scaled KVM/QEMU + libvirt hot-snapshot Windows engine with `virtiofs` folder sharing, `xfreerdp3` RemoteApp streaming, and `virsh destroy` zero-idle RAM teardown.

---

## Documentation Index

| Document | Purpose |
| :--- | :--- |
| [**`STATUS.md`**](STATUS.md) | Evidence-backed feature status distinguishing Implemented vs Unit/E2E-Tested vs Desktop-Verified vs Unverified |
| [**`CHANGELOG.md`**](CHANGELOG.md) | Unreleased notes and versioned release history following Keep a Changelog |
| [**`docs/APPEARANCE_SMOKE_TEST.md`**](docs/APPEARANCE_SMOKE_TEST.md) | Appearance, saved themes, integrations, persistence, and multi-monitor manual verification |
| [**`docs/ARCHITECTURE.md`**](docs/ARCHITECTURE.md) | End-to-end Mermaid system diagram, login-to-execution lifecycle, and component boundary matrix |
| [**`docs/AI_SECURITY.md`**](docs/AI_SECURITY.md) | Threat model, 4-tier `ActionTier` policy, HMAC `args_digest` verification, sandboxing, and adversarial tests |
| [**`docs/PROVIDERS.md`**](docs/PROVIDERS.md) | Multi-provider routing, capability inference, thinking effort, and cooldown failover |
| [**`docs/MEMORY.md`**](docs/MEMORY.md) | SQLite WAL + FTS5 persistent memory, BM25/TF-IDF ranking, brain sync, and token-budget compaction |
| [**`docs/COMPUTER_USE.md`**](docs/COMPUTER_USE.md) | Ephemeral capture, OCR redaction, AT-SPI grounding, input verification, and Emergency Stop |
| [**`docs/VOICE.md`**](docs/VOICE.md) | PipeWire audio capture, VAD barge-in, local Parakeet/Whisper/Vosk STT, and Piper TTS |
| [**`docs/MCP_AND_SKILLS.md`**](docs/MCP_AND_SKILLS.md) | Declarative `SKILL.md` format, conflict checks, and hardened MCP transports |
| [**`docs/TOOLS.md`**](docs/TOOLS.md) | Centralized `ToolRegistry` schemas, path policies, and developer tools |
| [**`docs/PRIVACY.md`**](docs/PRIVACY.md) | Local-only guarantees, redaction, ephemeral media, and SSRF protections |
| [**`docs/TESTING.md`**](docs/TESTING.md) | Exact `pytest`, `ruff`, `mypy`, `qmllint`, and E2E verification commands |
| [**`docs/PERFORMANCE.md`**](docs/PERFORMANCE.md) | Reproducible RSS memory, cold CLI latency, Scout backend, and IPC timings (`./scripts/bench.sh`) |
| [**`docs/INSTALLATION_TESTING.md`**](docs/INSTALLATION_TESTING.md) | Distro compatibility matrix (Garuda verified vs untested clean VMs) + `--dry-run` / `doctor.sh` logs |
| [**`docs/WINDOWS_TRANSPARENCY.md`**](docs/WINDOWS_TRANSPARENCY.md) | Wine Wayland layered-window routing, diagnosis, Win32 visual probe, and Opera smoke checks |
| [**`docs/decisions/`**](docs/decisions/0001-ai-runtime.md) | Architecture Decision Records ([AI Runtime](docs/decisions/0001-ai-runtime.md), [Approval System](docs/decisions/0002-approval-system.md), [Search](docs/decisions/0003-search-architecture.md)) |
| [**`CONTRIBUTING.md`**](CONTRIBUTING.md) & [**`SECURITY.md`**](SECURITY.md) | Contributor setup, PR standards, troubleshooting, and vulnerability reporting |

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

On Garuda or Arch, complete the distribution's full system update and reboot before installing dependencies. The installer will ask you to confirm this before any `pacman` package installation; for unattended runs, pass `--arch-system-updated` only after doing so. Sidr does not perform a whole-system upgrade for you.

Useful installer flags: `--deps-only`, `--config-only`, `--sddm-only`, `--no-deps`, `--with-sddm`, `--no-sddm`, `--with-wine`, `--no-wine`, `--with-hermes`, `--no-hermes`, `--with-zen`, `--no-zen`, `--arch-system-updated`, `--dry-run`, `--yes` / `-y`, `--uninstall`. SDDM, Hermes, and Zen are opt-in, including with `--yes`; use `--with-sddm` or `--sddm-only` for SDDM. The former `--silent-boot` option is disabled because bootloader and initramfs changes need a separate recovery-safe workflow. `./install.sh` audits required tools `[Y/n]` separately from optional Windows `.exe` support `[y/N]` and automatically runs `hybrid-run --refresh` or `--setup-runtimes` when Wine is enabled.
*(Note: Tested live on Garuda Linux; Arch/Fedora/Ubuntu/Debian/openSUSE/Void/NixOS branches have static syntax checks only — see [docs/INSTALLATION_TESTING.md](docs/INSTALLATION_TESTING.md).)*

### Launch or Reload Inside Hyprland
```bash
./scripts/dev-shell.sh --replace
```

---

## Essential CLI Commands (`sidr`)

| Command Group | Examples | Purpose |
| :--- | :--- | :--- |
| **Ask & Threads** | `sidr ask "..."` · `sidr convo list\|new\|get` · `sidr feedback` | On-demand JSONL AI turn, saved threads, response tuning |
| **Daemon & Providers** | `sidr daemon start\|stop\|status` · `sidr providers` · `sidr secrets` | Optional Unix daemon, health/cooldowns, `0600` stdin secrets |
| **Safety & Approvals** | `sidr approve` · `sidr stop [--clear]` · `sidr doctor` | Tier 1/2 approvals, global Emergency Stop, health audit |
| **Memory, Docs & Research** | `sidr memory list\|search\|sync` · `sidr docs index\|search` · `sidr research query\|fetch` | Persistent FTS5 memory, local document index, SSRF-safe web search |
| **Agents, Skills & MCP** | `sidr tasks list\|run\|recover` · `sidr routines` · `sidr skills` · `sidr mcp` | Background agents, `systemd` schedules, `SKILL.md` & MCP servers |
| **Desktop, Voice & Dev** | `sidr desktop status\|capture\|ocr\|annotate` · `sidr voice ptt\|say` · `sidr dev status\|test\|review\|commit` | Grounded computer use, voice pipeline, sandboxed repo workflows |
| **Store, Web Apps & `.exe`** | `sidr store search\|install` · `sidr webapp install <url>` · `hybrid-run <app.exe>` | Unified app installs, Web Apps, Tier-1/1.5/2 Windows runner |

---

## Default Keybindings

| Keybinding | Action |
| :--- | :--- |
| `Super + Space` / `Super` tap | Open **Sidr Scout** (`>`, `:`, `<`, `@` modes) |
| `Super + A` | Toggle **AI Command Center** (Dynamic Notch) |
| `Super + Ctrl + A` | Toggle **Sidr Cursor Ask Bar** |
| `Super + Alt + A` | Toggle **9-Tab Companion Control Panel** |
| `Super + Shift + G` | Toggle **420px Game Mode AI Sidebar** |
| `Super + Ctrl + D` | **Pen / Lasso Screen OCR** & Screen Annotation capture |
| `Super + Ctrl + S` | Open **Sidr Store** (Linux + `.exe` + Web Apps) |
| `Super + Shift + E` | Toggle **Desktop Widget Edit Mode** |
| `Super + Tab` | Toggle **Mission Control** Workspace Overview |
| `Super + I` | Open standalone **Sidr Settings** app |
| `Super + ,` | Toggle **Quick Settings** popover |
| `Super + N` | Toggle **Notification Center** |
| `Super + V` / `Super + .` | **Clipboard History** / **Emoji Picker** |
| `Super + Shift + S` / `Print` | Open **Capture HUD** (Screenshot, OCR, Lens, Video + Audio) |
| `Super + Z` | Open **Snap Layouts** (Windows 11 style) |
| `Super + M` / `Super + Ctrl + M` | Minimize active window (Genie mesh) / Restore last minimized |
| `Super + L` | Lock screen (`WlSessionLock` + PAM) |
| `Alt + Tab` | Window Switcher (current workspace) |
| `Super + Shift + R` | Reload Hyprland & Quickshell |

---

## Low-Spec Tuning

Lower blur/effect overhead in `~/.config/ai-native-shell/config.json`:

```json
{
  "theme": {
    "reduced_motion": true,
    "potato_mode": true,
    "blur_size": 1
  }
}
```

---

## License

Copyright © 2026 `aurex-ai-os`. All rights reserved. See [`LICENSE`](LICENSE) for terms.
