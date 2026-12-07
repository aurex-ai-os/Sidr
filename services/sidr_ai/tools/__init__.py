"""Central Sidr Tool Registry, typed schemas & built-in tool handlers."""

from .desktop import DESKTOP_TOOLS
from .developer import DEVELOPER_TOOLS, safe_code_mode_eval
from .filesystem import FILESYSTEM_TOOLS, build_unified_diff
from .registry import ToolRegistry, create_default_registry
from .schemas import (
    AnalyzeScreenArgs,
    CaptureScreenArgs,
    CodeEvalArgs,
    DesktopContextArgs,
    DesktopInputActionArgs,
    DesktopWindowActionArgs,
    EditFileArgs,
    OcrScreenArgs,
    ReadFileArgs,
    RunShellArgs,
    SystemDiagnosticsArgs,
    ToolExecutionContext,
    ToolSpec,
    WriteFileArgs,
)
from .shell import SHELL_TOOLS
from .system import SYSTEM_TOOLS

__all__ = [
    "AnalyzeScreenArgs",
    "CaptureScreenArgs",
    "CodeEvalArgs",
    "DESKTOP_TOOLS",
    "DEVELOPER_TOOLS",
    "DesktopContextArgs",
    "DesktopInputActionArgs",
    "DesktopWindowActionArgs",
    "EditFileArgs",
    "FILESYSTEM_TOOLS",
    "OcrScreenArgs",
    "ReadFileArgs",
    "RunShellArgs",
    "SHELL_TOOLS",
    "SYSTEM_TOOLS",
    "SystemDiagnosticsArgs",
    "ToolExecutionContext",
    "ToolRegistry",
    "ToolSpec",
    "WriteFileArgs",
    "build_unified_diff",
    "create_default_registry",
    "safe_code_mode_eval",
]
