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
    if not settings.tts_base_url.strip():
        # Fail at startup, not on the first read-aloud: the original default
        # pointed at a compose name that never resolves, so the failure only
        # surfaced as a connection error at request time.
        raise RuntimeError(
            "GLINT_TTS_BASE_URL is not set, but GLINT_TTS_MODE=openai needs a "
            "speech server address (e.g. http://<host>:8000/v1). The tts "
            "compose service runs on the host network, so the service name "
            "does not resolve; point at the address tts binds (GLINT_TTS_BIND, "
            "see .env.example and docs/RUNBOOK.md)."
        )
    return OpenAISpeechProvider(
        settings.tts_base_url,
        settings.tts_api_key,
        settings.tts_model,
        settings.tts_voice,
        timeout_s=settings.tts_timeout_s,
    )
