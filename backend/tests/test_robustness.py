"""Odd input and failing upstreams. The app shows `detail` as it is, so every
error has to be a sentence, never a list or a stack trace."""

import os

os.environ["SOURCED_MOCK"] = "1"

import anthropic  # noqa: E402
import httpx  # noqa: E402
import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app import llm, main, pipeline, providers  # noqa: E402
from app.cache import TTLCache  # noqa: E402
from app.config import settings  # noqa: E402
from app.providers import LLMRateLimited, LLMUnavailable  # noqa: E402
from app.schemas import Paper  # noqa: E402

client = TestClient(main.app, raise_server_exceptions=False)


@pytest.fixture(autouse=True)
def fresh(monkeypatch):
    monkeypatch.setattr(settings, "mock_mode", True)
    for cache in (pipeline.search_cache, pipeline.paper_cache,
                  pipeline.summary_cache, pipeline.explain_cache):
        cache._store.clear()


def sentence(response, status):
    assert response.status_code == status
    detail = response.json()["detail"]
    assert isinstance(detail, str) and detail.endswith(".")
    return detail


# --- questions -------------------------------------------------------------

@pytest.mark.parametrize("q", ["", "ab", "   ", " a ", "???", "!!! ...", "🏋️🏋️🏋️", "\x00\x00\x00\x00"])
def test_nothing_to_search_for(q):
    assert "few words" in sentence(client.get("/search", params={"q": q}), 422)


def test_question_length_is_measured_after_tidying():
    assert "300" in sentence(client.get("/search", params={"q": "a" * 301}), 422)
    assert client.get("/search", params={"q": "a" * 300}).status_code == 200
    r = client.get("/search", params={"q": "  creatine \n\t kidney" + " " * 400})
    assert r.json()["query"] == "creatine kidney"


@pytest.mark.parametrize("q", ["肌酸会伤肾吗", "هل الكرياتين آمن", "créatine et reins",
                               "p < 0.05 & <b>creatine</b>", "' OR 1=1 --", "creatine 💊 kidney"])
def test_any_language_or_symbol_is_answered(q):
    r = client.get("/search", params={"q": q})
    assert r.status_code == 200
    assert r.json()["query"] == q


def test_a_cached_search_keeps_the_readers_wording():
    client.get("/search", params={"q": "creatine kidney"})
    assert client.get("/search", params={"q": "Creatine Kidney"}).json()["query"] == "Creatine Kidney"


def test_accents_do_not_split_words():
    assert llm._heuristic_reformulate("Sjögren fatigue")[0][0] == "sjogren fatigue"
    assert pipeline._topical_overlap(Paper(id="1", title="Fatigue in Sjögren disease"),
                                     [["sjogren"], ["fatigue"]]) == 1.0


def test_comparisons_in_an_abstract_are_not_mistaken_for_markup():
    text = "Better (p < 0.05) in <i>adults</i> (n > 100) &lt;sub&gt;2&lt;/sub&gt;"
    assert Paper(id="1", title="T", abstract=text).abstract == \
        "Better (p < 0.05) in adults (n > 100) 2"


# --- malformed requests ----------------------------------------------------

@pytest.mark.parametrize("path", ["/summarize", "/summarize/prepare", "/summarize/finish",
                                  "/explain", "/explain/prepare", "/explain/finish"])
@pytest.mark.parametrize("body", [b"", b"{", b"[]", b"null", b"{}", b"\xff\xfe",
                                  b'{"query": 5, "paper_ids": "x", "paper_id": []}'])
def test_malformed_bodies(path, body):
    sentence(client.post(path, content=body, headers={"Content-Type": "application/json"}), 422)


def test_other_errors_are_sentences_too():
    sentence(client.get("/search"), 422)
    sentence(client.post("/summarize", json={"query": "???", "paper_ids": ["x"]}), 422)
    sentence(client.post("/summarize", json={"query": "creatine", "paper_ids": []}), 422)
    sentence(client.post("/explain", content=b" " * (main.MAX_BODY_BYTES + 1)), 413)
    assert isinstance(client.get("/nope").json()["detail"], str)
    assert isinstance(client.get("/summarize").json()["detail"], str)


