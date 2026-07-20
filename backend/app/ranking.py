"""Quality scoring & ranking for candidate papers.

This module is the core IP of Sourced. It is deliberately free of any I/O,
HTTP, or framework dependency so it can be unit-tested and swapped out
wholesale. The pipeline hands it a list of `RankablePaper` records; it hands
back a scored, ordered list with a human-readable explanation per paper
(surfaced in the iOS app as "why this ranks here").

Scoring model
=============

Each paper receives a score in [0, 1] built from four weighted components:

    score = W_STUDY   * study_type_score      (0..1)
          + W_IMPACT  * citation_impact_score (0..1)
          + W_RECENCY * recency_score         (0..1)
          + W_MATCH   * retrieval_match_score (0..1)

with a multiplicative preprint penalty applied last. Retracted papers are
HARD-EXCLUDED before scoring (never merely deprioritized) — see `rank()`.

Component rationale:

* study_type_score — evidence hierarchy. Meta-analyses / systematic reviews
  and RCTs are weighted highest per the standard evidence pyramid; animal
  and in-vitro work lowest. Unknown types get a middling prior so a paper
  isn't buried just because its abstract didn't declare a design.
* citation_impact_score — citations normalized by paper age (citations per
  year, log-compressed) so a 2-year-old paper with 40 citations can outrank
  a 20-year-old paper with 200. Uses OpenAlex `cited_by_count`.
* recency_score — a *soft* factor with a slow linear decay and a floor, so
  foundational older studies are not over-penalized.
* retrieval_match_score — position in the source API's relevance ordering,
  so a paper that both APIs considered on-topic beats an equally-credentialed
  paper that barely matched.

Weights are module constants; tune them in one place.
"""

from __future__ import annotations

import math
from dataclasses import dataclass, field
from datetime import date
from enum import Enum
from typing import Optional


class StudyType(str, Enum):
    META_ANALYSIS = "meta_analysis"
    SYSTEMATIC_REVIEW = "systematic_review"
    RCT = "rct"
    COHORT = "cohort"
    CASE_CONTROL = "case_control"
    CROSS_SECTIONAL = "cross_sectional"
    NARRATIVE_REVIEW = "narrative_review"
    CASE_REPORT = "case_report"
    ANIMAL = "animal"
    IN_VITRO = "in_vitro"
    UNKNOWN = "unknown"


# Evidence-pyramid weights (0..1). Meta-analyses and RCTs highest by design.
STUDY_TYPE_WEIGHTS: dict[StudyType, float] = {
    StudyType.META_ANALYSIS: 1.00,
    StudyType.SYSTEMATIC_REVIEW: 0.95,
    StudyType.RCT: 0.90,
    StudyType.COHORT: 0.60,
    StudyType.CASE_CONTROL: 0.50,
    StudyType.CROSS_SECTIONAL: 0.45,
    StudyType.NARRATIVE_REVIEW: 0.40,
    StudyType.UNKNOWN: 0.35,
    StudyType.CASE_REPORT: 0.20,
    StudyType.ANIMAL: 0.15,
    StudyType.IN_VITRO: 0.10,
}

# Component weights — must sum to 1.0 (asserted below).
W_STUDY = 0.45
W_IMPACT = 0.25
W_RECENCY = 0.10
W_MATCH = 0.20
assert abs(W_STUDY + W_IMPACT + W_RECENCY + W_MATCH - 1.0) < 1e-9

# Preprints are flagged and down-weighted, never excluded.
PREPRINT_PENALTY = 0.75  # multiplicative

# Citations/year at which citation_impact_score saturates to 1.0.
# log1p(cpy)/log1p(CPY_SATURATION); ~30 cpy is an extremely well-cited paper.
CPY_SATURATION = 30.0

# Recency: full score for papers <= RECENCY_FULL_YEARS old, linear decay to
# RECENCY_FLOOR at RECENCY_ZERO_YEARS. The floor keeps foundational work alive.
RECENCY_FULL_YEARS = 5
RECENCY_ZERO_YEARS = 25
RECENCY_FLOOR = 0.30


@dataclass
class RankablePaper:
    """The minimal, source-agnostic view of a paper the ranker needs."""

    id: str                       # stable id (pmid:… / doi:… / oa:…)
    title: str
    year: Optional[int]
    study_type: StudyType
    citation_count: Optional[int]  # None = unknown (no OpenAlex match)
    is_preprint: bool
    is_retracted: bool
    retrieval_rank: int            # 0-based position in source relevance order
    retrieval_pool: int            # size of that source's result list


@dataclass
class ScoredPaper:
    paper: RankablePaper
    score: float
    components: dict[str, float] = field(default_factory=dict)
    explanations: list[str] = field(default_factory=list)


