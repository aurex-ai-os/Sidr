# Sidr (`ai-native-shell`) — Evidence-Backed Project Status

> This document separates **Implemented**, **Unit-Tested**, **Integration-Tested**, **Desktop-Verified**, and **Unverified** capabilities so developers can judge readiness accurately. No fictional or unexecuted test results are included.

## 1. Verification Environment & Toolchain

- **Reference OS**: Garuda Linux (`Linux 7.3.6-3-garuda x86_64`), Wayland
- **Hardware**: Intel Core i7-12700F, 31 GiB RAM, NVIDIA GeForce RTX 3050 (`620.73.04`)
- **Compositor & Shell**: `Hyprland v0.57.2`, `Quickshell 0.3.2`, Qt `6.12`
- **Python Toolchain**: `Python 3.14` (`services/.venv`), `pytest 9.2.0`, `ruff 0.17.6`, `mypy 2.4.0 --strict`, `Pydantic AI 2.77.0`
- **Baseline Verification Date**: `2026-12-03`

| Check Suite | Exact Command | Latest Verified Result |
| :--- | :--- | :--- |
| **Python Unit / Security / E2E** | `uv --directory services run pytest -q tests` | `60 passed` (`18` config, `8` desktop items, `12` AI runtime, `7` security & E2E, `15` `.exe` layer) |
| **Python Linter** | `uv --directory services run ruff check . ../shell/modules/desktop/desktop_items.py` | `All checks passed!` (`0` errors) |
| **Python Static Typing** | `uv --directory services run mypy --strict sidr_exe sidr_ai src/ai_shell ../shell/modules/desktop/desktop_items.py` | `Success: no issues found in 20 source files` |
| **Installer Dry-Run** | `./install.sh --dry-run` / `--with-wine --no-sddm` / `--no-deps` / `./scripts/setup-binfmt.sh --dry-run` | Exit `0` (Garuda Linux) |
| **Environment Doctor** | `./scripts/doctor.sh` / `./scripts/doctor.sh --fix --dry-run` / `sidr doctor` | `Summary: 71 OK \| 2 WARN \| 0 FIX` (`[READY]`) |
| **Hyprland Config Syntax** | `Hyprland -c ~/.config/hypr/hyprland.lua --verify-config` | `config ok` |
| **QML Static Lint** | `find shell -name '*.qml' -print0 \| xargs -0 -n1 qmllint` | Exit `0` (compositor singleton warnings only) |
| **Benchmarks** | `./scripts/bench.sh` | Recorded in [docs/PERFORMANCE.md](docs/PERFORMANCE.md) |

---

## 2. Subsystem Status Matrix

### Config Schema & Validation (`services/src/ai_shell/config.py`)
- **Status**: **Implemented + Unit-Tested (`18` tests)**
- **Verified**:
  - [x] `ShellConfig` defaults, JSON load/save, and non-destructive default preservation (`test_default_config_validates`, `test_save_and_load_json_config`, `test_save_default_config_preserves_existing_when_no_overwrite`).
  - [x] Malformed JSON / invalid schema strict raise vs safe fallback (`test_malformed_json_raises_strict_and_falls_back_when_enabled`, `test_invalid_schema_falls_back_safely`).
  - [x] Bounds, enum, color, and `ActionTier` autonomy ceiling enforcement (`test_rejects_tier3_autonomous_execution`, etc.).
- **Evidence**: [`services/tests/test_config.py`](services/tests/test_config.py)

### AI Safety Broker & Human Approval Gate (`services/sidr_ai/broker.py`, `agent.py`)
- **Status**: **Implemented + Unit-Tested + Security/E2E-Tested**
- **Verified**:
  - [x] Tier 0–3 classification (`READ_ONLY`, `REVERSIBLE`, `IMPACTFUL`, `DESTRUCTIVE_PRIVILEGED`) and strict Tier 3 blocking (`test_security_tier3_privilege_escalation_and_system_paths_blocked`).
  - [x] Deferred pause/resume workflow with real Pydantic AI V2 (`test_deferred_tool_approval_pause_and_resume`, `test_real_pydantic_ai_v2_deferred_tool_pause_and_resume`).
  - [x] SHA-256 `args_digest` tamper detection invalidating modified pending requests (`test_security_tampered_approval_parameters_invalidated`).
  - [x] Pre-edit snapshots, unified diffs, JSONL audit logging, and rollback (`test_e2e_config_edit_diff_approval_snapshot_audit_and_rollback`).
  - [x] Regex secret redaction across audit, conversations, and memory (`test_security_secrets_redacted_in_audit_conversations_and_memory`).
  - [x] Malicious `SKILL.md` prompt isolation (`test_security_malicious_skill_cannot_bypass_tier3_or_scope`).
- **Known Limitations**:
  - Approved Tier 2 `run_shell` commands execute under the current desktop user's permissions rather than an OS container/bubblewrap sandbox.
  - External AI CLI hooks depend on external CLI hook invocation; standalone interactive QML click-to-approve flows were verified manually on desktop rather than headless QML tests.
