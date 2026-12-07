"""Tests for Phase 5 Voice Pipeline: PipeWire/PulseAudio, VAD, STT, TTS, barge-in & safety."""

from __future__ import annotations

import json
import subprocess
import time
from pathlib import Path
from typing import Any

import pytest
from sidr_ai.agent import SidrAgentRunner
from sidr_ai.cli import main as cli_main
from sidr_ai.providers import ResolvedProvider
from sidr_ai.providers.capabilities import ModelCapabilities
from sidr_ai.voice import (
    AudioCaptureStream,
    CaptureBlockedError,
    SttManager,
    TtsManager,
    VadConfig,
    VoiceActivityDetector,
    VoiceSessionOrchestrator,
    build_pcm_tone_frame,
    discover_audio_devices,
)

from ai_shell.config import ConfigValidationError, ShellConfig, VoiceConfig


def _cp(
    args: list[str], *, returncode: int = 0, stdout: str = "", stderr: str = ""
) -> subprocess.CompletedProcess[str]:
    return subprocess.CompletedProcess(
        args=args, returncode=returncode, stdout=stdout, stderr=stderr
    )


def test_pipewire_pulseaudio_device_discovery_and_graceful_degradation() -> None:
    empty_env = discover_audio_devices(
        which_fn=lambda _name: None,
        sounddevice_installed=False,
    )
    assert empty_env.backend == "unavailable"
    assert empty_env.ready_for_capture is False
    assert empty_env.ready_for_playback is False
    assert empty_env.sources == []
    assert empty_env.sinks == []

    def fake_which(name: str) -> str | None:
        if name in ("pw-cli", "pw-record", "pw-play", "pactl"):
            return f"/usr/bin/{name}"
        return None

    def fake_runner(cmd: list[str], **_kw: Any) -> subprocess.CompletedProcess[str]:
        if cmd[1:] == ["info"]:
            return _cp(
                cmd,
                stdout=(
                    "Default Sink: alsa_output.pci.stereo\n"
                    "Default Source: alsa_input.usb-mic.mono\n"
                ),
            )
        if cmd[1:] == ["-f", "json", "list", "sources"]:
            return _cp(
                cmd,
                stdout=json.dumps(
                    [
                        {
                            "index": 41,
                            "name": "alsa_output.pci.stereo.monitor",
                            "description": "Monitor of Output",
                            "state": "RUNNING",
                        },
                        {
                            "index": 42,
                            "name": "alsa_input.usb-mic.mono",
                            "description": "USB Podcast Mic",
                            "state": "IDLE",
                        },
                    ]
                ),
            )
        if cmd[1:] == ["-f", "json", "list", "sinks"]:
            return _cp(
                cmd,
                stdout=json.dumps(
                    [
                        {
                            "index": 11,
                            "name": "alsa_output.pci.stereo",
                            "description": "Built-in Audio Analog Stereo",
                            "state": "RUNNING",
                        }
                    ]
                ),
            )
        return _cp(cmd, returncode=1)

    pw_env = discover_audio_devices(
        which_fn=fake_which,
        runner=fake_runner,
        sounddevice_installed=False,
    )
    assert pw_env.backend == "pipewire"
    assert pw_env.ready_for_capture is True
    assert pw_env.ready_for_playback is True
    assert len(pw_env.sources) == 1  # monitor source skipped
    assert pw_env.sources[0].name == "alsa_input.usb-mic.mono"
    assert pw_env.sources[0].is_default is True
    assert pw_env.sinks[0].is_default is True


def test_vad_speech_boundaries_and_barge_in_detection() -> None:
    vad = VoiceActivityDetector(
        VadConfig(
            sample_rate=16000,
            frame_ms=30,
            energy_threshold=0.02,
            min_speech_frames=2,
            silence_timeout_ms=90,  # 3 silence frames -> speech_end
            barge_in_frames=2,
        )
    )
    silence = b"\x00\x00" * 480
    voiced = build_pcm_tone_frame(0.25, samples=480)

    ev0 = vad.process_frame(silence)
    assert ev0.kind == "silence"
    assert vad.process_frame(voiced).kind == "silence"  # 1st voiced (< min_speech_frames)
    assert vad.process_frame(voiced).kind == "speech_start"
    assert vad.process_frame(voiced).kind == "speech_continue"
    assert vad.process_frame(silence).kind == "speech_continue"
    assert vad.process_frame(silence).kind == "speech_continue"
    ev_end = vad.process_frame(silence)
    assert ev_end.kind == "speech_end"
    assert ev_end.speaking is False

    # Barge-in requires consecutive voiced frames
    vad.reset()
    assert vad.check_barge_in(voiced) is False
    assert vad.check_barge_in(silence) is False
    assert vad.check_barge_in(voiced) is False
    assert vad.check_barge_in(voiced) is True


