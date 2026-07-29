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
    # Every claim is grounded in at least one cited paper.
    n = len(body["cited_papers"])
    for c in body["claims"]:
        assert c["citation_indexes"]
        assert all(1 <= i <= n for i in c["citation_indexes"])


def test_summarize_refuses_with_too_few_papers():
    search = client.get("/search", params={"q": "does creatine affect kidney function"}).json()
    one_id = [search["papers"][0]["id"]]
    r = client.post("/summarize", json={"query": "creatine kidneys", "paper_ids": one_id})
    assert r.status_code == 200
    assert r.json()["status"] == "insufficient_evidence"
