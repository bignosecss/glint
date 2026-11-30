"""Optional bearer-token gate.

Empty ``GLINT_AUTH_TOKEN`` means "no auth" — appropriate for a loopback or
Tailscale-only bind. Anything reachable from a shared network should set one.
"""

from __future__ import annotations

import secrets

from fastapi import Request

from .errors import GlintError


async def require_auth(request: Request) -> None:
    expected: str = request.app.state.glint.settings.auth_token
    if not expected:
        return
    header = request.headers.get("authorization", "")
    scheme, _, token = header.partition(" ")
    if scheme.lower() != "bearer" or not secrets.compare_digest(token.strip(), expected):
        raise GlintError(
            "unauthorized",
            "missing or invalid bearer token",
            status=401,
        )
