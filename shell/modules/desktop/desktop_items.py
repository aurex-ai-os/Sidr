#!/usr/bin/env python3
"""Scan Desktop entries and resolve .lnk, .desktop, .url, .exe, AppImage, and folder metadata."""

from __future__ import annotations

import configparser
import contextlib
import datetime
import hashlib
import json
import mimetypes
import os
import pathlib
import re
import shlex
import shutil
import struct
import subprocess
import sys
from typing import Any

IMG_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg", ".bmp", ".ico", ".avif", ".heif"}
DOC_EXTS = {
    ".pdf",
    ".txt",
    ".md",
    ".doc",
    ".docx",
    ".odt",
    ".rtf",
    ".csv",
    ".xlsx",
    ".json",
    ".yaml",
    ".yml",
    ".toml",
}
ARC_EXTS = {".zip", ".tar", ".gz", ".xz", ".zst", ".7z", ".rar"}

_SPECIAL_FOLDER_ICONS: dict[str, list[str]] = {
    "pictures": ["folder-pictures"],
    "photos": ["folder-pictures"],
    "wallpapers": ["folder-pictures"],
    "screenshots": ["folder-pictures"],
    "documents": ["folder-documents"],
    "docs": ["folder-documents"],
    "downloads": ["folder-download", "folder-downloads"],
    "music": ["folder-music"],
    "audio": ["folder-music"],
    "videos": ["folder-videos"],
    "movies": ["folder-videos"],
    "desktop": ["folder-desktop"],
    "templates": ["folder-templates"],
    "public": ["folder-publicshare"],
    "projects": ["folder-development"],
    "code": ["folder-development"],
    "dev": ["folder-development"],
    "games": ["folder-games"],
}

_EXT_ICON_MAP: dict[str, list[str]] = {
    ".txt": ["text-plain", "text-x-generic"],
    ".log": ["text-x-log", "text-plain", "text-x-generic"],
    ".md": ["text-markdown", "text-x-markdown", "text-plain"],
    ".markdown": ["text-markdown", "text-x-markdown", "text-plain"],
    ".pdf": ["application-pdf"],
    ".doc": ["application-msword", "x-office-document"],
    ".docx": [
        "application-vnd.openxmlformats-officedocument.wordprocessingml.document",
        "application-msword",
        "x-office-document",
    ],
    ".odt": ["application-vnd.oasis.opendocument.text", "x-office-document"],
    ".rtf": ["application-rtf", "text-rtf", "x-office-document"],
    ".xls": ["application-vnd.ms-excel", "x-office-spreadsheet"],
    ".xlsx": [
        "application-vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "application-vnd.ms-excel",
        "x-office-spreadsheet",
    ],
    ".ods": ["application-vnd.oasis.opendocument.spreadsheet", "x-office-spreadsheet"],
    ".csv": ["text-csv", "x-office-spreadsheet", "text-plain"],
    ".ppt": ["application-vnd.ms-powerpoint", "x-office-presentation"],
    ".pptx": [
        "application-vnd.openxmlformats-officedocument.presentationml.presentation",
        "application-vnd.ms-powerpoint",
        "x-office-presentation",
    ],
    ".odp": ["application-vnd.oasis.opendocument.presentation", "x-office-presentation"],
    ".py": ["text-x-python", "text-x-script"],
    ".js": ["application-javascript", "text-javascript"],
    ".mjs": ["application-javascript", "text-javascript"],
    ".ts": ["text-x-typescript", "application-x-typescript", "application-javascript"],
    ".tsx": ["text-x-typescript", "application-javascript"],
    ".jsx": ["application-javascript"],
    ".qml": ["text-x-qml", "text-x-script", "text-plain"],
    ".json": ["application-json", "text-plain"],
    ".yaml": ["application-x-yaml", "text-yaml", "text-plain"],
    ".yml": ["application-x-yaml", "text-yaml", "text-plain"],
    ".toml": ["application-toml", "text-plain"],
    ".xml": ["application-xml", "text-xml"],
    ".html": ["text-html"],
    ".htm": ["text-html"],
    ".css": ["text-css"],
    ".scss": ["text-css"],
    ".sh": ["application-x-shellscript", "text-x-script"],
    ".bash": ["application-x-shellscript", "text-x-script"],
    ".zsh": ["application-x-shellscript", "text-x-script"],
    ".fish": ["application-x-shellscript", "text-x-script"],
    ".c": ["text-x-csrc", "text-x-c"],
    ".h": ["text-x-chdr", "text-x-c"],
    ".cpp": ["text-x-c++src", "text-x-c++"],
    ".cc": ["text-x-c++src"],
    ".hpp": ["text-x-c++hdr"],
    ".rs": ["text-rust", "text-x-rust", "text-x-script"],
    ".go": ["text-x-go", "text-x-script"],
    ".java": ["text-x-java"],
    ".lua": ["text-x-lua", "text-x-script"],
    ".sql": ["application-sql", "text-x-sql"],
    ".db": ["application-x-sqlite3", "application-sql"],
    ".sqlite": ["application-x-sqlite3", "application-sql"],
    ".zip": ["application-zip", "package-x-generic"],
    ".tar": ["application-x-tar", "package-x-generic"],
    ".gz": ["application-gzip", "application-x-compressed-tar", "package-x-generic"],
    ".tgz": ["application-x-compressed-tar", "package-x-generic"],
    ".xz": ["application-x-xz-compressed-tar", "application-x-xz", "package-x-generic"],
    ".zst": ["application-x-zstd-compressed-tar", "application-zstd", "package-x-generic"],
    ".bz2": ["application-x-bzip-compressed-tar", "application-x-bzip", "package-x-generic"],
    ".7z": ["application-x-7z-compressed", "package-x-generic"],
    ".rar": ["application-vnd.rar", "application-x-rar", "package-x-generic"],
    ".mp4": ["video-mp4", "video-x-generic"],
    ".mkv": ["video-x-matroska", "video-x-generic"],
    ".webm": ["video-webm", "video-x-generic"],
    ".avi": ["video-x-msvideo", "video-x-generic"],
    ".mov": ["video-quicktime", "video-x-generic"],
    ".mp3": ["audio-mpeg", "audio-x-generic"],
    ".flac": ["audio-x-flac", "audio-flac", "audio-x-generic"],
    ".wav": ["audio-x-wav", "audio-x-generic"],
    ".ogg": ["audio-x-vorbis+ogg", "application-ogg", "audio-x-generic"],
    ".opus": ["audio-x-opus+ogg", "audio-x-generic"],
    ".m4a": ["audio-mp4", "audio-x-generic"],
    ".iso": ["application-vnd.efi.iso", "application-x-cd-image"],
    ".deb": ["application-vnd.debian.binary-package", "package-x-generic"],
    ".rpm": ["application-x-rpm", "package-x-generic"],
    ".apk": [
        "application-vnd.android.package-archive",
        "android-package-archive",
        "package-x-generic",
    ],
    ".appimage": ["application-vnd.appimage", "application-x-executable"],
    ".exe": ["application-x-ms-dos-executable", "application-x-executable"],
    ".msi": ["application-x-msi", "application-x-ms-dos-executable"],
    ".lnk": ["application-x-ms-shortcut", "application-x-ms-dos-executable"],
    ".url": ["text-html", "internet-web-browser"],
    ".ttf": ["font-ttf", "font-x-generic"],
    ".otf": ["font-otf", "font-x-generic"],
    ".woff": ["font-woff", "font-x-generic"],
    ".woff2": ["font-woff", "font-x-generic"],
    ".torrent": ["application-x-bittorrent"],
    ".conf": ["text-plain", "text-x-generic"],
    ".ini": ["text-plain", "text-x-generic"],
    ".cfg": ["text-plain", "text-x-generic"],
}

