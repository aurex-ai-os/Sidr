"""Zero-dependency hybrid scoring: TF-IDF cosine, token overlap, recency decay, and scope boost."""

from __future__ import annotations

import math
import re
from collections import Counter
from dataclasses import dataclass, field

_TOKEN_RE = re.compile(r"[a-z0-9_.-]+")

_STOPWORDS: frozenset[str] = frozenset(
    {
        "a",
        "an",
        "and",
        "are",
        "as",
        "at",
        "be",
        "by",
        "for",
        "from",
        "has",
        "he",
        "in",
        "is",
        "it",
        "its",
        "of",
        "on",
        "or",
        "that",
        "the",
        "to",
        "was",
        "were",
        "will",
        "with",
        "my",
        "your",
        "what",
        "how",
        "which",
        "do",
        "does",
    }
)


@dataclass(slots=True)
class RankingWeights:
    """Weights controlling composite hybrid memory relevance score."""

    lexical: float = 0.45
    semantic_tfidf: float = 0.25
    recency: float = 0.12
    importance: float = 0.10
    confidence: float = 0.08
    half_life_days: float = 30.0


@dataclass(slots=True)
class RankedCandidate:
    """Intermediate container passed through TF-IDF & composite ranking."""

    memory_id: str
    content: str
    category: str
    project_scope: str | None
    confidence: float
    importance: float
    updated_at: float
    fts_rank: float | None = None
    score: float = 0.0
    breakdown: dict[str, float] = field(default_factory=dict)


def tokenize(text: str) -> list[str]:
    """Tokenize into lowercased normalized lexical terms."""
    out: list[str] = []
    for raw in _TOKEN_RE.findall((text or "").lower()):
        tok = raw.strip("._-")
        if not tok or tok in _STOPWORDS:
            continue
        if len(tok) > 4 and tok.endswith("s") and not tok.endswith("ss"):
            tok = tok[:-1]
        out.append(tok)
    return out


def recency_decay(
    updated_at: float, *, now: float, half_life_days: float = 30.0, floor: float = 0.15
) -> float:
    """Exponential half-life decay in [`floor`, 1.0]."""
    age_s = max(0.0, now - float(updated_at))
    age_days = age_s / 86400.0
    decay = math.pow(0.5, age_days / max(0.5, half_life_days))
    return float(max(floor, min(1.0, decay)))


def token_overlap_score(query_tokens: list[str], doc_tokens: list[str]) -> float:
    """Symmetric containment + Jaccard blend for short queries."""
    if not query_tokens or not doc_tokens:
        return 0.0
    qset = set(query_tokens)
    dset = set(doc_tokens)
    inter = len(qset & dset)
    if inter == 0:
        return 0.0
    query_recall = inter / len(qset)
    jaccard = inter / len(qset | dset)
    return 0.70 * query_recall + 0.30 * jaccard


def compute_tfidf_similarities(query: str, documents: list[str]) -> list[float]:
    """Compute lightweight in-memory TF-IDF cosine similarity for candidate docs."""
    if not query.strip() or not documents:
        return [0.0] * len(documents)

    q_toks = tokenize(query)
    if not q_toks:
        return [0.0] * len(documents)

    doc_toks_list = [tokenize(d) for d in documents]
    n_docs = len(doc_toks_list)
    df: Counter[str] = Counter()
    for toks in doc_toks_list:
        df.update(set(toks))

    def idf(term: str) -> float:
        return math.log((n_docs + 1.0) / (df.get(term, 0) + 1.0)) + 1.0

    q_tf = Counter(q_toks)
    q_vec = {t: (1.0 + math.log(cnt)) * idf(t) for t, cnt in q_tf.items()}
    q_norm = math.sqrt(sum(v * v for v in q_vec.values())) or 1.0

    sims: list[float] = []
    for toks in doc_toks_list:
        if not toks:
            sims.append(0.0)
            continue
        d_tf = Counter(toks)
        d_vec = {t: (1.0 + math.log(cnt)) * idf(t) for t, cnt in d_tf.items()}
        d_norm = math.sqrt(sum(v * v for v in d_vec.values())) or 1.0
        dot = sum(val * d_vec.get(term, 0.0) for term, val in q_vec.items())
        sims.append(max(0.0, min(1.0, dot / (q_norm * d_norm))))
    return sims


def normalize_bm25_rank(raw_bm25: float | None) -> float:
    """Map SQLite FTS5 `bm25()` (more negative = better match) into [0.0, 1.0]."""
    if raw_bm25 is None:
        return 0.0
    # SQLite FTS5 bm25() returns negative scores for matches (closer to -inf is stronger)
    mag = max(0.0, -float(raw_bm25))
    return mag / (1.0 + mag)


def score_candidates(
    query: str,
    candidates: list[RankedCandidate],
    *,
    now: float,
    active_project: str | None = None,
    weights: RankingWeights | None = None,
) -> list[RankedCandidate]:
    """Rank candidates using lexical/BM25, TF-IDF, recency, importance, confidence, and scope."""
    w = weights or RankingWeights()
    q_tokens = tokenize(query)
    tfidf_scores = compute_tfidf_similarities(query, [c.content for c in candidates])

    active_norm = (active_project or "").strip().lower()
    has_query = bool(q_tokens)

    for cand, tfidf_sim in zip(candidates, tfidf_scores, strict=True):
        d_tokens = tokenize(cand.content)
        overlap = token_overlap_score(q_tokens, d_tokens)
        bm25_norm = normalize_bm25_rank(cand.fts_rank)
        lexical = max(overlap, bm25_norm) if has_query else 0.0

        # Boost exact phrase matches slightly within lexical component
        if has_query and query.strip().lower() in cand.content.lower():
            lexical = min(1.0, lexical + 0.15)

        rec = recency_decay(cand.updated_at, now=now, half_life_days=w.half_life_days)
        imp = max(0.0, min(1.0, float(cand.importance)))
        conf = max(0.0, min(1.0, float(cand.confidence)))

        base = (
            w.lexical * lexical
            + w.semantic_tfidf * tfidf_sim
            + w.recency * rec
            + w.importance * imp
            + w.confidence * conf
        )
        # Small category priors for foundational profile/decision context on open queries
        if not has_query and cand.category in ("profile", "decision", "project"):
            base += 0.06

        # Boost active project, keep global neutral, softly demote unrelated projects
        cand_scope = (cand.project_scope or "").strip().lower()
        scope_mult = 1.0
        if active_norm:
            if cand_scope == active_norm:
                scope_mult = 1.45
                base += 0.12
            elif cand_scope == "":
                scope_mult = 1.0
            else:
                scope_mult = 0.72

        cand.score = round(base * scope_mult, 6)
        cand.breakdown = {
            "lexical": round(lexical, 4),
            "bm25": round(bm25_norm, 4),
            "tfidf": round(tfidf_sim, 4),
            "recency": round(rec, 4),
            "importance": round(imp, 4),
            "confidence": round(conf, 4),
            "scope_mult": scope_mult,
        }

    candidates.sort(key=lambda c: (-c.score, -c.updated_at, c.memory_id))
    return candidates
