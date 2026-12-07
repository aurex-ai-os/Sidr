"""Progressive SKILL.md loader: <1,000-token header index + on-demand body loading."""

from __future__ import annotations

import re
from collections.abc import Iterable
from dataclasses import dataclass, field
from pathlib import Path
from typing import TYPE_CHECKING, Any

from .installer import default_skills_dir
from .validation import (
    SkillConflict,
    SkillManifest,
    SkillValidationResult,
    detect_skill_conflicts,
    validate_skill_file,
    validate_skill_markdown,
)

if TYPE_CHECKING:
    from ..security.broker import SafetyBroker

BUILTIN_SKILLS_HEADER_ONLY: list[dict[str, str]] = [
    {
        "name": "sidr-diagnostics",
        "version": "1.0.0",
        "source": "builtin",
        "tags": "diagnostics,health,system",
        "declared_tools": "system_diagnostics",
        "description": "Inspect CPU, RAM, GPU, disk, network, audio, and Hyprland telemetry.",
        "triggers": "cpu,ram,memory,gpu,disk,battery,network,wifi,audio,hyprland,status,health",
        "body": (
            "# Sidr Diagnostics Skill\n"
            "- Prefer Tier 0 passive probes (`/proc`, `df`, `hyprctl`, `wpctl`).\n"
            "- Summarize anomalies succinctly with exact metrics."
        ),
    },
    {
        "name": "sidr-shell-actions",
        "version": "1.0.0",
        "source": "builtin",
        "tags": "shell,hyprland,settings,dock",
        "declared_tools": "run_shell",
        "description": (
            "Control Sidr DND, notifications, Night Light, theme, dock, Scout, or Hyprland."
        ),
        "triggers": (
            "dnd,do not disturb,notifications,bell,mute,night light,"
            "config,theme,dock,spotlight,wallpaper,potato,hyprland,settings"
        ),
        "body": (
            "# Sidr Shell Configuration & Live IPC Skill\n"
            "- Sidr runs its own Quickshell shell (NOT dunst/swaync/mako). "
            "Live IPC endpoint:\n"
            "  `quickshell ipc -p ~/projects/ai-native-shell/shell/shell.qml "
            "call shell <method> [args]`\n"
            "- Enable/disable Do Not Disturb: `quickshell ipc -p "
            "~/projects/ai-native-shell/shell/shell.qml call shell setDoNotDisturb true` "
            "(or `false`).\n"
            "- Toggle Notifications / QuickSettings / Night Light: "
            "`toggleNotifications`, `toggleQuickSettings`, `setNightLight true|false`.\n"
            "- Persistent user config lives at `~/.config/ai-native-shell/config.json`."
        ),
    },
]


@dataclass(slots=True)
class SkillHeader:
    """Lightweight header extracted during Phase 1 without loading full markdown bodies."""

    name: str
    description: str
    triggers: list[str]
    path: Path | None = None
    builtin_body: str = ""
    version: str = "1.0.0"
    tags: list[str] = field(default_factory=list)
    declared_tools: list[str] = field(default_factory=list)
    source: str = "builtin"
    enabled: bool = True
    valid: bool = True
    builtin: bool = False
    errors: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)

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
            "enabled": self.enabled,
            "valid": self.valid,
            "builtin": self.builtin,
            "errors": list(self.errors),
            "warnings": list(self.warnings),
        }


