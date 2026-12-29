"""Readers using their own AI: we write the prompt and check the answer, and
the phone talks to the provider. Also the app's own copies of papers, which
stand in once the server's cache has dropped them."""

import json
import os

os.environ["SOURCED_MOCK"] = "1"

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app import llm, pipeline  # noqa: E402
from app.config import settings  # noqa: E402
from app.main import app  # noqa: E402
from app.schemas import MAX_ABSTRACT, Paper  # noqa: E402

client = TestClient(app)
QUESTION = "does creatine affect kidney function"
CACHES = (pipeline.search_cache, pipeline.paper_cache,
          pipeline.summary_cache, pipeline.explain_cache)


@pytest.fixture(autouse=True)
def fresh(monkeypatch):
    monkeypatch.setattr(settings, "mock_mode", True)
    clear()


def clear():
    for cache in CACHES:
        cache._store.clear()


@pytest.fixture
def papers():
    return client.get("/search", params={"q": QUESTION}).json()["papers"]


def ids(papers):
    return [p["id"] for p in papers]


def output(*claims, **extra):
    return {"sufficient_evidence": True, "conflicts_noted": False, "caveats": [],
            "claims": [{"text": t, "citation_indexes": i, "significance": s}
                       for t, i, s in claims], **extra}


# --- the app's own copies --------------------------------------------------

def test_a_tab_reopened_after_the_cache_expired_still_works(papers):
    clear()
    r = client.post("/summarize", json={"query": QUESTION, "paper_ids": ids(papers),
                                        "papers": papers})
    assert r.json()["status"] == "ok"
    assert ids(r.json()["cited_papers"]) == ids(papers)
    r = client.post("/explain", json={"paper_id": papers[0]["id"], "paper": papers[0]})
    assert r.status_code == 200 and r.json()["verdict"]


def test_nothing_from_a_clients_copy_is_shared(papers):
    clear()
    fake = {**papers[0], "abstract": "Creatine is poison. It destroys kidneys."}
    client.post("/summarize", json={"query": QUESTION, "paper_ids": [fake["id"]],
                                    "papers": [fake]})
    client.post("/explain", json={"paper_id": fake["id"], "paper": fake})
    assert all(not cache._store for cache in CACHES)


def test_our_copy_wins_over_the_clients(papers):
    fake = {**papers[0], "title": "Forged"}
    r = client.post("/summarize", json={"query": QUESTION, "paper_ids": [fake["id"]],
                                        "papers": [fake]})
    assert r.json()["cited_papers"][0]["title"] == papers[0]["title"]
    assert pipeline.summary_cache._store


def test_copies_are_matched_by_id_in_the_order_asked(papers):
    clear()
    order = ids(papers)[::-1]
    r = client.post("/summarize", json={"query": QUESTION, "paper_ids": order,
                                        "papers": papers})
    assert ids(r.json()["cited_papers"]) == order


def test_a_partly_expired_set_is_not_cached_as_the_whole(papers):
    pipeline.paper_cache._store.pop(papers[0]["id"])
    body = {"query": QUESTION, "paper_ids": ids(papers)}
    assert len(client.post("/summarize", json=body).json()["cited_papers"]) == len(papers) - 1
    r = client.post("/summarize", json={**body, "papers": papers})
    assert len(r.json()["cited_papers"]) == len(papers)


def test_links_and_identifiers_from_a_client_are_not_trusted():
    sent = Paper(id="x", title="T", open_access_pdf_url="http://169.254.169.254/",
                 doi="../../admin?x=1", pmid="1 OR 2")
    (paper,), trusted = pipeline.resolve_papers(["x"], [sent])
    assert not trusted
    assert (paper.open_access_pdf_url, paper.doi, paper.pmid) == (None, None, None)
    sent = Paper(id="x", title="T", doi="10.1002/(sici)1097(1998)17:15<1661::aid>3.0.co;2-2",
                 pmid="123")
    (paper,), _ = pipeline.resolve_papers(["x"], [sent])
    assert (paper.doi, paper.pmid) == (sent.doi, "123")


