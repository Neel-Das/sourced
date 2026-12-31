"""Significance labels, checked against the claim's own words and numbers."""

import time

import pytest

from app.llm import _infer_significance, validate_summary

SEEN = ("A 2019 systematic review and meta‑analysis of 15 studies found that creatine "
        "supplementation did not significantly alter serum creatinine levels (standardized mean "
        "difference = 0.48, 95 % CI 0.24‑0.73, p = .001).")
TAGS = ["significant", "not_significant", "mixed", "not_reported"]


def check(text, tag, caveats=()):
    _, claims, _, out = validate_summary(
        {"claims": [{"text": text, "citation_indexes": [1], "significance": tag}],
         "caveats": list(caveats)}, 1)
    return claims[0].significance, out


@pytest.mark.parametrize("tag", TAGS)
@pytest.mark.parametrize("text", [
    SEEN,
    "Creatine did not significantly alter creatinine (SMD = 0.48; 95% CI 0.24-0.73; p = 0.001) "
    "and plasma urea (SMD = 1.10, p = 0.004), indicating no renal damage.",
    "There was no significant difference in lean mass (p < 0.01).",
    "Creatine had no effect on sprint time (P=0.03).",
    "Strength changed little (p = 0.002), which was not statistically significant.",
    "There was no significant change in creatinine, although p = 0.001.",
    "Sleep did not significantly change A (p = 0.4) or B (p = 0.01).",
    "Creatine did not alter plasma urea values (SMD = 1.10, 95% CI 0.34-1.85, P = .004, I2 = 28%).",
    "Magnesium significantly improved sleep quality (p = 0.34).",
    "A statistically significant reduction in pain was seen (p > 0.05).",
])
def test_wording_against_numbers_takes_no_side(text, tag):
    label, caveats = check(text, tag)
    assert label == "not_reported"
    assert len(caveats) == 1 and "disagree" in caveats[0] and "Check the paper" in caveats[0]


def test_the_caveat_survives_the_cap_and_is_said_once():
    data = {"claims": [
        {"text": SEEN, "citation_indexes": [1], "significance": "not_significant"},
        {"text": "Urea did not significantly rise (p = 0.004).", "citation_indexes": [2],
         "significance": "significant"}],
        "caveats": [f"Limitation {i}." for i in range(20)]}
    _, _, _, caveats = validate_summary(data, 2)
    assert len(caveats) == 8
    assert sum("disagree" in c for c in caveats) == 1
    assert "A 2019 systematic review" in caveats[0] and "Urea did not" in caveats[0]


@pytest.mark.parametrize("tag", ["significant", "not_significant", "not_reported"])
@pytest.mark.parametrize("p", [
    "p = 0.03", "p = 0.001", "p = .001", "P=0.03", "p<0.05", "p ≤ 0.05", "p < 0.006",
    "p-value of 0.02", "p-value 0.02", "P value was 0.02", "p\u202f=\u202f.002", "p\u00a0<\u00a00.01",
    "p\u2009=\u20090.03", "𝑝 = 0.03", "p ＜ 0.05", "p &lt; 0.05", "p = 0·03", "p less than 0.05",
    "p = 1.2 × 10⁻⁵", "p <= 0.01", "all ps < .05",
])
def test_a_p_value_under_the_bar_is_significant(p, tag):
    assert check(f"Creatine raised lean mass by 1.1 kg ({p}).", tag) == ("significant", [])


@pytest.mark.parametrize("tag", TAGS)
@pytest.mark.parametrize("p", [
    "p > 0.05", "p>0.05", "p = 0.34", "P = .06", "p-value of 0.572", "p ≥ 0.05", "p\u202f=\u202f0.08",
    "p = 0.051", "p greater than 0.05",
])
def test_a_p_value_over_the_bar_is_not(p, tag):
    assert check(f"Breakfast protein led to a trend toward greater lean mass ({p}).", tag) \
        == ("not_significant", [])


@pytest.mark.parametrize("tag", TAGS)
@pytest.mark.parametrize("text", [
    # Exactly at the bar, or a number that doesn't place the result.
    "Lean mass was greater with whey (p = 0.05).",
    "Lean mass was greater with whey (p < 0.1).",
    "Lean mass was greater with whey (p > 0.01).",
    # Another bar.
    "Lean mass was greater with whey (p = 0.03; Bonferroni threshold 0.01).",
    "Lean mass was compared between groups, with significance set at p < 0.05.",
    # Tests of something else.
    "The effect differed by age (p for interaction = 0.02).",
    "Trials disagreed with each other (I² = 82%, p < 0.001).",
    "Heterogeneity was high (p < 0.001).",
    "Lean mass was greater in men (p-interaction = 0.40).",
    "Whey was non-inferior to casein (p = 0.01).",
    "There was no significant heterogeneity among trials (p = 0.44).",
    "There were no significant differences between groups at baseline (p = 0.61).",
    # Which number goes with which result is a guess.
    "Lean mass and strength were compared (p = 0.01 and 0.34, respectively).",
    # Intervals are not read.
    "Creatinine was 0.13 mg/dL above control (95% CI 0.07-0.18).",
    # Not statistical verdicts.
    "Protein may significantly improve recovery.",
    "The change was not clinically significant.",
    "It remains unclear whether magnesium significantly improves sleep.",
    "Weight did not rise as much as with placebo (p = 0.01).",
])
def test_unsettled_text_keeps_the_models_label(text, tag):
    assert check(text, tag) == (tag, [])


