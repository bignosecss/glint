"""Wire contract, shared by the HTTP layer and the model adapters."""

from __future__ import annotations

from typing import Literal, TypedDict

from pydantic import BaseModel, Field


class Message(TypedDict):
    role: str
    content: str


class _Base(BaseModel):
    text: str = Field(min_length=1)
    stream: bool = True


class TranslateRequest(_Base):
    target: str | None = None
    source: str = "auto"
    tone: str | None = None


class ExplainRequest(_Base):
    lang: str | None = None
    depth: Literal["brief", "deep"] = "brief"


class RewriteRequest(_Base):
    intent: Literal["grammar", "tone"] = "grammar"
    tone: str | None = None


class TTSRequest(BaseModel):
    text: str = Field(min_length=1, max_length=2000)
    voice: str | None = None
    speed: float = Field(default=1.0, ge=0.5, le=2.0)
    format: Literal["wav", "mp3", "opus"] = "wav"


class Capabilities(BaseModel):
    actions: list[str]
    tts: bool
    tts_name: str
    model: str
    default_target: str
    target_langs: list[str]
    max_input_chars: int
    stub: bool = False
