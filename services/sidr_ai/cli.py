"""On-demand CLI entrypoints: ask, approve, agent-event, providers, schedule-template."""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

from sidr_store import handle_store_args, register_store_subparser

from ai_shell.config import load_config

from . import HAS_PYDANTIC_AI  # noqa: F401
from .agent import AgentRequest, SidrAgentRunner
from .agents import BackgroundAgentManager
from .automation import (
    VALID_ROUTINE_KINDS,
    VALID_SCHEDULE_TYPES,
    AutomationScheduler,
    RoutineExecutor,
    sync_systemd_user_units,
)
from .broker import SafetyBroker
from .computer_use import collect_desktop_context, detect_capabilities
from .conversations import ConversationStore
from .developer import git_prepare_commit
from .documents import DocumentIndexStore
from .events import build_screen_annotate_event, build_screen_clear_event, emit_event
from .exe_heal import emit_exe_diagnostic_event
from .hooks import install_all_hooks
from .mcp import McpManager
from .memory import (
    MEMORY_CATEGORIES,
    MemoryStore,
    export_encrypted_sync,
    import_encrypted_sync,
)
from .observability import collect_runtime_health, create_diagnostic_bundle
from .omniroute import (
    SIDR_DATA_DIR,
)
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
from .providers import SECRETS_ENV_PATH, ProviderRouter, collect_offline_diagnostics
from .research import (
    FetchPolicyError,
    extract_readable_content,
    is_loopback_endpoint_url,
    safe_fetch_url,
    search_web,
)
from .runtime import (
    SidrDaemonServer,
    TaskManager,
    TaskPlanner,
    default_daemon_socket_path,
    try_daemon_call,
)
from .security import extract_secrets_from_env_file
from .security.secrets_store import export_secrets_map, store_secret, update_secrets_batch
from .skills import (
    SkillLoader,
    install_skill,
    remove_skill,
    set_skill_enabled,
    validate_skill_file,
)
from .visual import (
    VisualPayload,
    build_diagnostics_visual,
    build_key_value_table_visual,
    build_task_plan_visual,
    export_visual_markdown,
    export_visual_svg,
    parse_visual_payload,
)
from .voice import (
    VoiceSessionOrchestrator,
    clear_voice_stop_signal,
    discover_audio_devices,
    signal_voice_stop,
)
from .webapp import handle_webapp_args, register_webapp_subparser

AGENT_STATE_PATH = Path.home() / ".local" / "share" / "sidr" / "agent-state.json"
_REPO_ROOT = Path(__file__).resolve().parents[2]
_DEFAULT_SHELL_QML = _REPO_ROOT / "shell" / "shell.qml"
SHELL_QML_PATH = (
    _DEFAULT_SHELL_QML
    if _DEFAULT_SHELL_QML.is_file()
    else Path.home() / "projects" / "ai-native-shell" / "shell" / "shell.qml"
)


