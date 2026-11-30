# ADR 0003: Hybrid QML + Python Fast-Filter Architecture for Sidr Scout

- **Status**: Accepted
- **Date**: 2026-11-30
- **Component**: `shell/modules/launcher/`, `integrations/hyprland/scripts/spotlight-search.py`

## Context

Sidr Scout (originally implemented under `SpotlightEngine.js` / `spotlight-search.py`) must open in under 100 ms on compositor hotkey press while supporting desktop application search, math & FX currency evaluation, clipboard history, boolean/extension/date file queries, Quick Look previews, and smooth handoff into AI chat turns. Running everything in QML JS stalls on large filesystem walks, while running every keypress through a heavy Python AI runtime adds `~500 ms` startup lag.

## Decision

Sidr Scout uses a **split fast-path + backend-helper architecture**:

1. **QML / JavaScript In-Memory Fast Path**: Desktop `.desktop` filtering, prefixes (`>`, `:`, `<`, `@`), boolean parsing, sorting, keyboard navigation, and Coucou Mochi avatar state transitions evaluate directly inside Quickshell (`0` subprocess spawn delay).
2. **Lightweight Python Search Helper (`spotlight-search.py`)**: Asynchronous `--files` and `--fx` invocations delegate heavy filesystem scans (`fd`/`rg` fast backend where present) and cached FX lookups out of the UI thread (`77 ms` `--files` `$HOME`, `62 ms` `--fx` cache measured in `bench.sh`).
3. **Backward-Compatible Internal Identifiers**: UI labels and docs refer to **Sidr Scout**, while JSON schema keys (`spotlight.*` in `ShellConfig`) and legacy filenames (`spotlight-search.py`) retain `spotlight` identifiers to prevent breaking existing user `config.json` files.

## Consequences & Trade-Offs

- Launcher toggle round-trip stays under `100 ms` (`97 ms` measured via IPC open+close).
- Retaining `spotlight.*` internal schema keys avoids user migration pain at the cost of a documented naming split between UI copy ("Sidr Scout") and config keys (`spotlight`).
