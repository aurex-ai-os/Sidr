"""Project-root discovery, confinement policy, .gitignore handling & toolchain mapping."""

from __future__ import annotations

import fnmatch
import json
import os
import re
import shutil
from collections.abc import Iterable, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from ..security.paths import PathPolicy
from ..security.redaction import redact_secrets

ROOT_MARKERS: tuple[str, ...] = (
    ".git",
    "pyproject.toml",
    "package.json",
    "Cargo.toml",
    "CMakeLists.txt",
    "go.mod",
    "meson.build",
    "Makefile",
)

SKIP_WALK_DIRS: frozenset[str] = frozenset(
    {
        ".git",
        ".hg",
        ".svn",
        "node_modules",
        ".venv",
        "venv",
        "__pycache__",
        ".mypy_cache",
        ".pytest_cache",
        ".ruff_cache",
        "target",
        "dist",
        "build",
    }
)

_EXT_LANGUAGE_MAP: dict[str, str] = {
    ".py": "python",
    ".pyi": "python",
    ".qml": "qml",
    ".js": "javascript",
    ".mjs": "javascript",
    ".cjs": "javascript",
    ".ts": "typescript",
    ".tsx": "typescript",
    ".jsx": "javascript",
    ".rs": "rust",
    ".go": "go",
    ".c": "c",
    ".h": "c",
    ".cpp": "cpp",
    ".cc": "cpp",
    ".hpp": "cpp",
    ".sh": "shell",
    ".lua": "lua",
}

_TOML_TOOL_RE = re.compile(r"\[tool\.([A-Za-z0-9_-]+)")


def wrap_untrusted_repo_content(text: str, *, label: str = "repository") -> str:
    """Scrub secrets and wrap repository files/logs as untrusted model input."""
    cleaned = redact_secrets(text or "")
    cleaned = cleaned.replace("<untrusted_repo_content", "&lt;untrusted_repo_content")
    cleaned = cleaned.replace("</untrusted_repo_content>", "&lt;/untrusted_repo_content&gt;")
    safe_label = re.sub(r"[^A-Za-z0-9._:/-]", "_", label)[:120] or "repository"
    return f'<untrusted_repo_content source="{safe_label}">\n{cleaned}\n</untrusted_repo_content>'


def _normalize_allowed_roots(allowed_project_roots: Sequence[str | Path]) -> tuple[Path, ...]:
    out: list[Path] = []
    for raw in allowed_project_roots:
        s = str(raw).strip()
        if not s:
            continue
        canon = Path(s).expanduser().resolve(strict=False)
        if canon not in out:
            out.append(canon)
    return tuple(out)


def is_within_allowed_roots(candidate: Path, allowed_roots: Sequence[Path]) -> bool:
    """Return True when `allowed_roots` is empty or `candidate` stays inside one of them."""
    if not allowed_roots:
        return True
    canon = candidate.expanduser().resolve(strict=False)
    return any(canon == root or canon.is_relative_to(root) for root in allowed_roots)


def resolve_confined_project_root(
    raw_path: str | Path | None = None,
    *,
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
) -> Path:
    """Resolve `project_root` canonically and enforce `PathPolicy` + `allowed_project_roots`."""
    policy = path_policy or PathPolicy(working_dir=working_dir)
    base_dir = (working_dir or policy.working_dir or Path.cwd()).expanduser().resolve(strict=False)
    raw_str = str(raw_path).strip() if raw_path is not None else ""
    target_arg = raw_str or str(base_dir)

    res = policy.resolve_path(target_arg, working_dir=base_dir)
    if res.is_blocked_for_write:
        raise PermissionError(
            f"BLOCKED (scope): project_root '{res.canonical}' violates PathPolicy "
            f"({res.matched_rule or 'protected_path'})."
        )

    allowed = _normalize_allowed_roots(allowed_project_roots)
    if not is_within_allowed_roots(res.canonical, allowed):
        raise PermissionError(
            f"BLOCKED (scope): project_root '{res.canonical}' is outside "
            "agents.allowed_project_roots."
        )

    if not res.canonical.exists() or not res.canonical.is_dir():
        raise FileNotFoundError(f"Project root directory does not exist: {res.canonical}")
    return res.canonical


