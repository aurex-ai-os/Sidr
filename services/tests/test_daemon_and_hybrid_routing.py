"""Tests for hybrid slot routing, Retry-After / 402 error classification, lite mode & daemon."""

from __future__ import annotations

import json
import sys
import time
from collections.abc import Iterator
from pathlib import Path
from typing import Any

import pytest
from pydantic_ai.models.test import TestModel
from sidr_ai import cli as sidr_cli
from sidr_ai.agent import AgentRequest, SidrAgentRunner
from sidr_ai.providers.base import (
    ProbeResult,
    ProviderAdapter,
    ResolvedProvider,
    TaskRequirements,
)
from sidr_ai.providers.capabilities import (
    classify_hybrid_slot,
    infer_model_capabilities,
    resolve_effort,
)
from sidr_ai.providers.failover import classify_error, parse_retry_after_s
from sidr_ai.providers.registry import ProviderRegistry
from sidr_ai.providers.router import ProviderRouter
from sidr_ai.runtime.daemon import SidrDaemonServer, try_daemon_call

from ai_shell.config import ConfigValidationError, ShellConfig


def test_classify_hybrid_slot_and_effort_ladder() -> None:
    assert classify_hybrid_slot("look at the screen") == "computer"
    assert classify_hybrid_slot("refactor this multi-file python module") == "code"
    assert classify_hybrid_slot("draw a flowchart of the auth loop") == "draw"
    assert classify_hybrid_slot("search the web for latest benchmarks") == "web"
    assert classify_hybrid_slot("delegate a background agent task") == "agents"
    assert classify_hybrid_slot("write a short haiku about mountain fog") == ""

    levels = {"computer": "low", "code": "max", "bad": "super"}
    assert resolve_effort("computer", levels) == "low"
    assert resolve_effort("code", levels) == "max"
    assert resolve_effort("code", levels, supported=("low", "medium", "high")) == "high"
    assert resolve_effort("bad", levels) == "low"
    assert resolve_effort("code", {"code": "off"}) is None


def test_parse_retry_after_and_billing_credit() -> None:
    assert parse_retry_after_s("Rate limit exceeded; retry-after: 42") == 42.0
    assert parse_retry_after_s("Please retry in 1.5s") == 1.5
    assert parse_retry_after_s("try again in 2m") == 120.0
    assert parse_retry_after_s("unknown error") is None

    ec_rate = classify_error("HTTP 429 too many requests; retry after 19s")
    assert ec_rate.kind == "rate_limit"
    assert ec_rate.retry_after_s == 19.0

    ec_bill = classify_error("HTTP 402 Payment Required: credit balance exhausted")
    assert ec_bill.kind == "billing_credit"
    assert ec_bill.retryable is False
    assert (ec_bill.retry_after_s or 0.0) >= 300.0


def test_resolve_for_slot_with_sticky_session(tmp_path: Path) -> None:
    now = 1000.0

    def fake_clock() -> float:
        return now

    cfg = ShellConfig()
    cfg.ai.provider_priority = ["openai", "anthropic", "offline"]
    cfg.ai.hybrid_slots = {
        "computer": "openai:gpt-4o-mini",
        "code": "anthropic:claude-sonnet-4",
    }
    cfg.ai.effort_levels = {"default": "low", "code": "high"}

    sec_file = tmp_path / "secrets.env"
    sec_file.write_text("OPENAI_API_KEY=sk-test\nANTHROPIC_API_KEY=sk-ant-test\n", encoding="utf-8")

    class _StubAdapter(ProviderAdapter):
        def __init__(self, prov_name: str, mod_name: str) -> None:
            self.name = prov_name
            self.mod_name = mod_name
            self.is_local_adapter = prov_name == "offline"

        def probe(self, secrets: dict[str, str], *, timeout: float = 2.0) -> ProbeResult:
            del secrets, timeout
            cap = infer_model_capabilities(self.name, self.mod_name)
            return ProbeResult(
                provider=self.name,
                configured=True,
                reachable=True,
                is_local=self.is_local_adapter,
                models=[self.mod_name],
                capabilities_by_model={self.mod_name: cap},
            )

        def resolve(
            self,
            secrets: dict[str, str],
            preferred_model: str = "",
            *,
            task_req: TaskRequirements | None = None,
            local_only: bool = False,
            explicit_request: bool = False,
            probe_result: ProbeResult | None = None,
        ) -> ResolvedProvider | None:
            del secrets, task_req, local_only, explicit_request, probe_result
            chosen = preferred_model or self.mod_name
            return ResolvedProvider(
                provider=self.name,
                model=chosen,
                capabilities=infer_model_capabilities(self.name, chosen),
            )

        def build_pydantic_model(self, resolved: ResolvedProvider) -> Any | None:
            del resolved
            return None

        def stream_chat(
            self,
            resolved: ResolvedProvider,
            system_prompt: str,
            user_prompt: str,
        ) -> Iterator[str]:
            del resolved, system_prompt, user_prompt
            yield "ok"

    reg = ProviderRegistry(
        adapters={
            "openai": _StubAdapter("openai", "gpt-4o-mini"),
            "anthropic": _StubAdapter("anthropic", "claude-sonnet-4"),
            "offline": _StubAdapter("offline", "sidr-offline"),
        },
        data_dir=tmp_path,
        probe_ttl_s=9999.0,
        clock=fake_clock,
    )

    router = ProviderRouter(
        sec_file,
        config=cfg,
        data_dir=tmp_path,
        registry=reg,
        clock=fake_clock,
    )

    res_def, slot_def, eff_def = router.resolve_for_slot("hi")
    assert slot_def == "default"
    assert eff_def == "low"
    assert res_def.provider == "openai"

    # Explicit non-default slot switches to configured slot model.
    res_code, slot_code, eff_code = router.resolve_for_slot(
        "debug pytest failure",
        task_req=TaskRequirements(task="coding", requires_tools=True),
    )
    assert slot_code == "code"
    assert eff_code == "high"
    assert res_code.provider == "anthropic"

    # Sticky window holds code slot for substantive follow-ups (> 24 chars) until TTL expires.
    res_follow, slot_follow, _ = router.resolve_for_slot(
        "please continue explaining the fix in detail"
    )
    assert slot_follow == "code"
    assert res_follow.provider == "anthropic"

    now += 200.0
    res_expired, slot_expired, _ = router.resolve_for_slot(
        "please continue explaining the fix in detail"
    )
    assert slot_expired == "default"
    assert res_expired.provider == "openai"


