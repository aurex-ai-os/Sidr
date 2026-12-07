"""Policy-safe document discovery, exclusions, size caps, and overlap chunking."""

from __future__ import annotations

import fnmatch
import os
from collections.abc import Iterable
from dataclasses import dataclass, field
from pathlib import Path

from ..security.paths import PathPolicy
from .parsers import SUPPORTED_DOCUMENT_EXTENSIONS

DEFAULT_CHUNK_CHARS = 1200
DEFAULT_CHUNK_OVERLAP_CHARS = 160

DEFAULT_EXCLUDED_GLOBS: tuple[str, ...] = (
    ".git/*",
    "*/.git/*",
    "node_modules/*",
    "*/node_modules/*",
    ".venv/*",
    "*/.venv/*",
    "venv/*",
    "*/venv/*",
    "__pycache__/*",
    "*/__pycache__/*",
    "*.pyc",
    "*.pyo",
    "*.so",
    "*.o",
    "*.a",
)


@dataclass(slots=True)
class DocumentChunk:
    """Cleanly bounded chunk slice derived from parsed document text."""

    chunk_index: int
    start_char: int
    end_char: int
    text: str
    token_count: int


@dataclass(slots=True)
class SkippedDocument:
    """Record describing why a candidate file was skipped during ingestion."""

    path: str
    reason: str


@dataclass(slots=True)
class IngestionScanResult:
    """Candidate documents validated against PathPolicy, exclusions, and file limits."""

    accepted: list[Path] = field(default_factory=list)
    skipped: list[SkippedDocument] = field(default_factory=list)


def _is_rel_to(path: Path, ancestor: Path) -> bool:
    try:
        path.relative_to(ancestor)
        return True
    except ValueError:
        return False


def _matches_excluded_path(
    canonical_file: Path,
    logical_file: Path,
    root: Path,
    excluded_paths: Iterable[str],
    excluded_globs: Iterable[str],
) -> str | None:
    rel_str = ""
    try:
        rel_str = logical_file.relative_to(root).as_posix()
    except ValueError:
        try:
            rel_str = canonical_file.relative_to(root.resolve(strict=False)).as_posix()
        except ValueError:
            rel_str = canonical_file.name

    for raw_excl in excluded_paths:
        cleaned = (raw_excl or "").strip()
        if not cleaned:
            continue
        if any(ch in cleaned for ch in ("*", "?", "[")):
            if (
                fnmatch.fnmatch(str(canonical_file), cleaned)
                or fnmatch.fnmatch(str(logical_file), cleaned)
                or fnmatch.fnmatch(rel_str, cleaned)
                or fnmatch.fnmatch(canonical_file.name, cleaned)
            ):
                return f"excluded_glob:{cleaned}"
            continue

        excl_path = Path(cleaned).expanduser()
        if not excl_path.is_absolute():
            rel_candidate = root / excl_path
            excl_canonical = rel_candidate.resolve(strict=False)
            excl_logical = Path(os.path.normpath(str(rel_candidate)))
            if _is_rel_to(canonical_file, excl_canonical) or _is_rel_to(logical_file, excl_logical):
                return f"excluded_path:{cleaned}"
            if cleaned in logical_file.parts or cleaned in canonical_file.parts:
                return f"excluded_component:{cleaned}"
        else:
            excl_canonical = excl_path.resolve(strict=False)
            excl_logical = Path(os.path.normpath(str(excl_path)))
            if _is_rel_to(canonical_file, excl_canonical) or _is_rel_to(logical_file, excl_logical):
                return f"excluded_path:{cleaned}"

    for glob_pat in excluded_globs:
        pat = (glob_pat or "").strip()
        if not pat:
            continue
        if (
            fnmatch.fnmatch(rel_str, pat)
            or fnmatch.fnmatch(canonical_file.name, pat)
            or fnmatch.fnmatch(str(canonical_file), pat)
        ):
            return f"default_excluded_glob:{pat}"
    return None


def validate_document_for_ingestion(
    file_path: Path,
    *,
    root_dir: Path,
    path_policy: PathPolicy,
    excluded_paths: Iterable[str] = (),
    excluded_globs: Iterable[str] = DEFAULT_EXCLUDED_GLOBS,
    max_file_mb: int = 20,
) -> tuple[bool, Path | None, str]:
    """Enforce PathPolicy, symlink confinement, exclusions, extension & size caps."""
    try:
        res = path_policy.resolve_path(str(file_path), working_dir=root_dir)
    except (ValueError, PermissionError) as exc:
        return (False, None, f"path_policy_error:{exc}")

    if res.is_strict_blocked_system or res.is_sensitive_credential or res.is_protected_system:
        return (False, None, f"blocked_by_path_policy:{res.matched_rule}")

    root_canonical = root_dir.expanduser().resolve(strict=False)
    if not _is_rel_to(res.canonical, root_canonical):
        return (False, None, f"symlink_or_path_escapes_root:{root_canonical}")

    excl_reason = _matches_excluded_path(
        res.canonical,
        res.logical,
        root_dir.expanduser(),
        excluded_paths,
        excluded_globs,
    )
    if excl_reason is not None:
        return (False, None, excl_reason)

    if not res.canonical.is_file():
        return (False, None, "not_a_regular_file")

    if res.canonical.suffix.lower() not in SUPPORTED_DOCUMENT_EXTENSIONS:
        return (False, None, f"unsupported_extension:{res.canonical.suffix.lower()}")

    max_bytes = max(1, int(max_file_mb)) * 1024 * 1024
    try:
        size_bytes = res.canonical.stat().st_size
    except OSError as exc:
        return (False, None, f"stat_error:{exc}")

    if size_bytes > max_bytes:
        return (False, None, f"exceeds_max_file_mb:{max_file_mb}MB")

    return (True, res.canonical, "")


