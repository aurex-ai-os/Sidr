"""Native Wayland / Hyprland computer-use subsystem for Sidr."""

from __future__ import annotations

from .atspi_tree import (
    extract_ocr_tsv_controls,
    ocr_tsv_fallback,
    query_atspi_controls,
)
from .capture import (
    CaptureMode,
    CaptureResult,
    capture_pen_circle,
    capture_screen,
    is_valid_geometry,
)
from .grounding import (
    UiControlNode,
    is_hands_off_window,
    is_risky_click_label,
    norm1000_to_px,
    px_to_norm1000,
    rematch_control,
    scale_for_grounding,
    snap_to_control,
)
from .input_control import (
    InputActionType,
    RemoteDesktopHook,
    WindowActionType,
    perform_input_action,
    perform_window_action,
)
from .ocr import OcrResult, extract_text_from_image, ocr_screen_capture
from .portals import (
    EnvironmentCapabilities,
    PortalDiagnostics,
    WindowInfo,
    WorkspaceInfo,
    collect_desktop_context,
    detect_capabilities,
    get_active_window,
    get_workspaces,
    list_windows,
    probe_xdg_portals,
)
from .verification import (
    VerificationResult,
    WindowTargetSpec,
    matches_target,
    verify_and_execute_guarded,
)
from .vision import (
    VisionAnalysisResult,
    VisionAnalyzeCallable,
    analyze_screenshot,
    validate_vision_policy,
)
from .zen_tabs import decompress_mozlz4, parse_sessionstore_json, read_zen_firefox_tabs

__all__ = [
    "CaptureMode",
    "CaptureResult",
    "EnvironmentCapabilities",
    "InputActionType",
    "OcrResult",
    "PortalDiagnostics",
    "RemoteDesktopHook",
    "UiControlNode",
    "VerificationResult",
    "VisionAnalysisResult",
    "VisionAnalyzeCallable",
    "WindowActionType",
    "WindowInfo",
    "WindowTargetSpec",
    "WorkspaceInfo",
    "analyze_screenshot",
    "capture_pen_circle",
    "capture_screen",
    "collect_desktop_context",
    "decompress_mozlz4",
    "detect_capabilities",
    "extract_ocr_tsv_controls",
    "extract_text_from_image",
    "get_active_window",
    "get_workspaces",
    "is_hands_off_window",
    "is_risky_click_label",
    "is_valid_geometry",
    "list_windows",
    "matches_target",
    "norm1000_to_px",
    "ocr_screen_capture",
    "ocr_tsv_fallback",
    "parse_sessionstore_json",
    "perform_input_action",
    "perform_window_action",
    "probe_xdg_portals",
    "px_to_norm1000",
    "query_atspi_controls",
    "read_zen_firefox_tabs",
    "rematch_control",
    "scale_for_grounding",
    "snap_to_control",
    "validate_vision_policy",
    "verify_and_execute_guarded",
]
