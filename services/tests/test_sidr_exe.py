"""Tests for Phase 5 zero-idle-RAM Windows (.exe) layer, PE Quick Look, and AI auto-heal."""

from __future__ import annotations

import importlib.util
import json
import os
import struct
import subprocess
import sys
from pathlib import Path
from typing import Any

import pytest
from sidr_ai.agent import SidrAgentRunner
from sidr_ai.exe_heal import analyze_exe_failure, emit_exe_diagnostic_event
from sidr_exe.manager import (
    BASE_DLL_OVERRIDES,
    WinePrefixManager,
    compute_dedup_tree_bytes,
)

from ai_shell.config import ConfigValidationError, ExeConfig, ShellConfig

REPO_ROOT = Path(__file__).resolve().parents[2]
SPOTLIGHT_SCRIPT = (
    REPO_ROOT / "integrations" / "hyprland" / "scripts" / "spotlight-search.py"
)


def _load_spotlight_module() -> Any:
    spec = importlib.util.spec_from_file_location("spotlight_search", SPOTLIGHT_SCRIPT)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _make_synthetic_pe(
    path: Path,
    *,
    machine: int = 0x8664,
    magic: int = 0x20B,
    subsystem: int = 2,
    is_dll: bool = False,
) -> Path:
    buf = bytearray(0x200)
    buf[0:2] = b"MZ"
    pe_offset = 0x80
    struct.pack_into("<I", buf, 0x3C, pe_offset)
    buf[pe_offset : pe_offset + 4] = b"PE\x00\x00"
    chars = 0x2000 if is_dll else 0x0002
    struct.pack_into("<HHIIIHH", buf, pe_offset + 4, machine, 4, 0, 0, 0, 96, chars)
    opt_off = pe_offset + 24
    struct.pack_into("<H", buf, opt_off, magic)
    struct.pack_into("<I", buf, opt_off + 16, 0x1000)
    struct.pack_into("<H", buf, opt_off + 68, subsystem)
    path.write_bytes(bytes(buf))
    return path


def _make_mock_wine_env(tmp_path: Path, *, exit_code: int = 0, stderr_msg: str = "") -> Path:
    bin_dir = tmp_path / "mock-bin"
    bin_dir.mkdir(exist_ok=True)
    log_file = tmp_path / "wine_invocations.log"

    wine_script = bin_dir / "wine64"
    wine_script.write_text(
        "#!/usr/bin/env python3\n"
        "import os, pathlib, sys\n"
        f"log = pathlib.Path({str(log_file)!r})\n"
        "with log.open('a') as fh:\n"
        "    ov = os.environ.get('WINEDLLOVERRIDES', '')\n"
        "    pf = os.environ.get('WINEPREFIX', '')\n"
        "    fh.write(f'{sys.argv[1:]}|OVERRIDES={ov}|PREFIX={pf}\\n')\n"
        "pfx = pathlib.Path(os.environ['WINEPREFIX'])\n"
        "if 'wineboot' in sys.argv[1:]:\n"
        "    (pfx / 'drive_c' / 'windows' / 'system32').mkdir(parents=True, exist_ok=True)\n"
        "    inst = pfx / 'drive_c' / 'windows' / 'Installer'\n"
        "    inst.mkdir(parents=True, exist_ok=True)\n"
        "    (inst / 'bloat.tmp').write_bytes(b'x' * 2048)\n"
        "    doc = pfx / 'drive_c' / 'users' / 'hell' / 'Documents'\n"
        "    doc.parent.mkdir(parents=True, exist_ok=True)\n"
        "    if not doc.exists() and not doc.is_symlink():\n"
        "        doc.symlink_to(pathlib.Path.home() / 'Documents')\n"
        "    (pfx / 'dosdevices').mkdir(parents=True, exist_ok=True)\n"
        "    z = pfx / 'dosdevices' / 'z:'\n"
        "    if not z.exists() and not z.is_symlink():\n"
        "        z.symlink_to('/')\n"
        "    (pfx / 'system.reg').write_text('WINE REGISTRY Version 2\\n')\n"
        "    (pfx / 'user.reg').write_text('WINE REGISTRY Version 2\\n')\n"
        "    sys.exit(0)\n"
        f"sys.stderr.write({stderr_msg!r})\n"
        f"sys.exit({exit_code})\n",
        encoding="utf-8",
    )
    wine_script.chmod(0o755)

    wineserver_script = bin_dir / "wineserver"
    wineserver_script.write_text(
        "#!/usr/bin/env python3\n"
        "import os, pathlib, sys\n"
        f"log = pathlib.Path({str(log_file)!r})\n"
        "with log.open('a') as fh:\n"
        "    pf = os.environ.get('WINEPREFIX', '')\n"
        "    fh.write(f'wineserver:{sys.argv[1:]}|PREFIX={pf}\\n')\n",
        encoding="utf-8",
    )
    wineserver_script.chmod(0o755)

    wineboot_script = bin_dir / "wineboot"
    wineboot_script.write_text(
        "#!/usr/bin/env python3\n"
        "import os, subprocess, sys\n"
        f"subprocess.run([{str(wine_script)!r}, 'wineboot', *sys.argv[1:]], check=True)\n",
        encoding="utf-8",
    )
    wineboot_script.chmod(0o755)
    return bin_dir