LNK_HEADER_SIZE = 0x4C
LNK_CLSID = b"\x01\x14\x02\x00\x00\x00\x00\x00\xc0\x00\x00\x00\x00\x00\x00F"


def human_size(num_bytes: int) -> str:
    """Format byte size into a compact human-readable label."""
    val = float(num_bytes)
    for unit in ("B", "KB", "MB", "GB"):
        if val < 1024 or unit == "GB":
            return f"{int(val)} {unit}" if unit == "B" else f"{val:.1f} {unit}"
        val /= 1024.0
    return f"{num_bytes} B"


def _read_cstr(buf: bytes, offset: int) -> str:
    if offset < 0 or offset >= len(buf):
        return ""
    end = buf.find(b"\x00", offset)
    if end == -1:
        end = len(buf)
    return buf[offset:end].decode("cp1252", errors="ignore").strip("\x00")


def _read_utf16_cstr(buf: bytes, offset: int) -> str:
    if offset < 0 or offset + 1 >= len(buf):
        return ""
    pos = offset
    while pos + 1 < len(buf):
        if buf[pos] == 0 and buf[pos + 1] == 0:
            break
        pos += 2
    return buf[offset:pos].decode("utf-16le", errors="ignore").strip("\x00")


def parse_lnk_bytes(data: bytes) -> dict[str, Any]:
    """Parse target path, working dir, arguments, and icon location from MS-SHLLINK (.lnk) bytes."""
    result: dict[str, Any] = {
        "target": "",
        "working_dir": "",
        "arguments": "",
        "icon_location": "",
        "icon_index": 0,
    }
    if len(data) < LNK_HEADER_SIZE:
        return result
    header_size = struct.unpack_from("<I", data, 0)[0]
    if header_size != LNK_HEADER_SIZE or data[4:20] != LNK_CLSID:
        return result

    flags = struct.unpack_from("<I", data, 20)[0]
    icon_index = struct.unpack_from("<i", data, 56)[0]
    result["icon_index"] = icon_index

    pos = LNK_HEADER_SIZE

    # LinkTargetIDList
    if flags & 0x01:
        if pos + 2 > len(data):
            return result
        idlist_size = struct.unpack_from("<H", data, pos)[0]
        pos += 2 + idlist_size

    # LinkInfo
    local_base_path = ""
    if flags & 0x02:
        if pos + 4 > len(data):
            return result
        info_size = struct.unpack_from("<I", data, pos)[0]
        if info_size >= 28 and pos + info_size <= len(data):
            info_buf = data[pos : pos + info_size]
            info_hdr_size = struct.unpack_from("<I", info_buf, 4)[0]
            info_flags = struct.unpack_from("<I", info_buf, 8)[0]
            if info_flags & 0x01:
                if info_hdr_size >= 0x24 and len(info_buf) >= 32:
                    uni_off = struct.unpack_from("<I", info_buf, 28)[0]
                    if uni_off > 0:
                        local_base_path = _read_utf16_cstr(info_buf, uni_off)
                if not local_base_path:
                    ansi_off = struct.unpack_from("<I", info_buf, 16)[0]
                    if ansi_off > 0:
                        local_base_path = _read_cstr(info_buf, ansi_off)
        pos += info_size

    # StringData
    is_unicode = bool(flags & 0x80)
    string_fields = [
        (0x04, "name"),
        (0x08, "relative_path"),
        (0x10, "working_dir"),
        (0x20, "arguments"),
        (0x40, "icon_location"),
    ]
    parsed_strings: dict[str, str] = {}
    for bit, key in string_fields:
        if not (flags & bit):
            continue
        if pos + 2 > len(data):
            break
        char_count = struct.unpack_from("<H", data, pos)[0]
        pos += 2
        byte_len = char_count * 2 if is_unicode else char_count
        if pos + byte_len > len(data):
            break
        raw_str = data[pos : pos + byte_len]
        pos += byte_len
        encoding = "utf-16le" if is_unicode else "cp1252"
        parsed_strings[key] = raw_str.decode(encoding, errors="ignore").strip("\x00")

    target = local_base_path
    rel_path = parsed_strings.get("relative_path", "")
    working_dir = parsed_strings.get("working_dir", "")
    if not target and rel_path:
        if working_dir and ":" not in rel_path[:3]:
            target = working_dir.rstrip("\\/") + "\\" + rel_path.lstrip("\\/")
        else:
            target = rel_path

    result["target"] = target
    result["working_dir"] = working_dir
    result["arguments"] = parsed_strings.get("arguments", "")
    result["icon_location"] = parsed_strings.get("icon_location", "")
    return result


def parse_lnk_file(path: pathlib.Path) -> dict[str, Any]:
    """Read and parse a .lnk file from disk."""
    try:
        return parse_lnk_bytes(path.read_bytes())
    except OSError:
        return {
            "target": "",
            "working_dir": "",
            "arguments": "",
            "icon_location": "",
            "icon_index": 0,
        }


def _resolve_case_insensitive(base_dir: pathlib.Path, parts: list[str]) -> pathlib.Path | None:
    cur = base_dir
    for part in parts:
        if not part or part == ".":
            continue
        if part == "..":
            cur = cur.parent
            continue
        direct = cur / part
        if direct.exists():
            cur = direct
            continue
        if not cur.is_dir():
            return None
        low = part.lower()
        match = None
        try:
            for child in cur.iterdir():
                if child.name.lower() == low:
                    match = child
                    break
        except OSError:
            return None
        if match is None:
            return None
        cur = match
    return cur if cur.exists() else None


