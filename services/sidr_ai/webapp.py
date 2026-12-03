"""Zero-idle-RAM Web App installer, registry, and launcher helpers."""

from __future__ import annotations

import argparse
import contextlib
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable
from dataclasses import asdict, dataclass
from html.parser import HTMLParser
from pathlib import Path
from typing import Any

BARE_NAME_ALIASES: dict[str, tuple[str, str]] = {
    "whatsapp": ("WhatsApp", "https://web.whatsapp.com"),
    "discord": ("Discord", "https://discord.com/app"),
    "chatgpt": ("ChatGPT", "https://chatgpt.com"),
    "claude": ("Claude", "https://claude.ai"),
    "gemini": ("Gemini", "https://gemini.google.com"),
    "gmail": ("Gmail", "https://mail.google.com"),
    "calendar": ("Google Calendar", "https://calendar.google.com"),
    "gcal": ("Google Calendar", "https://calendar.google.com"),
    "youtube": ("YouTube", "https://www.youtube.com"),
    "yt": ("YouTube", "https://www.youtube.com"),
    "ytmusic": ("YouTube Music", "https://music.youtube.com"),
    "spotify": ("Spotify", "https://open.spotify.com"),
    "notion": ("Notion", "https://www.notion.so"),
    "figma": ("Figma", "https://www.figma.com"),
    "github": ("GitHub", "https://github.com"),
    "linear": ("Linear", "https://linear.app"),
    "slack": ("Slack", "https://app.slack.com"),
    "telegram": ("Telegram", "https://web.telegram.org"),
    "reddit": ("Reddit", "https://www.reddit.com"),
    "x": ("X", "https://x.com"),
    "twitter": ("X", "https://x.com"),
    "excalidraw": ("Excalidraw", "https://excalidraw.com"),
    "monkeytype": ("Monkeytype", "https://monkeytype.com"),
    "perplexity": ("Perplexity", "https://www.perplexity.ai"),
    "grok": ("Grok", "https://grok.com"),
    "photopea": ("Photopea", "https://www.photopea.com"),
    "messages": ("Google Messages", "https://messages.google.com/web"),
    "twitch": ("Twitch", "https://www.twitch.tv"),
    "netflix": ("Netflix", "https://www.netflix.com"),
    "trello": ("Trello", "https://trello.com"),
    "drive": ("Google Drive", "https://drive.google.com"),
    "docs": ("Google Docs", "https://docs.google.com"),
    "sheets": ("Google Sheets", "https://sheets.google.com"),
    "meet": ("Google Meet", "https://meet.google.com"),
    "outlook": ("Outlook", "https://outlook.live.com"),
    "teams": ("Microsoft Teams", "https://teams.microsoft.com"),
    "linkedin": ("LinkedIn", "https://www.linkedin.com"),
    "bluesky": ("Bluesky", "https://bsky.app"),
}

HOST_TITLE_OVERRIDES: dict[str, str] = {
    "web.whatsapp.com": "WhatsApp",
    "discord.com": "Discord",
    "chatgpt.com": "ChatGPT",
    "claude.ai": "Claude",
    "gemini.google.com": "Gemini",
    "mail.google.com": "Gmail",
    "calendar.google.com": "Google Calendar",
    "youtube.com": "YouTube",
    "www.youtube.com": "YouTube",
    "music.youtube.com": "YouTube Music",
    "open.spotify.com": "Spotify",
    "www.notion.so": "Notion",
    "notion.so": "Notion",
    "www.figma.com": "Figma",
    "figma.com": "Figma",
    "github.com": "GitHub",
    "linear.app": "Linear",
    "app.slack.com": "Slack",
    "web.telegram.org": "Telegram",
    "www.reddit.com": "Reddit",
    "reddit.com": "Reddit",
    "x.com": "X",
    "twitter.com": "X",
    "excalidraw.com": "Excalidraw",
    "monkeytype.com": "Monkeytype",
    "www.perplexity.ai": "Perplexity",
    "perplexity.ai": "Perplexity",
    "grok.com": "Grok",
    "www.photopea.com": "Photopea",
    "messages.google.com": "Google Messages",
    "drive.google.com": "Google Drive",
    "docs.google.com": "Google Docs",
    "sheets.google.com": "Google Sheets",
    "meet.google.com": "Google Meet",
    "www.linkedin.com": "LinkedIn",
    "bsky.app": "Bluesky",
}

