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
import re
import urllib.parse

import httpx

from .cache import TTLCache, normalize_query
from .config import settings
from .llm import broaden, fold, reformulate_query
from .ranking import RankablePaper, rank, retrieval_match_score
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
    # A paper both sources ranked highly should keep its best placement, not
    # whichever source happened to win the merge.
    # Re-encoded on a 0..100 scale, so pool is 101 to make rank/(pool-1) exact.
    best = max(_match_of(a), _match_of(b))
    flags["_rank"], flags["_pool"] = (1.0 - best) * 100.0, 101.0
    data["score_components"] = flags
    return Paper(**data)


async def _retrieve(client: httpx.AsyncClient, queries: list[str]) -> tuple[list[Paper], bool]:
    """Hit PubMed + OpenAlex in parallel for every reformulated query.

    Also returns whether every source answered.
    """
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
        # Stamp each paper with its rank *within its own source's* relevance
        # ordering. The combined list below interleaves sources and queries,
        # so a position in it says nothing about relevance — ranking papers by
        # that index buries whatever the second source returned.
        _tag_retrieval_rank(res)
        papers.extend(res)
    if failures and not papers:
        # Half the databases being down and the rest having nothing is not
        # the same as no research existing, which is what the app would say.
        raise UpstreamUnavailable(f"{failures} of {len(results)} lookups failed")
    return papers, failures == 0


def _tag_retrieval_rank(source_results: list[Paper]) -> None:
    pool = len(source_results)
    for i, p in enumerate(source_results):
        p.score_components = {**p.score_components, "_rank": float(i),
                              "_pool": float(pool)}


def _match_of(p: Paper) -> float:
    """Normalized retrieval match recorded at retrieval time (1.0 = top hit)."""
    sc = p.score_components
    if "_rank" not in sc or "_pool" not in sc:
        return 0.0
    return retrieval_match_score(int(sc["_rank"]), int(sc["_pool"]))


# Words that carry no topical signal, so they shouldn't count toward overlap.
_STOPWORDS = {
    "what", "is", "the", "does", "do", "for", "of", "a", "an", "how", "much",
    "many", "best", "should", "i", "my", "to", "are", "can", "will", "affect",
    "effect", "effects", "good", "bad", "any", "and", "or", "on", "in", "with",
    "have", "has", "it", "its", "be", "there", "when", "why", "which", "from",
    # Generic biomedical filler. These appear in the title of almost any
    # clinical paper, so counting them lets a paper look on-topic while missing
    # the actual subject: "kidney function" matches a kidney-genetics catalog
    # on two of three terms without the study having anything to do with the
    # substance being asked about.
    "function", "functions", "level", "levels", "health", "outcome", "outcomes",
    "risk", "risks", "benefit", "benefits", "impact", "role", "use", "uses",
    "associated", "association", "study", "studies", "review", "reviews",
    "people", "adults", "humans", "human", "patients", "treatment", "therapy",
}


def _content_terms(question: str) -> list[str]:
    words = re.findall(r"[a-z]+", fold(question))
    return [w for w in words if len(w) > 2 and w not in _STOPWORDS]


def _term_matches(term: str, haystack: str) -> bool:
    """Whole-word match, tolerating only ordinary inflection.

    Prefix matching is tempting and wrong in this domain: truncating
    "creatine" to a stem also matches *creatinine*, a different molecule and a
    routine kidney marker, so every nephrotoxicity paper ever written looks
    like a paper about creatine supplementation. Word boundaries keep those
    apart while "kidney" still matches "kidneys".
    """
    return re.search(rf"\b{re.escape(fold(term))}(?:s|es|ed|ing)?\b", haystack) is not None


def _topical_overlap(p: Paper, concepts: list[list[str]]) -> float:
    """Fraction of the question's concepts the paper actually discusses.

    Positional rank alone says a paper was returned, not that it is on-topic:
    a heavily-cited paper about one half of the question outranks a paper about
    all of it.

    Each concept is a group of surface forms for the same thing, and any one
    of them counts. Matching a single spelling is too brittle to gate on: a
    paper that says "dihydrotestosterone" is as much about DHT as one that
    says "DHT", and scoring it zero drops exactly the papers the question
    asked for.
    """
    if not concepts:
        return 1.0
    haystack = fold(f"{p.title} {p.abstract or ''}")
    hits = sum(1 for aliases in concepts
               if any(_term_matches(a, haystack) for a in aliases))
    return hits / len(concepts)