def discover_documents_for_ingestion(
    target: Path,
    *,
    path_policy: PathPolicy,
    excluded_paths: Iterable[str] = (),
    excluded_globs: Iterable[str] = DEFAULT_EXCLUDED_GLOBS,
    max_file_mb: int = 20,
    max_files: int = 1000,
) -> IngestionScanResult:
    """Walk a file or directory safely, collecting policy-approved documents."""
    scan = IngestionScanResult()
    expanded = Path(target).expanduser()
    try:
        root_res = path_policy.resolve_path(str(expanded))
    except (ValueError, PermissionError) as exc:
        scan.skipped.append(SkippedDocument(path=str(expanded), reason=f"path_policy_error:{exc}"))
        return scan

    if (
        root_res.is_strict_blocked_system
        or root_res.is_sensitive_credential
        or root_res.is_protected_system
    ):
        scan.skipped.append(
            SkippedDocument(
                path=str(root_res.canonical),
                reason=f"blocked_by_path_policy:{root_res.matched_rule}",
            )
        )
        return scan

    if root_res.canonical.is_file():
        ok, canon, reason = validate_document_for_ingestion(
            root_res.canonical,
            root_dir=root_res.canonical.parent,
            path_policy=path_policy,
            excluded_paths=excluded_paths,
            excluded_globs=excluded_globs,
            max_file_mb=max_file_mb,
        )
        if ok and canon is not None:
            scan.accepted.append(canon)
        else:
            scan.skipped.append(SkippedDocument(path=str(root_res.canonical), reason=reason))
        return scan

    if not root_res.canonical.is_dir():
        scan.skipped.append(SkippedDocument(path=str(expanded), reason="target_not_found"))
        return scan

    root_dir = root_res.canonical
    seen: set[Path] = set()
    limit = max(1, int(max_files))
    for dirpath, dirnames, filenames in os.walk(root_dir, followlinks=False):
        cur_dir = Path(dirpath)
        kept_dirs: list[str] = []
        for dname in sorted(dirnames):
            cand_dir = cur_dir / dname
            try:
                dres = path_policy.resolve_path(str(cand_dir), working_dir=root_dir)
            except (ValueError, PermissionError):
                continue
            if dres.is_protected_system or dres.is_sensitive_credential or not _is_rel_to(
                dres.canonical, root_dir
            ):
                scan.skipped.append(
                    SkippedDocument(path=str(cand_dir), reason="excluded_or_protected_dir")
                )
                continue
            excl_dir = _matches_excluded_path(
                dres.canonical,
                dres.logical,
                root_dir,
                excluded_paths,
                excluded_globs,
            )
            if excl_dir is not None:
                scan.skipped.append(SkippedDocument(path=str(cand_dir), reason=excl_dir))
                continue
            kept_dirs.append(dname)
        dirnames[:] = kept_dirs

        for fname in sorted(filenames):
            if len(scan.accepted) >= limit:
                return scan
            cand_file = cur_dir / fname
            ok, canon, reason = validate_document_for_ingestion(
                cand_file,
                root_dir=root_dir,
                path_policy=path_policy,
                excluded_paths=excluded_paths,
                excluded_globs=excluded_globs,
                max_file_mb=max_file_mb,
            )
            if ok and canon is not None:
                if canon not in seen:
                    seen.add(canon)
                    scan.accepted.append(canon)
            else:
                scan.skipped.append(SkippedDocument(path=str(cand_file), reason=reason))

    return scan


def chunk_document(
    text: str,
    *,
    chunk_chars: int = DEFAULT_CHUNK_CHARS,
    overlap_chars: int = DEFAULT_CHUNK_OVERLAP_CHARS,
) -> list[DocumentChunk]:
    """Split normalized document text into clean overlapping character chunks."""
    cleaned = (text or "").strip()
    if not cleaned:
        return []

    cap = max(200, int(chunk_chars))
    overlap = max(0, min(int(overlap_chars), cap // 3))
    chunks: list[DocumentChunk] = []
    n = len(cleaned)
    start = 0
    idx = 0

    while start < n:
        end = min(n, start + cap)
        if end < n:
            para_break = cleaned.rfind("\n\n", start + cap // 2, end)
            line_break = cleaned.rfind("\n", start + cap // 2, end)
            space_break = cleaned.rfind(" ", start + cap // 2, end)
            if para_break > start:
                end = para_break
            elif line_break > start:
                end = line_break
            elif space_break > start:
                end = space_break

        slice_txt = cleaned[start:end].strip()
        if slice_txt:
            chunks.append(
                DocumentChunk(
                    chunk_index=idx,
                    start_char=start,
                    end_char=end,
                    text=slice_txt,
                    token_count=len(slice_txt.split()),
                )
            )
            idx += 1

        if end >= n:
            break
        next_start = max(start + 1, end - overlap)
        start = next_start

    return chunks
