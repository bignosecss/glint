"""Application factory.

Dependency wiring happens once, here. Every other module receives what it
needs, which is what keeps routes testable and providers swappable.
"""

from __future__ import annotations

import logging
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, Response
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest

from .api import actions, health, tts
from .config import Settings, get_settings
from .errors import GlintError
from .logging import configure_logging, log, request_id_var
from .middleware import ObservabilityMiddleware
from .providers import build_llm, build_tts
from .state import AppState


def create_app(settings: Settings | None = None) -> FastAPI:
    settings = settings or get_settings()
    configure_logging(settings.log_level)

    state = AppState(
        settings=settings,
        llm=build_llm(settings),
        tts=build_tts(settings),
    )

    @asynccontextmanager
    async def lifespan(_: FastAPI) -> AsyncIterator[None]:
        log(
            "startup",
            model=settings.llm_model,
            action=f"{settings.llm_provider}/{settings.tts_mode}",
        )
        if settings.llm_provider == "stub":
            log(
                "stub_provider_active",
                level=logging.WARNING,
                action="answers are placeholders; set GLINT_LLM_PROVIDER=llamacpp",
            )
        yield
        await state.llm.aclose()
        await state.tts.aclose()
        log("shutdown", action="providers closed")

    app = FastAPI(
        title="Glint gateway",
        version=settings.version,
        description="Translation, explanation and speech for the Glint Mac app.",
        lifespan=lifespan,
        docs_url="/docs",
        openapi_url="/openapi.json",
    )
    app.state.glint = state

    app.add_middleware(ObservabilityMiddleware)
    if settings.cors_origins:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=[o.strip() for o in settings.cors_origins.split(",") if o.strip()],
            allow_methods=["GET", "POST"],
            allow_headers=["authorization", "content-type", "x-request-id"],
        )

    @app.exception_handler(GlintError)
    async def glint_error_handler(_: Request, exc: GlintError) -> JSONResponse:
        return JSONResponse(
            {
                "error": {
                    "code": exc.code,
                    "message": exc.message,
                    "request_id": request_id_var.get(),
                    **exc.extra,
                }
            },
            status_code=exc.status,
        )

    @app.exception_handler(RequestValidationError)
    async def validation_handler(_: Request, exc: RequestValidationError) -> JSONResponse:
        return JSONResponse(
            {
                "error": {
                    "code": "invalid_request",
                    "message": "request body failed validation",
                    "request_id": request_id_var.get(),
                    "details": exc.errors(),
                }
            },
            status_code=422,
        )

    app.include_router(health.router)
    app.include_router(actions.router)
    app.include_router(tts.router)

    @app.get("/metrics", include_in_schema=False)
    async def metrics_endpoint() -> Response:
        return Response(
            content=generate_latest(),
            headers={"Content-Type": CONTENT_TYPE_LATEST},
        )

    @app.get("/", include_in_schema=False)
    async def index() -> dict[str, str]:
        return {"service": "glint-gateway", "docs": "/docs", "health": "/healthz"}

    return app


app = create_app()