def test_local_only_blocking_and_idle_stt_unload() -> None:
    now = {"t": 100.0}
    pcm = build_pcm_tone_frame(0.2, samples=480) * 4

    stt_blocked_local = SttManager(
        preferred_backend="cloud",
        local_only=True,
        allow_cloud_voice=True,
        cloud_hook=lambda _audio, _lang: "cloud text",
    )
    res_block = stt_blocked_local.transcribe(pcm)
    assert res_block.ok is False
    assert res_block.blocked is True
    assert res_block.reason == "blocked_by_local_only"

    stt_blocked_cfg = SttManager(
        preferred_backend="cloud",
        local_only=False,
        allow_cloud_voice=False,
        cloud_hook=lambda _audio, _lang: "cloud text",
    )
    assert stt_blocked_cfg.transcribe(pcm).reason == "blocked_cloud_voice_disabled"

    # Local hook loads on demand and unloads cleanly once idle_unload_s elapses
    stt_local = SttManager(
        preferred_backend="whisper.cpp",
        local_only=True,
        idle_unload_s=15.0,
        clock=lambda: now["t"],
        local_hook=lambda _pcm, _lang, on_partial: (
            on_partial("hello") if on_partial else None,
            "hello sidr",
        )[1],
    )
    tr = stt_local.transcribe(pcm)
    assert tr.ok is True
    assert tr.text == "hello sidr"
    assert tr.partial_texts == ["hello"]
    assert stt_local.is_model_loaded is True

    now["t"] = 110.0
    assert stt_local.release_if_idle() is False
    now["t"] = 116.0
    assert stt_local.release_if_idle() is True
    assert stt_local.is_model_loaded is False

    # Cloud TTS strictly blocked when local_only=True or allow_cloud_voice=False
    tts_blocked = TtsManager(
        preferred_backend="cloud",
        local_only=True,
        allow_cloud_voice=True,
        cloud_hook=lambda _txt, _v, _s: b"wav",
    )
    tts_res = tts_blocked.speak("Testing cloud block")
    assert tts_res.ok is False
    assert tts_res.blocked is True
    assert tts_res.reason == "blocked_by_local_only"


def test_mic_mute_enforcement_and_bounded_memory_capture() -> None:
    voiced = build_pcm_tone_frame(0.2, samples=480)
    muted_stream = AudioCaptureStream(enabled=True, muted=True, injected_frames=[voiced])
    with pytest.raises(CaptureBlockedError, match="muted"):
        list(muted_stream.iter_frames())

    disabled_stream = AudioCaptureStream(enabled=False, muted=False, injected_frames=[voiced])
    with pytest.raises(CaptureBlockedError, match="disabled"):
        list(disabled_stream.iter_frames())

    bounded = AudioCaptureStream(
        enabled=True, muted=False, max_queue_frames=3, injected_frames=[voiced] * 10
    )
    got = list(bounded.iter_frames(max_frames=10))
    assert len(got) == 10
    assert len(bounded.queue) == 3  # Bounded queue prevents unbounded RAM growth


