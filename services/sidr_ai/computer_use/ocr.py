"""Local OCR extraction using `tesseract` CLI with mandatory secret masking."""

from __future__ import annotations

import shutil
import subprocess
from collections.abc import Callable, Iterable, Mapping
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any

from sidr_ai.security.redaction import redact_secrets, scrubbed_subprocess_env

from .capture import CaptureMode, PortalCaptureHook, capture_screen
from .portals import SubprocessRunner


@dataclass(slots=True)
class OcrResult:
    """Structured OCR output with secret redaction metadata."""

    ok: bool
    text: str = ""
    raw_char_count: int = 0
    redacted: bool = False
    backend: str = "tesseract"
    language: str = "eng"
    capture_backend: str = ""
    geometry: str = ""
    retained: bool = False
    cleanup_performed: bool = False
    error: str = ""

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def extract_text_from_image(
    image_path: Path,
    *,
    lang: str = "eng",
    extra_secrets: Iterable[str] = (),
    tesseract_bin: str | None = None,
    runner: SubprocessRunner | None = None,
) -> OcrResult:
    """Run local `tesseract` OCR on an image file and mask secrets before returning."""
    resolved_bin = tesseract_bin if tesseract_bin is not None else shutil.which("tesseract")
    if not resolved_bin:
        return OcrResult(
            ok=False,
            language=lang,
            error="Local OCR unavailable: `tesseract` CLI is not installed",
        )
    if not image_path.is_file():
        return OcrResult(
            ok=False,
            language=lang,
            error=f"OCR image file does not exist: {image_path}",
        )

    clean_env = scrubbed_subprocess_env()
    run_fn = runner if runner is not None else subprocess.run
    try:
        proc = run_fn(
            [resolved_bin, str(image_path), "stdout", "-l", lang],
            capture_output=True,
            text=True,
            timeout=15.0,
            check=False,
            env=clean_env,
        )
    except Exception as exc:
        return OcrResult(ok=False, language=lang, error=f"`tesseract` execution failed: {exc}")

    if proc.returncode != 0:
        err = (proc.stderr or proc.stdout or f"tesseract exited {proc.returncode}").strip()
        return OcrResult(ok=False, language=lang, error=err)

    raw_text = (proc.stdout or "").strip()
    masked_text = redact_secrets(raw_text, extra_secrets=extra_secrets)
    return OcrResult(
        ok=True,
        text=masked_text,
        raw_char_count=len(raw_text),
        redacted=masked_text != raw_text,
        backend="tesseract",
        language=lang,
    )


def ocr_screen_capture(
    *,
    mode: CaptureMode = "region",
    geometry: str = "",
    window_target: str = "",
    lang: str = "eng",
    retain_screenshots: bool = False,
    data_dir: Path | None = None,
    extra_secrets: Iterable[str] = (),
    portal_hook: PortalCaptureHook | None = None,
    env: Mapping[str, str] | None = None,
    which_fn: Callable[[str], str | None] | None = None,
    runner: SubprocessRunner | None = None,
) -> OcrResult:
    """Capture screen/window/region ephemerally, extract local OCR text, and mask secrets."""
    finder = which_fn if which_fn is not None else shutil.which
    tesseract_bin = finder("tesseract")

    def _run_ocr(img_path: Path) -> OcrResult:
        return extract_text_from_image(
            img_path,
            lang=lang,
            extra_secrets=extra_secrets,
            tesseract_bin=tesseract_bin,
            runner=runner,
        )

    cap_res, ocr_out = capture_screen(
        mode=mode,
        geometry=geometry,
        window_target=window_target,
        retain_screenshots=retain_screenshots,
        data_dir=data_dir,
        portal_hook=portal_hook,
        env=env,
        which_fn=finder,
        runner=runner,
        consumer=_run_ocr,
    )
    if not cap_res.ok:
        return OcrResult(
            ok=False,
            language=lang,
            capture_backend=cap_res.backend,
            geometry=cap_res.geometry,
            retained=cap_res.retained,
            cleanup_performed=cap_res.cleanup_performed,
            error=cap_res.error,
        )

    assert isinstance(ocr_out, OcrResult)
    ocr_out.capture_backend = cap_res.backend
    ocr_out.geometry = cap_res.geometry
    ocr_out.retained = cap_res.retained
    ocr_out.cleanup_performed = cap_res.cleanup_performed
    return ocr_out
