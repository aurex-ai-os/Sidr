"""Tier-1.5 Zero-VM MSIX / AppX / AppInstaller unpacker and Store-stub detector."""

from __future__ import annotations

import contextlib
import hashlib
import os
import re
import shutil
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
import zipfile
from dataclasses import asdict, dataclass, field
from pathlib import Path, PurePosixPath
from typing import Any

DEFAULT_UNPACK_CAP_BYTES = 1024 * 1024 * 1024  # 1024 MB ceiling

_STORE_STUB_MARKERS: tuple[bytes, ...] = (
    b"ms-windows-store:",
    b"Windows.ApplicationModel",
    b"AppInstaller",
    b".appinstaller",
    b".msixbundle",
    b".appxbundle",
    b"AppxManifest.xml",
    b"AppxBundleManifest.xml",
    b"WhatsApp Installer",
    b"Microsoft.DesktopAppInstaller",
)

_UWP_CORE_MARKERS: tuple[bytes, ...] = (
    b"Windows.UI.Xaml",
    b"twinapi.appcore.dll",
    b"CoreMessaging.dll",
)

_MSIX_SUFFIXES = frozenset({".msix", ".msixbundle", ".appx", ".appxbundle", ".appinstaller"})
_SKIP_INNER_EXE_RE = re.compile(
    r"(^unins|uninstall|crashpad|elevate|helper|update|updater|vc_redist)",
    re.IGNORECASE,
)


@dataclass(slots=True)
class MsixUnpackResult:
    """Outcome of Tier-1.5 zero-VM MSIX/AppX/AppInstaller unpacking."""

    ok: bool = False
    kind: str = ""
    extracted_dir: str = ""
    launch_exe: str = ""
    app_name: str = ""
    arch: str = ""
    package_count: int = 0
    extracted_bytes: int = 0
    vfs_mapped_files: int = 0
    dependencies: list[str] = field(default_factory=list)
    bridged_vclibs: bool = False
    requires_tier2: bool = False
    reason: str = ""
    appinstaller_urls: list[str] = field(default_factory=list)
    error: str = ""

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def _strip_xml_ns(tag: str) -> str:
    return tag.split("}", 1)[-1] if "}" in tag else tag


def _contains_marker(blob: bytes, markers: tuple[bytes, ...]) -> bytes | None:
    low = blob.lower()
    for m in markers:
        if m.lower() in low:
            return m
        utf16 = m.decode("ascii", errors="ignore").encode("utf-16-le")
        if utf16.lower() in low:
            return m
    return None


def parse_appx_manifest(xml_bytes: bytes) -> dict[str, Any]:
    """Parse AppxManifest.xml to extract identity, display name, entrypoint, and capabilities."""
    info: dict[str, Any] = {
        "name": "",
        "display_name": "",
        "arch": "unknown",
        "version": "",
        "executable": "",
        "entry_point": "",
        "run_full_trust": False,
        "uwp_only": False,
        "dependencies": [],
    }
    try:
        root = ET.fromstring(xml_bytes)
    except ET.ParseError:
        return info

    deps: list[str] = []
    for elem in root.iter():
        tag = _strip_xml_ns(elem.tag)
        if tag == "Identity":
            info["name"] = str(elem.attrib.get("Name") or "")
            info["arch"] = str(elem.attrib.get("ProcessorArchitecture") or "unknown")
            info["version"] = str(elem.attrib.get("Version") or "")
        elif tag == "DisplayName" and not info["display_name"]:
            txt = (elem.text or "").strip()
            if txt and not txt.startswith("ms-resource:"):
                info["display_name"] = txt
        elif tag == "Application" and not info["executable"]:
            exe = str(elem.attrib.get("Executable") or "").strip()
            ep = str(elem.attrib.get("EntryPoint") or "").strip()
            info["executable"] = exe
            info["entry_point"] = ep
        elif tag == "Capability":
            cname = str(elem.attrib.get("Name") or "").lower()
            if cname == "runfulltrust":
                info["run_full_trust"] = True
        elif tag == "PackageDependency":
            dep_name = str(elem.attrib.get("Name") or "").strip()
            if dep_name and dep_name not in deps:
                deps.append(dep_name)

    info["dependencies"] = deps

    ep_low = str(info["entry_point"]).lower()
    exe_str = str(info["executable"]).strip()
    is_full_trust = ep_low == "windows.fulltrustapplication"
    # Pure UWP apps without a Win32 executable or Desktop Bridge EntryPoint
    if (
        (not exe_str or (ep_low.startswith("windows.") and not is_full_trust))
        and not info["run_full_trust"]
        and not is_full_trust
    ):
        info["uwp_only"] = True
    return info


