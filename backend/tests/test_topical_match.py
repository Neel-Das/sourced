"""Relevance gating: do we recognise that a paper is about what was asked?

These guard a failure that is invisible from the outside — retrieval returns
the right papers, the relevance gate scores them all zero, and the API reports
"no results" for a search that worked. It happened because retrieval and
scoring used different vocabulary: the reformulator corrected a misspelling
for the database query, then the pipeline scored the results against the
user's original typo.
"""

import os

os.environ["SOURCED_MOCK"] = "1"

from app.llm import _parse_concepts  # noqa: E402
import pytest  # noqa: E402

from app import pipeline  # noqa: E402
from app.pipeline import (  # noqa: E402
    _concepts_for,
    _topical_overlap,
    _usable_concepts,
)
from app.schemas import Paper  # noqa: E402


def paper(title: str, abstract: str | None = None) -> Paper:
    return Paper(id=f"test:{hash(title)}", title=title, authors=[],
                 journal="J", year=2020, abstract=abstract)


# --- alias matching --------------------------------------------------------

def test_any_alias_satisfies_its_concept():
    """A paper spelling out an abbreviation is as on-topic as one using it."""
    concepts = [["minoxidil"], ["dht", "dihydrotestosterone"]]
    spelled_out = paper("New target for minoxidil",
                        "Minoxidil and dihydrotestosterone in androgenetic alopecia.")
    assert _topical_overlap(spelled_out, concepts) == 1.0


def test_concept_missing_entirely_still_lowers_the_score():
    concepts = [["minoxidil"], ["dht", "dihydrotestosterone"]]
    half = paper("Minoxidil for hair loss", "A review of topical minoxidil.")
    assert _topical_overlap(half, concepts) == 0.5


def test_word_boundaries_survive_alias_groups():
    """creatine/creatinine are different molecules; aliases must not blur them."""
    concepts = [["creatine", "creatine monohydrate"]]
    creatinine_only = paper("Serum creatinine as a marker of renal injury",
                            "Creatinine clearance was measured.")
    assert _topical_overlap(creatinine_only, concepts) == 0.0


# --- the self-correcting floor --------------------------------------------

def test_concept_no_paper_mentions_is_dropped():
    """A term the literature never uses carries no ranking signal.

    It cannot separate good papers from bad ones — it lowers every score by
    the same amount — so keeping it only pushes the whole pool under the
    floor. This is what a misspelling looks like from inside the pipeline.
    """
    pool = [paper("Minoxidil and androgenetic alopecia",
                  "Topical minoxidil was compared with placebo."),
            paper("Minoxidil delivery systems", "A review.")]
    usable = _usable_concepts([["minoxydyl"], ["minoxidil"]], pool)
    assert usable == [["minoxidil"]]


def test_a_dropped_concept_does_not_loosen_the_survivors():
    pool = [paper("Minoxidil and alopecia", "Topical minoxidil."),
            paper("Finasteride and alopecia", "Oral finasteride.")]
    usable = _usable_concepts([["minoxydyl"], ["minoxidil"]], pool)
    # The surviving concept is still required in full.
    assert _topical_overlap(pool[1], usable) == 0.0


def test_gating_is_disabled_when_nothing_matches_at_all():
    """No topical signal is not the same as zero topical relevance.

    With nothing to measure, the quality floor's other two tests decide,
    rather than the pool being rejected on a blank reading.
    """
    pool = [paper("Entirely unrelated work", "On photovoltaics.")]
    assert _usable_concepts([["minoxydyl"]], pool) == []
    assert _topical_overlap(pool[0], []) == 1.0


# --- vocabulary source -----------------------------------------------------

def test_model_concepts_win_over_the_questions_raw_words():
    concepts = _concepts_for("minoxydyl effects with dht",
                             [["minoxidil", "minoxydyl"], ["dht", "dihydrotestosterone"]])
    assert concepts == [["minoxidil", "minoxydyl"], ["dht", "dihydrotestosterone"]]


def test_raw_words_are_used_when_no_model_answered():
    assert _concepts_for("minoxydyl effects with dht", []) == [["minoxydyl"], ["dht"]]


def test_generic_filler_is_stripped_from_model_concepts():
    """Stopwords match almost any clinical paper, so they inflate overlap."""
    assert _concepts_for("x", [["creatine"], ["function", "levels"]]) == [["creatine"]]


# --- parsing the model's output -------------------------------------------

def test_parse_concepts_folds_term_and_aliases_into_one_group():
    parsed = _parse_concepts([{"term": "Minoxidil", "aliases": ["Rogaine", "minoxidil"]}])
    assert parsed == [["minoxidil", "rogaine"]]


def test_parse_concepts_tolerates_junk():
    assert _parse_concepts(None) == []
    assert _parse_concepts(["not an object"]) == []
    assert _parse_concepts([{"term": "a", "aliases": []}]) == []   # too short to match on


# --- questions about nothing ----------------------------------------------

@pytest.mark.parametrize("queries, status", [
    # The model gave up on the words and searched for something of its own.
    (["health"], "no_results"),
    # A spelling only the database understood: its papers still count.
    (["zxmcn"], "ok"),
])
async def test_papers_from_a_stand_in_search_are_not_an_answer(monkeypatch, queries, status):
    async def reformulate(_):
        return queries, "", [["zxmcn"]]

    async def retrieve(*_):
        return [Paper(id=str(i), title=f"One Health outlook {i}", abstract="Global health.",
                      year=2021, study_type="meta_analysis", citation_count=900) for i in range(8)], True

    async def nothing(*_):
        return None

    pipeline.search_cache._store.clear()
    monkeypatch.setattr(pipeline.settings, "mock_mode", False)
    monkeypatch.setattr(pipeline, "reformulate_query", reformulate)
    monkeypatch.setattr(pipeline, "_retrieve", retrieve)
    monkeypatch.setattr(pipeline, "_enrich", nothing)
    assert (await pipeline.run_search("zxmcn")).status == status
    pipeline.search_cache._store.clear()
