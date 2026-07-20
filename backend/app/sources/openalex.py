"""OpenAlex client — retrieval + enrichment (citations, retraction flags).

Free, no key. Adding a `mailto` param joins the polite pool.
"""

from __future__ import annotations

import httpx

from ..config import settings
from ..schemas import Paper
from ..study_type import classify

BASE = "https://api.openalex.org"


def _reconstruct_abstract(inverted_index: dict | None) -> str | None:
    """OpenAlex stores abstracts as an inverted index; rebuild the text."""
    if not inverted_index:
        return None
    positions: list[tuple[int, str]] = []
    for word, idxs in inverted_index.items():
        for i in idxs:
            positions.append((i, word))
    positions.sort()
    return " ".join(w for _, w in positions) or None


def _to_paper(work: dict) -> Paper:
    doi = (work.get("doi") or "").replace("https://doi.org/", "").lower() or None
    pmid = None
    ids = work.get("ids") or {}
    if ids.get("pmid"):
        pmid = ids["pmid"].rstrip("/").rsplit("/", 1)[-1]
    abstract = _reconstruct_abstract(work.get("abstract_inverted_index"))
    title = work.get("title") or work.get("display_name") or ""
    primary_loc = work.get("primary_location") or {}
    source = primary_loc.get("source") or {}
    oa = work.get("open_access") or {}
    return Paper(
        id=f"oa:{(work.get('id') or '').rsplit('/', 1)[-1]}",
        title=title,
        authors=[
            (a.get("author") or {}).get("display_name", "")
            for a in (work.get("authorships") or [])[:12]
            if (a.get("author") or {}).get("display_name")
        ],
        journal=source.get("display_name"),
        year=work.get("publication_year"),
        doi=doi,
        pmid=pmid,
        url=ids.get("doi") or work.get("id"),
        abstract=abstract,
        study_type=classify(title, abstract or ""),
        is_preprint=(work.get("type") == "preprint"
                     or source.get("type") == "repository"),
        citation_count=work.get("cited_by_count"),
        open_access=bool(oa.get("is_oa")),
        open_access_url=oa.get("oa_url"),
    )


async def search(client: httpx.AsyncClient, query: str, per_page: int = 20) -> list[Paper]:
    r = await client.get(f"{BASE}/works", params={
        "search": query,
        "per-page": per_page,
        "filter": "type:article|review|preprint",
        "mailto": settings.contact_email,
    })
    r.raise_for_status()
    results = r.json().get("results", [])
    papers = []
    for w in results:
        p = _to_paper(w)
        if w.get("is_retracted"):
            p.score_components = {**p.score_components, "oa_retracted": 1.0}
        papers.append(p)
    return papers


async def enrich_by_dois(client: httpx.AsyncClient, dois: list[str]) -> dict[str, dict]:
    """Batch-look up works by DOI. Returns {doi: {citation_count, is_retracted,
    open_access, open_access_url}} for retraction cross-checks and citation
    counts on papers that came from PubMed."""
    if not dois:
        return {}
    out: dict[str, dict] = {}
    # OpenAlex OR-filter supports up to 50 values per request.
    for i in range(0, len(dois), 50):
        chunk = dois[i:i + 50]
        flt = "doi:" + "|".join(chunk)
        r = await client.get(f"{BASE}/works", params={
            "filter": flt, "per-page": 50, "mailto": settings.contact_email,
        })
        r.raise_for_status()
        for w in r.json().get("results", []):
            doi = (w.get("doi") or "").replace("https://doi.org/", "").lower()
            if not doi:
                continue
            oa = w.get("open_access") or {}
            out[doi] = {
                "citation_count": w.get("cited_by_count"),
                "is_retracted": bool(w.get("is_retracted")),
                "open_access": bool(oa.get("is_oa")),
                "open_access_url": oa.get("oa_url"),
            }
    return out