def parse_appinstaller_xml(xml_bytes: bytes) -> dict[str, Any]:
    """Parse .appinstaller XML to locate MainBundle / MainPackage URIs."""
    uris: list[str] = []
    main_uri = ""
    try:
        root = ET.fromstring(xml_bytes)
    except ET.ParseError:
        return {"main_uri": "", "uris": []}

    for elem in root.iter():
        tag = _strip_xml_ns(elem.tag)
        uri = str(elem.attrib.get("Uri") or "").strip()
        if uri and uri not in uris:
            uris.append(uri)
        if tag in ("MainBundle", "MainPackage") and uri and not main_uri:
            main_uri = uri
    return {"main_uri": main_uri or (uris[0] if uris else ""), "uris": uris}


def select_x64_bundle_member(names: list[str]) -> str | None:
    """Pick the best x64 (then neutral, then x86) .msix/.appx member inside a bundle."""
    candidates = [
        n
        for n in names
        if n.lower().endswith((".msix", ".appx")) and "__macosx" not in n.lower()
    ]
    if not candidates:
        return None

    def score(member: str) -> tuple[int, int, str]:
        low = member.lower()
        is_resource = 1 if any(tok in low for tok in ("scale-", "language-", "_en", "_fr")) else 0
        if "x64" in low or "amd64" in low or "x86_64" in low:
            arch_rank = 0
        elif "neutral" in low:
            arch_rank = 1
        elif "x86" in low or "win32" in low:
            arch_rank = 2
        elif "arm64" in low or "arm" in low:
            arch_rank = 9
        else:
            arch_rank = 3
        return (is_resource, arch_rank, low)

    best = min(candidates, key=score)
    if ("arm64" in best.lower() or "_arm" in best.lower()) and "x64" not in best.lower():
        return None
    return best


def select_bundle_resource_members(names: list[str], primary_member: str) -> list[str]:
    """Return scale/language resource .msix/.appx members inside an .msixbundle."""
    res_members: list[str] = []
    for n in names:
        low = n.lower()
        if n == primary_member or "__macosx" in low or not low.endswith((".msix", ".appx")):
            continue
        if (
            any(
                tok in low
                for tok in ("scale-100", "scale-125", "scale-150", "language-en", "neutral")
            )
            and "arm64" not in low
            and "_arm" not in low
        ):
            res_members.append(n)
    return res_members


def _download_appinstaller_payload(
    url: str,
    stage_dir: Path,
    *,
    max_bytes: int,
    timeout: float = 20.0,
) -> Path | None:
    """Download an HTTPS .msix/.msixbundle referenced by an .appinstaller file."""
    if not url.lower().startswith("https://"):
        return None
    cap = min(max_bytes, 512 * 1024 * 1024)
    digest = hashlib.sha256(url.encode("utf-8")).hexdigest()[:12]
    suffix = ".msixbundle" if ".msixbundle" in url.lower() else ".msix"
    dest = stage_dir / f"appinstaller-{digest}{suffix}"
    if dest.is_file() and dest.stat().st_size > 0:
        return dest

    stage_dir.mkdir(parents=True, exist_ok=True)
    tmp = stage_dir / f".tmp-{digest}{suffix}"
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Sidr-MSIX/1.0"})
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            clen = resp.headers.get("Content-Length")
            if clen and clen.isdigit() and int(clen) > cap:
                return None
            written = 0
            with tmp.open("wb") as out:
                while chunk := resp.read(65536):
                    written += len(chunk)
                    if written > cap:
                        tmp.unlink(missing_ok=True)
                        return None
                    out.write(chunk)
        os.replace(tmp, dest)
        return dest
    except (urllib.error.URLError, OSError, ValueError):
        tmp.unlink(missing_ok=True)
        return None


