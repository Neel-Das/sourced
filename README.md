# Sourced — peer-reviewed research search (iOS MVP)

Sourced answers plain-language health / exercise-science / nutrition questions
with **only peer-reviewed academic research**, plus an optional AI summary in
which **every claim is inline-cited to a specific paper**. It is explicitly not
a general web search: if no peer-reviewed research exists on a question, the app
says so and signposts WHO / NIH / CDC guidance instead of fabricating relevance.

```
┌────────────┐        ┌──────────────────────────────┐        ┌──────────────┐
│  iOS app   │  HTTPS │  FastAPI backend (proxy)     │  HTTPS │ PubMed        │
│ (SwiftUI)  │ ─────► │  reformulate → retrieve →    │ ─────► │ OpenAlex      │
│            │        │  rank → (lazy) summarize     │        │ Unpaywall     │
│            │ ◄───── │  all third-party keys here   │ ◄───── │ Semantic S.   │
└────────────┘        └──────────────────────────────┘        └──────────────┘
                                    │
                                    └──► LLM: local (Ollama) by default,
                                         or any OpenAI-compatible endpoint
```

The client only ever talks to the backend, so no third-party API key ever ships
in the iOS bundle.

---

## Repository layout

```
sourced/
  backend/            FastAPI service (Python 3.11+)
    app/
      ranking.py          ← CORE IP: quality scoring & ranking (pure, testable)
      study_type.py       ← study-design classifier (PubMed types + heuristics)
      pipeline.py         ← reformulate → retrieve → dedupe → enrich → rank
      llm.py              ← query rewriting + citation-grounded summaries
      providers.py        ← swappable model backends (ollama / openai / anthropic)
      sources/            ← PubMed, OpenAlex, Unpaywall, Semantic Scholar clients
      main.py             ← HTTP API (/health, /search, /summarize)
    fixtures/         Recorded papers for offline mock mode + tests
    tests/            Unit tests (ranking, classifier) + end-to-end mock tests
  ios/
    Sourced/          SwiftUI app (MVVM, SwiftData history cache)
    project.yml       XcodeGen spec → run `xcodegen generate`
```

---

## Backend — run locally

Needs **Python 3.11+**. `run.sh` creates `backend/.venv` and installs
dependencies on first run — there is no separate install step.

```bash
cd backend

# Live: hits the real research databases. No API key required.
./run.sh

# Offline: serves recorded fixtures, no network at all.
./run.sh mock
```

Configuration lives in `backend/.env` (copy from `.env.example`); it is read
automatically at startup, so there is nothing to `source` or export.

The service listens on `http://localhost:8077`.

```bash
curl "localhost:8077/health"
curl "localhost:8077/search?q=does%20creatine%20affect%20kidney%20function"
```

### Tests

```bash
cd backend
SOURCED_MOCK=1 ./.venv/bin/python -m pytest -q   # 25 tests, no network required
```

---

## API keys — what you need and how to get them

All keys are **server-side only** (in `backend/.env`). None are required to run
in mock mode; in live mode only the ones your usage touches matter.

