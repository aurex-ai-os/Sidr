"""Comprehensive Phase 11 tests for Sidr Developer Workspace, Git safety, Runner, Review & CLI."""

from __future__ import annotations

import asyncio
import json
import subprocess
import sys
from pathlib import Path

import pytest
from sidr_ai import cli
from sidr_ai.agents import BackgroundAgentManager, CoderAgent, ScopedAgentBroker
from sidr_ai.developer import (
    check_git_operation_tier3_block,
    detect_workspace_context,
    discover_project_root,
    git_branch_info,
    git_diff,
    git_log,
    git_prepare_commit,
    git_status,
)
from sidr_ai.runtime import TaskManager
from sidr_ai.security.broker import SafetyBroker
from sidr_ai.tools.registry import create_default_registry

from ai_shell.config import ActionTier, AgentsConfig, ShellConfig


def _init_git_repo(repo: Path) -> Path:
    repo.mkdir(parents=True, exist_ok=True)
    subprocess.run(["git", "init", "-b", "main"], cwd=repo, check=True, capture_output=True)
    subprocess.run(
        ["git", "config", "user.name", "Sidr Tester"], cwd=repo, check=True, capture_output=True
    )
    subprocess.run(
        ["git", "config", "user.email", "sidr@example.test"],
        cwd=repo,
        check=True,
        capture_output=True,
    )
    (repo / ".gitignore").write_text("build/\n*.tmp\n", encoding="utf-8")
    (repo / "pyproject.toml").write_text(
        '[project]\nname = "demo-proj"\n[tool.pytest.ini_options]\n'
        'testpaths = ["tests"]\n[tool.ruff]\n',
        encoding="utf-8",
    )
    src = repo / "src"
    src.mkdir()
    (src / "calc.py").write_text(
        "def add(a: int, b: int) -> int:\n    return a + b\n", encoding="utf-8"
    )
    tests = repo / "tests"
    tests.mkdir()
    (tests / "test_calc.py").write_text(
        "from src.calc import add\n\ndef test_add() -> None:\n    assert add(2, 3) == 5\n",
        encoding="utf-8",
    )
    subprocess.run(["git", "add", "."], cwd=repo, check=True, capture_output=True)
    subprocess.run(
        ["git", "commit", "-m", "Initial commit"], cwd=repo, check=True, capture_output=True
    )
    return repo


def test_workspace_discovery_gitignore_and_secret_exclusions(tmp_path: Path) -> None:
    repo = _init_git_repo(tmp_path / "workspace" / "demo")
    sub = repo / "src" / "nested"
    sub.mkdir(parents=True)

    # Ignored & sensitive files that must be excluded from workspace file listing
    (repo / "build").mkdir()
    (repo / "build" / "artifact.py").write_text("x = 1\n", encoding="utf-8")
    (repo / "scratch.tmp").write_text("temp\n", encoding="utf-8")
    (repo / ".env").write_text("OPENAI_API_KEY=sk-1234567890abcdef1234567890\n", encoding="utf-8")
    (repo / "server.key").write_text("PRIVATE KEY\n", encoding="utf-8")

    # Symlink escaping project_root must also be excluded
    outside = tmp_path / "outside.txt"
    outside.write_text("secret-outside", encoding="utf-8")
    (repo / "escape_link.txt").symlink_to(outside)

    discovered = discover_project_root(sub, allowed_project_roots=[tmp_path / "workspace"])
    assert discovered == repo.resolve()

    ctx = detect_workspace_context(repo, allowed_project_roots=[tmp_path / "workspace"])
    assert ctx.is_git_repo is True
    assert "python" in ctx.languages
    assert "git" in ctx.toolchains
    assert "pytest" in ctx.toolchains
    assert any("pytest" in c for c in ctx.test_commands)
    assert "src/calc.py" in ctx.sample_files
    assert "build/artifact.py" not in ctx.sample_files
    assert "scratch.tmp" not in ctx.sample_files
    assert ".env" not in ctx.sample_files
    assert "server.key" not in ctx.sample_files
    assert "escape_link.txt" not in ctx.sample_files
    assert ".env" in ctx.excluded_sensitive_files
    assert "server.key" in ctx.excluded_sensitive_files


