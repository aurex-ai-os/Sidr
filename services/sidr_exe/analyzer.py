"""Zero-AI deterministic static PE header, import table, and overlay/installer analyzer."""

from __future__ import annotations

import contextlib
import hashlib
import shutil
import struct
import zipfile
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any, BinaryIO

from .recipes import match_app_recipe, suggest_web_bridge_url

# Deterministic DLL -> winetricks verb mapping (no network AI calls)
IMPORT_DLL_VERB_MAP: dict[str, list[str]] = {
    "vcruntime140.dll": ["vcrun2022"],
    "vcruntime140_1.dll": ["vcrun2022"],
    "msvcp140.dll": ["vcrun2022"],
    "msvcp140_1.dll": ["vcrun2022"],
    "msvcp140_2.dll": ["vcrun2022"],
    "concrt140.dll": ["vcrun2022"],
    "vcomp140.dll": ["vcrun2022"],
    "ucrtbase.dll": ["vcrun2022"],
    "api-ms-win-crt-runtime-l1-1-0.dll": ["vcrun2022"],
    "mfc140u.dll": ["vcrun2022"],
    "mfc140.dll": ["vcrun2022"],
    "vcruntime120.dll": ["vcrun2013"],
    "msvcr120.dll": ["vcrun2013"],
    "msvcp120.dll": ["vcrun2013"],
    "msvcr100.dll": ["vcrun2010"],
    "msvcp100.dll": ["vcrun2010"],
    "d3d9.dll": ["dxvk"],
    "d3d10core.dll": ["dxvk"],
    "d3d11.dll": ["dxvk"],
    "dxgi.dll": ["dxvk"],
    "d3dx9_43.dll": ["d3dx9"],
    "d3dx9_42.dll": ["d3dx9"],
    "d3dcompiler_47.dll": ["d3dcompiler_47"],
    "d3dcompiler_43.dll": ["d3dcompiler_43"],
    "d3dx10_43.dll": ["d3dcompiler_43"],
    "d3dx11_43.dll": ["d3dcompiler_47"],
    "xinput1_3.dll": ["xinput"],
    "xaudio2_7.dll": ["xact"],
    "gdiplus.dll": ["gdiplus", "corefonts"],
    "dwrite.dll": ["corefonts"],
    "usp10.dll": ["corefonts"],
    "msxml3.dll": ["msxml3"],
    "msxml6.dll": ["msxml6"],
    "riched20.dll": ["riched20"],
    "webview2loader.dll": ["vcrun2022", "webview2"],
    "mscoree.dll": ["dotnet48"],
}

_TIER2_CREATIVE_DLLS = frozenset({"d3d12.dll", "d3d12core.dll"})
_TIER2_UWP_DLLS = frozenset({"windows.ui.xaml.dll", "twinapi.appcore.dll", "coremessaging.dll"})

VERB_ESTIMATED_MB: dict[str, int] = {
    "vcrun2022": 45,
    "vcrun2013": 25,
    "vcrun2010": 20,
    "dxvk": 0,
    "d3dx9": 35,
    "d3dcompiler_47": 8,
    "d3dcompiler_43": 8,
    "xinput": 5,
    "xact": 15,
    "gdiplus": 10,
    "corefonts": 15,
    "msxml3": 4,
    "msxml6": 6,
    "atmlib": 3,
    "riched20": 4,
    "usp10": 3,
    "webview2": 140,
    "dotnet48": 450,
}

_MACHINE_MAP: dict[int, str] = {
    0x014C: "x86",
    0x8664: "x86_64",
    0xAA64: "arm64",
    0x01C4: "armv7",
}

_SUBSYSTEM_MAP: dict[int, str] = {
    1: "native",
    2: "gui",
    3: "cui",
    9: "wince",
    10: "efi",
}

_OLE_MAGIC = b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1"
_INNO_SIGS = (
    b"Inno Setup Setup Data",
    b"Inno Setup Messages",
    b"JR.Inno.Setup",
)
_NSIS_SIGS = (
    b"NullsoftInst",
    b"Nullsoft.NSIS",
)
_JAVA_WRAPPER_SIGS = (
    b"Launch4j",
    b"net.sf.launch4j",
    b"JSmooth",
    b"org/tlauncher",
    b"META-INF/MANIFEST.MF",
)


