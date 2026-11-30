"""Unit tests for Phase 6 zero-idle-RAM Sidr AI backend (services/sidr_ai)."""

from __future__ import annotations

import json
from pathlib import Path

import pytest
from sidr_ai.agent import (
    AgentRequest,
    SidrAgentRunner,
    safe_code_mode_eval,
    summarizing_compaction,
)
from sidr_ai.broker import SafetyBroker
from sidr_ai.memory import MemoryStore, redact_secrets
from sidr_ai.skills import SkillLoader

from ai_shell.config import ConfigValidationError, ShellConfig


def test_ai_config_schema_defaults_and_validation() -> None:
    cfg = ShellConfig.from_dict({})
    assert cfg.ai.dock_pill_enabled is True
    assert cfg.ai.provider == "auto"
    assert cfg.ai.approval_strictness == "balanced"

    with pytest.raises(ConfigValidationError, match="ai.provider"):
        ShellConfig.from_dict({"ai": {"provider": "unknown-cloud"}})

    with pytest.raises(ConfigValidationError, match="ai.approval_strictness"):
        ShellConfig.from_dict({"ai": {"approval_strictness": "yolo"}})


def test_secret_redaction_and_memory_pause(tmp_path: Path) -> None:
    sample = (
        "Use key sk-abcdefghijklmnopqrstuvwxyz1234 and "
        "AIzaSyA1234567890abcdefghijk token=supersecret12"
    )
    scrubbed = redact_secrets(sample)
    assert "sk-abcdef" not in scrubbed
    assert "AIzaSyA" not in scrubbed
    assert "supersecret12" not in scrubbed
    assert "[REDACTED_API_KEY]" in scrubbed
    assert "[REDACTED_GEMINI_KEY]" in scrubbed

    mem_paused = MemoryStore(data_dir=tmp_path, paused=True)
    assert mem_paused.remember("User likes dark themes") is False
    assert mem_paused.read_context() == ""

    mem_active = MemoryStore(data_dir=tmp_path, paused=False)
    assert mem_active.remember("Secret AIzaSyA1234567890abcdefghijk kept safe") is True
    ctx = mem_active.read_context()
    assert "AIzaSyA" not in ctx
    assert "[REDACTED_GEMINI_KEY]" in ctx


def test_progressive_skill_loading_under_1000_tokens(tmp_path: Path) -> None:
    skill_dir = tmp_path / "custom-net"
    skill_dir.mkdir(parents=True)
    secret_body_marker = "UNIQUE_BODY_ONLY_MARKER_9911"
    (skill_dir / "SKILL.md").write_text(
        "---\n"
        "name: custom-net\n"
        "description: Inspect WireGuard tunnels cleanly.\n"
        "triggers: wireguard, wg0, vpn\n"
        "---\n\n"
        f"# Body\n{secret_body_marker}\n",
        encoding="utf-8",
    )

    loader = SkillLoader(search_dirs=[tmp_path])
    index_prompt = loader.build_index_prompt()
    # Rough token proxy (<4 chars per token => <4000 chars); base index must stay tiny
    assert len(index_prompt) < 1200
    assert "custom-net" in index_prompt
    assert secret_body_marker not in index_prompt

    # Unrelated query must NOT load body
    assert loader.load_matched_bodies("bake sourdough bread") == []

    # Matching query loads body progressively
    matched = loader.load_matched_bodies("debug wireguard wg0")
    assert len(matched) >= 1
    assert any(name == "custom-net" and secret_body_marker in body for name, body in matched)


def test_deferred_tool_approval_pause_and_resume(tmp_path: Path) -> None:
    broker = SafetyBroker(data_dir=tmp_path, strictness="balanced")
    target = tmp_path / "demo.txt"
    target.write_text("before\n", encoding="utf-8")

    # Tier 3 must be strictly rejected
    with pytest.raises(PermissionError, match="Tier 3"):
        broker.execute_tool("run_shell", {"command": "sudo rm -rf /"})

    # Tier 2 write_file pauses via DeferredToolRequest before mutating target
    paused = broker.execute_tool("write_file", {"path": str(target), "content": "after\n"})
    assert paused["deferred"] is True
    req_id = paused["request"].request_id
    assert target.read_text(encoding="utf-8") == "before\n"
    assert len(broker.list_pending()) == 1

    # Approve resumes execution & takes snapshot + writes audit log
    resolved = broker.resolve_approval(req_id, approve=True)
    assert resolved["ok"] is True
    assert resolved["approved"] is True
    assert target.read_text(encoding="utf-8") == "after\n"
    assert Path(resolved["snapshot"]).read_text(encoding="utf-8") == "before\n"
    assert broker.audit_path.is_file()
    audit_lines = broker.audit_path.read_text(encoding="utf-8").splitlines()
    assert any(json.loads(line).get("kind") == "approval_granted" for line in audit_lines)


