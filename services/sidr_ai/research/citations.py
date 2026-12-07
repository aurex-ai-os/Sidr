"""Source tracking, duplicate URL collapsing, conflict detection & Markdown citation reports."""

from __future__ import annotations

import re
from collections.abc import Iterable
from dataclasses import dataclass, field
from datetime import UTC, datetime
from urllib.parse import parse_qsl, urlencode, urlparse, urlunparse

_TRACKING_PARAM_PREFIXES = ("utm_", "mtm_", "pk_")
_TRACKING_PARAM_NAMES = frozenset({"fbclid", "gclid", "mc_cid", "mc_eid", "ref_src"})

_STOPWORDS = frozenset(
    {
        "about",
        "after",
        "against",
        "also",
        "been",
        "between",
        "could",
        "from",
        "have",
        "into",
        "more",
        "should",
        "than",
        "that",
        "their",
        "there",
        "these",
        "they",
        "this",
        "those",
        "with",
        "would",
    }
)
_NUMBER_RE = re.compile(r"\b\d+(?:\.\d+)?%?\b")
_NEGATION_RE = re.compile(
    r"\b(?:not|never|no longer|deprecated|unsupported|disabled|false)\b",
    re.I,
)
_AFFIRMATION_RE = re.compile(r"\b(?:supported|enabled|recommended|active|true|available)\b", re.I)


def canonicalize_url(url: str) -> str:
    """Normalize a URL for deterministic duplicate source collapsing."""
    cleaned = (url or "").strip()
    if not cleaned:
        return ""
    parsed = urlparse(cleaned)
    scheme = parsed.scheme.lower()
    netloc = parsed.netloc.lower()
    if scheme == "http" and netloc.endswith(":80"):
        netloc = netloc[:-3]
    elif scheme == "https" and netloc.endswith(":443"):
        netloc = netloc[:-4]

    path = parsed.path or "/"
    if path != "/" and path.endswith("/"):
        path = path.rstrip("/")

    kept_params = [
        (k, v)
        for k, v in parse_qsl(parsed.query, keep_blank_values=False)
        if not k.lower().startswith(_TRACKING_PARAM_PREFIXES)
        and k.lower() not in _TRACKING_PARAM_NAMES
    ]
    kept_params.sort()
    query = urlencode(kept_params)
    return urlunparse((scheme, netloc, path, "", query, ""))


def compute_freshness_label(
    *,
    retrieved_at: float,
    published_at: str = "",
) -> str:
    """Return human-readable freshness metadata from `published_at` or `retrieved_at`."""
    if published_at.strip():
        return f"published {published_at.strip()}"
    age_s = max(0.0, datetime.now(UTC).timestamp() - retrieved_at)
    if age_s < 3600:
        return "fresh (<1h)"
    if age_s < 86400:
        return f"recent ({int(age_s // 3600)}h ago)"
    return f"retrieved {datetime.fromtimestamp(retrieved_at, tz=UTC).strftime('%Y-%m-%d')}"


@dataclass(slots=True)
class CitationSource:
    """Tracked citation source entry with freshness & claim snippets."""

    index: int
    url: str
    canonical_url: str
    title: str
    snippet: str
    retrieved_at: float
    retrieved_iso: str
    freshness_label: str
    published_at: str = ""
    provider: str = ""
    claims: list[str] = field(default_factory=list)

    def to_dict(self) -> dict[str, object]:
        return {
            "index": self.index,
            "url": self.url,
            "canonical_url": self.canonical_url,
            "title": self.title,
            "snippet": self.snippet,
            "retrieved_at": self.retrieved_at,
            "retrieved_iso": self.retrieved_iso,
            "freshness_label": self.freshness_label,
            "published_at": self.published_at,
            "provider": self.provider,
            "claims": list(self.claims),
        }


