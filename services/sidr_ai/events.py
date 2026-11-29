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
