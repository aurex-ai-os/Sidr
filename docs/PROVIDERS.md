# Sidr Provider Architecture & Failover (Phase 1 — Implemented)

> **Status**: **Implemented + Unit-Tested** (`8` Phase 1 tests in [`services/tests/test_provider_failover.py`](../services/tests/test_provider_failover.py)).

## 1. Module Layout (`services/sidr_ai/providers/`)

| Module | Responsibility |
| :--- | :--- |
| [`capabilities.py`](../services/sidr_ai/providers/capabilities.py) | `ModelCapabilities`, `TaskRequirements`, `classify_task` (`quick`, `chat`, `reasoning`, `coding`, `vision`, `summarization`), `infer_model_capabilities`, `is_local_endpoint`, and `is_omniroute_model_local` |
| [`base.py`](../services/sidr_ai/providers/base.py) | `ProviderAdapter` ABC, `ResolvedProvider`, `ProbeResult`, unified `build_pydantic_model`, `select_compatible_model`, `load_secrets_env`, `collect_offline_diagnostics` |
| [`adapters/`](../services/sidr_ai/providers/adapters/) | Concrete adapters for `omniroute`, `ollama`, `llamacpp`, `gemini`, `anthropic`, `openai`, `openrouter` (shared `OpenAICompatAdapter`), and `offline` |
| [`registry.py`](../services/sidr_ai/providers/registry.py) | `ProviderRegistry` with TTL-cached probes (`15s` default) and file-persisted per-provider circuit breaker cooldowns (`provider-health.json`) |
| [`failover.py`](../services/sidr_ai/providers/failover.py) | `FailoverOrchestrator`, error classification (`429`, `5xx`, timeout, auth, capability), bounded retries, cancellation safety, and mid-stream partial output guards |
| [`router.py`](../services/sidr_ai/providers/router.py) | Task-aware `ProviderRouter` enforcing `ShellConfig.safety.local_only`, capability compatibility, priority order, and cooldown avoidance |
| [`services/sidr_ai/router.py`](../services/sidr_ai/router.py) | Backward-compatible shim re-exporting public symbols (`ProviderRouter`, `ResolvedProvider`, `SECRETS_ENV_PATH`, `load_secrets_env`, `probe_ollama_models`, `collect_offline_diagnostics`) |

## 2. Safety & Routing Guarantees

- **`safety.local_only` Enforcement:** When `ShellConfig.safety.local_only` is `True` (default), cloud adapters (`gemini`, `anthropic`, `openai`, `openrouter`) and cloud-backed OmniRoute combos (`auto`, `sidr`, `agy/...`, `openai/...`, etc.) are strictly blocked. Local adapters (`ollama`, `llamacpp` on loopback endpoints, explicit local OmniRoute prefixes such as `ollama/`, `llamacpp/`, `local/`, and `offline`) remain permitted. Explicit requests to blocked cloud providers emit `provider_status` (`status="blocked"`), `error`, and a `local_only_blocked` audit event.
- **Capability Filtering:** Prompts classified with `requires_vision` or `requires_tools` automatically filter out incompatible models before routing or failover.
- **Bounded Failover & Recovery:** Transient errors (`429`, `500`/`502`/`503`/`504`, connection/timeout) retry up to `ai.max_retries_per_provider` (`0..5`, default `1`), place the failing provider into exponential backoff cooldown, emit additive `provider_status` and `failover` JSONL events, and advance cleanly through `ai.provider_priority` without cycles or duplicate conversation messages. Caller cancellations abort immediately without failing over or penalizing cooldown health.

## 3. Configuration & CLI

In [`services/src/ai_shell/config.py`](../services/src/ai_shell/config.py) (`AiConfig`):
- `provider_priority`: ordered provider list (default `["omniroute", "ollama", "llamacpp", "gemini", "anthropic", "openai", "openrouter", "offline"]`)
- `failover_enabled`: boolean (default `true`)
- `max_retries_per_provider`: integer `0..5` (default `1`)

CLI inspection & controls ([`services/sidr_ai/cli.py`](../services/sidr_ai/cli.py)):
- `sidr providers [--refresh]`: reports `local_only`, `provider_priority`, `failover_enabled`, per-model capabilities, `blocked_by_local_only`, and cooldown health.
- `sidr ask [--no-failover] [--local-only]`: runs single-turn prompt with additive `provider_status` and `failover` JSONL events consumed by Dock Pill UI ([`AiDockPill.qml`](../shell/modules/dock/AiDockPill.qml)).