- **Evidence**: [`docs/AI_SECURITY.md`](docs/AI_SECURITY.md), [`services/tests/test_security_and_integration.py`](services/tests/test_security_and_integration.py)

### AI Runtime, Provider Router & Memory (`services/sidr_ai/router.py`, `omniroute.py`, `conversations.py`, `memory.py`)
- **Status**: **Implemented + Unit-Tested + Desktop-Verified (Garuda host)**
- **Verified**:
  - [x] Multi-provider cascade (`OmniRoute`, `OpenAI`, `Anthropic`, `Gemini`, `Ollama`, `offline` diagnostics) and error surfacing (`test_omniroute_provider_validation_and_resolution`, `test_live_provider_error_surfaces_instead_of_offline_boilerplate`).
  - [x] Multi-turn JSON `ConversationStore` persistence and AST-restricted `safe_code_mode_eval` (`test_persistent_conversations_and_chained_deferred_tools`, `test_offline_diagnostics_codemode_and_compaction`).
  - [x] `sidr --help` (`497 ms` avg) and `sidr ask --provider offline` (`547 ms` avg) benchmarked via `scripts/bench.sh`.
- **Known Limitations**:
  - Python cold CLI invocation takes `~500 ms` per turn in exchange for `0 MiB` idle Python RAM.
  - Live remote LLM network calls are mocked in `pytest`; live provider replies depend on user credentials or local Ollama/OmniRoute availability.
- **Evidence**: [`docs/PERFORMANCE.md`](docs/PERFORMANCE.md), [`services/tests/test_sidr_ai.py`](services/tests/test_sidr_ai.py)

### Sidr Scout (`shell/modules/launcher`, `spotlight-search.py`)
- **Status**: **Implemented + Backend Integration-Tested + Desktop-Verified (Garuda host)**
- **Verified**:
  - [x] Backend file search (`spotlight-search.py --files`) and FX cache lookup (`--fx`) tested end-to-end with invalid-input recovery (`test_e2e_scout_search_backend_files_and_recovery`).
  - [x] Search backend latency (`77 ms` `--files`, `62 ms` `--fx`) and Quickshell IPC toggle round-trip (`97 ms` open+close) measured via `scripts/bench.sh`.
  - [x] QML launcher UI with Coucou Mochi avatar states verified interactively on Garuda desktop and statically checked with `qmllint`.
- **Unverified / Known Limitations**:
  - [ ] Automated headless QML UI suite for keyboard navigation, drag-and-drop, and Quick Look rendering does not exist yet (manual verification only).
  - Config JSON schema keys retain internal `spotlight.*` names for backward compatibility.
- **Evidence**: [`docs/decisions/0003-search-architecture.md`](docs/decisions/0003-search-architecture.md), [`assets/screenshots/01-desktop-overview.png`](assets/screenshots/01-desktop-overview.png)

### Desktop Shell UI, Interactive Desktop Canvas, Widgets, Dock & Settings (`shell/`)
- **Status**: **Implemented + Statically Checked + Desktop-Verified (Garuda host)**
- **Verified**:
  - [x] Top panel, Dynamic Notch, Dock (with extracted Windows `.exe` icons), Quick Settings, Snap Layouts, Window Switcher, Capture HUD, and Lock Screen render live under Quickshell on Garuda Wayland.
  - [x] macOS Finder-style Interactive Desktop Canvas (`shell/modules/desktop/`): `~/Desktop` watcher via `FolderListModel`, persistent `desktop-layout.json` freeform/grid placement avoiding widget rects, left+right rubber-band marquee select (`>6px` menu suppression), right-drag drop menu (*Move/Copy/Alias/Open With*), collapsible Stacks, 7 color tags, `Space` Quick Look, `F2`/`Return` inline rename, `Delete` trash, View Options, Get Info, foreground-locked macOS **Open With / Choose Application** modal (`DesktopOpenWithModal.qml`, `WlrLayer.Overlay` + `WlrKeyboardFocus.Exclusive`), and full MIME/XDG file-type icons (`desktop_items.py` + `Gio`, unit-tested in `services/tests/test_desktop_items.py`).
  - [x] Modular Relocatable/Resizable/Toggleable Desktop Widgets (`shell/modules/widgets/DesktopWidgetWrapper.qml`, `DesktopWidgets.qml`): `Super + Shift + E` Liquid Glass edit mode (`widget-layout.json`), drag-to-reposition with optional grid snap, `Compact`/`Medium`/`Expanded` presets + corner resize handles, per-widget `Loader` unloading (`0` scene memory when disabled), and **Settings -> Desktop & Widgets** controls.
  - [x] `qmllint` cleanly validates all QML modules (excluding expected standalone `Quickshell.Hyprland` C++ plugin warnings).
- **Unverified / Known Limitations**:
  - [ ] No automated headless QML / Wayland screenshot CI harness yet; interactive desktop canvas & drag behaviors were statically verified and live-reloaded on Garuda Wayland.
