"""Progressive SKILL.md loader: <1,000-token header index + on-demand body loading."""

from __future__ import annotations

import re
from dataclasses import dataclass
from pathlib import Path

BUILTIN_SKILLS_HEADER_ONLY: list[dict[str, str]] = [
    {
        "name": "sidr-diagnostics",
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
    """Lightweight header extracted during Phase 1 without reading the markdown body."""

    name: str
    description: str
    triggers: list[str]
    path: Path | None = None
    builtin_body: str = ""


class SkillLoader:
    """Progressively discovers skill headers (<1,000 tokens) and loads bodies only on match."""

    def __init__(self, search_dirs: list[Path] | None = None) -> None:
        if search_dirs is not None:
            self.search_dirs = search_dirs
        else:
            self.search_dirs = [
                Path.home() / ".config" / "sidr" / "skills",
                Path.home() / ".local" / "share" / "sidr" / "skills",
            ]

    @staticmethod
    def _parse_frontmatter(path: Path) -> SkillHeader | None:
        try:
            # Read only first 1.5 KB to guarantee lightweight header probing
            with path.open("r", encoding="utf-8", errors="ignore") as fh:
                head = fh.read(1536)
        except OSError:
            return None

        m = re.match(r"^---\s*\n(.*?)\n---", head, re.S)
        if not m:
            return SkillHeader(
                name=path.parent.name,
                description="Local user skill",
                triggers=[path.parent.name.lower()],
                path=path,
            )

        fm = m.group(1)
        name_m = re.search(r"^name:\s*(.+)$", fm, re.M)
        desc_m = re.search(r"^description:\s*(.+)$", fm, re.M)
        trig_m = re.search(r"^triggers:\s*(.+)$", fm, re.M)
        name = name_m.group(1).strip().strip("\"'") if name_m else path.parent.name
        desc = (desc_m.group(1).strip().strip("\"'") if desc_m else "")[:160]
        triggers = (
            [t.strip().lower() for t in trig_m.group(1).split(",") if t.strip()]
            if trig_m
            else [w.lower() for w in re.findall(r"[a-zA-Z0-9_-]{3,}", name + " " + desc)]
        )
        return SkillHeader(name=name, description=desc, triggers=triggers, path=path)

    def discover_headers(self) -> list[SkillHeader]:
        headers: list[SkillHeader] = [
            SkillHeader(
                name=b["name"],
                description=b["description"],
                triggers=[t.strip().lower() for t in b["triggers"].split(",")],
                builtin_body=b["body"],
            )
            for b in BUILTIN_SKILLS_HEADER_ONLY
        ]
        seen_names = {h.name for h in headers}
        for d in self.search_dirs:
            if not d.is_dir():
                continue
            for skill_md in sorted(d.glob("*/SKILL.md")):
                hdr = self._parse_frontmatter(skill_md)
                if hdr and hdr.name not in seen_names:
                    seen_names.add(hdr.name)
                    headers.append(hdr)
        return headers

    def build_index_prompt(self, max_chars: int = 2600) -> str:
        """Render header-only skill catalog keeping base system prompt well under 1,000 tokens."""
        lines = ["Available skills (bodies loaded on demand):"]
        for h in self.discover_headers():
            entry = f"- {h.name}: {h.description}"
            if sum(len(x) + 1 for x in lines) + len(entry) > max_chars:
                break
            lines.append(entry)
        return "\n".join(lines)

    def load_matched_bodies(
        self, query: str, max_skills: int = 2, max_chars: int = 3600
    ) -> list[tuple[str, str]]:
        """Read full markdown bodies ONLY for headers whose name or triggers match the query."""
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
