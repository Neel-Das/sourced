"""Sourced backend — FastAPI proxy/aggregator.

The phone searches the research databases itself and asks this service for
search terms and AI writing. All our own API keys stay here. Endpoints:

    GET  /health
    POST /terms                 → what to search for, given a question
    GET  /search?q=...          → ranked papers or the no-results state, for
                                  app versions that don't search themselves
    POST /summarize             → citation-grounded AI summary (lazy, on tap)
    POST /explain               → plain-language verdict + design for one paper

/summarize and /explain each also come as /prepare and /finish, for readers who
use their own AI account: we write the prompt, the phone runs it, we check the
answer. Their credentials never reach this service.

The app shows an error's `detail` to the reader word for word, so every one is
a plain sentence.
"""

from __future__ import annotations

import asyncio
import logging
import re
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

from . import llm, pipeline
from .config import settings
from .llm import (Explanation, SummaryRateLimited, SummaryUnavailable,
                  explain_paper, summarize)
from .schemas import (ExplainFinishRequest, ExplainPrompt, ExplainRequest,
                      ExplainResponse, Paper, Proofread, Question, SearchResponse,
                      SearchTerms, SummaryClaim, SummaryFinishRequest,
                      SummaryPrompt, SummaryRequest, SummaryResponse,
                      TermsRequest)

logging.basicConfig(level=logging.INFO)


class _HideSecrets(logging.Filter):
    """A failed request is logged with its address, which can hold a key."""

    _SECRET = re.compile(r"(?i)\b(api_key|email|mailto)=[^&\s'\"]+")

    def filter(self, record: logging.LogRecord) -> bool:
        record.msg = self._SECRET.sub(r"\1=hidden", record.getMessage())
        record.args = None
        return True


for _handler in logging.getLogger().handlers:
    _handler.addFilter(_HideSecrets())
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

# Room for a full page of papers with long abstracts, and little more.
MAX_BODY_BYTES = 2 * 1024 * 1024

_NO_PAPERS = "These papers aren't available any more. Search again to refresh them."
_NO_PAPER = "This paper isn't available any more. Search again to reopen it."


class BodyLimit:
    """Turns away huge request bodies before they are read into memory."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        too_big = JSONResponse({"detail": "That was too much to send at once."}, 413)
        # Collected here, not trusted from Content-Length, which can be absent.
        messages, size = [], 0
        while True:
            message = await receive()
            messages.append(message)
            size += len(message.get("body", b""))
            if size > MAX_BODY_BYTES:
                return await too_big(scope, receive, send)
            if message["type"] != "http.request" or not message.get("more_body"):
                break

        async def replay():
            return messages.pop(0) if messages else await receive()

        await self.app(scope, replay, send)


app.add_middleware(BodyLimit)


@app.exception_handler(RequestValidationError)
async def unreadable_request(_: Request, exc: RequestValidationError) -> JSONResponse:
    """FastAPI's own `detail` here is a list of objects, which the app can't
    decode and a reader couldn't use."""
    detail = "Sourced couldn't read that request. Please try again."
    for error in exc.errors():
        if error["type"] == "value_error":  # ours, written for the reader
            detail = str(error["ctx"]["error"])
            break
        if error["type"] in ("too_long", "string_too_long"):
            detail = "That was too much to send at once."
    return JSONResponse({"detail": detail}, status_code=422)


@app.exception_handler(Exception)
async def unexpected(_: Request, exc: Exception) -> JSONResponse:
    return JSONResponse({"detail": "Something went wrong on our side. Please try again."},
                        status_code=500)


@app.exception_handler(SummaryRateLimited)
async def model_busy(_: Request, exc: SummaryRateLimited) -> JSONResponse:
    # A throttled provider is a wait, not a failure. Say so, and let the app
    # offer a retry.
    return JSONResponse({"detail": str(exc)}, status_code=429,
                        headers={"Retry-After": str(exc.retry_after)})


@app.exception_handler(SummaryUnavailable)
async def model_unavailable(_: Request, exc: SummaryUnavailable) -> JSONResponse:
    # The reason names hosts and settings, which is for whoever runs this.
    log.warning("model unavailable: %s", exc)
    return JSONResponse(
        {"detail": "Sourced's AI isn't available right now. Please try again later."},
        status_code=503)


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
async def search(q: Question) -> SearchResponse:
    try:
        return await pipeline.run_search(q)
    except pipeline.UpstreamUnavailable:
        raise HTTPException(
            status_code=503,
            detail="Research databases are unavailable right now. Please retry.",
            headers={"Retry-After": "10"},
        )


@app.post("/terms", response_model=SearchTerms)
async def terms(req: TermsRequest) -> SearchTerms:
    """A POST, unlike /search, so the question stays out of the request log."""
    queries, broadened, concepts = await llm.reformulate_query(req.question)
    return SearchTerms(queries=queries, broadened=broadened, concepts=concepts)


@app.post("/proofread", response_model=Proofread)
async def proofread(req: TermsRequest) -> Proofread:
    return Proofread(corrected=await llm.proofread(req.question))


