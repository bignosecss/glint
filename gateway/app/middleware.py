"""Pure-ASGI observability middleware.

Implemented without ``BaseHTTPMiddleware`` so streaming responses are not
buffered and still get timing and metrics.
"""

from __future__ import annotations

import time
import uuid

from starlette.datastructures import MutableHeaders
from starlette.types import ASGIApp, Message, Receive, Scope, Send

from . import metrics
from .logging import log, request_id_var


class ObservabilityMiddleware:
    def __init__(self, app: ASGIApp) -> None:
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        incoming = next((v for k, v in scope["headers"] if k == b"x-request-id"), b"").decode(
            "latin-1"
        )
        request_id = incoming[:64] or uuid.uuid4().hex[:12]
        token = request_id_var.set(request_id)
        started = time.perf_counter()
        status = 500

        async def send_wrapper(message: Message) -> None:
            nonlocal status
            if message["type"] == "http.response.start":
                status = message["status"]
                headers = MutableHeaders(scope=message)
                headers["X-Request-Id"] = request_id
                headers["Server-Timing"] = f"total;dur={(time.perf_counter() - started) * 1000:.1f}"
            await send(message)

        try:
            await self.app(scope, receive, send_wrapper)
        finally:
            duration = time.perf_counter() - started
            route = scope.get("route")
            route_path = getattr(route, "path", None) or scope.get("path", "-")
            method = scope.get("method", "-")
            metrics.REQUEST_COUNT.labels(method, route_path, str(status)).inc()
            metrics.REQUEST_LATENCY.labels(method, route_path).observe(duration)
            if route_path not in ("/metrics", "/healthz"):
                log(
                    "request",
                    method=method,
                    path=route_path,
                    status=status,
                    duration_ms=int(duration * 1000),
                )
            request_id_var.reset(token)
