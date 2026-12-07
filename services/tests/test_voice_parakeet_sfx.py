"""Tests for Parakeet ONNX STT, NoiseFloor adaptive VAD, streaming TTS, EchoFilter & SFX."""

from __future__ import annotations

import wave
from pathlib import Path
from typing import Any

from pydantic_ai.models.test import TestModel
from sidr_ai.agent import SidrAgentRunner
from sidr_ai.voice import (
    EchoFilter,
    NoiseFloorEstimator,
    ParakeetOnnxRecognizer,
    SttManager,
    TtsManager,
    VadConfig,
    VoiceActivityDetector,
    VoiceSessionOrchestrator,
    build_pcm_tone_frame,
    detect_stt_backends,
    download_parakeet_model,
    ensure_sfx_wav,
    format_speech_text,
    generate_sfx_wav,
    play_sfx,
)

from ai_shell.config import ShellConfig


def test_parakeet_onnx_detection_download_and_inference(tmp_path: Path) -> None:
    pdir = tmp_path / "parakeet-tdt"

    # Simulated download hook
    dl_res = download_parakeet_model(
        target_dir=pdir,
        fetch_fn=lambda _url, dest: dest.write_bytes(
            b"\n".join([b"<blk>", b"\xe2\x96\x81hello", b"\xe2\x96\x81world"])
            if dest.name == "vocab.txt"
            else b"FAKEONNX"
        ),
    )
    assert dl_res["ok"] is True
    assert (pdir / "vocab.txt").is_file()

    caps = detect_stt_backends(
        parakeet_dir=pdir,
        has_module_fn=lambda mod: mod == "onnxruntime",
        which_fn=lambda _name: None,
    )
    assert caps.parakeet_available is True
    assert "parakeet" in caps.local_backends

    class _FakeInput:
        name = "audio_signal"

    class _FakeSession:
        def get_inputs(self) -> list[_FakeInput]:
            return [_FakeInput()]

        def run(self, _out: object, _feed: dict[str, Any]) -> list[Any]:
            return [[[0, 1, 1, 0, 2]]]

    class _FakeOrt:
        @staticmethod
        def InferenceSession(_path: str, providers: list[str]) -> _FakeSession:
            del providers
            return _FakeSession()

    rec = ParakeetOnnxRecognizer(pdir, ort_module=_FakeOrt)
    pcm = build_pcm_tone_frame(0.1, samples=320)
    txt = rec.transcribe_pcm(pcm)
    assert txt == "hello world"

    mgr = SttManager(preferred_backend="parakeet", local_hook=lambda *_a: "parakeet test ok")
    res = mgr.transcribe(pcm)
    assert res.ok is True and res.backend == "parakeet"


def test_noise_floor_adaptive_vad_and_sfx_wav(tmp_path: Path) -> None:
    nf = NoiseFloorEstimator(initial_floor=0.004, alpha=0.2)
    silent = b"\x01\x00" * 480
    loud = build_pcm_tone_frame(0.25, samples=480)

    vad = VoiceActivityDetector(VadConfig(energy_threshold=0.015, adaptive_noise=True))
    ev1 = vad.process_frame(silent)
    assert ev1.is_voiced is False
    assert nf.threshold(base_threshold=0.015) >= 0.015
    ev2 = vad.process_frame(loud)
    assert ev2.is_voiced is True

    wav_bytes = generate_sfx_wav("done")
    assert wav_bytes[:4] == b"RIFF"
    cached = ensure_sfx_wav("wake", data_dir=tmp_path)
    assert cached.is_file()
    with wave.open(str(cached), "rb") as wf:
        assert wf.getnchannels() == 1
        assert wf.getsampwidth() == 2
        assert wf.getnframes() > 100

    played: list[bytes] = []
    assert play_sfx("wake", enabled=True, audio_hook=played.append) is True
    assert len(played) == 1 and played[0][:4] == b"RIFF"
    assert play_sfx("wake", enabled=False, audio_hook=played.append) is False


def test_speech_text_streaming_tts_echo_filter_and_live_loop(tmp_path: Path) -> None:
    spoken_txt = format_speech_text(
        "Run `pytest`: ```python\nx=1\n``` see https://example.org **done**!"
    )
    assert "```" not in spoken_txt
    assert "https://" not in spoken_txt
    assert "done!" in spoken_txt

    chunks_out: list[str] = []
    tts = TtsManager(
        preferred_backend="auto",
        cloud_hook=lambda t, _v, _s: chunks_out.append(t) or b"RIFF",
        play_hook=lambda _b: None,
        local_only=False,
        allow_cloud_voice=True,
        which_fn=lambda _n: None,
    )
    res_stream = tts.speak_streaming(["Hello ", "world. How ", "are you?"])
    assert res_stream.ok is True
    assert chunks_out == ["Hello world.", "How are you?"]

    ef = EchoFilter(window_s=5.0)
    ef.record("Opening calendar for tomorrow.", now=100.0)
    assert ef.is_echo("opening calendar for tomorrow.", now=101.0) is True
    assert ef.is_echo("check the weather", now=101.0) is False
    assert ef.is_echo("opening calendar for tomorrow.", now=110.0) is False

    # Live loop filters self-echo utterance and executes real utterance
    utterances = iter([b"FRAME_ECHO", b"FRAME_REAL"])
    seq = iter(["I am ready to help.", "What is the time?"])
    cfg = ShellConfig()
    cfg.voice.sfx_enabled = False
    cfg.safety.local_only = False
    runner = SidrAgentRunner(data_dir=tmp_path, config=cfg)

    stt_mock = SttManager(
        preferred_backend="auto",
        local_hook=lambda _pcm, _lang, _cb: next(seq),
    )
    tts_mock = TtsManager(
        preferred_backend="auto",
        cloud_hook=lambda _t, _v, _s: b"RIFF",
        play_hook=lambda _b: None,
        local_only=False,
        allow_cloud_voice=True,
        which_fn=lambda _n: None,
    )
    orch = VoiceSessionOrchestrator(
        config=cfg,
        data_dir=tmp_path,
        runner=runner,
        stt=stt_mock,
        tts=tts_mock,
        emit_fn=lambda k, **kw: {"type": k, **kw},
    )
    orch.echo_filter.record("I am ready to help.")

    # Swap run_push_to_talk_turn model via monkey-free fast runner call override
    seen_prompts: list[str] = []
    orig_run = runner.run_turn

    def _fast_turn(req: Any, **_kw: Any) -> dict[str, Any]:
        seen_prompts.append(req.prompt)
        req.model_override = TestModel(custom_output_text="It is noon.", call_tools=[])
        return orig_run(req, emit_stdout=False)

    runner.run_turn = _fast_turn  # type: ignore[method-assign]
    turns = orch.run_live_cycle(utterances_pcm=utterances, speak_reply=True, max_turns=4)
    assert len(turns) == 1
    assert seen_prompts == ["What is the time?"]
    assert stt_mock.is_model_loaded is False
