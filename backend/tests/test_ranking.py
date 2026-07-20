"""Unit tests for the core ranking module."""

from datetime import date

import pytest

from app.ranking import (
    PREPRINT_PENALTY,
    RankablePaper,
    StudyType,
    citation_impact_score,
    rank,
    recency_score,
    retrieval_match_score,
    score_paper,
    study_type_score,
)

TODAY = date(2024, 1, 1)


def make(**kw) -> RankablePaper:
    base = dict(
        id="x", title="t", year=2020, study_type=StudyType.RCT,
        citation_count=50, is_preprint=False, is_retracted=False,
        retrieval_rank=0, retrieval_pool=10,
    )
    base.update(kw)
    return RankablePaper(**base)


def test_study_type_ordering():
    assert study_type_score(StudyType.META_ANALYSIS) > study_type_score(StudyType.RCT)
    assert study_type_score(StudyType.RCT) > study_type_score(StudyType.COHORT)
    assert study_type_score(StudyType.COHORT) > study_type_score(StudyType.IN_VITRO)
    # Unknown gets a middling prior, above case reports/animal/in-vitro.
    assert study_type_score(StudyType.UNKNOWN) > study_type_score(StudyType.CASE_REPORT)


def test_citation_impact_age_normalization():
    fresh = citation_impact_score(40, 2022, TODAY)   # 20/yr
    old = citation_impact_score(200, 2004, TODAY)    # 10/yr
    assert fresh > old


def test_citation_impact_unknown_is_neutral():
    assert citation_impact_score(None, 2020, TODAY) == 0.30


def test_recency_floor_protects_foundational_work():
    assert recency_score(2023, TODAY) == 1.0
    assert recency_score(1990, TODAY) == pytest.approx(0.30)
    # Monotonic non-increasing with age.
    assert recency_score(2020, TODAY) >= recency_score(2010, TODAY) >= recency_score(1990, TODAY)


def test_retrieval_match_decay():
    assert retrieval_match_score(0, 10) == 1.0
    assert retrieval_match_score(9, 10) == 0.0
    assert retrieval_match_score(0, 1) == 1.0  # singleton pool


def test_preprint_penalty_applied():
    peer = score_paper(make(is_preprint=False), TODAY)
    pre = score_paper(make(is_preprint=True), TODAY)
    assert pre.score == pytest.approx(peer.score * PREPRINT_PENALTY, rel=1e-3)
    assert any("preprint" in e.lower() for e in pre.explanations)


def test_scoring_a_retracted_paper_raises():
    with pytest.raises(ValueError):
        score_paper(make(is_retracted=True), TODAY)


def test_rank_hard_excludes_retracted():
    papers = [
        make(id="good", study_type=StudyType.META_ANALYSIS, citation_count=100),
        make(id="retracted", study_type=StudyType.META_ANALYSIS,
             citation_count=100000, is_retracted=True),
    ]
    top, retracted = rank(papers, top_n=8, today=TODAY)
    ids = [s.paper.id for s in top]
    assert "good" in ids
    assert "retracted" not in ids            # excluded despite huge citations
    assert [p.id for p in retracted] == ["retracted"]


def test_rank_orders_by_score_meta_above_case_report():
    papers = [
        make(id="case", study_type=StudyType.CASE_REPORT, citation_count=500, retrieval_rank=0),
        make(id="meta", study_type=StudyType.META_ANALYSIS, citation_count=50, retrieval_rank=1),
    ]
    top, _ = rank(papers, top_n=8, today=TODAY)
    assert top[0].paper.id == "meta"


def test_rank_top_n_limit():
    papers = [make(id=str(i), retrieval_rank=i) for i in range(20)]
    top, _ = rank(papers, top_n=5, today=TODAY)
    assert len(top) == 5


def test_explanations_present_and_scored_components():
    s = score_paper(make(citation_count=80, year=2021), TODAY)
    assert set(s.components) == {"study_type", "citation_impact", "recency", "retrieval_match"}
    assert s.explanations
    assert 0.0 <= s.score <= 1.0