def _map_vfs_to_app_and_prefix(extract_root: Path, prefix_dir: Path | None = None) -> int:
    """Map MSIX VFS virtual folders (SystemX64/SystemX86/ProgramFiles) so DLLs resolve."""
    vfs_dir = extract_root / "VFS"
    if not vfs_dir.is_dir():
        return 0

    mapped = 0
    sys_dirs_64 = ("SystemX64", "AppVSystem32", "Windows/System32")
    sys_dirs_32 = ("SystemX86", "AppVSystemX86", "Windows/SysWOW64")
    pfx_sys32 = (prefix_dir / "drive_c" / "windows" / "system32") if prefix_dir else None
    pfx_syswow = (prefix_dir / "drive_c" / "windows" / "syswow64") if prefix_dir else None

    def _link_or_copy(src: Path, dst: Path) -> bool:
        if dst.exists() or dst.is_symlink():
            return False
        dst.parent.mkdir(parents=True, exist_ok=True)
        with contextlib.suppress(OSError):
            os.link(src, dst)
            return True
        with contextlib.suppress(OSError):
            shutil.copy2(src, dst)
            return True
        return False

    for rel_sub in sys_dirs_64:
        cand = vfs_dir / rel_sub
        if not cand.is_dir():
            continue
        for fp in cand.rglob("*"):
            if not fp.is_file():
                continue
            rel = fp.relative_to(cand)
            if _link_or_copy(fp, extract_root / rel):
                mapped += 1
            if pfx_sys32 is not None and pfx_sys32.is_dir():
                _link_or_copy(fp, pfx_sys32 / rel)

    for rel_sub in sys_dirs_32:
        cand = vfs_dir / rel_sub
        if not cand.is_dir():
            continue
        for fp in cand.rglob("*"):
            if not fp.is_file():
                continue
            rel = fp.relative_to(cand)
            if pfx_syswow is not None and pfx_syswow.is_dir():
                if _link_or_copy(fp, pfx_syswow / rel):
                    mapped += 1
            elif _link_or_copy(fp, extract_root / rel):
                mapped += 1

    return mapped


def _bridge_msix_dependencies(
    dependencies: list[str],
    *,
    source_dir: Path | None,
    extract_root: Path,
    prefix_dir: Path | None,
    max_bytes: int,
) -> bool:
    """Extract sibling VCLibs/AppRuntime packages or alias prefix VC++ DLLs to *_app.dll."""
    need_vclibs = any("vclibs" in d.lower() for d in dependencies)
    bridged = False

    if need_vclibs and source_dir is not None and source_dir.is_dir():
        for ext in ("*.appx", "*.msix"):
            for cand in sorted(source_dir.glob(ext)):
                low = cand.name.lower()
                if "vclibs" in low and "arm" not in low:
                    with (
                        contextlib.suppress(Exception),
                        zipfile.ZipFile(cand, "r") as dep_zf,
                    ):
                        _safe_extract_zip(dep_zf, extract_root, max_bytes=max_bytes)
                        bridged = True

    if need_vclibs and prefix_dir is not None:
        sys32 = prefix_dir / "drive_c" / "windows" / "system32"
        app_aliases = {
            "vcruntime140_app.dll": "vcruntime140.dll",
            "vcruntime140_1_app.dll": "vcruntime140_1.dll",
            "msvcp140_app.dll": "msvcp140.dll",
            "msvcp140_1_app.dll": "msvcp140_1.dll",
            "msvcp140_2_app.dll": "msvcp140_2.dll",
            "concrt140_app.dll": "concrt140.dll",
        }
        for app_dll, std_dll in app_aliases.items():
            dst = extract_root / app_dll
            if dst.exists():
                bridged = True
                continue
            for search_dir in (extract_root, sys32):
                src = search_dir / std_dll
                if src.is_file():
                    with contextlib.suppress(OSError):
                        shutil.copy2(src, dst)
                        bridged = True
                        break
    return bridged


