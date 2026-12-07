"""Pluggable local-first STT backends with on-demand load & idle model unload."""

from __future__ import annotations

import importlib.util
import os
import shutil
import subprocess
import tempfile
import time
from collections.abc import Callable
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any

from sidr_ai.security.broker import default_data_dir
from sidr_ai.security.redaction import redact_secrets, scrubbed_subprocess_env

from .input import write_pcm_to_wav

DEFAULT_PARAKEET_REPO = "istupakov/onnx-asr"
DEFAULT_PARAKEET_FILES: tuple[str, ...] = (
    "nemo-parakeet-tdt-0.6b-v3/encoder-model.int8.onnx",
    "nemo-parakeet-tdt-0.6b-v3/decoder_joint-model.int8.onnx",
    "nemo-parakeet-tdt-0.6b-v3/vocab.txt",
)


def default_parakeet_model_dir(data_dir: Path | None = None) -> Path:
    base = (data_dir or default_data_dir()).expanduser()
    return base / "models" / "parakeet-tdt"

SubprocessRunner = Callable[..., subprocess.CompletedProcess[str]]
PartialCallback = Callable[[str], None]
CloudSttHook = Callable[[bytes, str], str]
LocalSttHook = Callable[[bytes, str, PartialCallback | None], str]


@dataclass(slots=True)
class SttCapabilities:
    """Discovered local speech-to-text runtimes on the host."""

    whisper_cpp_bin: str | None = None
    faster_whisper_available: bool = False
    vosk_available: bool = False
    parakeet_available: bool = False
    parakeet_model_dir: str = ""

    @property
    def local_backends(self) -> list[str]:
        out: list[str] = []
        if self.parakeet_available:
            out.append("parakeet")
        if self.whisper_cpp_bin:
            out.append("whisper.cpp")
        if self.faster_whisper_available:
            out.append("faster-whisper")
        if self.vosk_available:
            out.append("vosk")
        return out

    def to_dict(self) -> dict[str, Any]:
        data = asdict(self)
        data["local_backends"] = self.local_backends
        return data


@dataclass(slots=True)
class SttTranscript:
    """Structured speech-to-text transcription outcome."""

    ok: bool
    text: str = ""
    is_final: bool = True
    partial_texts: list[str] = field(default_factory=list)
    backend: str = ""
    is_local: bool = True
    blocked: bool = False
    reason: str = ""
    error: str = ""

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def _has_parakeet_files(model_dir: Path) -> bool:
    if not model_dir.is_dir():
        return False
    has_vocab = (model_dir / "vocab.txt").is_file()
    has_onnx = any(model_dir.glob("*.onnx"))
    return bool(has_vocab and has_onnx)


def detect_stt_backends(
    *,
    which_fn: Callable[[str], str | None] | None = None,
    has_module_fn: Callable[[str], bool] | None = None,
    parakeet_dir: Path | None = None,
) -> SttCapabilities:
    """Detect local `parakeet`, `whisper.cpp`, `faster-whisper`, and `vosk` availability."""
    finder = which_fn if which_fn is not None else shutil.which
    mod_check = (
        has_module_fn
        if has_module_fn is not None
        else (lambda name: importlib.util.find_spec(name) is not None)
    )
    whisper_bin = finder("whisper-cli") or finder("whisper-cpp") or finder("main")
    fw_cli = finder("faster-whisper") is not None
    p_dir = (parakeet_dir or default_parakeet_model_dir()).expanduser()
    p_ok = bool(_has_parakeet_files(p_dir) and mod_check("onnxruntime"))
    return SttCapabilities(
        whisper_cpp_bin=whisper_bin,
        faster_whisper_available=fw_cli or mod_check("faster_whisper"),
        vosk_available=mod_check("vosk"),
        parakeet_available=p_ok,
        parakeet_model_dir=str(p_dir) if p_ok else "",
    )


