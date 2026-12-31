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


def test_a_title_naming_an_observational_design_beats_trials_in_the_abstract():
    needed = "Randomized controlled trials are needed to confirm this."
    for title, expected in [
        ("Oral minoxidil for hair loss: a retrospective cohort study", StudyType.COHORT),
        ("Statins and falls: a case-control study", StudyType.CASE_CONTROL),
        ("Sleep and caffeine: a cross-sectional survey", StudyType.CROSS_SECTIONAL),
        ("Liver injury after ashwagandha: a case series", StudyType.CASE_REPORT),
    ]:
        assert classify(title, needed) == expected


def test_a_trial_that_mentions_a_cohort_is_still_a_trial():
    abstract = "A double-blind, placebo-controlled trial."
    for title in ["Creatine in a cohort of older adults",
                  "Vitamin D: a cohort study within a randomized trial"]:
        assert classify(title, abstract) == StudyType.RCT
    assert classify("Creatine: a retrospective cohort study", "",
                    ["Randomized Controlled Trial"]) == StudyType.RCT
