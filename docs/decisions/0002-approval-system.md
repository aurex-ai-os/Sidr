# ADR 0002: Four-Tier SafetyBroker with SHA-256 Digest Approvals

- **Status**: Accepted
- **Date**: 2026-11-30
- **Component**: `services/sidr_ai/broker.py`, `services/sidr_ai/agent.py`, `services/src/ai_shell/config.py`

## Context

Desktop AI assistants that can read files, edit configs, and run shell commands introduce severe risk if prompt injection, overly permissive heuristics, or TOCTOU mutations between confirmation preview and execution can alter destructive actions. Relying purely on LLM instructions ("never run rm -rf") fails under adversarial text or unexpected file contents.

## Decision

All tool execution passes through a deterministic Python `SafetyBroker` enforcing the `ActionTier` enum (`0..3`) and **SHA-256 parameter digest pinning (`args_digest`)**:

1. **Tier 0 (`READ_ONLY`) & Tier 1 (`REVERSIBLE`)**: Auto-allowed under `ApprovalStrictness.BALANCED` (`STRICT` requires approval for Tier 1).
2. **Tier 2 (`IMPACTFUL`)**: Queued as a `DeferredToolRequest` JSON file with a SHA-256 digest (`compute_request_digest(tool_name, args, tier, summary)`), pre-edit unified diff preview (`build_unified_diff`), and pre-edit file snapshot (`create_snapshot`).
3. **Tier 3 (`DESTRUCTIVE_PRIVILEGED`)**: Blocked unconditionally (`PermissionError`) for dangerous patterns (`sudo`, `doas`, `rm -rf /`, `mkfs`, `dd of=/dev/`) and protected system paths (`/etc`, `/usr`, `/boot`, `/var`, `/root`).
4. **Integrity Re-Check on Approve & Resume**: Both `SafetyBroker.resolve_approval()` and `SidrAgentRunner.resume_deferred()` verify `args_digest`; any post-queue modification marks the request `invalidated`, logs `approval_tampered`, and aborts execution.

## Consequences & Trade-Offs

- Security properties depend on deterministic Python checks covered by automated tests rather than LLM compliance.
- Shell commands containing chaining operators (`&&`, `||`, `;`, `|`, `>`, `<`, `$(`, backticks) are always promoted to `IMPACTFUL` (or `DESTRUCTIVE_PRIVILEGED` if matching Tier 3), occasionally prompting the user for read-only pipelines that use shell pipes.