@dataclass(slots=True)
class _PESection:
    name: str
    virtual_size: int
    virtual_address: int
    raw_size: int
    raw_offset: int


@dataclass(slots=True)
class ExeAnalysis:
    """Deterministic static analysis result for a Windows .exe or .msi binary."""

    path: str
    valid_pe: bool = False
    is_msi: bool = False
    arch: str = "unknown"
    pe_format: str = "unknown"
    subsystem: str = "unknown"
    is_dll: bool = False
    installer_type: str = ""  # "" | "inno" | "nsis" | "msi" | "msix"
    is_installer: bool = False
    is_msix_or_store_stub: bool = False
    msix_kind: str = ""  # "" | "msix" | "msixbundle" | "appx" | "appinstaller" | "store-stub"
    requires_tier2_vm: bool = False
    tier2_reason: str = ""
    is_java_wrapper: bool = False
    java_wrapper_kind: str = ""  # "" | "launch4j" | "jsmooth" | "jar-overlay"
    has_jar_overlay: bool = False
    native_java_available: bool = False
    is_electron_asar: bool = False
    is_chromium: bool = False
    is_7z_sfx: bool = False
    overlay_offset: int = 0
    overlay_size: int = 0
    imports: list[str] = field(default_factory=list)
    needs_dxvk: bool = False
    needs_vkd3d: bool = False
    needs_dotnet: bool = False
    has_net_framework: bool = False
    matched_recipe: str = ""
    recipe_arch: str = ""
    web_bridge_url: str = ""
    winetricks_verbs: list[str] = field(default_factory=list)
    estimated_runtime_mb: int = 0

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def _rva_to_offset(rva: int, sections: list[_PESection]) -> int | None:
    if rva <= 0:
        return None
    for sec in sections:
        span = max(sec.virtual_size, sec.raw_size)
        if sec.virtual_address <= rva < sec.virtual_address + span:
            off = sec.raw_offset + (rva - sec.virtual_address)
            return off if off >= 0 else None
    return None


def _read_cstr(fh: BinaryIO, offset: int, max_len: int = 128) -> str:
    fh.seek(offset)
    raw = fh.read(max_len)
    end = raw.find(b"\x00")
    if end != -1:
        raw = raw[:end]
    return raw.decode("ascii", errors="ignore").strip()


def _map_imports(imports: list[str]) -> tuple[list[str], bool, bool]:
    verbs: list[str] = []
    needs_dxvk = False
    needs_dotnet = False
    for dll in imports:
        low = dll.lower()
        mapped = IMPORT_DLL_VERB_MAP.get(low)
        if not mapped and low.startswith("d3dx9_"):
            mapped = ["d3dx9"]
        if not mapped:
            continue
        for verb in mapped:
            if verb == "dxvk":
                needs_dxvk = True
            if verb == "dotnet48":
                needs_dotnet = True
            if verb not in verbs:
                verbs.append(verb)
    return verbs, needs_dxvk, needs_dotnet


def _has_local_vkd3d() -> bool:
    """Return True when VKD3D-Proton DLLs and at least one hardware Vulkan ICD exist."""
    icd_dirs = (
        Path("/usr/share/vulkan/icd.d"),
        Path("/etc/vulkan/icd.d"),
        Path.home() / ".local/share/vulkan/icd.d",
    )
    has_hw_vk = any(
        d.is_dir()
        and any(
            "lvp" not in p.name.lower() and "swiftshader" not in p.name.lower()
            for p in d.glob("*.json")
        )
        for d in icd_dirs
    )
    if not has_hw_vk:
        return False
    vkd3d_dirs = (
        Path.home() / ".local/share/sidr/vkd3d",
        Path("/usr/share/vkd3d-proton"),
        Path("/usr/lib/vkd3d-proton"),
        Path("/usr/share/wine/vkd3d-proton"),
    )
    for root in vkd3d_dirs:
        if not root.is_dir():
            continue
        for sub in ("x64", "lib64", "64", "x86", "x32", "lib32"):
            if (root / sub / "d3d12.dll").is_file():
                return True
    return False


