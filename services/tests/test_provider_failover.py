"""Phase 1 tests: Model capability routing, strict local_only policy, health cache & failover."""

from __future__ import annotations

import asyncio
import json
from pathlib import Path
from typing import Any

import pytest
from pydantic_ai.messages import ModelMessage, ModelResponse, TextPart
from pydantic_ai.models.function import AgentInfo, FunctionModel
from sidr_ai import cli as sidr_cli
from sidr_ai.agent import AgentRequest, SidrAgentRunner
from sidr_ai.conversations import ConversationStore
from sidr_ai.providers import (
    FailoverOrchestrator,
    ProbeResult,
    ProviderAdapter,
    ProviderRegistry,
    ProviderRouter,
    ResolvedProvider,
    TurnCancelledError,
    classify_task,
    infer_model_capabilities,
)

from ai_shell.config import ConfigValidationError, SafetyPolicyConfig, ShellConfig


class _Clock:
    def __init__(self, start: float = 1000.0) -> None:
        self.now = start

    def __call__(self) -> float:
        return self.now

    def advance(self, seconds: float) -> float:
        self.now += seconds
        return self.now


def test_ai_config_phase1_defaults_and_validation() -> None:
    # Existing minimal config without Phase 1 fields loads cleanly with defaults
    cfg = ShellConfig.from_dict({"ai": {"provider": "ollama"}})
    assert cfg.ai.provider == "ollama"
    assert cfg.ai.failover_enabled is True
    assert cfg.ai.max_retries_per_provider == 1
    assert cfg.ai.provider_priority[0] == "omniroute"

    custom = ShellConfig.from_dict(
        {
            "ai": {
                "provider": "auto",
                "provider_priority": ["ollama", "gemini", "openai", "ollama"],
                "failover_enabled": False,
                "max_retries_per_provider": 3,
            }
        }
    )
    assert custom.ai.provider_priority == ["ollama", "gemini", "openai"]
    assert custom.ai.failover_enabled is False
    assert custom.ai.max_retries_per_provider == 3

    with pytest.raises(ConfigValidationError, match="provider_priority"):
        ShellConfig.from_dict({"ai": {"provider_priority": []}})

    with pytest.raises(ConfigValidationError, match="provider_priority"):
        ShellConfig.from_dict({"ai": {"provider_priority": ["auto"]}})

    with pytest.raises(ConfigValidationError, match="max_retries_per_provider"):
        ShellConfig.from_dict({"ai": {"max_retries_per_provider": 9}})


