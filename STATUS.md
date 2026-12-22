# Sidr (`ai-native-shell`) — Evidence-Backed Project Status

> This document separates **Implemented**, **Unit-Tested**, **Integration-Tested**, **Desktop-Verified**, and **Unverified** capabilities so developers can judge readiness accurately. No fictional or unexecuted test results are included.

## 1. Verification Environment & Toolchain

- **Reference OS**: Garuda Linux (`Linux 7.3.7-2-garuda x86_64`), Wayland
- **Hardware**: Intel Core i7-12700F, 31 GiB RAM
- **Compositor & Shell**: `Hyprland 0.57.2`, `Quickshell 0.3.2`, Qt `6.12`
- **Python Toolchain**: `Python 3.14` (`services/.venv`), `pytest 9.2.0`, `ruff 0.17.6`, `mypy 2.4.0 --strict`, `Pydantic AI 2.77.0`
- **Latest Verification Date**: `2026-12-07`

| Check Suite | Exact Command | Latest Verified Result |
| :--- | :--- | :--- |
| **Python Unit / Security / E2E** | `.venv/bin/pytest -q` (from `services/`) | `197 passed` (`7` automation scheduler, `7` background agents, `3` brain & sync, `7` computer use, `19` config, `7` daemon & routing, `8` desktop items, `8` developer workspace, `5` E2E release readiness, `4` gamepad, `5` grounding & focus, `7` memory & context, `8` provider failover, `6` research & documents, `7` security & integration, `8` security hardening, `4` shortcuts, `12` AI runtime, `24` `.exe` layer, `4` Sidr Store, `7` skills & MCP, `3` updater, `5` visual intelligence, `5` visual layouts, `3` Parakeet/SFX, `8` voice pipeline, `6` webapp) |
| **Python Linter** | `.venv/bin/ruff check sidr_exe sidr_ai sidr_store src/ai_shell tests/test_sidr_exe.py tests/test_sidr_store.py` | `All checks passed!` (`0` errors; full `tests/` sweep reports 20 pre-existing lint issues in `test_gamepad.py`, `test_shortcuts.py`, `test_updater.py`) |
| **Python Static Typing** | `.venv/bin/mypy --strict sidr_exe sidr_ai sidr_store src/ai_shell` | `Success: no issues found in 132 source files` |
| **Installer Dry-Run & Syntax** | `bash -n install.sh scripts/doctor.sh bin/hybrid-run && ./install.sh --dry-run --with-wine --no-sddm` | Exit `0` (Garuda Linux; previews `7z`, `ttf-liberation`, `.exe` MIME, and `hybrid-run --refresh`) |
| **Environment Doctor** | `./scripts/doctor.sh` & `scripts/sidr doctor` | `[READY]` — verifies `wine`, `winetricks`, `7z`, `ttf-liberation`, `DXVK`, `VKD3D-Proton`, `FASTPATH_SCHEMA=3`, `binfmt_misc`, XDG `.exe` MIME, `ShellConfig`, SQLite DBs & safety chain |
| **Hyprland Config Syntax** | `Hyprland -c ~/.config/hypr/hyprland.lua --verify-config` | `config ok` |
| **QML Static Lint** | `qmllint shell/modules/dock/ScreenAnnotationOverlay.qml shell/shell.qml shell/modules/dock/AiDockPill.qml shell/modules/dock/VisualResponseCard.qml` | Exit `0` (Quickshell C++ `PanelWindow` / `Quickshell.Hyprland` plugin warnings only) |
| **QML Logic Test** | `QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qmltestrunner -input services/tests/qml -o -,txt` | Passed on Ubuntu 24.04 / Qt 6.4.2 in GitHub Actions run 68; covers theme palette, display mode classification, and lock-screen placement helpers |
| **Benchmarks** | `scripts/sidr` (`os.wait4` `n=5`) + `./scripts/bench.sh` | Recorded in [docs/PERFORMANCE.md](docs/PERFORMANCE.md) |

---

## 2. Subsystem Status Matrix

### Config Schema & Validation (`services/src/ai_shell/config.py`)
- **Status**: **Implemented + Unit-Tested (`18` tests)**
- **Verified**:
  - [x] `ShellConfig` defaults, JSON load/save, QML `ConfigStore` compatibility (`profile`, `updates`, `panel.notification_sound_enabled`), and non-destructive default preservation (`test_default_config_validates`, `test_save_and_load_json_config`, `test_save_default_config_preserves_existing_when_no_overwrite`, `test_config_store_qml_schema_with_profile_and_updates_loads_strictly`).
  - [x] Malformed JSON / invalid schema strict raise vs safe fallback (`test_malformed_json_raises_strict_and_falls_back_when_enabled`, `test_invalid_schema_falls_back_safely`).
  - [x] Bounds, enum, color, and `ActionTier` autonomy ceiling enforcement (`test_rejects_tier3_autonomous_execution`, etc.).
- **Evidence**: [`services/tests/test_config.py`](services/tests/test_config.py)

### AI Tool Registry, Safety Broker & Security Hardening (`services/sidr_ai/tools/`, `services/sidr_ai/security/`, `broker.py`, `agent.py`)
- **Status**: **Phase 2 Implemented + Unit-Tested + Security/E2E-Tested (`14` security tests across `test_security_and_integration.py` + `test_security_hardening.py`)**
- **Verified**:
  - [x] Centralized `ToolRegistry` (`services/sidr_ai/tools/`) with Pydantic v2 parameter schemas, dynamic risk classifiers, single-path execution through `SafetyBroker`, and `Tool.from_schema` binding in `SidrAgentRunner` (`test_tool_registry_single_path_and_max_autonomous_tier_policy`).
  - [x] Canonical & symlink-safe path resolution (`paths.py`) blocking protected system roots, `ShellConfig.safety.protected_paths`, sensitive dotfiles (`.ssh`, `.gnupg`, `.aws`, `.env*`, `secrets.env`, private keys, `.approval_hmac.key`), and `../` or symlink escapes (`test_canonical_path_and_symlink_traversal_blocked`, `test_sensitive_credential_dotfiles_and_hmac_key_blocked`).
  - [x] HMAC-SHA256 signed approvals (mode `0600` `.approval_hmac.key`) with `hmac.compare_digest`, strict TTL expiration, and `fcntl.flock` atomic single-use consumption preventing replay or forged `args_digest` (`test_hmac_approval_tamper_ttl_expiration_and_replay_rejection`).
  - [x] Structured `shlex` shell inspection & sandboxed runner (`sandbox.py`) blocking wrapper/env/path escalation, dangerous Tier 0 flags (`rg --pre`, `fd -x`), and enforcing scrubbed env, timeouts, output caps, and `bwrap`/subprocess confinement (`test_shell_inspection_bypass_prevention_and_sandbox_caps`).
  - [x] Outbound secret redaction before non-local LLM dispatch (prompts + tool returns), HMAC-chained `audit.jsonl`, and persistent `sidr stop [--clear]` kill switch (`test_outbound_secret_redaction_before_non_local_dispatch_and_audit_chain`, `test_emergency_stop_halts_tools_runner_and_cli`).
  - [x] Pre-edit snapshots, unified diffs, JSONL audit logging, and rollback (`test_e2e_config_edit_diff_approval_snapshot_audit_and_rollback`).
