from __future__ import annotations

import os

import pytest
from httpx import ASGITransport, AsyncClient

from app.config import Settings
from app.main import create_app


@pytest.fixture(autouse=True)
def _scrub_ambient_glint(monkeypatch: pytest.MonkeyPatch) -> None:
    """A developer's sourced .env must not change a test's outcome.

    Tests run with the same shell that AGENTS.md tells people to `source
    .env` in, so a real GLINT_AUTH_TOKEN or GLINT_VERSION would otherwise
    break default-value tests.
    """
    for key in list(os.environ):
        if key.startswith("GLINT_"):
            monkeypatch.delenv(key, raising=False)


def make_settings(**overrides) -> Settings:
    base = {
        "llm_provider": "stub",
        "tts_mode": "none",
        "llm_model": "stub-model",
        "auth_token": "",
        "max_input_chars": 100,
    }
    base.update(overrides)
    return Settings(**base)


@pytest.fixture
def app():
    return create_app(make_settings())


@pytest.fixture
async def client(app):
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://glint.test") as c:
        yield c
