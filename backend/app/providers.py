"""LLM backends behind one small interface.

Sourced only ever asks a model for one thing: JSON matching a schema. That
narrow surface is what makes the backend swappable, so the choice of model is
a deployment decision rather than a code change.

Three providers:

* ``ollama``    — a model running locally. No key, no egress, no per-token
                  cost. The default.
* ``openai``    — any OpenAI-compatible ``/chat/completions`` endpoint. Covers
                  the free hosted tiers (Groq, Gemini's compat endpoint,
                  OpenRouter, Cerebras) and other local servers (LM Studio,
                  llama.cpp ``--server``) with only a base URL change.
* ``anthropic`` — the original path, kept for when summary quality matters
                  more than cost.

Every provider returns a parsed ``dict``. Schema *enforcement* varies by
backend — Ollama constrains generation against the schema, hosted endpoints
vary in support — so callers must still validate what comes back rather than
trusting the shape. See ``llm.summarize``.
"""

from __future__ import annotations

import json
import re
import logging
from typing import Any

import httpx

from .config import settings

log = logging.getLogger("sourced.providers")


class LLMUnavailable(Exception):
    """No model could be reached, or it returned something unusable."""


class LLMRateLimited(LLMUnavailable):
    """The provider is throttling us — distinct because it is temporary.

    A subclass so every existing `except LLMUnavailable` still catches it,
    while the API layer can tell the user to retry in a moment instead of
    showing them a raw HTTP error.
    """

    def __init__(self, retry_after: int = 20):
        self.retry_after = retry_after
        super().__init__("The summarization model is rate-limited right now. "
                         "Try again in a moment.")


def _is_unknown_model(response: httpx.Response) -> bool:
    """True when the host is rejecting the model name, not the request shape.

    Providers signal this inconsistently — 404 with `model_not_found`, or 400
    with prose — so both the code and the body are consulted, and the check is
    kept narrow enough that a genuine response-format rejection still falls
    through to the next variant.
    """
    if response.status_code not in (400, 404):
        return False
    body = response.text[:600].lower()
    return ("model_not_found" in body
            or "does not exist" in body
            or ("model" in body and "not found" in body)
            or ("unknown model" in body))


def _retry_after(response: httpx.Response, default: int = 20) -> int:
    raw = response.headers.get("Retry-After", "")
    try:
        return max(1, min(300, int(float(raw))))
    except (TypeError, ValueError):
        return default


async def complete_json(system: str, user: str, schema: dict,
                        max_tokens: int = 4096, model: str = "") -> dict:
    """Ask the configured provider for JSON matching `schema`.

    `model` names one for a hosted endpoint to use instead of the main one, and
    with no fallback, so its use never counts against the others' limits.
    """
    provider = settings.llm_provider
    if model and provider == "openai":
        return await _openai_request(model, system, user, schema, max_tokens)
    ask = {"ollama": _ollama, "openai": _openai_compatible,
           "anthropic": _anthropic}.get(provider)
    if ask:
        return await ask(system, user, schema, max_tokens)
    raise LLMUnavailable(f"Unknown SOURCED_LLM_PROVIDER: {provider!r}")


def _parse(text: str) -> dict:
    """Parse a model's JSON, tolerating the usual small deviations.

    Even with constrained decoding, hosted endpoints sometimes wrap output in
    a markdown fence or prepend a sentence. Slicing to the outermost braces
    recovers those without inviting a regex parser.

    Reasoning models are the awkward case over an OpenAI-compatible API: there
    is no standard way to turn thinking off, so they emit a `<think>` block
    ahead of the answer. Ollama's native endpoint takes `think: false`; here
    the block has to be stripped instead.
    """
    text = re.sub(r"<think>.*?</think>", "", text, flags=re.DOTALL).strip()
    if text.startswith("```"):
        text = text.split("\n", 1)[-1].rsplit("```", 1)[0]
    try:
        data = json.loads(text)
    except json.JSONDecodeError:
        start, end = text.find("{"), text.rfind("}")
        if start == -1 or end <= start:
            raise LLMUnavailable("Model did not return JSON.")
        try:
            data = json.loads(text[start:end + 1])
        except json.JSONDecodeError as e:
            raise LLMUnavailable(f"Model returned malformed JSON: {e}") from e
    if not isinstance(data, dict):
        raise LLMUnavailable("Model returned JSON that isn't an object.")
    return data


# ---------------------------------------------------------------------------
# Ollama (local)
# ---------------------------------------------------------------------------

