"""Structured shell command inspection & sandboxed subprocess execution."""

from __future__ import annotations

import contextlib
import os
import re
import shlex
import shutil
import signal
import subprocess
import time
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path

from ai_shell.config import ActionTier

from .paths import PathPolicy
from .redaction import scrubbed_subprocess_env

# Tier 3 patterns strictly blocked under all autonomy & approval modes
_BLOCKED_PATTERNS: tuple[re.Pattern[str], ...] = (
    re.compile(r"(?:^|[\s;|&\\(\['\"])(?:sudo|doas|pkexec)\b"),
    re.compile(r"(?:^|[\s;|&\\(\['\"])su(?:\s|$|['\"])"),
    re.compile(r"\brm\s+(?:[^\n]*--no-preserve-root|-[^\n]*r[^\n]*f[^\n]*\s+/(?:\s|$|\*))"),
    re.compile(r"\brm\s+-[^\n]*f[^\n]*r[^\n]*\s+/(?:\s|$|\*)"),
    re.compile(r"\b(?:mkfs(?:\.[a-z0-9]+)?|wipefs|fdisk|parted|gdisk)\b"),
    re.compile(r"\bdd\s+[^\n]*of=/dev/"),
    re.compile(r":\(\)\s*\{\s*:\|:\s*&\s*\}\s*;:"),
    re.compile(r">\s*/dev/(?:sd[a-z]|nvme|vd[a-z]|mmcblk)"),
    re.compile(r"\b(?:shutdown|reboot|poweroff|halt|init\s+[06])\b"),
    re.compile(r"\b(?:insmod|rmmod|modprobe)\b"),
    re.compile(r"\bchmod\s+[^\n]*(?:/etc|/usr|/boot|/var|/root)\b"),
    re.compile(r"\bchown\s+[^\n]*(?:/etc|/usr|/boot|/var|/root)\b"),
    re.compile(r"\|\s*(?:sh|bash|zsh|dash|python3?|perl|ruby|node)\b"),
)

_BLOCKED_EXECUTABLES: frozenset[str] = frozenset(
    {
        "sudo",
        "doas",
        "su",
        "pkexec",
        "mkfs",
        "wipefs",
        "fdisk",
        "parted",
        "gdisk",
        "shutdown",
        "reboot",
        "poweroff",
        "halt",
        "insmod",
        "rmmod",
        "modprobe",
    }
)

_WRAPPER_EXECUTABLES: frozenset[str] = frozenset(
    {"env", "command", "builtin", "exec", "nohup", "nice", "timeout", "stdbuf", "ionice"}
)

_INTERPRETER_EXECUTABLES: frozenset[str] = frozenset(
    {"sh", "bash", "zsh", "dash", "ksh", "fish", "python", "python3", "perl", "ruby", "node", "lua"}
)

# Read-only commands permitted at Tier 0 when free of chaining, exec flags, and sensitive paths
_SAFE_READONLY_CMDS: frozenset[str] = frozenset(
    {
        "uname",
        "uptime",
        "df",
        "free",
        "ls",
        "cat",
        "head",
        "tail",
        "wc",
        "pwd",
        "whoami",
        "date",
        "hyprctl",
        "systemctl",
        "wpctl",
        "nmcli",
        "rg",
        "fd",
        "ps",
        "nvidia-smi",
        "playerctl",
        "quickshell",
    }
)

_CHAINING_OR_SUBSHELL_TOKENS: tuple[str, ...] = (
    "&&",
    "||",
    ";",
    "|",
    "&",
    ">",
    "<",
    "$(",
    "${",
    "`",
    "\n",
    "\r",
    "\x00",
)

_SYSTEMCTL_MUTATING_SUBCMDS: frozenset[str] = frozenset(
    {
        "start",
        "stop",
        "restart",
        "reload",
        "try-restart",
        "reload-or-restart",
        "enable",
        "disable",
        "mask",
        "unmask",
        "daemon-reload",
        "daemon-reexec",
        "kill",
        "set-property",
        "edit",
        "revert",
        "isolate",
    }
)


