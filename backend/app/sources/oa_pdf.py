"""Open-access PDF reader — the fallback when Europe PMC has no copy.

Europe PMC only covers papers deposited there. Plenty of legitimately open
papers are published elsewhere: a journal with a CC licence and its own
server, an institutional repository. For those, the publisher's own PDF is
the only full text there is.

Nothing here defeats access control. The only URL fetched is one Unpaywall
reports as a free, legal copy, and a response that is not actually a PDF is
discarded rather than scraped — publishers commonly answer an automated
request with an interstitial page, and that page is not the paper.

Requests go out as themselves. No browser user-agent is spoofed and no bot
check is worked around: a publisher that declines an automated request has
declined it, and this falls back to the abstract. Measured across five
open-access PDFs, four of the large publishers (Springer, BioMed Central,
Taylor & Francis, Elsevier) refuse, and the one independent journal serves
its file without complaint. That is the real shape of the coverage this
adds — small and independent open-access journals, not the big houses.

A PDF carries no structure, so sections are recovered from the typography:
a short line on its own that reads like a heading. That is less reliable
than Europe PMC's tagged XML, which is why this runs second.
"""

from __future__ import annotations

import asyncio
import io
import ipaddress
import logging
import re
import socket
from concurrent.futures import ThreadPoolExecutor

import httpx

from .sections import assemble, dehyphenate, section_rank

log = logging.getLogger("sourced.oa_pdf")

# Cap on what we will download. Research PDFs are typically under 5 MB; past
# that it is usually a supplement bundle or a whole issue, and neither is
# this paper.
MAX_PDF_BYTES = 12 * 1024 * 1024
_MAX_REDIRECTS = 5
# Longer than nearly any paper. Past it is a book or a thesis.
_MAX_PAGES = 60
# Its own two threads, so slow PDFs can't hold up the ones everything else uses.
_parsing = ThreadPoolExecutor(max_workers=2, thread_name_prefix="pdf")

# A heading line: short, on its own, optionally numbered, naming a section.
# Anchored to the whole line so a sentence mentioning its own results can't
# masquerade as the Results heading.
_HEADING = re.compile(
    r"^[ \t]*(?:\d+(?:\.\d+)*[.)]?[ \t]*)?"
    r"(abstract|introduction|background|methods?|materials?(?:[ \t]and[ \t]methods?)?"
    r"|results?(?:[ \t]and[ \t]discussion)?|discussions?|conclusions?|limitations?"
    r"|acknowledge?ments?|references|bibliography|funding|"
    r"conflicts?[ \t]of[ \t]interest|competing[ \t]interests?)"
    r"[ \t]*:?[ \t]*$",
    re.IGNORECASE | re.MULTILINE,
)


async def _is_public(url: httpx.URL) -> bool:
    """Whether a link leads out to the internet, not back into our network.

    The link comes from a third party and can redirect anywhere, including to
    a cloud host's metadata service or something listening on localhost.
    """
    if url.scheme not in ("http", "https") or not url.host:
        return False
    try:
        found = await asyncio.get_running_loop().getaddrinfo(
            url.host, url.port or 443, type=socket.SOCK_STREAM)
        return bool(found) and all(
            ipaddress.ip_address(info[4][0]).is_global for info in found)
    except (OSError, ValueError):
        return False


async def _download(client: httpx.AsyncClient, pdf_url: str) -> bytes | None:
    """The PDF's bytes, checking every redirect and stopping at the size cap."""
    url = httpx.URL(pdf_url)
    for _ in range(_MAX_REDIRECTS + 1):
        if not await _is_public(url):
            log.info("refusing to fetch a non-public address: %s", url)
            return None
        async with client.stream("GET", url, follow_redirects=False) as r:
            if r.has_redirect_location:
                url = url.join(r.headers["location"])
                continue
            if r.status_code != 200:
                return None
            data = bytearray()
            async for chunk in r.aiter_bytes():
                data += chunk
                if len(data) > MAX_PDF_BYTES:
                    log.info("skipping oversized PDF: %s", url)
                    return None
        if not _looks_like_pdf(bytes(data[:64]), r.headers.get("content-type", "")):
            log.info("%s did not return a PDF; ignoring", url)
            return None
        return bytes(data)
    return None


def _looks_like_pdf(start: bytes, content_type: str) -> bool:
    """A PDF, not a bot interstitial wearing a .pdf URL.

    Checked by magic bytes as well as content type: in testing a publisher's
    own `/track/pdf/...` link answered 200 with 3 KB of HTML. Feeding that to
    the extractor would at best yield nothing and at worst yield the page's
    navigation text as if it were the paper.
    """
    return start.lstrip().startswith(b"%PDF") and "html" not in content_type.lower()


def _extract_text(data: bytes) -> str:
    try:
        from pypdf import PdfReader
    except ImportError:  # pragma: no cover - dependency is declared
        log.info("pypdf not installed; skipping PDF full text")
        return ""
    try:
        reader = PdfReader(io.BytesIO(data))
        if reader.is_encrypted:
            return ""
        return "\n".join(page.extract_text() or "" for page in reader.pages[:_MAX_PAGES])
    except Exception as e:  # noqa: BLE001 — a malformed PDF is not an error here
        log.info("PDF text extraction failed: %s", e)
        return ""


def _split_sections(text: str) -> list[tuple[int, str, str]]:
    """Recover [(priority, title, body)] from heading lines in flat text."""
    marks = [(m.start(), m.end(), m.group(1).strip())
             for m in _HEADING.finditer(text)]
    if not marks:
        return []

    out: list[tuple[int, str, str]] = []
    for i, (_, body_start, title) in enumerate(marks):
        rank = section_rank(title)
        if rank is None:
            continue
        end = marks[i + 1][0] if i + 1 < len(marks) else len(text)
        body = re.sub(r"\s+", " ", dehyphenate(text[body_start:end])).strip()
        # Below this a "heading" is usually a running header or a line from a
        # table of contents rather than a real section.
        if len(body) > 120:
            out.append((rank, title, body))
    return out


async def fetch_full_text(client: httpx.AsyncClient, pdf_url: str | None,
                          max_chars: int = 7000) -> str | None:
    """Results/conclusions/methods from an open-access PDF, or None.

    None is the ordinary outcome — no PDF link, a blocked request, a scanned
    paper with no text layer, or headings we could not find — and the caller
    falls back to the abstract.
    """
    if not pdf_url:
        return None
    try:
        data = await _download(client, pdf_url)
    except (httpx.HTTPError, httpx.InvalidURL) as e:
        log.info("PDF fetch failed (%s); falling back to abstract", e)
        return None

    if data is None:
        return None
    # Parsing takes seconds on a long paper. Off the event loop, or every
    # other request, the app's health check included, waits behind it.
    text = await asyncio.get_running_loop().run_in_executor(_parsing, _extract_text, data)
    if not text.strip():
        return None
    sections = _split_sections(text)
    if not sections:
        # A paper whose headings we cannot find is not one we can filter, and
        # handing over the raw text would include its introduction and
        # reference list — other people's findings, presented as this
        # paper's.
        log.info("no recognisable sections in PDF: %s", pdf_url)
        return None
    return assemble(sections, max_chars) or None