def test_allowed_project_roots_enforced_across_developer_tools(tmp_path: Path) -> None:
    allowed_dir = tmp_path / "allowed"
    repo_in = _init_git_repo(allowed_dir / "repo_in")
    repo_out = _init_git_repo(tmp_path / "forbidden" / "repo_out")

    cfg = ShellConfig(agents=AgentsConfig(allowed_project_roots=[str(allowed_dir)]))
    broker = SafetyBroker(data_dir=tmp_path / "data", config=cfg, working_dir=repo_in)

    reg = create_default_registry()
    for tname in (
        "dev_workspace_info",
        "dev_git_status",
        "dev_git_diff",
        "dev_run_tests",
        "dev_code_review",
        "dev_git_branch",
        "dev_git_commit",
    ):
        assert reg.get(tname) is not None

    ok_res = broker.execute_tool("dev_workspace_info", {"project_root": str(repo_in)})
    assert ok_res["ok"] is True

    blocked_res = broker.execute_tool("dev_workspace_info", {"project_root": str(repo_out)})
    assert blocked_res["ok"] is False
    assert blocked_res["blocked"] is True
    assert "allowed_project_roots" in blocked_res["output"]

    blocked_git = broker.execute_tool("dev_git_status", {"project_root": str(repo_out)})
    assert blocked_git["ok"] is False
    assert blocked_git["blocked"] is True


def test_readonly_git_inspection_redaction_and_untrusted_tags(tmp_path: Path) -> None:
    repo = _init_git_repo(tmp_path / "repo")
    # Modify a tracked file and add a secret literal + credential file
    (repo / "src" / "calc.py").write_text(
        'API_KEY = "sk-abcdefghijklmnop1234567890"\n\n'
        "def add(a: int, b: int) -> int:\n    return a + b\n",
        encoding="utf-8",
    )
    (repo / ".env").write_text("TOKEN=ghp_abcdefghijklmnopqrstuvwxyz1234\n", encoding="utf-8")

    st = git_status(repo)
    assert st["ok"] is True
    assert st["branch"] == "main"
    assert st["clean"] is False
    assert any(item["path"] == "src/calc.py" for item in st["unstaged"])
    assert ".env" in st["sensitive_files"]
    assert "<untrusted_repo_content" in st["output"]

    diff_res = git_diff(repo)
    assert diff_res["ok"] is True
    assert "[REDACTED_API_KEY]" in diff_res["diff"]
    assert "sk-abcdefghijklmnop1234567890" not in diff_res["diff"]
    assert "<untrusted_repo_content" in diff_res["output"]
    assert len(diff_res["secret_findings"]) >= 1

    log_res = git_log(repo, limit=5)
    assert log_res["ok"] is True
    assert len(log_res["commits"]) == 1
    assert log_res["commits"][0]["subject"] == "Initial commit"

    br_res = git_branch_info(repo)
    assert br_res["ok"] is True
    assert br_res["current_branch"] == "main"

    # Explicit diff request targeting .env must be blocked at Tier 3
    broker = SafetyBroker(data_dir=tmp_path / "data", working_dir=repo)
    with pytest.raises(PermissionError, match="Tier 3"):
        broker.execute_tool("dev_git_diff", {"project_root": str(repo), "paths": [".env"]})


