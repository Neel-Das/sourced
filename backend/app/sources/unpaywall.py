"""Unpaywall client — open-access availability check by DOI.

Used before summarization: if a paper has a legal OA copy we link it (and can
pass its landing text to the summarizer). We never bypass paywalls.
"""

from __future__ import annotations

from urllib.parse import quote

import httpx

from ..config import settings

BASE = "https://api.unpaywall.org/v2"


async def check_oa(client: httpx.AsyncClient, doi: str) -> dict | None:
    """Returns {'is_oa', 'oa_url', 'pdf_url'} or None on failure.

    `pdf_url` is a direct link to a free, legal copy of the paper, used to
    read its full text when Europe PMC has no deposit. Unpaywall only lists
    one for some locations, and the best location by its own ranking is often
    a repository landing page with no file link, so every location is checked
    rather than just that one.
    """
    try:
        r = await client.get(f"{BASE}/{quote(doi, safe='/')}", params={"email": settings.contact_email})
        if r.status_code != 200:
            return None
        data = r.json()
        best = data.get("best_oa_location") or {}
        locations = [best] + list(data.get("oa_locations") or [])
        pdf_url = next((loc.get("url_for_pdf") for loc in locations
                        if isinstance(loc, dict) and loc.get("url_for_pdf")), None)
        return {
            "is_oa": bool(data.get("is_oa")),
            "oa_url": best.get("url_for_landing_page") or best.get("url"),
            "pdf_url": pdf_url,
        }
    except httpx.HTTPError:
        return None