def test_config_new_fields_and_validation() -> None:
    cfg = ShellConfig.from_dict(
        {
            "ai": {
                "lite_mode": True,
                "notch_style": "top_spread",
                "companion_size": "compact",
                "daemon_idle_ttl_s": 180.0,
                "hybrid_slots": {"code": "openai:gpt-4o-mini"},
                "effort_levels": {"default": "medium"},
            },
            "voice": {
                "stt_backend": "parakeet",
                "tts_backend": "voicestudio",
                "live_mode": True,
                "sfx_enabled": True,
            },
            "automation": {
                "focus_distractions": ["discord", "steam"],
            },
        }
    )
    assert cfg.ai.lite_mode is True
    assert cfg.ai.notch_style == "top_spread"
    assert cfg.ai.companion_size == "compact"
    assert cfg.voice.stt_backend == "parakeet"
    assert cfg.voice.tts_backend == "voicestudio"
    assert cfg.voice.live_mode is True
    assert cfg.automation.focus_distractions == ["discord", "steam"]

    with pytest.raises(ConfigValidationError):
        ShellConfig.from_dict({"ai": {"notch_style": "invalid"}})
    with pytest.raises(ConfigValidationError):
        ShellConfig.from_dict({"ai": {"daemon_idle_ttl_s": 3.0}})


def test_agent_lite_mode_and_feedback_cli(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    cfg = ShellConfig()
    cfg.safety.local_only = True
    runner = SidrAgentRunner(data_dir=tmp_path, config=cfg)
    events: list[dict[str, object]] = []
    monkeypatch.setattr(
        sys.modules["sidr_ai.agent"],
        "emit_event",
        lambda kind, **kw: events.append({"type": kind, **kw}) or {"type": kind, **kw},
    )

    out = runner.run_turn(
        AgentRequest(
            prompt="hello",
            model_override=TestModel(custom_output_text="ok", call_tools=[]),
            lite_mode=True,
        ),
        emit_stdout=True,
    )
    assert out["ok"] is True
    thinking = [e for e in events if e.get("type") == "thinking"]
    assert thinking and thinking[0].get("lite_mode") is True

    rc = sidr_cli.main(
        [
            "feedback",
            "--good",
            "--note",
            "Concise formatting",
            "--data-dir",
            str(tmp_path),
        ]
    )
    assert rc == 0
    captured = capsys.readouterr().out.strip()
    fb = json.loads(captured)
    assert fb["ok"] is True
    assert fb["rating"] == "good"
    memories = runner.memory.list_memories()
    assert any("Concise formatting" in m.content for m in memories)


def test_daemon_socket_ping_keepalive_and_idle_ttl(tmp_path: Path) -> None:
    sock = tmp_path / "sidr-test.sock"
    srv = SidrDaemonServer(
        socket_path=sock,
        data_dir=tmp_path,
        idle_ttl_s=0.15,
    )
    srv.start_background()
    try:
        pong = try_daemon_call("ping", socket_path=sock, timeout_s=1.0)
        assert pong is not None and pong["ok"] is True

        pinned = try_daemon_call(
            "keep_alive",
            {"reason": "companion", "active": True},
            socket_path=sock,
            timeout_s=1.0,
        )
        assert pinned is not None and pinned["active"] is True

        # Wait past idle_ttl_s while keep_alive pin is held -> still alive.
        time.sleep(0.22)
        stat = try_daemon_call("status", socket_path=sock, timeout_s=1.0)
        assert stat is not None and "companion" in stat["keep_alive"]

        # Unpin -> idle monitor exits daemon promptly.
        try_daemon_call(
            "keep_alive",
            {"reason": "companion", "active": False},
            socket_path=sock,
            timeout_s=1.0,
        )
        deadline = time.monotonic() + 1.5
        while time.monotonic() < deadline and not srv._stop_event.is_set():
            time.sleep(0.03)
        assert srv._stop_event.is_set()
    finally:
        srv.close()


def test_effort_mapping_and_bin_sidr_doctor_flags(tmp_path: Path) -> None:
    import subprocess

    from sidr_ai.agent import _map_effort_to_thinking

    assert _map_effort_to_thinking("off") is False
    assert _map_effort_to_thinking("low") == "low"
    assert _map_effort_to_thinking("ultra") == "max"
    assert _map_effort_to_thinking("") is None

    repo_root = Path(__file__).resolve().parents[2]
    proc = subprocess.run(
        [str(repo_root / "bin" / "sidr"), "doctor", "--data-dir", str(tmp_path)],
        capture_output=True,
        text=True,
        timeout=15.0,
        check=False,
    )
    assert proc.returncode == 0
    doc = json.loads(proc.stdout)
    assert doc.get("ok") is True and doc.get("status") == "healthy"
