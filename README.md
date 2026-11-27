# AI-Native Shell (`ai-native-shell`)

A standalone, local-first, AI-native Linux desktop shell built on **Hyprland**, **Quickshell (Qt 6 / QML)**, **Python**, and **Rust** on Garuda Linux Mokka.

## Core Principles

- **Local-First & Privacy-Preserving**: System telemetry, desktop context, and automation stay local by default; no implicit cloud telemetry or unprompted network exfiltration.
- **Explicit Risk-Tiered Control**: Every AI or automated action is classified under a strict 4-tier permission model (`Tier 0` Read-only → `Tier 3` Destructive/Privileged) documented in [docs/threat-model.md](docs/threat-model.md).
- **Composable Modular Layers**:
  - `shell/` — Quickshell / QML UI surfaces, design tokens, and compositor bindings.
  - `services/` — Python daemon/services for config, IPC, context indexing, and safe tool orchestration.
  - `crates/` — Future Rust performance-critical system/IPC components.
  - `scripts/` — Dev launchers, validation utilities, and diagnostics.

## Quick Start (Phase 2 Dev Shell)

Launch the Quickshell prototype cleanly alongside your existing desktop without modifying `~/.config/hypr/`:

```bash
./scripts/dev-shell.sh
```

## Documentation

- [STATUS.md](STATUS.md) — Verified hardware/software audit, milestone status, and test evidence.
- [docs/architecture.md](docs/architecture.md) — System layering, IPC boundaries, and component design.
- [docs/roadmap.md](docs/roadmap.md) — Phased implementation plan from Phase 0 through AI runtime integration.
- [docs/threat-model.md](docs/threat-model.md) — 4-tier action risk model, privilege boundaries, and audit controls.