def _usable_concepts(concepts: list[list[str]], papers: list[Paper]) -> list[list[str]]:
    """Drop concepts that no retrieved paper mentions in any form.

    A concept matched by nothing in the pool carries no information about
    which papers are better — it only drags every score down by the same
    amount, and it is the signature of a term the literature does not use:
    a misspelling, or a coinage the user brought to the question. Gating on
    it rejects the entire pool and reports "no results" for a search whose
    retrieval worked fine.

    Dropping it is deliberately not the same as loosening the floor. The
    surviving concepts are still required in full, so this re-opens the
    specific case where the floor was measuring our own vocabulary rather
    than the papers.
    """
    if not concepts:
        return concepts
    haystacks = [fold(f"{p.title} {p.abstract or ''}") for p in papers]
    usable = [
        aliases for aliases in concepts
        if any(_term_matches(a, h) for h in haystacks for a in aliases)
    ]
    if not usable:
        # Nothing in the question matched anything retrieved. There is no
        # topical signal to gate on, so let the quality floor's other two
        # tests decide rather than rejecting everything on a blank reading.
        log.info("no query concept matched any retrieved paper; "
                 "topical gating disabled for this search")
    if len(usable) < len(concepts):
        dropped = [a[0] for a in concepts if a not in usable]
        log.info("ignoring concepts absent from the whole pool: %s", dropped)
    return usable


def _concepts_for(question: str, llm_concepts: list[list[str]]) -> list[list[str]]:
    """Concept groups to score against, preferring the reformulator's.

    The model's version is spelled the way the literature spells it and
    carries abbreviations alongside their expansions, which is the whole
    point — the question's raw words are only a fallback for when no model
    answered.
    """
    cleaned = [
        [a for a in aliases if a not in _STOPWORDS]
        for aliases in llm_concepts
    ]
    cleaned = [a for a in cleaned if a]
    return cleaned or [[t] for t in _content_terms(question)]


def _searched_for_something_else(concepts: list[list[str]], queries: list[str]) -> bool:
    """Whether the queries leave out everything the question was about.

    Given nonsense, the model can keep the nonsense words as concepts but
    search for a stand-in like "health". What comes back then has nothing to do
    with the question, however good the papers are.
    """
    searched = fold(" ".join(queries))
    return bool(concepts) and not any(
        _term_matches(a, searched) for aliases in concepts for a in aliases)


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
        except Exception as e:  # noqa: BLE001 - extras never cost the results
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

    # Backfill abstracts. A result with only a title contributes nothing to a
    # citation-grounded summary except an admission that it couldn't be read,
    # and OpenAlex has no abstract for a sizeable share of works.
    missing = [p for p in papers if not p.abstract and p.doi][:50]
    if missing:
        try:
            found = await semantic_scholar.fetch_abstracts_by_doi(
                client, [p.doi for p in missing]  # type: ignore[misc]
            )
        except Exception as e:  # noqa: BLE001
            log.warning("abstract backfill failed: %s", e)
            found = {}
        for p in missing:
            meta = found.get(p.doi or "")
            if not meta:
                continue
            p.abstract = p.abstract or meta.get("abstract")
            p.tldr = p.tldr or meta.get("tldr")

    # Still missing, but we know the PMID. PubMed holds abstracts that neither
    # OpenAlex nor Semantic Scholar returned, and asking it is the difference
    # between a paper that can be read and one the app can only apologise for
    # — an abstract-less record yields no verdict, no design and not even a
    # statement of purpose. Runs after Semantic Scholar because it only helps
    # the remainder, and is keyed on PMID where that pass is keyed on DOI.
    still_missing = [p for p in papers if not p.abstract and p.pmid][:20]
    if still_missing:
        try:
            fetched = await pubmed.fetch_by_pmids(
                client, [p.pmid for p in still_missing]  # type: ignore[misc]
            )
        except Exception as e:  # noqa: BLE001
            log.warning("pubmed abstract backfill failed: %s", e)
            fetched = []
        by_pmid = {f.pmid: f for f in fetched if f.pmid}
        for p in still_missing:
            src = by_pmid.get(p.pmid)
            if src and src.abstract:
                p.abstract = src.abstract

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
            p.open_access_pdf_url = p.open_access_pdf_url or res.get("pdf_url")


