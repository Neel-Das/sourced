"""PubMed E-utilities client (primary source).

Flow: ESearch (query → PMIDs) then EFetch (PMIDs → article XML). No API key
required at low volume; an NCBI key raises the rate limit.

Requests are paced to stay under that limit. This is not optional: one search
reformulates into three queries and each needs an ESearch and an EFetch, so
six calls leave together and the unauthenticated ceiling is three per second.
Unpaced, a search reliably rate-limits itself — ESearch returns PMIDs and
then EFetch is refused, which looks from outside like the database being
down rather than like us asking too fast.
"""

from __future__ import annotations

import asyncio
import logging
import xml.etree.ElementTree as ET

import httpx

from ..config import settings
from ..schemas import Paper
from ..study_type import classify

EUTILS = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils"

log = logging.getLogger("sourced.pubmed")

# NCBI allows 3 requests/second without a key and 10 with one. The margin is
# deliberate: the published limit is enforced on their side across a window we
# can't see, and being refused costs a whole result set while waiting an extra
# few milliseconds costs nothing a reader would notice.
_MIN_INTERVAL = 0.11 if settings.ncbi_api_key else 0.40

_pace_lock = asyncio.Lock()
_last_request_at = 0.0


async def _paced_get(client: httpx.AsyncClient, url: str, params: dict,
                     attempts: int = 3) -> httpx.Response:
    """GET against E-utilities, spaced out and retried once throttled.

    The lock serialises only the *scheduling* of requests, not the waiting for
    their responses, so concurrent callers still overlap their round trips —
    they just don't all start at the same instant.
    """
    global _last_request_at
    for attempt in range(attempts):
        async with _pace_lock:
            loop = asyncio.get_running_loop()
            delay = _MIN_INTERVAL - (loop.time() - _last_request_at)
            if delay > 0:
                await asyncio.sleep(delay)
            _last_request_at = loop.time()

        r = await client.get(url, params=params)
        if r.status_code != 429:
            return r
        # Honour Retry-After when NCBI sends one, else back off a little
        # further each time.
        try:
            wait = float(r.headers.get("Retry-After", ""))
        except ValueError:
            wait = 0.0
        wait = min(max(wait, _MIN_INTERVAL * (attempt + 2)), 5.0)
        log.info("pubmed throttled; retrying in %.2fs", wait)
        await asyncio.sleep(wait)
    return r


async def search(client: httpx.AsyncClient, query: str, retmax: int = 20) -> list[Paper]:
    params: dict = {"db": "pubmed", "term": query, "retmax": retmax,
                    "retmode": "json", "sort": "relevance"}
    if settings.ncbi_api_key:
        params["api_key"] = settings.ncbi_api_key
    r = await _paced_get(client, f"{EUTILS}/esearch.fcgi", params)
    r.raise_for_status()
    pmids = r.json().get("esearchresult", {}).get("idlist", [])
    if not pmids:
        return []
    return await _fetch(client, pmids)


async def fetch_by_pmids(client: httpx.AsyncClient, pmids: list[str]) -> list[Paper]:
    """Full records for known PMIDs, used to backfill missing abstracts.

    PubMed holds abstracts that neither OpenAlex nor Semantic Scholar return,
    and a record with no abstract is one the app can say nothing about.
    """
    return await _fetch(client, pmids)


async def _fetch(client: httpx.AsyncClient, pmids: list[str]) -> list[Paper]:
    params: dict = {"db": "pubmed", "id": ",".join(pmids), "retmode": "xml"}
    if settings.ncbi_api_key:
        params["api_key"] = settings.ncbi_api_key
    r = await _paced_get(client, f"{EUTILS}/efetch.fcgi", params)
    r.raise_for_status()
    return _parse_efetch_xml(r.text)


def _parse_efetch_xml(xml_text: str) -> list[Paper]:
    root = ET.fromstring(xml_text)
    papers: list[Paper] = []
    for art in root.findall(".//PubmedArticle"):
        pmid = art.findtext(".//PMID") or ""
        title_node = art.find(".//ArticleTitle")
        title = "".join(title_node.itertext()).strip() if title_node is not None else ""
        abstract = " ".join(
            "".join(node.itertext()).strip()
            for node in art.findall(".//Abstract/AbstractText")
        ).strip() or None
        journal = art.findtext(".//Journal/Title")
        year_text = (art.findtext(".//JournalIssue/PubDate/Year")
                     or art.findtext(".//ArticleDate/Year"))
        year = int(year_text) if year_text and year_text.isdigit() else None
        authors = []
        for a in art.findall(".//AuthorList/Author")[:12]:
            last, fore = a.findtext("LastName"), a.findtext("ForeName")
            if last:
                authors.append(f"{fore} {last}" if fore else last)
        doi = None
        # The article's own ids only: each entry in its reference list has an
        # ArticleIdList too, and taking those links the wrong paper.
        for aid in art.findall("./PubmedData/ArticleIdList/ArticleId"):
            if aid.get("IdType") == "doi":
                doi = (aid.text or "").lower().strip() or None
        pub_types = [pt.text or "" for pt in art.findall(".//PublicationTypeList/PublicationType")]
        # PubMed marks retractions with a dedicated publication type; also
        # exclude the retraction notices themselves.
        is_retracted = any(
            pt.lower() in ("retracted publication", "retraction of publication")
            for pt in pub_types
        )

        paper = Paper(
            id=f"pmid:{pmid}",
            title=title,
            authors=authors,
            journal=journal,
            year=year,
            doi=doi,
            pmid=pmid,
            url=f"https://pubmed.ncbi.nlm.nih.gov/{pmid}/",
            abstract=abstract,
            study_type=classify(title, abstract or "", pub_types),
        )
        # Stash retraction flag for the pipeline (cross-checked with OpenAlex).
        paper.score_components = {"pubmed_retracted": 1.0} if is_retracted else {}
        papers.append(paper)
    return papers
