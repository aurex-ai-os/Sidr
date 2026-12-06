"""Tier-2 Low-Resource Hot-Snapshot Seamless Windows Nano-VM engine (0 MB idle RAM)."""

from __future__ import annotations

import contextlib
import json
import os
import re
import shlex
import shutil
import socket
import subprocess
import time
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any

DEFAULT_VM_DOMAIN = "sidr-win"
DEFAULT_DISK_FILENAME = "sidr-win-nano.qcow2"
DEFAULT_SNAPSHOT_FILENAME = "sidr-win-hot.state"
DEFAULT_SNAPSHOT_TAG = "hot-ready"
DEFAULT_RDP_PORT = 3389
DEFAULT_RDP_USER = "sidr"
VM_SHARES: tuple[str, ...] = ("Desktop", "Documents", "Downloads")

_SENSITIVE_DOT_DIRS = frozenset(
    {
        ".ssh",
        ".gnupg",
        ".config",
        ".local",
        ".pki",
        ".mozilla",
        ".thunderbird",
        ".netrc",
        ".aws",
        ".kube",
    }
)

_CREATIVE_EXE_RE = re.compile(
    r"(photoshop|illustrator|premiere|afterfx|lightroom|indesign|adobe|creative[\s_-]*cloud|"
    r"davinci|blender|autocad|solidworks|clipstudio)",
    re.IGNORECASE,
)


