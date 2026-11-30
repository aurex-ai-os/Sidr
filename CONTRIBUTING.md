# Contributing to Sidr (`ai-native-shell`)

Welcome! This guide gets a new contributor from clone to running tests, launching the isolated shell, and opening clean pull requests.

---

## 1. Quick Start (5 Minutes)

### Clone & Health Check
```bash
git clone https://github.com/aurex-ai-os/Sidr.git
cd Sidr
./scripts/doctor.sh
```

### Set Up the Python Service Environment
```bash
cd services
python -m venv .venv
source .venv/bin/activate
pip install -e ".[ai]" pytest ruff mypy
cd ..
```

### Run All Automated Checks
```bash
PYTHONPATH=services:services/src services/.venv/bin/pytest -q
services/.venv/bin/ruff check services/src services/sidr_ai services/tests
services/.venv/bin/mypy services/src services/sidr_ai services/tests
bash -n install.sh scripts/*.sh scripts/sidr
```

### Launch Shell Changes Safely on Hyprland
```bash
./scripts/dev-shell.sh --replace
```

---

## 2. Repository Map

| Directory | Responsibility | Tooling |
| :--- | :--- | :--- |
| `shell/` | Quickshell QML desktop surfaces, notch, dock, Scout, settings | `qmllint`, `quickshell` |
| `services/sidr_ai/` | AI runtime, `SafetyBroker`, router, memory, conversations, skills, CLI | `pytest`, `ruff`, `mypy --strict` |
| `services/src/ai_shell/` | `ShellConfig` schema and `ActionTier` definitions | `pytest`, `ruff`, `mypy --strict` |
| `services/tests/` | Unit, security, adversarial, and integration test suites | `pytest` |
| `integrations/hyprland/` | Hyprland Lua configs, shaders, C++ `sidr-minimize` plugin, `spotlight-search.py` | `Hyprland --verify-config` |
| `scripts/` | `sidr` launcher, `doctor.sh`, `dev-shell.sh`, `bench.sh`, `open-settings.sh` | `bash -n` |
| `docs/` | Architecture, AI security, testing, installation matrix, benchmarks, ADRs | Markdown + Mermaid |

---

## 3. Coding & Pull Request Standards

1. **Maintain Safety Boundaries**: All AI actions touching files or shell commands must route through `SafetyBroker` (`services/sidr_ai/broker.py`). Never pass raw model text directly to `sh -c`.
2. **Honest Status Updates**: If you add or change a feature, update [`STATUS.md`](STATUS.md) using the actual verification tier (**Implemented**, **Unit-Tested**, **Integration-Tested**, **Desktop-Verified**, or **Unverified**). Do not claim clean-VM distro or desktop checks you did not run.
3. **Add Regression Tests**: Python changes under `services/` must include tests in `services/tests/` and pass `pytest`, `ruff check`, and `mypy --strict`.
4. **Keep Commit Scopes Focused**: Use Conventional Commit prefixes (`feat:`, `fix:`, `docs:`, `test:`, `ci:`, `refactor:`).

---

## 4. Troubleshooting Common Issues

| Symptom | Fix |
| :--- | :--- |
| `ModuleNotFoundError: No module named 'ai_shell'` | Run with `PYTHONPATH=services:services/src` or `pip install -e services`. |
| `quickshell` IPC fails (`No such target "shell"`) | Start a session instance first via `./scripts/dev-shell.sh --replace`. |
| `Hyprland --verify-config` reports missing plugin `.so` | Build the optional Genie plugin via `integrations/hyprland/plugins/sidr-minimize/build.sh` or rely on the fallback `special:minimized` workspace. |
| `sidr ask` returns Offline Diagnostics | No API key, Ollama server, or OmniRoute daemon was reachable; set keys in `~/.config/sidr/secrets.env` or start Ollama/OmniRoute. |
