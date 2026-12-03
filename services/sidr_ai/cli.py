"""On-demand CLI entrypoints: ask, approve, agent-event, providers, schedule-template."""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

from .agent import AgentRequest, SidrAgentRunner
from .broker import SafetyBroker
from .conversations import ConversationStore
from .events import emit_event
from .exe_heal import emit_exe_diagnostic_event
from .hooks import install_all_hooks
from .omniroute import (
    get_status as omniroute_status,
)
from .omniroute import (
    install_and_setup as omniroute_install,
)
from .omniroute import (
    start_service as omniroute_start,
)
from .omniroute import (
    stop_service as omniroute_stop,
)
from .router import ProviderRouter
from .webapp import handle_webapp_args, register_webapp_subparser

AGENT_STATE_PATH = Path.home() / ".local" / "share" / "sidr" / "agent-state.json"
SHELL_QML_PATH = Path.home() / "projects" / "ai-native-shell" / "shell" / "shell.qml"


def _dispatch_quickshell_event(payload: dict[str, Any]) -> bool:
    """Push agent state to live Quickshell IpcHandler if running (silent no-op otherwise)."""
    shell_qml = SHELL_QML_PATH
    if not shell_qml.is_file():
        return False
    encoded = json.dumps(payload, ensure_ascii=False)
    try:
        res = subprocess.run(
            [
                "quickshell",
                "ipc",
                "-p",
                str(shell_qml),
                "call",
                "shell",
                "handleAiAgentEvent",
                encoded,
            ],
            capture_output=True,
            text=True,
            timeout=1.5,
            check=False,
        )
        return res.returncode == 0
    except Exception:
        return False


def cmd_ask(args: argparse.Namespace) -> int:
    ctx: dict[str, Any] = {}
    if args.context_json:
        try:
            ctx = json.loads(args.context_json)
        except json.JSONDecodeError:
            ctx = {}
    runner = SidrAgentRunner(strictness=args.strictness, memory_paused=args.memory_paused)
    req = AgentRequest(
        prompt=args.prompt,
        provider=args.provider,
        model=args.model,
        strictness=args.strictness,
        memory_paused=args.memory_paused,
        context=ctx,
        conversation_id=getattr(args, "conversation", "") or "",
    )
    res = runner.run_turn(req, emit_stdout=True)
    return 0 if res.get("ok") else 1


def cmd_approve(args: argparse.Namespace) -> int:
    runner = SidrAgentRunner(strictness=args.strictness)
    approve = args.decision.lower() == "approve"
    emit_event("thinking", provider="broker", model="4-tier-safety")
    res = runner.resume_deferred(args.request_id, approve=approve, emit_stdout=True)
    if res.get("ok"):
        if not res.get("deferred"):
            # Clear pending approval badge in Dock AI Pill only once no chained approval remains
            _dispatch_quickshell_event(
                {"state": "idle", "source": "broker", "request_id": args.request_id}
            )
        return 0
    return 1


def _read_hook_stdin() -> dict[str, Any]:
    if sys.stdin.isatty():
        return {}
    try:
        raw = sys.stdin.read().strip()
        if not raw:
            return {}
        parsed = json.loads(raw)
        return parsed if isinstance(parsed, dict) else {}
    except Exception:
        return {}


