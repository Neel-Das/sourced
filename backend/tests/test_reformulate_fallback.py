"""Understanding everyday questions when no model is reachable."""

import os

os.environ["SOURCED_MOCK"] = "1"

import pytest  # noqa: E402

from app.llm import (  # noqa: E402
    _heuristic_concepts,
    _heuristic_reformulate,
    _same_topic,
    _with_literal_query,
    broaden,
)


@pytest.mark.parametrize("question, expected", [
    ("how much protein is optimal muscle growth",
     "protein intake muscle hypertrophy"),
    ("will coffee wreck my sleep", "caffeine sleep"),
    ("Is it OK to lift weights every day?", "resistance training frequency"),
    ("does creatine affect kidney function", "creatine kidney function"),
])
def test_everyday_wording_becomes_search_terms(question, expected):
    assert _heuristic_reformulate(question)[0][0] == expected


def test_longer_phrase_wins_and_is_counted_once():
    concepts, _ = _heuristic_concepts("kidney function and kidney damage")
    assert [c[0] for c in concepts] == ["kidney function"]


def test_unknown_words_are_kept_as_their_own_concept():
    assert ["ashwagandha"] in _heuristic_concepts("does ashwagandha help sleep")[0]


def test_a_question_of_only_filler_still_searches_something():
    assert _heuristic_reformulate("what is it")[0] == ["what is it"]


def test_literal_query_leads_when_every_word_is_known():
    assert _with_literal_query("is it ok to lift weights every day", ["a", "b", "c"]) \
        == ["resistance training frequency", "a", "b"]


def test_literal_query_is_skipped_when_a_word_may_be_misspelled():
    assert _with_literal_query("minoxydyl for hair loss", ["a", "b"]) == ["a", "b"]


# --- broadening ------------------------------------------------------------

def test_a_reworded_question_is_not_offered_as_broader():
    question = "how much protein is optimal muscle growth"
    reworded = "how much protein is optimal for muscle growth"
    assert _same_topic(question, reworded)
    assert broaden(question, reworded) == "protein intake"


def test_a_genuinely_broader_suggestion_is_kept():
    assert broaden("creatine and kidney function in teens",
                   "creatine safety") == "creatine safety"


def test_broadening_repeatedly_always_ends():
    question, seen = "does purple moonlight quinoa cure telekinesis", []
    while question := broaden(question):
        assert question not in seen
        seen.append(question)
    assert 0 < len(seen) < 6
