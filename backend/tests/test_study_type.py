from app.ranking import StudyType
from app.study_type import classify


def test_pubmed_type_wins_and_prioritized():
    # Meta-analysis should win over a co-present Review type.
    st = classify("Some title", "some abstract",
                  ["Journal Article", "Review", "Meta-Analysis"])
    assert st == StudyType.META_ANALYSIS


def test_title_naming_its_method_beats_plain_review_tag():
    assert classify("Creatine in adolescents: a systematic review", "",
                    ["Journal Article", "Review"]) == StudyType.SYSTEMATIC_REVIEW
    # The abstract doesn't count: narrative reviews cite systematic ones.
    assert classify("Creatine: an overview", "We discuss a systematic review.",
                    ["Review"]) == StudyType.NARRATIVE_REVIEW


def test_rct_from_publication_type():
    assert classify("t", "a", ["Randomized Controlled Trial"]) == StudyType.RCT


def test_heuristic_meta_analysis_from_title():
    assert classify("A meta-analysis of protein timing", "") == StudyType.META_ANALYSIS


def test_heuristic_rct_from_abstract():
    st = classify("Protein and strength",
                  "In this double-blind, placebo-controlled trial we ...")
    assert st == StudyType.RCT


def test_heuristic_animal():
    assert classify("Effect of X in mice", "We studied mice ...") == StudyType.ANIMAL


def test_heuristic_in_vitro():
    assert classify("X in cultured myotubes", "in vitro analysis") == StudyType.IN_VITRO


def test_unknown_when_nothing_matches():
    assert classify("A general commentary", "no design keywords here") == StudyType.UNKNOWN
