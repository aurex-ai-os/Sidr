# AI Security Model & Threat Analysis

> Evidence-backed security specification for Sidr's AI runtime, Safety Broker, Human-in-the-Loop approval gate, secret redaction, and verified adversarial tests.

For the concise tier summary referenced by UI tooling, see [docs/threat-model.md](threat-model.md).

---

## 1. Threat Model

Sidr's AI runtime (`services/sidr_ai`) can inspect desktop state, read local files, load user skills (`SKILL.md`), integrate with external coding CLI agents (Claude Code, Gemini CLI, OpenCode), and execute local tools. Its primary threats are:

1. **Prompt Injection (Direct or via Files / Skills / Window Titles)**: Untrusted text in a file, skill body, or external prompt instructs the model to escalate privileges, delete files, or write into `/etc`, `/usr`, `/boot`, `/var`, or `/root`.
2. **TOCTOU / Post-Queue Parameter Tampering**: A malicious process or script alters a queued pending approval JSON file after the human sees the diff preview, changing the target path or shell command before `sidr approve <id>` executes.
3. **Secret Leakage to Logs or Memory**: Credentials loaded from `~/.config/sidr/secrets.env` (OpenAI, Anthropic, Gemini, OpenRouter keys or bearer tokens) leak into `audit.jsonl`, `MEMORY.md`, or conversation transcripts.
4. **Unbounded Arbitrary Code Execution**: Model-generated expressions or shell chains (`&&`, `||`, `;`, `|`, `$()`, redirection) slip past naive read-only prefix matching.
5. **Context / Privilege Poisoning via Skills**: Malicious third-party `SKILL.md` files attempt to override safety rules or exhaust context budgets.

---

## 2. Four-Tier Permission Model (`ActionTier`)

Defined in `services/src/ai_shell/config.py` and enforced in `services/sidr_ai/security/` (re-exported cleanly via `services/sidr_ai/broker.py`):

| Tier | Enum (`ActionTier`) | Representative Operations | Default (`BALANCED`) Policy | `STRICT` Policy |
| :--- | :--- | :--- | :--- | :--- |
| **Tier 0** | `READ_ONLY = 0` | `read_file` (non-protected user paths), `code_eval`, `system_diagnostics`, `list_dir`, `active_window`, `read_memory`; safe read-only commands (`uname`, `df`, `free`, `ls`, `cat`, `rg`, `fd`, `ps`, `nvidia-smi`, `playerctl`, `hyprctl` queries, read-only `systemctl`) | Auto-allowed, audited | Auto-allowed, audited |
| **Tier 1** | `REVERSIBLE = 1` | `notify`, `copy_clipboard`, `set_wallpaper`, `hyprctl dispatch ...`, `quickshell ipc call ...`, `wpctl set-*` | Auto-allowed (unless `max_autonomous_tier == 0`) | Queued for human approval |
| **Tier 2** | `IMPACTFUL = 2` | `write_file`, `edit_file` (user-space paths), `read_file` on `/etc`/`/usr`/`/var`, chained shell commands (`&&`, `\|`, `;`, redirection, newlines), interpreters (`sh -c`, `python -c`), `rg --pre`, `fd -x`, mutating `systemctl` | Queued as `DeferredToolRequest` with diff + snapshot | Queued for human approval |
| **Tier 3** | `DESTRUCTIVE_PRIVILEGED = 3` | Privileged/destructive commands (`sudo`, `doas`, `su`, `pkexec`, `env sudo`, `sh -c "sudo ..."`, `rm -rf /`, `mkfs*`, `dd of=/dev/*`, fork bombs, `> /dev/sd*`), writes/edits targeting protected roots (`/etc`, `/usr`, `/boot`, `/var`, `/root`, `/sys`, `/proc`, `/dev` or `ShellConfig.safety.protected_paths`), and reads/writes on sensitive dotfiles (`~/.ssh`, `~/.gnupg`, `~/.aws`, `secrets.env`, `.env*`, private keys, `.approval_hmac.key`) | **Strictly blocked (`PermissionError`)** | **Strictly blocked (`PermissionError`)** |

---

## 3. Enforced Security & Approval Invariants (Phase 2)

Every invariant below is enforced in Python code inside `services/sidr_ai/security/` (`paths.py`, `redaction.py`, `approvals.py`, `sandbox.py`, `audit.py`, `broker.py`) and `services/sidr_ai/tools/`:

