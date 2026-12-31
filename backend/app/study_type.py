"""Study-type classification.

Two signals, in priority order:

1. PubMed `PublicationType` values — authoritative when present.
2. Keyword/regex heuristics over the title + abstract — fallback for
   OpenAlex/Semantic Scholar records and PubMed records with only generic
   publication types ("Journal Article").

Kept separate from `ranking.py` so the classifier can be improved (or replaced
with an ML model) without touching the scoring math.
"""

from __future__ import annotations

import re

from .ranking import StudyType

# PubMed PublicationType → StudyType. Order in _PUBMED_PRIORITY decides which
# wins when several are present (e.g. "Meta-Analysis" + "Review").
_PUBMED_TYPE_MAP: dict[str, StudyType] = {
    "meta-analysis": StudyType.META_ANALYSIS,
    "systematic review": StudyType.SYSTEMATIC_REVIEW,
    "randomized controlled trial": StudyType.RCT,
    "clinical trial": StudyType.RCT,
    "clinical trial, phase iii": StudyType.RCT,
    "clinical trial, phase ii": StudyType.RCT,
    "observational study": StudyType.COHORT,
    "comparative study": StudyType.COHORT,
    "case reports": StudyType.CASE_REPORT,
    "review": StudyType.NARRATIVE_REVIEW,
}

_PUBMED_PRIORITY = [
    StudyType.META_ANALYSIS,
    StudyType.SYSTEMATIC_REVIEW,
    StudyType.RCT,
    StudyType.COHORT,
    StudyType.CASE_REPORT,
    StudyType.NARRATIVE_REVIEW,
]

# Heuristic patterns, checked in order — first match wins. Most-specific first.
_TEXT_PATTERNS: list[tuple[StudyType, re.Pattern]] = [
    (StudyType.META_ANALYSIS, re.compile(r"\bmeta-?anal", re.I)),
    (StudyType.SYSTEMATIC_REVIEW, re.compile(r"\bsystematic(?:ally)? review", re.I)),
    (StudyType.RCT, re.compile(
        r"\brandomi[sz]ed(?:,| |\-)*(?:double|single|triple|placebo|controlled|clinical|crossover)"
        r"|\bdouble-?blind\b|\bplacebo-?controlled\b|\bRCT\b", re.I)),
    (StudyType.CASE_CONTROL, re.compile(r"\bcase[- ]control\b", re.I)),
    (StudyType.COHORT, re.compile(r"\b(?:prospective|retrospective|longitudinal)? ?cohort\b|\bfollow-?up study\b", re.I)),
    (StudyType.CROSS_SECTIONAL, re.compile(r"\bcross-?sectional\b|\bsurvey of\b", re.I)),
    (StudyType.CASE_REPORT, re.compile(r"\bcase report\b|\bcase series\b", re.I)),
    (StudyType.ANIMAL, re.compile(
        r"\b(?:in )?(?:mice|mouse|rat|rats|murine|rodent|zebrafish|porcine|canine|rabbit)s?\b", re.I)),
    (StudyType.IN_VITRO, re.compile(r"\bin vitro\b|\bcell line|\bcultured (?:cells|myotubes)", re.I)),
    (StudyType.NARRATIVE_REVIEW, re.compile(r"\bnarrative review\b|\ba review\b|\breview of the literature\b", re.I)),
]

# Designs a title can name outright. "In a cohort of athletes" doesn't: trials
# say that too.
_TITLE_DESIGNS: list[tuple[StudyType, re.Pattern]] = [
    (StudyType.CASE_CONTROL, re.compile(r"\bcase[- ]control (?:study|analysis)\b", re.I)),
    (StudyType.COHORT, re.compile(
        r"\bcohort (?:study|analysis)\b|\bretrospective (?:cohort|study|analysis|review)\b", re.I)),
    (StudyType.CROSS_SECTIONAL, re.compile(r"\bcross-?sectional (?:study|analysis|survey)\b", re.I)),
    (StudyType.CASE_REPORT, re.compile(r"\bcase (?:report|series)\b", re.I)),
]
_TRIAL_IN_TITLE = re.compile(r"\brandomi[sz]ed\b|\btrials?\b|\bRCTs?\b", re.I)


def _not_a_trial(title: str) -> StudyType | None:
    """The observational design a title names, if it names one and no trial."""
    if _TRIAL_IN_TITLE.search(title):
        return None
    return next((st for st, pattern in _TITLE_DESIGNS if pattern.search(title)), None)


def classify(title: str = "", abstract: str = "",
             pubmed_publication_types: list[str] | None = None) -> StudyType:
    """Classify a paper's study design. Returns StudyType.UNKNOWN when nothing
    matches — the ranker treats that with a neutral prior."""
    if pubmed_publication_types:
        found = {
            _PUBMED_TYPE_MAP[pt.lower()]
            for pt in pubmed_publication_types
            if pt.lower() in _PUBMED_TYPE_MAP
        }
        for st in _PUBMED_PRIORITY:
            if st not in found:
                continue
            if st is StudyType.NARRATIVE_REVIEW:
                # PubMed files many systematic reviews under plain "Review".
                # A title that names its method is the better witness.
                for named, pattern in _TEXT_PATTERNS[:2]:
                    if pattern.search(title):
                        return named
            return st

    text = f"{title}\n{abstract}"
    for st, pattern in _TEXT_PATTERNS:
        if pattern.search(text):
            if st is StudyType.RCT:
                # An abstract can mention trials that aren't this study, as in
                # "randomized controlled trials are needed".
                return _not_a_trial(title) or st
            return st
    return StudyType.UNKNOWN