CHROMIUM_BROWSERS: tuple[str, ...] = (
    "brave",
    "chromium",
    "google-chrome-stable",
    "vivaldi",
    "microsoft-edge-stable",
    "brave-browser",
    "google-chrome",
    "microsoft-edge",
)
GECKO_BROWSERS: tuple[str, ...] = ("zen-browser", "firefox")

Fetcher = Callable[[str], tuple[bytes, str]]


@dataclass(frozen=True)
class WebAppEntry:
    slug: str
    name: str
    url: str
    icon: str
    wm_class: str
    desktop_entry: str
    desktop_shortcut: str
    isolated_profile: bool


def slugify(text: str) -> str:
    """Convert an application title or hostname into a safe desktop ID slug."""
    cleaned = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")
    return cleaned or "webapp"


def derive_title_from_url(url: str) -> str:
    """Derive a clean human-friendly title from an HTTP(S) URL."""
    parsed = urllib.parse.urlsplit(url)
    host = (parsed.hostname or "").lower()
    if not host:
        return "Web App"
    if host in HOST_TITLE_OVERRIDES:
        return HOST_TITLE_OVERRIDES[host]

    trimmed = re.sub(r"^(?:www|web|app|m|open)\.", "", host)
    if trimmed in HOST_TITLE_OVERRIDES:
        return HOST_TITLE_OVERRIDES[trimmed]

    parts = [p for p in trimmed.split(".") if p]
    if len(parts) >= 3 and parts[-2] in {"co", "com", "org", "net", "gov", "ac"}:
        parts = parts[:-2]
    elif len(parts) >= 2 and len(parts[-1]) <= 6:
        parts = parts[:-1]

    words: list[str] = []
    for part in parts:
        for seg in re.split(r"[-_]+", part):
            if seg:
                words.append(seg.capitalize())
    return " ".join(words) or "Web App"


def normalize_url(url_or_name: str) -> tuple[str, str]:
    """Normalize a bare name, domain, or URL into ``(url, default_title)``."""
    raw = url_or_name.strip()
    if not raw:
        raise ValueError("Web app URL or name cannot be empty")
    if any(ch.isspace() for ch in raw):
        raise ValueError(f"Invalid URL or name (contains whitespace): {raw!r}")

    if "://" not in raw and "." not in raw and ":" not in raw:
        alias = BARE_NAME_ALIASES.get(raw.lower())
        if alias is not None:
            default_name, alias_url = alias
            return alias_url, default_name
        slug_host = slugify(raw)
        return f"https://{slug_host}.com", raw.capitalize()

    candidate = raw
    if "://" not in candidate:
        if ":" in candidate and not re.match(r"^[a-z0-9.-]+:\d+(?:[/?#].*)?$", candidate, re.I):
            raise ValueError(f"Unsupported or invalid web app URL: {url_or_name!r}")
        lower = candidate.lower()
        scheme = (
            "http"
            if lower.startswith(("localhost", "127.0.0.1", "0.0.0.0", "[::1]"))
            else "https"
        )
        candidate = f"{scheme}://{candidate}"

    parsed = urllib.parse.urlsplit(candidate)
    scheme = parsed.scheme.lower()
    if scheme not in {"http", "https"} or not parsed.netloc:
        raise ValueError(f"Unsupported or invalid web app URL: {url_or_name!r}")

    normalized = urllib.parse.urlunsplit(
        (scheme, parsed.netloc, parsed.path, parsed.query, parsed.fragment)
    )
    return normalized, derive_title_from_url(normalized)


