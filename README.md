# Sourced: peer-reviewed research search for iOS

Sourced answers plain-language health / exercise-science / nutrition questions
with **only peer-reviewed academic research**, plus an optional AI summary in
which **every claim is inline-cited to a specific paper**. It is explicitly not
a general web search: if no peer-reviewed research exists on a question, the app
says so and signposts WHO / NIH / CDC guidance instead of fabricating relevance.

```
┌───────────────────────────┐   HTTPS   ┌─────────────────────────────┐
│  iOS app (SwiftUI)        │ ────────► │ PubMed, OpenAlex,           │
│                           │ ◄──────── │ Semantic Scholar, Unpaywall │
│  SearchEngine:            │           └─────────────────────────────┘
│  read question → retrieve │           ┌─────────────────────────────┐
│  → enrich → rank          │ ────────► │ The reader's own ChatGPT    │
│  → prompt → check answer  │ ◄──────── │ plan or any company's key   │
└───────────────────────────┘           └─────────────────────────────┘
```

**The app has no server.** The phone reads the question, searches and ranks the
papers itself with the Swift package in `ios/SearchEngine`. It uses the databases
without keys, and no AI.

Paper breakdowns are written on the device by Apple's own model where there is one
(iOS 26, iPhone 15 Pro or later; `OnDeviceReader.swift`). The first five results are
read before they are opened, and sentences that don't match the paper are not shown.

Syntheses, and breakdowns once connected, are written by an AI the reader connects: their
ChatGPT plan, or an API key from any AI company (`KeyCompany.swift` lists them).
The app asks before it sends a company anything. The phone writes the prompt, calls
the provider directly and checks the answer before showing it. Without a connected AI,
everything else still works.

The FastAPI backend in `backend/` is where all of this was first written. It is no
longer part of the app. It stays as the reference the Swift tests are recorded
from (`make_goldens.py`), and in mock mode it answers the UI tests' searches.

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
      sources/            ← PubMed, OpenAlex, Semantic Scholar, Europe PMC, Unpaywall
      main.py             ← HTTP API
    fixtures/         Recorded papers for offline mock mode + tests
    tests/            Unit tests + end-to-end mock tests
  ios/
    Sourced/          SwiftUI app (MVVM, SwiftData history cache)
    SearchEngine/     Swift package: search, ranking, paper reading, and the prompts
                      and checks for what an AI writes (PaperWriting)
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

### API

| Endpoint | Body | Returns |
|---|---|---|
| `GET /health` | | Status and which model is configured |
| `POST /terms` | `question` | `queries, broadened, concepts` for the phone to search with |
| `GET /search?q=` | | Ranked papers, or the no-results state. The UI tests use this |
| `POST /summarize` | `query, paper_ids, papers?` | Cited synthesis |
| `POST /explain` | `paper_id, paper?` | One paper in plain words |
| `POST /summarize/prepare` | same as `/summarize` | `ready, message, system, user, schema, max_tokens, paper_ids` |
| `POST /summarize/finish` | `query, paper_ids, papers?, output` | Same as `/summarize` |
| `POST /explain/prepare` | same as `/explain` | `ready, message, system, user, schema, max_tokens, read_full_text` |
| `POST /explain/finish` | `paper_id, output, read_full_text` | Same as `/explain` |

- **`papers` / `paper`** are the app's own copies. The server remembers papers for
  an hour, but a page can stay open for days. The server's copy is used when it
  has one. Nothing made from a client's copy is cached for others, and links in
  one are never fetched.
- **Errors** always carry a plain-sentence string in `detail`, because the app
  shows it as it is. 422 means the request was unusable, 413 too large, 404 or
  409 that papers are gone and the search needs repeating, 429 busy (with
  `Retry-After` when we know it), and 503 that the databases or the model are down.
- Limits: 300 characters per question, 50 papers and 2 MB per request, 20,000
  characters per abstract.

### Readers' own AI accounts

The app now does all of this on the phone and calls none of these. The `prepare`
and `finish` pairs let a reader's own AI account do the writing:

1. The phone asks `prepare` for the prompt and JSON schema.
2. The phone calls the provider itself, with credentials only it holds.
3. The phone posts the model's JSON to `finish`, which applies the same checks as
   our own model's answers get.

No request has a field for a key or token, so the server never sees one. The
question, the papers and the model's answer do pass through it, as they do with
the included AI. `finish` answers are never cached.
`paper_ids` from `prepare` must be sent back unchanged: citations are positions in
that list, and a paper that can't be found is a 409 rather than a shifted citation.

### Tests

```bash
cd backend
SOURCED_MOCK=1 ./.venv/bin/python -m pytest -q   # no network required
```

---

## API keys — what you need and how to get them

All of these are **server-side only** (in `backend/.env`). The phone uses no keys. None are required to run
in mock mode; in live mode only the ones your usage touches matter.