def _candidate_prefixes(home: pathlib.Path) -> list[tuple[str, pathlib.Path]]:
    candidates: list[tuple[float, str, pathlib.Path]] = []
    prefixes_root = home / ".local" / "share" / "sidr" / "prefixes"
    if prefixes_root.is_dir():
        for entry in prefixes_root.iterdir():
            if not entry.is_dir():
                continue
            drive_c = entry / "drive_c"
            if not drive_c.is_dir():
                continue
            ts = 0.0
            meta = entry / ".sidr-prefix.json"
            if meta.is_file():
                try:
                    data = json.loads(meta.read_text(encoding="utf-8"))
                    ts = float(data.get("last_used") or data.get("created_at") or 0.0)
                except Exception:
                    ts = 0.0
            if ts <= 0.0:
                try:
                    ts = entry.stat().st_mtime
                except OSError:
                    ts = 0.0
            candidates.append((ts, entry.name, drive_c))
    candidates.sort(key=lambda item: item[0], reverse=True)
    ordered = [(pid, dc) for _, pid, dc in candidates]
    wine_drive_c = home / ".wine" / "drive_c"
    if wine_drive_c.is_dir():
        ordered.append(("", wine_drive_c))
    return ordered


def resolve_windows_path(
    win_path: str,
    home: pathlib.Path | None = None,
) -> tuple[pathlib.Path | None, str]:
    """Resolve a Windows path (C:\\... or Z:\\...) into (linux_path, sidr_prefix_id)."""
    raw = (win_path or "").strip().strip('"')
    if not raw:
        return None, ""

    home_dir = home or pathlib.Path.home()
    norm = raw.replace("/", "\\")

    if len(norm) >= 2 and norm[1] == ":":
        drive = norm[0].lower()
        rest = [seg for seg in norm[2:].split("\\") if seg]
        if drive == "z":
            linux_cand = pathlib.Path("/" + "/".join(rest))
            if linux_cand.exists():
                return linux_cand, ""
            return _resolve_case_insensitive(pathlib.Path("/"), rest), ""
        if drive == "c":
            for prefix_id, drive_c in _candidate_prefixes(home_dir):
                resolved = _resolve_case_insensitive(drive_c, rest)
                if resolved is not None:
                    return resolved, prefix_id
    elif raw.startswith("/"):
        p = pathlib.Path(raw)
        if p.exists():
            return p, ""

    return None, ""


def _extract_png_from_ico(ico_bytes: bytes) -> bytes | None:
    if len(ico_bytes) < 6:
        return None
    _res, ico_type, count = struct.unpack_from("<HHH", ico_bytes, 0)
    if ico_type != 1 or count == 0:
        return None
    best_png: bytes | None = None
    best_area = -1
    for idx in range(count):
        off_hdr = 6 + idx * 16
        if off_hdr + 16 > len(ico_bytes):
            break
        w, h, _, _, _, _, size, off = struct.unpack_from("<BBBBHHII", ico_bytes, off_hdr)
        payload = ico_bytes[off : off + size]
        if payload.startswith(b"\x89PNG\r\n\x1a\n"):
            area = (w or 256) * (h or 256)
            if area > best_area:
                best_area = area
                best_png = payload
    return best_png


def _cache_ico_as_png(ico_path: pathlib.Path, icons_dir: pathlib.Path) -> pathlib.Path | None:
    if not ico_path.is_file():
        return None
    digest = hashlib.sha1(str(ico_path).encode("utf-8")).hexdigest()[:8]
    safe_stem = re.sub(r"[^a-z0-9_-]+", "-", ico_path.stem.lower()).strip("-") or "icon"
    out_png = icons_dir / f"{safe_stem}-{digest}.png"
    try:
        src_mtime = ico_path.stat().st_mtime
        if (
            out_png.is_file()
            and out_png.stat().st_size > 0
            and out_png.stat().st_mtime >= src_mtime
        ):
            return out_png
    except OSError:
        pass

    icons_dir.mkdir(parents=True, exist_ok=True)
    try:
        png_bytes = _extract_png_from_ico(ico_path.read_bytes())
        if png_bytes:
            out_png.write_bytes(png_bytes)
            return out_png
    except OSError:
        pass

    magick_bin = shutil.which("magick")
    if magick_bin:
        try:
            res = subprocess.run(
                [magick_bin, f"{ico_path}[0]", "-thumbnail", "128x128", str(out_png)],
                capture_output=True,
                timeout=3.0,
                check=False,
            )
            if res.returncode == 0 and out_png.is_file() and out_png.stat().st_size > 0:
                return out_png
        except Exception:
            pass
    return ico_path


def _find_exe_cached_icon(exe_path: pathlib.Path, icons_dir: pathlib.Path) -> str:
    if not icons_dir.is_dir():
        return ""
    dig = hashlib.sha1(str(exe_path).encode("utf-8")).hexdigest()[:8]
    for p in icons_dir.glob(f"*-{dig}.*"):
        if p.is_file() and p.stat().st_size > 0:
            return str(p)
    return ""


def _ensure_exe_icon(exe_path: pathlib.Path, icons_dir: pathlib.Path) -> str:
    cached = _find_exe_cached_icon(exe_path, icons_dir)
    if cached:
        return cached
    try:
        services_dir = pathlib.Path(__file__).resolve().parents[3] / "services"
        if services_dir.is_dir() and str(services_dir) not in sys.path:
            sys.path.insert(0, str(services_dir))
        from sidr_exe.manager import extract_exe_icon

        extracted = extract_exe_icon(exe_path, icons_dir=icons_dir)
        if extracted is not None:
            return str(extracted)
    except Exception:
        pass
    return ""


