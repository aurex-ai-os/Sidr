"""Tests for Phase C grounding, AT-SPI2/OCR hands, drag, pen crop, commitments, focus & keyring."""

from __future__ import annotations

import json
import subprocess
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

import pytest
from sidr_ai.automation.commitments import (
    detect_commitments,
    list_upcoming_commitments,
    schedule_commitments,
)
from sidr_ai.automation.focus import FocusGuard
from sidr_ai.automation.scheduler import AutomationScheduler
from sidr_ai.computer_use.atspi_tree import (
    extract_ocr_tsv_controls,
    query_atspi_controls,
)
from sidr_ai.computer_use.capture import capture_pen_circle
from sidr_ai.computer_use.grounding import (
    UiControlNode,
    is_hands_off_window,
    is_risky_click_label,
    norm1000_to_px,
    px_to_norm1000,
    rematch_control,
    scale_for_grounding,
    snap_to_control,
)
from sidr_ai.computer_use.input_control import perform_input_action
from sidr_ai.computer_use.portals import WindowInfo
from sidr_ai.computer_use.zen_tabs import decompress_mozlz4, parse_sessionstore_json
from sidr_ai.security.paths import PathPolicy
from sidr_ai.security.sandbox import SandboxedShellExecutor
from sidr_ai.security.secrets_store import delete_secret, get_secret, store_secret
from sidr_ai.tools.registry import create_default_registry
from sidr_ai.tools.schemas import ToolExecutionContext


def test_grounding_scaling_norm1000_and_snapping() -> None:
    sw, sh, sc = scale_for_grounding(3840, 2160, max_dim=1568)
    assert sw == 1568
    assert sh == 882
    assert sc < 0.5

    px, py = norm1000_to_px(500.0, 250.0, win_x=100, win_y=50, win_w=1000, win_h=800)
    assert (px, py) == (600, 250)
    nx, ny = px_to_norm1000(px, py, win_x=100, win_y=50, win_w=1000, win_h=800)
    assert (nx, ny) == (500.0, 250.0)

    ctrls = [
        UiControlNode(id="b1", role="push button", name="Save Draft", x=180, y=280, w=80, h=40),
        UiControlNode(id="b2", role="push button", name="Cancel", x=300, y=280, w=80, h=40),
    ]
    sx, sy, matched = snap_to_control(205.0, 295.0, ctrls, target_hint="save")
    assert matched is not None and matched.id == "b1"
    assert (sx, sy) == (220.0, 300.0)

    rm = rematch_control("cancel", ctrls, role="push button")
    assert rm is not None and rm.id == "b2"


def test_hands_off_and_multilingual_risky_click_guards() -> None:
    assert is_hands_off_window("org.keepassxc.KeePassXC", "Vault") is True
    assert is_hands_off_window("firefox", "Unlock Keyring") is True
    assert is_hands_off_window("Alacritty", "zsh") is False

    for lbl in ("Delete account", "Löschen", "Supprimer", "Pagar ahora", "削除", "确认支付"):
        assert is_risky_click_label(lbl) is True
    assert is_risky_click_label("Open Preferences") is False