def test_tier2_approval_gating_on_branch_and_commit_and_tier3_blocks(tmp_path: Path) -> None:
    repo = _init_git_repo(tmp_path / "repo")
    broker = SafetyBroker(data_dir=tmp_path / "data", working_dir=repo, strictness="balanced")

    # 1. Tier 3 blocks on force-push, hard reset, amend, and force/protected branch delete
    assert check_git_operation_tier3_block("push", force=True) is not None
    assert check_git_operation_tier3_block("reset_hard") is not None
    assert check_git_operation_tier3_block("delete_branch", branch_name="main") is not None
    assert (
        check_git_operation_tier3_block("delete_branch", branch_name="feature/x", force=True)
        is not None
    )

    with pytest.raises(PermissionError, match="Tier 3"):
        broker.execute_tool("run_shell", {"command": "git push --force origin main"})
    with pytest.raises(PermissionError, match="Tier 3"):
        broker.execute_tool("run_shell", {"command": "git reset --hard HEAD~1"})
    with pytest.raises(PermissionError, match="Tier 3"):
        broker.execute_tool("run_shell", {"command": "git branch -D main"})
    with pytest.raises(PermissionError, match="Tier 3"):
        broker.execute_tool(
            "dev_git_branch",
            {"project_root": str(repo), "action": "delete", "branch_name": "main"},
        )
    with pytest.raises(PermissionError, match="Tier 3"):
        broker.execute_tool(
            "dev_git_commit",
            {"project_root": str(repo), "message": "Rewrite", "amend": True},
        )

    # 2. dev_git_branch create queues Tier 2 approval before creating branch
    br_deferred = broker.execute_tool(
        "dev_git_branch",
        {"project_root": str(repo), "action": "create", "branch_name": "feat/workspace"},
    )
    assert br_deferred["ok"] is True
    assert br_deferred["deferred"] is True
    assert git_branch_info(repo)["current_branch"] == "main"

    br_resolved = broker.resolve_approval(br_deferred["request"].request_id, True)
    assert br_resolved["ok"] is True
    assert git_branch_info(repo)["current_branch"] == "feat/workspace"

    # 3. Modify file, preview commit, queue Tier 2 commit with diff preview, then approve
    (repo / "src" / "calc.py").write_text(
        "def add(a: int, b: int) -> int:\n    return a + b\n\n"
        "def sub(a: int, b: int) -> int:\n    return a - b\n",
        encoding="utf-8",
    )
    prep = git_prepare_commit(repo, "Add sub helper", stage_paths=["src/calc.py"])
    assert prep["ready"] is True
    assert "def sub" in prep["diff_preview"]

    commit_deferred = broker.execute_tool(
        "dev_git_commit",
        {
            "project_root": str(repo),
            "message": "Add sub helper",
            "stage_paths": ["src/calc.py"],
        },
    )
    assert commit_deferred["deferred"] is True
    req = commit_deferred["request"]
    assert "def sub" in req.diff_preview
    assert git_log(repo)["commits"][0]["subject"] == "Initial commit"

    resolved_commit = broker.resolve_approval(req.request_id, True)
    assert resolved_commit["ok"] is True
    assert git_log(repo)["commits"][0]["subject"] == "Add sub helper"


def test_sandboxed_dev_run_tests_structured_output_and_failure_summary(tmp_path: Path) -> None:
    repo = _init_git_repo(tmp_path / "repo")
    broker = SafetyBroker(data_dir=tmp_path / "data", working_dir=repo, strictness="balanced")
    pytest_bin = str(Path(sys.executable).parent / "pytest")

    # Passing pytest run inside SandboxedShellExecutor (via workspace python -m pytest)
    pass_cmd = f"{Path(sys.executable)} -m pytest -q"
    assert Path(pytest_bin).exists()
    res_pass = broker.execute_tool(
        "dev_run_tests",
        {"project_root": str(repo), "kind": "test", "command": pass_cmd},
    )
    assert res_pass["ok"] is True
    assert res_pass["passed"] == 1
    assert res_pass["failed"] == 0

    # Introduce failing test with secret leak in assertion message and check failure summary
    (repo / "tests" / "test_calc.py").write_text(
        "from src.calc import add\n\n"
        "def test_add_fails() -> None:\n"
        '    assert add(1, 1) == 3, "sk-failuresecret1234567890abcdef"\n',
        encoding="utf-8",
    )
    res_fail = broker.execute_tool(
        "dev_run_tests",
        {"project_root": str(repo), "kind": "test", "command": pass_cmd},
    )
    assert res_fail["ok"] is False
    assert res_fail["failed"] == 1
    assert "test_add_fails" in " ".join(res_fail["failing_tests"])
    assert "sk-failuresecret1234567890abcdef" not in res_fail["output"]
    assert "[REDACTED_API_KEY]" in res_fail["output"]

    # Escaping path outside project_root in test command must be Tier 3 blocked
    with pytest.raises(PermissionError, match="Tier 3"):
        broker.execute_tool(
            "dev_run_tests",
            {"project_root": str(repo), "command": "pytest /etc/passwd"},
        )


