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


_MODEL_DEFAULTS = {
    "ollama": "qwen3:4b",
    "openai": "openai/gpt-oss-120b",       # Groq's largest chat model
    "anthropic": os.getenv("SOURCED_ANTHROPIC_MODEL", "claude-opus-5"),
}
_BASE_URL_DEFAULTS = {
    "ollama": "http://localhost:11434",
    # openai / anthropic have no universal host; openai must set one.
}


def _provider_model() -> str:
    explicit = os.getenv("SOURCED_LLM_MODEL")
    if explicit:
        return explicit
    provider = os.getenv("SOURCED_LLM_PROVIDER", "ollama")
    return _MODEL_DEFAULTS.get(provider, "qwen3:4b")


def _provider_base_url() -> str:
    explicit = os.getenv("SOURCED_LLM_BASE_URL")
    provider = os.getenv("SOURCED_LLM_PROVIDER", "ollama")
    # For a hosted provider the URL from .env is authoritative; for ollama the
    # local default is, so a stale hosted URL left in .env can't misroute it.
    if provider == "ollama":
        return _BASE_URL_DEFAULTS["ollama"].rstrip("/")
    return (explicit or "").rstrip("/")


class Settings:
    # Which backend answers the two LLM calls (query reformulation and the
    # citation-grounded summary). Both are extraction-shaped tasks against a
    # fixed JSON schema, so a small local model is a reasonable fit and costs
    # nothing per query.
    #   ollama    — local model server (default; no key, no egress)
    #   openai    — any OpenAI-compatible endpoint; set base URL + key
    #   anthropic — the hosted path, when summary quality is worth the spend
    llm_provider: str = os.getenv("SOURCED_LLM_PROVIDER", "ollama")
    # Model and base URL resolve per provider, so switching provider is one
    # line — you don't also have to swap the model string from a Groq name to
    # an Ollama tag and back. SOURCED_LLM_MODEL / SOURCED_LLM_BASE_URL still
    # override when set. Ollama: 4B over 8B measured ~14 vs ~6 tok/s on an M1,
    # and this is schema-constrained extraction, so speed wins; grounding is
    # enforced by validation downstream, not model size.
    llm_model: str = _provider_model()
    llm_base_url: str = _provider_base_url()
    llm_api_key: str | None = os.getenv("SOURCED_LLM_API_KEY")
    # Answers when the main model is throttled. Hosts meter each model
    # separately, so a second one is spare capacity rather than a longer wait:
    # Groq's free tier allows 8k tokens a minute, about two syntheses.
    llm_fallback_model: str = os.getenv(
        "SOURCED_LLM_FALLBACK_MODEL",
        "openai/gpt-oss-20b" if "groq.com" in _provider_base_url() else "")

    # Checks spelling and grammar before each search. Its own model, because
    # Groq's free tier allows each one 100 requests a day: sharing would leave
    # fewer searches and syntheses. Empty means the main model.
    llm_proofread_model: str = os.getenv(
        "SOURCED_LLM_PROOFREAD_MODEL",
        "qwen/qwen3.8-27b" if "groq.com" in _provider_base_url() else "")

    # Sized to the real prompt (~1.5–4k tokens once abstracts are trimmed).
    # Oversizing is not free: the KV cache is allocated up front, and going
    # from 4k to 16k cost about 30% of end-to-end time in testing.
    llm_context_tokens: int = int(os.getenv("SOURCED_LLM_CTX", "8192"))
    llm_timeout_seconds: float = float(os.getenv("SOURCED_LLM_TIMEOUT", "180"))

    # How long the server keeps the model resident. This is the single biggest
    # latency lever: it avoids a multi-second reload per request and lets the
    # server reuse the cached prompt prefix, which took a warm synthesis from
    # ~28s to ~7s in testing.
    llm_keep_alive: str = os.getenv("SOURCED_LLM_KEEP_ALIVE", "30m")

    # Abstracts are the bulk of the prompt, but this must clear an ordinary
    # one: cutting into the results makes the model misreport them. See
    # llm._trim_abstract.
    max_abstract_chars: int = int(os.getenv("SOURCED_MAX_ABSTRACT", "2600"))

    # Safety cap on papers fed to the summarizer. Deliberately equal to
    # results_top_n: trimming below it is a tempting way to cut prompt cost and
    # a bad trade, because ranking is imperfect and the paper that actually
    # answers the question is not reliably in the first few. Cutting to six
    # dropped an RCT at rank seven and left the model summarizing noise.
    summary_max_papers: int = int(os.getenv("SOURCED_SUMMARY_PAPERS", "8"))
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
