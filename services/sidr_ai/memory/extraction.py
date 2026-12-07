"""Deterministic memory extraction, secret blocking, deduplication, and contradiction detection."""

from __future__ import annotations

import re
from collections.abc import Iterable
from dataclasses import dataclass
from difflib import SequenceMatcher
from typing import Any

from ..security.redaction import redact_secrets
from .migrations import normalize_category

_WHITESPACE_RE = re.compile(r"\s+")
_PUNCT_RE = re.compile(r"[^a-z0-9\s_.:/-]")

_NEGATION_RE = re.compile(
    r"\b(?:not|never|don't|dont|do not|dislike|hate|avoid|stopped using|no longer)\b", re.I
)

_ANTONYM_GROUPS: tuple[tuple[str, str], ...] = (
    ("dark", "light"),
    ("tabs", "spaces"),
    ("vim", "emacs"),
    ("neovim", "vscode"),
    ("neovim", "vs code"),
    ("wayland", "x11"),
    ("enable", "disable"),
    ("enabled", "disabled"),
    ("true", "false"),
    ("on", "off"),
    ("local", "cloud"),
    ("sqlite", "postgresql"),
    ("sqlite", "postgres"),
    ("postgres", "mysql"),
    ("rest", "graphql"),
    ("python", "rust"),
    ("zsh", "bash"),
    ("fish", "bash"),
    ("fish", "zsh"),
    ("kitty", "alacritty"),
)

_EXPLICIT_REMEMBER_RE = re.compile(
    r"^\s*(?:remember(?:\s+that)?|save note|note to self)\s*[:,-]?\s+(.+)$", re.I
)

_KV_LINE_RE = re.compile(r"^\s*([a-zA-Z][a-zA-Z0-9 _/-]{1,32})\s*[:=]\s*(.+?)\s*$")
_PREF_STATEMENT_RE = re.compile(
    r"\b(?:i\s+(?:really\s+)?prefer|my\s+favorite|default\s+(?:to|is)|"
    r"always\s+use|never\s+use|i\s+use|prefer\s+using)\b\s+(.+)",
    re.I,
)
_DECISION_RE = re.compile(
    r"\b(?:we\s+decided(?:\s+to)?|decision\s*:|architecture\s*:|let'?s\s+(?:use|stick with)|"
    r"switched\s+to|settled\s+on)\b\s+(.+)",
    re.I,
)
_TASK_RE = re.compile(
    r"\b(?:todo\s*:|task\s*:|remind me to|need to remember to)\b\s+(.+)",
    re.I,
)
_PROFILE_RE = re.compile(
    r"\b(?:my\s+name\s+is|i\s+am\s+a|i'?m\s+a|i\s+work\s+(?:as|on)|my\s+shell\s+is|my\s+distro\s+is)\b\s+(.+)",
    re.I,
)

_SLOT_PATTERNS: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"\b(?:theme|color\s*scheme|dark\s+mode|light\s+mode)\b", re.I), "pref:theme"),
    (re.compile(r"\b(?:editor|ide|neovim|nvim|vscode|vs code|emacs|helix)\b", re.I), "pref:editor"),
    (re.compile(r"\b(?:indent|indentation|tabs|spaces)\b", re.I), "pref:indentation"),
    (re.compile(r"\b(?:terminal|kitty|alacritty|wezterm|foot)\b", re.I), "pref:terminal"),
    (
        re.compile(r"\b(?:database|db|postgres|postgresql|sqlite|mysql|mongodb)\b", re.I),
        "proj:database",
    ),
    (re.compile(r"\b(?:package manager|uv|pip|poetry|npm|pnpm|bun)\b", re.I), "pref:pkg_manager"),
    (
        re.compile(r"\b(?:provider|llm|ollama|gemini|anthropic|openai|omniroute)\b", re.I),
        "pref:provider",
    ),
    (re.compile(r"\b(?:language|coding style|formatting)\b", re.I), "pref:style"),
    (re.compile(r"\b(?:timezone|tz)\b", re.I), "profile:timezone"),
    (re.compile(r"\b(?:shell|distro|hyprland|wayland|x11)\b", re.I), "profile:environment"),
)

_CREDENTIAL_PHRASE_RE = re.compile(
    r"\b(?:my\s+(?:api|secret|access|private)\s+key\s+is|"
    r"password\s+(?:is|=|:)|passphrase\s+(?:is|=|:)|"
    r"aws_secret_access_key|ssh-rsa\s+AAAA|ssh-ed25519\s+AAAA)\b",
    re.I,
)