def _dispatch_quickshell_event(payload: dict[str, Any]) -> bool:
    """Push agent state to live Quickshell IpcHandler if running (silent no-op otherwise)."""
    if os.environ.get("PYTEST_CURRENT_TEST"):
        return False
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
    runner = SidrAgentRunner(
        strictness=args.strictness,
        memory_paused=args.memory_paused,
        local_only=True if getattr(args, "local_only", False) else None,
    )
    req = AgentRequest(
        prompt=args.prompt,
        provider=args.provider,
        model=args.model,
        strictness=args.strictness,
        memory_paused=args.memory_paused,
        context=ctx,
        conversation_id=getattr(args, "conversation", "") or "",
        failover_enabled=False if getattr(args, "no_failover", False) else None,
        lite_mode=True if getattr(args, "lite", False) else None,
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

    broker = SafetyBroker(config=load_config())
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


def cmd_providers(args: argparse.Namespace) -> int:
    cfg = load_config()
    router = ProviderRouter(config=cfg, data_dir=SIDR_DATA_DIR)
    force_refresh = bool(getattr(args, "refresh", False))
    print(json.dumps(router.probe_all(force_refresh=force_refresh), ensure_ascii=False))
    return 0


def cmd_stop(args: argparse.Namespace) -> int:
    data_dir = Path(args.data_dir).expanduser() if getattr(args, "data_dir", "") else None
    broker = SafetyBroker(config=load_config(), data_dir=data_dir)
    if getattr(args, "clear", False):
        res = broker.clear_emergency_stop(cleared_by="cli")
        _dispatch_quickshell_event({"state": "idle", "source": "stop", "stopped": False})
        print(json.dumps({"ok": True, **res}, ensure_ascii=False))
        return 0
    reason = str(getattr(args, "reason", "") or "Emergency stop triggered via CLI")
    res = broker.trigger_emergency_stop(reason=reason, triggered_by="cli")
    task_mgr = TaskManager(data_dir=broker.data_dir)
    bg_mgr = BackgroundAgentManager(broker=broker, task_manager=task_mgr, config=broker.config)
    bg_mgr.abort_all_on_emergency_stop(reason=reason)
    sched = AutomationScheduler(data_dir=broker.data_dir)
    paused_routines = sched.abort_active_on_emergency_stop(reason=reason)
    _dispatch_quickshell_event(
        {"state": "error", "source": "stop", "stopped": True, "summary": reason}
    )
    _dispatch_quickshell_event(build_screen_clear_event(reason=reason))
    print(
        json.dumps(
            {"ok": True, **res, "paused_routines": len(paused_routines)},
            ensure_ascii=False,
        )
    )
    return 0


def cmd_tasks(args: argparse.Namespace) -> int:
    cfg = load_config()
    data_dir = Path(args.data_dir).expanduser() if getattr(args, "data_dir", "") else None
    env_secrets = extract_secrets_from_env_file(SECRETS_ENV_PATH)
    broker = SafetyBroker(config=cfg, data_dir=data_dir, extra_secrets=env_secrets)
    task_mgr = TaskManager(data_dir=data_dir)
    act = args.tasks_action

    def _task_emit(event_type: str, **payload: Any) -> dict[str, Any]:
        ev = emit_event(event_type, **payload)
        task_state = str(payload.get("status") or "")
        ui_state = "tool"
        if event_type == "agent.completed":
            ui_state = "done"
        elif event_type in ("agent.failed", "agent.cancelled"):
            ui_state = "error" if event_type == "agent.failed" else "idle"
        elif task_state == "AWAITING_PLAN_APPROVAL":
            ui_state = "idle"
        _dispatch_quickshell_event(
            {
                "type": event_type,
                "event_type": event_type,
                "state": ui_state,
                "source": "tasks",
                "session": "sidr",
                "tool": str(payload.get("specialist") or "tasks"),
                "summary": str(payload.get("title") or payload.get("detail") or event_type),
                **payload,
            }
        )
        return ev

    if act == "list":
        tasks = task_mgr.list_tasks(
            status=getattr(args, "status", "") or None,
            limit=int(getattr(args, "limit", 50) or 50),
        )
        print(json.dumps({"ok": True, "tasks": [t.to_dict() for t in tasks]}, ensure_ascii=False))
        return 0

    if act == "recover":
        recovered = task_mgr.recover_interrupted_tasks()
        print(
            json.dumps(
                {
                    "ok": True,
                    "recovered_count": len(recovered),
                    "tasks": [t.to_dict() for t in recovered],
                },
                ensure_ascii=False,
            )
        )
        return 0

    if act == "show":
        tid = (getattr(args, "task_id", "") or getattr(args, "id", "") or "").strip()
        rec = task_mgr.get_task(tid) if tid else None
        if rec is None:
            print(json.dumps({"ok": False, "error": f"Unknown task: {tid}"}, ensure_ascii=False))
            return 1
        print(json.dumps({"ok": True, "task": rec.to_dict()}, ensure_ascii=False))
        return 0

    if act == "pause":
        tid = (getattr(args, "task_id", "") or getattr(args, "id", "") or "").strip()
        try:
            rec = task_mgr.pause_task(tid, reason=str(getattr(args, "reason", "") or ""))
        except Exception as exc:
            print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
            return 1
        _dispatch_quickshell_event(
            {
                "type": "agent.progress",
                "event_type": "agent.progress",
                "task_id": rec.task_id,
                "title": rec.title,
                "status": rec.status,
                "completed_steps": rec.completed_steps_count,
                "total_steps": rec.total_steps_count,
                "source": "tasks",
            }
        )
        print(json.dumps({"ok": True, "task": rec.to_dict()}, ensure_ascii=False))
        return 0

    if act == "cancel":
        tid = (getattr(args, "task_id", "") or getattr(args, "id", "") or "").strip()
        mgr = BackgroundAgentManager(
            broker=broker,
            task_manager=task_mgr,
            config=cfg,
            emit_fn=_task_emit,
        )
        try:
            rec = mgr.cancel_task_sync(
                tid, reason=str(getattr(args, "reason", "") or "Cancelled via CLI")
            )
        except Exception as exc:
            print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
            return 1
        print(json.dumps({"ok": True, "task": rec.to_dict()}, ensure_ascii=False))
        return 0

    if act == "resume":
        tid = (getattr(args, "task_id", "") or getattr(args, "id", "") or "").strip()
        mgr = BackgroundAgentManager(
            broker=broker,
            task_manager=task_mgr,
            config=cfg,
            emit_fn=_task_emit,
        )
        try:
            if getattr(args, "approve_plan", False):
                task_mgr.approve_plan(tid)
            existing = task_mgr.get_task(tid)
            if existing is None:
                raise KeyError(f"Unknown task_id: {tid}")
            if getattr(args, "retry", False) or existing.status == "FAILED":
                task_mgr.retry_failed_step(tid)
            rec = task_mgr.resume_task(tid)
            if not getattr(args, "plan_only", False):
                rec = asyncio.run(mgr.execute_task(tid))
        except Exception as exc:
            print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
            return 1
        ok_flag = rec.status in ("COMPLETED", "PAUSED", "RUNNING", "AWAITING_TOOL_APPROVAL")
        print(json.dumps({"ok": ok_flag, "task": rec.to_dict()}, ensure_ascii=False))
        return 0 if ok_flag else 1

    if act == "run":
        goal = (getattr(args, "goal", "") or getattr(args, "goal_pos", "") or "").strip()
        if not goal:
            print(json.dumps({"ok": False, "error": "Missing --goal"}, ensure_ascii=False))
            return 1
        explicit_steps: list[dict[str, Any]] | None = None
        steps_raw = str(getattr(args, "steps_json", "") or "").strip()
        if steps_raw:
            try:
                parsed = json.loads(steps_raw)
                if isinstance(parsed, list):
                    explicit_steps = [s for s in parsed if isinstance(s, dict)]
            except json.JSONDecodeError as exc:
                print(json.dumps({"ok": False, "error": f"Invalid --steps-json: {exc}"}))
                return 1
        mgr = BackgroundAgentManager(
            broker=broker,
            task_manager=task_mgr,
            planner=TaskPlanner(broker=broker, config=cfg),
            config=cfg,
            emit_fn=_task_emit,
        )
        try:
            rec, plan = mgr.plan_task(
                goal,
                title=str(getattr(args, "title", "") or ""),
                specialist=str(getattr(args, "specialist", "auto") or "auto"),
                project_root=str(getattr(args, "project_root", "") or ""),
                explicit_steps=explicit_steps,
                auto_approve_plan=bool(getattr(args, "approve_plan", False)),
            )
            if (
                not getattr(args, "plan_only", False)
                and (not rec.requires_plan_approval or rec.plan_approved)
            ):
                rec = asyncio.run(mgr.execute_task(rec.task_id))
        except Exception as exc:
            print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
            return 1
        ok_flag = rec.status in (
            "COMPLETED",
            "AWAITING_PLAN_APPROVAL",
            "AWAITING_TOOL_APPROVAL",
            "PAUSED",
            "RUNNING",
        )
        print(
            json.dumps(
                {"ok": ok_flag, "task": rec.to_dict(), "plan": plan.to_dict()},
                ensure_ascii=False,
            )
        )
        return 0 if ok_flag else 1

    return 1


def cmd_desktop(args: argparse.Namespace) -> int:
    cfg_path = Path(args.config).expanduser() if getattr(args, "config", "") else None
    data_dir = Path(args.data_dir).expanduser() if getattr(args, "data_dir", "") else None
    cfg = load_config(cfg_path)
    env_secrets = extract_secrets_from_env_file(SECRETS_ENV_PATH)
    broker = SafetyBroker(config=cfg, data_dir=data_dir, extra_secrets=env_secrets)
    act = args.desktop_action

    if act == "annotate":
        if getattr(args, "clear", False):
            ev = build_screen_clear_event(
                annotation_id=str(getattr(args, "id", "") or ""),
                reason="CLI clear requested",
            )
            ipc_ok = _dispatch_quickshell_event(ev)
            print(json.dumps({"ok": True, "ipc_dispatched": ipc_ok, **ev}, ensure_ascii=False))
            return 0
        if broker.is_emergency_stopped():
            st = broker.emergency_stop_status()
            clear_ev = build_screen_clear_event(reason=str(st.get("reason", "stopped")))
            _dispatch_quickshell_event(clear_ev)
            reason = st.get("reason", "stopped")
            print(
                json.dumps(
                    {
                        "ok": False,
                        "stopped": True,
                        "error": f"Annotation blocked by emergency stop ({reason}).",
                    },
                    ensure_ascii=False,
                )
            )
            return 1
        ev = build_screen_annotate_event(
            x=float(getattr(args, "x", 0.0)),
            y=float(getattr(args, "y", 0.0)),
            width=float(getattr(args, "width", 0.0)),
            height=float(getattr(args, "height", 0.0)),
            to_x=getattr(args, "to_x", None),
            to_y=getattr(args, "to_y", None),
            kind=str(getattr(args, "kind", "pointer") or "pointer"),
            label=str(getattr(args, "label", "") or ""),
            color=str(getattr(args, "color", "accent") or "accent"),
            ttl_ms=int(getattr(args, "ttl_ms", 4500)),
            annotation_id=str(getattr(args, "id", "default") or "default"),
        )
        ipc_ok = _dispatch_quickshell_event(ev)
        print(json.dumps({"ok": True, "ipc_dispatched": ipc_ok, **ev}, ensure_ascii=False))
        return 0

    if act == "status":
        caps = detect_capabilities()
        ctx = collect_desktop_context(
            include_windows=True,
            include_workspaces=True,
            include_capabilities=False,
        )
        out = {
            "ok": True,
            "computer_use": {
                "enabled": cfg.computer_use.enabled,
                "allow_input_control": cfg.computer_use.allow_input_control,
                "allow_cloud_vision": cfg.computer_use.allow_cloud_vision,
                "retain_screenshots": cfg.computer_use.retain_screenshots,
                "local_only": cfg.safety.local_only,
            },
            "emergency_stop": broker.emergency_stop_status(),
            "capabilities": caps.to_dict(),
            "context": ctx,
        }
        print(json.dumps(out, ensure_ascii=False))
        return 0

    if broker.is_emergency_stopped():
        st = broker.emergency_stop_status()
        err = {
            "ok": False,
            "stopped": True,
            "error": f"Execution halted by emergency stop ({st.get('reason', 'stopped')}).",
        }
        print(json.dumps(err, ensure_ascii=False))
        return 1

    tool_name = "capture_screen" if act == "capture" else "ocr_screen"
    mode = str(getattr(args, "mode", "region"))
    tool_args: dict[str, Any] = {
        "mode": mode,
        "geometry": str(getattr(args, "geometry", "") or ""),
        "window_target": str(getattr(args, "window", "") or ""),
    }
    if tool_name == "ocr_screen":
        tool_args["language"] = str(getattr(args, "lang", "eng") or "eng")

    _dispatch_quickshell_event(
        {
            "state": "tool",
            "source": "desktop",
            "tool": tool_name,
            "summary": f"{tool_name} ({mode})",
            "computer_use": True,
        }
    )
    try:
        res = broker.execute_tool(tool_name, tool_args, prompt_context=f"sidr desktop {act}")
    finally:
        _dispatch_quickshell_event(
            {
                "state": "idle",
                "source": "desktop",
                "tool": "",
                "computer_use": False,
            }
        )

    if res.get("deferred"):
        d_req = res["request"]
        _dispatch_quickshell_event(
            {
                "state": "approval",
                "source": "desktop",
                "tool": d_req.tool_name,
                "request_id": d_req.request_id,
                "tier": d_req.tier,
                "summary": d_req.summary,
            }
        )
        print(
            json.dumps(
                {
                    "ok": True,
                    "deferred": True,
                    "request_id": d_req.request_id,
                    "tier": d_req.tier,
                    "summary": d_req.summary,
                },
                ensure_ascii=False,
            )
        )
        return 0

    out_payload = res.get("data") if isinstance(res.get("data"), dict) else res
    print(json.dumps(out_payload, ensure_ascii=False))
    return 0 if res.get("ok") else 1


def cmd_voice(args: argparse.Namespace) -> int:
    cfg = load_config()
    env_secrets = extract_secrets_from_env_file(SECRETS_ENV_PATH)
    data_dir = Path(args.data_dir).expanduser() if getattr(args, "data_dir", "") else None
    act = args.voice_action

    if act == "download-model":
        from .voice import download_parakeet_model

        tdir = Path(args.target_dir).expanduser() if getattr(args, "target_dir", "") else None
        res_dl = download_parakeet_model(target_dir=tdir)
        print(json.dumps(res_dl, ensure_ascii=False))
        return 0 if res_dl.get("ok") else 1

    if act == "devices":
        env_info = discover_audio_devices()
        print(json.dumps({"ok": True, **env_info.to_dict()}, ensure_ascii=False))
        return 0

    if act == "stop":
        flag = signal_voice_stop(data_dir)
        _dispatch_quickshell_event(
            {"state": "idle", "source": "voice", "voice_state": "interrupted"}
        )
        emit_event("voice.interrupted", reason="cli_voice_stop", flag_path=str(flag))
        print(json.dumps({"ok": True, "stopped": True, "flag_path": str(flag)}, ensure_ascii=False))
        return 0

    def _voice_emit(event_type: str, **payload: Any) -> dict[str, Any]:
        ev = emit_event(event_type, **payload)
        vstate = event_type.removeprefix("voice.") if event_type.startswith("voice.") else ""
        if event_type in ("voice.listening", "voice.transcribing", "voice.speaking"):
            _dispatch_quickshell_event(
                {
                    "state": "tool",
                    "source": "voice",
                    "tool": "voice",
                    "voice_state": vstate,
                    "summary": str(payload.get("text") or vstate.capitalize()),
                }
            )
        elif event_type in ("voice.interrupted", "voice.error"):
            _dispatch_quickshell_event(
                {
                    "state": "error" if event_type == "voice.error" else "idle",
                    "source": "voice",
                    "voice_state": "idle",
                    "summary": str(payload.get("message") or payload.get("reason") or ""),
                }
            )
        return ev

    runner = SidrAgentRunner(data_dir=data_dir, config=cfg)
    orchestrator = VoiceSessionOrchestrator(
        config=cfg,
        data_dir=data_dir,
        runner=runner,
        emit_fn=_voice_emit,
    )
    runner.broker.set_extra_secrets(env_secrets)

    if act == "status":
        print(json.dumps(orchestrator.status(), ensure_ascii=False))
        return 0

    if act == "say":
        if orchestrator.broker.is_emergency_stopped():
            st = orchestrator.broker.emergency_stop_status()
            err = {
                "ok": False,
                "stopped": True,
                "error": f"Voice halted by EmergencyStopLatch ({st.get('reason', 'stopped')}).",
            }
            print(json.dumps(err, ensure_ascii=False))
            return 1
        clear_voice_stop_signal(data_dir)
        if not cfg.voice.enabled:
            print(json.dumps({"ok": False, "error": "Voice pipeline disabled"}, ensure_ascii=False))
            return 1
        if getattr(args, "speed", None) is not None:
            orchestrator.tts.speed = max(0.5, min(2.5, float(args.speed)))
        if getattr(args, "voice", ""):
            orchestrator.tts.voice = str(args.voice).strip()
        _voice_emit("voice.speaking", text=args.text[:240], state="speaking")
        tts_res = orchestrator.tts.speak(args.text, emergency_check=orchestrator.is_halted)
        _dispatch_quickshell_event({"state": "idle", "source": "voice", "voice_state": "idle"})
        print(json.dumps(tts_res.to_dict(), ensure_ascii=False))
        return 0 if tts_res.ok else 1

    if act == "ptt":
        res = orchestrator.run_push_to_talk_turn(
            transcript_override=str(getattr(args, "text", "") or "") or None,
            speak_reply=not bool(getattr(args, "no_speak", False)),
            provider=str(getattr(args, "provider", "auto") or "auto"),
            model=str(getattr(args, "model", "") or ""),
            conversation_id=str(getattr(args, "conversation", "") or ""),
            max_capture_frames=int(getattr(args, "max_frames", 220) or 220),
        )
        _dispatch_quickshell_event({"state": "idle", "source": "voice", "voice_state": "idle"})
        print(json.dumps(res.to_dict(), ensure_ascii=False))
        return 0 if res.ok else 1

    return 1


def cmd_memory(args: argparse.Namespace) -> int:
    data_dir = Path(args.data_dir).expanduser() if getattr(args, "data_dir", "") else None
    env_secrets = extract_secrets_from_env_file(SECRETS_ENV_PATH)
    cfg = load_config()
    act = args.memory_action

    # Management commands explicitly inspect/modify memory.db; honour paused only if requested
    store = MemoryStore(
        data_dir=data_dir,
        paused=False,
        extra_secrets=env_secrets,
    )

    if act == "list":
        records = store.list_memories(
            category=getattr(args, "category", "") or None,
            project_scope=getattr(args, "project", "") or None,
            limit=int(getattr(args, "limit", 100) or 100),
        )
        print(
            json.dumps(
                {
                    "ok": True,
                    "paused": cfg.ai.memory_paused,
                    "memories": [r.to_dict() for r in records],
                    "stats": store.stats(),
                },
                ensure_ascii=False,
            )
        )
        return 0

    if act == "add":
        content = (getattr(args, "content", "") or getattr(args, "text", "") or "").strip()
        if not content:
            print(json.dumps({"ok": False, "error": "Missing memory content"}, ensure_ascii=False))
            return 1
        ttl_days = getattr(args, "ttl_days", None)
        ttl_s = float(ttl_days) * 86400.0 if ttl_days is not None else None
        res = store.add_memory(
            content,
            category=getattr(args, "category", "") or None,
            project_scope=getattr(args, "project", "") or None,
            confidence=float(getattr(args, "confidence", 0.85)),
            importance=float(getattr(args, "importance", 0.65)),
            ttl_seconds=ttl_s,
            source="cli",
            reject_secrets=True,
            respect_pause=False,
        )
        print(json.dumps(res.to_dict(), ensure_ascii=False))
        return 0 if res.ok else 1

    if act == "search":
        query = (getattr(args, "query", "") or getattr(args, "text", "") or "").strip()
        cat_raw = getattr(args, "category", "") or ""
        cats = [cat_raw] if cat_raw else None
        scored = store.search(
            query,
            project_scope=getattr(args, "project", "") or None,
            categories=cats,
            limit=int(getattr(args, "limit", 10) or 10),
            respect_pause=False,
        )
        print(
            json.dumps(
                {
                    "ok": True,
                    "query": query,
                    "results": [s.to_dict() for s in scored],
                },
                ensure_ascii=False,
            )
        )
        return 0

    if act == "delete":
        if getattr(args, "all", False):
            removed = store.clear_memories(
                project_scope=getattr(args, "project", "") or None,
                category=getattr(args, "category", "") or None,
            )
            # Clear legacy MEMORY.md mirror if clearing everything
            if (
                not getattr(args, "project", "")
                and not getattr(args, "category", "")
                and store.memory_path.is_file()
            ):
                store.memory_path.unlink()
            print(json.dumps({"ok": True, "deleted": removed}, ensure_ascii=False))
            return 0
        mem_id = (getattr(args, "id", "") or getattr(args, "target_id", "") or "").strip()
        q = (getattr(args, "query", "") or "").strip()
        if mem_id:
            deleted = store.forget(memory_id=mem_id)
            out = {"ok": deleted > 0, "deleted": deleted, "id": mem_id}
            print(json.dumps(out, ensure_ascii=False))
            return 0 if deleted > 0 else 1
        if q:
            deleted = store.forget(query=q, project_scope=getattr(args, "project", "") or None)
            out = {"ok": deleted > 0, "deleted": deleted, "query": q}
            print(json.dumps(out, ensure_ascii=False))
            return 0 if deleted > 0 else 1
        err_obj = {"ok": False, "error": "Specify --id, --query, or --all"}
        print(json.dumps(err_obj, ensure_ascii=False))
        return 1

    if act == "export":
        out_raw = getattr(args, "output", "") or getattr(args, "path", "") or ""
        out_path = Path(out_raw).expanduser() if out_raw else None
        md = store.export_markdown(path=out_path)
        print(
            json.dumps(
                {
                    "ok": True,
                    "output": str(out_path) if out_path else "",
                    "markdown": md,
                },
                ensure_ascii=False,
            )
        )
        return 0

    if act == "import":
        in_raw = getattr(args, "input", "") or getattr(args, "path", "") or ""
        md_raw = getattr(args, "markdown", "") or ""
        if in_raw:
            counts = store.import_markdown(Path(in_raw))
        elif md_raw:
            counts = store.import_markdown(md_raw)
        else:
            err_imp = {"ok": False, "error": "Specify --input PATH or --markdown TEXT"}
            print(json.dumps(err_imp, ensure_ascii=False))
            return 1
        print(json.dumps({"ok": True, **counts}, ensure_ascii=False))
        return 0

    if act == "sync":
        sync_op = args.sync_op
        s_dir = Path(args.sync_dir or cfg.ai.sync_dir or "~/.local/share/sidr/sync").expanduser()
        pw = str(getattr(args, "passphrase", "") or "").strip()
        if not pw:
            print(json.dumps({"ok": False, "error": "--passphrase is required"}))
            return 1
        if sync_op == "export":
            res_exp = export_encrypted_sync(sync_dir=s_dir, passphrase=pw, data_dir=data_dir)
            print(json.dumps(res_exp, ensure_ascii=False))
            return 0
        if sync_op == "import":
            in_file = s_dir / "sidr-memory-sync.enc"
            res_imp = import_encrypted_sync(sync_file=in_file, passphrase=pw, data_dir=data_dir)
            print(json.dumps(res_imp, ensure_ascii=False))
            return 0
        return 1

    return 1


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


def cmd_skills(args: argparse.Namespace) -> int:
    cfg_raw = str(getattr(args, "config", "") or "").strip()
    cfg_path = Path(cfg_raw).expanduser() if cfg_raw else None
    cfg = load_config(cfg_path, fallback_on_error=cfg_path is None)
    skills_dir_raw = str(getattr(args, "skills_dir", "") or "").strip()
    search_dirs = [Path(skills_dir_raw).expanduser()] if skills_dir_raw else None
    loader = SkillLoader(
        search_dirs=search_dirs,
        disabled_skills=cfg.integrations.disabled_skills,
        enabled=cfg.integrations.skills_enabled,
        skills_dir_override=cfg.integrations.skills_dir,
    )
    act = args.skills_action

    if act == "list":
        all_headers = loader.discover_all()
        if not getattr(args, "all", False):
            items = [
                h.to_dict()
                for h in all_headers
                if h.enabled or getattr(args, "include_disabled", True)
            ]
        else:
            items = [h.to_dict() for h in all_headers]
        print(
            json.dumps(
                {
                    "ok": True,
                    "skills_enabled": cfg.integrations.skills_enabled,
                    "disabled_skills": list(cfg.integrations.disabled_skills),
                    "skills": items,
                },
                ensure_ascii=False,
            )
        )
        return 0

    if act == "inspect":
        name = (getattr(args, "name", "") or getattr(args, "name_flag", "") or "").strip()
        if not name:
            print(json.dumps({"ok": False, "error": "Missing skill name"}, ensure_ascii=False))
            return 1
        broker = SafetyBroker(config=cfg)
        info = loader.inspect(name, broker=broker)
        if info is None:
            print(json.dumps({"ok": False, "error": f"Unknown skill: {name}"}, ensure_ascii=False))
            return 1
        print(json.dumps({"ok": True, "skill": info}, ensure_ascii=False))
        return 0

    if act == "install":
        src_raw = (getattr(args, "source", "") or "").strip()
        if not src_raw:
            print(
                json.dumps({"ok": False, "error": "Missing source directory"}, ensure_ascii=False)
            )
            return 1
        dest_raw = str(
            getattr(args, "dest_dir", "") or skills_dir_raw or cfg.integrations.skills_dir
        ).strip()
        dest_root = Path(dest_raw).expanduser() if dest_raw else None
        # Extract SkillManifest objects from loader for duplicate/instruction conflict detection
        all_hdrs = loader.discover_all()
        from .skills.validation import SkillManifest

        manifests = [
            SkillManifest(
                name=h.name,
                version=h.version,
                description=h.description,
                tags=list(h.tags),
                triggers=list(h.triggers),
                declared_tools=list(h.declared_tools),
                source=h.source,
                path=h.path,
                body=h.builtin_body
                if not h.path
                else h.path.read_text(encoding="utf-8", errors="ignore"),
                builtin=h.builtin,
            )
            for h in all_hdrs
        ]
        res = install_skill(
            Path(src_raw),
            dest_root=dest_root,
            overwrite=bool(getattr(args, "overwrite", False)),
            existing_manifests=manifests,
        )
        print(json.dumps(res.to_dict(), ensure_ascii=False))
        return 0 if res.ok else 1

    if act == "remove":
        name = (getattr(args, "name", "") or getattr(args, "name_flag", "") or "").strip()
        if not name:
            print(json.dumps({"ok": False, "error": "Missing skill name"}, ensure_ascii=False))
            return 1
        root = Path(skills_dir_raw).expanduser() if skills_dir_raw else (
            Path(cfg.integrations.skills_dir).expanduser()
            if cfg.integrations.skills_dir
            else None
        )
        res = remove_skill(name, skills_root=root)
        print(json.dumps(res.to_dict(), ensure_ascii=False))
        return 0 if res.ok else 1

    if act == "validate":
        broker = SafetyBroker(config=cfg)
        target_raw = (getattr(args, "target", "") or "").strip()
        if target_raw:
            target = Path(target_raw).expanduser()
            skill_file = target / "SKILL.md" if target.is_dir() else target
            vr = validate_skill_file(skill_file, strict=True, broker=broker)
            print(json.dumps(vr.to_dict(), ensure_ascii=False))
            return 0 if vr.ok else 1
        summary = loader.validate_all(broker=broker)
        print(json.dumps(summary, ensure_ascii=False))
        return 0 if summary.get("ok") else 1

    if act in ("enable", "disable"):
        name = (getattr(args, "name", "") or getattr(args, "name_flag", "") or "").strip()
        out = set_skill_enabled(name, enabled=(act == "enable"), config_path=cfg_path, config=cfg)
        print(json.dumps(out, ensure_ascii=False))
        return 0 if out.get("ok") else 1

    return 1


def cmd_mcp(args: argparse.Namespace) -> int:
    cfg_raw = str(getattr(args, "config", "") or "").strip()
    cfg_path = Path(cfg_raw).expanduser() if cfg_raw else None
    cfg = load_config(cfg_path, fallback_on_error=cfg_path is None)
    mcp_json_raw = str(getattr(args, "mcp_json", "") or "").strip()
    mcp_path = Path(mcp_json_raw).expanduser() if mcp_json_raw else None
    env_secrets = extract_secrets_from_env_file(SECRETS_ENV_PATH)
    broker = SafetyBroker(config=cfg, extra_secrets=env_secrets)
    mgr = McpManager(config=cfg, mcp_path=mcp_path, extra_secrets=env_secrets)
    act = args.mcp_action

    if act == "list":
        print(
            json.dumps(
                {
                    "ok": True,
                    "local_only": mgr.local_only,
                    "servers": mgr.server_summaries(),
                },
                ensure_ascii=False,
            )
        )
        return 0

    if act == "status":
        states = mgr.discover_and_register(broker.registry, broker=broker)
        print(
            json.dumps(
                {
                    "ok": True,
                    "local_only": mgr.local_only,
                    "servers": [st.to_dict() for st in states.values()],
                },
                ensure_ascii=False,
            )
        )
        return 0

    if act == "tools":
        states = mgr.discover_and_register(broker.registry, broker=broker)
        srv_filter = (getattr(args, "server", "") or "").strip()
        tools_out: list[dict[str, Any]] = []
        for spec in broker.registry.list_tools():
            if spec.category != "mcp":
                continue
            if srv_filter and not spec.name.startswith(f"mcp.{srv_filter}."):
                continue
            tools_out.append(
                {
                    "name": spec.name,
                    "description": spec.description,
                    "default_tier": int(spec.default_tier),
                    "parameters": spec.parameters_model.model_json_schema(),
                }
            )
        print(
            json.dumps(
                {
                    "ok": True,
                    "tools": tools_out,
                    "servers": [st.to_dict() for st in states.values()],
                },
                ensure_ascii=False,
            )
        )
        return 0

    if act in ("enable", "disable"):
        name = (getattr(args, "name", "") or getattr(args, "name_flag", "") or "").strip()
        res = mgr.set_server_enabled(name, enabled=(act == "enable"), config_path=cfg_path)
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if act == "test":
        name = (getattr(args, "name", "") or getattr(args, "name_flag", "") or "").strip()
        res = mgr.test_server(name, broker=broker)
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    return 1


def cmd_research(args: argparse.Namespace) -> int:
    cfg_path = Path(args.config).expanduser() if getattr(args, "config", "") else None
    cfg = load_config(cfg_path)
    if getattr(args, "local_only", False):
        cfg.safety.local_only = True
    data_dir = (
        Path(args.data_dir).expanduser() if getattr(args, "data_dir", "") else SIDR_DATA_DIR
    )
    broker = SafetyBroker(data_dir=data_dir, config=cfg)
    broker.ensure_not_stopped()

    act = args.research_action
    if act == "query":
        q = (getattr(args, "text", "") or getattr(args, "query", "") or "").strip()
        if not cfg.research.enabled:
            print(
                json.dumps(
                    {"ok": False, "blocked": True, "error": "research.enabled=false"},
                    ensure_ascii=False,
                )
            )
            return 1
        resp = search_web(
            q,
            local_only=cfg.safety.local_only,
            search_provider=(getattr(args, "provider", "") or cfg.research.search_provider),
            searxng_url=cfg.research.searxng_url,
            max_results=int(getattr(args, "limit", 6)),
            max_fetch_bytes=cfg.research.max_fetch_bytes,
            check_emergency_stop=broker.ensure_not_stopped,
        )
        print(json.dumps(resp.to_dict(), ensure_ascii=False))
        return 0 if resp.ok else 1

    if act == "fetch":
        url = (getattr(args, "target_url", "") or getattr(args, "url", "") or "").strip()
        if not cfg.research.enabled:
            print(
                json.dumps(
                    {"ok": False, "blocked": True, "error": "research.enabled=false"},
                    ensure_ascii=False,
                )
            )
            return 1
        allowed_loopback = (
            (cfg.research.searxng_url,)
            if cfg.research.searxng_url and is_loopback_endpoint_url(cfg.research.searxng_url)
            else ()
        )
        try:
            fetched = safe_fetch_url(
                url,
                local_only=cfg.safety.local_only,
                allowed_loopback_urls=allowed_loopback,
                max_bytes=cfg.research.max_fetch_bytes,
                check_emergency_stop=broker.ensure_not_stopped,
            )
        except FetchPolicyError as exc:
            print(json.dumps({"ok": False, "blocked": True, "error": str(exc)}, ensure_ascii=False))
            return 1
        except Exception as exc:
            print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
            return 1
        page = extract_readable_content(
            fetched.text,
            url=fetched.final_url,
            content_type=fetched.content_type,
            fetched_at=fetched.fetched_iso,
        )
        out_payload = {
            "ok": True,
            "title": page.title,
            "url": page.url,
            "word_count": page.word_count,
            "published_at": page.published_at,
            "metadata": fetched.to_metadata_dict(),
            "tagged_content": page.tagged_content(),
        }
        print(json.dumps(out_payload, ensure_ascii=False))
        return 0

    return 1


def cmd_docs(args: argparse.Namespace) -> int:
    cfg_path = Path(args.config).expanduser() if getattr(args, "config", "") else None
    cfg = load_config(cfg_path)
    data_dir = (
        Path(args.data_dir).expanduser() if getattr(args, "data_dir", "") else SIDR_DATA_DIR
    )
    broker = SafetyBroker(data_dir=data_dir, config=cfg)
    broker.ensure_not_stopped()
    store = DocumentIndexStore(data_dir=data_dir)

    act = args.docs_action
    if act == "index":
        target = (getattr(args, "target_path", "") or getattr(args, "path", "") or "").strip()
        if not target:
            print(
                json.dumps(
                    {"ok": False, "error": "Target path is required."},
                    ensure_ascii=False,
                )
            )
            return 1
        res = store.index_path(
            target,
            collection=getattr(args, "collection", "default") or "default",
            path_policy=broker.path_policy,
            excluded_paths=cfg.research.excluded_paths,
            max_file_mb=cfg.research.max_index_file_mb,
            force=bool(getattr(args, "force", False)),
        )
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if act == "search":
        q = (getattr(args, "text", "") or getattr(args, "query", "") or "").strip()
        hits = store.search(
            q,
            collection=getattr(args, "collection", "") or "",
            limit=int(getattr(args, "limit", 8)),
        )
        print(
            json.dumps(
                {
                    "ok": True,
                    "query": q,
                    "hits": [h.to_dict() for h in hits],
                    "count": len(hits),
                },
                ensure_ascii=False,
            )
        )
        return 0

    if act == "list":
        docs = store.list_documents(
            collection=getattr(args, "collection", "") or "",
            limit=int(getattr(args, "limit", 100)),
        )
        print(
            json.dumps(
                {
                    "ok": True,
                    "documents": [d.to_dict() for d in docs],
                    "stats": store.stats(),
                },
                ensure_ascii=False,
            )
        )
        return 0

    if act == "remove":
        target = (getattr(args, "target_id", "") or getattr(args, "target", "") or "").strip()
        res = store.remove_document(target)
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    return 1


def cmd_routines(args: argparse.Namespace) -> int:
    cfg_path = Path(args.config).expanduser() if getattr(args, "config", "") else None
    cfg = load_config(cfg_path)
    data_dir = (
        Path(args.data_dir).expanduser() if getattr(args, "data_dir", "") else SIDR_DATA_DIR
    )
    scheduler = AutomationScheduler(
        data_dir=data_dir,
        default_timezone=cfg.automation.timezone,
    )
    act = args.routines_action

    if act == "list":
        routines = scheduler.list_routines(
            enabled_only=bool(getattr(args, "enabled_only", False)),
            kind=getattr(args, "kind", "") or "",
            include_completed=bool(getattr(args, "all", False)),
        )
        print(
            json.dumps(
                {
                    "ok": True,
                    "timezone": cfg.automation.timezone,
                    "automation_enabled": cfg.automation.enabled,
                    "routines": [r.to_dict() for r in routines],
                    "count": len(routines),
                },
                ensure_ascii=False,
            )
        )
        return 0

    if act == "add":
        r_name = (getattr(args, "name_pos", "") or getattr(args, "name", "") or "").strip()
        if not r_name:
            err_msg = {"ok": False, "error": "Routine name is required."}
            print(json.dumps(err_msg, ensure_ascii=False))
            return 1
        payload_dict: dict[str, Any] = {}
        raw_payload = (getattr(args, "payload_json", "") or "").strip()
        if raw_payload:
            try:
                parsed_p = json.loads(raw_payload)
                if not isinstance(parsed_p, dict):
                    raise ValueError("--payload-json must be a JSON object")
                payload_dict = parsed_p
            except Exception as exc:
                print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
                return 1
        cond_dict: dict[str, Any] = {}
        raw_cond = (getattr(args, "condition_json", "") or "").strip()
        if raw_cond:
            try:
                parsed_c = json.loads(raw_cond)
                if not isinstance(parsed_c, dict):
                    raise ValueError("--condition-json must be a JSON object")
                cond_dict = parsed_c
            except Exception as exc:
                print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
                return 1
        try:
            rec = scheduler.add_routine(
                r_name,
                kind=getattr(args, "kind", "agent_prompt") or "agent_prompt",
                schedule_type=getattr(args, "schedule_type", "daily") or "daily",
                schedule_expr=getattr(args, "schedule", "") or "08:00",
                timezone=getattr(args, "timezone", "") or "",
                prompt=getattr(args, "prompt", "") or "",
                payload=payload_dict,
                condition_type=getattr(args, "condition_type", "") or "",
                condition_config=cond_dict,
                one_shot=(True if getattr(args, "one_shot", False) else None),
                enabled=not bool(getattr(args, "disabled", False)),
            )
        except Exception as exc:
            print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
            return 1
        print(json.dumps({"ok": True, "routine": rec.to_dict()}, ensure_ascii=False))
        return 0

    if act == "remind":
        msg = (getattr(args, "message_pos", "") or getattr(args, "message", "") or "").strip()
        if not msg:
            err_rem = {"ok": False, "error": "Reminder message is required."}
            print(json.dumps(err_rem, ensure_ascii=False))
            return 1
        try:
            rec = scheduler.add_reminder(
                msg,
                at=getattr(args, "at", "+15m") or "+15m",
                name=getattr(args, "name", "") or "",
                timezone=getattr(args, "timezone", "") or "",
                notify=not bool(getattr(args, "no_notify", False)),
            )
        except Exception as exc:
            print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
            return 1
        print(json.dumps({"ok": True, "routine": rec.to_dict()}, ensure_ascii=False))
        return 0

    if act in ("enable", "disable"):
        target = (
            getattr(args, "target", "")
            or getattr(args, "name", "")
            or getattr(args, "id", "")
            or ""
        ).strip()
        try:
            rec = scheduler.set_enabled(target, act == "enable")
        except KeyError as exc:
            print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
            return 1
        print(json.dumps({"ok": True, "routine": rec.to_dict()}, ensure_ascii=False))
        return 0

    if act == "remove":
        target = (
            getattr(args, "target", "")
            or getattr(args, "name", "")
            or getattr(args, "id", "")
            or ""
        ).strip()
        removed = scheduler.remove_routine(target)
        print(
            json.dumps(
                {"ok": removed, "removed": removed, "target": target},
                ensure_ascii=False,
            )
        )
        return 0 if removed else 1

    if act == "history":
        runs = scheduler.list_history(
            routine_id=getattr(args, "routine", "") or "",
            limit=int(getattr(args, "limit", 50) or 50),
        )
        print(
            json.dumps(
                {"ok": True, "history": [r.to_dict() for r in runs], "count": len(runs)},
                ensure_ascii=False,
            )
        )
        return 0

    if act == "systemd-sync":
        u_dir = Path(args.unit_dir).expanduser() if getattr(args, "unit_dir", "") else None
        enable_flag = (
            False
            if getattr(args, "disable", False)
            else (
                True
                if getattr(args, "enable", False)
                else bool(cfg.automation.systemd_user_timer)
            )
        )
        sync_res = sync_systemd_user_units(
            enable=enable_flag,
            calendar=getattr(args, "calendar", "*:0/1") or "*:0/1",
            unit_dir=u_dir,
            data_dir=data_dir,
            config_path=cfg_path,
            run_systemctl=not bool(getattr(args, "no_systemctl", False)),
        )
        print(json.dumps(sync_res, ensure_ascii=False))
        return 0

    env_secrets = extract_secrets_from_env_file(SECRETS_ENV_PATH)

    def _mk_broker(live_cfg: Any) -> SafetyBroker:
        return SafetyBroker(
            data_dir=data_dir,
            config=live_cfg,
            extra_secrets=env_secrets,
        )

    executor = RoutineExecutor(
        scheduler,
        config=cfg,
        config_loader=(lambda: load_config(cfg_path)),
        broker_factory=_mk_broker,
        ipc_dispatch_fn=_dispatch_quickshell_event,
        emit_stdout=(act == "tick" or act == "run"),
        send_notifications=not bool(getattr(args, "no_notify", False)),
    )

    if act == "run":
        target = (
            getattr(args, "target", "")
            or getattr(args, "name", "")
            or getattr(args, "id", "")
            or ""
        ).strip()
        try:
            run_res = executor.execute_routine(
                target,
                trigger_source="manual",
                allow_disabled=bool(getattr(args, "allow_disabled", False)),
            )
        except KeyError as exc:
            print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
            return 1
        print(json.dumps(run_res.to_dict(), ensure_ascii=False))
        return 0 if run_res.ok else 1

    if act == "tick":
        scheduler.recover_interrupted_runs()
        now_val = getattr(args, "now", None)
        report = executor.run_due_tick(now=now_val)
        print(json.dumps(report.to_dict(), ensure_ascii=False))
        return 0 if report.ok or report.skipped_reason else 1

    return 1


def _load_cli_visual_payload(args: argparse.Namespace, data_dir: Path) -> VisualPayload:
    raw_json = (getattr(args, "json", "") or "").strip()
    in_path = (getattr(args, "input", "") or "").strip()
    task_id = (getattr(args, "task_id", "") or "").strip()
    preset = (getattr(args, "preset", "") or "").strip().lower()

    if raw_json:
        return parse_visual_payload(raw_json)
    if in_path:
        p = Path(in_path).expanduser()
        return parse_visual_payload(p.read_text(encoding="utf-8"))
    if task_id:
        rec = TaskManager(data_dir=data_dir).get_task(task_id)
        if rec is None:
            raise KeyError(f"Unknown task: {task_id}")
        return build_task_plan_visual(rec)
    if preset == "diagnostics" or (not preset and not sys.stdin.isatty()):
        if not preset:
            stdin_txt = sys.stdin.read().strip()
            if stdin_txt:
                return parse_visual_payload(stdin_txt)
        diag = collect_offline_diagnostics()
        return build_diagnostics_visual(diag)
    return build_key_value_table_visual(
        "Sidr Visual Summary",
        [("Mode", "Zero-idle-RAM"), ("Renderer", "VisualResponseCard"), ("Fallback", "Markdown")],
    )


def cmd_visual(args: argparse.Namespace) -> int:
    cfg_path = Path(args.config).expanduser() if getattr(args, "config", "") else None
    cfg = load_config(cfg_path)
    data_dir = (
        Path(args.data_dir).expanduser() if getattr(args, "data_dir", "") else SIDR_DATA_DIR
    )
    broker = SafetyBroker(data_dir=data_dir, config=cfg)

    try:
        payload = _load_cli_visual_payload(args, data_dir)
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
        return 1

    fmt = (getattr(args, "format", "json") or "json").strip().lower()
    theme = (getattr(args, "theme", "auto") or "auto").strip().lower()
    dark_flag: bool | None = None
    if theme == "dark":
        dark_flag = True
    elif theme == "light":
        dark_flag = False

    if fmt == "markdown":
        rendered = export_visual_markdown(payload)
    elif fmt == "svg":
        rendered = export_visual_svg(payload, dark=dark_flag)
    else:
        rendered = json.dumps(
            {
                "ok": True,
                "visual_id": payload.visual_id,
                "title": payload.title,
                "alt_text": payload.alt_text,
                "fallback_markdown": payload.fallback_markdown,
                "visual": payload.model_dump(),
            },
            ensure_ascii=False,
        )

    act = args.visual_action
    if act == "render":
        if getattr(args, "emit", False):
            ev = emit_event(
                "visual.rendered",
                visual_id=payload.visual_id,
                title=payload.title,
                summary=payload.summary,
                alt_text=payload.alt_text,
                fallback_markdown=payload.fallback_markdown,
                visual=payload.model_dump(),
            )
            _dispatch_quickshell_event(
                {
                    "type": "visual.rendered",
                    "event_type": "visual.rendered",
                    "state": "done",
                    "source": "visual",
                    "session": "sidr",
                    "summary": payload.title,
                    **ev,
                }
            )
            return 0
        print(rendered)
        return 0

    if act == "export":
        out_raw = (getattr(args, "output", "") or "").strip()
        if out_raw:
            try:
                res = broker.path_policy.resolve_path(out_raw)
                if res.is_blocked_for_write:
                    raise PermissionError(
                        f"Blocked export to protected path ({res.matched_rule or res.canonical})"
                    )
            except Exception as exc:
                print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
                return 1
            res.canonical.parent.mkdir(parents=True, exist_ok=True)
            res.canonical.write_text(rendered, encoding="utf-8")
            print(
                json.dumps(
                    {
                        "ok": True,
                        "format": fmt,
                        "output": str(res.canonical),
                        "bytes": len(rendered.encode("utf-8")),
                    },
                    ensure_ascii=False,
                )
            )
            return 0
        print(rendered)
        return 0

    return 1


def cmd_dev(args: argparse.Namespace) -> int:
    cfg_path = Path(args.config).expanduser() if getattr(args, "config", "") else None
    cfg = load_config(cfg_path)
    data_dir = (
        Path(args.data_dir).expanduser() if getattr(args, "data_dir", "") else SIDR_DATA_DIR
    )
    raw_root = (getattr(args, "project_root", "") or "").strip()
    work_dir = Path(raw_root).expanduser() if raw_root else Path.cwd()
    broker = SafetyBroker(
        data_dir=data_dir,
        config=cfg,
        working_dir=work_dir,
        strictness=getattr(args, "strictness", "balanced") or "balanced",
    )
    try:
        broker.ensure_not_stopped()
    except Exception as exc:
        print(json.dumps({"ok": False, "stopped": True, "error": str(exc)}, ensure_ascii=False))
        return 1

    act = args.dev_action
    root_arg = str(work_dir)

    if act == "status":
        ws = broker.execute_tool("dev_workspace_info", {"project_root": root_arg})
        if not ws.get("ok"):
            print(json.dumps(ws, ensure_ascii=False))
            return 1
        git_st: dict[str, Any] = {}
        ws_data = ws.get("workspace") or {}
        if isinstance(ws_data, dict) and ws_data.get("is_git_repo"):
            git_st = broker.execute_tool("dev_git_status", {"project_root": root_arg})
        print(
            json.dumps(
                {
                    "ok": True,
                    "workspace": ws_data,
                    "git": git_st if git_st else None,
                },
                ensure_ascii=False,
            )
        )
        return 0

    if act == "diff":
        res = broker.execute_tool(
            "dev_git_diff",
            {
                "project_root": root_arg,
                "staged": bool(getattr(args, "staged", False)),
                "base_ref": str(getattr(args, "base", "") or ""),
                "target": str(getattr(args, "target", "") or ""),
                "paths": [p for p in (getattr(args, "paths", None) or []) if str(p).strip()],
                "max_chars": int(getattr(args, "max_chars", 16000)),
            },
        )
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if act == "test":
        try:
            res = broker.execute_tool(
                "dev_run_tests",
                {
                    "project_root": root_arg,
                    "kind": str(getattr(args, "kind", "auto") or "auto"),
                    "command": str(getattr(args, "command_str", "") or ""),
                    "timeout_s": float(getattr(args, "timeout", 30.0)),
                },
            )
        except PermissionError as exc:
            print(json.dumps({"ok": False, "blocked": True, "error": str(exc)}, ensure_ascii=False))
            return 1
        if res.get("deferred"):
            req = res["request"]
            print(
                json.dumps(
                    {
                        "ok": True,
                        "deferred": True,
                        "request_id": req.request_id,
                        "tier": req.tier,
                        "summary": req.summary,
                    },
                    ensure_ascii=False,
                )
            )
            return 0
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if act == "review":
        inc_vis = bool(getattr(args, "visual", False) or getattr(args, "emit", False))
        res = broker.execute_tool(
            "dev_code_review",
            {
                "project_root": root_arg,
                "staged": bool(getattr(args, "staged", False)),
                "base_ref": str(getattr(args, "base", "") or ""),
                "include_visual": inc_vis,
                "emit_visual": False,
            },
        )
        if getattr(args, "emit", False) and isinstance(res.get("visual"), dict):
            vis = res["visual"]
            ev = emit_event(
                "visual.rendered",
                visual_id=vis.get("visual_id", ""),
                title=vis.get("title", "Code Review"),
                summary=vis.get("summary", ""),
                alt_text=vis.get("alt_text", ""),
                fallback_markdown=vis.get("fallback_markdown", ""),
                visual=vis,
            )
            _dispatch_quickshell_event(
                {
                    "type": "visual.rendered",
                    "event_type": "visual.rendered",
                    "state": "done",
                    "source": "developer",
                    "session": "sidr",
                    "summary": vis.get("title", "Code Review"),
                    **ev,
                }
            )
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if act == "commit":
        msg = (getattr(args, "message", "") or "").strip()
        stage_paths = [p for p in (getattr(args, "stage", None) or []) if str(p).strip()]
        stage_all = bool(getattr(args, "all", False))
        force = bool(getattr(args, "force", False))
        amend = bool(getattr(args, "amend", False))
        if not msg:
            print(json.dumps({"ok": False, "error": "Commit message is required (-m/--message)."}))
            return 1

        if getattr(args, "dry_run", False):
            try:
                preview = git_prepare_commit(
                    root_arg,
                    msg,
                    stage_paths=stage_paths,
                    stage_all=stage_all,
                    force=force,
                    amend=amend,
                    path_policy=broker.path_policy,
                    working_dir=work_dir,
                    allowed_project_roots=tuple(cfg.agents.allowed_project_roots),
                    extra_secrets=broker.extra_secrets,
                )
            except (PermissionError, ValueError, FileNotFoundError) as exc:
                print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
                return 1
            print(json.dumps({"ok": True, "dry_run": True, **preview}, ensure_ascii=False))
            return 0

        try:
            res = broker.execute_tool(
                "dev_git_commit",
                {
                    "project_root": root_arg,
                    "message": msg,
                    "stage_paths": stage_paths,
                    "stage_all": stage_all,
                    "force": force,
                    "amend": amend,
                },
                prompt_context=f"sidr dev commit: {msg}",
            )
        except PermissionError as exc:
            print(json.dumps({"ok": False, "blocked": True, "error": str(exc)}, ensure_ascii=False))
            return 1

        if res.get("deferred"):
            req = res["request"]
            ev = emit_event(
                "approval_required",
                request_id=req.request_id,
                tier=req.tier,
                tool=req.tool_name,
                summary=req.summary,
                diff_preview=req.diff_preview,
            )
            _dispatch_quickshell_event(
                {
                    "type": "approval_required",
                    "event_type": "approval_required",
                    "state": "approval",
                    "source": "developer",
                    "session": "sidr",
                    "request_id": req.request_id,
                    "tier": req.tier,
                    "tool": req.tool_name,
                    "summary": req.summary,
                    "diff_preview": req.diff_preview,
                    **ev,
                }
            )
            print(
                json.dumps(
                    {
                        "ok": True,
                        "deferred": True,
                        "request_id": req.request_id,
                        "tier": req.tier,
                        "summary": req.summary,
                        "diff_preview": req.diff_preview,
                    },
                    ensure_ascii=False,
                )
            )
            return 0

        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    return 1


def cmd_doctor(args: argparse.Namespace) -> int:
    cfg_path = Path(args.config).expanduser() if getattr(args, "config", "") else None
    data_dir = Path(args.data_dir).expanduser() if getattr(args, "data_dir", "") else None
    bundle_opt = getattr(args, "bundle", None)
    if bundle_opt is not None:
        out_p = Path(bundle_opt).expanduser() if bundle_opt else None
        packed = create_diagnostic_bundle(out_p, config_path=cfg_path, data_dir=data_dir)
        print(json.dumps({"ok": True, "bundle": str(packed)}, ensure_ascii=False))
        return 0
    health = collect_runtime_health(config_path=cfg_path, data_dir=data_dir)
    if getattr(args, "pretty", False):
        print(json.dumps(health, indent=2, ensure_ascii=False))
    else:
        print(json.dumps(health, ensure_ascii=False))
    return 0 if health.get("ok") else 1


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


def cmd_daemon(args: argparse.Namespace) -> int:
    act = args.daemon_action
    raw_sock = str(getattr(args, "socket", "") or "").strip()
    sock_path = Path(raw_sock).expanduser() if raw_sock else default_daemon_socket_path()
    raw_data = str(getattr(args, "data_dir", "") or "").strip()
    data_dir = Path(raw_data).expanduser() if raw_data else None

    if act == "status":
        res = try_daemon_call("status", socket_path=sock_path, timeout_s=1.0)
        if res is None:
            print(json.dumps({"ok": True, "running": False, "socket": str(sock_path)}))
            return 0
        print(json.dumps({"running": True, **res}, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if act == "stop":
        res = try_daemon_call("shutdown", socket_path=sock_path, timeout_s=2.0)
        if res is None:
            print(json.dumps({"ok": True, "stopped": False, "note": "Daemon not running."}))
            return 0
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if act == "start":
        existing = try_daemon_call("ping", socket_path=sock_path, timeout_s=0.5)
        if existing and existing.get("ok"):
            print(
                json.dumps(
                    {"ok": True, "already_running": True, "socket": str(sock_path), **existing}
                )
            )
            return 0
        ttl = getattr(args, "idle_ttl", None)
        if getattr(args, "foreground", False):
            srv = SidrDaemonServer(
                socket_path=sock_path,
                data_dir=data_dir,
                idle_ttl_s=float(ttl) if ttl is not None else None,
            )
            srv.serve_forever()
            return 0
        cmd = [sys.executable, "-m", "sidr_ai", "daemon", "start", "--foreground"]
        if raw_sock:
            cmd.extend(["--socket", str(sock_path)])
        if raw_data:
            cmd.extend(["--data-dir", str(raw_data)])
        if ttl is not None:
            cmd.extend(["--idle-ttl", str(float(ttl))])
        subprocess.Popen(
            cmd,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        deadline = time.monotonic() + 3.0
        while time.monotonic() < deadline:
            pong = try_daemon_call("ping", socket_path=sock_path, timeout_s=0.3)
            if pong and pong.get("ok"):
                print(json.dumps({"ok": True, "socket": str(sock_path), **pong}))
                return 0
            time.sleep(0.05)
        print(json.dumps({"ok": False, "error": "Daemon failed to respond on Unix socket."}))
        return 1
    return 1


def cmd_feedback(args: argparse.Namespace) -> int:
    rating = "bad" if getattr(args, "bad", False) else "good"
    note = str(getattr(args, "note", "") or "").strip()
    raw_data = str(getattr(args, "data_dir", "") or "").strip()
    data_dir = Path(raw_data).expanduser() if raw_data else None
    broker = SafetyBroker(data_dir=data_dir)
    payload: dict[str, Any] = {
        "kind": "turn_feedback",
        "rating": rating,
        "conversation_id": str(getattr(args, "conversation", "") or ""),
        "provider": str(getattr(args, "provider", "") or ""),
        "model": str(getattr(args, "model", "") or ""),
        "note": note,
    }
    broker.append_audit(payload)
    if note:
        mem = MemoryStore(data_dir=data_dir)
        mem.remember(
            f"Response feedback ({rating}): {note}",
            category="preference",
        )
    print(json.dumps({"ok": True, **payload}, ensure_ascii=False))
    return 0


def cmd_secrets(args: argparse.Namespace) -> int:
    action = str(getattr(args, "secrets_action", "") or "")
    raw_env = str(getattr(args, "env_file", "") or "").strip()
    env_path = Path(raw_env).expanduser() if raw_env else None
    if action == "get-json":
        data = export_secrets_map(
            env_path=env_path,
            include_file_only=bool(getattr(args, "file_only", False)),
        )
        print(json.dumps(data, ensure_ascii=False))
        return 0
    if action == "set-batch":
        raw_in = sys.stdin.readline()
        try:
            payload = json.loads(raw_in or "{}")
        except json.JSONDecodeError as exc:
            print(json.dumps({"ok": False, "error": f"Invalid JSON on stdin: {exc}"}))
            return 1
        if not isinstance(payload, dict):
            print(json.dumps({"ok": False, "error": "Stdin payload must be a JSON object"}))
            return 1
        updates = {str(k): str(v or "") for k, v in payload.items()}
        try:
            backends = update_secrets_batch(updates, env_path=env_path)
        except ValueError as exc:
            print(json.dumps({"ok": False, "error": str(exc)}))
            return 1
        print(json.dumps({"ok": True, "backends": backends}, ensure_ascii=False))
        return 0
    if action == "set":
        key = str(getattr(args, "key", "") or "").strip()
        raw_val = sys.stdin.readline().rstrip("\r\n")
        try:
            backend = store_secret(key, raw_val, env_path=env_path)
        except ValueError as exc:
            print(json.dumps({"ok": False, "error": str(exc)}))
            return 1
        print(json.dumps({"ok": True, "key": key, "backend": backend}, ensure_ascii=False))
        return 0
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
    p_ask.add_argument("--no-failover", action="store_true", help="Disable cross-provider failover")
    p_ask.add_argument(
        "--local-only",
        action="store_true",
        help="Force safety.local_only=True for this invocation",
    )
    p_ask.add_argument(
        "--lite",
        action="store_true",
        help="Cap prompt context budget at 12k tokens for fast lightweight turns",
    )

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

    p_prov = sub.add_parser(
        "providers", help="Probe providers, capabilities, local_only policy & health/cooldowns"
    )
    p_prov.add_argument("--refresh", action="store_true", help="Bypass probe cache TTL")

    p_stop = sub.add_parser(
        "stop", help="Trigger or clear Sidr persistent AI emergency-stop latch"
    )
    p_stop.add_argument("--clear", action="store_true", help="Clear active emergency-stop latch")
    p_stop.add_argument("--reason", default="Emergency stop triggered via CLI")
    p_stop.add_argument("--data-dir", default="", help="Override Sidr data directory")

    # Shared SUPPRESS-default parent parsers so flags work either before or after subcommands.
    def _suppressed_parent(*flags: str) -> argparse.ArgumentParser:
        p = argparse.ArgumentParser(add_help=False)
        for fl in flags:
            p.add_argument(fl, default=argparse.SUPPRESS)
        return p

    mem_common = _suppressed_parent("--data-dir")
    voice_common = _suppressed_parent("--data-dir")
    tasks_common = _suppressed_parent("--data-dir")
    res_common = _suppressed_parent("--config", "--data-dir")
    res_common.add_argument("--local-only", action="store_true", default=argparse.SUPPRESS)
    docs_common = _suppressed_parent("--config", "--data-dir")
    rtn_common = _suppressed_parent("--config", "--data-dir")
    vis_common = _suppressed_parent("--config", "--data-dir")
    dev_common = _suppressed_parent("--config", "--data-dir", "--project-root")
    dev_common.add_argument(
        "--strictness", default=argparse.SUPPRESS, choices=("balanced", "strict")
    )

    p_mem = sub.add_parser("memory", help="Manage structured SQLite AI persistent memory")
    p_mem.add_argument("--data-dir", default="", help="Override Sidr data directory")
    mem_sub = p_mem.add_subparsers(dest="memory_action", required=True)

    p_m_list = mem_sub.add_parser(
        "list", parents=[mem_common], help="List stored persistent memories"
    )
    p_m_list.add_argument("--category", default="", choices=("", *MEMORY_CATEGORIES))
    p_m_list.add_argument("--project", default="")
    p_m_list.add_argument("--limit", type=int, default=100)

    p_m_add = mem_sub.add_parser(
        "add", parents=[mem_common], help="Add a structured persistent memory"
    )
    p_m_add.add_argument("text", nargs="?", default="", help="Memory text")
    p_m_add.add_argument("--content", default="", help="Memory text (flag form)")
    p_m_add.add_argument("--category", default="", choices=("", *MEMORY_CATEGORIES))
    p_m_add.add_argument("--project", default="", help="Optional project scope")
    p_m_add.add_argument("--confidence", type=float, default=0.85)
    p_m_add.add_argument("--importance", type=float, default=0.65)
    p_m_add.add_argument("--ttl-days", type=float, default=None)

    p_m_search = mem_sub.add_parser(
        "search", parents=[mem_common], help="Hybrid search stored memories"
    )
    p_m_search.add_argument("text", nargs="?", default="", help="Search query")
    p_m_search.add_argument("--query", default="", help="Search query (flag form)")
    p_m_search.add_argument("--category", default="", choices=("", *MEMORY_CATEGORIES))
    p_m_search.add_argument("--project", default="")
    p_m_search.add_argument("--limit", type=int, default=10)

    p_m_del = mem_sub.add_parser(
        "delete", parents=[mem_common], help="Delete one or more stored memories"
    )
    p_m_del.add_argument("target_id", nargs="?", default="", help="Memory ID to delete")
    p_m_del.add_argument("--id", default="", help="Memory ID to delete (flag form)")
    p_m_del.add_argument("--query", default="", help="Delete matching memories")
    p_m_del.add_argument("--project", default="")
    p_m_del.add_argument("--category", default="", choices=("", *MEMORY_CATEGORIES))
    p_m_del.add_argument("--all", action="store_true", help="Clear all matching memories")

    p_m_exp = mem_sub.add_parser(
        "export", parents=[mem_common], help="Export SQLite memories to Markdown"
    )
    p_m_exp.add_argument("path", nargs="?", default="", help="Optional output Markdown path")
    p_m_exp.add_argument("--output", default="", help="Optional output Markdown path")

    p_m_imp = mem_sub.add_parser(
        "import", parents=[mem_common], help="Import Markdown memories into SQLite"
    )
    p_m_imp.add_argument("path", nargs="?", default="", help="Markdown file path")
    p_m_imp.add_argument("--input", default="", help="Markdown file path (flag form)")
    p_m_imp.add_argument("--markdown", default="", help="Inline Markdown content")

    p_m_sync = mem_sub.add_parser(
        "sync", parents=[mem_common], help="Export/import AES-256-GCM encrypted memory bundles"
    )
    p_m_sync.add_argument("sync_op", choices=("export", "import"))
    p_m_sync.add_argument("--sync-dir", default="")
    p_m_sync.add_argument("--passphrase", required=True)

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
    register_store_subparser(sub)

    p_desk = sub.add_parser("desktop", help="Inspect or run policy-gated native computer use")
    desk_sub = p_desk.add_subparsers(dest="desktop_action", required=True)
    desk_sub.add_parser("status", help="Inspect Wayland/Hyprland/Portal/OCR capabilities")
    p_d_cap = desk_sub.add_parser("capture", help="Capture region/window/screen via SafetyBroker")
    p_d_cap.add_argument("--mode", default="region", choices=("region", "window", "screen"))
    p_d_cap.add_argument("--geometry", default="", help="Optional grim geometry `x,y wxh`")
    p_d_cap.add_argument("--window", default="", help="Target window class/title/address")
    p_d_ocr = desk_sub.add_parser("ocr", help="Capture and extract local OCR text via SafetyBroker")
    p_d_ocr.add_argument("--mode", default="region", choices=("region", "window", "screen"))
    p_d_ocr.add_argument("--geometry", default="", help="Optional grim geometry `x,y wxh`")
    p_d_ocr.add_argument("--window", default="", help="Target window class/title/address")
    p_d_ocr.add_argument("--lang", default="eng", help="Tesseract OCR language")
    p_d_ann = desk_sub.add_parser(
        "annotate", help="Emit/clear a live non-destructive screen annotation overlay"
    )
    p_d_ann.add_argument("--x", type=float, default=0.0, help="Screen X coordinate")
    p_d_ann.add_argument("--y", type=float, default=0.0, help="Screen Y coordinate")
    p_d_ann.add_argument("--width", type=float, default=0.0, help="Optional box width")
    p_d_ann.add_argument("--height", type=float, default=0.0, help="Optional box height")
    p_d_ann.add_argument("--to-x", type=float, default=None, help="Optional arrow end X")
    p_d_ann.add_argument("--to-y", type=float, default=None, help="Optional arrow end Y")
    p_d_ann.add_argument(
        "--kind",
        default="pointer",
        choices=("pointer", "box", "arrow", "label"),
        help="Overlay annotation shape",
    )
    p_d_ann.add_argument("--label", default="", help="Callout badge text")
    p_d_ann.add_argument("--color", default="accent", help="Token color name or hex")
    p_d_ann.add_argument("--ttl-ms", type=int, default=4500, help="Auto-expiry duration (ms)")
    p_d_ann.add_argument("--id", default="default", help="Annotation slot identifier")
    p_d_ann.add_argument("--clear", action="store_true", help="Clear screen annotation overlay")
    p_d_ann.add_argument("--config", default="")
    p_d_ann.add_argument("--data-dir", default="")

    p_voice = sub.add_parser("voice", help="Local-first voice pipeline (PipeWire/VAD/STT/TTS)")
    p_voice.add_argument("--data-dir", default="", help="Optional Sidr data directory")
    voice_sub = p_voice.add_subparsers(dest="voice_action", required=True)
    voice_sub.add_parser(
        "status",
        parents=[voice_common],
        help="Show voice config, backends, mic mute & stop latch state",
    )
    voice_sub.add_parser(
        "devices", parents=[voice_common], help="List PipeWire/PulseAudio microphones & speakers"
    )
    p_v_ptt = voice_sub.add_parser(
        "ptt", parents=[voice_common], help="Run a single push-to-talk voice turn"
    )
    p_v_ptt.add_argument("--provider", default="auto")
    p_v_ptt.add_argument("--model", default="")
    p_v_ptt.add_argument("--conversation", default="")
    p_v_ptt.add_argument("--text", default="", help="Optional transcript override instead of mic")
    p_v_ptt.add_argument("--max-frames", type=int, default=220)
    p_v_ptt.add_argument("--no-speak", action="store_true", help="Skip TTS reply playback")
    p_v_say = voice_sub.add_parser(
        "say", parents=[voice_common], help="Speak text via policy-gated TTS"
    )
    p_v_say.add_argument("--text", required=True)
    p_v_say.add_argument("--voice", default="")
    p_v_say.add_argument("--speed", type=float, default=None)
    voice_sub.add_parser(
        "stop", parents=[voice_common], help="Immediately interrupt active TTS/voice capture"
    )
    p_v_dl = voice_sub.add_parser(
        "download-model",
        parents=[voice_common],
        help="Lazily download local ONNX Parakeet TDT speech recognition model files",
    )
    p_v_dl.add_argument("--target-dir", default="")

    p_tasks = sub.add_parser("tasks", help="Manage persistent background tasks & specialist agents")
    p_tasks.add_argument("--data-dir", default="", help="Override Sidr data directory")
    tasks_sub = p_tasks.add_subparsers(dest="tasks_action", required=True)

    p_t_list = tasks_sub.add_parser(
        "list", parents=[tasks_common], help="List persisted background tasks"
    )
    p_t_list.add_argument("--status", default="")
    p_t_list.add_argument("--limit", type=int, default=50)

    p_t_show = tasks_sub.add_parser(
        "show", parents=[tasks_common], help="Inspect a background task and its step checkpoints"
    )
    p_t_show.add_argument("task_id", nargs="?", default="", help="Task ID")
    p_t_show.add_argument("--id", default="", help="Task ID (flag form)")

    p_t_run = tasks_sub.add_parser(
        "run", parents=[tasks_common], help="Plan and run a background specialist task"
    )
    p_t_run.add_argument("goal_pos", nargs="?", default="", help="Task goal prompt")
    p_t_run.add_argument("--goal", default="", help="Task goal prompt (flag form)")
    p_t_run.add_argument("--title", default="")
    p_t_run.add_argument(
        "--specialist", default="auto", choices=("auto", "researcher", "coder", "organizer")
    )
    p_t_run.add_argument("--project-root", default="")
    p_t_run.add_argument("--steps-json", default="")
    p_t_run.add_argument("--approve-plan", action="store_true")
    p_t_run.add_argument("--plan-only", action="store_true")

    p_t_pause = tasks_sub.add_parser(
        "pause", parents=[tasks_common], help="Pause an active background task"
    )
    p_t_pause.add_argument("task_id", nargs="?", default="")
    p_t_pause.add_argument("--id", default="")
    p_t_pause.add_argument("--reason", default="")

    p_t_resume = tasks_sub.add_parser(
        "resume", parents=[tasks_common], help="Resume a paused, waiting, or failed task"
    )
    p_t_resume.add_argument("task_id", nargs="?", default="")
    p_t_resume.add_argument("--id", default="")
    p_t_resume.add_argument("--approve-plan", action="store_true")
    p_t_resume.add_argument(
        "--retry",
        action="store_true",
        help="Retry failed step without repeating completed steps",
    )
    p_t_resume.add_argument("--plan-only", action="store_true")

    p_t_cancel = tasks_sub.add_parser(
        "cancel", parents=[tasks_common], help="Cancel a task and clean up child processes"
    )
    p_t_cancel.add_argument("task_id", nargs="?", default="")
    p_t_cancel.add_argument("--id", default="")
    p_t_cancel.add_argument("--reason", default="Cancelled via CLI")

    tasks_sub.add_parser(
        "recover", parents=[tasks_common], help="Recover interrupted in-flight tasks from SQLite"
    )

    p_skills = sub.add_parser("skills", help="Manage declarative SKILL.md instruction packs")
    skills_sub = p_skills.add_subparsers(dest="skills_action", required=True)

    p_sk_list = skills_sub.add_parser("list", help="List builtin & local skills")
    p_sk_list.add_argument("--skills-dir", default="")
    p_sk_list.add_argument("--config", default="")
    p_sk_list.add_argument("--all", action="store_true")

    p_sk_insp = skills_sub.add_parser("inspect", help="Inspect a skill manifest and body")
    p_sk_insp.add_argument("name", nargs="?", default="")
    p_sk_insp.add_argument("--name", dest="name_flag", default="")
    p_sk_insp.add_argument("--skills-dir", default="")
    p_sk_insp.add_argument("--config", default="")

    p_sk_inst = skills_sub.add_parser("install", help="Validate & install local skill directory")
    p_sk_inst.add_argument("source", help="Path to local skill directory containing SKILL.md")
    p_sk_inst.add_argument("--dest-dir", default="")
    p_sk_inst.add_argument("--skills-dir", default="")
    p_sk_inst.add_argument("--config", default="")
    p_sk_inst.add_argument("--overwrite", action="store_true")

    p_sk_rem = skills_sub.add_parser("remove", help="Remove an installed local skill")
    p_sk_rem.add_argument("name", nargs="?", default="")
    p_sk_rem.add_argument("--name", dest="name_flag", default="")
    p_sk_rem.add_argument("--skills-dir", default="")
    p_sk_rem.add_argument("--config", default="")

    p_sk_val = skills_sub.add_parser("validate", help="Validate SKILL.md manifests & conflicts")
    p_sk_val.add_argument("target", nargs="?", default="")
    p_sk_val.add_argument("--skills-dir", default="")
    p_sk_val.add_argument("--config", default="")

    p_sk_en = skills_sub.add_parser("enable", help="Enable a skill in config.json")
    p_sk_en.add_argument("name", nargs="?", default="")
    p_sk_en.add_argument("--name", dest="name_flag", default="")
    p_sk_en.add_argument("--config", default="")

    p_sk_dis = skills_sub.add_parser("disable", help="Disable a skill in config.json")
    p_sk_dis.add_argument("name", nargs="?", default="")
    p_sk_dis.add_argument("--name", dest="name_flag", default="")
    p_sk_dis.add_argument("--config", default="")

    p_mcp = sub.add_parser("mcp", help="Manage Model Context Protocol (MCP) servers & tools")
    mcp_sub = p_mcp.add_subparsers(dest="mcp_action", required=True)

    p_mcp_list = mcp_sub.add_parser("list", help="List configured MCP servers (0 processes)")
    p_mcp_list.add_argument("--config", default="")
    p_mcp_list.add_argument("--mcp-json", default="")

    p_mcp_stat = mcp_sub.add_parser("status", help="Probe MCP servers & report health/policy")
    p_mcp_stat.add_argument("--config", default="")
    p_mcp_stat.add_argument("--mcp-json", default="")

    p_mcp_tools = mcp_sub.add_parser("tools", help="Discover and list MCP tools from registry")
    p_mcp_tools.add_argument("--server", default="")
    p_mcp_tools.add_argument("--config", default="")
    p_mcp_tools.add_argument("--mcp-json", default="")

    p_mcp_en = mcp_sub.add_parser("enable", help="Enable a configured MCP server")
    p_mcp_en.add_argument("name", nargs="?", default="")
    p_mcp_en.add_argument("--name", dest="name_flag", default="")
    p_mcp_en.add_argument("--config", default="")
    p_mcp_en.add_argument("--mcp-json", default="")

    p_mcp_dis = mcp_sub.add_parser("disable", help="Disable a configured MCP server")
    p_mcp_dis.add_argument("name", nargs="?", default="")
    p_mcp_dis.add_argument("--name", dest="name_flag", default="")
    p_mcp_dis.add_argument("--config", default="")
    p_mcp_dis.add_argument("--mcp-json", default="")

    p_mcp_test = mcp_sub.add_parser("test", help="Test initialize/tools/list/ping on MCP server")
    p_mcp_test.add_argument("name", nargs="?", default="")
    p_mcp_test.add_argument("--name", dest="name_flag", default="")
    p_mcp_test.add_argument("--config", default="")
    p_mcp_test.add_argument("--mcp-json", default="")

    p_res = sub.add_parser("research", help="Local-first web search and SSRF-safe URL fetch")
    p_res.add_argument("--config", default="")
    p_res.add_argument("--data-dir", default="")
    p_res.add_argument("--local-only", action="store_true")
    res_sub = p_res.add_subparsers(dest="research_action", required=True)

    p_r_q = res_sub.add_parser(
        "query", parents=[res_common], help="Search the web with query expansion & dedup"
    )
    p_r_q.add_argument("text", nargs="?", default="")
    p_r_q.add_argument("--query", default="")
    p_r_q.add_argument("--provider", default="")
    p_r_q.add_argument("--limit", type=int, default=6)

    p_r_f = res_sub.add_parser(
        "fetch", parents=[res_common], help="Fetch URL safely and extract readable text"
    )
    p_r_f.add_argument("target_url", nargs="?", default="")
    p_r_f.add_argument("--url", default="")

    p_docs = sub.add_parser("docs", help="Lightweight local SQLite FTS5 document intelligence")
    p_docs.add_argument("--config", default="")
    p_docs.add_argument("--data-dir", default="")
    docs_sub = p_docs.add_subparsers(dest="docs_action", required=True)

    p_d_idx = docs_sub.add_parser(
        "index", parents=[docs_common], help="Index local files/directories via PathPolicy"
    )
    p_d_idx.add_argument("target_path", nargs="?", default="")
    p_d_idx.add_argument("--path", default="")
    p_d_idx.add_argument("--collection", default="default")
    p_d_idx.add_argument("--force", action="store_true")

    p_d_srch = docs_sub.add_parser(
        "search", parents=[docs_common], help="Search indexed document chunks"
    )
    p_d_srch.add_argument("text", nargs="?", default="")
    p_d_srch.add_argument("--query", default="")
    p_d_srch.add_argument("--collection", default="")
    p_d_srch.add_argument("--limit", type=int, default=8)

    p_d_list = docs_sub.add_parser(
        "list", parents=[docs_common], help="List indexed documents & FTS5 stats"
    )
    p_d_list.add_argument("--collection", default="")
    p_d_list.add_argument("--limit", type=int, default=100)

    p_d_rem = docs_sub.add_parser(
        "remove", parents=[docs_common], help="Remove an indexed document by ID or path"
    )
    p_d_rem.add_argument("target_id", nargs="?", default="")
    p_d_rem.add_argument("--target", default="")

    p_rtn = sub.add_parser(
        "routines", help="Manage zero-idle-RAM persistent routines, reminders & automation"
    )
    p_rtn.add_argument("--config", default="")
    p_rtn.add_argument("--data-dir", default="")
    rtn_sub = p_rtn.add_subparsers(dest="routines_action", required=True)

    p_rt_list = rtn_sub.add_parser(
        "list", parents=[rtn_common], help="List persisted routines and reminders"
    )
    p_rt_list.add_argument(
        "--all", action="store_true", help="Include completed one-shot reminders"
    )
    p_rt_list.add_argument("--enabled-only", action="store_true")
    p_rt_list.add_argument("--kind", default="", choices=("", *VALID_ROUTINE_KINDS))

    p_rt_add = rtn_sub.add_parser(
        "add", parents=[rtn_common], help="Schedule a routine in automation.db"
    )
    p_rt_add.add_argument("name_pos", nargs="?", default="", help="Routine name")
    p_rt_add.add_argument("--name", default="", help="Routine name (flag form)")
    p_rt_add.add_argument("--kind", default="agent_prompt", choices=VALID_ROUTINE_KINDS)
    p_rt_add.add_argument("--schedule-type", default="daily", choices=VALID_SCHEDULE_TYPES)
    p_rt_add.add_argument(
        "--schedule",
        default="08:00",
        help="HH:MM, interval, ISO time, or weekly expr",
    )
    p_rt_add.add_argument("--timezone", default="", help="IANA timezone or 'local'")
    p_rt_add.add_argument("--prompt", default="")
    p_rt_add.add_argument("--condition-type", default="")
    p_rt_add.add_argument("--condition-json", default="")
    p_rt_add.add_argument("--payload-json", default="")
    p_rt_add.add_argument("--one-shot", action="store_true")
    p_rt_add.add_argument("--disabled", action="store_true")

    p_rt_rem = rtn_sub.add_parser(
        "remind", parents=[rtn_common], help="Create a one-time scheduled reminder"
    )
    p_rt_rem.add_argument("message_pos", nargs="?", default="", help="Reminder message")
    p_rt_rem.add_argument("--message", default="", help="Reminder message (flag form)")
    p_rt_rem.add_argument("--at", default="+15m", help="Relative (+15m, in 2h) or ISO timestamp")
    p_rt_rem.add_argument("--name", default="")
    p_rt_rem.add_argument("--timezone", default="")
    p_rt_rem.add_argument("--no-notify", action="store_true")

    for act_name, act_help in (
        ("enable", "Enable a routine"),
        ("disable", "Disable a routine"),
        ("remove", "Remove a routine"),
    ):
        p_act = rtn_sub.add_parser(act_name, parents=[rtn_common], help=act_help)
        p_act.add_argument("target", nargs="?", default="")
        p_act.add_argument("--name", default="")
        p_act.add_argument("--id", default="")

    p_rt_run = rtn_sub.add_parser(
        "run", parents=[rtn_common], help="Run a routine immediately through SafetyBroker"
    )
    p_rt_run.add_argument("target", nargs="?", default="")
    p_rt_run.add_argument("--name", default="")
    p_rt_run.add_argument("--id", default="")
    p_rt_run.add_argument("--allow-disabled", action="store_true")
    p_rt_run.add_argument("--no-notify", action="store_true")

    p_rt_tick = rtn_sub.add_parser(
        "tick", parents=[rtn_common], help="Evaluate and run due scheduled/conditional routines"
    )
    p_rt_tick.add_argument("--now", type=float, default=None)
    p_rt_tick.add_argument("--no-notify", action="store_true")

    p_rt_hist = rtn_sub.add_parser(
        "history", parents=[rtn_common], help="Show routine execution history"
    )
    p_rt_hist.add_argument("--routine", default="")
    p_rt_hist.add_argument("--limit", type=int, default=50)

    p_rt_sys = rtn_sub.add_parser(
        "systemd-sync",
        parents=[rtn_common],
        help="Generate/sync sidr-automation.timer/.service user units",
    )
    p_rt_sys.add_argument("--enable", action="store_true")
    p_rt_sys.add_argument("--disable", action="store_true")
    p_rt_sys.add_argument("--calendar", default="*:0/1")
    p_rt_sys.add_argument("--unit-dir", default="")
    p_rt_sys.add_argument("--no-systemctl", action="store_true")

    p_vis = sub.add_parser(
        "visual", help="Validate, render, and export structured Visual Intelligence payloads"
    )
    p_vis.add_argument("--config", default="")
    p_vis.add_argument("--data-dir", default="")
    vis_sub = p_vis.add_subparsers(dest="visual_action", required=True)

    for vis_cmd, vis_help in (
        ("render", "Validate and render a visual payload or diagnostic preset"),
        ("export", "Export a visual payload to Markdown, SVG, or JSON"),
    ):
        p_v = vis_sub.add_parser(vis_cmd, parents=[vis_common], help=vis_help)
        p_v.add_argument("--input", default="", help="Path to JSON visual payload")
        p_v.add_argument("--json", default="", help="Inline JSON visual payload")
        p_v.add_argument("--task-id", default="", help="Render task plan from tasks.db")
        p_v.add_argument("--preset", default="", choices=("", "diagnostics", "sample"))
        default_fmt = "markdown" if vis_cmd == "export" else "json"
        p_v.add_argument("--format", default=default_fmt, choices=("json", "markdown", "svg"))
        p_v.add_argument("--theme", default="auto", choices=("auto", "dark", "light"))
        if vis_cmd == "render":
            p_v.add_argument(
                "--emit", action="store_true", help="Emit visual.rendered JSONL + IPC"
            )
        else:
            p_v.add_argument("--output", default="", help="Optional output file path")

    p_dev = sub.add_parser(
        "dev", help="Scoped Developer Workspace inspection, sandboxed tests, review & Git commits"
    )
    p_dev.add_argument("--config", default="")
    p_dev.add_argument("--data-dir", default="")
    p_dev.add_argument("--project-root", default="", help="Explicit repository root path")
    p_dev.add_argument("--strictness", default="balanced", choices=("balanced", "strict"))
    dev_sub = p_dev.add_subparsers(dest="dev_action", required=True)

    dev_sub.add_parser(
        "status", parents=[dev_common], help="Inspect workspace metadata and git status"
    )

    p_dv_diff = dev_sub.add_parser(
        "diff", parents=[dev_common], help="Inspect scrubbed repository unified diff"
    )
    p_dv_diff.add_argument("--staged", action="store_true")
    p_dv_diff.add_argument("--base", default="")
    p_dv_diff.add_argument("--target", default="")
    p_dv_diff.add_argument("--path", dest="paths", action="append", default=[])
    p_dv_diff.add_argument("--max-chars", type=int, default=16000)

    p_dv_test = dev_sub.add_parser(
        "test", parents=[dev_common], help="Run sandboxed test/lint/build command"
    )
    p_dv_test.add_argument("--kind", default="auto", choices=("auto", "test", "lint", "build"))
    p_dv_test.add_argument("--command", dest="command_str", default="")
    p_dv_test.add_argument("--timeout", type=float, default=30.0)

    p_dv_rev = dev_sub.add_parser(
        "review", parents=[dev_common], help="Run structured local code review on diff"
    )
    p_dv_rev.add_argument("--staged", action="store_true")
    p_dv_rev.add_argument("--base", default="")
    p_dv_rev.add_argument("--visual", action="store_true", help="Include VisualPayload checklist")
    p_dv_rev.add_argument("--emit", action="store_true", help="Emit visual.rendered JSONL + IPC")

    p_dv_com = dev_sub.add_parser(
        "commit", parents=[dev_common], help="Preview and queue Tier 2 approval for git commit"
    )
    p_dv_com.add_argument("-m", "--message", required=True, help="Commit message")
    p_dv_com.add_argument("--stage", action="append", default=[], help="Specific paths to stage")
    p_dv_com.add_argument("--all", action="store_true", help="Include all tracked modified files")
    p_dv_com.add_argument(
        "--dry-run", action="store_true", help="Preview diff without queuing approval"
    )
    p_dv_com.add_argument("--force", action="store_true")
    p_dv_com.add_argument("--amend", action="store_true")

    p_doc = sub.add_parser(
        "doctor",
        help="Inspect ShellConfig, SQLite databases, SafetyBroker & runtime subsystem health",
    )
    p_doc.add_argument("--config", default="")
    p_doc.add_argument("--data-dir", default="")
    p_doc.add_argument("--pretty", action="store_true", help="Pretty-print JSON diagnostics")
    p_doc.add_argument(
        "--bundle",
        nargs="?",
        const="",
        default=None,
        help="Write a secret-redacted .tar.gz support bundle to PATH (or default data dir)",
    )

    p_daemon = sub.add_parser(
        "daemon",
        help="Manage optional auto-idle Unix socket daemon for sub-15ms AI turns",
    )
    d_sub = p_daemon.add_subparsers(dest="daemon_action", required=True)
    d_start = d_sub.add_parser("start", help="Start Unix socket daemon")
    d_start.add_argument("--foreground", action="store_true")
    d_start.add_argument("--socket", default="")
    d_start.add_argument("--data-dir", default="")
    d_start.add_argument("--idle-ttl", type=float, default=None)
    d_stop = d_sub.add_parser("stop", help="Stop running daemon")
    d_stop.add_argument("--socket", default="")
    d_stat = d_sub.add_parser("status", help="Query daemon health")
    d_stat.add_argument("--socket", default="")

    p_fb = sub.add_parser("feedback", help="Record thumbs-up/down turn feedback for memory tuning")
    fb_grp = p_fb.add_mutually_exclusive_group()
    fb_grp.add_argument("--good", action="store_true")
    fb_grp.add_argument("--bad", action="store_true")
    p_fb.add_argument("--note", default="")
    p_fb.add_argument("--conversation", default="")
    p_fb.add_argument("--provider", default="")
    p_fb.add_argument("--model", default="")
    p_fb.add_argument("--data-dir", default="")

    p_sec = sub.add_parser("secrets", help="Read or update provider secrets via stdin")
    sec_sub = p_sec.add_subparsers(dest="secrets_action", required=True)
    p_sec_get = sec_sub.add_parser("get-json", help="Export configured secrets/endpoints as JSON")
    p_sec_get.add_argument("--env-file", default="")
    p_sec_get.add_argument("--file-only", action="store_true")
    p_sec_batch = sec_sub.add_parser("set-batch", help="Update multiple secrets from stdin JSON")
    p_sec_batch.add_argument("--stdin", action="store_true", required=True)
    p_sec_batch.add_argument("--env-file", default="")
    p_sec_one = sec_sub.add_parser("set", help="Store a single secret read from stdin")
    p_sec_one.add_argument("--key", required=True)
    p_sec_one.add_argument("--stdin", action="store_true", required=True)
    p_sec_one.add_argument("--env-file", default="")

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
    if args.command == "stop":
        return cmd_stop(args)
    if args.command == "tasks":
        return cmd_tasks(args)
    if args.command == "desktop":
        return cmd_desktop(args)
    if args.command == "voice":
        return cmd_voice(args)
    if args.command == "memory":
        return cmd_memory(args)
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
    if args.command == "store":
        return handle_store_args(args)
    if args.command == "skills":
        return cmd_skills(args)
    if args.command == "mcp":
        return cmd_mcp(args)
    if args.command == "research":
        return cmd_research(args)
    if args.command == "docs":
        return cmd_docs(args)
    if args.command == "routines":
        return cmd_routines(args)
    if args.command == "visual":
        return cmd_visual(args)
    if args.command == "dev":
        return cmd_dev(args)
    if args.command == "doctor":
        return cmd_doctor(args)
    if args.command == "daemon":
        return cmd_daemon(args)
    if args.command == "feedback":
        return cmd_feedback(args)
    if args.command == "secrets":
        return cmd_secrets(args)
    return 1


if __name__ == "__main__":
    sys.exit(main())
