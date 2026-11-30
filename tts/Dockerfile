# Kokoro + misaki(zh). Torch CPU is the bulk of the image; there is no smaller
# way to get Kokoro's Chinese G2P without rebuilding a phonemiser ourselves.
FROM python:3.12-slim

COPY --from=ghcr.io/astral-sh/uv:0.9 /uv /bin/uv
WORKDIR /app

ENV PYTHONUNBUFFERED=1 \
    HF_HUB_CACHE=/cache \
    UV_SYSTEM_PYTHON=1

COPY requirements.txt ./
# CPU-only torch first: the default wheel drags in ~2.5 GB of CUDA runtime that
# a homelab without a GPU can never use.
RUN --mount=type=cache,target=/root/.cache/uv \
    uv pip install --system torch --index-url https://download.pytorch.org/whl/cpu
RUN --mount=type=cache,target=/root/.cache/uv \
    uv pip install --system -r requirements.txt

COPY app.py ./

EXPOSE 8000
# The service binds the compose bridge address (see compose.yaml), not loopback,
# because it runs with host networking.
ENV TTS_BIND=172.18.0.1
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD python -c "import os,urllib.request;urllib.request.urlopen('http://'+os.environ.get('TTS_BIND','172.18.0.1')+':8000/healthz',timeout=3)"

CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8000"]
