"""Voice session orchestrator coordinating capture, VAD, STT, SidrAgentRunner, and TTS."""

from __future__ import annotations

import threading
import time
from collections.abc import Callable, Iterable
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Literal

from ai_shell.config import ShellConfig, VoiceConfig, load_config
from sidr_ai.agent import AgentRequest, SidrAgentRunner
from sidr_ai.events import emit_event
from sidr_ai.security.broker import SafetyBroker, default_data_dir

from .input import AudioCaptureStream, CaptureBlockedError, discover_audio_devices
from .sfx import play_sfx
from .stt import SttManager, SttTranscript
from .tts import TtsManager, TtsResult, format_speech_text
from .vad import VadConfig, VoiceActivityDetector

VoiceStateName = Literal[
    "idle",
    "listening",
    "transcribing",
    "thinking",
    "speaking",
    "interrupted",
    "error",
    "stopped",
]

DEFAULT_WAKE_WORDS: tuple[str, ...] = ("hey sidr", "ok sidr", "sidr")


def voice_stop_flag_path(data_dir: Path | None = None) -> Path:
    base = (data_dir or default_data_dir()).expanduser()
    return base / "voice_stop.flag"


def signal_voice_stop(data_dir: Path | None = None) -> Path:
    """Write a lightweight sentinel file so active voice CLI processes abort immediately."""
    flag = voice_stop_flag_path(data_dir)
    flag.parent.mkdir(parents=True, exist_ok=True)
    flag.write_text(str(time.time()), encoding="utf-8")
    return flag


def clear_voice_stop_signal(data_dir: Path | None = None) -> None:
    flag = voice_stop_flag_path(data_dir)
    if flag.exists():
        flag.unlink(missing_ok=True)


def is_voice_stop_signaled(data_dir: Path | None = None) -> bool:
    return voice_stop_flag_path(data_dir).is_file()


def match_wake_word(
    transcript: str, *, wake_words: tuple[str, ...] = DEFAULT_WAKE_WORDS
) -> tuple[bool, str]:
    """Check if `transcript` starts with a wake phrase and return `(matched, remaining_prompt)`."""
    cleaned = transcript.strip()
    low = cleaned.lower()
    for wake in wake_words:
        if low == wake:
            return (True, "")
        for sep in (",", ":", " ", "."):
            prefix = wake + sep
            if low.startswith(prefix):
                rest = cleaned[len(wake) :].lstrip(" ,:.-")
                return (True, rest)
    return (False, cleaned)


@dataclass(slots=True)
class VoiceTurnResult:
    """Complete outcome of a single push-to-talk or wake-word voice turn."""

    ok: bool
    state: VoiceStateName
    transcript: str = ""
    reply_text: str = ""
    deferred: bool = False
    request_id: str = ""
    interrupted: bool = False
    stopped: bool = False
    blocked: bool = False
    reason: str = ""
    stt_backend: str = ""
    tts_backend: str = ""
    error: str = ""

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


class EchoFilter:
    """Recent spoken-phrase ring buffer filtering speaker bleed back into live mic input."""

    def __init__(self, *, window_s: float = 4.0) -> None:
        self.window_s = max(0.5, float(window_s))
        self._recent: list[tuple[float, str]] = []

    def record(self, spoken_text: str, *, now: float | None = None) -> None:
        clean = " ".join((spoken_text or "").lower().split())
        if not clean:
            return
        ts = now if now is not None else time.monotonic()
        self._recent.append((ts, clean))
        self._recent = [(t, txt) for t, txt in self._recent if (ts - t) <= self.window_s]

    def is_echo(self, heard_text: str, *, now: float | None = None) -> bool:
        clean = " ".join((heard_text or "").lower().split())
        if len(clean) < 4:
            return False
        ts = now if now is not None else time.monotonic()
        self._recent = [(t, txt) for t, txt in self._recent if (ts - t) <= self.window_s]
        return any(clean == txt or clean in txt for _t, txt in self._recent)


