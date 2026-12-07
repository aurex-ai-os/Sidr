"""Safe installation, update, enable/disable state, and removal of local SKILL.md packs."""

from __future__ import annotations

import os
import shutil
from collections.abc import Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from ai_shell.config import ShellConfig, load_config, save_config

from ..security.paths import SYSTEM_PROTECTED_ROOTS, PathPolicy
from .validation import (
    _SKILL_NAME_RE,
    SkillManifest,
    detect_skill_conflicts,
    validate_skill_file,
)


def default_skills_dir() -> Path:
    """Return user skill installation directory (~/.local/share/sidr/skills)."""
    return Path.home() / ".local" / "share" / "sidr" / "skills"


@dataclass(slots=True)
class SkillInstallResult:
    """Structured result for skill install/update/remove/toggle operations."""

    ok: bool
    name: str
    action: str
    dest_path: Path | None = None
    errors: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return {
            "ok": self.ok,
            "name": self.name,
            "action": self.action,
            "dest_path": str(self.dest_path) if self.dest_path else "",
            "errors": list(self.errors),
            "warnings": list(self.warnings),
        }


def _validate_safe_skill_name(name: str) -> str | None:
    cleaned = name.strip()
    if not cleaned:
        return "Skill name must not be empty"
    if "/" in cleaned or "\\" in cleaned or ".." in cleaned or cleaned.startswith("."):
        return f"Path traversal or hidden name rejected in skill identifier: {name!r}"
    if not _SKILL_NAME_RE.match(cleaned):
        return f"Invalid skill name {name!r}"
    return None


def _resolve_contained_child(root: Path, child_name: str) -> tuple[Path | None, str | None]:
    name_err = _validate_safe_skill_name(child_name)
    if name_err is not None:
        return (None, name_err)

    policy = PathPolicy(protected_roots=SYSTEM_PROTECTED_ROOTS, working_dir=root)
    canonical_root = root.expanduser().resolve(strict=False)
    root_res = policy.resolve_path(str(canonical_root), working_dir=canonical_root)
    if root_res.is_blocked_for_write:
        return (None, f"Skills directory is in protected path: {root_res.matched_rule}")

    candidate = canonical_root / child_name.strip()
    if candidate.is_symlink():
        return (None, f"Symlink skill destination refused: {candidate}")
    resolved = candidate.resolve(strict=False)
    if resolved != canonical_root / child_name.strip():
        return (None, f"Canonical path escape refused: {candidate}")
    try:
        resolved.relative_to(canonical_root)
    except ValueError:
        return (None, f"Destination escapes skills root {canonical_root}")
    return (resolved, None)


def _verify_source_tree_safe(src_root: Path) -> list[str]:
    """Ensure source skill dir has no symlinks escaping root or touching system paths."""
    errors: list[str] = []
    canonical_src = src_root.resolve(strict=False)
    policy = PathPolicy(protected_roots=SYSTEM_PROTECTED_ROOTS, working_dir=canonical_src)

    for dirpath, dirnames, filenames in os.walk(canonical_src, followlinks=False):
        dp = Path(dirpath)
        for dname in list(dirnames):
            entry = dp / dname
            if entry.is_symlink():
                errors.append(f"Refusing symlink directory inside skill bundle: {entry}")
                dirnames.remove(dname)
        for fname in filenames:
            entry = dp / fname
            if entry.is_symlink():
                errors.append(f"Refusing symlink file inside skill bundle: {entry}")
                continue
            target_res = policy.resolve_path(str(entry), working_dir=canonical_src)
            if target_res.is_sensitive_credential or target_res.is_strict_blocked_system:
                errors.append(f"Protected path entry refused inside skill bundle: {entry}")
    return errors