def resolve_target(url_or_name: str, custom_name: str = "") -> tuple[str, str, str]:
    """Resolve ``url_or_name`` and optional ``custom_name`` into ``(url, name, slug)``."""
    url, default_title = normalize_url(url_or_name)
    name = custom_name.strip() or default_title
    return url, name, slugify(name)


def _desktop_quote(value: str) -> str:
    escaped = (
        value.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("$", "\\$")
        .replace("`", "\\`")
    )
    return f'"{escaped}"'


def _safe_desktop_filename(name: str, slug: str) -> str:
    clean = name.replace("/", "-").replace("\0", "").strip()
    return f"{clean or slug}.desktop"


def _launch_webapp_exec(home: Path) -> str:
    local_bin = home / ".local" / "bin" / "sidr-launch-webapp"
    if local_bin.is_file():
        return str(local_bin)
    repo_bin = Path(__file__).resolve().parents[2] / "bin" / "sidr-launch-webapp"
    if repo_bin.is_file():
        return str(repo_bin)
    return "sidr-launch-webapp"


def build_launch_command(
    url_or_name: str,
    *,
    slug: str = "",
    profile_dir: str = "",
    which_fn: Callable[[str], str | None] = shutil.which,
) -> list[str]:
    """Build the browser launch command with Chromium app mode and Firefox/Zen fallback."""
    url, default_title = normalize_url(url_or_name)
    effective_slug = slugify(slug) if slug.strip() else slugify(default_title)
    wm_class = f"sidr-webapp-{effective_slug}"

    for browser in CHROMIUM_BROWSERS:
        found = which_fn(browser)
        if found:
            cmd = [found, f"--app={url}", f"--class={wm_class}"]
            if profile_dir.strip():
                cmd.append(f"--user-data-dir={profile_dir.strip()}")
            return cmd

    for browser in GECKO_BROWSERS:
        found = which_fn(browser)
        if found:
            if profile_dir.strip():
                return [
                    found,
                    "--profile",
                    profile_dir.strip(),
                    "--no-remote",
                    "--new-window",
                    url,
                ]
            return [found, "--new-window", url]

    xdg = which_fn("xdg-open")
    if xdg:
        return [xdg, url]
    raise RuntimeError("No supported browser found (brave, chromium, chrome, zen-browser, firefox)")


class _HeadIconParser(HTMLParser):
    """Extract <link> icon/manifest candidates from an HTML document."""

    def __init__(self) -> None:
        super().__init__()
        self.links: list[dict[str, str]] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag.lower() != "link":
            return
        attr_map = {k.lower(): (v or "") for k, v in attrs if k}
        if attr_map.get("href"):
            self.links.append(attr_map)


def _default_fetcher(target_url: str) -> tuple[bytes, str]:
    req = urllib.request.Request(
        target_url,
        headers={
            "User-Agent": (
                "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 "
                "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
            ),
            "Accept": (
                "text/html,application/xhtml+xml,image/png,image/svg+xml,"
                "image/*;q=0.9,*/*;q=0.8"
            ),
        },
    )
    with urllib.request.urlopen(req, timeout=6.0) as resp:  # noqa: S310
        ctype = str(resp.headers.get("Content-Type") or "").lower()
        data = resp.read(2 * 1024 * 1024)
        return data, ctype


def _parse_icon_size(sizes: str) -> int:
    best = 0
    for token in sizes.lower().split():
        if token == "any":
            return 512 * 512
        m = re.match(r"^(\d+)x(\d+)$", token)
        if m:
            best = max(best, int(m.group(1)) * int(m.group(2)))
    return best


def _detect_image_ext(data: bytes, ctype: str, source_url: str = "") -> str:
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return ".png"
    head = data[:512].decode("utf-8", errors="ignore").lstrip().lower()
    if "<html" in head or "<!doctype html" in head:
        return ""
    if ("<svg" in head and ("<?xml" in head or head.startswith("<svg"))) or "image/svg" in ctype:
        if "<svg" in head:
            return ".svg"
        return ""
    if data[:4] == b"\x00\x00\x01\x00":
        return ".ico"
    if data[:3] == b"\xff\xd8\xff":
        return ".jpg"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return ".webp"
    if data[:6] in (b"GIF87a", b"GIF89a"):
        return ".gif"
    path_low = urllib.parse.urlsplit(source_url).path.lower()
    if "image/png" in ctype or path_low.endswith(".png"):
        return ".png" if data else ""
    return ""