@pytest.mark.parametrize("tag", TAGS)
@pytest.mark.parametrize("text", [
    "Strength rose (p = 0.01) but lean mass did not differ (p = 0.40).",
    "Creatine did not significantly alter weight, but strength improved (p = 0.01).",
    "While creatine did not significantly alter weight, it raised strength (p = 0.01).",
    "Creatine did not significantly alter weight, and increased strength (p = 0.01).",
    "Creatine significantly raised creatinine with no significant change in GFR (p = 0.06).",
    "Creatine significantly improved strength (p = 0.01) and power (p = 0.30).",
    "The reduction was significant in women (p = 0.01) but not in men.",
    "Fasting reduced body weight significantly, but showed no significant benefit on glucose.",
    "A significant fall in GFR estimated from creatinine (MD = ‑10.75 mL/min; 95 % CI ‑17.48 to "
    "‑4.02; p = .002) but no significant change when measured by Cr‑EDTA (MD = 5.89; p = .06).",
])
def test_an_effect_on_one_outcome_only_is_mixed(text, tag):
    assert check(text, tag) == ("mixed", [])


@pytest.mark.parametrize("text, tag, want", [
    ("Creatine does not significantly alter serum creatinine.", "significant", "not_significant"),
    ("No significant difference in eGFR (p=0.34).", "significant", "not_significant"),
    ("Creatine significantly increased lean mass.", "not_significant", "significant"),
    ("Not only did it help, it significantly improved sleep (p = 0.01).", "significant", "significant"),
    # An effect given without a test, next to a stated null: the model decides
    # the first half and the text the second.
    ("Creatinine rose 0.13 mg/dL without any significant change in eGFR.", "significant", "mixed"),
    ("Creatinine rose 0.13 mg/dL without any significant change in eGFR.", "mixed", "mixed"),
    ("The review observed a modest rise in creatinine (95 % CI 0.07‑0.18) without any significant "
     "change in eGFR (95 % CI ‑15.00‑4.60).", "mixed", "mixed"),
    ("The drop was statistically significant (p = 0.01) but not clinically meaningful.",
     "significant", "significant"),
    ("Creatine did not change GFR.", "not_reported", "not_reported"),
    ("Some trials found no effect on sleep.", "mixed", "mixed"),
    ("Pain fell (p < 0.01) with no significant heterogeneity (p = 0.5).", "significant", "significant"),
])
def test_wording(text, tag, want):
    assert check(text, tag) == (want, [])


@pytest.mark.parametrize("text, want", [
    ("Creatine raised creatinine (p = 0.03)", "significant"),
    ("Creatine raised creatinine (p = 0.001)", "significant"),
    ("Creatine raised creatinine (p = 0.34)", "not_significant"),
    (SEEN, "not_reported"),
])
def test_the_offline_summary_reads_numbers_the_same_way(text, want):
    assert _infer_significance(text) == want


@pytest.mark.parametrize("piece", ["(", "[", "p = ", "no ", "but ", "p = 0.01 (", "9", ", and no ",
                                   "p=1e-9", "significant ", "\u2014"])
def test_hostile_text_is_read_quickly(piece):
    # Answers written by a reader's own AI arrive from the phone unbounded.
    start = time.perf_counter()
    for size in (2_900, 200_000):
        check("p = 1 x 10-" + piece * ((size - 11) // len(piece)), "mixed")
    assert time.perf_counter() - start < 2


# --- a claim that leaves out its p-value ------------------------------------

ABSTRACT = ("We reviewed 15 studies. Creatine supplementation did not significantly alter serum creatinine "
            "levels (SMD = 0.48, 95% CI 0.24-0.73, p = .001). Plasma urea did not change (p = 0.40). "
            "Lean mass significantly increased (p = 0.003). Creatine does not significantly alter creatinine.")


def against(text, tag, abstract=ABSTRACT):
    from app.schemas import Paper
    paper = Paper(id="1", title="T", abstract=abstract)
    _, claims, _, out = validate_summary(
        {"claims": [{"text": text, "citation_indexes": [1], "significance": tag}], "caveats": []},
        1, [paper])
    return claims[0].significance, out


@pytest.mark.parametrize("tag", TAGS)
@pytest.mark.parametrize("text", [
    "Creatine supplementation did not significantly alter serum creatinine levels.",
    "A review of 15 studies found creatine did not significantly alter serum creatinine (SMD 0.48).",
    "Creatine had no significant effect on creatinine.",
])
def test_an_omitted_p_value_is_found_in_the_abstract(text, tag):
    label, caveats = against(text, tag)
    assert label == "not_reported"
    assert len(caveats) == 1 and "abstract" in caveats[0]


@pytest.mark.parametrize("text,tag,abstract", [
    ("Creatine did not significantly change plasma urea.", "not_significant", ABSTRACT),
    ("Creatine significantly increased lean mass.", "significant", ABSTRACT),
    # Another outcome's p-value says nothing about this one.
    ("Creatine did not significantly alter cystatin C.", "not_significant", ABSTRACT),
    # Changed early but not late: the late p-value backs the claim.
    ("Creatine did not significantly alter creatinine.", "not_significant",
     "Creatine raised creatinine at 5 days (p = 0.01) but not at 12 weeks (p = 0.40)."),
    ("Creatine did not significantly alter creatinine.", "not_significant", ""),
])
def test_an_abstract_that_agrees_or_is_silent_changes_nothing(text, tag, abstract):
    assert against(text, tag, abstract) == (tag, [])


def test_a_result_called_significant_against_the_abstract():
    assert against("Magnesium significantly improved sleep quality.", "significant",
                   "Magnesium improved sleep quality, but not significantly (p = 0.34).")[0] == "not_reported"
