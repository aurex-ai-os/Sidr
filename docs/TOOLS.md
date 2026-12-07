# Sidr Tool Registry & Execution Pipeline

> Architecture and contract for Sidr's centralized `ToolRegistry` (`services/sidr_ai/tools/`), enforcing typed argument schemas, canonical path validation, and mandatory `SafetyBroker` mediation.

---

## 1. Single Enforcement Invariant

Every Sidr AI tool — whether invoked directly by Python code (`execute_tool`), triggered by local intent rules, or called dynamically by Pydantic AI V2 (`Agent`) — executes **exclusively** through `SafetyBroker.execute_tool()` -> `ToolRegistry`. No tool module is bound to `Agent` with raw I/O or shell callbacks bypassing policy checks.

---

## 2. Module Layout (`services/sidr_ai/tools/`)

| Module | Purpose |
| :--- | :--- |
| [`schemas.py`](../services/sidr_ai/tools/schemas.py) | `ToolSpec`, `ToolExecutionContext`, and strict Pydantic v2 parameter models (`SystemDiagnosticsArgs`, `ReadFileArgs`, `WriteFileArgs`, `EditFileArgs`, `CodeEvalArgs`, `RunShellArgs`) |
| [`registry.py`](../services/sidr_ai/tools/registry.py) | `ToolRegistry`, `create_default_registry()`, schema JSON export (`schemas_json()`), argument validation, risk dispatch, and dynamic `Tool.from_schema` binding (`to_pydantic_tools()`) |
| [`filesystem.py`](../services/sidr_ai/tools/filesystem.py) | `read_file`, `write_file`, `edit_file`, `build_unified_diff` — canonicalized via `PathPolicy` before risk classification and execution, with pre-write atomic snapshots |
| [`shell.py`](../services/sidr_ai/tools/shell.py) | `run_shell` — structured inspection via `inspect_shell_command()` and execution via `SandboxedShellExecutor` (`bwrap` / confined subprocess fallback) |
| [`system.py`](../services/sidr_ai/tools/system.py) | `system_diagnostics` — Tier 0 CPU, memory, uptime, disk, GPU & Hyprland telemetry |
| [`developer.py`](../services/sidr_ai/tools/developer.py) | `code_eval`, `safe_code_mode_eval` plus Phase 11 Developer Workspace tools (`dev_workspace_info`, `dev_git_status`, `dev_git_diff`, `dev_run_tests`, `dev_code_review`, `dev_git_branch`, `dev_git_commit`) confined to `project_root` and `AgentsConfig.allowed_project_roots` |

---

## 3. Built-In Tool Catalog

| Tool | Category | Default / Dynamic Tier | Policy Notes |
| :--- | :--- | :--- | :--- |
| `system_diagnostics` | `system` | Tier 0 (`READ_ONLY`) | Read-only telemetry; audited on every call |
| `code_eval` | `developer` | Tier 0 (`READ_ONLY`) | AST node + builtin whitelist only; no imports, attribute access, or I/O |
| `dev_workspace_info` | `developer` | Tier 0 / Tier 3 | Discovers repo markers, languages, test/build toolchains & safe files; enforces `PathPolicy`, `.gitignore`, and `allowed_project_roots` |
| `dev_git_status` | `developer` | Tier 0 / Tier 3 | Read-only `git status` confined to `project_root` with secret scrubbing and `<untrusted_repo_content>` wrapping |
| `dev_git_diff` | `developer` | Tier 0 / Tier 3 | Read-only `git diff` omitting credential hunks, scrubbing secrets, and blocking sensitive file targets (Tier 3) |
| `dev_run_tests` | `developer` | Tier 1 / Tier 2 / Tier 3 | Runs workspace tests/linters/builds inside `SandboxedShellExecutor` with cwd confinement, scrubbed env, and structured pass/fail parsing |
| `dev_code_review` | `developer` | Tier 0 / Tier 3 | Analyzes repo diffs for secret leaks, missing tests, security risk areas, and large hunks; optionally emits `VisualPayload` checklists |
| `dev_git_branch` | `developer` | Tier 0 / Tier 2 / Tier 3 | Lists branches (Tier 0); queues Tier 2 approval for branch creation or safe deletion; blocks `-f`/`-D`/protected branch deletes (Tier 3) |
| `dev_git_commit` | `developer` | Tier 2 / Tier 3 | Previews unified diff + staged summary (`git_prepare_commit`) for Tier 2 approval before committing; blocks `--amend`, `--force`, and secret/credential leaks (Tier 3) |
| `read_file` | `filesystem` | Tier 0 / Tier 2 / Tier 3 | Resolves symlinks & `../`; blocks credential files & strict system roots (Tier 3); gates `/etc`, `/usr`, `/var` reads (Tier 2) |
| `write_file` | `filesystem` | Tier 2 / Tier 3 | Resolves symlinks & `../`; blocks protected roots & dotfiles (Tier 3); snapshots target before atomic rename |
| `edit_file` | `filesystem` | Tier 2 / Tier 3 | Same path & snapshot guarantees as `write_file` |
| `run_shell` | `shell` | Tier 0 / Tier 1 / Tier 2 / Tier 3 | `shlex`-parsed inspection of wrappers, env vars, control operators, flags (`rg --pre`, `fd -x`), and path args |

---

## 4. Pydantic AI Dynamic Binding & Non-Local Redaction

`SidrAgentRunner.build_pydantic_agent()` binds `self.broker.registry.to_pydantic_tools(redact_output=not is_local_cand)`.

- Before each invocation: `broker.ensure_not_stopped()`, Pydantic input validation, `broker.classify_tool()`, Tier 3 denial, and `ApprovalRequired` deferral run inside the registry wrapper.
- Before returning outputs to non-local cloud providers (`is_local == False`), `redact_secrets()` scrubs API keys, private keys, JWTs, URL credentials, and literal secrets from `~/.config/sidr/secrets.env`.
