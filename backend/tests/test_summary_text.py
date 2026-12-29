from app.llm import _trim_abstract, _validate_summary


def test_paper_numbers_are_removed_but_real_figures_stay():
    data = {"claims": [{"text": "The trial (2) found a 7% drop (95% CI 3-11) over (24) weeks [1, 3].",
                        "citation_indexes": [2], "significance": "significant"}],
            "caveats": ["The meta-analysis (1) pooled mixed trials."]}
    _, claims, _, caveats = _validate_summary(data, 4)
    assert claims[0].text == "The trial found a 7% drop (95% CI 3-11) over (24) weeks."
    assert caveats == ["The meta-analysis pooled mixed trials."]


def test_an_ordinary_abstract_reaches_the_model_whole():
    abstract = "Background. " * 60 + "The rise was 0.72% per 0.1 g/kg. " + "Methods. " * 100
    assert len(abstract) > 1500
    assert _trim_abstract(abstract) == abstract


def test_an_overlong_abstract_keeps_its_results():
    abstract = "Aim. " + "Background. " * 200 + "Results: P = 0.06. " + "Conclusion. " * 100
    trimmed = _trim_abstract(abstract)
    assert len(trimmed) < len(abstract)
    assert trimmed.startswith("Aim.") and "P = 0.06" in trimmed