def _convert_to_png_if_possible(src_bytes: bytes, src_ext: str, dst_png: Path) -> bool:
    if src_ext == ".png":
        dst_png.write_bytes(src_bytes)
        return True
    if src_ext == ".svg":
        return False
    magick = shutil.which("magick") or shutil.which("convert")
    if not magick:
        return False
    tmp_src = dst_png.with_suffix(src_ext or ".img")
    try:
        tmp_src.write_bytes(src_bytes)
        res = subprocess.run(
            [magick, f"{tmp_src}[0]", str(dst_png)],
            capture_output=True,
            timeout=5.0,
            check=False,
        )
        return res.returncode == 0 and dst_png.is_file() and dst_png.stat().st_size > 0
    except Exception:
        return False
    finally:
        tmp_src.unlink(missing_ok=True)


def _write_monogram_svg(name: str, slug: str, icons_dir: Path) -> Path:
    letter = "?"
    for ch in name.strip():
        if ch.isalnum():
            letter = ch.upper()
            break
    hue_palette = (
        ("#89B4FA", "#CBA6F7"),
        ("#94E2D5", "#89B4FA"),
        ("#FAB387", "#F38BA8"),
        ("#A6E3A1", "#94E2D5"),
        ("#CBA6F7", "#F5C2E7"),
    )
    c1, c2 = hue_palette[sum(ord(c) for c in slug) % len(hue_palette)]
    svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">\n'
        "  <defs>\n"
        '    <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">\n'
        f'      <stop offset="0%" stop-color="{c1}"/>\n'
        f'      <stop offset="100%" stop-color="{c2}"/>\n'
        "    </linearGradient>\n"
        "  </defs>\n"
        '  <rect width="128" height="128" rx="28" fill="url(#g)"/>\n'
        '  <text x="64" y="82" text-anchor="middle" '
        'font-family="sans-serif" font-size="64" font-weight="700" fill="#11111B">'
        f"{letter}</text>\n"
        "</svg>\n"
    )
    out = icons_dir / f"{slug}.svg"
    out.write_text(svg, encoding="utf-8")
    return out


def _save_icon_bytes(
    data: bytes,
    ctype: str,
    source_url: str,
    slug: str,
    icons_dir: Path,
) -> Path | None:
    ext = _detect_image_ext(data, ctype, source_url)
    if not ext:
        return None
    if ext == ".png":
        out = icons_dir / f"{slug}.png"
        out.write_bytes(data)
        return out
    if ext == ".svg":
        out = icons_dir / f"{slug}.svg"
        out.write_bytes(data)
        return out
    png_out = icons_dir / f"{slug}.png"
    if _convert_to_png_if_possible(data, ext, png_out):
        return png_out
    out = icons_dir / f"{slug}{ext}"
    out.write_bytes(data)
    return out