| Service | Needed for | Key required? | Where to get it |
|---|---|---|---|
| **PubMed / PMC E-utilities** | Primary retrieval (health/exercise focus) | Optional | No key works at low volume (3 req/s). A free [NCBI API key](https://www.ncbi.nlm.nih.gov/account/settings/) raises it to 10 req/s. |
| **OpenAlex** | Citation counts, venue, **retraction flags** | No | Free, keyless. Set `SOURCED_CONTACT_EMAIL` to join the faster "polite pool". |
| **Unpaywall** | Open-access availability before summarizing | No (email) | Free; requires a contact email per their ToS — reuses `SOURCED_CONTACT_EMAIL`. |
| **Semantic Scholar** | Fallback source + TLDR summary seed | Optional | Works keyless; request a free key at [semanticscholar.org/product/api](https://www.semanticscholar.org/product/api) to raise limits. |
| **LLM (summaries + query rewriting)** | Synthesis and query rewriting | No — runs locally by default | Defaults to a local model via [Ollama](https://ollama.com): `brew install ollama && ollama serve && ollama pull qwen3:8b`. Swap in any OpenAI-compatible endpoint (Groq, Gemini, OpenRouter, Cerebras, LM Studio) or Anthropic — see `backend/.env.example`. |

**Search works with no keys and no model at all.** Without a reachable model,
query rewriting falls back to a keyword heuristic and `/summarize` returns a
clear 503 rather than crashing.

### Choosing a model

Both LLM calls are extraction against a fixed JSON schema, not open-ended
generation, so a small local model is a reasonable fit:

| Option | Set `SOURCED_LLM_PROVIDER` | Notes |
|---|---|---|
| **Ollama + `qwen3:8b`** (default) | `ollama` | ~5 GB, comfortable on 16 GB. No key, no egress, no per-query cost. Synthesis takes roughly a minute on an M1. |
| **Groq / Gemini / OpenRouter / Cerebras** | `openai` | Free tiers, far faster than local, and better quality at the top end. Needs a key you create yourself. |
| **Anthropic** | `anthropic` | Best synthesis quality; costs per call. |

Because the summary is the one place a wrong answer is actively harmful, the
model's output is validated rather than trusted: claims are dropped unless they
cite a paper index that was actually supplied, and a summary with no surviving
claims is reported as insufficient evidence. This matters more, not less, with
smaller models.

### Rate limits & caching

- Responses are cached in-process, keyed on the normalized query, for 1 hour
  (`SOURCED_CACHE_TTL`). Swap `app/cache.py` for Redis to share across workers.
- Upstream 429s surface to the client as an HTTP 429 with `Retry-After`; the iOS
  app renders a retry state, never a crash or blank screen.

### Working offline

The iOS app keeps every search, synthesis and paper breakdown it fetches
(`ios/Sourced/Storage/Library.swift`). When the backend can't be reached it shows
the saved answer to the same question, or else saved papers on the same topic,
and says so on the page. Deleting a question from History deletes its copy too.

`ios/Sourced/Resources/StarterLibrary.json` ships with the app so a fresh install
has something to read. Rebuild it from `backend/` with
`python -m scripts.build_starter_library`, which refuses any paper that isn't
CC BY or CC0. Don't build it from `fixtures/`: those records are for tests, and
some are invented.

---

## The ranking module (core IP)

`backend/app/ranking.py` is deliberately dependency-free and isolated so it can
be unit-tested and swapped wholesale. Each paper is scored in `[0, 1]`:

```
score = 0.35 · study_type      (evidence pyramid: meta-analysis/RCT highest)
      + 0.20 · citation_impact  (citations/year, age-normalized, log-compressed)
      + 0.10 · recency          (soft; floor protects foundational studies)
      + 0.35 · retrieval_match  (source relevance blended with topical overlap)
```

then a multiplicative **preprint penalty** (×0.75, flagged not excluded).
**Retracted papers are hard-excluded before scoring** — cross-checked against
PubMed retraction publication types *and* OpenAlex's `is_retracted` flag — never
merely deprioritized. Every paper carries a plain-language "why this ranks here"
explanation and per-component breakdown, surfaced in the app's paper detail view.

Weights are module constants; tune them in one place. See the docstring for the
full rationale.

`results_top_n` (8) is a **ceiling, not a quota**: a quality floor drops results
that fall below `SOURCED_MIN_SCORE` or outside `SOURCED_REL_FLOOR` of the best
result's score, so a thin question returns three papers rather than three plus
five that merely ranked 4th–8th.

---

## iOS app — run in Xcode

Requires Xcode 15+ (iOS 17 target). The project is defined with
[XcodeGen](https://github.com/yonaskolb/XcodeGen) so the `.xcodeproj` isn't
checked in:

```bash
cd ios
brew install xcodegen        # once
xcodegen generate            # creates Sourced.xcodeproj
open Sourced.xcodeproj
```

Then start the backend (`backend/./run.sh mock`) and run the app on the
**iOS Simulator** — it reaches the backend at `http://localhost:8077`
(`NSAllowsLocalNetworking` is enabled for local dev). To run on a physical
device, change `baseURL` in `ios/Sourced/Networking/APIClient.swift` to your
Mac's LAN IP.

### Screens (MVP scope)

1. **Search** — single bar, example prompts, minimal chrome.
2. **Results** — a ruled list set like a journal contents page: serif title,
   authors · journal · year, study-type label with a monochrome evidence mark
   (filled = RCT/meta-analysis/systematic review, half = observational,
   hollow = weak design or preprint), one-line relevance blurb.
3. **Paper detail** — abstract, citation count, open-access badge + link, and an
   expandable **“Why this ranks here”** scoring breakdown.
4. **Summary** — reached via the **“Summarize findings”** button (never
   automatic, to control API cost). AI synthesis with tappable inline citations
   that jump to the relevant paper detail. Conflicts are stated explicitly.
5. **No-results** — the mandatory state: labeled WHO/NIH/CDC + systematic-review
   signposts and a “broaden query” action. Never a silent low-quality fallback.
6. **History** — SwiftData local cache of past queries; tap to re-run.

Not built for MVP (by design): accounts, social, bookmarking/sync, push.

---

## Example queries (tested end-to-end)

Run these against mock mode (`./run.sh mock`) or live. Behavior is covered by
`backend/tests/test_e2e_mock.py`.

| Query | Expected behavior |
|---|---|
| `does creatine affect kidney function` | **Results.** Systematic review / RCT rank above the case report and in-vitro study. A fabricated **retracted** paper is hard-excluded (`excluded_retracted_count = 1`). |
| `optimal rep range for hypertrophy` | **Results.** The meta-analysis ranks #1; a preprint is present but down-weighted (flagged, not excluded). |
| `does purple moonlight quinoa cure telekinesis` | **No-results state.** Returns the "no strong peer-reviewed research" message with WHO / NIH / CDC / systematic-review signposts and a broadened-query suggestion — the deliberately obscure query. |

Then tap **Summarize findings** on either results screen: the summary lists
attributed, inline-cited claims (each `citation_indexes` is 1-based into the
cited-paper list) and never asserts a consensus the papers don't support. With
fewer than 2 papers, summarization is refused with an "insufficient evidence"
state.

---

## Explicit non-goals (MVP)

- No full-text scraping of paywalled content; no paywall bypass.
- No "consensus" claims — findings are always attributed to specific studies.
- No general web-search fallback — non-peer-reviewed sources are signposted, never returned as results.
- No monetization logic.
