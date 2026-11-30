"""Liveness, readiness, version and capability discovery.

``/healthz`` never touches a dependency: it answers "is this process alive".
``/readyz`` does, so orchestrators and ``scripts/wait-ready.sh`` can tell
"started" from "usable".
"""

from __future__ import annotations

import time

from fastapi import APIRouter, Request
from fastapi.responses import JSONResponse

from ..core.prompts import LANG_NAMES
from ..core.schemas import Capabilities

router = APIRouter(tags=["ops"])


@router.get("/healthz")
async def healthz() -> dict[str, str]:
    return {"status": "ok"}


@router.get("/readyz")
async def readyz(request: Request) -> JSONResponse:
    state = request.app.state.glint
    llm_ok = await state.llm.health()
    tts_ok = await state.tts.health() if state.tts_enabled else None
    ready = llm_ok and (tts_ok is not False)
    body = {
        "status": "ready" if ready else "degraded",
        "llm": "ok" if llm_ok else "unavailable",
        "llm_provider": state.llm.name,
        "tts": "disabled" if tts_ok is None else ("ok" if tts_ok else "unavailable"),
        "uptime_s": int(time.time() - state.started_at),
    }
    return JSONResponse(body, status_code=200 if ready else 503)


@router.get("/version")
async def version(request: Request) -> dict[str, object]:
    state = request.app.state.glint
    return {
        "version": state.settings.version,
        "git_sha": state.settings.git_sha,
        "llm_provider": state.llm.name,
        "llm_model": state.settings.llm_model,
        "tts_mode": state.settings.tts_mode,
        "uptime_s": int(time.time() - state.started_at),
    }


@router.get("/v1/capabilities", response_model=Capabilities)
async def capabilities(request: Request) -> Capabilities:
    state = request.app.state.glint
    return Capabilities(
        actions=["translate", "explain", "rewrite"],
        tts=state.tts_enabled,
        tts_name=state.tts.name,
        model=state.settings.llm_model,
        default_target=state.settings.default_target,
        target_langs=list(LANG_NAMES),
        max_input_chars=state.settings.max_input_chars,
        stub=state.llm.name == "stub",
    )
