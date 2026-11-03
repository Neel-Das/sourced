"""Europe PMC client — full text for open-access papers.

The abstract is a summary written to sell the paper; the Results and
Conclusions sections are where a study says what it actually found. Plenty of
abstracts — editorials, structured abstracts truncated by the indexer, reviews
that only state a scope — carry no finding at all, and reading one of those is
the difference between "this abstract doesn't state a clear finding" and an
answer.

Only the open-access subset is fetched, through Europe PMC's public REST API.
Nothing here bypasses a paywall: a closed paper has no full text available and
falls back to its abstract. Europe PMC is used in preference to NCBI's efetch
because it resolves an identifier and serves the text in one hop each, needs no
key, and keeps this traffic off the E-utilities quota the search path depends
on.
"""

from __future__ import annotations

import logging
import re
import xml.etree.ElementTree as ET

import httpx

from .sections import assemble, section_rank

BASE = "https://www.ebi.ac.uk/europepmc/webservices/rest"

log = logging.getLogger("sourced.europepmc")



async def _resolve_pmcid(client: httpx.AsyncClient, *,
                         pmid: str | None, doi: str | None) -> str | None:
    """Find the PMC identifier for a paper, if it has an open-access copy.

    The lookup is always fielded, and the record that comes back is checked
    against the identifier that was asked for. An unfielded search of a DOI
    string is a relevance search, not a lookup: Europe PMC answers one with
    its best guess, and in testing a DOI query returned a different paper
    entirely. Attaching that paper's full text to this one would put a
    confident, well-sourced summary of the wrong study on the screen.
    """
    attempts: list[tuple[str, str, str]] = []
    if pmid:
        attempts.append((f"EXT_ID:{pmid} AND SRC:MED", "pmid", str(pmid)))
    if doi:
        attempts.append((f'DOI:"{doi}"', "doi", doi.lower()))

    for query, field, expected in attempts:
        r = await client.get(f"{BASE}/search", params={
            "query": query, "resultType": "core", "format": "json", "pageSize": 1,
        })
        if r.status_code != 200:
            continue
        results = (r.json().get("resultList") or {}).get("result") or []
        if not results:
            continue
        hit = results[0]

        if str(hit.get(field) or "").lower() != expected:
            log.info("europepmc returned a different %s than requested "
                     "(%s != %s); ignoring", field, hit.get(field), expected)
            continue
        # inEPMC says a copy is served here; isOpenAccess says we are allowed
        # to read it. Both are required — a paper that is indexed but not open
        # answers the full-text endpoint with a 500, and more importantly it
        # is not ours to read.
        if hit.get("inEPMC") != "Y" or hit.get("isOpenAccess") != "Y":
            return None
        return hit.get("pmcid")
    return None


def _text_of(element: ET.Element) -> str:
    """Flatten a JATS element to plain text, dropping inline markup.

    Tables, figures and formulae are excluded: stripped of their layout they
    become runs of bare numbers, which read to a model as findings without the
    column headings that gave them meaning.
    """
    parts: list[str] = []
    for node in element.iter():
        if node.tag in ("table-wrap", "fig", "disp-formula", "inline-formula"):
            continue
        if node.text:
            parts.append(node.text)
        if node.tail:
            parts.append(node.tail)
    return re.sub(r"\s+", " ", " ".join(parts)).strip()


def _extract_sections(xml: str) -> list[tuple[int, str, str]]:
    """Returns [(priority, title, text)] for the sections worth reading."""
    try:
        root = ET.fromstring(xml)
    except ET.ParseError as e:
        log.info("full text XML did not parse: %s", e)
        return []

    body = root.find(".//body")
    if body is None:
        return []

    out: list[tuple[int, str, str]] = []
    for sec in body.iter("sec"):
        title_el = sec.find("title")
        title = (title_el.text or "").strip() if title_el is not None else ""
        rank = section_rank(title)
        if rank is None:
            continue
        # Paragraphs only, so a subsection's text isn't also collected by its
        # parent and repeated in the prompt.
        text = " ".join(_text_of(p) for p in sec.findall("p")).strip()
        if len(text) > 80:
            out.append((rank, title, text))
    return out


async def fetch_full_text(client: httpx.AsyncClient, *, pmid: str | None,
                          doi: str | None, max_chars: int = 7000) -> str | None:
    """Results/conclusions/methods of an open-access paper, or None.

    None is the normal outcome for a paywalled paper and is not an error — the
    caller falls back to the abstract.
    """
    try:
        pmcid = await _resolve_pmcid(client, pmid=pmid, doi=doi)
        if not pmcid:
            return None
        r = await client.get(f"{BASE}/{pmcid}/fullTextXML")
        if r.status_code != 200:
            return None
        sections = _extract_sections(r.text)
        if not sections:
            return None
        return assemble(sections, max_chars) or None
    except httpx.HTTPError as e:
        log.info("full text fetch failed (%s); falling back to abstract", e)
        return None
