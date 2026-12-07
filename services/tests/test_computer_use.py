"""Tests for Phase 4 Native Computer Use: portals, capture, OCR, vision, verification & policy."""

from __future__ import annotations

import json
import subprocess
from pathlib import Path
from typing import Any

import pytest
from sidr_ai.cli import main as cli_main
from sidr_ai.computer_use import (
    analyze_screenshot,
    capture_screen,
    collect_desktop_context,
    detect_capabilities,
    ocr_screen_capture,
    perform_input_action,
    perform_window_action,
    validate_vision_policy,
)
from sidr_ai.computer_use.portals import WindowInfo
from sidr_ai.providers.capabilities import ModelCapabilities
from sidr_ai.security.audit import EmergencyStopError
from sidr_ai.security.broker import SafetyBroker
from sidr_ai.tools.registry import create_default_registry

from ai_shell.config import ActionTier, ComputerUseConfig, ConfigValidationError, ShellConfig


def _cp(
    args: list[str], *, returncode: int = 0, stdout: str = "", stderr: str = ""
) -> subprocess.CompletedProcess[str]:
    return subprocess.CompletedProcess(
        args=args, returncode=returncode, stdout=stdout, stderr=stderr
    )


def test_capability_detection_and_graceful_degradation() -> None:
    empty_caps = detect_capabilities(
        env={},
        which_fn=lambda _name: None,
        probe_portals=True,
    )
    assert empty_caps.ready_for_capture is False
    assert empty_caps.ready_for_ocr is False
    assert empty_caps.ready_for_input is False
    assert any("WAYLAND_DISPLAY" in r for r in empty_caps.unsupported_reasons)
    assert empty_caps.portals.portal_reachable is False

    def fake_which(name: str) -> str | None:
        return f"/usr/bin/{name}"

    def fake_runner(cmd: list[str], **_kwargs: Any) -> subprocess.CompletedProcess[str]:
        if "gdbus" in cmd[0]:
            return _cp(
                cmd,
                stdout=(
                    "interface org.freedesktop.portal.ScreenCast {};\n"
                    "interface org.freedesktop.portal.RemoteDesktop {};\n"
                ),
            )
        return _cp(cmd)

    full_caps = detect_capabilities(
        env={
            "WAYLAND_DISPLAY": "wayland-1",
            "HYPRLAND_INSTANCE_SIGNATURE": "sig123",
            "DBUS_SESSION_BUS_ADDRESS": "unix:path=/run/user/1000/bus",
        },
        which_fn=fake_which,
        probe_portals=True,
        runner=fake_runner,
    )
    assert full_caps.ready_for_capture is True
    assert full_caps.ready_for_ocr is True
    assert full_caps.ready_for_input is True
    assert full_caps.portals.screencast_available is True
    assert full_caps.portals.remotedesktop_available is True
    assert "xdg-portal-screencast" in full_caps.capture_backends
    assert "grim" in full_caps.capture_backends
    assert "xdg-portal-remotedesktop" in full_caps.input_backends


def test_hyprland_window_metadata_and_tier0_desktop_context(tmp_path: Path) -> None:
    def fake_runner(cmd: list[str], **_kwargs: Any) -> subprocess.CompletedProcess[str]:
        sub = cmd[2]
        if sub == "activewindow":
            return _cp(
                cmd,
                stdout=json.dumps(
                    {
                        "address": "0x55a1",
                        "class": "kitty",
                        "initialClass": "kitty",
                        "title": "nvim ~/notes.md",
                        "workspace": {"id": 2, "name": "2"},
                        "at": [100, 120],
                        "size": [1280, 720],
                        "pid": 4242,
                        "focused": True,
                    }
                ),
            )
        if sub == "clients":
            return _cp(
                cmd,
                stdout=json.dumps(
                    [
                        {
                            "address": "0x55a1",
                            "class": "kitty",
                            "title": "nvim ~/notes.md",
                            "workspace": {"id": 2, "name": "2"},
                            "at": [100, 120],
                            "size": [1280, 720],
                            "pid": 4242,
                        }
                    ]
                ),
            )
        if sub == "workspaces":
            return _cp(
                cmd,
                stdout=json.dumps([{"id": 2, "name": "2", "monitor": "DP-1", "windows": 1}]),
            )
        return _cp(cmd, returncode=1)

    ctx = collect_desktop_context(
        include_windows=True,
        include_workspaces=True,
        include_capabilities=False,
        hyprctl_bin="/usr/bin/hyprctl",
        env={"HYPRLAND_INSTANCE_SIGNATURE": "sig123"},
        runner=fake_runner,
    )
    assert ctx["ok"] is True
    assert ctx["active_window"]["window_class"] == "kitty"
    assert ctx["active_window"]["geometry"] == "100,120 1280x720"
    assert ctx["window_count"] == 1
    assert ctx["workspace_count"] == 1

    registry = create_default_registry()
    assert "desktop_context" in registry.tool_names()
    assert "desktop_input_action" in registry.tool_names()

    broker = SafetyBroker(data_dir=tmp_path, strictness="strict")
    assert (
        broker.classify_tool("desktop_context", {"include_capabilities": False})
        == ActionTier.READ_ONLY
    )
    res = broker.execute_tool("desktop_context", {"include_capabilities": False})
    assert res["ok"] is True