def test_a_surprise_is_still_a_sentence(monkeypatch):
    async def broken(_):
        raise KeyError("surprise")
    monkeypatch.setattr(pipeline, "run_search", broken)
    assert "surprise" not in sentence(client.get("/search", params={"q": "creatine"}), 500)


# --- the model failing -----------------------------------------------------

@pytest.mark.parametrize("path", ["/summarize", "/explain"])
def test_model_failures(monkeypatch, path):
    paper = Paper(id="x", title="T", abstract="A finding.")
    pipeline.paper_cache.set("x", paper)
    monkeypatch.setattr(settings, "mock_mode", False)
    body = {"query": "creatine", "paper_ids": ["x"], "paper_id": "x"}

    def fail_with(error):
        async def complete(**_):
            raise error
        monkeypatch.setattr(llm, "complete_json", complete)

    fail_with(LLMRateLimited(7))
    r = client.post(path, json=body)
    sentence(r, 429)
    assert r.headers["retry-after"] == "7"

    fail_with(LLMUnavailable("http://internal:1 has no model 'm'. Set SOURCED_LLM_MODEL"))
    detail = sentence(client.post(path, json=body), 503)
    assert "SOURCED" not in detail and "http" not in detail


@pytest.mark.parametrize("reply", ["[]", "3", "null", "", "sorry", '{"a": '])
def test_answers_that_are_not_an_object(reply):
    with pytest.raises(LLMUnavailable):
        providers._parse(reply)


async def test_an_unexpected_reply_shape_is_unavailable(monkeypatch):
    real = httpx.AsyncClient
    monkeypatch.setattr(settings, "llm_base_url", "http://model")
    for reply in ({}, {"choices": []}, {"choices": [{"message": None}]}, []):
        monkeypatch.setattr(providers.httpx, "AsyncClient", lambda **_: real(
            transport=httpx.MockTransport(lambda _: httpx.Response(200, json=reply))))
        for ask in (providers._ollama, providers._openai_compatible):
            with pytest.raises(LLMUnavailable):
                await ask("s", "u", {}, 10)


async def test_a_timeout_is_not_tried_again(monkeypatch):
    real, calls = httpx.AsyncClient, []

    def slow(request):
        calls.append(request)
        raise httpx.ReadTimeout("slow")

    monkeypatch.setattr(settings, "llm_base_url", "http://model")
    monkeypatch.setattr(providers.httpx, "AsyncClient",
                        lambda **_: real(transport=httpx.MockTransport(slow)))
    with pytest.raises(LLMUnavailable):
        await providers._openai_compatible("s", "u", {}, 10)
    assert len(calls) == 1


@pytest.mark.parametrize("status, expected", [(429, LLMRateLimited), (500, LLMUnavailable),
                                              (401, LLMUnavailable)])
async def test_anthropic_errors_are_translated(monkeypatch, status, expected):
    real = anthropic.AsyncAnthropic

    def stubbed(api_key):
        return real(api_key=api_key, max_retries=0, http_client=httpx.AsyncClient(
            transport=httpx.MockTransport(lambda _: httpx.Response(
                status, json={"error": {"message": "no"}}, headers={"Retry-After": "9"}))))

    monkeypatch.setattr(settings, "anthropic_api_key", "test")
    monkeypatch.setattr(anthropic, "AsyncAnthropic", stubbed)
    with pytest.raises(expected) as e:
        await providers._anthropic("s", "u", {}, 10)
    if status == 429:
        assert e.value.retry_after == 9


# --- the databases failing -------------------------------------------------

