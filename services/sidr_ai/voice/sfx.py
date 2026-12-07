"""Clean-room stdlib PCM WAV sound effects synthesizer for Sidr voice/companion cues."""

from __future__ import annotations

import contextlib
import io
import math
import shutil
import struct
import subprocess
import threading
import wave
from collections.abc import Callable
from pathlib import Path

from ..security.broker import default_data_dir
from ..security.redaction import scrubbed_subprocess_env

SFX_CUES: tuple[str, ...] = (
    "wake",
    "listen_start",
    "listen_end",
    "tool_tick",
    "done",
    "error",
    "nudge",
    "alert",
)

# (freq_hz, duration_s, amplitude) tuples for each calm sinusoidal chime
_CUE_TONES: dict[str, tuple[tuple[float, float, float], ...]] = {
    "wake": ((523.25, 0.08, 0.16), (659.25, 0.11, 0.18)),
    "listen_start": ((440.0, 0.07, 0.14), (587.33, 0.09, 0.16)),
    "listen_end": ((587.33, 0.06, 0.14), (440.0, 0.09, 0.12)),
    "tool_tick": ((740.0, 0.035, 0.08),),
    "done": ((523.25, 0.06, 0.12), (659.25, 0.07, 0.14), (783.99, 0.11, 0.16)),
    "error": ((330.0, 0.11, 0.16), (261.63, 0.14, 0.15)),
    "nudge": ((493.88, 0.08, 0.13), (587.33, 0.08, 0.13)),
    "alert": ((622.25, 0.09, 0.16), (622.25, 0.09, 0.14)),
}


def generate_sfx_wav(cue: str, *, sample_rate: int = 22050) -> bytes:
    """Synthesize a clean 16-bit mono PCM WAV chime for `cue` using stdlib math & wave."""
    norm = (cue or "wake").strip().lower()
    notes = _CUE_TONES.get(norm, _CUE_TONES["wake"])
    frames: list[int] = []
    for freq, dur_s, amp in notes:
        n_samples = max(64, int(sample_rate * dur_s))
        fade_len = max(16, int(n_samples * 0.22))
        for i in range(n_samples):
            env = 1.0
            if i < fade_len:
                env = i / float(fade_len)
            elif i > (n_samples - fade_len):
                env = (n_samples - i) / float(fade_len)
            val = math.sin(2.0 * math.pi * freq * (i / float(sample_rate))) * env * amp
            frames.append(max(-32767, min(32767, int(val * 32767.0))))

    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(struct.pack(f"<{len(frames)}h", *frames))
    return buf.getvalue()


def ensure_sfx_wav(cue: str, *, data_dir: Path | None = None) -> Path:
    """Materialize and cache a generated WAV cue under `<data_dir>/sfx/`."""
    norm = (cue or "wake").strip().lower()
    if norm not in SFX_CUES:
        norm = "wake"
    sfx_dir = ((data_dir or default_data_dir()).expanduser()) / "sfx"
    sfx_dir.mkdir(parents=True, exist_ok=True)
    path = sfx_dir / f"{norm}.wav"
    if not path.is_file() or path.stat().st_size < 44:
        path.write_bytes(generate_sfx_wav(norm))
    return path


def play_sfx(
    cue: str,
    *,
    enabled: bool = True,
    data_dir: Path | None = None,
    async_play: bool = True,
    audio_hook: Callable[[bytes], None] | None = None,
    which_fn: Callable[[str], str | None] | None = None,
) -> bool:
    """Play `cue` cleanly via `audio_hook`, `pw-play`, or `paplay` when `enabled=True`."""
    if not enabled:
        return False
    if audio_hook is not None:
        audio_hook(generate_sfx_wav(cue))
        return True

    finder = which_fn if which_fn is not None else shutil.which
    player = finder("pw-play") or finder("paplay")
    if not player:
        return False

    wav_path = ensure_sfx_wav(cue, data_dir=data_dir)

    def _run() -> None:
        with contextlib.suppress(Exception):
            subprocess.run(
                [player, str(wav_path)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=3.0,
                check=False,
                env=scrubbed_subprocess_env(),
            )

    if async_play:
        threading.Thread(target=_run, daemon=True, name="sidr-sfx").start()
    else:
        _run()
    return True
