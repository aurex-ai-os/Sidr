"""Sandboxed test, lint, and build command runner confined to `project_root`."""

from __future__ import annotations

import re
import shlex
import subprocess
import sys
import time
from collections.abc import Callable, Iterable, Sequence
from pathlib import Path
from typing import Any, Literal

from ai_shell.config import ActionTier

from ..security.paths import PathPolicy
from ..security.redaction import redact_secrets
from ..security.sandbox import (
    _CHAINING_OR_SUBSHELL_TOKENS,
    SandboxedShellExecutor,
    inspect_shell_command,
)
from .workspace import detect_workspace_context, resolve_confined_project_root

_DIRECT_TEST_EXES: frozenset[str] = frozenset(
    {"pytest", "py.test", "ruff", "mypy", "qmllint", "ctest"}
)

_SUBCMD_TEST_EXES: dict[str, frozenset[str]] = {
    "npm": frozenset({"test"}),
    "pnpm": frozenset({"test"}),
    "yarn": frozenset({"test"}),
    "cargo": frozenset({"test", "check", "clippy"}),
    "go": frozenset({"test", "vet"}),
}

_PYTEST_SUMMARY_RE = re.compile(
    r"(?:(?P<failed>\d+)\s+failed)?[,\s]*(?:(?P<passed>\d+)\s+passed)?[,\s]*"
    r"(?:(?P<skipped>\d+)\s+skipped)?[,\s]*(?:(?P<errors>\d+)\s+errors?)?",
    re.I,
)
_PYTEST_COUNT_TOKEN_RE = re.compile(
    r"\b(\d+)\s+(passed|failed|skipped|errors?|xfailed|xpassed)\b", re.I
)
_UNITTEST_RAN_RE = re.compile(r"Ran\s+(\d+)\s+tests?\s+in\s+", re.I)
_CARGO_RESULT_RE = re.compile(
    r"test result:\s+\w+\.\s+(\d+)\s+passed;\s+(\d+)\s+failed;\s+(\d+)\s+ignored", re.I
)


def _extract_path_args(tokens: Sequence[str]) -> list[str]:
    paths: list[str] = []
    for tok in tokens[1:]:
        if tok.startswith("-") and "=" in tok:
            _, val = tok.split("=", 1)
            tok = val
        elif tok.startswith("-"):
            continue
        if "/" in tok or tok.startswith(("~", ".env", ".ssh", ".gnupg", ".aws")) or ".." in tok:
            paths.append(tok)
    return paths


def classify_dev_command(
    command: str,
    *,
    project_root: Path,
    path_policy: PathPolicy,
    kind: str = "auto",
) -> tuple[ActionTier, str | None]:
    """Inspect a project test/lint/build command before sandboxed execution."""
    cmd = (command or "").strip()
    if not cmd:
        return (ActionTier.REVERSIBLE, None)

    inspection = inspect_shell_command(cmd, path_policy=path_policy, working_dir=project_root)
    if inspection.blocked_reason is not None:
        return (ActionTier.DESTRUCTIVE_PRIVILEGED, inspection.blocked_reason)

    try:
        tokens = shlex.split(cmd, posix=True)
    except ValueError:
        return (ActionTier.IMPACTFUL, None)
    if not tokens:
        return (ActionTier.REVERSIBLE, None)

    # Check every path-like argument strictly stays inside `project_root`
    for tok in _extract_path_args(tokens):
        try:
            res = path_policy.resolve_path(tok, working_dir=project_root)
        except (ValueError, PermissionError) as exc:
            return (ActionTier.DESTRUCTIVE_PRIVILEGED, f"Blocked invalid path arg: {exc}")
        if res.is_blocked_for_read:
            return (
                ActionTier.DESTRUCTIVE_PRIVILEGED,
                f"Blocked Tier 3 sensitive path in command: {res.matched_rule or tok}",
            )
        if res.canonical != project_root and not res.canonical.is_relative_to(project_root):
            return (
                ActionTier.DESTRUCTIVE_PRIVILEGED,
                f"Blocked out-of-scope path '{res.canonical}' outside '{project_root}'",
            )

    if any(ch in cmd for ch in _CHAINING_OR_SUBSHELL_TOKENS):
        return (ActionTier.IMPACTFUL, None)

    exe_path = tokens[0]
    exe_name = Path(exe_path).name.lower()
    args = tokens[1:]

    if "/" in exe_path or exe_path.startswith("~"):
        exe_res = path_policy.resolve_path(exe_path, working_dir=project_root)
        if exe_res.is_blocked_for_read:
            return (
                ActionTier.DESTRUCTIVE_PRIVILEGED,
                f"Blocked sensitive executable path: {exe_res.matched_rule}",
            )
        active_prefix = Path(sys.prefix).expanduser().resolve(strict=False)
        is_active_venv_tool = (
            exe_res.canonical == Path(sys.executable).resolve(strict=False)
            or exe_res.logical == Path(sys.executable)
            or exe_res.canonical.is_relative_to(active_prefix)
        )
        if (
            not is_active_venv_tool
            and exe_res.canonical != project_root
            and not exe_res.canonical.is_relative_to(project_root)
        ):
            return (ActionTier.IMPACTFUL, None)

    if kind == "build":
        return (ActionTier.IMPACTFUL, None)

    if exe_name in _DIRECT_TEST_EXES:
        if exe_name == "pytest" and any(a == "-o" or a.startswith("--confcutdir=") for a in args):
            return (ActionTier.IMPACTFUL, None)
        return (ActionTier.REVERSIBLE, None)

    if exe_name in ("python", "python3") and len(args) >= 2 and args[0] == "-m":
        mod = args[1].lower()
        if mod in ("pytest", "unittest", "ruff", "mypy"):
            return (ActionTier.REVERSIBLE, None)
        return (ActionTier.IMPACTFUL, None)

    if exe_name in _SUBCMD_TEST_EXES and args:
        sub = args[0].lower()
        if sub in _SUBCMD_TEST_EXES[exe_name]:
            return (ActionTier.REVERSIBLE, None)

    return (ActionTier.IMPACTFUL, None)