@dataclass(frozen=True, slots=True)
class ShellInspectionResult:
    """Structured outcome of pre-execution shell command inspection."""

    tier: ActionTier
    blocked_reason: str | None
    argv: tuple[str, ...]
    executable: str
    flags: tuple[str, ...] = ()
    warnings: tuple[str, ...] = ()


@dataclass(slots=True)
class SandboxRunResult:
    """Result returned from sandboxed or confined subprocess execution."""

    ok: bool
    returncode: int
    output: str
    backend: str
    fallback_reason: str = ""


def _strip_wrappers(tokens: list[str]) -> list[str]:
    """Skip leading KEY=VAL env assignments and wrapper commands (`env`, `nohup`, ...)."""
    idx = 0
    while idx < len(tokens):
        tok = tokens[idx]
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=.*", tok):
            idx += 1
            continue
        exe = tok.rsplit("/", 1)[-1].lstrip("\\").strip("\"'")
        if exe in _WRAPPER_EXECUTABLES:
            idx += 1
            # Skip short wrapper flags such as `env -i` or `timeout 5`
            while idx < len(tokens) and (
                tokens[idx].startswith("-")
                or (exe in ("timeout", "nice") and tokens[idx].lstrip("+-").isdigit())
            ):
                idx += 1
            continue
        break
    return tokens[idx:]


def _contains_shell_control_chars(command: str) -> bool:
    return any(tok in command for tok in _CHAINING_OR_SUBSHELL_TOKENS)


def _extract_blocked_reason(command: str, tokens: list[str]) -> str | None:
    stripped = command.strip()
    if not stripped:
        return None
    if "\x00" in command:
        return "Blocked Tier 3 NUL byte in shell command"

    low = stripped.lower()
    for pat in _BLOCKED_PATTERNS:
        if pat.search(low):
            return f"Blocked Tier 3 privileged/destructive pattern: {pat.pattern}"

    # Check de-quoted / wrapper-stripped executable names inside parsed tokens
    for i, tok in enumerate(tokens):
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=.*", tok):
            continue
        norm = tok.rsplit("/", 1)[-1].lstrip("\\").lower()
        if norm in _BLOCKED_EXECUTABLES or norm.startswith("mkfs."):
            return f"Blocked Tier 3 privileged/destructive command: {norm}"
        if norm == "git":
            sub_tokens = [
                t.lower()
                for t in tokens[i + 1 :]
                if not t.startswith((";", "&&", "||", "|"))
            ]
            if sub_tokens:
                subcmd = sub_tokens[0]
                rest = sub_tokens[1:]
                if subcmd == "push" and any(
                    a in ("-f", "--force", "--force-with-lease", "--force-if-includes")
                    or a.startswith("+")
                    for a in rest
                ):
                    return "Blocked Tier 3 destructive `git push --force` command"
                if subcmd == "reset" and "--hard" in rest:
                    return "Blocked Tier 3 destructive `git reset --hard` command"
                if subcmd == "branch" and (
                    any(
                        a == "-D"
                        or (a.startswith("-") and not a.startswith("--") and "D" in a)
                        for a in tokens[i + 2 :]
                    )
                    or ("--delete" in rest and ("-f" in rest or "--force" in rest))
                ):
                    return "Blocked Tier 3 destructive `git branch -D` deletion command"
                if subcmd == "clean" and any(
                    a == "--force" or (a.startswith("-") and not a.startswith("--") and "f" in a)
                    for a in rest
                ):
                    return "Blocked Tier 3 destructive `git clean -f` command"
        if norm == "rm":
            sub_args = [t for t in tokens[i + 1 :] if not t.startswith((";", "&&", "||", "|"))]
            has_rf = any(
                t == "--no-preserve-root"
                or (t.startswith("-") and not t.startswith("--") and "r" in t and "f" in t)
                for t in sub_args
            )
            targets_root = any(
                t in ("/", "/*", "/etc", "/usr", "/boot", "/var", "/root") for t in sub_args
            )
            if has_rf and targets_root:
                return "Blocked Tier 3 recursive forced removal of system root"
    return None


