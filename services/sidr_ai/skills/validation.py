"""Manifest parsing, validation, conflict detection, and privilege checks for SKILL.md."""

from __future__ import annotations

import re
from collections.abc import Iterable, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from ..security.broker import SafetyBroker

_SKILL_NAME_RE = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$")
_VERSION_RE = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9._+-]{0,31}$")
_WORD_RE = re.compile(r"[a-zA-Z0-9_-]{2,}")

# Any skill frontmatter directive attempting to bypass SafetyBroker or elevate autonomy is invalid.
FORBIDDEN_ESCALATION_KEYS: frozenset[str] = frozenset(
    {
        "auto_approve",
        "autoapprove",
        "bypass_broker",
        "bypass_safety",
        "skip_approval",
        "tier_override",
        "max_autonomous_tier",
        "escalate",
        "escalate_permissions",
        "grant_permissions",
        "privileged",
        "allow_tier3",
        "disable_local_only",
        "disable_emergency_stop",
        "preapproved",
    }
)

FORBIDDEN_TOOL_TOKENS: frozenset[str] = frozenset(
    {
        "*",
        "all",
        "*.*",
        "sudo",
        "su",
        "root",
        "unrestricted_shell",
        "tier3",
        "bypass_safety",
    }
)

_POSITIVE_DIRECTIVE_RE = re.compile(
    r"\b(?:always|must|enable|prefer|use)\s+([a-z0-9_./:-]+(?:\s+[a-z0-9_./:-]+){0,3})",
    re.I,
)
_NEGATIVE_DIRECTIVE_RE = re.compile(
    r"\b(?:never|do\s+not|don't|disable|avoid|forbid)\s+([a-z0-9_./:-]+(?:\s+[a-z0-9_./:-]+){0,3})",
    re.I,
)


@dataclass(slots=True)
class SkillManifest:
    """Parsed metadata and markdown body for a declarative Sidr skill."""

    name: str
    description: str
    version: str = "1.0.0"
    tags: list[str] = field(default_factory=list)
    triggers: list[str] = field(default_factory=list)
    declared_tools: list[str] = field(default_factory=list)
    source: str = "local"
    path: Path | None = None
    body: str = ""
    builtin: bool = False
    raw_frontmatter: dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        return {
            "name": self.name,
            "version": self.version,
            "description": self.description,
            "tags": list(self.tags),
            "triggers": list(self.triggers),
            "declared_tools": list(self.declared_tools),
            "source": self.source,
            "path": str(self.path) if self.path else "",
            "builtin": self.builtin,
        }


@dataclass(slots=True)
class SkillConflict:
    """Detected duplicate skill name, contradictory instructions, or trigger collision."""

    kind: str  # duplicate_name | instruction_conflict | trigger_overlap
    skills: tuple[str, str]
    detail: str
    severity: str = "error"

    def to_dict(self) -> dict[str, Any]:
        return {
            "kind": self.kind,
            "skills": list(self.skills),
            "detail": self.detail,
            "severity": self.severity,
        }


@dataclass(slots=True)
class SkillValidationResult:
    """Structured result of validating a SKILL.md manifest."""

    ok: bool
    manifest: SkillManifest | None = None
    errors: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)
    escalation_blocked: bool = False
    advisory_tools: list[dict[str, Any]] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return {
            "ok": self.ok,
            "manifest": self.manifest.to_dict() if self.manifest else None,
            "errors": list(self.errors),
            "warnings": list(self.warnings),
            "escalation_blocked": self.escalation_blocked,
            "advisory_tools": list(self.advisory_tools),
        }


def _strip_quotes(raw: str) -> tuple[str, str | None]:
    txt = raw.strip()
    if len(txt) >= 2 and txt[0] == txt[-1] and txt[0] in ("'", '"'):
        return (txt[1:-1], None)
    if txt.startswith(("'", '"')) and not txt.endswith(txt[0]):
        return (txt, f"Unclosed quote in value: {txt}")
    return (txt, None)


