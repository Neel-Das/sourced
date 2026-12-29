"""End-to-end tests over the real pipeline in mock mode (no network).

Exercises the three documented example queries:
  1. creatine + kidney function   → results, retracted paper excluded
  2. hypertrophy rep range        → results, meta-analysis ranked first
  3. obscure nonsense query       → no-results state with signposts
Plus the lazy /summarize flow.
"""

import os

import pytest
from fastapi.testclient import TestClient

os.environ["SOURCED_MOCK"] = "1"
os.environ.setdefault("SOURCED_FIXTURES_DIR",
                      os.path.join(os.path.dirname(os.path.dirname(__file__)), "fixtures"))

from app.config import settings  # noqa: E402
settings.mock_mode = True

from app.main import app  # noqa: E402

client = TestClient(app)


def test_health():
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json()["mock_mode"] is True


def test_creatine_kidney_returns_results_and_excludes_retracted():
    r = client.get("/search", params={"q": "does creatine affect kidney function"})
    assert r.status_code == 200
    body = r.json()
    assert body["status"] == "ok"
    assert len(body["papers"]) >= 2
    ids = [p["id"] for p in body["papers"]]
    assert "pmid:40000001" not in ids           # retracted paper excluded
    assert body["excluded_retracted_count"] == 1
    # Systematic review / RCT should outrank the case report and in-vitro study.
    top = body["papers"][0]
    assert top["study_type"] in ("systematic_review", "rct", "meta_analysis")
    assert top["ranking_explanations"]


def test_hypertrophy_meta_analysis_ranks_first():
    r = client.get("/search", params={"q": "optimal rep range for hypertrophy"})
    body = r.json()
    assert body["status"] == "ok"
    assert body["papers"][0]["study_type"] == "meta_analysis"
    # Every paper returned is flagged for preprint status one way or the other,
    # so the client can label it. That preprints are down-weighted rather than
    # excluded is a scoring rule, asserted directly in
    # test_ranking.test_preprint_penalty_applied; it can't be asserted from a
    # search response, because the relevance floor may legitimately drop a
    # preprint for being off-topic — as it does here.
    assert all("is_preprint" in p for p in body["papers"])


def test_quality_floor_trims_padding():
    """The result list is a ceiling, not a quota: weak matches are dropped
    rather than padded out to results_top_n."""
    from app.config import settings

    r = client.get("/search", params={"q": "optimal rep range for hypertrophy"})
    papers = r.json()["papers"]
    assert 0 < len(papers) <= settings.results_top_n
    top = papers[0]["score"]
    for p in papers:
        assert p["score"] >= settings.min_result_score
        assert p["score"] >= top * settings.relative_score_floor


def test_obscure_query_triggers_no_results_state():
    r = client.get("/search",
                   params={"q": "does purple moonlight quinoa cure telekinesis"})
    body = r.json()
    assert body["status"] == "no_results"
    assert body["papers"] == []
    labels = [s["label"] for s in body["suggestions"]]
    assert any("WHO" in l for l in labels)
    assert any("systematic review" in l.lower() for l in labels)
    assert body["broadened_query"]


def test_summarize_flow_over_cached_papers():
    # Search first so papers are cached for id resolution.
    search = client.get("/search", params={"q": "optimal rep range for hypertrophy"}).json()
    ids = [p["id"] for p in search["papers"][:3]]
    r = client.post("/summarize", json={"query": "optimal rep range for hypertrophy",
                                        "paper_ids": ids})
    assert r.status_code == 200
    body = r.json()
    assert body["status"] == "ok"
    assert body["claims"]
    # Every claim is grounded in at least one cited paper and carries a
    # significance tag.
    n = len(body["cited_papers"])
    valid_sig = {"significant", "not_significant", "mixed", "not_reported"}
    for c in body["claims"]:
        assert c["citation_indexes"]
        assert all(1 <= i <= n for i in c["citation_indexes"])
        assert c["significance"] in valid_sig