def cmd_agent_event(args: argparse.Namespace) -> int:
    stdin_obj = _read_hook_stdin() if getattr(args, "from_stdin", False) else {}
    tool = args.tool or str(stdin_obj.get("tool_name") or stdin_obj.get("tool") or "")
    tool_input = (
        stdin_obj.get("tool_input") if isinstance(stdin_obj.get("tool_input"), dict) else {}
    )
    summary = args.summary
    if not summary and tool_input:
        summary = str(
            tool_input.get("command")
            or tool_input.get("file_path")
            or tool_input.get("path")
            or tool
        )[:160]
    diff_preview = getattr(args, "diff_preview", "") or ""
    if not diff_preview and tool_input:
        diff_preview = str(
            tool_input.get("content")
            or tool_input.get("new_string")
            or tool_input.get("command")
            or ""
        )[:280]

    session_id = getattr(args, "session", "") or str(stdin_obj.get("session_id") or args.source)
    request_id = args.request_id

    broker = SafetyBroker()
    if getattr(args, "wait_approval", False):
        req = broker.queue_approval(
            tool_name=tool or args.source,
            args={"external_hook": True, "source": args.source, "session": session_id},
            summary=summary or f"{args.source}: {tool or 'tool'}",
            diff_preview=diff_preview,
        )
        request_id = req.request_id
        args.state = "approval"

    payload: dict[str, Any] = {
        "session": session_id,
        "state": args.state,
        "source": args.source,
        "tool": tool,
        "summary": summary,
        "diff_preview": diff_preview,
        "request_id": request_id,
        "tier": args.tier,
        "ts": time.time(),
    }
    AGENT_STATE_PATH.parent.mkdir(parents=True, exist_ok=True)
    tmp = AGENT_STATE_PATH.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    os.replace(tmp, AGENT_STATE_PATH)

    ipc_ok = _dispatch_quickshell_event(payload)

    if getattr(args, "wait_approval", False):
        deadline = time.monotonic() + max(1.0, float(getattr(args, "timeout", 120.0)))
        while time.monotonic() < deadline:
            loaded = broker.load_request(request_id)
            if loaded and loaded.status != "pending":
                approved = loaded.status in ("approved", "executed")
                print(
                    json.dumps(
                        {
                            "ok": approved,
                            "decision": loaded.status,
                            "request_id": request_id,
                            "ipc_delivered": ipc_ok,
                        },
                        ensure_ascii=False,
                    )
                )
                return 0 if approved else 2
            time.sleep(0.15)
        broker.resolve_approval(request_id, approve=False)
        print(
            json.dumps(
                {"ok": False, "decision": "timeout", "request_id": request_id},
                ensure_ascii=False,
            )
        )
        return 2

    print(json.dumps({"ok": True, "ipc_delivered": ipc_ok, **payload}, ensure_ascii=False))
    return 0


def cmd_hooks(args: argparse.Namespace) -> int:
    if args.hooks_action == "install":
        targets = (
            [t.strip() for t in args.targets.split(",") if t.strip()] if args.targets else None
        )
        res = install_all_hooks(targets=targets)
        print(json.dumps(res, ensure_ascii=False))
        return 0
    return 1


def cmd_providers(_args: argparse.Namespace) -> int:
    router = ProviderRouter()
    print(json.dumps(router.probe_all(), ensure_ascii=False))
    return 0


def cmd_schedule_template(args: argparse.Namespace) -> int:
    import re

    safe_name = re.sub(r"[^a-zA-Z0-9_-]+", "-", args.name.strip().lower()).strip("-") or "daily"
    unit_dir = Path.home() / ".config" / "systemd" / "user"
    unit_dir.mkdir(parents=True, exist_ok=True)
    service_path = unit_dir / f"sidr-ai-{safe_name}.service"
    timer_path = unit_dir / f"sidr-ai-{safe_name}.timer"
    repo_services = Path(__file__).resolve().parents[1]
    venv_py = repo_services / ".venv" / "bin" / "python"
    py_exec = str(venv_py) if venv_py.is_file() else "/usr/bin/python3"

    service_txt = (
        "[Unit]\n"
        f"Description=Sidr Zero-RAM Scheduled AI Task ({safe_name})\n\n"
        "[Service]\n"
        "Type=oneshot\n"
        f"Environment=PYTHONPATH={repo_services}:{repo_services / 'src'}\n"
        f"ExecStart={py_exec} -m sidr_ai ask --prompt {json.dumps(args.prompt)}\n"
    )
    timer_txt = (
        "[Unit]\n"
        f"Description=Schedule for Sidr AI Task ({safe_name})\n\n"
        "[Timer]\n"
        f"OnCalendar={args.calendar}\n"
        "Persistent=true\n\n"
        "[Install]\n"
        "WantedBy=timers.target\n"
    )
    service_path.write_text(service_txt, encoding="utf-8")
    timer_path.write_text(timer_txt, encoding="utf-8")
    enabled = False
    enable_err = ""
    if getattr(args, "enable", False):
        subprocess.run(["systemctl", "--user", "daemon-reload"], capture_output=True, check=False)
        res = subprocess.run(
            ["systemctl", "--user", "enable", "--now", timer_path.name],
            capture_output=True,
            text=True,
            check=False,
        )
        enabled = res.returncode == 0
        enable_err = res.stderr.strip()

    print(
        json.dumps(
            {
                "ok": True,
                "service": str(service_path),
                "timer": str(timer_path),
                "enabled": enabled,
                "error": enable_err,
                "enable_cmd": f"systemctl --user enable --now {timer_path.name}",
            },
            ensure_ascii=False,
        )
    )
    return 0