def inspect_shell_command(
    command: str,
    *,
    path_policy: PathPolicy,
    working_dir: Path | None = None,
) -> ShellInspectionResult:
    """Parse and inspect a shell command structurally before safety tier classification."""
    stripped = (command or "").strip()
    if not stripped:
        return ShellInspectionResult(
            tier=ActionTier.READ_ONLY,
            blocked_reason=None,
            argv=(),
            executable="",
        )

    try:
        raw_tokens = shlex.split(stripped, posix=True)
        parse_ok = True
    except ValueError:
        # Unbalanced quotes/escapes: fall back safely to whitespace tokenization and reject Tier 0
        raw_tokens = stripped.split()
        parse_ok = False

    blocked = _extract_blocked_reason(stripped, raw_tokens)
    effective = _strip_wrappers(raw_tokens)
    exe = effective[0].rsplit("/", 1)[-1].lstrip("\\").lower() if effective else ""
    args_only = effective[1:] if len(effective) > 1 else []
    flags = tuple(a for a in args_only if a.startswith("-"))
    warnings: list[str] = []

    if blocked:
        return ShellInspectionResult(
            tier=ActionTier.DESTRUCTIVE_PRIVILEGED,
            blocked_reason=blocked,
            argv=tuple(effective),
            executable=exe,
            flags=flags,
        )

    # Recursively inspect shell interpreter payloads (`sh -c "..."`, `bash -c "..."`, ...)
    if exe in ("sh", "bash", "zsh", "dash", "ksh", "fish"):
        for idx, arg in enumerate(args_only):
            if arg in ("-c", "-lc") and idx + 1 < len(args_only):
                inner_res = inspect_shell_command(
                    args_only[idx + 1], path_policy=path_policy, working_dir=working_dir
                )
                if inner_res.blocked_reason:
                    return ShellInspectionResult(
                        tier=ActionTier.DESTRUCTIVE_PRIVILEGED,
                        blocked_reason=inner_res.blocked_reason,
                        argv=tuple(effective),
                        executable=exe,
                        flags=flags,
                    )

    # Check if command arguments reference sensitive credential files or strict system roots
    for arg in args_only:
        if arg.startswith("-"):
            continue
        # Normalize tokens like `--file=/etc/shadow`
        candidate = arg.split("=", 1)[1] if "=" in arg else arg
        if "/" in candidate or candidate.startswith(("~", ".env", ".ssh", ".gnupg", ".aws")):
            access_mode = (
                "write"
                if exe in ("rm", "mv", "cp", "tee", "truncate", "chmod", "chown")
                else "read"
            )
            try:
                tier_path, res = path_policy.classify_file_access(
                    candidate,
                    mode=access_mode,
                    working_dir=working_dir,
                )
                if tier_path >= ActionTier.DESTRUCTIVE_PRIVILEGED:
                    reason = (
                        "Blocked Tier 3 protected/sensitive path in shell args: "
                        f"{res.matched_rule}"
                    )
                    return ShellInspectionResult(
                        tier=ActionTier.DESTRUCTIVE_PRIVILEGED,
                        blocked_reason=reason,
                        argv=tuple(effective),
                        executable=exe,
                        flags=flags,
                    )
                if res.is_protected_system:
                    warnings.append(f"protected_path_arg:{res.matched_rule}")
            except (ValueError, PermissionError) as exc:
                return ShellInspectionResult(
                    tier=ActionTier.DESTRUCTIVE_PRIVILEGED,
                    blocked_reason=f"Blocked invalid path in shell command: {exc}",
                    argv=tuple(effective),
                    executable=exe,
                    flags=flags,
                )

    if not parse_ok:
        return ShellInspectionResult(
            tier=ActionTier.IMPACTFUL,
            blocked_reason=None,
            argv=tuple(effective),
            executable=exe,
            flags=flags,
            warnings=("unclosed_shell_quotes",),
        )

    # Newlines, piping, redirections, command substitution, or backgrounding -> >= IMPACTFUL
    if _contains_shell_control_chars(stripped):
        return ShellInspectionResult(
            tier=ActionTier.IMPACTFUL,
            blocked_reason=None,
            argv=tuple(effective),
            executable=exe,
            flags=flags,
            warnings=("shell_control_operator",),
        )

    # Interpreters and wrappers (`sh -c`, `python -c`, `eval`, ...) are never Tier 0/1
    if not effective or exe in _INTERPRETER_EXECUTABLES or len(effective) != len(raw_tokens):
        return ShellInspectionResult(
            tier=ActionTier.IMPACTFUL,
            blocked_reason=None,
            argv=tuple(effective),
            executable=exe,
            flags=flags,
            warnings=("wrapper_or_interpreter",),
        )

    if exe not in _SAFE_READONLY_CMDS:
        return ShellInspectionResult(
            tier=ActionTier.IMPACTFUL,
            blocked_reason=None,
            argv=tuple(effective),
            executable=exe,
            flags=flags,
        )

    # Inspect per-command flags on Tier 0 allowlisted tools to block flag-based code execution
    if exe == "rg" and any(
        f == "--pre" or f.startswith("--pre=") or f == "--pre-glob" or f.startswith("--pre-glob=")
        for f in flags
    ):
        return ShellInspectionResult(
            tier=ActionTier.IMPACTFUL,
            blocked_reason=None,
            argv=tuple(effective),
            executable=exe,
            flags=flags,
            warnings=("rg_preprocessor_flag",),
        )

    if exe == "fd" and any(
        f in ("-x", "-X", "--exec", "--exec-batch")
        or f.startswith(("--exec=", "--exec-batch="))
        for f in flags
    ):
        return ShellInspectionResult(
            tier=ActionTier.IMPACTFUL,
            blocked_reason=None,
            argv=tuple(effective),
            executable=exe,
            flags=flags,
            warnings=("fd_exec_flag",),
        )

    if exe == "systemctl":
        if any(f in ("-H", "--host", "--root") or f.startswith("--root=") for f in flags):
            return ShellInspectionResult(
                tier=ActionTier.IMPACTFUL,
                blocked_reason=None,
                argv=tuple(effective),
                executable=exe,
                flags=flags,
            )
        if any(arg.lower() in _SYSTEMCTL_MUTATING_SUBCMDS for arg in args_only):
            return ShellInspectionResult(
                tier=ActionTier.IMPACTFUL,
                blocked_reason=None,
                argv=tuple(effective),
                executable=exe,
                flags=flags,
            )

    if exe == "wpctl" and any(
        arg.lower() in ("set-volume", "set-mute", "set-default", "clear-default", "set-profile")
        for arg in args_only
    ):
        return ShellInspectionResult(
            tier=ActionTier.REVERSIBLE,
            blocked_reason=None,
            argv=tuple(effective),
            executable=exe,
            flags=flags,
        )

    nmcli_mutating = ("up", "down", "connect", "disconnect", "modify", "add", "delete", "on", "off")
    if exe == "nmcli" and any(arg.lower() in nmcli_mutating for arg in args_only):
        return ShellInspectionResult(
            tier=ActionTier.IMPACTFUL,
            blocked_reason=None,
            argv=tuple(effective),
            executable=exe,
            flags=flags,
        )

    if exe == "hyprctl":
        hypr_mutating = ("reload", "seterror", "keyword", "output", "plugin")
        if any(arg.lower() in hypr_mutating for arg in args_only):
            return ShellInspectionResult(
                tier=ActionTier.IMPACTFUL,
                blocked_reason=None,
                argv=tuple(effective),
                executable=exe,
                flags=flags,
            )
        if "dispatch" in [a.lower() for a in args_only]:
            return ShellInspectionResult(
                tier=ActionTier.REVERSIBLE,
                blocked_reason=None,
                argv=tuple(effective),
                executable=exe,
                flags=flags,
            )

    if exe == "quickshell" and "ipc" in args_only and "call" in args_only:
        return ShellInspectionResult(
            tier=ActionTier.REVERSIBLE,
            blocked_reason=None,
            argv=tuple(effective),
            executable=exe,
            flags=flags,
        )

    if warnings:
        return ShellInspectionResult(
            tier=ActionTier.IMPACTFUL,
            blocked_reason=None,
            argv=tuple(effective),
            executable=exe,
            flags=flags,
            warnings=tuple(warnings),
        )

    return ShellInspectionResult(
        tier=ActionTier.READ_ONLY,
        blocked_reason=None,
        argv=tuple(effective),
        executable=exe,
        flags=flags,
    )