def test_strict_local_only_blocks_cloud_adapters_and_cloud_omniroute_combos(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    import urllib.request

    secrets = tmp_path / "secrets.env"
    secrets.write_text(
        "\n".join(
            [
                'GEMINI_API_KEY="AIzaFakeKey1234567890"',
                'OPENAI_API_KEY="sk-fake-openai-123456"',
                'ANTHROPIC_API_KEY="sk-ant-fake-123456"',
                'OPENROUTER_API_KEY="sk-or-fake-123456"',
                'OMNIROUTE_URL="http://127.0.0.1:20128/v1"',
            ]
        )
        + "\n",
        encoding="utf-8",
    )

    class _FakeResp:
        def __init__(self, body: str, status: int = 200) -> None:
            self._body = body.encode("utf-8")
            self.status = status

        def read(self) -> bytes:
            return self._body

        def __enter__(self) -> _FakeResp:
            return self

        def __exit__(self, *_a: object) -> None:
            return None

    def fake_urlopen(req: urllib.request.Request, timeout: float = 0) -> _FakeResp:
        del timeout
        url = req.full_url
        if "20128/v1/models" in url:
            return _FakeResp(
                json.dumps({"data": [{"id": "sidr"}, {"id": "agy/claude-sonnet-4-6"}]})
            )
        if "11434/api/tags" in url:
            return _FakeResp(json.dumps({"models": [{"name": "qwen2.5:7b"}]}))
        raise OSError("unexpected probe")

    monkeypatch.setattr(urllib.request, "urlopen", fake_urlopen)

    cfg = ShellConfig(safety=SafetyPolicyConfig(local_only=True))
    router = ProviderRouter(secrets_path=secrets, config=cfg, data_dir=tmp_path)

    # Auto mode skips cloud OmniRoute combos and all cloud APIs -> lands on local Ollama
    plan = router.plan_candidates(preferred_provider="auto")
    assert [c.provider for c in plan.candidates] == ["ollama"]
    assert plan.rejected.get("omniroute") == "blocked_by_local_only"
    assert plan.rejected.get("gemini") == "blocked_by_local_only"
    assert plan.rejected.get("openai") == "blocked_by_local_only"

    # Explicit cloud request or cloud OmniRoute request under SidrAgentRunner is strictly blocked
    runner = SidrAgentRunner(data_dir=tmp_path, secrets_path=secrets, config=cfg)
    for prov, mod in (("gemini", ""), ("omniroute", "agy/claude-sonnet-4-6")):
        res = runner.run_turn(
            AgentRequest(prompt="hello", provider=prov, model=mod),
            emit_stdout=False,
        )
        assert res["ok"] is False
        assert "local_only" in str(res.get("error", ""))

    # Explicit local-prefixed OmniRoute combo IS allowed when OmniRoute runs on localhost
    def fake_urlopen_with_local_combo(req: urllib.request.Request, timeout: float = 0) -> _FakeResp:
        del timeout
        if "20128/v1/models" in req.full_url:
            return _FakeResp(
                json.dumps({"data": [{"id": "sidr"}, {"id": "ollama/qwen2.5:7b"}]})
            )
        raise OSError("unreachable")

    monkeypatch.setattr(urllib.request, "urlopen", fake_urlopen_with_local_combo)
    router.registry.invalidate_cache()
    local_plan = router.plan_candidates(preferred_provider="omniroute", force_refresh=True)
    assert len(local_plan.candidates) >= 1
    assert local_plan.candidates[0].provider == "omniroute"
    assert local_plan.candidates[0].model == "ollama/qwen2.5:7b"


def test_capability_filtering_prevents_vision_or_tool_mismatch(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    import urllib.request

    secrets = tmp_path / "secrets.env"
    secrets.write_text('GEMINI_API_KEY="AIzaVisionKey12345"\n', encoding="utf-8")

    class _FakeResp:
        def __init__(self, body: str) -> None:
            self._body = body.encode("utf-8")
            self.status = 200

        def read(self) -> bytes:
            return self._body

        def __enter__(self) -> _FakeResp:
            return self

        def __exit__(self, *_a: object) -> None:
            return None

    # First test: Ollama has ONLY text/non-vision tinyllama -> vision prompt must filter it out
    # and pick vision-capable Gemini; tool prompt filters tinyllama (no tools) -> picks Gemini.
    monkeypatch.setattr(
        urllib.request,
        "urlopen",
        lambda req, timeout=0: (
            _FakeResp(json.dumps({"models": [{"name": "tinyllama"}]}))
            if "11434/api/tags" in req.full_url
            else (_ for _ in ()).throw(OSError("down"))
        ),
    )

    cfg = ShellConfig(safety=SafetyPolicyConfig(local_only=False))
    router = ProviderRouter(
        secrets_path=secrets,
        config=cfg,
        provider_priority=["ollama", "gemini", "offline"],
        data_dir=tmp_path,
    )

    vision_req = classify_task("analyze this image for text", context={"image": "/tmp/shot.png"})
    assert vision_req.requires_vision is True
    v_plan = router.plan_candidates(preferred_provider="auto", task_req=vision_req)
    assert [c.provider for c in v_plan.candidates] == ["gemini"]
    assert v_plan.rejected.get("ollama", "").startswith("missing_capability")

    tool_req = classify_task("run command: ls", needs_tools=True)
    assert tool_req.requires_tools is True
    t_plan = router.plan_candidates(preferred_provider="auto", task_req=tool_req)
    assert [c.provider for c in t_plan.candidates] == ["gemini"]

    # When Ollama adds qwen2.5:7b (tools) + llava:7b (vision), Ollama satisfies both locally
    monkeypatch.setattr(
        urllib.request,
        "urlopen",
        lambda req, timeout=0: (
            _FakeResp(
                json.dumps(
                    {
                        "models": [
                            {"name": "tinyllama"},
                            {"name": "qwen2.5:7b"},
                            {"name": "llava:7b"},
                        ]
                    }
                )
            )
            if "11434/api/tags" in req.full_url
            else (_ for _ in ()).throw(OSError("down"))
        ),
    )
    router.registry.invalidate_cache()
    assert router.resolve("auto", task_req=vision_req, ).model == "llava:7b"
    assert router.resolve("auto", task_req=tool_req).model == "qwen2.5:7b"
    assert infer_model_capabilities("ollama", "llava:7b").supports_vision is True
    assert infer_model_capabilities("ollama", "tinyllama").supports_tools is False


def test_cross_provider_failover_on_429_and_timeout_preserves_conversation(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    secrets = tmp_path / "secrets.env"
    secrets.write_text(
        'GEMINI_API_KEY="AIzaTest123"\nANTHROPIC_API_KEY="sk-ant-Test123"\n',
        encoding="utf-8",
    )
    clock = _Clock()
    cfg = ShellConfig(safety=SafetyPolicyConfig(local_only=False))
    cfg.ai.provider_priority = ["gemini", "anthropic", "offline"]
    cfg.ai.max_retries_per_provider = 1
    cfg.ai.failover_enabled = True

    calls: list[tuple[str, str]] = []

    def model_factory(resolved: ResolvedProvider) -> FunctionModel:
        def _fn(_msgs: list[ModelMessage], _info: AgentInfo) -> ModelResponse:
            calls.append((resolved.provider, resolved.model))
            if resolved.provider == "gemini":
                raise RuntimeError("status_code: 429 rate limit exceeded")
            return ModelResponse(parts=[TextPart(content="Recovered via Anthropic fallback.")])

        return FunctionModel(_fn)

    runner = SidrAgentRunner(
        data_dir=tmp_path,
        secrets_path=secrets,
        config=cfg,
        retry_delay_s=0.0,
        model_factory=model_factory,
        clock=clock,
    )
    convo_store = ConversationStore(data_dir=tmp_path)
    cid = convo_store.create_new()["id"]

    capsys.readouterr()
    res = runner.run_turn(
        AgentRequest(prompt="Explain systemd socket activation concisely", conversation_id=cid),
        emit_stdout=True,
    )
    raw_lines = [json.loads(line) for line in capsys.readouterr().out.splitlines() if line.strip()]

    assert res["ok"] is True
    assert res["provider"] == "anthropic"
    assert "Recovered via Anthropic fallback." in res["text"]
    assert len(res["failovers"]) == 1
    assert res["failovers"][0]["from_provider"] == "gemini"
    assert res["failovers"][0]["to_provider"] == "anthropic"

    # Bounded retry on gemini (1 initial + 1 retry = 2 calls), then 1 call to anthropic
    assert calls.count(("gemini", "gemini-2.5-flash")) == 2
    assert calls.count(("anthropic", "claude-sonnet-4-20250514")) == 1

    # Verify JSONL events emitted cleanly
    event_types = [ev["type"] for ev in raw_lines]
    assert "thinking" in event_types
    assert "failover" in event_types
    assert "provider_status" in event_types
    assert "done" in event_types

    # Conversation must retain exactly 1 user turn + 1 winning assistant response
    saved = ConversationStore(data_dir=tmp_path).load(cid)
    assert [m["role"] for m in saved["messages"]] == ["user", "assistant"]
    assert saved["messages"][1]["provider"] == "anthropic"

    # Gemini should now be in cooldown for subsequent planning until clock advances
    assert runner.router.registry.is_in_cooldown("gemini") is True
    next_plan = runner.router.plan_candidates("auto")
    assert [c.provider for c in next_plan.candidates] == ["anthropic"]
    assert next_plan.rejected.get("gemini", "").startswith("in_cooldown:")


def test_bounded_retry_no_infinite_loop_and_partial_stream_guard(tmp_path: Path) -> None:
    clock = _Clock()
    registry = ProviderRegistry(data_dir=tmp_path, clock=clock, base_cooldown_s=10.0)
    orch = FailoverOrchestrator(registry, retry_delay_s=0.0)

    # Duplicate candidates + all failing with TimeoutError -> strict finite attempts
    c1 = ResolvedProvider(provider="openai", model="gpt-4o-mini")
    c2 = ResolvedProvider(provider="anthropic", model="claude-sonnet-4-20250514")
    seen_calls: list[str] = []

    def always_timeout(cand: ResolvedProvider) -> Any:
        seen_calls.append(f"{cand.provider}:{cand.model}")
        raise TimeoutError("request timed out")

    outcome = orch.execute(
        [c1, c1, c2],  # duplicate c1 must be deduplicated
        always_timeout,
        max_retries_per_provider=1,
        failover_enabled=True,
    )
    assert outcome.ok is False
    # At most 2 attempts per distinct candidate (1 + 1 retry) = 4 total calls
    assert len(seen_calls) == 4
    assert registry.is_in_cooldown("openai") is True
    assert registry.is_in_cooldown("anthropic") is True

    # Partial stream failure must NOT fail over to splice response mid-stream
    c3 = ResolvedProvider(provider="gemini", model="gemini-2.5-flash")
    partial_calls: list[str] = []

    class _PartialErr(RuntimeError):
        emitted_side_effect = True

    def partial_then_drop(cand: ResolvedProvider) -> Any:
        partial_calls.append(cand.provider)
        raise _PartialErr("connection reset mid-stream")

    outcome2 = orch.execute([c3, c2], partial_then_drop, max_retries_per_provider=1)
    assert outcome2.ok is False
    assert partial_calls == ["gemini"]  # Did NOT invoke c2 after partial chunk


def test_probe_ttl_cache_and_cooldown_recovery_across_instances(tmp_path: Path) -> None:
    clock = _Clock(5000.0)
    probe_count = 0

    class _CountingAdapter(ProviderAdapter):
        name = "custom_local"
        is_local_adapter = True

        def probe(self, secrets: dict[str, str], *, timeout: float = 2.0) -> ProbeResult:
            nonlocal probe_count
            del secrets, timeout
            probe_count += 1
            return ProbeResult(
                provider=self.name,
                configured=True,
                reachable=True,
                is_local=True,
                models=["m1"],
            )

        def resolve(self, *args: Any, **kwargs: Any) -> ResolvedProvider | None:
            del args, kwargs
            return ResolvedProvider(provider=self.name, model="m1")

        def build_pydantic_model(self, resolved: ResolvedProvider) -> Any | None:
            del resolved
            return None

        def stream_chat(self, resolved: ResolvedProvider, s: str, u: str) -> Any:
            del resolved, s, u
            yield "ok"

    reg = ProviderRegistry(
        adapters={"custom_local": _CountingAdapter()},
        probe_ttl_s=15.0,
        base_cooldown_s=20.0,
        data_dir=tmp_path,
        clock=clock,
    )
    reg.probe_provider("custom_local", {})
    reg.probe_provider("custom_local", {})
    assert probe_count == 1  # Served from TTL cache

    clock.advance(16.0)
    reg.probe_provider("custom_local", {})
    assert probe_count == 2  # Cache expired cleanly after TTL

    # Failure persists cooldown across fresh registry instances (zero-RAM CLI turns)
    reg.record_failure("custom_local", "503 service unavailable", kind="server_error")
    assert reg.is_in_cooldown("custom_local") is True

    reg_next_turn = ProviderRegistry(
        adapters={"custom_local": _CountingAdapter()},
        base_cooldown_s=20.0,
        data_dir=tmp_path,
        clock=clock,
    )
    assert reg_next_turn.is_in_cooldown("custom_local") is True

    # Advance past 20s cooldown -> auto-recovers cleanly
    clock.advance(25.0)
    assert reg_next_turn.is_in_cooldown("custom_local") is False


def test_cancellation_aborts_cleanly_without_failover_or_cooldown(tmp_path: Path) -> None:
    clock = _Clock(2000.0)
    secrets = tmp_path / "secrets.env"
    secrets.write_text(
        'GEMINI_API_KEY="AIzaTest123"\nANTHROPIC_API_KEY="sk-ant-Test123"\n',
        encoding="utf-8",
    )
    cfg = ShellConfig(safety=SafetyPolicyConfig(local_only=False))
    cfg.ai.provider_priority = ["gemini", "anthropic", "offline"]

    invoked: list[str] = []

    def cancel_factory(resolved: ResolvedProvider) -> FunctionModel:
        def _fn(_msgs: list[ModelMessage], _info: AgentInfo) -> ModelResponse:
            invoked.append(resolved.provider)
            raise asyncio.CancelledError()

        return FunctionModel(_fn)

    runner = SidrAgentRunner(
        data_dir=tmp_path,
        secrets_path=secrets,
        config=cfg,
        retry_delay_s=0.0,
        model_factory=cancel_factory,
        clock=clock,
    )
    res = runner.run_turn(AgentRequest(prompt="Long reasoning query"), emit_stdout=False)
    assert res["ok"] is False
    assert res["cancelled"] is True
    # Cancelled must NOT retry, must NOT fail over to anthropic, and must NOT penalize health
    assert invoked == ["gemini"]
    assert res["failovers"] == []
    assert runner.router.registry.is_in_cooldown("gemini") is False

    # Also verify pre-flight cancel_check short-circuits cleanly before running any model
    res_preflight = runner.run_turn(
        AgentRequest(prompt="Another query", cancel_check=lambda: True),
        emit_stdout=False,
    )
    assert res_preflight["ok"] is False
    assert res_preflight["cancelled"] is True
    assert invoked == ["gemini"]  # Still only invoked once from first call
    assert TurnCancelledError is not None


def test_cli_providers_exposes_phase1_metadata(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setenv("HOME", str(tmp_path))
    capsys.readouterr()
    rc = sidr_cli.main(["providers"])
    assert rc == 0
    out = json.loads(capsys.readouterr().out)
    assert out["local_only"] is True
    assert isinstance(out["provider_priority"], list)
    assert "failover_enabled" in out
    assert "providers" in out
    assert "offline" in out["providers"]
    assert out["providers"]["offline"]["is_local"] is True