class VoiceSessionOrchestrator:
    """Coordinates push-to-talk audio -> VAD -> STT -> SidrAgentRunner -> TTS with barge-in."""

    def __init__(
        self,
        *,
        config: ShellConfig | None = None,
        data_dir: Path | None = None,
        runner: SidrAgentRunner | None = None,
        broker: SafetyBroker | None = None,
        stt: SttManager | None = None,
        tts: TtsManager | None = None,
        vad: VoiceActivityDetector | None = None,
        emit_fn: Callable[..., Any] | None = None,
    ) -> None:
        self.config = config if config is not None else load_config()
        self.voice_cfg: VoiceConfig = self.config.voice
        self.data_dir = (data_dir or default_data_dir()).expanduser()
        self.runner = runner if runner is not None else SidrAgentRunner(
            data_dir=self.data_dir, config=self.config
        )
        self.broker = broker if broker is not None else self.runner.broker
        discovered_whisper: Path | None = None
        models_dir = self.data_dir / "models"
        if models_dir.is_dir():
            ggml_files = sorted(models_dir.glob("ggml-*.bin"))
            if ggml_files:
                discovered_whisper = ggml_files[0]
        self.stt = stt if stt is not None else SttManager(
            preferred_backend=self.voice_cfg.stt_backend,
            whisper_model_path=discovered_whisper,
            local_only=self.config.safety.local_only,
            allow_cloud_voice=self.voice_cfg.allow_cloud_voice,
            idle_unload_s=self.voice_cfg.idle_unload_s,
        )
        self.tts = tts if tts is not None else TtsManager(
            preferred_backend=self.voice_cfg.tts_backend,
            voice=self.voice_cfg.tts_voice,
            speed=self.voice_cfg.tts_speed,
            output_device=self.voice_cfg.output_device,
            local_only=self.config.safety.local_only,
            allow_cloud_voice=self.voice_cfg.allow_cloud_voice,
        )
        self.vad = vad if vad is not None else VoiceActivityDetector(VadConfig())
        self._emit = emit_fn or emit_event
        self.state: VoiceStateName = "idle"
        self._cancel_event = threading.Event()
        self.echo_filter = EchoFilter()

    def _emit_voice(self, event_type: str, **payload: Any) -> dict[str, Any]:
        res = self._emit(event_type, **payload)
        if isinstance(res, dict):
            return res
        return {"type": event_type, **payload}

    def is_halted(self) -> bool:
        return (
            self._cancel_event.is_set()
            or self.broker.is_emergency_stopped()
            or is_voice_stop_signaled(self.data_dir)
        )

    def interrupt(self, reason: str = "user_interrupt") -> None:
        """Immediately halt active recording and TTS playback."""
        self._cancel_event.set()
        self.tts.interrupt(reason=reason)
        self.state = "interrupted"
        self._emit_voice("voice.interrupted", reason=reason)

    def status(self) -> dict[str, Any]:
        audio_env = discover_audio_devices()
        return {
            "ok": True,
            "state": self.state,
            "voice": {
                "enabled": self.voice_cfg.enabled,
                "muted": self.voice_cfg.muted,
                "stt_backend": self.voice_cfg.stt_backend,
                "tts_backend": self.voice_cfg.tts_backend,
                "tts_voice": self.voice_cfg.tts_voice,
                "tts_speed": self.voice_cfg.tts_speed,
                "input_device": self.voice_cfg.input_device,
                "output_device": self.voice_cfg.output_device,
                "allow_cloud_voice": self.voice_cfg.allow_cloud_voice,
                "wake_word_enabled": self.voice_cfg.wake_word_enabled,
                "idle_unload_s": self.voice_cfg.idle_unload_s,
                "local_only": self.config.safety.local_only,
            },
            "stt": {
                **self.stt.capabilities().to_dict(),
                "model_loaded": self.stt.is_model_loaded,
            },
            "tts": self.tts.capabilities().to_dict(),
            "audio": audio_env.to_dict(),
            "emergency_stop": self.broker.emergency_stop_status(),
        }

    def _capture_utterance(
        self,
        *,
        pcm_frames: Iterable[bytes] | None,
        max_frames: int,
    ) -> bytes:
        stream = AudioCaptureStream(
            enabled=self.voice_cfg.enabled,
            muted=self.voice_cfg.muted,
            device=self.voice_cfg.input_device,
            injected_frames=pcm_frames,
        )
        self.vad.reset()
        voiced_started = False
        collected: list[bytes] = []
        try:
            for frame in stream.iter_frames(max_frames=max_frames):
                if self.is_halted():
                    break
                ev = self.vad.process_frame(frame)
                if ev.kind == "speech_start":
                    voiced_started = True
                    collected.append(frame)
                elif ev.kind == "speech_continue":
                    collected.append(frame)
                elif ev.kind == "speech_end":
                    collected.append(frame)
                    break
                elif ev.is_voiced:
                    collected.append(frame)
            if not voiced_started and not collected and pcm_frames is None:
                return b""
            return b"".join(collected)
        finally:
            stream.stop()

    def _speak_with_barge_in(
        self,
        text: str,
        *,
        barge_in_frames: Iterable[bytes] | None = None,
    ) -> TtsResult:
        self.state = "speaking"
        self._emit_voice("voice.speaking", text=text[:240], state="speaking")

        barge_watcher: threading.Thread | None = None
        stop_watch = threading.Event()
        if barge_in_frames is not None:
            frames_list = list(barge_in_frames)

            def _watch() -> None:
                self.vad.reset()
                for frame in frames_list:
                    if stop_watch.is_set() or self.is_halted():
                        break
                    if self.vad.check_barge_in(frame):
                        self.interrupt("barge_in")
                        break
                    time.sleep(0.005)

            barge_watcher = threading.Thread(target=_watch, daemon=True)
            barge_watcher.start()

        try:
            spoken_clean = format_speech_text(text) or text
            self.echo_filter.record(spoken_clean)
            res = self.tts.speak(spoken_clean, emergency_check=self.is_halted)
        finally:
            stop_watch.set()
            if barge_watcher is not None:
                barge_watcher.join(timeout=0.5)

        if res.interrupted:
            self.state = "interrupted"
            self._emit_voice("voice.interrupted", reason=res.reason or "barge_in")
        return res

    def run_push_to_talk_turn(
        self,
        *,
        pcm_frames: Iterable[bytes] | None = None,
        transcript_override: str | None = None,
        barge_in_frames: Iterable[bytes] | None = None,
        speak_reply: bool = True,
        provider: str = "auto",
        model: str = "",
        conversation_id: str = "",
        max_capture_frames: int = 330,
        unload_stt_after: bool = True,
    ) -> VoiceTurnResult:
        """Execute a full guarded push-to-talk voice turn through `SidrAgentRunner`."""
        self._cancel_event.clear()

        if self.broker.is_emergency_stopped():
            st = self.broker.emergency_stop_status()
            reason = str(st.get("reason", "Emergency stop active"))
            self.state = "stopped"
            self._emit_voice("voice.error", emergency_stopped=True, message=reason)
            return VoiceTurnResult(
                ok=False,
                state="stopped",
                stopped=True,
                reason="emergency_stop",
                error=f"Voice halted by EmergencyStopLatch ({reason}).",
            )

        clear_voice_stop_signal(self.data_dir)

        if not self.voice_cfg.enabled:
            self.state = "error"
            msg = "Voice pipeline is disabled (`voice.enabled=false`)."
            self._emit_voice("voice.error", blocked=True, message=msg)
            return VoiceTurnResult(
                ok=False, state="error", blocked=True, reason="voice_disabled", error=msg
            )

        if self.voice_cfg.muted:
            self.state = "error"
            msg = "Microphone is muted (`voice.muted=true`). Unmute to use voice."
            self._emit_voice("voice.error", blocked=True, muted=True, message=msg)
            return VoiceTurnResult(
                ok=False, state="error", blocked=True, reason="microphone_muted", error=msg
            )

        transcript_text = (transcript_override or "").strip()
        stt_backend = "override" if transcript_text else ""

        if not transcript_text:
            self.state = "listening"
            self._emit_voice(
                "voice.listening",
                device=self.voice_cfg.input_device,
                muted=self.voice_cfg.muted,
            )
            try:
                pcm_bytes = self._capture_utterance(
                    pcm_frames=pcm_frames, max_frames=max_capture_frames
                )
            except CaptureBlockedError as exc:
                self.state = "error"
                self._emit_voice("voice.error", blocked=True, message=str(exc))
                return VoiceTurnResult(
                    ok=False, state="error", blocked=True, reason="capture_blocked", error=str(exc)
                )
            except Exception as exc:
                self.state = "error"
                self._emit_voice("voice.error", message=str(exc))
                return VoiceTurnResult(ok=False, state="error", error=str(exc))

            if self.is_halted():
                self.state = "interrupted"
                self._emit_voice("voice.interrupted", reason="halted_during_capture")
                return VoiceTurnResult(
                    ok=False,
                    state="interrupted",
                    interrupted=True,
                    stopped=self.broker.is_emergency_stopped(),
                    reason="halted_during_capture",
                )

            self.state = "transcribing"
            self._emit_voice("voice.transcribing", bytes_captured=len(pcm_bytes))
            def _emit_partial(chunk: str) -> None:
                self._emit_voice("voice.transcription", text=chunk, is_final=False)

            stt_res: SttTranscript = self.stt.transcribe(
                pcm_bytes,
                on_partial=_emit_partial,
            )
            stt_backend = stt_res.backend
            if unload_stt_after:
                self.stt.unload()

            if not stt_res.ok:
                self.state = "error"
                self._emit_voice(
                    "voice.error",
                    blocked=stt_res.blocked,
                    reason=stt_res.reason,
                    message=stt_res.error,
                )
                return VoiceTurnResult(
                    ok=False,
                    state="error",
                    blocked=stt_res.blocked,
                    reason=stt_res.reason,
                    stt_backend=stt_backend,
                    error=stt_res.error,
                )
            transcript_text = stt_res.text.strip()

        self._emit_voice(
            "voice.transcription",
            text=transcript_text,
            is_final=True,
            backend=stt_backend,
        )

        if self.voice_cfg.wake_word_enabled:
            cfg_wake = (self.voice_cfg.wake_word or "").strip().lower()
            if cfg_wake and cfg_wake != "hey sidr":
                wake_tuple: tuple[str, ...] = (cfg_wake,)
            else:
                wake_tuple = DEFAULT_WAKE_WORDS
            matched, remaining = match_wake_word(transcript_text, wake_words=wake_tuple)
            if not matched:
                self.state = "idle"
                return VoiceTurnResult(
                    ok=True,
                    state="idle",
                    transcript=transcript_text,
                    reason="wake_word_not_detected",
                    stt_backend=stt_backend,
                )
            transcript_text = remaining or transcript_text

        self.state = "thinking"
        req = AgentRequest(
            prompt=transcript_text,
            provider=provider,
            model=model,
            conversation_id=conversation_id,
            cancel_check=self.is_halted,
        )
        turn_res = self.runner.run_turn(req, emit_stdout=False)
        if turn_res.get("stopped"):
            self.state = "stopped"
            err = str(turn_res.get("error", "Execution stopped"))
            self._emit_voice("voice.error", emergency_stopped=True, message=err)
            return VoiceTurnResult(
                ok=False,
                state="stopped",
                transcript=transcript_text,
                stopped=True,
                reason="emergency_stop",
                stt_backend=stt_backend,
                error=err,
            )

        if turn_res.get("deferred"):
            summary = str(turn_res.get("summary", "Action requires approval"))
            req_id = str(turn_res.get("request_id", ""))
            self._emit_voice(
                "approval_required",
                request_id=req_id,
                tier=turn_res.get("tier", 2),
                summary=summary,
            )
            tts_backend = ""
            if speak_reply:
                tts_res = self._speak_with_barge_in(
                    "This action requires your approval in Sidr Dock.",
                    barge_in_frames=barge_in_frames,
                )
                tts_backend = tts_res.backend
            self.state = "idle"
            return VoiceTurnResult(
                ok=True,
                state="idle",
                transcript=transcript_text,
                reply_text=summary,
                deferred=True,
                request_id=req_id,
                stt_backend=stt_backend,
                tts_backend=tts_backend,
            )

        if not turn_res.get("ok"):
            self.state = "error"
            err_msg = str(turn_res.get("error", "Agent turn failed"))
            self._emit_voice("voice.error", message=err_msg)
            return VoiceTurnResult(
                ok=False,
                state="error",
                transcript=transcript_text,
                stt_backend=stt_backend,
                error=err_msg,
            )

        reply_txt = str(turn_res.get("text", "")).strip()
        tts_backend = ""
        interrupted = False
        if speak_reply and reply_txt:
            tts_res = self._speak_with_barge_in(reply_txt, barge_in_frames=barge_in_frames)
            tts_backend = tts_res.backend
            interrupted = tts_res.interrupted
            play_sfx(
                "done" if not interrupted else "nudge",
                enabled=bool(self.voice_cfg.sfx_enabled),
                data_dir=self.data_dir,
            )

        self.state = "interrupted" if interrupted else "idle"
        return VoiceTurnResult(
            ok=True,
            state=self.state,
            transcript=transcript_text,
            reply_text=reply_txt,
            interrupted=interrupted,
            stt_backend=stt_backend,
            tts_backend=tts_backend,
        )

    def run_live_cycle(
        self,
        *,
        utterances_pcm: Iterable[bytes],
        provider: str = "auto",
        model: str = "",
        speak_reply: bool = True,
        max_turns: int = 8,
    ) -> list[VoiceTurnResult]:
        """Execute multi-turn continuous duplex voice loop filtering TTS speaker echo."""
        results: list[VoiceTurnResult] = []
        for idx, pcm in enumerate(utterances_pcm):
            if idx >= max(1, int(max_turns)) or self.is_halted():
                break
            stt_res = self.stt.transcribe(pcm)
            if not stt_res.ok or not stt_res.text.strip():
                continue
            if self.echo_filter.is_echo(stt_res.text):
                self._emit_voice("voice.echo_filtered", transcript=stt_res.text)
                continue
            turn_res = self.run_push_to_talk_turn(
                transcript_override=stt_res.text,
                speak_reply=speak_reply,
                provider=provider,
                model=model,
                unload_stt_after=False,
            )
            results.append(turn_res)
        self.stt.unload()
        return results