- **Known Limitations**:
  - `bwrap` sandboxing binds `working_dir` and `/tmp` read-write while masking `.ssh`/`.gnupg`/`.aws`/`.config/sidr` and mounting `/` read-only; if unprivileged user namespaces are unavailable in a nested container, `SandboxedShellExecutor` falls back to a confined subprocess (`cwd`, scrubbed env, timeout, output cap).
  - External AI CLI hooks depend on external CLI hook invocation; standalone interactive QML click-to-approve flows were verified manually on desktop rather than headless QML tests.
- **Evidence**: [`docs/AI_SECURITY.md`](docs/AI_SECURITY.md), [`docs/TOOLS.md`](docs/TOOLS.md), [`services/tests/test_security_and_integration.py`](services/tests/test_security_and_integration.py), [`services/tests/test_security_hardening.py`](services/tests/test_security_hardening.py)

### AI Runtime, Provider Router & Memory (`services/sidr_ai/providers/`, `services/sidr_ai/memory/`, `services/sidr_ai/runtime/`, `router.py`, `omniroute.py`, `conversations.py`)
- **Status**: **Phases 1 & 3 Implemented + Unit-Tested (`27` tests across `test_sidr_ai.py` + `test_provider_failover.py` + `test_memory_and_context.py`)**
- **Verified**:
  - [x] Modular provider subsystem (`services/sidr_ai/providers/`) with capability inference (`ModelCapabilities`, `classify_task`), TTL-cached health probing (`ProviderRegistry`), exponential cooldowns, cancellation-safe bounded failover (`FailoverOrchestrator`), and strict `ShellConfig.safety.local_only` blocking across cloud adapters & cloud OmniRoute combos (`test_provider_failover.py`).
  - [x] Config schema (`provider_priority`, `failover_enabled`, `max_retries_per_provider`), `SidrAgentRunner` failover integration emitting `provider_status`/`failover` JSONL events, `sidr providers` capability/cooldown JSON, and QML settings/Dock bindings (`ConfigStore.qml`, `SettingsWindow.qml`, `AiDockPill.qml`).
  - [x] Structured SQLite memory subsystem (`services/sidr_ai/memory/`: `store.py`, `migrations.py`, `extraction.py`, `retrieval.py`, `ranking.py`) with WAL + FTS5 porter index, automatic one-shot migration from `USER.md`/`MEMORY.md`, 8 categories, hybrid BM25 + TF-IDF + recency/importance/confidence + `project_scope` ranking, duplicate merging, `contradicts_id` conflict flagging, secret rejection via `redaction.py`, `aiMemoryPaused` enforcement, Markdown export/import roundtrips, `sidr memory` CLI, and `SettingsWindow.qml` Memory Manager (`test_memory_and_context.py`).
  - [x] Token-budgeted `ContextAssembler` (`services/sidr_ai/runtime/context.py`) allocating prompt budgets from `ModelCapabilities.context_window`, compacting older turns into structured Decisions + Active Tasks summaries, re-compacting on failover to smaller-window models, and emitting `memory_updated` JSONL events (`test_memory_and_context.py`).
  - [x] Multi-provider resolution and error surfacing (`test_omniroute_provider_validation_and_resolution`, `test_live_provider_error_surfaces_instead_of_offline_boilerplate`).
  - [x] Multi-turn JSON `ConversationStore` persistence and AST-restricted `safe_code_mode_eval` (`test_persistent_conversations_and_chained_deferred_tools`, `test_offline_diagnostics_codemode_and_compaction`).
  - [x] `sidr --help` (`497 ms` avg) and `sidr ask --provider offline` (`547 ms` avg) benchmarked via `scripts/bench.sh`.
- **Known Limitations**:
  - Python cold CLI invocation takes `~500 ms` per turn in exchange for `0 MiB` idle Python RAM.
  - Live remote LLM network calls are mocked in `pytest`; live provider replies depend on user credentials or local Ollama/OmniRoute availability.
  - Memory retrieval uses zero-dependency FTS5 BM25 + TF-IDF + lexical ranking rather than GPU vector embeddings to stay `0`-idle-RAM and 8 GB RAM friendly.
- **Evidence**: [`docs/PROVIDERS.md`](docs/PROVIDERS.md), [`docs/MEMORY.md`](docs/MEMORY.md), [`docs/PERFORMANCE.md`](docs/PERFORMANCE.md), [`services/tests/test_sidr_ai.py`](services/tests/test_sidr_ai.py), [`services/tests/test_provider_failover.py`](services/tests/test_provider_failover.py), [`services/tests/test_memory_and_context.py`](services/tests/test_memory_and_context.py)