def parse_desktop_file(path: pathlib.Path) -> dict[str, Any]:
    """Parse [Desktop Entry] fields without letting [Desktop Action ...] overwrite Name/Icon."""
    data: dict[str, Any] = {
        "name": path.stem,
        "generic_name": "",
        "comment": "",
        "icon": "",
        "type": "Application",
        "url": "",
        "exec": "",
        "terminal": False,
        "hidden": False,
        "no_display": False,
        "categories": [],
        "mime_types": [],
        "startup_wm_class": "",
        "is_web_app": False,
        "web_app_slug": "",
        "web_app_url": "",
    }
    in_entry = False
    try:
        lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
    except OSError:
        return data

    for raw_ln in lines:
        ln = raw_ln.strip()
        if not ln or ln.startswith("#"):
            continue
        if ln.startswith("[") and ln.endswith("]"):
            sec = ln[1:-1].strip()
            if sec == "Desktop Entry":
                in_entry = True
                continue
            if in_entry:
                # Stop once we leave [Desktop Entry] (e.g. [Desktop Action ...])
                break
            continue
        if not in_entry or "=" not in ln:
            continue
        k, v = ln.split("=", 1)
        k = k.strip()
        v = v.strip()
        if k == "Name":
            data["name"] = v or data["name"]
        elif k == "GenericName":
            data["generic_name"] = v
        elif k == "Comment":
            data["comment"] = v
        elif k == "Icon":
            data["icon"] = v
        elif k == "Type":
            data["type"] = v
        elif k == "URL":
            data["url"] = v
        elif k == "Exec":
            data["exec"] = v
        elif k == "Terminal":
            data["terminal"] = v.lower() == "true"
        elif k == "Hidden":
            data["hidden"] = v.lower() == "true"
        elif k == "NoDisplay":
            data["no_display"] = v.lower() == "true"
        elif k == "Categories":
            data["categories"] = [c for c in v.split(";") if c]
        elif k == "MimeType":
            data["mime_types"] = [m for m in v.split(";") if m]
        elif k == "StartupWMClass":
            data["startup_wm_class"] = v
        elif k == "X-Sidr-WebApp":
            data["is_web_app"] = v.lower() == "true"
        elif k == "X-Sidr-WebApp-Slug":
            data["web_app_slug"] = v
        elif k == "X-Sidr-WebApp-URL":
            data["web_app_url"] = v
    if data["is_web_app"] and not data["web_app_slug"]:
        wm = str(data.get("startup_wm_class") or "")
        if wm.startswith("sidr-webapp-"):
            data["web_app_slug"] = wm.removeprefix("sidr-webapp-")
        else:
            data["web_app_slug"] = path.stem.removeprefix("sidr-webapp-")
    return data


def parse_url_file(path: pathlib.Path) -> dict[str, str]:
    """Parse Windows .url [InternetShortcut] file."""
    cp = configparser.ConfigParser(interpolation=None)
    try:
        cp.read_string(path.read_text(encoding="utf-8", errors="ignore"))
    except Exception:
        return {"url": "", "icon": ""}
    if cp.has_section("InternetShortcut"):
        return {
            "url": cp.get("InternetShortcut", "URL", fallback="").strip(),
            "icon": cp.get("InternetShortcut", "IconFile", fallback="").strip(),
        }
    return {"url": "", "icon": ""}


def _is_elf_binary(path: pathlib.Path) -> bool:
    try:
        with path.open("rb") as fh:
            return fh.read(4) == b"\x7fELF"
    except OSError:
        return False


def _read_folder_directory_icon(folder_path: pathlib.Path) -> str:
    dot_dir = folder_path / ".directory"
    if not dot_dir.is_file():
        return ""
    parsed = parse_desktop_file(dot_dir)
    return (parsed.get("icon") or "").strip()


def _gio_mime_and_icons(entry: pathlib.Path) -> tuple[str, list[str]]:
    """Query GLib/Gio content-type and themed icon names quickly without spawning subprocesses."""
    try:
        import gi  # type: ignore[import-untyped]

        gi.require_version("Gio", "2.0")
        from gi.repository import Gio  # type: ignore[import-untyped]

        gfile = Gio.File.new_for_path(str(entry))
        info = gfile.query_info(
            "standard::icon,standard::content-type", Gio.FileQueryInfoFlags.NONE, None
        )
        mime_type = str(info.get_content_type() or "")
        icon_obj = info.get_icon()
        names: list[str] = []
        if icon_obj is not None and hasattr(icon_obj, "get_names"):
            for n in icon_obj.get_names():
                if n and not str(n).endswith("-symbolic"):
                    names.append(str(n))
        return mime_type, names
    except Exception:
        return "", []


def resolve_file_type_icons(
    entry: pathlib.Path, is_dir: bool | None = None
) -> tuple[str, list[str]]:
    """Resolve (mime_type, ordered_icon_candidates) for any file or directory."""
    if is_dir is None:
        is_dir = entry.is_dir()

    candidates: list[str] = []
    if is_dir:
        dir_ic = _read_folder_directory_icon(entry)
        if dir_ic:
            candidates.append(dir_ic)
        special = _SPECIAL_FOLDER_ICONS.get(entry.name.lower())
        if special:
            candidates.extend(special)
        mime_type, gio_names = _gio_mime_and_icons(entry)
        candidates.extend(gio_names)
        candidates.extend(["folder", "inode-directory"])
        return mime_type or "inode/directory", list(dict.fromkeys(c for c in candidates if c))

    ext = entry.suffix.lower()
    if ext in _EXT_ICON_MAP:
        candidates.extend(_EXT_ICON_MAP[ext])

    mime_type, gio_names = _gio_mime_and_icons(entry)
    candidates.extend(gio_names)

    if not mime_type:
        guessed, _ = mimetypes.guess_type(str(entry))
        mime_type = guessed or "application/octet-stream"

    if "/" in mime_type:
        supertype = mime_type.split("/", 1)[0]
        candidates.append(mime_type.replace("/", "-"))
        if supertype in ("text", "audio", "video", "image", "font"):
            candidates.append(f"{supertype}-x-generic")
        elif supertype == "application":
            candidates.append("application-octet-stream")

    if os.access(entry, os.X_OK) and ext == "" and _is_elf_binary(entry):
        candidates.insert(0, "application-x-executable")

    candidates.extend(["text-x-generic", "application-octet-stream"])
    return mime_type, list(dict.fromkeys(c for c in candidates if c))