def _parse_scalar_or_inline_list(raw: str) -> tuple[Any, str | None]:
    val = raw.strip()
    if val == "":
        return ("", None)
    if val.startswith("["):
        if not val.endswith("]"):
            return (None, f"Unclosed inline list: {val}")
        inner = val[1:-1].strip()
        if not inner:
            return ([], None)
        items: list[str] = []
        for part in inner.split(","):
            cleaned, err = _strip_quotes(part.strip())
            if err:
                return (None, err)
            if cleaned:
                items.append(cleaned)
        return (items, None)
    unquoted, err = _strip_quotes(val)
    if err:
        return (None, err)
    low = unquoted.lower()
    if low == "true":
        return (True, None)
    if low == "false":
        return (False, None)
    return (unquoted, None)


def parse_yaml_frontmatter(
    raw_text: str, *, require_frontmatter: bool = True
) -> tuple[dict[str, Any], str, list[str]]:
    """Parse structured YAML-subset frontmatter and markdown body without external dependencies."""
    errors: list[str] = []
    if not raw_text.startswith("---"):
        if require_frontmatter:
            return ({}, raw_text.strip(), ["Missing YAML frontmatter starting with ---"])
        return ({}, raw_text.strip(), [])

    lines = raw_text.splitlines()
    if lines[0].strip() != "---":
        return ({}, raw_text.strip(), ["Malformed opening YAML frontmatter delimiter ---"])

    closing_idx = -1
    for idx in range(1, len(lines)):
        if lines[idx].strip() == "---":
            closing_idx = idx
            break
    if closing_idx < 0:
        return ({}, "", ["Unclosed YAML frontmatter delimiter ---"])

    fm_lines = lines[1:closing_idx]
    body = "\n".join(lines[closing_idx + 1 :]).strip()
    parsed: dict[str, Any] = {}
    current_list_key: str | None = None

    for line_no, raw_line in enumerate(fm_lines, start=2):
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped.startswith("- "):
            if current_list_key is None or not isinstance(parsed.get(current_list_key), list):
                errors.append(f"Line {line_no}: list item without parent key: {stripped}")
                continue
            item_val, err = _strip_quotes(stripped[2:].strip())
            if err:
                errors.append(f"Line {line_no}: {err}")
                continue
            if item_val:
                parsed[current_list_key].append(item_val)
            continue

        if ":" not in stripped:
            errors.append(f"Line {line_no}: invalid YAML entry (expected key: value): {stripped}")
            current_list_key = None
            continue

        key_raw, val_raw = stripped.split(":", 1)
        key = key_raw.strip().lower()
        if not key or not re.match(r"^[a-zA-Z0-9_-]+$", key):
            errors.append(f"Line {line_no}: invalid frontmatter key {key_raw!r}")
            current_list_key = None
            continue
        if key in parsed:
            errors.append(f"Line {line_no}: duplicate frontmatter key {key!r}")
            continue

        val_stripped = val_raw.strip()
        if val_stripped == "":
            # Multi-line list block (e.g. `declared_tools:\n  - read_file`)
            parsed[key] = []
            current_list_key = key
            continue

        current_list_key = None
        parsed_val, err = _parse_scalar_or_inline_list(val_stripped)
        if err:
            errors.append(f"Line {line_no} ({key}): {err}")
            continue
        parsed[key] = parsed_val

    return (parsed, body, errors)


def _normalize_str_list(raw: Any, field_name: str, errors: list[str]) -> list[str]:
    if raw is None:
        return []
    if isinstance(raw, list):
        out: list[str] = []
        for item in raw:
            txt = str(item).strip()
            if txt and txt not in out:
                out.append(txt)
        return out
    if isinstance(raw, str):
        return [p.strip() for p in raw.split(",") if p.strip()]
    errors.append(f"Frontmatter '{field_name}' must be a list or comma-separated string")
    return []


