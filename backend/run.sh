#!/usr/bin/env bash
# Convenience launcher for the Sourced backend.
#   ./run.sh          → live mode (real research databases; needs network)
#   ./run.sh mock     → offline mock mode (serves fixtures, no network)
#
# Creates the virtualenv on first run. Uses it in preference to the system
# python, which on macOS is 3.9 and too old for this codebase.
set -euo pipefail
cd "$(dirname "$0")"

PY=./.venv/bin/python

if [ ! -x "$PY" ]; then
  # Pick the newest available interpreter that meets the 3.11+ floor.
  BOOTSTRAP=""
  for candidate in python3.14 python3.13 python3.12 python3.11 python3; do
    if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c \
        'import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)'; then
      BOOTSTRAP="$candidate"
      break
    fi
  done
  if [ -z "$BOOTSTRAP" ]; then
    echo "error: need Python 3.11+ (try: brew install python@3.12)" >&2
    exit 1
  fi
  echo "Creating virtualenv with $BOOTSTRAP…"
  "$BOOTSTRAP" -m venv .venv
  "$PY" -m pip install -q --upgrade pip
  "$PY" -m pip install -q -r requirements.txt
fi

if [ "${1:-}" = "mock" ]; then
  export SOURCED_MOCK=1
  echo "Starting Sourced in MOCK mode (offline fixtures) on :8077"
else
  echo "Starting Sourced in LIVE mode on :8077"
fi

exec "$PY" -m uvicorn app.main:app --host 0.0.0.0 --port 8077 --reload
