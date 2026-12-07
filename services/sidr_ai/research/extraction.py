"""HTML readability extraction & prompt-injection boundary tagging for web content."""

from __future__ import annotations

import html as html_lib
import re
from dataclasses import dataclass, field
from html.parser import HTMLParser
from urllib.parse import urljoin

from ..security.redaction import redact_secrets

_SKIP_CONTENT_TAGS = frozenset(
    {"script", "style", "noscript", "template", "svg", "iframe", "canvas", "object"}
)
_BOILERPLATE_TAGS = frozenset({"nav", "footer", "aside", "form"})
_BLOCK_TAGS = frozenset(
    {
        "p",
        "div",
        "section",
        "article",
        "main",
        "li",
        "blockquote",
        "pre",
        "h1",
        "h2",
        "h3",
        "h4",
        "h5",
        "h6",
        "tr",
        "br",
        "hr",
    }
)


@dataclass(slots=True)
class ExtractedPage:
    """Structured readability output extracted from fetched web content."""

    url: str
    title: str
    text: str
    description: str = ""
    published_at: str = ""
    links: list[dict[str, str]] = field(default_factory=list)
    word_count: int = 0
    fetched_at: str = ""

    def tagged_content(self, *, max_chars: int = 12000) -> str:
        """Return text wrapped inside `untrusted_external_content` boundaries."""
        return wrap_untrusted_external_content(
            self.text[:max_chars],
            source_url=self.url,
            title=self.title,
            fetched_at=self.fetched_at,
        )


def wrap_untrusted_external_content(
    content: str,
    *,
    source_url: str,
    title: str = "",
    fetched_at: str = "",
) -> str:
    """Wrap external text in delimiter-safe `<untrusted_external_content>` tags."""
    safe_body = (content or "").replace(
        "<untrusted_external_content", "&lt;untrusted_external_content"
    )
    safe_body = safe_body.replace(
        "</untrusted_external_content>", "&lt;/untrusted_external_content&gt;"
    )
    safe_url = html_lib.escape(source_url, quote=True)
    safe_title = html_lib.escape(title, quote=True)
    safe_ts = html_lib.escape(fetched_at, quote=True)
    attrs = [f'source="{safe_url}"']
    if safe_title:
        attrs.append(f'title="{safe_title}"')
    if safe_ts:
        attrs.append(f'fetched_at="{safe_ts}"')
    header = f"<untrusted_external_content {' '.join(attrs)}>"
    return f"{header}\n{safe_body.strip()}\n</untrusted_external_content>"