def cmd_convo(args: argparse.Namespace) -> int:
    store = ConversationStore()
    act = args.convo_action
    if act == "list":
        active_id = store.get_active_id()
        convos = store.list_conversations()
        active_doc = store.load(active_id)
        print(
            json.dumps(
                {
                    "ok": True,
                    "active_id": active_id,
                    "active": active_doc,
                    "conversations": convos,
                },
                ensure_ascii=False,
            )
        )
        return 0
    if act == "get":
        cid = args.id or store.get_active_id()
        store.set_active_id(cid)
        print(json.dumps({"ok": True, "conversation": store.load(cid)}, ensure_ascii=False))
        return 0
    if act == "new":
        convo = store.create_new()
        print(json.dumps({"ok": True, "conversation": convo}, ensure_ascii=False))
        return 0
    if act == "delete":
        removed = store.delete_conversation(args.id)
        active_id = store.get_active_id()
        print(
            json.dumps(
                {
                    "ok": removed,
                    "active_id": active_id,
                    "active": store.load(active_id),
                    "conversations": store.list_conversations(),
                },
                ensure_ascii=False,
            )
        )
        return 0
    return 1


def cmd_exe_heal(args: argparse.Namespace) -> int:
    stderr_txt = args.stderr
    if not stderr_txt and args.stderr_file:
        p = Path(args.stderr_file)
        if p.is_file():
            stderr_txt = p.read_text(encoding="utf-8", errors="ignore")
    res = emit_exe_diagnostic_event(
        exe_path=args.exe,
        exit_code=args.exit_code,
        stderr_text=stderr_txt,
        dxvk_active=bool(args.dxvk),
        disk_over_cap=bool(args.disk_over_cap),
        prefix_id=args.prefix,
        dispatch_ipc=not bool(args.no_ipc),
    )
    print(json.dumps(res, ensure_ascii=False))
    return 0


