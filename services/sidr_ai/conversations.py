"""Zero-idle-RAM persistent conversation storage in ~/.local/share/sidr/conversations/."""

from __future__ import annotations

import json
import os
import re
import time
import uuid
from pathlib import Path
from typing import Any

from .memory import DEFAULT_DATA_DIR, redact_secrets


def _sanitize_id(raw_id: str) -> str:
    cleaned = re.sub(r"[^a-zA-Z0-9_-]", "", (raw_id or "").strip())
    return cleaned or "default"


def _derive_title(text: str, max_len: int = 46) -> str:
    single = " ".join((text or "").split()).strip()
    if not single:
        return "New chat"
    if len(single) <= max_len:
        return single
    return single[: max_len - 1].rstrip() + "…"


class ConversationStore:
    """Atomic JSON thread store with automatic secret redaction and 0 background processes."""

    def __init__(self, data_dir: Path | None = None) -> None:
        self.data_dir = (data_dir or DEFAULT_DATA_DIR).expanduser()
        self.convos_dir = self.data_dir / "conversations"
        self.active_marker = self.convos_dir / ".active"

    def ensure_dirs(self) -> None:
        self.convos_dir.mkdir(parents=True, exist_ok=True)

    def _convo_path(self, convo_id: str) -> Path:
        return self.convos_dir / f"{_sanitize_id(convo_id)}.json"

    def _write_atomic(self, target: Path, data: dict[str, Any]) -> None:
        self.ensure_dirs()
        tmp = target.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")
        os.replace(tmp, target)

    def get_active_id(self) -> str:
        if self.active_marker.is_file():
            try:
                val = _sanitize_id(self.active_marker.read_text(encoding="utf-8").strip())
                if val and self._convo_path(val).is_file():
                    return val
            except OSError:
                pass
        existing = self.list_conversations(limit=1)
        if existing:
            return str(existing[0]["id"])
        return "default"

    def set_active_id(self, convo_id: str) -> str:
        self.ensure_dirs()
        cid = _sanitize_id(convo_id)
        tmp = self.convos_dir / ".active.tmp"
        tmp.write_text(cid, encoding="utf-8")
        os.replace(tmp, self.active_marker)
        return cid

    def load(self, convo_id: str) -> dict[str, Any]:
        cid = _sanitize_id(convo_id)
        p = self._convo_path(cid)
        if p.is_file():
            try:
                raw = json.loads(p.read_text(encoding="utf-8"))
                if isinstance(raw, dict):
                    raw.setdefault("id", cid)
                    raw.setdefault("title", "New chat")
                    raw.setdefault("messages", [])
                    return raw
            except Exception:
                pass
        now = time.time()
        return {
            "id": cid,
            "title": "New chat",
            "created_at": now,
            "updated_at": now,
            "provider": "",
            "model": "",
            "messages": [],
        }

    def create_new(self, title: str = "New chat") -> dict[str, Any]:
        now = time.time()
        cid = f"c-{time.strftime('%Y%m%d-%H%M%S')}-{uuid.uuid4().hex[:4]}"
        convo = {
            "id": cid,
            "title": _derive_title(title) if title != "New chat" else "New chat",
            "created_at": now,
            "updated_at": now,
            "provider": "",
            "model": "",
            "messages": [],
        }
        self._write_atomic(self._convo_path(cid), convo)
        self.set_active_id(cid)
        return convo

    def append_message(
        self,
        convo_id: str,
        role: str,
        content: str,
        *,
        provider: str = "",
        model: str = "",
        tools: list[str] | None = None,
    ) -> dict[str, Any]:
        cid = _sanitize_id(convo_id)
        convo = self.load(cid)
        clean_text = redact_secrets(content).strip()
        if not clean_text:
            return convo

        msgs: list[dict[str, Any]] = list(convo.get("messages") or [])
        now = time.time()
        entry: dict[str, Any] = {
            "role": role,
            "content": clean_text,
            "ts": now,
        }
        if provider:
            entry["provider"] = provider
            convo["provider"] = provider
        if model:
            entry["model"] = model
            convo["model"] = model
        if tools:
            entry["tools"] = tools[:8]

        msgs.append(entry)
        # Cap stored turns per thread to keep disk footprint tiny and fast
        if len(msgs) > 80:
            msgs = msgs[-80:]

        convo["messages"] = msgs
        convo["updated_at"] = now
        if role == "user" and (convo.get("title") in ("", "New chat")):
            convo["title"] = _derive_title(clean_text)

        self._write_atomic(self._convo_path(cid), convo)
        self.set_active_id(cid)
        return convo

    def get_history_pairs(self, convo_id: str) -> list[dict[str, str]]:
        convo = self.load(convo_id)
        out: list[dict[str, str]] = []
        for m in convo.get("messages") or []:
            role = str(m.get("role") or "")
            content = str(m.get("content") or "")
            if role in ("user", "assistant") and content:
                out.append({"role": role, "content": content})
        return out

    def list_conversations(self, limit: int = 30) -> list[dict[str, Any]]:
        if not self.convos_dir.is_dir():
            return []
        items: list[dict[str, Any]] = []
        for p in self.convos_dir.glob("*.json"):
            try:
                raw = json.loads(p.read_text(encoding="utf-8"))
                if not isinstance(raw, dict):
                    continue
                msgs = raw.get("messages") or []
                preview = ""
                if msgs:
                    preview = str(msgs[-1].get("content", "")).replace("\n", " ").strip()[:80]
                items.append(
                    {
                        "id": str(raw.get("id") or p.stem),
                        "title": str(raw.get("title") or "New chat"),
                        "updated_at": float(raw.get("updated_at") or p.stat().st_mtime),
                        "message_count": len(msgs),
                        "provider": str(raw.get("provider") or ""),
                        "model": str(raw.get("model") or ""),
                        "preview": preview,
                    }
                )
            except Exception:
                continue
        items.sort(key=lambda it: -float(it.get("updated_at", 0.0)))
        return items[:limit]

    def delete_conversation(self, convo_id: str) -> bool:
        cid = _sanitize_id(convo_id)
        p = self._convo_path(cid)
        removed = False
        if p.is_file():
            p.unlink()
            removed = True
        if self.active_marker.is_file():
            try:
                if self.active_marker.read_text(encoding="utf-8").strip() == cid:
                    rem = self.list_conversations(limit=1)
                    self.set_active_id(str(rem[0]["id"]) if rem else "default")
            except OSError:
                pass
        return removed
