"""Pydantic schemas shared by the pipeline and the HTTP API.

These mirror the Swift `Codable` models in the iOS app — keep the two in sync.
"""

from __future__ import annotations

from typing import Optional

from pydantic import BaseModel, Field

from .ranking import StudyType


class Paper(BaseModel):
    id: str
    title: str
    authors: list[str] = []
    journal: Optional[str] = None
    year: Optional[int] = None
    doi: Optional[str] = None
    pmid: Optional[str] = None
    url: Optional[str] = None
    abstract: Optional[str] = None
    study_type: StudyType = StudyType.UNKNOWN
    is_preprint: bool = False
    citation_count: Optional[int] = None
    open_access: bool = False
    open_access_url: Optional[str] = None
    tldr: Optional[str] = None            # Semantic Scholar TLDR, when available
    score: float = 0.0
    score_components: dict[str, float] = {}
    ranking_explanations: list[str] = []
    relevance_blurb: Optional[str] = None


class Suggestion(BaseModel):
    """A signposted alternative shown in the no-results state."""
    label: str
    url: str


class SearchResponse(BaseModel):
    status: str = Field(description="'ok' or 'no_results'")
    query: str
    reformulated_queries: list[str] = []
    papers: list[Paper] = []
    excluded_retracted_count: int = 0
    # Populated only for the no-results state:
    message: Optional[str] = None
    suggestions: list[Suggestion] = []
    broadened_query: Optional[str] = None


class SummaryRequest(BaseModel):
    query: str
    paper_ids: list[str] = Field(min_length=1)


class SummaryClaim(BaseModel):
    text: str
    citation_indexes: list[int] = Field(
        default=[], description="1-based indexes into the cited paper list"
    )
    # Statistical standing of the finding. The point of the product is that a
    # hedged abstract ("X may improve Y") does not get laundered into an
    # apparent effect — so whether the study actually reached significance is
    # first-class data the client renders as a visible marker, not buried prose.
    #   significant     — reached the study's own significance bar
    #   not_significant — explicitly did NOT reach it (null / n.s. result)
    #   mixed           — significant on some outcomes, not on others
    #   not_reported    — abstract states no test result to judge by
    significance: str = "not_reported"


class SummaryResponse(BaseModel):
    status: str = Field(description="'ok' or 'insufficient_evidence'")
    query: str
    claims: list[SummaryClaim] = []
    conflicts_noted: bool = False
    caveats: list[str] = []
    cited_papers: list[Paper] = []
    message: Optional[str] = None