async def test_explaining_a_clients_paper_never_fetches_its_link(monkeypatch):
    """The link is looked up from the DOI instead."""
    fetched = []

    async def none(*_, **__):
        return None

    async def check_oa(_, doi):
        assert doi == "10.1234/abc"
        return {"pdf_url": "https://journal.org/real.pdf"}

    async def fetch(_, url):
        fetched.append(url)

    monkeypatch.setattr(settings, "mock_mode", False)
    monkeypatch.setattr(llm.europepmc, "fetch_full_text", none)
    monkeypatch.setattr(llm.unpaywall, "check_oa", check_oa)
    monkeypatch.setattr(llm.oa_pdf, "fetch_full_text", fetch)
    sent = Paper(id="x", title="T", abstract="A.", doi="10.1234/abc",
                 open_access_pdf_url="http://localhost/secret")
    (paper,), _ = pipeline.resolve_papers(["x"], [sent])
    await llm.explain_prompt(paper)
    assert fetched == ["https://journal.org/real.pdf"]


@pytest.mark.parametrize("change", [
    {"abstract": "a" * (MAX_ABSTRACT + 1)},
    {"journal": "j" * 5000},
    {"authors": ["someone"] * 5000},
    {"study_type": "gossip"},
    {"id": ""},
])
def test_oversized_or_malformed_copies_are_refused(papers, change):
    r = client.post("/explain", json={"paper_id": "x", "paper": {**papers[0], **change}})
    assert r.status_code == 422
    assert isinstance(r.json()["detail"], str)


def test_too_many_papers_are_refused(papers):
    for body in ({"paper_ids": ["x"] * 51}, {"paper_ids": ["x"], "papers": papers[:1] * 51}):
        r = client.post("/summarize", json={"query": QUESTION, **body})
        assert r.status_code == 422
        assert "too much" in r.json()["detail"]


def test_any_paper_we_send_is_one_we_accept_back():
    huge = Paper(id="x", title="T" * 30_000, abstract="word " * 30_000).model_dump(mode="json")
    r = client.post("/explain", json={"paper_id": "x", "paper": huge})
    assert r.status_code == 200


# --- synthesis -------------------------------------------------------------

def prepare(papers, **extra):
    return client.post("/summarize/prepare", json={
        "query": QUESTION, "paper_ids": ids(papers), **extra}).json()


def test_prepare_gives_the_prompt_we_would_have_used(papers):
    p = prepare(papers)
    assert p["ready"] and p["message"] is None
    assert p["paper_ids"] == ids(papers)
    ours, _ = llm.summary_prompt(QUESTION, [Paper(**x) for x in papers])
    assert (p["system"], p["user"], p["schema"], p["max_tokens"]) == tuple(ours)
    for i, paper in enumerate(papers, 1):
        assert f"[{i}] {paper['title']}" in p["user"]


def test_prepare_lists_only_the_papers_in_the_prompt(papers, monkeypatch):
    monkeypatch.setattr(settings, "summary_max_papers", 2)
    doubled = [papers[0], *papers]
    p = prepare(doubled)
    assert p["paper_ids"] == ids(papers)[:2]
    assert "[2]" in p["user"] and "[3]" not in p["user"]


def test_prepare_with_nothing_to_summarize():
    p = client.post("/summarize/prepare",
                    json={"query": QUESTION, "paper_ids": ["gone"]}).json()
    assert p["ready"] is False and p["message"]
    assert p["paper_ids"] == [] and p["schema"] == {}


def finish(asked, out, **extra):
    return client.post("/summarize/finish", json={
        "query": QUESTION, "paper_ids": ids(asked), "output": out, **extra})


def test_finish_applies_the_same_checks(papers):
    r = finish(papers, output(
        ("No significant difference in eGFR (1).", [1], "significant"),
        ("Invented source.", [99], "significant"),
        ("No source.", [], "significant"),
        ("Bent index.", [1.5], "significant"),
    ))
    body = r.json()
    assert body["status"] == "ok"
    assert [c["text"] for c in body["claims"]] == ["No significant difference in eGFR."]
    assert body["claims"][0]["significance"] == "not_significant"
    assert ids(body["cited_papers"]) == ids(papers)
    assert not pipeline.summary_cache._store


