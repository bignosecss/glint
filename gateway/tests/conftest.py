from __future__ import annotations

import pytest
from httpx import ASGITransport, AsyncClient

from app.config import Settings
from app.main import create_app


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
