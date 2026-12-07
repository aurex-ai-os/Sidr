# Sidr Declarative Skills & Complete MCP Client (Phase 7)

Sidr treats **Skills** (`SKILL.md`) as purely declarative guidance packs and **Model Context Protocol (MCP)** servers as untrusted capability providers gated behind `ToolRegistry`, `SafetyBroker`, `ShellConfig.safety.local_only`, `redaction.py`, and `EmergencyStopLatch`.

---

## 1. Formalized Declarative Skills (`services/sidr_ai/skills/`)

### Module Architecture
- **`services/sidr_ai/skills/validation.py`**:
  - Parses YAML frontmatter (`name`, `version`, `description`, `tags`, `triggers`, `declared_tools`, `source`) using a pure-stdlib parser without loading entire directories into context.
  - Detects malformed manifests (unclosed `---`, unclosed brackets/quotes, invalid keys/types, missing required fields under strict validation).
  - Detects conflicts via `detect_skill_conflicts()`: `duplicate_name`, `instruction_conflict` (opposing polarities such as `"Always use ..."` vs `"Never use ..."`), and `trigger_overlap`.
  - **Strict Non-Escalation Guarantee**: Any frontmatter directive attempting to elevate privileges (`auto_approve`, `bypass_safety`, `bypass_broker`, `tier_override`, `max_autonomous_tier`, `skip_approval`, `allow_tier3`, wildcard `*` in `declared_tools`) is rejected (`escalation_blocked=True`). `declared_tools` is strictly informational/advisory and never mutates `SafetyBroker`.
- **`services/sidr_ai/skills/installer.py`**:
  - Safely installs, updates (`--overwrite`), removes, and enables/disables skill bundles under `~/.local/share/sidr/skills/` (or `integrations.skills_dir`).
  - Uses `PathPolicy` (`paths.py`) canonical containment + tree inspection to block path-traversal identifiers (`../`), protected system roots, and symlinks inside bundles pointing outside the source root.
  - Persists enable/disable toggles cleanly in `ShellConfig.integrations.disabled_skills`.
- **`services/sidr_ai/skills/loader.py`** (+ backward-compatible `services/sidr_ai/skills.py` shim):
  - Progressive index (`build_index_prompt()`) stays `<1,000` tokens across active enabled valid skills and loads full markdown bodies (`load_matched_bodies()`) strictly on query match.

### CLI Usage (`sidr skills`)
```bash
sidr skills list [--all] [--skills-dir PATH]
sidr skills inspect <name>
sidr skills install <source_dir> [--dest-dir PATH] [--overwrite]
sidr skills remove <name>
sidr skills validate [<path>]
sidr skills enable <name>
sidr skills disable <name>
```

---

## 2. Complete MCP Client & Bridge (`services/sidr_ai/mcp/`)

### Module Architecture
- **`services/sidr_ai/mcp/client.py`**:
  - Full JSON-RPC 2.0 MCP client implementing `initialize` handshake, `notifications/initialized`, paginated `tools/list`, `tools/call`, and `ping`.
  - **`stdio` Transport (`McpStdioTransport`)**: Spawns child servers on demand in a separate session (`start_new_session=True`), uses `scrubbed_subprocess_env()` to strip host LLM/cloud secrets (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, etc.), captures bounded stderr via `os.memfd_create` without pipe deadlocks, tracks active PIDs in `TrackedProcessRegistry`, enforces `timeout_s`, and tears down process groups immediately after discovery/call (maintaining `0 MiB` idle RAM).
  - **`streamable-http` / `sse` Transport (`McpHttpTransport`)**: Supports remote HTTP JSON/SSE responses and `Mcp-Session-Id` headers with bounded timeouts.
- **`services/sidr_ai/mcp/permissions.py`**:
  - Blocks non-loopback `streamable-http` / `sse` MCP servers whenever `ShellConfig.safety.local_only=True` (`blocked_by_local_only`).
  - Enforces per-server `allowed_tools` / `blocked_tools` policies.
  - Computes authoritative `effective_tool_tier()` defaulting to `ActionTier.IMPACTFUL` (Tier 2 HITL approval required unless explicitly trusted lower in config; Tier 3 forbidden).
  - Redacts secrets in outbound HTTP MCP tool arguments and audit logs via `redaction.py`.
- **`services/sidr_ai/mcp/manager.py`**:
  - Loads server definitions from `ShellConfig.integrations.mcp_servers` and optional `~/.config/sidr/mcp.json`.
  - Isolates broken/crashing/malformed MCP servers (retried up to `max_reconnects`) so `SidrAgentRunner` and healthy sibling servers stay operational.
  - Dynamically constructs Pydantic v2 parameter models from MCP `inputSchema` and registers allowed tools into `ToolRegistry` as `mcp.<server>.<tool>`, routing every invocation (including Pydantic AI V2 `Tool.from_schema` calls) exclusively through `SafetyBroker` and `EmergencyStopLatch`.

### CLI & Settings UI (`sidr mcp` + `SettingsWindow.qml`)
```bash
sidr mcp list
sidr mcp status
sidr mcp tools [--server NAME]
sidr mcp enable <name>
sidr mcp disable <name>
sidr mcp test <name>
```
Configure servers in `~/.config/ai-native-shell/config.json` under `integrations.mcp_servers` (or `~/.config/sidr/mcp.json`) and manage enable/disable toggles live under **Settings -> Services & AI -> Skills & MCP Integrations**.
