# Local-First Voice Pipeline (`services/sidr_ai/voice/`)

> Voice in Sidr is strictly an input/output transport layered in front of `SidrAgentRunner`, `SafetyBroker`, `EmergencyStopLatch`, and `ShellConfig.safety.local_only`. Heavy speech models stay unloaded when idle to protect the 8 GB RAM ceiling.

## 1. Subsystem Modules

| Module | Responsibility |
| :--- | :--- |
| `input.py` | Discovers PipeWire/PulseAudio sources and sinks (`pactl` / `pw-cli` with graceful fallback), streams fixed 16 kHz s16le mono frames into a bounded `collections.deque` via `pw-record` / `parecord`, enforces `voice.enabled` & `voice.muted`, and avoids persisting mic audio to disk. |
| `vad.py` | Pure-Python CPU energy/RMS + optional external WebRTC/Silero hook detecting utterance onset (`speech_start`), silence end-of-utterance (`speech_end`), and sustained user speech barge-in during TTS (`check_barge_in`). |
| `stt.py` | Pluggable local-first STT (`whisper.cpp`, `faster-whisper`, `vosk`) with on-demand loading, automatic idle release (`idle_unload_s`), and strict blocking of hosted STT unless `safety.local_only=false` and `voice.allow_cloud_voice=true`. |
| `tts.py` | Pluggable local-first TTS (`piper`, `espeak-ng`, `spd-say`, chunked `pw-play`/`paplay`) with sentence chunking, strict cloud blocking, and immediate (`<100ms`) process termination on `interrupt()` or `EmergencyStopLatch`. |
| `session.py` | Push-to-talk orchestrator (`idle` -> `listening` -> `transcribing` -> `thinking` -> `speaking` / `interrupted`) supporting optional wake-word gating, routing every final transcript through `SidrAgentRunner.run_turn()`, and emitting `voice.*` JSONL events. |

## 2. Config & Safety Enforcement

Defaults (`ShellConfig.voice`):
- `enabled = true`, `muted = false`
- `stt_backend = "auto"`, `tts_backend = "auto"`
- `tts_voice = ""`, `tts_speed = 1.0`
- `input_device = "default"`, `output_device = "default"`
- `allow_cloud_voice = false`
- `wake_word_enabled = false`
- `idle_unload_s = 30.0`

Policy guarantees:
- **Zero Approval Bypass**: Spoken requests run `SidrAgentRunner.run_turn()`, so Tier 1/2 tools queue deferred HMAC approvals (`approval_required`) and never execute silently.
- **`local_only` & `allow_cloud_voice`**: Hosted STT/TTS backends are rejected whenever `safety.local_only=true` or `voice.allow_cloud_voice=false`.
- **Microphone Mute & Kill Switch**: `voice.muted=true` blocks `AudioCaptureStream` and PTT sessions; `EmergencyStopLatch` (`sidr stop`) halts capture, STT, agent execution, and TTS playback immediately.

## 3. CLI & Shell HUD Controls

- **CLI (`sidr voice`)**:
  - `sidr voice status` — inspect `VoiceConfig`, discovered audio backends, STT loaded state, and emergency stop status.
  - `sidr voice devices` — list PipeWire/PulseAudio sources and sinks.
  - `sidr voice ptt [--provider ...] [--text "..."] [--no-speak]` — run a push-to-talk voice turn.
  - `sidr voice say --text "..." [--voice ...] [--speed ...]` — speak policy-gated TTS.
  - `sidr voice stop` — immediately interrupt active voice recording or TTS speech playback.
- **UI (`AiDockPill.qml` & `SettingsWindow.qml`)**:
  - `AiDockPill.qml` shows a live privacy badge (`Listening · Stop` / `Transcribing · Stop` / `Speaking · Stop`), a Push-to-Talk quick button (`🎙` / `🔇`), and one-click `sidr voice stop`.
  - `SettingsWindow.qml` exposes Voice Enable, Microphone Mute Lock, Allow Cloud Voice, Wake-Word toggle, STT/TTS backend selectors, and TTS Speed slider via `ConfigStore.qml`.