@dataclass(slots=True)
class MemoryCandidate:
    """Structured candidate extracted from user turns or explicit remember directives."""

    content: str
    category: str = "preference"
    project_scope: str | None = None
    confidence: float = 0.8
    importance: float = 0.55
    fact_key: str | None = None
    expires_at: float | None = None
    source: str = "extraction"


def contains_secret(text: str, *, extra_secrets: Iterable[str] = ()) -> bool:
    """Return True when raw text contains unredacted secrets, keys, tokens, or credentials."""
    if not text or not text.strip():
        return False
    scrubbed = redact_secrets(text, extra_secrets=extra_secrets)
    if scrubbed != text:
        return True
    return bool(_CREDENTIAL_PHRASE_RE.search(text))


def normalize_content(text: str) -> str:
    """Normalize memory wording for deterministic deduplication and comparisons."""
    low = _WHITESPACE_RE.sub(" ", text.strip().lower())
    # Strip polite leading conversational prefixes
    low = re.sub(r"^(?:the\s+user\s+|user\s+|i\s+)(?=prefer|prefers|use|uses|like|likes)", "", low)
    low = _PUNCT_RE.sub("", low)
    return _WHITESPACE_RE.sub(" ", low).strip()


def _content_tokens(text: str) -> set[str]:
    norm = normalize_content(text)
    stop = {"a", "an", "the", "is", "are", "to", "for", "of", "in", "on", "my", "user", "i"}
    return {tok for tok in norm.split() if len(tok) >= 2 and tok not in stop}


def classify_category(text: str, default: str = "preference") -> str:
    """Heuristically classify memory text into one of Sidr's 8 schema categories."""
    low = text.strip().lower()
    if _TASK_RE.search(low) or low.startswith(("todo", "task")):
        return "task"
    if _DECISION_RE.search(low) or low.startswith("decision"):
        return "decision"
    if _PROFILE_RE.search(low) or low.startswith(("name:", "shell:", "distro:", "user:")):
        return "profile"
    if any(k in low for k in ("workflow", "runbook", "deploy step", "pipeline")):
        return "workflow"
    if any(k in low for k in ("project", "repo", "codebase", "service", "database")):
        return "project"
    if any(k in low for k in ("summary", "recap", "earlier conversation")):
        return "summary"
    if _PREF_STATEMENT_RE.search(low) or any(
        k in low for k in ("prefer", "favorite", "always", "never")
    ):
        return "preference"
    return normalize_category(default)


def extract_fact_key(text: str, category: str = "preference") -> str | None:
    """Infer a canonical topic/slot key for contradiction matching."""
    stripped = text.strip()
    kv = _KV_LINE_RE.match(stripped)
    if kv:
        k_norm = re.sub(r"[^a-z0-9]+", "_", kv.group(1).strip().lower()).strip("_")
        if k_norm:
            return f"{normalize_category(category)}:{k_norm}"
    for pat, key in _SLOT_PATTERNS:
        if pat.search(stripped):
            return key
    return None


def text_similarity(a: str, b: str) -> float:
    """Compute lexical + sequence similarity in [0.0, 1.0] without heavy dependencies."""
    na = normalize_content(a)
    nb = normalize_content(b)
    if not na or not nb:
        return 0.0
    if na == nb:
        return 1.0
    ta = _content_tokens(na)
    tb = _content_tokens(nb)
    jaccard = len(ta & tb) / max(1, len(ta | tb))
    seq = SequenceMatcher(None, na, nb).ratio()
    return 0.55 * jaccard + 0.45 * seq


def _stem_token(tok: str) -> str:
    if len(tok) > 4 and tok.endswith("s") and not tok.endswith("ss"):
        return tok[:-1]
    return tok


def is_near_duplicate(new_text: str, existing_text: str, *, threshold: float = 0.78) -> bool:
    """True when two non-conflicting memories express the same fact."""
    na = normalize_content(new_text)
    nb = normalize_content(existing_text)
    if na == nb:
        return True
    ta = {_stem_token(t) for t in _content_tokens(na)}
    tb = {_stem_token(t) for t in _content_tokens(nb)}
    if ta and tb:
        # Stemmed Jaccard captures pluralization ("theme" vs "themes") and trivial wrappers
        stemmed_jaccard = len(ta & tb) / max(1, len(ta | tb))
        if stemmed_jaccard >= threshold:
            return True
    return text_similarity(new_text, existing_text) >= threshold