def test_ephemeral_capture_cleanup_and_ocr_secret_masking(tmp_path: Path) -> None:
    created_paths: list[Path] = []
    fake_png = b"\x89PNG\r\n\x1a\nFAKEPNGDATA"

    def fake_which(name: str) -> str | None:
        if name in ("grim", "tesseract"):
            return f"/usr/bin/{name}"
        return None

    def fake_runner(cmd: list[str], **_kwargs: Any) -> subprocess.CompletedProcess[str]:
        if cmd[0].endswith("grim"):
            out_file = Path(cmd[-1])
            created_paths.append(out_file)
            out_file.write_bytes(fake_png)
            return _cp(cmd)
        if cmd[0].endswith("tesseract"):
            return _cp(
                cmd,
                stdout="Token: sk-proj-supersecretvalue987654321 and MY_CUSTOM_SECRET_999 visible",
            )
        return _cp(cmd, returncode=1)

    ocr_res = ocr_screen_capture(
        mode="region",
        geometry="10,20 300x200",
        retain_screenshots=False,
        data_dir=tmp_path,
        extra_secrets=("MY_CUSTOM_SECRET_999",),
        env={"WAYLAND_DISPLAY": "wayland-1"},
        which_fn=fake_which,
        runner=fake_runner,
    )
    assert ocr_res.ok is True
    assert ocr_res.cleanup_performed is True
    assert ocr_res.redacted is True
    assert "sk-proj-supersecretvalue987654321" not in ocr_res.text
    assert "MY_CUSTOM_SECRET_999" not in ocr_res.text
    assert "[REDACTED" in ocr_res.text
    assert created_paths and not created_paths[0].exists()

    # Verify retain_screenshots=True preserves capture under data_dir/captures
    cap_res, _ = capture_screen(
        mode="screen",
        retain_screenshots=True,
        data_dir=tmp_path,
        env={"WAYLAND_DISPLAY": "wayland-1"},
        which_fn=fake_which,
        runner=fake_runner,
    )
    assert cap_res.ok is True
    assert cap_res.retained is True
    assert cap_res.cleanup_performed is False
    assert cap_res.image_path is not None
    assert Path(cap_res.image_path).is_file()


