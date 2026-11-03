"""PubMed E-utilities client (primary source).

Flow: ESearch (query → PMIDs) then EFetch (PMIDs → article XML). No API key
required at low volume; an NCBI key raises the rate limit.
"""

from __future__ import annotations

import xml.etree.ElementTree as ET

import httpx

from ..config import settings
from ..schemas import Paper
from ..study_type import classify

EUTILS = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils"


async def search(client: httpx.AsyncClient, query: str, retmax: int = 20) -> list[Paper]:
    params: dict = {"db": "pubmed", "term": query, "retmax": retmax,
                    "retmode": "json", "sort": "relevance"}
    if settings.ncbi_api_key:
        params["api_key"] = settings.ncbi_api_key
    r = await client.get(f"{EUTILS}/esearch.fcgi", params=params)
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
    r = await client.get(f"{EUTILS}/efetch.fcgi", params=params)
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
        for aid in art.findall(".//ArticleIdList/ArticleId"):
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