def _collect_icon_candidates(url: str, fetcher: Fetcher) -> list[str]:
    parsed = urllib.parse.urlsplit(url)
    origin = f"{parsed.scheme}://{parsed.netloc}"
    scored: list[tuple[int, str]] = []
    manifest_urls: list[str] = []

    try:
        html_bytes, ctype = fetcher(url)
        head_low = html_bytes[:4096].lower()
        if "html" in ctype or b"<html" in head_low[:1024] or b"<link" in head_low:
            parser = _HeadIconParser()
            parser.feed(html_bytes.decode("utf-8", errors="ignore"))
            for link in parser.links:
                rel_tokens = {t.lower() for t in link.get("rel", "").split()}
                href = urllib.parse.urljoin(url, link["href"].strip())
                if "manifest" in rel_tokens:
                    manifest_urls.append(href)
                    continue
                is_apple = (
                    "apple-touch-icon" in rel_tokens
                    or "apple-touch-icon-precomposed" in rel_tokens
                )
                is_icon = "icon" in rel_tokens or "shortcut" in rel_tokens
                if not (is_apple or is_icon):
                    continue
                size_score = _parse_icon_size(link.get("sizes", ""))
                is_svg = (
                    "svg" in link.get("type", "").lower()
                    or urllib.parse.urlsplit(href).path.lower().endswith(".svg")
                )
                base = 100000 if is_apple else (85000 if is_svg else 50000)
                scored.append((base + size_score, href))
    except Exception:
        pass

    for m_url in manifest_urls[:2]:
        try:
            m_bytes, _ = fetcher(m_url)
            manifest = json.loads(m_bytes.decode("utf-8", errors="ignore"))
            icons = manifest.get("icons")
            if isinstance(icons, list):
                for item in icons:
                    if not isinstance(item, dict) or not item.get("src"):
                        continue
                    src = urllib.parse.urljoin(m_url, str(item["src"]))
                    size_score = _parse_icon_size(str(item.get("sizes") or ""))
                    is_svg = (
                        "svg" in str(item.get("type") or "").lower()
                        or urllib.parse.urlsplit(src).path.lower().endswith(".svg")
                    )
                    base = 90000 if is_svg else 75000
                    scored.append((base + size_score, src))
        except Exception:
            continue

    scored.sort(key=lambda pair: pair[0], reverse=True)
    candidates = [href for _, href in scored]
    for fallback in (
        f"{origin}/apple-touch-icon.png",
        f"{origin}/favicon.svg",
        f"{origin}/favicon.png",
        f"{origin}/favicon.ico",
    ):
        if fallback not in candidates:
            candidates.append(fallback)
    return candidates


def fetch_icon(
    url: str,
    slug: str,
    name: str,
    icons_dir: Path,
    *,
    custom_icon: str = "",
    fetcher: Fetcher = _default_fetcher,
) -> Path:
    """Fetch and cache an icon for ``slug`` in ``icons_dir``."""
    icons_dir.mkdir(parents=True, exist_ok=True)
    for stale in icons_dir.glob(f"{slug}.*"):
        stale.unlink(missing_ok=True)

    icon_arg = custom_icon.strip()
    if icon_arg:
        local = Path(icon_arg).expanduser()
        if local.is_file():
            data = local.read_bytes()
            saved = _save_icon_bytes(data, "", str(local), slug, icons_dir)
            if saved is not None:
                return saved
            ext = local.suffix.lower() or ".png"
            dst = icons_dir / f"{slug}{ext}"
            shutil.copy2(local, dst)
            return dst
        if icon_arg.startswith(("http://", "https://")):
            try:
                data, ctype = fetcher(icon_arg)
                saved = _save_icon_bytes(data, ctype, icon_arg, slug, icons_dir)
                if saved is not None:
                    return saved
            except Exception:
                pass

    for cand_url in _collect_icon_candidates(url, fetcher):
        try:
            data, ctype = fetcher(cand_url)
            saved = _save_icon_bytes(data, ctype, cand_url, slug, icons_dir)
            if saved is not None:
                return saved
        except (urllib.error.URLError, OSError, ValueError):
            continue
        except Exception:
            continue

    return _write_monogram_svg(name, slug, icons_dir)


def _render_desktop_entry(
    *,
    name: str,
    url: str,
    slug: str,
    icon_path: Path,
    exec_line: str,
) -> str:
    return (
        "[Desktop Entry]\n"
        "Version=1.0\n"
        "Type=Application\n"
        f"Name={name}\n"
        f"Comment=Web App for {url}\n"
        f"Exec={exec_line}\n"
        f"Icon={icon_path}\n"
        "Terminal=false\n"
        "Categories=Network;WebBrowser;\n"
        "StartupNotify=true\n"
        f"StartupWMClass=sidr-webapp-{slug}\n"
        "X-Sidr-WebApp=true\n"
        f"X-Sidr-WebApp-Slug={slug}\n"
        f"X-Sidr-WebApp-URL={url}\n"
    )