def test_ptt_routes_through_runner_and_safety_broker_approvals(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from pydantic_ai import FunctionToolCallEvent
    from pydantic_ai.messages import ModelResponse, ToolCallPart
    from pydantic_ai.models.function import AgentInfo, FunctionModel

    cfg = ShellConfig()
    cfg.voice.enabled = True
    cfg.voice.muted = False
    cfg.voice.wake_word_enabled = True

    class _FakeProc:
        stderr = None

        def poll(self) -> int:
            return 0

        def terminate(self) -> None:
            pass

        def wait(self, timeout: float = 0.05) -> int:
            return 0

        def kill(self) -> None:
            pass

    def model_logic(messages: list[Any], _info: AgentInfo) -> ModelResponse:
        # Ask SafetyBroker to write a file (Tier 2 -> ApprovalRequired deferral)
        return ModelResponse(
            parts=[
                ToolCallPart(
                    tool_name="write_file",
                    args={"path": str(tmp_path / "voice_note.txt"), "content": "created by voice"},
                    tool_call_id="voice-call-1",
                )
            ]
        )

    del FunctionToolCallEvent  # ensure clean test scope
    runner = SidrAgentRunner(
        data_dir=tmp_path,
        config=cfg,
        working_dir=tmp_path,
        model_factory=lambda _res: FunctionModel(model_logic),
    )
    monkeypatch.setattr(
        runner.router,
        "plan_candidates",
        lambda **_kw: type(
            "Plan",
            (),
            {
                "candidates": [
                    ResolvedProvider(
                        provider="ollama",
                        model="qwen3:8b",
                        capabilities=ModelCapabilities(supports_tools=True, is_local=True),
                    )
                ],
                "rejected": {},
            },
        )(),
    )

    spoken_chunks: list[str] = []
    emitted_events: list[tuple[str, dict[str, Any]]] = []
    stt = SttManager(
        preferred_backend="whisper.cpp",
        local_only=True,
        local_hook=lambda _pcm, _lang, _p: "Hey Sidr, write a note",
    )
    tts = TtsManager(
        preferred_backend="espeak-ng",
        local_only=True,
        which_fn=lambda n: f"/usr/bin/{n}" if n == "espeak-ng" else None,
        popen_fn=lambda cmd, **_kw: (spoken_chunks.append(cmd[-1]), _FakeProc())[1],  # type: ignore[arg-type, return-value]
    )

    orchestrator = VoiceSessionOrchestrator(
        config=cfg,
        data_dir=tmp_path,
        runner=runner,
        stt=stt,
        tts=tts,
        emit_fn=lambda etype, **kw: emitted_events.append((etype, kw)) or {"type": etype, **kw},
    )

    voiced = build_pcm_tone_frame(0.25, samples=480)
    silence = b"\x00\x00" * 480
    frames = [voiced] * 4 + [silence] * 30

    # Because wake_word_enabled=True, "Hey Sidr, write a note" matches and runs agent turn.
    # Model calls `write_file` -> SafetyBroker Tier 2 MUST defer instead of writing!
    turn = orchestrator.run_push_to_talk_turn(
        pcm_frames=frames,
        provider="ollama",
        model="qwen3:8b",
    )
    assert turn.ok is True
    assert turn.deferred is True
    assert turn.request_id != ""
    assert not (tmp_path / "voice_note.txt").exists()
    assert stt.is_model_loaded is False  # unloaded after turn
    assert "requires your approval" in " ".join(spoken_chunks).lower()
    ev_types = [e[0] for e in emitted_events]
    assert "voice.listening" in ev_types
    assert "voice.transcribing" in ev_types
    assert "voice.transcription" in ev_types
    assert "approval_required" in ev_types
    assert "voice.speaking" in ev_types


def test_tts_immediate_barge_in_and_emergency_stop_halt(tmp_path: Path) -> None:
    terminated_at: list[float] = []

    class _SlowFakeProc:
        stderr = None

        def __init__(self) -> None:
            self.alive = True

        def poll(self) -> int | None:
            return None if self.alive else -15

        def terminate(self) -> None:
            terminated_at.append(time.monotonic())
            self.alive = False

        def wait(self, timeout: float = 0.05) -> int:
            return -15

        def kill(self) -> None:
            self.alive = False

    tts = TtsManager(
        preferred_backend="espeak-ng",
        local_only=True,
        which_fn=lambda n: f"/usr/bin/{n}" if n == "espeak-ng" else None,
        popen_fn=lambda _cmd, **_kw: _SlowFakeProc(),  # type: ignore[arg-type, return-value]
    )
    cfg = ShellConfig()
    runner = SidrAgentRunner(data_dir=tmp_path, config=cfg)
    voiced = build_pcm_tone_frame(0.3, samples=480)
    orchestrator = VoiceSessionOrchestrator(config=cfg, data_dir=tmp_path, runner=runner, tts=tts)

    # Active user speech during playback triggers <100ms barge-in interruption
    tts_res = orchestrator._speak_with_barge_in(
        "Sentence one is quite long. Sentence two should never start.",
        barge_in_frames=[voiced, voiced, voiced],
    )
    assert tts_res.interrupted is True
    assert len(terminated_at) >= 1
    assert orchestrator.state == "interrupted"

    # EmergencyStopLatch immediately halts PTT and TTS
    runner.broker.trigger_emergency_stop("Privacy kill switch", triggered_by="pytest")
    halted_turn = orchestrator.run_push_to_talk_turn(transcript_override="status")
    assert halted_turn.ok is False
    assert halted_turn.stopped is True
    assert halted_turn.state == "stopped"


def test_voice_config_validation_and_cli_commands(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: Any
) -> None:
    cfg = ShellConfig.from_dict(
        {
            "schema_version": 1,
            "voice": {
                "enabled": True,
                "muted": False,
                "stt_backend": "auto",
                "tts_backend": "auto",
                "tts_speed": 1.25,
                "allow_cloud_voice": False,
                "wake_word_enabled": False,
                "idle_unload_s": 20.0,
            },
        }
    )
    assert cfg.voice.tts_speed == 1.25
    assert cfg.voice.idle_unload_s == 20.0

    with pytest.raises(ConfigValidationError, match="stt_backend"):
        ShellConfig.from_dict({"voice": {"stt_backend": "invalid-engine"}})
    with pytest.raises(ConfigValidationError, match="tts_speed"):
        VoiceConfig(tts_speed=5.0).validate()

    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.setattr("sidr_ai.cli._dispatch_quickshell_event", lambda _p: False)

    assert cli_main(["voice", "--data-dir", str(tmp_path), "status"]) == 0
    st_json = json.loads(capsys.readouterr().out)
    assert st_json["ok"] is True
    assert "voice" in st_json

    assert cli_main(["voice", "--data-dir", str(tmp_path), "devices"]) == 0
    dev_json = json.loads(capsys.readouterr().out)
    assert dev_json["ok"] is True

    # PTT text override offline diagnostic query (skipped TTS via --no-speak)
    assert (
        cli_main(
            ["voice", "--data-dir", str(tmp_path), "ptt", "--text", "system status", "--no-speak"]
        )
        == 0
    )
    ptt_out_lines = [line for line in capsys.readouterr().out.splitlines() if line.strip()]
    final_res = json.loads(ptt_out_lines[-1])
    assert final_res["ok"] is True
    assert final_res["transcript"] == "system status"

    assert cli_main(["voice", "--data-dir", str(tmp_path), "stop"]) == 0
    stop_lines = [line for line in capsys.readouterr().out.splitlines() if line.strip()]
    stop_res = json.loads(stop_lines[-1])
    assert stop_res["stopped"] is True


def test_voice_custom_wake_word_whisper_discovery_and_piper_stdin(tmp_path: Path) -> None:
    models_dir = tmp_path / "models"
    models_dir.mkdir(parents=True)
    ggml = models_dir / "ggml-base.bin"
    ggml.write_bytes(b"GGML")

    cfg = ShellConfig()
    cfg.voice.wake_word_enabled = True
    cfg.voice.wake_word = "Computer"
    stt = SttManager(
        preferred_backend="whisper.cpp",
        local_only=True,
        local_hook=lambda _pcm, _lang, _p: "Computer, system status",
    )
    orch = VoiceSessionOrchestrator(
        config=cfg,
        data_dir=tmp_path,
        stt=stt,
        tts=TtsManager(preferred_backend="auto", local_only=True, which_fn=lambda _n: None),
        emit_fn=lambda kind, **kw: {"type": kind, **kw},
    )
    voiced = build_pcm_tone_frame(0.25, samples=480)
    silence = b"\x00\x00" * 480
    turn_ok = orch.run_push_to_talk_turn(
        pcm_frames=[voiced] * 4 + [silence] * 30,
        speak_reply=False,
    )
    assert turn_ok.ok is True
    assert turn_ok.reason == ""
    assert turn_ok.transcript == "system status"

    # Non-matching default wake phrase is rejected when custom wake_word is set
    stt_miss = SttManager(
        preferred_backend="whisper.cpp",
        local_only=True,
        local_hook=lambda _pcm, _lang, _p: "Hey Sidr, system status",
    )
    orch_miss = VoiceSessionOrchestrator(
        config=cfg,
        data_dir=tmp_path,
        stt=stt_miss,
        tts=TtsManager(preferred_backend="auto", local_only=True, which_fn=lambda _n: None),
        emit_fn=lambda kind, **kw: {"type": kind, **kw},
    )
    turn_miss = orch_miss.run_push_to_talk_turn(
        pcm_frames=[voiced] * 4 + [silence] * 30,
        speak_reply=False,
    )
    assert turn_miss.reason == "wake_word_not_detected"

    # Default orch builds SttManager with discovered ggml model path
    orch_auto = VoiceSessionOrchestrator(config=cfg, data_dir=tmp_path)
    assert orch_auto.stt.whisper_model_path == ggml

    # Piper direct fallback writes chunk to stdin instead of hanging on empty pipe
    written: list[bytes] = []

    class _FakeStdin:
        def write(self, data: bytes) -> int:
            written.append(data)
            return len(data)

        def close(self) -> None:
            pass

    class _PiperProc:
        stdin = _FakeStdin()
        stderr = None

        def poll(self) -> int:
            return 0

        def terminate(self) -> None:
            pass

        def wait(self, timeout: float = 0.05) -> int:
            return 0

        def kill(self) -> None:
            pass

    tts_piper = TtsManager(
        preferred_backend="piper",
        local_only=True,
        which_fn=lambda n: "/usr/bin/piper" if n == "piper" else None,
        popen_fn=lambda _cmd, **_kw: _PiperProc(),  # type: ignore[arg-type, return-value]
    )
    res_p = tts_piper.speak("Hello piper")
    assert res_p.ok is True
    assert written == [b"Hello piper\n"]
