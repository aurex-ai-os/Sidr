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
| **Shell Configuration** | `~/.config/ai-native-shell/config.json` | Validated by `ai_shell.config.load_config()`; preserved across `--uninstall` |
| **Provider Secrets** | `~/.config/sidr/secrets.env` | Read locally by `load_secrets_env()`; masked before writing audit, memory, or conversation logs |
| **Approvals & Snapshots** | `~/.local/share/sidr/approvals/`, `snapshots/` | Integrity-hashed with SHA-256 `args_digest`; pre-edit copies saved before mutation |
| **Audit Trail** | `~/.local/share/sidr/audit/audit.jsonl` | Append-only JSONL recording queue, grant/deny, tamper detection, snapshot, and execution events |
| **Conversations & Memory** | `~/.local/share/sidr/conversations/`, `memory/` | Atomic writes for chat sessions; regex secret scrubbing (`redact_secrets`) on append |
| **Installer Backups** | `~/.local/state/ai-native-shell/backups/<YYYYMMDD-HHMMSS>/` | Timestamped pre-install config snapshots with rollback manifest |
