"""Environment-driven configuration. All third-party keys live server-side."""

from __future__ import annotations

import os


def _load_dotenv() -> None:
    """Read backend/.env into the environment if present.

    Kept dependency-free and import-time so it works however the app is
    launched — run.sh, `uvicorn` directly, or pytest. Real environment
    variables always win over the file.
    """
    path = os.path.join(os.path.dirname(os.path.dirname(__file__)), ".env")
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.readlines()
    except OSError:
        return
    for line in lines:
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        key, value = key.strip(), value.strip().strip("'\"")
        if key and value and key not in os.environ:
            os.environ[key] = value


_load_dotenv()


class Settings:
    # Which backend answers the two LLM calls (query reformulation and the
    # citation-grounded summary). Both are extraction-shaped tasks against a
    # fixed JSON schema, so a small local model is a reasonable fit and costs
    # nothing per query.
    #   ollama    — local model server (default; no key, no egress)
    #   openai    — any OpenAI-compatible endpoint; set base URL + key
    #   anthropic — the hosted path, when summary quality is worth the spend
    llm_provider: str = os.getenv("SOURCED_LLM_PROVIDER", "ollama")
    llm_model: str = os.getenv("SOURCED_LLM_MODEL", "qwen3:8b")
    llm_base_url: str = os.getenv("SOURCED_LLM_BASE_URL",
                                  "http://localhost:11434").rstrip("/")
    llm_api_key: str | None = os.getenv("SOURCED_LLM_API_KEY")

    # Eight abstracts plus the schema and instructions runs well past the 4k
    # default many local servers ship with; too small and the papers are
    # silently truncated, which is exactly how ungrounded claims appear.
    llm_context_tokens: int = int(os.getenv("SOURCED_LLM_CTX", "16384"))
    llm_timeout_seconds: float = float(os.getenv("SOURCED_LLM_TIMEOUT", "180"))
    # Reasoning models emit chain-of-thought ahead of the answer, which breaks
    # constrained JSON decoding.
    llm_disable_thinking: bool = os.getenv("SOURCED_LLM_NO_THINK", "1") == "1"

    # Only used when llm_provider == "anthropic".
    anthropic_api_key: str | None = os.getenv("ANTHROPIC_API_KEY")
    anthropic_model: str = os.getenv("SOURCED_ANTHROPIC_MODEL", "claude-opus-5")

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

    # Quality floor. `results_top_n` is a ceiling, not a quota: a result has to
    # earn its slot on both counts or it is dropped, so a thin question returns
    # three papers instead of three papers plus five that merely ranked 4th-8th.
    # Topical match is the stricter gate of the two — overall score tracks study
    # design and citations, which a well-credentialed but off-topic paper wins.
    min_result_score: float = float(os.getenv("SOURCED_MIN_SCORE", "0.35"))
    min_topical_match: float = float(os.getenv("SOURCED_MIN_MATCH", "0.5"))
    # Results must also stay within this fraction of the best result's score.
    # This is the gate that actually varies the count: absolute thresholds are
    # unreliable because plenty of records arrive with no abstract, so topical
    # overlap is computed from the title alone and lands low across the board.
    # A relative cutoff asks the question that matters instead — is this in the
    # same class as the best thing we found, or is it filler?
    relative_score_floor: float = float(os.getenv("SOURCED_REL_FLOOR", "0.72"))


settings = Settings()