### Native Computer Use (`services/sidr_ai/computer_use/`, `services/sidr_ai/tools/desktop.py`, `AiDockPill.qml`)
- **Status**: **Phase 4 Implemented + Unit-Tested (`7` tests) + Statically Checked**
- **Verified**:
  - [x] Capability detection & diagnostics (`portals.py`): `WAYLAND_DISPLAY`, `HYPRLAND_INSTANCE_SIGNATURE`, XDG Desktop Portal `ScreenCast`/`RemoteDesktop` via `gdbus`, `hyprctl -j`, `grim`/`slurp`, `tesseract`, `ydotool`/`wtype`, graceful unsupported fallback (`test_capability_detection_and_graceful_degradation`).
  - [x] Ephemeral Wayland/Portal capture (`capture.py`) deleting `/tmp` screenshots immediately unless `computer_use.retain_screenshots=true`, plus local `tesseract` OCR (`ocr.py`) with `redaction.py` secret masking (`test_ephemeral_capture_cleanup_and_ocr_secret_masking`).
  - [x] Multimodal vision policy gating (`vision.py`) strictly verifying `ModelCapabilities.supports_vision`, `safety.local_only`, `computer_use.allow_cloud_vision`, and explicit approval consent (`test_vision_capability_local_only_and_cloud_consent_gating`).
  - [x] Centralized tool registration (`desktop_context`, `capture_screen`, `ocr_screen`, `analyze_screen`, `desktop_window_action`, `desktop_input_action`) routed exclusively through `ToolRegistry` + `SafetyBroker` Tier 0/1/2 policy (`test_safety_broker_tier_enforcement_and_events`).
  - [x] Pre-action target verification, mid-sequence unexpected window-change abort, post-action window comparison, and immediate `EmergencyStopLatch` halt across tools & `sidr desktop` CLI (`test_verification_aborts_on_window_mismatch_mid_switch_and_emergency_stop`, `test_computer_use_config_validation_and_cli_desktop`).
  - [x] Runtime `computer_use.active` / `computer_use.stopped` events, `sidr desktop status|capture|ocr` CLI, `AiDockPill.qml` `CU · Stop` privacy indicator badge & one-click `sidr stop` trigger, and `SettingsWindow.qml` Computer Use policy toggles synced via `ConfigStore.qml`.
- **Known Limitations**:
  - Live interactive `slurp` region drag and XDG portal picker prompts require an interactive Wayland compositor session; automated tests mock subprocess/portal hooks (`ydotool` is optional and absent in default PATH unless installed).
- **Evidence**: [`docs/COMPUTER_USE.md`](docs/COMPUTER_USE.md), [`services/tests/test_computer_use.py`](services/tests/test_computer_use.py)

### Local-First Voice Pipeline (`services/sidr_ai/voice/`, `AiDockPill.qml`)
- **Status**: **Phase 5 Implemented + Unit-Tested (`7` tests) + Statically Checked**
- **Verified**:
  - [x] PipeWire/PulseAudio device discovery (`input.py`) with graceful fallback, bounded-memory capture (`pw-record`/`parecord`/`sounddevice`), and strict microphone mute/disable enforcement (`test_pipewire_pulseaudio_device_discovery_and_graceful_degradation`, `test_mic_mute_enforcement_and_bounded_memory_capture`).
  - [x] CPU-only energy/RMS + optional WebRTC/Silero VAD (`vad.py`) tracking utterance onset, end-of-utterance silence timeout, and sustained user speech barge-in (`test_vad_speech_boundaries_and_barge_in_detection`).
  - [x] Local-first STT/TTS (`stt.py`, `tts.py`) enforcing `safety.local_only` and `voice.allow_cloud_voice`, unloading STT models when idle (`idle_unload_s`), and terminating active TTS subprocesses (`<100ms`) on barge-in or `EmergencyStopLatch` (`test_local_only_blocking_and_idle_stt_unload`, `test_tts_immediate_barge_in_and_emergency_stop_halt`).
  - [x] Push-to-talk orchestrator (`session.py`) routing final transcripts through `SidrAgentRunner.run_turn()` + `SafetyBroker` Tier 1/2 approval cards without bypass, supporting optional wake-word gating, `sidr voice status|devices|ptt|say|stop` CLI, `AiDockPill.qml` Voice HUD privacy badge & PTT/stop controls, and `SettingsWindow.qml` Voice configuration (`test_ptt_routes_through_runner_and_safety_broker_approvals`, `test_voice_config_validation_and_cli_commands`).
- **Known Limitations**:
  - Interactive host speech requires a local STT backend (`whisper-cli`, `faster-whisper`, or `vosk`) installed alongside `espeak-ng`/`piper`; `pytest` uses injected PCM frames, fake `Popen`, and `FunctionModel` to verify the full pipeline deterministically.
- **Evidence**: [`docs/VOICE.md`](docs/VOICE.md), [`services/tests/test_voice_pipeline.py`](services/tests/test_voice_pipeline.py)

### Background Agents & Task Planner (`services/sidr_ai/runtime/task_manager.py`, `planner.py`, `services/sidr_ai/agents/`, `AiDockPill.qml`)
- **Status**: **Phase 6 Implemented + Unit-Tested (`7` tests) + Statically Checked**
- **Verified**:
  - [x] SQLite WAL `TaskManager` (`tasks.db`) with full 12-state lifecycle (`REQUESTED`, `UNDERSTANDING`, `PLANNING`, `AWAITING_PLAN_APPROVAL`, `RUNNING`, `AWAITING_TOOL_APPROVAL`, `PAUSED`, `RETRYING`, `VERIFYING`, `COMPLETED`, `FAILED`, `CANCELLED`), structured multi-step `TaskPlanner`, plan-approval gate for impactful steps, and restart recovery (`recover_interrupted_tasks()`) (`test_multistep_plan_creation_approval_gate_and_execution`, `test_sqlite_wal_persistence_and_service_restart_recovery`).
  - [x] Safe failed-step retry (`retry_failed_step()`) resetting only the failed step without re-running already completed destructive steps (`test_retry_failed_step_skips_already_completed_destructive_steps`).
  - [x] Bounded async `BackgroundAgentManager` enforcing `AgentsConfig.max_concurrent` (default `2`), per-task step/time budgets, typed `agent.*` JSONL/IPC progress events, zero-leak process-group cleanup on cancellation, and immediate `EmergencyStopLatch` halt (`test_concurrency_limit_enforced_under_async_fanout`, `test_task_cancellation_and_emergency_stop_kill_child_processes`).
  - [x] Least-privilege specialist agents (`ResearcherAgent`, `CoderAgent`, `OrganizerAgent`) wrapped in `ScopedAgentBroker` enforcing tool allowlists, canonical `project_root` / `allowed_project_roots` containment, approval gates on file moves/writes, and minimal task-scoped prompts excluding unrelated user memory (`test_specialist_privilege_scope_and_minimal_context_isolation`).
  - [x] `AgentsConfig` schema validation, `SidrAgentRunner` (`task:`/`plan:`/`run_background_task()`), `sidr tasks list|show|run|pause|resume|cancel|recover` CLI, and Dock/Island live task badge & one-click Cancel (`test_agents_config_validation_and_cli_tasks_commands`, `qmllint`).