| Service | Needed for | Key required? | Where to get it |
|---|---|---|---|
| **PubMed / PMC E-utilities** | Primary retrieval (health/exercise focus) | Optional | No key works at low volume (3 req/s). A free [NCBI API key](https://www.ncbi.nlm.nih.gov/account/settings/) raises it to 10 req/s. |
| **OpenAlex** | Citation counts, venue, **retraction flags** | No | Free, keyless. Set `SOURCED_CONTACT_EMAIL` to join the faster "polite pool". |
| **Europe PMC** | Full text of open-access papers for `/explain` | No | Free, keyless. |
| **Unpaywall** | Open-access status and links to free PDFs | No (email) | Free; requires a contact email per their ToS — reuses `SOURCED_CONTACT_EMAIL`. |
| **Semantic Scholar** | Fallback source + TLDR summary seed | Optional | Works keyless; request a free key at [semanticscholar.org/product/api](https://www.semanticscholar.org/product/api) to raise limits. |
| **LLM (summaries + query rewriting)** | Synthesis and query rewriting | No — runs locally by default | Defaults to a local model via [Ollama](https://ollama.com): `brew install ollama && ollama serve && ollama pull qwen3:4b`. Swap in any OpenAI-compatible endpoint (Groq, Gemini, OpenRouter, Cerebras, LM Studio) or Anthropic — see `backend/.env.example`. |

**Search works with no keys and no model at all.** Without a reachable model,
query rewriting falls back to a keyword heuristic and `/summarize` returns a
clear 503 rather than crashing.

### Choosing a model

Both LLM calls are extraction against a fixed JSON schema, not open-ended
generation, so a small local model is a reasonable fit:

| Option | Set `SOURCED_LLM_PROVIDER` | Notes |
|---|---|---|
| **Ollama + `qwen3:4b`** (default) | `ollama` | Runs on a laptop. No key, no egress, no per-query cost. Synthesis takes roughly 20 to 35 seconds on an M1. |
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
- A busy model surfaces as an HTTP 429 with `Retry-After`, after trying
  `SOURCED_LLM_FALLBACK_MODEL` if one is set. If the databases are down, a search
  is a 503, never "no research found".

### Working offline

The iOS app keeps every search, synthesis and paper breakdown it fetches
(`ios/Sourced/Storage/Library.swift`). When the phone is offline or
the research databases don't answer, it shows the saved answer to the same question, or else saved papers on the same topic,
and says so on the page. Deleting a question from History deletes its copy too.

`ios/Sourced/Resources/StarterLibrary.json` ships with the app so a fresh install
has something to read. Rebuild it from `backend/` with
`python -m scripts.build_starter_library`, which refuses any paper that isn't
CC BY or CC0. Don't build it from `fixtures/`: those records are for tests, and
some are invented.

---

## The ranking module (core IP)

This describes the server's ranking. The phone also asks PubMed what the
question's words mean, then scores papers on whether they are mainly about it
(`SearchEngine/Sources/SearchPipeline/Meaning.swift`).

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

Then run it on a simulator or a phone. There is nothing else to start.

Searches go to the real databases. To search the mock backend's fixtures instead,
start `backend/./run.sh mock` and launch a debug build with
`-SOURCED_SERVER_SEARCH YES`. The UI tests always do. Release builds don't contain
that route.

### Main screens

1. **Introduction**: what the app does, a sample answer with its sources,
   an optional AI connection, then a first search. Settings can show it again.
2. **Home**: one field on the sky, with suggested questions.
3. **Results**: title, authors, journal and year, study design, and a one-line
   summary for each paper.
4. **Paper**: the finding and method in plain words (by the device's own AI or a connected one), the abstract, citation count,
   a link to a free copy when there is one, and a **Why this ranks here** breakdown.
5. **Synthesis**: written by the connected AI when you tap **Synthesize**, never automatically. Each
   claim names its studies, links to them and shows whether the result was
   statistically significant. Conflicts are stated.
   Results and syntheses can be **shared** as a single web page that opens in any
   browser, without the app.
6. **No results**: labeled WHO, NIH, CDC and systematic-review signposts, and a
   broader question. Never a silent low-quality fallback.
7. **Tabs**: every question has its own page. The tabs button shows them as cards
   to open, swipe away or close, and swiping along the bar moves between them.
   They are still there after a relaunch.
8. **History**: past questions, saved on the phone.
9. **Settings**: connected AI, what is saved on the phone, and privacy.

### Tests

`SourcedTests` needs no server, and neither does the package: run `swift test` in
`ios/SearchEngine`. `SourcedUITests` drives the app against mock mode:

```bash
SOURCED_MOCK=1 ./backend/.venv/bin/python -m uvicorn app.main:app --app-dir backend --port 8077
cd ios && xcodebuild test -project Sourced.xcodeproj -scheme Sourced \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

---

## Example queries (tested end-to-end)

Run these against mock mode (`./run.sh mock`) or live. Behavior is covered by
`backend/tests/test_e2e_mock.py`.

| Query | Expected behavior |
|---|---|
| `does creatine affect kidney function` | **Results.** Systematic review / RCT rank above the case report and in-vitro study. A fabricated **retracted** paper is hard-excluded (`excluded_retracted_count = 1`). |
| `optimal rep range for hypertrophy` | **Results.** The meta-analysis ranks #1; a preprint is present but down-weighted (flagged, not excluded). |
| `does purple moonlight quinoa cure telekinesis` | **No-results state.** Returns the "no strong peer-reviewed research" message with WHO / NIH / CDC / systematic-review signposts and a broadened-query suggestion — the deliberately obscure query. |

Then tap **Synthesize** on either results screen: the synthesis lists
attributed, inline-cited claims (each `citation_indexes` is 1-based into the
cited-paper list) and never asserts a consensus the papers don't support. One
paper is enough. If no claim survives the citation check, the answer is an
"insufficient evidence" state.

---

## Explicit non-goals

- No full-text scraping of paywalled content; no paywall bypass.
- No "consensus" claims — findings are always attributed to specific studies.
- No general web-search fallback — non-peer-reviewed sources are signposted, never returned as results.
- No monetization logic.
