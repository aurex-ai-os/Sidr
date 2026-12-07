"""PipeWire / PulseAudio device discovery and bounded in-memory audio capture."""

from __future__ import annotations

import contextlib
import importlib.util
import json
import os
import shutil
import subprocess
import threading
from collections import deque
from collections.abc import Callable, Iterable, Iterator, Mapping
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any, Literal

from sidr_ai.security.redaction import scrubbed_subprocess_env

SubprocessRunner = Callable[..., subprocess.CompletedProcess[str]]
DeviceKind = Literal["source", "sink"]


class CaptureBlockedError(PermissionError):
    """Raised when microphone capture is attempted while muted or disabled."""


@dataclass(slots=True)
class AudioDevice:
    """Normalized PipeWire/PulseAudio input source or output sink."""

    id: str
    name: str
    description: str
    kind: DeviceKind
    backend: str = "pipewire"
    is_default: bool = False
    state: str = ""

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(slots=True)
class AudioEnvironment:
    """Discovered PipeWire/PulseAudio backends and active audio devices."""

    backend: str = "unavailable"
    pw_cli_available: bool = False
    pw_record_available: bool = False
    pw_play_available: bool = False
    pactl_available: bool = False
    parecord_available: bool = False
    paplay_available: bool = False
    sounddevice_available: bool = False
    sources: list[AudioDevice] = field(default_factory=list)
    sinks: list[AudioDevice] = field(default_factory=list)
    default_source: str = ""
    default_sink: str = ""
    error: str = ""

    @property
    def ready_for_capture(self) -> bool:
        return (
            self.pw_record_available
            or self.parecord_available
            or self.sounddevice_available
        )

    @property
    def ready_for_playback(self) -> bool:
        return self.pw_play_available or self.paplay_available or self.sounddevice_available

    def to_dict(self) -> dict[str, Any]:
        data = asdict(self)
        data["ready_for_capture"] = self.ready_for_capture
        data["ready_for_playback"] = self.ready_for_playback
        return data