def _summary_response(query: str, papers: list[Paper],
                      result: tuple[bool, list[SummaryClaim], bool, list[str]]
                      ) -> SummaryResponse:
    sufficient, claims, conflicts, caveats = result
    if not sufficient:
        return SummaryResponse(
            status="insufficient_evidence", query=query, cited_papers=papers,
            message=("The retrieved papers don't contain enough directly "
                     "relevant peer-reviewed evidence to answer this question."),
        )
    return SummaryResponse(
        status="ok", query=query, claims=claims,
        conflicts_noted=conflicts, caveats=caveats, cited_papers=papers,
    )


def _papers_for(req: SummaryRequest) -> tuple[list[Paper], bool]:
    """The papers we can still find, once each, and whether all are our own."""
    found, trusted = pipeline.resolve_papers(
        list(dict.fromkeys(req.paper_ids)), req.papers)
    return [p for p in found if p is not None], trusted


@app.post("/summarize", response_model=SummaryResponse)
async def summarize_endpoint(req: SummaryRequest) -> SummaryResponse:
    papers, trusted = _papers_for(req)
    if not papers:
        # Synthesize whenever there is at least one paper; only a truly empty
        # set (e.g. an expired cache) has nothing to work with.
        return SummaryResponse(status="insufficient_evidence", query=req.query,
                               message=_NO_PAPERS)

    # Same query + same papers → same synthesis. Skip the slow model call.
    # Keyed on the papers actually found, so a partly expired set isn't saved
    # as the answer for the whole one.
    cache_key = pipeline.summary_cache_key(req.query, [p.id for p in papers])
    cached = pipeline.summary_cache.get(cache_key)
    if cached is not None:
        return cached.model_copy(update={"query": req.query})

    response = _summary_response(req.query, papers,
                                 await summarize(req.query, papers))
    # An empty result is usually the model underperforming on a given run, and
    # a retry may do better, so don't pin the failure.
    if trusted and response.status == "ok":
        pipeline.summary_cache.set(cache_key, response)
    return response


@app.post("/summarize/prepare", response_model=SummaryPrompt)
async def summarize_prepare(req: SummaryRequest) -> SummaryPrompt:
    papers, _ = _papers_for(req)
    if not papers:
        return SummaryPrompt(ready=False, message=_NO_PAPERS)
    prompt, papers = llm.summary_prompt(req.query, papers)
    return SummaryPrompt(
        ready=True, system=prompt.system, user=prompt.user,
        output_schema=prompt.schema, max_tokens=prompt.max_tokens,
        paper_ids=[p.id for p in papers],
    )


@app.post("/summarize/finish", response_model=SummaryResponse)
async def summarize_finish(req: SummaryFinishRequest) -> SummaryResponse:
    """Check an answer the reader's own AI gave to a prepared prompt."""
    found, _ = pipeline.resolve_papers(req.paper_ids, req.papers)
    papers = [p for p in found if p is not None]
    if len(papers) < len(found):
        # Skipping one would shift the rest, and every citation after it would
        # name the wrong study.
        raise HTTPException(status_code=409, detail=_NO_PAPERS)
    shown = min(len(papers), settings.summary_max_papers)
    return _summary_response(req.query, papers,
                             llm.validate_summary(req.output, shown, papers[:shown]))


def _paper_for(req: ExplainRequest) -> tuple[Paper, bool]:
    (paper,), trusted = pipeline.resolve_papers(
        [req.paper_id], [req.paper] if req.paper else None)
    if paper is None:
        raise HTTPException(status_code=404, detail=_NO_PAPER)
    return paper, trusted


def _explain_response(paper_id: str, e: Explanation) -> ExplainResponse:
    return ExplainResponse(paper_id=paper_id, **e._asdict())


@app.post("/explain", response_model=ExplainResponse)
async def explain_endpoint(req: ExplainRequest) -> ExplainResponse:
    """Restate one paper's finding and method in plain language.

    Separate from /summarize because it answers a different question: the
    summary is cross-paper and query-scoped, this is one paper read on its own
    terms. Fetched lazily when a detail view opens, so the search path never
    waits on it.
    """
    cached = pipeline.explain_cache.get(req.paper_id)
    if cached is not None:
        return cached

    paper, trusted = _paper_for(req)
    response = _explain_response(paper.id, await explain_paper(paper))
    # Only cache a real answer. An empty result from a model hiccup would
    # otherwise be pinned for the whole TTL; a paper with no readable text
    # returns empty deterministically and costs nothing to recompute.
    if trusted and (response.verdict or response.design or response.purpose):
        pipeline.explain_cache.set(paper.id, response)
    return response


@app.post("/explain/prepare", response_model=ExplainPrompt)
async def explain_prepare(req: ExplainRequest) -> ExplainPrompt:
    paper, _ = _paper_for(req)
    prompt, read_full = await llm.explain_prompt(paper)
    if prompt is None:
        return ExplainPrompt(
            ready=False,
            message="This paper has no abstract or free full text to read.")
    return ExplainPrompt(
        ready=True, system=prompt.system, user=prompt.user,
        output_schema=prompt.schema, max_tokens=prompt.max_tokens,
        read_full_text=read_full,
    )


@app.post("/explain/finish", response_model=ExplainResponse)
async def explain_finish(req: ExplainFinishRequest) -> ExplainResponse:
    """Check an answer the reader's own AI gave to a prepared prompt."""
    return _explain_response(
        req.paper_id, llm.validate_explanation(req.output, req.read_full_text))
