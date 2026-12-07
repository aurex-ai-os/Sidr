"""Canonical & symlink-safe path resolution and protected path enforcement."""

from __future__ import annotations

import os
from collections.abc import Iterable
from dataclasses import dataclass
from pathlib import Path

from ai_shell.config import ActionTier

SYSTEM_PROTECTED_ROOTS: tuple[str, ...] = (
    "/etc",
    "/usr",
    "/boot",
    "/var",
    "/root",
    "/sys",
    "/proc",
    "/dev",
)

STRICT_BLOCKED_SYSTEM_ROOTS: tuple[str, ...] = (
    "/root",
    "/boot",
    "/sys",
    "/proc",
    "/dev",
)

STRICT_BLOCKED_SYSTEM_FILES: tuple[str, ...] = (
    "/etc/shadow",
    "/etc/gshadow",
    "/etc/sudoers",
    "/etc/sudoers.d",
    "/etc/master.passwd",
)

SENSITIVE_DIR_NAMES: frozenset[str] = frozenset({".ssh", ".gnupg", ".aws"})

SENSITIVE_FILE_NAMES: frozenset[str] = frozenset(
    {
        ".approval_hmac.key",
        ".env",
        ".env.development",
        ".env.local",
        ".env.production",
        ".git-credentials",
        ".netrc",
        "authorized_keys",
        "id_dsa",
        "id_ecdsa",
        "id_ed25519",
        "id_rsa",
        "secrets.env",
    }
)

SENSITIVE_FILE_SUFFIXES: frozenset[str] = frozenset(
    {".pem", ".key", ".p12", ".pfx", ".kdbx", ".jks"}
)

BENIGN_ENV_NAMES: frozenset[str] = frozenset({".env.example", ".env.sample", ".env.template"})


@dataclass(frozen=True, slots=True)
class PathResolution:
    """Result of canonicalizing an untrusted path before classification or I/O."""

    raw: str
    logical: Path
    canonical: Path
    is_protected_system: bool
    is_strict_blocked_system: bool
    is_sensitive_credential: bool
    matched_rule: str
    escaped_via_symlink: bool

    @property
    def is_blocked_for_write(self) -> bool:
        return (
            self.is_protected_system
            or self.is_strict_blocked_system
            or self.is_sensitive_credential
        )

    @property
    def is_blocked_for_read(self) -> bool:
        return self.is_strict_blocked_system or self.is_sensitive_credential


def _is_relative_to(path: Path, ancestor: Path) -> bool:
    try:
        path.relative_to(ancestor)
        return True
    except ValueError:
        return False


