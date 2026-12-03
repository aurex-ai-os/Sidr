"""Zero-idle-RAM native Windows (.exe) Wine prefix, PE analyzer, and runtime manager."""

from __future__ import annotations

from .analyzer import ExeAnalysis, analyze_exe, extract_jar_overlay
from .manager import (
    DEFAULT_DISK_CAP_MB,
    WinePrefixManager,
    detect_dxvk_dirs,
    detect_vulkan,
    find_wine_bin,
    is_binfmt_registered,
)

__all__ = [
    "DEFAULT_DISK_CAP_MB",
    "ExeAnalysis",
    "WinePrefixManager",
    "analyze_exe",
    "detect_dxvk_dirs",
    "detect_vulkan",
    "extract_jar_overlay",
    "find_wine_bin",
    "is_binfmt_registered",
]
