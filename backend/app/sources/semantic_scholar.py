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