def install_skill(
    source_dir: Path,
    *,
    dest_root: Path | None = None,
    overwrite: bool = False,
    existing_manifests: Sequence[SkillManifest] = (),
) -> SkillInstallResult:
    """Validate a local skill pack and install/update it inside `dest_root` safely."""
    src = Path(source_dir).expanduser()
    if src.is_symlink():
        return SkillInstallResult(
            ok=False,
            name="",
            action="install",
            errors=[f"Symlink source directory refused: {src}"],
        )
    canonical_src = src.resolve(strict=False)
    if not canonical_src.is_dir():
        return SkillInstallResult(
            ok=False,
            name="",
            action="install",
            errors=[f"Skill source directory does not exist: {src}"],
        )

    skill_md = canonical_src / "SKILL.md"
    if not skill_md.is_file() or skill_md.is_symlink():
        return SkillInstallResult(
            ok=False,
            name="",
            action="install",
            errors=[f"Missing regular SKILL.md in {canonical_src}"],
        )

    tree_errors = _verify_source_tree_safe(canonical_src)
    if tree_errors:
        return SkillInstallResult(ok=False, name="", action="install", errors=tree_errors)

    validation = validate_skill_file(skill_md, strict=True)
    if not validation.ok or validation.manifest is None:
        return SkillInstallResult(
            ok=False,
            name=validation.manifest.name if validation.manifest else "",
            action="install",
            errors=validation.errors or ["Manifest validation failed"],
            warnings=validation.warnings,
        )

    manifest = validation.manifest
    root = (dest_root or default_skills_dir()).expanduser()
    dest_dir, path_err = _resolve_contained_child(root, manifest.name)
    if path_err or dest_dir is None:
        return SkillInstallResult(
            ok=False,
            name=manifest.name,
            action="install",
            errors=[path_err or "Invalid skill destination"],
            warnings=validation.warnings,
        )

    action = "update" if dest_dir.exists() else "install"
    if dest_dir.exists() and not overwrite:
        return SkillInstallResult(
            ok=False,
            name=manifest.name,
            action="install",
            dest_path=dest_dir,
            errors=[
                f"Skill '{manifest.name}' already installed at {dest_dir} "
                "(pass --overwrite to update)"
            ],
            warnings=validation.warnings,
        )

    filtered_existing = [
        m for m in existing_manifests if m.name.strip().lower() != manifest.name.lower()
    ]
    conflicts = detect_skill_conflicts([*filtered_existing, manifest])
    conflict_errors = [c.detail for c in conflicts if c.severity == "error"]
    conflict_warnings = [c.detail for c in conflicts if c.severity != "error"]
    if conflict_errors:
        return SkillInstallResult(
            ok=False,
            name=manifest.name,
            action=action,
            dest_path=dest_dir,
            errors=conflict_errors,
            warnings=[*validation.warnings, *conflict_warnings],
        )

    root.mkdir(parents=True, exist_ok=True)
    staging = root.resolve(strict=False) / f".{manifest.name}.staging"
    if staging.exists():
        shutil.rmtree(staging)
    try:
        shutil.copytree(
            canonical_src,
            staging,
            symlinks=False,
            ignore=shutil.ignore_patterns(".git", "__pycache__", "*.pyc"),
        )
        if dest_dir.exists():
            shutil.rmtree(dest_dir)
        staging.rename(dest_dir)
    except OSError as exc:
        if staging.exists():
            shutil.rmtree(staging, ignore_errors=True)
        return SkillInstallResult(
            ok=False,
            name=manifest.name,
            action=action,
            dest_path=dest_dir,
            errors=[f"Failed to install skill '{manifest.name}': {exc}"],
            warnings=[*validation.warnings, *conflict_warnings],
        )

    return SkillInstallResult(
        ok=True,
        name=manifest.name,
        action=action,
        dest_path=dest_dir,
        warnings=[*validation.warnings, *conflict_warnings],
    )


def remove_skill(name: str, *, skills_root: Path | None = None) -> SkillInstallResult:
    """Safely remove an installed skill directory inside `skills_root`."""
    root = (skills_root or default_skills_dir()).expanduser()
    target, err = _resolve_contained_child(root, name)
    if err or target is None:
        return SkillInstallResult(
            ok=False,
            name=name,
            action="remove",
            errors=[err or "Invalid skill name"],
        )
    if not target.exists():
        return SkillInstallResult(
            ok=False,
            name=name,
            action="remove",
            dest_path=target,
            errors=[f"Installed skill '{name}' not found at {target}"],
        )
    try:
        shutil.rmtree(target)
    except OSError as exc:
        return SkillInstallResult(
            ok=False,
            name=name,
            action="remove",
            dest_path=target,
            errors=[f"Failed to remove skill '{name}': {exc}"],
        )
    return SkillInstallResult(ok=True, name=name, action="remove", dest_path=target)


def set_skill_enabled(
    name: str,
    enabled: bool,
    *,
    config_path: Path | None = None,
    config: ShellConfig | None = None,
) -> dict[str, Any]:
    """Enable or disable a skill in ShellConfig.integrations.disabled_skills."""
    name_err = _validate_safe_skill_name(name)
    if name_err is not None:
        return {"ok": False, "name": name, "error": name_err}
    cleaned = name.strip()
    cfg = (
        config
        if config is not None
        else load_config(config_path, fallback_on_error=config_path is None)
    )
    disabled = list(cfg.integrations.disabled_skills)
    norm_lower = cleaned.lower()
    if enabled:
        cfg.integrations.disabled_skills = [d for d in disabled if d.lower() != norm_lower]
    elif all(d.lower() != norm_lower for d in disabled):
        disabled.append(cleaned)
        cfg.integrations.disabled_skills = disabled
    saved = save_config(cfg, config_path)
    return {
        "ok": True,
        "name": cleaned,
        "enabled": bool(enabled),
        "config_path": str(saved),
        "disabled_skills": list(cfg.integrations.disabled_skills),
    }
