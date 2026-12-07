# Performance & Resource Benchmarks

> All figures below are real, repeatable measurements collected on the reference host (`./scripts/bench.sh` for the 2026-11-30 baseline and direct Python `os.wait4` / `ps` / SQLite file measurements on 2026-12-06). No synthetic targets are reported as measured results.

---

## 1. Reference Environment

| Property | Measured Value (Phase 12 Snapshot) |
| :--- | :--- |
| **Date** | `2026-12-06T13:27:01+05:30` |
| **OS / Kernel** | `Linux 7.3.7-2-garuda x86_64 GNU/Linux` (Garuda Linux) |
| **CPU** | `12th Gen Intel(R) Core(TM) i7-12700F` |
| **Memory** | `31Gi` |
| **Compositor / Shell** | `Hyprland 0.57.2`, `Quickshell 0.3.2` |
| **Baseline Commit + Worktree** | `6fb006d` (+ Phase 12 changes) |

---

## 2. Measured Process Memory & Idle Overhead

| Process / Store | Idle Count | Measured Size / RSS | Notes |
| :--- | :--- | :--- | :--- |
| **Quickshell Shell (`PID 1096`)** | `1` persistent compositor client | `758.3 MiB` (`776544 KiB`) | Hosts panel, dock, notch, notifications, OSD, launcher, screen annotation overlay, and Qt6 SceneGraph textures (`573.8 MiB` on `2026-11-30` baseline commit `cb2a37b`) |
| **Sidr AI Python Runtime (`sidr_ai`)** | `0` processes when idle | `0.0 MiB` | Executed strictly on-demand via `scripts/sidr` (`bin/sidr`) and exits after each command/turn |
| **SQLite Databases (Live Host)** | `2` active DBs on host (`automation.db`, `tasks.db`) | `112.0 KiB` (`114688 B`) | On-disk WAL/SHM footprint (`40.0 KiB` DB + `32.0 KiB` SHM each; zero idle RAM) |
| **SQLite Databases (All 4 Initialized)** | `4` DBs (`memory.db`, `tasks.db`, `documents.db`, `automation.db`) | `550.5 KiB` (`563704 B`) | Measured immediately after initializing schemas + baseline rows across all 4 WAL/FTS5 stores |

---

## 3. Measured Command Latency & Peak RSS (2026-12-06, `n=5`)

Measured via POSIX `os.wait4` (`ru_maxrss`) and `time.perf_counter()` invoking `scripts/sidr`:

| Operation | Avg Latency | Min | Max | Peak RSS (`ru_maxrss`) | What Was Measured |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`scripts/sidr --help`** | `227.6 ms` | `223.4 ms` | `231.7 ms` | `47.8 MiB` (`48981 KiB`) | Cold Python 3.14 interpreter boot + module imports + `argparse` help |
| **`scripts/sidr ask --provider offline --prompt "status"`** | `287.3 ms` | `273.7 ms` | `303.6 ms` | `48.8 MiB` (`49974 KiB`) | Full CLI boot + local diagnostics + offline turn JSONL emit |
| **`scripts/sidr doctor`** | `1831.6 ms` | `1769.9 ms` | `1896.3 ms` | `86.8 MiB` (`88865 KiB`) | `ShellConfig` strict load + 4 SQLite WAL checks + `audit.jsonl` HMAC chain + `gdbus`/PipeWire probes |

### Historical `scripts/bench.sh` Subprocess & IPC Baseline (`2026-11-30`, commit `cb2a37b`, RTX 3050 / `Hyprland v0.57.2`)

| Operation | Average | Min | Max | Samples | What Was Measured |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Sidr Scout `--files` (`$HOME`)** | `77 ms` | `75 ms` | `80 ms` | `3` | `spotlight-search.py` index/query JSON serialization against user `$HOME` |
| **Sidr Scout `--fx` cache lookup** | `62 ms` | `57 ms` | `69 ms` | `5` | `spotlight-search.py` cached currency lookup |
| **`./install.sh --dry-run`** | `90 ms` | `71 ms` | `116 ms` | `3` | Distro detection, dependency plan formatting, symlink plan check |
| **IPC open + close Sidr Scout** | `97 ms` | `92 ms` | `101 ms` | `3` | `quickshell ipc call shell openLauncher` + `closeLauncher` round-trip |
| **IPC open + close Mission Control** | `98 ms` | `95 ms` | `100 ms` | `3` | `quickshell ipc call shell openOverview` + `closeOverview` round-trip |

---

## 4. Known Performance Notes & Constraints

- **Python CLI Cold Start (`~230–290 ms`)**: Each `sidr` invocation spawns an on-demand Python interpreter so idle Python RAM stays at `0.0 MiB`. Switching to a persistent Unix socket daemon remains an optional future optimization (`~48–87 MiB` resident trade-off).
- **`sidr doctor` Probe Latency (`~1.83 s`)**: Driven primarily by live `gdbus` XDG Desktop Portal introspection, `hyprctl`, and `pw-cli`/`pactl` subprocess probes alongside HMAC verification over `audit.jsonl`.
- **Quickshell RSS (`573.8–758.3 MiB`)**: Driven by loaded Qt 6 SceneGraph textures, QML modules, and embedded animations. Low-spec hosts can set `theme.reduced_motion: true`, `theme.potato_mode: true`, and `theme.blur_size: 1` in `~/.config/ai-native-shell/config.json`.
- **Reproducing**: Run `./scripts/bench.sh` inside Hyprland + Quickshell for compositor/Scout IPC benchmarks, or measure CLI latency/RSS via `scripts/sidr --help`, `scripts/sidr ask --provider offline --prompt "status"`, and `scripts/sidr doctor`.