def resolve_repo_subpath(
    project_root: Path,
    raw_subpath: str | Path,
    *,
    path_policy: PathPolicy | None = None,
    for_write: bool = False,
) -> Path:
    """Resolve a path strictly inside `project_root`, blocking symlink escapes & credentials."""
    policy = path_policy or PathPolicy(working_dir=project_root)
    raw_str = str(raw_subpath or "").strip()
    if not raw_str:
        raise ValueError("Repository subpath cannot be empty")
    res = policy.resolve_path(raw_str, working_dir=project_root)
    blocked = res.is_blocked_for_write if for_write else res.is_blocked_for_read
    if blocked:
        raise PermissionError(
            f"BLOCKED ({res.matched_rule or 'sensitive_path'}): {raw_str}"
        )
    if res.canonical != project_root and not res.canonical.is_relative_to(project_root):
        raise PermissionError(
            f"BLOCKED (scope): path '{res.canonical}' escapes project_root '{project_root}'."
        )
    return res.canonical


def discover_project_root(
    start_path: str | Path | None = None,
    *,
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
) -> Path:
    """Walk upward from `start_path` for repo markers without escaping scope policy."""
    policy = path_policy or PathPolicy(working_dir=working_dir)
    start = resolve_confined_project_root(
        start_path,
        path_policy=policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
    )
    allowed = _normalize_allowed_roots(allowed_project_roots)

    for candidate in (start, *start.parents):
        res = policy.resolve_path(str(candidate), working_dir=candidate)
        if res.is_blocked_for_write:
            break
        if not is_within_allowed_roots(candidate, allowed):
            break
        if any((candidate / marker).exists() for marker in ROOT_MARKERS):
            return candidate
    return start


def parse_gitignore_patterns(project_root: Path) -> tuple[str, ...]:
    """Load simple glob rules from `<project_root>/.gitignore` (ignoring negations/comments)."""
    gi = project_root / ".gitignore"
    if not gi.is_file():
        return ()
    try:
        raw = gi.read_text(encoding="utf-8", errors="ignore")[:65536]
    except OSError:
        return ()
    patterns: list[str] = []
    for line in raw.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#") or stripped.startswith("!"):
            continue
        patterns.append(stripped)
    return tuple(patterns)


def matches_gitignore(rel_posix: str, *, is_dir: bool, patterns: Sequence[str]) -> bool:
    """Lightweight `.gitignore` glob matcher over repository-relative POSIX paths."""
    if not patterns:
        return False
    parts = rel_posix.split("/")
    name = parts[-1]
    for raw_pat in patterns:
        pat = raw_pat.strip()
        if not pat:
            continue
        dir_only = pat.endswith("/")
        pat_core = pat.rstrip("/")
        anchored = pat_core.startswith("/")
        pat_core = pat_core.lstrip("/")
        if not pat_core:
            continue
        if dir_only:
            # Directory rule ignores both matching directory and descendants underneath it
            if anchored:
                if rel_posix == pat_core or rel_posix.startswith(pat_core + "/"):
                    return True
            else:
                if is_dir and fnmatch.fnmatch(name, pat_core):
                    return True
                if any(fnmatch.fnmatch(seg, pat_core) for seg in parts[:-1]):
                    return True
                if fnmatch.fnmatch(rel_posix, pat_core) or rel_posix.startswith(pat_core + "/"):
                    return True
            continue
        if "/" in pat_core:
            if fnmatch.fnmatch(rel_posix, pat_core):
                return True
        else:
            if fnmatch.fnmatch(name, pat_core) or any(
                fnmatch.fnmatch(seg, pat_core) for seg in parts[:-1]
            ):
                return True
    return False