def test_code_review_findings_secret_detection_and_visual_payload(tmp_path: Path) -> None:
    repo = _init_git_repo(tmp_path / "repo")
    sec_dir = repo / "security"
    sec_dir.mkdir()
    (sec_dir / "auth_helper.py").write_text(
        "import subprocess\n\n"
        'TOKEN = "ghp_1234567890abcdefghijklmnop"\n'
        "def run_unsafe(cmd: str) -> None:\n"
        "    subprocess.run(cmd, shell=True, check=False)\n",
        encoding="utf-8",
    )
    subprocess.run(
        ["git", "add", "security/auth_helper.py"], cwd=repo, check=True, capture_output=True
    )

    events: list[tuple[str, dict[str, object]]] = []
    broker = SafetyBroker(data_dir=tmp_path / "data", working_dir=repo)
    broker.event_sink = lambda ev_type, **kw: events.append((ev_type, kw))

    review = broker.execute_tool(
        "dev_code_review",
        {
            "project_root": str(repo),
            "staged": True,
            "include_visual": True,
            "emit_visual": True,
        },
    )
    assert review["ok"] is True
    assert review["risk_level"] == "high"
    cats = {f["category"] for f in review["findings"]}
    assert "secret_leak" in cats
    assert "missing_tests" in cats
    assert "risk_area" in cats
    assert "ghp_1234567890abcdefghijklmnop" not in review["markdown"]

    vis = review["visual"]
    assert vis["fallback_markdown"]
    assert len(vis["blocks"]) >= 2
    assert any(ev_type == "visual.rendered" for ev_type, _ in events)


def test_coder_agent_scoped_execution_and_commit_approval_gate(tmp_path: Path) -> None:
    allowed_dir = tmp_path / "workspace"
    repo = _init_git_repo(allowed_dir / "app")
    forbidden_repo = _init_git_repo(tmp_path / "outside_app")

    cfg = ShellConfig(agents=AgentsConfig(allowed_project_roots=[str(allowed_dir)]))
    broker = SafetyBroker(data_dir=tmp_path / "data", config=cfg, working_dir=repo)
    tm = TaskManager(data_dir=tmp_path / "data")
    mgr = BackgroundAgentManager(broker=broker, task_manager=tm, config=cfg)

    # Modify tracked file so CoderAgent can review and attempt a commit step
    (repo / "src" / "calc.py").write_text(
        "def add(a: int, b: int) -> int:\n    return a + b + 0\n", encoding="utf-8"
    )

    task, _ = mgr.plan_task(
        "Inspect workspace, review diff, and commit change",
        specialist="coder",
        project_root=str(repo),
        auto_approve_plan=True,
        explicit_steps=[
            {
                "title": "Review working diff in project",
                "specialist": "coder",
                "tool_hint": "dev_code_review",
                "args": {"include_visual": True},
                "destructive": False,
                "risk_tier": int(ActionTier.READ_ONLY),
            },
            {
                "title": "Commit reviewed change",
                "specialist": "coder",
                "tool_hint": "dev_git_commit",
                "args": {"message": "Clean calc", "stage_paths": ["src/calc.py"]},
                "destructive": True,
                "risk_tier": int(ActionTier.IMPACTFUL),
            },
        ],
    )
    res_task = asyncio.run(mgr.execute_task(task.task_id))
    assert res_task.status == "AWAITING_TOOL_APPROVAL"
    assert res_task.steps[0].status == "COMPLETED"
    assert res_task.steps[1].status == "AWAITING_APPROVAL"

    # Attempting to instantiate ScopedAgentBroker for Coder outside allowed_project_roots fails
    bad_scoped = ScopedAgentBroker(
        broker,
        profile=CoderAgent.profile,
        task_id="tsk-bad",
        project_root=str(forbidden_repo),
        allowed_project_roots=(str(allowed_dir),),
    )
    bad_res = bad_scoped.execute_tool("dev_git_status", {})
    assert bad_res["ok"] is False
    assert bad_res["blocked"] is True


