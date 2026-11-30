"""Deterministic provider for tests, CI and `make dev`.

Lets the Mac app, the compose wiring and the observability stack be exercised
end to end on a laptop with no GPU and no model weights.
"""

from __future__ import annotations

import asyncio
from collections.abc import AsyncIterator, Sequence

from ..core.schemas import Message


class StubChatProvider:
    name = "stub"

    def __init__(self, delay_s: float = 0.0) -> None:
        self._delay = delay_s
        self.calls: list[list[Message]] = []

    async def stream(
        self,
        messages: Sequence[Message],
        *,
        max_tokens: int,
        temperature: float,
    ) -> AsyncIterator[str]:
        self.calls.append(list(messages))
        last_user = next((m["content"] for m in reversed(messages) if m["role"] == "user"), "")
        text = f"[stub] {last_user.strip()[:200]}"
        for start in range(0, len(text), 6):
            if self._delay:
                await asyncio.sleep(self._delay)
            yield text[start : start + 6]

    async def health(self) -> bool:
        return True

    async def aclose(self) -> None:
        return None