def _parse_desktop_kv(path: Path) -> dict[str, str]:
    data: dict[str, str] = {}
    in_entry = False
    try:
        lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
    except OSError:
        return data
    for raw in lines:
        ln = raw.strip()
        if not ln or ln.startswith("#"):
            continue
        if ln.startswith("[") and ln.endswith("]"):
            sec = ln[1:-1].strip()
            if sec == "Desktop Entry":
                in_entry = True
                continue
            if in_entry:
                break
            continue
        if in_entry and "=" in ln:
            k, v = ln.split("=", 1)
            data[k.strip()] = v.strip()
    return data


def _refresh_desktop_db(apps_dir: Path) -> None:
    tool = shutil.which("update-desktop-database")
    if not tool:
        return
    with contextlib.suppress(Exception):
        subprocess.run([tool, str(apps_dir)], capture_output=True, timeout=3.0, check=False)


def install_webapp(
    url_or_name: str,
    *,
    name: str = "",
    icon: str = "",
    isolated_profile: bool = False,
    no_desktop: bool = False,
    home_dir: Path | None = None,
    fetcher: Fetcher = _default_fetcher,
) -> dict[str, Any]:
    """Install a web app `.desktop` entry, optional desktop icon, and cached icon."""
    home = home_dir or Path.home()
    url, resolved_name, slug = resolve_target(url_or_name, name)

    apps_dir = home / ".local" / "share" / "applications"
    desktop_dir = home / "Desktop"
    icons_dir = home / ".local" / "share" / "sidr" / "webapp-icons"
    profiles_dir = home / ".local" / "share" / "sidr" / "webapp-profiles"

    apps_dir.mkdir(parents=True, exist_ok=True)
    icon_path = fetch_icon(
        url,
        slug,
        resolved_name,
        icons_dir,
        custom_icon=icon,
        fetcher=fetcher,
    )

    launcher_exec = _launch_webapp_exec(home)
    exec_parts = [
        _desktop_quote(launcher_exec),
        _desktop_quote(url),
        "--slug",
        _desktop_quote(slug),
    ]
    profile_dir = profiles_dir / slug
    if isolated_profile:
        profile_dir.mkdir(parents=True, exist_ok=True)
        exec_parts.extend(["--profile-dir", _desktop_quote(str(profile_dir))])
    exec_line = " ".join(exec_parts)

    content = _render_desktop_entry(
        name=resolved_name,
        url=url,
        slug=slug,
        icon_path=icon_path,
        exec_line=exec_line,
    )

    app_desktop = apps_dir / f"sidr-webapp-{slug}.desktop"
    app_desktop.write_text(content, encoding="utf-8")
    os.chmod(app_desktop, 0o755)

    desktop_shortcut = ""
    if not no_desktop:
        desktop_dir.mkdir(parents=True, exist_ok=True)
        shortcut_path = desktop_dir / _safe_desktop_filename(resolved_name, slug)
        shortcut_path.write_text(content, encoding="utf-8")
        os.chmod(shortcut_path, 0o755)
        desktop_shortcut = str(shortcut_path)

    _refresh_desktop_db(apps_dir)

    entry = WebAppEntry(
        slug=slug,
        name=resolved_name,
        url=url,
        icon=str(icon_path),
        wm_class=f"sidr-webapp-{slug}",
        desktop_entry=str(app_desktop),
        desktop_shortcut=desktop_shortcut,
        isolated_profile=isolated_profile,
    )
    return {"ok": True, **asdict(entry)}


def _find_desktop_shortcuts_for_slug(desktop_dir: Path, slug: str) -> list[Path]:
    matches: list[Path] = []
    if not desktop_dir.is_dir():
        return matches
    expected_wm = f"sidr-webapp-{slug}"
    for candidate in sorted(desktop_dir.glob("*.desktop")):
        kv = _parse_desktop_kv(candidate)
        if kv.get("X-Sidr-WebApp", "").lower() != "true":
            continue
        item_slug = kv.get("X-Sidr-WebApp-Slug", "")
        wm = kv.get("StartupWMClass", "")
        if item_slug == slug or wm == expected_wm:
            matches.append(candidate)
    return matches


