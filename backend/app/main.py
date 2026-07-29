"""Sourced backend — FastAPI proxy/aggregator.

The iOS client only ever talks to this service; all third-party API keys stay
here. Endpoints:

    GET  /health
    GET  /search?q=...          → ranked papers or the no-results state
    POST /summarize             → citation-grounded AI summary (lazy, on tap)
"""

from __future__ import annotations

import logging

import httpx
from fastapi import FastAPI, HTTPException, Query

from . import pipeline
from .config import settings
from .llm import SummaryUnavailable, summarize
from .schemas import SearchResponse, SummaryRequest, SummaryResponse

logging.basicConfig(level=logging.INFO)

app = FastAPI(title="Sourced", version="0.1.0",
              description="Peer-reviewed research search backend")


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
    if len(papers) < settings.min_results_threshold:
        # Spec: never generate a summary from fewer than 2 peer-reviewed papers.
        return SummaryResponse(
            status="insufficient_evidence",
            query=req.query,
            message=("Not enough peer-reviewed evidence to summarize. "
                     "Re-run the search or open the papers directly."),
        )
    try:
        sufficient, claims, conflicts, caveats = await summarize(req.query, papers)
    except SummaryUnavailable as e:
        raise HTTPException(status_code=503, detail=str(e))
    except anthropic_rate_limit_errors() as e:  # type: ignore[misc]
        raise HTTPException(status_code=429, detail="AI summarization is rate-limited. Please retry.",
                            headers={"Retry-After": "20"})

    if not sufficient:
        return SummaryResponse(
            status="insufficient_evidence",
            query=req.query,
            cited_papers=papers,
            message=("The retrieved papers don't contain enough directly "
                     "relevant peer-reviewed evidence to answer this question."),
        )
    return SummaryResponse(
        status="ok", query=req.query, claims=claims,
        conflicts_noted=conflicts, caveats=caveats, cited_papers=papers,
    )


def anthropic_rate_limit_errors():
    import anthropic
    return anthropic.RateLimitError
