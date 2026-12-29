"""A throttled model hands over to the fallback instead of making people wait."""

import os

os.environ["SOURCED_MOCK"] = "1"

import asyncio  # noqa: E402

import pytest  # noqa: E402

from app import providers  # noqa: E402
from app.providers import LLMRateLimited, LLMUnavailable  # noqa: E402


@pytest.fixture
def models(monkeypatch):
    """Scripted outcomes per model; returns the order they were asked in."""
    monkeypatch.setattr(providers.settings, "llm_model", "main")
    monkeypatch.setattr(providers.settings, "llm_fallback_model", "spare")
    asked, outcomes = [], {}

    async def request(model, *_):
        asked.append(model)
        if isinstance(outcomes[model], Exception):
            raise outcomes[model]
        return outcomes[model]

    monkeypatch.setattr(providers, "_openai_request", request)
    return asked, outcomes


def ask():
    return asyncio.run(providers._openai_compatible("s", "u", {}, 10))


def test_main_model_answers_when_it_can(models):
    asked, outcomes = models
    outcomes["main"] = {"from": "main"}
    assert ask() == {"from": "main"}
    assert asked == ["main"]


def test_throttled_model_falls_back(models):
    asked, outcomes = models
    outcomes.update(main=LLMRateLimited(9), spare={"from": "spare"})
    assert ask() == {"from": "spare"}
    assert asked == ["main", "spare"]


def test_broken_fallback_still_reports_the_wait(models):
    _, outcomes = models
    outcomes.update(main=LLMRateLimited(9), spare=LLMUnavailable("gone"))
    with pytest.raises(LLMRateLimited) as e:
        ask()
    assert e.value.retry_after == 9


def test_other_failures_do_not_fall_back(models):
    asked, outcomes = models
    outcomes["main"] = LLMUnavailable("bad key")
    with pytest.raises(LLMUnavailable):
        ask()
    assert asked == ["main"]
