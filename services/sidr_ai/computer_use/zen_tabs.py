"""Clean-room Zen / Firefox `mozLz40` session tab reader with graceful optional lz4."""

from __future__ import annotations

import json
import struct
from pathlib import Path
from typing import Any

_MOZLZ4_MAGIC = b"mozLz40\x00"


def decompress_mozlz4(blob: bytes) -> bytes:
    """Decompress Mozilla/Zen `mozLz40` sessionstore bytes using optional `lz4.block`."""
    if len(blob) < 12 or blob[:8] != _MOZLZ4_MAGIC:
        raise ValueError("Not a valid mozLz40 header")
    uncompressed_size = struct.unpack("<I", blob[8:12])[0]
    try:
        import lz4.block  # type: ignore[import-not-found]
    except ImportError as exc:
        raise RuntimeError(
            "Optional package `lz4` is not installed (`pip install lz4`)."
        ) from exc
    data = lz4.block.decompress(blob[12:], uncompressed_size=uncompressed_size)
    return bytes(data)


def parse_sessionstore_json(raw_json: bytes | str) -> list[dict[str, Any]]:
    """Extract normalized active/open browser tabs from parsed Firefox/Zen sessionstore JSON."""
    text = raw_json.decode("utf-8", errors="replace") if isinstance(raw_json, bytes) else raw_json
    payload = json.loads(text)
    windows = payload.get("windows") or []
    selected_win = int(payload.get("selectedWindow") or 1)
    tabs_out: list[dict[str, Any]] = []
    for w_idx, win in enumerate(windows, start=1):
        if not isinstance(win, dict):
            continue
        selected_tab = int(win.get("selected") or 1)
        for t_idx, tab in enumerate(win.get("tabs") or [], start=1):
            if not isinstance(tab, dict):
                continue
            entries = tab.get("entries") or []
            idx = int(tab.get("index") or len(entries)) - 1
            if not entries:
                continue
            entry = entries[max(0, min(idx, len(entries) - 1))]
            if not isinstance(entry, dict):
                continue
            url = str(entry.get("url") or "").strip()
            title = str(entry.get("title") or "").strip()
            if not url:
                continue
            tabs_out.append(
                {
                    "title": title[:160],
                    "url": url[:500],
                    "pinned": bool(tab.get("pinned", False)),
                    "active": (w_idx == selected_win and t_idx == selected_tab),
                    "window": w_idx,
                }
            )
    return tabs_out


def read_zen_firefox_tabs(
    profile_roots: list[Path] | None = None,
    *,
    max_tabs: int = 30,
) -> list[dict[str, Any]]:
    """Best-effort read of open Zen / Firefox tabs; returns empty list if absent or unreadable."""
    roots = profile_roots or [
        Path.home() / ".zen",
        Path.home() / ".mozilla" / "firefox",
        Path.home() / ".librewolf",
    ]
    candidates: list[Path] = []
    for root in roots:
        if not root.is_dir():
            continue
        for pat in ("*/sessionstore-backups/recovery.jsonlz4", "*/sessionstore.jsonlz4"):
            candidates.extend(root.glob(pat))
    candidates.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    for path in candidates:
        try:
            raw = decompress_mozlz4(path.read_bytes())
            return parse_sessionstore_json(raw)[:max_tabs]
        except Exception:
            continue
    return []