async def _ollama(system: str, user: str, schema: dict, max_tokens: int) -> dict:
    body: dict[str, Any] = {
        "model": settings.llm_model,
        "messages": [
            {"role": "system", "content": system},
            {"role": "user", "content": user},
        ],
        "stream": False,
        # Ollama constrains generation to the schema, which is the closest
        # local equivalent of a structured-output guarantee.
        "format": schema,
        # Keeps the weights resident between requests, so the next call skips
        # the reload and can reuse the cached prompt prefix.
        "keep_alive": settings.llm_keep_alive,
        "options": {
            "temperature": 0.2,          # near-deterministic: this is extraction
            "num_ctx": settings.llm_context_tokens,
            "num_predict": max_tokens,
        },
    }
    # Reasoning models emit their chain of thought before the answer, which
    # collides with constrained JSON decoding. Ask for it off; older Ollama
    # builds reject the field, so retry without it rather than hard-failing.
    attempts = [{**body, "think": False}, body] if settings.llm_disable_thinking else [body]

    last: Exception | None = None
    for payload in attempts:
        try:
            async with httpx.AsyncClient(timeout=settings.llm_timeout_seconds) as client:
                r = await client.post(f"{settings.llm_base_url}/api/chat", json=payload)
                if r.status_code == 400:
                    last = LLMUnavailable(f"Ollama rejected the request: {r.text[:200]}")
                    continue
                r.raise_for_status()
                return _parse(r.json()["message"]["content"])
        except httpx.ConnectError as e:
            raise LLMUnavailable(
                f"No local model server at {settings.llm_base_url}. "
                "Start one with `ollama serve`, or set SOURCED_LLM_PROVIDER."
            ) from e
        except httpx.TimeoutException as e:
            raise LLMUnavailable("Ollama took too long to answer.") from e
        except (httpx.HTTPError, ValueError, LookupError, TypeError) as e:
            last = e
    raise LLMUnavailable(f"Ollama request failed: {last}")


# ---------------------------------------------------------------------------
# OpenAI-compatible (Groq, Gemini compat, OpenRouter, Cerebras, LM Studio, …)
# ---------------------------------------------------------------------------

async def _openai_compatible(system: str, user: str, schema: dict,
                             max_tokens: int) -> dict:
    """Ask the main model, moving to the fallback one if it is throttled."""
    try:
        return await _openai_request(settings.llm_model, system, user, schema,
                                     max_tokens)
    except LLMRateLimited as limited:
        fallback = settings.llm_fallback_model
        if not fallback or fallback == settings.llm_model:
            raise
        log.info("%s is throttled; using %s", settings.llm_model, fallback)
        try:
            return await _openai_request(fallback, system, user, schema,
                                         max_tokens)
        except LLMUnavailable as e:
            # The caller can act on "busy, retry in N seconds". It can't act
            # on the spare model being missing.
            log.warning("fallback model failed: %s", e)
            raise limited from e


