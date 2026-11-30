"""Prometheus instruments.

Labels are deliberately low-cardinality: route *templates* (not raw paths),
action names, outcome. Nothing user-supplied becomes a label.
"""

from __future__ import annotations

from prometheus_client import Counter, Histogram

REQUEST_COUNT = Counter(
    "glint_http_requests_total",
    "HTTP requests by method, route template and status.",
    ["method", "route", "status"],
)

REQUEST_LATENCY = Histogram(
    "glint_http_request_duration_seconds",
    "End-to-end request duration.",
    ["method", "route"],
    buckets=(0.01, 0.05, 0.1, 0.25, 0.5, 1, 2, 5, 10, 30, 60),
)

LLM_FIRST_TOKEN = Histogram(
    "glint_llm_first_token_seconds",
    "Time from request start to the first streamed token.",
    ["action"],
    buckets=(0.05, 0.1, 0.2, 0.3, 0.5, 1, 2, 5, 10),
)

LLM_OUTPUT_CHARS = Counter(
    "glint_llm_output_chars_total",
    "Characters streamed out of the model, by action.",
    ["action"],
)

ACTION_COUNT = Counter(
    "glint_action_total",
    "Completed actions by name and outcome.",
    ["action", "outcome"],
)

TTS_BYTES = Counter(
    "glint_tts_bytes_total",
    "Audio bytes produced by the TTS provider.",
)