def parse_test_output(output: str, *, returncode: int) -> dict[str, Any]:
    """Parse common test/lint outputs (`pytest`, `unittest`, `cargo`, `go`) cleanly."""
    lines = (output or "").splitlines()
    passed = 0
    failed = 0
    skipped = 0
    errors = 0
    failing_tests: list[str] = []
    failure_lines: list[str] = []

    for line in lines:
        s = line.strip()
        if s.startswith("FAILED "):
            failing_tests.append(s[7:].split(" - ", 1)[0].strip())
            failure_lines.append(s)
        elif s.startswith("--- FAIL: "):
            failing_tests.append(s[10:].strip())
            failure_lines.append(s)
        elif (
            s.startswith(("E   ", "AssertionError", "ERROR", "FAIL:"))
            or ": error:" in s.lower()
            or "error[" in s.lower()
        ):
            failure_lines.append(s)

    # Search summary lines from the bottom up for counts
    for line in reversed(lines):
        m_cargo = _CARGO_RESULT_RE.search(line)
        if m_cargo:
            passed = int(m_cargo.group(1))
            failed = int(m_cargo.group(2))
            skipped = int(m_cargo.group(3))
            break
        tokens = _PYTEST_COUNT_TOKEN_RE.findall(line)
        if tokens and any(k.lower() in ("passed", "failed", "errors", "error") for _, k in tokens):
            for num_s, lbl in tokens:
                n = int(num_s)
                low_lbl = lbl.lower()
                if low_lbl == "passed":
                    passed += n
                elif low_lbl == "failed":
                    failed += n
                elif low_lbl in ("skipped", "xfailed", "xpassed"):
                    skipped += n
                elif low_lbl in ("error", "errors"):
                    errors += n
            break
        m_uni = _UNITTEST_RAN_RE.search(line)
        if m_uni:
            ran = int(m_uni.group(1))
            m_fail = re.search(r"failures=(\d+)", output)
            m_err = re.search(r"errors=(\d+)", output)
            failed = int(m_fail.group(1)) if m_fail else (1 if returncode != 0 and not m_err else 0)
            errors = int(m_err.group(1)) if m_err else 0
            passed = max(0, ran - failed - errors)
            break

    if passed == 0 and failed == 0 and skipped == 0 and errors == 0:
        for line in lines:
            m_dots = re.match(r"^([.FsExX]+)\s+\[\s*\d+%\s*\]$", line.strip())
            if m_dots:
                chars = m_dots.group(1)
                passed += chars.count(".")
                failed += chars.count("F")
                skipped += chars.count("s") + chars.count("x") + chars.count("X")
                errors += chars.count("E")

    total = passed + failed + skipped + errors
    failure_summary = "\n".join(failure_lines[:20])[:1500]
    return {
        "passed": passed,
        "failed": failed,
        "skipped": skipped,
        "errors": errors,
        "total": total,
        "failing_tests": failing_tests[:30],
        "failure_summary": failure_summary,
    }


