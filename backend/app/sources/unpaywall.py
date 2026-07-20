"""Unpaywall client — open-access availability check by DOI.

Used before summarization: if a paper has a legal OA copy we link it (and can
pass its landing text to the summarizer). We never bypass paywalls.
"""

from __future__ import annotations

import httpx

from ..config import settings

BASE = "https://api.unpaywall.org/v2"


async def check_oa(client: httpx.AsyncClient, doi: str) -> dict | None:
    """Returns {'is_oa': bool, 'oa_url': str|None} or None on failure."""
    try:
        r = await client.get(f"{BASE}/{doi}", params={"email": settings.contact_email})
        if r.status_code != 200:
            return None
        data = r.json()
        best = data.get("best_oa_location") or {}
        return {
            "is_oa": bool(data.get("is_oa")),
            "oa_url": best.get("url_for_landing_page") or best.get("url"),
        }
    except httpx.HTTPError:
        return None
