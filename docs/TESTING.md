# Testing & Verification Strategy

> Honest, reproducible inventory of Sidr's automated test categories, integration scenarios, static analysis gates, and manual desktop verification scope.

---

## 1. Quick Verification Commands

Run all commands from the repository root:

```bash
# 1. Python unit, schema, security, and integration tests
PYTHONPATH=services:services/src services/.venv/bin/pytest -q

# 2. Python linting and strict static typing
services/.venv/bin/ruff check services/src services/sidr_ai services/tests
services/.venv/bin/mypy services/src services/sidr_ai services/tests

# 3. Bytecode compilation check
python3 -m compileall -q services/src services/sidr_ai integrations/hyprland/scripts/spotlight-search.py

# 4. Installer & operational shell script syntax validation
bash -n install.sh scripts/bench.sh scripts/capture-showcase.sh scripts/dev-shell.sh scripts/doctor.sh scripts/open-settings.sh scripts/sidr

# 5. Live Hyprland compositor config check & environment doctor
Hyprland -c ~/.config/hypr/hyprland.lua --verify-config
./scripts/doctor.sh

# 6. QML syntax & lint check (Quickshell environment)
find shell -name '*.qml' -print0 | xargs -0 -n1 qmllint

# 7. Reproducible latency & RSS benchmark
./scripts/bench.sh
```

---

## 2. Test Coverage Across Categories

| # | Category | Mechanism & Scope | Status on Current `main` |
| :--- | :--- | :--- | :--- |
| **1** | **Config & Schema Unit Tests** | `services/tests/test_config.py`: validates `ShellConfig`, defaults, bounds checking, `ActionTier`, and JSON round-tripping | **Automated (`pytest`)** |
| **2** | **AI Runtime & Router Unit Tests** | `services/tests/test_sidr_ai.py`: validates `ProviderRouter` cascade, `SkillLoader` header budget/matching, `MemoryStore`, `ConversationStore`, AST math sandbox, and mocked Pydantic AI turn behavior | **Automated (`pytest`)** |
| **3** | **Security & Adversarial Tests** | `services/tests/test_security_and_integration.py`: prompt injection, SHA-256 `args_digest` parameter tampering, Tier 3 root/destructive blocks, regex secret redaction, malicious `SKILL.md` isolation | **Automated (`pytest`)** |
| **4** | **End-to-End Backend Integration** | `test_e2e_config_edit_diff_approval_snapshot_audit_and_rollback` + `test_e2e_scout_search_backend_files_and_recovery` | **Automated (`pytest`)** |
| **5** | **Static Typing & Python Linting** | `ruff check` + `mypy --strict` across `services/` | **Automated (`CI` + local)** |
| **6** | **Shell & Installer Validation** | `bash -n`, root-guard checks, and non-mutating config-only/uninstall installer previews | **Automated on Ubuntu CI**; package installs remain host-specific |
| **7** | **QML Logic Tests** | `qmltestrunner` over `services/tests/qml/` on Qt Quick Test | **Automated on Ubuntu CI**; covers theme palettes, display arrangement classification, and lock-screen placement helpers |
| **8** | **QML Static Lint (`qmllint`)** | `qmllint` against `shell/` | **Local Quickshell environment**; Quickshell-specific modules are not installed in generic CI |
| **9** | **Interactive Compositor / Visual UI** | Launching `quickshell`, pressing hotkeys, dragging files, multi-tab Notch & capture HUD verification | **Manual on Garuda host only**; no headless Wayland screenshot suite |
| **10** | **Multi-Distro Installer Runs** | Full dependency installation and deployment on clean operating systems | **Untested live** outside the documented Garuda reference host; CI previews are Ubuntu-only and do not validate package-manager branches |

---

## 3. Critical End-to-End Test Scenarios

### E2E 1 — Config Edit -> Diff Preview -> Approval -> Snapshot -> Audit -> Rollback
- **Test**: `test_e2e_config_edit_diff_approval_snapshot_audit_and_rollback` in [services/tests/test_security_and_integration.py](../services/tests/test_security_and_integration.py)
- **What runs**: Queues a `write_file` action for an existing file via `SafetyBroker`, verifies a unified diff preview is built, resolves approval via `resolve_approval(id, approve=True)`, verifies the snapshot copy preserves original bytes on disk, confirms `audit.jsonl` logged snapshot + queue + approval + execution, and verifies restoring from snapshot rolls the file back cleanly.

### E2E 2 — Sidr Scout Backend File Indexing & Recovery
- **Test**: `test_e2e_scout_search_backend_files_and_recovery` in [services/tests/test_security_and_integration.py](../services/tests/test_security_and_integration.py)
- **What runs**: Invokes `integrations/hyprland/scripts/spotlight-search.py` against a controlled directory tree (`--files`) and currency expression (`--fx`), asserting valid JSON array output, extension filtering, and non-crashing recovery on invalid/missing inputs.

### E2E 3 — Tampered Queued Approval Rejection
- **Test**: `test_security_tampered_approval_parameters_invalidated` in [services/tests/test_security_and_integration.py](../services/tests/test_security_and_integration.py)
- **What runs**: Queues a safe Tier 2 file write, mutates `args["path"]` directly inside the saved queue JSON file before approval, attempts `resolve_approval(id, approve=True)`, and asserts the broker marks `status = "invalidated"`, writes `approval_tampered` to `audit.jsonl`, and leaves the tampered target untouched.

---

## 4. Regression Policy

1. Every bug fix in `services/sidr_ai` or `services/src/ai_shell` must add or extend a deterministic test in `services/tests/` before merging.
2. Live visual/compositor changes in `shell/` must pass `qmllint` without fatal errors and be verified inside a running `dev-shell.sh --replace` Wayland session before updating `STATUS.md` from **Implemented** to **Desktop-Verified**. QML logic tests do not replace compositor interaction or screenshot verification.
3. Security boundaries (`SafetyBroker`, secret redaction, `args_digest`, Tier 3 rules) may never have assertions relaxed to make CI pass.