def list_webapps(*, home_dir: Path | None = None) -> list[dict[str, Any]]:
    """List all installed Sidr Web Apps from XDG applications directory."""
    home = home_dir or Path.home()
    apps_dir = home / ".local" / "share" / "applications"
    desktop_dir = home / "Desktop"
    if not apps_dir.is_dir():
        return []

    items: list[dict[str, Any]] = []
    for entry_path in sorted(apps_dir.glob("sidr-webapp-*.desktop")):
        kv = _parse_desktop_kv(entry_path)
        if kv.get("X-Sidr-WebApp", "").lower() != "true":
            continue
        slug = kv.get("X-Sidr-WebApp-Slug") or entry_path.stem.removeprefix("sidr-webapp-")
        shortcuts = _find_desktop_shortcuts_for_slug(desktop_dir, slug)
        exec_str = kv.get("Exec", "")
        items.append(
            asdict(
                WebAppEntry(
                    slug=slug,
                    name=kv.get("Name") or slug,
                    url=kv.get("X-Sidr-WebApp-URL") or "",
                    icon=kv.get("Icon") or "",
                    wm_class=kv.get("StartupWMClass") or f"sidr-webapp-{slug}",
                    desktop_entry=str(entry_path),
                    desktop_shortcut=str(shortcuts[0]) if shortcuts else "",
                    isolated_profile="--profile-dir" in exec_str,
                )
            )
        )
    return items


def remove_webapp(slug_or_id: str, *, home_dir: Path | None = None) -> dict[str, Any]:
    """Remove an installed web app's desktop entries, cached icons, and isolated profile."""
    home = home_dir or Path.home()
    raw = slug_or_id.strip()
    if raw.endswith(".desktop"):
        raw = raw.removesuffix(".desktop")
    if raw.startswith("sidr-webapp-"):
        raw = raw.removeprefix("sidr-webapp-")
    slug = slugify(raw) if raw else ""
    if not slug:
        return {"ok": False, "error": "Web app slug cannot be empty"}

    apps_dir = home / ".local" / "share" / "applications"
    desktop_dir = home / "Desktop"
    icons_dir = home / ".local" / "share" / "sidr" / "webapp-icons"
    profiles_dir = home / ".local" / "share" / "sidr" / "webapp-profiles"

    removed_paths: list[str] = []
    app_entry = apps_dir / f"sidr-webapp-{slug}.desktop"
    app_name = slug
    if app_entry.is_file():
        kv = _parse_desktop_kv(app_entry)
        app_name = kv.get("Name") or slug
        app_entry.unlink()
        removed_paths.append(str(app_entry))

    for shortcut in _find_desktop_shortcuts_for_slug(desktop_dir, slug):
        if app_name == slug:
            kv = _parse_desktop_kv(shortcut)
            app_name = kv.get("Name") or slug
        shortcut.unlink()
        removed_paths.append(str(shortcut))

    if icons_dir.is_dir():
        for icon_file in icons_dir.glob(f"{slug}.*"):
            icon_file.unlink()
            removed_paths.append(str(icon_file))

    profile_dir = profiles_dir / slug
    if profile_dir.is_dir():
        shutil.rmtree(profile_dir)
        removed_paths.append(str(profile_dir))

    if not removed_paths:
        return {"ok": False, "slug": slug, "error": f"Web app '{slug}' not found"}

    _refresh_desktop_db(apps_dir)
    return {"ok": True, "slug": slug, "name": app_name, "removed": removed_paths}