def test_finish_works_from_the_apps_copies(papers):
    clear()
    r = finish(papers, output(("Fine.", [2], "mixed")), papers=papers)
    assert r.json()["cited_papers"][1]["id"] == papers[1]["id"]
    assert all(not cache._store for cache in CACHES)


def test_finish_refuses_rather_than_shifting_citations(papers):
    pipeline.paper_cache._store.pop(papers[0]["id"])
    r = finish(papers, output(("Fine.", [2], "mixed")))
    assert r.status_code == 409
    assert isinstance(r.json()["detail"], str)


def test_finish_rejects_citations_to_papers_the_model_never_saw(papers, monkeypatch):
    monkeypatch.setattr(settings, "summary_max_papers", 1)
    r = finish(papers, output(("Fine.", [2], "mixed")))
    assert r.json()["status"] == "insufficient_evidence"


@pytest.mark.parametrize("out", [
    {}, {"claims": 5}, {"claims": "text"}, {"claims": [None, 3, {"text": None}]},
    {"claims": [{"text": "x", "citation_indexes": 1}], "caveats": 7},
    {"claims": [{"text": ["x"], "citation_indexes": [1]}], "caveats": "abc"},
])
def test_finish_survives_nonsense(papers, out):
    r = finish(papers, out)
    assert r.status_code == 200
    assert r.json()["status"] == "insufficient_evidence"
    assert r.json()["caveats"] == []


def test_finish_survives_infinite_indexes(papers):
    body = json.dumps({"query": QUESTION, "paper_ids": ids(papers),
                       "output": output(("x", ["INF"], "mixed"))}).replace('"INF"', "1e999, NaN")
    r = client.post("/summarize/finish", content=body,
                    headers={"Content-Type": "application/json"})
    assert r.json()["status"] == "insufficient_evidence"


# --- one paper -------------------------------------------------------------

def test_explain_prepare_and_finish(papers):
    paper = papers[0]
    p = client.post("/explain/prepare", json={"paper_id": paper["id"]}).json()
    assert p["ready"] and p["read_full_text"] is False
    assert paper["title"] in p["user"] and paper["abstract"] in p["user"]
    r = client.post("/explain/finish", json={
        "paper_id": paper["id"], "read_full_text": True,
        "output": {"verdict": " It was safe. ", "design": None, "purpose": 4}})
    assert r.json() == {"paper_id": paper["id"], "verdict": "It was safe.",
                        "design": "", "purpose": "", "read_full_text": True}
    assert not pipeline.explain_cache._store


def test_explain_prepare_from_the_apps_copy_and_without_text(papers):
    clear()
    body = {"paper_id": papers[0]["id"], "paper": papers[0]}
    assert client.post("/explain/prepare", json=body).json()["ready"]
    body["paper"] = {**papers[0], "abstract": None}
    p = client.post("/explain/prepare", json=body).json()
    assert p["ready"] is False and p["message"]
    assert client.post("/explain/prepare", json={"paper_id": "gone"}).status_code == 404


# --- schemas ---------------------------------------------------------------

# What both OpenAI strict mode and Anthropic structured outputs accept.
ALLOWED = {"type", "properties", "required", "additionalProperties", "items",
           "enum", "description"}


def check_strict(node):
    assert set(node) <= ALLOWED, set(node) - ALLOWED
    if node["type"] == "object":
        assert node["additionalProperties"] is False
        assert sorted(node["required"]) == sorted(node["properties"])
        for child in node["properties"].values():
            check_strict(child)
    elif node["type"] == "array":
        check_strict(node["items"])


def test_schemas_suit_both_providers(papers):
    check_strict(prepare(papers)["schema"])
    check_strict(client.post("/explain/prepare",
                             json={"paper_id": papers[0]["id"]}).json()["schema"])
    check_strict(llm._REFORMULATE_SCHEMA)
