"""Policy-gated multimodal vision analysis enforcing capabilities & local_only."""

from __future__ import annotations

from collections.abc import Callable, Iterable, Mapping
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any

from sidr_ai.providers.capabilities import ModelCapabilities
from sidr_ai.security.redaction import redact_secrets

from .capture import CaptureMode, PortalCaptureHook, capture_screen
from .portals import SubprocessRunner

VisionAnalyzeCallable = Callable[[bytes, str, str], str]


@dataclass(slots=True)
class VisionAnalysisResult:
    """Structured result from multimodal screenshot analysis."""

    ok: bool
    summary: str = ""
    blocked: bool = False
    reason: str = ""
    capture_backend: str = ""
    is_local_model: bool = True
    retained: bool = False
    cleanup_performed: bool = False
    error: str = ""

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def validate_vision_policy(
    capabilities: ModelCapabilities | None,
    *,
    local_only: bool,
    allow_cloud_vision: bool,
    computer_use_enabled: bool,
    user_consent: bool = False,
) -> tuple[bool, str]:
    """Strictly verify vision capabilities, `local_only`, and cloud vision consent."""
    if not computer_use_enabled:
        return (False, "blocked_computer_use_disabled")
    if capabilities is None:
        return (False, "missing_model_capabilities")
    if not capabilities.supports_vision:
        return (False, "model_lacks_vision_capability")
    if not capabilities.is_local:
        if local_only:
            return (False, "blocked_by_local_only")
        if not allow_cloud_vision:
            return (False, "blocked_cloud_vision_disabled")
        if not user_consent:
            return (False, "missing_cloud_vision_consent")
    return (True, "ok")


def analyze_screenshot(
    prompt: str,
    *,
    capabilities: ModelCapabilities | None,
    local_only: bool = True,
    allow_cloud_vision: bool = False,
    computer_use_enabled: bool = True,
    user_consent: bool = False,
    mode: CaptureMode = "region",
    geometry: str = "",
    window_target: str = "",
    retain_screenshots: bool = False,
    data_dir: Path | None = None,
    extra_secrets: Iterable[str] = (),
    vision_callable: VisionAnalyzeCallable | None = None,
    image_bytes: bytes | None = None,
    portal_hook: PortalCaptureHook | None = None,
    env: Mapping[str, str] | None = None,
    which_fn: Callable[[str], str | None] | None = None,
    runner: SubprocessRunner | None = None,
) -> VisionAnalysisResult:
    """Capture (ephemerally) and analyze a screenshot after enforcing vision policy gates."""
    allowed, reason = validate_vision_policy(
        capabilities,
        local_only=local_only,
        allow_cloud_vision=allow_cloud_vision,
        computer_use_enabled=computer_use_enabled,
        user_consent=user_consent,
    )
    if not allowed:
        return VisionAnalysisResult(
            ok=False,
            blocked=True,
            reason=reason,
            is_local_model=bool(capabilities.is_local) if capabilities else True,
            error=f"Vision analysis blocked ({reason})",
        )

    is_local_model = bool(capabilities is not None and capabilities.is_local)
    captured_bytes: bytes | None = image_bytes
    cap_backend = "memory"
    cleanup_done = False

    if captured_bytes is None:
        def _read_bytes(img_path: Path) -> bytes:
            return img_path.read_bytes()

        cap_res, raw = capture_screen(
            mode=mode,
            geometry=geometry,
            window_target=window_target,
            retain_screenshots=retain_screenshots,
            data_dir=data_dir,
            portal_hook=portal_hook,
            env=env,
            which_fn=which_fn,
            runner=runner,
            consumer=_read_bytes,
        )
        cleanup_done = cap_res.cleanup_performed
        cap_backend = cap_res.backend
        if not cap_res.ok or not isinstance(raw, bytes):
            return VisionAnalysisResult(
                ok=False,
                reason="capture_failed",
                capture_backend=cap_backend,
                is_local_model=is_local_model,
                retained=retain_screenshots,
                cleanup_performed=cleanup_done,
                error=cap_res.error or "Screenshot capture failed",
            )
        captured_bytes = raw

    if vision_callable is None:
        return VisionAnalysisResult(
            ok=False,
            reason="vision_model_not_bound",
            capture_backend=cap_backend,
            is_local_model=is_local_model,
            retained=retain_screenshots,
            cleanup_performed=cleanup_done,
            error="No multimodal vision runner bound for active provider",
        )

    try:
        answer = vision_callable(captured_bytes, prompt, "image/png")
    except Exception as exc:
        return VisionAnalysisResult(
            ok=False,
            reason="vision_execution_error",
            capture_backend=cap_backend,
            is_local_model=is_local_model,
            retained=retain_screenshots,
            cleanup_performed=cleanup_done,
            error=f"Vision model execution failed: {exc}",
        )

    masked = redact_secrets(str(answer), extra_secrets=extra_secrets)
    return VisionAnalysisResult(
        ok=True,
        summary=masked,
        capture_backend=cap_backend,
        is_local_model=is_local_model,
        retained=retain_screenshots,
        cleanup_performed=cleanup_done,
    )