def _run_audio_cmd(
    cmd: list[str],
    *,
    timeout_s: float = 2.0,
    runner: SubprocessRunner | None = None,
    env: Mapping[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    clean_env = scrubbed_subprocess_env(dict(env) if env is not None else None)
    fn = runner if runner is not None else subprocess.run
    return fn(cmd, capture_output=True, text=True, timeout=timeout_s, check=False, env=clean_env)


def _parse_pactl_json(
    raw_json: str, *, kind: DeviceKind, default_name: str
) -> list[AudioDevice]:
    try:
        parsed = json.loads(raw_json)
    except json.JSONDecodeError:
        return []
    if not isinstance(parsed, list):
        return []
    devices: list[AudioDevice] = []
    for item in parsed:
        if not isinstance(item, Mapping):
            continue
        name = str(item.get("name", "")).strip()
        if not name:
            continue
        # Skip monitor sources when listing capture microphones unless no others exist
        if kind == "source" and ".monitor" in name:
            continue
        desc = str(item.get("description") or name).strip()
        idx = str(item.get("index", name))
        state = str(item.get("state", "")).strip()
        devices.append(
            AudioDevice(
                id=idx,
                name=name,
                description=desc,
                kind=kind,
                backend="pipewire",
                is_default=(name == default_name),
                state=state,
            )
        )
    return devices


def _parse_pactl_short(raw_text: str, *, kind: DeviceKind, default_name: str) -> list[AudioDevice]:
    devices: list[AudioDevice] = []
    for line in raw_text.splitlines():
        parts = line.split("\t")
        if len(parts) < 2:
            continue
        idx, name = parts[0].strip(), parts[1].strip()
        if not name or (kind == "source" and ".monitor" in name):
            continue
        state = parts[-1].strip() if len(parts) >= 4 else ""
        devices.append(
            AudioDevice(
                id=idx,
                name=name,
                description=name,
                kind=kind,
                backend="pulseaudio",
                is_default=(name == default_name),
                state=state,
            )
        )
    return devices


def discover_audio_devices(
    *,
    env: Mapping[str, str] | None = None,
    which_fn: Callable[[str], str | None] | None = None,
    runner: SubprocessRunner | None = None,
    sounddevice_installed: bool | None = None,
) -> AudioEnvironment:
    """Discover PipeWire/PulseAudio microphones and speakers cleanly without raising."""
    active_env = env if env is not None else os.environ
    finder = which_fn if which_fn is not None else shutil.which

    pw_cli = finder("pw-cli")
    pw_record = finder("pw-record")
    pw_play = finder("pw-play")
    pactl = finder("pactl")
    parecord = finder("parecord")
    paplay = finder("paplay")
    has_sd = (
        sounddevice_installed
        if sounddevice_installed is not None
        else importlib.util.find_spec("sounddevice") is not None
    )

    backend = "unavailable"
    if pw_cli or pw_record or pw_play:
        backend = "pipewire"
    elif pactl or parecord or paplay:
        backend = "pulseaudio"
    elif has_sd:
        backend = "sounddevice"

    audio_env = AudioEnvironment(
        backend=backend,
        pw_cli_available=bool(pw_cli),
        pw_record_available=bool(pw_record),
        pw_play_available=bool(pw_play),
        pactl_available=bool(pactl),
        parecord_available=bool(parecord),
        paplay_available=bool(paplay),
        sounddevice_available=has_sd,
    )
    if not pactl:
        if backend == "unavailable":
            audio_env.error = "No PipeWire/PulseAudio tools (`pactl`/`pw-record`) found"
        return audio_env

    default_source = ""
    default_sink = ""
    try:
        info_proc = _run_audio_cmd([pactl, "info"], runner=runner, env=active_env)
        if info_proc.returncode == 0:
            for line in (info_proc.stdout or "").splitlines():
                if line.startswith("Default Source:"):
                    default_source = line.split(":", 1)[1].strip()
                elif line.startswith("Default Sink:"):
                    default_sink = line.split(":", 1)[1].strip()
        else:
            err = (info_proc.stderr or info_proc.stdout or "pactl info failed").strip()
            audio_env.error = err
    except Exception as exc:
        audio_env.error = f"pactl probe failed: {exc}"
        return audio_env

    audio_env.default_source = default_source
    audio_env.default_sink = default_sink

    for kind, plural, attr in (
        ("source", "sources", "sources"),
        ("sink", "sinks", "sinks"),
    ):
        kind_lit: DeviceKind = "source" if kind == "source" else "sink"
        devices: list[AudioDevice] = []
        try:
            proc_json = _run_audio_cmd(
                [pactl, "-f", "json", "list", plural], runner=runner, env=active_env
            )
            if proc_json.returncode == 0 and (proc_json.stdout or "").strip().startswith("["):
                devices = _parse_pactl_json(
                    proc_json.stdout, kind=kind_lit, default_name=(
                        default_source if kind == "source" else default_sink
                    )
                )
            if not devices:
                proc_short = _run_audio_cmd(
                    [pactl, "list", "short", plural], runner=runner, env=active_env
                )
                if proc_short.returncode == 0:
                    devices = _parse_pactl_short(
                        proc_short.stdout,
                        kind=kind_lit,
                        default_name=(default_source if kind == "source" else default_sink),
                    )
        except Exception as exc:
            if not audio_env.error:
                audio_env.error = str(exc)
        setattr(audio_env, attr, devices)

    return audio_env


def write_pcm_to_wav(pcm_bytes: bytes, wav_path: Path, *, sample_rate: int = 16000) -> Path:
    """Write raw 16-bit mono PCM bytes to a WAV file (caller controls cleanup)."""
    import wave

    with wave.open(str(wav_path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(pcm_bytes)
    return wav_path


class AudioCaptureStream:
    """Bounded in-memory microphone capture respecting mute/disable state."""

    def __init__(
        self,
        *,
        enabled: bool = True,
        muted: bool = False,
        device: str = "default",
        sample_rate: int = 16000,
        frame_ms: int = 30,
        max_queue_frames: int = 400,
        which_fn: Callable[[str], str | None] | None = None,
        popen_fn: Callable[..., subprocess.Popen[bytes]] | None = None,
        injected_frames: Iterable[bytes] | None = None,
    ) -> None:
        self.enabled = enabled
        self.muted = muted
        self.device = device.strip() or "default"
        self.sample_rate = sample_rate
        self.frame_ms = frame_ms
        self.frame_bytes = int(sample_rate * (frame_ms / 1000.0)) * 2  # s16le mono
        self.queue: deque[bytes] = deque(maxlen=max_queue_frames)
        self._which = which_fn if which_fn is not None else shutil.which
        self._popen = popen_fn if popen_fn is not None else subprocess.Popen
        self._injected_frames = list(injected_frames) if injected_frames is not None else None
        self._proc: subprocess.Popen[bytes] | None = None
        self._lock = threading.Lock()
        self._stopped = False

    def assert_permitted(self) -> None:
        if not self.enabled:
            raise CaptureBlockedError("Voice pipeline is disabled (`voice.enabled=false`).")
        if self.muted:
            raise CaptureBlockedError("Microphone is muted (`voice.muted=true`).")

    def build_record_command(self) -> list[str]:
        pw_rec = self._which("pw-record")
        if pw_rec:
            cmd = [
                pw_rec,
                "--format",
                "s16",
                "--rate",
                str(self.sample_rate),
                "--channels",
                "1",
            ]
            if self.device != "default":
                cmd.extend(["--target", self.device])
            cmd.append("-")
            return cmd
        pa_rec = self._which("parecord")
        if pa_rec:
            cmd = [
                pa_rec,
                "--raw",
                "--format=s16le",
                f"--rate={self.sample_rate}",
                "--channels=1",
            ]
            if self.device != "default":
                cmd.extend([f"--device={self.device}"])
            return cmd
        raise RuntimeError(
            "No PipeWire/PulseAudio capture utility found (need `pw-record` or `parecord`)."
        )

    def iter_frames(self, *, max_frames: int = 330) -> Iterator[bytes]:
        """Yield fixed-size s16le mono frames cleanly without touching disk."""
        self.assert_permitted()
        if self._injected_frames is not None:
            for idx, frame in enumerate(self._injected_frames):
                if self._stopped or idx >= max_frames:
                    break
                self.assert_permitted()
                self.queue.append(frame)
                yield frame
            return

        cmd = self.build_record_command()
        clean_env = scrubbed_subprocess_env()
        proc = self._popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            env=clean_env,
        )
        with self._lock:
            self._proc = proc
        count = 0
        try:
            stdout = proc.stdout
            if stdout is None:
                return
            while not self._stopped and count < max_frames:
                self.assert_permitted()
                chunk = stdout.read(self.frame_bytes)
                if not chunk:
                    break
                self.queue.append(chunk)
                count += 1
                yield chunk
        finally:
            self.stop()

    def stop(self) -> None:
        self._stopped = True
        with self._lock:
            proc = self._proc
            self._proc = None
        if proc is not None:
            try:
                if proc.poll() is None:
                    proc.terminate()
                    proc.wait(timeout=0.05)
            except Exception:
                with contextlib.suppress(Exception):
                    proc.kill()
