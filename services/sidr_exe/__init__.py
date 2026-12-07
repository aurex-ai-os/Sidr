"""Zero-idle-RAM native Windows (.exe) Wine prefix, PE analyzer, and runtime manager."""

from __future__ import annotations

from .analyzer import ExeAnalysis, analyze_exe, extract_jar_overlay
from .manager import (
    DEFAULT_DISK_CAP_MB,
    FASTPATH_FILENAME,
    WinePrefixManager,
    compute_exe_mtime,
    compute_theme_hash,
    detect_dxvk_dirs,
    detect_vulkan,
    find_wine_bin,
    is_binfmt_registered,
)
from .msix_unpacker import MsixUnpackResult, detect_msix_stub, unpack_msix_to_prefix
from .runtimes import (
    RuntimeRequirement,
    assess_missing_runtimes,
    install_runtime,
    prompt_missing_runtime,
)
from .vm_manager import (
    VmResourceProfile,
    WinVmManager,
    compute_vm_profile,
    map_linux_path_to_vm,
)

__all__ = [
    "DEFAULT_DISK_CAP_MB",
    "FASTPATH_FILENAME",
    "ExeAnalysis",
    "MsixUnpackResult",
    "RuntimeRequirement",
    "VmResourceProfile",
    "WinVmManager",
    "WinePrefixManager",
    "analyze_exe",
    "assess_missing_runtimes",
    "compute_exe_mtime",
    "compute_theme_hash",
    "compute_vm_profile",
    "detect_dxvk_dirs",
    "detect_msix_stub",
    "detect_vulkan",
    "extract_jar_overlay",
    "find_wine_bin",
    "install_runtime",
    "is_binfmt_registered",
    "map_linux_path_to_vm",
    "prompt_missing_runtime",
    "unpack_msix_to_prefix",
]
