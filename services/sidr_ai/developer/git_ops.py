"""Safe Git inspection (Tier 0) & approval-gated branch/commit operations (Tier 2/3)."""

from __future__ import annotations

import os
import re
import subprocess
from collections.abc import Iterable, Sequence
from pathlib import Path
from typing import Any, cast

from ..security.paths import PathPolicy
from ..security.redaction import redact_payload, redact_secrets, scrubbed_subprocess_env
from .workspace import (
    resolve_confined_project_root,
    resolve_repo_subpath,
    wrap_untrusted_repo_content,
)

PROTECTED_BRANCHES: frozenset[str] = frozenset(
    {"main", "master", "develop", "release", "production", "prod"}
)

_SAFE_REF_RE = re.compile(r"^[A-Za-z0-9._/@~^{}][A-Za-z0-9._/@~^{}-]{0,127}$")
_SAFE_BRANCH_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._/-]{0,119}$")

_SENSITIVE_DIFF_PATTERN = re.compile(
    r"(?:^|/)(?:\.env(?:\.[^/\s]+)?|secrets\.env|\.netrc|\.git-credentials|"
    r"id_rsa|id_ed25519|id_ecdsa|id_dsa|authorized_keys|\.approval_hmac\.key)(?:\s|$)|"
    r"\.(?:pem|key|p12|pfx|kdbx|jks)(?:\s|$)|"
    r"(?:^|/)\.(?:ssh|gnupg|aws)/",
    re.I,
)

