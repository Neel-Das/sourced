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
└────────────┘        └──────────────────────────────┘        │ Anthropic     │
                                                              └──────────────┘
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
      llm.py              ← Claude reformulation + citation-grounded summaries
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
SOURCED_MOCK=1 ./.venv/bin/python -m pytest -q   # 24 tests, no network required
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
| **Anthropic** | Query reformulation + AI summaries | Only for the synthesis feature | Create a key at [console.anthropic.com](https://console.anthropic.com/), then paste it into `ANTHROPIC_API_KEY` in `backend/.env`. Model defaults to `claude-opus-5`; override with `SOURCED_ANTHROPIC_MODEL`. |

**Search works with no keys at all.** Without an Anthropic key the backend still
runs: query reformulation falls back to a keyword heuristic, and `/summarize`
returns a clear 503 rather than crashing. Add the key only when you want the
"Synthesize the evidence" button and sharper query rewriting.

### Rate limits & caching

- Responses are cached in-process, keyed on the normalized query, for 1 hour
  (`SOURCED_CACHE_TTL`). Swap `app/cache.py` for Redis to share across workers.
- Upstream 429s surface to the client as an HTTP 429 with `Retry-After`; the iOS
  app renders a retry state, never a crash or blank screen.

---

## The ranking module (core IP)

`backend/app/ranking.py` is deliberately dependency-free and isolated so it can
be unit-tested and swapped wholesale. Each paper is scored in `[0, 1]`:

```
score = 0.45 · study_type      (evidence pyramid: meta-analysis/RCT highest)
      + 0.25 · citation_impact  (citations/year, age-normalized, log-compressed)
      + 0.10 · recency          (soft; floor protects foundational studies)
      + 0.20 · retrieval_match  (position in the source's relevance order)
```

then a multiplicative **preprint penalty** (×0.75, flagged not excluded).
**Retracted papers are hard-excluded before scoring** — cross-checked against
PubMed retraction publication types *and* OpenAlex's `is_retracted` flag — never
merely deprioritized. Every paper carries a plain-language "why this ranks here"
explanation and per-component breakdown, surfaced in the app's paper detail view.

Weights are module constants; tune them in one place. See the docstring for the
full rationale.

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
2. **Results** — ranked cards: title, journal · year, color-coded study-type
   badge (green = RCT/meta-analysis/systematic review, yellow = observational,
   gray = weak/preprint), one-line relevance blurb.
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