async def _openai_request(model: str, system: str, user: str, schema: dict,
                          max_tokens: int) -> dict:
    # Without native schema support the schema goes in the prompt. Native
    # json_schema support is uneven across the free tiers (Groq's
    # llama-3.3-70b rejects it), and generic json_object mode only guarantees
    # *valid* JSON, not the right keys — a model left to itself returns
    # "search_queries" where the code reads "queries". Stating the schema in
    # the prompt fixes the key names on every endpoint, and the literal word
    # "json" it contains also satisfies Groq's json_object requirement that the
    # prompt mention JSON.
    schema_instruction = (
        "\n\nRespond with a single JSON object, and nothing else — no prose, "
        "no markdown fences. It must match this JSON schema exactly, using "
        "these exact keys:\n" + json.dumps(schema)
    )
    def messages(system_text: str) -> list[dict]:
        return [{"role": "system", "content": system_text},
                {"role": "user", "content": user}]

    base = {
        "model": model,
        "messages": messages(system + schema_instruction),
        "temperature": 0.2,
        "max_tokens": max_tokens,
    }
    if "gpt-oss" in model:
        # These always reason first. This is extraction, so deep reasoning
        # adds seconds and spends the rate limit without improving the answer.
        base["reasoning_effort"] = "low"
    elif "qwen3" in model and "groq.com" in settings.llm_base_url:
        base["reasoning_effort"] = "none"
    headers = {"Content-Type": "application/json"}
    if settings.llm_api_key:
        headers["Authorization"] = f"Bearer {settings.llm_api_key}"

    # Degrade in steps: native strict schema → generic JSON mode → plain text.
    # The strict variant enforces the schema itself, so it isn't repeated in
    # the prompt and paid for twice. The others carry it there, so even plain
    # text produces correctly-keyed JSON; `_parse` plus the caller's
    # validation cover the rest.
    variants = [
        {**base, "messages": messages(system), "response_format": {
            "type": "json_schema",
            "json_schema": {"name": "sourced_response", "schema": schema,
                            "strict": True},
        }},
        {**base, "response_format": {"type": "json_object"}},
        base,
    ]

    last: Exception | None = None
    async with httpx.AsyncClient(timeout=settings.llm_timeout_seconds) as client:
        for payload in variants:
            try:
                r = await client.post(f"{settings.llm_base_url}/chat/completions",
                                      json=payload, headers=headers)
                if r.status_code == 429:
                    # Not a format problem, so trying the other variants just
                    # burns more of a budget that is already exhausted.
                    raise LLMRateLimited(_retry_after(r))
                if _is_unknown_model(r):
                    # Not a format problem: the host does not have this model,
                    # so every variant will fail the same way. Degrading
                    # through them turns a one-line config error into a
                    # generic "LLM request failed" — which is how a
                    # decommissioned model once broke synthesis silently.
                    raise LLMUnavailable(
                        f"{settings.llm_base_url} has no model "
                        f"'{model}'. Set SOURCED_LLM_MODEL to one "
                        "this host serves — a model name is per-provider, so "
                        "changing SOURCED_LLM_BASE_URL means changing it too."
                    )
                if r.status_code in (400, 404, 422):
                    # Almost always "this endpoint doesn't do that response
                    # format" — try the next, simpler shape.
                    last = LLMUnavailable(f"{r.status_code}: {r.text[:200]}")
                    continue
                if r.status_code in (401, 403):
                    raise LLMUnavailable(
                        "The LLM endpoint rejected the credentials "
                        "(check SOURCED_LLM_API_KEY)."
                    )
                r.raise_for_status()
                message = r.json()["choices"][0]["message"]
                content = message.get("content") or ""
                if not content.strip():
                    # Seen on endpoints that accept `json_schema` but don't
                    # honour it: HTTP 200, reasoning populated, answer empty.
                    # Deliberately *not* substituting the reasoning field —
                    # that's chain-of-thought, not the response.
                    last = LLMUnavailable("Endpoint returned no content for "
                                          "this response_format.")
                    continue
                # A parse failure means this format didn't work either, so fall
                # through to the next variant rather than aborting the chain.
                try:
                    return _parse(content)
                except LLMUnavailable as e:
                    last = e
                    continue
            except httpx.ConnectError as e:
                raise LLMUnavailable(
                    f"Could not reach {settings.llm_base_url}."
                ) from e
            except httpx.TimeoutException as e:
                # Another format would wait just as long, and the app gives
                # up before a second full timeout has passed.
                raise LLMUnavailable(
                    f"{settings.llm_base_url} took too long to answer.") from e
            except (httpx.HTTPError, ValueError, LookupError, TypeError,
                    AttributeError) as e:
                last = e
    raise LLMUnavailable(f"LLM request failed: {last}")


# ---------------------------------------------------------------------------
# Anthropic
# ---------------------------------------------------------------------------

async def _anthropic(system: str, user: str, schema: dict, max_tokens: int) -> dict:
    if not settings.anthropic_api_key:
        raise LLMUnavailable(
            "SOURCED_LLM_PROVIDER=anthropic but ANTHROPIC_API_KEY is not set."
        )
    import anthropic as anthropic_sdk

    client = anthropic_sdk.AsyncAnthropic(api_key=settings.anthropic_api_key)
    try:
        response = await client.messages.create(
            model=settings.anthropic_model,
            max_tokens=max_tokens,
            output_config={"format": {"type": "json_schema", "schema": schema}},
            system=system,
            messages=[{"role": "user", "content": user}],
        )
    except anthropic_sdk.RateLimitError as e:
        raise LLMRateLimited(_retry_after(e.response)) from e
    except anthropic_sdk.AnthropicError as e:
        raise LLMUnavailable(f"Anthropic request failed: {e}") from e
    if response.stop_reason == "refusal":
        raise LLMUnavailable("The request was declined.")
    return _parse("".join(b.text for b in response.content if b.type == "text"))