def resolve_default_dev_command(
    project_root: Path,
    *,
    kind: Literal["auto", "test", "lint", "build"] = "auto",
    path_policy: PathPolicy | None = None,
) -> str:
    """Pick a safe default test/lint/build command from detected workspace toolchains."""
    ctx = detect_workspace_context(project_root, path_policy=path_policy)
    if kind == "test":
        return ctx.test_commands[0] if ctx.test_commands else ""
    if kind == "lint":
        return ctx.lint_commands[0] if ctx.lint_commands else ""
    if kind == "build":
        return ctx.build_commands[0] if ctx.build_commands else ""
    if ctx.test_commands:
        return ctx.test_commands[0]
    if ctx.lint_commands:
        return ctx.lint_commands[0]
    if ctx.build_commands:
        return ctx.build_commands[0]
    return ""


def run_project_command(
    project_root: str | Path | None = None,
    *,
    kind: Literal["auto", "test", "lint", "build"] = "auto",
    command: str = "",
    timeout_s: float = 30.0,
    path_policy: PathPolicy | None = None,
    shell_executor: SandboxedShellExecutor | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
    extra_secrets: Iterable[str] = (),
    cancel_check: Callable[[], bool] | None = None,
    on_spawn: Callable[[subprocess.Popen[str]], None] | None = None,
    on_exit: Callable[[subprocess.Popen[str]], None] | None = None,
) -> dict[str, Any]:
    """Execute tests, linters, or builds inside `SandboxedShellExecutor` under `project_root`."""
    policy = path_policy or PathPolicy(working_dir=working_dir)
    root = resolve_confined_project_root(
        project_root,
        path_policy=policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
    )

    selected_cmd = (command or "").strip()
    if not selected_cmd:
        selected_cmd = resolve_default_dev_command(root, kind=kind, path_policy=policy)
    if not selected_cmd:
        return {
            "ok": False,
            "project_root": str(root),
            "kind": kind,
            "command": "",
            "returncode": 2,
            "output": f"No {kind} command detected for workspace '{root.name}'.",
        }

    tier, blocked_reason = classify_dev_command(
        selected_cmd, project_root=root, path_policy=policy, kind=kind
    )
    if tier >= ActionTier.DESTRUCTIVE_PRIVILEGED or blocked_reason is not None:
        raise PermissionError(
            blocked_reason or f"Blocked Tier 3 developer command: {selected_cmd}"
        )

    executor = shell_executor or SandboxedShellExecutor(working_dir=root)
    started = time.monotonic()
    res = executor.run(
        selected_cmd,
        working_dir=root,
        timeout_s=max(1.0, min(60.0, float(timeout_s))),
        cancel_check=cancel_check,
        on_spawn=on_spawn,
        on_exit=on_exit,
    )
    duration_s = round(time.monotonic() - started, 3)

    scrubbed_out = redact_secrets(res.output, extra_secrets=extra_secrets)
    parsed = parse_test_output(scrubbed_out, returncode=res.returncode)
    status_word = "PASSED" if res.ok else ("CANCELLED" if res.returncode == 130 else "FAILED")
    summary_header = (
        f"[{status_word}] {selected_cmd} (exit {res.returncode}, "
        f"{duration_s:.2f}s, backend={res.backend})"
    )
    if parsed["total"] > 0:
        summary_header += (
            f" — passed={parsed['passed']}, failed={parsed['failed']}, "
            f"skipped={parsed['skipped']}, errors={parsed['errors']}"
        )

    return {
        "ok": res.ok,
        "project_root": str(root),
        "kind": kind,
        "command": selected_cmd,
        "tier": int(tier),
        "returncode": res.returncode,
        "cancelled": res.returncode == 130,
        "duration_s": duration_s,
        "backend": res.backend,
        "fallback_reason": res.fallback_reason,
        "summary": summary_header,
        **parsed,
        "output": scrubbed_out,
    }
