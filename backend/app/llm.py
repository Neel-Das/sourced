"""Query reformulation and citation-grounded summaries.

Both calls ask a model for JSON matching a fixed schema; which model answers
is a deployment choice, handled in `providers`. See that module for the
backends and how to select one.

Everything degrades gracefully when no model is reachable: reformulation falls
back to a keyword heuristic, and summarization raises `SummaryUnavailable`,
which the API maps to a clear client-facing error rather than a crash.

**Validation here is load-bearing, not defensive tidying.** A summary that
cites a paper which does not support it is precisely the failure this product
exists to prevent, and smaller models invent citations more readily than large
ones. So the model's output is treated as a proposal: claims without a valid
citation index are dropped, indexes are range-checked against the papers
actually supplied, and a summary left with no surviving claims is reported as
insufficient evidence rather than shipped thin.
"""

from __future__ import annotations

import logging
import re

from .config import settings
from .providers import LLMUnavailable, complete_json
from .schemas import Paper, SummaryClaim

log = logging.getLogger("sourced.llm")

# Cap on claims returned, so a model that loops can't produce an endless list.
_MAX_CLAIMS = 12
_MAX_CAVEATS = 8


class SummaryUnavailable(Exception):
    pass


# ---------------------------------------------------------------------------
# Query reformulation
# ---------------------------------------------------------------------------

_REFORMULATE_SCHEMA = {
    "type": "object",
    "properties": {
        "queries": {
            "type": "array",
            "items": {"type": "string"},
            "description": "2-3 optimized academic search queries",
        },
        "broadened_query": {
            "type": "string",
            "description": "A single broader fallback query for the no-results state",
        },
    },
    "required": ["queries", "broadened_query"],
    "additionalProperties": False,
}

_REFORMULATE_SYSTEM = (
    "You convert plain-language health/exercise/nutrition questions into "
    "search queries for academic APIs (PubMed, OpenAlex). Use precise "
    "biomedical terminology (e.g. 'building muscle' -> 'resistance training "
    "hypertrophy skeletal muscle'). Return 2-3 focused queries plus one "
    "broader fallback query. Queries are plain keyword strings — no boolean "
    "operators, no field tags."
)


# Minimal domain glossary for the no-key fallback path.
# Longest keys are applied first so "kidney function" wins over "kidney" —
# otherwise the shorter rule fires inside the longer phrase and produces
# nonsense like "renal function function".
_FALLBACK_SYNONYMS = {
    "muscle growth": "skeletal muscle hypertrophy",
    "building muscle": "resistance training hypertrophy",
    "build muscle": "resistance training hypertrophy",
    "weight loss": "body mass reduction adiposity",
    "fat loss": "fat mass reduction body composition",
    "kidney function": "renal function",
    "kidney damage": "nephrotoxicity renal injury",
    "heart health": "cardiovascular outcomes",
    "kidneys": "renal function",
    "kidney": "renal",
    "sleep quality": "sleep quality polysomnography",
    "gut health": "gut microbiome",
}


def _heuristic_reformulate(question: str) -> tuple[list[str], str]:
    q = question.lower()
    q = re.sub(r"[?!.]", "", q)
    q = re.sub(r"\b(what|is|the|does|do|for|of|a|an|how|much|many|best|should"
               r"|i|my|to|are|can|will)\b", " ", q)
    q = re.sub(r"\s+", " ", q).strip()
    expanded = q
    for k in sorted(_FALLBACK_SYNONYMS, key=len, reverse=True):
        expanded = re.sub(rf"\b{re.escape(k)}\b", _FALLBACK_SYNONYMS[k], expanded)
    queries = [q] if q == expanded else [q, expanded]
    broadened = " ".join(expanded.split()[:3]) or expanded
    return queries or [question], broadened


async def reformulate_query(question: str) -> tuple[list[str], str]:
    """Returns (search_queries, broadened_fallback_query)."""
    if settings.mock_mode:
        return _heuristic_reformulate(question)

    try:
        data = await complete_json(
            system=_REFORMULATE_SYSTEM,
            user=question,
            schema=_REFORMULATE_SCHEMA,
            max_tokens=1024,
        )
        queries = [q.strip() for q in data.get("queries", []) if str(q).strip()][:3]
        broadened = str(data.get("broadened_query", "")).strip()
        if not queries:
            raise LLMUnavailable("no usable queries returned")
        return queries, broadened or _heuristic_reformulate(question)[1]
    except (LLMUnavailable, KeyError, TypeError, AttributeError) as e:
        # Search still works without a model; a worse query beats no results.
        log.warning("reformulation fell back to heuristic: %s", e)
        return _heuristic_reformulate(question)


# ---------------------------------------------------------------------------
# Citation-grounded summary
# ---------------------------------------------------------------------------

