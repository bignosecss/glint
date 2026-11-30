"""Text-to-speech adapters.

``openai`` targets the widely-implemented ``POST /audio/speech`` shape, so
any server speaking it is drop-in — but the server must phonemise Mandarin
itself: prebuilt ones that lean on espeak (speaches among them) fail Chinese
requests, which is why the repo ships its own tts/ wrapper (docs/RUNBOOK.md).
``none`` keeps the endpoint present but disabled, which the Mac app detects
via ``/v1/capabilities`` and replaces with the system voice.
"""

from __future__ import annotations

import httpx

from ..errors import GlintError, TTSError


class DisabledTTSProvider:
    name = "none"

    async def synthesize(self, text: str, *, voice: str | None, speed: float, fmt: str) -> bytes:
        raise GlintError(
            "tts_disabled",
            "text-to-speech is not configured on this gateway",
            status=503,
        )

    async def health(self) -> bool:
        return False

    async def aclose(self) -> None:
        return None


class OpenAISpeechProvider:
    name = "openai"

    def __init__(
        self,
        base_url: str,
        api_key: str,
        model: str,
        default_voice: str,
        *,
        timeout_s: float,
    ) -> None:
        self.model = model
        self.default_voice = default_voice
        headers = {"Authorization": f"Bearer {api_key}"} if api_key else {}
        self._client = httpx.AsyncClient(
            base_url=base_url.rstrip("/"),
            headers=headers,
            timeout=httpx.Timeout(timeout_s, connect=5.0),
        )

    async def synthesize(self, text: str, *, voice: str | None, speed: float, fmt: str) -> bytes:
        payload: dict[str, object] = {
            "model": self.model,
            "input": text,
            "response_format": fmt,
            "speed": speed,
        }
        # Omitting voice lets the server pick by language; an empty string would
        # otherwise force one voice onto every sentence.
        chosen = voice or self.default_voice
        if chosen:
            payload["voice"] = chosen
        try:
            response = await self._client.post("/audio/speech", json=payload)
        except httpx.TimeoutException as exc:
            raise TTSError("tts_timeout", "speech server timed out") from exc
        except httpx.HTTPError as exc:
            raise TTSError("tts_unreachable", f"cannot reach speech server: {exc}") from exc
        if response.status_code >= 400:
            raise TTSError(
                "tts_http_error",
                f"speech server returned {response.status_code}: {response.text[:300]}",
            )
        if not response.content:
            raise TTSError("tts_empty", "speech server returned no audio")
        return response.content

    async def health(self) -> bool:
        try:
            response = await self._client.get("/models")
        except httpx.HTTPError:
            # Many speech servers do not implement /models; treat a 404 as alive.
            return True
        return response.status_code < 500

    async def aclose(self) -> None:
        await self._client.aclose()
