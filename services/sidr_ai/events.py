"""Structured JSONL event helpers for on-demand Sidr AI runs and Quickshell IPC."""

from __future__ import annotations

import json
import sys
import time
from typing import Any


def emit_event(event_type: str, **payload: Any) -> dict[str, Any]:
    """Build a timestamped JSONL event dict and flush it cleanly to stdout."""
    event: dict[str, Any] = {
        "type": event_type,
        "ts": time.time(),
        **payload,
    }
    sys.stdout.write(json.dumps(event, ensure_ascii=False) + "\n")
    sys.stdout.flush()
    return event


def build_screen_annotate_event(
    *,
    x: float = 0.0,
    y: float = 0.0,
    width: float = 0.0,
    height: float = 0.0,
    to_x: float | None = None,
    to_y: float | None = None,
    kind: str = "pointer",
    label: str = "",
    color: str = "accent",
    ttl_ms: int = 4500,
    annotation_id: str = "default",
) -> dict[str, Any]:
    """Build a bounded, secret-scrubbed ``screen.annotate`` payload."""
    from .security.redaction import redact_secrets

    norm_kind = kind if kind in {"pointer", "box", "arrow", "label"} else "pointer"
    clamped_ttl = max(500, min(int(ttl_ms), 30000))
    safe_label = redact_secrets(str(label or ""))[:140]
    safe_id = (str(annotation_id or "default").strip() or "default")[:64]
    payload: dict[str, Any] = {
        "type": "screen.annotate",
        "event_type": "screen.annotate",
        "id": safe_id,
        "kind": norm_kind,
        "x": float(x),
        "y": float(y),
        "width": max(0.0, float(width)),
        "height": max(0.0, float(height)),
        "label": safe_label,
        "color": str(color or "accent")[:32],
        "ttl_ms": clamped_ttl,
        "ts": time.time(),
    }
    if to_x is not None:
        payload["to_x"] = float(to_x)
    if to_y is not None:
        payload["to_y"] = float(to_y)
    return payload


def build_screen_clear_event(
    *,
    annotation_id: str = "",
    reason: str = "",
) -> dict[str, Any]:
    """Build a ``screen.clear`` payload to dismiss screen annotations."""
    from .security.redaction import redact_secrets

    return {
        "type": "screen.clear",
        "event_type": "screen.clear",
        "id": (str(annotation_id or "").strip())[:64],
        "reason": redact_secrets(str(reason or ""))[:140],
        "ts": time.time(),
    }
