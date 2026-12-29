"""Build the starter library that ships inside the iOS app.

Gives a fresh install something real to read with no connection. Papers are
chosen by hand below, because everything bundled has to be redistributable:
each one is checked against Europe PMC and refused unless its licence is
CC BY or CC0. Never build this from `fixtures/`, which holds invented records.

Run from `backend/`; it calls the configured model once per question and once
per paper, waits out rate limits, and picks up where it stopped:

    .venv/bin/python -m scripts.build_starter_library
"""

from __future__ import annotations

import asyncio
import json
import os
from datetime import datetime, timezone
from pathlib import Path

os.environ["SOURCED_MOCK"] = "0"

import httpx  # noqa: E402

from app import pipeline  # noqa: E402
from app.llm import SummaryRateLimited, explain_paper, summarize  # noqa: E402
from app.ranking import rank  # noqa: E402
from app.schemas import ExplainResponse, Paper, SearchResponse, SummaryResponse  # noqa: E402
from app.sources import pubmed  # noqa: E402

OUT = Path(__file__).resolve().parents[2] / "ios/Sourced/Resources/StarterLibrary.json"
EUROPE_PMC = "https://www.ebi.ac.uk/europepmc/webservices/rest/search"
LICENCES = {"cc by": "CC BY", "cc0": "CC0"}

QUESTIONS: dict[str, list[str]] = {
    "how much protein is optimal for muscle growth":
        ["36057893", "32321161", "32646013", "28895933", "37571361"],
    "how does caffeine affect sleep quality":
        ["36870101", "39377163", "33633278", "41424818", "39551351"],
    "does creatine affect kidney function":
        ["42507286", "42124755", "28615996", "33557850"],
    "does exercise lower blood pressure":
        ["23525435", "33014449", "27168471", "24004639"],
    "does intermittent fasting help fat loss":
        ["34919135", "37488260", "36875837", "24215592", "35050952"],
    "does magnesium improve sleep":
        ["33865376", "42661485", "40918053", "38817505"],
}


async def facts(client: httpx.AsyncClient, pmid: str) -> dict:
    r = await client.get(EUROPE_PMC, params={
        "query": f"EXT_ID:{pmid} AND SRC:MED", "resultType": "core", "format": "json"})
    r.raise_for_status()
    hits = r.json()["resultList"]["result"]
    if not hits:
        raise SystemExit(f"{pmid}: not in Europe PMC")
    return hits[0]


async def load_papers(client: httpx.AsyncClient, question: str,
                      pmids: list[str]) -> tuple[list[Paper], dict[str, str]]:
    """The question's papers in rank order, and the licence of each."""
    papers = await pubmed.fetch_by_pmids(client, pmids)
    if missing := set(pmids) - {p.pmid for p in papers}:
        raise SystemExit(f"PubMed returned nothing for {missing}")
    licences: dict[str, str] = {}
    for p, f in zip(papers, await asyncio.gather(*(facts(client, p.pmid) for p in papers))):
        licence = LICENCES.get((f.get("license") or "").lower())
        if not licence:
            raise SystemExit(f"{p.pmid}: licence is {f.get('license')!r}, not redistributable")
        if not p.abstract or pipeline._is_flagged_retracted(p):
            raise SystemExit(f"{p.pmid}: retracted or has no abstract")
        licences[p.id] = licence
        p.citation_count = f.get("citedByCount")
        p.open_access = True
        p.open_access_url = f"https://doi.org/{p.doi}" if p.doi else p.url

    concepts = pipeline._concepts_for(question, [])
    top, _ = rank([pipeline._to_rankable(p, i, len(papers), concepts)
                   for i, p in enumerate(papers)], top_n=len(papers))
    by_id = {p.id: p for p in papers}
    ordered = []
    for scored in top:
        p = by_id[scored.paper.id]
        p.score, p.score_components = scored.score, scored.components
        p.ranking_explanations = scored.explanations
        p.relevance_blurb = pipeline._first_sentence(p.abstract)
        ordered.append(p)
    return ordered, licences


async def patiently(call):
    """Run a model call, sitting out the provider's rate limit."""
    for _ in range(12):
        try:
            return await call()
        except SummaryRateLimited as e:
            wait = min(max(e.retry_after, 5), 65)
            print(f"    rate limited, waiting {wait}s", flush=True)
            await asyncio.sleep(wait)
    raise SystemExit("Still rate limited. Run again later to continue.")


async def main() -> None:
    old = json.loads(OUT.read_text()) if OUT.exists() else {}
    searches: list[dict] = []
    summaries = {s["query"]: s for s in old.get("summaries", [])}
    explanations = {e["paper_id"]: e for e in old.get("explanations", [])}

    def save() -> None:
        OUT.parent.mkdir(parents=True, exist_ok=True)
        ids = {p["id"] for s in searches for p in s["papers"]}
        OUT.write_text(json.dumps({
            "built_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "searches": searches,
            "summaries": [summaries[s["query"]] for s in searches if s["query"] in summaries],
            "explanations": [e for i, e in explanations.items() if i in ids],
        }, indent=1, ensure_ascii=False) + "\n")

    loaded: dict[str, list[Paper]] = {}
    async with httpx.AsyncClient(timeout=30.0) as client:
        for question, pmids in QUESTIONS.items():
            papers, licences = await load_papers(client, question, pmids)
            loaded[question] = papers
            search = SearchResponse(status="ok", query=question, papers=papers).model_dump(mode="json")
            for p in search["papers"]:
                p["license"] = licences[p["id"]]
            searches.append(search)

    for question, papers in loaded.items():
        print(question, flush=True)
        ids = [p.id for p in papers]
        done = summaries.get(question)
        if not done or [p["id"] for p in done["cited_papers"]] != ids:
            ok, claims, conflicts, caveats = await patiently(lambda: summarize(question, papers))
            if not ok:
                raise SystemExit(f"No synthesis for {question!r}")
            summaries[question] = SummaryResponse(
                status="ok", query=question, claims=claims, conflicts_noted=conflicts,
                caveats=caveats, cited_papers=papers).model_dump(mode="json")
        else:
            done["cited_papers"] = [p.model_dump(mode="json") for p in papers]
        save()
        for p in papers:
            if p.id in explanations:
                continue
            x = await patiently(lambda: explain_paper(p))
            explanations[p.id] = ExplainResponse(
                paper_id=p.id, verdict=x.verdict, design=x.design, purpose=x.purpose,
                read_full_text=x.read_full_text).model_dump(mode="json")
            print("   ", p.pmid, p.study_type.value, p.title[:70], flush=True)
            save()
    save()
    print(f"Wrote {OUT} ({OUT.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    asyncio.run(main())
