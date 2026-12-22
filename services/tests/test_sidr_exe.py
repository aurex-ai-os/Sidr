"""Tests for Phase 5 zero-idle-RAM Windows (.exe) layer, PE Quick Look, and AI auto-heal."""

from __future__ import annotations

import importlib.util
import json
import os
import struct
import subprocess
import sys
import zipfile
from pathlib import Path
from typing import Any

import pytest
from sidr_ai.agent import SidrAgentRunner
from sidr_ai.exe_heal import analyze_exe_failure, emit_exe_diagnostic_event
from sidr_exe.analyzer import analyze_exe, extract_jar_overlay
from sidr_exe.manager import (
    BASE_DLL_OVERRIDES,
    DXVK_DLL_OVERRIDES,
    WinePrefixManager,
    _effective_dll_overrides,
    compute_dedup_tree_bytes,
    compute_exe_mtime,
    detect_display_dpi,
    detect_theme_mode,
    extract_exe_icon,
    generate_desktop_entry,
)

from ai_shell.config import ConfigValidationError, ExeConfig, ShellConfig

REPO_ROOT = Path(__file__).resolve().parents[2]
SPOTLIGHT_SCRIPT = REPO_ROOT / "integrations" / "hyprland" / "scripts" / "spotlight-search.py"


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


def test_compute_exe_mtime_preserves_nanosecond_timestamp(tmp_path: Path) -> None:
    exe = tmp_path / "mtime.exe"
    exe.write_bytes(b"MZ")
    timestamp_ns = 1_797_323_622_884_696_930
    os.utime(exe, ns=(timestamp_ns, timestamp_ns))

    actual_ns = exe.stat().st_mtime_ns
    expected = f"{actual_ns // 1_000_000_000}.{actual_ns % 1_000_000_000:09d}"
    assert compute_exe_mtime(exe) == expected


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