- **Known Limitations**:
  - Offline/rule-based `TaskPlanner` decomposition handles explicit clauses/numbered steps and deterministic step execution; multi-turn LLM planning relies on the active provider routing when `model_override` or provider credentials are available.
  - QML background task badge & Island progress ticker updates were verified via `qmllint` rather than headless QML UI automation.
- **Evidence**: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md), [`services/tests/test_background_agents.py`](services/tests/test_background_agents.py)

### Declarative Skills & Complete MCP Client (`services/sidr_ai/skills/`, `services/sidr_ai/mcp/`, `SettingsWindow.qml`)
- **Status**: **Phase 7 Implemented + Unit-Tested (`6` tests) + Statically Checked**
- **Verified**:
  - [x] Modular `skills/` package (`loader.py`, `validation.py`, `installer.py`, `__init__.py` + backward-compatible `skills.py` shim) with strict stdlib YAML frontmatter parsing, duplicate/instruction conflict detection, privilege-escalation rejection, `PathPolicy`-contained local installation/removal, enable/disable state in `IntegrationsConfig`, and progressive `<1,000`-token header loading (`test_skill_frontmatter_validation_and_conflict_detection`, `test_skill_install_remove_traversal_and_escalation_rejection`).
  - [x] JSON-RPC 2.0 MCP client (`client.py`, `manager.py`, `permissions.py`) supporting on-demand `stdio` subprocesses (`scrubbed_subprocess_env`, `TrackedProcessRegistry`, bounded `memfd_create` stderr, clean process-group exit) and `streamable-http`/`sse` transports blocked cleanly under `safety.local_only=True` (`test_mcp_stdio_handshake_discovery_tier2_approval_and_env_scrub`, `test_mcp_remote_blocked_under_local_only_and_http_redaction`).
  - [x] Dynamic `ToolRegistry` registration (`mcp.<server>.<tool>`) + Pydantic AI V2 `Tool.from_schema` & `SafetyBroker` Tier 2 approval deferral, per-server allowlists/blocklists, outbound HTTP + audit log secret redaction, `EmergencyStopLatch` halts, and failing-server crash isolation (`test_broken_mcp_server_isolated_cleanly`).
  - [x] `McpServerConfig`/`IntegrationsConfig` schema validation, `sidr skills list|inspect|install|remove|validate|enable|disable` & `sidr mcp list|status|tools|enable|disable|test` CLI, and `SettingsWindow.qml` / `ConfigStore.qml` Skills & MCP Integrations UI (`test_integrations_config_and_cli_skills_and_mcp`, `qmllint`).
- **Known Limitations**:
  - Live remote HTTP/SSE MCP server responses were verified via mocked HTTP transport hooks and local `stdio` mock subprocesses rather than external third-party internet endpoints.
  - `SettingsWindow.qml` Skills & MCP cards were verified via `qmllint` rather than headless QML click automation.
- **Evidence**: [`docs/MCP_AND_SKILLS.md`](docs/MCP_AND_SKILLS.md), [`services/tests/test_skills_and_mcp.py`](services/tests/test_skills_and_mcp.py)

### Web Research & Document Intelligence (`services/sidr_ai/research/`, `services/sidr_ai/documents/`, `SettingsWindow.qml`)
- **Status**: **Phase 8 Implemented + Unit-Tested (`6` tests) + Statically Checked**
- **Verified**:
  - [x] Pluggable web search (`search.py`: `searxng`, `duckduckgo` HTML/lite fallback, `brave` API key) with multi-query expansion (`expand_search_queries`), canonical URL deduplication, secret scrubbing, and strict `safety.local_only` blocking of external internet queries while permitting explicitly configured loopback SearXNG (`test_search_provider_local_only_gating_and_loopback_searxng`).
  - [x] SSRF-safe URL fetcher (`fetch.py`) verifying scheme (`http`/`https`), DNS resolution across every redirect hop (`MAX_REDIRECTS=5`), private/loopback/link-local/metadata IP blocking (`SSRFBlockedError`), `ResearchConfig.max_fetch_bytes` streaming cap (`1 MiB`), stdlib HTML readability extraction (`extraction.py`), and delimiter-safe `<untrusted_external_content>` prompt-injection wrapping (`test_ssrf_blocking_byte_caps_html_extraction_and_prompt_tags`).
  - [x] Source & citation tracker (`citations.py`) with duplicate URL collapsing, retrieval freshness metadata, numeric/polarity conflicting-claim flagging, and structured Markdown report export with inline `[n]` citations (`test_citation_dedup_conflict_detection_and_markdown_export`).
  - [x] Lightweight multi-format document parsers (`parsers.py`: Markdown, plain text, HTML, code/repo files, stdlib ZIP/XML fallback + optional `python-docx`/`openpyxl`/`python-pptx` for DOCX/XLSX/PPTX, and `pypdf`/`pdftotext` + bounded `pdftoppm+tesseract` OCR PDF fallback failing gracefully when binary tools are absent) (`test_multiformat_parsers_and_pdf_fallback`).
  - [x] Policy-safe ingestion (`ingestion.py`) & SQLite WAL FTS5 `DocumentIndexStore` (`indexing.py`, `documents.db`) enforcing `PathPolicy` protected/credential paths, symlink root containment, `excluded_paths` / `excluded_globs`, `max_index_file_mb` caps, hybrid BM25 + TF-IDF ranking, SHA-256 incremental skips, and `redact_secrets` scrubbing (`test_document_fts5_indexing_exclusions_and_path_policy`).
  - [x] Registered tools (`web_search`, `fetch_webpage`, `research_topic`, `index_documents`, `search_documents`) wired into `create_default_registry()`, `SafetyBroker`, `ResearcherAgent`, `ResearchConfig`, `sidr research query|fetch`, `sidr docs index|search|list|remove`, and `SettingsWindow.qml` / `ConfigStore.qml` (`test_research_config_broker_agent_and_cli_integration`, `qmllint`).
