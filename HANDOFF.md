# HANDOFF — Sourced

A session handoff for finishing the push of this project to GitHub and picking
up development. Read this top-to-bottom; everything needed is here.

## TL;DR

- **What this is:** a complete MVP — a SwiftUI iOS app + FastAPI backend that
  answers health/exercise/nutrition questions using **only peer-reviewed
  research**, with optional AI summaries where every claim is inline-cited to a
  specific paper.
- **State:** fully built, renamed from "Primary" → **Sourced**, committed
  locally (one clean commit on `main`), **24/24 tests pass**.
- **What's left:** push this repo to `https://github.com/Neel-Das/sourced.git`
  (`main`), then verify. It was **not** pushable from the originating session
  (see "Why this wasn't already pushed").
- **Destination repo:** `Neel-Das/sourced` (private, default branch `main`,
  currently empty).

## Why this wasn't already pushed (context for the blocker)

The originating session's git egress proxy only allowed the repo
`neel-das/unnamed`. Pushing to `Neel-Das/sourced` returned HTTP 403 from the
proxy. The tool that authorizes a new repo for a session (`add_repo`) got stuck
in a broken approval loop — it returned "requires approval" repeatedly even
after the user clicked Allow, and even after the GitHub App was granted access
to all repos. The GitHub MCP write tools were likewise scoped to
`neel-das/unnamed`. So the code was handed off as a tarball instead.

**In a fresh session that clones/initializes `Neel-Das/sourced` directly, this
blocker does not apply** — you can just push.

## How to get this code onto GitHub

### If you are in a session that has `Neel-Das/sourced` properly initialized

This working tree *is* a git repo with the commit ready and `origin` already
set to `https://github.com/Neel-Das/sourced.git`. From the repo root:

```bash
git push -u origin main
```

`sourced` is empty on GitHub, so this fast-forwards cleanly. If the session
uses SSH auth instead of HTTPS:

```bash
git remote set-url origin git@github.com:Neel-Das/sourced.git
git push -u origin main
```

### If starting from the tarball (`sourced.tar.gz`)

```bash
tar -xzf sourced.tar.gz
cd sourced
git push -u origin main
```

## Verify (do this after pushing, or any time)

```bash
# 1. Tests — expect "24 passed", no network needed
cd backend
pip install -r requirements.txt      # first time only
SOURCED_MOCK=1 python -m pytest -q

# 2. Rename sanity — only intentional English-word "primary" should remain
#    (dedup vars, OpenAlex primary_location, "Primary retrieval" in README).
#    There must be NO PRIMARY_, com.primary, PrimaryApp, or "Peerless".
grep -rin "primary\|peerless" . | grep -vi "primary_location\|primary, secondary\|primary evidence\|primary source\|primary pool\|Primary retrieval\|primary\.model_dump\|primary\.score"

# 3. Run the backend offline and hit it
./run.sh mock      # serves on :8077
curl "localhost:8077/health"
curl "localhost:8077/search?q=does%20creatine%20affect%20kidney%20function"
```

For the iOS app: `cd ios && brew install xcodegen && xcodegen generate &&
open Sourced.xcodeproj`, then run in the iOS Simulator against the mock backend.

## What the rename covered (Primary → Sourced)

Done consistently; do not redo. Highlights:

- `ios/Primary/` → `ios/Sourced/`; `PrimaryApp.swift` → `SourcedApp.swift`
  (`struct SourcedApp`).
- Bundle id `com.primary.app` → `com.sourced.app`; XcodeGen target/name and
  `Info.plist` display name → `Sourced` (see `ios/project.yml`).
- FastAPI title, logger name (`sourced.pipeline`), UI copy → Sourced.
- **Env-var prefix `PRIMARY_` → `SOURCED_`** across `backend/app/config.py`,
  `backend/.env.example`, `backend/run.sh`, `backend/tests/test_e2e_mock.py`,
  and `README.md`. (`ANTHROPIC_API_KEY`, `NCBI_API_KEY`,
  `SEMANTIC_SCHOLAR_API_KEY` are unprefixed and unchanged.)
- README, paths, and the commit message all say "Sourced".

Intentionally left as the ordinary English word "primary" (NOT the product
name — do not "fix" these): dedup variables `primary, secondary`
(`backend/app/pipeline.py`), OpenAlex `primary_location`/`primary_loc`
(`backend/app/sources/openalex.py`), "high-quality primary evidence"
(`ranking.py`), "primary source" (`sources/pubmed.py`), "Primary retrieval"
(`README.md`).

## Project layout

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
    tests/            Unit tests (ranking, classifier) + e2e mock tests (24 total)
  ios/
    Sourced/          SwiftUI app (MVVM, SwiftData history cache)
    project.yml       XcodeGen spec → run `xcodegen generate`
  README.md           Full setup/usage guide
  HANDOFF.md          This file
```

## Key design constraints (preserve these when developing further)

1. **`backend/app/ranking.py` is the core IP** — deliberately dependency-free
   and isolated so it stays unit-testable and swappable. Keep it pure (no I/O).
   Weights are module constants:
   `study_type 0.45 / citation_impact 0.25 / recency 0.10 / retrieval_match 0.20`,
   then a multiplicative preprint penalty (×0.75, flagged not excluded).
2. **Retracted papers are hard-excluded before scoring**, cross-checked against
   both PubMed retraction publication types and OpenAlex's `is_retracted` flag —
   never merely deprioritized.
3. **No silent low-quality fallback.** When there's no strong peer-reviewed
   research, the app must return the explicit no-results state and signpost
   WHO/NIH/CDC/systematic-review sources **labeled as non-peer-reviewed** — never
   pass them off as results.
4. **Graceful degradation without an Anthropic key:** query reformulation falls
   back to a keyword heuristic; `/summarize` returns a clear 503, never a crash.
5. **All third-party keys are server-side only** (in `backend/.env`); none ship
   in the iOS bundle. See `backend/.env.example` and the key table in `README.md`.

## Gotchas

- This directory (`sourced/`) is its **own** git repo. If it ever sits nested
  inside another repo (e.g. the originating `unnamed` checkout), do **not**
  `git add` it into that outer repo — it belongs in `Neel-Das/sourced` only.
- Inside a proxied Claude session, `git remote -v` may show a rewritten
  `http://local_proxy@127.0.0.1:.../` URL. That's a session-global insteadOf
  rule, not stored in `.git/config` (which holds the real
  `https://github.com/Neel-Das/sourced.git`) — it won't travel with the code.

## Suggested next steps / backlog

- Push to `main` and confirm CI-free build (there's no CI yet — adding a GitHub
  Actions workflow to run `pytest` on the backend is a good first follow-up).
- Wire real API keys in `backend/.env` and smoke-test live mode end-to-end
  (`./run.sh`, not `mock`).
- iOS: run on a physical device by pointing `baseURL` in
  `ios/Sourced/Networking/APIClient.swift` at the backend's LAN address.
