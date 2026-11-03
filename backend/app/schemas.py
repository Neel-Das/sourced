"""Pydantic schemas shared by the pipeline and the HTTP API.

These mirror the Swift `Codable` models in the iOS app — keep the two in sync.
"""

from __future__ import annotations

import html
import re
from typing import Optional

from pydantic import BaseModel, Field, field_validator

from .ranking import StudyType

# Sources hand back titles/abstracts with markup that must never reach the UI:
# JATS/HTML tags (<i>, <sub>, <SUBTITLE>), sometimes HTML-entity-escaped first
# (&lt;SUBTITLE&gt;), plus stray entities (&amp;, &#x2009;). A garbled title is
# the most visible quality tell in the whole app, so clean it centrally.
_TAG_RE = re.compile(r"<[^>]+>")
_WS_RE = re.compile(r"\s+")


def _clean_text(value: str) -> str:
    # Unescape twice: the raw text may be entity-escaped markup
    # ("&lt;i&gt;") that only becomes strippable tags after one pass.
    text = html.unescape(html.unescape(value))
    # Replace tags with a space, not nothing, so "A<sub>B" doesn't fuse into
    # "AB"; the whitespace collapse then tidies any doubles.
    text = _TAG_RE.sub(" ", text)
    return _WS_RE.sub(" ", text).strip()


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
    # Direct link to a free, legal PDF, when one exists. Read for full text
    # only when Europe PMC has no deposit for the paper.
    open_access_pdf_url: Optional[str] = None
    tldr: Optional[str] = None            # Semantic Scholar TLDR, when available
    score: float = 0.0
    score_components: dict[str, float] = {}
    ranking_explanations: list[str] = []
    relevance_blurb: Optional[str] = None

    @field_validator("title", "abstract", "tldr")
    @classmethod
    def _strip_markup(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return v
        return _clean_text(v)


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


class ExplainRequest(BaseModel):
    paper_id: str


class ExplainResponse(BaseModel):
    """Plain-language restatement of one paper, derived only from its abstract.

    Both fields are optional on purpose. A record with no abstract, or an
    abstract that never describes its method, yields an empty string — the
    client renders that as "not stated in the abstract" rather than receiving
    a confident-sounding method section the paper never supported.
    """

    paper_id: str
    verdict: str = ""
    design: str = ""
    # What the paper set out to do. Shown in place of the verdict when the
    # paper reports no result of its own — a review, an editorial, a protocol
    # — so that case says what the paper is for rather than only what it
    # isn't.
    purpose: str = ""
    # True when an open-access full text was read, not just the abstract.
    read_full_text: bool = False