def detect_msix_stub(target: Path) -> dict[str, Any]:
    """Inspect a binary, archive, or .appinstaller file for Store/MSIX/AppInstaller markers."""
    res: dict[str, Any] = {
        "is_msix_or_store_stub": False,
        "kind": "",
        "marker": "",
        "has_embedded_archive": False,
        "embedded_offset": -1,
        "appinstaller_urls": [],
    }
    if not target.is_file():
        return res

    suf = target.suffix.lower()
    if suf == ".appinstaller":
        try:
            raw = target.read_bytes()[:262144]
            parsed = parse_appinstaller_xml(raw)
            res["is_msix_or_store_stub"] = True
            res["kind"] = "appinstaller"
            res["appinstaller_urls"] = parsed["uris"]
            return res
        except OSError:
            return res

    if suf in (".msix", ".appx", ".msixbundle", ".appxbundle"):
        res["is_msix_or_store_stub"] = True
        res["kind"] = "msixbundle" if "bundle" in suf else ("appx" if "appx" in suf else "msix")
        res["has_embedded_archive"] = True
        res["embedded_offset"] = 0
        return res

    try:
        size = target.stat().st_size
        with target.open("rb") as fh:
            head = fh.read(min(size, 524288))
            tail = b""
            if size > 524288:
                fh.seek(max(524288, size - 524288))
                tail = fh.read(524288)
        blob = head + tail
    except OSError:
        return res

    # Direct ZIP check
    if head.startswith(b"PK\x03\x04"):
        try:
            with zipfile.ZipFile(target, "r") as zf:
                names = {n.lower() for n in zf.namelist()}
                if "appxmetadata/appxbundlemanifest.xml" in names or any(
                    n.endswith((".msix", ".appx")) for n in names
                ):
                    res["is_msix_or_store_stub"] = True
                    res["kind"] = "msixbundle"
                    res["has_embedded_archive"] = True
                    res["embedded_offset"] = 0
                    return res
                if "appxmanifest.xml" in names:
                    res["is_msix_or_store_stub"] = True
                    res["kind"] = "msix"
                    res["has_embedded_archive"] = True
                    res["embedded_offset"] = 0
                    return res
        except zipfile.BadZipFile:
            pass

    # Look for embedded ZIP/MSIX inside PE overlay / tail
    pk_off = _find_embedded_msix_offset(target)
    if pk_off >= 0:
        res["is_msix_or_store_stub"] = True
        res["kind"] = "msix"
        res["has_embedded_archive"] = True
        res["embedded_offset"] = pk_off
        res["marker"] = "embedded-msix"
        return res

    marker = _contains_marker(blob, _STORE_STUB_MARKERS)
    name_low = target.name.lower()
    if marker is not None or ("whatsapp" in name_low and "installer" in name_low):
        res["is_msix_or_store_stub"] = True
        res["kind"] = "store-stub"
        res["marker"] = (
            marker.decode("ascii", errors="ignore") if marker else "WhatsApp Installer"
        )
    return res


def _find_embedded_msix_offset(target: Path) -> int:
    """Locate an embedded PK\\x03\\x04 MSIX/AppX archive inside an .exe stub if present."""
    try:
        size = target.stat().st_size
        if size > 256 * 1024 * 1024:
            return -1
        data = target.read_bytes()
    except OSError:
        return -1

    start = 0
    while True:
        idx = data.find(b"PK\x03\x04", start)
        if idx < 0:
            return -1
        # Check quickly if this ZIP contains AppxManifest.xml or AppxBundleManifest.xml
        if b"AppxManifest.xml" in data[idx:] or b"AppxBundleManifest.xml" in data[idx:]:
            return idx
        start = idx + 4