_SUMMARY_SCHEMA = {
    "type": "object",
    "properties": {
        "sufficient_evidence": {
            "type": "boolean",
            "description": "False if the provided papers cannot support a "
                           "meaningful evidence summary for the question",
        },
        "claims": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "text": {"type": "string"},
                    "citation_indexes": {
                        "type": "array", "items": {"type": "integer"},
                        "description": "1-based indexes of the papers supporting this claim",
                    },
                },
                "required": ["text", "citation_indexes"],
                "additionalProperties": False,
            },
        },
        "conflicts_noted": {
            "type": "boolean",
            "description": "True if findings conflict across the papers",
        },
        "caveats": {"type": "array", "items": {"type": "string"}},
    },
    "required": ["sufficient_evidence", "claims", "conflicts_noted", "caveats"],
    "additionalProperties": False,
}

_SUMMARY_SYSTEM = (
    "You synthesize peer-reviewed research abstracts into an evidence summary "
    "for a health/fitness question. Hard rules:\n"
    "1. EVERY claim must cite at least one of the provided papers by its "
    "1-based index. Never state a finding without a citation.\n"
    "2. Attribute findings to specific studies — never claim 'consensus'.\n"
    "3. If findings conflict across papers, state the conflict explicitly as "
    "its own claim citing both sides; never average into false agreement.\n"
    "4. Only use what is in the provided abstracts. No outside knowledge, no "
    "extrapolation beyond what the studies measured.\n"
    "5. Note limitations (small samples, animal models, short duration) in "
    "caveats.\n"
    "6. If the papers genuinely can't answer the question, set "
    "sufficient_evidence to false and return no claims."
)


def _paper_context(papers: list[Paper]) -> str:
    parts = []
    for i, p in enumerate(papers, start=1):
        authors = p.authors[0] + " et al." if p.authors else "Unknown authors"
        parts.append(
            f"[{i}] {p.title}\n"
            f"    {authors} ({p.year or 'n.d.'}), {p.journal or 'unknown venue'}. "
            f"Design: {p.study_type.value}."
            + (" PREPRINT — not peer-reviewed." if p.is_preprint else "")
            + f"\n    Abstract: {p.abstract or '(no abstract available)'}"
            + (f"\n    TLDR: {p.tldr}" if p.tldr else "")
        )
    return "\n\n".join(parts)


async def summarize(question: str, papers: list[Paper]
                    ) -> tuple[bool, list[SummaryClaim], bool, list[str]]:
    """Returns (sufficient_evidence, claims, conflicts_noted, caveats)."""
    if settings.mock_mode:
        return _mock_summary(papers)

    user_content = f"Question: {question}\n\nPapers:\n\n{_paper_context(papers)}"
    try:
        data = await complete_json(
            system=_SUMMARY_SYSTEM,
            user=user_content,
            schema=_SUMMARY_SCHEMA,
            max_tokens=4096,
        )
    except LLMUnavailable as e:
        raise SummaryUnavailable(str(e)) from e

    return _validate_summary(data, len(papers))


def _validate_summary(data: dict, paper_count: int
                      ) -> tuple[bool, list[SummaryClaim], bool, list[str]]:
    """Turn a model's proposed summary into one we're willing to show.

    Kept separate from the request so it can be tested directly, and because
    this is where the product's central promise is actually enforced: a claim
    survives only if it points at a paper we really passed in.
    """
    claims: list[SummaryClaim] = []
    seen: set[str] = set()

    for c in data.get("claims") or []:
        if not isinstance(c, dict):
            continue
        text = str(c.get("text", "")).strip()
        if not text or text.lower() in seen:
            continue

        raw = c.get("citation_indexes") or []
        if not isinstance(raw, list):
            continue
        # Range-check against the papers actually supplied. A model that
        # invents "[9]" for an eight-paper set is hallucinating a source, and
        # an uncited claim is an unattributed assertion — both are dropped
        # outright rather than shown with a missing or wrong reference.
        idxs = sorted({
            int(i) for i in raw
            if isinstance(i, (int, float)) and not isinstance(i, bool)
            and 1 <= int(i) <= paper_count
        })
        if not idxs:
            log.warning("dropped uncited or out-of-range claim: %.80s", text)
            continue

        seen.add(text.lower())
        claims.append(SummaryClaim(text=text, citation_indexes=idxs))
        if len(claims) >= _MAX_CLAIMS:
            break

    caveats = [
        str(c).strip() for c in (data.get("caveats") or [])
        if str(c).strip()
    ][:_MAX_CAVEATS]

    # `sufficient_evidence` is the model's own judgement, so it is necessary
    # but not sufficient: if nothing survived validation there is nothing to
    # show, whatever the model claimed.
    sufficient = bool(data.get("sufficient_evidence")) and bool(claims)
    return sufficient, claims, bool(data.get("conflicts_noted")), caveats


def _mock_summary(papers: list[Paper]) -> tuple[bool, list[SummaryClaim], bool, list[str]]:
    """Deterministic offline summary used in mock mode / tests: one claim per
    paper derived from its TLDR or first abstract sentence."""
    claims = []
    for i, p in enumerate(papers, start=1):
        seed = p.tldr or (p.abstract or "").split(". ")[0]
        if seed:
            claims.append(SummaryClaim(text=f"{seed.rstrip('.')}.", citation_indexes=[i]))
    return bool(claims), claims, False, ["Mock-mode summary: generated without an LLM."]