def download_parakeet_model(
    *,
    target_dir: Path | None = None,
    fetch_fn: Callable[[str, Path], None] | None = None,
) -> dict[str, Any]:
    """Download ONNX Parakeet TDT int8 artifacts lazily into `<data_dir>/models/parakeet-tdt`."""
    dest = (target_dir or default_parakeet_model_dir()).expanduser()
    dest.mkdir(parents=True, exist_ok=True)
    if _has_parakeet_files(dest):
        return {"ok": True, "already_present": True, "model_dir": str(dest)}

    import urllib.request

    downloaded: list[str] = []
    for rel in DEFAULT_PARAKEET_FILES:
        out_name = Path(rel).name
        out_path = dest / out_name
        url = f"https://huggingface.co/{DEFAULT_PARAKEET_REPO}/resolve/main/{rel}"
        if fetch_fn is not None:
            fetch_fn(url, out_path)
        else:
            req = urllib.request.Request(url, headers={"User-Agent": "sidr-ai/2.0"})
            with urllib.request.urlopen(req, timeout=120.0) as resp:
                out_path.write_bytes(resp.read())
        downloaded.append(out_name)
    return {"ok": True, "model_dir": str(dest), "files": downloaded}


class ParakeetOnnxRecognizer:
    """Lazy ONNXRuntime CTC/TDT greedy decoder for 16kHz mono PCM audio."""

    def __init__(self, model_dir: Path, *, ort_module: Any = None) -> None:
        self.model_dir = model_dir.expanduser()
        self._ort = ort_module
        self._session: Any = None
        self._vocab: list[str] = []

    def load(self) -> None:
        if self._session is not None:
            return
        vocab_p = self.model_dir / "vocab.txt"
        if not vocab_p.is_file():
            raise FileNotFoundError(f"Parakeet vocab.txt missing in {self.model_dir}")
        self._vocab = [
            line.strip() for line in vocab_p.read_text(encoding="utf-8").splitlines()
        ]
        onnx_files = sorted(self.model_dir.glob("*.onnx"))
        if not onnx_files:
            raise FileNotFoundError(f"No .onnx model files found in {self.model_dir}")
        if self._ort is None:
            import onnxruntime as _ort  # type: ignore[import-not-found]

            self._ort = _ort
        self._session = self._ort.InferenceSession(
            str(onnx_files[0]),
            providers=["CPUExecutionProvider"],
        )

    @staticmethod
    def pcm_to_float(pcm_s16: bytes) -> list[float]:
        import array

        usable = len(pcm_s16) - (len(pcm_s16) % 2)
        arr = array.array("h")
        arr.frombytes(pcm_s16[:usable])
        return [float(s) / 32768.0 for s in arr]

    def decode_ids(self, token_ids: list[int], *, blank_id: int = 0) -> str:
        pieces: list[str] = []
        prev: int | None = None
        for tid in token_ids:
            if tid == prev:
                continue
            prev = tid
            if tid == blank_id or tid < 0 or tid >= len(self._vocab):
                continue
            tok = self._vocab[tid]
            pieces.append(tok.replace("\u2581", " "))
        return "".join(pieces).strip()

    def transcribe_pcm(self, pcm_s16: bytes, *, sample_rate: int = 16000) -> str:
        self.load()
        assert self._session is not None
        samples = self.pcm_to_float(pcm_s16)
        if not samples:
            return ""
        inputs = {self._session.get_inputs()[0].name: [samples]}
        out = self._session.run(None, inputs)
        if not out:
            return ""
        first = out[0]
        if isinstance(first, str):
            return first.strip()
        # Support either 1D token ID list or logits matrix
        seq = (
            first[0]
            if isinstance(first, (list, tuple)) and first and isinstance(first[0], (list, tuple))
            else first
        )
        ids: list[int] = []
        for item in seq:
            if isinstance(item, (list, tuple)):
                best_i = max(range(len(item)), key=lambda k: float(item[k]))
                ids.append(best_i)
            else:
                ids.append(int(item))
        del sample_rate
        return self.decode_ids(ids)


