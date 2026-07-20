"""Environment-driven configuration. All third-party keys live server-side."""

from __future__ import annotations

import os


class Settings:
    # Anthropic — required for LLM reformulation + summaries. Without it the
    # backend still works: reformulation falls back to a heuristic and the
    # summary endpoint returns a clear "summaries unavailable" error.
    anthropic_api_key: str | None = os.getenv("ANTHROPIC_API_KEY")
    anthropic_model: str = os.getenv("SOURCED_ANTHROPIC_MODEL", "claude-sonnet-4-6")

    # NCBI E-utilities: no key required at low volume; a key raises the rate
    # limit from 3 to 10 req/s. https://www.ncbi.nlm.nih.gov/account/settings/
    ncbi_api_key: str | None = os.getenv("NCBI_API_KEY")

    # Unpaywall requires a contact email (not a key). OpenAlex uses the same
    # email for its "polite pool" (faster, more reliable responses).
    contact_email: str = os.getenv("SOURCED_CONTACT_EMAIL", "dev@example.com")

    # Semantic Scholar: optional key raises rate limits.
    semantic_scholar_api_key: str | None = os.getenv("SEMANTIC_SCHOLAR_API_KEY")

    # Mock mode: serve recorded fixtures instead of live APIs. Used for
    # offline development and the end-to-end tests.
    mock_mode: bool = os.getenv("SOURCED_MOCK", "0") == "1"
    fixtures_dir: str = os.getenv(
        "SOURCED_FIXTURES_DIR",
        os.path.join(os.path.dirname(os.path.dirname(__file__)), "fixtures"),
    )

    cache_ttl_seconds: int = int(os.getenv("SOURCED_CACHE_TTL", "3600"))
    candidate_pool_size: int = int(os.getenv("SOURCED_POOL_SIZE", "20"))
    results_top_n: int = int(os.getenv("SOURCED_TOP_N", "8"))
    min_results_threshold: int = 2  # below this → no-results state (spec)


settings = Settings()