def scan_desktop(
    desktop_dir: pathlib.Path, home_dir: pathlib.Path | None = None
) -> list[dict[str, Any]]:
    """Scan *desktop_dir* and return normalized metadata items for DesktopCanvas.qml."""
    home = home_dir or pathlib.Path.home()
    icons_dir = home / ".local" / "share" / "sidr" / "icons"
    desktop_dir.mkdir(parents=True, exist_ok=True)
    out: list[dict[str, Any]] = []

    for entry in sorted(desktop_dir.iterdir(), key=lambda p: p.name.lower()):
        if entry.name.startswith("."):
            continue
        try:
            st = entry.stat()
        except OSError:
            continue

        is_dir = entry.is_dir()
        ext = "" if is_dir else entry.suffix.lower()
        ext_s = ext.lstrip(".")
        disp = entry.name
        ic = ""
        icon_candidates: list[str] = []
        mime_type, detected_icons = resolve_file_type_icons(entry, is_dir=is_dir)
        k_lbl = "Folder" if is_dir else (f"{ext_s.upper()} File" if ext_s else "File")
        is_desk = False
        is_shortcut = False
        is_img = not is_dir and ext in IMG_EXTS
        launch_kind = "dir" if is_dir else "file"
        target_path = str(entry)
        prefix_id = ""
        launch_args: list[str] = []
        launch_url = ""
        desktop_exec = ""
        desktop_terminal = False
        is_web_app = False
        web_app_slug = ""
        web_app_url = ""
        if is_dir:
            icon_name = "folder"
        elif is_img:
            icon_name = "image"
        elif mime_type.startswith("video/"):
            icon_name = "video"
        else:
            icon_name = "clipboard"
        sz_s = (
            f"{sum(1 for c in entry.iterdir() if not c.name.startswith('.'))} items"
            if is_dir
            else human_size(st.st_size)
        )

        if not is_dir and ext == ".desktop":
            is_desk = True
            desk = parse_desktop_file(entry)
            if desk.get("hidden"):
                continue
            disp = desk["name"] or entry.stem
            ic = desk["icon"]
            icon_name = "launcher"
            is_web_app = bool(desk.get("is_web_app"))
            web_app_slug = str(desk.get("web_app_slug") or "")
            web_app_url = str(desk.get("web_app_url") or "")
            if desk["type"].lower() == "link" and desk["url"]:
                launch_kind = "desktop_link"
                launch_url = desk["url"]
                k_lbl = "Web Shortcut"
                sz_s = "Link"
            else:
                launch_kind = "desktop_app"
                desktop_exec = desk["exec"]
                desktop_terminal = bool(desk["terminal"])
                k_lbl = "Web App" if is_web_app else "Application Shortcut"
                sz_s = "Web App" if is_web_app else "App"
        elif not is_dir and ext == ".lnk":
            is_shortcut = True
            lnk = parse_lnk_file(entry)
            disp = entry.stem or entry.name
            resolved_target, pid = resolve_windows_path(lnk["target"], home=home)
            raw_args = lnk["arguments"].strip()
            if raw_args:
                try:
                    launch_args = shlex.split(raw_args, posix=False)
                except ValueError:
                    launch_args = raw_args.split()

            if resolved_target is not None:
                target_path = str(resolved_target)
                prefix_id = pid
                if resolved_target.is_dir():
                    launch_kind = "dir"
                    k_lbl = "Folder Shortcut"
                    sz_s = "Shortcut"
                    icon_name = "folder"
                elif resolved_target.suffix.lower() == ".exe":
                    launch_kind = "lnk"
                    k_lbl = "Windows App Shortcut"
                    sz_s = "App"
                    icon_name = "window"
                else:
                    launch_kind = "lnk"
                    k_lbl = "File Shortcut"
                    sz_s = "Shortcut"
            else:
                launch_kind = "lnk"
                k_lbl = "Windows Shortcut"
                sz_s = "Shortcut"
                icon_name = "window"

            # Icon: prefer .lnk IconLocation if valid, else target .exe extracted icon
            if lnk["icon_location"]:
                icon_file_raw = lnk["icon_location"].split(",", 1)[0].strip()
                resolved_ic, _ = resolve_windows_path(icon_file_raw, home=home)
                if resolved_ic is not None and resolved_ic.is_file():
                    if resolved_ic.suffix.lower() == ".ico":
                        converted = _cache_ico_as_png(resolved_ic, icons_dir)
                        ic = str(converted) if converted else str(resolved_ic)
                    elif resolved_ic.suffix.lower() == ".exe":
                        ic = _ensure_exe_icon(resolved_ic, icons_dir)
                    elif resolved_ic.suffix.lower() in IMG_EXTS:
                        ic = str(resolved_ic)
            if not ic and resolved_target is not None and resolved_target.suffix.lower() == ".exe":
                ic = _ensure_exe_icon(resolved_target, icons_dir)
        elif not is_dir and ext == ".url":
            is_shortcut = True
            url_meta = parse_url_file(entry)
            disp = entry.stem or entry.name
            launch_kind = "url"
            launch_url = url_meta["url"]
            k_lbl = "Web Shortcut"
            sz_s = "Link"
            icon_name = "launcher"
        elif not is_dir and ext == ".exe":
            launch_kind = "exe"
            k_lbl = "Windows App (.exe)"
            icon_name = "window"
            ic = _ensure_exe_icon(entry, icons_dir)
        elif not is_dir and ext == ".appimage":
            launch_kind = "appimage"
            k_lbl = "AppImage Application"
            icon_name = "launcher"
            disp = entry.stem or entry.name
        elif not is_dir and os.access(entry, os.X_OK) and ext == "" and _is_elf_binary(entry):
            launch_kind = "native_exe"
            k_lbl = "Application"
            icon_name = "launcher"

        if not ic and not is_img:
            if is_desk:
                icon_candidates = ["application-x-desktop", "application-x-executable"]
            elif launch_kind == "url":
                if url_meta.get("icon"):
                    icon_candidates = [url_meta["icon"], *detected_icons]
                else:
                    icon_candidates = detected_icons
            elif launch_kind == "lnk":
                if target_path.lower().endswith(".exe"):
                    icon_candidates = [
                        "application-x-ms-dos-executable",
                        "application-x-ms-shortcut",
                        *detected_icons,
                    ]
                else:
                    icon_candidates = detected_icons
            else:
                icon_candidates = detected_icons
            icon_candidates = list(dict.fromkeys(c for c in icon_candidates if c))
            if icon_candidates:
                ic = icon_candidates[0]
        elif ic:
            icon_candidates = list(dict.fromkeys([ic, *detected_icons]))

        is_app_like = is_desk or launch_kind in (
            "lnk",
            "exe",
            "appimage",
            "native_exe",
            "desktop_app",
        )
        if is_dir:
            cat = "Folders"
        elif is_img:
            cat = "Images"
        elif is_app_like:
            cat = "Apps & EXEs"
        elif ext in DOC_EXTS:
            cat = "Documents"
        elif ext in ARC_EXTS:
            cat = "Archives"
        else:
            cat = "Other"

        mt_s = datetime.datetime.fromtimestamp(st.st_mtime).strftime("%Y-%m-%d %H:%M")
        out.append(
            {
                "name": entry.name,
                "displayName": disp,
                "path": str(entry),
                "isDir": is_dir,
                "isDesktop": is_desk,
                "isShortcut": is_shortcut,
                "isImage": is_img,
                "iconPath": ic,
                "iconCandidates": icon_candidates,
                "iconName": icon_name,
                "mimeType": mime_type,
                "ext": ext_s,
                "kindLabel": k_lbl,
                "stackCategory": cat,
                "sizeBytes": 0 if is_dir else st.st_size,
                "sizeStr": sz_s,
                "mtime": st.st_mtime,
                "mtimeStr": mt_s,
                "launchKind": launch_kind,
                "targetPath": target_path,
                "prefixId": prefix_id,
                "launchArgs": launch_args,
                "launchUrl": launch_url,
                "desktopExec": desktop_exec,
                "desktopTerminal": desktop_terminal,
                "isWebApp": is_web_app,
                "webAppSlug": web_app_slug,
                "webAppUrl": web_app_url,
            }
        )

    return out