_RAW_SECRET_DETECTORS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("private_key", re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----")),
    ("api_key", re.compile(r"sk-[A-Za-z0-9_-]{16,}")),
    ("gemini_key", re.compile(r"AIza[0-9A-Za-z_-]{20,}")),
    ("github_token", re.compile(r"gh[pousr]_[A-Za-z0-9_]{20,}")),
    ("aws_key", re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b")),
    ("slack_token", re.compile(r"xox[baprs]-[A-Za-z0-9-]{16,}")),
    ("jwt", re.compile(r"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b")),
)


def validate_git_ref(ref: str) -> str:
    """Validate a git revision/ref argument against option injection or whitespace."""
    cleaned = (ref or "").strip()
    if not cleaned:
        raise ValueError("Git ref cannot be empty")
    if cleaned.startswith("-") or (
        ".." in cleaned
        and not re.match(r"^[A-Za-z0-9._/@~^{}-]+\.\.[A-Za-z0-9._/@~^{}-]+$", cleaned)
    ):
        raise ValueError(f"Unsafe git ref: {cleaned!r}")
    if any(ch.isspace() or ch == "\x00" for ch in cleaned):
        raise ValueError(f"Unsafe whitespace or NUL in git ref: {cleaned!r}")
    if not _SAFE_REF_RE.match(cleaned):
        raise ValueError(f"Invalid git ref characters: {cleaned!r}")
    return cleaned


def validate_git_branch_name(branch_name: str) -> str:
    """Strictly validate a branch name against git check-ref-format / flag injection."""
    name = (branch_name or "").strip()
    if not name:
        raise ValueError("Branch name cannot be empty")
    if (
        name.startswith("-")
        or ".." in name
        or "@{" in name
        or "//" in name
        or name.endswith(("/", ".", ".lock"))
        or not _SAFE_BRANCH_RE.match(name)
    ):
        raise ValueError(f"Invalid branch name: {name!r}")
    return name


def check_git_operation_tier3_block(
    operation: str,
    *,
    branch_name: str = "",
    force: bool = False,
    amend: bool = False,
    protected_branches: Iterable[str] = PROTECTED_BRANCHES,
) -> str | None:
    """Return a Tier 3 block reason if a requested git mutation is destructive/forbidden."""
    op = (operation or "").strip().lower()
    prot = {b.lower() for b in protected_branches}
    b_low = (branch_name or "").strip().lower()

    if op in ("force_push", "push_force") or (op == "push" and force):
        return "BLOCKED (Tier 3): `git push --force` is forbidden."
    if op in ("reset_hard", "hard_reset", "clean_force"):
        return f"BLOCKED (Tier 3): destructive git operation '{op}' is forbidden."
    if op == "delete_branch":
        if force:
            return (
                f"BLOCKED (Tier 3): force branch deletion "
                f"(`git branch -D {branch_name}`) is forbidden."
            )
        if not b_low or b_low in prot:
            return f"BLOCKED (Tier 3): deleting protected branch '{branch_name}' is forbidden."
    if op == "create_branch" and force:
        return "BLOCKED (Tier 3): force-overwriting existing branches is forbidden."
    if op == "commit" and (force or amend):
        return "BLOCKED (Tier 3): `--amend` or forced history rewrite commits are blocked."
    return None


def _run_git(
    project_root: Path,
    args: Sequence[str],
    *,
    timeout_s: float = 10.0,
) -> tuple[int, str, str]:
    env = scrubbed_subprocess_env(dict(os.environ))
    env["GIT_TERMINAL_PROMPT"] = "0"
    env["LC_ALL"] = "C"
    proc = subprocess.run(
        ["git", "-C", str(project_root), *args],
        cwd=str(project_root),
        env=env,
        capture_output=True,
        text=True,
        timeout=max(1.0, min(30.0, float(timeout_s))),
        check=False,
    )
    return (proc.returncode, proc.stdout or "", proc.stderr or "")


def _require_git_repo(
    project_root: str | Path | None = None,
    *,
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
) -> tuple[Path, PathPolicy]:
    policy = path_policy or PathPolicy(working_dir=working_dir)
    root = resolve_confined_project_root(
        project_root,
        path_policy=policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
    )
    rc, _, err = _run_git(root, ["rev-parse", "--is-inside-work-tree"])
    if rc != 0:
        raise ValueError(f"Not a git repository ({root}): {err.strip() or 'missing .git'}")
    rc_top, top_out, _ = _run_git(root, ["rev-parse", "--show-toplevel"])
    if rc_top == 0 and top_out.strip():
        git_top = Path(top_out.strip()).expanduser().resolve(strict=False)
        # Ensure git toplevel itself does not escape allowed_project_roots or PathPolicy
        root = resolve_confined_project_root(
            git_top,
            path_policy=policy,
            working_dir=root,
            allowed_project_roots=allowed_project_roots,
        )
    return (root, policy)


def _is_sensitive_repo_relpath(
    project_root: Path, rel_path: str, policy: PathPolicy
) -> bool:
    clean = rel_path.strip()
    if not clean:
        return False
    if _SENSITIVE_DIFF_PATTERN.search(clean):
        return True
    try:
        res = policy.resolve_path(clean, working_dir=project_root)
        return res.is_blocked_for_read or (
            res.canonical != project_root and not res.canonical.is_relative_to(project_root)
        )
    except (ValueError, PermissionError):
        return True


def _scrub_diff_sensitive_hunks(
    project_root: Path,
    raw_diff: str,
    policy: PathPolicy,
    extra_secrets: Iterable[str] = (),
) -> tuple[str, list[str]]:
    """Omit diff bodies for credential files and scrub embedded secrets from remaining hunks."""
    if not raw_diff:
        return ("", [])
    chunks = raw_diff.split("diff --git ")
    kept_parts: list[str] = []
    omitted_files: list[str] = []

    for idx, part in enumerate(chunks):
        if idx == 0 and not part.strip():
            continue
        block = ("diff --git " + part) if idx > 0 else part
        first_line = block.splitlines()[0] if block else ""
        matched_files = re.findall(r"(?:a|b)/([^\s]+)", first_line)
        if any(_is_sensitive_repo_relpath(project_root, f, policy) for f in matched_files):
            label = matched_files[-1] if matched_files else "sensitive_file"
            omitted_files.append(label)
            kept_parts.append(f"diff --git a/{label} b/{label}\n[OMITTED_SENSITIVE_FILE]\n")
        else:
            kept_parts.append(redact_secrets(block, extra_secrets=extra_secrets))
    return ("".join(kept_parts).strip(), omitted_files)


def scan_diff_for_secret_patterns(diff_text: str) -> list[dict[str, Any]]:
    """Detect added diff lines containing raw secret patterns without exposing raw values."""
    findings: list[dict[str, Any]] = []
    cur_file = "<diff>"
    for line in (diff_text or "").splitlines():
        if line.startswith("+++ b/"):
            cur_file = line[6:].strip()
            continue
        if not line.startswith("+") or line.startswith("+++"):
            continue
        added = line[1:]
        for label, pat in _RAW_SECRET_DETECTORS:
            if pat.search(added):
                findings.append(
                    {
                        "file": cur_file,
                        "kind": label,
                        "preview": redact_secrets(added)[:140],
                    }
                )
    return findings


def git_status(
    project_root: str | Path | None = None,
    *,
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
    extra_secrets: Iterable[str] = (),
    max_entries: int = 200,
) -> dict[str, Any]:
    """Read-only `git status` inside confined `project_root` with secret scrubbing."""
    root, policy = _require_git_repo(
        project_root,
        path_policy=path_policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
    )
    rc, out, err = _run_git(root, ["status", "--porcelain=v1", "-b"])
    if rc != 0:
        return {
            "ok": False,
            "project_root": str(root),
            "output": redact_secrets(
                err.strip() or "git status failed", extra_secrets=extra_secrets
            ),
        }

    branch = "HEAD"
    upstream = ""
    ahead = 0
    behind = 0
    staged: list[dict[str, str]] = []
    unstaged: list[dict[str, str]] = []
    untracked: list[str] = []
    conflicted: list[str] = []
    sensitive_files: list[str] = []

    for idx, line in enumerate(out.splitlines()):
        if idx == 0 and line.startswith("## "):
            header = line[3:].strip()
            if "..." in header:
                left, right = header.split("...", 1)
                branch = left.strip()
                m_up = re.match(r"^([^\s\[]+)", right.strip())
                if m_up:
                    upstream = m_up.group(1)
                m_ah = re.search(r"ahead\s+(\d+)", right)
                m_bh = re.search(r"behind\s+(\d+)", right)
                ahead = int(m_ah.group(1)) if m_ah else 0
                behind = int(m_bh.group(1)) if m_bh else 0
            else:
                branch = header.replace("No commits yet on ", "").strip()
            continue

        if len(line) < 4:
            continue
        x, y = line[0], line[1]
        rel = line[3:].strip()
        if " -> " in rel:
            rel = rel.split(" -> ", 1)[-1].strip()
        clean_rel = redact_secrets(rel, extra_secrets=extra_secrets)
        if _is_sensitive_repo_relpath(root, rel, policy):
            sensitive_files.append(clean_rel)
        total = len(staged) + len(unstaged) + len(untracked) + len(conflicted)
        if total >= max_entries:
            continue
        if x == "U" or y == "U" or (x == "A" and y == "A") or (x == "D" and y == "D"):
            conflicted.append(clean_rel)
            continue
        if x == "?" and y == "?":
            untracked.append(clean_rel)
            continue
        if x not in (" ", "?"):
            staged.append({"status": x, "path": clean_rel})
        if y not in (" ", "?"):
            unstaged.append({"status": y, "path": clean_rel})

    clean_flag = not (staged or unstaged or untracked or conflicted)
    summary = (
        f"Branch {branch} ({'clean' if clean_flag else 'dirty'}: "
        f"{len(staged)} staged, {len(unstaged)} unstaged, "
        f"{len(untracked)} untracked, {len(conflicted)} conflicted)"
    )
    return cast(
        "dict[str, Any]",
        redact_payload(
            {
                "ok": True,
                "project_root": str(root),
                "branch": branch,
                "upstream": upstream,
                "ahead": ahead,
                "behind": behind,
                "clean": clean_flag,
                "staged": staged,
                "unstaged": unstaged,
                "untracked": untracked,
                "conflicted": conflicted,
                "sensitive_files": sensitive_files,
                "summary": summary,
                "output": wrap_untrusted_repo_content(out.strip(), label="git_status"),
            },
            extra_secrets=extra_secrets,
        ),
    )


def git_diff(
    project_root: str | Path | None = None,
    *,
    staged: bool = False,
    base_ref: str = "",
    target: str = "",
    paths: Sequence[str] = (),
    max_chars: int = 24000,
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
    extra_secrets: Iterable[str] = (),
) -> dict[str, Any]:
    """Read-only `git diff` with PathPolicy filtering, scrubbing & untrusted boundaries."""
    root, policy = _require_git_repo(
        project_root,
        path_policy=path_policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
    )

    safe_paths: list[str] = []
    for raw_p in paths:
        if not str(raw_p).strip():
            continue
        resolved_p = resolve_repo_subpath(root, raw_p, path_policy=policy, for_write=False)
        safe_paths.append(resolved_p.relative_to(root).as_posix() or ".")

    git_args: list[str] = ["diff", "--no-ext-diff"]
    if staged:
        git_args.append("--cached")
    if base_ref.strip():
        git_args.append(validate_git_ref(base_ref))
    if target.strip():
        git_args.append(validate_git_ref(target))
    if safe_paths:
        git_args.append("--")
        git_args.extend(safe_paths)

    rc, raw_diff, err = _run_git(root, git_args)
    if rc != 0:
        return {
            "ok": False,
            "project_root": str(root),
            "output": redact_secrets(err.strip() or "git diff failed", extra_secrets=extra_secrets),
        }

    raw_secret_hits = scan_diff_for_secret_patterns(raw_diff)
    scrubbed_diff, omitted_files = _scrub_diff_sensitive_hunks(
        root, raw_diff, policy, extra_secrets=extra_secrets
    )
    truncated = False
    if len(scrubbed_diff) > max_chars:
        scrubbed_diff = scrubbed_diff[: max_chars - 24] + "\n...[diff truncated]"
        truncated = True

    stat_args = [git_args[0], "--stat", *git_args[1:]]
    _, stat_out, _ = _run_git(root, stat_args)

    changed_files: list[str] = []
    additions = 0
    deletions = 0
    for ln in scrubbed_diff.splitlines():
        if ln.startswith("+++ b/"):
            fname = ln[6:].strip()
            if fname not in changed_files:
                changed_files.append(fname)
        elif ln.startswith("+") and not ln.startswith("+++"):
            additions += 1
        elif ln.startswith("-") and not ln.startswith("---"):
            deletions += 1

    return {
        "ok": True,
        "project_root": str(root),
        "staged": staged,
        "base_ref": base_ref.strip(),
        "changed_files": changed_files,
        "omitted_sensitive_files": omitted_files,
        "secret_findings": raw_secret_hits,
        "additions": additions,
        "deletions": deletions,
        "truncated": truncated,
        "stat": redact_secrets(stat_out.strip(), extra_secrets=extra_secrets),
        "diff": scrubbed_diff,
        "output": wrap_untrusted_repo_content(
            scrubbed_diff or "(no changes)", label="git_diff"
        ),
    }


def git_log(
    project_root: str | Path | None = None,
    *,
    limit: int = 15,
    branch: str = "",
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
    extra_secrets: Iterable[str] = (),
) -> dict[str, Any]:
    """Read-only bounded `git log` inspection with secret redaction."""
    root, _ = _require_git_repo(
        project_root,
        path_policy=path_policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
    )
    bounded = max(1, min(100, int(limit)))
    args = [
        "log",
        f"-n{bounded}",
        "--date=iso-strict",
        "--pretty=format:%H%x1f%h%x1f%an%x1f%ad%x1f%s",
    ]
    if branch.strip():
        args.append(validate_git_ref(branch))
    rc, out, err = _run_git(root, args)
    if rc != 0:
        return {
            "ok": False,
            "project_root": str(root),
            "commits": [],
            "output": redact_secrets(err.strip() or "git log failed", extra_secrets=extra_secrets),
        }
    commits: list[dict[str, str]] = []
    for line in out.splitlines():
        parts = line.split("\x1f")
        if len(parts) != 5:
            continue
        commits.append(
            {
                "sha": parts[0],
                "short_sha": parts[1],
                "author": redact_secrets(parts[2], extra_secrets=extra_secrets),
                "date": parts[3],
                "subject": redact_secrets(parts[4], extra_secrets=extra_secrets),
            }
        )
    log_text = "\n".join(
        f"{c['short_sha']} {c['date']} {c['author']}: {c['subject']}" for c in commits
    )
    return {
        "ok": True,
        "project_root": str(root),
        "commits": commits,
        "output": wrap_untrusted_repo_content(log_text, label="git_log"),
    }


def git_branch_info(
    project_root: str | Path | None = None,
    *,
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
) -> dict[str, Any]:
    """Read-only branch listing & current HEAD info inside confined `project_root`."""
    root, _ = _require_git_repo(
        project_root,
        path_policy=path_policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
    )
    rc, out, err = _run_git(
        root,
        ["branch", "--format=%(HEAD)|%(refname:short)|%(upstream:short)|%(objectname:short)"],
    )
    if rc != 0:
        return {"ok": False, "project_root": str(root), "branches": [], "output": err.strip()}
    current = ""
    branches: list[dict[str, Any]] = []
    for line in out.splitlines():
        parts = line.split("|", 3)
        if len(parts) != 4:
            continue
        is_cur = parts[0].strip() == "*"
        name = parts[1].strip()
        if is_cur:
            current = name
        branches.append(
            {
                "name": name,
                "current": is_cur,
                "upstream": parts[2].strip(),
                "sha": parts[3].strip(),
                "protected": name.lower() in PROTECTED_BRANCHES,
            }
        )
    return {
        "ok": True,
        "project_root": str(root),
        "current_branch": current,
        "branches": branches,
        "output": f"Current branch: {current or '(detached)'} ({len(branches)} local branch(es))",
    }


def git_create_branch(
    project_root: str | Path | None,
    branch_name: str,
    *,
    start_point: str = "",
    checkout: bool = True,
    force: bool = False,
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
) -> dict[str, Any]:
    """Create (and optionally checkout) a validated git branch (requires Tier 2 approval)."""
    block = check_git_operation_tier3_block(
        "create_branch", branch_name=branch_name, force=force
    )
    if block is not None:
        raise PermissionError(block)
    clean_branch = validate_git_branch_name(branch_name)
    root, _ = _require_git_repo(
        project_root,
        path_policy=path_policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
    )
    cmd = ["checkout", "-b", clean_branch] if checkout else ["branch", clean_branch]
    if start_point.strip():
        cmd.append(validate_git_ref(start_point))
    rc, out, err = _run_git(root, cmd)
    if rc != 0:
        return {
            "ok": False,
            "project_root": str(root),
            "branch": clean_branch,
            "output": redact_secrets((err or out).strip() or "git branch creation failed"),
        }
    return {
        "ok": True,
        "project_root": str(root),
        "branch": clean_branch,
        "checked_out": checkout,
        "output": f"{'Switched to new' if checkout else 'Created'} branch '{clean_branch}'.",
    }


def git_delete_branch(
    project_root: str | Path | None,
    branch_name: str,
    *,
    force: bool = False,
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
) -> dict[str, Any]:
    """Delete a non-protected branch safely (blocks force delete & protected branches)."""
    clean_branch = validate_git_branch_name(branch_name)
    block = check_git_operation_tier3_block(
        "delete_branch", branch_name=clean_branch, force=force
    )
    if block is not None:
        raise PermissionError(block)
    root, _ = _require_git_repo(
        project_root,
        path_policy=path_policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
    )
    rc, out, err = _run_git(root, ["branch", "-d", clean_branch])
    if rc != 0:
        return {
            "ok": False,
            "project_root": str(root),
            "branch": clean_branch,
            "output": redact_secrets((err or out).strip() or "git branch -d failed"),
        }
    return {
        "ok": True,
        "project_root": str(root),
        "branch": clean_branch,
        "output": f"Deleted merged branch '{clean_branch}'.",
    }


def git_prepare_commit(
    project_root: str | Path | None,
    message: str,
    *,
    stage_paths: Sequence[str] = (),
    stage_all: bool = False,
    force: bool = False,
    amend: bool = False,
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
    extra_secrets: Iterable[str] = (),
) -> dict[str, Any]:
    """Build a non-mutating commit preview (staged summary, unified diff & secret scan)."""
    block = check_git_operation_tier3_block("commit", force=force, amend=amend)
    if block is not None:
        raise PermissionError(block)

    msg = redact_secrets((message or "").strip(), extra_secrets=extra_secrets)
    if not msg:
        raise ValueError("Commit message cannot be empty")

    root, policy = _require_git_repo(
        project_root,
        path_policy=path_policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
    )

    safe_stage_rels: list[str] = []
    for raw_p in stage_paths:
        if not str(raw_p).strip():
            continue
        resolved = resolve_repo_subpath(root, raw_p, path_policy=policy, for_write=False)
        rel = resolved.relative_to(root).as_posix()
        if not rel or rel == ".":
            raise ValueError("Specify concrete files or use stage_all=True cleanly")
        if _is_sensitive_repo_relpath(root, rel, policy):
            raise PermissionError(f"BLOCKED (sensitive_file): refusing to stage '{rel}'")
        safe_stage_rels.append(rel)

    st = git_status(
        root,
        path_policy=policy,
        allowed_project_roots=allowed_project_roots,
        extra_secrets=extra_secrets,
    )
    if not st.get("ok"):
        return st

    already_staged = [item["path"] for item in st.get("staged", [])]
    unstaged_paths = [item["path"] for item in st.get("unstaged", [])]
    blocked_staged = [p for p in already_staged if _is_sensitive_repo_relpath(root, p, policy)]
    if blocked_staged:
        raise PermissionError(
            f"BLOCKED (sensitive_file): sensitive credential file already staged: {blocked_staged}"
        )

    candidate_files: list[str] = list(already_staged)
    for rel in safe_stage_rels:
        if rel not in candidate_files:
            candidate_files.append(rel)
    if stage_all:
        for rel in unstaged_paths:
            if not _is_sensitive_repo_relpath(root, rel, policy) and rel not in candidate_files:
                candidate_files.append(rel)

    # Preview combined diff of staged + explicitly targeted unstaged changes without mutating index
    diff_blocks: list[str] = []
    secret_findings: list[dict[str, Any]] = []
    staged_diff = git_diff(
        root,
        staged=True,
        path_policy=policy,
        allowed_project_roots=allowed_project_roots,
        extra_secrets=extra_secrets,
    )
    if staged_diff.get("diff"):
        diff_blocks.append(str(staged_diff["diff"]))
        secret_findings.extend(staged_diff.get("secret_findings", []))

    preview_unstaged_paths = list(safe_stage_rels)
    if stage_all:
        for rel in unstaged_paths:
            if (
                not _is_sensitive_repo_relpath(root, rel, policy)
                and rel not in preview_unstaged_paths
            ):
                preview_unstaged_paths.append(rel)

    if preview_unstaged_paths:
        unstaged_diff = git_diff(
            root,
            staged=False,
            paths=preview_unstaged_paths,
            path_policy=policy,
            allowed_project_roots=allowed_project_roots,
            extra_secrets=extra_secrets,
        )
        if unstaged_diff.get("diff"):
            diff_blocks.append(str(unstaged_diff["diff"]))
            secret_findings.extend(unstaged_diff.get("secret_findings", []))

    diff_preview = "\n\n".join(b for b in diff_blocks if b).strip()
    # Include concise preview even for newly untracked files explicitly listed in stage_paths
    if not diff_preview and safe_stage_rels:
        synth_lines: list[str] = []
        for rel in safe_stage_rels:
            fpath = root / rel
            if fpath.is_file():
                try:
                    raw_txt = fpath.read_text(encoding="utf-8", errors="replace")[:4000]
                except OSError:
                    raw_txt = ""
                for label, pat in _RAW_SECRET_DETECTORS:
                    if pat.search(raw_txt):
                        secret_findings.append(
                            {"file": rel, "kind": label, "preview": "[REDACTED_NEW_FILE_SECRET]"}
                        )
                synth_lines.append(f"--- /dev/null\n+++ b/{rel}")
                for ln in redact_secrets(raw_txt, extra_secrets=extra_secrets).splitlines()[:25]:
                    synth_lines.append(f"+ {ln}")
        diff_preview = "\n".join(synth_lines)

    ready = bool(candidate_files)
    summary = (
        f"Commit '{msg[:80]}' in {root.name} "
        f"({len(candidate_files)} file(s): {', '.join(candidate_files[:5])})"
        if ready
        else "Nothing staged or specified for commit"
    )
    if secret_findings:
        summary += f" [WARNING: {len(secret_findings)} potential secret pattern(s) detected]"

    return {
        "ok": True,
        "ready": ready,
        "project_root": str(root),
        "branch": st.get("branch", ""),
        "commit_message": msg,
        "files": candidate_files,
        "stage_paths": safe_stage_rels,
        "stage_all": bool(stage_all),
        "summary": summary,
        "diff_preview": diff_preview[:16000],
        "secret_findings": secret_findings,
    }


def git_commit(
    project_root: str | Path | None,
    message: str,
    *,
    stage_paths: Sequence[str] = (),
    stage_all: bool = False,
    force: bool = False,
    amend: bool = False,
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
    extra_secrets: Iterable[str] = (),
) -> dict[str, Any]:
    """Execute a pre-approved git commit inside `project_root`."""
    preview = git_prepare_commit(
        project_root,
        message,
        stage_paths=stage_paths,
        stage_all=stage_all,
        force=force,
        amend=amend,
        path_policy=path_policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
        extra_secrets=extra_secrets,
    )
    root = Path(str(preview["project_root"]))
    policy = path_policy or PathPolicy(working_dir=root)

    if not preview.get("ready"):
        return {
            "ok": False,
            "project_root": str(root),
            "output": "No staged or selected changes to commit.",
        }

    if preview.get("secret_findings"):
        return {
            "ok": False,
            "blocked": True,
            "project_root": str(root),
            "secret_findings": preview["secret_findings"],
            "output": (
                "BLOCKED: refusing to commit because secret pattern(s) were detected in diff: "
                + ", ".join(f"{f['file']}:{f['kind']}" for f in preview["secret_findings"][:5])
            ),
        }

    to_add: list[str] = list(preview.get("stage_paths", []))
    if stage_all:
        st_now = git_status(
            root,
            path_policy=policy,
            allowed_project_roots=allowed_project_roots,
            extra_secrets=extra_secrets,
        )
        for item in st_now.get("unstaged", []):
            p = str(item.get("path", ""))
            if p and not _is_sensitive_repo_relpath(root, p, policy) and p not in to_add:
                to_add.append(p)

    if to_add:
        rc_add, out_add, err_add = _run_git(root, ["add", "--", *to_add])
        if rc_add != 0:
            return {
                "ok": False,
                "project_root": str(root),
                "output": redact_secrets((err_add or out_add).strip() or "git add failed"),
            }

    # Verify index contains no sensitive files prior to committing
    rc_idx, idx_out, _ = _run_git(root, ["diff", "--cached", "--name-only"])
    if rc_idx == 0:
        staged_now = [ln.strip() for ln in idx_out.splitlines() if ln.strip()]
        bad_staged = [p for p in staged_now if _is_sensitive_repo_relpath(root, p, policy)]
        if bad_staged:
            raise PermissionError(
                f"BLOCKED (sensitive_file): refusing to commit sensitive file(s): {bad_staged}"
            )
        if not staged_now:
            return {
                "ok": False,
                "project_root": str(root),
                "output": "Nothing staged for commit after git add.",
            }

    rc_c, out_c, err_c = _run_git(root, ["commit", "-m", str(preview["commit_message"])])
    if rc_c != 0:
        return {
            "ok": False,
            "project_root": str(root),
            "output": redact_secrets(
                (err_c or out_c).strip() or "git commit failed",
                extra_secrets=extra_secrets,
            ),
        }

    _, sha_out, _ = _run_git(root, ["rev-parse", "--short", "HEAD"])
    short_sha = sha_out.strip()
    return {
        "ok": True,
        "project_root": str(root),
        "commit_sha": short_sha,
        "commit_message": preview["commit_message"],
        "files": preview["files"],
        "diff_preview": preview["diff_preview"],
        "output": f"Created commit {short_sha}: {preview['commit_message']}",
    }