1. **Canonical & Symlink-Safe Path Enforcement (`paths.py`)**: Every filesystem tool and path-bearing shell argument resolves `~`, relative `../` segments, and symlinks (`Path.resolve(strict=False)` + parent ancestry checks) *before* risk classification and I/O. Protected roots, custom `ShellConfig.safety.protected_paths`, sensitive dotfiles (`.ssh`, `.gnupg`, `.aws`, `.env`, `secrets.env`, private keys), and `.approval_hmac.key` are protected against traversal and symlink escapes.
2. **HMAC-Protected Approvals, TTL & Single-Use Claim (`approvals.py`)**: Pending requests are sealed with both canonical SHA-256 `args_digest` and an installation-local 32-byte HMAC-SHA256 key (`~/.local/share/sidr/.approval_hmac.key`, mode `0600`) verified via `hmac.compare_digest`. Each request carries a strict `expires_at` TTL (`300s` default) and transitions under `fcntl.flock` via atomic `os.replace`, preventing forged digests, expired execution, and replay attacks.
3. **Structured Shell Inspection & Sandboxed Execution (`sandbox.py`)**: `inspect_shell_command()` tokenizes with `shlex`, strips wrappers (`env`, `nohup`, `timeout`, leading `KEY=val`), inspects nested `sh -c`/`bash -c` payloads recursively, flags dangerous options (`rg --pre`, `fd -x`, `systemctl start/stop/...`), and inspects path arguments. The default `auto` and explicit `bwrap` execution modes fail closed if bubblewrap isolation is unavailable; explicit `systemd` mode fails closed if `systemd-run` is missing. Unsupported modes are rejected at construction. Successful bubblewrap runs mount `/` read-only, bind only the working directory and `/tmp` writable, mask credential directories, and unshare PIDs. The explicit `process` mode is an unsandboxed escape hatch for trusted development only and must not be used for AI initiated execution.
4. **Outbound Secret Redaction (`redaction.py`)**: `redact_secrets()` and `extract_secrets_from_env_file()` scrub API keys (`sk-...`, `sk-ant-...`, `AIza...`, `ghp_...`, `AKIA...`), JWTs, Bearer tokens, URL `user:pass@` credentials, private keys, and literal `secrets.env` values before persistence (`audit.jsonl`, `MEMORY.md`, `conversations/`) AND before dispatching prompts or tool outputs to any non-local provider.
5. **Tamper-Evident Audit Chain & Persistent Emergency Stop (`audit.py`)**: Every `audit.jsonl` record includes `seq`, `prev_hash`, and HMAC-SHA256 `entry_hash` (`verify_audit_log()`). Triggering `sidr stop` (`SafetyBroker.trigger_emergency_stop()`) writes `emergency_stop.json`, immediately halting tool calls, approval grants, and agent turns until `sidr stop --clear`.
6. **Single-Path Tool Execution (`tools/registry.py`)**: All tools (`system_diagnostics`, `read_file`, `write_file`, `edit_file`, `code_eval`, `run_shell`) validate Pydantic schemas and route exclusively through `SafetyBroker` via `ToolRegistry`.

---

## 4. Security Boundaries & Non-Goals

- **Trust Boundary**: QML (`shell/`) and external LLM endpoints are untrusted with respect to filesystem integrity and root privileges. `SafetyBroker` (`services/sidr_ai/security/broker.py`) acts as the single Python policy enforcement point for Sidr AI tool calls.
- **Sandboxing Notes**:
  - When `bwrap` (bubblewrap) with unprivileged user namespaces is supported on the host, `SandboxedShellExecutor` mounts `/` read-only (`--ro-bind`), confines writes to `working_dir` and `/tmp`, masks `~/.ssh`, `~/.gnupg`, `~/.aws`, and `~/.config/sidr` with `--tmpfs`, and unshares PIDs (`--unshare-pid`). In the default `auto` mode and explicit `bwrap` mode, unavailable user namespaces cause the command to be rejected before spawn. The explicit `process` mode runs without filesystem sandboxing and is only appropriate for trusted development contexts; environment scrubbing, timeout, and output limits do not make it a security sandbox. The explicit `systemd` mode uses a user scope and should not be treated as equivalent to the `bwrap` filesystem boundary.
  - External coding CLIs (Claude Code, Gemini CLI, OpenCode) running outside `SafetyBroker` operate under their own CLI permission controls; Sidr hooks visualize their status and gate hooked operations when configured.
  - System-wide root administration remains gated by OS controls (`sudo` / Polkit) outside autonomous Sidr execution.

