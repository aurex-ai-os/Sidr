"""Structured diff & branch code review with secret/risk checks and VisualPayload export."""

from __future__ import annotations

import re
from collections.abc import Iterable, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from ..security.paths import PathPolicy
from ..security.redaction import redact_secrets
from ..visual import (
    CardVisual,
    ChecklistItem,
    ChecklistVisual,
    MetricItem,
    TableVisual,
    VisualBlock,
    VisualPayload,
    build_visual_payload,
)
from .git_ops import git_diff, git_status, scan_diff_for_secret_patterns
from .workspace import resolve_confined_project_root

_TEST_FILE_RE = re.compile(
    r"(?:^|/)(?:tests?|__tests__|spec)/|(?:\.|_)(?:test|spec)\.[A-Za-z0-9]+$|^test_[^/]+\.py$",
    re.I,
)
_CODE_EXTS: frozenset[str] = frozenset(
    {".py", ".js", ".jsx", ".ts", ".tsx", ".rs", ".go", ".c", ".cpp", ".cc", ".qml", ".sh"}
)

_HIGH_RISK_PATH_RE = re.compile(
    r"(?:^|/)(?:security|auth|broker|sandbox|paths|redaction|approvals|permissions)\b",
    re.I,
)

_RISKY_CODE_PATTERNS: tuple[tuple[str, str, re.Pattern[str]], ...] = (
    ("warning", "shell_exec_true", re.compile(r"\bshell\s*=\s*True\b")),
    ("warning", "dynamic_eval_exec", re.compile(r"\b(?:eval|exec)\s*\(")),
    ("warning", "tls_verify_disabled", re.compile(r"\bverify\s*=\s*False\b")),
    ("warning", "unsafe_deserialization", re.compile(r"\b(?:pickle\.loads|yaml\.load)\s*\(")),
    ("warning", "permissive_chmod", re.compile(r"\bchmod\b[^\n]*777")),
)


@dataclass(frozen=True, slots=True)
class ReviewFinding:
    """Single actionable finding produced by local diff code review."""

    severity: str  # critical | high | warning | info
    category: str  # secret_leak | missing_tests | risk_area | large_hunk | sensitive_file
    file: str
    title: str
    detail: str
    line: int = 0

    def to_dict(self) -> dict[str, Any]:
        return {
            "severity": self.severity,
            "category": self.category,
            "file": self.file,
            "line": self.line,
            "title": self.title,
            "detail": self.detail,
        }


@dataclass(slots=True)
class CodeReviewReport:
    """Structured review outcome with optional `VisualPayload` checklist/table output."""

    project_root: str
    target: str
    files_changed: list[str]
    additions: int
    deletions: int
    risk_level: str
    findings: list[ReviewFinding] = field(default_factory=list)
    summary: str = ""
    markdown: str = ""
    visual_payload: VisualPayload | None = None

    def to_dict(self) -> dict[str, Any]:
        data: dict[str, Any] = {
            "ok": True,
            "project_root": self.project_root,
            "target": self.target,
            "files_changed": list(self.files_changed),
            "additions": self.additions,
            "deletions": self.deletions,
            "risk_level": self.risk_level,
            "findings": [f.to_dict() for f in self.findings],
            "summary": self.summary,
            "markdown": self.markdown,
            "output": self.markdown,
        }
        if self.visual_payload is not None:
            data["visual"] = self.visual_payload.model_dump()
        return data


def _build_review_visual(report: CodeReviewReport) -> VisualPayload:
    blocks: list[VisualBlock] = [
        CardVisual(
            title=f"Code Review ({report.risk_level.upper()} risk)",
            subtitle=f"Target: {report.target}",
            body=report.summary[:380],
            alt_text=f"Code review summary with {len(report.findings)} finding(s)",
            metrics=[
                MetricItem(label="Files", value=str(len(report.files_changed))),
                MetricItem(label="Added", value=f"+{report.additions}"),
                MetricItem(label="Removed", value=f"-{report.deletions}"),
                MetricItem(label="Findings", value=str(len(report.findings))),
            ],
        )
    ]
    if report.findings:
        blocks.append(
            TableVisual(
                title="Review Findings",
                alt_text="Table of code review findings by severity and file",
                columns=["Severity", "Category", "File", "Issue"],
                rows=[
                    [f.severity.upper(), f.category, f.file[:40], f.title[:90]]
                    for f in report.findings[:25]
                ],
            )
        )
        blocks.append(
            ChecklistVisual(
                title="Pre-Commit Checklist",
                alt_text="Checklist of review items before committing changes",
                items=[
                    ChecklistItem(
                        label=f"[{f.severity.upper()}] {f.file}: {f.title}"[:120],
                        checked=False,
                        status="pending",
                        detail=f.detail[:200],
                    )
                    for f in report.findings[:12]
                ],
            )
        )
    else:
        blocks.append(
            ChecklistVisual(
                title="Pre-Commit Checklist",
                alt_text="Checklist showing clean diff with zero findings",
                items=[
                    ChecklistItem(
                        label="No secrets, risky patterns, or missing-test warnings found",
                        checked=True,
                        status="done",
                    )
                ],
            )
        )

    return build_visual_payload(
        title=f"Code Review: {Path(report.project_root).name}",
        summary=report.summary,
        blocks=blocks,
        metadata={
            "project_root": report.project_root,
            "risk_level": report.risk_level,
            "target": report.target,
        },
    )