def test_offline_diagnostics_codemode_and_compaction(tmp_path: Path) -> None:
    runner = SidrAgentRunner(data_dir=tmp_path, secrets_path=tmp_path / "missing.env")
    res = runner.run_turn(
        AgentRequest(prompt="check system status diagnostics", provider="offline"),
        emit_stdout=False,
    )
    assert res["ok"] is True
    assert "Load Average:" in res["text"]
    assert "Memory:" in res["text"]

    # CodeMode evaluation
    code_res = runner.run_turn(
        AgentRequest(prompt="py: sum(x * 2 for x in [1, 2, 3])"), emit_stdout=False
    )
    assert code_res["ok"] is True
    assert code_res["text"] == "12"
    assert safe_code_mode_eval("round(sqrt(16) + 2.5, 1)") == "6.5"

    # SummarizingCompaction
    long_history = [{"role": "user", "content": "message " * 120} for _ in range(10)]
    compacted = summarizing_compaction(long_history, keep_recent=3, max_chars=800)
    assert len(compacted) == 4
    assert compacted[0]["role"] == "system"
    assert "Earlier conversation summary:" in compacted[0]["content"]


def test_hooks_installer_and_external_blocking_approval(tmp_path: Path) -> None:
    from sidr_ai.hooks import install_all_hooks

    # Pre-seed an existing Claude settings file to verify backup & non-destructive merge
    claude_cfg = tmp_path / ".claude" / "settings.json"
    claude_cfg.parent.mkdir(parents=True)
    claude_cfg.write_text('{"theme": "dark"}\n', encoding="utf-8")

    report = install_all_hooks(home_dir=tmp_path)
    assert report["ok"] is True
    assert len(report["installed"]) == 4

    merged_claude = json.loads(claude_cfg.read_text(encoding="utf-8"))
    assert merged_claude["theme"] == "dark"
    assert "PreToolUse" in merged_claude["hooks"]
    assert (tmp_path / ".claude" / "settings.json.sidr.bak").is_file()

    gemini_cfg = json.loads((tmp_path / ".gemini" / "settings.json").read_text(encoding="utf-8"))
    assert "BeforeTool" in gemini_cfg["hooks"]
    assert (tmp_path / ".config" / "sidr" / "hooks" / "opencode-sidr-plugin.js").is_file()
    assert (tmp_path / ".config" / "sidr" / "hooks" / "shell-prompt.sh").is_file()

    # External CLI approval resolution must succeed cleanly without executing local command
    broker = SafetyBroker(data_dir=tmp_path)
    req = broker.queue_approval(
        tool_name="Bash",
        args={"external_hook": True, "source": "claude-code", "session": "claude-code"},
        summary="Run npm test",
    )
    res = broker.resolve_approval(req.request_id, approve=True)
    assert res["ok"] is True
    assert res["approved"] is True


def test_real_pydantic_ai_v2_deferred_tool_pause_and_resume(tmp_path: Path) -> None:
    """Verify genuine pydantic_ai.Agent execution with ApprovalRequired + DeferredToolResults."""
    from pydantic_ai.messages import ModelMessage, ModelResponse, ToolCallPart
    from pydantic_ai.models.function import AgentInfo, FunctionModel
    from sidr_ai import HAS_PYDANTIC_AI

    assert HAS_PYDANTIC_AI is True
    target = tmp_path / "hello.txt"
    target.write_text("line1\nold_line\n", encoding="utf-8")

    def fake_model(messages: list[ModelMessage], _info: AgentInfo) -> ModelResponse:
        # First turn returns an edit_file tool call (requires approval via ApprovalRequired);
        # resumed turn after ToolApproved sees ToolReturnPart and finishes cleanly.
        has_return = any(
            getattr(part, "part_kind", "") == "tool-return"
            for msg in messages
            for part in getattr(msg, "parts", [])
        )
        if not has_return:
            return ModelResponse(
                parts=[
                    ToolCallPart(
                        tool_name="edit_file",
                        args={
                            "path": str(target),
                            "target": "old_line",
                            "replacement": "new_line",
                        },
                        tool_call_id="call_edit_1",
                    )
                ]
            )
        from pydantic_ai.messages import TextPart

        return ModelResponse(parts=[TextPart(content="Applied approved edit cleanly.")])

    runner = SidrAgentRunner(data_dir=tmp_path, secrets_path=tmp_path / "missing.env")
    turn1 = runner.run_turn(
        AgentRequest(
            prompt="Update old_line to new_line",
            model_override=FunctionModel(fake_model),
        ),
        emit_stdout=False,
    )
    assert turn1["ok"] is True
    assert turn1["deferred"] is True
    req_id = str(turn1["request_id"])

    # File must remain untouched while paused, with a real unified diff saved
    assert target.read_text(encoding="utf-8") == "line1\nold_line\n"
    saved_req = runner.broker.load_request(req_id)
    assert saved_req is not None
    assert saved_req.tool_call_id == "call_edit_1"
    assert saved_req.pydantic_messages_json != ""
    assert "-old_line" in saved_req.diff_preview
    assert "+new_line" in saved_req.diff_preview

    # Resuming via Pydantic AI DeferredToolResults applies the edit + snapshot + final text
    turn2 = runner.resume_deferred(
        req_id,
        approve=True,
        model_override=FunctionModel(fake_model),
        emit_stdout=False,
    )
    assert turn2["ok"] is True
    assert turn2["approved"] is True
    assert turn2["via"] == "pydantic_ai"
    assert "Applied approved edit" in str(turn2["output"])
    assert target.read_text(encoding="utf-8") == "line1\nnew_line\n"
    assert any(tmp_path.joinpath("snapshots").iterdir())