def _apply_quality_floor(scored: list, overlaps: dict[str, float]) -> list:
    """Drop results that made the list only because a slot needed filling.

    `rank()` returns the best N, which is not the same as the ones worth
    showing — without this the API hands back exactly `results_top_n` papers
    whether or not that many are any good.

    Gates on the *raw* topical overlap rather than the blended
    `retrieval_match` component: the blend folds in where each source ranked
    the paper, so a well-placed but off-topic result can clear a threshold
    meant to ask a much simpler question — is this paper about what was asked?
    """
    if not scored:
        return scored
    cutoff = scored[0].score * settings.relative_score_floor
    return [
        s for s in scored
        if s.score >= settings.min_result_score
        and s.score >= cutoff
        and overlaps.get(s.paper.id, 0.0) >= settings.min_topical_match
    ]


def _is_flagged_retracted(p: Paper) -> bool:
    return bool(p.score_components.get("pubmed_retracted")
                or p.score_components.get("oa_retracted"))


def _to_rankable(p: Paper, idx: int, pool: int,
                 concepts: list[list[str]] | None = None) -> RankablePaper:
    # Prefer the per-source rank stamped at retrieval; fall back to position in
    # the combined list only for papers that never went through _retrieve
    # (mock-mode fixtures, which are already stored in relevance order).
    sc = p.score_components
    rank_, pool_ = (int(sc["_rank"]), int(sc["_pool"])) \
        if "_rank" in sc and "_pool" in sc else (idx, pool)

    if concepts:
        # Blend where the source ranked it with whether it is actually about
        # the question, then re-encode on a 0..100 scale (pool 101 keeps
        # rank/(pool-1) exact) so ranking.py's pure scorer stays unchanged.
        blended = 0.4 * retrieval_match_score(rank_, pool_) \
            + 0.6 * _topical_overlap(p, concepts)
        rank_, pool_ = int(round((1.0 - blended) * 100)), 101
    return RankablePaper(
        id=p.id,
        title=p.title,
        year=p.year,
        study_type=p.study_type,
        citation_count=p.citation_count,
        is_preprint=p.is_preprint,
        is_retracted=_is_flagged_retracted(p),
        retrieval_rank=rank_,
        retrieval_pool=pool_,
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
                 "question. The sources below are not peer-reviewed search "
                 "results, but they are good places to start."),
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
        broadened_query=broadened or None,
    )


async def run_search(question: str) -> SearchResponse:
    cache_key = normalize_query(question)
    cached = search_cache.get(cache_key)
    if cached is not None:
        # The key ignores case and spacing; the reader's own wording comes back.
        return cached.model_copy(update={"query": question})

    if settings.mock_mode:
        response = _mock_search(question)
        search_cache.set(cache_key, response)
        return response

    queries, broadened, llm_concepts = await reformulate_query(question)

    async with httpx.AsyncClient(timeout=20.0) as client:
        papers, complete = await _retrieve(client, queries)
        papers = _dedupe(papers)

        # Fallback source: only when the primary pool is thin (spec: S2 is
        # secondary). Results are labeled the same way and ranked identically.
        if len(papers) < settings.min_results_threshold * 2:
            try:
                extra = await semantic_scholar.search(client, queries[0])
                papers = _dedupe(papers + extra)
            except Exception as e:  # noqa: BLE001
                log.warning("semantic scholar fallback failed: %s", e)

        papers = papers[:settings.candidate_pool_size]
        await _enrich(client, papers)

    pool = len(papers)
    asked = _concepts_for(question, llm_concepts)
    concepts = _usable_concepts(asked, papers)
    rankables = [_to_rankable(p, i, pool, concepts) for i, p in enumerate(papers)]
    top, retracted = rank(rankables, top_n=settings.results_top_n)
    top = _apply_quality_floor(top, {p.id: _topical_overlap(p, concepts) for p in papers})
    if not concepts and _searched_for_something_else(asked, queries):
        top = []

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

    # "Nothing found" while a source was down may be wrong, so don't hold it.
    if complete or response.status == "ok":
        search_cache.set(cache_key, response)
    return response