def discover_project_files(
    project_root: Path,
    *,
    path_policy: PathPolicy | None = None,
    max_files: int = 500,
) -> tuple[list[str], list[str], int]:
    """Walk `project_root` safely respecting `.gitignore`, symlinks, and `PathPolicy`."""
    policy = path_policy or PathPolicy(working_dir=project_root)
    patterns = parse_gitignore_patterns(project_root)
    safe_files: list[str] = []
    excluded_sensitive: list[str] = []

    for dirpath, dirnames, filenames in os.walk(project_root, followlinks=False):
        cur_dir = Path(dirpath)
        kept_dirs: list[str] = []
        for dname in sorted(dirnames):
            if dname in SKIP_WALK_DIRS:
                continue
            cand_dir = cur_dir / dname
            if cand_dir.is_symlink():
                continue
            rel_dir = cand_dir.relative_to(project_root).as_posix()
            res_dir = policy.resolve_path(str(cand_dir), working_dir=project_root)
            if res_dir.is_blocked_for_read:
                excluded_sensitive.append(rel_dir + "/")
                continue
            if matches_gitignore(rel_dir, is_dir=True, patterns=patterns):
                continue
            kept_dirs.append(dname)
        dirnames[:] = kept_dirs

        for fname in sorted(filenames):
            cand_file = cur_dir / fname
            rel_file = cand_file.relative_to(project_root).as_posix()
            if cand_file.is_symlink():
                res_link = policy.resolve_path(str(cand_file), working_dir=project_root)
                if not res_link.canonical.is_relative_to(project_root):
                    excluded_sensitive.append(rel_file)
                    continue
                if res_link.is_blocked_for_read:
                    excluded_sensitive.append(rel_file)
                    continue
            res_file = policy.resolve_path(str(cand_file), working_dir=project_root)
            if res_file.is_blocked_for_read:
                excluded_sensitive.append(rel_file)
                continue
            if matches_gitignore(rel_file, is_dir=False, patterns=patterns):
                continue
            safe_files.append(rel_file)
            if len(safe_files) >= max_files:
                return (safe_files, excluded_sensitive, len(patterns))

    return (safe_files, excluded_sensitive, len(patterns))


@dataclass(frozen=True, slots=True)
class WorkspaceContext:
    """Detected developer workspace metadata confined to a validated `project_root`."""

    project_root: Path
    name: str
    is_git_repo: bool
    markers: tuple[str, ...] = ()
    languages: tuple[str, ...] = ()
    toolchains: tuple[str, ...] = ()
    test_commands: tuple[str, ...] = ()
    lint_commands: tuple[str, ...] = ()
    build_commands: tuple[str, ...] = ()
    file_count: int = 0
    ignored_patterns_count: int = 0
    excluded_sensitive_files: tuple[str, ...] = ()
    sample_files: tuple[str, ...] = ()
    notes: tuple[str, ...] = field(default_factory=tuple)

    def to_dict(self) -> dict[str, Any]:
        return {
            "project_root": str(self.project_root),
            "name": self.name,
            "is_git_repo": self.is_git_repo,
            "markers": list(self.markers),
            "languages": list(self.languages),
            "toolchains": list(self.toolchains),
            "test_commands": list(self.test_commands),
            "lint_commands": list(self.lint_commands),
            "build_commands": list(self.build_commands),
            "file_count": self.file_count,
            "ignored_patterns_count": self.ignored_patterns_count,
            "excluded_sensitive_files": list(self.excluded_sensitive_files),
            "sample_files": list(self.sample_files),
            "notes": list(self.notes),
        }


def _dedup_ordered(items: Iterable[str]) -> tuple[str, ...]:
    seen: list[str] = []
    for item in items:
        s = item.strip()
        if s and s not in seen:
            seen.append(s)
    return tuple(seen)


