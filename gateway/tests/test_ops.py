from __future__ import annotations

import pytest
from httpx import ASGITransport, AsyncClient

from app.main import create_app

from .conftest import make_settings


async def test_healthz_never_touches_dependencies(client: AsyncClient) -> None:
    response = await client.get("/healthz")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


async def test_readyz_reports_tts_disabled(client: AsyncClient) -> None:
    response = await client.get("/readyz")
    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "ready"
    assert body["llm"] == "ok"
    assert body["tts"] == "disabled"


async def test_readyz_is_503_when_llm_is_down(monkeypatch) -> None:
    app = create_app(make_settings())

    async def down() -> bool:
        return False

    monkeypatch.setattr(app.state.glint.llm, "health", down)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://glint.test") as client:
        response = await client.get("/readyz")

    assert response.status_code == 503
    assert response.json()["llm"] == "unavailable"


async def test_capabilities_drive_the_client_ui(client: AsyncClient) -> None:
    body = (await client.get("/v1/capabilities")).json()
    assert body["actions"] == ["translate", "explain", "rewrite"]
    assert body["tts"] is False
    assert body["default_target"] == "zh-Hans"
    assert "zh-Hans" in body["target_langs"]


async def test_version_exposes_build_identity(client: AsyncClient) -> None:
    body = (await client.get("/version")).json()
    assert body["llm_provider"] == "stub"
    assert body["version"] == "0.1.0"


async def test_tts_is_explicitly_disabled(client: AsyncClient) -> None:
    response = await client.post("/v1/tts", json={"text": "hello"})
    assert response.status_code == 503
    assert response.json()["error"]["code"] == "tts_disabled"


async def test_metrics_are_exposed(client: AsyncClient) -> None:
    await client.get("/healthz")
    await client.post("/v1/translate", json={"text": "hi", "stream": False})
    body = (await client.get("/metrics")).text
    assert "glint_http_requests_total" in body
    assert "glint_action_total" in body
    # Route templates, not raw paths, keep cardinality bounded.
    assert 'route="/v1/translate"' in body


def test_openai_tts_without_base_url_refuses_to_start():
    # The gateway must fail at startup with an error that names the knob, not
    # fall back to an unreachable default (the old http://tts:8880/v1).
    with pytest.raises(RuntimeError, match="GLINT_TTS_BASE_URL"):
        create_app(make_settings(tts_mode="openai", tts_base_url=""))


def test_openai_tts_with_base_url_starts():
    app = create_app(make_settings(tts_mode="openai", tts_base_url="http://127.0.0.1:8000/v1"))
    assert app is not None
