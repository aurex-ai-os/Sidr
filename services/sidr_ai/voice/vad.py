"""Lightweight CPU-only Voice Activity Detection & TTS barge-in detector."""

from __future__ import annotations

import array
import math
from collections.abc import Callable
from dataclasses import asdict, dataclass
from typing import Any, Literal

VadEventKind = Literal["silence", "speech_start", "speech_continue", "speech_end"]
ExternalVadHook = Callable[[bytes, int], bool]


@dataclass(slots=True)
class VadConfig:
    """Parameters governing speech onset, utterance silence timeout, and barge-in."""

    sample_rate: int = 16000
    frame_ms: int = 30
    energy_threshold: float = 0.015
    min_speech_frames: int = 2
    silence_timeout_ms: int = 750
    barge_in_frames: int = 2
    adaptive_noise: bool = True
    adaptive_margin: float = 2.4

    @property
    def silence_timeout_frames(self) -> int:
        return max(1, int(round(self.silence_timeout_ms / max(1, self.frame_ms))))


@dataclass(slots=True)
class VadEvent:
    """Per-frame speech detection result."""

    kind: VadEventKind
    rms: float
    is_voiced: bool
    speaking: bool

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def frame_rms(pcm_s16: bytes) -> float:
    """Compute normalized [0.0, 1.0] RMS energy of 16-bit signed little-endian PCM bytes."""
    usable = len(pcm_s16) - (len(pcm_s16) % 2)
    if usable <= 0:
        return 0.0
    samples = array.array("h")
    samples.frombytes(pcm_s16[:usable])
    if not samples:
        return 0.0
    sq_sum = 0.0
    for val in samples:
        sq_sum += float(val * val)
    return min(1.0, math.sqrt(sq_sum / len(samples)) / 32768.0)


def build_pcm_tone_frame(amplitude: float = 0.2, *, samples: int = 480) -> bytes:
    """Generate a synthetic non-zero s16le mono frame (useful for tests/diagnostics)."""
    clamped = max(-0.99, min(0.99, amplitude))
    val = int(clamped * 32767)
    arr = array.array("h", (val if i % 4 < 2 else -val for i in range(samples)))
    return arr.tobytes()


class NoiseFloorEstimator:
    """Adaptive EWMA ambient noise tracker to distinguish room noise from soft speech."""

    def __init__(self, *, initial_floor: float = 0.005, alpha: float = 0.08) -> None:
        self.floor = max(1e-4, float(initial_floor))
        self.alpha = max(0.01, min(0.5, float(alpha)))

    def observe(self, rms: float, *, is_speech: bool = False) -> float:
        if not is_speech:
            self.floor = (1.0 - self.alpha) * self.floor + self.alpha * max(1e-4, float(rms))
        return self.floor

    def threshold(self, *, base_threshold: float = 0.015, margin: float = 2.4) -> float:
        return max(float(base_threshold), self.floor * max(1.2, float(margin)))


class VoiceActivityDetector:
    """Tracks utterance boundaries and user speech barge-in with zero GPU usage."""

    def __init__(
        self,
        config: VadConfig | None = None,
        *,
        external_vad: ExternalVadHook | None = None,
    ) -> None:
        self.config = config or VadConfig()
        self._external_vad = external_vad
        self.noise_estimator = NoiseFloorEstimator(
            initial_floor=self.config.energy_threshold * 0.35
        )
        self.speaking = False
        self._voiced_run = 0
        self._silence_run = 0
        self._barge_in_run = 0

    def reset(self) -> None:
        self.speaking = False
        self._voiced_run = 0
        self._silence_run = 0
        self._barge_in_run = 0

    def is_frame_voiced(self, pcm_s16: bytes) -> tuple[bool, float]:
        rms = frame_rms(pcm_s16)
        if self._external_vad is not None:
            return (bool(self._external_vad(pcm_s16, self.config.sample_rate)), rms)
        if self.config.adaptive_noise:
            thresh = self.noise_estimator.threshold(
                base_threshold=self.config.energy_threshold,
                margin=self.config.adaptive_margin,
            )
            voiced = rms >= thresh
            self.noise_estimator.observe(rms, is_speech=voiced)
            return (voiced, rms)
        return (rms >= self.config.energy_threshold, rms)

    def process_frame(self, pcm_s16: bytes) -> VadEvent:
        voiced, rms = self.is_frame_voiced(pcm_s16)
        if voiced:
            self._voiced_run += 1
            self._silence_run = 0
            if not self.speaking and self._voiced_run >= self.config.min_speech_frames:
                self.speaking = True
                return VadEvent(
                    kind="speech_start", rms=rms, is_voiced=True, speaking=True
                )
            if self.speaking:
                return VadEvent(
                    kind="speech_continue", rms=rms, is_voiced=True, speaking=True
                )
            return VadEvent(kind="silence", rms=rms, is_voiced=True, speaking=False)

        self._voiced_run = 0
        if self.speaking:
            self._silence_run += 1
            if self._silence_run >= self.config.silence_timeout_frames:
                self.speaking = False
                self._silence_run = 0
                return VadEvent(
                    kind="speech_end", rms=rms, is_voiced=False, speaking=False
                )
            return VadEvent(
                kind="speech_continue", rms=rms, is_voiced=False, speaking=True
            )
        return VadEvent(kind="silence", rms=rms, is_voiced=False, speaking=False)

    def check_barge_in(self, pcm_s16: bytes) -> bool:
        """Return True once sustained user speech indicates interruption of TTS output."""
        voiced, _ = self.is_frame_voiced(pcm_s16)
        if voiced:
            self._barge_in_run += 1
            if self._barge_in_run >= self.config.barge_in_frames:
                return True
        else:
            self._barge_in_run = 0
        return False