def _safe_extract_zip(
    zf: zipfile.ZipFile,
    dest_dir: Path,
    *,
    max_bytes: int,
) -> int:
    """Safely extract zip contents enforcing path traversal & byte ceiling checks."""
    total_uncompressed = sum(max(0, info.file_size) for info in zf.infolist())
    if total_uncompressed > max_bytes:
        raise ValueError(
            f"MSIX unpacked size ({total_uncompressed // (1024 * 1024)} MB) "
            f"exceeds ceiling ({max_bytes // (1024 * 1024)} MB)"
        )

    dest_dir.mkdir(parents=True, exist_ok=True)
    dest_resolved = dest_dir.resolve()
    written = 0

    for info in zf.infolist():
        if info.is_dir():
            continue
        rel = PurePosixPath(info.filename.replace("\\", "/"))
        if rel.is_absolute() or ".." in rel.parts or not rel.parts:
            raise ValueError(f"Unsafe archive entry path: {info.filename}")
        out_path = (dest_resolved / Path(*rel.parts)).resolve()
        if not out_path.is_relative_to(dest_resolved):
            raise ValueError(f"Path traversal blocked: {info.filename}")
        out_path.parent.mkdir(parents=True, exist_ok=True)
        with zf.open(info, "r") as src, out_path.open("wb") as dst:
            while chunk := src.read(65536):
                written += len(chunk)
                if written > max_bytes:
                    raise ValueError("MSIX extraction exceeded disk ceiling")
                dst.write(chunk)
    return written


def _pick_unpacked_exe(extract_dir: Path, manifest_exe: str, hint_name: str) -> Path | None:
    if manifest_exe:
        norm = manifest_exe.replace("\\", "/").lstrip("/")
        cand = extract_dir / norm
        if cand.is_file():
            return cand
        # Case-insensitive fallback
        target_low = norm.lower()
        for fp in extract_dir.rglob("*.exe"):
            if fp.relative_to(extract_dir).as_posix().lower() == target_low:
                return fp

    exes = [
        fp
        for fp in sorted(extract_dir.rglob("*.exe"))
        if not _SKIP_INNER_EXE_RE.search(fp.name)
    ]
    if not exes:
        exes = sorted(extract_dir.rglob("*.exe"))
    if not exes:
        return None
    hint_low = re.sub(r"[^a-z0-9]+", "", hint_name.lower())
    return max(
        exes,
        key=lambda p: (
            1 if hint_low and hint_low in re.sub(r"[^a-z0-9]+", "", p.stem.lower()) else 0,
            p.stat().st_size if p.is_file() else 0,
        ),
    )