def test_omniroute_provider_validation_and_resolution(tmp_path: Path) -> None:
    from sidr_ai.router import ProviderRouter

    cfg = ShellConfig.from_dict({"ai": {"provider": "omniroute"}})
    assert cfg.ai.provider == "omniroute"

    secrets_file = tmp_path / "secrets.env"
    secrets_file.write_text(
        'OMNIROUTE_URL="http://127.0.0.1:20128/v1"\nOMNIROUTE_API_KEY="tok-123"\n',
        encoding="utf-8",
    )
    router = ProviderRouter(secrets_path=secrets_file)
    resolved = router.resolve(preferred_provider="omniroute", preferred_model="gpt-4o-mini")
    assert resolved.provider == "omniroute"
    assert resolved.model == "gpt-4o-mini"
    assert resolved.endpoint == "http://127.0.0.1:20128/v1"
    assert resolved.api_key == "tok-123"


def test_persistent_conversations_and_chained_deferred_tools(tmp_path: Path) -> None:
    """Verify multi-turn conversation persistence (redacted) & chained DeferredToolRequests."""
    from pydantic_ai.messages import ModelMessage, ModelResponse, TextPart, ToolCallPart
    from pydantic_ai.models.function import AgentInfo, FunctionModel
    from sidr_ai.conversations import ConversationStore

    store = ConversationStore(data_dir=tmp_path)
    convo = store.create_new()
    cid = convo["id"]

    target = tmp_path / "chained.txt"
    target.write_text("old\n", encoding="utf-8")

    # Model calls edit_file -> after 1st tool return calls run_shell -> after 2nd replies
    def chained_model(messages: list[ModelMessage], _info: AgentInfo) -> ModelResponse:
        returns = [
            part
            for msg in messages
            for part in getattr(msg, "parts", [])
            if getattr(part, "part_kind", "") == "tool-return"
        ]
        if len(returns) == 0:
            return ModelResponse(
                parts=[
                    ToolCallPart(
                        tool_name="edit_file",
                        args={"path": str(target), "target": "old", "replacement": "mid"},
                        tool_call_id="call_chain_1",
                    )
                ]
            )
        if len(returns) == 1:
            return ModelResponse(
                parts=[
                    ToolCallPart(
                        tool_name="run_shell",
                        args={"command": f"cp {target} {target}.bak"},
                        tool_call_id="call_chain_2",
                    )
                ]
            )
        return ModelResponse(parts=[TextPart(content="Both chained steps completed cleanly.")])

    runner = SidrAgentRunner(data_dir=tmp_path, secrets_path=tmp_path / "missing.env")
    t1 = runner.run_turn(
        AgentRequest(
            prompt="Run chained edit and backup with secret sk-abcdefghijklmnopqrstuvwxyz9999",
            conversation_id=cid,
            model_override=FunctionModel(chained_model),
        ),
        emit_stdout=False,
    )
    assert t1["ok"] is True
    assert t1["deferred"] is True
    req1 = str(t1["request_id"])

    # Approving step 1 triggers step 2 ApprovalRequired instead of stringifying output
    t2 = runner.resume_deferred(
        req1,
        approve=True,
        model_override=FunctionModel(chained_model),
        emit_stdout=False,
    )
    assert t2["ok"] is True
    assert t2["deferred"] is True
    req2 = str(t2["request_id"])
    assert req2 != req1

    # Approving step 2 finishes and saves assistant response into ConversationStore
    t3 = runner.resume_deferred(
        req2,
        approve=True,
        model_override=FunctionModel(chained_model),
        emit_stdout=False,
    )
    assert t3["ok"] is True
    assert t3.get("deferred") is not True
    assert "Both chained steps completed" in str(t3["output"])
    assert target.read_text(encoding="utf-8") == "mid\n"
    assert (tmp_path / "chained.txt.bak").read_text(encoding="utf-8") == "mid\n"

    # Verify fresh ConversationStore instance reloads redacted messages cleanly
    reloaded = ConversationStore(data_dir=tmp_path).load(cid)
    assert len(reloaded["messages"]) == 2
    assert "[REDACTED_API_KEY]" in reloaded["messages"][0]["content"]
    assert "sk-abcdef" not in reloaded["messages"][0]["content"]
    assert "Both chained steps completed" in reloaded["messages"][1]["content"]


