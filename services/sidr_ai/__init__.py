"""Sidr Phase 6 zero-idle-RAM AI agent package built on Pydantic AI V2 + stdlib fallback."""

from __future__ import annotations

import importlib.util
import os

# Keep JSONL stdout/stderr streams free of interactive console banners.
os.environ.setdefault("PYDANTIC_AI_NO_BANNER", "1")

HAS_PYDANTIC_AI: bool = importlib.util.find_spec("pydantic_ai") is not None

__all__ = ["HAS_PYDANTIC_AI"]
__version__ = "0.1.0"
