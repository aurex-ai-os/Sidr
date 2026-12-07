"""Local-first TTS playback with chunking and <100ms barge-in interruption."""

from __future__ import annotations

import contextlib
import os
import re
import shutil
import subprocess
import tempfile
import threading
import time
from collections.abc import Callable
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any

from sidr_ai.security.redaction import scrubbed_subprocess_env

CloudTtsHook = Callable[[str, str, float], bytes]
AudioPlayHook = Callable[[bytes], None]

_SENTENCE_SPLIT_RE = re.compile(r"(?<=[.!?])\s+")


@dataclass(slots=True)
class TtsCapabilities:
    """Available local TTS synthesizers and Wayland/PipeWire audio players."""

    piper_bin: str | None = None
    espeak_ng_bin: str | None = None
    spd_say_bin: str | None = None
    pw_play_bin: str | None = None
    paplay_bin: str | None = None

    @property
    def local_backends(self) -> list[str]:
        out: list[str] = []
        if self.piper_bin:
            out.append("piper")
        if self.espeak_ng_bin:
            out.append("espeak-ng")
        if self.spd_say_bin:
            out.append("spd-say")
        return out

    def to_dict(self) -> dict[str, Any]:
        data = asdict(self)
        data["local_backends"] = self.local_backends
        return data


@dataclass(slots=True)
class TtsResult:
    """Structured outcome of speaking text via TTS."""

    ok: bool
    backend: str = ""
    text: str = ""
    chunks_spoken: int = 0
    interrupted: bool = False
    blocked: bool = False
    reason: str = ""
    is_local: bool = True
    duration_ms: int = 0
    error: str = ""

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def detect_tts_backends(
    *, which_fn: Callable[[str], str | None] | None = None
) -> TtsCapabilities:
    """Detect local TTS tools (`piper`, `espeak-ng`, `spd-say`, `pw-play`, `paplay`)."""
    finder = which_fn if which_fn is not None else shutil.which
    return TtsCapabilities(
        piper_bin=finder("piper"),
        espeak_ng_bin=finder("espeak-ng") or finder("espeak"),
        spd_say_bin=finder("spd-say"),
        pw_play_bin=finder("pw-play"),
        paplay_bin=finder("paplay"),
    )


_CODE_BLOCK_RE = re.compile(r"```.*?```", re.S)
_MD_LINK_RE = re.compile(r"\[([^\]]+)\]\(([^)]+)\)")
_URL_RE = re.compile(r"https?://\S+")


def format_speech_text(text: str) -> str:
    """Clean Markdown fences, URLs, and symbols into natural spoken prose."""
    cleaned = _CODE_BLOCK_RE.sub(" (code snippet omitted) ", text or "")
    cleaned = _MD_LINK_RE.sub(r"\1", cleaned)
    cleaned = _URL_RE.sub("", cleaned)
    cleaned = cleaned.replace("`", "").replace("*", "").replace("#", "")
    return " ".join(cleaned.split())


def split_speech_chunks(text: str, *, max_chars: int = 180) -> list[str]:
    """Split text into sentence-sized chunks so barge-in can interrupt cleanly."""
    cleaned = " ".join(text.split())
    if not cleaned:
        return []
    parts = _SENTENCE_SPLIT_RE.split(cleaned)
    chunks: list[str] = []
    for part in parts:
        p = part.strip()
        if not p:
            continue
        while len(p) > max_chars:
            cut = p.rfind(" ", 0, max_chars)
            idx = cut if cut > 40 else max_chars
            chunks.append(p[:idx].strip())
            p = p[idx:].strip()
        if p:
            chunks.append(p)
    return chunks