def _scan_chunks_for_markers(chunks: list[bytes]) -> tuple[str, str, bool, bool]:
    installer = ""
    java_kind = ""
    is_7z_sfx = False
    is_electron = False
    for chunk in chunks:
        if not installer:
            if any(sig in chunk for sig in _INNO_SIGS):
                installer = "inno"
            elif any(sig in chunk for sig in _NSIS_SIGS):
                installer = "nsis"
        if not java_kind:
            if b"Launch4j" in chunk or b"net.sf.launch4j" in chunk:
                java_kind = "launch4j"
            elif b"JSmooth" in chunk:
                java_kind = "jsmooth"
            elif any(sig in chunk for sig in _JAVA_WRAPPER_SIGS):
                java_kind = "jar-overlay"
        if not is_7z_sfx and (b"7z\xbc\xaf\x27\x1c" in chunk or b"7-Zip SFX" in chunk):
            is_7z_sfx = True
        if not is_electron and (b"app.asar" in chunk or b"Electron/" in chunk):
            is_electron = True
    return installer, java_kind, is_7z_sfx, is_electron


_CHROMIUM_MARKERS = frozenset({
    "libegl.dll",
    "libglesv2.dll",
    "chrome_elf.dll",
    "opera_elf.dll",
    "opera_browser.dll",
    "libcef.dll",
    "cef_sandbox.dll",
    "opera.exe",
    "chrome.exe",
    "msedge.exe",
    "brave.exe",
    "electron.exe",
})


def _inspect_7z_sfx_members(path: Path) -> list[str]:
    """Quickly list filenames inside a 7z SFX archive without extracting payload."""
    sevenz = shutil.which("7z")
    if not sevenz:
        return []
    import subprocess

    try:
        res = subprocess.run(
            [sevenz, "l", "-ba", str(path)],
            capture_output=True,
            text=True,
            timeout=2.5,
            check=False,
        )
        if res.returncode != 0:
            return []
        names: list[str] = []
        for ln in res.stdout.splitlines():
            parts = ln.split()
            if parts:
                names.append(parts[-1].rsplit("/", 1)[-1].rsplit("\\", 1)[-1].lower())
        return names
    except Exception:
        return []


