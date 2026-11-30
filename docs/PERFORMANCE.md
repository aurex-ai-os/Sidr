# Performance & Resource Benchmarks

> All figures below are real measurements collected on the reference host using [`scripts/bench.sh`](../scripts/bench.sh). No synthetic targets are reported as measured results.

---

## 1. Reference Environment

| Property | Measured Value (`scripts/bench.sh`) |
| :--- | :--- |
| **Date** | `2026-11-30T11:54:57+05:30` |
| **OS / Kernel** | `Linux 7.3.6-3-garuda x86_64 GNU/Linux` (Garuda Linux) |
| **CPU** | `12th Gen Intel(R) Core(TM) i7-12700F` |
| **Memory** | `31Gi` |
| **GPU / Driver** | `NVIDIA GeForce RTX 3050, 620.73.04` |
| **Compositor / Shell** | `Hyprland v0.57.2`, `Quickshell 0.3.2` |
| **Git Commit Measured** | `cb2a37b` (`bench.sh` updated to query `pgrep -xo quickshell`) |

---

## 2. Measured Process Memory & Idle Overhead

| Process | Idle Count | Measured RSS (`MiB`) | Notes |
| :--- | :--- | :--- | :--- |
| **Quickshell Shell (`PID 1227`)** | `1` persistent compositor client | `573.8 MiB` | Hosts panel, dock, notch, notifications, OSD, launcher, and QML textures/avatars |
| **Sidr AI Python Runtime (`sidr_ai`)** | `0` processes when idle | `0.0 MiB` | Executed strictly on-demand via `scripts/sidr` and exits after each turn/event |
| **Optional OmniRoute Daemon (`3 proc`)** | `3` processes (when enabled) | `691.2 MiB` | Optional local Node router (`http://127.0.0.1:20128/v1`); not required for direct API keys, Ollama, or offline mode |

---

## 3. Measured Command & IPC Latencies

| Operation | Average | Min | Max | Samples | What Was Measured |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`sidr --help` (cold Python CLI)** | `497 ms` | `481 ms` | `515 ms` | `5` | Interpreter startup + module import + argparse help |
| **`sidr ask --provider offline`** | `547 ms` | `528 ms` | `572 ms` | `5` | Full CLI boot + local hardware/session diagnostics + response emit |
| **Sidr Scout `--files` (`$HOME`)** | `77 ms` | `75 ms` | `80 ms` | `3` | `spotlight-search.py` index/query JSON serialization against user `$HOME` |
| **Sidr Scout `--fx` cache lookup** | `62 ms` | `57 ms` | `69 ms` | `5` | `spotlight-search.py` cached currency lookup |
| **`./install.sh --dry-run`** | `90 ms` | `71 ms` | `116 ms` | `3` | Distro detection, dependency plan formatting, symlink plan check |
| **IPC open + close Sidr Scout** | `97 ms` | `92 ms` | `101 ms` | `3` | `quickshell ipc call shell openLauncher` + `closeLauncher` round-trip |
| **IPC open + close Mission Control** | `98 ms` | `95 ms` | `100 ms` | `3` | `quickshell ipc call shell openOverview` + `closeOverview` round-trip |

---

## 4. Known Performance Notes & Constraints

- **Python CLI Cold Start (`~500 ms`)**: Each `sidr ask` spawns a fresh Python interpreter (`0 MiB` idle overhead trade-off). Switching to a Unix socket daemon would reduce per-call startup latency at the cost of persistent Python RSS (`~35-60 MiB`), tracked as an unimplemented future optimization.
- **Quickshell RSS (`~574 MiB`)**: Driven by loaded Qt 6 SceneGraph textures, QML modules, and embedded Mochi animations. Low-spec profiles can disable blur (`glass_blur_radius = 0`) and heavy animations (`enable_animations = false`) via `~/.config/ai-native-shell/config.json`.
- **Reproducing**: Run `./scripts/bench.sh` inside an active Hyprland + Quickshell session after editing QML or Python startup paths.
