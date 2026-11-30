"""One exception type for anything the client is allowed to see.

Providers translate transport failures into these; the HTTP layer turns them
into a stable JSON envelope. Internal exception text never leaks verbatim
unless the code is explicitly a 5xx-from-upstream case, where the message is
already sanitised at the provider boundary.
"""

from __future__ import annotations

from typing import Any


class GlintError(Exception):
    def __init__(self, code: str, message: str, status: int = 500, **extra: Any) -> None:
        super().__init__(message)
        self.code = code
        self.message = message
        self.status = status
        self.extra = extra


class UpstreamError(GlintError):
    """A model server failed, timed out, or returned garbage."""

    def __init__(self, code: str, message: str, status: int = 502) -> None:
        super().__init__(code, message, status)


class TTSError(GlintError):
    def __init__(self, code: str, message: str, status: int = 502) -> None:
        super().__init__(code, message, status)