@dataclass(slots=True)
class VmResourceProfile:
    """Auto-scaled hardware profile for Nano/Office vs Creative workloads."""

    name: str  # "nano" | "creative"
    host_ram_mb: int
    potato_mode: bool
    ram_mb: int
    max_ram_mb: int
    vcpus: int
    gfx_mode: str  # "rfx" | "virgl"
    rdp_gfx_flag: str  # "/gfx:RFX" | "/gfx:AVC444"
    qemu_display: str

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def read_host_mem_mb(meminfo_path: Path = Path("/proc/meminfo")) -> int:
    """Read MemTotal in MiB from /proc/meminfo (defaults to 8192 if unreadable)."""
    try:
        for line in meminfo_path.read_text(encoding="utf-8", errors="ignore").splitlines():
            if line.startswith("MemTotal:"):
                parts = line.split()
                if len(parts) >= 2:
                    kb = int(parts[1])
                    return max(512, kb // 1024)
    except (OSError, ValueError):
        pass
    return 8192


def read_potato_mode(config_path: Path | None = None) -> bool:
    """Read ConfigStore potato_mode from Sidr config.json."""
    candidates = (
        [config_path]
        if config_path is not None
        else [
            Path.home() / ".config" / "ai-native-shell" / "config.json",
            Path.home() / ".config" / "sidr" / "config.json",
        ]
    )
    for cfg in candidates:
        if cfg.is_file():
            try:
                raw = json.loads(cfg.read_text(encoding="utf-8"))
                theme = raw.get("theme") if isinstance(raw, dict) else None
                if isinstance(theme, dict) and isinstance(theme.get("potato_mode"), bool):
                    return bool(theme["potato_mode"])
            except Exception:
                pass
    return False


def is_creative_exe(exe_path: str | Path) -> bool:
    """Return True when an executable name/path indicates Creative/CAD/DX12 workloads."""
    return bool(_CREATIVE_EXE_RE.search(str(exe_path)))


def compute_vm_profile(
    exe_path: str | Path | None = None,
    *,
    requested_profile: str = "auto",
    meminfo_path: Path = Path("/proc/meminfo"),
    config_path: Path | None = None,
    cpu_count: int | None = None,
) -> VmResourceProfile:
    """Auto-scale VM RAM, vCPUs, and graphics transport from host hardware & workload."""
    host_ram_mb = read_host_mem_mb(meminfo_path)
    potato = read_potato_mode(config_path)
    cpus = max(1, cpu_count if cpu_count is not None else (os.cpu_count() or 2))

    req = (requested_profile or "auto").strip().lower()
    if req not in ("auto", "nano", "creative"):
        req = "auto"

    use_creative = False
    if req == "creative" or (
        req == "auto"
        and not potato
        and host_ram_mb > 8192
        and exe_path is not None
        and is_creative_exe(exe_path)
    ):
        use_creative = True

    if use_creative:
        # Dynamic VirtIO-balloon 6 GB - 8 GB on capable hosts (safely bounded on smaller hosts)
        if host_ram_mb >= 16384:
            ram_mb = 8192
        elif host_ram_mb >= 12288:
            ram_mb = 6144
        else:
            ram_mb = max(2048, min(6144, (host_ram_mb * 60) // 100))
        max_ram_mb = max(ram_mb, min(8192, (host_ram_mb * 70) // 100))
        vcpus = min(6, max(4, cpus // 2)) if cpus >= 4 else cpus
        return VmResourceProfile(
            name="creative",
            host_ram_mb=host_ram_mb,
            potato_mode=potato,
            ram_mb=ram_mb,
            max_ram_mb=max_ram_mb,
            vcpus=vcpus,
            gfx_mode="virgl",
            rdp_gfx_flag="/gfx:AVC444",
            qemu_display="egl-headless,gl=on",
        )

    # Nano / Store / Office / Potato-PC profile: 512-768 MB balloon (1024 MB max), 1-2 vCPUs, RFX
    if potato or host_ram_mb <= 4096:
        ram_mb = 512
        vcpus = 1
    elif host_ram_mb <= 8192:
        ram_mb = 768
        vcpus = min(2, cpus)
    else:
        ram_mb = 768
        vcpus = min(2, cpus)

    return VmResourceProfile(
        name="nano",
        host_ram_mb=host_ram_mb,
        potato_mode=potato,
        ram_mb=ram_mb,
        max_ram_mb=1024,
        vcpus=vcpus,
        gfx_mode="rfx",
        rdp_gfx_flag="/gfx:RFX",
        qemu_display="none",
    )


def find_freerdp_bin() -> str | None:
    """Locate xfreerdp3 (preferred) or xfreerdp binary."""
    for name in ("xfreerdp3", "xfreerdp"):
        found = shutil.which(name)
        if found:
            return found
    return None


def _is_sensitive_dot_path(candidate: Path, home_dir: Path | None = None) -> bool:
    home = (home_dir or Path.home()).resolve()
    try:
        rel = candidate.resolve().relative_to(home)
        parts = rel.parts
    except ValueError:
        parts = candidate.parts
    for part in parts:
        if part in _SENSITIVE_DOT_DIRS or (part.startswith(".") and part not in (".", "..")):
            return True
    return False


def map_linux_path_to_vm(path_arg: str, *, home_dir: Path | None = None) -> str:
    """Map Linux ~/Desktop, ~/Documents, ~/Downloads paths to zero-copy virtiofs guest paths."""
    raw = str(path_arg)
    if not raw:
        return raw
    # Already a Windows path (e.g. C:\Program Files\App\app.exe) or CLI flag
    if re.match(r"^[A-Za-z]:[/\\]", raw) or raw.startswith("\\\\"):
        return raw.replace("/", "\\")
    if raw.startswith("-") and not raw.startswith("./"):
        return raw

    home = (home_dir or Path.home()).resolve()
    expanded = os.path.expanduser(raw)
    if expanded.startswith("/") or raw.startswith(("~", "./", "../")):
        cand = Path(expanded).resolve()
        if _is_sensitive_dot_path(cand, home):
            raise PermissionError(
                f"Blocked access to sensitive Linux dotfile path in Tier-2 VM: {cand}"
            )
        for share in VM_SHARES:
            share_root = (home / share).resolve()
            try:
                rel = cand.relative_to(share_root)
                rel_win = str(rel).replace("/", "\\")
                return (
                    f"C:\\SidrShares\\{share}"
                    if rel_win in ("", ".")
                    else f"C:\\SidrShares\\{share}\\{rel_win}"
                )
            except ValueError:
                continue
        return f"C:\\SidrStage\\{cand.name}"

    return raw


def _hybrid_run_exec() -> str:
    local_bin = Path.home() / ".local" / "bin" / "hybrid-run"
    if local_bin.is_file():
        return str(local_bin)
    repo_bin = Path(__file__).resolve().parents[2] / "bin" / "hybrid-run"
    if repo_bin.is_file():
        return str(repo_bin)
    return "hybrid-run"


class WinVmManager:
    """Manages hot-snapshot Tier-2 Nano-VM wake, RemoteApp streaming, and 0 MB teardown."""

    def __init__(
        self,
        data_dir: Path | None = None,
        *,
        config_path: Path | None = None,
        meminfo_path: Path = Path("/proc/meminfo"),
        domain: str = DEFAULT_VM_DOMAIN,
    ) -> None:
        self.data_dir = (data_dir or (Path.home() / ".local" / "share" / "sidr")).expanduser()
        self.vm_dir = self.data_dir / "vm"
        self.disk_path = self.vm_dir / DEFAULT_DISK_FILENAME
        self.snapshot_path = self.vm_dir / DEFAULT_SNAPSHOT_FILENAME
        self.runtime_dir = self.vm_dir / "run"
        self.config_path = config_path
        self.meminfo_path = meminfo_path
        self.domain = domain

    def probe_capabilities(self) -> dict[str, Any]:
        """Probe host virtualization & FreeRDP dependencies."""
        kvm_path = Path("/dev/kvm")
        kvm_exists = kvm_path.exists()
        kvm_rw = kvm_exists and os.access(kvm_path, os.R_OK | os.W_OK)
        freerdp = find_freerdp_bin()
        return {
            "kvm_exists": kvm_exists,
            "kvm_available": kvm_rw or kvm_exists,
            "kvm_rw": kvm_rw,
            "qemu_installed": shutil.which("qemu-system-x86_64") is not None,
            "qemu_img_installed": shutil.which("qemu-img") is not None,
            "virsh_installed": shutil.which("virsh") is not None,
            "virtiofsd_installed": (
                shutil.which("virtiofsd") is not None
                or Path("/usr/lib/virtiofsd").is_file()
                or Path("/usr/libexec/virtiofsd").is_file()
            ),
            "freerdp_bin": freerdp or "",
            "freerdp_installed": freerdp is not None,
        }

    def is_configured(self) -> bool:
        return self.disk_path.is_file() or self.snapshot_path.is_file()

    def _active_state_path(self) -> Path:
        return self.runtime_dir / "active.json"

    def _qemu_pid_path(self) -> Path:
        return self.runtime_dir / "qemu.pid"

    def _read_active_state(self) -> dict[str, Any]:
        p = self._active_state_path()
        if p.is_file():
            try:
                data = json.loads(p.read_text(encoding="utf-8"))
                if isinstance(data, dict):
                    return data
            except Exception:
                pass
        return {}

    def is_running(self) -> bool:
        pid_file = self._qemu_pid_path()
        if pid_file.is_file():
            try:
                pid = int(pid_file.read_text(encoding="utf-8").strip())
                os.kill(pid, 0)
                return True
            except (OSError, ValueError):
                pid_file.unlink(missing_ok=True)

        virsh = shutil.which("virsh")
        if virsh and self.is_configured():
            with contextlib.suppress(Exception):
                res = subprocess.run(
                    [virsh, "domstate", self.domain],
                    capture_output=True,
                    text=True,
                    timeout=1.0,
                    check=False,
                )
                if res.returncode == 0 and "running" in (res.stdout or "").lower():
                    return True
        return False

    def virtiofs_mounts(self, home_dir: Path | None = None) -> list[dict[str, str]]:
        home = (home_dir or Path.home()).expanduser()
        mounts: list[dict[str, str]] = []
        for share in VM_SHARES:
            tag = f"sidr-{share.lower()}"
            mounts.append(
                {
                    "name": share,
                    "tag": tag,
                    "host_dir": str(home / share),
                    "guest_path": f"C:\\SidrShares\\{share}",
                    "socket_path": str(self.runtime_dir / f"virtiofs-{share.lower()}.sock"),
                }
            )
        return mounts

    def build_virtiofsd_commands(self, home_dir: Path | None = None) -> list[list[str]]:
        vfs_bin = shutil.which("virtiofsd") or "/usr/lib/virtiofsd"
        cmds: list[list[str]] = []
        for m in self.virtiofs_mounts(home_dir):
            cmds.append(
                [
                    vfs_bin,
                    f"--socket-path={m['socket_path']}",
                    f"--shared-dir={m['host_dir']}",
                    "--cache=auto",
                ]
            )
        return cmds

    def build_restore_command(self, profile: VmResourceProfile) -> list[str]:
        virsh = shutil.which("virsh")
        if virsh and self.snapshot_path.is_file():
            return [virsh, "restore", str(self.snapshot_path)]

        qemu = shutil.which("qemu-system-x86_64") or "qemu-system-x86_64"
        cmd = [
            qemu,
            "-name",
            self.domain,
            "-machine",
            "q35,accel=kvm" if Path("/dev/kvm").exists() else "q35",
            "-m",
            f"{profile.ram_mb},slots=2,maxmem={profile.max_ram_mb}M",
            "-smp",
            str(profile.vcpus),
            "-device",
            "virtio-balloon-pci,id=balloon0",
            "-object",
            f"memory-backend-memfd,id=mem,size={profile.ram_mb}M,share=on",
            "-numa",
            "node,memdev=mem",
            "-drive",
            f"file={self.disk_path},if=virtio,format=qcow2,discard=unmap",
            "-nic",
            f"user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:{DEFAULT_RDP_PORT}-:{DEFAULT_RDP_PORT}",
            "-pidfile",
            str(self._qemu_pid_path()),
        ]
        if self.disk_path.is_file() and not self.snapshot_path.is_file():
            cmd.extend(["-loadvm", DEFAULT_SNAPSHOT_TAG])
        if profile.gfx_mode == "virgl":
            cmd.extend(["-device", "virtio-vga-gl", "-display", profile.qemu_display])
        else:
            cmd.extend(["-vga", "std", "-display", "none"])
        for idx, m in enumerate(self.virtiofs_mounts()):
            cmd.extend(
                [
                    "-chardev",
                    f"socket,id=vfs{idx},path={m['socket_path']}",
                    "-device",
                    f"vhost-user-fs-pci,queue-size=1024,chardev=vfs{idx},tag={m['tag']}",
                ]
            )
        return cmd

    def build_balloon_commands(self, profile: VmResourceProfile) -> list[list[str]]:
        virsh = shutil.which("virsh") or "virsh"
        return [
            [virsh, "setmem", self.domain, f"{profile.ram_mb * 1024}", "--live"],
            [virsh, "setvcpus", self.domain, str(profile.vcpus), "--live"],
        ]

    def build_teardown_command(self) -> list[str]:
        virsh = shutil.which("virsh") or "virsh"
        return [virsh, "destroy", self.domain]

    def build_freerdp_command(
        self,
        app_program: str,
        app_args: list[str] | None = None,
        *,
        profile: VmResourceProfile,
        host: str = "127.0.0.1",
        port: int = DEFAULT_RDP_PORT,
        user: str = DEFAULT_RDP_USER,
    ) -> list[str]:
        freerdp = find_freerdp_bin() or "xfreerdp3"
        cmd = [
            freerdp,
            f"/v:{host}:{port}",
            f"/u:{user}",
            f"/app:program:{app_program}",
            "/clipboard",
            "/sound:sys:pipewire",
            "/cert:ignore",
            "/dynamic-resolution",
            "-decorations",
            profile.rdp_gfx_flag,
        ]
        if app_args:
            joined = " ".join(shlex.quote(a) for a in app_args)
            cmd.append(f"/app:cmd:{joined}")
        return cmd

    def _wait_rdp_ready(self, host: str = "127.0.0.1", port: int = DEFAULT_RDP_PORT) -> bool:
        deadline = time.monotonic() + 8.0
        while time.monotonic() < deadline:
            with contextlib.suppress(OSError), socket.create_connection((host, port), timeout=0.5):
                return True
            time.sleep(0.25)
        return False

    def wake_vm(
        self,
        *,
        requested_profile: str = "auto",
        exe_path: str | Path | None = None,
        wait_rdp: bool = True,
    ) -> dict[str, Any]:
        """Restore the pre-warmed post-login snapshot and scale VirtIO-balloon RAM."""
        if not self.is_configured():
            return {
                "ok": False,
                "state": "not_configured",
                "ram_mb": 0,
                "error": (
                    "Tier-2 VM image not configured. Run scripts/setup-winapps-vm.sh --install."
                ),
            }

        profile = compute_vm_profile(
            exe_path,
            requested_profile=requested_profile,
            meminfo_path=self.meminfo_path,
            config_path=self.config_path,
        )
        self.runtime_dir.mkdir(parents=True, exist_ok=True)
        restore_cmd = self.build_restore_command(profile)

        if not self.is_running():
            if Path(restore_cmd[0]).name == "virsh":
                res = subprocess.run(
                    restore_cmd,
                    capture_output=True,
                    text=True,
                    timeout=30.0,
                    check=False,
                )
                if res.returncode != 0:
                    return {
                        "ok": False,
                        "state": "hibernated",
                        "ram_mb": 0,
                        "error": (res.stderr or res.stdout or "virsh restore failed").strip(),
                    }
                for bcmd in self.build_balloon_commands(profile):
                    with contextlib.suppress(Exception):
                        subprocess.run(bcmd, capture_output=True, timeout=5.0, check=False)
            else:
                # Start virtiofsd shares + QEMU background daemon
                for vcmd in self.build_virtiofsd_commands():
                    if Path(vcmd[0]).exists() or shutil.which(vcmd[0]):
                        with contextlib.suppress(Exception):
                            subprocess.Popen(
                                vcmd,
                                stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL,
                                start_new_session=True,
                            )
                proc = subprocess.Popen(
                    restore_cmd,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                self._qemu_pid_path().write_text(str(proc.pid), encoding="utf-8")

            if wait_rdp:
                self._wait_rdp_ready()

        state_obj = {
            "state": "running",
            "profile": profile.name,
            "ram_mb": profile.ram_mb,
            "vcpus": profile.vcpus,
            "started_at": time.time(),
        }
        self._active_state_path().write_text(json.dumps(state_obj), encoding="utf-8")
        return {"ok": True, **state_obj, "status_label": "Running"}

    def teardown_vm(self) -> dict[str, Any]:
        """Destroy active Tier-2 VM immediately so idle RAM returns to 0 MB."""
        virsh = shutil.which("virsh")
        if virsh and self.is_configured():
            with contextlib.suppress(Exception):
                subprocess.run(
                    self.build_teardown_command(),
                    capture_output=True,
                    timeout=5.0,
                    check=False,
                )

        pid_file = self._qemu_pid_path()
        if pid_file.is_file():
            with contextlib.suppress(OSError, ValueError):
                pid = int(pid_file.read_text(encoding="utf-8").strip())
                os.kill(pid, 15)
            pid_file.unlink(missing_ok=True)

        self._active_state_path().unlink(missing_ok=True)
        configured = self.is_configured()
        return {
            "ok": True,
            "state": "hibernated" if configured else "not_configured",
            "status_label": "Hibernated · 0 MB RAM" if configured else "Not Configured",
            "ram_mb": 0,
        }

    def run_in_vm(
        self,
        exe_path: str | Path,
        app_args: list[str] | None = None,
        *,
        requested_profile: str = "auto",
    ) -> dict[str, Any]:
        """Wake VM from hot snapshot, stream borderless RemoteApp, and tear down to 0 MB."""
        if not self.is_configured():
            return {
                "ok": False,
                "exit_code": 1,
                "runner": "tier2-vm",
                "error": (
                    "Tier-2 Seamless Windows VM is not configured. "
                    "Run scripts/setup-winapps-vm.sh --install."
                ),
            }

        freerdp = find_freerdp_bin()
        if not freerdp:
            return {
                "ok": False,
                "exit_code": 127,
                "runner": "tier2-vm",
                "error": "FreeRDP (xfreerdp3/xfreerdp) is missing for RemoteApp streaming.",
            }

        profile = compute_vm_profile(
            exe_path,
            requested_profile=requested_profile,
            meminfo_path=self.meminfo_path,
            config_path=self.config_path,
        )
        try:
            vm_target = map_linux_path_to_vm(str(exe_path))
            vm_args = [map_linux_path_to_vm(a) for a in (app_args or [])]
        except PermissionError as exc:
            return {"ok": False, "exit_code": 13, "runner": "tier2-vm", "error": str(exc)}

        sessions_dir = self.runtime_dir / "sessions"
        sessions_dir.mkdir(parents=True, exist_ok=True)
        session_file = sessions_dir / f"{os.getpid()}-{time.monotonic_ns()}.lock"
        session_file.write_text(vm_target, encoding="utf-8")

        try:
            wake_res = self.wake_vm(requested_profile=profile.name, exe_path=exe_path)
            if not wake_res.get("ok"):
                return {
                    "ok": False,
                    "exit_code": 1,
                    "runner": "tier2-vm",
                    "error": str(wake_res.get("error") or "Failed to wake Tier-2 VM"),
                }

            rdp_cmd = self.build_freerdp_command(vm_target, vm_args, profile=profile)
            proc = subprocess.run(rdp_cmd, check=False)
            return {
                "ok": proc.returncode == 0,
                "exit_code": int(proc.returncode),
                "runner": "tier2-vm",
                "profile": profile.to_dict(),
                "vm_target": vm_target,
                "rdp_command": rdp_cmd,
            }
        finally:
            session_file.unlink(missing_ok=True)
            remaining = [p for p in sessions_dir.iterdir() if p.is_file()]
            if not remaining:
                self.teardown_vm()

    def scan_installed_apps(
        self,
        *,
        apps_dir: Path | None = None,
        vm_apps: list[dict[str, str]] | None = None,
    ) -> dict[str, Any]:
        """Generate sidr-win-vm-*.desktop entries for installed VM Start Menu apps."""
        target_apps_dir = apps_dir or (Path.home() / ".local" / "share" / "applications")
        target_apps_dir.mkdir(parents=True, exist_ok=True)

        entries: list[dict[str, str]] = []
        if vm_apps is not None:
            entries = vm_apps
        else:
            manifest = self.vm_dir / "vm-apps.json"
            if manifest.is_file():
                with contextlib.suppress(Exception):
                    loaded = json.loads(manifest.read_text(encoding="utf-8"))
                    if isinstance(loaded, list):
                        entries = [e for e in loaded if isinstance(e, dict)]

        hrun = _hybrid_run_exec()
        created: list[str] = []
        expected_names: set[str] = set()

        for item in entries:
            name = str(item.get("name") or "").strip()
            win_path = str(item.get("exe_path") or item.get("path") or "").strip()
            if not name or not win_path:
                continue
            slug = re.sub(r"[^a-z0-9_-]+", "-", name.lower()).strip("-") or "vm-app"
            desk_name = f"sidr-win-vm-{slug}.desktop"
            expected_names.add(desk_name)
            desk_path = target_apps_dir / desk_name
            profile_flag = (
                " --profile=creative" if is_creative_exe(name) or is_creative_exe(win_path) else ""
            )
            icon_val = str(item.get("icon") or "application-x-ms-dos-executable")
            content = "\n".join(
                [
                    "[Desktop Entry]",
                    "Type=Application",
                    f"Name={name}",
                    "Comment=Seamless Windows VM App (0 MB idle RAM)",
                    f"Exec={shlex.quote(hrun)} --engine=vm{profile_flag} {shlex.quote(win_path)}",
                    f"Icon={icon_val}",
                    "Terminal=false",
                    "Categories=Utility;X-Sidr-Windows-VM;",
                    f"Keywords=windows;vm;{name};exe;",
                    "X-Sidr-Engine=vm",
                    "",
                ]
            )
            desk_path.write_text(content, encoding="utf-8")
            created.append(str(desk_path))

        # Remove stale VM desktop launchers if manifest was updated
        if vm_apps is not None or (self.vm_dir / "vm-apps.json").is_file():
            for existing in target_apps_dir.glob("sidr-win-vm-*.desktop"):
                if existing.name not in expected_names:
                    existing.unlink(missing_ok=True)

        return {"ok": True, "count": len(created), "desktop_files": created}

    def get_status(self, *, requested_profile: str = "auto") -> dict[str, Any]:
        caps = self.probe_capabilities()
        configured = self.is_configured()
        running = self.is_running()
        active = self._read_active_state()
        rec_profile = compute_vm_profile(
            requested_profile=requested_profile,
            meminfo_path=self.meminfo_path,
            config_path=self.config_path,
        )

        if not configured:
            state = "not_configured"
            status_label = "Not Configured"
            ram_mb = 0
        elif running:
            state = "running"
            status_label = "Running"
            ram_mb = int(active.get("ram_mb") or rec_profile.ram_mb)
        else:
            state = "hibernated"
            status_label = "Hibernated · 0 MB RAM"
            ram_mb = 0

        disk_bytes = self.disk_path.stat().st_size if self.disk_path.is_file() else 0
        apps_dir = Path.home() / ".local" / "share" / "applications"
        vm_apps_count = (
            len(list(apps_dir.glob("sidr-win-vm-*.desktop"))) if apps_dir.is_dir() else 0
        )

        return {
            "ok": True,
            "configured": configured,
            "state": state,
            "status_label": status_label,
            "ram_mb": ram_mb,
            "profile": str(active.get("profile") or rec_profile.name),
            "recommended_profile": rec_profile.to_dict(),
            "disk_path": str(self.disk_path),
            "disk_mb": round(disk_bytes / (1024 * 1024), 1),
            "snapshot_path": str(self.snapshot_path),
            "snapshot_exists": self.snapshot_path.is_file(),
            "virtiofs_shares": self.virtiofs_mounts(),
            "vm_apps_count": vm_apps_count,
            **caps,
        }