def unpack_msix_to_prefix(
    target: Path,
    prefix_dir: Path,
    *,
    max_bytes: int = DEFAULT_UNPACK_CAP_BYTES,
    cache_dir: Path | None = None,
) -> MsixUnpackResult:
    """Extract embedded or local .msix/.appx/.msixbundle into a Tier-1 Wine prefix."""
    stub_info = detect_msix_stub(target)
    kind = str(stub_info.get("kind") or "")
    urls: list[str] = list(stub_info.get("appinstaller_urls") or [])

    if not stub_info.get("is_msix_or_store_stub"):
        return MsixUnpackResult(ok=False, error="Not an MSIX or Windows Store stub")

    # Resolve .appinstaller local references or sibling .msix/.msixbundle files next to web stub
    archive_path: Path | None = None
    archive_offset = int(stub_info.get("embedded_offset", -1))

    if kind == "appinstaller":
        for uri in urls:
            local_cand: Path | None = None
            if uri.startswith("file://"):
                local_cand = Path(uri[7:])
            elif "://" not in uri:
                local_cand = (target.parent / uri).resolve()
            if local_cand and local_cand.is_file():
                archive_path = local_cand
                archive_offset = 0
                break
        if archive_path is None:
            stage_dir = cache_dir or (prefix_dir / ".sidr-msix-cache")
            for uri in urls:
                if uri.lower().startswith("https://"):
                    downloaded = _download_appinstaller_payload(
                        uri, stage_dir, max_bytes=max_bytes
                    )
                    if downloaded is not None and downloaded.is_file():
                        archive_path = downloaded
                        archive_offset = 0
                        break
        if archive_path is None:
            return MsixUnpackResult(
                ok=False,
                kind="appinstaller",
                requires_tier2=True,
                appinstaller_urls=urls,
                reason=(
                    "AppInstaller references remote package URI without local or reachable archive"
                ),
                error=(
                    "Remote AppInstaller URI could not be fetched; check network or use Tier-2 VM"
                ),
            )

    if archive_path is None and archive_offset >= 0:
        if archive_offset == 0:
            archive_path = target
        else:
            stage_dir = cache_dir or (prefix_dir / ".sidr-msix-cache")
            stage_dir.mkdir(parents=True, exist_ok=True)
            data = target.read_bytes()[archive_offset:]
            digest = hashlib.sha256(data[:4096] + str(len(data)).encode()).hexdigest()[:10]
            staged = stage_dir / f"{target.stem.lower()}-{digest}.msix"
            staged.write_bytes(data)
            archive_path = staged

    # Check if a sibling .msix/.msixbundle exists next to a store-stub .exe
    if archive_path is None and kind == "store-stub":
        stem_tok = re.sub(r"(installer|setup|web)", "", target.stem, flags=re.I).strip(" _-")
        for ext in (".msixbundle", ".msix", ".appxbundle", ".appx"):
            for cand in sorted(target.parent.glob(f"*{ext}")):
                if not stem_tok or stem_tok.lower() in cand.stem.lower():
                    archive_path = cand
                    break
            if archive_path is not None:
                break

    if archive_path is None:
        return MsixUnpackResult(
            ok=False,
            kind=kind,
            requires_tier2=True,
            appinstaller_urls=urls,
            reason="Online-only Windows Store / AppInstaller stub without local MSIX payload",
            error="No embedded or sibling .msix/.msixbundle payload found; Tier-2 VM required",
        )

    slug = re.sub(r"[^a-z0-9._-]+", "-", target.stem.lower()).strip("-") or "msix-app"
    extract_root = prefix_dir / "drive_c" / "Program Files" / "SidrApps" / slug

    try:
        with zipfile.ZipFile(archive_path, "r") as zf:
            names = zf.namelist()
            # Handle .msixbundle / .appxbundle by extracting the x64 inner .msix/.appx
            bundle_member = select_x64_bundle_member(names)
            if bundle_member is not None and not any(
                n.lower() == "appxmanifest.xml" for n in names
            ):
                stage_dir = cache_dir or (prefix_dir / ".sidr-msix-cache")
                stage_dir.mkdir(parents=True, exist_ok=True)
                inner_pkg = stage_dir / Path(bundle_member).name
                info = zf.getinfo(bundle_member)
                if info.file_size > max_bytes:
                    return MsixUnpackResult(
                        ok=False,
                        kind="msixbundle",
                        error="Inner x64 MSIX exceeds prefix disk ceiling",
                    )
                with zf.open(info, "r") as src, inner_pkg.open("wb") as dst:
                    shutil.copyfileobj(src, dst)
                # Merge optional scale/language resource packages if present
                extra_written = 0
                for res_member in select_bundle_resource_members(names, bundle_member):
                    rinfo = zf.getinfo(res_member)
                    if rinfo.file_size <= max_bytes // 2:
                        res_pkg = stage_dir / Path(res_member).name
                        with zf.open(rinfo, "r") as src, res_pkg.open("wb") as dst:
                            shutil.copyfileobj(src, dst)
                        with (
                            contextlib.suppress(zipfile.BadZipFile, ValueError, OSError),
                            zipfile.ZipFile(res_pkg, "r") as rzf,
                        ):
                            extra_written += _safe_extract_zip(
                                rzf, extract_root, max_bytes=max_bytes
                            )
                with zipfile.ZipFile(inner_pkg, "r") as inner_zf:
                    res_out = _extract_single_msix(
                        inner_zf,
                        extract_root,
                        kind="msixbundle",
                        max_bytes=max_bytes,
                        hint_name=target.stem,
                        urls=urls,
                        prefix_dir=prefix_dir,
                        source_dir=target.parent,
                    )
                    res_out.extracted_bytes += extra_written
                    return res_out

            return _extract_single_msix(
                zf,
                extract_root,
                kind=kind or "msix",
                max_bytes=max_bytes,
                hint_name=target.stem,
                urls=urls,
                prefix_dir=prefix_dir,
                source_dir=target.parent,
            )
    except (zipfile.BadZipFile, ValueError, OSError) as exc:
        return MsixUnpackResult(ok=False, kind=kind, error=str(exc))


