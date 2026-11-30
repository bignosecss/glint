"""Provider factories: the only place that knows concrete adapter classes."""

from __future__ import annotations

from ..config import Settings
from ..core.schemas import Message
from .base import ChatProvider, TTSProvider
from .llamacpp import LlamaCppChatProvider
from .stub import StubChatProvider
from .tts import DisabledTTSProvider, OpenAISpeechProvider

__all__ = [
    "ChatProvider",
    "Message",
    "TTSProvider",
    "build_llm",
    "build_tts",
]


def build_llm(settings: Settings) -> ChatProvider:
    if settings.llm_provider == "stub":
        return StubChatProvider()
    return LlamaCppChatProvider(
        settings.llm_base_url,
        settings.llm_api_key,
        settings.llm_model,
        timeout_s=settings.llm_timeout_s,
        health_timeout_s=settings.llm_health_timeout_s,
    )


def build_tts(settings: Settings) -> TTSProvider:
    if settings.tts_mode == "none":
        return DisabledTTSProvider()
    return OpenAISpeechProvider(
        settings.tts_base_url,
        settings.tts_api_key,
        settings.tts_model,
        settings.tts_voice,
        timeout_s=settings.tts_timeout_s,
    )
