"""Spelling and grammar, checked before a search."""

import os

os.environ["SOURCED_MOCK"] = "1"

import asyncio  # noqa: E402

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app import llm, main  # noqa: E402
from app.config import settings  # noqa: E402
from app.providers import LLMRateLimited, LLMUnavailable  # noqa: E402

client = TestClient(main.app, raise_server_exceptions=False)
TYPED = "foes zinc help acne"


@pytest.fixture
def model(monkeypatch):
    monkeypatch.setattr(settings, "mock_mode", False)

    def answers(answer):
        async def complete(**_):
            if isinstance(answer, Exception):
                raise answer
            return answer
        monkeypatch.setattr(llm, "complete_json", complete)
    return answers


def check(question=TYPED):
    r = client.post("/proofread", json={"question": question})
    assert r.status_code == 200
    return r.json()["corrected"]


def test_a_mistake_is_put_right(model):
    model({"has_mistake": True, "corrected": " does zinc  help with acne\n"})
    assert check() == "does zinc help with acne"


def test_nothing_wrong_gives_the_question_back_whatever_else_is_said(model):
    model({"has_mistake": False, "corrected": "does zinc cure acne"})
    assert check() == TYPED


@pytest.mark.parametrize("answer", [
    LLMRateLimited(5), LLMUnavailable("down"), {"has_mistake": True},
    {"has_mistake": True, "corrected": ["a"]},
    {"has_mistake": True, "corrected": "Zinc may help with acne. " * 5},
])
def test_no_usable_answer_is_no_correction(model, answer):
    model(answer)
    assert check() is None


def test_a_slow_model_is_not_waited_for(monkeypatch):
    async def complete(**_):
        await asyncio.sleep(5)
    monkeypatch.setattr(settings, "mock_mode", False)
    monkeypatch.setattr(llm, "complete_json", complete)
    monkeypatch.setattr(llm, "_PROOFREAD_SECONDS", 0.05)
    assert check() is None


def test_a_bad_question_is_refused():
    assert client.post("/proofread", json={"question": "a" * 301}).status_code == 422
