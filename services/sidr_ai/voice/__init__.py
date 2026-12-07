"""Local-first Voice Pipeline: PipeWire capture, CPU VAD, STT, TTS, and session control."""

from __future__ import annotations

from .input import (
    AudioCaptureStream,
    AudioDevice,
    AudioEnvironment,
    CaptureBlockedError,
    discover_audio_devices,
    write_pcm_to_wav,
)
from .session import (
    EchoFilter,
    VoiceSessionOrchestrator,
    VoiceStateName,
    VoiceTurnResult,
    clear_voice_stop_signal,
    is_voice_stop_signaled,
    match_wake_word,
    signal_voice_stop,
)
from .sfx import SFX_CUES, ensure_sfx_wav, generate_sfx_wav, play_sfx
from .stt import (
    ParakeetOnnxRecognizer,
    SttCapabilities,
    SttManager,
    SttTranscript,
    default_parakeet_model_dir,
    detect_stt_backends,
    download_parakeet_model,
)
from .tts import (
    TtsCapabilities,
    TtsManager,
    TtsResult,
    detect_tts_backends,
    format_speech_text,
    split_speech_chunks,
)
from .vad import (
    NoiseFloorEstimator,
    VadConfig,
    VadEvent,
    VoiceActivityDetector,
    build_pcm_tone_frame,
    frame_rms,
)

__all__ = [
    "AudioCaptureStream",
    "AudioDevice",
    "AudioEnvironment",
    "CaptureBlockedError",
    "EchoFilter",
    "NoiseFloorEstimator",
    "ParakeetOnnxRecognizer",
    "SFX_CUES",
    "SttCapabilities",
    "SttManager",
    "SttTranscript",
    "TtsCapabilities",
    "TtsManager",
    "TtsResult",
    "VadConfig",
    "VadEvent",
    "VoiceActivityDetector",
    "default_parakeet_model_dir",
    "download_parakeet_model",
    "ensure_sfx_wav",
    "format_speech_text",
    "generate_sfx_wav",
    "play_sfx",
    "VoiceSessionOrchestrator",
    "VoiceStateName",
    "VoiceTurnResult",
    "build_pcm_tone_frame",
    "clear_voice_stop_signal",
    "detect_stt_backends",
    "detect_tts_backends",
    "discover_audio_devices",
    "frame_rms",
    "is_voice_stop_signaled",
    "match_wake_word",
    "signal_voice_stop",
    "split_speech_chunks",
    "write_pcm_to_wav",
]