class SkillLoader:
    """Progressively discovers skill headers (<1,000 tokens) and loads bodies only on match."""

    def __init__(
        self,
        search_dirs: list[Path] | None = None,
        *,
        disabled_skills: Iterable[str] = (),
        enabled: bool = True,
        skills_dir_override: Path | str | None = None,
    ) -> None:
        self.enabled = bool(enabled)
        self.disabled_skills: set[str] = {s.strip().lower() for s in disabled_skills if s.strip()}
        if search_dirs is not None:
            self.search_dirs = search_dirs
        else:
            dirs: list[Path] = []
            if skills_dir_override and str(skills_dir_override).strip():
                dirs.append(Path(str(skills_dir_override).strip()).expanduser())
            dirs.extend(
                [
                    Path.home() / ".config" / "sidr" / "skills",
                    default_skills_dir(),
                ]
            )
            # Deduplicate while preserving priority order
            seen: set[Path] = set()
            unique_dirs: list[Path] = []
            for d in dirs:
                resolved = d.expanduser()
                if resolved not in seen:
                    seen.add(resolved)
                    unique_dirs.append(resolved)
            self.search_dirs = unique_dirs

    def _is_enabled(self, name: str) -> bool:
        return self.enabled and name.strip().lower() not in self.disabled_skills

    @staticmethod
    def _parse_frontmatter(path: Path) -> SkillHeader | None:
        try:
            # Read only first 2 KB to guarantee lightweight header probing without body bloat
            with path.open("r", encoding="utf-8", errors="ignore") as fh:
                head = fh.read(2048)
        except OSError:
            return None

        # Only fail hard if frontmatter is malformed/forbidden; allow legacy unfronted folders
        has_fm = head.startswith("---")
        res = validate_skill_markdown(head, path=path, strict=False)
        if (
            has_fm
            and res.manifest is not None
            and "Unclosed YAML frontmatter delimiter ---" in res.errors
        ):
            # Re-read full text when closing --- might sit past 2 KB
            try:
                full_txt = path.read_text(encoding="utf-8", errors="ignore")
                res = validate_skill_markdown(full_txt, path=path, strict=False)
            except OSError:
                pass

        manifest = res.manifest
        if manifest is None:
            return SkillHeader(
                name=path.parent.name,
                description="Malformed skill manifest",
                triggers=[path.parent.name.lower()],
                path=path,
                source="local",
                valid=False,
                errors=list(res.errors),
                warnings=list(res.warnings),
            )
        return SkillHeader(
            name=manifest.name or path.parent.name,
            description=manifest.description or "Local user skill",
            triggers=list(manifest.triggers),
            path=path,
            version=manifest.version,
            tags=list(manifest.tags),
            declared_tools=list(manifest.declared_tools),
            source=manifest.source,
            valid=res.ok,
            errors=list(res.errors),
            warnings=list(res.warnings),
        )

    def _builtin_headers(self) -> list[SkillHeader]:
        out: list[SkillHeader] = []
        for b in BUILTIN_SKILLS_HEADER_ONLY:
            name = b["name"]
            out.append(
                SkillHeader(
                    name=name,
                    version=b.get("version", "1.0.0"),
                    description=b["description"],
                    triggers=[t.strip().lower() for t in b["triggers"].split(",") if t.strip()],
                    tags=[t.strip().lower() for t in b.get("tags", "").split(",") if t.strip()],
                    declared_tools=[
                        t.strip() for t in b.get("declared_tools", "").split(",") if t.strip()
                    ],
                    source=b.get("source", "builtin"),
                    builtin_body=b["body"],
                    builtin=True,
                    enabled=self._is_enabled(name),
                    valid=True,
                )
            )
        return out

    def discover_all(self) -> list[SkillHeader]:
        """Discover all builtin & local skills including disabled/invalid metadata for CLI/UI."""
        headers: list[SkillHeader] = self._builtin_headers()
        seen_names = {h.name.lower() for h in headers}
        for d in self.search_dirs:
            if not d.is_dir():
                continue
            for skill_md in sorted(d.glob("*/SKILL.md")):
                hdr = self._parse_frontmatter(skill_md)
                if hdr is None:
                    continue
                hdr.enabled = self._is_enabled(hdr.name)
                low_name = hdr.name.lower()
                if low_name in seen_names:
                    hdr.valid = False
                    hdr.errors.append(f"Duplicate skill name '{hdr.name}' ignored at {skill_md}")
                else:
                    seen_names.add(low_name)
                headers.append(hdr)
        return headers

    def discover_headers(self) -> list[SkillHeader]:
        """Return only enabled and valid SkillHeaders for prompt assembly."""
        if not self.enabled:
            return []
        headers: list[SkillHeader] = []
        seen_names: set[str] = set()
        for hdr in self.discover_all():
            low = hdr.name.lower()
            if not hdr.enabled or not hdr.valid or low in seen_names:
                continue
            seen_names.add(low)
            headers.append(hdr)
        return headers

    def validate_all(
        self, *, broker: SafetyBroker | None = None
    ) -> dict[str, Any]:
        """Run strict validation + conflict detection across all discovered skills."""
        manifests: list[SkillManifest] = []
        results: list[SkillValidationResult] = []

        for b in BUILTIN_SKILLS_HEADER_ONLY:
            m = SkillManifest(
                name=b["name"],
                version=b.get("version", "1.0.0"),
                description=b["description"],
                tags=[t.strip().lower() for t in b.get("tags", "").split(",") if t.strip()],
                triggers=[t.strip().lower() for t in b["triggers"].split(",") if t.strip()],
                declared_tools=[
                    t.strip() for t in b.get("declared_tools", "").split(",") if t.strip()
                ],
                source="builtin",
                body=b["body"],
                builtin=True,
            )
            manifests.append(m)
            results.append(SkillValidationResult(ok=True, manifest=m))

        for d in self.search_dirs:
            if not d.is_dir():
                continue
            for skill_md in sorted(d.glob("*/SKILL.md")):
                vr = validate_skill_file(skill_md, strict=True, broker=broker)
                results.append(vr)
                if vr.manifest is not None:
                    manifests.append(vr.manifest)

        conflicts: list[SkillConflict] = detect_skill_conflicts(manifests)
        error_count = sum(1 for r in results if not r.ok) + sum(
            1 for c in conflicts if c.severity == "error"
        )
        return {
            "ok": error_count == 0,
            "skills_count": len(results),
            "results": [r.to_dict() for r in results],
            "conflicts": [c.to_dict() for c in conflicts],
        }

    def inspect(self, name: str, *, broker: SafetyBroker | None = None) -> dict[str, Any] | None:
        """Return full metadata, validation state, and markdown body for a single skill."""
        target = name.strip().lower()
        for hdr in self.discover_all():
            if hdr.name.lower() == target:
                body = ""
                validation_info: dict[str, Any] | None = None
                if hdr.path and hdr.path.is_file():
                    vr = validate_skill_file(hdr.path, strict=True, broker=broker)
                    validation_info = vr.to_dict()
                    raw = hdr.path.read_text(encoding="utf-8", errors="ignore")
                    body = re.sub(r"^---\s*\n.*?\n---\s*\n?", "", raw, count=1, flags=re.S).strip()
                else:
                    body = hdr.builtin_body.strip()
                return {
                    **hdr.to_dict(),
                    "body": body,
                    "validation": validation_info,
                }
        return None

    def build_index_prompt(self, max_chars: int = 2600) -> str:
        """Render header-only skill catalog keeping base system prompt well under 1,000 tokens."""
        headers = self.discover_headers()
        if not self.enabled or not headers:
            return "Available skills: (none enabled)"
        lines = ["Available skills (declarative instructions only; loaded on demand):"]
        for h in headers:
            entry = f"- {h.name} (v{h.version}): {h.description}"
            if sum(len(x) + 1 for x in lines) + len(entry) > max_chars:
                break
            lines.append(entry)
        return "\n".join(lines)

    def load_matched_bodies(
        self, query: str, max_skills: int = 2, max_chars: int = 3600
    ) -> list[tuple[str, str]]:
        """Read full markdown bodies ONLY for enabled, valid headers matching the query."""
        if not self.enabled:
            return []
        q_low = query.lower()
        q_words = set(re.findall(r"[a-zA-Z0-9_-]{2,}", q_low))
        scored: list[tuple[int, SkillHeader]] = []

        for h in self.discover_headers():
            score = 0
            if h.name.lower() in q_low:
                score += 5
            for trig in h.triggers:
                if trig in q_low or trig in q_words:
                    score += 2
            for tag in h.tags:
                if tag in q_words:
                    score += 1
            if score > 0:
                scored.append((score, h))

        scored.sort(key=lambda pair: -pair[0])
        loaded: list[tuple[str, str]] = []
        used_chars = 0
        for _, h in scored[:max_skills]:
            if h.path and h.path.is_file():
                try:
                    raw = h.path.read_text(encoding="utf-8", errors="ignore")
                except OSError:
                    continue
                vr = validate_skill_markdown(raw, path=h.path, strict=raw.startswith("---"))
                if vr.escalation_blocked:
                    continue
                body = re.sub(r"^---\s*\n.*?\n---\s*\n?", "", raw, count=1, flags=re.S).strip()
            else:
                body = h.builtin_body.strip()
            if not body:
                continue
            budget = max_chars - used_chars
            if budget <= 120:
                break
            snippet = body[:budget]
            loaded.append((h.name, snippet))
            used_chars += len(snippet)
        return loaded