def analyze_exe(target: str | Path) -> ExeAnalysis:
    """Inspect PE headers, import DLLs, and overlay/resource markers in <10 ms."""
    p = Path(target)
    res = ExeAnalysis(
        path=str(p),
        native_java_available=shutil.which("java") is not None,
    )
    if not p.is_file():
        return res

    try:
        file_size = p.stat().st_size
    except OSError:
        return res

    try:
        from .msix_unpacker import detect_msix_stub

        stub_info = detect_msix_stub(p)
        if stub_info.get("is_msix_or_store_stub"):
            res.is_msix_or_store_stub = True
            res.msix_kind = str(stub_info.get("kind") or "msix")
    except Exception:
        stub_info = {}

    if p.suffix.lower() in (".msix", ".msixbundle", ".appx", ".appxbundle", ".appinstaller"):
        res.is_installer = True
        res.installer_type = "msix"
        return res

    try:
        with p.open("rb") as fh:
            head = fh.read(min(65536, file_size))
            if p.suffix.lower() == ".msi" or head.startswith(_OLE_MAGIC):
                res.is_msi = True
                res.installer_type = "msi"
                res.is_installer = True
                return res

            if len(head) < 64 or head[:2] != b"MZ":
                return res

            pe_off = struct.unpack_from("<I", head, 0x3C)[0]
            if pe_off + 24 > file_size:
                return res

            fh.seek(pe_off)
            if fh.read(4) != b"PE\x00\x00":
                return res

            coff = fh.read(20)
            if len(coff) < 20:
                return res
            machine, num_sec, _ts, _sym, _nsym, opt_size, chars = struct.unpack("<HHIIIHH", coff)
            res.valid_pe = True
            res.arch = _MACHINE_MAP.get(machine, f"0x{machine:04x}")
            res.is_dll = bool(chars & 0x2000)

            opt_off = pe_off + 24
            fh.seek(opt_off)
            opt = fh.read(min(opt_size, 256))
            import_rva = 0
            clr_rva = 0

            if len(opt) >= 24:
                magic = struct.unpack_from("<H", opt, 0)[0]
                is_pe32_plus = magic == 0x20B
                res.pe_format = (
                    "PE32+" if is_pe32_plus else ("PE32" if magic == 0x10B else "unknown")
                )
                if len(opt) >= 70:
                    sub_id = struct.unpack_from("<H", opt, 68)[0]
                    res.subsystem = _SUBSYSTEM_MAP.get(sub_id, f"sub_{sub_id}")

                dd_base = 112 if is_pe32_plus else 96
                if len(opt) >= dd_base + 16:
                    import_rva = struct.unpack_from("<I", opt, dd_base + 8)[0]
                if len(opt) >= dd_base + 15 * 8:
                    clr_rva = struct.unpack_from("<I", opt, dd_base + 14 * 8)[0]

            # Parse section headers
            sec_off = opt_off + opt_size
            sections: list[_PESection] = []
            max_raw_end = sec_off + (min(num_sec, 64) * 40)
            fh.seek(sec_off)
            sec_blob = fh.read(min(num_sec, 64) * 40)
            for idx in range(len(sec_blob) // 40):
                raw_sec = sec_blob[idx * 40 : (idx + 1) * 40]
                name_bytes, v_sz, v_addr, r_sz, r_off = struct.unpack_from("<8sIIII", raw_sec, 0)
                sec_name = name_bytes.split(b"\x00", 1)[0].decode("ascii", errors="ignore")
                sections.append(
                    _PESection(
                        name=sec_name,
                        virtual_size=v_sz,
                        virtual_address=v_addr,
                        raw_size=r_sz,
                        raw_offset=r_off,
                    )
                )
                if r_off > 0 and r_sz > 0:
                    max_raw_end = max(max_raw_end, r_off + r_sz)

            if 0 < max_raw_end < file_size:
                res.overlay_offset = max_raw_end
                res.overlay_size = file_size - max_raw_end

            # Parse PE Import Directory DLL names
            imports: list[str] = []
            seen_imp: set[str] = set()
            imp_file_off = _rva_to_offset(import_rva, sections)
            if imp_file_off is not None and imp_file_off + 20 <= file_size:
                for idx in range(256):
                    desc_off = imp_file_off + idx * 20
                    if desc_off + 20 > file_size:
                        break
                    fh.seek(desc_off)
                    desc = fh.read(20)
                    if len(desc) < 20:
                        break
                    oft, _td, _fc, name_rva, ft = struct.unpack("<IIIII", desc)
                    if oft == 0 and name_rva == 0 and ft == 0:
                        break
                    name_off = _rva_to_offset(name_rva, sections)
                    if name_off is not None and name_off < file_size:
                        dll_name = _read_cstr(fh, name_off)
                        if dll_name and dll_name.lower() not in seen_imp:
                            seen_imp.add(dll_name.lower())
                            imports.append(dll_name)

            if clr_rva > 0 and "mscoree.dll" not in seen_imp:
                imports.append("mscoree.dll")
                seen_imp.add("mscoree.dll")

            res.imports = imports
            verbs, needs_dxvk, needs_dotnet = _map_imports(imports)
            res.winetricks_verbs = verbs
            res.needs_dxvk = needs_dxvk
            res.needs_dotnet = needs_dotnet
            res.has_net_framework = needs_dotnet

            low_imports = {i.lower() for i in imports}
            if low_imports & _TIER2_CREATIVE_DLLS:
                res.needs_vkd3d = True
                if not _has_local_vkd3d():
                    res.requires_tier2_vm = True
                    res.tier2_reason = (
                        "DirectX 12 runtime required (install vkd3d-proton for ISO-free GPU run)"
                    )
            elif low_imports & _TIER2_UWP_DLLS:
                res.requires_tier2_vm = True
                res.tier2_reason = "Windows UWP / WinRT kernel services required"

            # Collect bounded signature chunks (header + .rsrc + overlay head + file tail)
            chunks: list[bytes] = [head]
            for sec in sections:
                if (
                    sec.name in (".rsrc", ".rdata", ".data")
                    and sec.raw_offset > 0
                    and sec.raw_size > 0
                ):
                    fh.seek(sec.raw_offset)
                    chunks.append(fh.read(min(sec.raw_size, 524288)))

            overlay_head = b""
            if res.overlay_offset > 0 and res.overlay_size > 0:
                fh.seek(res.overlay_offset)
                overlay_head = fh.read(min(res.overlay_size, 524288))
                chunks.append(overlay_head)

            if file_size > 65536:
                fh.seek(max(0, file_size - 65536))
                chunks.append(fh.read(65536))

            installer, java_kind, is_7z_sfx, is_electron = _scan_chunks_for_markers(chunks)
            if not installer and is_7z_sfx:
                installer = "7z-sfx"
            res.installer_type = installer
            res.is_installer = bool(installer)
            res.is_7z_sfx = is_7z_sfx
            res.is_electron_asar = is_electron or (p.parent / "resources" / "app.asar").is_file()

            sfx_members = _inspect_7z_sfx_members(p) if is_7z_sfx else []
            if "app.asar" in sfx_members or "electron.exe" in sfx_members:
                res.is_electron_asar = True
            sibling_low = set()
            with contextlib.suppress(OSError):
                sibling_low = {c.name.lower() for c in p.parent.iterdir()}
            if (
                (low_imports & _CHROMIUM_MARKERS)
                or (sibling_low & _CHROMIUM_MARKERS)
                or (set(sfx_members) & _CHROMIUM_MARKERS)
                or res.is_electron_asar
                or p.name.lower() in ("opera.exe", "chrome.exe", "msedge.exe", "brave.exe")
            ):
                res.is_chromium = True
                res.needs_dxvk = True
            if "d3d12.dll" in sfx_members or "d3d12core.dll" in sfx_members:
                res.needs_vkd3d = True
            if "mscoree.dll" in sfx_members:
                res.needs_dotnet = True

            if overlay_head.startswith(b"PK\x03\x04"):
                res.has_jar_overlay = True
                if not java_kind:
                    java_kind = "jar-overlay"
            elif b"PK\x03\x04" in overlay_head and b"META-INF/" in overlay_head:
                res.has_jar_overlay = True
                if not java_kind:
                    java_kind = "launch4j"

            if java_kind:
                res.is_java_wrapper = True
                res.java_wrapper_kind = java_kind

            recipe = match_app_recipe(p, imports)
            if recipe is not None:
                res.matched_recipe = recipe.id
                res.recipe_arch = recipe.arch
                res.web_bridge_url = recipe.web_bridge_url or suggest_web_bridge_url(p)
                if recipe.vkd3d:
                    res.needs_vkd3d = True
            else:
                res.web_bridge_url = suggest_web_bridge_url(p)

            est_mb = sum(VERB_ESTIMATED_MB.get(v, 10) for v in res.winetricks_verbs)
            res.estimated_runtime_mb = est_mb
    except OSError:
        return res

    return res


def extract_jar_overlay(exe_path: Path, cache_dir: Path) -> Path | None:
    """Extract embedded ZIP/JAR overlay from a Launch4j/JSmooth .exe if valid."""
    analysis = analyze_exe(exe_path)
    if not analysis.has_jar_overlay or analysis.overlay_offset <= 0:
        return None

    try:
        with exe_path.open("rb") as fh:
            fh.seek(analysis.overlay_offset)
            data = fh.read()
        pk_idx = data.find(b"PK\x03\x04")
        if pk_idx < 0:
            return None
        jar_bytes = data[pk_idx:]
        digest = hashlib.sha256(jar_bytes[:4096] + str(len(jar_bytes)).encode()).hexdigest()[:12]
        cache_dir.mkdir(parents=True, exist_ok=True)
        jar_path = cache_dir / f"{exe_path.stem.lower()}-{digest}.jar"
        if not jar_path.is_file() or jar_path.stat().st_size != len(jar_bytes):
            jar_path.write_bytes(jar_bytes)
        with zipfile.ZipFile(jar_path, "r") as zf:
            names = zf.namelist()
            if not any(n.endswith(".class") or n == "META-INF/MANIFEST.MF" for n in names):
                jar_path.unlink(missing_ok=True)
                return None
        return jar_path
    except Exception:
        return None