- **Evidence**: [`assets/screenshots/02-dynamic-notch-bento.png`](assets/screenshots/02-dynamic-notch-bento.png), [`assets/screenshots/03-mission-control.png`](assets/screenshots/03-mission-control.png), [`assets/screenshots/04-settings-hub.png`](assets/screenshots/04-settings-hub.png)

### Installer, SDDM Login Theme & Multi-Distro Support (`install.sh`, `integrations/sddm/sidr/`, `scripts/doctor.sh`)
- **Status**: **Theme Implemented + Qt6 Render-Verified (`qml6` preview) + Interactive Dependency Audit & `--dry-run` Verified; Live Root `sddm` Enablement Pending User `sudo`**
- **Verified**:
  - [x] Custom Qt6 SDDM theme ([`integrations/sddm/sidr/Main.qml`](integrations/sddm/sidr/Main.qml) + [`SidrBuddyAvatar.qml`](integrations/sddm/sidr/SidrBuddyAvatar.qml)) renders cleanly via `/usr/bin/qml6` with Coucou Mochi pop-out greeting animation, user personalization, session selector, and wallpaper blur (`preview.png`).
  - [x] `./install.sh --dry-run`, `./install.sh --dry-run --with-wine --no-sddm`, `./install.sh --dry-run --no-deps`, `bash -n install.sh`, `./scripts/doctor.sh --fix --dry-run`, and `sidr doctor` (`71 OK | 2 WARN | 0 FIX`; `wine`, `winetricks`, `binfmt_misc`, `xdg-mime`, `Gio`, `breeze-icons`, and XDG `.exe` MIME active) verified on Garuda Linux.
- **Unverified / Known Limitations**:
  - [ ] Live boot through `sddm.service` -> `/usr/share/sddm/themes/sidr` is unverified until `sddm` is installed with `sudo` (`./install.sh --sddm-only`) and rebooted.
  - [ ] Clean-VM end-to-end installations on vanilla Arch, Fedora, Ubuntu, Debian, openSUSE, Void, and NixOS have **not** been executed in clean environments yet.
  - [ ] Live destructive `--uninstall` rollback was dry-run tested rather than run destructively against the live workstation.
- **Evidence**: [`integrations/sddm/sidr/preview.png`](integrations/sddm/sidr/preview.png), [`docs/INSTALLATION_TESTING.md`](docs/INSTALLATION_TESTING.md)

### Windows Apps (.exe) Compatibility Layer (`bin/hybrid-run`, `services/sidr_exe/`, `services/sidr_ai/exe_heal.py`, `scripts/setup-binfmt.sh`)
- **Status**: **Implemented + Unit-Tested (`15` tests) + Statically Checked**
- **Verified**:
  - [x] Zero-AI static PE/import/overlay analyzer ([`services/sidr_exe/analyzer.py`](services/sidr_exe/analyzer.py)) detecting Inno Setup, NSIS, MSI, Launch4j/JSmooth JAR overlays (with native `java -jar` fast-path), and deterministic DLL-to-`winetricks` mapping (`test_analyzer_inno_nsis_and_dll_mapping`, `test_analyzer_launch4j_jar_overlay_and_native_java`).
  - [x] On-demand Wine prefix manager ([`services/sidr_exe/manager.py`](services/sidr_exe/manager.py)) with `WINEDLLOVERRIDES="mscoree,mshtml="`, read-only `wine-base`, CoW provisioning (`cp --reflink=always` / hardlink + writable registry fallback), `L:\` home drive + `~/Desktop`/`Documents`/`Downloads` XDG symlinks + dotfile hiding, Dark/Light system theme `[Control Panel\Colors]` + ClearType/HiDPI `LogPixels` sync, `1024 MB` disk ceiling + LRU pruning, post-install `drive_c` `.exe` discovery + `sidr-win-*.desktop` generation + extracted PNG/ICO icons, and stray `wineserver -k` cleanup.
  - [x] PE32/PE32+ header parser (`parse_pe_header`), `/exe` Scout filter, Dock `.exe` icon lookup, and `Run with hybrid-run` launcher integration verified via `spotlight-search.py` & `test_pe_header_quicklook_and_exe_search`.
  - [x] Missing-DLL / non-zero exit auto-heal diagnostic & `SafetyBroker` approval queuing (`test_exe_auto_heal_missing_dll_queues_and_executes_approval`) targeting Right-Dock AI Buddy Pill.
  - [x] Settings Hub **Windows (.exe)** tab (`MB / 1024 MB` quota bar, DXVK/`Z:\` isolation/Auto-Heal toggles, prefix list, Refresh Theme & Links, Prune action) and `scripts/setup-binfmt.sh --status` / `--dry-run`.
- **Unverified / Known Limitations**:
  - [ ] End-to-end live installer runs against third-party Windows `.exe` payloads depend on host `wine`/`winetricks` and target app compatibility.

---

## 3. Summary of Open Hardening Priorities

1. Clean-VM automated install/uninstall verification across Fedora, Ubuntu, Debian, and vanilla Arch.
2. Optional QtTest / QML visual smoke runner for Scout, Dock, and Notch state transitions.
3. Optional persistent Unix socket mode for sub-100ms AI turn cold starts if users opt into resident Python memory.
