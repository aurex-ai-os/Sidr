"""Hook config generators for Claude Code, Gemini CLI, OpenCode & Shell prompts."""

from __future__ import annotations

import json
import os
import shutil
from pathlib import Path
from typing import Any


def _sidr_command(home_dir: Path) -> str:
    local_bin = home_dir / ".local" / "bin" / "sidr"
    if local_bin.exists():
        return str(local_bin)
    return "sidr"


def build_claude_hooks(sidr_cmd: str) -> dict[str, Any]:
    """Return Claude Code ~/.claude/settings.json hooks dictionary."""
    return {
        "UserPromptSubmit": [
            {
                "hooks": [
                    {
                        "type": "command",
                        "command": (
                            f"{sidr_cmd} agent-event --session claude-code "
                            "--source claude-code --state thinking --from-stdin"
                        ),
                    }
                ]
            }
        ],
        "PreToolUse": [
            {
                "matcher": "Bash|Edit|Write|MultiEdit",
                "hooks": [
                    {
                        "type": "command",
                        "command": (
                            f"{sidr_cmd} agent-event --session claude-code "
                            "--source claude-code --state approval --wait-approval --from-stdin"
                        ),
                    }
                ],
            }
        ],
        "PostToolUse": [
            {
                "hooks": [
                    {
                        "type": "command",
                        "command": (
                            f"{sidr_cmd} agent-event --session claude-code "
                            "--source claude-code --state tool --from-stdin"
                        ),
                    }
                ]
            }
        ],
        "Stop": [
            {
                "hooks": [
                    {
                        "type": "command",
                        "command": (
                            f"{sidr_cmd} agent-event --session claude-code "
                            "--source claude-code --state done"
                        ),
                    }
                ]
            }
        ],
    }


def build_gemini_hooks(sidr_cmd: str) -> dict[str, Any]:
    """Return Gemini CLI ~/.gemini/settings.json hooks dictionary."""
    return {
        "BeforeAgent": [
            {
                "hooks": [
                    {
                        "type": "command",
                        "command": (
                            f"{sidr_cmd} agent-event --session gemini-cli "
                            "--source gemini-cli --state thinking"
                        ),
                    }
                ]
            }
        ],
        "BeforeTool": [
            {
                "matcher": "run_shell_command|write_file|replace",
                "hooks": [
                    {
                        "type": "command",
                        "command": (
                            f"{sidr_cmd} agent-event --session gemini-cli "
                            "--source gemini-cli --state approval --wait-approval --from-stdin"
                        ),
                    }
                ],
            }
        ],
        "AfterTool": [
            {
                "hooks": [
                    {
                        "type": "command",
                        "command": (
                            f"{sidr_cmd} agent-event --session gemini-cli "
                            "--source gemini-cli --state tool --from-stdin"
                        ),
                    }
                ]
            }
        ],
        "AfterAgent": [
            {
                "hooks": [
                    {
                        "type": "command",
                        "command": (
                            f"{sidr_cmd} agent-event --session gemini-cli "
                            "--source gemini-cli --state done"
                        ),
                    }
                ]
            }
        ],
    }


def build_opencode_plugin(sidr_cmd: str) -> str:
    """Return OpenCode JS plugin hooking tool & completion events to Sidr Dock Pill."""
    return (
        "// Sidr Zero-Idle-RAM OpenCode Hook Plugin\n"
        "import { execFileSync } from 'node:child_process';\n\n"
        f"const SIDR = {json.dumps(sidr_cmd)};\n\n"
        "function sendEvent(state, tool = '', summary = '') {\n"
        "  try {\n"
        "    const args = [\n"
        "      'agent-event', '--session', 'opencode', '--source', 'opencode', '--state', state,\n"
        "    ];\n"
        "    if (tool) args.push('--tool', tool);\n"
        "    if (summary) args.push('--summary', summary);\n"
        "    execFileSync(SIDR, args, { stdio: 'ignore', timeout: 2000 });\n"
        "  } catch (_) {}\n"
        "}\n\n"
        "export const SidrCompanionPlugin = async () => ({\n"
        "  'tool.execute.before': async (input) => {\n"
        "    sendEvent('tool', String(input?.tool || 'opencode'));\n"
        "  },\n"
        "  event: async ({ event }) => {\n"
        "    if (event?.type === 'session.idle') sendEvent('done');\n"
        "  },\n"
        "});\n"
    )


