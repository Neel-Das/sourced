"""Search pipeline: reformulate → retrieve → dedupe → enrich → rank.

Also builds the mandatory no-results state with labeled signposts (WHO/NIH/
CDC guideline searches, broader systematic-review search, broadened query) —
never a silent fallback to lower-quality sources.
"""

from __future__ import annotations

import asyncio
import json
import logging
import os
import urllib.parse

import httpx

from .cache import TTLCache, normalize_query
from .config import settings
from .llm import reformulate_query
from .ranking import RankablePaper, rank
from .schemas import Paper, SearchResponse, Suggestion
from .sources import openalex, pubmed, semantic_scholar, unpaywall

log = logging.getLogger("sourced.pipeline")

search_cache = TTLCache(ttl_seconds=settings.cache_ttl_seconds)
# Papers from the latest searches, kept so /summarize can resolve paper_ids
# without refetching. Same TTL as searches.
paper_cache = TTLCache(ttl_seconds=settings.cache_ttl_seconds)


def _dedupe(papers: list[Paper]) -> list[Paper]:
    """Merge duplicates across sources, preferring the record with more
    metadata. Keyed by DOI, then PMID, then normalized title."""
    merged: dict[str, Paper] = {}
    order: list[str] = []

    def key_for(p: Paper) -> str:
        if p.doi:
            return f"doi:{p.doi}"
        if p.pmid:
            return f"pmid:{p.pmid}"
        return "title:" + normalize_query(p.title)[:120]

    for p in papers:
        k = key_for(p)
        if k not in merged:
            merged[k] = p
            order.append(k)
        else:
            merged[k] = _merge(merged[k], p)
    return [merged[k] for k in order]


def _merge(a: Paper, b: Paper) -> Paper:
    """Field-wise merge of two records for the same paper. PubMed metadata
    (abstract, publication types) wins; OpenAlex/S2 fill citations/OA/TLDR."""
    primary, secondary = (a, b) if a.pmid else (b, a)
    data = primary.model_dump()
    for field_name, value in secondary.model_dump().items():
        if data.get(field_name) in (None, [], {}, "", False) and value not in (None, [], {}, ""):
            data[field_name] = value
    # Keep the better (non-unknown) study type classification.
    if data["study_type"] == "unknown" and secondary.study_type.value != "unknown":
        data["study_type"] = secondary.study_type
    # Retraction flags are sticky across merges.
    flags = {**secondary.score_components, **primary.score_components}
    data["score_components"] = flags
    return Paper(**data)


