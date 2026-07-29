"""Semantic Scholar client — secondary/fallback source.

Used when PubMed + OpenAlex return too few candidates. Its TLDR field is kept
as a summary seed shown on paper cards.
"""

from __future__ import annotations

import httpx

from ..config import settings
from ..schemas import Paper
from ..study_type import classify

BASE = "https://api.semanticscholar.org/graph/v1"
FIELDS = ("title,abstract,year,venue,authors,externalIds,citationCount,"
          "isOpenAccess,openAccessPdf,tldr,publicationTypes")


async def search(client: httpx.AsyncClient, query: str, limit: int = 20) -> list[Paper]:
    headers = {}
    if settings.semantic_scholar_api_key:
        headers["x-api-key"] = settings.semantic_scholar_api_key
    r = await client.get(f"{BASE}/paper/search",
                         params={"query": query, "limit": limit, "fields": FIELDS},
                         headers=headers)
    r.raise_for_status()
    papers = []
    for item in r.json().get("data", []) or []:
        ext = item.get("externalIds") or {}
        doi = (ext.get("DOI") or "").lower() or None
        title = item.get("title") or ""
        abstract = item.get("abstract")
        s2_types = item.get("publicationTypes") or []
        papers.append(Paper(
            id=f"s2:{item.get('paperId')}",
            title=title,
            authors=[a.get("name", "") for a in (item.get("authors") or [])[:12]],
            journal=item.get("venue") or None,
            year=item.get("year"),
            doi=doi,
            pmid=str(ext["PubMed"]) if ext.get("PubMed") else None,
            url=f"https://www.semanticscholar.org/paper/{item.get('paperId')}",
            abstract=abstract,
            study_type=classify(title, abstract or "", s2_types),
            citation_count=item.get("citationCount"),
            open_access=bool(item.get("isOpenAccess")),
            open_access_url=(item.get("openAccessPdf") or {}).get("url"),
            tldr=(item.get("tldr") or {}).get("text"),
        ))
    return papers

async def fetch_abstracts_by_doi(client: httpx.AsyncClient,
                                 dois: list[str]) -> dict[str, dict]:
    """Look up abstracts (and TLDRs) for papers we already have, keyed by DOI.

    OpenAlex is missing the abstract for a meaningful share of works — many
    publishers don't license it — and a paper with only a title is close to
    useless to the summarizer, which can then only report that it *couldn't*
    read it. Semantic Scholar covers many of those gaps, and its batch
    endpoint does the whole result page in one request.
    """
    if not dois:
        return {}
    headers = {"Content-Type": "application/json"}
    if settings.semantic_scholar_api_key:
        headers["x-api-key"] = settings.semantic_scholar_api_key
    r = await client.post(
        f"{BASE}/paper/batch",
        params={"fields": "externalIds,abstract,tldr"},
        json={"ids": [f"DOI:{d}" for d in dois[:100]]},
        headers=headers,
    )
    r.raise_for_status()
    out: dict[str, dict] = {}
    # Results come back positionally, and a miss is a null entry.
    for doi, item in zip(dois, r.json() or []):
        if not item:
            continue
        abstract = item.get("abstract")
        tldr = (item.get("tldr") or {}).get("text")
        if abstract or tldr:
            out[doi] = {"abstract": abstract, "tldr": tldr}
    return out
