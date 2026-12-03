"""Zero-idle-RAM native Windows (.exe) Wine prefix and runtime manager for Sidr."""

from __future__ import annotations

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
    "WinePrefixManager",
    "detect_dxvk_dirs",
    "detect_vulkan",
    "find_wine_bin",
    "is_binfmt_registered",
]