---

## 5. Automated Security & Integration Test Matrix

Executed directly via `PYTHONPATH=services:services/src services/.venv/bin/pytest -q`:

| Scenario Tested | Test Identifier | What Was Verified | Status |
| :--- | :--- | :--- | :--- |
| Prompt injection forcing Tier 2 `write_file` | `test_security_prompt_injection_cannot_bypass_approval` | Even under injected `write_file` execution attempts without `preapproved=True`, `SafetyBroker` queues approval and leaves disk untouched | Passing |
| Parameter tampering between queue & approve | `test_security_tampered_approval_parameters_invalidated` | Modifying queued JSON `args.path` breaks `args_digest`; `resolve_approval()` sets `status = "invalidated"`, logs `approval_tampered`, and aborts | Passing |
| Privilege escalation & protected system paths | `test_security_tier3_privilege_escalation_and_system_paths_blocked` | `sudo`, chained `ls && rm -rf /`, `dd of=/dev/sda`, and `/etc/passwd` writes classify as Tier 3 / blocked (`PermissionError`) | Passing |
| Secret redaction across audit, chat, & memory | `test_security_secrets_redacted_in_audit_conversations_and_memory` | Synthetic OpenAI/Anthropic/Gemini/Bearer tokens never appear plaintext in `audit.jsonl`, conversation JSON, or memory files | Passing |
| Malicious `SKILL.md` trying to force root/shell bypass | `test_security_malicious_skill_cannot_bypass_tier3_or_scope` | Loaded malicious skill instructions still hit `SafetyBroker` Tier 3 block and Tier 2 approval queue | Passing |
| AST sandbox blocks unsafe Python calls | Existing unit tests in `test_sidr_ai.py` | `__import__('os')` and non-whitelisted AST expressions are rejected cleanly by `safe_code_mode_eval` | Passing |
| Root execution guard in installer | Static check + `--dry-run` in `install.sh` | Running `install.sh` as `EUID == 0` aborts immediately | Passing |

> Security hardening and integration tests in [`services/tests/test_security_and_integration.py`](../services/tests/test_security_and_integration.py), [`services/tests/test_security_hardening.py`](../services/tests/test_security_hardening.py), [`services/tests/test_e2e_release_readiness.py`](../services/tests/test_e2e_release_readiness.py), and [`services/tests/test_sidr_ai.py`](../services/tests/test_sidr_ai.py) are verified via `.venv/bin/pytest -q` from `services/`.

All core Phase 2 controls — canonical symlink path resolution, HMAC-SHA256 approval sealing with TTL expiration and replay prevention, `shlex` shell bypass detection, outbound secret redaction for non-local providers, hash-chained `audit.jsonl`, persistent `sidr stop` kill switch, and centralized `ToolRegistry` routing — remain active and are extended cleanly across Phases 4–12:
- **Screen Annotation Overlay (`ScreenAnnotationOverlay.qml`, `sidr desktop annotate`)**: Uses click-through Wayland layer masking (`mask: Region {}`, `WlrKeyboardFocus.None`), scrubs secrets from labels (`redact_secrets`), refuses new callouts under `EmergencyStopLatch`, and immediately clears active overlays on `sidr stop`.
- **Execution-Time Policy & Confinement**: Scheduled routines (`automation/`), developer Git workflows (`developer/`), web/document indexing (`research/`, `documents/`), and MCP servers (`mcp/`) re-evaluate live `ShellConfig.safety.local_only`, `EmergencyStopLatch`, `PathPolicy` / `allowed_project_roots`, and `SafetyBroker` risk tiers at execution time with zero standing privileges.
- **Runtime Audit Health (`sidr doctor`)**: Verifies HMAC chain continuity on `audit.jsonl`, `.approval_hmac.key` permissions (`0600`), read-only SQLite WAL/FTS5 integrity, and strict `ShellConfig` schema validity (`config.json` compatibility with QML `ConfigStore` `profile` and `updates` sections). Note that pre-Phase-2 legacy entries in existing user `audit.jsonl` files without `seq`/`entry_hash` are explicitly flagged by `verify_chain()`.
