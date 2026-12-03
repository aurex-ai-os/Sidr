#!/usr/bin/env python3
"""Zero-idle-RAM Spotlight search, Quick Look preview, dictionary, FX, and bookmark helper."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shlex
import shutil
import sqlite3
import struct
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

CACHE_ROOT = Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache")) / "sidr"
QL_CACHE = CACHE_ROOT / "quicklook"
FX_CACHE = CACHE_ROOT / "fx-rates.json"
DICT_CACHE = CACHE_ROOT / "dict-cache.json"

KIND_EXTS: dict[str, set[str]] = {
    "pdf": {".pdf"},
    "img": {".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg", ".bmp", ".tiff", ".tif", ".avif"},
    "image": {".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg", ".bmp", ".tiff", ".tif", ".avif"},
    "picture": {".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg", ".bmp", ".tiff", ".tif", ".avif"},
    "doc": {".md", ".txt", ".pdf", ".doc", ".docx", ".odt", ".rtf", ".csv", ".org", ".tex"},
    "document": {".md", ".txt", ".pdf", ".doc", ".docx", ".odt", ".rtf", ".csv", ".org", ".tex"},
    "text": {".txt", ".md", ".rtf", ".log", ".org", ".csv", ".tsv"},
    "video": {".mp4", ".webm", ".mkv", ".mov", ".avi", ".m4v"},
    "movie": {".mp4", ".webm", ".mkv", ".mov", ".avi", ".m4v"},
    "audio": {".mp3", ".flac", ".ogg", ".wav", ".m4a", ".opus", ".aac"},
    "music": {".mp3", ".flac", ".ogg", ".wav", ".m4a", ".opus", ".aac"},
    "code": {
        ".py", ".js", ".ts", ".tsx", ".jsx", ".qml", ".cpp", ".hpp", ".c", ".h",
        ".rs", ".go", ".lua", ".sh", ".bash", ".zsh", ".json", ".toml", ".yaml", ".yml",
        ".css", ".html", ".sql",
    },
    "archive": {".zip", ".tar", ".gz", ".xz", ".zst", ".7z", ".rar"},
    "exe": {".exe"},
    "windows": {".exe"},
}

TEXT_PREVIEW_EXTS = KIND_EXTS["code"] | {
    ".txt", ".md", ".log", ".conf", ".ini", ".cfg", ".env", ".csv", ".tsv", ".xml", ".desktop",
}

DEFAULT_FX_RATES: dict[str, float] = {
    "USD": 1.0,
    "INR": 84.50,
    "EUR": 0.92,
    "GBP": 0.79,
    "JPY": 152.0,
    "CAD": 1.39,
    "AUD": 1.53,
    "CHF": 0.88,
    "CNY": 7.24,
    "SGD": 1.34,
    "AED": 3.6725,
    "KRW": 1390.0,
    "BRL": 5.80,
    "MXN": 20.30,
}

COMPACT_DICT: dict[str, dict[str, Any]] = {
    "ephemeral": {"pos": "adjective", "defs": ["Lasting for a very short time; transitory."]},
    "idempotent": {"pos": "adjective", "defs": ["Denoting an operation that produces the same result whether applied once or multiple times."]},
    "compositor": {"pos": "noun", "defs": ["Display server subsystem that composites application buffers onto output surfaces."]},
    "latency": {"pos": "noun", "defs": ["Time delay between an input trigger and the resulting system response."]},
    "daemon": {"pos": "noun", "defs": ["Background service process running continuously without direct user interaction."]},
    "heuristic": {"pos": "noun", "defs": ["Practical rule or approximation method enabling rapid problem-solving or ranking."]},
    "sandbox": {"pos": "noun", "defs": ["Isolated execution environment restricting filesystem, network, and privilege access."]},
    "wayland": {"pos": "noun", "defs": ["Modern Linux display protocol separating client buffer creation from compositor presentation."]},
    "ubiquitous": {"pos": "adjective", "defs": ["Present, appearing, or found everywhere."]},
    "pragmatic": {"pos": "adjective", "defs": ["Dealing with things sensibly and realistically in a practical way."]},
    "resilient": {"pos": "adjective", "defs": ["Able to withstand or recover quickly from difficult conditions or failures."]},
    "serendipity": {"pos": "noun", "defs": ["Occurrence of finding valuable or agreeable things by fortunate chance."]},
    "lucid": {"pos": "adjective", "defs": ["Expressed clearly; easy to understand."]},
    "bespoke": {"pos": "adjective", "defs": ["Made for a particular customer or purpose; custom-crafted."]},
    "sidr": {"pos": "noun", "defs": ["Lote tree; also Sidr, the Wayland Liquid Glass desktop shell."]},
}


def human_size(num: int) -> str:
    val = float(num)
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if val < 1024.0 or unit == "TB":
            return f"{int(val)} {unit}" if unit == "B" else f"{val:.1f} {unit}"
        val /= 1024.0
    return f"{num} B"


def format_mtime(ts: float) -> str:
    delta = max(0.0, time.time() - ts)
    if delta < 60:
        return "Just now"
    if delta < 3600:
        return f"{int(delta // 60)}m ago"
    if delta < 86400:
        return f"{int(delta // 3600)}h ago"
    if delta < 86400 * 30:
        return f"{int(delta // 86400)}d ago"
    return time.strftime("%Y-%m-%d", time.localtime(ts))


def parse_size_filter(raw: str) -> tuple[str, int] | None:
    m = re.match(r"^\s*([<>]=?|=)?\s*(\d+(?:\.\d+)?)\s*(b|kb|k|mb|m|gb|g)?\s*$", raw, re.I)
    if not m:
        return None
    op = m.group(1) or ">"
    num = float(m.group(2))
    unit = (m.group(3) or "b").lower()
    mult = {"b": 1, "k": 1024, "kb": 1024, "m": 1024**2, "mb": 1024**2, "g": 1024**3, "gb": 1024**3}.get(unit, 1)
    return (op, int(num * mult))


def parse_single_date(s: str) -> tuple[float, float] | None:
    import datetime as _dt
    now_dt = _dt.datetime.now()
    today_start = now_dt.replace(hour=0, minute=0, second=0, microsecond=0).timestamp()
    sl = s.strip().lower().replace("_", " ")
    now = time.time()
    if sl in ("today", "1d", "24h"):
        return (today_start, now + 86400)
    if sl == "yesterday":
        return (today_start - 86400, today_start)
    if sl in ("week", "this week", "thisweek", "7d"):
        return (now - 86400 * 7, now + 86400)
    if sl in ("month", "this month", "thismonth", "30d"):
        return (now - 86400 * 30, now + 86400)
    if sl in ("year", "this year", "thisyear", "365d"):
        return (now - 86400 * 365, now + 86400)
    m = re.match(r"^(\d+)([hdw])$", sl)
    if m:
        val = int(m.group(1))
        unit = {"h": 3600, "d": 86400, "w": 86400 * 7}[m.group(2)]
        return (now - val * unit, now + 86400)
    for fmt in ("%Y-%m-%d", "%m/%d/%Y", "%d/%m/%Y"):
        try:
            dt = _dt.datetime.strptime(s.strip(), fmt)
            start = dt.timestamp()
            return (start, start + 86400)
        except ValueError:
            continue
    return None


def parse_date_filter(raw: str) -> tuple[float | None, float | None]:
    s = raw.strip()
    if s.startswith(">") or s.startswith("<"):
        op = s[0]
        parsed = parse_single_date(s[1:])
        if not parsed:
            return (None, None)
        return (parsed[0], None) if op == ">" else (None, parsed[1])
    if "-" in s and not re.match(r"^\d{4}-\d{2}-\d{2}$", s):
        parts = s.split("-", 1)
        left = parse_single_date(parts[0])
        right = parse_single_date(parts[1])
        if left and right:
            return (left[0], right[1])
    single = parse_single_date(s)
    return single if single else (None, None)


def tokenize_query(raw_query: str) -> list[str]:
    tokens: list[str] = []
    cur: list[str] = []
    in_quote = False
    for ch in raw_query.strip():
        if ch == '"':
            in_quote = not in_quote
            if not in_quote and cur:
                tokens.append('"' + "".join(cur) + '"')
                cur = []
        elif ch.isspace() and not in_quote:
            if cur:
                tokens.append("".join(cur))
                cur = []
        else:
            cur.append(ch)
    if cur:
        val = "".join(cur)
        tokens.append(('"' + val + '"') if in_quote else val)
    return tokens


def parse_query(raw_query: str) -> dict[str, Any]:
    tokens = tokenize_query(raw_query)
    or_groups: list[list[str]] = [[]]
    exclude_terms: list[str] = []
    kind: str | None = None
    ext: str | None = None
    name_term: str | None = None
    contains: str | None = None
    author: str | None = None
    size_cond: tuple[str, int] | None = None
    mod_range: tuple[float | None, float | None] = (None, None)
    cre_range: tuple[float | None, float | None] = (None, None)

    slash_map = {
        "/pdf": "pdf",
        "/img": "img",
        "/doc": "doc",
        "/video": "video",
        "/audio": "audio",
        "/folder": "folder",
        "/exe": "exe",
    }

    negate_next = False
    for tok in tokens:
        if tok == "AND":
            continue
        if tok == "OR":
            if or_groups[-1]:
                or_groups.append([])
            negate_next = False
            continue
        if tok == "NOT":
            negate_next = True
            continue

        tl = tok.lower()
        if tl in slash_map:
            kind = slash_map[tl]
            negate_next = False
            continue
        if tl.startswith("kind:") and len(tok) > 5:
            kind = tl[5:]
            negate_next = False
            continue
        if tl.startswith("ext:") and len(tok) > 4:
            e = tl[4:].lstrip(".")
            ext = "." + e
            negate_next = False
            continue
        if tl.startswith("name:") and len(tok) > 5:
            name_term = tl[5:].strip('"')
            negate_next = False
            continue
        if tl.startswith("contains:") and len(tok) > 9:
            contains = tok[9:].strip('"')
            negate_next = False
            continue
        if tl.startswith("author:") and len(tok) > 7:
            author = tok[7:].strip('"').lower()
            negate_next = False
            continue
        if tl.startswith("size:") and len(tok) > 5:
            size_cond = parse_size_filter(tok[5:])
            negate_next = False
            continue
        if tl.startswith("modified:") and len(tok) > 9:
            mod_range = parse_date_filter(tok[9:])
            negate_next = False
            continue
        if tl.startswith("created:") and len(tok) > 8:
            cre_range = parse_date_filter(tok[8:])
            negate_next = False
            continue

        clean = tok.strip('"').lower()
        if not clean:
            continue
        if negate_next or (tok.startswith("-") and len(tok) > 1):
            exclude_terms.append(clean.lstrip("-"))
            negate_next = False
        else:
            or_groups[-1].append(clean)

    or_groups = [g for g in or_groups if g]
    flat_terms = [t for g in or_groups for t in g]

    return {
        "free": " ".join(flat_terms).strip(),
        "or_groups": or_groups,
        "exclude_terms": exclude_terms,
        "kind": kind,
        "ext": ext,
        "name": name_term,
        "contains": contains,
        "author": author,
        "size": size_cond,
        "mod_range": mod_range,
        "cre_range": cre_range,
    }


def detect_backend() -> str:
    if shutil.which("fd"):
        return "fd"
    if shutil.which("fdfind"):
        return "fdfind"
    if shutil.which("rg"):
        return "rg"
    if shutil.which("balooctl6"):
        return "balooctl6"
    if shutil.which("balooctl"):
        return "balooctl"
    if shutil.which("tracker3"):
        return "tracker3"
    return "scandir"


_ALNUM_RE = re.compile(r"[^a-z0-9]+")
_WINE_STUB_DIRS = frozenset(
    {"common files", "internet explorer", "windows media player", "windows nt"}
)
_EXE_HELPER_RE = re.compile(
    r"^(unins\d*|uninstall|maintenancetool|vcredist.*|dxsetup|7zg|.*helper.*|.*updater.*|.*crash.*|.*reporter.*)\.exe$",
    re.I,
)
_EXE_COMPAT_RE = re.compile(r"(32bit|[-_]win7\b|compat|legacy)", re.I)
_GENERIC_WIN_PARENTS = frozenset(
    {
        "program files",
        "program files (x86)",
        "bin",
        "app",
        "x64",
        "x86",
        "dist",
        "appdata",
        "roaming",
        "local",
        "programs",
    }
)


def _alnum(text: str) -> str:
    return _ALNUM_RE.sub("", text.lower())


def _pe_subsystem(exe_path: Path) -> int:
    """Return PE OptionalHeader.Subsystem (2=GUI, 3=CUI, 0=unknown)."""
    try:
        with exe_path.open("rb") as fh:
            head = fh.read(2048)
        if len(head) < 0x40 or head[:2] != b"MZ":
            return 0
        e_lfanew = struct.unpack_from("<I", head, 0x3C)[0]
        if e_lfanew + 96 > len(head) or head[e_lfanew : e_lfanew + 4] != b"PE\x00\x00":
            return 0
        opt_off = e_lfanew + 24
        return int(struct.unpack_from("<H", head, opt_off + 68)[0])
    except OSError:
        return 0


def _resolve_exe_icon(exe_path: Path) -> str:
    """Resolve or extract cached PNG/ICO icon for a Windows .exe binary."""
    icons_dir = Path.home() / ".local" / "share" / "sidr" / "icons"
    digest = hashlib.sha1(str(exe_path).encode("utf-8")).hexdigest()[:8]
    if icons_dir.is_dir():
        for pat in (f"*-{digest}.png", f"*-{digest}.ico"):
            matches = list(icons_dir.glob(pat))
            if matches:
                return str(matches[0])
    try:
        repo_services = Path(__file__).resolve().parents[3] / "services"
        if str(repo_services) not in sys.path:
            sys.path.insert(0, str(repo_services))
        from sidr_exe.manager import extract_exe_icon

        extracted = extract_exe_icon(exe_path, icons_dir=icons_dir)
        if extracted is not None:
            return str(extracted)
    except Exception:
        pass
    return ""


def _read_sidr_win_desktop_map() -> dict[str, dict[str, str]]:
    """Map resolved installed .exe paths -> desktop entry metadata (only existing binaries)."""
    apps_dir = Path.home() / ".local" / "share" / "applications"
    mapping: dict[str, dict[str, str]] = {}
    if not apps_dir.is_dir():
        return mapping
    for desk in apps_dir.glob("sidr-win-*.desktop"):
        try:
            fields: dict[str, str] = {}
            for line in desk.read_text(encoding="utf-8", errors="ignore").splitlines():
                if "=" in line and not line.startswith("#"):
                    k, v = line.split("=", 1)
                    fields[k.strip()] = v.strip()
            exec_line = fields.get("Exec", "")
            exe_match = re.search(r"'([^']+\.exe)'|\"([^\"]+\.exe)\"", exec_line, re.I)
            exe_str = (exe_match.group(1) or exe_match.group(2)) if exe_match else ""
            if not exe_str:
                continue
            exe_p = Path(exe_str)
            if not exe_p.is_file():
                continue
            mapping[str(exe_p.resolve())] = {
                "name": fields.get("Name") or exe_p.stem,
                "exec": exec_line,
                "icon": fields.get("Icon", ""),
                "keywords": fields.get("Keywords", ""),
                "prefix_id": (
                    re.search(r"--prefix\s+([^\s'\"]+)", exec_line).group(1)
                    if re.search(r"--prefix\s+([^\s'\"]+)", exec_line)
                    else ""
                ),
            }
        except OSError:
            continue
    return mapping


def _is_installed_prefix_exe(path: Path) -> bool:
    prefixes_root = str((Path.home() / ".local" / "share" / "sidr" / "prefixes").resolve())
    try:
        return str(path.resolve()).startswith(prefixes_root + "/")
    except OSError:
        return "/.local/share/sidr/prefixes/" in str(path)


def _read_exe_search_blob(path: Path) -> str:
    """Read UTF-16LE + Latin-1 strings from first/last 64 KB of an .exe (ProductName/VersionInfo)."""
    try:
        size = path.stat().st_size
        with path.open("rb") as fh:
            head = fh.read(65536)
            tail = b""
            if size > 65536:
                fh.seek(max(65536, size - 65536))
                tail = fh.read(65536)
        raw = head + tail
        # Keep printable ASCII runs and UTF-16LE ASCII-range text (e.g. "7-Zip" in VERSIONINFO)
        return raw.decode("utf-16le", errors="ignore") + "\n" + raw.decode("latin1", errors="ignore")
    except OSError:
        return ""


def collect_sidr_installed_exes() -> tuple[list[tuple[Path, bool]], set[str]]:
    """Collect ONE primary GUI app .exe per installed Sidr Wine prefix + suppressed setup EXEs."""
    home = Path.home()
    prefixes_dir = home / ".local" / "share" / "sidr" / "prefixes"
    win_desktops = _read_sidr_win_desktop_map()
    found: list[tuple[Path, bool]] = []
    suppressed_setups: set[str] = set()
    covered_prefixes: set[str] = set()
    seen: set[str] = set()

    def _add(p: Path, pfx_dir: Path | None = None) -> None:
        try:
            rp = str(p.resolve())
        except OSError:
            rp = str(p)
        if rp not in seen and p.is_file() and not _EXE_HELPER_RE.match(p.name):
            seen.add(rp)
            found.append((p, False))
        if pfx_dir is not None:
            covered_prefixes.add(pfx_dir.name)
            meta_file = pfx_dir / ".sidr-prefix.json"
            if meta_file.is_file():
                try:
                    meta_obj = json.loads(meta_file.read_text(encoding="utf-8"))
                    for key in ("installer_exe_path", "exe_path"):
                        setup_p = meta_obj.get(key, "")
                        if setup_p:
                            sp_res = Path(setup_p).resolve()
                            if not _is_installed_prefix_exe(sp_res) and str(sp_res) not in seen:
                                suppressed_setups.add(str(sp_res))
                except Exception:
                    pass

    # 1) Prefer explicit sidr-win-*.desktop registered launchers (one per prefix)
    for exe_resolved, dmeta in win_desktops.items():
        exe_p = Path(exe_resolved)
        pid = dmeta.get("prefix_id", "")
        pfx_dir = (prefixes_dir / pid) if pid else None
        if pid and pid in covered_prefixes:
            continue
        _add(exe_p, pfx_dir)

    # 2) Fallback scan for prefixes without a .desktop file: walk non-Windows drive_c/ safely
    skip_prefix_dirs = {
        "windows",
        "installer",
        "temp",
        "tmp",
        "$recycle.bin",
        "dosdevices",
        "logs",
        "cache",
        "crashreports",
        "microsoft",
    }
    prefix_roots: list[Path] = []
    if prefixes_dir.is_dir():
        prefix_roots.extend(
            p for p in sorted(prefixes_dir.iterdir()) if p.is_dir() and p.name not in covered_prefixes
        )
    wine_default = home / ".wine"
    if wine_default.is_dir() and wine_default.name not in covered_prefixes:
        prefix_roots.append(wine_default)

    for pfx in prefix_roots:
        drive_c = pfx / "drive_c"
        if not drive_c.is_dir():
            continue
        pfx_candidates: list[Path] = []
        queue: list[tuple[Path, int]] = [(drive_c, 0)]
        while queue:
            cur, depth = queue.pop(0)
            if depth > 6:
                continue
            try:
                with os.scandir(cur) as it:
                    for entry in it:
                        if entry.is_symlink():
                            continue
                        low = entry.name.lower()
                        if low in skip_prefix_dirs or low in _WINE_STUB_DIRS:
                            continue
                        ep = Path(entry.path)
                        if entry.is_dir(follow_symlinks=False):
                            queue.append((ep, depth + 1))
                        elif (
                            low.endswith(".exe")
                            and not _EXE_HELPER_RE.match(entry.name)
                            and _pe_subsystem(ep) != 3
                        ):
                            pfx_candidates.append(ep)
            except OSError:
                continue

        if pfx_candidates:
            pfx_stem = pfx.name.split("-")[0].lower()

            def _rank(ep: Path) -> tuple[int, int, int, int, int]:
                n_low = ep.stem.lower()
                is_gui = 1 if _pe_subsystem(ep) == 2 else 0
                not_compat = 0 if _EXE_COMPAT_RE.search(n_low) else 1
                fm_hit = 1 if (n_low.endswith("fm") or pfx_stem in n_low) else 0
                no_setup = 1 if ("install" not in n_low and "setup" not in n_low) else 0
                try:
                    sz = ep.stat().st_size
                except OSError:
                    sz = 0
                return (is_gui, not_compat, fm_hit, no_setup, sz)

            best_exe = max(pfx_candidates, key=_rank)
            _add(best_exe, pfx)
            # Auto-register newly discovered Sidr prefix app into sidr-win-*.desktop + icons
            if pfx.parent == prefixes_dir:
                try:
                    repo_services = Path(__file__).resolve().parents[3] / "services"
                    if str(repo_services) not in sys.path:
                        sys.path.insert(0, str(repo_services))
                    from sidr_exe.manager import generate_desktop_entry

                    app_title = best_exe.stem.replace("_", " ").strip() or pfx.name
                    app_slug = re.sub(r"[^a-z0-9_-]+", "-", best_exe.stem.lower()).strip("-") or pfx.name
                    generate_desktop_entry(app_title, app_slug, best_exe, pfx.name)
                except Exception:
                    pass

    return found, suppressed_setups


def candidate_roots() -> list[Path]:
    home = Path.home()
    roots: list[Path] = []
    for name in ("Desktop", "Documents", "Downloads", "Pictures", "Videos", "Music", "projects"):
        p = home / name
        if p.is_dir():
            roots.append(p)
    cfg = home / ".config" / "ai-native-shell"
    if cfg.is_dir():
        roots.append(cfg)
    if not roots:
        roots.append(home)
    return roots


def match_author(path: Path, is_dir: bool, ext_l: str, needle: str) -> bool:
    if is_dir:
        return False
    if ext_l == ".pdf" and shutil.which("pdfinfo"):
        try:
            res = subprocess.run(["pdfinfo", str(path)], capture_output=True, text=True, timeout=0.6)
            for ln in res.stdout.splitlines():
                if ln.lower().startswith("author:") and needle in ln.lower():
                    return True
        except Exception:
            return False
    if ext_l in TEXT_PREVIEW_EXTS:
        try:
            head = path.read_text(encoding="utf-8", errors="ignore")[:4096].lower()
            return needle in head
        except OSError:
            return False
    return False


def match_filters(
    path: Path,
    is_dir: bool,
    st: os.stat_result,
    parsed: dict[str, Any],
    content_text: str | None = None,
) -> bool:
    name_l = path.name.lower()
    ext_l = path.suffix.lower()

    if parsed["kind"]:
        k = parsed["kind"]
        if k == "folder":
            if not is_dir:
                return False
        else:
            if is_dir:
                return False
            allowed = KIND_EXTS.get(k)
            if allowed and ext_l not in allowed:
                return False
            if not allowed and ext_l != ("." + k.lstrip(".")):
                return False

    if parsed["ext"]:
        if is_dir or ext_l != parsed["ext"]:
            return False

    if parsed["name"] and parsed["name"] not in name_l:
        return False

    mod_min, mod_max = parsed["mod_range"]
    if mod_min is not None and st.st_mtime < mod_min:
        return False
    if mod_max is not None and st.st_mtime > mod_max:
        return False

    cre_ts = getattr(st, "st_birthtime", st.st_ctime)
    cre_min, cre_max = parsed["cre_range"]
    if cre_min is not None and cre_ts < cre_min:
        return False
    if cre_max is not None and cre_ts > cre_max:
        return False

    if parsed["size"] and not is_dir:
        op, thresh = parsed["size"]
        sz = st.st_size
        if op == ">" and not (sz > thresh):
            return False
        if op == ">=" and not (sz >= thresh):
            return False
        if op == "<" and not (sz < thresh):
            return False
        if op == "<=" and not (sz <= thresh):
            return False
        if op == "=" and not (sz == thresh):
            return False

    full_l = str(path).lower()
    combined_l = (full_l + "\n" + content_text.lower()) if content_text else full_l
    combined_a = _alnum(combined_l)
    for ex in parsed["exclude_terms"]:
        if ex in combined_l:
            return False

    or_groups = parsed["or_groups"]
    if or_groups:
        matched_any_group = False
        for grp in or_groups:
            if all(
                (term in combined_l)
                or (len(_alnum(term)) >= 2 and _alnum(term) in combined_a)
                for term in grp
            ):
                matched_any_group = True
                break
        if not matched_any_group:
            return False

    if parsed["author"] and not match_author(path, is_dir, ext_l, parsed["author"]):
        return False

    return True


def collect_paths_scandir(roots: list[Path], excludes: set[str], want_dirs: bool, deadline: float, max_scan: int = 4000) -> list[tuple[Path, bool]]:
    out: list[tuple[Path, bool]] = []
    queue: list[tuple[Path, int]] = [(r, 0) for r in roots]
    while queue and len(out) < max_scan and time.monotonic() < deadline:
        cur, depth = queue.pop(0)
        if depth > 6:
            continue
        try:
            with os.scandir(cur) as it:
                for entry in it:
                    if time.monotonic() >= deadline or len(out) >= max_scan:
                        break
                    name = entry.name
                    if name in excludes or name.startswith(".") and name not in (".config", ".zshrc", ".bashrc"):
                        continue
                    try:
                        is_d = entry.is_dir(follow_symlinks=False)
                    except OSError:
                        continue
                    p = Path(entry.path)
                    if is_d:
                        if want_dirs:
                            out.append((p, True))
                        queue.append((p, depth + 1))
                    elif not want_dirs or want_dirs:
                        out.append((p, False))
        except OSError:
            continue
    return out


def run_content_search(needles: list[str], roots: list[Path], excludes: set[str], deadline: float) -> dict[str, str]:
    hits: dict[str, str] = {}
    if not needles:
        return hits
    root_strs = [str(r) for r in roots]
    if shutil.which("rg"):
        cmd = ["rg", "--no-heading", "--line-number", "--color", "never", "--max-count", "1", "--max-filesize", "2M", "-i", "-F"]
        for ex in excludes:
            cmd.extend(["--glob", f"!{ex}/**", "--glob", f"!**/{ex}/**"])
        for n in needles[:4]:
            cmd.extend(["-e", n])
        cmd.extend(root_strs)
        try:
            res = subprocess.run(cmd, capture_output=True, text=True, timeout=0.45)
            for ln in res.stdout.splitlines():
                if not ln.strip():
                    continue
                parts = ln.split(":", 2)
                if len(parts) >= 3:
                    p_str, lno, snip = parts[0], parts[1], parts[2].strip()
                    if p_str not in hits:
                        hits[p_str] = f"Line {lno}: {snip[:110]}"
        except Exception:
            pass
    else:
        for p, is_d in collect_paths_scandir(roots, excludes, False, deadline):
            if is_d or p.suffix.lower() not in TEXT_PREVIEW_EXTS:
                continue
            try:
                if p.stat().st_size <= 524288:
                    txt = p.read_text(encoding="utf-8", errors="ignore")
                    low = txt.lower()
                    for n in needles:
                        pos = low.find(n.lower())
                        if pos != -1:
                            line_num = txt.count("\n", 0, pos) + 1
                            line_txt = txt.splitlines()[line_num - 1].strip() if line_num - 1 < len(txt.splitlines()) else ""
                            hits[str(p)] = f"Line {line_num}: {line_txt[:110]}"
                            break
            except OSError:
                continue
    return hits


def search_files(raw_query: str, excludes_csv: str, limit: int, sort_by: str = "relevance") -> dict[str, Any]:
    parsed = parse_query(raw_query)
    excludes = {d.strip() for d in excludes_csv.split(",") if d.strip()} | {"__pycache__", ".venv", "target"}
    backend = detect_backend()
    roots = candidate_roots()
    root_strs = [str(r) for r in roots]
    deadline = time.monotonic() + 0.55
    candidates: list[tuple[Path, bool]] = []
    content_hits: dict[str, str] = {}

    if parsed["contains"]:
        content_hits = run_content_search([parsed["contains"]], roots, excludes, deadline)
        candidates = [(Path(p), False) for p in content_hits.keys()]
    elif parsed["kind"] == "folder":
        if backend in ("fd", "fdfind"):
            cmd = [backend, "--type", "d", "--max-depth", "6"]
            for ex in excludes:
                cmd.extend(["-E", ex])
            if parsed["name"] or parsed["free"]:
                cmd.append(parsed["name"] or parsed["free"])
            else:
                cmd.append(".")
            cmd.extend(root_strs)
            try:
                res = subprocess.run(cmd, capture_output=True, text=True, timeout=0.45)
                for ln in res.stdout.splitlines():
                    if ln.strip():
                        candidates.append((Path(ln.strip()), True))
            except Exception:
                pass
        if not candidates:
            candidates = [x for x in collect_paths_scandir(roots, excludes, True, deadline) if x[1]]
    elif backend in ("fd", "fdfind"):
        cmd = [backend, "--max-depth", "6", "--type", "f", "--type", "d"]
        for ex in excludes:
            cmd.extend(["-E", ex])
        cmd.append(parsed["name"] or parsed["free"] or ".")
        cmd.extend(root_strs)
        try:
            res = subprocess.run(cmd, capture_output=True, text=True, timeout=0.45)
            for ln in res.stdout.splitlines():
                if ln.strip():
                    p = Path(ln.strip())
                    candidates.append((p, p.is_dir()))
        except Exception:
            candidates = collect_paths_scandir(roots, excludes, True, deadline)
    elif backend == "rg" and not parsed["free"] and not parsed["name"]:
        cmd = ["rg", "--files", "--max-depth", "5"]
        for ex in excludes:
            cmd.extend(["--glob", f"!{ex}/**", "--glob", f"!**/{ex}/**"])
        cmd.extend(root_strs)
        try:
            res = subprocess.run(cmd, capture_output=True, text=True, timeout=0.4)
            for ln in res.stdout.splitlines()[:250]:
                if ln.strip():
                    candidates.append((Path(ln.strip()), False))
        except Exception:
            candidates = collect_paths_scandir(roots, excludes, True, deadline)
    else:
        if shutil.which("rg"):
            cmd = ["rg", "--files", "--max-depth", "6"]
            for ex in excludes:
                cmd.extend(["--glob", f"!{ex}/**", "--glob", f"!**/{ex}/**"])
            cmd.extend(root_strs)
            try:
                res = subprocess.run(cmd, capture_output=True, text=True, timeout=0.45)
                for ln in res.stdout.splitlines():
                    if ln.strip():
                        candidates.append((Path(ln.strip()), False))
            except Exception:
                pass
        if not candidates:
            candidates = collect_paths_scandir(roots, excludes, True, deadline)
        else:
            for r in roots:
                try:
                    with os.scandir(r) as it:
                        for entry in it:
                            if entry.name not in excludes and not entry.name.startswith(".") and entry.is_dir(follow_symlinks=False):
                                candidates.append((Path(entry.path), True))
                except OSError:
                    pass

    # Automatic macOS-like content search on plain queries (>= 3 chars when not restricted to name:/folder)
    if (
        not parsed["contains"]
        and not parsed["name"]
        and parsed["kind"] != "folder"
        and parsed["or_groups"]
    ):
        needles = list(dict.fromkeys([t for grp in parsed["or_groups"] for t in grp if len(t) >= 3]))
        if needles:
            content_hits = run_content_search(needles, roots, excludes, deadline)
            for cp in content_hits.keys():
                candidates.append((Path(cp), False))

    installed_list: list[tuple[Path, bool]] = []
    suppressed_setups: set[str] = set()
    if parsed["kind"] == "exe" or parsed["ext"] == ".exe" or (
        parsed["free"] and len(_alnum(parsed["free"])) >= 2 and not parsed["kind"]
    ):
        installed_list, suppressed_setups = collect_sidr_installed_exes()
        if parsed["kind"] == "exe" or parsed["ext"] == ".exe":
            candidates = [*installed_list, *candidates]
        else:
            q_a = _alnum(parsed["free"])
            matched_apps = [it for it in installed_list if q_a in _alnum(str(it[0]))]
            if matched_apps:
                candidates = [*matched_apps, *candidates]

    results: list[dict[str, Any]] = []
    home = Path.home()
    seen: set[str] = set()
    win_desktops = _read_sidr_win_desktop_map() if (parsed["kind"] == "exe" or parsed["ext"] == ".exe") else {}
    allow_setup_dups = any(w in raw_query.lower() for w in ("setup", "installer", "install"))
    covered_pfx_names = {
        Path(sp_item[0]).parts[Path(sp_item[0]).parts.index("prefixes") + 1]
        for sp_item in installed_list
        if "prefixes" in Path(sp_item[0]).parts
    }
    need_full_text_verify = bool(parsed["exclude_terms"] or any(len(g) > 1 for g in parsed["or_groups"]))

    for p, is_d in candidates:
        sp = str(p)
        if sp in seen:
            continue
        seen.add(sp)
        if not is_d and not allow_setup_dups and p.suffix.lower() == ".exe":
            try:
                p_res = str(p.resolve())
                p_slug = (
                    f"{re.sub(r'[^a-z0-9_-]+', '-', p.stem.lower()).strip('-')[:32] or 'windows-app'}-"
                    f"{hashlib.sha256(p_res.encode('utf-8')).hexdigest()[:6]}"
                )
                if not _is_installed_prefix_exe(p) and (
                    p_res in suppressed_setups or p_slug in covered_pfx_names
                ):
                    continue
            except OSError:
                pass
        try:
            st = p.stat()
        except OSError:
            continue

        snippet = content_hits.get(sp, "")
        c_text: str | None = None
        if sp in content_hits:
            if need_full_text_verify and not is_d and st.st_size <= 524288:
                try:
                    c_text = p.read_text(encoding="utf-8", errors="ignore")
                except OSError:
                    c_text = snippet
            else:
                # Satisfies single-term OR group cleanly while preserving full snippet context
                c_text = snippet + " " + " ".join(needles if not parsed["contains"] else [parsed["contains"]])

        if not match_filters(p, is_d, st, parsed, content_text=c_text):
            # Fallback for /exe queries: check PE header/resource metadata (e.g. "7-Zip" in 7z2606-x64.exe)
            if (
                not is_d
                and p.suffix.lower() == ".exe"
                and (parsed["kind"] == "exe" or parsed["ext"] == ".exe")
                and parsed["or_groups"]
                and c_text is None
            ):
                pe_blob = _read_exe_search_blob(p)
                if not (pe_blob and match_filters(p, is_d, st, parsed, content_text=pe_blob)):
                    continue
            else:
                continue
        try:
            rel_parent = str(p.parent.relative_to(home))
            rel_dir = "~" if rel_parent == "." else f"~/{rel_parent}"
        except ValueError:
            rel_dir = str(p.parent)

        ext = "" if is_d else p.suffix.lower().lstrip(".")
        name_l = p.name.lower()
        if ext == "exe" and not win_desktops:
            win_desktops = _read_sidr_win_desktop_map()
        resolved_sp = str(p.resolve()) if ext == "exe" else sp
        desk_meta = win_desktops.get(resolved_sp)
        is_installed_app = bool(desk_meta or (ext == "exe" and _is_installed_prefix_exe(p)))

        score = 3 if sp in content_hits else 2
        if parsed["free"]:
            free_a = _alnum(parsed["free"])
            if name_l.startswith(parsed["free"]) or (
                free_a and _alnum(p.parent.name + p.name).startswith(free_a)
            ):
                score = 0
            elif parsed["free"] in name_l or (
                free_a and len(free_a) >= 2 and free_a in _alnum(str(p))
            ):
                score = 1
        if is_installed_app and score >= 0:
            score = -1 if (not parsed["free"] or score <= 1) else score

        display_name = p.name
        badge_str = ""
        exec_cmd = ""
        icon_path = ""
        prefix_id = ""
        if ext == "exe":
            icon_path = (
                desk_meta["icon"]
                if (desk_meta and desk_meta.get("icon", "").startswith("/"))
                else _resolve_exe_icon(p)
            )
            parts = Path(sp).parts
            prefix_id = (
                (desk_meta.get("prefix_id") if desk_meta else "")
                or (parts[parts.index("prefixes") + 1] if "prefixes" in parts else "")
            )
            if is_installed_app:
                parent_lbl = p.parent.name
                base_title = desk_meta["name"] if desk_meta else p.stem
                show_parent = (
                    bool(parent_lbl)
                    and not parent_lbl.startswith(".")
                    and parent_lbl.lower() not in _GENERIC_WIN_PARENTS
                    and _alnum(parent_lbl) not in _alnum(base_title)
                )
                if show_parent:
                    display_name = f"{parent_lbl} ({base_title})"
                else:
                    display_name = base_title
                loc_hint = (
                    parent_lbl
                    if (parent_lbl and not parent_lbl.startswith(".") and parent_lbl.lower() not in _GENERIC_WIN_PARENTS)
                    else "Wine"
                )
                rel_dir = f"Installed App · {loc_hint}"
                badge_str = "App · Wine"
                if desk_meta and desk_meta.get("exec"):
                    exec_cmd = desk_meta["exec"]
                else:
                    hrun = str(Path.home() / ".local" / "bin" / "hybrid-run")
                    exec_cmd = (
                        f"{shlex.quote(hrun)} --prefix {shlex.quote(prefix_id)} {shlex.quote(sp)}"
                        if prefix_id
                        else f"{shlex.quote(hrun)} {shlex.quote(sp)}"
                    )
            else:
                badge_str = "Installer · EXE" if "install" in name_l or "setup" in name_l or _alnum(p.stem).startswith("7z2") else "EXE · hybrid-run"

        results.append({
            "path": sp,
            "name": p.name,
            "displayName": display_name,
            "relDir": rel_dir,
            "ext": "folder" if is_d else (ext or "file"),
            "isDir": is_d,
            "isApp": is_installed_app,
            "prefixId": prefix_id,
            "badge": badge_str,
            "execCmd": exec_cmd,
            "iconPath": icon_path,
            "sizeBytes": 0 if is_d else st.st_size,
            "sizeStr": "Folder" if is_d else human_size(st.st_size),
            "mtime": st.st_mtime,
            "mtimeStr": format_mtime(st.st_mtime),
            "snippet": snippet,
            "matchKind": "content" if (score == 3 or parsed["contains"]) else "name",
            "score": score,
        })

    if sort_by == "modified":
        results.sort(key=lambda r: (-r["mtime"], r["name"].lower()))
    elif sort_by == "name":
        results.sort(key=lambda r: (r["name"].lower(), -r["mtime"]))
    elif sort_by == "size":
        results.sort(key=lambda r: (-r["sizeBytes"], r["name"].lower()))
    else:
        results.sort(key=lambda r: (r["score"], -r["mtime"], r["name"].lower()))
    return {
        "backend": backend,
        "results": results[:limit],
    }


def render_pdf_preview(path: Path, st: os.stat_result) -> tuple[str, int]:
    QL_CACHE.mkdir(parents=True, exist_ok=True)
    sig = hashlib.sha1(f"{path}:{st.st_mtime_ns}".encode()).hexdigest()[:16]
    out_prefix = QL_CACHE / f"pdf_{sig}"
    out_png = QL_CACHE / f"pdf_{sig}.png"
    pages = 0

    if shutil.which("pdfinfo"):
        try:
            res = subprocess.run(["pdfinfo", str(path)], capture_output=True, text=True, timeout=1.5)
            for ln in res.stdout.splitlines():
                if ln.startswith("Pages:"):
                    pages = int(ln.split(":", 1)[1].strip())
                    break
        except Exception:
            pass

    if out_png.is_file() and out_png.stat().st_size > 0:
        return (str(out_png), pages)

    if shutil.which("pdftoppm"):
        try:
            subprocess.run(
                ["pdftoppm", "-png", "-f", "1", "-l", "1", "-singlefile", "-scale-to", "880", str(path), str(out_prefix)],
                check=True,
                timeout=3,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        except Exception:
            pass

    return (str(out_png) if out_png.is_file() else "", pages)


def parse_pe_header(path: Path) -> dict[str, Any]:
    """Parse Windows PE/COFF header (arch, PE32/PE32+, subsystem, DLL flag, sections)."""
    machine_map = {
        0x014C: "x86 (32-bit)",
        0x8664: "x86_64 (64-bit)",
        0xAA64: "ARM64",
        0x01C0: "ARM",
        0x01C4: "ARMv7",
        0x0200: "IA-64",
    }
    subsystem_map = {
        1: "Native",
        2: "Windows GUI",
        3: "Console (CUI)",
        5: "OS/2 CUI",
        7: "POSIX CUI",
        9: "Windows CE",
        10: "EFI App",
        11: "EFI Boot Driver",
        12: "EFI Runtime Driver",
        14: "Xbox",
    }
    try:
        with path.open("rb") as fh:
            dos = fh.read(64)
            if len(dos) < 64 or dos[:2] != b"MZ":
                return {"valid": False, "error": "Missing MZ magic header"}
            pe_offset = struct.unpack_from("<I", dos, 0x3C)[0]
            fh.seek(pe_offset)
            pe_sig = fh.read(4)
            if pe_sig != b"PE\x00\x00":
                return {"valid": False, "error": "DOS/non-PE MZ binary"}
            coff = fh.read(20)
            if len(coff) < 20:
                return {"valid": False, "error": "Truncated COFF header"}
            machine, num_sections, _ts, _sym, _nsym, opt_size, chars = struct.unpack("<HHIIIHH", coff)
            opt = fh.read(min(opt_size, 96))
            pe_format = "Unknown"
            subsystem = "Unknown"
            entry_rva = 0
            if len(opt) >= 24:
                magic = struct.unpack_from("<H", opt, 0)[0]
                entry_rva = struct.unpack_from("<I", opt, 16)[0]
                if magic == 0x10B:
                    pe_format = "PE32"
                elif magic == 0x20B:
                    pe_format = "PE32+"
                if len(opt) >= 70:
                    sub_id = struct.unpack_from("<H", opt, 68)[0]
                    subsystem = subsystem_map.get(sub_id, f"Subsystem {sub_id}")
            is_dll = bool(chars & 0x2000)
            return {
                "valid": True,
                "arch": machine_map.get(machine, f"0x{machine:04x}"),
                "machineHex": f"0x{machine:04x}",
                "peFormat": pe_format,
                "subsystem": subsystem,
                "isDll": is_dll,
                "sections": num_sections,
                "entryRva": f"0x{entry_rva:08x}",
            }
    except OSError as exc:
        return {"valid": False, "error": str(exc)}


def quicklook_preview(target: str) -> dict[str, Any]:
    p = Path(os.path.expanduser(target))
    if not p.exists():
        return {"ok": False, "error": "File not found", "path": str(p)}

    try:
        st = p.stat()
    except OSError as exc:
        return {"ok": False, "error": str(exc), "path": str(p)}

    perms = oct(st.st_mode & 0o777)[2:]
    mtime_str = time.strftime("%Y-%m-%d %H:%M", time.localtime(st.st_mtime))
    base = {
        "ok": True,
        "name": p.name or str(p),
        "path": str(p),
        "sizeStr": human_size(st.st_size),
        "perms": perms,
        "mtimeStr": mtime_str,
        "thumbPath": "",
        "previewText": "",
        "dirEntries": [],
        "lineCount": 0,
        "pageCount": 0,
        "dimensions": "",
    }

    if p.is_dir():
        entries = []
        try:
            items = sorted(os.scandir(p), key=lambda e: (not e.is_dir(follow_symlinks=False), e.name.lower()))
            for e in items[:40]:
                entries.append({"name": e.name, "isDir": e.is_dir(follow_symlinks=False)})
        except OSError:
            pass
        return {**base, "kind": "dir", "sizeStr": f"{len(entries)} items", "dirEntries": entries}

    ext = p.suffix.lower()
    if ext in KIND_EXTS["img"]:
        dims = ""
        if shutil.which("magick"):
            try:
                res = subprocess.run(["magick", "identify", "-format", "%wx%h", f"{p}[0]"], capture_output=True, text=True, timeout=1.5)
                if res.returncode == 0:
                    dims = res.stdout.strip()
            except Exception:
                pass
        return {**base, "kind": "image", "thumbPath": str(p), "dimensions": dims}

    if ext == ".pdf":
        thumb, pages = render_pdf_preview(p, st)
        return {**base, "kind": "pdf", "thumbPath": thumb, "pageCount": pages}

    if ext == ".exe":
        pe_info = parse_pe_header(p)
        return {**base, "kind": "exe", "ext": "exe", "peInfo": pe_info}

    # Attempt clean text/code inspection (even extensionless config scripts)
    try:
        raw_bytes = p.read_bytes()[:12288]
        if b"\x00" not in raw_bytes:
            text = raw_bytes.decode("utf-8", errors="replace")
            lines = text.splitlines()
            excerpt = "\n".join(lines[:90])
            return {
                **base,
                "kind": "text",
                "ext": ext.lstrip(".") or "text",
                "previewText": excerpt,
                "lineCount": len(lines),
            }
    except OSError:
        pass

    return {**base, "kind": "binary", "ext": ext.lstrip(".") or "bin"}


def lookup_word(word: str) -> dict[str, Any]:
    w = re.sub(r"[^a-zA-Z\-]", "", word.strip()).lower()
    if not w:
        return {"found": False, "word": word}

    DICT_CACHE.parent.mkdir(parents=True, exist_ok=True)
    cache: dict[str, Any] = {}
    if DICT_CACHE.is_file():
        try:
            cache = json.loads(DICT_CACHE.read_text(encoding="utf-8"))
        except Exception:
            cache = {}

    if w in cache:
        return cache[w]

    if w in COMPACT_DICT:
        entry = {
            "found": True,
            "word": w,
            "phonetic": "",
            "partOfSpeech": COMPACT_DICT[w]["pos"],
            "definitions": COMPACT_DICT[w]["defs"],
            "source": "Sidr Offline Dictionary",
        }
        return entry

    if shutil.which("wn"):
        try:
            res = subprocess.run(["wn", w, "-over"], capture_output=True, text=True, timeout=2)
            lines = [ln.strip() for ln in res.stdout.splitlines() if re.match(r"^\d+\.\s", ln.strip())]
            if lines:
                return {
                    "found": True,
                    "word": w,
                    "phonetic": "",
                    "partOfSpeech": "wordnet",
                    "definitions": [re.sub(r"^\d+\.\s*", "", ln) for ln in lines[:3]],
                    "source": "WordNet",
                }
        except Exception:
            pass

    if shutil.which("dict"):
        try:
            res = subprocess.run(["dict", "-f", w], capture_output=True, text=True, timeout=2)
            if res.returncode == 0 and res.stdout.strip():
                defs = [ln.strip() for ln in res.stdout.splitlines() if ln.strip() and not ln.startswith("From ")][:4]
                if defs:
                    return {"found": True, "word": w, "phonetic": "", "partOfSpeech": "", "definitions": defs, "source": "dictd"}
        except Exception:
            pass

    # Online fallback (cached locally for future offline hits)
    try:
        url = f"https://api.dictionaryapi.dev/api/v2/entries/en/{urllib.parse.quote(w)}"
        req = urllib.request.Request(url, headers={"User-Agent": "Sidr-Spotlight/1.0"})
        with urllib.request.urlopen(req, timeout=2.5) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        if isinstance(data, list) and data:
            first = data[0]
            phonetic = first.get("phonetic") or ""
            meanings = first.get("meanings") or []
            pos = meanings[0].get("partOfSpeech", "") if meanings else ""
            defs: list[str] = []
            for m in meanings[:2]:
                for d in (m.get("definitions") or [])[:2]:
                    df = d.get("definition")
                    if df:
                        defs.append(df)
            if defs:
                out = {
                    "found": True,
                    "word": w,
                    "phonetic": phonetic,
                    "partOfSpeech": pos,
                    "definitions": defs[:3],
                    "source": "DictionaryAPI (cached)",
                }
                cache[w] = out
                DICT_CACHE.write_text(json.dumps(cache, indent=2), encoding="utf-8")
                return out
    except Exception:
        pass

    return {"found": False, "word": w}


def fx_rates(refresh: bool) -> dict[str, Any]:
    CACHE_ROOT.mkdir(parents=True, exist_ok=True)
    cached: dict[str, Any] = {}
    if FX_CACHE.is_file():
        try:
            cached = json.loads(FX_CACHE.read_text(encoding="utf-8"))
        except Exception:
            cached = {}

    age = time.time() - float(cached.get("fetched_at", 0))
    if refresh and (age > 43200 or not cached.get("rates")):
        try:
            req = urllib.request.Request("https://open.er-api.com/v6/latest/USD", headers={"User-Agent": "Sidr-Spotlight/1.0"})
            with urllib.request.urlopen(req, timeout=3.0) as resp:
                payload = json.loads(resp.read().decode("utf-8"))
            if payload.get("result") == "success" and isinstance(payload.get("rates"), dict):
                cached = {
                    "fetched_at": time.time(),
                    "source": "open.er-api.com (cached)",
                    "rates": payload["rates"],
                }
                FX_CACHE.write_text(json.dumps(cached), encoding="utf-8")
        except Exception:
            pass

    if not cached.get("rates"):
        return {"fetched_at": 0, "source": "Offline defaults", "rates": DEFAULT_FX_RATES}
    return cached


def search_bookmarks(query: str, limit: int = 24) -> list[dict[str, str]]:
    ql = query.strip().lower()
    items: list[dict[str, str]] = []
    seen_urls: set[str] = set()

    def add_bm(title: str, url: str, source: str) -> None:
        if not url or url in seen_urls or not url.startswith(("http://", "https://")):
            return
        t = (title or url).strip()
        if ql and ql not in t.lower() and ql not in url.lower():
            return
        seen_urls.add(url)
        items.append({"title": t, "url": url, "source": source})

    # Chromium / Chrome / Brave JSON bookmarks
    for browser, path in (
        ("Chrome", Path.home() / ".config/google-chrome/Default/Bookmarks"),
        ("Chromium", Path.home() / ".config/chromium/Default/Bookmarks"),
        ("Brave", Path.home() / ".config/BraveSoftware/Brave-Browser/Default/Bookmarks"),
    ):
        if path.is_file():
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
                stack = list((data.get("roots") or {}).values())
                while stack:
                    node = stack.pop()
                    if not isinstance(node, dict):
                        continue
                    if node.get("type") == "url":
                        add_bm(node.get("name", ""), node.get("url", ""), browser)
                    for child in node.get("children") or []:
                        stack.append(child)
            except Exception:
                pass

    # Firefox / Zen places.sqlite (read via temporary copy so running browser never locks)
    for browser, glob_pat in (("Zen", ".zen/*/places.sqlite"), ("Firefox", ".mozilla/firefox/*/places.sqlite")):
        for db_path in Path.home().glob(glob_pat):
            if not db_path.is_file():
                continue
            try:
                with tempfile.NamedTemporaryFile(suffix=".sqlite", delete=True) as tmp:
                    shutil.copy2(db_path, tmp.name)
                    conn = sqlite3.connect(f"file:{tmp.name}?mode=ro", uri=True, timeout=1.0)
                    rows = conn.execute(
                        "SELECT b.title, p.url FROM moz_bookmarks b JOIN moz_places p ON b.fk = p.id WHERE b.type = 1 ORDER BY p.visit_count DESC LIMIT 200"
                    ).fetchall()
                    conn.close()
                    for title, url in rows:
                        add_bm(title or "", url or "", browser)
            except Exception:
                pass

    return items[:limit]


def search_web(raw_query: str, limit: int = 8) -> dict[str, Any]:
    import html as _html
    q = raw_query.strip()
    if len(q) < 2:
        return {"query": q, "source": "", "results": []}

    results: list[dict[str, str]] = []
    seen_urls: set[str] = set()
    enc = urllib.parse.quote_plus(q)
    headers = {"User-Agent": "Mozilla/5.0 (X11; Linux x86_64)"}

    def add_hit(title: str, url: str, snippet: str, src: str) -> None:
        u = url.strip()
        if not u.startswith(("http://", "https://")) or u in seen_urls:
            return
        seen_urls.add(u)
        results.append({
            "title": (title or u).strip(),
            "url": u,
            "snippet": snippet.strip(),
            "source": src,
        })

    # 1. DuckDuckGo Lite HTML search (clean text results without JS)
    try:
        req = urllib.request.Request(f"https://lite.duckduckgo.com/lite/?q={enc}", headers=headers)
        with urllib.request.urlopen(req, timeout=2.5) as resp:
            body = resp.read(250000).decode("utf-8", "ignore")
        low = body.lower()
        if "captcha" not in low and "anomaly" not in low:
            links = re.findall(
                r'<a[^>]*href=["\']([^"\']+)["\'][^>]*class=["\']result-link["\'][^>]*>(.*?)</a>',
                body,
                re.S | re.I,
            )
            snippets = re.findall(
                r'<td[^>]*class=["\']result-snippet["\'][^>]*>(.*?)</td>',
                body,
                re.S | re.I,
            )
            for idx, (href, raw_t) in enumerate(links):
                if len(results) >= limit:
                    break
                if "uddg=" in href:
                    qs = urllib.parse.parse_qs(urllib.parse.urlparse(href).query)
                    href = qs.get("uddg", [href])[0]
                elif href.startswith("//"):
                    href = "https:" + href
                title = _html.unescape(re.sub(r"\s+", " ", re.sub(r"<[^>]+>", "", raw_t)))
                snip = ""
                if idx < len(snippets):
                    snip = _html.unescape(re.sub(r"\s+", " ", re.sub(r"<[^>]+>", "", snippets[idx])))
                add_hit(title, href, snip, "Web")
    except Exception:
        pass

    # 2. Fallback to Wikipedia OpenSearch JSON if primary returns nothing (e.g. offline/rate-limited)
    if not results:
        try:
            wiki_url = f"https://en.wikipedia.org/w/api.php?action=opensearch&search={urllib.parse.quote(q)}&limit={limit}&format=json"
            req = urllib.request.Request(wiki_url, headers=headers)
            with urllib.request.urlopen(req, timeout=2.0) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            if isinstance(data, list) and len(data) >= 4:
                titles, descs, urls = data[1], data[2], data[3]
                for t, d, u in zip(titles, descs, urls):
                    if len(results) >= limit:
                        break
                    add_hit(str(t), str(u), str(d) or str(u), "Wikipedia")
        except Exception:
            pass

    return {
        "query": q,
        "source": results[0]["source"] if results else "Fallback",
        "results": results[:limit],
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Sidr Spotlight helper")
    parser.add_argument("--files", action="store_true")
    parser.add_argument("--query", default="")
    parser.add_argument("--excludes", default=".git,node_modules,.cache,.ssh")
    parser.add_argument("--limit", type=int, default=36)
    parser.add_argument("--sort", default="relevance", choices=("relevance", "modified", "name", "size"))
    parser.add_argument("--preview", default="")
    parser.add_argument("--define", default="")
    parser.add_argument("--fx", action="store_true")
    parser.add_argument("--refresh", action="store_true")
    parser.add_argument("--bookmarks", action="store_true")
    parser.add_argument("--web", action="store_true")
    args = parser.parse_args()

    if args.files:
        print(json.dumps(search_files(args.query, args.excludes, args.limit, args.sort), ensure_ascii=False))
    elif args.preview:
        print(json.dumps(quicklook_preview(args.preview), ensure_ascii=False))
    elif args.define:
        print(json.dumps(lookup_word(args.define), ensure_ascii=False))
    elif args.fx:
        print(json.dumps(fx_rates(args.refresh), ensure_ascii=False))
    elif args.bookmarks:
        print(json.dumps(search_bookmarks(args.query, args.limit), ensure_ascii=False))
    elif args.web:
        print(json.dumps(search_web(args.query, args.limit), ensure_ascii=False))
    else:
        print("{}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