def review_code_changes(
    project_root: str | Path | None = None,
    *,
    staged: bool = False,
    base_ref: str = "",
    diff_text: str | None = None,
    include_visual: bool = False,
    path_policy: PathPolicy | None = None,
    working_dir: Path | None = None,
    allowed_project_roots: Sequence[str | Path] = (),
    extra_secrets: Iterable[str] = (),
) -> CodeReviewReport:
    """Analyze git or explicit unified diff into risk areas, secret leaks, missing tests & hunks."""
    policy = path_policy or PathPolicy(working_dir=working_dir)
    root = resolve_confined_project_root(
        project_root,
        path_policy=policy,
        working_dir=working_dir,
        allowed_project_roots=allowed_project_roots,
    )

    findings: list[ReviewFinding] = []
    secret_hits: list[dict[str, Any]] = []
    omitted_sensitive: list[str] = []

    if diff_text is None:
        diff_res = git_diff(
            root,
            staged=staged,
            base_ref=base_ref,
            max_chars=48000,
            path_policy=policy,
            allowed_project_roots=allowed_project_roots,
            extra_secrets=extra_secrets,
        )
        if not diff_res.get("ok"):
            raise ValueError(str(diff_res.get("output") or "Failed to inspect git diff"))
        active_diff = str(diff_res.get("diff", ""))
        secret_hits = list(diff_res.get("secret_findings", []))
        omitted_sensitive = list(diff_res.get("omitted_sensitive_files", []))

        st_res = git_status(
            root,
            path_policy=policy,
            allowed_project_roots=allowed_project_roots,
            extra_secrets=extra_secrets,
        )
        if st_res.get("ok"):
            for sfile in st_res.get("sensitive_files", []):
                findings.append(
                    ReviewFinding(
                        severity="critical",
                        category="sensitive_file",
                        file=str(sfile),
                        title="Sensitive credential file detected in repository status",
                        detail=(
                            "Ensure credential files are gitignored "
                            "and never staged or committed."
                        ),
                    )
                )
        target_label = (
            f"staged ({base_ref})"
            if staged and base_ref
            else ("staged" if staged else (base_ref or "working-tree"))
        )
    else:
        secret_hits = scan_diff_for_secret_patterns(diff_text)
        active_diff = redact_secrets(diff_text, extra_secrets=extra_secrets)
        target_label = "provided-diff"

    for sfile in omitted_sensitive:
        findings.append(
            ReviewFinding(
                severity="critical",
                category="sensitive_file",
                file=sfile,
                title="Sensitive credential file in diff",
                detail="Content omitted by PathPolicy; unstage/remove before commit.",
            )
        )

    for hit in secret_hits:
        findings.append(
            ReviewFinding(
                severity="critical",
                category="secret_leak",
                file=str(hit.get("file", "<diff>")),
                title=f"Potential hardcoded secret ({hit.get('kind', 'secret')})",
                detail=(
                    "Secret pattern matched in added lines; "
                    "move credential to secrets.env/env var."
                ),
            )
        )

    files_changed: list[str] = []
    file_churn: dict[str, tuple[int, int]] = {}
    cur_file = "<unknown>"
    cur_hunk_changes = 0
    max_hunk_per_file: dict[str, int] = {}
    additions = 0
    deletions = 0

    for line in active_diff.splitlines():
        if line.startswith("+++ b/"):
            cur_file = redact_secrets(line[6:].strip(), extra_secrets=extra_secrets)
            if cur_file not in files_changed:
                files_changed.append(cur_file)
            file_churn.setdefault(cur_file, (0, 0))
            cur_hunk_changes = 0
            continue
        if line.startswith("@@ "):
            if cur_hunk_changes > max_hunk_per_file.get(cur_file, 0):
                max_hunk_per_file[cur_file] = cur_hunk_changes
            cur_hunk_changes = 0
            continue
        if line.startswith("+") and not line.startswith("+++"):
            additions += 1
            cur_hunk_changes += 1
            a, d = file_churn.get(cur_file, (0, 0))
            file_churn[cur_file] = (a + 1, d)
            added = line[1:]
            for sev, cat, pat in _RISKY_CODE_PATTERNS:
                if pat.search(added):
                    scrubbed_line = redact_secrets(
                        added.strip(), extra_secrets=extra_secrets
                    )[:100]
                    findings.append(
                        ReviewFinding(
                            severity=sev,
                            category="risk_area",
                            file=cur_file,
                            title=f"Risky pattern ({cat})",
                            detail=f"Review added line: {scrubbed_line}",
                        )
                    )
        elif line.startswith("-") and not line.startswith("---"):
            deletions += 1
            cur_hunk_changes += 1
            a, d = file_churn.get(cur_file, (0, 0))
            file_churn[cur_file] = (a, d + 1)

    if cur_file != "<unknown>" and cur_hunk_changes > max_hunk_per_file.get(cur_file, 0):
        max_hunk_per_file[cur_file] = cur_hunk_changes

    has_test_change = any(_TEST_FILE_RE.search(f) for f in files_changed)
    touched_code_files = [
        f
        for f in files_changed
        if Path(f).suffix.lower() in _CODE_EXTS and not _TEST_FILE_RE.search(f)
    ]

    for fname in files_changed:
        if _HIGH_RISK_PATH_RE.search(fname):
            findings.append(
                ReviewFinding(
                    severity="warning",
                    category="risk_area",
                    file=fname,
                    title="Security/policy-sensitive module modified",
                    detail=(
                        "Verify boundary tests, redaction, and Tier 2/3 policy "
                        "assertions cover this edit."
                    ),
                )
            )
        f_add, f_del = file_churn.get(fname, (0, 0))
        if (f_add + f_del) >= 150 or max_hunk_per_file.get(fname, 0) >= 60:
            findings.append(
                ReviewFinding(
                    severity="info",
                    category="large_hunk",
                    file=fname,
                    title=f"Large diff hunk (+{f_add}/-{f_del})",
                    detail="Consider splitting large changes into smaller reviewable commits.",
                )
            )

    if touched_code_files and not has_test_change:
        findings.append(
            ReviewFinding(
                severity="warning",
                category="missing_tests",
                file=touched_code_files[0],
                title="Code modified without corresponding test file updates",
                detail=(
                    f"{len(touched_code_files)} code file(s) changed without test updates: "
                    + ", ".join(touched_code_files[:4])
                ),
            )
        )

    # Deduplicate identical findings cleanly while preserving order
    deduped: list[ReviewFinding] = []
    seen_keys: set[tuple[str, str, str]] = set()
    for f in findings:
        key = (f.category, f.file, f.title)
        if key not in seen_keys:
            seen_keys.add(key)
            deduped.append(f)

    severities = {f.severity for f in deduped}
    if "critical" in severities or "high" in severities:
        risk_level = "high"
    elif "warning" in severities:
        risk_level = "medium"
    else:
        risk_level = "low"

    summary = (
        f"Reviewed {len(files_changed)} file(s) (+{additions}/-{deletions}) in {root.name}: "
        f"{len(deduped)} finding(s), risk={risk_level}."
    )
    md_lines = [
        f"## Code Review: {root.name} ({target_label})",
        "",
        f"- **Risk Level:** {risk_level.upper()}",
        f"- **Changed Files ({len(files_changed)}):** +{additions} / -{deletions}",
        "",
    ]
    if deduped:
        md_lines.append("### Findings")
        for f in deduped:
            md_lines.append(
                f"- **[{f.severity.upper()}]** `{f.file}` ({f.category}): {f.title} — {f.detail}"
            )
    else:
        md_lines.append("No risk areas, secret leaks, or missing-test warnings detected.")

    report = CodeReviewReport(
        project_root=str(root),
        target=target_label,
        files_changed=files_changed,
        additions=additions,
        deletions=deletions,
        risk_level=risk_level,
        findings=deduped,
        summary=summary,
        markdown="\n".join(md_lines),
    )
    if include_visual:
        report.visual_payload = _build_review_visual(report)
    return report
