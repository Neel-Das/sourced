"""Claude integration: query reformulation and citation-grounded summaries.

Uses the Anthropic Python SDK with structured outputs (`output_config.format`
with a JSON schema) so responses are guaranteed parseable — no prefills, no
regex extraction. Model is configurable via SOURCED_ANTHROPIC_MODEL.

Both functions degrade gracefully when no ANTHROPIC_API_KEY is configured:
reformulation falls back to a keyword heuristic, and summarization raises
`SummaryUnavailable` which the API maps to a clear client-facing error.
"""

from __future__ import annotations

import json
import re

import anthropic

from .config import settings
from .schemas import Paper, SummaryClaim

_client: anthropic.AsyncAnthropic | None = None


def _get_client() -> anthropic.AsyncAnthropic | None:
    global _client
    if not settings.anthropic_api_key:
        return None
    if _client is None:
        _client = anthropic.AsyncAnthropic(api_key=settings.anthropic_api_key)
    return _client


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
    client = _get_client()
    if client is None or settings.mock_mode:
        return _heuristic_reformulate(question)

    response = await client.messages.create(
        model=settings.anthropic_model,
        # Thinking is on by default on current models and shares this budget
        # with the response, so leave headroom — a tight cap truncates the JSON.
        max_tokens=4096,
        output_config={
            # Rewriting a question into keywords is a shallow task.
            "effort": "low",
            "format": {"type": "json_schema", "schema": _REFORMULATE_SCHEMA},
        },
        system=_REFORMULATE_SYSTEM,
        messages=[{"role": "user", "content": question}],
    )
    text = next(b.text for b in response.content if b.type == "text")
    data = json.loads(text)
    queries = [q for q in data["queries"] if q.strip()][:3]
    return (queries or _heuristic_reformulate(question)[0],
            data["broadened_query"])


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
    client = _get_client()
    if settings.mock_mode:
        return _mock_summary(papers)
    if client is None:
        raise SummaryUnavailable(
            "AI summaries are not configured on this server (ANTHROPIC_API_KEY missing)."
        )

    user_content = (
        f"Question: {question}\n\nPapers:\n\n{_paper_context(papers)}"
    )
    response = await client.messages.create(
        model=settings.anthropic_model,
        # Synthesis reasons over many abstracts; thinking shares this budget.
        max_tokens=16000,
        thinking={"type": "adaptive"},
        output_config={
            # Citation grounding is the whole product — don't skimp here.
            "effort": "high",
            "format": {"type": "json_schema", "schema": _SUMMARY_SCHEMA},
        },
        system=_SUMMARY_SYSTEM,
        messages=[{"role": "user", "content": user_content}],
    )
    if response.stop_reason == "refusal":
        raise SummaryUnavailable("The summary request was declined.")
    text = next(b.text for b in response.content if b.type == "text")
    data = json.loads(text)

    n = len(papers)
    claims = []
    for c in data["claims"]:
        idxs = [i for i in c["citation_indexes"] if 1 <= i <= n]
        if not idxs:
            continue  # drop uncited claims — grounding is non-negotiable
        claims.append(SummaryClaim(text=c["text"], citation_indexes=idxs))

    return data["sufficient_evidence"] and bool(claims), claims, \
        data["conflicts_noted"], data["caveats"]


def _mock_summary(papers: list[Paper]) -> tuple[bool, list[SummaryClaim], bool, list[str]]:
    """Deterministic offline summary used in mock mode / tests: one claim per
    paper derived from its TLDR or first abstract sentence."""
    claims = []
    for i, p in enumerate(papers, start=1):
        seed = p.tldr or (p.abstract or "").split(". ")[0]
        if seed:
            claims.append(SummaryClaim(text=f"{seed.rstrip('.')}.", citation_indexes=[i]))
    return bool(claims), claims, False, ["Mock-mode summary: generated without an LLM."]