def detect_workspace_context(
    project_root: str | Path | None = None,
    *,
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
    max_files: int = 80,
) -> WorkspaceContext:
    """Discover repo root markers, languages, test/build toolchains & policy-safe file list."""
    policy = path_policy or PathPolicy(working_dir=working_dir)
    root = discover_project_root(
        project_root,
        path_policy=policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
    )

    markers = tuple(m for m in ROOT_MARKERS if (root / m).exists())
    safe_files, excluded_sensitive, gi_count = discover_project_files(
        root, path_policy=policy, max_files=max(500, max_files)
    )

    languages: list[str] = []
    for rel in safe_files:
        suffix = Path(rel).suffix.lower()
        lang = _EXT_LANGUAGE_MAP.get(suffix)
        if lang:
            languages.append(lang)

    toolchains: list[str] = []
    test_cmds: list[str] = []
    lint_cmds: list[str] = []
    build_cmds: list[str] = []

    if (root / ".git").exists():
        toolchains.append("git")

    # Python detection
    py_venv_pytest = root / ".venv" / "bin" / "pytest"
    py_sub_venv_pytest = root / "services" / ".venv" / "bin" / "pytest"
    has_python = (
        "python" in languages
        or (root / "pyproject.toml").is_file()
        or (root / "setup.py").is_file()
        or (root / "pytest.ini").is_file()
    )
    if has_python:
        if "python" not in languages:
            languages.append("python")
        toolchains.append("python")
        pyproject = root / "pyproject.toml"
        if pyproject.is_file():
            try:
                py_text = pyproject.read_text(encoding="utf-8", errors="ignore")[:32768]
                for tool_name in _TOML_TOOL_RE.findall(py_text):
                    toolchains.append(tool_name.lower())
            except OSError:
                pass
        if py_venv_pytest.is_file():
            toolchains.append("pytest")
            test_cmds.append(".venv/bin/pytest -q")
        elif py_sub_venv_pytest.is_file() or any(
            "test_" in f or f.startswith("tests/") for f in safe_files
        ):
            toolchains.append("pytest")
            test_cmds.append("pytest -q")

        if (root / ".venv" / "bin" / "ruff").is_file() or "ruff" in toolchains:
            lint_cmds.append(
                ".venv/bin/ruff check ."
                if (root / ".venv" / "bin" / "ruff").is_file()
                else "ruff check ."
            )
        if (root / ".venv" / "bin" / "mypy").is_file() or "mypy" in toolchains:
            lint_cmds.append(
                ".venv/bin/mypy --strict ."
                if (root / ".venv" / "bin" / "mypy").is_file()
                else "mypy ."
            )

    # Node / TypeScript / JavaScript detection
    pkg_json = root / "package.json"
    if pkg_json.is_file():
        toolchains.append("npm")
        try:
            pkg_data = json.loads(pkg_json.read_text(encoding="utf-8", errors="ignore")[:32768])
        except Exception:
            pkg_data = {}
        scripts = pkg_data.get("scripts", {}) if isinstance(pkg_data, dict) else {}
        if isinstance(scripts, dict):
            if "test" in scripts:
                test_cmds.append("npm test")
            if "lint" in scripts:
                lint_cmds.append("npm run lint")
            if "build" in scripts:
                build_cmds.append("npm run build")

    # Rust detection
    if (root / "Cargo.toml").is_file():
        if "rust" not in languages:
            languages.append("rust")
        toolchains.append("cargo")
        test_cmds.append("cargo test")
        build_cmds.append("cargo build")
        lint_cmds.append("cargo clippy")

    # Go detection
    if (root / "go.mod").is_file():
        if "go" not in languages:
            languages.append("go")
        toolchains.append("go")
        test_cmds.append("go test ./...")
        build_cmds.append("go build ./...")

    # CMake / C++ detection
    if (root / "CMakeLists.txt").is_file():
        toolchains.append("cmake")
        build_cmds.append("cmake --build build")
        test_cmds.append("ctest --test-dir build --output-on-failure")

    # QML / Quickshell detection
    if "qml" in languages:
        toolchains.append("quickshell")
        if shutil.which("qmllint"):
            toolchains.append("qmllint")
            lint_cmds.append("qmllint shell")

    if (root / "Makefile").is_file():
        toolchains.append("make")
        if not build_cmds:
            build_cmds.append("make")

    notes: list[str] = []
    if excluded_sensitive:
        notes.append(
            f"Excluded {len(excluded_sensitive)} sensitive or out-of-scope file(s) via PathPolicy."
        )

    return WorkspaceContext(
        project_root=root,
        name=root.name or str(root),
        is_git_repo=(root / ".git").exists(),
        markers=markers,
        languages=_dedup_ordered(languages),
        toolchains=_dedup_ordered(toolchains),
        test_commands=_dedup_ordered(test_cmds),
        lint_commands=_dedup_ordered(lint_cmds),
        build_commands=_dedup_ordered(build_cmds),
        file_count=len(safe_files),
        ignored_patterns_count=gi_count,
        excluded_sensitive_files=tuple(excluded_sensitive[:50]),
        sample_files=tuple(safe_files[:max_files]),
        notes=tuple(notes),
    )
