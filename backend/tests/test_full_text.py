"""Full-text extraction from Europe PMC's JATS XML.

The abstract is written to introduce a paper; the results and conclusions are
where it says what it found. Reading only the former is why a real study could
come back as "no clear finding".
"""

import httpx
import pytest

from app.sources import europepmc, oa_pdf
from app.sources import sections as sections_mod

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
    packed = sections_mod.assemble(sections(), max_chars=260)
    assert "Conclusions" in packed
    assert "Materials and Methods" not in packed


def test_assemble_keeps_document_order():
    packed = sections_mod.assemble(sections(), max_chars=10_000)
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


# --- open-access PDFs ------------------------------------------------------
#
# Europe PMC only has what was deposited there, so a journal publishing
# openly on its own server needs the PDF path. A PDF carries no structure,
# so sections come from the typography.

PDF_TEXT = """Journal of Things, Vol 4

Introduction
Caffeine has been studied widely and the literature is large, with many
earlier reports summarised here at enough length to clear the body floor.

Methods
Twelve elite athletes received 3 mg/kg caffeine or placebo in a double-
blind crossover, with maximal performance measured after each condition
and perceived exertion recorded on a standard scale at the same points.

Results
No differences were observed between conditions in maximal performance,
and the anthro-
pometric characteristics of the group were heterogeneous with respect to
body mass and fat free mass across the twelve participants studied here.

Conclusion
The current findings suggest that supplementation with a caffeine dose of
3 mg/kg body mass does not have any ergogenic effect on maximal
performance, and did not improve perceived exertion in these athletes.

References
Astorino and Roberson 2010, and a further long list of other people's
studies that are emphatically not this paper's own findings at all here.
"""


@pytest.fixture
def public_dns(monkeypatch):
    """Names resolve without a network: anything "internal" is private."""
    async def is_public(url):
        return "internal" not in url.host
    monkeypatch.setattr(oa_pdf, "_is_public", is_public)


def pdf_sections():
    return oa_pdf._split_sections(PDF_TEXT)


def test_headings_recovered_from_flat_text():
    titles = [t.lower() for _, t, _ in pdf_sections()]
    assert "results" in titles and "conclusion" in titles and "methods" in titles


def test_pdf_introduction_and_references_excluded():
    titles = [t.lower() for _, t, _ in pdf_sections()]
    assert "introduction" not in titles
    assert "references" not in titles


def test_words_split_across_a_column_break_are_rejoined():
    """"anthro-\\npometric" reaches the model as two unknown tokens otherwise."""
    results = next(b for _, t, b in pdf_sections() if t.lower() == "results")
    assert "anthropometric" in results
    assert "anthro- pometric" not in results


def test_real_hyphenated_compounds_survive():
    methods = next(b for _, t, b in pdf_sections() if t.lower() == "methods")
    assert "double-blind" in methods


def test_a_sentence_mentioning_results_is_not_a_heading():
    text = ("Discussion\nOur results show an effect that was large and clear, "
            "and the conclusion we draw from these results is set out at "
            "sufficient length here to count as a real section body.\n")
    titles = [t.lower() for _, t, _ in oa_pdf._split_sections(text)]
    assert titles == ["discussion"]


@pytest.mark.asyncio
async def test_an_interstitial_page_is_not_treated_as_a_paper(public_dns):
    """Publishers answer automated PDF requests with a holding page.

    In testing one journal's own /track/pdf/ link returned 3 KB of HTML with
    HTTP 200. Extracting that would put the page's navigation text on screen
    as though it were the study.
    """
    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, html="<html><body>Just a moment…</body></html>")

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as c:
        assert await oa_pdf.fetch_full_text(c, "https://example.org/paper.pdf") is None


@pytest.mark.asyncio
async def test_no_pdf_link_is_not_an_error():
    async with httpx.AsyncClient(transport=httpx.MockTransport(
            lambda r: httpx.Response(200))) as c:
        assert await oa_pdf.fetch_full_text(c, None) is None


# --- where a PDF link may lead ----------------------------------------------

@pytest.mark.asyncio
@pytest.mark.parametrize("url", [
    "http://127.0.0.1/x.pdf", "http://169.254.169.254/latest", "http://10.0.0.8/",
    "http://[::1]/x.pdf", "http://[::ffff:127.0.0.1]/", "http://0.0.0.0/",
    "file:///etc/passwd", "ftp://93.184.216.34/x.pdf",
])
async def test_private_addresses_are_not_public(url):
    assert not await oa_pdf._is_public(httpx.URL(url))


@pytest.mark.asyncio
async def test_a_public_address_is_public():
    assert await oa_pdf._is_public(httpx.URL("https://93.184.216.34/x.pdf"))


@pytest.mark.asyncio
async def test_a_redirect_into_the_network_is_not_followed(public_dns):
    asked = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(request.url.host)
        return httpx.Response(302, headers={"location": "http://db.internal/x.pdf"})

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as c:
        assert await oa_pdf._download(c, "https://journal.org/x.pdf") is None
    assert asked == ["journal.org"]


@pytest.mark.asyncio
async def test_an_ordinary_redirect_still_works(public_dns):
    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path == "/x":
            return httpx.Response(302, headers={"location": "/x.pdf"})
        return httpx.Response(200, content=b"%PDF-1.7 rest")

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as c:
        assert await oa_pdf._download(c, "https://journal.org/x") == b"%PDF-1.7 rest"


@pytest.mark.asyncio
async def test_an_endless_redirect_and_an_oversized_file_give_up(public_dns, monkeypatch):
    monkeypatch.setattr(oa_pdf, "MAX_PDF_BYTES", 10)

    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path == "/loop":
            return httpx.Response(302, headers={"location": "/loop"})
        return httpx.Response(200, content=b"%PDF" + b"x" * 50)

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as c:
        assert await oa_pdf._download(c, "https://journal.org/loop") is None
        assert await oa_pdf._download(c, "https://journal.org/big") is None