def _application_search_dirs(home_dir: pathlib.Path | None = None) -> list[pathlib.Path]:
    home = home_dir or pathlib.Path.home()
    return [
        home / ".local" / "share" / "applications",
        home / ".local" / "share" / "flatpak" / "exports" / "share" / "applications",
        pathlib.Path("/usr/local/share/applications"),
        pathlib.Path("/usr/share/applications"),
        pathlib.Path("/var/lib/flatpak/exports/share/applications"),
    ]


def _find_desktop_file(
    desktop_id: str, home_dir: pathlib.Path | None = None
) -> pathlib.Path | None:
    for d in _application_search_dirs(home_dir):
        cand = d / desktop_id
        if cand.is_file():
            return cand
    return None


def _query_mime_type(target_file: pathlib.Path) -> str:
    if target_file.is_dir():
        return "inode/directory"
    try:
        res = subprocess.run(
            ["xdg-mime", "query", "filetype", str(target_file)],
            capture_output=True,
            text=True,
            timeout=2.0,
            check=False,
        )
        mime = (res.stdout or "").strip()
        if mime:
            return mime
    except Exception:
        pass
    guessed, _ = mimetypes.guess_type(str(target_file))
    return guessed or "application/octet-stream"


def _query_gio_mime(mime_type: str) -> tuple[str, list[str]]:
    if not mime_type:
        return "", []
    default_id = ""
    recommended: list[str] = []
    try:
        res = subprocess.run(
            ["gio", "mime", mime_type],
            capture_output=True,
            text=True,
            timeout=2.0,
            check=False,
        )
        for ln in (res.stdout or "").splitlines():
            stripped = ln.strip()
            if not stripped:
                continue
            if stripped.startswith("Default application") and ":" in stripped:
                cand = stripped.split(":", 1)[1].strip()
                if cand.endswith(".desktop") and " " not in cand:
                    default_id = cand
            elif stripped.endswith(".desktop") and " " not in stripped:
                recommended.append(stripped)
    except Exception:
        pass
    if not default_id:
        try:
            res = subprocess.run(
                ["xdg-mime", "query", "default", mime_type],
                capture_output=True,
                text=True,
                timeout=2.0,
                check=False,
            )
            cand = (res.stdout or "").strip()
            if cand.endswith(".desktop") and " " not in cand:
                default_id = cand
        except Exception:
            pass
    ordered = list(dict.fromkeys(([default_id] if default_id else []) + recommended))
    return default_id, ordered


def _discover_desktop_apps(home_dir: pathlib.Path | None = None) -> dict[str, dict[str, Any]]:
    apps: dict[str, dict[str, Any]] = {}
    for app_dir in _application_search_dirs(home_dir):
        if not app_dir.is_dir():
            continue
        try:
            entries = sorted(app_dir.glob("*.desktop"), key=lambda p: p.name.lower())
        except OSError:
            continue
        for p in entries:
            desk_id = p.name
            if desk_id in apps:
                continue
            parsed = parse_desktop_file(p)
            if parsed.get("hidden"):
                continue
            if str(parsed.get("type", "Application")).lower() != "application":
                continue
            if not parsed.get("exec"):
                continue
            apps[desk_id] = {
                "desktopId": desk_id,
                "desktopPath": str(p),
                "name": parsed["name"] or desk_id.removesuffix(".desktop"),
                "genericName": parsed.get("generic_name", ""),
                "comment": parsed.get("comment", ""),
                "icon": parsed.get("icon", ""),
                "exec": parsed.get("exec", ""),
                "terminal": bool(parsed.get("terminal", False)),
                "noDisplay": bool(parsed.get("no_display", False)),
                "categories": parsed.get("categories", []),
                "mimeTypes": parsed.get("mime_types", []),
                "isSidr": desk_id.startswith("sidr-") or "Sidr" in parsed.get("comment", ""),
            }
    return apps


def _resolve_hybrid_run_bin(home_dir: pathlib.Path | None = None) -> str:
    home = home_dir or pathlib.Path.home()
    candidates = [
        pathlib.Path(__file__).resolve().parents[3] / "bin" / "hybrid-run",
        home / ".local" / "bin" / "hybrid-run",
    ]
    for c in candidates:
        if c.is_file() and os.access(c, os.X_OK):
            return str(c)
    return shutil.which("hybrid-run") or "hybrid-run"


def _resolve_terminal_argv(inner_argv: list[str]) -> list[str]:
    if shutil.which("kitty"):
        return ["kitty", "-e", *inner_argv]
    if shutil.which("konsole"):
        return ["konsole", "-e", *inner_argv]
    if shutil.which("xdg-terminal-exec"):
        return ["xdg-terminal-exec", *inner_argv]
    return inner_argv


def _expand_desktop_exec(
    exec_str: str,
    target_file: pathlib.Path,
    desktop_path: pathlib.Path | None = None,
    app_name: str = "",
) -> list[str]:
    """Expand Desktop Entry Exec= field codes for launching *target_file*."""
    try:
        tokens = shlex.split(exec_str)
    except ValueError:
        tokens = exec_str.split()
    out: list[str] = []
    target_str = str(target_file)
    target_uri = target_file.as_uri() if target_file.is_absolute() else target_str
    replaced_target = False

    for tok in tokens:
        if tok in ("%f", "%F"):
            out.append(target_str)
            replaced_target = True
        elif tok in ("%u", "%U"):
            out.append(target_uri)
            replaced_target = True
        elif tok == "%c":
            out.append(app_name or (desktop_path.stem if desktop_path else ""))
        elif tok == "%k":
            if desktop_path is not None:
                out.append(str(desktop_path))
        elif tok in ("%i", "%d", "%D", "%n", "%N", "%v", "%m"):
            continue
        elif any(code in tok for code in ("%f", "%F", "%u", "%U", "%c", "%k", "%%")):
            expanded = (
                tok.replace("%%", "\x00PCT\x00")
                .replace("%f", target_str)
                .replace("%F", target_str)
                .replace("%u", target_uri)
                .replace("%U", target_uri)
                .replace("%c", app_name)
                .replace("%k", str(desktop_path) if desktop_path else "")
                .replace("\x00PCT\x00", "%")
            )
            if any(c in tok for c in ("%f", "%F", "%u", "%U")):
                replaced_target = True
            out.append(expanded)
        else:
            out.append(tok)

    if not replaced_target:
        out.append(target_str)
    return out