- **Known Limitations**:
  - Live external internet HTTP searches and fetches were verified via mocked `httpx.MockTransport` and DNS resolver hooks rather than live external network requests.
  - Document search uses zero-dependency SQLite FTS5 BM25 + TF-IDF lexical ranking rather than heavy neural/vector embeddings to stay within the 8 GB RAM / zero-idle-RAM budget; scanned PDF OCR requires optional `pdftoppm` and `tesseract` binaries (with max 4 OCR pages).
- **Evidence**: [`docs/PRIVACY.md`](docs/PRIVACY.md), [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md), [`services/tests/test_research_and_documents.py`](services/tests/test_research_and_documents.py)

### Routines, Reminders & Automation (`services/sidr_ai/automation/`, `AiDockPill.qml`, `SettingsWindow.qml`)
- **Status**: **Phase 9 Implemented + Unit-Tested (`7` tests) + Statically Checked**
- **Verified**:
  - [x] Authoritative SQLite WAL scheduler (`automation.db` in `scheduler.py`) storing `routines`, `routine_runs`, and `trigger_state` across restarts/reboots with `recover_interrupted_runs()`, retry tracking, one-time reminders (`at`), and `zoneinfo.ZoneInfo` / DST-aware recurring schedules (`every`, `daily`, `weekly`) (`test_sqlite_wal_persistence_and_reboot_recovery`, `test_timezone_aware_recurring_schedule_calculation`).
  - [x] One-time reminder completion (`enabled=false`, `next_run_at=NULL`, `COMPLETED`), redacted desktop notification hook (`notify-send`/D-Bus fallback), and strict disabled-routine non-execution (`test_one_time_reminder_completion_and_disabled_non_execution`).
  - [x] Conditional host/session triggers (`triggers.py`: `startup`, `battery_below`, `battery_above`, `calendar_due`, `task_event`) with boot-ID/cooldown deduplication and zero-idle-RAM `systemd --user` unit generation (`sidr-automation.service` + `sidr-automation.timer` running `sidr routines tick`) (`test_conditional_triggers_and_deduplication`, `test_morning_briefing_workflow_and_systemd_rendering`).
  - [x] Built-in `morning_briefing` workflow aggregating reminders, `TaskManager` tasks, `MemoryStore` notes, `DocumentIndexStore` stats, local `calendar.json`, and battery state (`test_morning_briefing_workflow_and_systemd_rendering`).
  - [x] Execution-time policy guard (`RoutineExecutor` in `routines.py`) reloading `ShellConfig` and enforcing `automation.enabled`, `safety.local_only`, `SafetyBroker` Tier 2 approval deferral (`approval_required`), and `EmergencyStopLatch` / `sidr stop` pauses without granting standing privileges (`test_execution_time_policy_rechecks_local_only_stop_and_tier2_approval`).
  - [x] `AutomationConfig` validation, `sidr routines list|add|remind|enable|disable|remove|run|tick|history|systemd-sync` CLI, backward-compatible `schedule-template`, `ConfigStore.qml`/`SettingsWindow.qml` Automation panel, and `AiDockPill.qml` `automation.*` event handling (`test_automation_config_and_cli_commands`, `qmllint`).
- **Known Limitations**:
  - Live `systemctl --user enable --now` execution and interactive D-Bus `notify-send` popups depend on an active desktop user session (`run_systemctl=False` and injected `notify_fn` verify unit rendering and notification delivery deterministically in `pytest`).
  - QML Settings Automation card and Dock Pill toast handlers were statically verified via `qmllint` rather than headless QML UI click tests.
- **Evidence**: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md), [`services/tests/test_automation_scheduler.py`](services/tests/test_automation_scheduler.py)

### Visual Intelligence & Presentation (`services/sidr_ai/visual/`, `VisualResponseCard.qml`, `SidrIslandPopup.qml`)
- **Status**: **Phase 10 Implemented + Unit-Tested (`5` tests) + Statically Checked**
- **Verified**:
  - [x] Strictly bounded Pydantic v2 visual models (`CardVisual`, `TableVisual`, `ChecklistVisual`, `ChartVisual`, `DiagramVisual`, `CodePreviewVisual`, `AnnotationVisual`, `VisualPayload`) enforcing row/point/node/line caps, non-empty `alt_text`, and mandatory `fallback_markdown` (`test_schema_validation_accessibility_and_bounds_enforcement`).
  - [x] Builders (`build_research_comparison_visual`, `build_task_plan_visual`, `build_diagnostics_visual`, `parse_visual_payload`) enforcing `redact_secrets()` across payloads (`test_secret_redaction_and_builders`).
  - [x] Deterministic Markdown (`export_visual_markdown`) and theme-aware XML-escaped SVG (`export_visual_svg`, dark & light modes) verified with `xml.etree.ElementTree` parsing across all 7 block types (`test_markdown_and_xml_escaped_svg_export_across_all_blocks`).
  - [x] `SidrAgentRunner` emitting `visual.rendered` JSONL events for diagnostics, task plans, and explicit visual responses (`test_agent_runner_emits_visual_rendered_jsonl_and_task_plan`), plus `sidr visual render|export` CLI supporting `PathPolicy`-checked exports (`test_sidr_visual_cli_render_and_export`).
  - [x] Native `VisualResponseCard.qml` (Compact + Expanded modes, theme tokens, keyboard focus navigation, `Accessible.*`, reduced-motion / low-resource gating, Export MD/SVG actions) wired into `AiDockPill.qml` (`visual.rendered`) and `SidrIslandPopup.qml` (`qmllint` exit `0`).
- **Known Limitations**:
  - Interactive QML click/keyboard rendering of `VisualResponseCard.qml` inside Quickshell (`wl-copy` clipboard piping, Overview vs Prompt card resize transitions) was verified statically with `qmllint` rather than headless QML GUI tests.
- **Evidence**: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md), [`services/tests/test_visual_intelligence.py`](services/tests/test_visual_intelligence.py)

