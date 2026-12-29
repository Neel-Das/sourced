"""Sourced backend — FastAPI proxy/aggregator.

The iOS client only ever talks to this service; all third-party API keys stay
here. Endpoints:

    GET  /health
    GET  /search?q=...          → ranked papers or the no-results state
    POST /summarize             → citation-grounded AI summary (lazy, on tap)
    POST /explain               → plain-language verdict + design for one paper
"""

from __future__ import annotations

import asyncio
import logging
from contextlib import asynccontextmanager

import httpx
from fastapi import FastAPI, HTTPException, Query

from . import llm, pipeline
from .config import settings
from .llm import (SummaryRateLimited, SummaryUnavailable,
                  explain_paper, summarize)
from .schemas import (ExplainRequest, ExplainResponse, SearchResponse,
                      SummaryRequest, SummaryResponse)

logging.basicConfig(level=logging.INFO)
# httpx logs full request URLs at INFO, and PubMed takes its API key in the URL.
logging.getLogger("httpx").setLevel(logging.WARNING)
log = logging.getLogger("sourced.main")


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Load the model before the first user needs it.

    A local server loads weights lazily, so without this the first search of
    the session pays several seconds of load on top of its own work. Fired as
    a background task: a failure here is not a reason to refuse to start, since
    search works with no model at all.
    """
    async def warm() -> None:
        try:
            await llm.warm_up()
            log.info("model warm: %s via %s", settings.llm_model,
                     settings.llm_provider)
        except Exception as e:  # noqa: BLE001 - warmup is strictly best-effort
            log.info("model warmup skipped (%s)", e)

    task = asyncio.create_task(warm())
    yield
    task.cancel()


app = FastAPI(title="Sourced", version="0.1.0",
              description="Peer-reviewed research search backend",
              lifespan=lifespan)


@app.get("/health")
async def health() -> dict:
    return {
        "status": "ok",
        "mock_mode": settings.mock_mode,
        "llm_provider": settings.llm_provider,
        "llm_model": settings.llm_model,
        # Local providers need no key, so presence of a key no longer says
        # whether summaries will work — only that a backend is selected.
        "llm_configured": settings.llm_provider != "anthropic"
        or settings.anthropic_api_key is not None,
    }


@app.get("/search", response_model=SearchResponse)
async def search(q: str = Query(min_length=3, max_length=300)) -> SearchResponse:
    try:
        return await pipeline.run_search(q)
    except pipeline.UpstreamUnavailable:
        raise HTTPException(
            status_code=503,
            detail="Research databases are unavailable right now. Please retry.",
            headers={"Retry-After": "10"},
        )
    except httpx.HTTPStatusError as e:
        if e.response.status_code == 429:
            raise HTTPException(
                status_code=429,
                detail="Rate-limited by an upstream research database. Please retry shortly.",
                headers={"Retry-After": e.response.headers.get("Retry-After", "15")},
            )
        raise HTTPException(status_code=502, detail="Upstream research database error.")


@app.post("/summarize", response_model=SummaryResponse)
async def summarize_endpoint(req: SummaryRequest) -> SummaryResponse:
    papers = pipeline.get_cached_papers(req.paper_ids)
    if not papers:
        # Synthesize whenever there is at least one paper; only a truly empty
        # set (e.g. an expired cache) has nothing to work with.
        return SummaryResponse(
            status="insufficient_evidence",
            query=req.query,
            message=("No papers to summarize — the results may have expired. "
                     "Re-run the search."),
        )

    # Same query + same papers → same synthesis. Skip the slow model call.
    cache_key = pipeline.summary_cache_key(req.query, req.paper_ids)
    cached = pipeline.summary_cache.get(cache_key)
    if cached is not None:
        return cached

    try:
        sufficient, claims, conflicts, caveats = await summarize(req.query, papers)
    except SummaryRateLimited as e:
        # A throttled provider is a wait, not a failure — say so, and let the
        # client offer retry rather than showing a raw upstream error.
        raise HTTPException(status_code=429, detail=str(e),
                            headers={"Retry-After": str(e.retry_after)})
    except SummaryUnavailable as e:
        raise HTTPException(status_code=503, detail=str(e))
    except anthropic_rate_limit_errors() as e:  # type: ignore[misc]
        raise HTTPException(status_code=429, detail="AI summarization is rate-limited. Please retry.",
                            headers={"Retry-After": "20"})

    if not sufficient:
        # Not cached: an empty result is usually the model underperforming on a
        # given run, and a retry may do better — don't pin the failure.
        return SummaryResponse(
            status="insufficient_evidence",
            query=req.query,
            cited_papers=papers,
            message=("The retrieved papers don't contain enough directly "
                     "relevant peer-reviewed evidence to answer this question."),
        )
    response = SummaryResponse(
        status="ok", query=req.query, claims=claims,
        conflicts_noted=conflicts, caveats=caveats, cited_papers=papers,
    )
    pipeline.summary_cache.set(cache_key, response)
    return response


@app.post("/explain", response_model=ExplainResponse)
async def explain_endpoint(req: ExplainRequest) -> ExplainResponse:
    """Restate one paper's finding and method in plain language.

    Separate from /summarize because it answers a different question: the
    summary is cross-paper and query-scoped, this is one paper read on its own
    terms. Fetched lazily when a detail view opens, so the search path never
    waits on it.
    """
    papers = pipeline.get_cached_papers([req.paper_id])
    if not papers:
        raise HTTPException(
            status_code=404,
            detail="That paper is no longer cached. Re-run the search.",
        )
    paper = papers[0]

    cached = pipeline.explain_cache.get(paper.id)
    if cached is not None:
        return cached

    try:
        explanation = await explain_paper(paper)
    except SummaryRateLimited as e:
        raise HTTPException(status_code=429, detail=str(e),
                            headers={"Retry-After": str(e.retry_after)})
    except SummaryUnavailable as e:
        raise HTTPException(status_code=503, detail=str(e))

    verdict, design = explanation.verdict, explanation.design
    response = ExplainResponse(
        paper_id=paper.id, verdict=verdict, design=design,
        purpose=explanation.purpose,
        read_full_text=explanation.read_full_text,
    )
    # Only cache a real answer. An empty result from a model hiccup would
    # otherwise be pinned for the whole TTL; a paper with no readable text
    # returns empty deterministically and costs nothing to recompute.
    if verdict or design or explanation.purpose:
        pipeline.explain_cache.set(paper.id, response)
    return response

def anthropic_rate_limit_errors() -> tuple[type[BaseException], ...]:
    """Rate-limit exception types worth translating into a 429.

    Only meaningful on the hosted path, and the SDK is optional now that the
    default backend is local — so this resolves to an empty tuple (matching
    nothing) rather than failing the request with an ImportError.
    """
    try:
        import anthropic
    except ImportError:
        return ()
    return (anthropic.RateLimitError,)
