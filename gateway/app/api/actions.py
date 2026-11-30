"""The three text actions. Same plumbing, different prompts."""

from __future__ import annotations

import time
from collections.abc import Sequence

from fastapi import APIRouter, Depends, Request
from fastapi.responses import JSONResponse, StreamingResponse

from ..auth import require_auth
from ..core import prompts
from ..core.schemas import (
    ExplainRequest,
    Message,
    RewriteRequest,
    TranslateRequest,
)
from ..core.streaming import collect, stream_answer
from ..errors import GlintError
from ..logging import request_id_var

router = APIRouter(prefix="/v1", tags=["actions"], dependencies=[Depends(require_auth)])

_SSE_HEADERS = {
    "Cache-Control": "no-cache, no-transform",
    "X-Accel-Buffering": "no",
    "Connection": "keep-alive",
}


def _budget(action: str, text_len: int, ceiling: int) -> int:
    """Per-action output budget: long enough to finish, short enough to bound cost."""
    if action == "explain":
        return min(ceiling, 512)
    if action == "rewrite":
        return min(ceiling, max(160, int(text_len * 1.6) + 64))
    return min(ceiling, max(160, int(text_len * 2.2) + 96))


async def _respond(
    request: Request,
    *,
    action: str,
    messages: Sequence[Message],
    stream: bool,
    text_len: int,
) -> JSONResponse | StreamingResponse:
    state = request.app.state.glint
    settings = state.settings
    if text_len > settings.max_input_chars:
        raise GlintError(
            "input_too_long",
            f"text is {text_len} characters; the limit is {settings.max_input_chars}",
            status=413,
        )
    rid = request_id_var.get()
    max_tokens = _budget(action, text_len, settings.llm_max_tokens)

    if stream:
        return StreamingResponse(
            stream_answer(
                state.llm,
                messages,
                action=action,
                request_id=rid,
                model=settings.llm_model,
                max_tokens=max_tokens,
                temperature=settings.llm_temperature,
            ),
            media_type="text/event-stream",
            headers=_SSE_HEADERS,
        )

    started = time.perf_counter()
    text = await collect(
        state.llm,
        messages,
        action=action,
        max_tokens=max_tokens,
        temperature=settings.llm_temperature,
    )
    return JSONResponse(
        {
            "text": text,
            "request_id": rid,
            "model": settings.llm_model,
            "latency_ms": int((time.perf_counter() - started) * 1000),
        }
    )


@router.post("/translate")
async def translate(req: TranslateRequest, request: Request):
    messages = prompts.translate_messages(
        req.text, target=req.target, source=req.source, tone=req.tone
    )
    return await _respond(
        request, action="translate", messages=messages, stream=req.stream, text_len=len(req.text)
    )


@router.post("/explain")
async def explain(req: ExplainRequest, request: Request):
    messages = prompts.explain_messages(req.text, lang=req.lang, depth=req.depth)
    return await _respond(
        request, action="explain", messages=messages, stream=req.stream, text_len=len(req.text)
    )


@router.post("/rewrite")
async def rewrite(req: RewriteRequest, request: Request):
    messages = prompts.rewrite_messages(req.text, intent=req.intent, tone=req.tone)
    return await _respond(
        request, action="rewrite", messages=messages, stream=req.stream, text_len=len(req.text)
    )
