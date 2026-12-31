"""Search terms for the phone, which does the searching itself."""

import os

os.environ["SOURCED_MOCK"] = "1"

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app import llm, main  # noqa: E402
from app.config import settings  # noqa: E402
from app.providers import LLMRateLimited, LLMUnavailable  # noqa: E402

client = TestClient(main.app, raise_server_exceptions=False)


@pytest.fixture(autouse=True)
def mock_mode(monkeypatch):
    monkeypatch.setattr(settings, "mock_mode", True)


def ask(question):
    return client.post("/terms", json={"question": question})


def test_terms_for_a_question():
    r = ask("  does creatine affect\n kidney function ")
    assert r.status_code == 200
    body = r.json()
    assert set(body) == {"queries", "broadened", "concepts"}
    assert body["queries"][0] == "creatine kidney function"
    assert body["broadened"] == "kidney function"
    assert [names[0] for names in body["concepts"]] == ["creatine", "kidney function"]


@pytest.mark.parametrize("question", ["", "ab", "???", "\x00\x00\x00", "a" * 301])
def test_a_bad_question_gets_the_same_answer_as_from_search(question):
    r = ask(question)
    search = client.get("/search", params={"q": question})
    assert r.status_code == search.status_code == 422
    assert r.json() == search.json()


@pytest.mark.parametrize("body", [{}, {"question": None}, {"question": ["a"]}, []])
def test_an_unreadable_request_gets_a_sentence(body):
    r = client.post("/terms", json=body)
    assert r.status_code == 422
    assert r.json()["detail"].endswith(".")


def test_the_models_terms_are_passed_on(monkeypatch):
    async def model(**_):
        return {"queries": ["minoxidil alopecia"], "broadened_query": "hair loss",
                "concepts": [{"term": "Minoxidil", "aliases": ["Rogaine"]}]}
    monkeypatch.setattr(settings, "mock_mode", False)
    monkeypatch.setattr(llm, "complete_json", model)
    assert ask("does minoxydyl work").json() == {
        "queries": ["minoxidil alopecia"], "broadened": "hair loss",
        "concepts": [["minoxidil", "rogaine"]]}


@pytest.mark.parametrize("error", [LLMUnavailable("down"), LLMRateLimited(9)])
def test_terms_without_a_model(monkeypatch, error):
    async def model(**_):
        raise error
    monkeypatch.setattr(settings, "mock_mode", False)
    monkeypatch.setattr(llm, "complete_json", model)
    r = ask("does creatine affect kidney function")
    assert r.status_code == 200
    assert r.json()["queries"][0] == "creatine kidney function"
