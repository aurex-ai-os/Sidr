"""Optional auto-idle Unix-domain socket daemon for sub-15ms Sidr AI responsiveness."""

from __future__ import annotations

import contextlib
import json
import os
import socket
import threading
import time
from collections.abc import Callable
from pathlib import Path
from typing import TYPE_CHECKING, Any

from ai_shell.config import ShellConfig, load_config

if TYPE_CHECKING:
    from ..agent import SidrAgentRunner


def default_daemon_socket_path() -> Path:
    """Return user-private Unix socket path under $XDG_RUNTIME_DIR or ~/.local/share/sidr."""
    xdg_rt = os.environ.get("XDG_RUNTIME_DIR", "").strip()
    if xdg_rt:
        return Path(xdg_rt) / "sidr-ai.sock"
    return Path.home() / ".local" / "share" / "sidr" / "sidr-ai.sock"


class SidrDaemonServer:
    """Single-user Unix socket JSON-lines server keeping warm AI state until idle TTL."""

    def __init__(
        self,
        *,
        socket_path: Path | None = None,
        config: ShellConfig | None = None,
        config_path: Path | None = None,
        data_dir: Path | None = None,
        idle_ttl_s: float | None = None,
        runner_factory: Callable[[], SidrAgentRunner] | None = None,
        clock: Callable[[], float] | None = None,
    ) -> None:
        self.socket_path = (socket_path or default_daemon_socket_path()).expanduser()
        self.config_path = config_path
        self.config = config if config is not None else load_config(config_path)
        self.data_dir = data_dir
        self.idle_ttl_s = (
            float(idle_ttl_s)
            if idle_ttl_s is not None
            else float(self.config.ai.daemon_idle_ttl_s)
        )
        self._runner_factory = runner_factory
        self._runner: SidrAgentRunner | None = None
        self._clock = clock or time.monotonic
        self._started_at = time.time()
        self._last_activity = float(self._clock())
        self._request_count = 0
        self._stop_event = threading.Event()
        self._lock = threading.Lock()
        self._srv_sock: socket.socket | None = None
        self._thread: threading.Thread | None = None
        self._keep_alive_reasons: set[str] = set()

    def _get_runner(self) -> SidrAgentRunner:
        if self._runner is None:
            if self._runner_factory is not None:
                self._runner = self._runner_factory()
            else:
                from ..agent import SidrAgentRunner

                self._runner = SidrAgentRunner(
                    data_dir=self.data_dir,
                    config=self.config,
                    config_path=self.config_path,
                )
        return self._runner

    def set_keep_alive(self, reason: str, active: bool) -> None:
        with self._lock:
            if active:
                self._keep_alive_reasons.add(reason)
            else:
                self._keep_alive_reasons.discard(reason)

    def _touch(self) -> None:
        with self._lock:
            self._last_activity = float(self._clock())

    def handle_payload(self, req: dict[str, Any]) -> dict[str, Any]:
        """Dispatch a single JSON-lines request synchronously and return a response dict."""
        self._touch()
        with self._lock:
            self._request_count += 1

        cmd = str(req.get("cmd") or "").strip().lower()
        raw_args = req.get("args")
        args: dict[str, Any] = raw_args if isinstance(raw_args, dict) else {}

        if cmd == "ping":
            return {"ok": True, "pong": True, "pid": os.getpid()}

        if cmd == "status":
            with self._lock:
                idle_s = max(0.0, float(self._clock()) - self._last_activity)
                reasons = sorted(self._keep_alive_reasons)
                req_cnt = self._request_count
            return {
                "ok": True,
                "running": True,
                "pid": os.getpid(),
                "socket": str(self.socket_path),
                "started_at": self._started_at,
                "idle_s": round(idle_s, 3),
                "idle_ttl_s": self.idle_ttl_s,
                "keep_alive": reasons,
                "requests": req_cnt,
            }

        if cmd in ("stop", "shutdown"):
            self._stop_event.set()
            return {"ok": True, "stopping": True}

        if cmd == "providers":
            runner = self._get_runner()
            force = bool(args.get("refresh", False))
            return {"ok": True, **runner.router.probe_all(force_refresh=force)}

        if cmd == "doctor":
            from ..observability import collect_runtime_health

            return collect_runtime_health(
                config_path=self.config_path,
                data_dir=self.data_dir,
            )

        if cmd == "ask":
            prompt = str(args.get("prompt") or "").strip()
            if not prompt:
                return {"ok": False, "error": "prompt is required"}
            from ..agent import AgentRequest

            runner = self._get_runner()
            if runner.broker.is_emergency_stopped():
                return {"ok": False, "stopped": True, "error": "Emergency stop latch active."}
            agent_req = AgentRequest(
                prompt=prompt,
                provider=str(args.get("provider") or "auto"),
                model=str(args.get("model") or ""),
                strictness=str(args.get("strictness") or "balanced"),
                memory_paused=bool(args.get("memory_paused", False)),
                context=args.get("context") if isinstance(args.get("context"), dict) else None,
                conversation_id=str(args.get("conversation_id") or ""),
                failover_enabled=(
                    bool(args["failover_enabled"]) if "failover_enabled" in args else None
                ),
                max_retries_per_provider=(
                    int(args["max_retries_per_provider"])
                    if "max_retries_per_provider" in args
                    and args["max_retries_per_provider"] is not None
                    else None
                ),
                lite_mode=bool(args.get("lite_mode", False))
                if "lite_mode" in args
                else None,
            )
            return runner.run_turn(agent_req, emit_stdout=False)

        if cmd == "keep_alive":
            reason = str(args.get("reason") or "companion").strip()
            active = bool(args.get("active", True))
            self.set_keep_alive(reason, active)
            return {"ok": True, "reason": reason, "active": active}

        return {"ok": False, "error": f"Unknown daemon command: {cmd}"}

    def _serve_client(self, conn: socket.socket) -> None:
        try:
            with conn, conn.makefile("r", encoding="utf-8", errors="replace") as rfh:
                for raw in rfh:
                    line = raw.strip()
                    if not line:
                        continue
                    try:
                        payload = json.loads(line)
                        if not isinstance(payload, dict):
                            resp: dict[str, Any] = {
                                "ok": False,
                                "error": "Request must be a JSON object",
                            }
                        else:
                            resp = self.handle_payload(payload)
                    except Exception as exc:
                        resp = {"ok": False, "error": str(exc)}
                    out = (json.dumps(resp, ensure_ascii=False) + "\n").encode("utf-8")
                    conn.sendall(out)
        except OSError:
            pass

    def start_background(self) -> Path:
        """Bind socket (mode 0600) and start accept loop in a daemon thread."""
        self.socket_path.parent.mkdir(parents=True, exist_ok=True)
        if self.socket_path.exists():
            with contextlib.suppress(OSError):
                self.socket_path.unlink()

        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(str(self.socket_path))
        with contextlib.suppress(OSError):
            os.chmod(self.socket_path, 0o600)
        srv.listen(16)
        srv.settimeout(0.25)
        self._srv_sock = srv
        self._stop_event.clear()

        def _loop() -> None:
            try:
                while not self._stop_event.is_set():
                    if self.idle_ttl_s > 0.0:
                        with self._lock:
                            idle_s = float(self._clock()) - self._last_activity
                            pinned = bool(self._keep_alive_reasons)
                        if not pinned and idle_s >= self.idle_ttl_s:
                            break
                    try:
                        conn, _ = srv.accept()
                    except TimeoutError:
                        continue
                    except OSError:
                        break
                    t = threading.Thread(target=self._serve_client, args=(conn,), daemon=True)
                    t.start()
            finally:
                self.close()

        self._thread = threading.Thread(target=_loop, daemon=True)
        self._thread.start()
        return self.socket_path

    def serve_forever(self) -> None:
        """Run accept loop until stopped or idle TTL expires."""
        self.start_background()
        if self._thread is not None:
            self._thread.join()

    def close(self) -> None:
        self._stop_event.set()
        if self._srv_sock is not None:
            with contextlib.suppress(OSError):
                self._srv_sock.close()
            self._srv_sock = None
        if self.socket_path.exists():
            with contextlib.suppress(OSError):
                self.socket_path.unlink()


def try_daemon_call(
    cmd: str,
    args: dict[str, Any] | None = None,
    *,
    socket_path: Path | None = None,
    timeout_s: float = 5.0,
) -> dict[str, Any] | None:
    """Send a single JSONL request to a live Sidr daemon; return None if unreachable."""
    target = (socket_path or default_daemon_socket_path()).expanduser()
    if not target.exists():
        return None
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as cli_sock:
            cli_sock.settimeout(timeout_s)
            cli_sock.connect(str(target))
            req_line = (
                json.dumps({"cmd": cmd, "args": args or {}}, ensure_ascii=False) + "\n"
            ).encode("utf-8")
            cli_sock.sendall(req_line)
            with cli_sock.makefile("r", encoding="utf-8") as rfh:
                line = rfh.readline()
                if not line:
                    return None
                parsed = json.loads(line)
                return parsed if isinstance(parsed, dict) else None
    except OSError:
        return None
    except json.JSONDecodeError:
        return None
