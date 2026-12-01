"""Typed, env-driven configuration.

Every knob is an env var prefixed with ``GLINT_``. Defaults are safe for a
single-machine deployment; nothing here reaches out to the network.
"""

from __future__ import annotations

from functools import lru_cache
from typing import Literal

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="GLINT_", env_file=".env", extra="ignore")

    # identity ---------------------------------------------------------------
    # deploy.sh injects the git-derived version; "dev" is what a bare local run
    # reports rather than a release number it cannot know.
    version: str = "dev"
    git_sha: str = "dev"

    # llm provider -----------------------------------------------------------
    # "llamacpp" speaks the OpenAI chat-completions API, so any compatible
    # server (llama.cpp, vLLM, LM Studio) works without code changes.
    # "stub" is a deterministic fake used by tests and smoke runs.
    llm_provider: Literal["llamacpp", "stub"] = "llamacpp"
    llm_base_url: str = "http://llama:8080/v1"
    llm_api_key: str = "local"
    llm_model: str = "local-model"
    llm_timeout_s: float = 120.0
    llm_temperature: float = 0.2
    llm_max_tokens: int = 1024
    llm_health_timeout_s: float = 2.0

    # tts provider -----------------------------------------------------------
    # "none" disables the endpoint (503) and the Mac app falls back to the
    # system voice. "openai" speaks POST /audio/speech.
    tts_mode: Literal["none", "openai"] = "none"
    # No default on purpose. The original default (http://tts:8880/v1) was
    # wrong twice: port 8880 exists nowhere in the tree, and the compose
    # service name does not resolve because tts runs on the host network. An
    # unset address with tts_mode=openai is a startup error that names this
    # knob instead of an unreachable guess (see build_tts).
    tts_base_url: str = ""
    tts_api_key: str = "local"
    tts_model: str = "kokoro"
    tts_voice: str = "af_heart"
    tts_timeout_s: float = 60.0

    # policy -----------------------------------------------------------------
    auth_token: str = ""
    max_input_chars: int = 4000
    default_target: str = "zh-Hans"

    # ops --------------------------------------------------------------------
    log_level: str = "info"
    cors_origins: str = ""


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    return Settings()