async def _retrieve(client: httpx.AsyncClient, queries: list[str]) -> list[Paper]:
    """Hit PubMed + OpenAlex in parallel for every reformulated query."""
    per_source = max(5, settings.candidate_pool_size // (2 * max(1, len(queries))))
    tasks = []
    for q in queries:
        tasks.append(pubmed.search(client, q, retmax=per_source))
        tasks.append(openalex.search(client, q, per_page=per_source))
    results = await asyncio.gather(*tasks, return_exceptions=True)

    papers: list[Paper] = []
    failures = 0
    for res in results:
        if isinstance(res, BaseException):
            failures += 1
            log.warning("source failed: %s", res)
            continue
        papers.extend(res)
    if failures == len(results):
        raise UpstreamUnavailable("All retrieval sources failed")
    return papers


class UpstreamUnavailable(Exception):
    pass


async def _enrich(client: httpx.AsyncClient, papers: list[Paper]) -> None:
    """Enrich PubMed-only records with OpenAlex citation counts + retraction
    flags, and fill OA status from Unpaywall where still unknown."""
    need = [p for p in papers if p.citation_count is None and p.doi]
    dois = [p.doi for p in need][:50]
    if dois:
        try:
            info = await openalex.enrich_by_dois(client, dois)
        except httpx.HTTPError as e:
            log.warning("openalex enrichment failed: %s", e)
            info = {}
        for p in need:
            meta = info.get(p.doi or "")
            if not meta:
                continue
            p.citation_count = meta["citation_count"]
            if meta["is_retracted"]:
                p.score_components = {**p.score_components, "oa_retracted": 1.0}
            if meta["open_access"] and not p.open_access:
                p.open_access = True
                p.open_access_url = p.open_access_url or meta["open_access_url"]

    # Unpaywall for the top few still-unknown OA statuses (cheap, per-DOI).
    unknown_oa = [p for p in papers if not p.open_access and p.doi][:8]
    oa_results = await asyncio.gather(
        *(unpaywall.check_oa(client, p.doi) for p in unknown_oa),  # type: ignore[arg-type]
        return_exceptions=True,
    )
    for p, res in zip(unknown_oa, oa_results):
        if isinstance(res, dict) and res.get("is_oa"):
            p.open_access = True
            p.open_access_url = p.open_access_url or res.get("oa_url")


def _is_flagged_retracted(p: Paper) -> bool:
    return bool(p.score_components.get("pubmed_retracted")
                or p.score_components.get("oa_retracted"))


def _to_rankable(p: Paper, idx: int, pool: int) -> RankablePaper:
    return RankablePaper(
        id=p.id,
        title=p.title,
        year=p.year,
        study_type=p.study_type,
        citation_count=p.citation_count,
        is_preprint=p.is_preprint,
        is_retracted=_is_flagged_retracted(p),
        retrieval_rank=idx,
        retrieval_pool=pool,
    )


def _no_results_response(question: str, queries: list[str], broadened: str,
                         retracted_count: int) -> SearchResponse:
    topic = urllib.parse.quote_plus(broadened or question)
    return SearchResponse(
        status="no_results",
        query=question,
        reformulated_queries=queries,
        excluded_retracted_count=retracted_count,
        message=("No strong peer-reviewed research found on this specific "
                 "question. The sources below are NOT peer-reviewed search "
                 "results — they are alternative starting points."),
        suggestions=[
            Suggestion(label="Search WHO guidance",
                       url=f"https://www.who.int/home/search?indexCatalogue=genericsearchindex1&searchQuery={topic}"),
            Suggestion(label="Search NIH / MedlinePlus",
                       url=f"https://medlineplus.gov/search/?query={topic}"),
            Suggestion(label="Search CDC",
                       url=f"https://search.cdc.gov/search/?query={topic}"),
            Suggestion(label="Broader systematic reviews (PubMed)",
                       url=("https://pubmed.ncbi.nlm.nih.gov/?term="
                            f"{topic}&filter=pubt.systematicreview")),
        ],
        broadened_query=broadened,
    )


async def run_search(question: str) -> SearchResponse:
    cache_key = normalize_query(question)
    cached = search_cache.get(cache_key)
    if cached is not None:
        return cached

    if settings.mock_mode:
        response = _mock_search(question)
        search_cache.set(cache_key, response)
        return response

    queries, broadened = await reformulate_query(question)

    async with httpx.AsyncClient(timeout=20.0) as client:
        papers = await _retrieve(client, queries)
        papers = _dedupe(papers)

        # Fallback source: only when the primary pool is thin (spec: S2 is
        # secondary). Results are labeled the same way and ranked identically.
        if len(papers) < settings.min_results_threshold * 2:
            try:
                extra = await semantic_scholar.search(client, queries[0])
                papers = _dedupe(papers + extra)
            except httpx.HTTPError as e:
                log.warning("semantic scholar fallback failed: %s", e)

        papers = papers[:settings.candidate_pool_size]
        await _enrich(client, papers)

    pool = len(papers)
    rankables = [_to_rankable(p, i, pool) for i, p in enumerate(papers)]
    top, retracted = rank(rankables, top_n=settings.results_top_n)

    if len(top) < settings.min_results_threshold:
        response = _no_results_response(question, queries, broadened, len(retracted))
    else:
        by_id = {p.id: p for p in papers}
        result_papers = []
        for scored in top:
            p = by_id[scored.paper.id]
            p.score = scored.score
            p.score_components = scored.components
            p.ranking_explanations = scored.explanations
            p.relevance_blurb = p.tldr or _first_sentence(p.abstract)
            result_papers.append(p)
            paper_cache.set(p.id, p)
        response = SearchResponse(
            status="ok",
            query=question,
            reformulated_queries=queries,
            papers=result_papers,
            excluded_retracted_count=len(retracted),
        )

    search_cache.set(cache_key, response)
    return response


def _first_sentence(text: str | None) -> str | None:
    if not text:
        return None
    sentence = text.split(". ")[0].strip()
    return (sentence[:220] + "…") if len(sentence) > 220 else sentence + "."


def get_cached_papers(paper_ids: list[str]) -> list[Paper]:
    found = []
    for pid in paper_ids:
        p = paper_cache.get(pid)
        if p is not None:
            found.append(p)
    return found


# ---------------------------------------------------------------------------
# Mock mode — serve recorded fixtures for offline dev / end-to-end tests
# ---------------------------------------------------------------------------

def _mock_search(question: str) -> SearchResponse:
    """Match the question against fixture files by keyword; run the REAL
    dedupe/enrich-less rank path over the fixture papers so mock mode
    exercises the same ranking code as production."""
    fixture = _load_fixture_for(question)
    queries, broadened = [normalize_query(question)], normalize_query(question)
    if fixture is None:
        return _no_results_response(question, queries, broadened, 0)

    papers = [Paper(**p) for p in fixture["papers"]]
    pool = len(papers)
    rankables = [_to_rankable(p, i, pool) for i, p in enumerate(papers)]
    top, retracted = rank(rankables, top_n=settings.results_top_n)

    if len(top) < settings.min_results_threshold:
        return _no_results_response(question, queries, broadened, len(retracted))

    by_id = {p.id: p for p in papers}
    result_papers = []
    for scored in top:
        p = by_id[scored.paper.id]
        p.score = scored.score
        p.score_components = scored.components
        p.ranking_explanations = scored.explanations
        p.relevance_blurb = p.tldr or _first_sentence(p.abstract)
        result_papers.append(p)
        paper_cache.set(p.id, p)
    return SearchResponse(
        status="ok", query=question, reformulated_queries=queries,
        papers=result_papers, excluded_retracted_count=len(retracted),
    )


def _load_fixture_for(question: str) -> dict | None:
    q = normalize_query(question)
    try:
        names = sorted(os.listdir(settings.fixtures_dir))
    except FileNotFoundError:
        return None
    for name in names:
        if not name.endswith(".json"):
            continue
        path = os.path.join(settings.fixtures_dir, name)
        with open(path) as f:
            fixture = json.load(f)
        if any(kw in q for kw in fixture.get("match_keywords", [])):
            return fixture
    return None