def _extract_kv_value(text: str) -> str | None:
    m = _KV_LINE_RE.match(text.strip())
    if m:
        return normalize_content(m.group(2))
    return None


def detect_contradiction(
    new_text: str,
    new_fact_key: str | None,
    existing_text: str,
    existing_fact_key: str | None,
) -> bool:
    """Detect conflicting claims rather than silently overwriting old memories."""
    na = normalize_content(new_text)
    nb = normalize_content(existing_text)
    if not na or not nb or na == nb:
        return False

    ta = _content_tokens(na)
    tb = _content_tokens(nb)

    # 1. Explicit antonym pair across texts sharing a key or non-trivial token overlap
    same_key = bool(new_fact_key and existing_fact_key and new_fact_key == existing_fact_key)
    shared = ta & tb
    for left, right in _ANTONYM_GROUPS:
        l_in_a = left in na.split() or left in na
        r_in_a = right in na.split() or right in na
        l_in_b = left in nb.split() or left in nb
        r_in_b = right in nb.split() or right in nb
        if ((l_in_a and r_in_b) or (r_in_a and l_in_b)) and (same_key or len(shared) >= 1):
            return True

    # 2. Polarity flip (`prefer X` vs `never use X` / `do not use X`)
    neg_a = bool(_NEGATION_RE.search(new_text))
    neg_b = bool(_NEGATION_RE.search(existing_text))
    if neg_a != neg_b and len(shared) >= 2:
        return True

    # 3. Same explicit key=value or canonical slot key with diverging object values
    kv_a = _extract_kv_value(new_text)
    kv_b = _extract_kv_value(existing_text)
    if same_key and kv_a and kv_b and kv_a != kv_b:
        return True

    if same_key:
        # Different non-overlapping tokens under the same canonical slot key
        diff_a = ta - tb
        diff_b = tb - ta
        if diff_a and diff_b and not is_near_duplicate(new_text, existing_text, threshold=0.82):
            return True

    return False


def extract_candidates_from_text(
    user_text: str,
    assistant_text: str = "",
    *,
    project_scope: str | None = None,
) -> list[MemoryCandidate]:
    """Deterministic extractor for preferences, decisions, profile, and tasks."""
    del assistant_text  # Avoid noisy assistant boilerplate echoing into memory
    text = (user_text or "").strip()
    if not text:
        return []

    candidates: list[MemoryCandidate] = []
    seen_norm: set[str] = set()

    def push(raw: str, category: str, *, importance: float, confidence: float, source: str) -> None:
        cleaned = _WHITESPACE_RE.sub(" ", raw).strip(" .;-")
        if len(cleaned) < 5 or len(cleaned) > 320:
            return
        # Skip plain questions unless explicit remember directive
        if cleaned.endswith("?") and source != "explicit_remember":
            return
        norm = normalize_content(cleaned)
        if not norm or norm in seen_norm:
            return
        seen_norm.add(norm)
        cat = normalize_category(category)
        candidates.append(
            MemoryCandidate(
                content=cleaned,
                category=cat,
                project_scope=project_scope,
                confidence=confidence,
                importance=importance,
                fact_key=extract_fact_key(cleaned, cat),
                source=source,
            )
        )

    exp = _EXPLICIT_REMEMBER_RE.match(text)
    if exp:
        body = exp.group(1).strip()
        cat = classify_category(body, default="preference")
        push(body, cat, importance=0.85, confidence=0.95, source="explicit_remember")
        return candidates

    # Split multi-sentence turns safely without breaking decimals/paths unnecessarily
    sentences = re.split(r"(?<=[.!;\n])\s+", text)
    for sent in sentences:
        s = sent.strip()
        if not s or s.endswith("?"):
            continue
        if _PREF_STATEMENT_RE.search(s):
            push(s, "preference", importance=0.75, confidence=0.85, source="auto_extract")
        elif _DECISION_RE.search(s):
            push(s, "decision", importance=0.8, confidence=0.85, source="auto_extract")
        elif _PROFILE_RE.search(s):
            push(s, "profile", importance=0.8, confidence=0.85, source="auto_extract")
        elif _TASK_RE.search(s):
            push(s, "task", importance=0.7, confidence=0.8, source="auto_extract")

    return candidates[:4]


def candidate_to_dict(c: MemoryCandidate) -> dict[str, Any]:
    return {
        "content": c.content,
        "category": c.category,
        "project_scope": c.project_scope,
        "confidence": c.confidence,
        "importance": c.importance,
        "fact_key": c.fact_key,
        "expires_at": c.expires_at,
        "source": c.source,
    }
