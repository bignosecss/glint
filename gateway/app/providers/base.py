"""Provider contracts.

Two narrow protocols keep the HTTP layer free of vendor knowledge: swap the
model server by adding an adapter, not by editing routes.
"""

from __future__ import annotations

from collections.abc import AsyncIterator, Sequence
from typing import Protocol

from ..core.schemas import Message


class ChatProvider(Protocol):
    name: str

    def stream(
        self,
        messages: Sequence[Message],
        *,
        max_tokens: int,
        temperature: float,
    ) -> AsyncIterator[str]: ...

    async def health(self) -> bool: ...

    async def aclose(self) -> None: ...


class TTSProvider(Protocol):
    name: str

    async def synthesize(
        self, text: str, *, voice: str | None, speed: float, fmt: str
    ) -> bytes: ...

    async def health(self) -> bool: ...

    async def aclose(self) -> None: ...