class SttManager:
    """On-demand local-first STT coordinator that releases model state when idle."""

    def __init__(
        self,
        *,
        preferred_backend: str = "auto",
        local_only: bool = True,
        allow_cloud_voice: bool = False,
        idle_unload_s: float = 30.0,
        whisper_model_path: Path | None = None,
        clock: Callable[[], float] | None = None,
        which_fn: Callable[[str], str | None] | None = None,
        has_module_fn: Callable[[str], bool] | None = None,
        runner: SubprocessRunner | None = None,
        local_hook: LocalSttHook | None = None,
        cloud_hook: CloudSttHook | None = None,
    ) -> None:
        self.preferred_backend = preferred_backend
        self.local_only = local_only
        self.allow_cloud_voice = allow_cloud_voice
        self.idle_unload_s = idle_unload_s
        self.whisper_model_path = whisper_model_path
        self.clock = clock or time.monotonic
        self._which = which_fn if which_fn is not None else shutil.which
        self._has_module = has_module_fn
        self._runner = runner if runner is not None else subprocess.run
        self._local_hook = local_hook
        self._cloud_hook = cloud_hook
        self._loaded_backend: str | None = None
        self._loaded_model: Any = None
        self._last_used_at: float | None = None

    @property
    def is_model_loaded(self) -> bool:
        return self._loaded_backend is not None

    def capabilities(self) -> SttCapabilities:
        return detect_stt_backends(which_fn=self._which, has_module_fn=self._has_module)

    def resolve_backend(self) -> tuple[bool, str, bool, str]:
        """Return `(allowed, backend_name, is_local, error_reason)`."""
        pref = self.preferred_backend.strip().lower() or "auto"
        caps = self.capabilities()

        if pref == "cloud":
            if self.local_only:
                return (False, "cloud", False, "blocked_by_local_only")
            if not self.allow_cloud_voice:
                return (False, "cloud", False, "blocked_cloud_voice_disabled")
            if self._cloud_hook is None:
                return (False, "cloud", False, "cloud_stt_not_configured")
            return (True, "cloud", False, "")

        if pref != "auto":
            if pref == "parakeet" and not (caps.parakeet_available or self._local_hook):
                return (False, pref, True, "parakeet_unavailable")
            if pref == "whisper.cpp" and not (caps.whisper_cpp_bin or self._local_hook):
                return (False, pref, True, "whisper_cpp_unavailable")
            if pref == "faster-whisper" and not (
                caps.faster_whisper_available or self._local_hook
            ):
                return (False, pref, True, "faster_whisper_unavailable")
            if pref == "vosk" and not (caps.vosk_available or self._local_hook):
                return (False, pref, True, "vosk_unavailable")
            return (True, pref, True, "")

        if caps.local_backends:
            return (True, caps.local_backends[0], True, "")
        if self._local_hook is not None:
            return (True, "local-hook", True, "")
        if not self.local_only and self.allow_cloud_voice and self._cloud_hook is not None:
            return (True, "cloud", False, "")
        return (
            False,
            "",
            True,
            "No local STT backend installed (install whisper.cpp, faster-whisper, or vosk)",
        )

    def unload(self) -> bool:
        """Immediately release loaded STT model state to preserve idle RAM."""
        was_loaded = self._loaded_backend is not None
        self._loaded_backend = None
        self._loaded_model = None
        self._last_used_at = None
        return was_loaded

    def release_if_idle(self, now: float | None = None) -> bool:
        """Unload model state if `idle_unload_s` has elapsed since last transcription."""
        if self._loaded_backend is None or self._last_used_at is None:
            return False
        cur = now if now is not None else self.clock()
        if (cur - self._last_used_at) >= self.idle_unload_s:
            return self.unload()
        return False

    def transcribe(
        self,
        pcm_s16: bytes,
        *,
        language: str = "en",
        sample_rate: int = 16000,
        on_partial: PartialCallback | None = None,
    ) -> SttTranscript:
        """Transcribe 16kHz mono PCM bytes locally or via gated hosted STT."""
        allowed, backend, is_local, err_reason = self.resolve_backend()
        if not allowed:
            blocked = err_reason in ("blocked_by_local_only", "blocked_cloud_voice_disabled")
            return SttTranscript(
                ok=False,
                backend=backend,
                is_local=is_local,
                blocked=blocked,
                reason=err_reason,
                error=f"STT unavailable ({err_reason})",
            )

        if not pcm_s16:
            return SttTranscript(
                ok=False,
                backend=backend,
                is_local=is_local,
                reason="empty_audio",
                error="No audio frames captured to transcribe.",
            )

        partials: list[str] = []

        def _capture_partial(chunk: str) -> None:
            partials.append(chunk)
            if on_partial is not None:
                on_partial(chunk)

        self._loaded_backend = backend
        self._last_used_at = self.clock()

        if not is_local and self._cloud_hook is not None:
            try:
                text = redact_secrets(self._cloud_hook(pcm_s16, language).strip())
            except Exception as exc:
                return SttTranscript(
                    ok=False,
                    backend=backend,
                    is_local=False,
                    reason="cloud_stt_error",
                    error=str(exc),
                )
            return SttTranscript(
                ok=bool(text),
                text=text,
                partial_texts=partials,
                backend=backend,
                is_local=False,
                error="" if text else "Empty transcript returned",
            )

        if self._local_hook is not None:
            try:
                text = self._local_hook(pcm_s16, language, _capture_partial).strip()
            except Exception as exc:
                return SttTranscript(
                    ok=False,
                    backend=backend,
                    is_local=True,
                    reason="local_stt_error",
                    error=str(exc),
                )
            return SttTranscript(
                ok=bool(text),
                text=text,
                partial_texts=partials,
                backend=backend,
                is_local=True,
                error="" if text else "Empty transcript returned",
            )

        if backend == "parakeet":
            caps = self.capabilities()
            m_dir = (
                Path(caps.parakeet_model_dir)
                if caps.parakeet_model_dir
                else default_parakeet_model_dir()
            )
            if not _has_parakeet_files(m_dir):
                return SttTranscript(
                    ok=False,
                    backend="parakeet",
                    is_local=True,
                    reason="missing_parakeet_model",
                    error="Parakeet ONNX model files missing (run `sidr voice download-model`).",
                )
            try:
                rec = (
                    self._loaded_model
                    if isinstance(self._loaded_model, ParakeetOnnxRecognizer)
                    else ParakeetOnnxRecognizer(m_dir)
                )
                self._loaded_model = rec
                out_txt = rec.transcribe_pcm(pcm_s16, sample_rate=sample_rate)
            except Exception as exc:
                return SttTranscript(
                    ok=False,
                    backend="parakeet",
                    is_local=True,
                    reason="parakeet_failed",
                    error=str(exc),
                )
            return SttTranscript(
                ok=bool(out_txt),
                text=redact_secrets(out_txt),
                backend="parakeet",
                is_local=True,
                error="" if out_txt else "No speech recognized",
            )

        if backend == "whisper.cpp":
            caps = self.capabilities()
            bin_path = caps.whisper_cpp_bin
            model_p = self.whisper_model_path
            if not bin_path:
                return SttTranscript(
                    ok=False,
                    backend=backend,
                    is_local=True,
                    reason="whisper_cpp_unavailable",
                    error="whisper.cpp CLI binary not found",
                )
            if model_p is None or not model_p.is_file():
                return SttTranscript(
                    ok=False,
                    backend=backend,
                    is_local=True,
                    reason="missing_whisper_model",
                    error="No local whisper.cpp GGML model configured/present",
                )
            fd, raw_wav = tempfile.mkstemp(prefix="sidr-stt-", suffix=".wav")
            os.close(fd)
            wav_path = Path(raw_wav)
            try:
                write_pcm_to_wav(pcm_s16, wav_path, sample_rate=sample_rate)
                proc = self._runner(
                    [bin_path, "-m", str(model_p), "-f", str(wav_path), "-l", language, "-nt"],
                    capture_output=True,
                    text=True,
                    timeout=20.0,
                    check=False,
                    env=scrubbed_subprocess_env(),
                )
            finally:
                wav_path.unlink(missing_ok=True)
            if proc.returncode != 0:
                return SttTranscript(
                    ok=False,
                    backend=backend,
                    is_local=True,
                    reason="whisper_cpp_failed",
                    error=(proc.stderr or proc.stdout or f"exit {proc.returncode}").strip(),
                )
            out_txt = (proc.stdout or "").strip()
            return SttTranscript(
                ok=bool(out_txt),
                text=out_txt,
                backend=backend,
                is_local=True,
                error="" if out_txt else "No speech recognized",
            )

        return SttTranscript(
            ok=False,
            backend=backend,
            is_local=True,
            reason="backend_model_not_bound",
            error=f"STT backend '{backend}' detected without a runtime hook/model loaded.",
        )