@dataclass(frozen=True, slots=True)
class ConflictFlag:
    """Detected contradiction or numeric discrepancy between two cited sources."""

    topic_terms: tuple[str, ...]
    source_a: int
    claim_a: str
    source_b: int
    claim_b: str
    reason: str

    def to_dict(self) -> dict[str, object]:
        return {
            "topic_terms": list(self.topic_terms),
            "source_a": self.source_a,
            "claim_a": self.claim_a,
            "source_b": self.source_b,
            "claim_b": self.claim_b,
            "reason": self.reason,
        }


def _topic_tokens(text: str) -> set[str]:
    words = re.findall(r"[a-zA-Z][a-zA-Z0-9_-]{2,}", text.lower())
    return {w for w in words if w not in _STOPWORDS}


class CitationTracker:
    """Tracks cited URLs, collapses duplicates, detects conflicts, and exports Markdown."""

    def __init__(self) -> None:
        self._sources: list[CitationSource] = []
        self._by_canonical: dict[str, CitationSource] = {}
        self._manual_conflicts: list[ConflictFlag] = []

    @property
    def sources(self) -> list[CitationSource]:
        return list(self._sources)

    def add_source(
        self,
        url: str,
        *,
        title: str = "",
        snippet: str = "",
        retrieved_at: float | None = None,
        published_at: str = "",
        provider: str = "",
        claims: Iterable[str] = (),
    ) -> CitationSource:
        canonical = canonicalize_url(url)
        ts = retrieved_at if retrieved_at is not None else datetime.now(UTC).timestamp()
        iso = datetime.fromtimestamp(ts, tz=UTC).isoformat()
        freshness = compute_freshness_label(retrieved_at=ts, published_at=published_at)
        cleaned_claims = [c.strip() for c in claims if isinstance(c, str) and c.strip()]
        if not cleaned_claims and snippet.strip():
            for sent in re.split(r"(?<=[.!?])\s+", snippet.strip()):
                s = sent.strip()
                if len(s) >= 12:
                    cleaned_claims.append(s)
                if len(cleaned_claims) >= 4:
                    break

        existing = self._by_canonical.get(canonical)
        if existing is not None:
            if title.strip() and (not existing.title or existing.title == existing.url):
                existing.title = title.strip()
            if len(snippet.strip()) > len(existing.snippet):
                existing.snippet = snippet.strip()
            if published_at.strip() and not existing.published_at:
                existing.published_at = published_at.strip()
                existing.freshness_label = compute_freshness_label(
                    retrieved_at=max(existing.retrieved_at, ts),
                    published_at=existing.published_at,
                )
            if ts > existing.retrieved_at:
                existing.retrieved_at = ts
                existing.retrieved_iso = iso
            for cl in cleaned_claims:
                if cl not in existing.claims:
                    existing.claims.append(cl)
            return existing

        entry = CitationSource(
            index=len(self._sources) + 1,
            url=url.strip(),
            canonical_url=canonical,
            title=(title or url).strip(),
            snippet=snippet.strip(),
            retrieved_at=ts,
            retrieved_iso=iso,
            freshness_label=freshness,
            published_at=published_at.strip(),
            provider=provider.strip(),
            claims=cleaned_claims,
        )
        self._sources.append(entry)
        self._by_canonical[canonical] = entry
        return entry

    def flag_conflict(
        self,
        *,
        source_a: int,
        claim_a: str,
        source_b: int,
        claim_b: str,
        reason: str,
        topic_terms: tuple[str, ...] = (),
    ) -> None:
        self._manual_conflicts.append(
            ConflictFlag(
                topic_terms=topic_terms,
                source_a=source_a,
                claim_a=claim_a,
                source_b=source_b,
                claim_b=claim_b,
                reason=reason,
            )
        )

    def detect_conflicts(self) -> list[ConflictFlag]:
        """Flag numeric or polarity contradictions across distinct tracked sources."""
        flags: list[ConflictFlag] = list(self._manual_conflicts)
        seen_pairs: set[tuple[int, int, str]] = {
            (min(f.source_a, f.source_b), max(f.source_a, f.source_b), f.reason) for f in flags
        }

        for i in range(len(self._sources)):
            src_a = self._sources[i]
            claims_a = src_a.claims or ([src_a.snippet] if src_a.snippet else [])
            for j in range(i + 1, len(self._sources)):
                src_b = self._sources[j]
                claims_b = src_b.claims or ([src_b.snippet] if src_b.snippet else [])
                for ca in claims_a:
                    toks_a = _topic_tokens(ca)
                    if len(toks_a) < 2:
                        continue
                    nums_a = set(_NUMBER_RE.findall(ca))
                    neg_a = bool(_NEGATION_RE.search(ca))
                    aff_a = bool(_AFFIRMATION_RE.search(ca))
                    for cb in claims_b:
                        toks_b = _topic_tokens(cb)
                        overlap = sorted(toks_a & toks_b)
                        if len(overlap) < 2:
                            continue
                        nums_b = set(_NUMBER_RE.findall(cb))
                        neg_b = bool(_NEGATION_RE.search(cb))
                        aff_b = bool(_AFFIRMATION_RE.search(cb))

                        reason = ""
                        if nums_a and nums_b and nums_a != nums_b:
                            reason = (
                                f"Conflicting numeric figures ({', '.join(sorted(nums_a))} "
                                f"vs {', '.join(sorted(nums_b))})"
                            )
                        elif (neg_a and aff_b) or (aff_a and neg_b):
                            reason = "Conflicting support/negation statements on shared topic"

                        if reason:
                            key = (src_a.index, src_b.index, reason)
                            if key not in seen_pairs:
                                seen_pairs.add(key)
                                flags.append(
                                    ConflictFlag(
                                        topic_terms=tuple(overlap[:5]),
                                        source_a=src_a.index,
                                        claim_a=ca[:220],
                                        source_b=src_b.index,
                                        claim_b=cb[:220],
                                        reason=reason,
                                    )
                                )
        return flags

    def render_markdown_report(
        self,
        title: str,
        *,
        synthesis: str = "",
        findings: Iterable[tuple[str, Iterable[int]]] = (),
    ) -> str:
        """Render a structured Markdown report with inline `[n]` citations & source list."""
        lines: list[str] = [f"# {title.strip() or 'Research Report'}", ""]
        if synthesis.strip():
            lines.append(synthesis.strip())
            lines.append("")

        finding_rows = list(findings)
        if finding_rows:
            lines.append("## Key Findings")
            lines.append("")
            for statement, cite_indices in finding_rows:
                cites = "".join(f"[{idx}]" for idx in cite_indices if idx > 0)
                suffix = f" {cites}" if cites else ""
                lines.append(f"- {statement.strip()}{suffix}")
            lines.append("")
        elif self._sources:
            lines.append("## Key Findings")
            lines.append("")
            for src in self._sources:
                summary = src.snippet or src.title
                lines.append(f"- {summary[:240]} [{src.index}]")
            lines.append("")

        conflicts = self.detect_conflicts()
        if conflicts:
            lines.append("## Conflicting Claims Flagged")
            lines.append("")
            for cf in conflicts:
                lines.append(
                    f"- **{cf.reason}** (`{', '.join(cf.topic_terms)}`): "
                    f"[{cf.source_a}] \"{cf.claim_a}\" vs [{cf.source_b}] \"{cf.claim_b}\""
                )
            lines.append("")

        lines.append("## Sources")
        lines.append("")
        if not self._sources:
            lines.append("_No sources recorded._")
        else:
            for src in self._sources:
                lines.append(
                    f"[{src.index}] **{src.title}** — {src.url} "
                    f"({src.freshness_label}, retrieved `{src.retrieved_iso}`)"
                )
        return "\n".join(lines).rstrip() + "\n"
