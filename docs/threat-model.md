# Threat Model & Action Risk Policy

> **Full AI Security Specification & Adversarial Test Results:** see [docs/AI_SECURITY.md](AI_SECURITY.md).

## 1. Security Posture

An AI-native desktop shell has broad visibility into windows, files, and system controls. `ai-native-shell` enforces **local-first privacy** and **least-privilege execution** by default:

- **No Implicit Exfiltration**: Screen context, window titles, clipboard data, and local file metadata stay on-device unless explicitly exported by the user.
- **No Unbounded Shell Execution**: The UI (`shell/`) and AI layer never pass raw LLM output directly to `sh -c` or `hyprctl`. All actions map to typed, schema-validated handlers.
- **Human-in-the-Loop for State Changes**: Mutating or privileged actions require explicit confirmation proportional to their blast radius.

## 2. Four-Tier Action Risk Model

| Tier | Classification | Examples | Execution Policy |
| :--- | :--- | :--- | :--- |
| **Tier 0** | **Read-Only** | Query active workspace/window, read PipeWire volume, inspect `NetworkManager` state, list files, check system metrics | Allowed automatically when context feature is enabled; logged in session trace |
| **Tier 1** | **Reversible** | Switch workspace, focus/move window, toggle floating, adjust volume/mute, launch a known desktop app, copy text | Allowed via typed IPC handlers; reversible and rate-limited |
| **Tier 2** | **Impactful** | Close application windows, modify user config files, kill user processes, alter network connections, batch file moves | Requires explicit user confirmation in UI before execution; writes audit entry |
| **Tier 3** | **Destructive / Privileged** | Delete files permanently, `sudo`/Polkit privilege escalation, `pacman` package mutations, systemd system-unit changes, poweroff/reboot | Blocked from autonomous execution; requires explicit out-of-band user confirmation and native Polkit authentication |

## 3. UI & IPC Boundaries

- **QML Layer (`shell/`)**: Unprivileged Wayland client; communicates with `services/` strictly through structured messages.
- **Service Layer (`services/`)**: Validates all requests against strict schemas (`ai_shell.config` and future action schemas), rejects unknown verbs, and enforces Tier 0–3 gates.
- **Desktop Fallback**: Existing KDE Plasma (`plasmalogin.service`) and baseline Hyprland utilities remain intact for recovery.
