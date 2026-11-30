"""Speech endpoint. Returns raw audio bytes, never JSON."""

from __future__ import annotations

from fastapi import APIRouter, Depends, Request, Response

from .. import metrics
from ..auth import require_auth
from ..core.schemas import TTSRequest
from ..errors import GlintError

router = APIRouter(prefix="/v1", tags=["tts"], dependencies=[Depends(require_auth)])

_MEDIA_TYPES = {"wav": "audio/wav", "mp3": "audio/mpeg", "opus": "audio/ogg"}


@router.post("/tts")
async def text_to_speech(req: TTSRequest, request: Request) -> Response:
    state = request.app.state.glint
    if not state.tts_enabled:
        raise GlintError(
            "tts_disabled",
            "text-to-speech is not configured on this gateway",
            status=503,
        )
    audio = await state.tts.synthesize(req.text, voice=req.voice, speed=req.speed, fmt=req.format)
    metrics.TTS_BYTES.inc(len(audio))
    return Response(
        content=audio,
        media_type=_MEDIA_TYPES[req.format],
        headers={"Cache-Control": "no-store"},
    )