def cmd_omniroute(args: argparse.Namespace) -> int:
    act = args.omni_action
    if act == "status":
        print(json.dumps(omniroute_status(), ensure_ascii=False))
        return 0
    if act == "install":
        res = omniroute_install()
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1
    if act == "start":
        res = omniroute_start()
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1
    if act == "stop":
        res = omniroute_stop()
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1
    return 1


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="sidr_ai", description="Sidr Zero-Idle-RAM AI CLI")
    sub = parser.add_subparsers(dest="command", required=True)

    p_ask = sub.add_parser("ask", help="Run a single on-demand AI turn streaming JSONL")
    p_ask.add_argument("--prompt", required=True)
    p_ask.add_argument("--provider", default="auto")
    p_ask.add_argument("--model", default="")
    p_ask.add_argument("--strictness", default="balanced", choices=("balanced", "strict"))
    p_ask.add_argument("--memory-paused", action="store_true")
    p_ask.add_argument("--context-json", default="")
    p_ask.add_argument("--conversation", default="")

    p_app = sub.add_parser("approve", help="Approve or deny a deferred Tier 1/2 tool request")
    p_app.add_argument("--request-id", required=True)
    p_app.add_argument("--decision", required=True, choices=("approve", "deny"))
    p_app.add_argument("--strictness", default="balanced", choices=("balanced", "strict"))

    p_ev = sub.add_parser(
        "agent-event", help="Broadcast external agent state to Dock AI Robot Pill"
    )
    p_ev.add_argument(
        "--state",
        required=True,
        choices=("thinking", "tool", "approval", "done", "error", "idle"),
    )
    p_ev.add_argument("--session", default="")
    p_ev.add_argument("--source", default="cli")
    p_ev.add_argument("--tool", default="")
    p_ev.add_argument("--summary", default="")
    p_ev.add_argument("--diff-preview", default="")
    p_ev.add_argument("--request-id", default="")
    p_ev.add_argument("--tier", type=int, default=2)
    p_ev.add_argument("--from-stdin", action="store_true")
    p_ev.add_argument("--wait-approval", action="store_true")
    p_ev.add_argument("--timeout", type=float, default=120.0)

    p_hooks = sub.add_parser("hooks", help="Manage CLI coding agent hook installers")
    hooks_sub = p_hooks.add_subparsers(dest="hooks_action", required=True)
    p_h_inst = hooks_sub.add_parser(
        "install", help="Generate hooks for Claude Code, Gemini CLI, OpenCode & Shell"
    )
    p_h_inst.add_argument(
        "--targets", default="", help="Comma-separated: claude,gemini,opencode,shell"
    )

    sub.add_parser("providers", help="Probe Ollama, cloud keys, and offline diagnostics")

    p_sch = sub.add_parser(
        "schedule-template", help="Generate 0-RAM systemd --user timer + service"
    )
    p_sch.add_argument("--name", required=True)
    p_sch.add_argument("--calendar", default="daily")
    p_sch.add_argument("--prompt", required=True)
    p_sch.add_argument("--enable", action="store_true", help="Reload & enable systemd user timer")

    p_omni = sub.add_parser("omniroute", help="Manage user-local OmniRoute AI gateway")
    omni_sub = p_omni.add_subparsers(dest="omni_action", required=True)
    omni_sub.add_parser("status", help="Inspect OmniRoute install and port status")
    omni_sub.add_parser("install", help="Install Node v22 + OmniRoute + systemd user unit")
    omni_sub.add_parser("start", help="Start & enable sidr-omniroute.service")
    omni_sub.add_parser("stop", help="Stop & disable sidr-omniroute.service")

    p_convo = sub.add_parser("convo", help="Manage persistent Sidr AI conversations")
    convo_sub = p_convo.add_subparsers(dest="convo_action", required=True)
    convo_sub.add_parser("list", help="List saved conversations and return active thread")
    p_c_get = convo_sub.add_parser("get", help="Load a specific conversation and set it active")
    p_c_get.add_argument("--id", default="")
    convo_sub.add_parser("new", help="Create a fresh saved conversation")
    p_c_del = convo_sub.add_parser("delete", help="Delete a saved conversation")
    p_c_del.add_argument("--id", required=True)

    p_heal = sub.add_parser(
        "exe-heal", help="Diagnose failed .exe launch and emit approval card to Dock AI Pill"
    )
    p_heal.add_argument("--exe", required=True)
    p_heal.add_argument("--exit-code", type=int, default=1)
    p_heal.add_argument("--stderr", default="")
    p_heal.add_argument("--stderr-file", default="")
    p_heal.add_argument("--prefix", default="")
    p_heal.add_argument("--dxvk", action="store_true")
    p_heal.add_argument("--disk-over-cap", action="store_true")
    p_heal.add_argument("--no-ipc", action="store_true")

    register_webapp_subparser(sub)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.command == "ask":
        return cmd_ask(args)
    if args.command == "approve":
        return cmd_approve(args)
    if args.command == "agent-event":
        return cmd_agent_event(args)
    if args.command == "hooks":
        return cmd_hooks(args)
    if args.command == "providers":
        return cmd_providers(args)
    if args.command == "schedule-template":
        return cmd_schedule_template(args)
    if args.command == "omniroute":
        return cmd_omniroute(args)
    if args.command == "convo":
        return cmd_convo(args)
    if args.command == "exe-heal":
        return cmd_exe_heal(args)
    if args.command == "webapp":
        return handle_webapp_args(args)
    return 1


if __name__ == "__main__":
    sys.exit(main())