def test_exe_config_defaults_and_validation() -> None:
    cfg = ShellConfig()
    assert cfg.exe == ExeConfig(
        dxvk_enabled=True,
        isolate_home=True,
        auto_heal_enabled=True,
        disk_cap_mb=1024,
    )
    cfg.validate()

    with pytest.raises(ConfigValidationError, match="disk_cap_mb"):
        ShellConfig.from_dict({"exe": {"disk_cap_mb": 2048}})


def test_pe_header_quicklook_and_exe_search(tmp_path: Path) -> None:
    mod = _load_spotlight_module()
    exe64 = _make_synthetic_pe(
        tmp_path / "NotepadPlus.exe",
        machine=0x8664,
        magic=0x20B,
        subsystem=2,
    )
    exe32 = _make_synthetic_pe(
        tmp_path / "ToolCli.exe",
        machine=0x014C,
        magic=0x10B,
        subsystem=3,
    )

    ql64 = mod.quicklook_preview(str(exe64))
    assert ql64["ok"] is True
    assert ql64["kind"] == "exe"
    assert ql64["peInfo"]["valid"] is True
    assert ql64["peInfo"]["arch"] == "x86_64 (64-bit)"
    assert ql64["peInfo"]["peFormat"] == "PE32+"
    assert ql64["peInfo"]["subsystem"] == "Windows GUI"

    ql32 = mod.quicklook_preview(str(exe32))
    assert ql32["peInfo"]["arch"] == "x86 (32-bit)"
    assert ql32["peInfo"]["peFormat"] == "PE32"
    assert ql32["peInfo"]["subsystem"] == "Console (CUI)"

    home = tmp_path / "home"
    dl = home / "Downloads"
    dl.mkdir(parents=True)
    _make_synthetic_pe(dl / "SampleApp.exe")
    (dl / "readme.txt").write_text("not an exe", encoding="utf-8")

    proc = subprocess.run(
        [sys.executable, str(SPOTLIGHT_SCRIPT), "--files", "--query", "/exe", "--limit", "10"],
        env={**os.environ, "HOME": str(home), "XDG_CACHE_HOME": str(tmp_path / "cache")},
        capture_output=True,
        text=True,
        timeout=10,
        check=False,
    )
    assert proc.returncode == 0
    payload = json.loads(proc.stdout)
    names = [r["name"] for r in payload.get("results", [])]
    assert names == ["SampleApp.exe"]


