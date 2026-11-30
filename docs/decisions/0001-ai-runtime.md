# ADR 0001: On-Demand Python AI Runtime with Pydantic AI

- **Status**: Accepted
- **Date**: 2026-11-30
- **Component**: `services/sidr_ai/`

## Context

Sidr integrates conversational AI, desktop diagnostics, multi-provider model routing, and tool execution into a Wayland desktop shell built on Quickshell (Qt 6 / QML). We needed to choose between:

1. Embedding a persistent local HTTP daemon / Python worker in memory at login (`35-80+ MiB` RSS constantly resident).
2. Implementing LLM HTTP/SSE and safety verification logic directly inside QML/JS.
3. Invoking a modular Python CLI (`services/sidr_ai`) **on demand** from QML (`scripts/sidr ask ...`), built on strict `mypy --strict` types, `pydantic-ai-slim`, and a deterministic `SafetyBroker`.

## Decision

We chose **on-demand Python CLI execution** (`scripts/sidr`) backed by `Pydantic AI` (V2 `2.77.0` in `services/.venv`) and deterministic offline fallback (`ProviderRouter`).

## Rationale

- **Zero Idle Memory Footprint**: When the user is not querying Sidr AI, zero Python AI processes run (`0 MiB` idle RAM, confirmed by `./scripts/bench.sh`).
- **Real Type Checking & Unit Testability**: Keeping AI orchestration, tool classification, secret redaction, and SHA-256 digest checks in Python enables `pytest`, `ruff`, and `mypy --strict` in CI without launching Wayland or Qt.
- **Process Isolation Between Runs**: A misbehaving network response or provider error terminates cleanly with one CLI process without destabilizing `quickshell` or Hyprland.

## Consequences & Trade-Offs

- **Cold CLI Overhead**: `sidr --help` averages `497 ms` and `sidr ask --provider offline` averages `547 ms` on the reference machine due to Python startup + imports. Interactive streaming queries amortize this cleanly, while sub-100ms instant local search stays in Sidr Scout (`77 ms` backend / QML fast path).
- **Resumable State Stored on Disk**: Because turns exit between human approval prompts, pending approvals (`DeferredToolRequest`), conversation histories, and file snapshots persist cleanly under `~/.local/share/sidr/`.
