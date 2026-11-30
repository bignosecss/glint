from __future__ import annotations

import json

import pytest
from httpx import AsyncClient

from app.config import Settings
from app.main import create_app

from .conftest import make_settings


async def test_translate_json(client: AsyncClient) -> None:
    response = await client.post(
        "/v1/translate", json={"text": "hello", "stream": False, "target": "zh-Hans"}
    )
    assert response.status_code == 200
    body = response.json()
    assert body["text"].startswith("[stub] hello")
    assert body["model"] == "stub-model"
    assert response.headers["x-request-id"]


async def test_translate_stream_emits_delta_and_done(client: AsyncClient) -> None:
    async with client.stream(
        "POST", "/v1/translate", json={"text": "hello world", "stream": True}
    ) as response:
        assert response.status_code == 200
        assert response.headers["content-type"].startswith("text/event-stream")
        events = [
            json.loads(line[5:])
            async for line in response.aiter_lines()
            if line.startswith("data:")
        ]

    assert events[0]["type"] == "start"
    assert any(e["type"] == "delta" for e in events)
    done = events[-1]
    assert done["type"] == "done"
    assert done["text"].startswith("[stub] hello world")
    assert done["latency_ms"] >= 0


async def test_explain_and_rewrite_reach_the_model(client: AsyncClient, app) -> None:
    explain = await client.post(
        "/v1/explain", json={"text": "entropy", "stream": False, "depth": "deep"}
    )
    rewrite = await client.post(
        "/v1/rewrite", json={"text": "teh cat", "stream": False, "intent": "grammar"}
    )
    assert explain.status_code == 200
    assert rewrite.status_code == 200

    calls = app.state.glint.llm.calls
    assert "curious reader" in calls[0][0]["content"]
    assert "Under 150 words" in calls[0][0]["content"]
    assert "proofreader" in calls[1][0]["content"]


async def test_input_limit_is_enforced(client: AsyncClient) -> None:
    response = await client.post("/v1/translate", json={"text": "x" * 101, "stream": False})
    assert response.status_code == 413
    assert response.json()["error"]["code"] == "input_too_long"


async def test_empty_text_is_rejected(client: AsyncClient) -> None:
    response = await client.post("/v1/translate", json={"text": "", "stream": False})
    assert response.status_code == 422
    assert response.json()["error"]["code"] == "invalid_request"


async def test_auth_required_when_token_is_set() -> None:
    app = create_app(make_settings(auth_token="s3cret"))
    from httpx import ASGITransport

    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://glint.test") as client:
        denied = await client.post("/v1/translate", json={"text": "hi", "stream": False})
        allowed = await client.post(
            "/v1/translate",
            json={"text": "hi", "stream": False},
            headers={"Authorization": "Bearer s3cret"},
        )
        health = await client.get("/healthz")

    assert denied.status_code == 401
    assert denied.json()["error"]["code"] == "unauthorized"
    assert allowed.status_code == 200
    assert health.status_code == 200


@pytest.mark.parametrize("action", ["translate", "explain", "rewrite"])
async def test_streaming_survives_provider_failure(action: str, monkeypatch) -> None:
    app = create_app(make_settings())

    async def boom(*_args, **_kwargs):
        from app.errors import UpstreamError

        raise UpstreamError("llm_unreachable", "model server down")
        yield  # pragma: no cover

    monkeypatch.setattr(app.state.glint.llm, "stream", boom)
    from httpx import ASGITransport

    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://glint.test") as client:
        response = await client.post(f"/v1/{action}", json={"text": "hi", "stream": True})

    assert response.status_code == 200
    assert '"type": "error"' in response.text
    assert "llm_unreachable" in response.text


async def test_error_envelope_for_non_stream_failure(monkeypatch) -> None:
    app = create_app(make_settings())

    async def boom(*_args, **_kwargs):
        from app.errors import UpstreamError

        raise UpstreamError("llm_timeout", "model server timed out")
        yield  # pragma: no cover

    monkeypatch.setattr(app.state.glint.llm, "stream", boom)
    from httpx import ASGITransport

    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://glint.test") as client:
        response = await client.post("/v1/translate", json={"text": "hi", "stream": False})

    assert response.status_code == 502
    assert response.json()["error"]["code"] == "llm_timeout"


def test_settings_defaults_are_inert() -> None:
    settings = Settings()
    assert settings.tts_mode == "none"
    assert settings.auth_token == ""