### Developer Workspace (`services/sidr_ai/developer/`, `tools/developer.py`, `agents/coder.py`, `cli.py`)
- **Status**: **Phase 11 Implemented + Unit-Tested (`8` tests) + Statically Checked**
- **Verified**:
  - [x] Repository root & toolchain discovery (`workspace.py`: `.git`, `pyproject.toml`, `package.json`, `Cargo.toml`, `CMakeLists.txt`, `go.mod`, `.gitignore`, `PathPolicy` secret file & symlink-escape exclusion) (`test_workspace_discovery_gitignore_and_secret_exclusions`).
  - [x] Strict `AgentsConfig.allowed_project_roots` and `project_root` confinement across `SafetyBroker`, `ScopedAgentBroker`, and all `dev_*` tools (`test_allowed_project_roots_enforced_across_developer_tools`).
  - [x] Read-only Git inspection (`git_status`, `git_diff`, `git_log`, `git_branch_info`) with secret redaction, sensitive file omission, and `<untrusted_repo_content>` tagging (`test_readonly_git_inspection_redaction_and_untrusted_tags`).
  - [x] Tier 2 `SafetyBroker` approval gating with unified diff preview for `dev_git_branch` and `dev_git_commit` (`git_prepare_commit`), plus Tier 3 blocking on `git push --force`, `git reset --hard`, `--amend`, and destructive/protected branch deletion (`test_tier2_approval_gating_on_branch_and_commit_and_tier3_blocks`).
  - [x] Sandboxed test/build execution (`dev_run_tests` via `SandboxedShellExecutor`) parsing `pytest`/`unittest`/`cargo`/`go` results, redacting secrets, and blocking out-of-scope path arguments (`test_sandboxed_dev_run_tests_structured_output_and_failure_summary`).
  - [x] Diff code review (`dev_code_review`) detecting hardcoded secrets, missing tests, security-sensitive edits, and large hunks while emitting optional `VisualPayload` checklists & `visual.rendered` events (`test_code_review_findings_secret_detection_and_visual_payload`).
  - [x] `CoderAgent` tool integration (`CODER_PROFILE` + `ScopedAgentBroker`) and `sidr dev status|diff|test|review|commit` CLI (`test_coder_agent_scoped_execution_and_commit_approval_gate`, `test_sidr_dev_cli_subcommands`).
- **Known Limitations**:
  - Test runner count parsers cover `pytest`, `unittest`, `cargo test`, and `go test`; non-Python runner formats (e.g., `npm test`, `cargo`, `go`) were implemented by pattern matching and only `pytest` ran live inside `SandboxedShellExecutor` (`bwrap`) during automated testing.
- **Evidence**: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md), [`docs/TOOLS.md`](docs/TOOLS.md), [`services/tests/test_developer_workspace.py`](services/tests/test_developer_workspace.py)

### Observability, Screen Overlay & Release Readiness (`services/sidr_ai/observability/`, `ScreenAnnotationOverlay.qml`, `scripts/doctor.sh`)
- **Status**: **Phase 12 Implemented + Unit/E2E-Tested (`4` tests) + Statically Checked**
- **Verified**:
  - [x] Top-level `ConfigStore.qml` compatibility (`ProfileConfig`, `UpdatesConfig`, `PanelConfig.notification_sound_enabled`) eliminating fallback warnings when loading live `~/.config/ai-native-shell/config.json` (`test_config_store_qml_schema_with_profile_and_updates_loads_strictly`).
  - [x] Click-through Wayland screen overlay (`ScreenAnnotationOverlay.qml` with `WlrLayer.Overlay`, `ExclusionMode.Ignore`, `mask: Region {}`) supporting `pointer`, `box`, `arrow`, and `label` callouts via `screen.annotate`/`screen.clear` IPC & `sidr desktop annotate [--clear]`, respecting reduced-motion/`potatoMode`, redacting secrets, and clearing immediately on `sidr stop` (`qmllint`, `test_visual_payload_screen_annotation_ipc_and_sidr_doctor_health`).
  - [x] Observability subsystem (`services/sidr_ai/observability/diagnostics.py`: `collect_runtime_health()`, `check_sqlite_db()`) verifying `ShellConfig`, read-only WAL/FTS5 integrity for `memory.db`, `tasks.db`, `documents.db`, and `automation.db`, `SafetyBroker` HMAC/audit chain, `EmergencyStopLatch`, and desktop/voice backends via `sidr doctor` + non-blocking `scripts/doctor.sh` section 7.
  - [x] End-to-end release readiness tests (`test_e2e_release_readiness.py`) + real host measurements in `docs/PERFORMANCE.md` (`sidr --help` `227.6 ms`, `sidr ask --provider offline` `287.3 ms`, `sidr doctor` `1831.6 ms` / `86.8 MiB` RSS, initialized 4-DB SQLite footprint `550.5 KiB`).
- **Known Limitations**:
  - Pre-Phase-2 legacy entries in existing user `audit.jsonl` files written prior to hash chaining trigger a strict `audit_log` integrity warning in `sidr doctor` until rotated or cleared cleanly.
  - Interactive live Wayland rendering of `ScreenAnnotationOverlay.qml` (`screen.annotate` pixel positioning and visual ripple overlay) was verified statically with `qmllint` and IPC schema tests rather than automated screenshot diffing.
- **Evidence**: [`docs/PERFORMANCE.md`](docs/PERFORMANCE.md), [`docs/AI_SECURITY.md`](docs/AI_SECURITY.md), [`services/tests/test_e2e_release_readiness.py`](services/tests/test_e2e_release_readiness.py)

### Sidr Scout (`shell/modules/launcher`, `spotlight-search.py`)
- **Status**: **Implemented + Backend Integration-Tested + Desktop-Verified (Garuda host)**
- **Verified**:
  - [x] Backend file search (`spotlight-search.py --files`) and FX cache lookup (`--fx`) tested end-to-end with invalid-input recovery (`test_e2e_scout_search_backend_files_and_recovery`).
  - [x] Search backend latency (`77 ms` `--files`, `62 ms` `--fx`) and Quickshell IPC toggle round-trip (`97 ms` open+close) measured via `scripts/bench.sh`.
  - [x] QML launcher UI with Sidr Mochi avatar states verified interactively on Garuda desktop and statically checked with `qmllint`.
- **Unverified / Known Limitations**:
  - [ ] The CI QML suite covers pure theme, display classification, and lock-screen placement logic. Launcher keyboard navigation, drag-and-drop, and Quick Look rendering still lack automated UI coverage (manual verification only).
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
  - [ ] No automated headless QML / Wayland screenshot CI harness yet; interactive desktop canvas & drag behaviors were statically verified and live-reloaded on Garuda Wayland. CI tests pure QML logic only.
- **Evidence**: [`assets/screenshots/02-dynamic-notch-bento.png`](assets/screenshots/02-dynamic-notch-bento.png), [`assets/screenshots/03-mission-control.png`](assets/screenshots/03-mission-control.png), [`assets/screenshots/04-settings-hub.png`](assets/screenshots/04-settings-hub.png)