def test_dnd_skill_match_and_quickshell_ipc_classification(tmp_path: Path) -> None:
    """Verify 'set my system to dnd' matches sidr-shell-actions and classifies IPC as Tier 1."""
    from ai_shell.config import ActionTier

    loader = SkillLoader(search_dirs=[tmp_path])
    matched = loader.load_matched_bodies("set my system to dnd")
    assert any(name == "sidr-shell-actions" and "setDoNotDisturb" in body for name, body in matched)

    broker = SafetyBroker(data_dir=tmp_path, strictness="balanced")
    tier = broker.classify_shell(
        "quickshell ipc -p ~/projects/ai-native-shell/shell/shell.qml "
        "call shell setDoNotDisturb true"
    )
    assert tier == ActionTier.REVERSIBLE
    assert broker.requires_approval(tier) is False


def test_omniroute_cache_preserves_custom_combo_on_models_timeout(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """When /v1/models times out after caching 'sidr', probe keeps ['sidr'] instead of ['auto']."""
    import urllib.request

    from sidr_ai import omniroute as omni_mod

    cache_file = tmp_path / "omniroute-cache.json"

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

    # Pass 1: /v1/models succeeds and caches "sidr"
    monkeypatch.setattr(
        urllib.request,
        "urlopen",
        lambda _req, timeout=0: _FakeResp(
            json.dumps({"data": [{"id": "auto"}, {"id": "sidr"}, {"id": "agy/claude-sonnet-4-6"}]})
        ),
    )
    models1 = omni_mod.probe_omniroute_models("http://127.0.0.1:20128/v1", cache_path=cache_file)
    assert omni_mod.pick_default_model(models1) == "sidr"
    assert cache_file.is_file()

    # Pass 2: /v1/models raises TimeoutError while root "/" responds 200
    def flaky_urlopen(req: urllib.request.Request, timeout: float = 0) -> _FakeResp:
        if req.full_url.endswith("/v1/models"):
            raise TimeoutError("timed out")
        return _FakeResp("ok", status=200)

    monkeypatch.setattr(urllib.request, "urlopen", flaky_urlopen)
    models2 = omni_mod.probe_omniroute_models("http://127.0.0.1:20128/v1", cache_path=cache_file)
    assert omni_mod.pick_default_model(models2) == "sidr"


def test_live_provider_error_surfaces_instead_of_offline_boilerplate(tmp_path: Path) -> None:
    """Failing live model emits explicit error & audit log rather than fake offline diagnostics."""
    from pydantic_ai.messages import ModelMessage, ModelResponse
    from pydantic_ai.models.function import AgentInfo, FunctionModel
    from sidr_ai.conversations import ConversationStore

    def broken_model(_messages: list[ModelMessage], _info: AgentInfo) -> ModelResponse:
        raise RuntimeError("status_code: 502 upstream gateway error")

    runner = SidrAgentRunner(data_dir=tmp_path, secrets_path=tmp_path / "missing.env")
    res = runner.run_turn(
        AgentRequest(
            prompt="organise my downloads folder",
            conversation_id="err-test",
            model_override=FunctionModel(broken_model),
        ),
        emit_stdout=False,
    )
    assert res["ok"] is False
    assert "502 upstream gateway error" in str(res.get("error", ""))

    convo = ConversationStore(data_dir=tmp_path).load("err-test")
    assert len(convo["messages"]) == 1  # user prompt only, no bogus Offline Diagnostics saved
    audit_lines = runner.broker.audit_path.read_text(encoding="utf-8").splitlines()
    assert any(json.loads(ln).get("kind") == "provider_error" for ln in audit_lines)