def test_vision_capability_local_only_and_cloud_consent_gating(tmp_path: Path) -> None:
    non_vision = ModelCapabilities(supports_vision=False, is_local=True)
    ok_nv, reason_nv = validate_vision_policy(
        non_vision,
        local_only=True,
        allow_cloud_vision=False,
        computer_use_enabled=True,
    )
    assert ok_nv is False
    assert reason_nv == "model_lacks_vision_capability"

    cloud_vision = ModelCapabilities(supports_vision=True, is_local=False)
    blocked_local_only = analyze_screenshot(
        "What is on screen?",
        capabilities=cloud_vision,
        local_only=True,
        allow_cloud_vision=True,
        user_consent=True,
        image_bytes=b"png",
        vision_callable=lambda _b, _p, _m: "should never run",
    )
    assert blocked_local_only.ok is False
    assert blocked_local_only.blocked is True
    assert blocked_local_only.reason == "blocked_by_local_only"

    blocked_cfg = analyze_screenshot(
        "What is on screen?",
        capabilities=cloud_vision,
        local_only=False,
        allow_cloud_vision=False,
        user_consent=True,
        image_bytes=b"png",
        vision_callable=lambda _b, _p, _m: "should never run",
    )
    assert blocked_cfg.ok is False
    assert blocked_cfg.reason == "blocked_cloud_vision_disabled"

    blocked_consent = analyze_screenshot(
        "What is on screen?",
        capabilities=cloud_vision,
        local_only=False,
        allow_cloud_vision=True,
        user_consent=False,
        image_bytes=b"png",
        vision_callable=lambda _b, _p, _m: "should never run",
    )
    assert blocked_consent.ok is False
    assert blocked_consent.reason == "missing_cloud_vision_consent"

    allowed_local = analyze_screenshot(
        "Summarize dialog",
        capabilities=ModelCapabilities(supports_vision=True, is_local=True),
        local_only=True,
        allow_cloud_vision=False,
        image_bytes=b"png",
        vision_callable=lambda _b, _p, _m: "Dialog shows sk-live-secretkey1234567890",
    )
    assert allowed_local.ok is True
    assert "sk-live-secretkey1234567890" not in allowed_local.summary
    assert "[REDACTED" in allowed_local.summary

    # Also enforce through SafetyBroker
    cfg = ShellConfig()
    cfg.safety.local_only = True
    cfg.computer_use.allow_cloud_vision = False
    broker = SafetyBroker(data_dir=tmp_path, config=cfg)
    broker.selected_model_capabilities = cloud_vision
    broker_res = broker.execute_tool(
        "analyze_screen",
        {"prompt": "Read screen", "mode": "region", "allow_cloud": True},
    )
    assert broker_res["ok"] is False
    assert broker_res["blocked"] is True


