# Sidr System Architecture

> Comprehensive technical architecture explaining how Sidr (`ai-native-shell`) operates from desktop login through compositor event handling, shell rendering, Sidr Scout search, AI orchestration, safety gating, and rollback.

For a quick directory cheat sheet and IPC method index, see [docs/architecture.md](architecture.md).

---

## 1. End-to-End Request & Event Flow

When a user logs into a Hyprland session (`Hyprland -c ~/.config/hypr/hyprland.lua`), Hyprland spawns `quickshell -p shell/shell.qml`. The QML shell stays resident as an unprivileged Wayland layer-shell client (`573.8 MiB` RSS measured on desktop). The Python AI service (`services/sidr_ai`) is invoked **on demand** per CLI/panel request (`0 MiB` idle Python RAM) and exits cleanly after emitting structured JSON events to Quickshell via IPC.

```mermaid
flowchart TD
    User["User Desktop Session (Wayland / Hyprland)"] -->|"Window, Workspace, Keybind Events"| Hypr["Hyprland Compositor and Lua Config"]
    User -->|"Shortcuts, Pointer, Drag-and-Drop"| QML["Quickshell UI Layer (shell/shell.qml)"]

    Hypr -->|"Native Hyprland IPC + sidr-minimize Plugin"| QML
    QML -->|"Live ShellState JSON + IPC Handlers"| QMLPanel["Panel, Notch, Dock, Control Center, Scout"]

    QMLPanel -->|"sidr ask / approve / convo CLI"| CLI["Python CLI Entry (services/sidr_ai/cli.py)"]
    ExtAgents["External Coding Agents (Claude, Gemini, OpenCode Hooks)"] -->|"sidr agent-event JSON"| CLI

    CLI --> Router["Provider Router (router.py / omniroute.py)"]
    CLI --> Agent["AI Runtime (SidrAgentRunner in agent.py)"]
    Agent -->|"Headers + Matched Body"| Skills["SkillLoader (skills.py)"]
    Agent -->|"Read / Append (~/.local/share/sidr)"| Memory["Memory & ConversationStore (memory.py / conversations.py)"]

    Agent -->|"Every Tool Call"| Broker["SafetyBroker (broker.py)"]
    Broker -->|"Tier 0 / Tier 1 Allowed"| Exec["Typed Local Execution"]
    Broker -->|"Tier 2 Queued + SHA-256 Args Digest"| Queue["Pending Approval Store + Snapshot + Unified Diff"]
    Broker -->|"Tier 3 Pattern or System Path"| Blocked["PermissionError (Strictly Blocked)"]

    Queue -->|"quickshell ipc call shell handleAiAgentEvent"| QMLNotch["Dock & Dynamic Notch Approval Card"]
    QMLNotch -->|"Approve / Deny (sidr approve)"| Broker
    Broker -->|"Digest Verified -> Snapshot -> Execute -> Audit JSONL"| Exec
```

---

## 2. Lifecycle: Login to Executed AI Action

1. **Session Startup**:
   - Hyprland loads `~/.config/hypr/hyprland.lua` (which sources modular configs under `integrations/hyprland/`: `appearance.lua`, `input.lua`, `keybinds.lua`, `rules.lua`, `plugins.lua`), optionally loads the C++ `libsidr-minimize.so` plugin, and starts `quickshell -p shell/shell.qml`.
   - QML loads configuration and persists user settings via `ShellConfig` (`ai_shell.config` schema).
2. **Search & Action Initiation (`Sidr Scout`)**:
   - Pressing the launcher shortcut calls `IpcHandler.openLauncher()`.
   - Local file and content queries shell out asynchronously to `integrations/hyprland/scripts/spotlight-search.py` (`--files`, `--fx`), while installed desktop entries, math, clipboard, and quick actions are resolved via QML/JS engines.
   - AI-mode prompts inside Scout or the Dock AI Drawer invoke `scripts/sidr ask ...`.
