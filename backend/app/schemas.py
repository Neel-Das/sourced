"""Pydantic schemas shared by the pipeline and the HTTP API.

These mirror the Swift `Codable` models in the iOS app — keep the two in sync.
"""

from __future__ import annotations

import html
import re
from typing import Annotated, Any, Optional

from pydantic import (AfterValidator, BaseModel, ConfigDict, Field, StringConstraints,
                      field_validator, model_validator)

from .ranking import StudyType

# Sources hand back titles/abstracts with markup that must never reach the UI:
# JATS/HTML tags (<i>, <sub>, <SUBTITLE>), sometimes HTML-entity-escaped first
# (&lt;SUBTITLE&gt;), plus stray entities (&amp;, &#x2009;). A garbled title is
# the most visible quality tell in the whole app, so clean it centrally.
# A tag starts with a letter, so "p < 0.05 ... n > 100" is left alone.
_TAG_RE = re.compile(r"<[/!?]?[a-zA-Z-][^<>]*>")
_WS_RE = re.compile(r"\s+")

MIN_QUESTION, MAX_QUESTION = 3, 300
# Some indexed "abstracts" are really a whole paper. Cut on the way in, so any
# paper we hand out is one we accept back.
MAX_ABSTRACT = 20_000
MAX_FIELD = 4_000
MAX_PAPERS = 50


def clean_question(value: str) -> str:
    """Tidy a typed question, or explain what is wrong with it.

    The messages are shown to the reader as they are.
    """
    q = " ".join(re.sub(r"[\x00-\x1f\x7f\ud800-\udfff]", " ", value).split())
    if len(q) > MAX_QUESTION:
        raise ValueError(f"That question is too long. Keep it under {MAX_QUESTION} characters.")
    if len(q) < MIN_QUESTION or not any(c.isalnum() for c in q):
        raise ValueError("Type a few words to search for.")
    return q


Question = Annotated[str, AfterValidator(clean_question)]
PaperID = Annotated[str, StringConstraints(min_length=1, max_length=300)]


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
        return _clean_text(v[:MAX_ABSTRACT])


class ClientPaper(Paper):
    """A paper as the app remembers it. Anyone can send one, so it is bounded."""
    model_config = ConfigDict(allow_inf_nan=False)

    id: PaperID

    @model_validator(mode="before")
    @classmethod
    def _bounded(cls, data: Any) -> Any:
        # Before the fields, so oversized text is refused and never processed.
        if isinstance(data, dict):
            for name, value in data.items():
                limit = MAX_ABSTRACT if name in ("abstract", "tldr", "title") else MAX_FIELD
                size = len(value) if isinstance(value, str) else (
                    len(str(value)) if isinstance(value, (list, dict)) else 0)
                if size > limit:
                    raise ValueError("One of these papers is too long to send.")
        return data


class TermsRequest(BaseModel):
    question: Question


class SearchTerms(BaseModel):
    """What the phone should look up for a question. It does the searching."""
    queries: list[str]
    broadened: str = ""
    # Alias groups: each is one thing the question is about, by all its names.
    concepts: list[list[str]] = []


class Proofread(BaseModel):
    """`corrected` is the question itself when nothing is wrong with it, and
    null when it couldn't be checked."""
    corrected: str | None = None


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
    query: Question
    paper_ids: list[PaperID] = Field(min_length=1, max_length=MAX_PAPERS)
    # The app's own copies, used for any id our cache has dropped.
    papers: Optional[list[ClientPaper]] = Field(default=None, max_length=MAX_PAPERS)


class PreparedPrompt(BaseModel):
    """A prompt for the phone to run on the reader's own AI account.

    The account's credentials never come here: the phone calls the provider
    and posts the model's answer to the matching /finish endpoint.
    """
    model_config = ConfigDict(populate_by_name=True)

    ready: bool
    message: Optional[str] = None   # why not, when `ready` is false
    system: str = ""
    user: str = ""
    # Named around BaseModel.schema; the JSON key is "schema".
    output_schema: dict[str, Any] = Field(default={}, alias="schema")
    max_tokens: int = 0


class SummaryPrompt(PreparedPrompt):
    # What the prompt's 1-based indexes refer to. Sent back to /finish as is.
    paper_ids: list[str] = []


class ExplainPrompt(PreparedPrompt):
    read_full_text: bool = False


class SummaryFinishRequest(SummaryRequest):
    output: dict[str, Any]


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
    paper_id: PaperID
    paper: Optional[ClientPaper] = None


class ExplainFinishRequest(BaseModel):
    paper_id: PaperID
    output: dict[str, Any]
    read_full_text: bool = False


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