def test_summarize_synthesizes_from_a_single_paper():
    # One paper is still a synthesis — the summary must not refuse just because
    # the set is small.
    search = client.get("/search", params={"q": "does creatine affect kidney function"}).json()
    one_id = [search["papers"][0]["id"]]
    r = client.post("/summarize", json={"query": "creatine kidneys", "paper_ids": one_id})
    assert r.status_code == 200
    body = r.json()
    assert body["status"] == "ok"
    assert body["claims"]


def test_summarize_refuses_only_with_no_papers():
    # IDs that resolve to nothing (e.g. an expired cache) are the only
    # insufficient case now — an empty list is rejected by the request schema.
    r = client.post("/summarize",
                    json={"query": "creatine kidneys", "paper_ids": ["nope:does-not-exist"]})
    assert r.status_code == 200
    assert r.json()["status"] == "insufficient_evidence"


def test_significance_flags_hedged_null_result():
    from app.llm import _infer_significance
    # Hopeful wording over a null result reads as not_significant, not an effect.
    assert _infer_significance("Creatine may improve renal markers") == "not_significant"
    assert _infer_significance("No significant difference in eGFR (p=0.34)") == "not_significant"
    assert _infer_significance("Significant reduction in fatigue (p<0.01)") == "significant"


def test_explain_returns_verdict_and_design_for_a_cached_paper():
    search = client.get("/search", params={"q": "does creatine affect kidney function"})
    paper = search.json()["papers"][0]

    r = client.post("/explain", json={"paper_id": paper["id"]})
    assert r.status_code == 200
    body = r.json()
    assert body["paper_id"] == paper["id"]
    assert body["verdict"]
    assert body["design"]


def test_explain_404s_for_an_unknown_paper():
    r = client.post("/explain", json={"paper_id": "nope:does-not-exist"})
    assert r.status_code == 404
    assert isinstance(r.json()["detail"], str)


def test_explain_is_empty_rather_than_invented_without_an_abstract():
    """A record with no abstract gets no explainer.

    This is the invariant that matters: the alternative — a fluent method
    section inferred from the title and study type — is a fabrication, and
    indistinguishable from a real one to the reader.
    """
    import asyncio

    from app.llm import explain_paper
    from app.schemas import Paper

    # No abstract, and no identifier that could resolve to an open-access
    # full text — so there is no text to read at all.
    bare = Paper(id="test:1", title="A study of something", authors=[],
                 journal="J", year=2020, abstract=None, pmid=None, doi=None)
    result = asyncio.run(explain_paper(bare))
    assert (result.verdict, result.design, result.purpose) == ("", "", "")


# --- significance tagging --------------------------------------------------
#
# The tag is the product's core honesty claim, and it fails in two opposite
# directions: calling a null result an effect, and calling a verified effect
# unreported. Both leave the reader unable to tell what the study found.

def test_explicit_positive_result_reads_as_significant():
    from app.llm import _reads_as_significant
    assert _reads_as_significant("Creatine significantly increased lean mass")
    assert _reads_as_significant("Significant reduction in fatigue (p<0.01)")
    assert _reads_as_significant("Statistically significant improvement in VO2max")


def test_null_phrasing_does_not_read_as_significant():
    """The negative forms contain the positive ones as substrings."""
    from app.llm import _reads_as_significant
    assert not _reads_as_significant("No significant difference in eGFR (p=0.34)")
    assert not _reads_as_significant("did not significantly affect mood scores")
    # A reported p-value says a test was run, not that it passed.
    assert not _reads_as_significant("A trend toward improvement (p=0.08)")


def test_hedged_wording_is_neither():
    from app.llm import _reads_as_null, _reads_as_significant
    assert not _reads_as_significant("Vitamin D may improve mood")
    assert not _reads_as_null("Vitamin D may improve mood")


def test_a_claim_reading_both_ways_is_mixed_not_null():
    """Significant on one outcome, null on another, is 'mixed'.

    Collapsing it to 'not_significant' — which the null backstop used to do,
    because "no significant" appears in the sentence — reports the real
    finding in the first half as if the study had found nothing.
    """
    from app.llm import _reads_as_null, _reads_as_significant
    text = ("Short-term supplementation produces significant reductions "
            "(SMD -0.45), while longer durations show no significant effect")
    assert _reads_as_null(text) and _reads_as_significant(text)