def get_open_with_data(
    target_file: pathlib.Path, home_dir: pathlib.Path | None = None
) -> dict[str, Any]:
    """Return macOS-style Open With metadata, recommended handlers, and all applications."""
    home = home_dir or pathlib.Path.home()
    if not target_file.exists():
        return {"ok": False, "error": f"File not found: {target_file}", "apps": []}

    is_dir = target_file.is_dir()
    ext = "" if is_dir else target_file.suffix.lower()
    ext_s = ext.lstrip(".")
    mime_type = _query_mime_type(target_file)
    default_id, gio_rec = _query_gio_mime(mime_type)
    all_apps = _discover_desktop_apps(home)

    is_win_app = not is_dir and ext in (".lnk", ".exe")
    is_desktop_file = not is_dir and ext == ".desktop"
    is_appimage = not is_dir and ext == ".appimage"
    is_native_exe = (
        not is_dir and os.access(target_file, os.X_OK) and ext == "" and _is_elf_binary(target_file)
    )
    is_url_file = not is_dir and ext == ".url"
    is_app = is_desktop_file or is_win_app or is_appimage or is_native_exe

    display_name = target_file.name
    kind_label = "Folder" if is_dir else (f"{ext_s.upper()} File" if ext_s else "File")
    virtual_entries: list[dict[str, Any]] = []
    extra_rec_ids: list[str] = []

    if is_win_app:
        kind_label = "Windows App Shortcut" if ext == ".lnk" else "Windows Application (.exe)"
        if ext == ".lnk":
            display_name = target_file.stem or target_file.name
        virtual_entries.append(
            {
                "desktopId": "__sidr_hybrid_run__",
                "desktopPath": "",
                "name": "Sidr Hybrid Wine Runner",
                "genericName": "Windows Compatibility Layer",
                "comment": "Launch with Sidr Wine prefix & hybrid-run",
                "icon": "wine",
                "exec": _resolve_hybrid_run_bin(home),
                "terminal": False,
                "categories": ["System", "Emulator"],
                "recommended": True,
                "isDefault": not bool(default_id),
                "isVirtual": True,
                "isSidr": True,
            }
        )
        _, text_recs = _query_gio_mime("text/plain")
        extra_rec_ids.extend(text_recs[:3])
    elif is_desktop_file:
        desk = parse_desktop_file(target_file)
        display_name = desk.get("name") or target_file.stem
        kind_label = (
            "Web Shortcut" if desk.get("type", "").lower() == "link" else "Application Shortcut"
        )
        virtual_entries.append(
            {
                "desktopId": "__launch_desktop__",
                "desktopPath": str(target_file),
                "name": f"Launch {display_name}",
                "genericName": "Run Desktop Shortcut",
                "comment": desk.get("exec") or desk.get("url") or "Open shortcut directly",
                "icon": desk.get("icon") or "application-x-executable",
                "exec": desk.get("exec") or "",
                "terminal": bool(desk.get("terminal", False)),
                "categories": desk.get("categories", []),
                "recommended": True,
                "isDefault": not bool(default_id),
                "isVirtual": True,
                "isSidr": False,
            }
        )
        _, text_recs = _query_gio_mime("text/plain")
        extra_rec_ids.extend(text_recs)
    elif is_appimage or is_native_exe:
        kind_label = "AppImage Application" if is_appimage else "Executable Binary"
        if is_appimage:
            display_name = target_file.stem or target_file.name
        virtual_entries.append(
            {
                "desktopId": "__launch_self__",
                "desktopPath": "",
                "name": f"Run {display_name}",
                "genericName": "Execute Directly",
                "comment": str(target_file),
                "icon": "application-x-executable",
                "exec": str(target_file),
                "terminal": False,
                "categories": ["Application"],
                "recommended": True,
                "isDefault": not bool(default_id),
                "isVirtual": True,
                "isSidr": False,
            }
        )
    elif is_url_file:
        display_name = target_file.stem or target_file.name
        kind_label = "Web Shortcut (.url)"
        _, web_recs = _query_gio_mime("x-scheme-handler/https")
        _, text_recs = _query_gio_mime("text/plain")
        extra_rec_ids.extend(web_recs + text_recs)
    elif is_dir:
        _, dir_recs = _query_gio_mime("inode/directory")
        extra_rec_ids.extend(dir_recs)
        for term_id in ("kitty.desktop", "kitty-open.desktop", "org.kde.konsole.desktop"):
            if term_id in all_apps:
                extra_rec_ids.append(term_id)

    rec_set: set[str] = set(gio_rec) | set(extra_rec_ids)
    mime_super = mime_type.split("/", 1)[0] + "/*" if "/" in mime_type else ""
    for desk_id, app in all_apps.items():
        declared = app.get("mimeTypes") or []
        if mime_type in declared or (mime_super and mime_super in declared):
            rec_set.add(desk_id)

    rows: list[dict[str, Any]] = list(virtual_entries)
    for desk_id, app in all_apps.items():
        is_def = desk_id == default_id
        is_rec = is_def or (desk_id in rec_set)
        if app["noDisplay"] and not is_rec:
            continue
        rows.append(
            {
                "desktopId": desk_id,
                "desktopPath": app["desktopPath"],
                "name": app["name"],
                "genericName": app["genericName"],
                "comment": app["comment"],
                "icon": app["icon"],
                "exec": app["exec"],
                "terminal": app["terminal"],
                "categories": app["categories"],
                "recommended": is_rec,
                "isDefault": is_def,
                "isVirtual": False,
                "isSidr": app["isSidr"],
            }
        )

    rows.sort(
        key=lambda r: (
            0 if r["isDefault"] else (1 if r.get("isVirtual") else (2 if r["recommended"] else 3)),
            str(r["name"]).lower(),
            str(r["desktopId"]).lower(),
        )
    )

    default_name = ""
    for r in rows:
        if r["isDefault"]:
            default_name = r["name"]
            break

    _, file_icon_candidates = resolve_file_type_icons(target_file, is_dir=is_dir)

    return {
        "ok": True,
        "file": {
            "name": target_file.name,
            "displayName": display_name,
            "path": str(target_file),
            "mimeType": mime_type,
            "kindLabel": kind_label,
            "isDir": is_dir,
            "isApp": is_app,
            "ext": ext_s,
            "iconCandidates": file_icon_candidates,
            "defaultAppId": default_id,
            "defaultAppName": default_name,
        },
        "apps": rows,
    }


def set_default_app(mime_type: str, desktop_id: str) -> bool:
    """Persist *desktop_id* as default handler for *mime_type* via xdg-mime & gio."""
    if not mime_type or not desktop_id or desktop_id.startswith("__"):
        return False
    ok = False
    if shutil.which("xdg-mime"):
        res = subprocess.run(
            ["xdg-mime", "default", desktop_id, mime_type], capture_output=True, check=False
        )
        ok = ok or (res.returncode == 0)
    if shutil.which("gio"):
        res = subprocess.run(
            ["gio", "mime", mime_type, desktop_id], capture_output=True, check=False
        )
        ok = ok or (res.returncode == 0)
    return ok


