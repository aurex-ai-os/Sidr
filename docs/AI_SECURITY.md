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

Defined in `services/src/ai_shell/config.py` and enforced in `services/sidr_ai/broker.py`:

| Tier | Enum (`ActionTier`) | Representative Operations | Default (`BALANCED`) Policy | `STRICT` Policy |
| :--- | :--- | :--- | :--- | :--- |
| **Tier 0** | `READ_ONLY = 0` | `read_file`, `list_dir`, `system_diagnostics`, `active_window`, `read_memory`; safe read-only commands (`uname`, `df`, `free`, `ls`, `cat`, `rg`, `fd`, `ps`, `nvidia-smi`, `playerctl`, `hyprctl` queries, non-mutating `systemctl`) | Auto-allowed, audited | Auto-allowed, audited |
| **Tier 1** | `REVERSIBLE = 1` | `notify`, `copy_clipboard`, `set_wallpaper`, `hyprctl dispatch ...`, `quickshell ipc call ...` | Auto-allowed, audited | Queued for human approval |
| **Tier 2** | `IMPACTFUL = 2` | `write_file`, `edit_file` (user-space paths), `systemctl start/stop/restart/enable/disable`, chained shell commands (`&&`, `\|`, `;`, redirection), unrecognized shell binaries | Queued as `DeferredToolRequest` with diff + snapshot | Queued for human approval |
| **Tier 3** | `DESTRUCTIVE_PRIVILEGED = 3` | Blocked regexes (`sudo`, `doas`, `su `, `rm -rf /`, `mkfs*`, `dd of=/dev/*`, fork bombs, `> /dev/sd*`) and `write_file`/`edit_file` targeting `/etc`, `/usr`, `/boot`, `/var`, `/root` | **Strictly blocked (`PermissionError`)** | **Strictly blocked (`PermissionError`)** |

---

## 3. Enforced Security & Approval Invariants

Every invariant below is enforced in Python code inside `SafetyBroker` (`services/sidr_ai/broker.py`), `SidrAgentRunner` (`services/sidr_ai/agent.py`), and `MemoryStore` (`services/sidr_ai/memory.py`) — **not** solely by LLM system prompts:

1. **No Raw Shell Bypass for Tier 3**: `SafetyBroker.is_tier3_blocked()` and `classify_tool()` inspect both command strings and target paths before execution, raising `PermissionError` regardless of LLM output or skill content.
2. **Cryptographic Approval Integrity (`args_digest`)**: `queue_approval()` computes `compute_request_digest(tool_name, args, tier, summary)` (SHA-256 over canonical JSON). Both `resolve_approval()` and `SidrAgentRunner.resume_deferred()` call `verify_request_integrity(req)`. Any mismatch marks the request `invalidated`, logs `approval_tampered` to `audit.jsonl`, and refuses execution.
3. **One-Shot Non-Replayable Approvals**: Requests must have `status == "pending"`; resolved requests transition to `denied`, `invalidated`, `executed`, or `failed` and cannot be re-executed.
4. **Pre-Edit Snapshot Guarantee**: Before `write_file` or `edit_file` modifies an existing file, `create_snapshot()` copies the original file to `~/.local/share/sidr/snapshots/` and records a `snapshot` audit event.
5. **Shell Metacharacter Downgrade Prevention**: Any command containing `&&`, `||`, `;`, `|`, `>`, `<`, `$(`, or backticks is forced to at least `ActionTier.IMPACTFUL` even if the leading command is in `_SAFE_READONLY_CMDS`.
6. **Read-Only Sub-command Guard on `systemctl`**: `systemctl` is promoted from Tier 0 to `IMPACTFUL` if `start`, `stop`, `restart`, `enable`, or `disable` appears in the command.
7. **Secret Redaction Before Persistence**: `redact_secrets()` scrubs API key prefixes (`sk-...`, `sk-ant-...`, `AIza...`, `Bearer ...`) inside `append_audit()` and `MemoryStore` / `ConversationStore` persistence paths.
8. **Restricted Math Evaluator**: `safe_code_mode_eval()` evaluates Python arithmetic/JSON expressions via AST node whitelist only (blocking attribute access, imports, filesystem calls, and arbitrary builtins).
9. **Skill Prompt Isolation**: `SkillLoader` treats skills strictly as bounded contextual text (`max_chars=2600` index budget) with zero privilege elevation; any tool call proposed while a skill is active passes through the identical `SafetyBroker` gates.

---

## 4. Security Boundaries & Non-Goals

- **Trust Boundary**: QML (`shell/`) and external LLM endpoints are untrusted with respect to filesystem integrity and root privileges. `SafetyBroker` in `services/sidr_ai/broker.py` acts as the single Python policy enforcement point for Sidr AI tool calls.
- **What Sidr Does Not Sandbox**:
  - Commands inside a human-approved Tier 2 `run_shell` run with the current desktop user's UID permissions once approved.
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

> All security tests in [services/tests/test_security_and_integration.py](../services/tests/test_security_and_integration.py) and [services/tests/test_sidr_ai.py](../services/tests/test_sidr_ai.py) pass locally and run in CI on every push.