def _extract_single_msix(
    zf: zipfile.ZipFile,
    extract_root: Path,
    *,
    kind: str,
    max_bytes: int,
    hint_name: str,
    urls: list[str],
    prefix_dir: Path | None = None,
    source_dir: Path | None = None,
) -> MsixUnpackResult:
    names = zf.namelist()
    manifest_name = next((n for n in names if n.lower() == "appxmanifest.xml"), None)
    manifest: dict[str, Any] = {}
    if manifest_name:
        manifest = parse_appx_manifest(zf.read(manifest_name))

    written = _safe_extract_zip(zf, extract_root, max_bytes=max_bytes)
    vfs_count = _map_vfs_to_app_and_prefix(extract_root, prefix_dir)
    deps: list[str] = list(manifest.get("dependencies") or [])
    bridged = _bridge_msix_dependencies(
        deps,
        source_dir=source_dir,
        extract_root=extract_root,
        prefix_dir=prefix_dir,
        max_bytes=max_bytes,
    )
    manifest_exe = str(manifest.get("executable") or "")
    launch_exe = _pick_unpacked_exe(extract_root, manifest_exe, hint_name)

    app_name = str(manifest.get("display_name") or manifest.get("name") or hint_name)
    arch = str(manifest.get("arch") or "unknown")
    uwp_only = bool(manifest.get("uwp_only", False))

    if launch_exe is None:
        return MsixUnpackResult(
            ok=False,
            kind=kind,
            extracted_dir=str(extract_root),
            app_name=app_name,
            arch=arch,
            package_count=len(names),
            extracted_bytes=written,
            vfs_mapped_files=vfs_count,
            dependencies=deps,
            bridged_vclibs=bridged,
            requires_tier2=True,
            appinstaller_urls=urls,
            reason="No Win32 executable found inside MSIX package (pure UWP/WinRT)",
            error="No launchable .exe found inside MSIX package",
        )

    # Check if unpacked binary imports UWP/DX12 core DLLs requiring Tier-2 VM
    requires_tier2 = uwp_only
    reason = "Pure UWP EntryPoint requires Windows runtime" if uwp_only else ""
    if not requires_tier2:
        try:
            exe_head = launch_exe.read_bytes()[:262144]
            if _contains_marker(exe_head, _UWP_CORE_MARKERS) and not manifest.get(
                "run_full_trust"
            ):
                requires_tier2 = True
                reason = "UWP WinRT core services required"
        except OSError:
            pass

    return MsixUnpackResult(
        ok=True,
        kind=kind,
        extracted_dir=str(extract_root),
        launch_exe=str(launch_exe),
        app_name=app_name,
        arch=arch,
        package_count=len(names),
        extracted_bytes=written,
        vfs_mapped_files=vfs_count,
        dependencies=deps,
        bridged_vclibs=bridged,
        requires_tier2=requires_tier2,
        reason=reason,
        appinstaller_urls=urls,
    )