def test_atspi_mock_and_ocr_tsv_and_zen_tabs(tmp_path: Path) -> None:
    tsv = "\n".join(
        [
            "level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext",
            "5\t1\t1\t1\t1\t1\t960\t540\t120\t40\t91.5\tSubmit",
            "5\t1\t1\t1\t1\t2\t10\t10\t20\t10\t12.0\tNoise",
        ]
    )
    ocr_nodes = extract_ocr_tsv_controls(tsv, img_w=1920, img_h=1080)
    assert len(ocr_nodes) == 1
    assert ocr_nodes[0].name == "Submit"
    assert ocr_nodes[0].x == 500.0

    # Mock Atspi desktop tree
    class _FakeExt:
        x, y, width, height = 100, 200, 120, 40

    class _FakeComp:
        def get_extents(self, _coord_type: object) -> _FakeExt:
            return _FakeExt()

    class _FakeBtn:
        def get_role_name(self) -> str:
            return "push button"

        def get_name(self) -> str:
            return "Apply"

        def get_component_iface(self) -> _FakeComp:
            return _FakeComp()

        def get_action_iface(self) -> None:
            return None

        def get_child_count(self) -> int:
            return 0

    class _FakeApp:
        def get_role_name(self) -> str:
            return "application"

        def get_name(self) -> str:
            return "TestApp"

        def get_child_count(self) -> int:
            return 1

        def get_child_at_index(self, idx: int) -> _FakeBtn:
            del idx
            return _FakeBtn()

    class _FakeDesktop:
        def get_child_count(self) -> int:
            return 1

        def get_child_at_index(self, idx: int) -> _FakeApp:
            del idx
            return _FakeApp()

    class _FakeCoord:
        SCREEN = 0

    class _FakeAtspi:
        CoordType = _FakeCoord

        @staticmethod
        def get_desktop(_idx: int) -> _FakeDesktop:
            return _FakeDesktop()

    # Inject fake Atspi under gi.repository so get_component_iface resolves CoordType cleanly
    import sys
    import types

    fake_gi_repo = types.ModuleType("gi.repository")
    fake_gi_repo.Atspi = _FakeAtspi  # type: ignore[attr-defined]
    fake_gi = types.ModuleType("gi")
    fake_gi.repository = fake_gi_repo  # type: ignore[attr-defined]
    old_gi = sys.modules.get("gi")
    old_repo = sys.modules.get("gi.repository")
    sys.modules["gi"] = fake_gi
    sys.modules["gi.repository"] = fake_gi_repo
    try:
        ctrls = query_atspi_controls(
            app_hint="testapp", atspi_mod=_FakeAtspi, win_w=1000, win_h=1000
        )
    finally:
        if old_gi is not None:
            sys.modules["gi"] = old_gi
        else:
            sys.modules.pop("gi", None)
        if old_repo is not None:
            sys.modules["gi.repository"] = old_repo
        else:
            sys.modules.pop("gi.repository", None)
    assert len(ctrls) == 1 and ctrls[0].name == "Apply"

    # Zen/Firefox sessionstore JSON parser + bad mozLz4 header validation
    tabs = parse_sessionstore_json(
        json.dumps(
            {
                "selectedWindow": 1,
                "windows": [
                    {
                        "selected": 2,
                        "tabs": [
                            {"pinned": True, "entries": [{"title": "Docs", "url": "https://docs.python.org"}]},
                            {"entries": [{"title": "Git", "url": "https://example.org/repo"}]},
                        ],
                    }
                ],
            }
        )
    )
    assert len(tabs) == 2
    assert tabs[0]["pinned"] is True and tabs[1]["active"] is True
    with pytest.raises(ValueError, match="mozLz40"):
        decompress_mozlz4(b"bad-header")


