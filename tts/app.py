"""Kokoro TTS behind an OpenAI-compatible endpoint.

Why this exists instead of an off-the-shelf TTS server: Kokoro's Chinese needs
the misaki G2P stack, and the prebuilt servers we tried phonemise through
espeak, which has no Mandarin. This is a thin wrapper around the official
`kokoro` package, one pipeline per language, selected by the text itself.

Endpoint shape matches `POST /v1/audio/speech`, so the gateway does not care
which server is behind it.
"""

from __future__ import annotations

import io
import re
import threading
from typing import Literal

import numpy as np
import soundfile as sf
from fastapi import FastAPI, HTTPException, Response
from kokoro import KPipeline
from pydantic import BaseModel, Field

HAN = re.compile(r"[㐀-䶿一-鿿]")

DEFAULT_VOICES = {"zh": "zf_xiaoxiao", "en": "af_heart"}
LANG_CODE = {"zh": "z", "en": "a"}
SAMPLE_RATE = 24000

app = FastAPI(title="Glint TTS", version="0.1.0")

_pipelines: dict[str, KPipeline] = {}
_lock = threading.Lock()


def pipeline_for(language: str) -> KPipeline:
    with _lock:
        if language not in _pipelines:
            # KPipeline downloads from Hugging Face on first use; HF_HUB_CACHE
            # keeps the weights in the mounted volume.
            _pipelines[language] = KPipeline(lang_code=LANG_CODE[language])
        return _pipelines[language]


def language_of(text: str) -> str:
    return "zh" if HAN.search(text) else "en"


class SpeechRequest(BaseModel):
    model: str | None = None
    input: str = Field(min_length=1, max_length=2000)
    voice: str | None = None
    speed: float = Field(default=1.0, ge=0.5, le=2.0)
    response_format: Literal["wav"] = "wav"


@app.get("/healthz")
def healthz() -> dict[str, str]:
    return {"status": "ok", "loaded": ",".join(sorted(_pipelines))}


@app.get("/v1/models")
def models() -> dict[str, object]:
    return {"object": "list", "data": [{"id": "kokoro-82m", "object": "model"}]}


@app.post("/v1/audio/speech")
def speech(request: SpeechRequest) -> Response:
    language = language_of(request.input)
    voice = request.voice or DEFAULT_VOICES[language]

    try:
        chunks = [
            audio
            for _, _, audio in pipeline_for(language)(
                request.input, voice=voice, speed=request.speed
            )
            if audio is not None
        ]
    except Exception as error:  # noqa: BLE001 - surfaced as a 502 to the gateway
        raise HTTPException(status_code=502, detail=f"synthesis failed: {error}") from error

    if not chunks:
        raise HTTPException(status_code=502, detail="synthesis produced no audio")

    samples = np.concatenate([np.asarray(chunk, dtype=np.float32) for chunk in chunks])
    buffer = io.BytesIO()
    sf.write(buffer, samples, SAMPLE_RATE, format="WAV")
    return Response(
        content=buffer.getvalue(),
        media_type="audio/wav",
        headers={"Cache-Control": "no-store"},
    )
