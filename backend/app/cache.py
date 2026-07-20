"""Tiny in-memory TTL cache keyed on normalized query strings.

Deliberately dependency-free for the MVP. Swap for Redis by reimplementing
`get`/`set` — the pipeline only uses this interface.
"""

from __future__ import annotations

import re
import time
from typing import Any, Optional


def normalize_query(q: str) -> str:
    return re.sub(r"\s+", " ", q.strip().lower())


class TTLCache:
    def __init__(self, ttl_seconds: int = 3600, max_entries: int = 512):
        self._ttl = ttl_seconds
        self._max = max_entries
        self._store: dict[str, tuple[float, Any]] = {}

    def get(self, key: str) -> Optional[Any]:
        entry = self._store.get(key)
        if entry is None:
            return None
        expires_at, value = entry
        if time.monotonic() > expires_at:
            del self._store[key]
            return None
        return value

    def set(self, key: str, value: Any) -> None:
        if len(self._store) >= self._max:
            # Evict the entry closest to expiry.
            oldest = min(self._store, key=lambda k: self._store[k][0])
            del self._store[oldest]
        self._store[key] = (time.monotonic() + self._ttl, value)