### Installer, SDDM Login Theme & Multi-Distro Support (`install.sh`, `integrations/sddm/sidr/`, `scripts/doctor.sh`)
- **Status**: **Theme Implemented + Qt6 Render-Verified (`qml6` preview) + Interactive Dependency Audit & `--dry-run` Verified; Live Root `sddm` Enablement Pending User `sudo`**
- **Verified**:
  - [x] Custom Qt6 SDDM theme ([`integrations/sddm/sidr/Main.qml`](integrations/sddm/sidr/Main.qml) + [`SidrBuddyAvatar.qml`](integrations/sddm/sidr/SidrBuddyAvatar.qml)) renders cleanly via `/usr/bin/qml6` with Sidr Mochi pop-out greeting animation, user personalization, session selector, and wallpaper blur (`preview.png`).
  - [x] Silent zero-boot-menu boot pipeline: official Liquid Glass icon ([`assets/icons/sidr.svg`](assets/icons/sidr.svg)), early `#070B14` Plymouth splash ([`assets/plymouth/sidr/`](assets/plymouth/sidr/sidr.plymouth)), opt-in `--silent-boot` setup in [`install.sh`](install.sh) (`timeout 0` / `GRUB_TIMEOUT_STYLE=hidden`, `plymouth` mkinitcpio hook, silent kernel parameters), and GPU-accelerated cursive `"Sidr"` reveal ([`shell/modules/boot/BootSplash.qml`](shell/modules/boot/BootSplash.qml), `sidr boot-preview` / `playBootAnimation` IPC) unloading to `0 MB` idle RAM.
  - [x] `./install.sh --dry-run`, `./install.sh --dry-run --with-wine --no-sddm`, `./install.sh --dry-run --no-deps`, `bash -n install.sh`, `./scripts/doctor.sh --fix --dry-run`, and `sidr doctor` (`71 OK | 2 WARN | 0 FIX`; `wine`, `winetricks`, `binfmt_misc`, `xdg-mime`, `Gio`, `breeze-icons`, and XDG `.exe` MIME active) verified on Garuda Linux.
- **Unverified / Known Limitations**:
  - [ ] Live boot through `sddm.service` -> `/usr/share/sddm/themes/sidr` is unverified until `sddm` is installed with `sudo` (`./install.sh --sddm-only`) and rebooted.
  - [ ] Clean-VM end-to-end installations on vanilla Arch, Fedora, Ubuntu, Debian, openSUSE, Void, and NixOS have **not** been executed in clean environments yet.
  - [ ] Live destructive `--uninstall` rollback was dry-run tested rather than run destructively against the live workstation.
- **Evidence**: [`integrations/sddm/sidr/preview.png`](integrations/sddm/sidr/preview.png), [`docs/INSTALLATION_TESTING.md`](docs/INSTALLATION_TESTING.md)

