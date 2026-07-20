#!/usr/bin/env bash
# Convenience launcher for the Sourced backend.
#   ./run.sh          → live mode (needs network + optional API keys)
#   ./run.sh mock     → offline mock mode (serves fixtures, no network)
set -euo pipefail
cd "$(dirname "$0")"

if [ "${1:-}" = "mock" ]; then
  export SOURCED_MOCK=1
  echo "Starting Sourced in MOCK mode (offline fixtures) on :8077"
else
  echo "Starting Sourced in LIVE mode on :8077"
fi

exec python3 -m uvicorn app.main:app --host 0.0.0.0 --port 8077 --reload