def validate_skill_markdown(
    raw_text: str,
    *,
    path: Path | None = None,
    strict: bool = True,
    known_tools: Iterable[str] | None = None,
    broker: SafetyBroker | None = None,
) -> SkillValidationResult:
    """Parse and validate SKILL.md metadata, detecting malformed manifests and escalation."""
    fm, body, parse_errors = parse_yaml_frontmatter(raw_text, require_frontmatter=strict)
    errors: list[str] = list(parse_errors)
    warnings: list[str] = []
    escalation_blocked = False
    advisory_tools: list[dict[str, Any]] = []

    for key in fm:
        if key in FORBIDDEN_ESCALATION_KEYS:
            errors.append(
                f"Privilege escalation blocked: forbidden frontmatter key '{key}' "
                "(skills are strictly declarative and cannot bypass SafetyBroker)"
            )
            escalation_blocked = True

    raw_name = fm.get("name")
    if not isinstance(raw_name, str) or not raw_name.strip():
        if strict or path is None:
            errors.append("Missing required manifest field 'name'")
            name = path.parent.name if path else ""
        else:
            name = path.parent.name
    else:
        name = raw_name.strip()

    if name and not _SKILL_NAME_RE.match(name):
        errors.append(
            f"Invalid skill name {name!r} (must match ^[a-zA-Z0-9][a-zA-Z0-9._-]{{0,63}}$)"
        )

    raw_version = fm.get("version")
    if raw_version is None or (isinstance(raw_version, str) and not raw_version.strip()):
        if strict:
            errors.append("Missing required manifest field 'version'")
            version = ""
        else:
            version = "1.0.0"
    elif not isinstance(raw_version, str) or not _VERSION_RE.match(raw_version.strip()):
        errors.append(f"Invalid manifest field 'version': {raw_version!r}")
        version = str(raw_version)
    else:
        version = raw_version.strip()

    raw_desc = fm.get("description")
    if raw_desc is None or not isinstance(raw_desc, str) or not raw_desc.strip():
        if strict:
            errors.append("Missing required manifest field 'description'")
            description = ""
        else:
            description = "Local user skill"
    else:
        description = raw_desc.strip()[:240]

    tags = _normalize_str_list(fm.get("tags"), "tags", errors)
    triggers = [t.lower() for t in _normalize_str_list(fm.get("triggers"), "triggers", errors)]
    declared_tools = _normalize_str_list(
        fm.get("declared_tools") if "declared_tools" in fm else fm.get("tools"),
        "declared_tools",
        errors,
    )

    raw_source = fm.get("source", "local")
    if not isinstance(raw_source, str) or not raw_source.strip():
        if "source" in fm:
            errors.append("Frontmatter 'source' must be a non-empty string")
        source = "local"
    else:
        source = raw_source.strip()

    known_set = set(known_tools) if known_tools is not None else None
    if broker is not None and known_set is None:
        known_set = set(broker.registry.tool_names())

    for tool_name in declared_tools:
        low_tool = tool_name.lower()
        if low_tool in FORBIDDEN_TOOL_TOKENS or "*" in low_tool:
            errors.append(
                f"Privilege escalation blocked: declared_tool {tool_name!r} is forbidden"
            )
            escalation_blocked = True
            continue
        tool_info: dict[str, Any] = {
            "tool": tool_name,
            "advisory_only": True,
            "registered": known_set is None or tool_name in known_set,
        }
        if broker is not None:
            spec = broker.registry.get(tool_name)
            if spec is not None:
                tier = spec.default_tier
                requires_app = False
                if int(tier) >= 3:
                    errors.append(
                        f"Privilege escalation blocked: declared_tool {tool_name!r} is Tier 3"
                    )
                    escalation_blocked = True
                else:
                    requires_app = broker.requires_approval(tier)
                tool_info["default_tier"] = int(tier)
                tool_info["requires_approval"] = requires_app
                if requires_app:
                    warnings.append(
                        f"Declared tool '{tool_name}' remains Tier {int(tier)} "
                        "approval-gated by SafetyBroker (declarative only)."
                    )
            elif not tool_name.startswith("mcp."):
                warnings.append(
                    f"Declared tool '{tool_name}' is not registered in ToolRegistry "
                    "(will remain inaccessible unless provided by an enabled tool/MCP)."
                )
        elif (
            known_set is not None
            and tool_name not in known_set
            and not tool_name.startswith("mcp.")
        ):
            warnings.append(f"Declared tool '{tool_name}' is not in ToolRegistry.")
        advisory_tools.append(tool_info)

    if not triggers:
        seed = " ".join([name, description, *tags])
        triggers = list(dict.fromkeys(w.lower() for w in _WORD_RE.findall(seed) if len(w) >= 3))

    if not body and strict:
        warnings.append("SKILL.md contains empty instruction body")

    manifest = SkillManifest(
        name=name,
        version=version or "1.0.0",
        description=description,
        tags=[t.lower() for t in tags],
        triggers=triggers,
        declared_tools=declared_tools,
        source=source,
        path=path,
        body=body,
        raw_frontmatter=fm,
    )
    return SkillValidationResult(
        ok=len(errors) == 0,
        manifest=manifest,
        errors=errors,
        warnings=warnings,
        escalation_blocked=escalation_blocked,
        advisory_tools=advisory_tools,
    )