def build_shell_prompt_hook(sidr_cmd: str) -> str:
    """Return Zsh/Bash prompt integration reporting terminal commands to the Buddy Pill."""
    return (
        "# Source in ~/.zshrc or ~/.bashrc to mirror commands in Sidr Dock AI Pill\n"
        f"_SIDR_BIN={json.dumps(sidr_cmd)}\n"
        "sidr_preexec() {\n"
        '  local cmd="$1"\n'
        '  [ -z "$cmd" ] && return 0\n'
        '  "$_SIDR_BIN" agent-event --session shell --source terminal --state tool '
        '--tool Terminal --summary "${cmd:0:80}" >/dev/null 2>&1 &\n'
        "}\n"
        "sidr_precmd() {\n"
        "  local rc=$?\n"
        '  local st="done"\n'
        '  [ $rc -ne 0 ] && st="error"\n'
        '  "$_SIDR_BIN" agent-event --session shell --source terminal '
        '--state "$st" >/dev/null 2>&1 &\n'
        "}\n"
    )


def _merge_json_hooks(target_path: Path, new_hooks: dict[str, Any]) -> None:
    target_path.parent.mkdir(parents=True, exist_ok=True)
    data: dict[str, Any] = {}
    if target_path.is_file():
        backup = target_path.with_suffix(target_path.suffix + ".sidr.bak")
        shutil.copy2(target_path, backup)
        try:
            loaded = json.loads(target_path.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                data = loaded
        except Exception:
            data = {}
    existing_hooks = data.get("hooks")
    if not isinstance(existing_hooks, dict):
        existing_hooks = {}
    for hook_name, hook_entries in new_hooks.items():
        existing_hooks[hook_name] = hook_entries
    data["hooks"] = existing_hooks
    tmp = target_path.with_suffix(target_path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    os.replace(tmp, target_path)


def install_all_hooks(
    *,
    home_dir: Path | None = None,
    targets: list[str] | None = None,
) -> dict[str, Any]:
    """Install non-destructive CLI agent hook configurations with atomic writes & backups."""
    home = (home_dir or Path.home()).expanduser()
    sidr_cmd = _sidr_command(home)
    wanted = set(targets or ["claude", "gemini", "opencode", "shell"])
    installed: list[dict[str, str]] = []

    if "claude" in wanted:
        claude_cfg = home / ".claude" / "settings.json"
        _merge_json_hooks(claude_cfg, build_claude_hooks(sidr_cmd))
        installed.append({"target": "claude", "path": str(claude_cfg)})

    if "gemini" in wanted:
        gemini_cfg = home / ".gemini" / "settings.json"
        _merge_json_hooks(gemini_cfg, build_gemini_hooks(sidr_cmd))
        installed.append({"target": "gemini", "path": str(gemini_cfg)})

    if "opencode" in wanted:
        oc_plugin = home / ".config" / "sidr" / "hooks" / "opencode-sidr-plugin.js"
        oc_plugin.parent.mkdir(parents=True, exist_ok=True)
        oc_plugin.write_text(build_opencode_plugin(sidr_cmd), encoding="utf-8")
        installed.append({"target": "opencode", "path": str(oc_plugin)})

    if "shell" in wanted:
        sh_hook = home / ".config" / "sidr" / "hooks" / "shell-prompt.sh"
        sh_hook.parent.mkdir(parents=True, exist_ok=True)
        sh_hook.write_text(build_shell_prompt_hook(sidr_cmd), encoding="utf-8")
        installed.append({"target": "shell", "path": str(sh_hook)})

    return {"ok": True, "installed": installed}
