"""Clean-room PostTurnBrain: distilled episodic/preference learning & live-state injection."""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from ..security.broker import default_data_dir
from ..security.redaction import redact_secrets
from .extraction import contains_secret
from .store import MemoryStore

_PREF_RE = re.compile(
    r"\b(?:i prefer|always use|never use|don't use|please always|call me|my name is)"
    r"\s+([^.!?\n]{4,100})",
    re.I,
)
_LESSON_RE = re.compile(
    r"\b(?:fixed by|root cause|turns out|note that|remember that)\s+([^.!?\n]{6,120})",
    re.I,
)


@dataclass(slots=True)
class BrainDistillation:
    """Structured memory/skill takeaways extracted from a completed conversation turn."""

    stored_memories: list[str] = field(default_factory=list)
    live_state_sig: str = ""
    skipped_secrets: int = 0


def live_state_path(data_dir: Path | None = None) -> Path:
    base = (data_dir or default_data_dir()).expanduser()
    return base / "live-state.json"


def write_live_state(
    state: dict[str, Any],
    *,
    data_dir: Path | None = None,
) -> tuple[str, bool]:
    """Persist compact `<live-state>` snapshot; returns `(sha256_sig, changed)`."""
    clean_payload = {
        "active_app": redact_secrets(str(state.get("active_app") or ""))[:80],
        "active_task": redact_secrets(str(state.get("active_task") or ""))[:140],
        "recent_tools": [str(t)[:40] for t in list(state.get("recent_tools") or [])[:6]],
        "focus_goal": redact_secrets(str(state.get("focus_goal") or ""))[:80],
    }
    raw = json.dumps(clean_payload, sort_keys=True, ensure_ascii=False)
    sig = hashlib.sha256(raw.encode("utf-8")).hexdigest()[:16]
    target = live_state_path(data_dir)
    if target.is_file():
        try:
            prev = json.loads(target.read_text(encoding="utf-8"))
            if prev.get("sig") == sig:
                return (sig, False)
        except Exception:
            pass
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(
        json.dumps({"sig": sig, "state": clean_payload}, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    return (sig, True)


def read_live_state(
    *,
    data_dir: Path | None = None,
    last_seen_sig: str = "",
) -> tuple[str, str]:
    """Return `(formatted_live_state_xml, new_sig)`, or `("", sig)` when unchanged."""
    target = live_state_path(data_dir)
    if not target.is_file():
        return ("", last_seen_sig)
    try:
        data = json.loads(target.read_text(encoding="utf-8"))
    except Exception:
        return ("", last_seen_sig)
    sig = str(data.get("sig") or "")
    if not sig or sig == last_seen_sig:
        return ("", sig)
    st = data.get("state") or {}
    parts: list[str] = []
    if st.get("active_app"):
        parts.append(f"app={st['active_app']}")
    if st.get("active_task"):
        parts.append(f"task={st['active_task']}")
    if st.get("focus_goal"):
        parts.append(f"focus={st['focus_goal']}")
    if st.get("recent_tools"):
        parts.append("tools=" + ",".join(str(t) for t in st["recent_tools"]))
    if not parts:
        return ("", sig)
    return (f"<live-state sig=\"{sig}\">{' | '.join(parts)}</live-state>", sig)


class PostTurnBrain:
    """Lightweight deterministic distiller extracting clean user preferences & lessons."""

    def __init__(
        self,
        *,
        memory_store: MemoryStore | None = None,
        data_dir: Path | None = None,
    ) -> None:
        self.data_dir = data_dir
        self.memory = memory_store or MemoryStore(data_dir=data_dir)

    def distill_turn(
        self,
        *,
        prompt: str,
        reply_text: str,
        active_app: str = "",
        recent_tools: list[str] | None = None,
    ) -> BrainDistillation:
        """Extract redacted preferences/lessons into MemoryStore & update live-state snapshot."""
        dist = BrainDistillation()
        if not self.memory.paused:
            existing_lower = {
                m.content.strip().lower() for m in self.memory.list_memories(limit=80)
            }
            for regex, cat in ((_PREF_RE, "preference"), (_LESSON_RE, "fact")):
                corpus = prompt if cat == "preference" else reply_text
                for m in regex.finditer(corpus or ""):
                    snippet = m.group(0).strip(" .,:;")
                    if len(snippet) < 8:
                        continue
                    if contains_secret(snippet):
                        dist.skipped_secrets += 1
                        continue
                    clean = redact_secrets(snippet)[:180]
                    if clean.lower() in existing_lower:
                        continue
                    if self.memory.remember(clean, category=cat, reject_secrets=True):
                        existing_lower.add(clean.lower())
                        dist.stored_memories.append(clean)

        sig, _changed = write_live_state(
            {
                "active_app": active_app,
                "active_task": (prompt or "").strip().splitlines()[0][:100] if prompt else "",
                "recent_tools": list(recent_tools or []),
            },
            data_dir=self.data_dir,
        )
        dist.live_state_sig = sig
        return dist
