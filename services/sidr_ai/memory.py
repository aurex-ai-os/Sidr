"""Persistent user/assistant markdown memory with secret redaction & privacy pause."""

from __future__ import annotations

import os
import re
from pathlib import Path

DEFAULT_DATA_DIR = Path.home() / ".local" / "share" / "sidr"

_SECRET_PATTERNS: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"sk-[A-Za-z0-9_-]{16,}"), "[REDACTED_API_KEY]"),
    (re.compile(r"AIza[0-9A-Za-z_-]{20,}"), "[REDACTED_GEMINI_KEY]"),
    (re.compile(r"gh[pousr]_[A-Za-z0-9_]{20,}"), "[REDACTED_GH_TOKEN]"),
    (re.compile(r"xox[baprs]-[A-Za-z0-9-]{16,}"), "[REDACTED_SLACK_TOKEN]"),
    (re.compile(r"(Bearer\s+)[A-Za-z0-9._~+/=-]{16,}", re.I), r"\1[REDACTED_TOKEN]"),
    (
        re.compile(
            r"((?:api[_-]?key|secret|token|password|passwd)\s*[:=]\s*[\"']?)[^\s\"'\n]{6,}",
            re.I,
        ),
        r"\1[REDACTED]",
    ),
    (
        re.compile(
            r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----"
        ),
        "[REDACTED_PRIVATE_KEY]",
    ),
)


def redact_secrets(text: str) -> str:
    """Scrub API tokens, credentials, and private keys before storage or logging."""
    cleaned = text
    for pat, repl in _SECRET_PATTERNS:
        cleaned = pat.sub(repl, cleaned)
    return cleaned


class MemoryStore:
    """Reads/appends ~/.local/share/sidr/USER.md and MEMORY.md with secret scrubbing."""

    def __init__(self, data_dir: Path | None = None, paused: bool = False) -> None:
        self.data_dir = (data_dir or DEFAULT_DATA_DIR).expanduser()
        self.user_path = self.data_dir / "USER.md"
        self.memory_path = self.data_dir / "MEMORY.md"
        self.paused = paused

    def ensure_initialized(self) -> None:
        self.data_dir.mkdir(parents=True, exist_ok=True)
        if not self.user_path.exists():
            self.user_path.write_text(
                "# Sidr User Profile\n\n- Shell: Sidr (Wayland / Hyprland + Quickshell)\n",
                encoding="utf-8",
            )
        if not self.memory_path.exists():
            self.memory_path.write_text(
                "# Sidr Persistent Memory\n\n",
                encoding="utf-8",
            )

    def read_context(self, max_chars: int = 2400) -> str:
        """Load scrubbed memory snippets for prompt injection (empty when privacy-paused)."""
        if self.paused:
            return ""
        chunks: list[str] = []
        for label, path in (("User Profile", self.user_path), ("Notes & Memory", self.memory_path)):
            if path.is_file():
                try:
                    raw = path.read_text(encoding="utf-8", errors="ignore").strip()
                    if raw:
                        chunks.append(f"## {label}\n{redact_secrets(raw)[: max_chars // 2]}")
                except OSError:
                    continue
        return "\n\n".join(chunks)[:max_chars]

    def remember(self, note: str, target: str = "memory") -> bool:
        """Append a redacted memory line unless privacy pause is active."""
        if self.paused:
            return False
        cleaned = redact_secrets(note).strip()
        if not cleaned:
            return False
        self.ensure_initialized()
        dest = self.user_path if target == "user" else self.memory_path
        existing = dest.read_text(encoding="utf-8") if dest.is_file() else ""
        if not existing.endswith("\n") and existing != "":
            existing += "\n"
        updated = existing + f"- {cleaned}\n"
        tmp = dest.with_suffix(".md.tmp")
        tmp.write_text(updated, encoding="utf-8")
        os.replace(tmp, dest)
        return True
