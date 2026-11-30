"""Process-wide dependencies, built once and attached to ``app.state``."""

from __future__ import annotations

import time
from dataclasses import dataclass, field

from .config import Settings
from .providers.base import ChatProvider, TTSProvider


@dataclass
class AppState:
    settings: Settings
    llm: ChatProvider
    tts: TTSProvider
    started_at: float = field(default_factory=time.time)

    @property
    def tts_enabled(self) -> bool:
        return self.settings.tts_mode != "none"