# Some databases run an abstract's first heading into its text: "BackgroundThe
# global market", "OBJECTIVE: To", "Background The".
_LEADING_HEADING = re.compile(
    r"\s*(?:Background|BACKGROUND|Introduction|INTRODUCTION|Objectives?|OBJECTIVES?|Aims?|AIMS?|"
    r"Purpose|PURPOSE|Context|CONTEXT|Importance|IMPORTANCE|Abstract|ABSTRACT)"
    r"(?:\s*[:.]\s*|\s+(?=[A-Z])|(?=[A-Z][a-z]))")


def _first_sentence(text: str | None) -> str | None:
    if not text:
        return None
    text = text[m.end():] if (m := _LEADING_HEADING.match(text)) and m.end() < len(text) else text
    sentence = text.split(". ")[0].strip()
    return (sentence[:220] + "…") if len(sentence) > 220 else sentence + "."


_DOI = re.compile(r"10\.\d{4,9}/[^\s\"]+")
_PMID = re.compile(r"\d{1,10}")


def _untrusted(p: Paper) -> Paper:
    """A copy of a paper the client sent, safe to look things up with.

    Its PDF link is dropped, since fetching one would let anyone point this
    server at any address. The link is found again from the DOI if needed.
    """
    return p.model_copy(update={
        "open_access_pdf_url": None,
        "doi": p.doi if p.doi and _DOI.fullmatch(p.doi) else None,
        "pmid": p.pmid if p.pmid and _PMID.fullmatch(p.pmid) else None,
    })


def resolve_papers(paper_ids: list[str], supplied: list[Paper] | None = None
                   ) -> tuple[list[Paper | None], bool]:
    """Each id's paper in order, or None, and whether all came from our cache.

    A tab can stay open for days while the cache lasts an hour, so the app
    sends its own copies along. Ours win. Nothing made from a client's copy
    may be cached, or one person could change what others read.
    """
    theirs: dict[str, Paper] = {}
    for p in supplied or []:
        theirs.setdefault(p.id, p)
    found: list[Paper | None] = []
    trusted = True
    for pid in paper_ids:
        paper = paper_cache.get(pid)
        if paper is None and pid in theirs:
            paper, trusted = _untrusted(theirs[pid]), False
        found.append(paper)
    return found, trusted


# Synthesis is the slow call, and its inputs (query + the exact paper set) are
# stable, so the same "Synthesize" tap should never pay for it twice.
summary_cache = TTLCache(ttl_seconds=settings.cache_ttl_seconds)


def summary_cache_key(query: str, paper_ids: list[str]) -> tuple[str, ...]:
    # Sorted, so the key doesn't depend on the order ids arrive in. Kept apart
    # rather than joined, or a question could be worded to match another's key.
    return (normalize_query(query), *sorted(paper_ids))


# ---------------------------------------------------------------------------
# Mock mode — serve recorded fixtures for offline dev / end-to-end tests
# ---------------------------------------------------------------------------

def _mock_search(question: str) -> SearchResponse:
    """Match the question against fixture files by keyword; run the REAL
    dedupe/enrich-less rank path over the fixture papers so mock mode
    exercises the same ranking code as production."""
    fixture = _load_fixture_for(question)
    queries, broadened = [normalize_query(question)], broaden(question)
    if fixture is None:
        return _no_results_response(question, queries, broadened, 0)

    papers = [Paper(**p) for p in fixture["papers"]]
    pool = len(papers)
    # Pass the question's terms here too, so `retrieval_match` means the same
    # thing offline as it does live. Without it the mock's match score is pure
    # fixture position, and the quality floor would be gating on list order.
    concepts = _usable_concepts([[t] for t in _content_terms(question)], papers)
    rankables = [_to_rankable(p, i, pool, concepts) for i, p in enumerate(papers)]
    top, retracted = rank(rankables, top_n=settings.results_top_n)
    top = _apply_quality_floor(top, {p.id: _topical_overlap(p, concepts) for p in papers})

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


# Plain-language verdict/design per paper. Keyed by paper id alone: the
# explainer reads only that paper's abstract, so it is query-independent and
# stays valid across searches within the TTL.
explain_cache = TTLCache(ttl_seconds=settings.cache_ttl_seconds)
