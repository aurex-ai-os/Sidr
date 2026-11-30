# Security Policy

## Reporting a Vulnerability

Please **do not** open public GitHub issues for security vulnerabilities (especially safety broker bypasses, privilege escalation, secret leakage, or TOCTOU approval flaws).

Instead:

1. Use **GitHub Private Vulnerability Reporting** (`Security` -> `Advisories` -> `Report a vulnerability`) on `aurex-ai-os/Sidr` if available.
2. Include:
   - Affected file(s) and commit hash.
   - Minimal reproduction steps or failing test case.
   - Expected `SafetyBroker` / `ActionTier` behavior versus observed behavior.

## Security Architecture & Known Boundaries

- Detailed threat analysis, enforced invariants, non-goals, and automated adversarial test results are documented in [`docs/AI_SECURITY.md`](docs/AI_SECURITY.md).
- Tier summary and IPC trust model are documented in [`docs/threat-model.md`](docs/threat-model.md).
