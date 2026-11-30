"""OpenAI-compatible chat-completions adapter.

Works unchanged against llama.cpp's ``llama-server``, vLLM, LM Studio, or
anything else that speaks ``/v1/chat/completions`` with SSE deltas. That is
the whole point of doing it this way: the model server becomes a replaceable
dependency rather than an assumption.
"""

from __future__ import annotations

import json
from collections.abc import AsyncIterator, Sequence

import httpx

from ..core.schemas import Message
from ..errors import UpstreamError


class LlamaCppChatProvider:
    name = "llamacpp"

    def __init__(
        self,
        base_url: str,
        api_key: str,
        model: str,
        *,
        timeout_s: float,
        health_timeout_s: float = 2.0,
    ) -> None:
        self.model = model
        headers = {"Authorization": f"Bearer {api_key}"} if api_key else {}
        self._llm = httpx.AsyncClient(
            base_url=base_url.rstrip("/"),
            headers=headers,
            timeout=httpx.Timeout(timeout_s, connect=5.0),
        )
        self._probe = httpx.AsyncClient(
            base_url=base_url.rstrip("/"),
            headers=headers,
            timeout=httpx.Timeout(health_timeout_s, connect=health_timeout_s),
        )

    async def stream(
        self,
        messages: Sequence[Message],
        *,
        max_tokens: int,
        temperature: float,
    ) -> AsyncIterator[str]:
        payload = {
            "model": self.model,
            "messages": list(messages),
            "stream": True,
            "max_tokens": max_tokens,
            "temperature": temperature,
        }
        try:
            async with self._llm.stream("POST", "/chat/completions", json=payload) as response:
                if response.status_code >= 400:
                    body = (await response.aread())[:300]
                    raise UpstreamError(
                        "llm_http_error",
                        f"model server returned {response.status_code}: "
                        f"{body.decode('utf-8', 'replace')}",
                    )
                async for line in response.aiter_lines():
                    if not line.startswith("data:"):
                        continue
                    data = line[5:].strip()
                    if not data or data == "[DONE]":
                        continue
                    try:
                        chunk = json.loads(data)
                    except json.JSONDecodeError:
                        continue
                    choices = chunk.get("choices") or []
                    if not choices:
                        continue
                    delta = choices[0].get("delta") or {}
                    text = delta.get("content")
                    if text:
                        yield text
        except httpx.TimeoutException as exc:
            raise UpstreamError("llm_timeout", "model server timed out") from exc
        except httpx.HTTPError as exc:
            raise UpstreamError("llm_unreachable", f"cannot reach model server: {exc}") from exc

    async def health(self) -> bool:
        try:
            response = await self._probe.get("/models")
        except httpx.HTTPError:
            return False
        return response.status_code < 500

    async def aclose(self) -> None:
        await self._llm.aclose()
        await self._probe.aclose()