def test_safety_broker_tier_enforcement_and_events(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    cfg = ShellConfig()
    cfg.computer_use.allow_input_control = False
    broker = SafetyBroker(data_dir=tmp_path, strictness="balanced", config=cfg)

    assert broker.classify_tool("capture_screen", {"mode": "region"}) == ActionTier.REVERSIBLE
    assert broker.classify_tool("capture_screen", {"mode": "screen"}) == ActionTier.IMPACTFUL
    assert (
        broker.classify_tool("desktop_window_action", {"action": "focus"}) == ActionTier.REVERSIBLE
    )
    assert broker.classify_tool("desktop_input_action", {"action": "click"}) == ActionTier.IMPACTFUL

    # Full-screen capture is Tier 2 -> queues deferred approval in balanced mode
    deferred_cap = broker.execute_tool("capture_screen", {"mode": "screen"})
    assert deferred_cap["ok"] is True
    assert deferred_cap["deferred"] is True
    assert deferred_cap["request"].tier == int(ActionTier.IMPACTFUL)

    # Input injection is strictly blocked by default allow_input_control=False even if preapproved
    blocked_input = broker.execute_tool(
        "desktop_input_action", {"action": "click", "x": 10, "y": 20}, preapproved=True
    )
    assert blocked_input["ok"] is False
    assert blocked_input["blocked"] is True

    # Enable input control -> Tier 2 queues approval, then approval resolution executes handler
    cfg.computer_use.allow_input_control = True
    broker_on = SafetyBroker(data_dir=tmp_path, strictness="balanced", config=cfg)
    events: list[tuple[str, dict[str, Any]]] = []
    broker_on.event_sink = lambda etype, **kw: events.append((etype, kw))

    deferred_in = broker_on.execute_tool(
        "desktop_input_action", {"action": "type", "text": "hello", "target_class": "kitty"}
    )
    assert deferred_in["deferred"] is True
    req_id = deferred_in["request"].request_id

    monkeypatch.setattr(
        "sidr_ai.tools.desktop.perform_input_action",
        lambda **_kw: {"ok": True, "backend": "wtype", "typed_chars": 5},
    )
    resolved = broker_on.resolve_approval(req_id, approve=True)
    assert resolved["ok"] is True
    assert [e[0] for e in events] == ["computer_use.active", "computer_use.stopped"]
    assert events[0][1]["tool"] == "desktop_input_action"
    assert events[1][1]["ok"] is True


def test_verification_aborts_on_window_mismatch_mid_switch_and_emergency_stop(
    tmp_path: Path,
) -> None:
    active_win = WindowInfo(address="0x1", window_class="firefox", title="Browser")
    calls: list[list[str]] = []

    # 1. Pre-action mismatch against expected target class `kitty`
    mismatch_res = perform_input_action(
        "click",
        x=50,
        y=60,
        target_class="kitty",
        env={"WAYLAND_DISPLAY": "wayland-1"},
        which_fn=lambda n: f"/usr/bin/{n}",
        runner=lambda cmd, **_kw: _cp(cmd),
        get_window_fn=lambda: active_win,
    )
    assert mismatch_res["ok"] is False
    assert mismatch_res["aborted"] is True
    assert mismatch_res["verification"]["reason"] == "target_window_mismatch"

    # 2. Mid-sequence unexpected window change aborts before second chunk of long text
    seq_windows = [
        WindowInfo(address="0x2", window_class="kitty", title="Terminal"),  # pre-check
        WindowInfo(address="0x2", window_class="kitty", title="Terminal"),  # pre-loop check
        WindowInfo(address="0x2", window_class="kitty", title="Terminal"),  # chunk 1 check
        WindowInfo(address="0x99", window_class="firefox", title="Phishing Popup"),  # chunk 2 check
        WindowInfo(address="0x99", window_class="firefox", title="Phishing Popup"),  # post-check
    ]
    idx = {"n": 0}

    def rotating_window() -> WindowInfo:
        pos = min(idx["n"], len(seq_windows) - 1)
        idx["n"] += 1
        return seq_windows[pos]

    def tracking_runner(cmd: list[str], **_kw: Any) -> subprocess.CompletedProcess[str]:
        calls.append(cmd)
        return _cp(cmd)

    long_text = "A" * 40  # > 24-char chunk so mid-sequence check fires before chunk 2
    mid_res = perform_input_action(
        "type",
        text=long_text,
        target_class="kitty",
        env={"WAYLAND_DISPLAY": "wayland-1"},
        which_fn=lambda n: f"/usr/bin/{n}" if n == "wtype" else None,
        runner=tracking_runner,
        get_window_fn=rotating_window,
    )
    assert mid_res["ok"] is False
    assert mid_res["aborted"] is True
    assert len(calls) == 1  # Stopped after first chunk; second chunk never injected
    assert mid_res["verification"]["reason"] == "unexpected_window_change"

    # 3. EmergencyStopLatch halts immediately
    broker = SafetyBroker(data_dir=tmp_path)
    broker.trigger_emergency_stop("Unit test halt", triggered_by="pytest")
    with pytest.raises(EmergencyStopError):
        perform_window_action(
            "focus",
            target="kitty",
            hyprctl_bin="/usr/bin/hyprctl",
            env={"HYPRLAND_INSTANCE_SIGNATURE": "sig123"},
            emergency_check=broker.is_emergency_stopped,
        )
    with pytest.raises(EmergencyStopError):
        broker.execute_tool("desktop_context", {})


def test_computer_use_config_validation_and_cli_desktop(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: Any
) -> None:
    cfg = ShellConfig.from_dict(
        {
            "schema_version": 1,
            "computer_use": {
                "enabled": True,
                "allow_input_control": False,
                "allow_cloud_vision": False,
                "retain_screenshots": False,
            },
        }
    )
    assert cfg.computer_use == ComputerUseConfig()

    with pytest.raises(ConfigValidationError, match="allow_input_control"):
        ShellConfig.from_dict(
            {"schema_version": 1, "computer_use": {"allow_input_control": "yes"}}
        )

    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.setattr("sidr_ai.cli._dispatch_quickshell_event", lambda _p: False)

    rc_status = cli_main(["desktop", "status"])
    assert rc_status == 0
    status_json = json.loads(capsys.readouterr().out)
    assert status_json["ok"] is True
    assert status_json["computer_use"]["allow_input_control"] is False

    # Emergency stop blocks CLI desktop capture immediately
    rc_stop = cli_main(["stop", "--reason", "Privacy lock"])
    assert rc_stop == 0
    capsys.readouterr()

    rc_cap = cli_main(["desktop", "capture", "--mode", "region", "--geometry", "0,0 100x100"])
    assert rc_cap == 1
    cap_err = json.loads(capsys.readouterr().out)
    assert cap_err["stopped"] is True