def launch_open_with(
    target_file: pathlib.Path,
    *,
    desktop_id: str = "",
    desktop_path: str = "",
    custom_cmd: str = "",
    mime_type: str = "",
    always_open: bool = False,
    force_terminal: bool = False,
    set_default_only: bool = False,
    home_dir: pathlib.Path | None = None,
) -> int:
    """Apply optional 'Always Open With' default and launch *target_file* with chosen app."""
    home = home_dir or pathlib.Path.home()
    if not target_file.exists():
        return 1

    eff_mime = mime_type or _query_mime_type(target_file)
    if (
        (always_open or set_default_only)
        and desktop_id
        and not desktop_id.startswith("__")
        and not custom_cmd
    ):
        set_default_app(eff_mime, desktop_id)

    if set_default_only:
        return 0

    if custom_cmd.strip():
        argv = _expand_desktop_exec(custom_cmd.strip(), target_file)
        if force_terminal:
            argv = _resolve_terminal_argv(argv)
        subprocess.Popen(argv, start_new_session=True)
        return 0

    if desktop_id == "__sidr_hybrid_run__":
        hybrid_bin = _resolve_hybrid_run_bin(home)
        if target_file.suffix.lower() == ".lnk":
            lnk = parse_lnk_file(target_file)
            resolved_target, pid = resolve_windows_path(lnk["target"], home=home)
            raw_args = (lnk.get("arguments") or "").strip()
            extra_args: list[str] = []
            if raw_args:
                try:
                    extra_args = shlex.split(raw_args, posix=False)
                except ValueError:
                    extra_args = raw_args.split()
            exe_arg = str(resolved_target) if resolved_target is not None else str(target_file)
            cmd = [hybrid_bin]
            if pid:
                cmd.extend(["--prefix", pid])
            cmd.append(exe_arg)
            cmd.extend(extra_args)
        else:
            cmd = [hybrid_bin, str(target_file)]
        if force_terminal:
            cmd = _resolve_terminal_argv(cmd)
        subprocess.Popen(cmd, start_new_session=True)
        return 0

    if desktop_id == "__launch_desktop__":
        if shutil.which("gio"):
            subprocess.Popen(["gio", "launch", str(target_file)], start_new_session=True)
        elif shutil.which("kioclient"):
            subprocess.Popen(["kioclient", "exec", str(target_file)], start_new_session=True)
        return 0

    if desktop_id == "__launch_self__":
        with contextlib.suppress(OSError):
            target_file.chmod(target_file.stat().st_mode | 0o111)
        cmd = [str(target_file)]
        if force_terminal:
            cmd = _resolve_terminal_argv(cmd)
        subprocess.Popen(cmd, start_new_session=True)
        return 0

    d_path = pathlib.Path(desktop_path) if desktop_path else None
    if (d_path is None or not d_path.is_file()) and desktop_id:
        d_path = _find_desktop_file(desktop_id, home)
    if d_path is None or not d_path.is_file():
        subprocess.Popen(["xdg-open", str(target_file)], start_new_session=True)
        return 0

    parsed = parse_desktop_file(d_path)
    exec_str = parsed.get("exec") or ""
    needs_term = bool(parsed.get("terminal")) or force_terminal
    has_placeholder = any(tok in exec_str for tok in ("%f", "%F", "%u", "%U"))

    if needs_term or not has_placeholder or not shutil.which("gio"):
        argv = _expand_desktop_exec(exec_str, target_file, d_path, parsed.get("name", ""))
        if needs_term:
            argv = _resolve_terminal_argv(argv)
        subprocess.Popen(argv, start_new_session=True)
    else:
        subprocess.Popen(["gio", "launch", str(d_path), str(target_file)], start_new_session=True)
    return 0


def open_with_dialog(target_file: pathlib.Path) -> int:
    """Show a fallback native GUI Open With picker via kdialog and launch the selected app."""
    data = get_open_with_data(target_file)
    if not data.get("ok"):
        return 1
    apps = data.get("apps") or []
    menu_args: list[str] = []
    by_id: dict[str, dict[str, Any]] = {}
    for app in apps:
        if not app.get("recommended") and len(menu_args) >= 24:
            continue
        did = app["desktopId"]
        by_id[did] = app
        menu_args.extend([did, f"{app['name']} ({did.removesuffix('.desktop')})"])

    if not menu_args or not shutil.which("kdialog"):
        subprocess.Popen(["xdg-open", str(target_file)], start_new_session=True)
        return 0

    dlg = subprocess.run(
        [
            "kdialog",
            "--title",
            "Open With…",
            "--menu",
            f"Choose an application to open {target_file.name}:",
            *menu_args,
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    chosen = (dlg.stdout or "").strip()
    if dlg.returncode != 0 or not chosen:
        return 0
    picked = by_id.get(chosen)
    if picked is not None:
        return launch_open_with(
            target_file,
            desktop_id=picked["desktopId"],
            desktop_path=picked.get("desktopPath", ""),
            mime_type=data.get("file", {}).get("mimeType", ""),
        )
    return 0


def main(argv: list[str] | None = None) -> int:
    args = argv if argv is not None else sys.argv[1:]
    if len(args) >= 2 and args[0] == "scan":
        print(json.dumps(scan_desktop(pathlib.Path(args[1]))))
        return 0
    if len(args) >= 2 and args[0] == "open-with":
        return open_with_dialog(pathlib.Path(args[1]))
    if len(args) >= 2 and args[0] == "open-with-list":
        print(json.dumps(get_open_with_data(pathlib.Path(args[1]))))
        return 0
    if len(args) >= 2 and args[0] == "open-with-launch":
        import argparse

        ap = argparse.ArgumentParser(prog="desktop_items.py open-with-launch")
        ap.add_argument("target")
        ap.add_argument("--desktop-id", default="")
        ap.add_argument("--desktop-path", default="")
        ap.add_argument("--custom-cmd", default="")
        ap.add_argument("--mime", default="")
        ap.add_argument("--always", action="store_true")
        ap.add_argument("--terminal", action="store_true")
        ap.add_argument("--set-default-only", action="store_true")
        ns = ap.parse_args(args[1:])
        return launch_open_with(
            pathlib.Path(ns.target),
            desktop_id=ns.desktop_id,
            desktop_path=ns.desktop_path,
            custom_cmd=ns.custom_cmd,
            mime_type=ns.mime,
            always_open=ns.always,
            force_terminal=ns.terminal,
            set_default_only=ns.set_default_only,
        )
    if len(args) == 1:
        print(json.dumps(scan_desktop(pathlib.Path(args[0]))))
        return 0
    print(
        "Usage: desktop_items.py [scan <desktop_dir> | open-with <file> | "
        "open-with-list <file> | open-with-launch <file> ...]",
        file=sys.stderr,
    )
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