def test_drag_pen_circle_and_act_in_app_guards(tmp_path: Path) -> None:
    calls: list[list[str]] = []

    def fake_runner(cmd: list[str], **_kw: Any) -> subprocess.CompletedProcess[str]:
        calls.append(list(cmd))
        return subprocess.CompletedProcess(cmd, 0, "", "")

    safe_win = WindowInfo(
        address="0x1", window_class="editor", title="Notes", x=0, y=0, width=1000, height=800
    )
    res_drag = perform_input_action(
        "drag",
        x=100,
        y=100,
        x2=400,
        y2=300,
        env={"WAYLAND_DISPLAY": "wayland-1"},
        which_fn=lambda name: f"/usr/bin/{name}" if name == "ydotool" else None,
        runner=fake_runner,
        get_window_fn=lambda: safe_win,
    )
    assert res_drag["ok"] is True
    assert any("mousedown" in c for c in calls) and any("mouseup" in c for c in calls)

    vault_win = WindowInfo(
        address="0x2", window_class="keepassxc", title="Passwords", x=0, y=0, width=800, height=600
    )
    res_vault = perform_input_action(
        "click",
        x=50,
        y=50,
        env={"WAYLAND_DISPLAY": "wayland-1"},
        which_fn=lambda name: f"/usr/bin/{name}",
        runner=fake_runner,
        get_window_fn=lambda: vault_win,
    )
    assert res_vault["ok"] is False and res_vault["blocked"] is True

    res_risky = perform_input_action(
        "click",
        x=50,
        y=50,
        control_label="Delete repository permanently",
        env={"WAYLAND_DISPLAY": "wayland-1"},
        which_fn=lambda name: f"/usr/bin/{name}",
        runner=fake_runner,
        get_window_fn=lambda: safe_win,
    )
    assert res_risky["ok"] is False and res_risky["risky_click"] is True

    # Pen circle screenshot region formatting
    cap_res, _ = capture_pen_circle(
        10,
        20,
        200,
        120,
        portal_hook=lambda path, _mode, geom: bool(path.write_bytes(b"PNGDATA")) or True,
    )
    assert cap_res.ok is True and cap_res.geometry == "10,20 200x120"

    # act_in_app via ToolRegistry
    reg = create_default_registry()
    assert "act_in_app" in reg.tool_names()
    ctx = ToolExecutionContext(
        path_policy=PathPolicy(working_dir=tmp_path),
        shell_executor=SandboxedShellExecutor(),
        create_snapshot=lambda _p: None,
        collect_diagnostics=lambda: {},
        working_dir=tmp_path,
    )
    dry = reg.execute(
        "act_in_app",
        {
            "target_title": "Code",
            "dry_run": True,
            "steps": [
                {"action": "click", "x_norm": 250, "y_norm": 400},
                {"action": "wait", "ms": 50},
            ],
        },
        ctx,
    )
    assert dry["ok"] is True and len(dry["data"]["steps"]) == 2

    blocked_act = reg.execute(
        "act_in_app",
        {
            "target_title": "Code",
            "dry_run": True,
            "steps": [
                {"action": "click", "label": "Confirm Payment", "x_norm": 500, "y_norm": 500}
            ],
        },
        ctx,
    )
    assert blocked_act["ok"] is False and blocked_act["risky_click"] is True


def test_commitments_focus_guard_and_secrets_store(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    now_dt = datetime(2026, 12, 6, 10, 0, tzinfo=UTC)
    items = detect_commitments(
        "Remind me to renew TLS cert tomorrow at 3pm. Also I'll send invoice in 2 hours.",
        now=now_dt,
    )
    assert len(items) == 2
    assert "renew TLS cert" in items[0].title

    sched = AutomationScheduler(data_dir=tmp_path)
    created = schedule_commitments(
        "Remind me to stretch in 30 minutes", scheduler=sched, now=now_dt
    )
    assert len(created) == 1
    upcoming = list_upcoming_commitments(sched)
    assert len(upcoming) == 1 and upcoming[0]["kind"] == "reminder"

    # FocusGuard streak & cooldown
    clock_t = [100.0]
    emitted: list[str] = []
    monkeypatch.setattr(
        "sidr_ai.automation.focus.emit_event",
        lambda kind, **_kw: emitted.append(kind) or {"type": kind},
    )
    win_state = [
        WindowInfo(
            address="0x1", window_class="discord", title="Discord", x=0, y=0, width=800, height=600
        )
    ]
    fg = FocusGuard(
        goal="Write tests",
        distractions=["discord", "steam"],
        nudge_cooldown_s=60.0,
        streak_threshold=2,
        clock=lambda: clock_t[0],
        window_reader=lambda: win_state[0],
    )
    r1 = fg.check_once(notify=False, emit=True)
    assert r1.distracted is True and r1.nudged is False
    r2 = fg.check_once(notify=False, emit=True)
    assert r2.distracted is True and r2.nudged is True and emitted == ["focus.nudge"]

    # Secrets store fallback (0600 secrets.env)
    env_p = tmp_path / "secrets.env"
    backend = store_secret(
        "OPENAI_API_KEY", "sk-test-keyring-123", env_path=env_p, allow_keyring=False
    )
    assert backend == "secrets.env"
    assert (env_p.stat().st_mode & 0o777) == 0o600
    assert (
        get_secret("OPENAI_API_KEY", env_path=env_p, allow_keyring=False)
        == "sk-test-keyring-123"
    )
    assert delete_secret("OPENAI_API_KEY", env_path=env_p, allow_keyring=False) is True
    assert get_secret("OPENAI_API_KEY", env_path=env_p, allow_keyring=False) == ""