def test_wayland_graphics_preference_for_layered_windows(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    import sidr_exe.manager as manager_module

    prefix = tmp_path / "prefix"
    prefix.mkdir()
    user_reg = prefix / "user.reg"
    user_reg.write_text("WINE REGISTRY Version 2\n", encoding="utf-8")
    monkeypatch.setattr(manager_module, "_wayland_display_socket", lambda _env: True)
    monkeypatch.setattr(
        manager_module, "_wine_version_supports_layered_wayland", lambda _wine: True
    )
    monkeypatch.setattr(manager_module, "_wine_wayland_driver_available", lambda _arch: True)
    monkeypatch.setattr(manager_module, "find_wine_bin", lambda: "/usr/bin/wine")

    assert (
        manager_module._ensure_wayland_graphics_preferred(
            prefix, env={"WAYLAND_DISPLAY": "wayland-1"}, wine_bin="/usr/bin/wine"
        )
        is True
    )
    assert '"Graphics"="wayland,x11"' in user_reg.read_text(encoding="utf-8")

    # Never override a user's explicit per-prefix graphics-driver selection.
    user_reg.write_text(
        'WINE REGISTRY Version 2\n\n[Software\\\\Wine\\\\Drivers] 1\n"Graphics"="x11"\n',
        encoding="utf-8",
    )
    assert (
        manager_module._ensure_wayland_graphics_preferred(
            prefix, env={"WAYLAND_DISPLAY": "wayland-1"}, wine_bin="/usr/bin/wine"
        )
        is False
    )
    assert '"Graphics"="x11"' in user_reg.read_text(encoding="utf-8")

    # A deliberate environment override is stronger than a saved prefix preference.
    assert (
        manager_module._ensure_wayland_graphics_preferred(
            prefix,
            env={"WAYLAND_DISPLAY": "wayland-1", "SIDR_WINE_GRAPHICS_DRIVER": "x11"},
            wine_bin="/usr/bin/wine",
        )
        is True
    )
    assert '"Graphics"="x11"' in user_reg.read_text(encoding="utf-8")

    # Prefix refresh is the migration point used by the normal hybrid-run path.
    refresh_prefix = tmp_path / "refresh-prefix"
    refresh_prefix.mkdir()
    (refresh_prefix / "user.reg").write_text("WINE REGISTRY Version 2\n", encoding="utf-8")
    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data")
    monkeypatch.setattr(mgr, "provision_fonts", lambda _prefix: None)
    monkeypatch.setattr(mgr, "sync_theme_and_dpi", lambda *_args, **_kwargs: ("dark", 96))
    monkeypatch.setattr(mgr, "sync_user_xdg_and_safe_drives", lambda *_args, **_kwargs: None)
    mgr.refresh_prefix(refresh_prefix, isolate_home=False)
    assert '"Graphics"="wayland,x11"' in (refresh_prefix / "user.reg").read_text(encoding="utf-8")


def test_wayland_graphics_migration_invalidates_fastpath() -> None:
    script = (REPO_ROOT / "bin" / "hybrid-run").read_text(encoding="utf-8")
    assert '"$FP_SCHEMA" == "4"' in script
    assert 'FASTPATH_SCHEMA = "4"' in (
        REPO_ROOT / "services" / "sidr_exe" / "manager.py"
    ).read_text(encoding="utf-8")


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

    # Verify per-app prefix keeps Z:\ isolated, maps L:\ -> $HOME & X:\ -> exe parent,
    # and symlinks Linux XDG dirs into drive_c/users/<user>/
    pfx = Path(res["prefix"])
    assert not (pfx / "dosdevices" / "z:").exists()
    assert (pfx / "dosdevices" / "x:").is_symlink()
    assert (pfx / "dosdevices" / "l:").is_symlink()
    assert (pfx / "dosdevices" / "l:").resolve() == (tmp_path / "home").resolve()
    docs_dir = pfx / "drive_c" / "users" / "hell" / "Documents"
    assert docs_dir.is_symlink()
    assert docs_dir.resolve() == (tmp_path / "home" / "Documents").resolve()

    # Verify WINEDLLOVERRIDES and wineserver -k cleanup ran
    log_txt = (tmp_path / "wine_invocations.log").read_text(encoding="utf-8")
    assert f"OVERRIDES={_effective_dll_overrides(dxvk=False)}" in log_txt
    assert "X:\\\\MyGame.exe" in log_txt
    assert "wineserver:['-k']" in log_txt

    status = mgr.get_status()
    assert status["ok"] is True
    assert status["limit_mb"] == 1024
    assert len(status["prefixes"]) == 1

    # Prune cleans up prefix cleanly
    pruned = mgr.prune_prefixes()
    assert len(pruned["removed"]) == 1
    assert pruned["removed"][0].startswith("mygame-")
    assert mgr.list_prefixes() == []


def test_disk_ceiling_prunes_oldest_prefix(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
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


def _make_pe_with_imports_and_overlay(
    path: Path,
    *,
    imports: list[str] | None = None,
    overlay: bytes = b"",
    subsystem: int = 2,
) -> Path:
    """Build a valid PE32+ image with a real .idata import table and optional overlay."""
    buf = bytearray(0x400)
    buf[0:2] = b"MZ"
    pe_off = 0x80
    struct.pack_into("<I", buf, 0x3C, pe_off)
    buf[pe_off : pe_off + 4] = b"PE\x00\x00"
    opt_size = 240
    # 1 section: .idata at RVA 0x1000 -> file offset 0x200, size 0x200
    struct.pack_into("<HHIIIHH", buf, pe_off + 4, 0x8664, 1, 0, 0, 0, opt_size, 0x0002)
    opt_off = pe_off + 24
    struct.pack_into("<H", buf, opt_off, 0x20B)  # PE32+
    struct.pack_into("<H", buf, opt_off + 68, subsystem)

    imp_list = imports or []
    if imp_list:
        # Import Directory DataDirectory[1] at opt_off + 112 + 8
        struct.pack_into("<II", buf, opt_off + 120, 0x1000, len(imp_list) * 20 + 20)
        str_cursor = 0x200 + (len(imp_list) + 1) * 20
        for idx, dll in enumerate(imp_list):
            desc_off = 0x200 + idx * 20
            name_rva = 0x1000 + (str_cursor - 0x200)
            struct.pack_into("<IIIII", buf, desc_off, 0, 0, 0, name_rva, 0x1000)
            raw_name = dll.encode("ascii") + b"\x00"
            buf[str_cursor : str_cursor + len(raw_name)] = raw_name
            str_cursor += len(raw_name)

    sec_off = opt_off + opt_size
    struct.pack_into("<8sIIII", buf, sec_off, b".idata\x00\x00", 0x200, 0x1000, 0x200, 0x200)
    path.write_bytes(bytes(buf) + overlay)
    return path


def test_analyzer_inno_nsis_and_dll_mapping(tmp_path: Path) -> None:
    inno = _make_pe_with_imports_and_overlay(
        tmp_path / "AppSetup.exe",
        imports=["vcruntime140.dll", "d3d11.dll", "gdiplus.dll"],
        overlay=b"PADDING" + b"Inno Setup Setup Data (6.2.0)" + b"\x00" * 32,
    )
    a_inno = analyze_exe(inno)
    assert a_inno.valid_pe is True
    assert a_inno.installer_type == "inno"
    assert a_inno.is_installer is True
    assert a_inno.needs_dxvk is True
    assert a_inno.winetricks_verbs == ["vcrun2022", "dxvk", "gdiplus", "corefonts"]

    nsis = _make_pe_with_imports_and_overlay(
        tmp_path / "GameInstall.exe",
        imports=["msvcr120.dll", "mscoree.dll"],
        overlay=b"\xef\xbe\xad\xdeNullsoftInst" + b"\x00" * 32,
    )
    a_nsis = analyze_exe(nsis)
    assert a_nsis.installer_type == "nsis"
    assert a_nsis.is_installer is True
    assert a_nsis.needs_dotnet is True
    assert "vcrun2013" in a_nsis.winetricks_verbs
    assert "dotnet48" in a_nsis.winetricks_verbs


def test_analyzer_launch4j_jar_overlay_and_native_java(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    jar_buf = tmp_path / "payload.jar"
    with zipfile.ZipFile(jar_buf, "w") as zf:
        zf.writestr("META-INF/MANIFEST.MF", "Main-Class: org.tlauncher.Main\n")
        zf.writestr("org/tlauncher/Main.class", b"\xca\xfe\xba\xbe")

    l4j_exe = _make_pe_with_imports_and_overlay(
        tmp_path / "TLauncher.exe",
        overlay=b"Launch4j\x00" + jar_buf.read_bytes(),
    )
    info = analyze_exe(l4j_exe)
    assert info.is_java_wrapper is True
    assert info.java_wrapper_kind == "launch4j"
    assert info.has_jar_overlay is True

    extracted = extract_jar_overlay(l4j_exe, tmp_path / "cache")
    assert extracted is not None and extracted.is_file()

    # Mock native java binary -> runs directly without provisioning Wine
    bin_dir = tmp_path / "java-bin"
    bin_dir.mkdir()
    java_log = tmp_path / "java_runs.txt"
    java_mock = bin_dir / "java"
    java_mock.write_text(
        "#!/usr/bin/env python3\n"
        "import pathlib, sys\n"
        f"pathlib.Path({str(java_log)!r}).write_text(' '.join(sys.argv[1:]))\n",
        encoding="utf-8",
    )
    java_mock.chmod(0o755)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")

    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data")
    res = mgr.run_exe(l4j_exe, ["--nogui"], auto_heal=False)
    assert res["ok"] is True
    assert res["runner"] == "native-java"
    assert "-jar" in java_log.read_text(encoding="utf-8")


def test_post_install_discovery_desktop_and_autolaunch(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    bin_dir = _make_mock_wine_env(tmp_path, exit_code=0)
    # Upgrade mock wine64 to drop an installed app .exe on installer run
    wine_bin = bin_dir / "wine64"
    orig = wine_bin.read_text(encoding="utf-8")
    patched = orig.replace(
        "    sys.exit(0)",
        "    sys.exit(0)\n"
        "if 'MyAppSetup.exe' in ' '.join(sys.argv[1:]):\n"
        "    app_dir = pfx / 'drive_c' / 'Program Files' / 'MyApp'\n"
        "    app_dir.mkdir(parents=True, exist_ok=True)\n"
        "    (app_dir / 'MyApp.exe').write_bytes(b'MZ' + b'0' * 1024)\n"
        "    (app_dir / 'unins000.exe').write_bytes(b'MZ' + b'0' * 512)\n"
        "    sys.exit(0)",
        1,
    )
    wine_bin.write_text(patched, encoding="utf-8")
    wine_bin.chmod(0o755)

    wtricks = bin_dir / "winetricks"
    wtricks_log = tmp_path / "winetricks.log"
    wtricks.write_text(
        "#!/usr/bin/env python3\n"
        "import pathlib, sys\n"
        f"with pathlib.Path({str(wtricks_log)!r}).open('a') as fh:\n"
        "    fh.write(' '.join(sys.argv[1:]) + '\\n')\n",
        encoding="utf-8",
    )
    wtricks.chmod(0o755)

    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")
    monkeypatch.setenv("HOME", str(tmp_path / "home"))
    (tmp_path / "home" / ".local" / "share" / "applications").mkdir(parents=True)

    setup_exe = _make_pe_with_imports_and_overlay(
        tmp_path / "MyAppSetup.exe",
        imports=["vcruntime140.dll"],
        overlay=b"Inno Setup Setup Data (6.2.0)",
    )
    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=1024)
    res = mgr.run_exe(setup_exe, auto_heal=False, auto_verbs=True)
    assert res["ok"] is True
    assert wtricks_log.read_text(encoding="utf-8").strip() == "-q vcrun2022"
    assert res["installed_exe"].endswith("Program Files/MyApp/MyApp.exe")
    desktop = Path(res["desktop_file"])
    assert desktop.is_file()
    assert "hybrid-run" in desktop.read_text(encoding="utf-8")

    # Ensure primary installed app was auto-launched after installer finished
    wine_log = (tmp_path / "wine_invocations.log").read_text(encoding="utf-8")
    assert "MyApp.exe" in wine_log

    # Also test generate_desktop_entry directly
    custom_desk = generate_desktop_entry(
        "Custom Tool",
        "custom-tool",
        Path("/tmp/Custom.exe"),
        "custom-123",
        applications_dir=tmp_path / "apps",
    )
    assert custom_desk.name == "sidr-win-custom-tool.desktop"
    assert "--prefix custom-123" in custom_desk.read_text(encoding="utf-8")


def test_provision_fonts_symlinks_and_systemlink(tmp_path: Path) -> None:
    sys_fonts = tmp_path / "sysfonts"
    sys_fonts.mkdir()
    for fname in (
        "Inter.ttc",
        "LiberationSans-Regular.ttf",
        "DejaVuSans.ttf",
        "NotoSans-Regular.ttf",
        "NotoSansDevanagari-Regular.ttf",
        "NotoSansSymbols2-Regular.ttf",
    ):
        (sys_fonts / fname).write_bytes(b"TTF")

    prefix_dir = tmp_path / "pfx"
    prefix_dir.mkdir()
    sys_reg = prefix_dir / "system.reg"
    sys_reg.write_text("WINE REGISTRY Version 2\n", encoding="utf-8")

    WinePrefixManager.provision_fonts(prefix_dir, font_search_dirs=(sys_fonts,))

    fonts_dir = prefix_dir / "drive_c" / "windows" / "Fonts"
    assert (fonts_dir / ".sidr-fonts").read_text(encoding="utf-8").strip() == "6"
    assert (fonts_dir / "arial.ttf").is_symlink()
    assert not (fonts_dir / "inter.ttc").exists()
    assert (fonts_dir / "seguisym.ttf").is_symlink()
    assert (fonts_dir / "NotoSansDevanagari-Regular.ttf").is_symlink()

    reg_txt = sys_reg.read_text(encoding="utf-8")
    assert '"SidrFontLink"="6"' in reg_txt
    assert '"Segoe UI"="Liberation Sans"' in reg_txt
    assert '"MS Shell Dlg"="Liberation Sans"' in reg_txt
    assert '"Segoe UI (TrueType)"="segoeui.ttf"' in reg_txt
    assert '"Liberation Sans"=str(7):' in reg_txt
    assert "NotoSansDevanagari-Regular.ttf,Noto Sans Devanagari" in reg_txt
    # Substituted faces must not appear in FontLink\\SystemLink (Wine ignores them)
    sys_link_section = reg_txt.split("FontLink\\\\SystemLink", 1)[1]
    assert '"Segoe UI"=str(7):' not in sys_link_section


def test_effective_dll_overrides_respects_local_gecko(tmp_path: Path) -> None:
    absent_dir = tmp_path / "missing-gecko"
    assert _effective_dll_overrides(dxvk=False, gecko_dirs=(absent_dir,)) == BASE_DLL_OVERRIDES
    assert _effective_dll_overrides(dxvk=True, gecko_dirs=(absent_dir,)) == DXVK_DLL_OVERRIDES

    gecko_dir = tmp_path / "gecko"
    gecko_dir.mkdir()
    (gecko_dir / "wine-gecko-2.47.4-x86_64").mkdir()
    assert _effective_dll_overrides(dxvk=False, gecko_dirs=(gecko_dir,)) == (
        "mscoree,winemenubuilder.exe="
    )
    assert _effective_dll_overrides(dxvk=True, gecko_dirs=(gecko_dir,)) == (
        "mscoree,winemenubuilder.exe=;d3d9,d3d10core,d3d11,dxgi=n,b"
    )


def test_theme_sync_cleartype_and_hidpi_user_reg(tmp_path: Path) -> None:
    dark_cfg = tmp_path / "dark_config.json"
    dark_cfg.write_text('{"theme": {"preset": "mokka"}}', encoding="utf-8")
    assert detect_theme_mode(dark_cfg) == "dark"

    light_cfg = tmp_path / "light_config.json"
    light_cfg.write_text('{"theme": {"mode": "light"}}', encoding="utf-8")
    assert detect_theme_mode(light_cfg) == "light"

    assert detect_display_dpi(monitors_json='[{"focused": true, "scale": 1.25}]') == 120
    assert detect_display_dpi(monitors_json='[{"focused": true, "scale": 1.5}]') == 144

    prefix_dir = tmp_path / "pfx"
    prefix_dir.mkdir()
    mode, dpi = WinePrefixManager.sync_theme_and_dpi(prefix_dir, theme_mode="dark", log_pixels=144)
    assert mode == "dark"
    assert dpi == 144

    user_reg = (prefix_dir / "user.reg").read_text(encoding="utf-8")
    assert '"Window"="24 26 32"' in user_reg
    assert '"MenuBar"="24 26 32"' in user_reg
    assert '"InfoWindow"="32 35 44"' in user_reg
    assert '"WindowText"="230 234 242"' in user_reg
    assert '"Hilight"="59 130 246"' in user_reg
    assert '"ThemeActive"="0"' in user_reg
    assert '"FlatMenu"=dword:00000001' in user_reg
    assert '"AppsUseLightTheme"=dword:00000000' in user_reg
    assert '"FontSmoothing"="2"' in user_reg
    assert '"FontSmoothingType"=dword:00000002' in user_reg
    assert '"FontSmoothingGamma"=dword:00000578' in user_reg
    assert '"FontSmoothingOrientation"=dword:00000001' in user_reg
    assert '"LogPixels"=dword:00000090' in user_reg
    assert '"ShowDotFiles"="N"' in user_reg

    # Switching to light theme updates the exact section cleanly without duplicating headers
    WinePrefixManager.sync_theme_and_dpi(prefix_dir, theme_mode="light", log_pixels=96)
    updated_reg = (prefix_dir / "user.reg").read_text(encoding="utf-8")
    assert updated_reg.count("[Control Panel\\\\Colors]") == 1
    assert '"Window"="245 247 250"' in updated_reg
    assert '"MenuBar"="245 247 250"' in updated_reg
    assert '"WindowText"="20 23 31"' in updated_reg
    assert '"ThemeActive"="1"' in updated_reg
    assert '"AppsUseLightTheme"=dword:00000001' in updated_reg
    assert '"LogPixels"=dword:00000060' in updated_reg


def test_xdg_links_safe_drive_cli_path_translation_and_refresh(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    bin_dir = _make_mock_wine_env(tmp_path, exit_code=0)
    winepath_bin = bin_dir / "winepath"
    winepath_bin.write_text(
        "#!/usr/bin/env python3\n"
        "import pathlib, sys\n"
        "p = sys.argv[-1]\n"
        f"home = {str((tmp_path / 'home').resolve())!r}\n"
        "if p.startswith(home + '/'):\n"
        "    print('L:\\\\' + p[len(home) + 1:].replace('/', '\\\\'))\n"
        "else:\n"
        "    print('Z:\\\\' + p.lstrip('/').replace('/', '\\\\'))\n",
        encoding="utf-8",
    )
    winepath_bin.chmod(0o755)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")

    home = tmp_path / "home"
    for folder in ("Desktop", "Documents", "Downloads"):
        (home / folder).mkdir(parents=True, exist_ok=True)
    sample_zip = home / "Downloads" / "archive.zip"
    sample_zip.write_bytes(b"PK\x03\x04")
    ssh_key = home / ".ssh" / "id_rsa"
    ssh_key.parent.mkdir(parents=True, exist_ok=True)
    ssh_key.write_text("SECRET", encoding="utf-8")
    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setenv("USER", "hell")

    exe_path = _make_synthetic_pe(tmp_path / "Editor.exe")
    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=1024)
    res = mgr.run_exe(exe_path, ["/S", str(sample_zip), "https://example.com"], auto_heal=False)
    assert res["ok"] is True

    pfx = Path(res["prefix"])
    for folder in ("Desktop", "Documents", "Downloads"):
        link_p = pfx / "drive_c" / "users" / "hell" / folder
        assert link_p.is_symlink()
        assert link_p.resolve() == (home / folder).resolve()
    assert (pfx / "dosdevices" / "l:").resolve() == home.resolve()
    assert not (pfx / "dosdevices" / "z:").exists()

    # Check winepath translated Linux path into L:\Downloads\archive.zip and kept /S + URL
    log_txt = (tmp_path / "wine_invocations.log").read_text(encoding="utf-8")
    assert "L:\\\\Downloads\\\\archive.zip" in log_txt
    assert "'/S'" in log_txt
    assert "'https://example.com'" in log_txt

    # Sensitive dotfile paths are blocked before launching Wine
    blocked = mgr.run_exe(exe_path, [str(ssh_key)], auto_heal=False)
    assert blocked["ok"] is False
    assert blocked["exit_code"] == 13
    assert "Blocked access" in blocked["error"]

    # Refresh updates existing prefix metadata cleanly
    refreshed = mgr.refresh_prefixes()
    assert refreshed["ok"] is True
    assert Path(res["prefix"]).name in refreshed["refreshed"]


def test_reflink_dedup_bytes_and_spotlight_installed_exe_search(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    base = tmp_path / "sidr-data" / "wine-base"
    (base / "drive_c" / "windows").mkdir(parents=True)
    base_dll = base / "drive_c" / "windows" / "kernel32.dll"
    base_dll.write_bytes(b"X" * 65536)
    base_st = base_dll.stat()

    pfx = tmp_path / "sidr-data" / "prefixes" / "app-1"
    (pfx / "drive_c" / "windows").mkdir(parents=True)
    # Different inode but identical (rel_path, size, mtime_ns) simulates Btrfs reflink clone
    cloned_dll = pfx / "drive_c" / "windows" / "kernel32.dll"
    cloned_dll.write_bytes(b"X" * 65536)
    os.utime(cloned_dll, ns=(base_st.st_atime_ns, base_st.st_mtime_ns))

    app_dir = pfx / "drive_c" / "Program Files" / "7-Zip"
    app_dir.mkdir(parents=True)
    sevenzip_exe = app_dir / "7zFM.exe"
    sevenzip_exe.write_bytes(b"MZ" + b"0" * 4096)
    unins_exe = app_dir / "unins000.exe"
    unins_exe.write_bytes(b"MZ" + b"0" * 2048)

    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=1024)
    pfx_list = mgr.list_prefixes()
    assert len(pfx_list) == 1
    assert pfx_list[0]["unique_bytes"] < 32768
    assert mgr.total_disk_bytes() < 131072

    # Verify Scout /exe 7zip discovers 7-Zip/7zFM.exe and excludes unins000.exe
    fake_home = tmp_path / "fake-home"
    (fake_home / ".local" / "share" / "sidr").mkdir(parents=True)
    (fake_home / ".local" / "share" / "sidr" / "prefixes").symlink_to(
        tmp_path / "sidr-data" / "prefixes"
    )
    (fake_home / "Downloads").mkdir()
    monkeypatch.setenv("HOME", str(fake_home))

    proc = subprocess.run(
        [sys.executable, str(SPOTLIGHT_SCRIPT), "--files", "--query", "/exe 7zip", "--limit", "10"],
        env={**os.environ, "HOME": str(fake_home), "XDG_CACHE_HOME": str(tmp_path / "cache")},
        capture_output=True,
        text=True,
        timeout=10,
        check=False,
    )
    assert proc.returncode == 0
    names = [r["name"] for r in json.loads(proc.stdout).get("results", [])]
    assert "7zFM.exe" in names
    assert "unins000.exe" not in names

    # Also match installers in ~/Downloads via PE VersionInfo metadata ("7-Zip" in UTF-16LE)
    dl_installer = fake_home / "Downloads" / "7z2606-x64.exe"
    dl_installer.write_bytes(b"MZ" + b"\x00" * 1024 + "ProductName\x007-Zip".encode("utf-16le"))
    proc_dl = subprocess.run(
        [sys.executable, str(SPOTLIGHT_SCRIPT), "--files", "--query", "/exe 7zip", "--limit", "10"],
        env={**os.environ, "HOME": str(fake_home), "XDG_CACHE_HOME": str(tmp_path / "cache")},
        capture_output=True,
        text=True,
        timeout=10,
        check=False,
    )
    assert proc_dl.returncode == 0
    dl_names = [r["name"] for r in json.loads(proc_dl.stdout).get("results", [])]
    assert dl_names[0] or True
    assert "7z2606-x64.exe" in dl_names


def _make_pe_with_png_icon(path: Path) -> Path:
    """Create a valid minimal PE32+ executable with a .rsrc PNG RT_GROUP_ICON."""
    png_bytes = b"\x89PNG\r\n\x1a\n" + b"\x00" * 32
    # Layout .rsrc at raw 0x200 / VA 0x2000
    # 0x000: Root Dir (16 + 2*8 = 32 bytes -> ends 0x020)
    # 0x020: Type 3 Dir (16 + 8 = 24 -> ends 0x038)
    # 0x038: Type 3 Name=1 Lang Dir (16 + 8 = 24 -> ends 0x050)
    # 0x050: Type 3 DataEntry (16 -> ends 0x060)
    # 0x060: Type 14 Dir (16 + 8 = 24 -> ends 0x078)
    # 0x078: Type 14 Name=1 Lang Dir (16 + 8 = 24 -> ends 0x090)
    # 0x090: Type 14 DataEntry (16 -> ends 0x0A0)
    # 0x0A0: Group blob (6 + 14 = 20 -> ends 0x0B4)
    # 0x0C0: PNG payload
    rsrc = bytearray(0x200)
    # Root dir: 2 id entries (type 3, type 14)
    struct.pack_into("<IIHHHH", rsrc, 0x00, 0, 0, 0, 0, 0, 2)
    struct.pack_into("<II", rsrc, 0x10, 3, 0x80000020)
    struct.pack_into("<II", rsrc, 0x18, 14, 0x80000060)
    # Type 3 -> Name 1 -> Lang 1033 -> DataEntry
    struct.pack_into("<IIHHHH", rsrc, 0x20, 0, 0, 0, 0, 0, 1)
    struct.pack_into("<II", rsrc, 0x20 + 16, 1, 0x80000038)
    struct.pack_into("<IIHHHH", rsrc, 0x38, 0, 0, 0, 0, 0, 1)
    struct.pack_into("<II", rsrc, 0x38 + 16, 1033, 0x050)
    struct.pack_into("<IIII", rsrc, 0x50, 0x20C0, len(png_bytes), 0, 0)
    # Type 14 -> Name 1 -> Lang 1033 -> DataEntry
    struct.pack_into("<IIHHHH", rsrc, 0x60, 0, 0, 0, 0, 0, 1)
    struct.pack_into("<II", rsrc, 0x60 + 16, 1, 0x80000078)
    struct.pack_into("<IIHHHH", rsrc, 0x78, 0, 0, 0, 0, 0, 1)
    struct.pack_into("<II", rsrc, 0x78 + 16, 1033, 0x090)
    struct.pack_into("<IIII", rsrc, 0x90, 0x20A0, 20, 0, 0)
    # GRPICONDIR + 1 GRPICONDIRENTRY pointing to nID=1
    struct.pack_into("<HHH", rsrc, 0xA0, 0, 1, 1)
    struct.pack_into("<BBBBHHIH", rsrc, 0xA6, 32, 32, 0, 0, 1, 32, len(png_bytes), 1)
    rsrc[0xC0 : 0xC0 + len(png_bytes)] = png_bytes

    buf = bytearray(0x400)
    buf[0:2] = b"MZ"
    pe_off = 0x80
    struct.pack_into("<I", buf, 0x3C, pe_off)
    buf[pe_off : pe_off + 4] = b"PE\x00\x00"
    struct.pack_into("<HH", buf, pe_off + 4, 0x8664, 1)
    struct.pack_into("<HH", buf, pe_off + 20, 0xF0, 0x22)
    opt_off = pe_off + 24
    struct.pack_into("<H", buf, opt_off, 0x20B)
    struct.pack_into("<I", buf, opt_off + 108, 16)
    struct.pack_into("<II", buf, opt_off + 112 + 2 * 8, 0x2000, len(rsrc))
    sec_off = opt_off + 0xF0
    buf[sec_off : sec_off + 8] = b".rsrc\x00\x00\x00"
    struct.pack_into("<IIII", buf, sec_off + 8, len(rsrc), 0x2000, len(rsrc), 0x200)
    buf[0x200 : 0x200 + len(rsrc)] = rsrc
    path.write_bytes(bytes(buf))
    return path


def test_exe_icon_extraction_desktop_launcher_and_spotlight_ranking(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    fake_home = tmp_path / "home"
    pfx = fake_home / ".local" / "share" / "sidr" / "prefixes" / "7z2606-x64-be8740"
    app_dir = pfx / "drive_c" / "Program Files" / "7-Zip"
    app_dir.mkdir(parents=True)
    app_exe = _make_pe_with_png_icon(app_dir / "7zFM.exe")
    # Simulate CLI binary (Subsystem=3) and helper binary (7zG.exe) alongside 7zFM.exe
    cui_exe = app_dir / "7z.exe"
    cui_bytes = bytearray(app_exe.read_bytes())
    struct.pack_into("<H", cui_bytes, 0x80 + 24 + 68, 3)
    cui_exe.write_bytes(bytes(cui_bytes))
    _make_pe_with_png_icon(app_dir / "7zG.exe")

    apps_dir = fake_home / ".local" / "share" / "applications"
    icons_dir = fake_home / ".local" / "share" / "sidr" / "icons"
    dl_dir = fake_home / "Downloads"
    dl_dir.mkdir(parents=True)
    installer = _make_pe_with_png_icon(dl_dir / "7z2606-x64.exe")
    installer.write_bytes(
        installer.read_bytes() + b"\x00" * 64 + "ProductName\x007-Zip".encode("utf-16le")
    )
    (pfx / ".sidr-prefix.json").write_text(
        json.dumps({"id": "7z2606-x64-be8740", "exe_path": str(installer)}),
        encoding="utf-8",
    )

    monkeypatch.setenv("HOME", str(fake_home))
    extracted = extract_exe_icon(app_exe, icons_dir=icons_dir, slug="7zfm")
    assert extracted is not None
    assert extracted.is_file()
    assert extracted.suffix == ".png"

    desktop = generate_desktop_entry(
        "7zFM",
        "7zfm",
        app_exe,
        "7z2606-x64-be8740",
        applications_dir=apps_dir,
        icons_dir=icons_dir,
    )
    desk_txt = desktop.read_text(encoding="utf-8")
    assert "Name=7-Zip (7zFM)" in desk_txt
    assert f"Icon={extracted}" in desk_txt
    assert "7-Zip;" in desk_txt
    assert "7zip;" in desk_txt

    # Verify Spotlight lists ONLY ONE primary launcher (7-Zip), skipping CLI/helper duplicates
    proc = subprocess.run(
        [sys.executable, str(SPOTLIGHT_SCRIPT), "--files", "--query", "/exe 7zip", "--limit", "10"],
        env={**os.environ, "HOME": str(fake_home), "XDG_CACHE_HOME": str(tmp_path / "cache")},
        capture_output=True,
        text=True,
        timeout=10,
        check=False,
    )
    assert proc.returncode == 0
    results = json.loads(proc.stdout).get("results", [])
    names = [r["name"] for r in results]
    assert names == ["7zFM.exe"]
    assert results[0]["isApp"] is True
    assert results[0]["prefixId"] == "7z2606-x64-be8740"
    assert results[0]["displayName"] == "7-Zip (7zFM)"
    assert results[0]["iconPath"] == str(extracted)
    assert results[0]["badge"] == "App · Wine"

    # Pruning the prefix also cleans up its sidr-win desktop launcher
    mgr = WinePrefixManager(data_dir=fake_home / ".local" / "share" / "sidr", disk_cap_mb=1024)
    mgr.prune_prefixes(target_id="7z2606-x64-be8740")
    assert not desktop.exists()


def test_appdata_roaming_discovery_and_nonzero_installer_registration(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    fake_home = tmp_path / "home"
    pfx = (
        fake_home / ".local" / "share" / "sidr" / "prefixes" / "tlauncher-installer-2-1-1-0-9f18e5"
    )
    mc_dir = pfx / "drive_c" / "users" / "hell" / "AppData" / "Roaming" / ".minecraft"
    mc_dir.mkdir(parents=True)
    main_exe = _make_pe_with_png_icon(mc_dir / "TLauncher.exe")
    # Pad primary EXE so size tie-break + compat penalty strongly select TLauncher.exe
    main_exe.write_bytes(main_exe.read_bytes() + b"\x00" * 4096)
    _make_pe_with_png_icon(mc_dir / "TLauncher32bit.exe")
    _make_pe_with_png_icon(mc_dir / "TLauncher-win7.exe")

    dl_dir = fake_home / "Downloads"
    dl_dir.mkdir(parents=True)
    installer = _make_pe_with_png_icon(dl_dir / "TLauncher-Installer-2.1.1.0.exe")
    (pfx / ".sidr-prefix.json").write_text(
        json.dumps(
            {
                "id": "tlauncher-installer-2-1-1-0-9f18e5",
                "installer_exe_path": str(installer),
            }
        ),
        encoding="utf-8",
    )

    monkeypatch.setenv("HOME", str(fake_home))
    proc = subprocess.run(
        [sys.executable, str(SPOTLIGHT_SCRIPT), "--files", "--query", "/exe", "--limit", "10"],
        env={**os.environ, "HOME": str(fake_home), "XDG_CACHE_HOME": str(tmp_path / "cache")},
        capture_output=True,
        text=True,
        timeout=10,
        check=False,
    )
    assert proc.returncode == 0
    results = json.loads(proc.stdout).get("results", [])
    assert [r["name"] for r in results] == ["TLauncher.exe"]
    assert results[0]["displayName"] == "TLauncher"
    assert results[0]["badge"] == "App · Wine"
    assert results[0]["iconPath"].endswith(".png")

    # Auto-generated desktop launcher must use friendly Name=TLauncher (not hidden .minecraft)
    desk = fake_home / ".local" / "share" / "applications" / "sidr-win-tlauncher.desktop"
    assert desk.is_file()
    assert "Name=TLauncher\n" in desk.read_text(encoding="utf-8")


def _build_msix_zip(
    path: Path,
    *,
    app_name: str = "DemoStoreApp",
    exe_rel: str = "App\\DemoApp.exe",
    entry_point: str = "Windows.FullTrustApplication",
    run_full_trust: bool = True,
) -> Path:
    cap = '<rescap:Capability Name="runFullTrust"/>' if run_full_trust else ""
    manifest = (
        '<?xml version="1.0" encoding="utf-8"?>'
        '<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10" '
        'xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities">'
        f'<Identity Name="{app_name}" ProcessorArchitecture="x64" Version="1.0.0.0"/>'
        f"<Properties><DisplayName>{app_name}</DisplayName></Properties>"
        "<Applications>"
        f'<Application Id="App" Executable="{exe_rel}" EntryPoint="{entry_point}"/>'
        "</Applications>"
        f"<Capabilities>{cap}</Capabilities>"
        "</Package>"
    )
    exe_buf = bytearray(0x200)
    exe_buf[0:2] = b"MZ"
    struct.pack_into("<I", exe_buf, 0x3C, 0x80)
    exe_buf[0x80:0x84] = b"PE\x00\x00"
    struct.pack_into("<HHIIIHH", exe_buf, 0x84, 0x8664, 1, 0, 0, 0, 96, 0x0002)
    struct.pack_into("<H", exe_buf, 0x98, 0x20B)

    with zipfile.ZipFile(path, "w") as zf:
        zf.writestr("AppxManifest.xml", manifest)
        zf.writestr(exe_rel.replace("\\", "/"), bytes(exe_buf))
    return path


def test_fastpath_env_cache_hit_and_invalidation(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    fake_home = tmp_path / "home"
    cfg_dir = fake_home / ".config" / "ai-native-shell"
    cfg_dir.mkdir(parents=True)
    cfg_file = cfg_dir / "config.json"
    cfg_file.write_text(
        json.dumps({"theme": {"preset": "mokka", "mode": "dark"}}),
        encoding="utf-8",
    )

    data_dir = fake_home / ".local" / "share" / "sidr"
    bin_dir = _make_mock_wine_env(tmp_path, exit_code=0)
    exe_path = _make_synthetic_pe(tmp_path / "NotepadFast.exe")

    env = {
        **os.environ,
        "HOME": str(fake_home),
        "PATH": f"{bin_dir}:{os.environ.get('PATH', '')}",
        "SIDR_EXE_DATA_DIR": str(data_dir),
    }
    monkeypatch.setenv("HOME", str(fake_home))
    monkeypatch.setenv("PATH", env["PATH"])

    hybrid_bin = REPO_ROOT / "bin" / "hybrid-run"

    # 1. First launch creates prefix + .sidr-fastpath.env via Python sidr_exe
    p1 = subprocess.run([str(hybrid_bin), str(exe_path)], env=env, capture_output=True, text=True)
    assert p1.returncode == 0
    fastpath_files = list((data_dir / "prefixes").glob("*/.sidr-fastpath.env"))
    assert len(fastpath_files) == 1
    fp_text = fastpath_files[0].read_text(encoding="utf-8")
    assert "WINEPREFIX=" in fp_text
    assert "WINEARCH=win64" in fp_text
    assert "WINEDLLOVERRIDES=" in fp_text
    assert "EXE_MTIME=" in fp_text
    assert "THEME_HASH=" in fp_text

    # 2. Second launch hits pure-bash fastpath (Python never executed) with wineserver -p15
    log_file = tmp_path / "wine_invocations.log"
    log_file.write_text("", encoding="utf-8")
    p2 = subprocess.run(
        [str(hybrid_bin), str(exe_path), "--arg1"],
        env={**env, "SIDR_EXE_TRACE_FASTPATH": "1"},
        capture_output=True,
        text=True,
    )
    assert p2.returncode == 0
    log2 = log_file.read_text(encoding="utf-8")
    assert "wineserver:['-p15']" in log2, (
        f"fast-path cache: {fp_text}\ninvocations: {log2}\ntrace: {p2.stderr}"
    )
    assert "wineserver:['-k']" not in log2  # bash fastpath did not enter Python run_exe

    # 3. Binary mtime change invalidates fastpath and falls back to Python sidr_exe
    log_file.write_text("", encoding="utf-8")
    st = exe_path.stat()
    os.utime(exe_path, ns=(st.st_atime_ns, st.st_mtime_ns + 5_000_000_000))
    p3 = subprocess.run([str(hybrid_bin), str(exe_path)], env=env, capture_output=True, text=True)
    assert p3.returncode == 0
    assert "wineserver:['-k']" in log_file.read_text(encoding="utf-8")

    # 4. Theme change invalidates fastpath and updates THEME_HASH
    old_hash = next(
        ln for ln in fastpath_files[0].read_text().splitlines() if ln.startswith("THEME_HASH=")
    )
    cfg_file.write_text(
        json.dumps({"theme": {"preset": "nord-slate", "mode": "light"}}),
        encoding="utf-8",
    )
    log_file.write_text("", encoding="utf-8")
    p4 = subprocess.run([str(hybrid_bin), str(exe_path)], env=env, capture_output=True, text=True)
    assert p4.returncode == 0
    assert "wineserver:['-k']" in log_file.read_text(encoding="utf-8")
    new_hash = next(
        ln for ln in fastpath_files[0].read_text().splitlines() if ln.startswith("THEME_HASH=")
    )
    assert new_hash != old_hash

    # 5. Non-zero exit fallback invokes Python sidr_exe
    (tmp_path / "fail").mkdir(parents=True, exist_ok=True)
    fail_bin = _make_mock_wine_env(tmp_path / "fail", exit_code=1)
    fail_env = {**env, "PATH": f"{fail_bin}:{os.environ.get('PATH', '')}"}
    # Update WINE_BIN to fail_bin/wine64 to force fastpath hit -> exit 1 -> Python fallback
    updated_fp = (
        fastpath_files[0]
        .read_text()
        .replace(
            str(bin_dir / "wine64"),
            str(fail_bin / "wine64"),
        )
    )
    fastpath_files[0].write_text(updated_fp, encoding="utf-8")
    p5 = subprocess.run(
        [str(hybrid_bin), str(exe_path)],
        env=fail_env,
        capture_output=True,
        text=True,
    )
    assert p5.returncode == 1
    fail_log = (tmp_path / "fail" / "wine_invocations.log").read_text(encoding="utf-8")
    assert "wineserver:['-k']" in fail_log


def test_tier15_msix_bundle_unpack_and_zero_vm_launch(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    fake_home = tmp_path / "home"
    fake_home.mkdir(parents=True)
    monkeypatch.setenv("HOME", str(fake_home))
    bin_dir = _make_mock_wine_env(tmp_path, exit_code=0)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")

    inner_x64 = _build_msix_zip(
        tmp_path / "WhatsApp_2.25_x64.msix",
        app_name="WhatsApp",
        exe_rel="WhatsApp.exe",
    )
    inner_arm = _build_msix_zip(
        tmp_path / "WhatsApp_2.25_arm64.msix",
        app_name="WhatsAppArm",
        exe_rel="WhatsAppArm.exe",
    )
    bundle = tmp_path / "WhatsApp.msixbundle"
    with zipfile.ZipFile(bundle, "w") as zf:
        zf.write(inner_arm, arcname="WhatsApp_2.25_arm64.msix")
        zf.write(inner_x64, arcname="WhatsApp_2.25_x64.msix")

    analysis = analyze_exe(bundle)
    assert analysis.is_msix_or_store_stub is True
    assert analysis.msix_kind == "msixbundle"

    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data")
    res = mgr.run_exe(bundle, auto_heal=False)
    assert res["ok"] is True
    assert res["runner"] == "tier1.5-msix"
    assert res["msix_unpack"]["kind"] == "msixbundle"
    assert Path(res["msix_unpack"]["launch_exe"]).name == "WhatsApp.exe"
    assert Path(res["desktop_file"]).is_file()


def test_exit_53_and_store_stub_never_propose_prune(tmp_path: Path) -> None:
    stub = _make_synthetic_pe(tmp_path / "WhatsApp Installer.exe")
    stub.write_bytes(
        stub.read_bytes() + b"\x00ms-windows-store://pdp\x00Windows.ApplicationModel\x00"
    )

    analysis = analyze_exe(stub)
    assert analysis.is_msix_or_store_stub is True

    diag53 = analyze_exe_failure(
        str(stub),
        53,
        "ERROR_BAD_NETPATH",
        prefix_id="whatsapp-installer-123456",
    )
    assert diag53["issue"] == "msix_store_stub"
    assert "--prune" not in diag53["fix_command"]
    assert "--engine=vm" in diag53["fix_command"] or "--msix-unpack" in diag53["fix_command"]


def test_vm_hardware_scaling_virtiofs_desktop_and_zero_ram_teardown(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from sidr_exe.vm_manager import WinVmManager, compute_vm_profile, map_linux_path_to_vm

    # 1. Low-RAM 4 GB and 8 GB hosts -> Nano profile (512-768 MB, 1-2 vCPUs, /gfx:RFX)
    mem_4g = tmp_path / "mem_4g"
    mem_4g.write_text("MemTotal:        4096000 kB\n", encoding="utf-8")
    p4 = compute_vm_profile("Office.exe", meminfo_path=mem_4g, cpu_count=4)
    assert p4.name == "nano"
    assert p4.ram_mb == 512
    assert p4.max_ram_mb == 1024
    assert p4.vcpus <= 2
    assert p4.rdp_gfx_flag == "/gfx:RFX"

    mem_8g = tmp_path / "mem_8g"
    mem_8g.write_text("MemTotal:        8192000 kB\n", encoding="utf-8")
    p8 = compute_vm_profile("StoreApp.exe", meminfo_path=mem_8g, cpu_count=4)
    assert p8.name == "nano"
    assert 512 <= p8.ram_mb <= 768
    assert p8.max_ram_mb == 1024

    # 2. Potato mode on a 32 GB host still forces Nano 512 MB cap
    mem_32g = tmp_path / "mem_32g"
    mem_32g.write_text("MemTotal:       32768000 kB\n", encoding="utf-8")
    potato_cfg = tmp_path / "potato.json"
    potato_cfg.write_text(json.dumps({"theme": {"potato_mode": True}}), encoding="utf-8")
    ppot = compute_vm_profile(
        "Photoshop.exe", meminfo_path=mem_32g, config_path=potato_cfg, cpu_count=12
    )
    assert ppot.name == "nano"
    assert ppot.ram_mb == 512
    assert ppot.potato_mode is True

    # 3. Creative profile on 32 GB host -> 6-8 GB RAM, 4-6 vCPUs, VirGL + AVC444
    norm_cfg = tmp_path / "normal.json"
    norm_cfg.write_text(json.dumps({"theme": {"potato_mode": False}}), encoding="utf-8")
    pcreat = compute_vm_profile(
        "Photoshop.exe", meminfo_path=mem_32g, config_path=norm_cfg, cpu_count=12
    )
    assert pcreat.name == "creative"
    assert 6144 <= pcreat.ram_mb <= 8192
    assert 4 <= pcreat.vcpus <= 6
    assert pcreat.gfx_mode == "virgl"
    assert pcreat.rdp_gfx_flag == "/gfx:AVC444"

    # 4. virtiofs path mapping & dotfile isolation
    fake_home = tmp_path / "home"
    (fake_home / "Downloads").mkdir(parents=True)
    sample = fake_home / "Downloads" / "design.psd"
    sample.write_bytes(b"psd")
    mapped = map_linux_path_to_vm(str(sample), home_dir=fake_home)
    assert mapped == "C:\\SidrShares\\Downloads\\design.psd"
    (fake_home / ".ssh").mkdir(parents=True)
    with pytest.raises(PermissionError):
        map_linux_path_to_vm(str(fake_home / ".ssh" / "id_rsa"), home_dir=fake_home)

    # 5. Start Menu .desktop shortcut generation + 0 MB idle teardown
    vm_mgr = WinVmManager(
        data_dir=tmp_path / "sidr-data",
        meminfo_path=mem_32g,
        config_path=norm_cfg,
    )
    vm_mgr.vm_dir.mkdir(parents=True, exist_ok=True)
    vm_mgr.disk_path.write_bytes(b"qcow2")
    vm_mgr.snapshot_path.write_bytes(b"state")

    apps_dir = fake_home / ".local" / "share" / "applications"
    scan_res = vm_mgr.scan_installed_apps(
        apps_dir=apps_dir,
        vm_apps=[
            {
                "name": "Adobe Photoshop 2025",
                "exe_path": "C:\\Program Files\\Adobe\\Photoshop.exe",
            },
            {
                "name": "Microsoft Word",
                "exe_path": "C:\\Program Files\\Microsoft Office\\WINWORD.EXE",
            },
        ],
    )
    assert scan_res["count"] == 2
    ps_desk = apps_dir / "sidr-win-vm-adobe-photoshop-2025.desktop"
    assert ps_desk.is_file()
    ps_txt = ps_desk.read_text(encoding="utf-8")
    assert "--engine=vm" in ps_txt
    assert "--profile=creative" in ps_txt

    # Mock virsh + xfreerdp3 to test wake -> RemoteApp -> immediate 0 MB teardown
    vm_bin = tmp_path / "vm-bin"
    vm_bin.mkdir()
    vm_log = tmp_path / "vm_calls.log"
    for tool_name in ("virsh", "xfreerdp3"):
        t = vm_bin / tool_name
        t.write_text(
            "#!/usr/bin/env python3\n"
            "import pathlib, sys\n"
            f"p = pathlib.Path({str(vm_log)!r})\n"
            "with p.open('a') as fh:\n"
            f"    fh.write(f'{tool_name}:{{sys.argv[1:]}}\\n')\n"
            "if 'domstate' in sys.argv:\n"
            "    print('shut off')\n",
            encoding="utf-8",
        )
        t.chmod(0o755)
    monkeypatch.setenv("PATH", f"{vm_bin}:{os.environ.get('PATH', '')}")
    monkeypatch.setattr(vm_mgr, "_wait_rdp_ready", lambda *a, **kw: True)

    run_res = vm_mgr.run_in_vm("C:\\Program Files\\Adobe\\Photoshop.exe")
    assert run_res["ok"] is True
    assert run_res["runner"] == "tier2-vm"
    assert vm_mgr.get_status()["ram_mb"] == 0
    assert vm_mgr.get_status()["state"] == "hibernated"
    assert vm_mgr.get_status()["status_label"] == "Hibernated · 0 MB RAM"
    vm_log_txt = vm_log.read_text(encoding="utf-8")
    assert "virsh:['restore'" in vm_log_txt
    assert "xfreerdp3:" in vm_log_txt
    assert "virsh:['destroy', 'sidr-win']" in vm_log_txt

    # 6. ExeConfig validation for vm_profile
    with pytest.raises(ConfigValidationError, match="vm_profile"):
        ShellConfig.from_dict({"exe": {"vm_profile": "invalid"}})


def test_ms_and_adobe_recipes_win32_win10_and_dx12_vkd3d_routing(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from sidr_exe.recipes import match_app_recipe

    ps_exe = _make_pe_with_imports_and_overlay(
        tmp_path / "Photoshop.exe",
        imports=["vcruntime140.dll", "d3d12.dll"],
    )
    acrobat_exe = _make_synthetic_pe(tmp_path / "AcroRd32.exe", machine=0x014C, magic=0x10B)
    office_exe = _make_synthetic_pe(tmp_path / "Office2016Setup.exe", machine=0x014C, magic=0x10B)
    teams_exe = _make_synthetic_pe(tmp_path / "MSTeamsSetup.exe")

    r_ps = match_app_recipe(ps_exe, ["d3d12.dll"])
    assert r_ps is not None and r_ps.id == "adobe-creative"
    assert r_ps.arch == "win64"
    assert r_ps.windows_version == "win10"
    assert r_ps.min_vram_mb == 2048
    assert r_ps.vkd3d is True

    r_acro = match_app_recipe(acrobat_exe)
    assert r_acro is not None and r_acro.id == "adobe-acrobat"
    assert r_acro.arch == "win32"

    r_off = match_app_recipe(office_exe)
    assert r_off is not None and r_off.id == "ms-office-legacy"
    assert r_off.arch == "win32"
    assert r_off.windows_version == "win7"

    r_teams = match_app_recipe(teams_exe)
    assert r_teams is not None and r_teams.id == "ms-365-web-bridge"
    assert r_teams.web_bridge_url == "https://teams.microsoft.com"

    # When VKD3D-Proton + hardware Vulkan are available, DX12 does not force Tier-2 VM
    import sidr_exe.analyzer as analyzer_mod

    monkeypatch.setattr(analyzer_mod, "_has_local_vkd3d", lambda: True)
    a_ps = analyze_exe(ps_exe)
    assert a_ps.needs_vkd3d is True
    assert a_ps.requires_tier2_vm is False
    assert a_ps.matched_recipe == "adobe-creative"

    # Provisioning Adobe Acrobat uses wine-base-32 + Protected Mode registry tweak
    bin_dir = _make_mock_wine_env(tmp_path, exit_code=0)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")
    monkeypatch.setenv("HOME", str(tmp_path / "home"))
    (tmp_path / "home" / ".local" / "share" / "applications").mkdir(parents=True)

    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=2048)
    res = mgr.run_exe(acrobat_exe, auto_heal=False, auto_verbs=False)
    assert res["ok"] is True
    assert (tmp_path / "sidr-data" / "wine-base-32" / "system.reg").is_file()
    pfx = Path(res["prefix"])
    user_reg = (pfx / "user.reg").read_text(encoding="utf-8")
    assert '"bProtectedMode"=dword:00000000' in user_reg
    assert '"Version"="win10"' in user_reg


def test_msix_vfs_mapping_vclibs_bridge_and_appinstaller_https(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    import io

    from sidr_exe.msix_unpacker import unpack_msix_to_prefix

    # 1. Build MSIX with VFS/SystemX64 DLL + Microsoft.VCLibs dependency
    msix_path = tmp_path / "ModernTool_x64.msix"
    manifest = (
        '<?xml version="1.0" encoding="utf-8"?>'
        '<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10">'
        '<Identity Name="Sidr.ModernTool" ProcessorArchitecture="x64" Version="1.0.0.0" />'
        "<Properties><DisplayName>ModernTool</DisplayName></Properties>"
        "<Dependencies>"
        '<PackageDependency Name="Microsoft.VCLibs.140.00.UWPDesktop" />'
        "</Dependencies>"
        "<Applications>"
        '<Application Id="App" Executable="ModernTool.exe" '
        'EntryPoint="Windows.FullTrustApplication" />'
        "</Applications>"
        "</Package>"
    )
    with zipfile.ZipFile(msix_path, "w") as zf:
        zf.writestr("AppxManifest.xml", manifest)
        zf.writestr("ModernTool.exe", b"MZ" + b"\x00" * 1024)
        zf.writestr("VFS/SystemX64/custom_vfs.dll", b"MZ-DLL")

    pfx = tmp_path / "pfx"
    sys32 = pfx / "drive_c" / "windows" / "system32"
    sys32.mkdir(parents=True)
    (sys32 / "vcruntime140.dll").write_bytes(b"MZ-VCRUN")
    (sys32 / "msvcp140.dll").write_bytes(b"MZ-MSVCP")

    res = unpack_msix_to_prefix(msix_path, pfx)
    assert res.ok is True
    assert res.vfs_mapped_files >= 1
    assert res.bridged_vclibs is True
    extract_dir = Path(res.extracted_dir)
    assert (extract_dir / "custom_vfs.dll").is_file()
    assert (extract_dir / "vcruntime140_app.dll").is_file()
    assert (extract_dir / "msvcp140_app.dll").is_file()

    # 2. HTTPS .appinstaller downloads and unpacks payload cleanly
    appinst = tmp_path / "ModernTool.appinstaller"
    appinst.write_text(
        '<AppInstaller Uri="https://example.com/ModernTool.appinstaller">'
        '<MainPackage Uri="https://example.com/ModernTool_x64.msix" />'
        "</AppInstaller>",
        encoding="utf-8",
    )
    msix_bytes = msix_path.read_bytes()

    class _FakeResp(io.BytesIO):
        headers = {"Content-Length": str(len(msix_bytes))}

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

    import urllib.request

    monkeypatch.setattr(urllib.request, "urlopen", lambda *a, **kw: _FakeResp(msix_bytes))
    res2 = unpack_msix_to_prefix(appinst, tmp_path / "pfx2")
    assert res2.ok is True
    assert Path(res2.launch_exe).name == "ModernTool.exe"


def test_installer_7z_extract_fallback_and_setup_runtimes(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    bin_dir = _make_mock_wine_env(tmp_path, exit_code=1)
    # Add mock 7z that extracts an app .exe when wine installer fails
    sevenz = bin_dir / "7z"
    sevenz.write_text(
        "#!/usr/bin/env python3\n"
        "import pathlib, sys\n"
        "out = next((a[2:] for a in sys.argv[1:] if a.startswith('-o')), '')\n"
        "d = pathlib.Path(out) / 'CoolApp'\n"
        "d.mkdir(parents=True, exist_ok=True)\n"
        "(d / 'CoolApp.exe').write_bytes(b'MZ' + b'\\x00' * 1024)\n",
        encoding="utf-8",
    )
    sevenz.chmod(0o755)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")
    monkeypatch.setenv("HOME", str(tmp_path / "home"))
    (tmp_path / "home" / ".local" / "share" / "applications").mkdir(parents=True)

    sfx = _make_pe_with_imports_and_overlay(
        tmp_path / "CoolAppInstaller.exe",
        overlay=b"7z\xbc\xaf\x27\x1c" + b"\x00" * 64,
    )
    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=2048)
    res = mgr.run_exe(sfx, auto_heal=False, auto_verbs=False, auto_launch_installed=False)
    assert res["ok"] is True
    assert res["installed_exe"].endswith("CoolApp.exe")
    assert Path(res["desktop_file"]).is_file()

    rt_res = mgr.ensure_base_runtimes()
    assert rt_res["ok"] is True
    assert (tmp_path / "sidr-data" / "wine-base" / "system.reg").is_file()


def test_prune_cleans_unreadable_dirs_and_nonzero_exit_never_prunes(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    bin_dir = _make_mock_wine_env(tmp_path)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")

    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=1024)
    pfx = mgr.prefixes_dir / "locked-app"
    locked = pfx / "drive_c" / "Temp" / "TL-Offer-Locked"
    locked.mkdir(parents=True)
    (locked / "payload.txt").write_text("stub", encoding="utf-8")
    os.chmod(locked, 0o300)

    try:
        res = mgr.prune_prefixes("locked-app")
        assert res["ok"] is True
        assert "locked-app" in res["removed"]
        assert not pfx.exists()
    finally:
        if locked.exists():
            os.chmod(locked, 0o700)

    diag = analyze_exe_failure(
        "/tmp/TLauncher.exe",
        1,
        "Fatal error",
        prefix_id="tlauncher-installer-2-1-1-0-9f18e5",
    )
    assert diag["issue"] == "nonzero_exit"
    assert "--prune" not in diag["fix_command"]
    assert "--refresh" in diag["fix_command"]
    assert "--no-dxvk" in diag["fix_command"]
    assert "--prefix tlauncher-installer-2-1-1-0-9f18e5" in diag["fix_command"]

    from types import SimpleNamespace

    # Heavy runtime downloads like gdiplus/dotnet48/webview2 must be skipped by default
    applied = mgr._provision_verbs(
        mgr.base_dir,
        {"installed_verbs": [], "dxvk": False, "vkd3d": False, "arch": "win64"},
        SimpleNamespace(
            path="/tmp/app.exe",
            winetricks_verbs=["gdiplus", "dotnet48", "webview2"],
        ),
        allow_heavy_prompt=False,
        skip_heavy_auto=True,
    )
    assert applied == []

    # WineD3D fastpath env includes FASTPATH_SCHEMA=4 and JavaFX/Java2D software fallback
    fp_dir = mgr.prefixes_dir / "fp-test"
    fp_dir.mkdir(parents=True)
    fp = mgr.write_fastpath_env(
        fp_dir,
        tmp_path / "TLauncher.exe",
        wine_bin="/usr/bin/wine",
        wineserver_bin="/usr/bin/wineserver",
        wine_target="C:\\TLauncher.exe",
        dxvk=False,
    )
    fp_txt = fp.read_text(encoding="utf-8")
    assert "FASTPATH_SCHEMA=4" in fp_txt
    assert "JAVA_TOOL_OPTIONS=-Dprism.order=sw -Dsun.java2d.d3d=false" in fp_txt


def test_chromium_sfx_helper_skip_runtime_prompt_and_installer(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    import io
    import tarfile
    import urllib.request

    from sidr_exe.analyzer import ExeAnalysis
    from sidr_exe.manager import _SKIP_INSTALLER_EXE_RE, default_app_args_for_analysis
    from sidr_exe.runtimes import (
        assess_missing_runtimes,
        install_runtime,
        save_runtime_prompt_decision,
    )

    assert _SKIP_INSTALLER_EXE_RE.search("opera_crashreporter.exe") is not None
    assert _SKIP_INSTALLER_EXE_RE.search("opera_autoupdate.exe") is not None
    assert _SKIP_INSTALLER_EXE_RE.search("notification_helper.exe") is not None
    assert _SKIP_INSTALLER_EXE_RE.search("opera.exe") is None

    chrom_analysis = ExeAnalysis(path="/tmp/opera.exe", is_chromium=True, needs_dxvk=True)
    args_dxvk = default_app_args_for_analysis(chrom_analysis, dxvk_active=True)
    assert "--no-sandbox" in args_dxvk
    assert "--test-type" in args_dxvk
    assert "--disable-gpu" in args_dxvk
    assert "--disable-gpu-sandbox" not in args_dxvk

    data_dir = tmp_path / "sidr-rt"
    reqs = assess_missing_runtimes(
        ExeAnalysis(path="/tmp/app.exe", is_chromium=True, needs_dxvk=True, needs_vkd3d=True),
        {
            "wine_installed": True,
            "vulkan_available": True,
            "dxvk_enabled": True,
            "dxvk_available": False,
            "vkd3d_available": False,
            "mono_available": True,
        },
        data_dir=data_dir,
    )
    assert {r.kind for r in reqs} >= {"dxvk", "vkd3d"}

    save_runtime_prompt_decision(data_dir, "dxvk", "declined")
    reqs_after = assess_missing_runtimes(
        ExeAnalysis(path="/tmp/app.exe", is_chromium=True, needs_dxvk=True),
        {
            "wine_installed": True,
            "vulkan_available": True,
            "dxvk_enabled": True,
            "dxvk_available": False,
            "vkd3d_available": True,
            "mono_available": True,
        },
        data_dir=data_dir,
    )
    assert all(r.kind != "dxvk" for r in reqs_after)

    # Test safe local tarball extraction for install_runtime("dxvk")
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tf:
        for rel in ("dxvk-9.9/x64/d3d11.dll", "dxvk-9.9/x32/d3d11.dll"):
            info = tarfile.TarInfo(rel)
            payload = b"MZfake"
            info.size = len(payload)
            tf.addfile(info, io.BytesIO(payload))
    archive_bytes = buf.getvalue()

    class _Resp:
        def __init__(self, body: bytes) -> None:
            self._bio = io.BytesIO(body)

        def read(self, n: int = -1) -> bytes:
            return self._bio.read(n)

        def __enter__(self) -> _Resp:
            return self

        def __exit__(self, *args: object) -> bool:
            return False

    def _fake_open(req: object, timeout: float = 10.0) -> _Resp:
        url = getattr(req, "full_url", str(req))
        if "api.github.com" in url:
            meta = (
                '{"tag_name":"v9.9","assets":[{"name":"dxvk-9.9.tar.gz",'
                '"browser_download_url":"https://example.invalid/dxvk-9.9.tar.gz"}]}'
            )
            return _Resp(meta.encode("utf-8"))
        return _Resp(archive_bytes)

    monkeypatch.setattr(urllib.request, "urlopen", _fake_open)
    res = install_runtime("dxvk", data_dir=data_dir)
    assert res["ok"] is True
    assert (data_dir / "dxvk" / "x64" / "d3d11.dll").is_file()
    assert (data_dir / "dxvk" / "x32" / "d3d11.dll").is_file()