### Windows Apps (.exe) Compatibility Layer (`bin/hybrid-run`, `services/sidr_exe/`, `services/sidr_ai/exe_heal.py`, `scripts/setup-binfmt.sh`, `scripts/setup-winapps-vm.sh`)
- **Status**: **Implemented + Unit-Tested (`24` tests) + Live App Verified (`TLauncher 2.9382` & `Opera Air 140.0.6074.79` on Garuda Wayland)**
- **Verified**:
  - [x] Zero-AI static PE/import/overlay/SFX analyzer ([`services/sidr_exe/analyzer.py`](services/sidr_exe/analyzer.py)) detecting Inno Setup, NSIS, MSI, Store/MSIX/AppInstaller stubs, Chromium/ANGLE/Electron 7z-SFX bundles, DirectX 12/UWP Tier-2 requirements, Launch4j/JSmooth JAR overlays (with native `java -jar` fast-path), Microsoft/Adobe app recipes ([`services/sidr_exe/recipes.py`](services/sidr_exe/recipes.py)), and deterministic DLL-to-`winetricks` mapping.
  - [x] Interactive & GUI missing-runtime prompter/installer ([`services/sidr_exe/runtimes.py`](services/sidr_exe/runtimes.py)) verifying and installing `DXVK` (`~/.local/share/sidr/dxvk`), `VKD3D-Proton` (`~/.local/share/sidr/vkd3d`), `Wine Mono` (`~/.local/share/sidr/mono`), `7z`, `ttf-liberation`, and `wine` via TTY / `kdialog` / `zenity` with Happy Eyeballs `curl` fetching, safe tar extraction, and declined-prompt caching (`test_chromium_sfx_helper_skip_runtime_prompt_and_installer`).
  - [x] Tier-1 Shell Fast-Path ([`bin/hybrid-run`](bin/hybrid-run) & [`services/sidr_exe/manager.py`](services/sidr_exe/manager.py)) writing schema-versioned (`FASTPATH_SCHEMA=3`) atomic `.sidr-fastpath.env` caches (`WINEPREFIX`, `WINEARCH`, `WINEDLLOVERRIDES`, `EXE_MTIME`, `THEME_HASH`, `JAVA_TOOL_OPTIONS=-Dprism.order=sw -Dsun.java2d.d3d=false`, `DEFAULT_APP_ARGS=--no-sandbox --test-type --disable-gpu` for Chromium/Electron) with a 15-second `wineserver -p15` linger window (`0 MB` idle RAM afterward).
  - [x] Tier-1.5 Zero-VM MSIX / AppInstaller Unpacker ([`services/sidr_exe/msix_unpacker.py`](services/sidr_exe/msix_unpacker.py)) extracting embedded or local x64 `.msix`/`.appx`/`.msixbundle` packages with VFS mapping, `VCLibs` runtime bridging, and `.appinstaller` HTTP/HTTPS fetch directly into CoW prefixes (`<= 1024 MB`) for Tier-1 Wine launch before Tier-2 escalation (`test_tier15_msix_bundle_unpack_and_zero_vm_launch`, `test_msix_vfs_mapping_vclibs_bridge_and_appinstaller_https`, `test_exit_53_and_store_stub_never_propose_prune`).
  - [x] Tier-2 Low-Resource Hot-Snapshot Seamless Nano-VM ([`services/sidr_exe/vm_manager.py`](services/sidr_exe/vm_manager.py) & [`scripts/setup-winapps-vm.sh`](scripts/setup-winapps-vm.sh)) with `/proc/meminfo` + `potatoMode` auto-scaling (`512–768 MB` Nano `/gfx:RFX` vs `6–8 GB` Creative VirGL/Venus), `virtiofs` `~/Desktop`/`Documents`/`Downloads` mapping, `sidr-win-vm-*.desktop` Spotlight scanning, hot-snapshot wake + `xfreerdp3` RemoteApp streaming, and immediate `virsh destroy` `0 MB` idle teardown (`test_vm_hardware_scaling_virtiofs_desktop_and_zero_ram_teardown`).
  - [x] On-demand Wine prefix manager ([`services/sidr_exe/manager.py`](services/sidr_exe/manager.py)) with `WINEDLLOVERRIDES="mscoree,mshtml="`, read-only `wine-base` (`--setup-runtimes` pre-seeding), CoW provisioning (`cp --reflink=always` / hardlink + writable registry fallback), static TrueType system fonts (`font_version="4"`, `Liberation Sans` / `Noto Sans`, avoiding variable `.ttc` NPEs), `gdiplus` skipped under `skip_heavy_auto`, `L:\` home drive + `~/Desktop`/`Documents`/`Downloads` XDG symlinks + dotfile hiding, Dark/Light system theme `[Control Panel\Colors]` + ClearType/HiDPI `LogPixels` sync, `1024 MB` disk ceiling + LRU pruning (`0300`-safe `_make_tree_writable`), `7z` SFX extraction fallback (`test_installer_7z_extract_fallback_and_setup_runtimes`), and live desktop launch verification of `TLauncher 2.9382` under Wine/Hyprland.
  - [x] PE32/PE32+ header parser (`parse_pe_header`), `/exe` Scout filter, Dock `.exe` icon lookup, and `Run with hybrid-run` launcher integration verified via `spotlight-search.py` & `test_pe_header_quicklook_and_exe_search`.
  - [x] Non-destructive auto-heal diagnostic & `SafetyBroker` approval queuing (`test_exe_auto_heal_missing_dll_queues_and_executes_approval`, `test_prune_cleans_unreadable_dirs_and_nonzero_exit_never_prunes`) targeting Right-Dock AI Buddy Pill.
  - [x] Settings Hub **Windows (.exe)** tab, `install.sh --with-wine` (`wine`/`wine-gecko`/`winetricks`/`7z`/`ttf-liberation`/`wtype` + `hybrid-run --refresh`/`--setup-runtimes`), `scripts/doctor.sh` (`7z` + static TTF + `FASTPATH_SCHEMA=2`), `scripts/setup-binfmt.sh`, and `scripts/setup-winapps-vm.sh`.
- **Unverified / Known Limitations**:
  - [ ] Full Microsoft Office / Adobe Creative Cloud installer runs and live `sidr-win-hot.state` Windows LTSC VM boot depend on user-supplied proprietary installers, optional host DXVK/VKD3D-Proton/Mono packages, and a Windows LTSC ISO.

### Sidr Web Apps (`bin/sidr-webapp`, `bin/sidr-launch-webapp`, `services/sidr_ai/webapp.py`) & Unified Sidr Store (`services/sidr_store/`, `shell/modules/store/`)
- **Status**: **Implemented + Unit-Tested (`10` tests: `6` webapp + `4` store) + Statically Checked**
- **Verified**:
  - [x] Omarchy-style Web App installer (`sidr webapp install|list|remove`) resolving bare aliases (`whatsapp`, `figma.com`, arbitrary `https://` URLs), caching icons in `~/.local/share/sidr/webapp-icons/`, writing `~/.local/share/applications/sidr-webapp-<slug>.desktop` + executable `~/Desktop/<App Name>.desktop` (`StartupWMClass=sidr-webapp-<slug>`, `X-Sidr-WebApp=true`), Chromium `--app=` / Zen & Firefox `--new-window` fallback in `bin/sidr-launch-webapp`, Spotlight `"Install <Title> as Desktop App"` quick action, and **Remove Web App** in Spotlight & `DesktopContextMenu.qml` (`tests/test_webapp.py`).
  - [x] Unified Bento App Store backend ([`services/sidr_store/catalog.py`](services/sidr_store/catalog.py), [`services/sidr_store/installer.py`](services/sidr_store/installer.py), [`services/sidr_store/data/featured_catalog.json`](services/sidr_store/data/featured_catalog.json)) exposing `sidr store search|install|uninstall|library|launch` across Native Linux (`pacman`/`paru`/`yay`, `flatpak`), Windows `.exe`/MSIX/VM (`hybrid-run`, `<= 1024 MB` Tier-1 disk-cap check), and Web Apps (`sidr-webapp`) with streaming progress (`tests/test_sidr_store.py`).
  - [x] Liquid Glass Bento UI ([`shell/modules/store/StoreWindow.qml`](shell/modules/store/StoreWindow.qml), [`shell/modules/store/StoreAppCard.qml`](shell/modules/store/StoreAppCard.qml), [`shell/modules/store/StoreDetailDrawer.qml`](shell/modules/store/StoreDetailDrawer.qml)) loaded dynamically via `Loader` in [`shell/shell.qml`](shell/shell.qml) (completely unloaded on close for `0 MB` idle RAM), bound to `Super + Ctrl + S` in [`integrations/hyprland/keybinds.lua`](integrations/hyprland/keybinds.lua) (preserving `Super + Shift + S` for screenshot), and registered via [`integrations/applications/sidr-store.desktop`](integrations/applications/sidr-store.desktop) + Dock/Spotlight mappings (`qmllint` exit `0`).
- **Unverified / Known Limitations**:
  - [ ] Live `pacman`/`flatpak` package installs triggered from `StoreWindow` depend on interactive user `pkexec`/Polkit authentication and host network access.

---

## 3. Summary of Open Hardening Priorities

1. Clean-VM automated install/uninstall verification across Fedora, Ubuntu, Debian, and vanilla Arch.
2. Headless QtTest / QML component tests and Wayland screenshot coverage for Scout, Dock, Notch, and desktop drag states. Current CI covers pure theme, display-classification, and lock-screen-placement logic only.
3. Optional persistent Unix socket mode for sub-100ms AI turn cold starts if users opt into resident Python memory.