def register_webapp_subparser(subparsers: Any) -> Any:
    """Attach the ``webapp`` command tree to an argparse subparsers action."""
    p_web = subparsers.add_parser("webapp", help="Install, list, and remove desktop Web Apps")
    web_sub = p_web.add_subparsers(dest="webapp_action", required=True)

    p_inst = web_sub.add_parser("install", help="Install a URL or domain as a desktop Web App")
    p_inst.add_argument("target", help="URL, domain, or known app name (e.g. whatsapp, figma.com)")
    p_inst.add_argument("--name", default="", help="Custom desktop application name")
    p_inst.add_argument("--icon", default="", help="Custom icon URL or local file path")
    p_inst.add_argument(
        "--isolated-profile",
        action="store_true",
        help="Use an isolated browser profile directory for this web app",
    )
    p_inst.add_argument(
        "--no-desktop",
        action="store_true",
        help="Skip creating ~/Desktop/<App Name>.desktop shortcut",
    )
    p_inst.add_argument("--json", action="store_true", help="Output JSON")

    p_list = web_sub.add_parser("list", help="List installed Sidr Web Apps")
    p_list.add_argument("--json", action="store_true", help="Output JSON")

    p_rm = web_sub.add_parser("remove", help="Remove an installed Sidr Web App")
    p_rm.add_argument("slug", help="Web app slug or desktop ID")
    p_rm.add_argument("--json", action="store_true", help="Output JSON")
    return p_web


def handle_webapp_args(args: argparse.Namespace) -> int:
    """Execute a parsed ``webapp`` subcommand."""
    act = args.webapp_action
    as_json = bool(getattr(args, "json", False))

    if act == "install":
        try:
            res = install_webapp(
                args.target,
                name=args.name,
                icon=args.icon,
                isolated_profile=bool(args.isolated_profile),
                no_desktop=bool(args.no_desktop),
            )
        except ValueError as exc:
            err = {"ok": False, "error": str(exc)}
            if as_json:
                print(json.dumps(err, ensure_ascii=False))
            else:
                sys.stderr.write(f"sidr-webapp: {exc}\n")
            return 1
        if as_json:
            print(json.dumps(res, ensure_ascii=False))
        else:
            print(f"Installed {res['name']} ({res['slug']}) -> {res['url']}")
            print(f"  Desktop entry: {res['desktop_entry']}")
            if res["desktop_shortcut"]:
                print(f"  Desktop icon:  {res['desktop_shortcut']}")
            print(f"  Icon:          {res['icon']}")
        return 0

    if act == "list":
        entries = list_webapps()
        if as_json:
            print(json.dumps(entries, ensure_ascii=False))
        elif not entries:
            print("No Sidr Web Apps installed.")
        else:
            for item in entries:
                desk_flag = " [Desktop]" if item["desktop_shortcut"] else ""
                prof_flag = " [Isolated]" if item["isolated_profile"] else ""
                print(f"{item['slug']:<18} {item['name']:<22} {item['url']}{desk_flag}{prof_flag}")
        return 0

    if act == "remove":
        res = remove_webapp(args.slug)
        if as_json:
            print(json.dumps(res, ensure_ascii=False))
        elif res.get("ok"):
            print(f"Removed {res.get('name', res['slug'])} ({res['slug']})")
        else:
            sys.stderr.write(f"sidr-webapp: {res.get('error', 'Remove failed')}\n")
        return 0 if res.get("ok") else 1

    return 1


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="sidr-webapp", description="Sidr Web App Installer")
    sub = parser.add_subparsers(dest="command", required=True)

    p_inst = sub.add_parser("install", help="Install a URL or domain as a desktop Web App")
    p_inst.add_argument("target")
    p_inst.add_argument("--name", default="")
    p_inst.add_argument("--icon", default="")
    p_inst.add_argument("--isolated-profile", action="store_true")
    p_inst.add_argument("--no-desktop", action="store_true")
    p_inst.add_argument("--json", action="store_true")

    p_list = sub.add_parser("list", help="List installed Sidr Web Apps")
    p_list.add_argument("--json", action="store_true")

    p_rm = sub.add_parser("remove", help="Remove an installed Sidr Web App")
    p_rm.add_argument("slug")
    p_rm.add_argument("--json", action="store_true")

    args = parser.parse_args(argv)
    args.webapp_action = args.command
    return handle_webapp_args(args)


if __name__ == "__main__":
    sys.exit(main())