def test_wine_prefix_manager_cow_isolation_quota_and_cleanup(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    bin_dir = _make_mock_wine_env(tmp_path, exit_code=0)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")
    monkeypatch.setenv("HOME", str(tmp_path / "home"))
    (tmp_path / "home" / "Documents").mkdir(parents=True)

    exe_path = _make_synthetic_pe(tmp_path / "MyGame.exe")
    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=1024)
    res = mgr.run_exe(exe_path, ["--arg1"], auto_heal=False)
    assert res["ok"] is True
    assert res["isolated_home"] is True

    # Verify stripped base prefix & read-only protection
    base_dir = tmp_path / "sidr-data" / "wine-base"
    assert not (base_dir / "drive_c" / "windows" / "Installer" / "bloat.tmp").exists()
    assert not (base_dir / "dosdevices" / "z:").exists()

    # Verify per-app prefix isolated Z:\ & Documents symlink, mapped D:\ to exe parent
    pfx = Path(res["prefix"])
    assert not (pfx / "dosdevices" / "z:").exists()
    assert (pfx / "dosdevices" / "d:").is_symlink()
    docs_dir = pfx / "drive_c" / "users" / "hell" / "Documents"
    assert docs_dir.is_dir() and not docs_dir.is_symlink()

    # Verify WINEDLLOVERRIDES and wineserver -k cleanup ran
    log_txt = (tmp_path / "wine_invocations.log").read_text(encoding="utf-8")
    assert f"OVERRIDES={BASE_DLL_OVERRIDES}" in log_txt
    assert "D:\\\\MyGame.exe" in log_txt
    assert "wineserver:['-k']" in log_txt

    status = mgr.get_status()
    assert status["ok"] is True
    assert status["limit_mb"] == 1024
    assert len(status["prefixes"]) == 1

    # Prune cleans up prefix cleanly
    pruned = mgr.prune_prefixes()
    assert pruned["removed"] == ["mygame"]
    assert mgr.list_prefixes() == []


def test_disk_ceiling_prunes_oldest_prefix(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    bin_dir = _make_mock_wine_env(tmp_path, exit_code=0)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")

    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=128)
    mgr.ensure_base_prefix()

    # Old (80 MB unique) and newer (46 MB unique) -> adding new prefix triggers LRU prune
    old_exe = _make_synthetic_pe(tmp_path / "OldApp.exe")
    old_pfx, _ = mgr.provision_app_prefix(old_exe)
    (old_pfx / "big_old.bin").write_bytes(b"a" * (80 * 1024 * 1024))
    old_meta = mgr._read_prefix_meta(old_pfx)
    old_meta["last_used"] = 100.0
    mgr._write_prefix_meta(old_pfx, old_meta)

    mid_exe = _make_synthetic_pe(tmp_path / "MidApp.exe")
    mid_pfx, _ = mgr.provision_app_prefix(mid_exe)
    (mid_pfx / "big_mid.bin").write_bytes(b"b" * (46 * 1024 * 1024))
    mid_meta = mgr._read_prefix_meta(mid_pfx)
    mid_meta["last_used"] = 200.0
    mgr._write_prefix_meta(mid_pfx, mid_meta)

    new_exe = _make_synthetic_pe(tmp_path / "NewApp.exe")
    new_pfx, _ = mgr.provision_app_prefix(new_exe)
    assert not old_pfx.exists()
    assert new_pfx.exists()
    total_bytes, _ = compute_dedup_tree_bytes([mgr.base_dir, mgr.prefixes_dir])
    assert total_bytes <= 128 * 1024 * 1024


def test_exe_auto_heal_missing_dll_queues_and_executes_approval(tmp_path: Path) -> None:
    stderr = (
        "0024:err:module:import_dll Library vcruntime140.dll "
        '(which is needed by L"D:\\\\App.exe") not found\n'
    )
    diag = analyze_exe_failure("/tmp/App.exe", 53, stderr, prefix_id="app")
    assert diag["issue"] == "missing_dll"
    assert "vcruntime140.dll" in diag["missing_dlls"]
    assert "winetricks -q vcrun2022" in diag["fix_command"]

    state_file = tmp_path / "agent-state.json"
    emitted = emit_exe_diagnostic_event(
        exe_path="/tmp/App.exe",
        exit_code=53,
        stderr_text=stderr,
        prefix_id="app",
        broker_data_dir=tmp_path / "broker",
        state_path=state_file,
        dispatch_ipc=False,
    )
    payload = emitted["payload"]
    assert payload["state"] == "approval"
    assert payload["source"] == "hybrid-run"
    assert payload["session"] == "exe-heal"
    assert payload["request_id"]
    assert state_file.is_file()

    # Denying via SafetyBroker works cleanly
    runner = SidrAgentRunner(data_dir=tmp_path / "broker", secrets_path=tmp_path / "missing.env")
    res = runner.resume_deferred(payload["request_id"], approve=False, emit_stdout=False)
    assert res["ok"] is True
    assert res["approved"] is False
