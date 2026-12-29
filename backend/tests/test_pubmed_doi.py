"""A PubMed record's DOI is its own, never one from its reference list."""

from app.sources.pubmed import _parse_efetch_xml

RECORD = """<PubmedArticleSet><PubmedArticle>
  <MedlineCitation><PMID>1</PMID><Article><ArticleTitle>A trial</ArticleTitle></Article></MedlineCitation>
  <PubmedData>
    <ArticleIdList><ArticleId IdType="pubmed">1</ArticleId>{own}</ArticleIdList>
    <ReferenceList><Reference><ArticleIdList>
      <ArticleId IdType="doi">10.1/cited</ArticleId>
    </ArticleIdList></Reference></ReferenceList>
  </PubmedData>
</PubmedArticle></PubmedArticleSet>"""


def test_doi_is_the_articles_own():
    xml = RECORD.format(own='<ArticleId IdType="doi">10.1/OWN</ArticleId>')
    assert _parse_efetch_xml(xml)[0].doi == "10.1/own"


def test_no_doi_rather_than_a_cited_one():
    assert _parse_efetch_xml(RECORD.format(own=""))[0].doi is None