class PathPolicy:
    """Resolves ~, .., and symlinks, then enforces protected & credential path rules."""

    def __init__(
        self,
        *,
        protected_roots: Iterable[str] | None = None,
        extra_sensitive_paths: Iterable[Path] | None = None,
        working_dir: Path | None = None,
    ) -> None:
        self.working_dir = (working_dir or Path.cwd()).expanduser().resolve(strict=False)
        raw_roots = list(protected_roots) if protected_roots is not None else list(
            SYSTEM_PROTECTED_ROOTS
        )
        # Preserve both logical and resolved roots (e.g. /bin -> /usr/bin)
        expanded_roots: list[Path] = []
        for entry in raw_roots:
            p = Path(entry).expanduser()
            expanded_roots.append(Path(os.path.normpath(str(p))))
            resolved_p = p.resolve(strict=False)
            if resolved_p not in expanded_roots:
                expanded_roots.append(resolved_p)
        self.protected_roots: tuple[Path, ...] = tuple(expanded_roots)

        strict_roots: list[Path] = []
        for entry in STRICT_BLOCKED_SYSTEM_ROOTS:
            p = Path(entry)
            strict_roots.append(p)
            rp = p.resolve(strict=False)
            if rp not in strict_roots:
                strict_roots.append(rp)
        self.strict_blocked_roots: tuple[Path, ...] = tuple(strict_roots)

        strict_files: list[Path] = []
        for entry in STRICT_BLOCKED_SYSTEM_FILES:
            p = Path(entry)
            strict_files.append(p)
            rp = p.resolve(strict=False)
            if rp not in strict_files:
                strict_files.append(rp)
        self.strict_blocked_files: tuple[Path, ...] = tuple(strict_files)

        self.extra_sensitive_paths: tuple[Path, ...] = tuple(
            Path(p).expanduser().resolve(strict=False) for p in (extra_sensitive_paths or ())
        )

    def _home_sensitive_dirs(self) -> tuple[Path, ...]:
        home = Path.home()
        dirs = [
            home / ".ssh",
            home / ".gnupg",
            home / ".aws",
            home / ".config" / "sidr" / "secrets.env",
        ]
        out: list[Path] = []
        for d in dirs:
            out.append(Path(os.path.normpath(str(d))))
            out.append(d.resolve(strict=False))
        return tuple(out)

    def resolve_path(self, raw_path: str, *, working_dir: Path | None = None) -> PathResolution:
        cleaned = (raw_path or "").strip()
        if not cleaned:
            raise ValueError("Path cannot be empty")
        if "\x00" in cleaned:
            raise PermissionError("Path contains NUL byte")

        base_dir = (working_dir or self.working_dir).expanduser().resolve(strict=False)
        expanded = Path(cleaned).expanduser()
        if not expanded.is_absolute():
            expanded = base_dir / expanded

        logical = Path(os.path.normpath(str(expanded)))
        canonical = logical.resolve(strict=False)
        escaped = canonical != logical

        matched_rule = ""
        is_protected_system = False
        is_strict_blocked_system = False
        is_sensitive_credential = False

        candidates = (canonical, logical)
        for cand in candidates:
            for root in self.strict_blocked_roots:
                if _is_relative_to(cand, root):
                    is_strict_blocked_system = True
                    is_protected_system = True
                    matched_rule = f"strict_system_root:{root}"
                    break
            if is_strict_blocked_system:
                break

            for sfile in self.strict_blocked_files:
                if _is_relative_to(cand, sfile):
                    is_strict_blocked_system = True
                    is_protected_system = True
                    matched_rule = f"strict_system_file:{sfile}"
                    break
            if is_strict_blocked_system:
                break

            for root in self.protected_roots:
                if _is_relative_to(cand, root):
                    is_protected_system = True
                    if not matched_rule:
                        matched_rule = f"protected_root:{root}"
                    break

        home_sens = self._home_sensitive_dirs()
        for cand in candidates:
            for sdir in (*home_sens, *self.extra_sensitive_paths):
                if _is_relative_to(cand, sdir):
                    is_sensitive_credential = True
                    matched_rule = f"sensitive_path:{sdir}"
                    break
            if is_sensitive_credential:
                break

            # Component-based checks catch local repo/test copies (.ssh, .env, id_rsa, *.pem)
            parts = cand.parts
            for dname in SENSITIVE_DIR_NAMES:
                if dname in parts:
                    is_sensitive_credential = True
                    matched_rule = f"sensitive_dir:{dname}"
                    break
            if is_sensitive_credential:
                break

            # Check ~/.config/sidr/secrets.env pattern even when HOME is relocated
            if len(parts) >= 3 and parts[-3:] == (".config", "sidr", "secrets.env"):
                is_sensitive_credential = True
                matched_rule = "sensitive_file:sidr_secrets_env"
                break

            name_low = cand.name.lower()
            if name_low not in BENIGN_ENV_NAMES and (
                name_low in SENSITIVE_FILE_NAMES
                or name_low.startswith(".env.")
                or any(name_low.endswith(sfx) for sfx in SENSITIVE_FILE_SUFFIXES)
            ):
                is_sensitive_credential = True
                matched_rule = f"sensitive_file:{cand.name}"
                break

        return PathResolution(
            raw=raw_path,
            logical=logical,
            canonical=canonical,
            is_protected_system=is_protected_system,
            is_strict_blocked_system=is_strict_blocked_system,
            is_sensitive_credential=is_sensitive_credential,
            matched_rule=matched_rule,
            escaped_via_symlink=escaped,
        )

    def classify_file_access(
        self,
        raw_path: str,
        *,
        mode: str = "read",
        working_dir: Path | None = None,
    ) -> tuple[ActionTier, PathResolution]:
        """Classify read/write/edit tool calls after full canonical & symlink resolution."""
        res = self.resolve_path(raw_path, working_dir=working_dir)
        if mode in ("write", "edit"):
            if res.is_blocked_for_write:
                return (ActionTier.DESTRUCTIVE_PRIVILEGED, res)
            return (ActionTier.IMPACTFUL, res)

        # Read mode: credential/shadow/kernel/root paths are strictly Tier 3 blocked;
        # other protected system roots (/etc, /usr, /var) require explicit human approval.
        if res.is_blocked_for_read:
            return (ActionTier.DESTRUCTIVE_PRIVILEGED, res)
        if res.is_protected_system:
            return (ActionTier.IMPACTFUL, res)
        return (ActionTier.READ_ONLY, res)
