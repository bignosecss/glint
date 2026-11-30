"""SSE framing and the single code path that streams a model answer.

Both the streaming and the JSON responses are produced from the same async
generator, so there is exactly one place where deltas, metrics, first-token
timing and error envelopes are handled.
"""

from __future__ import annotations

import json
import time
from collections.abc import AsyncIterator, Sequence
from typing import Any

from .. import metrics
from ..errors import GlintError
from ..providers.base import ChatProvider
from .schemas import Message


def sse(event: dict[str, Any]) -> str:
    return f"data: {json.dumps(event, ensure_ascii=False)}\n\n"


async def stream_answer(
    provider: ChatProvider,
    messages: Sequence[Message],
    *,
    action: str,
    request_id: str,
    model: str,
    max_tokens: int,
    temperature: float,
) -> AsyncIterator[str]:
    """Yield SSE frames. Always terminates with ``done`` or ``error``."""
    started = time.perf_counter()
    yield sse({"type": "start", "request_id": request_id})
    parts: list[str] = []
    first_token_seen = False
    try:
        async for delta in provider.stream(
            messages, max_tokens=max_tokens, temperature=temperature
        ):
            if not first_token_seen:
                first_token_seen = True
                metrics.LLM_FIRST_TOKEN.labels(action).observe(time.perf_counter() - started)
            parts.append(delta)
            yield sse({"type": "delta", "text": delta})
    except GlintError as exc:
        metrics.ACTION_COUNT.labels(action, "error").inc()
        yield sse(
            {
                "type": "error",
                "error": {"code": exc.code, "message": exc.message, "request_id": request_id},
            }
        )
        return

    text = "".join(parts)
    metrics.LLM_OUTPUT_CHARS.labels(action).inc(len(text))
    metrics.ACTION_COUNT.labels(action, "ok").inc()
    yield sse(
        {
            "type": "done",
            "text": text,
            "request_id": request_id,
            "model": model,
            "latency_ms": int((time.perf_counter() - started) * 1000),
        }
    )


async def collect(
    provider: ChatProvider,
    messages: Sequence[Message],
    *,
    action: str,
    max_tokens: int,
    temperature: float,
) -> str:
    """Non-streaming path: same provider call, no framing."""
    started = time.perf_counter()
    parts: list[str] = []
    first = True
    try:
        async for delta in provider.stream(
            messages, max_tokens=max_tokens, temperature=temperature
        ):
            if first:
                first = False
                metrics.LLM_FIRST_TOKEN.labels(action).observe(time.perf_counter() - started)
            parts.append(delta)
    except GlintError:
        metrics.ACTION_COUNT.labels(action, "error").inc()
        raise
    text = "".join(parts)
    metrics.LLM_OUTPUT_CHARS.labels(action).inc(len(text))
    metrics.ACTION_COUNT.labels(action, "ok").inc()
    return text