class TtsManager:
    """Pluggable TTS orchestrator supporting immediate (<100ms) cancellation/barge-in."""

    def __init__(
        self,
        *,
        preferred_backend: str = "auto",
        voice: str = "",
        speed: float = 1.0,
        output_device: str = "default",
        local_only: bool = True,
        allow_cloud_voice: bool = False,
        which_fn: Callable[[str], str | None] | None = None,
        popen_fn: Callable[..., subprocess.Popen[bytes]] | None = None,
        cloud_hook: CloudTtsHook | None = None,
        play_hook: AudioPlayHook | None = None,
    ) -> None:
        self.preferred_backend = preferred_backend
        self.voice = voice.strip()
        self.speed = max(0.5, min(2.5, float(speed)))
        self.output_device = output_device.strip() or "default"
        self.local_only = local_only
        self.allow_cloud_voice = allow_cloud_voice
        self._which = which_fn if which_fn is not None else shutil.which
        self._popen = popen_fn if popen_fn is not None else subprocess.Popen
        self._cloud_hook = cloud_hook
        self._play_hook = play_hook
        self._lock = threading.Lock()
        self._active_procs: list[subprocess.Popen[bytes]] = []
        self._interrupted = threading.Event()
        self._interrupt_reason = ""

    def capabilities(self) -> TtsCapabilities:
        return detect_tts_backends(which_fn=self._which)

    def resolve_backend(self) -> tuple[bool, str, bool, str]:
        pref = self.preferred_backend.strip().lower() or "auto"
        caps = self.capabilities()

        if pref == "cloud":
            if self.local_only:
                return (False, "cloud", False, "blocked_by_local_only")
            if not self.allow_cloud_voice:
                return (False, "cloud", False, "blocked_cloud_voice_disabled")
            if self._cloud_hook is None:
                return (False, "cloud", False, "cloud_tts_not_configured")
            return (True, "cloud", False, "")

        if pref != "auto":
            if pref == "piper" and not caps.piper_bin:
                return (False, pref, True, "piper_unavailable")
            if pref == "espeak-ng" and not caps.espeak_ng_bin:
                return (False, pref, True, "espeak_ng_unavailable")
            if pref == "spd-say" and not caps.spd_say_bin:
                return (False, pref, True, "spd_say_unavailable")
            return (True, pref, True, "")

        if caps.local_backends:
            return (True, caps.local_backends[0], True, "")
        if not self.local_only and self.allow_cloud_voice and self._cloud_hook is not None:
            return (True, "cloud", False, "")
        return (False, "", True, "No local TTS backend installed (piper, espeak-ng, or spd-say)")

    def interrupt(self, reason: str = "barge_in") -> bool:
        """Immediately stop active playback/synthesis subprocesses (<100ms)."""
        self._interrupt_reason = reason
        self._interrupted.set()
        with self._lock:
            procs = list(self._active_procs)
            self._active_procs.clear()
        terminated_any = False
        for proc in procs:
            try:
                if proc.poll() is None:
                    proc.terminate()
                    terminated_any = True
            except Exception:
                pass
        for proc in procs:
            try:
                if proc.poll() is None:
                    proc.wait(timeout=0.04)
            except Exception:
                with contextlib.suppress(Exception):
                    proc.kill()
        return terminated_any or True

    def _run_interruptible_cmd(
        self,
        cmd: list[str],
        *,
        emergency_check: Callable[[], bool] | None = None,
        input_bytes: bytes | None = None,
    ) -> tuple[int, str]:
        clean_env = scrubbed_subprocess_env()
        proc = self._popen(
            cmd,
            stdin=subprocess.PIPE if input_bytes is not None else None,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            env=clean_env,
        )
        if input_bytes is not None and getattr(proc, "stdin", None) is not None:
            try:
                proc.stdin.write(input_bytes)  # type: ignore[union-attr]
                proc.stdin.close()  # type: ignore[union-attr]
            except Exception:
                pass
        with self._lock:
            self._active_procs.append(proc)
        try:
            while True:
                if self._interrupted.is_set() or (
                    emergency_check is not None and emergency_check()
                ):
                    if not self._interrupted.is_set():
                        self.interrupt("emergency_stop")
                    else:
                        self.interrupt(self._interrupt_reason or "barge_in")
                    return (-15, "interrupted")
                rc = proc.poll()
                if rc is not None:
                    err_txt = ""
                    if proc.stderr is not None:
                        try:
                            err_txt = proc.stderr.read().decode("utf-8", errors="replace").strip()
                        except Exception:
                            err_txt = ""
                    return (int(rc), err_txt)
                time.sleep(0.01)
        finally:
            with self._lock:
                if proc in self._active_procs:
                    self._active_procs.remove(proc)

    def speak(
        self,
        text: str,
        *,
        emergency_check: Callable[[], bool] | None = None,
        on_chunk_start: Callable[[int, str], None] | None = None,
    ) -> TtsResult:
        """Speak text cleanly in bounded chunks, aborting immediately on barge-in or stop."""
        self._interrupted.clear()
        self._interrupt_reason = ""
        start_t = time.monotonic()

        if emergency_check is not None and emergency_check():
            return TtsResult(
                ok=False,
                interrupted=True,
                reason="emergency_stop",
                error="Speech blocked by active EmergencyStopLatch.",
            )

        allowed, backend, is_local, err_reason = self.resolve_backend()
        if not allowed:
            blocked = err_reason in ("blocked_by_local_only", "blocked_cloud_voice_disabled")
            return TtsResult(
                ok=False,
                backend=backend,
                text=text,
                blocked=blocked,
                reason=err_reason,
                is_local=is_local,
                error=f"TTS unavailable ({err_reason})",
            )

        chunks = split_speech_chunks(text)
        if not chunks:
            return TtsResult(ok=True, backend=backend, text="", chunks_spoken=0, is_local=is_local)

        caps = self.capabilities()
        spoken = 0
        for idx, chunk in enumerate(chunks):
            if self._interrupted.is_set() or (emergency_check is not None and emergency_check()):
                reason = self._interrupt_reason or "emergency_stop"
                return TtsResult(
                    ok=False,
                    backend=backend,
                    text=text,
                    chunks_spoken=spoken,
                    interrupted=True,
                    reason=reason,
                    is_local=is_local,
                    duration_ms=int((time.monotonic() - start_t) * 1000),
                )
            if on_chunk_start is not None:
                on_chunk_start(idx, chunk)

            if not is_local and self._cloud_hook is not None:
                audio_bytes = self._cloud_hook(chunk, self.voice, self.speed)
                if self._play_hook is not None:
                    self._play_hook(audio_bytes)
                spoken += 1
                continue

            if self._play_hook is not None and backend not in ("espeak-ng", "piper", "spd-say"):
                self._play_hook(chunk.encode("utf-8"))
                spoken += 1
                continue

            if backend == "piper" and caps.piper_bin:
                player = caps.pw_play_bin or caps.paplay_bin
                if player:
                    fd, raw_wav = tempfile.mkstemp(prefix="sidr-tts-", suffix=".wav")
                    os.close(fd)
                    wav_path = Path(raw_wav)
                    try:
                        syn_cmd = [caps.piper_bin, "--output_file", str(wav_path)]
                        if self.voice:
                            syn_cmd.extend(["--model", self.voice])
                        syn_proc = subprocess.run(
                            syn_cmd,
                            input=chunk.encode("utf-8"),
                            capture_output=True,
                            timeout=10.0,
                            check=False,
                            env=scrubbed_subprocess_env(),
                        )
                        if syn_proc.returncode != 0:
                            err_msg = syn_proc.stderr.decode("utf-8", errors="replace").strip()
                            return TtsResult(
                                ok=False,
                                backend=backend,
                                text=text,
                                chunks_spoken=spoken,
                                reason="piper_synth_error",
                                is_local=is_local,
                                duration_ms=int((time.monotonic() - start_t) * 1000),
                                error=err_msg or f"piper exited {syn_proc.returncode}",
                            )
                        rc, err_msg = self._run_interruptible_cmd(
                            [player, str(wav_path)], emergency_check=emergency_check
                        )
                    finally:
                        wav_path.unlink(missing_ok=True)
                else:
                    cmd = [caps.piper_bin, "--output_file", "-"]
                    if self.voice:
                        cmd.extend(["--model", self.voice])
                    rc, err_msg = self._run_interruptible_cmd(
                        cmd,
                        emergency_check=emergency_check,
                        input_bytes=(chunk + "\n").encode("utf-8"),
                    )
            else:
                if backend == "espeak-ng" and caps.espeak_ng_bin:
                    wpm = max(80, min(420, int(round(170 * self.speed))))
                    cmd = [caps.espeak_ng_bin, "-s", str(wpm)]
                    if self.voice:
                        cmd.extend(["-v", self.voice])
                    cmd.append(chunk)
                elif backend == "spd-say" and caps.spd_say_bin:
                    cmd = [caps.spd_say_bin, "--wait", chunk]
                else:
                    return TtsResult(
                        ok=False,
                        backend=backend,
                        text=text,
                        chunks_spoken=spoken,
                        reason="backend_unavailable",
                        is_local=is_local,
                        error=f"TTS backend '{backend}' binary unavailable",
                    )
                rc, err_msg = self._run_interruptible_cmd(cmd, emergency_check=emergency_check)
            if self._interrupted.is_set() or rc == -15:
                return TtsResult(
                    ok=False,
                    backend=backend,
                    text=text,
                    chunks_spoken=spoken,
                    interrupted=True,
                    reason=self._interrupt_reason or "barge_in",
                    is_local=is_local,
                    duration_ms=int((time.monotonic() - start_t) * 1000),
                )
            if rc != 0:
                return TtsResult(
                    ok=False,
                    backend=backend,
                    text=text,
                    chunks_spoken=spoken,
                    reason="tts_exec_error",
                    is_local=is_local,
                    duration_ms=int((time.monotonic() - start_t) * 1000),
                    error=err_msg or f"{backend} exited {rc}",
                )
            spoken += 1

        return TtsResult(
            ok=True,
            backend=backend,
            text=text,
            chunks_spoken=spoken,
            interrupted=False,
            is_local=is_local,
            duration_ms=int((time.monotonic() - start_t) * 1000),
        )

    def speak_streaming(
        self,
        text_chunks: Any,
        *,
        emergency_check: Callable[[], bool] | None = None,
    ) -> TtsResult:
        """Speak incremental text fragments sentence-by-sentence cleanly with barge-in."""
        buf = ""
        spoken_total = 0
        last_backend = ""
        t0 = time.monotonic()
        for raw in text_chunks:
            if self._interrupted.is_set() or (emergency_check and emergency_check()):
                return TtsResult(
                    ok=False,
                    backend=last_backend,
                    chunks_spoken=spoken_total,
                    interrupted=True,
                    reason="barge_in",
                    duration_ms=int((time.monotonic() - t0) * 1000),
                )
            buf += str(raw or "")
            parts = _SENTENCE_SPLIT_RE.split(buf)
            if len(parts) > 1:
                for sent in parts[:-1]:
                    clean_s = format_speech_text(sent)
                    if not clean_s:
                        continue
                    res = self.speak(clean_s, emergency_check=emergency_check)
                    last_backend = res.backend or last_backend
                    spoken_total += res.chunks_spoken
                    if not res.ok:
                        return TtsResult(
                            ok=False,
                            backend=last_backend,
                            chunks_spoken=spoken_total,
                            interrupted=res.interrupted,
                            reason=res.reason,
                            error=res.error,
                            duration_ms=int((time.monotonic() - t0) * 1000),
                        )
                buf = parts[-1]
        tail = format_speech_text(buf)
        if tail:
            res = self.speak(tail, emergency_check=emergency_check)
            last_backend = res.backend or last_backend
            spoken_total += res.chunks_spoken
            if not res.ok:
                return TtsResult(
                    ok=False,
                    backend=last_backend,
                    chunks_spoken=spoken_total,
                    interrupted=res.interrupted,
                    reason=res.reason,
                    error=res.error,
                    duration_ms=int((time.monotonic() - t0) * 1000),
                )
        return TtsResult(
            ok=True,
            backend=last_backend,
            chunks_spoken=spoken_total,
            interrupted=False,
            is_local=True,
            duration_ms=int((time.monotonic() - t0) * 1000),
        )