@pytest.fixture
def sources(monkeypatch):
    """Live search with scripted sources. Set a value to an exception to fail."""
    answers = {"pubmed": [], "openalex": [], "s2": []}

    def source(name):
        async def search(*_, **__):
            if isinstance(answers[name], Exception):
                raise answers[name]
            return [p.model_copy() for p in answers[name]]
        return search

    async def reformulate(question):
        return [question], "", [["creatine"]]

    async def nothing(*_, **__):
        raise ValueError("not JSON")

    monkeypatch.setattr(settings, "mock_mode", False)
    monkeypatch.setattr(pipeline, "reformulate_query", reformulate)
    monkeypatch.setattr(pipeline.pubmed, "search", source("pubmed"))
    monkeypatch.setattr(pipeline.openalex, "search", source("openalex"))
    monkeypatch.setattr(pipeline.semantic_scholar, "search", source("s2"))
    monkeypatch.setattr(pipeline.openalex, "enrich_by_dois", nothing)
    monkeypatch.setattr(pipeline.semantic_scholar, "fetch_abstracts_by_doi", nothing)
    monkeypatch.setattr(pipeline.pubmed, "fetch_by_pmids", nothing)
    monkeypatch.setattr(pipeline.unpaywall, "check_oa", nothing)
    return answers


def search():
    return client.get("/search", params={"q": "creatine"})


def test_databases_down(sources):
    sources.update(pubmed=httpx.ConnectError("x"), openalex=httpx.ConnectError("x"))
    sentence(search(), 503)


def test_an_outage_is_not_reported_as_no_research(sources):
    sources["pubmed"] = httpx.ConnectError("x")
    sentence(search(), 503)
    sources["pubmed"] = []
    assert search().json()["status"] == "no_results"


def test_no_results_during_a_partial_outage_is_not_kept(sources):
    sources.update(pubmed=httpx.ConnectError("x"),
                   openalex=[Paper(id="1", title="Creatine")])
    assert search().json()["status"] == "no_results"
    assert not pipeline.search_cache._store


def test_failed_extras_do_not_cost_the_results(sources):
    sources["pubmed"] = [
        Paper(id=str(i), title=f"Creatine trial {i}", doi=f"10.1234/{i}", pmid=str(i),
              year=2020, study_type="rct") for i in range(3)]
    sources["s2"] = ValueError("not JSON")
    r = search()
    assert r.json()["status"] == "ok" and len(r.json()["papers"]) == 3


# --- caches ----------------------------------------------------------------

def test_a_question_cannot_be_worded_into_anothers_synthesis():
    key = pipeline.summary_cache_key
    assert key("q", ["pmid:1", "pmid:2"]) == key("Q ", ["pmid:2", "pmid:1"])
    assert key("q", ["pmid:1", "pmid:2"]) != key("q|pmid:1", ["pmid:2"])


def test_old_answers_are_dropped_without_being_asked_for():
    cache = TTLCache(ttl_seconds=-1)
    cache.set("a", 1)
    cache.set("b", 2)
    assert list(cache._store) == ["b"]


def test_a_preview_leaves_out_the_abstracts_heading():
    from app.pipeline import _first_sentence
    for abstract, preview in [
        ("BackgroundThe global market grew. More.", "The global market grew."),
        ("Background The global market grew. More.", "The global market grew."),
        ("OBJECTIVE: To test it. More.", "To test it."),
        ("Objectives. To test it. More.", "To test it."),
        ("Aims to help people. More.", "Aims to help people."),
        ("Background noise harms sleep. More.", "Background noise harms sleep."),
    ]:
        assert _first_sentence(abstract) == preview


def test_keys_stay_out_of_the_log():
    import logging
    from app.main import _HideSecrets
    record = logging.LogRecord("x", logging.WARNING, "", 0, "source failed: %s",
                               ("500 for 'https://a.test/?db=pubmed&api_key=abc123&email=a@b.co'",), None)
    assert _HideSecrets().filter(record)
    assert record.getMessage() == \
        "source failed: 500 for 'https://a.test/?db=pubmed&api_key=hidden&email=hidden'"