class SandboxedShellExecutor:
    """Executes shell commands under working-dir confinement, timeouts, caps & optional bwrap."""

    def __init__(
        self,
        *,
        working_dir: Path | None = None,
        timeout_s: float = 12.0,
        max_output_chars: int = 12000,
        sandbox_mode: str = "auto",
    ) -> None:
        self.working_dir = (working_dir or Path.cwd()).expanduser().resolve(strict=False)
        self.timeout_s = max(1.0, min(60.0, float(timeout_s)))
        self.max_output_chars = max(512, int(max_output_chars))
        self.sandbox_mode = sandbox_mode.lower().strip() or "auto"
        if self.sandbox_mode not in {"auto", "bwrap", "systemd", "process"}:
            raise ValueError(
                "Unsupported sandbox_mode "
                f"{self.sandbox_mode!r}; expected auto, bwrap, systemd, or process"
            )
        self._bwrap_available: bool | None = None

    def _probe_bwrap(self) -> bool:
        if self._bwrap_available is not None:
            return self._bwrap_available
        if not shutil.which("bwrap"):
            self._bwrap_available = False
            return False
        try:
            res = subprocess.run(
                ["bwrap", "--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc", "true"],
                capture_output=True,
                timeout=3.0,
                check=False,
            )
            self._bwrap_available = res.returncode == 0
        except Exception:
            self._bwrap_available = False
        return self._bwrap_available

    def build_bwrap_argv(self, command: str, *, cwd: Path) -> list[str]:
        """Construct bubblewrap command isolating root FS read-only and masking dotfiles."""
        argv: list[str] = [
            "bwrap",
            "--unshare-pid",
            "--die-with-parent",
            "--new-session",
            "--ro-bind",
            "/",
            "/",
            "--dev",
            "/dev",
            "--proc",
            "/proc",
        ]
        if Path("/tmp").is_dir():
            argv.extend(["--bind", "/tmp", "/tmp"])
        if cwd.is_dir() and str(cwd) != "/tmp":
            argv.extend(["--bind", str(cwd), str(cwd)])

        xdg_rt = os.environ.get("XDG_RUNTIME_DIR", "")
        if xdg_rt and Path(xdg_rt).is_dir():
            argv.extend(["--bind", xdg_rt, xdg_rt])

        # Mask user credential folders inside sandbox even if cwd is under $HOME
        home = Path.home()
        for sens in (home / ".ssh", home / ".gnupg", home / ".aws", home / ".config" / "sidr"):
            if sens.is_dir():
                argv.extend(["--tmpfs", str(sens)])

        argv.extend(["--chdir", str(cwd), "--", "sh", "-c", command])
        return argv

    def build_systemd_argv(self, command: str, *, cwd: Path) -> list[str]:
        return [
            "systemd-run",
            "--user",
            "--scope",
            "--quiet",
            f"--working-directory={cwd}",
            "--",
            "sh",
            "-c",
            command,
        ]

    def run(
        self,
        command: str,
        *,
        working_dir: Path | None = None,
        timeout_s: float | None = None,
        cancel_check: Callable[[], bool] | None = None,
        on_spawn: Callable[[subprocess.Popen[str]], None] | None = None,
        on_exit: Callable[[subprocess.Popen[str]], None] | None = None,
    ) -> SandboxRunResult:
        cwd = (working_dir or self.working_dir).expanduser().resolve(strict=False)
        if not cwd.is_dir():
            return SandboxRunResult(
                ok=False,
                returncode=2,
                output=f"Working directory does not exist: {cwd}",
                backend="error",
            )

        timeout = max(1.0, min(60.0, float(timeout_s or self.timeout_s)))
        env = scrubbed_subprocess_env()
        fallback_reason = ""
        backend = "process"
        argv: list[str] = ["sh", "-c", command]

        if self.sandbox_mode == "bwrap":
            if self._probe_bwrap():
                argv = self.build_bwrap_argv(command, cwd=cwd)
                backend = "bwrap"
            else:
                return SandboxRunResult(
                    ok=False,
                    returncode=125,
                    output=(
                        "Command not executed: bubblewrap isolation is required but "
                        "unavailable. Install/configure bwrap or explicitly select "
                        "sandbox_mode='process' for a trusted development context."
                    ),
                    backend="error",
                    fallback_reason="bwrap_unavailable",
                )
        elif self.sandbox_mode == "systemd":
            if shutil.which("systemd-run"):
                argv = self.build_systemd_argv(command, cwd=cwd)
                backend = "systemd-run"
            else:
                return SandboxRunResult(
                    ok=False,
                    returncode=125,
                    output="Command not executed: systemd-run was requested but is unavailable.",
                    backend="error",
                    fallback_reason="systemd_run_unavailable",
                )
        elif self.sandbox_mode == "auto":
            if self._probe_bwrap():
                argv = self.build_bwrap_argv(command, cwd=cwd)
                backend = "bwrap"
            else:
                return SandboxRunResult(
                    ok=False,
                    returncode=125,
                    output=(
                        "Command not executed: bubblewrap isolation is required but "
                        "unavailable. Install/configure bwrap or explicitly select "
                        "sandbox_mode='process' for a trusted development context."
                    ),
                    backend="error",
                    fallback_reason="bwrap_unavailable",
                )

        if cancel_check is None and on_spawn is None:
            try:
                proc = subprocess.run(
                    argv,
                    cwd=str(cwd),
                    env=env,
                    capture_output=True,
                    text=True,
                    timeout=timeout,
                    check=False,
                )
            except subprocess.TimeoutExpired:
                return SandboxRunResult(
                    ok=False,
                    returncode=124,
                    output=f"Command timed out after {timeout:.1f}s",
                    backend=backend,
                    fallback_reason=fallback_reason,
                )
            stdout_txt = proc.stdout or ""
            stderr_txt = proc.stderr or ""
            returncode = proc.returncode
        else:
            popen_proc = subprocess.Popen(
                argv,
                cwd=str(cwd),
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                start_new_session=True,
            )
            if on_spawn is not None:
                on_spawn(popen_proc)
            deadline = time.monotonic() + timeout
            cancelled = False
            timed_out = False
            try:
                while popen_proc.poll() is None:
                    if cancel_check is not None and cancel_check():
                        cancelled = True
                        self._terminate_process_group(popen_proc)
                        break
                    if time.monotonic() >= deadline:
                        timed_out = True
                        self._terminate_process_group(popen_proc)
                        break
                    time.sleep(0.03)
                stdout_txt, stderr_txt = popen_proc.communicate(timeout=1.0)
            except subprocess.TimeoutExpired:
                self._terminate_process_group(popen_proc, force=True)
                stdout_txt, stderr_txt = popen_proc.communicate()
            finally:
                if on_exit is not None:
                    on_exit(popen_proc)

            if cancelled:
                return SandboxRunResult(
                    ok=False,
                    returncode=130,
                    output="Command cancelled and child process group terminated",
                    backend=backend,
                    fallback_reason=fallback_reason,
                )
            if timed_out:
                return SandboxRunResult(
                    ok=False,
                    returncode=124,
                    output=f"Command timed out after {timeout:.1f}s",
                    backend=backend,
                    fallback_reason=fallback_reason,
                )
            returncode = int(popen_proc.returncode or 0)

        combined = stdout_txt + (("\n" + stderr_txt) if stderr_txt else "")
        trimmed = combined.strip()
        if len(trimmed) > self.max_output_chars:
            trimmed = trimmed[: self.max_output_chars - 16] + "\n...[truncated]"
        return SandboxRunResult(
            ok=returncode == 0,
            returncode=returncode,
            output=trimmed or f"(exit {returncode})",
            backend=backend,
            fallback_reason=fallback_reason,
        )

    @staticmethod
    def _terminate_process_group(
        proc: subprocess.Popen[str], *, force: bool = False
    ) -> None:
        if proc.poll() is not None:
            return
        sig = signal.SIGKILL if force else signal.SIGTERM
        try:
            os.killpg(os.getpgid(proc.pid), sig)
        except Exception:
            with contextlib.suppress(Exception):
                proc.kill() if force else proc.terminate()
        if not force:
            try:
                proc.wait(timeout=0.35)
            except subprocess.TimeoutExpired:
                SandboxedShellExecutor._terminate_process_group(proc, force=True)