3. **Model Routing & Context Assembly**:
   - `ProviderRouter.resolve()` selects among explicit provider overrides, `OmniRoute` (`http://127.0.0.1:20128/v1`), direct API keys (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`), local Ollama (`127.0.0.1:11434`), or deterministic `offline` diagnostics.
   - `SidrAgentRunner.build_system_prompt()` merges curated persistent memory (`MemoryStore`), lightweight `SKILL.md` frontmatter headers (`SkillLoader`), and only full bodies matching the current query.
4. **Safety Interception (`SafetyBroker`)**:
   - Every tool invocation (`read_file`, `list_dir`, `write_file`, `edit_file`, `run_shell`, `notify`, `copy_clipboard`, `set_wallpaper`) passes through `SafetyBroker.classify_tool()`.
   - Tier 3 destructive commands (`sudo`, `doas`, `rm -rf /`, `mkfs`, `dd of=/dev/`) and protected system prefixes (`/etc`, `/usr`, `/boot`, `/var`, `/root`) raise `PermissionError` immediately.
   - Tier 2 (or Tier 1 under `ApprovalStrictness.STRICT`) computes a SHA-256 `args_digest`, queues a `DeferredToolRequest` JSON file under `~/.local/share/sidr/approvals/`, and notifies Quickshell via `handleAiAgentEvent`.
5. **Human Approval & Audited Resumption**:
   - The Dock/Notch displays the summary and unified diff preview (`build_unified_diff`).
   - Clicking **Approve** runs `sidr approve <request_id>`. Both `SafetyBroker.resolve_approval()` and `SidrAgentRunner.resume_deferred()` re-verify `args_digest` via `verify_request_integrity()`.
   - On success, `create_snapshot()` preserves the prior file state before file edits, the tool executes once, and every step (`snapshot`, `approval_queued`, `approval_granted`, `tool_executed`) is appended to `~/.local/share/sidr/audit/audit.jsonl` with API keys/tokens redacted.

---

## 3. Component Boundaries & Responsibilities

| Component | Owns | Does Not Own | Primary Inputs | Primary Outputs | Dependencies | Failure Behavior | How Tested |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Quickshell UI** (`shell/shell.qml`, `modules/*`) | Wayland layer surfaces, animations, visual chrome, IPC endpoints (`34` handlers) | Destructive OS mutations, raw LLM API calls, root privilege escalation | Hyprland IPC events, PipeWire/MPRIS/PAM, JSON events from `sidr` | Wayland surfaces, `sidr` CLI calls, compositor dispatches | Quickshell 0.3.2, Qt 6.12, Hyprland | Missing optional services degrade gracefully; shell reload recovers state | `qmllint` static check + live compositor interaction (manual) |
| **Dock & Dynamic Notch** (`shell/modules/dock`, `panel`) | Pinned/running apps, genie minimize trigger, live agent activity pill, inline approval card | Tool classification, diff generation, file snapshotting | `Hyprland` toplevels, `handleAiAgentEvent` JSON payloads | Window focus/minimize commands, `sidr approve` triggers | `libsidr-minimize.so` (optional), Quickshell Wayland | Falls back from Genie plugin to `special:minimized` workspace | Manual desktop verification + event payload parsing |
| **Sidr Scout** (`shell/modules/launcher`, `spotlight-search.py`) | Instant app/file/FX/command palette UI, boolean/extension/date query filters, Mochi avatar states | Persistent conversation DB, model safety enforcement | User keystrokes, `$HOME` filesystem (`fd`/`rg`), desktop files | Launched apps, file opens, AI drawer handoff | `fd`/`rg` (optional fast backend), Python 3 | Falls back cleanly / returns valid JSON `[]` on error | Integration & recovery test (`test_e2e_scout_search_backend_files_and_recovery`) + benchmark |
| **AI Runtime** (`services/sidr_ai/agent.py`, `router.py`, `omniroute.py`) | Provider cascade, Pydantic AI tool wiring, context compaction, `safe_code_mode_eval` | Unmediated disk/shell writes bypassing `SafetyBroker` | User prompt, conversation history, API keys / local endpoints | Streamed tokens, structured `DeferredToolRequests`, stdout/IPC events | `pydantic-ai-slim`, `httpx`, Ollama / OmniRoute (optional) | Falls back down provider chain to `offline` deterministic diagnostics | Mocked Pydantic AI & router unit/integration tests |
| **Background Agents & Planner** (`services/sidr_ai/runtime/task_manager.py`, `planner.py`, `services/sidr_ai/agents/`) | Multi-step plan decomposition (`TaskPlanner`), SQLite WAL checkpoint lifecycle (`TaskManager`), bounded `asyncio` execution (`BackgroundAgentManager`), least-privilege specialists (`Researcher`, `Coder`, `Organizer`) | Elevating privileges above `SafetyBroker`, bypassing `EmergencyStopLatch`, dumping unrelated user memory | Task goals, `AgentsConfig` (`max_concurrent=2`, `max_steps_per_task=12`, `allowed_project_roots`), `SafetyBroker` policy | Ordered `TaskStep` checkpoints, `agent.*` JSONL/IPC progress events, scoped tool execution | `TaskManager`, `SafetyBroker`, `ScopedAgentBroker`, `TrackedProcessRegistry` | Recovers interrupted in-flight tasks cleanly on startup (`recover_interrupted_tasks()`); kills child process groups on cancel/`EmergencyStopLatch` | `test_background_agents.py` (7 unit/E2E tests) |
| **Web Research & Document Intelligence** (`services/sidr_ai/research/`, `services/sidr_ai/documents/`) | Pluggable web search (`searxng`, `duckduckgo`, `brave`), SSRF-safe/byte-capped `safe_fetch_url`, `untrusted_external_content` HTML extraction, `CitationTracker`, multi-format parsers (`md`/`code`/`html`/`docx`/`xlsx`/`pptx`/`pdf`), SQLite WAL FTS5 `DocumentIndexStore` | Bypassing `safety.local_only`, SSRF to private/metadata IPs, indexing `.ssh`/`.env`/excluded paths, GPU vector embeddings | `ResearchConfig`, `PathPolicy`, `SafetyBroker` policy, local documents & queries | Cited Markdown reports, hybrid BM25 + TF-IDF hits, scrubbed FTS5 chunks (`documents.db`), `sidr research`/`sidr docs` CLI | `httpx`, Python `sqlite3` FTS5, stdlib XML/HTML parsers (optional `pypdf`/`pdftotext`/`tesseract`) | Blocks external web calls cleanly when `local_only=True`; fails gracefully when optional PDF/OCR tools are absent | `test_research_and_documents.py` |
| **Routines, Reminders & Automation** (`services/sidr_ai/automation/`) | SQLite WAL scheduler (`AutomationScheduler`, `automation.db`), `ZoneInfo` recurrence math, conditional triggers (`startup`, `battery_below`, `battery_above`, `calendar_due`, `task_event`), `systemd --user` timer sync (`sidr-automation.timer` invoking `sidr routines tick`), built-in `reminder`, `morning_briefing`, `scheduled_research` & custom routines, execution-time `SafetyBroker` guard | Granting standing future privileges, bypassing `safety.local_only`, overriding `EmergencyStopLatch`, or executing Tier 2+ tools unapproved | `AutomationConfig`, `ShellConfig` live policy, `SafetyBroker`, `TaskManager`/`MemoryStore`/`DocumentIndexStore`/`calendar.json` (read-only), sysfs triggers | Scheduled executions, run history (`routine_runs`), `automation.*` JSONL/IPC events, `approval_required` cards on Tier 2+, `notify-send`/D-Bus desktop notifications, `sidr routines` CLI | Python stdlib (`sqlite3`, `zoneinfo`, `shlex`), optional `systemctl --user`, `notify-send`/D-Bus | Recovers interrupted `RUNNING` rows on startup (`recover_interrupted_runs()`), pauses active runs on `sidr stop`, backs off retries without burning completed one-shots | `test_automation_scheduler.py` (`7` unit/E2E tests) |
| **Visual Intelligence & Presentation** (`services/sidr_ai/visual/`, `shell/modules/dock/VisualResponseCard.qml`) | Pydantic v2 bounded visual blocks (`card`, `table`, `checklist`, `chart`, `diagram`, `code`, `annotation`), secret-redacted builders (research comparisons, task plans, diagnostics), accessible `fallback_markdown`, theme-aware XML-escaped SVG & Markdown exporters, `visual.rendered` JSONL/IPC events, compact/expanded QML cards with reduced-motion support | Heavy external charting/graph libraries, unredacted secret leaks, or visual-only responses without `fallback_markdown` | `SidrAgentRunner`, `CitationTracker`, `TaskRecord`, diagnostics, `ConfigStore` theme/motion tokens | `visual.rendered` events, standalone `.md`/`.svg` exports (`sidr visual render|export`), interactive Dock/Island cards | `pydantic` v2, Python stdlib `xml.sax.saxutils`, QtQuick `VisualResponseCard.qml` | Enforces row/node/point/line caps via Pydantic validation; falls back cleanly to plain Markdown in CLI/voice views | `test_visual_intelligence.py` (`5` unit/E2E tests) |
    - **Developer Workspace** (`services/sidr_ai/developer/`, `tools/developer.py`, `agents/coder.py`) | Project root & toolchain discovery (`.git`, `pyproject.toml`, `package.json`, `Cargo.toml`, `CMakeLists.txt`, `go.mod`, `.gitignore`), `PathPolicy` + `AgentsConfig.allowed_project_roots` confinement, Tier 0 Git inspection (`status`, `diff`, `log`, `branch`) with `<untrusted_repo_content>` tagging, Tier 2 approval-gated branch/commit workflows (`git_prepare_commit` diff preview -> `dev_git_commit`/`dev_git_branch`), `SandboxedShellExecutor` test/build runner, structured diff code review + `VisualPayload` findings, and `sidr dev` CLI | Bypassing `SafetyBroker` approvals, accessing paths outside `project_root`/`allowed_project_roots`, leaking `.env`/credential files, or permitting `git push --force`, `git reset --hard`, or `git branch -D` | `AgentsConfig.allowed_project_roots`, `PathPolicy`, `SafetyBroker`, `SandboxedShellExecutor`, repository files/diffs | Redacted Git diffs/statuses, structured test pass/fail reports, pre-commit unified diffs, `CodeReviewReport` Markdown & `visual.rendered` payloads, `sidr dev` CLI JSON | `git` CLI, `SandboxedShellExecutor`, `SafetyBroker`, `visual.builders`, `CoderAgent` | Blocks out-of-scope roots, force-push, hard reset, amend, and protected branch deletion (`Tier 3`); requires Tier 2 approval before committing or mutating branches | `test_developer_workspace.py` (`8` unit/E2E tests) |
| **Screen Annotation Overlay** (`shell/modules/dock/ScreenAnnotationOverlay.qml`, `services/sidr_ai/events.py`) | Transparent click-through Wayland `PanelWindow` (`WlrLayer.Overlay`, `mask: Region {}`) rendering bounded `pointer`, `box`, `arrow`, and `label` callouts with auto-expiry, reduced-motion/`potatoMode` compliance, and `sidr desktop annotate [--clear]` CLI | Grabbing keyboard/pointer focus, blocking underlying desktop clicks, reading screen pixels, or persisting callouts past `EmergencyStopLatch` | `screen.annotate`, `screen.clear`, `stopped: true` JSONL & Quickshell IPC events, `ConfigStore` tokens | Bounded visual pointer/box/arrow/label overlays (`0` timers & `visible: false` when empty) | Quickshell Wayland (`WlrLayershell`), `Tokens`, `events.py`, `EmergencyStopLatch` | Blocked immediately by `sidr stop` (clearing all visible annotations); clamped coordinates & TTL prevent stuck UI | `qmllint` + `test_e2e_release_readiness.py` |
| **Observability & Diagnostics** (`services/sidr_ai/observability/`, `scripts/doctor.sh`) | Read-only SQLite WAL/integrity health checks (`memory.db`, `tasks.db`, `documents.db`, `automation.db`), strict `ShellConfig` validation diagnostics (including `ConfigStore.qml` `profile`/`updates`/`notification_sound_enabled`), HMAC `audit.jsonl` chain verification, `sidr doctor` JSON CLI, and non-blocking `scripts/doctor.sh` integration | Mutating user config, creating empty DB files during health probes, or failing environment checks when optional AI dependencies are absent | `~/.config/ai-native-shell/config.json`, `~/.local/share/sidr/*.db`, `SafetyBroker`, host binaries/portals/PipeWire | Structured `sidr doctor` health JSON & `doctor.sh` `[OK]`/`[WARN]`/`[FIX]` reports | `sqlite3` read-only URI mode, `ai_shell.config`, `SafetyBroker`, `computer_use`, `voice` | Reports explicit issues cleanly (`config_valid`, DB schema/integrity, audit chain, stop latch) without crashing or auto-mutating | `test_e2e_release_readiness.py` + `./scripts/doctor.sh` |
| **Safety Broker** (`services/sidr_ai/broker.py`, `ai_shell/config.py`) | Tier 0–3 classification, Tier 3 blocklists, SHA-256 `args_digest`, snapshots, JSONL audit log | Interactive UI rendering, remote LLM networking | Tool name + arguments, `ApprovalStrictness`, resolved approvals | `DeferredToolRequest` JSON, snapshot backups, redacted audit entries | Python stdlib + `ai_shell.config` | Tampered digests mark `invalidated`; invalid config raises/falls back cleanly | Security & E2E tests (`test_security_*`, `test_config.py`) |
| **Approval System** (`DeferredToolRequest`, Notch Card, `cli.py`) | Pending queue (`~/.local/share/sidr/approvals/`), unified diff preview, one-shot approve/deny CLI | Autonomous execution of Tier 2 actions without human action | Queue JSON + user Approve/Deny decision | Resumed single tool call or `approval_denied` audit entry | `SafetyBroker`, Quickshell IPC | Missing/already-resolved/tampered IDs return `ok: false` and never execute | Unit & adversarial tampering tests (`test_security_tampered_approval_parameters_invalidated`) |
| **Memory & Conversations** (`memory.py`, `conversations.py`) | `MEMORY.md` / `USER.md`, multi-turn conversation JSON files, secret redaction | Sensitive token storage (secrets are regex-redacted) | Explicit user memories, chat turns, active conversation switches | Prompt context excerpts (capped char budgets), redacted logs | Local filesystem (`~/.local/share/sidr`) | Corrupted JSON / missing files reset gracefully without crash | Unit & redaction security tests |
| **Skills Engine** (`skills.py`, `~/.config/sidr/skills`) | Frontmatter discovery (`SKILL.md`), bounded prompt index, keyword/tag body activation | Elevating AI privileges or bypassing `SafetyBroker` | Skill markdown files (`<= 2600` chars index), user query | Matched skill instructions injected into system prompt | Local filesystem | Malformed YAML frontmatter ignored; malicious instructions still gated by broker | Unit + security test (`test_security_malicious_skill_cannot_bypass_tier3_or_scope`) |
| **Installer & Doctor** (`install.sh`, `scripts/doctor.sh`) | Distro detection, dependency commands, config symlinking with backups, `--uninstall`, diagnostics | Modifying `/etc` root system units silently (`sudo` only during explicit package install) | CLI flags (`--dry-run`, `--deps-only`, `--config-only`, `--uninstall`) | Symlinked Hyprland/QML config, timestamped backups, health summary | `bash`, OS package manager (`pacman`, `dnf`, `apt`, etc.) | Non-zero exit on root execution (`EUID == 0`), retry prompts on package failure | `--dry-run`, `bash -n`, `doctor.sh` (`Garuda` verified; other distros untested live) |
| **Hyprland Integration** (`integrations/hyprland/*`, `plugins/sidr-minimize`) | WM look/feel, Lua keybinds, window rules, custom C++ genie minimize plugin | Desktop widget layout, AI conversation state | Keyboard/mouse compositor bindings, compositor config reload | Window transforms, IPC triggers (`quickshell ipc call`) | Hyprland `v0.57.2`, C++ toolchain for plugin | `Hyprland -c ... --verify-config` catches syntax errors; plugin optional | `Hyprland --verify-config` (`config ok` on host) |

---

## 4. Storage & State Layout

All runtime AI and backup state stays in standard XDG paths under the user's home directory:

| Purpose | Path | Guarantees |
| :--- | :--- | :--- |
| **Shell Configuration** | `~/.config/ai-native-shell/config.json` | Validated by `ai_shell.config.load_config()` (including `ConfigStore.qml` `profile`, `updates`, and `panel.notification_sound_enabled`); preserved across `--uninstall` |
| **Provider Secrets** | `~/.config/sidr/secrets.env` | Read locally by `load_secrets_env()`; masked before writing audit, memory, or conversation logs |
| **Approvals & Snapshots** | `~/.local/share/sidr/approvals/`, `snapshots/` | Integrity-hashed with SHA-256 `args_digest`; pre-edit copies saved before mutation |
| **Audit Trail** | `~/.local/share/sidr/audit/audit.jsonl` | Append-only JSONL recording queue, grant/deny, tamper detection, snapshot, and execution events |
| **Conversations & Memory** | `~/.local/share/sidr/conversations/`, `memory.db` | Atomic writes for chat sessions; SQLite WAL FTS5 memory with secret scrubbing |
| **Document Intelligence Index** | `~/.local/share/sidr/documents.db` | SQLite WAL + FTS5 porter index with `PathPolicy`, exclusions, file caps & secret redaction |
| **Background Tasks & Checkpoints** | `~/.local/share/sidr/tasks.db` | SQLite WAL lifecycle & step checkpoints enabling restart recovery & safe step retries |
| **Automation & Reminders** | `~/.local/share/sidr/automation.db`, `~/.config/systemd/user/sidr-automation.*` | SQLite WAL authoritative schedules, trigger deduplication & run history (`0 MiB` idle RAM via `systemd --user` tick) |
| **Installer Backups** | `~/.local/state/ai-native-shell/backups/<YYYYMMDD-HHMMSS>/` | Timestamped pre-install config snapshots with rollback manifest |