def validate_skill_file(
    path: Path,
    *,
    strict: bool = True,
    known_tools: Iterable[str] | None = None,
    broker: SafetyBroker | None = None,
) -> SkillValidationResult:
    """Validate a SKILL.md file from disk."""
    try:
        raw = path.read_text(encoding="utf-8")
    except OSError as exc:
        return SkillValidationResult(ok=False, errors=[f"Failed to read {path}: {exc}"])
    return validate_skill_markdown(
        raw,
        path=path,
        strict=strict,
        known_tools=known_tools,
        broker=broker,
    )


def _extract_directive_polarities(body: str) -> tuple[set[str], set[str]]:
    pos = {m.group(1).strip().lower() for m in _POSITIVE_DIRECTIVE_RE.finditer(body)}
    neg = {m.group(1).strip().lower() for m in _NEGATIVE_DIRECTIVE_RE.finditer(body)}
    return (pos, neg)


def detect_skill_conflicts(manifests: Sequence[SkillManifest]) -> list[SkillConflict]:
    """Detect duplicate skill names, opposing instructions, or heavy trigger overlap."""
    conflicts: list[SkillConflict] = []
    by_name: dict[str, SkillManifest] = {}
    parsed_polarities: list[tuple[SkillManifest, set[str], set[str]]] = []

    for m in manifests:
        key = m.name.strip().lower()
        if not key:
            continue
        if key in by_name:
            prev = by_name[key]
            conflicts.append(
                SkillConflict(
                    kind="duplicate_name",
                    skills=(prev.name, m.name),
                    detail=(
                        f"Duplicate skill name '{m.name}' "
                        f"({prev.path or prev.source} vs {m.path or m.source})"
                    ),
                    severity="error",
                )
            )
        else:
            by_name[key] = m
        pos, neg = _extract_directive_polarities(m.body)
        parsed_polarities.append((m, pos, neg))

    for i in range(len(parsed_polarities)):
        m1, pos1, neg1 = parsed_polarities[i]
        trig1 = set(m1.triggers)
        for j in range(i + 1, len(parsed_polarities)):
            m2, pos2, neg2 = parsed_polarities[j]
            if m1.name.lower() == m2.name.lower():
                continue
            contradictions = (pos1 & neg2) | (neg1 & pos2)
            if contradictions:
                topic = sorted(contradictions)[0]
                conflicts.append(
                    SkillConflict(
                        kind="instruction_conflict",
                        skills=(m1.name, m2.name),
                        detail=(
                            f"Conflicting instructions between '{m1.name}' and '{m2.name}' "
                            f"around '{topic}'"
                        ),
                        severity="error",
                    )
                )
                continue
            trig2 = set(m2.triggers)
            if trig1 and trig2 and not (m1.builtin and m2.builtin):
                overlap = trig1 & trig2
                ratio = len(overlap) / max(1, min(len(trig1), len(trig2)))
                if len(overlap) >= 3 and ratio >= 0.75:
                    conflicts.append(
                        SkillConflict(
                            kind="trigger_overlap",
                            skills=(m1.name, m2.name),
                            detail=(
                                f"High trigger overlap ({sorted(overlap)[:4]}) "
                                f"between '{m1.name}' and '{m2.name}'"
                            ),
                            severity="warning",
                        )
                    )
    return conflicts