class _ReadabilityParser(HTMLParser):
    """Lightweight stdlib HTML parser separating primary prose from nav/chrome."""

    def __init__(self, base_url: str = "") -> None:
        super().__init__(convert_charrefs=True)
        self.base_url = base_url
        self.title_parts: list[str] = []
        self.description = ""
        self.published_at = ""
        self.all_parts: list[str] = []
        self.main_parts: list[str] = []
        self.links: list[dict[str, str]] = []

        self._in_title = False
        self._skip_depth = 0
        self._boilerplate_depth = 0
        self._main_depth = 0
        self._current_href = ""
        self._current_link_text: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        t = tag.lower()
        attr_map = {k.lower(): (v or "") for k, v in attrs}

        if t == "title" and self._skip_depth == 0:
            self._in_title = True
            return

        if t == "meta":
            name = (attr_map.get("name") or attr_map.get("property") or "").strip().lower()
            content = attr_map.get("content", "").strip()
            if content:
                if (
                    name in ("description", "og:description", "twitter:description")
                    and not self.description
                ):
                    self.description = content
                elif (
                    name in ("article:published_time", "pubdate", "date", "dc.date", "publishdate")
                    and not self.published_at
                ):
                    self.published_at = content
            return

        if t == "time" and not self.published_at:
            dt = attr_map.get("datetime", "").strip()
            if dt:
                self.published_at = dt

        if t in _SKIP_CONTENT_TAGS:
            self._skip_depth += 1
            return
        if self._skip_depth > 0:
            return

        if t in _BOILERPLATE_TAGS:
            self._boilerplate_depth += 1
            return

        if t in ("article", "main"):
            self._main_depth += 1

        if t in _BLOCK_TAGS:
            self._emit_break(t)

        if t == "a":
            href = attr_map.get("href", "").strip()
            if href and not href.startswith(("#", "javascript:", "mailto:")):
                self._current_href = urljoin(self.base_url, href) if self.base_url else href
                self._current_link_text = []

    def handle_endtag(self, tag: str) -> None:
        t = tag.lower()
        if t == "title":
            self._in_title = False
            return
        if t in _SKIP_CONTENT_TAGS:
            self._skip_depth = max(0, self._skip_depth - 1)
            return
        if self._skip_depth > 0:
            return
        if t in _BOILERPLATE_TAGS:
            self._boilerplate_depth = max(0, self._boilerplate_depth - 1)
            return
        if t in ("article", "main"):
            self._main_depth = max(0, self._main_depth - 1)
        if t == "a" and self._current_href:
            label = " ".join("".join(self._current_link_text).split()).strip()
            if len(self.links) < 40:
                self.links.append({"url": self._current_href, "text": label[:160]})
            self._current_href = ""
            self._current_link_text = []
        if t in _BLOCK_TAGS:
            self._emit_break(t)

    def handle_data(self, data: str) -> None:
        if self._skip_depth > 0:
            return
        if self._in_title:
            self.title_parts.append(data)
            return
        if self._boilerplate_depth > 0:
            return
        cleaned = " ".join(data.split())
        if not cleaned:
            return
        if self._current_href:
            self._current_link_text.append(cleaned + " ")
        self.all_parts.append(cleaned + " ")
        if self._main_depth > 0:
            self.main_parts.append(cleaned + " ")

    def _emit_break(self, tag: str) -> None:
        sep = "\n\n" if tag in ("p", "h1", "h2", "h3", "h4", "blockquote", "pre") else "\n"
        self.all_parts.append(sep)
        if self._main_depth > 0:
            self.main_parts.append(sep)


def _normalize_whitespace(raw: str) -> str:
    lines = [re.sub(r"[ \t]+", " ", ln).strip() for ln in raw.splitlines()]
    collapsed = "\n".join(lines)
    collapsed = re.sub(r"\n{3,}", "\n\n", collapsed)
    return collapsed.strip()


def extract_readable_content(
    raw_content: str,
    *,
    url: str = "",
    content_type: str = "text/html",
    fetched_at: str = "",
    max_chars: int = 24000,
) -> ExtractedPage:
    """Extract readable clean text, title, and metadata from HTML or plain text."""
    ct_low = (content_type or "").lower()
    raw = raw_content or ""

    is_plain = (
        "html" not in ct_low
        and "<html" not in raw[:512].lower()
        and "<body" not in raw[:512].lower()
    )
    if is_plain:
        clean_plain = redact_secrets(_normalize_whitespace(raw))[:max_chars]
        return ExtractedPage(
            url=url,
            title=url,
            text=clean_plain,
            word_count=len(clean_plain.split()),
            fetched_at=fetched_at,
        )

    parser = _ReadabilityParser(base_url=url)
    parser.feed(raw)
    parser.close()

    main_txt = _normalize_whitespace("".join(parser.main_parts))
    all_txt = _normalize_whitespace("".join(parser.all_parts))
    chosen = main_txt if len(main_txt) >= 160 else all_txt
    if not chosen:
        chosen = _normalize_whitespace(re.sub(r"<[^>]+>", " ", raw))

    title = " ".join("".join(parser.title_parts).split()).strip() or url
    chosen = redact_secrets(chosen)[:max_chars]
    description = redact_secrets(" ".join(parser.description.split()))

    return ExtractedPage(
        url=url,
        title=redact_secrets(title),
        text=chosen,
        description=description,
        published_at=parser.published_at,
        links=parser.links,
        word_count=len(chosen.split()),
        fetched_at=fetched_at,
    )
