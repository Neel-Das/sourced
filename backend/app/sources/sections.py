"""Shared section selection for full-text sources.

Europe PMC hands us tagged XML and an open-access PDF hands us a wall of
text, but the judgement applied to both is the same: keep the parts where a
paper reports its own work, drop the parts that are mostly other people's,
and fit what is left into a budget.

Keeping that judgement in one place matters because it is the thing that
decides what the model is allowed to read. If the two paths drifted, a
paper's summary would depend on which source happened to answer first.
"""

from __future__ import annotations

import re

# Section titles worth reading, most valuable first. A paper states its
# finding in the conclusion and supports it in the results; methods is what
# the design section is restated from. Introduction and the reference list are
# skipped — they are mostly citations of other studies, and including them
# invites a summary built from a paper's background rather than its own
# contribution.
SECTION_PRIORITY = (
    ("conclusion", 1),
    ("discussion", 2),
    ("results", 3),
    ("findings", 3),
    ("method", 4),
    ("materials", 4),
    ("design", 4),
    ("participants", 4),
    ("intervention", 4),
)

SKIP_SECTIONS = ("reference", "acknowledg", "funding", "conflict",
                 "competing interest", "supplementary", "author contribution",
                 "abbreviation", "ethics")


def section_rank(title: str) -> int | None:
    """Priority for a section title, or None to skip it entirely."""
    low = title.lower().strip()
    if any(s in low for s in SKIP_SECTIONS):
        return None
    for keyword, rank in SECTION_PRIORITY:
        if keyword in low:
            return rank
    return None


def assemble(sections: list[tuple[int, str, str]], max_chars: int) -> str:
    """Pack the highest-priority sections into a budget.

    Sections are chosen by priority but emitted in document order, so the text
    still reads as a paper rather than as a conclusion followed by its methods.
    """
    chosen: list[tuple[int, str, str]] = []
    used = 0
    for index in sorted(range(len(sections)), key=lambda i: (sections[i][0], i)):
        _, title, text = sections[index]
        cost = len(title) + len(text) + 4
        if used + cost > max_chars:
            # Truncate the first section that overflows, then stop: a partial
            # conclusion beats dropping it for a shorter methods section.
            remaining = max_chars - used - len(title) - 4
            if remaining > 300:
                chosen.append((index, title, text[:remaining].rsplit(" ", 1)[0] + "…"))
            break
        chosen.append((index, title, text))
        used += cost
    chosen.sort(key=lambda c: c[0])
    return "\n\n".join(f"{title}: {text}" for _, title, text in chosen)


_HYPHEN_BREAK = re.compile(r"(\w+?)\s*-\s*\n\s*(\w+)")
_SOFT_HYPHEN = re.compile(r"(\w+?)-[ \t]+(\w+)")

# Words that genuinely take a hyphen in a study description. A line break
# inside "double-blind" is indistinguishable from one inside "anthro-pometric"
# by shape alone, and these are precisely the terms the experimental-design
# section is built from — losing the hyphen there costs more than leaving a
# rare compound joined.
_COMPOUND_PREFIXES = frozenset({
    "double", "single", "triple", "placebo", "cross", "self", "non", "pre",
    "post", "long", "short", "high", "low", "well", "open", "randomized",
    "randomised", "blinded", "sham", "follow", "within", "between", "age",
    "sex", "dose", "time", "co", "re", "semi", "multi", "inter", "intra",
})


def _rejoin(match: re.Match) -> str:
    head, tail = match.group(1), match.group(2)
    # Only ordinary continuations are joined; a fragment starting uppercase is
    # usually a new sentence or a proper noun that happened to follow a dash.
    if not tail[:1].islower():
        return match.group(0)
    last_word = re.split(r"\W", head)[-1].lower()
    if last_word in _COMPOUND_PREFIXES:
        return f"{head}-{tail}"
    return head + tail


def dehyphenate(text: str) -> str:
    """Rejoin words split across a line or column break.

    PDF extraction preserves typesetting hyphens, so a two-column layout
    yields "anthro- pometric" and "het - erogeneous". Left alone these reach
    the model as unknown tokens in the middle of the sentence that states the
    finding.

    Only applied to PDF-derived text. Europe PMC's XML has no line breaks to
    repair, and running this over it would damage real compounds for nothing.
    """
    text = _HYPHEN_BREAK.sub(_rejoin, text)
    return _SOFT_HYPHEN.sub(_rejoin, text)