def study_type_score(st: StudyType) -> float:
    return STUDY_TYPE_WEIGHTS[st]


def citation_impact_score(citation_count: Optional[int], year: Optional[int],
                          today: Optional[date] = None) -> float:
    """Citations per year, log-compressed to [0, 1].

    Unknown citation counts get a neutral 0.3 rather than 0 — absence of
    OpenAlex coverage is not evidence of low impact.
    """
    if citation_count is None:
        return 0.30
    today = today or date.today()
    age = max(1, today.year - year) if year else 5  # unknown year → assume 5
    cpy = citation_count / age
    return min(1.0, math.log1p(cpy) / math.log1p(CPY_SATURATION))


def recency_score(year: Optional[int], today: Optional[date] = None) -> float:
    if year is None:
        return RECENCY_FLOOR
    today = today or date.today()
    age = max(0, today.year - year)
    if age <= RECENCY_FULL_YEARS:
        return 1.0
    if age >= RECENCY_ZERO_YEARS:
        return RECENCY_FLOOR
    frac = (age - RECENCY_FULL_YEARS) / (RECENCY_ZERO_YEARS - RECENCY_FULL_YEARS)
    return 1.0 - frac * (1.0 - RECENCY_FLOOR)


def retrieval_match_score(rank: int, pool: int) -> float:
    """Linear decay over the source's relevance ordering."""
    if pool <= 1:
        return 1.0
    return 1.0 - (min(rank, pool - 1) / (pool - 1))


def score_paper(p: RankablePaper, today: Optional[date] = None) -> ScoredPaper:
    """Score one non-retracted paper. Raises if the paper is retracted —
    retraction is an exclusion decision that belongs in `rank()`, and scoring
    a retracted paper is always a bug upstream."""
    if p.is_retracted:
        raise ValueError(f"retracted paper reached scorer: {p.id}")

    c_study = study_type_score(p.study_type)
    c_impact = citation_impact_score(p.citation_count, p.year, today)
    c_recency = recency_score(p.year, today)
    c_match = retrieval_match_score(p.retrieval_rank, p.retrieval_pool)

    score = (W_STUDY * c_study + W_IMPACT * c_impact
             + W_RECENCY * c_recency + W_MATCH * c_match)

    explanations = [_study_explanation(p.study_type)]
    if p.citation_count is not None:
        explanations.append(
            f"{p.citation_count} citations"
            + (f" since {p.year}" if p.year else "")
        )
    else:
        explanations.append("citation count unavailable (scored neutrally)")
    if p.year:
        explanations.append(f"published {p.year}")
    if p.is_preprint:
        score *= PREPRINT_PENALTY
        explanations.append("preprint — not yet peer-reviewed (score reduced, not excluded)")

    return ScoredPaper(
        paper=p,
        score=round(score, 4),
        components={
            "study_type": round(c_study, 3),
            "citation_impact": round(c_impact, 3),
            "recency": round(c_recency, 3),
            "retrieval_match": round(c_match, 3),
        },
        explanations=explanations,
    )


def rank(papers: list[RankablePaper], top_n: int = 8,
         today: Optional[date] = None) -> tuple[list[ScoredPaper], list[RankablePaper]]:
    """Rank candidates.

    Returns (top scored papers, excluded retracted papers). Retracted papers
    are hard-excluded here — they never receive a score and never appear in
    results regardless of any other merit.
    """
    retracted = [p for p in papers if p.is_retracted]
    eligible = [p for p in papers if not p.is_retracted]
    scored = sorted(
        (score_paper(p, today) for p in eligible),
        key=lambda s: s.score,
        reverse=True,
    )
    return scored[:top_n], retracted


_STUDY_LABELS = {
    StudyType.META_ANALYSIS: "meta-analysis (top of the evidence hierarchy)",
    StudyType.SYSTEMATIC_REVIEW: "systematic review (near-top of the evidence hierarchy)",
    StudyType.RCT: "randomized controlled trial (high-quality primary evidence)",
    StudyType.COHORT: "cohort study (observational — moderate evidence)",
    StudyType.CASE_CONTROL: "case-control study (observational — moderate evidence)",
    StudyType.CROSS_SECTIONAL: "cross-sectional study (observational snapshot)",
    StudyType.NARRATIVE_REVIEW: "narrative review (not a systematic synthesis)",
    StudyType.CASE_REPORT: "case report (anecdotal-level evidence)",
    StudyType.ANIMAL: "animal study (may not translate to humans)",
    StudyType.IN_VITRO: "in-vitro study (cell/lab-level evidence)",
    StudyType.UNKNOWN: "study design not identifiable from the abstract",
}


def _study_explanation(st: StudyType) -> str:
    return _STUDY_LABELS[st]
