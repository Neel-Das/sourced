"""Full-text extraction from Europe PMC's JATS XML.

The abstract is written to introduce a paper; the results and conclusions are
where it says what it found. Reading only the former is why a real study could
come back as "no clear finding".
"""

import httpx
import pytest

from app.sources import europepmc

JATS = """<?xml version="1.0"?>
<article><front><article-meta><title-group>
<article-title>A trial of something</article-title></title-group></article-meta></front>
<body>
  <sec><title>Introduction</title><p>Background about other people's work that
  should never reach the model, repeated at length so it clears the length
  floor and would be picked up if the filter were not doing its job.</p></sec>
  <sec><title>Materials and Methods</title><p>Twenty adults were randomly
  assigned to drug or placebo for twelve weeks, and grip strength was the
  primary outcome measured at baseline and at the end.</p></sec>
  <sec><title>Results</title><p>Grip strength rose by 4.2 kg in the drug group
  and 0.3 kg on placebo, a significant difference between the groups.</p>
  <table-wrap><p>7.2 1.1 0.04 9.9 table numbers that mean nothing alone</p></table-wrap></sec>
  <sec><title>Conclusions</title><p>The drug improved grip strength over twelve
  weeks relative to placebo in this small sample of healthy adults.</p></sec>
  <sec><title>References</title><p>Smith et al. and a long list of other
  citations that are emphatically not this paper's own findings at all.</p></sec>
  <sec><title>Conflicts of Interest</title><p>The authors declare that they
  have no competing interests whatsoever relating to this published work.</p></sec>
</body></article>"""


def sections():
    return europepmc._extract_sections(JATS)


def test_findings_sections_are_extracted():
    titles = [t for _, t, _ in sections()]
    assert "Results" in titles
    assert "Conclusions" in titles
    assert "Materials and Methods" in titles


def test_other_peoples_work_is_excluded():
    """Introduction and references are mostly citations of other studies.

    Including them invites a summary built from a paper's background rather
    than its own contribution.
    """
    titles = [t for _, t, _ in sections()]
    assert "Introduction" not in titles
    assert "References" not in titles
    assert "Conflicts of Interest" not in titles


def test_table_contents_are_dropped():
    """Stripped of their layout, tables are bare numbers with no headings."""
    results = next(text for _, t, text in sections() if t == "Results")
    assert "4.2 kg" in results
    assert "table numbers" not in results


def test_conclusions_outrank_methods_under_a_tight_budget():
    packed = europepmc._assemble(sections(), max_chars=260)
    assert "Conclusions" in packed
    assert "Materials and Methods" not in packed


def test_assemble_keeps_document_order():
    packed = europepmc._assemble(sections(), max_chars=10_000)
    assert packed.index("Materials and Methods") < packed.index("Results")
    assert packed.index("Results") < packed.index("Conclusions")


def test_unparseable_xml_yields_nothing_rather_than_raising():
    assert europepmc._extract_sections("<not xml") == []


# --- the wrong-paper guard -------------------------------------------------

@pytest.mark.asyncio
async def test_a_mismatched_record_is_rejected():
    """An identifier lookup must return THAT paper or nothing.

    Europe PMC answers an unfielded query with its best guess, and in testing
    a DOI search returned a different paper entirely. Attaching that paper's
    full text here would put a confident, well-sourced summary of the wrong
    study on the screen.
    """
    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"resultList": {"result": [
            {"pmid": "99999999", "pmcid": "PMC1", "inEPMC": "Y", "isOpenAccess": "Y"}
        ]}})

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as c:
        assert await europepmc._resolve_pmcid(c, pmid="12345678", doi=None) is None


@pytest.mark.asyncio
async def test_a_closed_paper_is_not_fetched():
    """We never read what Europe PMC does not serve openly."""
    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"resultList": {"result": [
            {"pmid": "12345678", "pmcid": "PMC1", "inEPMC": "Y", "isOpenAccess": "N"}
        ]}})

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as c:
        assert await europepmc._resolve_pmcid(c, pmid="12345678", doi=None) is None