def test_sidr_dev_cli_subcommands(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    monkeypatch.setattr(cli, "_dispatch_quickshell_event", lambda _payload: False)
    repo = _init_git_repo(tmp_path / "cli_repo")
    data_dir = tmp_path / "cli_data"
    (repo / "src" / "calc.py").write_text(
        "def add(a: int, b: int) -> int:\n    return a + b\n\n"
        "def mul(a: int, b: int) -> int:\n    return a * b\n",
        encoding="utf-8",
    )

    # 1. sidr dev status
    rc_st = cli.main(
        ["dev", "--data-dir", str(data_dir), "--project-root", str(repo), "status"]
    )
    assert rc_st == 0
    st_json = json.loads(capsys.readouterr().out)
    assert st_json["ok"] is True
    assert st_json["workspace"]["is_git_repo"] is True
    assert st_json["git"]["branch"] == "main"

    # 2. sidr dev diff
    rc_diff = cli.main(
        ["dev", "--data-dir", str(data_dir), "--project-root", str(repo), "diff"]
    )
    assert rc_diff == 0
    diff_json = json.loads(capsys.readouterr().out)
    assert "def mul" in diff_json["diff"]

    # 3. sidr dev test
    rc_test = cli.main(
        [
            "dev",
            "--data-dir",
            str(data_dir),
            "--project-root",
            str(repo),
            "test",
            "--command",
            f"{sys.executable} -m pytest -q",
        ]
    )
    assert rc_test == 0
    test_json = json.loads(capsys.readouterr().out)
    assert test_json["ok"] is True
    assert test_json["passed"] == 1

    # 4. sidr dev review --visual
    rc_rev = cli.main(
        [
            "dev",
            "--data-dir",
            str(data_dir),
            "--project-root",
            str(repo),
            "review",
            "--visual",
        ]
    )
    assert rc_rev == 0
    rev_json = json.loads(capsys.readouterr().out)
    assert rev_json["ok"] is True
    assert "missing_tests" in {f["category"] for f in rev_json["findings"]}
    assert "visual" in rev_json

    # 5. sidr dev commit --dry-run (preview only, no commit yet)
    rc_dry = cli.main(
        [
            "dev",
            "--data-dir",
            str(data_dir),
            "--project-root",
            str(repo),
            "commit",
            "-m",
            "Add mul helper",
            "--stage",
            "src/calc.py",
            "--dry-run",
        ]
    )
    assert rc_dry == 0
    dry_json = json.loads(capsys.readouterr().out)
    assert dry_json["dry_run"] is True
    assert "def mul" in dry_json["diff_preview"]

    # 6. sidr dev commit queues Tier 2 approval without committing yet
    rc_com = cli.main(
        [
            "dev",
            "--data-dir",
            str(data_dir),
            "--project-root",
            str(repo),
            "commit",
            "-m",
            "Add mul helper",
            "--stage",
            "src/calc.py",
        ]
    )
    assert rc_com == 0
    lines = [ln for ln in capsys.readouterr().out.splitlines() if ln.strip()]
    com_json = json.loads(lines[-1])
    assert com_json["deferred"] is True
    req_id = com_json["request_id"]
    assert git_log(repo)["commits"][0]["subject"] == "Initial commit"

    # Approving executes the commit
    broker = SafetyBroker(data_dir=data_dir, working_dir=repo)
    app_res = broker.resolve_approval(req_id, True)
    assert app_res["ok"] is True
    assert git_log(repo)["commits"][0]["subject"] == "Add mul helper"
